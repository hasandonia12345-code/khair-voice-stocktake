import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:khair_voice_stocktake/data/stocktake_db.dart';
import 'package:khair_voice_stocktake/models/stocktake_item.dart';
import 'package:khair_voice_stocktake/services/gemini_voice_service.dart';
import 'package:khair_voice_stocktake/state/stocktake_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test('Offline audio queue transitions: pending_audio -> parsed -> saved',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('khair_queue_test');
    final fakeAudio = File('${tempDir.path}/sample.m4a');
    await fakeAudio.writeAsBytes([1, 2, 3, 4, 5]);

    final db = StocktakeDb(
      databaseFactory: databaseFactoryFfi,
      customDbPath: inMemoryDatabasePath,
    );

    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'text': jsonEncode({
                      'transcript':
                          'شاي العروسة 250 غرام كرتونتين ضرب 12 مبيع 28 ألف جملة 23 ألف',
                      'name': 'شاي العروسة 250 غرام',
                      'quantity': 24,
                      'unit': 'piece',
                      'price': 28000,
                      'priceCurrency': 'syp',
                      'cost': 23000,
                      'costCurrency': 'syp',
                      'category': 'مشروبات',
                      'confidence': 0.96,
                      'missingFields': <String>[],
                    }),
                  },
                ],
              },
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final controller = StocktakeController(
      db: db,
      geminiService: GeminiVoiceService(client: mockClient),
    );
    await controller.init(loadPreferences: false);

    final zone = await controller.createZone('رف المشروبات');

    // Step 1: No API key -> saved immediately as pending_audio
    final queued = await controller.processAudioOrQueue(
      zoneId: zone.id,
      barcode: '621004501',
      audioPath: fakeAudio.path,
    );
    expect(queued.status, StocktakeItemStatus.pendingAudio);
    expect(controller.pendingAudioCount, 1);

    // Step 2: Add API key and process batch queue -> transitions to parsed
    await controller.updateSettings(
      geminiApiKey: 'test-api-key',
      persist: false,
    );
    final report = await controller.processAllPendingAudio();
    expect(report.total, 1);
    expect(report.succeeded, 1);
    expect(report.failed, 0);
    expect(controller.pendingAudioCount, 0);

    final afterParse = await db.getItemById(queued.id);
    expect(afterParse, isNotNull);
    expect(afterParse!.status, StocktakeItemStatus.parsed);
    expect(afterParse.name, 'شاي العروسة 250 غرام');
    expect(afterParse.quantity, 24);
    expect(afterParse.rawPrice, 28000);
    expect(afterParse.rawCost, 23000);

    // Step 3: User confirms and saves -> transitions to saved
    final saved = await controller.saveItem(afterParse);
    expect(saved.status, StocktakeItemStatus.saved);
    expect(controller.queueItems, isEmpty);

    await db.close();
    await tempDir.delete(recursive: true);
  });

  test(
      'Background fire-and-forget upload processes multiple items sequentially then bulk saves',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('khair_bg_test');
    final audio1 = File('${tempDir.path}/a1.m4a');
    final audio2 = File('${tempDir.path}/a2.m4a');
    await audio1.writeAsBytes([1, 2, 3]);
    await audio2.writeAsBytes([4, 5, 6]);

    final db = StocktakeDb(
      databaseFactory: databaseFactoryFfi,
      customDbPath: inMemoryDatabasePath,
    );

    int callCount = 0;
    final mockClient = MockClient((request) async {
      callCount++;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      return http.Response(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'text': jsonEncode({
                      'transcript': 'مادة رقم $callCount',
                      'name': 'مادة رقم $callCount',
                      'quantity': 10 * callCount,
                      'unit': 'piece',
                      'price': 15000 * callCount,
                      'priceCurrency': 'syp',
                      'cost': 12000 * callCount,
                      'costCurrency': 'syp',
                      'category': 'عام',
                      'confidence': 0.95,
                      'missingFields': <String>[],
                    }),
                  },
                ],
              },
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final controller = StocktakeController(
      db: db,
      geminiService: GeminiVoiceService(client: mockClient),
    );
    await controller.init(loadPreferences: false);
    await controller.updateSettings(
      geminiApiKey: 'demo-key',
      backgroundVoiceUpload: true,
      persist: false,
    );

    final zone = await controller.createZone('المستودع');

    // Enqueue two items rapidly back-to-back without awaiting Gemini response
    final q1 = await controller.enqueueAndProcessInBackground(
      zoneId: zone.id,
      barcode: '111111',
      audioPath: audio1.path,
    );
    final q2 = await controller.enqueueAndProcessInBackground(
      zoneId: zone.id,
      barcode: '222222',
      audioPath: audio2.path,
    );

    expect(q1.status, StocktakeItemStatus.pendingAudio);
    expect(q2.status, StocktakeItemStatus.pendingAudio);
    expect(controller.isBackgroundUploading, isTrue);

    // Wait for background worker to finish both items
    await controller.waitForBackgroundTasks();

    expect(controller.isBackgroundUploading, isFalse);
    expect(controller.pendingAudioCount, 0);
    expect(controller.parsedReadyCount, 2);

    // Bulk confirm & save all ready parsed items
    final savedCount = await controller.saveAllReadyParsedItems();
    expect(savedCount, 2);
    expect(controller.totalReviewQueueCount, 0);

    final allItems = await controller.getAllItems();
    expect(allItems.length, 2);
    expect(allItems.every((i) => i.status == StocktakeItemStatus.saved), isTrue);

    await db.close();
    await tempDir.delete(recursive: true);
  });

  test(
      'Re-recording preserves existing data, retranscribe wipes stale wrong cost, delete removes audio file',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('khair_hardening_test');
    final audio1 = File('${tempDir.path}/a1.m4a');
    final audio2 = File('${tempDir.path}/a2.m4a');
    await audio1.writeAsBytes([1, 2, 3]);
    await audio2.writeAsBytes([4, 5, 6]);

    final db = StocktakeDb(
      databaseFactory: databaseFactoryFfi,
      customDbPath: inMemoryDatabasePath,
    );

    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'text': jsonEncode({
                      'transcript': 'شاي مبيع 18 ألف',
                      'name': 'شاي',
                      'quantity': 5,
                      'unit': 'piece',
                      'price': 18000,
                      'priceCurrency': 'syp',
                      'cost': null,
                      'costCurrency': 'syp',
                      'category': 'مشروبات',
                      'confidence': 0.95,
                      'missingFields': ['cost'],
                    }),
                  },
                ],
              },
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final controller = StocktakeController(
      db: db,
      geminiService: GeminiVoiceService(
        client: mockClient,
        initialRetryDelay: Duration.zero,
      ),
    );
    await controller.init(loadPreferences: false);
    await controller.updateSettings(
      geminiApiKey: 'test-key',
      persist: false,
    );

    final zone = await controller.createZone('المشروبات');
    final now = DateTime.now().toUtc();
    final original = await controller.saveItem(
      StocktakeItem(
        id: 'item_keep',
        zoneId: zone.id,
        barcode: '55555',
        name: 'شاي قديم',
        quantity: 3,
        rawPrice: 15000,
        rawCost: 99999,
        audioPath: audio1.path,
        createdAt: now,
        updatedAt: now,
      ),
    );

    // 1. Re-recording with existingItemId preserves prior fields & deletes old audio1
    final reQueued = await controller.enqueuePendingAudio(
      zoneId: zone.id,
      barcode: original.barcode,
      audioPath: audio2.path,
      existingItemId: original.id,
    );
    expect(reQueued.name, 'شاي قديم');
    expect(reQueued.rawPrice, 15000);
    expect(reQueued.rawCost, 99999);
    expect(await audio1.exists(), isFalse);
    expect(await audio2.exists(), isTrue);

    // 2. Retranscribing overwrites stale wrong cost (99999 -> null)
    final reParsed = await controller.retranscribeSingleItem(reQueued);
    expect(reParsed.name, 'شاي');
    expect(reParsed.rawPrice, 18000);
    expect(reParsed.rawCost, isNull);

    // 3. Deleting item also removes audio2 from disk
    await controller.deleteItem(reParsed.id);
    expect(await audio2.exists(), isFalse);

    await db.close();
    await tempDir.delete(recursive: true);
  });
}
