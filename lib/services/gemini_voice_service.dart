import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/parsed_voice_result.dart';

class GeminiVoiceException implements Exception {
  final String message;
  final bool isNetworkError;
  final int? statusCode;
  final Duration? retryAfter;

  const GeminiVoiceException(
    this.message, {
    this.isNetworkError = false,
    this.statusCode,
    this.retryAfter,
  });

  bool get isOverloadOrRateLimit =>
      statusCode == 429 ||
      statusCode == 500 ||
      statusCode == 502 ||
      statusCode == 503 ||
      statusCode == 504;

  bool get isAuthError => statusCode == 401 || statusCode == 403;

  @override
  String toString() => 'GeminiVoiceException: $message';
}

class GeminiVoiceService {
  static const String defaultModel = 'gemini-3.6-flash';
  static const String defaultFallbackModel = 'gemini-3.5-flash-lite';
  static const String defaultEndpoint =
      'https://generativelanguage.googleapis.com';

  static const Map<String, String> retiredModels = {
    'gemini-2.5-flash': defaultFallbackModel,
    'gemini-3.5-flash': defaultModel,
  };

  static String migrateModel(String model) {
    final trimmed = model.trim();
    if (trimmed.isEmpty) return defaultModel;
    return retiredModels[trimmed] ?? trimmed;
  }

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
1. استمع ببطء ودقة متناهية للصوت العربي أولاً وفرّغ كل كلمة منطوقة حرفياً في حقل transcript، ثم استخرج الأرقام من كلام الموظف فقط دون تخمين وتأكّد من تطابق كل رقم في الحقول الرقمية مع النص المفرّغ في transcript:
   - انتبه بدقة عالية للفارق الصوتي في اللهجة السورية/الشامية بين الأرقام:
     * "مية" أو "مئة" أو "ميّة" = 100 (لا تخلطها أبداً مع 7 أو أي رقم آخر).
     * "ميتين" أو "مئتين" = 200، "تلت مية" = 300، "أربع مية" = 400، "خمس مية" = 500.
     * "مية ألف" = 100000، "مية وعشرين ألف" = 120000، "مية وخمسين ألف" = 150000.
     * "28 ألف" = 28000، "ألفين ونص" = 2500، "تلاتة ونص" مع ليرة/ألف = 3500.
     * "مليون" = 1000000، "مليون ونص" = 1500000، "مليون وميتين ألف" = 1200000.
     * "سبعة" = 7، "سبعة آلاف" = 7000، "تسعة" = 9، "ستة" = 6، "خمسة" = 5.
     * "دولار ونص" = 1.5 مع عملة "usd"، "دولارين" = 2 مع عملة "usd"، "دولارين ونص" = 2.5 مع عملة "usd".
     * "دزينة" = 12، "دزينتين" = 24، "نص دزينة" = 6.
     * "كرتونتين ضرب 12" = 24، "3 كراتين ضرب 6" = 18.
   - التزم بالأرقام المنطوقة حرفياً دون أي تضخيم أو افتراض: لا تضرب أي رقم بـ 1000 أبداً إلا إذا نطق الموظف كلمة (ألف / آلاف / ألوف) صراحةً بعد ذلك الرقم مباشرةً، ولا تنقل كلمة «ألف» من سعر المبيع إلى سعر التكلفة تلقائياً. مثال: «سعر المبيع 18 ألف سعر التكلفة 10» ← price: 18000 و cost: 10 (وليس 10000). ومثال: «سعر المبيع 50» ← price: 50 بالضبط.
2. لا تخلط أبداً أوزان أو أحجام العبوات (مثل: 250 غرام، 500 مل، 1 لتر، 1.5 لتر، 2 كيلو عبوة) مع حقل quantity؛ بل أبقِها دائماً داخل name.
3. ميّز بدقة بين:
   - سعر البيع (price): عند ذكر كلمات مثل (سعر البيع، سعر المبيع، السعر، سعر، مبيع، بيع، بـ، مفرق، يباع).
   - سعر التكلفة (cost): عند ذكر كلمات مثل (سعر التكلفة، التكلفة، تكلفة، سعر الجملة، الجملة، جملة، سعر الشراء، الشراء، شراء، مشتراه، راس مال، علينا، كلفته). لا تضع عبارة سعر التكلفة أو التصنيف داخل حقل name أبداً.
4. حدّد unit كـ "kg" إذا كانت المادة تُجرد بالكيلو أو الكيلوغرام بدون ذكر عدد قطع/عبوات (مثل: "حليب 10 كيلوغرام" ← quantity: 10، unit: "kg"، name: "حليب"، و"جبنة 2 كيلو ونص" ← quantity: 2.5، unit: "kg")، وإلا "piece".
5. إذا ذكر الموظف تصنيفاً صريحاً (مثل: "تصنيف غذائيات") فاعتمد التصنيف المذكور حرفياً في حقل category واحذفه من name؛ وإلا استنتج تصنيفاً مناسباً (غذائيات، مشروبات، زيوت وسمنة، معلبات، منظفات، ألبان وأجبان، سكاكر وشوكولا، حبوب وبقوليات، معكرونة وأرز، بهارات وتوابل، مخبوزات، عناية شخصية، عام).
6. إذا لم يُذكر أي حقل في الصوت (مثل التكلفة أو السعر أو الكمية)، أرجع قيمته null وأضف اسم الحقل إلى missingFields ولا تخترع أي رقم أبداً.
''';

  static const Map<String, dynamic> _responseSchema = {
    'type': 'OBJECT',
    'properties': {
      'transcript': {'type': 'STRING'},
      'name': {'type': 'STRING', 'nullable': true},
      'quantity': {'type': 'NUMBER', 'nullable': true},
      'unit': {
        'type': 'STRING',
        'enum': ['piece', 'kg'],
      },
      'price': {'type': 'NUMBER', 'nullable': true},
      'priceCurrency': {
        'type': 'STRING',
        'enum': ['syp', 'usd'],
      },
      'cost': {'type': 'NUMBER', 'nullable': true},
      'costCurrency': {
        'type': 'STRING',
        'enum': ['syp', 'usd'],
      },
      'category': {'type': 'STRING'},
      'confidence': {'type': 'NUMBER'},
      'missingFields': {
        'type': 'ARRAY',
        'items': {'type': 'STRING'},
      },
    },
    'required': [
      'transcript',
      'unit',
      'priceCurrency',
      'costCurrency',
      'category',
      'confidence',
      'missingFields',
    ],
  };

  final http.Client _client;
  final Duration timeout;
  final int maxRetries;
  final Duration initialRetryDelay;

  GeminiVoiceService({
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
    this.maxRetries = 2,
    this.initialRetryDelay = const Duration(milliseconds: 1200),
  }) : _client = client ?? http.Client();

  Future<ParsedVoiceResult> transcribeAndParseAudio({
    required String audioPath,
    required String apiKey,
    String model = defaultModel,
    String? fallbackModel,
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
      fallbackModel: fallbackModel,
      endpoint: endpoint,
    );
  }

  Future<ParsedVoiceResult> transcribeAndParseBytes({
    required List<int> audioBytes,
    required String apiKey,
    String model = defaultModel,
    String? fallbackModel,
    String endpoint = defaultEndpoint,
  }) async {
    final primaryModel = migrateModel(model);
    final secondaryModel = (fallbackModel ?? '').trim();

    try {
      return await _requestWithRetry(
        audioBytes: audioBytes,
        apiKey: apiKey,
        model: primaryModel,
        endpoint: endpoint,
        retries: maxRetries,
      );
    } on GeminiVoiceException catch (primaryError) {
      final canFallback = secondaryModel.isNotEmpty &&
          secondaryModel != primaryModel &&
          (primaryError.isOverloadOrRateLimit ||
              primaryError.statusCode == 404);
      if (!canFallback) {
        rethrow;
      }

      return _requestWithRetry(
        audioBytes: audioBytes,
        apiKey: apiKey,
        model: secondaryModel,
        endpoint: endpoint,
        retries: 1,
      );
    }
  }

  Future<ParsedVoiceResult> _requestWithRetry({
    required List<int> audioBytes,
    required String apiKey,
    required String model,
    required String endpoint,
    required int retries,
  }) async {
    GeminiVoiceException? lastError;
    for (int attempt = 0; attempt <= retries; attempt++) {
      try {
        return await _sendSingleRequest(
          audioBytes: audioBytes,
          apiKey: apiKey,
          model: model,
          endpoint: endpoint,
        );
      } on GeminiVoiceException catch (e) {
        lastError = e;
        final shouldRetry = attempt < retries && e.isOverloadOrRateLimit;
        if (!shouldRetry) {
          rethrow;
        }
        final fallbackDelay = Duration(
          milliseconds: initialRetryDelay.inMilliseconds * (1 << attempt),
        );
        final delay = e.retryAfter ?? fallbackDelay;
        if (delay > Duration.zero) {
          await Future<void>.delayed(delay);
        }
      }
    }
    throw lastError!;
  }

  Future<ParsedVoiceResult> _sendSingleRequest({
    required List<int> audioBytes,
    required String apiKey,
    required String model,
    required String endpoint,
  }) async {
    final base = endpoint.trim().isEmpty
        ? defaultEndpoint
        : endpoint.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/v1beta/models/$model:generateContent');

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
              'text':
                  'استمع للتسجيل الصوتي بدقة عالية باللهجة السورية/العربية، فرّغ النص حرفياً في transcript، والتزم بالأرقام المنطوقة حرفياً دون ضرب أي رقم بـ 1000 ما لم تُنطق كلمة ألف/آلاف بعده مباشرةً، ثم أرجع JSON الصارم المطلوب فقط.',
            },
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.0,
        'responseMimeType': 'application/json',
        'responseSchema': _responseSchema,
      },
    };

    http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'x-goog-api-key': apiKey.trim(),
            },
            body: jsonEncode(payload),
          )
          .timeout(timeout);
    } on SocketException {
      throw const GeminiVoiceException(
        'لا يوجد اتصال بالإنترنت حالياً.',
        isNetworkError: true,
      );
    } on IOException catch (e) {
      throw GeminiVoiceException(
        'تعذّر إنشاء اتصال آمن بالخادم: $e',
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
        isNetworkError:
            response.statusCode >= 500 || response.statusCode == 429,
        statusCode: response.statusCode,
        retryAfter: _parseRetryAfter(response.headers['retry-after']),
      );
    }

    return parseGeminiResponseBody(response.body);
  }

  static Duration? _parseRetryAfter(String? header) {
    if (header == null || header.trim().isEmpty) return null;
    final secs = int.tryParse(header.trim());
    if (secs != null && secs > 0) {
      return Duration(seconds: secs.clamp(1, 300));
    }
    return null;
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
