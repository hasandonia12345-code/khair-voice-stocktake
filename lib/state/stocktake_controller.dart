import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/stocktake_db.dart';
import '../models/parsed_voice_result.dart';
import '../models/stocktake_item.dart';
import '../models/zone.dart';
import '../services/beep_service.dart';
import '../services/gemini_voice_service.dart';
import '../services/khair_exporter.dart';
import '../services/local_arabic_parser.dart';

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
  static const _kApiKey = 'gemini_api_key';
  static const _kModel = 'gemini_model';
  static const _kEndpoint = 'gemini_endpoint';
  static const _kExchangeRate = 'exchange_rate';
  static const _kAutoSave = 'auto_save_on_next_scan';
  static const _kSoundEnabled = 'sound_enabled';
  static const _kBackgroundVoiceUpload = 'background_voice_upload';

  final StocktakeDb db;
  final GeminiVoiceService geminiService;
  final LocalArabicParser localParser;
  final KhairExporter exporter;
  final BeepService beepService;

  StocktakeController({
    StocktakeDb? db,
    GeminiVoiceService? geminiService,
    LocalArabicParser? localParser,
    KhairExporter? exporter,
    BeepService? beepService,
  })  : db = db ?? StocktakeDb(),
        geminiService = geminiService ?? GeminiVoiceService(),
        localParser = localParser ?? LocalArabicParser(),
        exporter = exporter ?? KhairExporter(),
        beepService = beepService ?? BeepService();

  bool _disposed = false;

  bool _initialized = false;
  bool get initialized => _initialized;

  String _geminiApiKey = '';
  String get geminiApiKey => _geminiApiKey;

  String _geminiModel = GeminiVoiceService.defaultModel;
  String get geminiModel => _geminiModel;

  String _geminiEndpoint = GeminiVoiceService.defaultEndpoint;
  String get geminiEndpoint => _geminiEndpoint;

  double _exchangeRate = 15000;
  double get exchangeRate => _exchangeRate;

  bool _autoSaveOnNextScan = true;
  bool get autoSaveOnNextScan => _autoSaveOnNextScan;

  bool _soundEnabled = true;
  bool get soundEnabled => _soundEnabled;

  bool _backgroundVoiceUpload = true;
  bool get backgroundVoiceUpload => _backgroundVoiceUpload;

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
      _geminiApiKey = prefs.getString(_kApiKey) ?? '';
      _geminiModel =
          prefs.getString(_kModel) ?? GeminiVoiceService.defaultModel;
      _geminiEndpoint =
          prefs.getString(_kEndpoint) ?? GeminiVoiceService.defaultEndpoint;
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
    String? geminiApiKey,
    String? geminiModel,
    String? geminiEndpoint,
    double? exchangeRate,
    bool? autoSaveOnNextScan,
    bool? soundEnabled,
    bool? backgroundVoiceUpload,
    bool persist = true,
  }) async {
    if (geminiApiKey != null) _geminiApiKey = geminiApiKey.trim();
    if (geminiModel != null) {
      _geminiModel = geminiModel.trim().isEmpty
          ? GeminiVoiceService.defaultModel
          : geminiModel.trim();
    }
    if (geminiEndpoint != null) {
      _geminiEndpoint = geminiEndpoint.trim().isEmpty
          ? GeminiVoiceService.defaultEndpoint
          : geminiEndpoint.trim();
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
      await prefs.setString(_kApiKey, _geminiApiKey);
      await prefs.setString(_kModel, _geminiModel);
      await prefs.setString(_kEndpoint, _geminiEndpoint);
      await prefs.setDouble(_kExchangeRate, _exchangeRate);
      await prefs.setBool(_kAutoSave, _autoSaveOnNextScan);
      await prefs.setBool(_kSoundEnabled, _soundEnabled);
      await prefs.setBool(_kBackgroundVoiceUpload, _backgroundVoiceUpload);
    }
    _safeNotify();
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
    await db.deleteItem(itemId);
    await refreshOverview();
  }

  /// Saves a recorded audio clip immediately as `pending_audio` in SQLite.
  Future<StocktakeItem> enqueuePendingAudio({
    required String zoneId,
    required String barcode,
    required String audioPath,
    String? existingItemId,
  }) async {
    final now = DateTime.now().toUtc();
    final item = StocktakeItem(
      id: existingItemId ?? 'item_${now.microsecondsSinceEpoch}',
      zoneId: zoneId,
      barcode: barcode.trim(),
      audioPath: audioPath,
      status: StocktakeItemStatus.pendingAudio,
      missingFields: const ['name', 'price', 'cost', 'quantity'],
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertItem(item);
    await refreshOverview();
    return item;
  }

  /// Fire-and-forget: saves audio immediately to SQLite and triggers non-blocking
  /// background Gemini transcription so the user can scan the next item right away.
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

    if (_geminiApiKey.trim().isNotEmpty) {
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

      if (_geminiApiKey.trim().isEmpty) {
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
        final parsed = await geminiService.transcribeAndParseAudio(
          audioPath: current.audioPath!,
          apiKey: _geminiApiKey,
          model: _geminiModel,
          endpoint: _geminiEndpoint,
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

  /// Processes a single audio recording synchronously via Gemini Flash API.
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

    if (_geminiApiKey.trim().isEmpty) {
      return queued;
    }

    try {
      final parsed = await geminiService.transcribeAndParseAudio(
        audioPath: audioPath,
        apiKey: _geminiApiKey,
        model: _geminiModel,
        endpoint: _geminiEndpoint,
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
  }) async {
    final updated = item.copyWith(
      name: parsed.name ?? item.name,
      quantity: parsed.quantity ?? item.quantity,
      unit: parsed.unit,
      rawPrice: parsed.price ?? item.rawPrice,
      priceCurrency:
          parsed.price != null ? parsed.priceCurrency : item.priceCurrency,
      rawCost: parsed.cost ?? item.rawCost,
      costCurrency:
          parsed.cost != null ? parsed.costCurrency : item.costCurrency,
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

  /// Batch processes all `pending_audio` items sequentially via Gemini Flash API.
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
            final parsed = await geminiService.transcribeAndParseAudio(
              audioPath: audioPath,
              apiKey: _geminiApiKey,
              model: _geminiModel,
              endpoint: _geminiEndpoint,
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

  Future<File> exportAllZonesAndShare() async {
    final items = await db.getAllItems();
    return exporter.exportAndShare(
      items: items,
      exchangeRate: _exchangeRate,
      mergeDuplicateBarcodes: true,
    );
  }

  Future<File> exportSingleZoneAndShare(Zone zone) async {
    final items = await db.getItemsByZone(zone.id);
    return exporter.exportAndShare(
      items: items,
      exchangeRate: _exchangeRate,
      mergeDuplicateBarcodes: true,
      zoneSuffix: zone.name,
    );
  }

  Future<void> clearAllStocktakeData() async {
    _backgroundQueueIds.clear();
    await db.clearAllData();
    await refreshOverview();
  }

  @override
  void dispose() {
    _disposed = true;
    _backgroundQueueIds.clear();
    beepService.dispose();
    super.dispose();
  }
}
