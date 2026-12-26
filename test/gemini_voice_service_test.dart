import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:khair_voice_stocktake/services/gemini_voice_service.dart';

void main() {
  group('GeminiVoiceService - Response Parsing & Error Handling', () {
    test('Parses valid JSON response from Gemini Flash API', () async {
      final client = MockClient((request) async {
        expect(request.url.toString(), contains('gemini-3.5-flash-lite:generateContent'));
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['generationConfig']['responseMimeType'], 'application/json');
        expect(body['generationConfig']['temperature'], 0.0);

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

      final service = GeminiVoiceService(client: client);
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

    test('Throws GeminiVoiceException on HTTP 401/500 errors', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'error': {'message': 'API key not valid'},
          }),
          401,
        );
      });

      final service = GeminiVoiceService(client: client);
      expect(
        () => service.transcribeAndParseBytes(
          audioBytes: [1, 2],
          apiKey: 'bad-key',
        ),
        throwsA(
          isA<GeminiVoiceException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.isNetworkError, 'isNetworkError', false),
        ),
      );
    });

    test('Flags network errors on SocketException', () async {
      final client = MockClient((_) async {
        throw const SocketException('No internet');
      });

      final service = GeminiVoiceService(client: client);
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
