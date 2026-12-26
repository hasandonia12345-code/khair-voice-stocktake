import 'package:flutter/material.dart';

import '../models/stocktake_item.dart';
import '../state/stocktake_controller.dart';

class AudioQueueScreen extends StatefulWidget {
  final StocktakeController controller;

  const AudioQueueScreen({super.key, required this.controller});

  @override
  State<AudioQueueScreen> createState() => _AudioQueueScreenState();
}

class _AudioQueueScreenState extends State<AudioQueueScreen> {
  String? _playingItemId;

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
    if (widget.controller.geminiApiKey.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('يرجى إضافة مفتاح Gemini API أولاً من شاشة الإعدادات.'),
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

  Future<void> _editAndSaveItem(StocktakeItem item) async {
    final nameCtrl = TextEditingController(text: item.name);
    final qtyCtrl = TextEditingController(text: item.quantity.toString());
    final priceCtrl = TextEditingController(
      text: item.rawPrice?.toString() ?? '',
    );
    final costCtrl = TextEditingController(
      text: item.rawCost?.toString() ?? '',
    );
    String priceCurrency = item.priceCurrency;
    String costCurrency = item.costCurrency;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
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
                Text(
                  'مراجعة وحفظ المادة (${item.barcode})',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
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
                    labelText: 'اسم المادة',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: qtyCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'الكمية',
                    border: OutlineInputBorder(),
                  ),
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
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('تأكيد الحفظ'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (saved == true) {
      final updated = item.copyWith(
        name: nameCtrl.text.trim(),
        quantity: double.tryParse(qtyCtrl.text.trim()) ?? item.quantity,
        rawPrice: double.tryParse(priceCtrl.text.trim()),
        priceCurrency: priceCurrency,
        rawCost: double.tryParse(costCtrl.text.trim()),
        costCurrency: costCurrency,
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
        final isProcessing = widget.controller.isProcessingQueue;
        final progress = widget.controller.queueTotalCount == 0
            ? 0.0
            : widget.controller.queueProcessedCount /
                widget.controller.queueTotalCount;

        return Scaffold(
          appBar: AppBar(
            title: const Text('الطابور الصوتي الأوفلاين'),
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: (pendingCount == 0 || isProcessing)
                          ? null
                          : _runBatchGemini,
                      icon: const Icon(Icons.auto_awesome_rounded),
                      label: Text(
                        isProcessing
                            ? 'جاري التفريغ (${widget.controller.queueProcessedCount}/${widget.controller.queueTotalCount})...'
                            : 'تفريغ الكل عبر Gemini الآن ($pendingCount)',
                      ),
                    ),
                    if (isProcessing) ...[
                      const SizedBox(height: 10),
                      LinearProgressIndicator(value: progress),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: queue.isEmpty
                    ? const Center(
                        child: Text(
                          'لا توجد تسجيلات صوتية معلّقة حالياً.',
                          style: TextStyle(color: Colors.black54, fontSize: 15),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        itemCount: queue.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final item = queue[index];
                          final isPending =
                              item.status == StocktakeItemStatus.pendingAudio;
                          final isPlaying = _playingItemId == item.id;
                          return Card(
                            child: ListTile(
                              leading: IconButton(
                                icon: Icon(
                                  isPlaying
                                      ? Icons.stop_circle_rounded
                                      : Icons.play_circle_fill_rounded,
                                  size: 32,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                onPressed: () => _togglePlay(item),
                              ),
                              title: Text(
                                item.name.isEmpty
                                    ? 'باركود: ${item.barcode}'
                                    : item.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              subtitle: Text(
                                '${widget.controller.zoneNameById(item.zoneId)} • '
                                '${isPending ? 'بانتظار التفريغ' : 'تم التفريغ - بانتظار التأكيد'}',
                              ),
                              trailing: FilledButton.tonal(
                                onPressed: () => _editAndSaveItem(item),
                                child: const Text('مراجعة'),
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
}
