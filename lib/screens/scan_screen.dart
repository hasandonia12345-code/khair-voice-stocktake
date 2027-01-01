import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/catalog_product.dart';
import '../models/stocktake_item.dart';
import '../models/zone.dart';
import '../services/audio_recorder_service.dart';
import '../services/barcode_utils.dart';
import '../services/id_generator.dart';
import '../services/number_parser.dart';
import '../state/stocktake_controller.dart';
import '../widgets/duplicate_guard_sheet.dart';
import 'audio_queue_screen.dart';

class ScanScreen extends StatefulWidget {
  final StocktakeController controller;
  final Zone zone;
  final bool enableCameraByDefault;

  const ScanScreen({
    super.key,
    required this.controller,
    required this.zone,
    this.enableCameraByDefault = true,
  });

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  static const Duration _minRecordDuration = Duration(milliseconds: 700);
  static const int _maxRecordSeconds = 60;

  MobileScannerController? _scannerController;
  final AudioRecorderService _recorder = AudioRecorderService();
  final TextEditingController _hidController = TextEditingController();
  final FocusNode _hidFocusNode = FocusNode();
  final FocusNode _qtyFocusNode = FocusNode();
  final TextEditingController _searchCtrl = TextEditingController();

  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _qtyCtrl = TextEditingController(text: '1');
  final TextEditingController _priceCtrl = TextEditingController();
  final TextEditingController _costCtrl = TextEditingController();
  final TextEditingController _categoryCtrl = TextEditingController(text: 'عام');
  final TextEditingController _manualVoiceCtrl = TextEditingController();

  late bool _cameraEnabled;
  bool _torchOn = false;
  double _zoomFactor = 0.0;

  StocktakeItem? _activeItem;
  CatalogProduct? _activeCatalogProduct;
  bool _isEditingPersistedItem = false;
  String _priceCurrency = 'syp';
  String _costCurrency = 'syp';
  String _unit = 'piece';
  Set<String> _extractedFields = {};
  String? _qtyErrorText;
  String? _priceErrorText;

  ActiveFormDraft? _recoverableDraft;
  Timer? _draftDebounceTimer;

  bool _isStartingRecord = false;
  bool _stopRequestedBeforeStart = false;
  bool _isRecording = false;
  bool _isCancelingSlide = false;
  bool _isProcessingVoice = false;
  bool _isPlayingActiveAudio = false;
  DateTime? _recordStartedAt;
  Duration _recordDuration = Duration.zero;
  Timer? _recordTimer;
  StreamSubscription<double>? _ampSub;
  StreamSubscription<void>? _audioCompleteSub;
  final List<double> _waveBars = List<double>.filled(16, 0.15, growable: true);

  String? _lastScannedCode;
  DateTime? _lastScanTime;
  bool _isScanningBusy = false;
  bool _handlingDuplicate = false;

  List<StocktakeItem> _zoneItems = const [];
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _cameraEnabled = widget.enableCameraByDefault;
    if (_cameraEnabled) {
      _ensureScannerController();
    }

    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_onControllerUpdated);
    _audioCompleteSub =
        widget.controller.beepService.onAudioComplete.listen((_) {
      if (mounted && _isPlayingActiveAudio) {
        setState(() => _isPlayingActiveAudio = false);
      }
    });

    if (widget.controller.keepScreenAwake) {
      _setWakelockSafe(true);
    }

    _loadZoneItems();
    _checkRecoverableDraft();
  }

  Future<void> _setWakelockSafe(bool enable) async {
    try {
      await WakelockPlus.toggle(enable: enable);
    } catch (_) {}
  }

  MobileScannerController _ensureScannerController() {
    return _scannerController ??= MobileScannerController(
      formats: const [
        BarcodeFormat.ean13,
        BarcodeFormat.ean8,
        BarcodeFormat.upcA,
        BarcodeFormat.upcE,
        BarcodeFormat.code128,
        BarcodeFormat.itf,
        BarcodeFormat.qrCode,
      ],
      detectionSpeed: DetectionSpeed.normal,
    );
  }

  void _onControllerUpdated() {
    if (mounted) {
      _loadZoneItems();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      if (_isRecording) {
        unawaited(_finishPttRecording(cancelled: false, forceSave: true));
      }
      if (_activeItem != null) {
        unawaited(_persistFormDraftNow());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onControllerUpdated);
    _draftDebounceTimer?.cancel();
    _audioCompleteSub?.cancel();
    widget.controller.beepService.stopRecordedAudio();
    _recordTimer?.cancel();
    _ampSub?.cancel();
    _recorder.dispose();
    _scannerController?.dispose();
    _hidController.dispose();
    _hidFocusNode.dispose();
    _qtyFocusNode.dispose();
    _searchCtrl.dispose();
    _nameCtrl.dispose();
    _qtyCtrl.dispose();
    _priceCtrl.dispose();
    _costCtrl.dispose();
    _categoryCtrl.dispose();
    _manualVoiceCtrl.dispose();
    _setWakelockSafe(false);
    super.dispose();
  }

  Future<void> _loadZoneItems() async {
    final items = await widget.controller.getItemsByZone(widget.zone.id);
    if (mounted) {
      setState(() => _zoneItems = items);
    }
  }

  Future<void> _checkRecoverableDraft() async {
    final draft = await widget.controller.loadActiveFormDraft(widget.zone.id);
    if (mounted && draft != null && _activeItem == null) {
      setState(() => _recoverableDraft = draft);
    }
  }

  void _scheduleDraftAutosave() {
    _draftDebounceTimer?.cancel();
    if (_activeItem == null) return;
    _draftDebounceTimer = Timer(const Duration(milliseconds: 500), () {
      unawaited(_persistFormDraftNow());
    });
  }

  Future<void> _persistFormDraftNow() async {
    final item = _activeItem;
    if (item == null) return;
    final draft = ActiveFormDraft(
      zoneId: widget.zone.id,
      itemId: item.id,
      isPersisted: _isEditingPersistedItem,
      barcode: item.barcode,
      name: _nameCtrl.text,
      qtyText: _qtyCtrl.text,
      unit: _unit,
      priceText: _priceCtrl.text,
      priceCurrency: _priceCurrency,
      costText: _costCtrl.text,
      costCurrency: _costCurrency,
      category: _categoryCtrl.text,
      manualVoiceText: _manualVoiceCtrl.text,
    );
    await widget.controller.saveActiveFormDraft(draft);
  }

  Future<void> _restoreSavedDraft(ActiveFormDraft draft) async {
    final now = DateTime.now().toUtc();
    final catalog = await widget.controller.findCatalogByBarcode(draft.barcode);
    final restoredItem = StocktakeItem(
      id: draft.itemId,
      zoneId: draft.zoneId,
      barcode: draft.barcode,
      name: draft.name,
      quantity: parseLocalizedDouble(draft.qtyText) ?? 1,
      unit: draft.unit,
      rawPrice: parseLocalizedDouble(draft.priceText),
      priceCurrency: draft.priceCurrency,
      rawCost: parseLocalizedDouble(draft.costText),
      costCurrency: draft.costCurrency,
      category: draft.category,
      transcript: draft.manualVoiceText.isEmpty ? null : draft.manualVoiceText,
      status: StocktakeItemStatus.parsed,
      createdAt: now,
      updatedAt: now,
    );
    if (!mounted) return;
    setState(() {
      _recoverableDraft = null;
      _activeCatalogProduct = catalog;
      _activeItem = restoredItem;
      _isEditingPersistedItem = draft.isPersisted;
      _nameCtrl.text = draft.name;
      _qtyCtrl.text = draft.qtyText;
      _unit = draft.unit;
      _priceCtrl.text = draft.priceText;
      _priceCurrency = draft.priceCurrency;
      _costCtrl.text = draft.costText;
      _costCurrency = draft.costCurrency;
      _categoryCtrl.text = draft.category;
      _manualVoiceCtrl.text = draft.manualVoiceText;
      _qtyErrorText = null;
      _priceErrorText = null;
    });
  }

  void _refocusHidIfNeeded() {
    if (!_cameraEnabled && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_cameraEnabled) {
          _hidFocusNode.requestFocus();
        }
      });
    }
  }

  StocktakeItem _buildDraftFromForm() {
    final existing = _activeItem!;
    final parsedQty = parseLocalizedDouble(_qtyCtrl.text);
    final isQtyValid = parsedQty != null && parsedQty >= 0;
    final parsedPrice = parseLocalizedDouble(_priceCtrl.text);
    final parsedCost = parseLocalizedDouble(_costCtrl.text);

    final missing = List<String>.from(existing.missingFields);
    if (!isQtyValid) {
      if (!missing.contains('quantity')) missing.add('quantity');
    } else {
      missing.remove('quantity');
    }

    return existing.copyWith(
      name: _nameCtrl.text.trim(),
      quantity: isQtyValid ? parsedQty : existing.effectiveQuantity,
      unit: _unit,
      rawPrice: parsedPrice,
      clearRawPrice: parsedPrice == null,
      priceCurrency: _priceCurrency,
      rawCost: parsedCost,
      clearRawCost: parsedCost == null,
      costCurrency: _costCurrency,
      category: _categoryCtrl.text.trim().isEmpty
          ? 'عام'
          : _categoryCtrl.text.trim(),
      transcript: _manualVoiceCtrl.text.trim().isEmpty
          ? existing.transcript
          : _manualVoiceCtrl.text.trim(),
      missingFields: missing,
      updatedAt: DateTime.now().toUtc(),
    );
  }

  void _populateFormFromItem(
    StocktakeItem item, {
    Set<String> extracted = const {},
    bool isPersisted = false,
    CatalogProduct? catalogProduct,
  }) {
    _activeItem = item;
    _activeCatalogProduct = catalogProduct;
    _isEditingPersistedItem = isPersisted;
    _isPlayingActiveAudio = false;
    _qtyErrorText = null;
    _priceErrorText = null;
    _nameCtrl.text = item.name;
    _qtyCtrl.text = formatEditableNumber(item.effectiveQuantity);
    _priceCtrl.text =
        item.rawPrice == null ? '' : formatEditableNumber(item.rawPrice!);
    _costCtrl.text =
        item.rawCost == null ? '' : formatEditableNumber(item.rawCost!);
    _categoryCtrl.text = item.category;
    _manualVoiceCtrl.text = item.transcript ?? '';
    _priceCurrency = item.priceCurrency;
    _costCurrency = item.costCurrency;
    _unit = item.unit;
    _extractedFields = Set<String>.from(extracted);
  }

  bool _hasUnsavedChanges(StocktakeItem draft) {
    final original = _activeItem!;
    return draft.name != original.name ||
        draft.quantity != original.effectiveQuantity ||
        draft.unit != original.unit ||
        draft.rawPrice != original.rawPrice ||
        draft.priceCurrency != original.priceCurrency ||
        draft.rawCost != original.rawCost ||
        draft.costCurrency != original.costCurrency ||
        draft.category != original.category ||
        draft.transcript != original.transcript;
  }

  Future<void> _persistActiveBeforeSwitch() async {
    if (_activeItem == null) return;
    final draft = _buildDraftFromForm();
    final hasChanges = _hasUnsavedChanges(draft);
    final warnings = widget.controller.validateItem(
      draft,
      catalogProduct: _activeCatalogProduct,
    );
    final parsedQty = parseLocalizedDouble(_qtyCtrl.text);
    final qtyValid = parsedQty != null && parsedQty >= 0;

    final canAutoSave = widget.controller.autoSaveOnNextScan &&
        draft.isCompleteForAutoSave &&
        qtyValid &&
        warnings.isEmpty &&
        (hasChanges || draft.status == StocktakeItemStatus.parsed);
    if (!canAutoSave && !hasChanges) return;

    await widget.controller.clearActiveFormDraft();

    if (canAutoSave) {
      final saved = await widget.controller.saveItem(
        draft,
        action: 'auto_save',
      );
      await widget.controller.beepService.playSaveSuccessBeep();
      if (!mounted) return;
      setState(() {
        _activeItem = null;
        _activeCatalogProduct = null;
      });
      final label = saved.name.isEmpty ? saved.barcode : saved.name;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: Text('تم الحفظ التلقائي: $label'),
          action: SnackBarAction(
            label: 'تراجع',
            onPressed: () {
              unawaited(widget.controller.saveDraftForReview(saved));
            },
          ),
        ),
      );
    } else {
      await widget.controller.saveDraftForReview(draft);
      if (!mounted) return;
      setState(() {
        _activeItem = null;
        _activeCatalogProduct = null;
      });
      final label = draft.name.isEmpty ? draft.barcode : draft.name;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            warnings.isNotEmpty
                ? 'المادة تحتاج مراجعة تنبيهاتها، نُقلت إلى الطابور: $label'
                : 'المادة ناقصة، نُقلت إلى المراجعة: $label',
          ),
        ),
      );
    }
  }

  bool _isSameCodeStillInFrame(String code) {
    final now = DateTime.now();
    final isRepeat = _lastScannedCode == code &&
        _lastScanTime != null &&
        now.difference(_lastScanTime!) < const Duration(milliseconds: 1600);
    if (_lastScannedCode == code) _lastScanTime = now;
    return isRepeat;
  }

  Future<void> _onBarcodeScanned(
    String rawCode, {
    bool fromCamera = false,
  }) async {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final code = rawCode.trim();
    if (fromCamera && _isSameCodeStillInFrame(code)) return;
    if (_activeItem?.barcode == code) return;
    if (code.isEmpty ||
        _isScanningBusy ||
        _handlingDuplicate ||
        _isRecording ||
        _isStartingRecord ||
        _isProcessingVoice) {
      return;
    }

    _lastScannedCode = code;
    _lastScanTime = DateTime.now();

    _isScanningBusy = true;
    try {
      await _persistActiveBeforeSwitch();

      final duplicates = await widget.controller.findByBarcode(code);
      if (duplicates.isNotEmpty) {
        final inCurrentZone =
            duplicates.where((d) => d.zoneId == widget.zone.id).toList();
        final targetDuplicate =
            inCurrentZone.isNotEmpty ? inCurrentZone.first : duplicates.first;

        _handlingDuplicate = true;
        await widget.controller.beepService.playDuplicateBeep();
        if (mounted) {
          await _showDuplicateGuardDialog(targetDuplicate);
        }
        _handlingDuplicate = false;
        _refocusHidIfNeeded();
        return;
      }

      final catalog = await widget.controller.findCatalogByBarcode(code);

      await widget.controller.beepService.playNewBarcodeBeep();
      final utcNow = DateTime.now().toUtc();
      final newItem = StocktakeItem(
        id: IdGenerator.next('item'),
        zoneId: widget.zone.id,
        barcode: code,
        name: catalog?.name ?? '',
        quantity: 1,
        unit: catalog?.unit ?? 'piece',
        rawPrice: (catalog != null && catalog.price > 0) ? catalog.price : null,
        priceCurrency: catalog?.priceCurrency ?? 'syp',
        rawCost: catalog?.cost,
        costCurrency: catalog?.costCurrency ?? 'syp',
        category: catalog?.category ?? 'عام',
        status: StocktakeItemStatus.parsed,
        createdAt: utcNow,
        updatedAt: utcNow,
      );

      if (mounted) {
        setState(() {
          _recoverableDraft = null;
          _populateFormFromItem(
            newItem,
            isPersisted: false,
            catalogProduct: catalog,
            extracted: catalog == null
                ? const {}
                : {
                    'name',
                    if (catalog.price > 0) 'price',
                    if (catalog.cost != null) 'cost',
                  },
          );
        });
        if (catalog != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _qtyFocusNode.requestFocus();
          });
        }
      }
    } finally {
      _isScanningBusy = false;
    }
  }

  Future<void> _startItemWithoutBarcode() async {
    final code = await widget.controller.nextInternalBarcode();
    await _onBarcodeScanned(code, fromCamera: false);
  }

  Future<void> _showDuplicateGuardDialog(StocktakeItem existing) async {
    final sourceZoneName = widget.controller.zoneNameById(existing.zoneId);

    final result = await showModalBottomSheet<DuplicateActionResult>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => DuplicateGuardSheet(
        existing: existing,
        sourceZoneName: sourceZoneName,
        currentZoneId: widget.zone.id,
        currentZoneName: widget.zone.name,
      ),
    );

    if (result == null) return;

    if (result.type == 'add_to_current_zone') {
      final qty = result.customDelta ?? 1;
      if (qty > 0) {
        final created = await widget.controller.addDuplicateToCurrentZone(
          existing,
          targetZoneId: widget.zone.id,
          quantity: qty,
        );
        await widget.controller.beepService.playSaveSuccessBeep();
        await _loadZoneItems();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 5),
              content: Text(
                'تمت إضافة ${formatEditableNumber(qty)} إلى قسم «${widget.zone.name}»',
              ),
              action: SnackBarAction(
                label: 'تراجع',
                onPressed: () {
                  unawaited(widget.controller.deleteItem(created.id));
                },
              ),
            ),
          );
        }
      }
    } else if (result.type == 'inc_1' || result.type == 'inc_custom') {
      final delta = result.type == 'inc_1' ? 1.0 : (result.customDelta ?? 0);
      if (delta > 0) {
        await widget.controller.incrementItemQuantity(existing.id, delta);
        await widget.controller.beepService.playSaveSuccessBeep();
        await _loadZoneItems();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 5),
              content: Text(
                'تمت زيادة الكمية بمقدار +${formatEditableNumber(delta)} في «$sourceZoneName»',
              ),
              action: SnackBarAction(
                label: 'تراجع',
                onPressed: () {
                  unawaited(
                    widget.controller
                        .incrementItemQuantity(existing.id, -delta),
                  );
                },
              ),
            ),
          );
        }
      }
    } else if (result.type == 'edit') {
      final catalog =
          await widget.controller.findCatalogByBarcode(existing.barcode);
      if (mounted) {
        setState(() {
          _populateFormFromItem(
            existing,
            isPersisted: true,
            catalogProduct: catalog,
            extracted: {
              if (existing.name.isNotEmpty) 'name',
              if (existing.rawPrice != null) 'price',
              if (existing.rawCost != null) 'cost',
              'quantity',
            },
          );
        });
      }
    }
  }

  Future<void> _startPttRecording() async {
    if (_activeItem == null ||
        _isRecording ||
        _isStartingRecord ||
        _isProcessingVoice) {
      return;
    }

    _isStartingRecord = true;
    _stopRequestedBeforeStart = false;

    if (_isPlayingActiveAudio) {
      await widget.controller.beepService.stopRecordedAudio();
      if (mounted) setState(() => _isPlayingActiveAudio = false);
    }

    final String? path;
    try {
      path = await _recorder.startRecording();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر تشغيل الميكروفون: $e')),
        );
      }
      return;
    } finally {
      _isStartingRecord = false;
    }

    if (path == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('يرجى منح صلاحية الميكروفون للتسجيل الصوتي.'),
          ),
        );
      }
      return;
    }

    if (!mounted || _stopRequestedBeforeStart) {
      _stopRequestedBeforeStart = false;
      await _recorder.cancelRecording();
      return;
    }

    await widget.controller.beepService.playRecordingStartHaptic();
    if (!mounted) return;
    setState(() {
      _isRecording = true;
      _isCancelingSlide = false;
      _recordStartedAt = DateTime.now();
      _recordDuration = Duration.zero;
    });

    _recordTimer?.cancel();
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final next = _recordDuration + const Duration(seconds: 1);
      setState(() => _recordDuration = next);
      if (next.inSeconds >= _maxRecordSeconds) {
        unawaited(_finishPttRecording(cancelled: false, forceSave: true));
      }
    });

    _ampSub?.cancel();
    _ampSub = _recorder.amplitudeStream.listen((amp) {
      if (mounted) {
        setState(() {
          _waveBars.removeAt(0);
          _waveBars.add(amp);
        });
      }
    });
  }

  Future<void> _finishPttRecording({
    required bool cancelled,
    bool forceSave = false,
  }) async {
    if (_isStartingRecord) {
      _stopRequestedBeforeStart = true;
      return;
    }
    if (!_isRecording) return;

    _recordTimer?.cancel();
    _ampSub?.cancel();

    final elapsed = _recordStartedAt == null
        ? Duration.zero
        : DateTime.now().difference(_recordStartedAt!);

    if (cancelled) {
      await _recorder.cancelRecording();
      if (mounted) {
        setState(() {
          _isRecording = false;
          _isCancelingSlide = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 1),
            content: Text('تم إلغاء التسجيل الصوتي'),
          ),
        );
      }
      return;
    }

    if (!forceSave && elapsed < _minRecordDuration) {
      await _recorder.cancelRecording();
      if (mounted) {
        setState(() {
          _isRecording = false;
          _isCancelingSlide = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 2),
            content: Text('التسجيل قصير جداً — اضغط واستمر أثناء الكلام.'),
          ),
        );
      }
      return;
    }

    if (!forceSave) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    final audioPath = await _recorder.stopRecording();
    if (mounted) {
      setState(() {
        _isRecording = false;
        _isCancelingSlide = false;
      });
    }

    if (audioPath == null || _activeItem == null) return;

    final typedDraft = _buildDraftFromForm();
    if (_hasUnsavedChanges(typedDraft)) {
      await widget.controller.saveDraftForReview(typedDraft);
    }

    await widget.controller.clearActiveFormDraft();

    if (widget.controller.backgroundVoiceUpload) {
      final scannedBarcode = _activeItem!.barcode;
      final itemId = _activeItem!.id;
      await widget.controller.enqueueAndProcessInBackground(
        zoneId: widget.zone.id,
        barcode: scannedBarcode,
        audioPath: audioPath,
        existingItemId: itemId,
      );
      await widget.controller.beepService.playSaveSuccessBeep();
      await _loadZoneItems();
      if (!mounted) return;
      setState(() {
        _activeItem = null;
        _activeCatalogProduct = null;
        _isEditingPersistedItem = false;
      });
      final hasKey = widget.controller.hasActiveAiKey;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 1400),
          content: Text(
            hasKey
                ? 'تم إرسال الصوت بالخلفية ($scannedBarcode) — امسح المادة التالية فوراً'
                : 'تم حفظ الصوت في الطابور الأوفلاين ($scannedBarcode) — امسح المادة التالية',
          ),
        ),
      );
      _refocusHidIfNeeded();
      return;
    }

    setState(() => _isProcessingVoice = true);
    final resultItem = await widget.controller.processAudioOrQueue(
      zoneId: widget.zone.id,
      barcode: _activeItem!.barcode,
      audioPath: audioPath,
      existingItemId: _activeItem!.id,
    );
    await _loadZoneItems();

    if (!mounted) return;
    setState(() {
      _isProcessingVoice = false;
      if (resultItem.status == StocktakeItemStatus.pendingAudio) {
        _activeItem = null;
        _activeCatalogProduct = null;
        _isEditingPersistedItem = false;
      } else {
        final extracted = <String>{
          if (resultItem.name.isNotEmpty) 'name',
          if (resultItem.rawPrice != null) 'price',
          if (resultItem.rawCost != null) 'cost',
          if (!resultItem.missingFields.contains('quantity')) 'quantity',
        };
        _populateFormFromItem(
          resultItem,
          extracted: extracted,
          isPersisted: true,
          catalogProduct: _activeCatalogProduct,
        );
      }
    });

    if (resultItem.status == StocktakeItemStatus.pendingAudio) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'تم حفظ التسجيل الصوتي محلياً في الطابور الأوفلاين — يمكنك متابعة الجرد فوراً!',
          ),
        ),
      );
    }
  }

  void _parseManualTextLocally() {
    final text = _manualVoiceCtrl.text.trim();
    if (text.isEmpty || _activeItem == null) return;
    final parsed = widget.controller.localParser.parse(text);
    final extracted = <String>{};
    setState(() {
      if (parsed.name != null) {
        _nameCtrl.text = parsed.name!;
        extracted.add('name');
      }
      if (parsed.quantity != null) {
        _qtyCtrl.text = formatEditableNumber(parsed.quantity!);
        extracted.add('quantity');
        _qtyErrorText = null;
      }
      _unit = parsed.unit;
      if (parsed.price != null) {
        _priceCtrl.text = formatEditableNumber(parsed.price!);
        _priceCurrency = parsed.priceCurrency;
        extracted.add('price');
        _priceErrorText = null;
      }
      if (parsed.cost != null) {
        _costCtrl.text = formatEditableNumber(parsed.cost!);
        _costCurrency = parsed.costCurrency;
        extracted.add('cost');
      }
      _categoryCtrl.text = parsed.category;
      _extractedFields = extracted;
    });
    _scheduleDraftAutosave();
  }

  Future<void> _toggleActiveAudioPlayback() async {
    final path = _activeItem?.audioPath;
    if (path == null || path.isEmpty) return;

    if (_isPlayingActiveAudio) {
      await widget.controller.beepService.stopRecordedAudio();
      if (mounted) setState(() => _isPlayingActiveAudio = false);
    } else {
      await widget.controller.beepService.playRecordedAudio(path);
      if (mounted) setState(() => _isPlayingActiveAudio = true);
    }
  }

  Future<void> _confirmCloseActiveForm() async {
    if (_activeItem == null) return;
    final draft = _buildDraftFromForm();
    if (_hasUnsavedChanges(draft)) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('إغلاق دون حفظ؟'),
          content: const Text(
            'يوجد تعديلات غير محفوظة على هذه المادة. هل تريد إغلاق البطاقة وتجاهل التعديلات؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('البقاء'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('إغلاق وتجاهل'),
            ),
          ],
        ),
      );
      if (discard != true) return;
    }

    await widget.controller.beepService.stopRecordedAudio();
    await widget.controller.clearActiveFormDraft();
    if (mounted) {
      setState(() {
        _activeItem = null;
        _activeCatalogProduct = null;
        _isEditingPersistedItem = false;
        _isPlayingActiveAudio = false;
      });
      _refocusHidIfNeeded();
    }
  }

  Future<void> _confirmDeleteActiveItem() async {
    final item = _activeItem;
    if (item == null || !_isEditingPersistedItem) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف المادة'),
        content: Text(
          'هل تريد حذف «${item.name.isEmpty ? item.barcode : item.name}» من هذا القسم؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.controller.beepService.stopRecordedAudio();
      await widget.controller.clearActiveFormDraft();
      final deleted = await widget.controller.deleteItem(
        item.id,
        deleteAudioFileNow: false,
      );
      await _loadZoneItems();
      if (!mounted) return;
      setState(() {
        _activeItem = null;
        _activeCatalogProduct = null;
        _isEditingPersistedItem = false;
        _isPlayingActiveAudio = false;
      });
      _refocusHidIfNeeded();

      if (deleted != null) {
        var undone = false;
        final controller = ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 5),
            content: Text(
              'تم حذف «${deleted.name.isEmpty ? deleted.barcode : deleted.name}»',
            ),
            action: SnackBarAction(
              label: 'تراجع',
              onPressed: () {
                undone = true;
                unawaited(widget.controller.restoreDeletedItem(deleted));
              },
            ),
          ),
        );
        unawaited(
          controller.closed.then((_) {
            if (!undone) {
              return widget.controller.finalizeAudioDeletion(deleted.audioPath);
            }
          }),
        );
      }
    }
  }

  Future<void> _saveCurrentItem() async {
    if (_activeItem == null) return;

    final parsedQty = parseLocalizedDouble(_qtyCtrl.text);
    final parsedPrice = parseLocalizedDouble(_priceCtrl.text);
    final qtyValid = parsedQty != null && parsedQty >= 0;
    final priceValid = parsedPrice != null && parsedPrice > 0;

    setState(() {
      _qtyErrorText = qtyValid ? null : 'أدخل كمية صالحة (0 أو أكبر)';
      _priceErrorText = priceValid ? null : 'أدخل سعر مبيع أكبر من صفر';
    });

    final draft = _buildDraftFromForm();
    if (draft.name.trim().isEmpty || !qtyValid || !priceValid) {
      await widget.controller.beepService.playErrorBeep();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'يرجى إدخال اسم المادة وكمية صالحة (0 أو أكبر) وسعر مبيع أكبر من صفر.',
          ),
        ),
      );
      return;
    }

    await widget.controller.clearActiveFormDraft();
    await widget.controller.saveItem(draft);
    await widget.controller.beepService.playSaveSuccessBeep();
    await _loadZoneItems();

    if (mounted) {
      setState(() {
        _activeItem = null;
        _activeCatalogProduct = null;
        _isEditingPersistedItem = false;
        _isPlayingActiveAudio = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 1),
          content: Text('تم حفظ «${draft.name}» بنجاح'),
        ),
      );
      _refocusHidIfNeeded();
    }
  }

  Future<void> _openAudioQueueScreen() async {
    if (_cameraEnabled) {
      try {
        await _scannerController?.stop();
      } catch (_) {}
      if (mounted && _torchOn) {
        setState(() => _torchOn = false);
      }
    }

    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => AudioQueueScreen(controller: widget.controller),
      ),
    );

    if (mounted) {
      await _loadZoneItems();
      if (_cameraEnabled) {
        try {
          await _scannerController?.start();
        } catch (_) {}
      }
      _refocusHidIfNeeded();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final reviewQueueCount = widget.controller.totalReviewQueueCount;
        final isUploadingBg = widget.controller.isBackgroundUploading;
        final parsedCount = widget.controller.parsedReadyCount;
        return Scaffold(
          appBar: AppBar(
            title: Text(widget.zone.name),
            actions: [
              if (reviewQueueCount > 0)
                TextButton.icon(
                  onPressed: _openAudioQueueScreen,
                  icon: isUploadingBg
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          parsedCount > 0
                              ? Icons.fact_check_rounded
                              : Icons.mic_rounded,
                          color: parsedCount > 0
                              ? Colors.green.shade700
                              : Colors.amber.shade800,
                        ),
                  label: Text(
                    '$reviewQueueCount',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              IconButton(
                tooltip: widget.controller.backgroundVoiceUpload
                    ? 'الإرسال السريع بالخلفية مفعّل (بدون انتظار)'
                    : 'الوضع العادي (انتظار الرد قبل المتابعة)',
                icon: Icon(
                  widget.controller.backgroundVoiceUpload
                      ? Icons.rocket_launch_rounded
                      : Icons.rocket_launch_outlined,
                  color: widget.controller.backgroundVoiceUpload
                      ? Colors.teal.shade700
                      : Colors.grey,
                ),
                onPressed: () {
                  final next = !widget.controller.backgroundVoiceUpload;
                  widget.controller
                      .updateSettings(backgroundVoiceUpload: next);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      duration: const Duration(seconds: 2),
                      content: Text(
                        next
                            ? 'تم تفعيل الإرسال السريع بالخلفية — سجّل وانتقل للمادة التالية فوراً'
                            : 'تم إيقاف الإرسال بالخلفية — سينتظر التطبيق رد الذكاء الاصطناعي قبل المتابعة',
                      ),
                    ),
                  );
                },
              ),
              IconButton(
                tooltip: widget.controller.autoSaveOnNextScan
                    ? 'الحفظ التلقائي مفعّل'
                    : 'الحفظ التلقائي متوقف',
                icon: Icon(
                  widget.controller.autoSaveOnNextScan
                      ? Icons.bolt_rounded
                      : Icons.bolt_outlined,
                  color: widget.controller.autoSaveOnNextScan
                      ? Colors.green.shade700
                      : Colors.grey,
                ),
                onPressed: () {
                  widget.controller.updateSettings(
                    autoSaveOnNextScan: !widget.controller.autoSaveOnNextScan,
                  );
                },
              ),
              IconButton(
                tooltip: _cameraEnabled
                    ? 'التبديل لوضع القارئ الخارجي HID فقط'
                    : 'تشغيل الكاميرا',
                icon: Icon(
                  _cameraEnabled
                      ? Icons.qr_code_scanner_rounded
                      : Icons.usb_rounded,
                ),
                onPressed: () {
                  setState(() {
                    _cameraEnabled = !_cameraEnabled;
                    if (!_cameraEnabled) _torchOn = false;
                  });
                  _refocusHidIfNeeded();
                },
              ),
            ],
          ),
          body: Column(
            children: [
              if (_recoverableDraft != null && _activeItem == null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                  child: Material(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.restore_rounded,
                              color: Colors.blue.shade800),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'توجد مسودة غير محفوظة (${_recoverableDraft!.barcode})',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: Colors.blue.shade900,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              await widget.controller.clearActiveFormDraft();
                              if (mounted) {
                                setState(() => _recoverableDraft = null);
                              }
                            },
                            child: const Text('تجاهل'),
                          ),
                          FilledButton.tonal(
                            onPressed: () =>
                                _restoreSavedDraft(_recoverableDraft!),
                            child: const Text('استعادة'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (_cameraEnabled)
                SizedBox(
                  height: _activeItem == null ? 230 : 140,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      MobileScanner(
                        controller: _ensureScannerController(),
                        onDetect: (capture) {
                          for (final barcode in capture.barcodes) {
                            final value = barcode.rawValue;
                            if (value != null && value.trim().isNotEmpty) {
                              _onBarcodeScanned(value, fromCamera: true);
                              break;
                            }
                          }
                        },
                      ),
                      Center(
                        child: Container(
                          width: 240,
                          height: 85,
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Colors.greenAccent,
                              width: 2.5,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 8,
                        left: 8,
                        child: CircleAvatar(
                          backgroundColor: Colors.black54,
                          child: IconButton(
                            icon: Icon(
                              _torchOn ? Icons.flash_on : Icons.flash_off,
                              color: Colors.white,
                            ),
                            onPressed: () async {
                              await _scannerController?.toggleTorch();
                              if (mounted) {
                                setState(() => _torchOn = !_torchOn);
                              }
                            },
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 4,
                        left: 24,
                        right: 24,
                        child: Row(
                          children: [
                            const Icon(Icons.zoom_out,
                                color: Colors.white, size: 18),
                            Expanded(
                              child: Slider(
                                value: _zoomFactor,
                                min: 0.0,
                                max: 1.0,
                                onChanged: (v) async {
                                  setState(() => _zoomFactor = v);
                                  await _scannerController?.setZoomScale(v);
                                },
                              ),
                            ),
                            const Icon(Icons.zoom_in,
                                color: Colors.white, size: 18),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('hid_barcode_input'),
                        controller: _hidController,
                        focusNode: _hidFocusNode,
                        textInputAction: TextInputAction.done,
                        decoration: InputDecoration(
                          isDense: true,
                          prefixIcon: const Icon(Icons.barcode_reader),
                          hintText:
                              'قارئ باركود USB/Bluetooth أو إدخال يدوي + Enter',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          suffixIcon: IconButton(
                            key: const Key('hid_submit_button'),
                            tooltip: 'تأكيد الباركود',
                            icon: const Icon(Icons.check_circle_outline),
                            onPressed: () {
                              final code = _hidController.text.trim();
                              if (code.isNotEmpty) {
                                _hidController.clear();
                                _onBarcodeScanned(code);
                              }
                            },
                          ),
                        ),
                        onSubmitted: (value) {
                          if (value.trim().isNotEmpty) {
                            _hidController.clear();
                            _onBarcodeScanned(value);
                            _refocusHidIfNeeded();
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.tonalIcon(
                      onPressed: _startItemWithoutBarcode,
                      icon: const Icon(Icons.tag_rounded, size: 18),
                      label: const Text('بدون باركود'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _activeItem != null
                    ? _buildActiveReviewPanel(context)
                    : _buildZoneItemsList(context),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildActiveReviewPanel(BuildContext context) {
    final item = _activeItem!;
    final draft = _buildDraftFromForm();
    final profit = draft.expectedUnitProfitSyp(widget.controller.exchangeRate);
    final eanCheck = BarcodeUtils.checkEanChecksum(item.barcode);
    final warnings = widget.controller.validateItem(
      draft,
      catalogProduct: _activeCatalogProduct,
    );

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .primaryContainer
                        .withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.qr_code_2_rounded, size: 20),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'باركود: ${item.barcode}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      if (profit != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: profit >= 0
                                ? Colors.green.shade100
                                : Colors.red.shade100,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'الربح: ${_fmtNum(profit)} ل.س',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: profit >= 0
                                  ? Colors.green.shade900
                                  : Colors.red.shade900,
                            ),
                          ),
                        ),
                      if (item.audioPath != null && item.audioPath!.isNotEmpty)
                        IconButton(
                          tooltip: 'الاستماع للتسجيل الصوتي',
                          icon: Icon(
                            _isPlayingActiveAudio
                                ? Icons.stop_circle_rounded
                                : Icons.play_circle_fill_rounded,
                            size: 22,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          onPressed: _toggleActiveAudioPlayback,
                        ),
                      if (_isEditingPersistedItem)
                        IconButton(
                          tooltip: 'حذف المادة',
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                            color: Colors.red.shade700,
                          ),
                          onPressed: _confirmDeleteActiveItem,
                        ),
                      IconButton(
                        tooltip: 'إغلاق البطاقة',
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: _confirmCloseActiveForm,
                      ),
                    ],
                  ),
                ),
                if (eanCheck == false) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF3CD),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.error_outline_rounded,
                            size: 18, color: Color(0xFF92400E)),
                        SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'تنبيه: خانة التدقيق في باركود EAN غير مطابقة — تحقق من الرقم.',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_activeCatalogProduct != null) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.teal.shade50,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.menu_book_rounded,
                            size: 18, color: Colors.teal.shade800),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'من كتالوج خير الشام — السعر السابق: '
                            '${formatEditableNumber(_activeCatalogProduct!.price)} '
                            '${_activeCatalogProduct!.priceCurrency == 'usd' ? '\$' : 'ل.س'}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.teal.shade900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (warnings.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      border: Border.all(color: Colors.orange.shade300),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: warnings
                          .map(
                            (w) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                children: [
                                  Icon(Icons.warning_amber_rounded,
                                      size: 16, color: Colors.orange.shade900),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      w.message,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.orange.shade900,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _manualVoiceCtrl,
                        onChanged: (_) => _scheduleDraftAutosave(),
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: 'النص المفرّغ أو كتابة جملة يدوية',
                          hintText:
                              'مثال: شاي العروسة 250 غرام، كرتونتين ضرب 12، مبيع 28 ألف',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.tonal(
                      onPressed: _parseManualTextLocally,
                      child: const Text('تحليل'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _buildStatusField(
                  fieldKey: const Key('item_name_field'),
                  controller: _nameCtrl,
                  label: 'اسم المادة (مع الوزن/الحجم)',
                  isFilled: _nameCtrl.text.trim().isNotEmpty,
                  isExtracted: _extractedFields.contains('name'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _buildStatusField(
                        fieldKey: const Key('item_qty_field'),
                        controller: _qtyCtrl,
                        focusNode: _qtyFocusNode,
                        label: 'الكمية',
                        errorText: _qtyErrorText,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        isFilled: parseLocalizedDouble(_qtyCtrl.text) != null &&
                            (parseLocalizedDouble(_qtyCtrl.text) ?? -1) >= 0,
                        isExtracted: _extractedFields.contains('quantity'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'piece', label: Text('قطعة')),
                        ButtonSegment(value: 'kg', label: Text('كيلو')),
                      ],
                      selected: {_unit},
                      onSelectionChanged: (s) {
                        setState(() => _unit = s.first);
                        _scheduleDraftAutosave();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _buildStatusField(
                        fieldKey: const Key('item_price_field'),
                        controller: _priceCtrl,
                        label: 'سعر المبيع',
                        errorText: _priceErrorText,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        isFilled:
                            (parseLocalizedDouble(_priceCtrl.text) ?? 0) > 0,
                        isExtracted: _extractedFields.contains('price'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'syp', label: Text('ل.س')),
                        ButtonSegment(value: 'usd', label: Text('\$')),
                      ],
                      selected: {_priceCurrency},
                      onSelectionChanged: (s) {
                        setState(() => _priceCurrency = s.first);
                        _scheduleDraftAutosave();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _buildStatusField(
                        fieldKey: const Key('item_cost_field'),
                        controller: _costCtrl,
                        label: 'سعر التكلفة / الجملة (اختياري)',
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        isFilled:
                            (parseLocalizedDouble(_costCtrl.text) ?? 0) > 0,
                        isExtracted: _extractedFields.contains('cost'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'syp', label: Text('ل.س')),
                        ButtonSegment(value: 'usd', label: Text('\$')),
                      ],
                      selected: {_costCurrency},
                      onSelectionChanged: (s) {
                        setState(() => _costCurrency = s.first);
                        _scheduleDraftAutosave();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _categoryCtrl,
                  onChanged: (_) => _scheduleDraftAutosave(),
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: 'التصنيف',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              boxShadow: const [
                BoxShadow(
                  color: Colors.black12,
                  blurRadius: 6,
                  offset: Offset(0, -2),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildPushToTalkBar(context),
                const SizedBox(height: 8),
                SizedBox(
                  height: 56,
                  child: FilledButton.icon(
                    onPressed: _saveCurrentItem,
                    icon: const Icon(Icons.check_circle_rounded),
                    label: const Text(
                      'حفظ المادة والمتابعة',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPushToTalkBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_isProcessingVoice) {
      return Container(
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            SizedBox(width: 12),
            Text(
              'جاري التفريغ الذكي...',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      );
    }

    return GestureDetector(
      onLongPressStart: (_) => _startPttRecording(),
      onLongPressMoveUpdate: (details) {
        if (!_isRecording) return;
        final shouldCancel = details.localOffsetFromOrigin.dx.abs() > 80;
        if (shouldCancel != _isCancelingSlide) {
          setState(() => _isCancelingSlide = shouldCancel);
        }
      },
      onLongPressEnd: (_) => _finishPttRecording(cancelled: _isCancelingSlide),
      onLongPressCancel: () => _finishPttRecording(cancelled: true),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: _isRecording
              ? (_isCancelingSlide
                  ? Colors.red.shade700
                  : const Color(0xFF0A5C44))
              : const Color(0xFF0F6E52),
          borderRadius: BorderRadius.circular(16),
        ),
        child: _isRecording
            ? Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.fiber_manual_record,
                              color: Colors.redAccent, size: 16),
                          const SizedBox(width: 6),
                          Text(
                            '${_formatDuration(_recordDuration)} / 01:00',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        _isCancelingSlide
                            ? 'اترك الإصبع للإلغاء'
                            : 'اسحب جانبياً للإلغاء ◄',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 24,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: _waveBars
                          .map(
                            (amp) => AnimatedContainer(
                              duration: const Duration(milliseconds: 80),
                              width: 4,
                              height: (amp * 22).clamp(4.0, 22.0),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ],
              )
            : const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.mic_rounded, color: Colors.white, size: 26),
                  SizedBox(width: 10),
                  Text(
                    'اضغط مع الاستمرار للتحدث (Push-to-Talk)',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildStatusField({
    Key? fieldKey,
    required TextEditingController controller,
    required String label,
    required bool isFilled,
    required bool isExtracted,
    FocusNode? focusNode,
    String? errorText,
    TextInputType? keyboardType,
  }) {
    final Color borderColor = errorText != null
        ? Colors.red.shade700
        : (isFilled
            ? (isExtracted ? Colors.green.shade700 : Colors.teal.shade700)
            : Colors.amber.shade800);

    return TextField(
      key: fieldKey,
      controller: controller,
      focusNode: focusNode,
      keyboardType: keyboardType,
      onChanged: (_) {
        setState(() {
          if (controller == _qtyCtrl) _qtyErrorText = null;
          if (controller == _priceCtrl) _priceErrorText = null;
        });
        _scheduleDraftAutosave();
      },
      decoration: InputDecoration(
        isDense: true,
        labelText: label,
        errorText: errorText,
        suffixIcon: Icon(
          isFilled ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
          color: borderColor,
          size: 20,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor, width: 1.6),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor, width: 2.2),
        ),
      ),
    );
  }

  Widget _buildZoneItemsList(BuildContext context) {
    if (_zoneItems.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'وجّه الكاميرا نحو أي باركود أو استخدم القارئ الخارجي أو زر «بدون باركود» لبدء جرد هذا القسم.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black54, fontSize: 15),
          ),
        ),
      );
    }

    final q = _searchQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _zoneItems
        : _zoneItems
            .where(
              (item) =>
                  item.name.toLowerCase().contains(q) ||
                  item.barcode.toLowerCase().contains(q) ||
                  item.category.toLowerCase().contains(q),
            )
            .toList();

    return Column(
      children: [
        if (_zoneItems.length > 4)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _searchQuery = v),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                hintText: 'بحث في مواد هذا القسم (الاسم أو الباركود)...',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
              ),
            ),
          ),
        Expanded(
          child: filtered.isEmpty
              ? const Center(
                  child: Text(
                    'لا توجد نتائج مطابقة للبحث.',
                    style: TextStyle(color: Colors.black54),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final item = filtered[index];
                    final isPending =
                        item.status == StocktakeItemStatus.pendingAudio;
                    final isParsed = item.status == StocktakeItemStatus.parsed;
                    final isUploading =
                        widget.controller.isItemUploadingInBackground(item.id);
                    final statusLabel = isPending
                        ? (isUploading ? 'قيد التفريغ' : 'بانتظار التفريغ')
                        : (isParsed ? 'للمراجعة' : 'محفوظ');

                    return Card(
                      elevation: 0.5,
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isPending
                              ? const Color(0xFFFFF3CD)
                              : (isParsed
                                  ? Colors.blue.shade50
                                  : Colors.green.shade50),
                          child: isUploading
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  isPending
                                      ? Icons.mic_none_rounded
                                      : (isParsed
                                          ? Icons.fact_check_outlined
                                          : Icons.check_rounded),
                                  color: isPending
                                      ? const Color(0xFFB45309)
                                      : (isParsed
                                          ? Colors.blue.shade800
                                          : Colors.green.shade800),
                                ),
                        ),
                        title: Text(
                          item.name.isEmpty
                              ? (isUploading
                                  ? 'جاري التفريغ بالخلفية...'
                                  : 'تسجيل صوتي بانتظار التفريغ')
                              : item.name,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          '$statusLabel • ${item.barcode} • ${_fmtNum(item.effectiveQuantity)} ${item.unit == 'kg' ? 'كيلو' : 'قطعة'}'
                          '${item.rawPrice != null ? ' • ${_fmtNum(item.rawPrice!)} ${item.priceCurrency == 'usd' ? '\$' : 'ل.س'}' : ''}',
                        ),
                        onTap: () async {
                          final catalog = await widget.controller
                              .findCatalogByBarcode(item.barcode);
                          if (!mounted) return;
                          setState(() {
                            _populateFormFromItem(
                              item,
                              isPersisted: true,
                              catalogProduct: catalog,
                              extracted: {
                                if (item.name.isNotEmpty) 'name',
                                if (item.rawPrice != null) 'price',
                                if (item.rawCost != null) 'cost',
                                'quantity',
                              },
                            );
                          });
                        },
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  static String _formatDuration(Duration d) {
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  static String _fmtNum(double v) {
    if (v == v.roundToDouble()) return v.round().toString();
    return v.toStringAsFixed(2);
  }
}
