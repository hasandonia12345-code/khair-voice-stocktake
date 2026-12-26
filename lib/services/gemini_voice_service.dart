import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/parsed_voice_result.dart';

class GeminiVoiceException implements Exception {
  final String message;
  final bool isNetworkError;
  final int? statusCode;

  const GeminiVoiceException(
    this.message, {
    this.isNetworkError = false,
    this.statusCode,
  });

  @override
  String toString() => 'GeminiVoiceException: $message';
}

class GeminiVoiceService {
  static const String defaultModel = 'gemini-3.5-flash-lite';
  static const String defaultEndpoint = 'https://generativelanguage.googleapis.com';

  static const String systemPrompt = '''
أنت خبير تفريغ صوتي وجرد سوبرماركت باللهجة السورية والشامية والعربية.
مهمتك الاستماع للتسجيل الصوتي للموظف أثناء جرد مادة واحدة وإرجاع كائن JSON صالح ومطابق حرفياً للمفاتيح التالية فقط دون أي نص إضافي:
{
  "transcript": "النص العربي المفرّغ من الصوت بدقة",
  "name": "اسم المادة متضمناً الوزن أو الحجم إن ذُكر مثل: شاي العروسة 250 غرام",
  "quantity": 24,
  "unit": "piece",
  "price": 28000,
  "priceCurrency": "syp",
  "cost": 23000,
  "costCurrency": "syp",
  "category": "مشروبات",
  "confidence": 0.95,
  "missingFields": []
}

القواعد الصارمة:
1. استمع ببطء ودقة متناهية للصوت العربي أولاً وفرّغ كل كلمة منطوقة حرفياً في حقل transcript، ثم استخرج الأرقام من كلام الموظف فقط دون تخمين:
   - انتبه بدقة عالية للفارق الصوتي في اللهجة السورية/الشامية بين الأرقام:
     * "مية" أو "مئة" أو "ميّة" = 100 (لا تخلطها أبداً مع 7 أو أي رقم آخر).
     * "ميتين" أو "مئتين" = 200، "تلت مية" = 300، "أربع مية" = 400، "خمس مية" = 500.
     * "مية ألف" = 100000، "مية وعشرين ألف" = 120000، "مية وخمسين ألف" = 150000.
     * "28 ألف" = 28000، "ألفين ونص" = 2500، "تلاتة ونص" مع ليرة/ألف = 3500.
     * "سبعة" = 7، "سبعة آلاف" = 7000، "تسعة" = 9، "ستة" = 6، "خمسة" = 5.
     * "دولار ونص" = 1.5 مع عملة "usd"، "دولارين" = 2 مع عملة "usd"، "دولارين ونص" = 2.5 مع عملة "usd".
     * "دزينة" = 12، "دزينتين" = 24، "نص دزينة" = 6.
     * "كرتونتين ضرب 12" = 24، "3 كراتين ضرب 6" = 18.
   - راجع منطقية الأسعار: في الليرة السورية (syp) تكون أسعار المواد عادةً بالآلاف (مثل 2000 إلى 500000 ل.س)، أما الأرقام الصغيرة المفردة (مثل 1 أو 2.5 أو 7) فتكون غالباً كميات أو أسعاراً بالدولار (usd) فقط إذا ذُكر الدولار.
2. لا تخلط أبداً أوزان أو أحجام العبوات (مثل: 250 غرام، 500 مل، 1 لتر، 1.5 لتر، 2 كيلو عبوة) مع حقل quantity؛ بل أبقِها دائماً داخل name.
3. ميّز بدقة بين:
   - سعر البيع (price): عند ذكر كلمات مثل (سعر، مبيع، بيع، بـ، مفرق، يباع).
   - سعر التكلفة (cost): عند ذكر كلمات مثل (تكلفة، جملة، شراء، مشتراه، راس مال، علينا، كلفته).
4. حدّد unit كـ "kg" فقط إذا كانت المادة تُباع أو تُجرد بالوزن/الكيلو (مثل جبنة فرط أو رز بالكيلو)، وإلا "piece".
5. حدّد category بتصنيف سوبرماركت عربي مناسب (مشروبات، زيوت وسمنة، معلبات، منظفات، ألبان وأجبان، سكاكر وشوكولا، حبوب وبقوليات، معكرونة وأرز، بهارات وتوابل، مخبوزات، عناية شخصية، عام).
6. إذا لم يُذكر أي حقل في الصوت (مثل التكلفة أو السعر أو الكمية)، أرجع قيمته null وأضف اسم الحقل إلى missingFields ولا تخترع أي رقم أبداً.
''';

  final http.Client _client;
  final Duration timeout;

  GeminiVoiceService({
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _client = client ?? http.Client();

  Future<ParsedVoiceResult> transcribeAndParseAudio({
    required String audioPath,
    required String apiKey,
    String model = defaultModel,
    String endpoint = defaultEndpoint,
  }) async {
    final trimmedKey = apiKey.trim();
    if (trimmedKey.isEmpty) {
      throw const GeminiVoiceException(
        'مفتاح Gemini API غير مُعدّ في الإعدادات.',
        isNetworkError: false,
      );
    }

    final file = File(audioPath);
    if (!await file.exists()) {
      throw const GeminiVoiceException(
        'ملف التسجيل الصوتي غير موجود على الجهاز.',
        isNetworkError: false,
      );
    }

    final audioBytes = await file.readAsBytes();
    if (audioBytes.isEmpty) {
      throw const GeminiVoiceException(
        'ملف التسجيل الصوتي فارغ.',
        isNetworkError: false,
      );
    }

    return transcribeAndParseBytes(
      audioBytes: audioBytes,
      apiKey: trimmedKey,
      model: model,
      endpoint: endpoint,
    );
  }

  Future<ParsedVoiceResult> transcribeAndParseBytes({
    required List<int> audioBytes,
    required String apiKey,
    String model = defaultModel,
    String endpoint = defaultEndpoint,
  }) async {
    final base = endpoint.trim().isEmpty
        ? defaultEndpoint
        : endpoint.trim().replaceAll(RegExp(r'/+$'), '');
    final activeModel = model.trim().isEmpty ? defaultModel : model.trim();
    final uri = Uri.parse(
      '$base/v1beta/models/$activeModel:generateContent?key=${Uri.encodeQueryComponent(apiKey.trim())}',
    );

    final payload = {
      'systemInstruction': {
        'parts': [
          {'text': systemPrompt},
        ],
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {
              'inlineData': {
                'mimeType': 'audio/mp4',
                'data': base64Encode(audioBytes),
              },
            },
            {
              'text': 'استمع للتسجيل الصوتي بدقة عالية باللهجة السورية/العربية، فرّغ النص حرفياً في transcript، وتحقق من كل رقم منطوق بدقة (مثل مية=100، ميتين=200، مية ألف=100000) ثم أرجع JSON الصارم المطلوب فقط.',
            },
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.0,
        'responseMimeType': 'application/json',
      },
    };

    http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(timeout);
    } on SocketException {
      throw const GeminiVoiceException(
        'لا يوجد اتصال بالإنترنت حالياً.',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const GeminiVoiceException(
        'انتهت مهلة الاتصال بخادم Gemini.',
        isNetworkError: true,
      );
    } on http.ClientException catch (e) {
      throw GeminiVoiceException(
        'تعذّر الاتصال بالخادم: ${e.message}',
        isNetworkError: true,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      String detail = 'رمز الخطأ ${response.statusCode}';
      try {
        final errJson = jsonDecode(response.body);
        if (errJson is Map && errJson['error'] is Map) {
          final msg = errJson['error']['message'];
          if (msg != null) detail = '$detail: $msg';
        }
      } catch (_) {}
      throw GeminiVoiceException(
        'فشل طلب Gemini API ($detail)',
        isNetworkError: response.statusCode >= 500,
        statusCode: response.statusCode,
      );
    }

    return parseGeminiResponseBody(response.body);
  }

  ParsedVoiceResult parseGeminiResponseBody(String responseBody) {
    try {
      final decoded = jsonDecode(responseBody);
      if (decoded is! Map<String, dynamic>) {
        throw const GeminiVoiceException('استجابة غير صالحة من Gemini API.');
      }

      final candidates = decoded['candidates'];
      if (candidates is! List || candidates.isEmpty) {
        throw const GeminiVoiceException('لم يُرجع Gemini أي نتائج للتسجيل.');
      }

      final content = candidates.first['content'];
      final parts = content is Map ? content['parts'] : null;
      if (parts is! List || parts.isEmpty) {
        throw const GeminiVoiceException('محتوى الاستجابة فارغ.');
      }

      final rawText = (parts.first['text'] ?? '').toString().trim();
      final cleanedJsonText = _extractJsonObject(rawText);
      final parsedMap = jsonDecode(cleanedJsonText);
      if (parsedMap is! Map<String, dynamic>) {
        throw const GeminiVoiceException('الناتج ليس كائن JSON صالح.');
      }

      return ParsedVoiceResult.fromJson(parsedMap);
    } on GeminiVoiceException {
      rethrow;
    } catch (e) {
      throw GeminiVoiceException('تعذّر قراءة JSON من استجابة Gemini: $e');
    }
  }

  String _extractJsonObject(String text) {
    var cleaned = text.trim();
    if (cleaned.startsWith('```')) {
      cleaned = cleaned.replaceFirst(RegExp(r'^```(?:json)?\s*'), '');
      cleaned = cleaned.replaceFirst(RegExp(r'\s*```$'), '');
      cleaned = cleaned.trim();
    }
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start != -1 && end != -1 && end > start) {
      return cleaned.substring(start, end + 1);
    }
    return cleaned;
  }
}
