import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:khair_voice_stocktake/services/groq_voice_service.dart';

void main() {
  group('GroqVoiceService - Whisper + LLM & Local Parser Pipeline', () {
    test('Transcribes audio via Whisper then extracts strict JSON via default LLM',
        () async {
      final calledPaths = <String>[];
      final client = MockClient((request) async {
        calledPaths.add(request.url.path);
        expect(request.headers['Authorization'], 'Bearer gsk_test_key');

        if (request.url.path.endsWith('/audio/transcriptions')) {
          return http.Response(
            jsonEncode({
              'text':
                  'شاي العروسة 250 غرام كرتونتين ضرب 12 مبيع مية ألف جملة 85 ألف',
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }

        if (request.url.path.endsWith('/chat/completions')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['model'], GroqVoiceService.defaultLlmModel);
          expect(body['temperature'], 0.0);
          expect(body['response_format'], {'type': 'json_object'});

          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': jsonEncode({
                      'transcript':
                          'شاي العروسة 250 غرام كرتونتين ضرب 12 مبيع مية ألف جملة 85 ألف',
                      'name': 'شاي العروسة 250 غرام',
                      'quantity': 24,
                      'unit': 'piece',
                      'price': 100000,
                      'priceCurrency': 'syp',
                      'cost': 85000,
                      'costCurrency': 'syp',
                      'category': 'مشروبات',
                      'confidence': 0.97,
                      'missingFields': <String>[],
                    }),
                  },
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }

        return http.Response('Not found', 404);
      });

      final service = GroqVoiceService(
        client: client,
        initialRetryDelay: Duration.zero,
      );
      final result = await service.transcribeAndParseBytes(
        audioBytes: [1, 2, 3, 4],
        apiKey: 'gsk_test_key',
      );

      expect(calledPaths.length, 2);
      expect(calledPaths[0], endsWith('/audio/transcriptions'));
      expect(calledPaths[1], endsWith('/chat/completions'));
      expect(result.name, 'شاي العروسة 250 غرام');
      expect(result.quantity, 24);
      expect(result.price, 100000);
      expect(result.cost, 85000);
      expect(result.category, 'مشروبات');
    });

    test('Groq Whisper + LocalArabicParser mode makes only 1 API call',
        () async {
      int calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(request.url.path, endsWith('/audio/transcriptions'));
        return http.Response(
          jsonEncode({
            'text': 'زيت دوار الشمس 1 لتر، 18 قنينة، سعر 2 دولار ونص، تكلفة دولارين',
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = GroqVoiceService(
        client: client,
        initialRetryDelay: Duration.zero,
      );
      final result = await service.transcribeAndParseBytes(
        audioBytes: [10, 20, 30],
        apiKey: 'gsk_test_key',
        useLocalParserOnly: true,
      );

      expect(calls, 1);
      expect(result.name, contains('زيت دوار الشمس 1 لتر'));
      expect(result.quantity, 18);
      expect(result.price, 2.5);
      expect(result.priceCurrency, 'usd');
      expect(result.cost, 2.0);
      expect(result.costCurrency, 'usd');
    });

    test('Falls back gracefully to LocalArabicParser with warning if Groq LLM fails',
        () async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/audio/transcriptions')) {
          return http.Response(
            jsonEncode({
              'text': 'بسكويت أولكر 80 غرام، دزينة، مبيع 25 ألف، جملة 20 ألف',
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({
            'error': {'message': 'Rate limit exceeded'},
          }),
          429,
        );
      });

      final service = GroqVoiceService(
        client: client,
        initialRetryDelay: Duration.zero,
      );
      final result = await service.transcribeAndParseBytes(
        audioBytes: [5, 6, 7],
        apiKey: 'gsk_test_key',
      );

      expect(result.quantity, 12);
      expect(result.price, 25000);
      expect(result.cost, 20000);
      expect(result.transcript, contains('بسكويت أولكر'));
      expect(result.warning, isNotNull);
    });

    test('Retries Whisper automatically on HTTP 503 and succeeds', () async {
      int whisperCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/audio/transcriptions')) {
          whisperCalls++;
          if (whisperCalls == 1) {
            return http.Response(
              jsonEncode({
                'error': {'message': 'Service temporarily overloaded'},
              }),
              503,
            );
          }
          return http.Response(
            jsonEncode({'text': 'حليب 1 لتر، 10 علب، مبيع 15 ألف'}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('Unexpected', 500);
      });

      final service = GroqVoiceService(
        client: client,
        maxRetries: 2,
        initialRetryDelay: Duration.zero,
      );
      final result = await service.transcribeAndParseBytes(
        audioBytes: [9, 8, 7],
        apiKey: 'gsk_test_key',
        useLocalParserOnly: true,
      );

      expect(whisperCalls, 2);
      expect(result.quantity, 10);
      expect(result.price, 15000);
    });
  });
}
