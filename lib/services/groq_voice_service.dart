import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/parsed_voice_result.dart';
import 'gemini_voice_service.dart';
import 'local_arabic_parser.dart';

class GroqVoiceException extends GeminiVoiceException {
  const GroqVoiceException(
    super.message, {
    super.isNetworkError = false,
    super.statusCode,
    super.retryAfter,
    this.isModelUnavailable = false,
  });

  final bool isModelUnavailable;

  @override
  String toString() => 'GroqVoiceException: $message';
}

class GroqVoiceService {
  static const String defaultEndpoint = 'https://api.groq.com/openai/v1';
  static const String defaultWhisperModel = 'whisper-large-v3';
  static const String defaultLlmModel = 'openai/gpt-oss-120b';
  static const String defaultLlmFallbackModel = 'openai/gpt-oss-20b';

  static const Map<String, String> retiredModels = {
    'llama-3.3-70b-versatile': defaultLlmModel,
    'llama-3.1-8b-instant': defaultLlmFallbackModel,
  };

  static String migrateModel(String model) =>
      retiredModels[model.trim()] ?? model.trim();

  static const String whisperPrompt =
      'جرد سوبرماركت باللهجة السورية: مية، ميتين، تلت مية، أربع مية، خمس مية، '
      'ألف، ألفين ونص، خمسة وعشرين ألف، مية ألف، مليون، دولار، دولارين ونص، '
      'كرتونتين ضرب 12، دزينة، غرام، مل، لتر، كيلو، مبيع، سعر، جملة، تكلفة، شراء، مشتراه.';

  static const String extractionSystemPrompt = '''
أنت خبير استخراج بيانات جرد سوبرماركت من نصوص باللهجة السورية والشامية والعربية.
مهمتك قراءة النص المفرّغ من صوت الموظف أثناء جرد مادة واحدة وإرجاع كائن JSON صالح ومطابق حرفياً للمفاتيح التالية فقط دون أي نص إضافي:
{
  "transcript": "النص العربي كما ورد",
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
1. افهم اللهجة السورية/الشامية والأرقام المكتوبة بالكلمات أو الأرقام بدقة:
   - "مية" / "مئة" = 100، "ميتين" = 200، "تلت مية" = 300، "أربع مية" = 400، "خمس مية" = 500.
   - "مية ألف" = 100000، "28 ألف" = 28000، "ألفين ونص" = 2500، "تلاتة ونص" مع ألف/ليرة = 3500.
   - "مليون" = 1000000، "مليون ونص" = 1500000، "مليون وميتين ألف" = 1200000.
   - "دولار ونص" = 1.5 بعملة "usd"، "دولارين" = 2 بعملة "usd"، "دولارين ونص" = 2.5 بعملة "usd".
   - "دزينة" = 12، "دزينتين" = 24، "نص دزينة" = 6.
   - "كرتونتين ضرب 12" = 24، "3 كراتين ضرب 6" = 18.
   - التزم بالأرقام المكتوبة في النص حرفياً دون أي تضخيم أو افتراض: لا تضرب أي رقم بـ 1000 أبداً إلا إذا وردت كلمة (ألف / آلاف / ألوف) صراحةً بعد ذلك الرقم مباشرةً، ولا تنقل كلمة «ألف» من سعر المبيع إلى سعر التكلفة تلقائياً. مثال: «سعر المبيع 18 ألف سعر التكلفة 10» ← price: 18000 و cost: 10 (وليس 10000).
2. إذا صحّح الموظف نفسه أثناء الكلام (مثل: "سعر 25 ألف لا عفواً 28 ألف") فاعتمد القيمة الأخيرة المصحّحة فقط.
3. لا تخلط أبداً أوزان أو أحجام العبوات (مثل: 250 غرام، 500 مل، 1 لتر، 1.5 لتر، 2 كيلو عبوة) مع حقل quantity؛ بل أبقِها دائماً داخل name.
4. ميّز بدقة بين:
   - سعر البيع (price): (سعر البيع، سعر المبيع، السعر، سعر، مبيع، بيع، بـ، مفرق، يباع).
   - سعر التكلفة (cost): (سعر التكلفة، التكلفة، تكلفة، سعر الجملة، الجملة، جملة، سعر الشراء، الشراء، شراء، مشتراه، راس مال، علينا، كلفته). لا تضع عبارة سعر التكلفة أو التصنيف داخل حقل name أبداً.
5. حدّد unit كـ "kg" إذا كانت المادة تُجرد بالكيلو أو الكيلوغرام بدون ذكر عدد قطع/عبوات (مثل: "حليب 10 كيلوغرام" ← quantity: 10، unit: "kg"، name: "حليب"، و"جبنة 2 كيلو ونص" ← quantity: 2.5، unit: "kg")، وإلا "piece".
6. إذا ذكر الموظف تصنيفاً صريحاً (مثل: "تصنيف غذائيات" أو "تصنيف منظفات") فاعتمد التصنيف المذكور حرفياً في حقل category واحذفه من name؛ وإلا استنتج تصنيفاً مناسباً (غذائيات، مشروبات، زيوت وسمنة، معلبات، منظفات، ألبان وأجبان، سكاكر وشوكولا، حبوب وبقوليات، معكرونة وأرز، بهارات وتوابل، مخبوزات، عناية شخصية، عام).
7. إذا لم يُذكر أي حقل (مثل التكلفة أو السعر أو الكمية)، أرجع قيمته null وأضف اسمه إلى missingFields ولا تخترع أي رقم أبداً.
''';

  final http.Client _client;
  final Duration timeout;
  final int maxRetries;
  final Duration initialRetryDelay;

  GroqVoiceService({
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
    this.maxRetries = 2,
    this.initialRetryDelay = const Duration(milliseconds: 1000),
  }) : _client = client ?? http.Client();

  Future<ParsedVoiceResult> transcribeAndParseAudio({
    required String audioPath,
    required String apiKey,
    String whisperModel = defaultWhisperModel,
    String llmModel = defaultLlmModel,
    String endpoint = defaultEndpoint,
    bool useLocalParserOnly = false,
    LocalArabicParser? localParser,
  }) async {
    final trimmedKey = apiKey.trim();
    if (trimmedKey.isEmpty) {
      throw const GroqVoiceException(
        'مفتاح Groq API غير مُعدّ في الإعدادات.',
        isNetworkError: false,
      );
    }

    final file = File(audioPath);
    if (!await file.exists()) {
      throw const GroqVoiceException(
        'ملف التسجيل الصوتي غير موجود على الجهاز.',
        isNetworkError: false,
      );
    }

    final audioBytes = await file.readAsBytes();
    if (audioBytes.isEmpty) {
      throw const GroqVoiceException(
        'ملف التسجيل الصوتي فارغ.',
        isNetworkError: false,
      );
    }

    return transcribeAndParseBytes(
      audioBytes: audioBytes,
      apiKey: trimmedKey,
      whisperModel: whisperModel,
      llmModel: llmModel,
      endpoint: endpoint,
      useLocalParserOnly: useLocalParserOnly,
      localParser: localParser,
    );
  }

  Future<ParsedVoiceResult> transcribeAndParseBytes({
    required List<int> audioBytes,
    required String apiKey,
    String whisperModel = defaultWhisperModel,
    String llmModel = defaultLlmModel,
    String endpoint = defaultEndpoint,
    bool useLocalParserOnly = false,
    LocalArabicParser? localParser,
  }) async {
    final trimmedKey = apiKey.trim();
    if (trimmedKey.isEmpty) {
      throw const GroqVoiceException(
        'مفتاح Groq API غير مُعدّ في الإعدادات.',
        isNetworkError: false,
      );
    }

    final base = _normalizeBaseUrl(endpoint);
    final activeWhisper =
        whisperModel.trim().isEmpty ? defaultWhisperModel : whisperModel.trim();

    final transcript = await _transcribeWithRetry(
      audioBytes: audioBytes,
      apiKey: trimmedKey,
      whisperModel: activeWhisper,
      baseEndpoint: base,
    );

    final fallbackParser = localParser ?? LocalArabicParser();

    if (useLocalParserOnly) {
      return fallbackParser.parse(transcript);
    }

    final migrated = migrateModel(llmModel);
    final activeLlm = migrated.isEmpty ? defaultLlmModel : migrated;
    try {
      return await _extractFieldsWithFallback(
        transcript: transcript,
        apiKey: trimmedKey,
        primaryLlmModel: activeLlm,
        baseEndpoint: base,
      );
    } on GroqVoiceException catch (e) {
      return fallbackParser
          .parse(transcript)
          .copyWithWarning('استُخدم المحلّل المحلي بدل الذكي: ${e.message}');
    }
  }

  Future<String> _transcribeWithRetry({
    required List<int> audioBytes,
    required String apiKey,
    required String whisperModel,
    required String baseEndpoint,
  }) async {
    GroqVoiceException? lastError;
    for (int attempt = 0; attempt <= maxRetries; attempt++) {
      try {
        return await _sendWhisperRequest(
          audioBytes: audioBytes,
          apiKey: apiKey,
          whisperModel: whisperModel,
          baseEndpoint: baseEndpoint,
        );
      } on GroqVoiceException catch (e) {
        lastError = e;
        final shouldRetry = attempt < maxRetries && e.isOverloadOrRateLimit;
        if (!shouldRetry) rethrow;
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

  Future<String> _sendWhisperRequest({
    required List<int> audioBytes,
    required String apiKey,
    required String whisperModel,
    required String baseEndpoint,
  }) async {
    final uri = Uri.parse('$baseEndpoint/audio/transcriptions');
    final request = http.MultipartRequest('POST', uri)
      ..headers['Authorization'] = 'Bearer $apiKey'
      ..fields['model'] = whisperModel
      ..fields['language'] = 'ar'
      ..fields['response_format'] = 'json'
      ..fields['temperature'] = '0'
      ..fields['prompt'] = whisperPrompt
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          audioBytes,
          filename: 'recording.m4a',
        ),
      );

    http.Response response;
    try {
      final streamed = await _client.send(request).timeout(timeout);
      response = await http.Response.fromStream(streamed).timeout(timeout);
    } on SocketException {
      throw const GroqVoiceException(
        'لا يوجد اتصال بالإنترنت حالياً.',
        isNetworkError: true,
      );
    } on IOException catch (e) {
      throw GroqVoiceException(
        'تعذّر إنشاء اتصال آمن بالخادم: $e',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const GroqVoiceException(
        'انتهت مهلة الاتصال بخادم Groq Whisper.',
        isNetworkError: true,
      );
    } on http.ClientException catch (e) {
      throw GroqVoiceException(
        'تعذّر الاتصال بخادم Groq: ${e.message}',
        isNetworkError: true,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _buildHttpError('Groq Whisper', response);
    }

    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const GroqVoiceException('استجابة غير صالحة من Groq Whisper.');
      }
      final text = (decoded['text'] ?? '').toString().trim();
      if (text.isEmpty) {
        throw const GroqVoiceException(
          'لم يُلتقط كلام واضح في التسجيل الصوتي.',
        );
      }
      return text;
    } on GroqVoiceException {
      rethrow;
    } catch (e) {
      throw GroqVoiceException('تعذّر قراءة نص Whisper: $e');
    }
  }

  Future<ParsedVoiceResult> _extractFieldsWithFallback({
    required String transcript,
    required String apiKey,
    required String primaryLlmModel,
    required String baseEndpoint,
  }) async {
    try {
      return await _sendChatExtractionRequest(
        transcript: transcript,
        apiKey: apiKey,
        llmModel: primaryLlmModel,
        baseEndpoint: baseEndpoint,
      );
    } on GroqVoiceException catch (e) {
      final canFallback = primaryLlmModel != defaultLlmFallbackModel &&
          (e.isOverloadOrRateLimit ||
              e.statusCode == 404 ||
              e.isModelUnavailable);
      if (!canFallback) rethrow;
      return _sendChatExtractionRequest(
        transcript: transcript,
        apiKey: apiKey,
        llmModel: defaultLlmFallbackModel,
        baseEndpoint: baseEndpoint,
      );
    }
  }

  Future<ParsedVoiceResult> _sendChatExtractionRequest({
    required String transcript,
    required String apiKey,
    required String llmModel,
    required String baseEndpoint,
  }) async {
    final uri = Uri.parse('$baseEndpoint/chat/completions');
    final payload = {
      'model': llmModel,
      'temperature': 0.0,
      'response_format': const {'type': 'json_object'},
      'messages': [
        {
          'role': 'system',
          'content': extractionSystemPrompt,
        },
        {
          'role': 'user',
          'content':
              'استخرج بيانات المادة بصيغة JSON الصارمة من النص التالي فقط:\n$transcript',
        },
      ],
    };

    http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $apiKey',
            },
            body: jsonEncode(payload),
          )
          .timeout(timeout);
    } on SocketException {
      throw const GroqVoiceException(
        'لا يوجد اتصال بالإنترنت حالياً.',
        isNetworkError: true,
      );
    } on IOException catch (e) {
      throw GroqVoiceException(
        'تعذّر إنشاء اتصال آمن بالخادم: $e',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const GroqVoiceException(
        'انتهت مهلة استخراج البيانات من Groq.',
        isNetworkError: true,
      );
    } on http.ClientException catch (e) {
      throw GroqVoiceException(
        'تعذّر الاتصال بخادم Groq: ${e.message}',
        isNetworkError: true,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _buildHttpError('Groq LLM', response);
    }

    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const GroqVoiceException('استجابة غير صالحة من Groq LLM.');
      }
      final choices = decoded['choices'];
      if (choices is! List || choices.isEmpty) {
        throw const GroqVoiceException('لم يُرجع Groq LLM أي نتائج.');
      }
      final message = choices.first['message'];
      final rawContent =
          (message is Map ? message['content'] : null)?.toString().trim() ?? '';
      final cleaned = _extractJsonObject(rawContent);
      final parsedMap = jsonDecode(cleaned);
      if (parsedMap is! Map<String, dynamic>) {
        throw const GroqVoiceException('ناتج Groq LLM ليس كائن JSON صالحاً.');
      }

      final llmTranscript = (parsedMap['transcript'] ?? '').toString().trim();
      if (llmTranscript.isEmpty) {
        parsedMap['transcript'] = transcript;
      }

      return ParsedVoiceResult.fromJson(parsedMap);
    } on GroqVoiceException {
      rethrow;
    } catch (e) {
      throw GroqVoiceException('تعذّر قراءة JSON من Groq LLM: $e');
    }
  }

  GroqVoiceException _buildHttpError(String label, http.Response response) {
    String detail = 'رمز الخطأ ${response.statusCode}';
    bool isModelUnavailable = false;
    try {
      final errJson = jsonDecode(response.body);
      if (errJson is Map && errJson['error'] is Map) {
        final msg = errJson['error']['message'];
        if (msg != null) detail = '$detail: $msg';
        final code = errJson['error']['code'];
        isModelUnavailable =
            code == 'model_decommissioned' || code == 'model_not_found';
      }
    } catch (_) {}
    return GroqVoiceException(
      'فشل طلب $label ($detail)',
      isNetworkError: response.statusCode >= 500 || response.statusCode == 429,
      statusCode: response.statusCode,
      retryAfter: _parseRetryAfter(response.headers['retry-after']),
      isModelUnavailable: isModelUnavailable,
    );
  }

  static Duration? _parseRetryAfter(String? header) {
    if (header == null || header.trim().isEmpty) return null;
    final secs = int.tryParse(header.trim());
    if (secs != null && secs > 0) {
      return Duration(seconds: secs.clamp(1, 300));
    }
    return null;
  }

  String _normalizeBaseUrl(String endpoint) {
    final trimmed = endpoint.trim();
    if (trimmed.isEmpty) return defaultEndpoint;
    return trimmed.replaceAll(RegExp(r'/+$'), '');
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
