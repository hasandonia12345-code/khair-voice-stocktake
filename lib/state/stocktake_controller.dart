import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/stocktake_db.dart';
import '../models/audit_log_entry.dart';
import '../models/catalog_product.dart';
import '../models/parsed_voice_result.dart';
import '../models/stocktake_item.dart';
import '../models/zone.dart';
import '../services/backup_service.dart';
import '../services/barcode_utils.dart';
import '../services/beep_service.dart';
import '../services/gemini_voice_service.dart';
import '../services/groq_voice_service.dart';
import '../services/id_generator.dart';
import '../services/item_validator.dart';
import '../services/khair_exporter.dart';
import '../services/local_arabic_parser.dart';
import '../services/secret_store.dart';
import '../services/storage_manager_service.dart';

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

class ActiveFormDraft {
  final String zoneId;
  final String itemId;
  final bool isPersisted;
  final String barcode;
  final String name;
  final String qtyText;
  final String unit;
  final String priceText;
  final String priceCurrency;
  final String costText;
  final String costCurrency;
  final String category;
  final String manualVoiceText;

  const ActiveFormDraft({
    required this.zoneId,
    required this.itemId,
    required this.isPersisted,
    required this.barcode,
    required this.name,
    required this.qtyText,
    required this.unit,
    required this.priceText,
    required this.priceCurrency,
    required this.costText,
    required this.costCurrency,
    required this.category,
    required this.manualVoiceText,
  });

  Map<String, dynamic> toJson() => {
        'zoneId': zoneId,
        'itemId': itemId,
        'isPersisted': isPersisted,
        'barcode': barcode,
        'name': name,
        'qtyText': qtyText,
        'unit': unit,
        'priceText': priceText,
        'priceCurrency': priceCurrency,
        'costText': costText,
        'costCurrency': costCurrency,
        'category': category,
        'manualVoiceText': manualVoiceText,
      };

  static ActiveFormDraft? fromJson(Map<String, dynamic> json) {
    final zoneId = (json['zoneId'] ?? '').toString();
    final barcode = (json['barcode'] ?? '').toString();
    if (zoneId.isEmpty || barcode.isEmpty) return null;
    return ActiveFormDraft(
      zoneId: zoneId,
      itemId: (json['itemId'] ?? IdGenerator.next('item')).toString(),
      isPersisted: json['isPersisted'] == true,
      barcode: barcode,
      name: (json['name'] ?? '').toString(),
      qtyText: (json['qtyText'] ?? '1').toString(),
      unit: (json['unit'] ?? 'piece').toString(),
      priceText: (json['priceText'] ?? '').toString(),
      priceCurrency: (json['priceCurrency'] ?? 'syp').toString(),
      costText: (json['costText'] ?? '').toString(),
      costCurrency: (json['costCurrency'] ?? 'syp').toString(),
      category: (json['category'] ?? 'عام').toString(),
      manualVoiceText: (json['manualVoiceText'] ?? '').toString(),
    );
  }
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
  static const _kKeepScreenAwake = 'keep_screen_awake';
  static const _kMinSuspiciousSypPrice = 'min_suspicious_syp_price';
  static const _kAudioRetentionDays = 'audio_retention_days';
  static const _kInternalBarcodeSeq = 'internal_barcode_seq';
  static const _kActiveDraft = 'active_form_draft_v1';

  static const int _autoBackupEveryNSaves = 50;

  final StocktakeDb db;
  final GeminiVoiceService geminiService;
  final GroqVoiceService groqService;
  final LocalArabicParser localParser;
  final KhairExporter exporter;
  final BeepService beepService;
  final SecretStore secretStore;
  final BackupService backupService;
  final StorageManagerService storageManager;
  final bool enableConnectivityMonitor;

  StocktakeController({
    StocktakeDb? db,
    GeminiVoiceService? geminiService,
    GroqVoiceService? groqService,
    LocalArabicParser? localParser,
    KhairExporter? exporter,
    BeepService? beepService,
    SecretStore? secretStore,
    BackupService? backupService,
    StorageManagerService? storageManager,
    this.enableConnectivityMonitor = true,
  })  : db = db ?? StocktakeDb(),
        geminiService = geminiService ?? GeminiVoiceService(),
        groqService = groqService ?? GroqVoiceService(),
        localParser = localParser ?? LocalArabicParser(),
        exporter = exporter ?? KhairExporter(),
        beepService = beepService ?? BeepService(),
        secretStore = secretStore ?? SecureSecretStore(),
        backupService = backupService ?? BackupService(),
        storageManager = storageManager ?? StorageManagerService();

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

  bool _keepScreenAwake = true;
  bool get keepScreenAwake => _keepScreenAwake;

  double _minSuspiciousSypPrice = ItemValidator.defaultMinSuspiciousSypPrice;
  double get minSuspiciousSypPrice => _minSuspiciousSypPrice;

  int _audioRetentionDays = StorageManagerService.defaultRetentionDays;
  int get audioRetentionDays => _audioRetentionDays;

  int _internalBarcodeSeq = 0;
  int _catalogCount = 0;
  int get catalogCount => _catalogCount;

  int _savesSinceAutoBackup = 0;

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
        return 'Groq (Whisper + LLM)';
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

  final List<String> _backgroundQueueIds = [];
  String? _activeBackgroundItemId;
  Future<void>? _backgroundWorkerFuture;
  String? _lastBackgroundError;
  bool _authHalted = false;
  int _consecutiveRetryFailures = 0;
  Timer? _retryBackoffTimer;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  int _runTotal = 0;
  int _runSucceeded = 0;
  int _runFailed = 0;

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

      _geminiApiKey = await loadOrMigrateSecret(
        secretStore: secretStore,
        prefs: prefs,
        key: _kApiKey,
      );
      _groqApiKey = await loadOrMigrateSecret(
        secretStore: secretStore,
        prefs: prefs,
        key: _kGroqApiKey,
      );

      _geminiModel = GeminiVoiceService.migrateModel(
        prefs.getString(_kModel) ?? GeminiVoiceService.defaultModel,
      );
      _geminiFallbackModel = prefs.getString(_kFallbackModel) ??
          GeminiVoiceService.defaultFallbackModel;
      _geminiEndpoint =
          prefs.getString(_kEndpoint) ?? GeminiVoiceService.defaultEndpoint;

      _groqWhisperModel = prefs.getString(_kGroqWhisperModel) ??
          GroqVoiceService.defaultWhisperModel;
      _groqLlmModel = GroqVoiceService.migrateModel(
        prefs.getString(_kGroqLlmModel) ?? GroqVoiceService.defaultLlmModel,
      );
      _groqEndpoint =
          prefs.getString(_kGroqEndpoint) ?? GroqVoiceService.defaultEndpoint;

      _exchangeRate = prefs.getDouble(_kExchangeRate) ?? 15000;
      _autoSaveOnNextScan = prefs.getBool(_kAutoSave) ?? true;
      _soundEnabled = prefs.getBool(_kSoundEnabled) ?? true;
      _backgroundVoiceUpload = prefs.getBool(_kBackgroundVoiceUpload) ?? true;
      _keepScreenAwake = prefs.getBool(_kKeepScreenAwake) ?? true;
      _minSuspiciousSypPrice = prefs.getDouble(_kMinSuspiciousSypPrice) ??
          ItemValidator.defaultMinSuspiciousSypPrice;
      _audioRetentionDays = prefs.getInt(_kAudioRetentionDays) ??
          StorageManagerService.defaultRetentionDays;
      _internalBarcodeSeq = prefs.getInt(_kInternalBarcodeSeq) ?? 0;
      beepService.soundEnabled = _soundEnabled;
    }

    await refreshOverview();
    _initialized = true;
    _safeNotify();

    if (loadPreferences && enableConnectivityMonitor) {
      _startConnectivityMonitor();
      unawaited(triggerAutoTranscribePending());
      unawaited(runStorageCleanup());
    }
  }

  void _startConnectivityMonitor() {
    _connectivitySub?.cancel();
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
        final hasNetwork = results.any((r) => r != ConnectivityResult.none);
        if (hasNetwork && !_disposed) {
          _consecutiveRetryFailures = 0;
          _retryBackoffTimer?.cancel();
          unawaited(triggerAutoTranscribePending());
        }
      });
    } catch (_) {}
  }

  Future<void> onAppResumed() async {
    if (_disposed) return;
    _consecutiveRetryFailures = 0;
    _retryBackoffTimer?.cancel();
    await triggerAutoTranscribePending();
  }

  Future<void> refreshOverview() async {
    _zoneSummaries = await db.getZoneSummaries();
    _queueItems = await db.getQueueItems();
    _catalogCount = await db.getCatalogCount();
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
    bool? keepScreenAwake,
    double? minSuspiciousSypPrice,
    int? audioRetentionDays,
    bool persist = true,
  }) async {
    if (aiProvider != null) {
      _aiProvider = aiProvider;
      _authHalted = false;
    }
    if (geminiApiKey != null) {
      _geminiApiKey = geminiApiKey.trim();
      _authHalted = false;
    }
    if (geminiModel != null) {
      _geminiModel = GeminiVoiceService.migrateModel(geminiModel);
    }
    if (geminiFallbackModel != null) {
      _geminiFallbackModel = geminiFallbackModel.trim();
    }
    if (geminiEndpoint != null) {
      _geminiEndpoint = geminiEndpoint.trim().isEmpty
          ? GeminiVoiceService.defaultEndpoint
          : geminiEndpoint.trim();
    }
    if (groqApiKey != null) {
      _groqApiKey = groqApiKey.trim();
      _authHalted = false;
    }
    if (groqWhisperModel != null) {
      _groqWhisperModel = groqWhisperModel.trim().isEmpty
          ? GroqVoiceService.defaultWhisperModel
          : groqWhisperModel.trim();
    }
    if (groqLlmModel != null) {
      final migrated = GroqVoiceService.migrateModel(groqLlmModel);
      _groqLlmModel =
          migrated.isEmpty ? GroqVoiceService.defaultLlmModel : migrated;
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
    if (keepScreenAwake != null) {
      _keepScreenAwake = keepScreenAwake;
    }
    if (minSuspiciousSypPrice != null && minSuspiciousSypPrice >= 0) {
      _minSuspiciousSypPrice = minSuspiciousSypPrice;
    }
    if (audioRetentionDays != null && audioRetentionDays > 0) {
      _audioRetentionDays = audioRetentionDays;
    }

    if (persist) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kAiProvider, _aiProvider.prefValue);
      await prefs.setString(_kModel, _geminiModel);
      await prefs.setString(_kFallbackModel, _geminiFallbackModel);
      await prefs.setString(_kEndpoint, _geminiEndpoint);
      await prefs.setString(_kGroqWhisperModel, _groqWhisperModel);
      await prefs.setString(_kGroqLlmModel, _groqLlmModel);
      await prefs.setString(_kGroqEndpoint, _groqEndpoint);
      await prefs.setDouble(_kExchangeRate, _exchangeRate);
      await prefs.setBool(_kAutoSave, _autoSaveOnNextScan);
      await prefs.setBool(_kSoundEnabled, _soundEnabled);
      await prefs.setBool(_kBackgroundVoiceUpload, _backgroundVoiceUpload);
      await prefs.setBool(_kKeepScreenAwake, _keepScreenAwake);
      await prefs.setDouble(_kMinSuspiciousSypPrice, _minSuspiciousSypPrice);
      await prefs.setInt(_kAudioRetentionDays, _audioRetentionDays);

      await _persistSecret(_kApiKey, _geminiApiKey, prefs);
      await _persistSecret(_kGroqApiKey, _groqApiKey, prefs);
    }
    _safeNotify();
  }

  Future<void> _persistSecret(
    String key,
    String value,
    SharedPreferences prefs,
  ) async {
    try {
      if (value.isEmpty) {
        await secretStore.delete(key);
      } else {
        await secretStore.write(key, value);
      }
      if (prefs.containsKey(key)) {
        await prefs.remove(key);
      }
    } catch (_) {
      await prefs.setString(key, value);
    }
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

  // Active Form Draft Recovery (C1)
  Future<void> saveActiveFormDraft(ActiveFormDraft draft) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kActiveDraft, jsonEncode(draft.toJson()));
    } catch (_) {}
  }

  Future<ActiveFormDraft?> loadActiveFormDraft(String zoneId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kActiveDraft);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final draft = ActiveFormDraft.fromJson(decoded);
      if (draft == null || draft.zoneId != zoneId) return null;
      return draft;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearActiveFormDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kActiveDraft);
    } catch (_) {}
  }

  // Internal Barcode Generation (C7)
  Future<String> nextInternalBarcode({bool persist = true}) async {
    _internalBarcodeSeq++;
    if (persist) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_kInternalBarcodeSeq, _internalBarcodeSeq);
      } catch (_) {}
    }
    return BarcodeUtils.formatInternalBarcode(_internalBarcodeSeq);
  }

  // Suspicious Values Validation (C5)
  List<ItemValidationWarning> validateItem(
    StocktakeItem item, {
    CatalogProduct? catalogProduct,
  }) {
    return ItemValidator.validate(
      item,
      exchangeRate: _exchangeRate,
      catalogProduct: catalogProduct,
      minSuspiciousSypPrice: _minSuspiciousSypPrice,
    );
  }

  // Khair Al-Sham Catalog Import & Lookup (C3)
  Future<int> importKhairCatalogJson(String jsonContent) async {
    final dynamic decoded;
    try {
      decoded = jsonDecode(jsonContent);
    } catch (e) {
      throw FormatException('ملف JSON غير صالح: $e');
    }

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('بنية ملف خير الشام غير صالحة.');
    }

    final rawProducts = decoded['products'];
    if (rawProducts is! List) {
      throw const FormatException('قائمة products غير موجودة في الملف.');
    }

    final parsed = <CatalogProduct>[];
    for (final raw in rawProducts) {
      if (raw is Map<String, dynamic>) {
        final product = CatalogProduct.fromKhairProductJson(raw);
        if (product != null) parsed.add(product);
      } else if (raw is Map) {
        final product = CatalogProduct.fromKhairProductJson(
          Map<String, dynamic>.from(raw),
        );
        if (product != null) parsed.add(product);
      }
    }

    final count = await db.replaceCatalogProducts(parsed);
    await refreshOverview();
    return count;
  }

  Future<CatalogProduct?> findCatalogByBarcode(String barcode) {
    return db.findCatalogByBarcode(barcode);
  }

  Future<void> clearCatalog() async {
    await db.clearCatalog();
    await refreshOverview();
  }

  // Zones
  Future<Zone> createZone(String name) async {
    final now = DateTime.now().toUtc();
    final zone = Zone(
      id: IdGenerator.next('zone'),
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

  // Items + Audit Log + Undo
  Future<List<StocktakeItem>> getItemsByZone(String zoneId) {
    return db.getItemsByZone(zoneId);
  }

  Future<List<StocktakeItem>> getAllItems() {
    return db.getAllItems();
  }

  Future<List<StocktakeItem>> findByBarcode(String barcode) {
    return db.findByBarcode(barcode);
  }

  Future<List<AuditLogEntry>> getRecentAuditLogs({int limit = 100}) {
    return db.getRecentAuditLogs(limit: limit);
  }

  Future<StocktakeItem> saveItem(
    StocktakeItem item, {
    String action = 'save',
  }) async {
    final previous = await db.getItemById(item.id);
    final updated = item.copyWith(
      status: StocktakeItemStatus.saved,
      pendingQuantityDelta: 0,
      updatedAt: DateTime.now().toUtc(),
    );
    await db.upsertItem(updated);
    await _recordAudit(
      itemId: updated.id,
      barcode: updated.barcode,
      itemName: updated.name,
      action: action,
      oldQty: previous?.effectiveQuantity,
      newQty: updated.effectiveQuantity,
    );

    _savesSinceAutoBackup++;
    if (_savesSinceAutoBackup >= _autoBackupEveryNSaves) {
      _savesSinceAutoBackup = 0;
      unawaited(_triggerAutoBackup());
    }

    await refreshOverview();
    return updated;
  }

  Future<void> _triggerAutoBackup() async {
    try {
      final zones = await db.getZones();
      final items = await db.getAllItems();
      await backupService.saveAutoBackup(zones: zones, items: items);
    } catch (_) {}
  }

  Future<StocktakeItem> saveDraftForReview(StocktakeItem draft) async {
    final updated = draft.copyWith(
      status: StocktakeItemStatus.parsed,
      pendingQuantityDelta: 0,
      updatedAt: DateTime.now().toUtc(),
    );
    await db.upsertItem(updated);
    await refreshOverview();
    return updated;
  }

  Future<StocktakeItem> addDuplicateToCurrentZone(
    StocktakeItem source, {
    required String targetZoneId,
    required double quantity,
  }) async {
    final now = DateTime.now().toUtc();
    final targetStatus = source.status == StocktakeItemStatus.saved
        ? StocktakeItemStatus.saved
        : StocktakeItemStatus.parsed;
    final created = StocktakeItem(
      id: IdGenerator.next('item'),
      zoneId: targetZoneId,
      barcode: source.barcode,
      name: source.name,
      quantity: quantity,
      unit: source.unit,
      rawPrice: source.rawPrice,
      priceCurrency: source.priceCurrency,
      rawCost: source.rawCost,
      costCurrency: source.costCurrency,
      category: source.category,
      status: targetStatus,
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertItem(created);
    await _recordAudit(
      itemId: created.id,
      barcode: created.barcode,
      itemName: created.name,
      action: 'duplicate_zone_add',
      oldQty: 0,
      newQty: quantity,
    );
    await refreshOverview();
    return created;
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
      final catalog = await db.findCatalogByBarcode(item.barcode);
      final warnings = validateItem(item, catalogProduct: catalog);
      if (warnings.isNotEmpty) continue;

      final updated = item.copyWith(
        status: StocktakeItemStatus.saved,
        pendingQuantityDelta: 0,
        updatedAt: DateTime.now().toUtc(),
      );
      await db.upsertItem(updated);
      await _recordAudit(
        itemId: updated.id,
        barcode: updated.barcode,
        itemName: updated.name,
        action: 'bulk_save',
        oldQty: item.effectiveQuantity,
        newQty: updated.effectiveQuantity,
      );
      savedCount++;
    }
    if (savedCount > 0) {
      await refreshOverview();
    }
    return savedCount;
  }

  Future<StocktakeItem?> incrementItemQuantity(
    String itemId,
    double delta,
  ) async {
    double? oldQty;
    final updated = await db.updateItemAtomically(itemId, (latest) {
      oldQty = latest.effectiveQuantity;
      final now = DateTime.now().toUtc();
      if (latest.status == StocktakeItemStatus.pendingAudio) {
        return latest.copyWith(
          pendingQuantityDelta: latest.pendingQuantityDelta + delta,
          updatedAt: now,
        );
      }
      return latest.copyWith(
        quantity: latest.quantity + delta,
        updatedAt: now,
      );
    });
    if (updated != null) {
      await _recordAudit(
        itemId: updated.id,
        barcode: updated.barcode,
        itemName: updated.name,
        action: 'increment',
        oldQty: oldQty,
        newQty: updated.effectiveQuantity,
      );
    }
    await refreshOverview();
    return updated;
  }

  Future<StocktakeItem?> deleteItem(
    String itemId, {
    bool deleteAudioFileNow = true,
  }) async {
    _backgroundQueueIds.remove(itemId);
    final existing = await db.getItemById(itemId);
    await db.deleteItem(itemId);
    if (existing != null) {
      await _recordAudit(
        itemId: existing.id,
        barcode: existing.barcode,
        itemName: existing.name,
        action: 'delete',
        oldQty: existing.effectiveQuantity,
        newQty: 0,
      );
      if (deleteAudioFileNow) {
        await _deleteAudioFileSilently(existing.audioPath);
      }
    }
    await refreshOverview();
    return existing;
  }

  Future<void> restoreDeletedItem(StocktakeItem item) async {
    await db.upsertItem(item);
    await _recordAudit(
      itemId: item.id,
      barcode: item.barcode,
      itemName: item.name,
      action: 'restore',
      oldQty: 0,
      newQty: item.effectiveQuantity,
    );
    await refreshOverview();
  }

  Future<void> finalizeAudioDeletion(String? audioPath) async {
    await _deleteAudioFileSilently(audioPath);
  }

  Future<void> _recordAudit({
    required String itemId,
    required String barcode,
    required String itemName,
    required String action,
    double? oldQty,
    double? newQty,
  }) async {
    try {
      await db.insertAuditLog(
        AuditLogEntry(
          id: IdGenerator.next('audit'),
          itemId: itemId,
          barcode: barcode,
          itemName: itemName,
          action: action,
          oldQuantity: oldQty,
          newQuantity: newQty,
          createdAt: DateTime.now().toUtc(),
        ),
      );
    } catch (_) {}
  }

  // Unified Transcription Queue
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
        id: existingItemId ?? IdGenerator.next('item'),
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

    if (hasActiveAiKey && !_authHalted) {
      if (!_backgroundQueueIds.contains(queued.id)) {
        _backgroundQueueIds.add(queued.id);
      }
      _startBackgroundWorker();
    }

    return queued;
  }

  Future<void> triggerAutoTranscribePending() async {
    if (_disposed || !hasActiveAiKey || _authHalted) return;
    final pending = await db.getPendingAudioItems();
    if (pending.isEmpty) return;

    for (final item in pending) {
      if (!_backgroundQueueIds.contains(item.id) &&
          _activeBackgroundItemId != item.id) {
        _backgroundQueueIds.add(item.id);
      }
    }
    if (_backgroundQueueIds.isNotEmpty) {
      _startBackgroundWorker();
    }
  }

  void _startBackgroundWorker() {
    if (_backgroundWorkerFuture != null) {
      _safeNotify();
      return;
    }
    _retryBackoffTimer?.cancel();
    _backgroundWorkerFuture = _drainBackgroundQueue().whenComplete(() {
      _backgroundWorkerFuture = null;
      _activeBackgroundItemId = null;
      if (_backgroundQueueIds.isNotEmpty && !_disposed && !_authHalted) {
        _startBackgroundWorker();
      }
      _safeNotify();
    });
  }

  Future<void> _drainBackgroundQueue() async {
    var sawTransientFailure = false;
    Duration? serverRetryAfter;

    while (_backgroundQueueIds.isNotEmpty && !_disposed) {
      final itemId = _backgroundQueueIds.removeAt(0);
      _activeBackgroundItemId = itemId;
      _safeNotify();

      if (!hasActiveAiKey || _authHalted) {
        _activeBackgroundItemId = null;
        _backgroundQueueIds.clear();
        break;
      }

      final current = await db.getItemById(itemId);
      if (current == null ||
          current.status != StocktakeItemStatus.pendingAudio ||
          current.audioPath == null ||
          current.audioPath!.isEmpty) {
        if (_isProcessingQueue) {
          _queueProcessedCount++;
          _safeNotify();
        }
        continue;
      }

      _runTotal++;
      try {
        final parsed = await _transcribeAudioPath(
          current.audioPath!,
          allowFallback: true,
        );
        if (_disposed) break;
        await applyParsedResult(current, parsed);
        _lastBackgroundError = parsed.warning;
        _consecutiveRetryFailures = 0;
        _runSucceeded++;
      } on GeminiVoiceException catch (e) {
        _lastBackgroundError = e.message;
        _runFailed++;
        if (e.isAuthError) {
          _authHalted = true;
          _lastBackgroundError =
              'مفتاح API غير صالح أو مرفوض (${e.statusCode}) — يرجى التحقق من الإعدادات.';
          _backgroundQueueIds.clear();
          break;
        }
        if (e.isNetworkError || e.isOverloadOrRateLimit) {
          sawTransientFailure = true;
          if (e.retryAfter != null) {
            serverRetryAfter = e.retryAfter;
          }
        }
      } catch (e, stack) {
        _lastBackgroundError = 'خطأ غير متوقع أثناء التفريغ: $e';
        _runFailed++;
        debugPrint('Background transcription failed: $e\n$stack');
      }

      if (_isProcessingQueue) {
        _queueProcessedCount++;
        _safeNotify();
      }

      if (_backgroundQueueIds.isNotEmpty && !_disposed) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    }

    _activeBackgroundItemId = null;
    if (!_disposed) {
      await refreshOverview();
      if (sawTransientFailure &&
          !_authHalted &&
          enableConnectivityMonitor &&
          pendingAudioCount > 0) {
        _scheduleBackoffRetry(serverRetryAfter);
      }
    }
  }

  void _scheduleBackoffRetry(Duration? retryAfter) {
    _retryBackoffTimer?.cancel();
    _consecutiveRetryFailures++;
    final expSecs = (2 * (1 << (_consecutiveRetryFailures - 1))).clamp(2, 300);
    final delay = retryAfter ?? Duration(seconds: expSecs);
    _retryBackoffTimer = Timer(delay, () {
      if (!_disposed && !_authHalted) {
        unawaited(triggerAutoTranscribePending());
      }
    });
  }

  Future<void> waitForBackgroundTasks() async {
    while (_backgroundWorkerFuture != null) {
      await _backgroundWorkerFuture;
    }
  }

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
      _lastBackgroundError = parsed.warning;
      return await applyParsedResult(queued, parsed) ?? queued;
    } on GeminiVoiceException catch (e) {
      _lastBackgroundError = e.message;
      return queued;
    } catch (e, stack) {
      _lastBackgroundError = 'خطأ غير متوقع أثناء التفريغ: $e';
      debugPrint('Transcription failed: $e\n$stack');
      return queued;
    }
  }

  Future<StocktakeItem?> applyParsedResult(
    StocktakeItem requested,
    ParsedVoiceResult parsed, {
    StocktakeItemStatus targetStatus = StocktakeItemStatus.parsed,
    bool overwriteExisting = false,
  }) async {
    final updated = await db.updateItemAtomically(requested.id, (latest) {
      if (latest.audioPath != requested.audioPath) return null;
      if (!overwriteExisting &&
          latest.status != StocktakeItemStatus.pendingAudio) {
        return null;
      }
      return _mergeParsed(latest, parsed, targetStatus, overwriteExisting);
    });
    await refreshOverview();
    return updated;
  }

  StocktakeItem _mergeParsed(
    StocktakeItem item,
    ParsedVoiceResult parsed,
    StocktakeItemStatus targetStatus,
    bool overwrite,
  ) {
    final baseQuantity =
        parsed.quantity ?? (overwrite ? 1.0 : item.quantity);
    return item.copyWith(
      name: parsed.name ?? (overwrite ? '' : item.name),
      quantity: baseQuantity + item.pendingQuantityDelta,
      pendingQuantityDelta: 0,
      unit: (overwrite || parsed.quantity != null) ? parsed.unit : item.unit,
      rawPrice: parsed.price,
      clearRawPrice: overwrite && parsed.price == null,
      priceCurrency: (overwrite || parsed.price != null)
          ? parsed.priceCurrency
          : item.priceCurrency,
      rawCost: parsed.cost,
      clearRawCost: overwrite && parsed.cost == null,
      costCurrency: (overwrite || parsed.cost != null)
          ? parsed.costCurrency
          : item.costCurrency,
      category: (!overwrite && parsed.category == 'عام')
          ? item.category
          : parsed.category,
      transcript: parsed.transcript,
      confidence: parsed.confidence,
      missingFields: parsed.missingFields,
      status: targetStatus,
      updatedAt: DateTime.now().toUtc(),
    );
  }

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
    _lastBackgroundError = parsed.warning;
    final updated = await applyParsedResult(
      item,
      parsed,
      overwriteExisting: true,
    );
    if (updated == null) {
      throw const GeminiVoiceException(
        'تغيّرت المادة أو حُذفت أثناء إعادة التفريغ.',
      );
    }
    return updated;
  }

  Future<QueueProcessReport> processAllPendingAudio() async {
    if (_isProcessingQueue) {
      return const QueueProcessReport(total: 0, succeeded: 0, failed: 0);
    }

    _authHalted = false;
    _retryBackoffTimer?.cancel();
    await waitForBackgroundTasks();

    final pending = await db.getPendingAudioItems();
    if (pending.isEmpty) {
      return const QueueProcessReport(total: 0, succeeded: 0, failed: 0);
    }

    _isProcessingQueue = true;
    _queueTotalCount = pending.length;
    _queueProcessedCount = 0;
    _runTotal = 0;
    _runSucceeded = 0;
    _runFailed = 0;
    _safeNotify();

    try {
      for (final item in pending) {
        if (!_backgroundQueueIds.contains(item.id) &&
            _activeBackgroundItemId != item.id) {
          _backgroundQueueIds.add(item.id);
        }
      }
      _startBackgroundWorker();
      await waitForBackgroundTasks();
    } finally {
      _isProcessingQueue = false;
      if (!_disposed) {
        await refreshOverview();
      }
    }

    return QueueProcessReport(
      total: _runTotal,
      succeeded: _runSucceeded,
      failed: _runFailed,
      lastError: _lastBackgroundError,
    );
  }

  // Export, Backup/Restore & Storage Management
  Future<ExportFilterSummary> inspectExportForAll({
    bool savedOnly = true,
  }) async {
    final items = await db.getAllItems();
    return exporter.inspectExportable(items, savedOnly: savedOnly);
  }

  Future<ExportFilterSummary> inspectExportForZone(
    String zoneId, {
    bool savedOnly = true,
  }) async {
    final items = await db.getItemsByZone(zoneId);
    return exporter.inspectExportable(items, savedOnly: savedOnly);
  }

  Future<int> countExportableForAll({bool savedOnly = true}) async {
    return (await inspectExportForAll(savedOnly: savedOnly)).exportableCount;
  }

  Future<int> countExportableForZone(
    String zoneId, {
    bool savedOnly = true,
  }) async {
    return (await inspectExportForZone(zoneId, savedOnly: savedOnly))
        .exportableCount;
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

  Future<File> createAndShareBackup() async {
    final zones = await db.getZones();
    final items = await db.getAllItems();
    return backupService.createAndShareBackup(zones: zones, items: items);
  }

  Future<RestoredBackupData> restoreBackupFromBytes(
    Uint8List zipBytes, {
    Directory? customVoiceDir,
  }) async {
    await waitForBackgroundTasks();
    final voiceDir = customVoiceDir ??
        Directory(
          p.join(
            (await getApplicationDocumentsDirectory()).path,
            'voice_recordings',
          ),
        );
    final restored = await backupService.parseAndExtractBackupBytes(
      zipBytes: zipBytes,
      targetVoiceDir: voiceDir,
    );
    _backgroundQueueIds.clear();
    await db.replaceAllStocktakeData(
      zones: restored.zones,
      items: restored.items,
    );
    await refreshOverview();
    return restored;
  }

  Future<int> computeStorageUsageBytes({Directory? baseDir}) {
    return storageManager.computeTotalStorageBytes(baseDir: baseDir);
  }

  Future<StorageCleanupReport> runStorageCleanup({
    Directory? baseDir,
    DateTime? now,
  }) async {
    final allItems = await db.getAllItems();
    final report = await storageManager.runCleanup(
      allItems: allItems,
      retentionDays: _audioRetentionDays,
      baseDir: baseDir,
      now: now,
      clearItemAudioPath: (itemId) async {
        await db.updateItemAtomically(
          itemId,
          (latest) => latest.copyWith(clearAudioPath: true),
        );
      },
    );
    if (report.deletedOldSavedAudioCount > 0 && !_disposed) {
      await refreshOverview();
    }
    return report;
  }

  Future<void> clearAllStocktakeData() async {
    _backgroundQueueIds.clear();
    final allItems = await db.getAllItems();
    for (final item in allItems) {
      await _deleteAudioFileSilently(item.audioPath);
    }
    await db.clearAllData();
    await clearActiveFormDraft();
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
    _retryBackoffTimer?.cancel();
    _connectivitySub?.cancel();
    _backgroundQueueIds.clear();
    beepService.dispose();
    super.dispose();
  }
}
