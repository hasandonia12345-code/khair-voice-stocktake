import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:khair_voice_stocktake/services/gemini_voice_service.dart';

void main() {
  group('GeminiVoiceService - Response Parsing, Security Header, Retry & Fallback', () {
    test('Parses valid JSON response and sends API key in x-goog-api-key header', () async {
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          contains('gemini-3.6-flash:generateContent'),
        );
        expect(request.url.queryParameters.containsKey('key'), isFalse);
        expect(request.headers['x-goog-api-key'], 'demo-key');

        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['generationConfig']['responseMimeType'], 'application/json');
        expect(body['generationConfig']['temperature'], 0.0);
        expect(body['generationConfig']['responseSchema'], isA<Map<String, dynamic>>());

        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'text': jsonEncode({
                        'transcript': 'زيت دوار الشمس 1 لتر 18 قنينة سعر 2 دولار ونص تكلفة دولارين',
                        'name': 'زيت دوار الشمس 1 لتر',
                        'quantity': 18,
                        'unit': 'piece',
                        'price': 2.5,
                        'priceCurrency': 'usd',
                        'cost': 2.0,
                        'costCurrency': 'usd',
                        'category': 'زيوت وسمنة',
                        'confidence': 0.94,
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

      final service = GeminiVoiceService(
        client: client,
        initialRetryDelay: Duration.zero,
      );
      final res = await service.transcribeAndParseBytes(
        audioBytes: [10, 20, 30],
        apiKey: 'demo-key',
      );

      expect(res.name, 'زيت دوار الشمس 1 لتر');
      expect(res.quantity, 18);
      expect(res.price, 2.5);
      expect(res.priceCurrency, 'usd');
      expect(res.cost, 2.0);
      expect(res.costCurrency, 'usd');
      expect(res.missingFields, isEmpty);
    });

    test('Migrates retired gemini-3.5-flash to gemini-3.6-flash', () {
      expect(
        GeminiVoiceService.migrateModel('gemini-3.5-flash'),
        'gemini-3.6-flash',
      );
    });

    test('Retries automatically on HTTP 503 high demand and succeeds', () async {
      int attempts = 0;
      final client = MockClient((request) async {
        attempts++;
        if (attempts == 1) {
          return http.Response(
            jsonEncode({
              'error': {'message': 'The model is overloaded. High demand.'},
            }),
            503,
          );
        }
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'text': jsonEncode({
                        'transcript': 'شاي مية ألف',
                        'name': 'شاي',
                        'quantity': 1,
                        'unit': 'piece',
                        'price': 100000,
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

      final service = GeminiVoiceService(
        client: client,
        maxRetries: 2,
        initialRetryDelay: Duration.zero,
      );
      final res = await service.transcribeAndParseBytes(
        audioBytes: [1, 2, 3],
        apiKey: 'demo-key',
        model: 'gemini-3.6-flash',
        fallbackModel: 'gemini-3.5-flash-lite',
      );

      expect(attempts, 2);
      expect(res.price, 100000);
    });

    test('Falls back to lite model when primary stays overloaded (HTTP 503)', () async {
      final calledModels = <String>[];
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('gemini-3.6-flash:generateContent')) {
          calledModels.add('gemini-3.6-flash');
          return http.Response(
            jsonEncode({
              'error': {'message': 'High demand, please try again later'},
            }),
            503,
          );
        }
        calledModels.add('gemini-3.5-flash-lite');
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'text': jsonEncode({
                        'transcript': 'حليب 1 لتر سعر 15 ألف',
                        'name': 'حليب 1 لتر',
                        'quantity': 1,
                        'unit': 'piece',
                        'price': 15000,
                        'priceCurrency': 'syp',
                        'cost': null,
                        'costCurrency': 'syp',
                        'category': 'ألبان وأجبان',
                        'confidence': 0.9,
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

      final service = GeminiVoiceService(
        client: client,
        maxRetries: 1,
        initialRetryDelay: Duration.zero,
      );
      final res = await service.transcribeAndParseBytes(
        audioBytes: [1, 2, 3],
        apiKey: 'demo-key',
        model: 'gemini-3.6-flash',
        fallbackModel: 'gemini-3.5-flash-lite',
      );

      expect(calledModels, [
        'gemini-3.6-flash',
        'gemini-3.6-flash',
        'gemini-3.5-flash-lite',
      ]);
      expect(res.name, 'حليب 1 لتر');
      expect(res.price, 15000);
    });

    test('Handles markdown-fenced JSON and missing optional fields cleanly', () {
      final service = GeminiVoiceService();
      final body = jsonEncode({
        'candidates': [
          {
            'content': {
              'parts': [
                {
                  'text': '```json\n{"transcript":"حليب","name":"حليب 1 لتر","quantity":10,"unit":"piece","price":15000,"priceCurrency":"syp","cost":null,"costCurrency":"syp","category":"ألبان وأجبان","confidence":0.88,"missingFields":["cost"]}\n```',
                },
              ],
            },
          },
        ],
      });

      final res = service.parseGeminiResponseBody(body);
      expect(res.name, 'حليب 1 لتر');
      expect(res.cost, isNull);
      expect(res.missingFields, contains('cost'));
    });

    test('Throws GeminiVoiceException on HTTP 401 errors without fallback', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'error': {'message': 'API key not valid'},
          }),
          401,
        );
      });

      final service = GeminiVoiceService(
        client: client,
        initialRetryDelay: Duration.zero,
      );
      expect(
        () => service.transcribeAndParseBytes(
          audioBytes: [1, 2],
          apiKey: 'bad-key',
          fallbackModel: 'gemini-3.5-flash-lite',
        ),
        throwsA(
          isA<GeminiVoiceException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.isAuthError, 'isAuthError', true)
              .having((e) => e.isNetworkError, 'isNetworkError', false),
        ),
      );
    });

    test('Flags network errors on SocketException', () async {
      final client = MockClient((_) async {
        throw const SocketException('No internet');
      });

      final service = GeminiVoiceService(
        client: client,
        initialRetryDelay: Duration.zero,
      );
      expect(
        () => service.transcribeAndParseBytes(
          audioBytes: [1, 2],
          apiKey: 'demo-key',
        ),
        throwsA(
          isA<GeminiVoiceException>()
              .having((e) => e.isNetworkError, 'isNetworkError', true),
        ),
      );
    });
  });
}
