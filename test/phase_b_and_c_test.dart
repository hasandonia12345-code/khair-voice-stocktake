import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khair_voice_stocktake/data/stocktake_db.dart';
import 'package:khair_voice_stocktake/models/catalog_product.dart';
import 'package:khair_voice_stocktake/models/stocktake_item.dart';
import 'package:khair_voice_stocktake/services/backup_service.dart';
import 'package:khair_voice_stocktake/services/barcode_utils.dart';
import 'package:khair_voice_stocktake/services/item_validator.dart';
import 'package:khair_voice_stocktake/services/khair_exporter.dart';
import 'package:khair_voice_stocktake/services/local_arabic_parser.dart';
import 'package:khair_voice_stocktake/services/secret_store.dart';
import 'package:khair_voice_stocktake/state/stocktake_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('khair_bc_test'));
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<StocktakeController> buildController() async {
    final c = StocktakeController(
      db: StocktakeDb(
        databaseFactory: databaseFactoryFfi,
        customDbPath: '${dir.path}/app.db',
      ),
      secretStore: InMemorySecretStore(),
      enableConnectivityMonitor: false,
    );
    await c.init(loadPreferences: false);
    addTearDown(c.db.close);
    return c;
  }

  group('Phase B: Bugs 16, 18, 19, 21', () {
    test('Bug 16: Cross-zone duplicate creates separate zone item and exports summed qty',
        () async {
      final c = await buildController();
      final zoneA = await c.createZone('رف أ');
      final zoneB = await c.createZone('المستودع ب');
      final now = DateTime.now().toUtc();

      final inA = await c.saveItem(
        StocktakeItem(
          id: 'item_a',
          zoneId: zoneA.id,
          barcode: '621004501',
          name: 'شاي العروسة',
          quantity: 10,
          rawPrice: 28000,
          rawCost: 23000,
          audioPath: '/fake/a.m4a',
          createdAt: now,
          updatedAt: now,
        ),
      );

      final inB = await c.addDuplicateToCurrentZone(
        inA,
        targetZoneId: zoneB.id,
        quantity: 5,
      );

      expect(inB.id, isNot(inA.id));
      expect(inB.zoneId, zoneB.id);
      expect(inB.audioPath, isNull);
      expect(inB.status, StocktakeItemStatus.saved);

      final itemsA = await c.getItemsByZone(zoneA.id);
      final itemsB = await c.getItemsByZone(zoneB.id);
      expect(itemsA.single.quantity, 10);
      expect(itemsB.single.quantity, 5);

      final exported = KhairExporter().buildExportMap(
        items: await c.getAllItems(),
        exchangeRate: 15000,
      );
      final products = exported['products'] as List<dynamic>;
      expect(products.length, 1);
      expect((products.first as Map)['quantity'], 15);
    });

    test('Bug 18: Zero quantity is saved cleanly and reported as excluded on export',
        () async {
      final c = await buildController();
      final z = await c.createZone('الرف');
      final now = DateTime.now().toUtc();

      await c.saveItem(
        StocktakeItem(
          id: 'zero_1',
          zoneId: z.id,
          barcode: '111',
          name: 'مادة نفدت',
          quantity: 0,
          rawPrice: 15000,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await c.saveItem(
        StocktakeItem(
          id: 'ok_1',
          zoneId: z.id,
          barcode: '222',
          name: 'مادة متوفرة',
          quantity: 4,
          rawPrice: 15000,
          createdAt: now,
          updatedAt: now,
        ),
      );

      final summary = await c.inspectExportForAll();
      expect(summary.exportableCount, 1);
      expect(summary.excludedZeroQuantityCount, 1);
    });

    test('Bug 19: SecretStore migrates plaintext key once and removes it from prefs',
        () async {
      SharedPreferences.setMockInitialValues({'gemini_api_key': 'AIzaLegacyKey'});
      final prefs = await SharedPreferences.getInstance();
      final store = InMemorySecretStore();

      final migrated = await loadOrMigrateSecret(
        secretStore: store,
        prefs: prefs,
        key: 'gemini_api_key',
      );
      expect(migrated, 'AIzaLegacyKey');
      expect(await store.read('gemini_api_key'), 'AIzaLegacyKey');
      expect(prefs.containsKey('gemini_api_key'), isFalse);
    });

    test('Bug 21: Spoken kilo fractions parse accurately without corrupting package sizes',
        () {
      final parser = LocalArabicParser();

      final r1 = parser.parse('جبنة 2 كيلو ونص سعر 50 ألف');
      expect(r1.name, 'جبنة');
      expect(r1.quantity, 2.5);
      expect(r1.unit, 'kg');

      final r2 = parser.parse('جبنة وزن كيلو وربع سعر 50 ألف');
      expect(r2.name, 'جبنة');
      expect(r2.quantity, 1.25);
      expect(r2.unit, 'kg');

      final r3 = parser.parse('جبنة كيلوين سعر 50 ألف');
      expect(r3.name, 'جبنة');
      expect(r3.quantity, 2.0);
      expect(r3.unit, 'kg');

      final r4 = parser.parse('جبنة وزن نص كيلو سعر 25 ألف');
      expect(r4.name, 'جبنة');
      expect(r4.quantity, 0.5);
      expect(r4.unit, 'kg');

      final r5 = parser.parse('جبنة وزن ربع كيلو سعر 12 ألف');
      expect(r5.name, 'جبنة');
      expect(r5.quantity, 0.25);
      expect(r5.unit, 'kg');

      // Bare "نص كيلو" without وزن/كمية remains part of the product name
      final r6 = parser.parse('جبنة نص كيلو سعر 25 ألف');
      expect(r6.name, 'جبنة نص كيلو');
      expect(r6.quantity, isNull);

      // Package size + container count stays piece
      final r7 = parser.parse('سكر 1 كيلو 10 أكياس سعر 15 ألف');
      expect(r7.name, 'سكر 1 كيلو');
      expect(r7.quantity, 10);
      expect(r7.unit, 'piece');
    });
  });

  group('Phase C: Backup, Catalog, Validation, Barcodes, Undo, Storage', () {
    test('C2: Backup ZIP round-trip restores zones, items & pending audio and rejects path traversal',
        () async {
      final c = await buildController();
      final z = await c.createZone('المشروبات');
      final audioFile = File('${dir.path}/voice_1.m4a')
        ..writeAsBytesSync([10, 20, 30, 40]);

      final now = DateTime.now().toUtc();
      await c.saveItem(
        StocktakeItem(
          id: 'saved_1',
          zoneId: z.id,
          barcode: '10001',
          name: 'شاي',
          quantity: 12,
          rawPrice: 28000,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await c.enqueuePendingAudio(
        zoneId: z.id,
        barcode: '10002',
        audioPath: audioFile.path,
      );

      final zipBytes = await c.backupService.buildBackupZipBytes(
        zones: await c.db.getZones(),
        items: await c.getAllItems(),
      );

      // Clear everything then restore
      await c.clearAllStocktakeData();
      expect(await c.getAllItems(), isEmpty);

      final restoreVoiceDir = Directory('${dir.path}/restored_voice');
      final restored = await c.restoreBackupFromBytes(
        zipBytes,
        customVoiceDir: restoreVoiceDir,
      );
      expect(restored.zones.length, 1);
      expect(restored.items.length, 2);
      expect(restored.restoredAudioCount, 1);

      final restoredPending = (await c.getAllItems())
          .firstWhere((i) => i.barcode == '10002');
      expect(restoredPending.audioPath, isNotNull);
      expect(await File(restoredPending.audioPath!).exists(), isTrue);

      // Malicious ZIP path traversal MUST be rejected before touching DB
      final maliciousArchive = Archive()
        ..addFile(ArchiveFile.string('../evil.txt', 'pwned'))
        ..addFile(ArchiveFile.string('backup.json', '{}'));
      final badZip = ZipEncoder().encodeBytes(maliciousArchive);

      await expectLater(
        c.restoreBackupFromBytes(badZip, customVoiceDir: restoreVoiceDir),
        throwsA(isA<BackupException>()),
      );
    });

    test('C3: Imports Khair Al-Sham catalog JSON and looks up by barcode without exporting uncounted rows',
        () async {
      final c = await buildController();
      final catalogJson = jsonEncode({
        'schemaVersion': 4,
        'app': 'khair-al-sham',
        'products': [
          {
            'id': 'p1',
            'name': 'شاي العروسة 250 غرام',
            'barcode': '621004501',
            'price': 28000,
            'priceCurrency': 'syp',
            'costPrice': 23000,
            'costCurrency': 'syp',
            'unit': 'piece',
            'category': 'مشروبات',
          },
          {
            'id': 'p2',
            'name': 'زيت 1 لتر',
            'barcode': '621004502',
            'priceUsd': 2.5,
            'price': 37500,
            'priceCurrency': 'usd',
            'costPriceUsd': 2.0,
            'costCurrency': 'usd',
            'unit': 'piece',
            'category': 'زيوت وسمنة',
          },
        ],
      });

      final count = await c.importKhairCatalogJson(catalogJson);
      expect(count, 2);
      expect(c.catalogCount, 2);

      final hit = await c.findCatalogByBarcode('621004502');
      expect(hit, isNotNull);
      expect(hit!.name, 'زيت 1 لتر');
      expect(hit.price, 2.5);
      expect(hit.priceCurrency, 'usd');
      expect(hit.cost, 2.0);

      // Uncounted catalog products must NOT appear in export
      expect(await c.countExportableForAll(), 0);
    });

    test('C5: ItemValidator flags suspicious items and excludes them from bulk save',
        () async {
      final c = await buildController();
      final z = await c.createZone('المستودع');
      final now = DateTime.now().toUtc();

      // Flagged: cost > price & low confidence & missing quantity
      final risky = StocktakeItem(
        id: 'risky',
        zoneId: z.id,
        barcode: '777',
        name: 'مادة مشبوهة',
        quantity: 1,
        rawPrice: 10000,
        rawCost: 15000,
        confidence: 0.55,
        missingFields: const ['quantity'],
        status: StocktakeItemStatus.parsed,
        createdAt: now,
        updatedAt: now,
      );
      // Clean item
      final clean = StocktakeItem(
        id: 'clean',
        zoneId: z.id,
        barcode: '888',
        name: 'مادة سليمة',
        quantity: 10,
        rawPrice: 20000,
        rawCost: 15000,
        confidence: 0.95,
        missingFields: const [],
        status: StocktakeItemStatus.parsed,
        createdAt: now,
        updatedAt: now,
      );

      final warnings = ItemValidator.validate(
        risky,
        exchangeRate: 15000,
        catalogProduct: const CatalogProduct(
          barcode: '777',
          name: 'مادة',
          price: 30000,
        ),
      );
      final codes = warnings.map((w) => w.code).toSet();
      expect(codes, contains('missing_quantity'));
      expect(codes, contains('low_confidence'));
      expect(codes, contains('cost_exceeds_price'));
      expect(codes, contains('catalog_price_diff'));

      await c.db.upsertItem(risky);
      await c.db.upsertItem(clean);
      await c.refreshOverview();

      final savedCount = await c.saveAllReadyParsedItems();
      expect(savedCount, 1);
      expect((await c.db.getItemById('clean'))!.status, StocktakeItemStatus.saved);
      expect((await c.db.getItemById('risky'))!.status, StocktakeItemStatus.parsed);
    });

    test('C7: Internal barcodes and EAN-13 / EAN-8 check-digit verification', () {
      expect(BarcodeUtils.formatInternalBarcode(1), 'INT-000001');
      expect(BarcodeUtils.formatInternalBarcode(123), 'INT-000123');
      // Valid EAN-13 (4006381333931) and invalid check digit (4006381333932)
      expect(BarcodeUtils.checkEanChecksum('4006381333931'), isTrue);
      expect(BarcodeUtils.checkEanChecksum('4006381333932'), isFalse);
      // Valid EAN-8 (96385074) and invalid (96385075)
      expect(BarcodeUtils.checkEanChecksum('96385074'), isTrue);
      expect(BarcodeUtils.checkEanChecksum('96385075'), isFalse);
      // Non-EAN returns null
      expect(BarcodeUtils.checkEanChecksum('INT-000001'), isNull);
    });

    test('C8 & C9: Audit log records operations, undo restores item, cleanup preserves pending audio',
        () async {
      final c = await buildController();
      final z = await c.createZone('الرف');
      final voiceDir = Directory('${dir.path}/voice_recordings')..createSync();

      final oldSavedAudio = File('${voiceDir.path}/old_saved.m4a')
        ..writeAsBytesSync([1, 2, 3, 4]);
      final oldPendingAudio = File('${voiceDir.path}/old_pending.m4a')
        ..writeAsBytesSync([5, 6, 7, 8]);
      final orphanAudio = File('${voiceDir.path}/orphan.m4a')
        ..writeAsBytesSync([9, 10]);

      final twentyDaysAgo = DateTime.now().toUtc().subtract(const Duration(days: 20));
      await c.db.upsertItem(
        StocktakeItem(
          id: 'old_saved',
          zoneId: z.id,
          barcode: 'S1',
          name: 'محفوظ قديم',
          quantity: 5,
          rawPrice: 10000,
          audioPath: oldSavedAudio.path,
          status: StocktakeItemStatus.saved,
          createdAt: twentyDaysAgo,
          updatedAt: twentyDaysAgo,
        ),
      );
      await c.db.upsertItem(
        StocktakeItem(
          id: 'old_pending',
          zoneId: z.id,
          barcode: 'P1',
          audioPath: oldPendingAudio.path,
          status: StocktakeItemStatus.pendingAudio,
          createdAt: twentyDaysAgo,
          updatedAt: twentyDaysAgo,
        ),
      );
      await c.refreshOverview();

      final report = await c.runStorageCleanup(baseDir: dir);
      expect(report.deletedOldSavedAudioCount, 1);
      expect(report.deletedOrphanAudioCount, 1);
      expect(await oldSavedAudio.exists(), isFalse);
      expect(await orphanAudio.exists(), isFalse);
      // Pending audio MUST NEVER be deleted!
      expect(await oldPendingAudio.exists(), isTrue);

      // Delete with delayed audio deletion + undo restore + audit log check
      final deleted = await c.deleteItem('old_pending', deleteAudioFileNow: false);
      expect(deleted, isNotNull);
      expect(await oldPendingAudio.exists(), isTrue);
      await c.restoreDeletedItem(deleted!);
      expect(await c.db.getItemById('old_pending'), isNotNull);

      final logs = await c.getRecentAuditLogs();
      expect(logs.map((l) => l.action), containsAll(['delete', 'restore']));
    });
  });
}
