import 'package:flutter/material.dart';

import '../models/stocktake_item.dart';
import '../services/gemini_voice_service.dart';
import '../state/stocktake_controller.dart';

class AudioQueueScreen extends StatefulWidget {
  final StocktakeController controller;

  const AudioQueueScreen({super.key, required this.controller});

  @override
  State<AudioQueueScreen> createState() => _AudioQueueScreenState();
}

class _AudioQueueScreenState extends State<AudioQueueScreen> {
  String? _playingItemId;
  String? _retranscribingItemId;

  @override
  void dispose() {
    widget.controller.beepService.stopRecordedAudio();
    super.dispose();
  }

  Future<void> _togglePlay(StocktakeItem item) async {
    final path = item.audioPath;
    if (path == null || path.isEmpty) return;

    if (_playingItemId == item.id) {
      await widget.controller.beepService.stopRecordedAudio();
      setState(() => _playingItemId = null);
    } else {
      await widget.controller.beepService.playRecordedAudio(path);
      setState(() => _playingItemId = item.id);
    }
  }

  Future<void> _runBatchGemini() async {
    if (!widget.controller.hasActiveAiKey) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'يرجى إضافة مفتاح API للمزوّد المختار (${widget.controller.activeProviderLabel}) من شاشة الإعدادات.',
          ),
        ),
      );
      return;
    }

    final report = await widget.controller.processAllPendingAudio();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'اكتمل التفريغ: نجح ${report.succeeded} من ${report.total}'
          '${report.failed > 0 ? ' (فشل ${report.failed}: ${report.lastError ?? ''})' : ''}',
        ),
      ),
    );
  }

  Future<void> _confirmSaveAllReady(int count) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اعتماد وحفظ الكل'),
        content: Text(
          'هل تريد اعتماد وإضافة جميع المواد الجاهزة والمكتملة ($count مادة) إلى الجرد النهائي دفعة واحدة؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('اعتماد وحفظ الكل'),
          ),
        ],
      ),
    );

    if (ok == true) {
      final saved = await widget.controller.saveAllReadyParsedItems();
      await widget.controller.beepService.playSaveSuccessBeep();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم اعتماد وحفظ $saved مادة بنجاح')),
      );
    }
  }

  Future<void> _quickSaveSingle(StocktakeItem item) async {
    await widget.controller.saveItem(item);
    await widget.controller.beepService.playSaveSuccessBeep();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 1),
        content: Text('تم حفظ «${item.name}»'),
      ),
    );
  }

  Future<void> _retranscribeItem(StocktakeItem item) async {
    if (_retranscribingItemId != null) return;
    if (!widget.controller.hasActiveAiKey) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'يرجى إضافة مفتاح API للمزوّد المختار (${widget.controller.activeProviderLabel}) من شاشة الإعدادات.',
          ),
        ),
      );
      return;
    }

    setState(() => _retranscribingItemId = item.id);
    try {
      await widget.controller.retranscribeSingleItem(
        item,
        allowFallback: false,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            'تمت إعادة التفريغ بنجاح عبر ${widget.controller.activeProviderLabel}',
          ),
        ),
      );
    } on GeminiVoiceException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّرت إعادة التفريغ: ${e.message}')),
      );
    } finally {
      if (mounted) {
        setState(() => _retranscribingItemId = null);
      }
    }
  }

  Future<void> _confirmDeleteItem(StocktakeItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف التسجيل'),
        content: Text(
          'هل تريد حذف تسجيل الباركود ${item.barcode} نهائياً؟',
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
      await widget.controller.deleteItem(item.id);
    }
  }

  Future<void> _editAndSaveItem(StocktakeItem item) async {
    final nameCtrl = TextEditingController(text: item.name);
    final qtyCtrl = TextEditingController(text: _fmtNum(item.quantity));
    final priceCtrl = TextEditingController(
      text: item.rawPrice == null ? '' : _fmtNum(item.rawPrice!),
    );
    final costCtrl = TextEditingController(
      text: item.rawCost == null ? '' : _fmtNum(item.rawCost!),
    );
    final categoryCtrl = TextEditingController(text: item.category);
    String priceCurrency = item.priceCurrency;
    String costCurrency = item.costCurrency;
    String unit = item.unit;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'مراجعة وحفظ المادة (${item.barcode})',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (item.audioPath != null && item.audioPath!.isNotEmpty)
                      IconButton(
                        tooltip: 'الاستماع للتسجيل',
                        icon: Icon(
                          _playingItemId == item.id
                              ? Icons.stop_circle_rounded
                              : Icons.play_circle_fill_rounded,
                          color: Theme.of(ctx).colorScheme.primary,
                        ),
                        onPressed: () async {
                          await _togglePlay(item);
                          if (ctx.mounted) {
                            setSheetState(() {});
                          }
                        },
                      ),
                  ],
                ),
                if (item.transcript != null && item.transcript!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text('النص المفرّغ: ${item.transcript}'),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'اسم المادة (مع الوزن/الحجم)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'الكمية',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'piece', label: Text('قطعة')),
                        ButtonSegment(value: 'kg', label: Text('كيلو')),
                      ],
                      selected: {unit},
                      onSelectionChanged: (s) =>
                          setSheetState(() => unit = s.first),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'سعر المبيع',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'syp', label: Text('ل.س')),
                        ButtonSegment(value: 'usd', label: Text('\$')),
                      ],
                      selected: {priceCurrency},
                      onSelectionChanged: (s) =>
                          setSheetState(() => priceCurrency = s.first),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: costCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'سعر التكلفة (اختياري)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'syp', label: Text('ل.س')),
                        ButtonSegment(value: 'usd', label: Text('\$')),
                      ],
                      selected: {costCurrency},
                      onSelectionChanged: (s) =>
                          setSheetState(() => costCurrency = s.first),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: categoryCtrl,
                  decoration: const InputDecoration(
                    labelText: 'التصنيف',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () {
                    if (nameCtrl.text.trim().isEmpty ||
                        (double.tryParse(priceCtrl.text.trim()) ?? 0) <= 0) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'يرجى إدخال اسم المادة وسعر المبيع قبل الحفظ.',
                          ),
                        ),
                      );
                      return;
                    }
                    Navigator.pop(ctx, true);
                  },
                  icon: const Icon(Icons.check_circle_rounded),
                  label: const Text('تأكيد وإضافة المادة'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (saved == true) {
      final parsedPrice = double.tryParse(priceCtrl.text.trim());
      final parsedCost = double.tryParse(costCtrl.text.trim());
      final updated = item.copyWith(
        name: nameCtrl.text.trim(),
        quantity: double.tryParse(qtyCtrl.text.trim()) ?? item.quantity,
        unit: unit,
        rawPrice: parsedPrice,
        clearRawPrice: parsedPrice == null,
        priceCurrency: priceCurrency,
        rawCost: parsedCost,
        clearRawCost: parsedCost == null,
        costCurrency: costCurrency,
        category: categoryCtrl.text.trim().isEmpty
            ? 'عام'
            : categoryCtrl.text.trim(),
      );
      await widget.controller.saveItem(updated);
      await widget.controller.beepService.playSaveSuccessBeep();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final queue = widget.controller.queueItems;
        final pendingCount = widget.controller.pendingAudioCount;
        final parsedCount = widget.controller.parsedReadyCount;
        final readyCompleteCount = queue
            .where(
              (i) =>
                  i.status == StocktakeItemStatus.parsed &&
                  i.isCompleteForAutoSave,
            )
            .length;
        final isProcessing = widget.controller.isProcessingQueue;
        final isBgUploading = widget.controller.isBackgroundUploading;
        final progress = widget.controller.queueTotalCount == 0
            ? 0.0
            : widget.controller.queueProcessedCount /
                widget.controller.queueTotalCount;

        // Show parsed items ready for review first, then pending_audio items
        final sortedQueue = [
          ...queue.where((i) => i.status == StocktakeItemStatus.parsed),
          ...queue.where((i) => i.status == StocktakeItemStatus.pendingAudio),
        ];

        return Scaffold(
          appBar: AppBar(
            title: const Text('طابور التفريغ والمراجعة'),
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Summary chips
                    Row(
                      children: [
                        Expanded(
                          child: _QueueBadge(
                            label: 'جاهز للمراجعة',
                            count: parsedCount,
                            color: Colors.green.shade50,
                            textColor: Colors.green.shade900,
                            icon: Icons.fact_check_rounded,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _QueueBadge(
                            label: 'بانتظار التفريغ',
                            count: pendingCount,
                            color: const Color(0xFFFFF3CD),
                            textColor: const Color(0xFF92400E),
                            icon: Icons.mic_none_rounded,
                          ),
                        ),
                      ],
                    ),
                    if (isBgUploading) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.teal.shade50,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'جاري التفريغ بالخلفية (${widget.controller.backgroundInFlightCount} قيد المعالجة)...',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: Colors.teal.shade900,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const LinearProgressIndicator(),
                          ],
                        ),
                      ),
                    ],
                    if (widget.controller.lastBackgroundError != null &&
                        pendingCount > 0 &&
                        !isBgUploading) ...[
                      const SizedBox(height: 8),
                      Text(
                        'آخر خطأ بالخلفية: ${widget.controller.lastBackgroundError}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.red.shade700,
                        ),
                      ),
                    ],
                    if (readyCompleteCount > 0) ...[
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          backgroundColor: Colors.green.shade700,
                        ),
                        onPressed: () =>
                            _confirmSaveAllReady(readyCompleteCount),
                        icon: const Icon(Icons.done_all_rounded),
                        label: Text(
                          'اعتماد وحفظ كل الجاهز ($readyCompleteCount)',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                    if (pendingCount > 0) ...[
                      const SizedBox(height: 8),
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: (isProcessing || isBgUploading)
                            ? null
                            : _runBatchGemini,
                        icon: const Icon(Icons.auto_awesome_rounded),
                        label: Text(
                          isProcessing
                              ? 'جاري التفريغ (${widget.controller.queueProcessedCount}/${widget.controller.queueTotalCount})...'
                              : 'تفريغ المعلّق الآن ($pendingCount)',
                        ),
                      ),
                    ],
                    if (isProcessing) ...[
                      const SizedBox(height: 8),
                      LinearProgressIndicator(value: progress),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: sortedQueue.isEmpty
                    ? const Center(
                        child: Text(
                          'لا توجد مواد معلّقة أو بانتظار المراجعة حالياً.',
                          style: TextStyle(color: Colors.black54, fontSize: 15),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: sortedQueue.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final item = sortedQueue[index];
                          final isPending =
                              item.status == StocktakeItemStatus.pendingAudio;
                          final isUploading = widget.controller
                              .isItemUploadingInBackground(item.id);
                          final isPlaying = _playingItemId == item.id;
                          final profit = item.expectedUnitProfitSyp(
                            widget.controller.exchangeRate,
                          );

                          return Card(
                            elevation: 1,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(
                                color: isPending
                                    ? Colors.amber.shade400
                                    : (item.isCompleteForAutoSave
                                        ? Colors.green.shade400
                                        : Colors.orange.shade400),
                                width: 1.3,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      if (item.audioPath != null &&
                                          item.audioPath!.isNotEmpty)
                                        IconButton(
                                          icon: Icon(
                                            isPlaying
                                                ? Icons.stop_circle_rounded
                                                : Icons
                                                    .play_circle_fill_rounded,
                                            size: 32,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                          ),
                                          onPressed: () => _togglePlay(item),
                                        ),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              item.name.isEmpty
                                                  ? (isUploading
                                                      ? 'جاري التفريغ بالخلفية...'
                                                      : 'باركود: ${item.barcode}')
                                                  : item.name,
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              '${widget.controller.zoneNameById(item.zoneId)} • باركود: ${item.barcode}',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: Colors.black54,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (isUploading ||
                                          _retranscribingItemId == item.id)
                                        const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      else ...[
                                        if (item.audioPath != null &&
                                            item.audioPath!.isNotEmpty)
                                          IconButton(
                                            tooltip:
                                                'إعادة التفريغ بالمحرك المختار',
                                            icon: Icon(
                                              Icons.refresh_rounded,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .primary,
                                            ),
                                            onPressed: () =>
                                                _retranscribeItem(item),
                                          ),
                                        IconButton(
                                          tooltip: 'حذف',
                                          icon: Icon(
                                            Icons.delete_outline_rounded,
                                            color: Colors.red.shade600,
                                          ),
                                          onPressed: () =>
                                              _confirmDeleteItem(item),
                                        ),
                                      ],
                                    ],
                                  ),
                                  if (!isPending) ...[
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        _InfoPill(
                                          text:
                                              'الكمية: ${_fmtNum(item.quantity)} ${item.unit == 'kg' ? 'كيلو' : 'قطعة'}',
                                        ),
                                        _InfoPill(
                                          text: item.rawPrice != null
                                              ? 'المبيع: ${_fmtNum(item.rawPrice!)} ${item.priceCurrency == 'usd' ? '\$' : 'ل.س'}'
                                              : 'المبيع: ناقص',
                                          highlightWarning:
                                              item.rawPrice == null,
                                        ),
                                        if (item.rawCost != null)
                                          _InfoPill(
                                            text:
                                                'التكلفة: ${_fmtNum(item.rawCost!)} ${item.costCurrency == 'usd' ? '\$' : 'ل.س'}',
                                          ),
                                        if (profit != null)
                                          _InfoPill(
                                            text: 'الربح: ${_fmtNum(profit)} ل.س',
                                            highlightSuccess: profit >= 0,
                                          ),
                                      ],
                                    ),
                                    if (item.transcript != null &&
                                        item.transcript!.isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        '«${item.transcript}»',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Colors.black54,
                                          fontStyle: FontStyle.italic,
                                        ),
                                      ),
                                    ],
                                  ],
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      if (!isPending &&
                                          item.isCompleteForAutoSave) ...[
                                        Expanded(
                                          child: FilledButton.icon(
                                            onPressed: () =>
                                                _quickSaveSingle(item),
                                            icon: const Icon(
                                              Icons.check_rounded,
                                              size: 18,
                                            ),
                                            label: const Text('حفظ سريع'),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed: () =>
                                              _editAndSaveItem(item),
                                          icon: const Icon(
                                            Icons.edit_outlined,
                                            size: 18,
                                          ),
                                          label: Text(
                                            isPending
                                                ? 'إدخال يدوي'
                                                : 'تعديل ومراجعة',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  static String _fmtNum(double v) {
    if (v == v.roundToDouble()) return v.round().toString();
    return v.toStringAsFixed(2);
  }
}

class _QueueBadge extends StatelessWidget {
  final String label;
  final int count;
  final Color color;
  final Color textColor;
  final IconData icon;

  const _QueueBadge({
    required this.label,
    required this.count,
    required this.color,
    required this.textColor,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: textColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '$label ($count)',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  final String text;
  final bool highlightWarning;
  final bool highlightSuccess;

  const _InfoPill({
    required this.text,
    this.highlightWarning = false,
    this.highlightSuccess = false,
  });

  @override
  Widget build(BuildContext context) {
    Color bg = Colors.grey.shade100;
    Color fg = Colors.black87;
    if (highlightWarning) {
      bg = const Color(0xFFFFF3CD);
      fg = const Color(0xFF92400E);
    } else if (highlightSuccess) {
      bg = Colors.green.shade50;
      fg = Colors.green.shade900;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}
