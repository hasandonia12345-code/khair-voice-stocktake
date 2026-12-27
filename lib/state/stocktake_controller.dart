import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/stocktake_db.dart';
import '../models/parsed_voice_result.dart';
import '../models/stocktake_item.dart';
import '../models/zone.dart';
import '../services/beep_service.dart';
import '../services/gemini_voice_service.dart';
import '../services/groq_voice_service.dart';
import '../services/khair_exporter.dart';
import '../services/local_arabic_parser.dart';

enum VoiceAiProvider {
  groqSmart('groq_smart'),
  groqLocal('groq_local'),
  gemini('gemini');

  final String prefValue;
  const VoiceAiProvider(this.prefValue);

  static VoiceAiProvider fromPref(String? value) {
    switch (value) {
      case 'groq_smart':
        return VoiceAiProvider.groqSmart;
      case 'groq_local':
        return VoiceAiProvider.groqLocal;
      case 'gemini':
      default:
        return VoiceAiProvider.gemini;
    }
  }
}

class QueueProcessReport {
  final int total;
  final int succeeded;
  final int failed;
  final String? lastError;

  const QueueProcessReport({
    required this.total,
    required this.succeeded,
    required this.failed,
    this.lastError,
  });
}

class StocktakeController extends ChangeNotifier {
  static const _kAiProvider = 'voice_ai_provider';
  static const _kApiKey = 'gemini_api_key';
  static const _kModel = 'gemini_model';
  static const _kFallbackModel = 'gemini_fallback_model';
  static const _kEndpoint = 'gemini_endpoint';
  static const _kGroqApiKey = 'groq_api_key';
  static const _kGroqWhisperModel = 'groq_whisper_model';
  static const _kGroqLlmModel = 'groq_llm_model';
  static const _kGroqEndpoint = 'groq_endpoint';
  static const _kExchangeRate = 'exchange_rate';
  static const _kAutoSave = 'auto_save_on_next_scan';
  static const _kSoundEnabled = 'sound_enabled';
  static const _kBackgroundVoiceUpload = 'background_voice_upload';

  final StocktakeDb db;
  final GeminiVoiceService geminiService;
  final GroqVoiceService groqService;
  final LocalArabicParser localParser;
  final KhairExporter exporter;
  final BeepService beepService;

  StocktakeController({
    StocktakeDb? db,
    GeminiVoiceService? geminiService,
    GroqVoiceService? groqService,
    LocalArabicParser? localParser,
    KhairExporter? exporter,
    BeepService? beepService,
  })  : db = db ?? StocktakeDb(),
        geminiService = geminiService ?? GeminiVoiceService(),
        groqService = groqService ?? GroqVoiceService(),
        localParser = localParser ?? LocalArabicParser(),
        exporter = exporter ?? KhairExporter(),
        beepService = beepService ?? BeepService();

  bool _disposed = false;

  bool _initialized = false;
  bool get initialized => _initialized;

  VoiceAiProvider _aiProvider = VoiceAiProvider.gemini;
  VoiceAiProvider get aiProvider => _aiProvider;

  String _geminiApiKey = '';
  String get geminiApiKey => _geminiApiKey;

  String _geminiModel = GeminiVoiceService.defaultModel;
  String get geminiModel => _geminiModel;

  String _geminiFallbackModel = GeminiVoiceService.defaultFallbackModel;
  String get geminiFallbackModel => _geminiFallbackModel;

  String _geminiEndpoint = GeminiVoiceService.defaultEndpoint;
  String get geminiEndpoint => _geminiEndpoint;

  String _groqApiKey = '';
  String get groqApiKey => _groqApiKey;

  String _groqWhisperModel = GroqVoiceService.defaultWhisperModel;
  String get groqWhisperModel => _groqWhisperModel;

  String _groqLlmModel = GroqVoiceService.defaultLlmModel;
  String get groqLlmModel => _groqLlmModel;

  String _groqEndpoint = GroqVoiceService.defaultEndpoint;
  String get groqEndpoint => _groqEndpoint;

  double _exchangeRate = 15000;
  double get exchangeRate => _exchangeRate;

  bool _autoSaveOnNextScan = true;
  bool get autoSaveOnNextScan => _autoSaveOnNextScan;

  bool _soundEnabled = true;
  bool get soundEnabled => _soundEnabled;

  bool _backgroundVoiceUpload = true;
  bool get backgroundVoiceUpload => _backgroundVoiceUpload;

  bool get hasActiveAiKey {
    switch (_aiProvider) {
      case VoiceAiProvider.gemini:
        return _geminiApiKey.trim().isNotEmpty;
      case VoiceAiProvider.groqSmart:
      case VoiceAiProvider.groqLocal:
        return _groqApiKey.trim().isNotEmpty;
    }
  }

  String get activeProviderLabel {
    switch (_aiProvider) {
      case VoiceAiProvider.groqSmart:
        return 'Groq (Whisper + Llama)';
      case VoiceAiProvider.groqLocal:
        return 'Groq Whisper + محلي';
      case VoiceAiProvider.gemini:
        return _geminiModel;
    }
  }

  List<ZoneSummary> _zoneSummaries = const [];
  List<ZoneSummary> get zoneSummaries => _zoneSummaries;

  List<StocktakeItem> _queueItems = const [];
  List<StocktakeItem> get queueItems => _queueItems;

  int get pendingAudioCount => _queueItems
      .where((i) => i.status == StocktakeItemStatus.pendingAudio)
      .length;

  int get parsedReadyCount => _queueItems
      .where((i) => i.status == StocktakeItemStatus.parsed)
      .length;

  int get totalReviewQueueCount => _queueItems.length;

  bool _isProcessingQueue = false;
  bool get isProcessingQueue => _isProcessingQueue;

  int _queueProcessedCount = 0;
  int get queueProcessedCount => _queueProcessedCount;

  int _queueTotalCount = 0;
  int get queueTotalCount => _queueTotalCount;

  // Non-blocking background voice processing queue
  final List<String> _backgroundQueueIds = [];
  String? _activeBackgroundItemId;
  Future<void>? _backgroundWorkerFuture;
  String? _lastBackgroundError;

  bool get isBackgroundUploading =>
      _activeBackgroundItemId != null || _backgroundQueueIds.isNotEmpty;

  int get backgroundInFlightCount =>
      _backgroundQueueIds.length + (_activeBackgroundItemId != null ? 1 : 0);

  String? get lastBackgroundError => _lastBackgroundError;

  bool isItemUploadingInBackground(String itemId) {
    return _activeBackgroundItemId == itemId ||
        _backgroundQueueIds.contains(itemId);
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> init({bool loadPreferences = true}) async {
    if (loadPreferences) {
      final prefs = await SharedPreferences.getInstance();
      _aiProvider = VoiceAiProvider.fromPref(prefs.getString(_kAiProvider));
      _geminiApiKey = prefs.getString(_kApiKey) ?? '';
      _geminiModel =
          prefs.getString(_kModel) ?? GeminiVoiceService.defaultModel;
      _geminiFallbackModel = prefs.getString(_kFallbackModel) ??
          GeminiVoiceService.defaultFallbackModel;
      _geminiEndpoint =
          prefs.getString(_kEndpoint) ?? GeminiVoiceService.defaultEndpoint;
      _groqApiKey = prefs.getString(_kGroqApiKey) ?? '';
      _groqWhisperModel = prefs.getString(_kGroqWhisperModel) ??
          GroqVoiceService.defaultWhisperModel;
      _groqLlmModel =
          prefs.getString(_kGroqLlmModel) ?? GroqVoiceService.defaultLlmModel;
      _groqEndpoint =
          prefs.getString(_kGroqEndpoint) ?? GroqVoiceService.defaultEndpoint;
      _exchangeRate = prefs.getDouble(_kExchangeRate) ?? 15000;
      _autoSaveOnNextScan = prefs.getBool(_kAutoSave) ?? true;
      _soundEnabled = prefs.getBool(_kSoundEnabled) ?? true;
      _backgroundVoiceUpload = prefs.getBool(_kBackgroundVoiceUpload) ?? true;
      beepService.soundEnabled = _soundEnabled;
    }

    await refreshOverview();
    _initialized = true;
    _safeNotify();
  }

  Future<void> refreshOverview() async {
    _zoneSummaries = await db.getZoneSummaries();
    _queueItems = await db.getQueueItems();
    _safeNotify();
  }

  Future<void> updateSettings({
    VoiceAiProvider? aiProvider,
    String? geminiApiKey,
    String? geminiModel,
    String? geminiFallbackModel,
    String? geminiEndpoint,
    String? groqApiKey,
    String? groqWhisperModel,
    String? groqLlmModel,
    String? groqEndpoint,
    double? exchangeRate,
    bool? autoSaveOnNextScan,
    bool? soundEnabled,
    bool? backgroundVoiceUpload,
    bool persist = true,
  }) async {
    if (aiProvider != null) _aiProvider = aiProvider;
    if (geminiApiKey != null) _geminiApiKey = geminiApiKey.trim();
    if (geminiModel != null) {
      _geminiModel = geminiModel.trim().isEmpty
          ? GeminiVoiceService.defaultModel
          : geminiModel.trim();
    }
    if (geminiFallbackModel != null) {
      _geminiFallbackModel = geminiFallbackModel.trim();
    }
    if (geminiEndpoint != null) {
      _geminiEndpoint = geminiEndpoint.trim().isEmpty
          ? GeminiVoiceService.defaultEndpoint
          : geminiEndpoint.trim();
    }
    if (groqApiKey != null) _groqApiKey = groqApiKey.trim();
    if (groqWhisperModel != null) {
      _groqWhisperModel = groqWhisperModel.trim().isEmpty
          ? GroqVoiceService.defaultWhisperModel
          : groqWhisperModel.trim();
    }
    if (groqLlmModel != null) {
      _groqLlmModel = groqLlmModel.trim().isEmpty
          ? GroqVoiceService.defaultLlmModel
          : groqLlmModel.trim();
    }
    if (groqEndpoint != null) {
      _groqEndpoint = groqEndpoint.trim().isEmpty
          ? GroqVoiceService.defaultEndpoint
          : groqEndpoint.trim();
    }
    if (exchangeRate != null && exchangeRate > 0) {
      _exchangeRate = exchangeRate;
    }
    if (autoSaveOnNextScan != null) {
      _autoSaveOnNextScan = autoSaveOnNextScan;
    }
    if (soundEnabled != null) {
      _soundEnabled = soundEnabled;
      beepService.soundEnabled = soundEnabled;
    }
    if (backgroundVoiceUpload != null) {
      _backgroundVoiceUpload = backgroundVoiceUpload;
    }

    if (persist) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kAiProvider, _aiProvider.prefValue);
      await prefs.setString(_kApiKey, _geminiApiKey);
      await prefs.setString(_kModel, _geminiModel);
      await prefs.setString(_kFallbackModel, _geminiFallbackModel);
      await prefs.setString(_kEndpoint, _geminiEndpoint);
      await prefs.setString(_kGroqApiKey, _groqApiKey);
      await prefs.setString(_kGroqWhisperModel, _groqWhisperModel);
      await prefs.setString(_kGroqLlmModel, _groqLlmModel);
      await prefs.setString(_kGroqEndpoint, _groqEndpoint);
      await prefs.setDouble(_kExchangeRate, _exchangeRate);
      await prefs.setBool(_kAutoSave, _autoSaveOnNextScan);
      await prefs.setBool(_kSoundEnabled, _soundEnabled);
      await prefs.setBool(_kBackgroundVoiceUpload, _backgroundVoiceUpload);
    }
    _safeNotify();
  }

  Future<ParsedVoiceResult> _transcribeAudioPath(
    String audioPath, {
    bool allowFallback = true,
  }) async {
    switch (_aiProvider) {
      case VoiceAiProvider.groqSmart:
        return groqService.transcribeAndParseAudio(
          audioPath: audioPath,
          apiKey: _groqApiKey,
          whisperModel: _groqWhisperModel,
          llmModel: _groqLlmModel,
          endpoint: _groqEndpoint,
          useLocalParserOnly: false,
          localParser: localParser,
        );
      case VoiceAiProvider.groqLocal:
        return groqService.transcribeAndParseAudio(
          audioPath: audioPath,
          apiKey: _groqApiKey,
          whisperModel: _groqWhisperModel,
          llmModel: _groqLlmModel,
          endpoint: _groqEndpoint,
          useLocalParserOnly: true,
          localParser: localParser,
        );
      case VoiceAiProvider.gemini:
        return geminiService.transcribeAndParseAudio(
          audioPath: audioPath,
          apiKey: _geminiApiKey,
          model: _geminiModel,
          fallbackModel: allowFallback ? _geminiFallbackModel : null,
          endpoint: _geminiEndpoint,
        );
    }
  }

  // Zones
  Future<Zone> createZone(String name) async {
    final now = DateTime.now().toUtc();
    final zone = Zone(
      id: 'zone_${now.microsecondsSinceEpoch}',
      name: name.trim(),
      createdAt: now,
    );
    await db.insertZone(zone);
    await refreshOverview();
    return zone;
  }

  Future<void> renameZone(String zoneId, String newName) async {
    await db.updateZoneName(zoneId, newName.trim());
    await refreshOverview();
  }

  Future<void> deleteZone(String zoneId) async {
    final zoneItems = await db.getItemsByZone(zoneId);
    for (final item in zoneItems) {
      _backgroundQueueIds.remove(item.id);
      await _deleteAudioFileSilently(item.audioPath);
    }
    await db.deleteZone(zoneId);
    await refreshOverview();
  }

  String zoneNameById(String zoneId) {
    for (final s in _zoneSummaries) {
      if (s.zone.id == zoneId) return s.zone.name;
    }
    return 'قسم غير معروف';
  }

  // Items
  Future<List<StocktakeItem>> getItemsByZone(String zoneId) {
    return db.getItemsByZone(zoneId);
  }

  Future<List<StocktakeItem>> getAllItems() {
    return db.getAllItems();
  }

  Future<List<StocktakeItem>> findByBarcode(String barcode) {
    return db.findByBarcode(barcode);
  }

  Future<StocktakeItem> saveItem(StocktakeItem item) async {
    final updated = item.copyWith(
      status: StocktakeItemStatus.saved,
      updatedAt: DateTime.now().toUtc(),
    );
    await db.upsertItem(updated);
    await refreshOverview();
    return updated;
  }

  Future<int> saveAllReadyParsedItems() async {
    final ready = _queueItems
        .where(
          (i) =>
              i.status == StocktakeItemStatus.parsed &&
              i.isCompleteForAutoSave,
        )
        .toList();
    int savedCount = 0;
    for (final item in ready) {
      final updated = item.copyWith(
        status: StocktakeItemStatus.saved,
        updatedAt: DateTime.now().toUtc(),
      );
      await db.upsertItem(updated);
      savedCount++;
    }
    if (savedCount > 0) {
      await refreshOverview();
    }
    return savedCount;
  }

  Future<StocktakeItem> incrementItemQuantity(
    StocktakeItem item,
    double delta,
  ) async {
    final updated = item.copyWith(
      quantity: item.quantity + delta,
      updatedAt: DateTime.now().toUtc(),
    );
    await db.upsertItem(updated);
    await refreshOverview();
    return updated;
  }

  Future<void> deleteItem(String itemId) async {
    _backgroundQueueIds.remove(itemId);
    final existing = await db.getItemById(itemId);
    await db.deleteItem(itemId);
    await _deleteAudioFileSilently(existing?.audioPath);
    await refreshOverview();
  }

  /// Saves a recorded audio clip immediately as `pending_audio` in SQLite.
  /// Preserves existing item fields if re-recording an existing item so no prior
  /// manual edits are lost if the device goes offline.
  Future<StocktakeItem> enqueuePendingAudio({
    required String zoneId,
    required String barcode,
    required String audioPath,
    String? existingItemId,
  }) async {
    final now = DateTime.now().toUtc();
    final existing =
        existingItemId != null ? await db.getItemById(existingItemId) : null;

    if (existing != null &&
        existing.audioPath != null &&
        existing.audioPath != audioPath) {
      await _deleteAudioFileSilently(existing.audioPath);
    }

    final StocktakeItem item;
    if (existing != null) {
      item = existing.copyWith(
        zoneId: zoneId,
        barcode: barcode.trim(),
        audioPath: audioPath,
        status: StocktakeItemStatus.pendingAudio,
        updatedAt: now,
      );
    } else {
      item = StocktakeItem(
        id: existingItemId ?? 'item_${now.microsecondsSinceEpoch}',
        zoneId: zoneId,
        barcode: barcode.trim(),
        audioPath: audioPath,
        status: StocktakeItemStatus.pendingAudio,
        missingFields: const ['name', 'price', 'cost', 'quantity'],
        createdAt: now,
        updatedAt: now,
      );
    }

    await db.upsertItem(item);
    await refreshOverview();
    return item;
  }

  /// Fire-and-forget: saves audio immediately to SQLite and triggers non-blocking
  /// background transcription so the user can scan the next item right away.
  Future<StocktakeItem> enqueueAndProcessInBackground({
    required String zoneId,
    required String barcode,
    required String audioPath,
    String? existingItemId,
  }) async {
    final queued = await enqueuePendingAudio(
      zoneId: zoneId,
      barcode: barcode,
      audioPath: audioPath,
      existingItemId: existingItemId,
    );

    if (hasActiveAiKey) {
      if (!_backgroundQueueIds.contains(queued.id) &&
          _activeBackgroundItemId != queued.id) {
        _backgroundQueueIds.add(queued.id);
      }
      _startBackgroundWorker();
    }

    return queued;
  }

  void _startBackgroundWorker() {
    if (_backgroundWorkerFuture != null) {
      _safeNotify();
      return;
    }
    _backgroundWorkerFuture = _drainBackgroundQueue().whenComplete(() {
      _backgroundWorkerFuture = null;
      _activeBackgroundItemId = null;
      _safeNotify();
    });
  }

  Future<void> _drainBackgroundQueue() async {
    while (_backgroundQueueIds.isNotEmpty && !_disposed) {
      final itemId = _backgroundQueueIds.removeAt(0);
      _activeBackgroundItemId = itemId;
      _safeNotify();

      if (!hasActiveAiKey) {
        _activeBackgroundItemId = null;
        _backgroundQueueIds.clear();
        break;
      }

      final current = await db.getItemById(itemId);
      if (current == null ||
          current.status != StocktakeItemStatus.pendingAudio ||
          current.audioPath == null ||
          current.audioPath!.isEmpty) {
        continue;
      }

      try {
        final parsed = await _transcribeAudioPath(
          current.audioPath!,
          allowFallback: true,
        );
        if (_disposed) break;
        final latest = await db.getItemById(itemId);
        if (latest != null && latest.status != StocktakeItemStatus.saved) {
          await applyParsedResult(
            latest,
            parsed,
            targetStatus: StocktakeItemStatus.parsed,
          );
          _lastBackgroundError = null;
        }
      } on GeminiVoiceException catch (e) {
        _lastBackgroundError = e.message;
      }
      if (_backgroundQueueIds.isNotEmpty && !_disposed) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    }
    _activeBackgroundItemId = null;
    if (!_disposed) {
      await refreshOverview();
    }
  }

  /// Awaits completion of any in-flight background transcriptions.
  Future<void> waitForBackgroundTasks() async {
    final future = _backgroundWorkerFuture;
    if (future != null) {
      await future;
    }
  }

  /// Processes a single audio recording synchronously via the active AI provider.
  /// If API key is missing or network fails, keeps it as `pending_audio` in SQLite.
  Future<StocktakeItem> processAudioOrQueue({
    required String zoneId,
    required String barcode,
    required String audioPath,
    String? existingItemId,
  }) async {
    final queued = await enqueuePendingAudio(
      zoneId: zoneId,
      barcode: barcode,
      audioPath: audioPath,
      existingItemId: existingItemId,
    );

    if (!hasActiveAiKey) {
      return queued;
    }

    try {
      final parsed = await _transcribeAudioPath(
        audioPath,
        allowFallback: true,
      );
      return await applyParsedResult(queued, parsed);
    } on GeminiVoiceException {
      return queued;
    }
  }

  Future<StocktakeItem> applyParsedResult(
    StocktakeItem item,
    ParsedVoiceResult parsed, {
    StocktakeItemStatus targetStatus = StocktakeItemStatus.parsed,
    bool overwriteExisting = false,
  }) async {
    final updated = item.copyWith(
      name: overwriteExisting ? (parsed.name ?? '') : (parsed.name ?? item.name),
      quantity: overwriteExisting
          ? (parsed.quantity ?? 1)
          : (parsed.quantity ?? item.quantity),
      unit: parsed.unit,
      rawPrice: overwriteExisting ? parsed.price : (parsed.price ?? item.rawPrice),
      clearRawPrice: overwriteExisting && parsed.price == null,
      priceCurrency: overwriteExisting
          ? parsed.priceCurrency
          : (parsed.price != null ? parsed.priceCurrency : item.priceCurrency),
      rawCost: overwriteExisting ? parsed.cost : (parsed.cost ?? item.rawCost),
      clearRawCost: overwriteExisting && parsed.cost == null,
      costCurrency: overwriteExisting
          ? parsed.costCurrency
          : (parsed.cost != null ? parsed.costCurrency : item.costCurrency),
      category: parsed.category,
      transcript: parsed.transcript,
      confidence: parsed.confidence,
      missingFields: parsed.missingFields,
      status: targetStatus,
      updatedAt: DateTime.now().toUtc(),
    );
    await db.upsertItem(updated);
    await refreshOverview();
    return updated;
  }

  /// Re-runs transcription on a single item using the active AI provider,
  /// wiping stale values from earlier faulty transcriptions.
  Future<StocktakeItem> retranscribeSingleItem(
    StocktakeItem item, {
    bool allowFallback = false,
  }) async {
    final audioPath = item.audioPath;
    if (audioPath == null || audioPath.isEmpty) {
      throw const GeminiVoiceException('لا يوجد ملف صوتي محفوظ لهذه المادة.');
    }
    final parsed = await _transcribeAudioPath(
      audioPath,
      allowFallback: allowFallback,
    );
    return applyParsedResult(
      item,
      parsed,
      targetStatus: StocktakeItemStatus.parsed,
      overwriteExisting: true,
    );
  }

  /// Batch processes all `pending_audio` items sequentially via the active AI provider.
  Future<QueueProcessReport> processAllPendingAudio() async {
    if (_isProcessingQueue) {
      return const QueueProcessReport(total: 0, succeeded: 0, failed: 0);
    }

    await waitForBackgroundTasks();

    final pending = await db.getPendingAudioItems();
    if (pending.isEmpty) {
      return const QueueProcessReport(total: 0, succeeded: 0, failed: 0);
    }

    _isProcessingQueue = true;
    _queueTotalCount = pending.length;
    _queueProcessedCount = 0;
    _safeNotify();

    int succeeded = 0;
    int failed = 0;
    String? lastError;

    try {
      for (final item in pending) {
        if (_disposed) break;
        final audioPath = item.audioPath;
        if (audioPath == null || audioPath.isEmpty) {
          failed++;
          lastError = 'مسار الصوت مفقود للمادة ${item.barcode}';
        } else {
          try {
            final parsed = await _transcribeAudioPath(
              audioPath,
              allowFallback: true,
            );
            await applyParsedResult(
              item,
              parsed,
              targetStatus: StocktakeItemStatus.parsed,
            );
            succeeded++;
          } on GeminiVoiceException catch (e) {
            failed++;
            lastError = e.message;
          }
        }
        _queueProcessedCount++;
        _safeNotify();
      }
    } finally {
      _isProcessingQueue = false;
      if (!_disposed) {
        await refreshOverview();
      }
    }

    return QueueProcessReport(
      total: pending.length,
      succeeded: succeeded,
      failed: failed,
      lastError: lastError,
    );
  }

  Future<int> countExportableForAll({bool savedOnly = true}) async {
    final items = await db.getAllItems();
    return exporter.filterExportable(items, savedOnly: savedOnly).length;
  }

  Future<int> countExportableForZone(
    String zoneId, {
    bool savedOnly = true,
  }) async {
    final items = await db.getItemsByZone(zoneId);
    return exporter.filterExportable(items, savedOnly: savedOnly).length;
  }

  Future<KhairExportResult> exportAllZonesAndShare({
    bool savedOnly = true,
  }) async {
    final items = await db.getAllItems();
    return exporter.exportAndShareWithCount(
      items: items,
      exchangeRate: _exchangeRate,
      mergeDuplicateBarcodes: true,
      savedOnly: savedOnly,
    );
  }

  Future<KhairExportResult> exportSingleZoneAndShare(
    Zone zone, {
    bool savedOnly = true,
  }) async {
    final items = await db.getItemsByZone(zone.id);
    return exporter.exportAndShareWithCount(
      items: items,
      exchangeRate: _exchangeRate,
      mergeDuplicateBarcodes: true,
      savedOnly: savedOnly,
      zoneSuffix: zone.name,
    );
  }

  Future<void> clearAllStocktakeData() async {
    _backgroundQueueIds.clear();
    final allItems = await db.getAllItems();
    for (final item in allItems) {
      await _deleteAudioFileSilently(item.audioPath);
    }
    await db.clearAllData();
    await refreshOverview();
  }

  Future<void> _deleteAudioFileSilently(String? path) async {
    if (path == null || path.trim().isEmpty) return;
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _backgroundQueueIds.clear();
    beepService.dispose();
    super.dispose();
  }
}
