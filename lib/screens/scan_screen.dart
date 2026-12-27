import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../models/stocktake_item.dart';
import '../models/zone.dart';
import '../services/audio_recorder_service.dart';
import '../services/number_parser.dart';
import '../state/stocktake_controller.dart';
import 'audio_queue_screen.dart';

class ScanScreen extends StatefulWidget {
  final StocktakeController controller;
  final Zone zone;

  const ScanScreen({
    super.key,
    required this.controller,
    required this.zone,
  });

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final MobileScannerController _scannerController = MobileScannerController(
    formats: const [
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.upcA,
      BarcodeFormat.code128,
      BarcodeFormat.qrCode,
    ],
    detectionSpeed: DetectionSpeed.normal,
  );

  final AudioRecorderService _recorder = AudioRecorderService();
  final TextEditingController _hidController = TextEditingController();
  final FocusNode _hidFocusNode = FocusNode();
  final TextEditingController _searchCtrl = TextEditingController();

  // Review form controllers
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _qtyCtrl = TextEditingController(text: '1');
  final TextEditingController _priceCtrl = TextEditingController();
  final TextEditingController _costCtrl = TextEditingController();
  final TextEditingController _categoryCtrl = TextEditingController(text: 'عام');
  final TextEditingController _manualVoiceCtrl = TextEditingController();

  bool _cameraEnabled = true;
  bool _torchOn = false;
  double _zoomFactor = 0.0;

  StocktakeItem? _activeItem;
  bool _isEditingPersistedItem = false;
  String _priceCurrency = 'syp';
  String _costCurrency = 'syp';
  String _unit = 'piece';
  Set<String> _extractedFields = {};

  bool _isStartingRecord = false;
  bool _stopRequestedBeforeStart = false;
  bool _isRecording = false;
  bool _isCancelingSlide = false;
  bool _isProcessingVoice = false;
  bool _isPlayingActiveAudio = false;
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
    widget.controller.addListener(_onControllerUpdated);
    _audioCompleteSub = widget.controller.beepService.onAudioComplete.listen((_) {
      if (mounted && _isPlayingActiveAudio) {
        setState(() => _isPlayingActiveAudio = false);
      }
    });
    _loadZoneItems();
  }

  void _onControllerUpdated() {
    if (mounted) {
      _loadZoneItems();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerUpdated);
    _audioCompleteSub?.cancel();
    widget.controller.beepService.stopRecordedAudio();
    _recordTimer?.cancel();
    _ampSub?.cancel();
    _recorder.dispose();
    _scannerController.dispose();
    _hidController.dispose();
    _hidFocusNode.dispose();
    _searchCtrl.dispose();
    _nameCtrl.dispose();
    _qtyCtrl.dispose();
    _priceCtrl.dispose();
    _costCtrl.dispose();
    _categoryCtrl.dispose();
    _manualVoiceCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadZoneItems() async {
    final items = await widget.controller.getItemsByZone(widget.zone.id);
    if (mounted) {
      setState(() => _zoneItems = items);
    }
  }

  StocktakeItem _buildDraftFromForm() {
    final existing = _activeItem!;
    final parsedQty = parseLocalizedDouble(_qtyCtrl.text) ?? 1;
    final parsedPrice = parseLocalizedDouble(_priceCtrl.text);
    final parsedCost = parseLocalizedDouble(_costCtrl.text);

    return existing.copyWith(
      name: _nameCtrl.text.trim(),
      quantity: parsedQty <= 0 ? 1 : parsedQty,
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
      updatedAt: DateTime.now().toUtc(),
    );
  }

  void _populateFormFromItem(
    StocktakeItem item, {
    Set<String> extracted = const {},
    bool isPersisted = false,
  }) {
    _activeItem = item;
    _isEditingPersistedItem = isPersisted;
    _isPlayingActiveAudio = false;
    _nameCtrl.text = item.name;
    _qtyCtrl.text = item.quantity == item.quantity.roundToDouble()
        ? item.quantity.round().toString()
        : item.quantity.toString();
    _priceCtrl.text = item.rawPrice == null ? '' : _fmtNum(item.rawPrice!);
    _costCtrl.text = item.rawCost == null ? '' : _fmtNum(item.rawCost!);
    _categoryCtrl.text = item.category;
    _manualVoiceCtrl.text = item.transcript ?? '';
    _priceCurrency = item.priceCurrency;
    _costCurrency = item.costCurrency;
    _unit = item.unit;
    _extractedFields = Set<String>.from(extracted);
  }

  Future<void> _onBarcodeScanned(String rawCode) async {
    final code = rawCode.trim();
    if (code.isEmpty ||
        _isScanningBusy ||
        _handlingDuplicate ||
        _isRecording ||
        _isStartingRecord ||
        _isProcessingVoice) {
      return;
    }

    final now = DateTime.now();
    if (_lastScannedCode == code &&
        _lastScanTime != null &&
        now.difference(_lastScanTime!) < const Duration(milliseconds: 1600)) {
      return;
    }
    _lastScannedCode = code;
    _lastScanTime = now;

    _isScanningBusy = true;
    try {
      // Auto-Save on Next Scan if current item is complete and different barcode
      if (_activeItem != null &&
          _activeItem!.barcode != code &&
          widget.controller.autoSaveOnNextScan) {
        final draft = _buildDraftFromForm();
        if (draft.isCompleteForAutoSave) {
          await widget.controller.saveItem(draft);
          await widget.controller.beepService.playSaveSuccessBeep();
          await _loadZoneItems();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 1),
                content: Text('تم الحفظ التلقائي: ${draft.name}'),
              ),
            );
          }
        }
      }

      // Check Duplicate Barcode across ALL zones
      final duplicates = await widget.controller.findByBarcode(code);
      if (duplicates.isNotEmpty) {
        _handlingDuplicate = true;
        await widget.controller.beepService.playDuplicateBeep();
        if (mounted) {
          await _showDuplicateGuardDialog(duplicates.first);
        }
        _handlingDuplicate = false;
        return;
      }

      // Reserve new barcode immediately
      await widget.controller.beepService.playNewBarcodeBeep();
      final utcNow = DateTime.now().toUtc();
      final newItem = StocktakeItem(
        id: 'item_${utcNow.microsecondsSinceEpoch}',
        zoneId: widget.zone.id,
        barcode: code,
        status: StocktakeItemStatus.parsed,
        createdAt: utcNow,
        updatedAt: utcNow,
      );

      if (mounted) {
        setState(() {
          _populateFormFromItem(newItem, isPersisted: false);
        });
      }
    } finally {
      _isScanningBusy = false;
    }
  }

  Future<void> _showDuplicateGuardDialog(StocktakeItem existing) async {
    final zoneName = widget.controller.zoneNameById(existing.zoneId);

    final result = await showModalBottomSheet<_DuplicateActionResult>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => _DuplicateGuardSheet(
        existing: existing,
        zoneName: zoneName,
      ),
    );

    if (result == null) return;

    if (result.type == 'inc_1') {
      await widget.controller.incrementItemQuantity(existing, 1);
      await widget.controller.beepService.playSaveSuccessBeep();
      await _loadZoneItems();
    } else if (result.type == 'inc_custom') {
      final delta = result.customDelta ?? 0;
      if (delta > 0) {
        await widget.controller.incrementItemQuantity(existing, delta);
        await widget.controller.beepService.playSaveSuccessBeep();
        await _loadZoneItems();
      }
    } else if (result.type == 'edit') {
      if (mounted) {
        setState(() {
          _populateFormFromItem(
            existing,
            isPersisted: true,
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

  // Push-to-Talk Recording (race-safe & zero audible beep inside audio)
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

    final path = await _recorder.startRecording();
    _isStartingRecord = false;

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

    // User released finger before mic finished initializing -> cancel cleanly
    if (!mounted || _stopRequestedBeforeStart) {
      _stopRequestedBeforeStart = false;
      await _recorder.cancelRecording();
      return;
    }

    // Haptic-only cue so no beep tone contaminates the beginning of the recording
    await widget.controller.beepService.playRecordingStartHaptic();
    if (!mounted) return;
    setState(() {
      _isRecording = true;
      _isCancelingSlide = false;
      _recordDuration = Duration.zero;
    });

    _recordTimer?.cancel();
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {
          _recordDuration += const Duration(seconds: 1);
        });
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

  Future<void> _finishPttRecording({required bool cancelled}) async {
    if (_isStartingRecord) {
      _stopRequestedBeforeStart = true;
      return;
    }
    if (!_isRecording) return;

    _recordTimer?.cancel();
    _ampSub?.cancel();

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

    // Keep mic open briefly (300ms) so the last spoken word is never clipped
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final audioPath = await _recorder.stopRecording();
    if (mounted) {
      setState(() {
        _isRecording = false;
        _isCancelingSlide = false;
      });
    }

    if (audioPath == null || _activeItem == null) return;

    // Fast fire-and-forget mode: send in background and move to next barcode immediately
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
        // Saved offline in queue; clear active card so user can scan next immediately
        _activeItem = null;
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
        _qtyCtrl.text = _fmtNum(parsed.quantity!);
        extracted.add('quantity');
      }
      _unit = parsed.unit;
      if (parsed.price != null) {
        _priceCtrl.text = _fmtNum(parsed.price!);
        _priceCurrency = parsed.priceCurrency;
        extracted.add('price');
      }
      if (parsed.cost != null) {
        _costCtrl.text = _fmtNum(parsed.cost!);
        _costCurrency = parsed.costCurrency;
        extracted.add('cost');
      }
      _categoryCtrl.text = parsed.category;
      _extractedFields = extracted;
    });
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
      await widget.controller.deleteItem(item.id);
      await _loadZoneItems();
      if (mounted) {
        setState(() {
          _activeItem = null;
          _isEditingPersistedItem = false;
          _isPlayingActiveAudio = false;
        });
      }
    }
  }

  Future<void> _saveCurrentItem() async {
    if (_activeItem == null) return;
    final draft = _buildDraftFromForm();
    if (draft.name.trim().isEmpty ||
        draft.rawPrice == null ||
        draft.rawPrice! <= 0) {
      await widget.controller.beepService.playErrorBeep();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'يرجى إدخال اسم المادة وسعر مبيع صالح (أكبر من صفر) قبل الحفظ.',
          ),
        ),
      );
      return;
    }

    await widget.controller.saveItem(draft);
    await widget.controller.beepService.playSaveSuccessBeep();
    await _loadZoneItems();

    if (mounted) {
      setState(() {
        _activeItem = null;
        _isEditingPersistedItem = false;
        _isPlayingActiveAudio = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 1),
          content: Text('تم حفظ «${draft.name}» بنجاح'),
        ),
      );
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
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            AudioQueueScreen(controller: widget.controller),
                      ),
                    ).then((_) => _loadZoneItems());
                  },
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
                  setState(() => _cameraEnabled = !_cameraEnabled);
                  if (!_cameraEnabled) {
                    _hidFocusNode.requestFocus();
                  }
                },
              ),
            ],
          ),
          body: Column(
            children: [
              // Camera or HID Scanner Panel
              if (_cameraEnabled)
                SizedBox(
                  height: _activeItem == null ? 240 : 145,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      MobileScanner(
                        controller: _scannerController,
                        onDetect: (capture) {
                          for (final barcode in capture.barcodes) {
                            final value = barcode.rawValue;
                            if (value != null && value.trim().isNotEmpty) {
                              _onBarcodeScanned(value);
                              break;
                            }
                          }
                        },
                      ),
                      // Center scan frame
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
                      // Flash & Zoom overlay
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
                              await _scannerController.toggleTorch();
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
                                  await _scannerController.setZoomScale(v);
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
              // Always-available USB / Bluetooth HID barcode input
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                child: TextField(
                  controller: _hidController,
                  focusNode: _hidFocusNode,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.barcode_reader),
                    hintText:
                        'قارئ الباركود الخارجي USB/Bluetooth أو إدخال يدوي + Enter',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    suffixIcon: IconButton(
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
                      if (!_cameraEnabled) {
                        _hidFocusNode.requestFocus();
                      }
                    }
                  },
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

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Barcode Header with optional audio playback & delete buttons
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Theme.of(context)
                  .colorScheme
                  .primaryContainer
                  .withValues(alpha: 0.5),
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
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () {
                    widget.controller.beepService.stopRecordedAudio();
                    setState(() {
                      _activeItem = null;
                      _isEditingPersistedItem = false;
                      _isPlayingActiveAudio = false;
                    });
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Push-to-Talk Big Thumb Button with Slide-to-Cancel & Waveform
          _buildPushToTalkBar(context),
          const SizedBox(height: 10),

          // Manual text + local Arabic parser
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _manualVoiceCtrl,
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

          // Color-coded fields: Green = extracted/valid, Amber = missing
          _buildStatusField(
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
                  controller: _qtyCtrl,
                  label: 'الكمية',
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  isFilled: (parseLocalizedDouble(_qtyCtrl.text) ?? 0) > 0,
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
                onSelectionChanged: (s) => setState(() => _unit = s.first),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Price row with independent currency toggle
          Row(
            children: [
              Expanded(
                child: _buildStatusField(
                  controller: _priceCtrl,
                  label: 'سعر المبيع',
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  isFilled: (parseLocalizedDouble(_priceCtrl.text) ?? 0) > 0,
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
                onSelectionChanged: (s) =>
                    setState(() => _priceCurrency = s.first),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Cost row with independent currency toggle
          Row(
            children: [
              Expanded(
                child: _buildStatusField(
                  controller: _costCtrl,
                  label: 'سعر التكلفة / الجملة (اختياري)',
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  isFilled: (parseLocalizedDouble(_costCtrl.text) ?? 0) > 0,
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
                onSelectionChanged: (s) =>
                    setState(() => _costCurrency = s.first),
              ),
            ],
          ),
          const SizedBox(height: 8),

          TextField(
            controller: _categoryCtrl,
            decoration: InputDecoration(
              isDense: true,
              labelText: 'التصنيف',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          const SizedBox(height: 14),

          FilledButton.icon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _saveCurrentItem,
            icon: const Icon(Icons.check_circle_rounded),
            label: const Text(
              'حفظ المادة والمتابعة',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPushToTalkBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_isProcessingVoice) {
      return Container(
        padding: const EdgeInsets.all(14),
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: _isRecording
              ? (_isCancelingSlide
                  ? Colors.red.shade700
                  : const Color(0xFF0F6E52))
              : scheme.primary,
          borderRadius: BorderRadius.circular(18),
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
                            _formatDuration(_recordDuration),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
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
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 28,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: _waveBars
                          .map(
                            (amp) => AnimatedContainer(
                              duration: const Duration(milliseconds: 80),
                              width: 4,
                              height: (amp * 26).clamp(4.0, 26.0),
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
                  Icon(Icons.mic_rounded, color: Colors.white, size: 28),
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
    required TextEditingController controller,
    required String label,
    required bool isFilled,
    required bool isExtracted,
    TextInputType? keyboardType,
  }) {
    final Color borderColor = isFilled
        ? (isExtracted ? Colors.green.shade600 : Colors.teal.shade600)
        : Colors.amber.shade700;

    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        isDense: true,
        labelText: label,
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
            'وجّه الكاميرا نحو أي باركود أو استخدم القارئ الخارجي لبدء جرد هذا القسم.',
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
                          '${item.barcode} • ${_fmtNum(item.quantity)} ${item.unit == 'kg' ? 'كيلو' : 'قطعة'}'
                          '${item.rawPrice != null ? ' • ${_fmtNum(item.rawPrice!)} ${item.priceCurrency == 'usd' ? '\$' : 'ل.س'}' : ''}',
                        ),
                        onTap: () {
                          setState(() {
                            _populateFormFromItem(
                              item,
                              isPersisted: true,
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

class _DuplicateActionResult {
  final String type;
  final double? customDelta;

  const _DuplicateActionResult(this.type, {this.customDelta});
}

class _DuplicateGuardSheet extends StatefulWidget {
  final StocktakeItem existing;
  final String zoneName;

  const _DuplicateGuardSheet({
    required this.existing,
    required this.zoneName,
  });

  @override
  State<_DuplicateGuardSheet> createState() => _DuplicateGuardSheetState();
}

class _DuplicateGuardSheetState extends State<_DuplicateGuardSheet> {
  final TextEditingController _customQtyCtrl = TextEditingController(text: '1');

  @override
  void dispose() {
    _customQtyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    final qtyText = existing.quantity == existing.quantity.roundToDouble()
        ? existing.quantity.round().toString()
        : existing.quantity.toStringAsFixed(2);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        18,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded,
                  color: Colors.amber.shade800, size: 28),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'تنبيه: باركود مكرر!',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  existing.name.isEmpty
                      ? 'تسجيل بانتظار التفريغ'
                      : existing.name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text('الباركود: ${existing.barcode}'),
                Text('القسم: ${widget.zoneName}'),
                Text(
                  'الكمية الحالية: $qtyText ${existing.unit == 'kg' ? 'كيلو' : 'قطعة'}',
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => Navigator.pop(
                    context,
                    const _DuplicateActionResult('inc_1'),
                  ),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('زيادة +1'),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 90,
                child: TextField(
                  controller: _customQtyCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'إضافة',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              FilledButton.tonal(
                onPressed: () => Navigator.pop(
                  context,
                  _DuplicateActionResult(
                    'inc_custom',
                    customDelta: parseLocalizedDouble(_customQtyCtrl.text),
                  ),
                ),
                child: const Text('تطبيق'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(
              context,
              const _DuplicateActionResult('edit'),
            ),
            icon: const Icon(Icons.edit_outlined),
            label: const Text('فتح المادة وتعديلها'),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              const _DuplicateActionResult('ignore'),
            ),
            child: const Text('تجاهل المسح'),
          ),
        ],
      ),
    );
  }
}
