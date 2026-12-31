import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:khair_voice_stocktake/data/stocktake_db.dart';
import 'package:khair_voice_stocktake/models/stocktake_item.dart';
import 'package:khair_voice_stocktake/services/gemini_voice_service.dart';
import 'package:khair_voice_stocktake/services/groq_voice_service.dart';
import 'package:khair_voice_stocktake/services/khair_exporter.dart';
import 'package:khair_voice_stocktake/services/local_arabic_parser.dart';
import 'package:khair_voice_stocktake/services/number_parser.dart';
import 'package:khair_voice_stocktake/services/secret_store.dart';
import 'package:khair_voice_stocktake/state/stocktake_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

http.Response _geminiOk() {
  final item = jsonEncode({
    'transcript': 'نص',
    'name': 'AI',
    'quantity': 24,
    'unit': 'piece',
    'price': 100,
    'priceCurrency': 'syp',
    'costCurrency': 'syp',
    'category': 'عام',
    'confidence': 0.9,
    'missingFields': <String>[],
  });
  return http.Response(
    jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': item},
            ],
          },
        },
      ],
    }),
    200,
    headers: _jsonHeaders,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('khair_reg'));
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  String audio(String name) {
    final file = File('${dir.path}/$name.m4a')..writeAsBytesSync([1, 2, 3]);
    return file.path;
  }

  Future<StocktakeController> build(
    Future<http.Response> Function(http.Request) handler,
  ) async {
    final controller = StocktakeController(
      db: StocktakeDb(
        databaseFactory: databaseFactoryFfi,
        customDbPath: '${dir.path}/t.db',
      ),
      geminiService: GeminiVoiceService(
        client: MockClient(handler),
        initialRetryDelay: Duration.zero,
      ),
      secretStore: InMemorySecretStore(),
      enableConnectivityMonitor: false,
    );
    await controller.init(loadPreferences: false);
    await controller.updateSettings(geminiApiKey: 'k', persist: false);
    addTearDown(controller.db.close);
    return controller;
  }

  group('controller', () {
    test('batch result never overwrites a manual save or revives a delete',
        () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      final c = await build((_) async {
        if (!started.isCompleted) started.complete();
        await gate.future;
        return _geminiOk();
      });
      final z = await c.createZone('z');
      final a = await c.enqueuePendingAudio(
        zoneId: z.id,
        barcode: 'A',
        audioPath: audio('a'),
      );
      final b = await c.enqueuePendingAudio(
        zoneId: z.id,
        barcode: 'B',
        audioPath: audio('b'),
      );
      final batch = c.processAllPendingAudio();
      await started.future;
      await c.saveItem(a.copyWith(name: 'MANUAL', quantity: 7, rawPrice: 5));
      await c.db.deleteItem(b.id);
      gate.complete();
      await batch;

      final savedA = await c.db.getItemById(a.id);
      expect(savedA!.name, 'MANUAL');
      expect(savedA.quantity, 7);
      expect(savedA.status, StocktakeItemStatus.saved);
      expect(await c.db.getItemById(b.id), isNull);
    });

    test('increment on a pending item is added to the spoken quantity',
        () async {
      final c = await build((_) async => _geminiOk());
      final z = await c.createZone('z');
      final a = await c.enqueuePendingAudio(
        zoneId: z.id,
        barcode: 'A',
        audioPath: audio('a'),
      );
      await c.incrementItemQuantity(a.id, 5);
      await c.processAllPendingAudio();
      expect((await c.db.getItemById(a.id))!.quantity, 29);
      // Late increment (dialog was open while transcription finished)
      await c.incrementItemQuantity(a.id, 1);
      final late = (await c.db.getItemById(a.id))!;
      expect(late.quantity, 30);
      expect(late.name, 'AI');
      expect(late.status, StocktakeItemStatus.parsed);
    });

    test('unexpected TLS error does not stall the background queue', () async {
      var calls = 0;
      final c = await build((_) async {
        calls++;
        if (calls == 1) throw const HandshakeException('bad cert');
        return _geminiOk();
      });
      final z = await c.createZone('z');
      for (final code in ['1', '2', '3']) {
        await c.enqueueAndProcessInBackground(
          zoneId: z.id,
          barcode: code,
          audioPath: audio(code),
        );
      }
      await c.waitForBackgroundTasks();
      expect(c.isBackgroundUploading, isFalse);
      expect(c.parsedReadyCount, 2);
      expect(c.pendingAudioCount, 1);
    });

    test('re-recording during upload transcribes the new audio', () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      var calls = 0;
      final c = await build((_) async {
        calls++;
        if (calls == 1) {
          started.complete();
          await gate.future;
        }
        return _geminiOk();
      });
      final z = await c.createZone('z');
      final first = await c.enqueueAndProcessInBackground(
        zoneId: z.id,
        barcode: 'A',
        audioPath: audio('old'),
      );
      await started.future;
      await c.enqueueAndProcessInBackground(
        zoneId: z.id,
        barcode: 'A',
        audioPath: audio('new'),
        existingItemId: first.id,
      );
      gate.complete();
      await c.waitForBackgroundTasks();
      expect(calls, 2);
      expect(
        (await c.db.getItemById(first.id))!.status,
        StocktakeItemStatus.parsed,
      );
    });

    test('v1 database upgrades cleanly through v2 and v3 without losing rows',
        () async {
      final path = '${dir.path}/old.db';
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute(
              'CREATE TABLE zones (id TEXT PRIMARY KEY, name TEXT NOT NULL, created_at TEXT NOT NULL)',
            );
            await db.execute(
              "CREATE TABLE stocktake_items (id TEXT PRIMARY KEY, zone_id TEXT NOT NULL, barcode TEXT NOT NULL, name TEXT NOT NULL DEFAULT '', quantity REAL NOT NULL DEFAULT 1, unit TEXT NOT NULL DEFAULT 'piece', raw_price REAL, price_currency TEXT NOT NULL DEFAULT 'syp', raw_cost REAL, cost_currency TEXT NOT NULL DEFAULT 'syp', category TEXT NOT NULL DEFAULT 'عام', transcript TEXT, audio_path TEXT, status TEXT NOT NULL DEFAULT 'saved', confidence REAL, missing_fields TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
            );
            await db.insert('stocktake_items', {
              'id': 'i1',
              'zone_id': 'z',
              'barcode': '1',
              'name': 'قديم',
              'quantity': 3,
              'created_at': '2026-01-01T00:00:00Z',
              'updated_at': '2026-01-01T00:00:00Z',
            });
          },
        ),
      );
      await old.close();
      final db =
          StocktakeDb(databaseFactory: databaseFactoryFfi, customDbPath: path);
      addTearDown(db.close);
      final item = (await db.getItemById('i1'))!;
      expect(item.name, 'قديم');
      expect(item.effectiveQuantity, 3);
      expect(await db.getCatalogCount(), 0);
      expect(await db.getRecentAuditLogs(), isEmpty);
    });
  });

  group('local parser', () {
    final parser = LocalArabicParser();
    const prices = {
      'تونة بـ 5000': 5000,
      'تونة ب 5000': 5000,
      'تونة بخمسة الاف': 5000,
      'برادة سعر 1,250,000': 1250000,
      'شاي سعر 28.000': 28000,
      'شاي سعر 28الف': 28000,
      'شاي سعر خمس تلاف': 5000,
      'شاي سعر خمستلاف': 5000,
      'شاي سعر تلتلاف وخمسمية': 3500,
      'براد سعر مليون': 1000000,
      'براد سعر مليون ونص': 1500000,
      'براد سعر 3 ملايين': 3000000,
      'براد سعر مليون وميتين الف': 1200000,
      'شاي سعر 25 الف لا عفواً 28 الف': 28000,
      'بسكويت سعر خمسه وعشرين الف': 25000,
      'شاي سعر 3 دولار ونص': 3.5,
    };
    prices.forEach((text, expected) {
      test('price: $text', () {
        final result = parser.parse(text);
        expect(result.price, expected);
        expect(result.name, text.split(' ').first);
      });
    });

    const quantities = {
      'جبنة 1.250 كيلو سعر 5000': (1.25, 'kg'),
      'جبنة وزن 0.500 كيلو سعر 5000': (0.5, 'kg'),
      'شاي تصنيف مشروبات الكمية 10 سعر 5000': (10.0, 'piece'),
      'بسكويت 12 حبه سعر 500': (12.0, 'piece'),
      'بسكويت الكمية خمسة سعر 500': (5.0, 'piece'),
    };
    quantities.forEach((text, expected) {
      test('quantity: $text', () {
        final result = parser.parse(text);
        expect((result.quantity, result.unit), expected);
        expect(result.name, text.split(' ').first);
      });
    });

    test('category does not match inside other words', () {
      expect(parser.inferCategory('زيتون اخضر'), 'معلبات');
      expect(parser.inferCategory('كرز'), 'عام');
      expect(parser.inferCategory('رز بسمتي'), 'حبوب وبقوليات');
      expect(parser.inferCategory('زيت زيتون'), 'زيوت وسمنة');
    });
  });

  test('typed numbers', () {
    expect(parseLocalizedDouble('2,5'), 2.5);
    expect(parseLocalizedDouble('٢،٥'), 2.5);
    expect(parseLocalizedDouble('0,500'), 0.5);
    expect(parseLocalizedDouble('28,000'), 28000);
    expect(parseLocalizedDouble('1,250,000'), 1250000);
    expect(parseLocalizedDouble('1,23,4'), isNull);
    expect(formatEditableNumber(0.125), '0.125');
  });

  test('export refuses to add kilos to pieces', () {
    final now = DateTime.utc(2026);
    StocktakeItem item(String id, String unit) => StocktakeItem(
          id: id,
          zoneId: 'z',
          barcode: '1',
          name: 'n',
          unit: unit,
          rawPrice: 5,
          createdAt: now,
          updatedAt: now,
        );
    expect(
      () => KhairExporter().buildExportMap(
        items: [item('a', 'kg'), item('b', 'piece')],
        exchangeRate: 1,
      ),
      throwsA(isA<UnitConflictException>()),
    );
  });

  test('retired Groq model falls back to the second model', () async {
    final models = <String>[];
    final groq = GroqVoiceService(
      initialRetryDelay: Duration.zero,
      client: MockClient((request) async {
        if (request.url.path.contains('transcriptions')) {
          return http.Response(
            jsonEncode({'text': 'شاي سعر 500'}),
            200,
            headers: _jsonHeaders,
          );
        }
        models.add((jsonDecode(request.body) as Map)['model'] as String);
        return http.Response(
          '{"error":{"message":"x","code":"model_decommissioned"}}',
          400,
        );
      }),
    );
    final result =
        await groq.transcribeAndParseBytes(audioBytes: [1], apiKey: 'k');
    expect(models, [
      GroqVoiceService.defaultLlmModel,
      GroqVoiceService.defaultLlmFallbackModel,
    ]);
    expect(result.price, 500);
    expect(result.warning, isNotNull);
    expect(
      GroqVoiceService.migrateModel('llama-3.3-70b-versatile'),
      GroqVoiceService.defaultLlmModel,
    );
  });
}
