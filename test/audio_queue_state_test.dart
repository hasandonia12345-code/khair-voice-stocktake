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

  test('Offline audio queue transitions: pending_audio -> parsed -> saved', () async {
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
                      'transcript': 'شاي العروسة 250 غرام كرتونتين ضرب 12 مبيع 28 ألف جملة 23 ألف',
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
}
