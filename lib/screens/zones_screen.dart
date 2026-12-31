import 'package:flutter/material.dart';

import '../models/zone.dart';
import '../services/khair_exporter.dart';
import '../state/stocktake_controller.dart';
import 'audio_queue_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';

class ZonesScreen extends StatelessWidget {
  final StocktakeController controller;

  const ZonesScreen({super.key, required this.controller});

  static const List<String> _suggestedZones = [
    'رف المشروبات',
    'المعلبات',
    'المنظفات',
    'الزيوت والسمنة',
    'الألبان والأجبان',
    'السكاكر والشوكولا',
    'المستودع',
  ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final summaries = controller.zoneSummaries;
        final pendingCount = controller.pendingAudioCount;
        final parsedReadyCount = controller.parsedReadyCount;
        final isBgUploading = controller.isBackgroundUploading;
        final totalQueue = controller.totalReviewQueueCount;
        final totalItems =
            summaries.fold<int>(0, (sum, z) => sum + z.itemCount);
        final totalPieces =
            summaries.fold<double>(0, (sum, z) => sum + z.totalPieces);

        final bannerParts = <String>[];
        if (parsedReadyCount > 0) {
          bannerParts.add('جاهز للمراجعة والحفظ ($parsedReadyCount)');
        }
        if (pendingCount > 0) {
          bannerParts.add(
            isBgUploading
                ? 'جاري التفريغ بالخلفية ($pendingCount)'
                : 'بانتظار التفريغ ($pendingCount)',
          );
        }

        return Scaffold(
          appBar: AppBar(
            title: const Text('جرد خير الشام الصوتي'),
            actions: [
              IconButton(
                tooltip: 'تصدير JSON لخير الشام',
                icon: const Icon(Icons.ios_share_rounded),
                onPressed: summaries.isEmpty
                    ? null
                    : () => _handleExportAll(context),
              ),
              IconButton(
                tooltip: 'الإعدادات',
                icon: const Icon(Icons.settings_rounded),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => SettingsScreen(controller: controller),
                    ),
                  );
                },
              ),
            ],
          ),
          body: Column(
            children: [
              if (totalQueue > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Material(
                    color: parsedReadyCount > 0 && pendingCount == 0
                        ? Colors.green.shade50
                        : const Color(0xFFFFF3CD),
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _openAudioQueue(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            if (isBgUploading)
                              const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2.2),
                              )
                            else
                              Icon(
                                parsedReadyCount > 0 && pendingCount == 0
                                    ? Icons.fact_check_rounded
                                    : Icons.mic_none_rounded,
                                color: parsedReadyCount > 0 && pendingCount == 0
                                    ? Colors.green.shade800
                                    : const Color(0xFFB45309),
                              ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                bannerParts.join(' • '),
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color:
                                      parsedReadyCount > 0 && pendingCount == 0
                                          ? Colors.green.shade900
                                          : const Color(0xFF92400E),
                                ),
                              ),
                            ),
                            Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 16,
                              color: parsedReadyCount > 0 && pendingCount == 0
                                  ? Colors.green.shade900
                                  : const Color(0xFF92400E),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (controller.catalogCount > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                  child: Row(
                    children: [
                      Icon(
                        Icons.menu_book_rounded,
                        size: 16,
                        color: Colors.teal.shade700,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'كتالوج خير الشام مفعّل (${controller.catalogCount} مادة للتعبئة السريعة)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.teal.shade900,
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: _StatCard(
                        label: 'الأقسام',
                        value: '${summaries.length}',
                        icon: Icons.shelves,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _StatCard(
                        label: 'المواد',
                        value: '$totalItems',
                        icon: Icons.inventory_2_outlined,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _StatCard(
                        label: 'القطع',
                        value: _formatQty(totalPieces),
                        icon: Icons.layers_outlined,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: summaries.isEmpty
                    ? _EmptyZonesPlaceholder(
                        onAddZone: () => _showZoneNameDialog(context),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                        itemCount: summaries.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final summary = summaries[index];
                          return _ZoneCard(
                            summary: summary,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => ScanScreen(
                                    controller: controller,
                                    zone: summary.zone,
                                  ),
                                ),
                              );
                            },
                            onRenameZone: () => _showZoneNameDialog(
                              context,
                              existingZone: summary.zone,
                            ),
                            onExportZone: () =>
                                _handleExportSingleZone(context, summary),
                            onDeleteZone: () =>
                                _confirmDeleteZone(context, summary.zone),
                          );
                        },
                      ),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _showZoneNameDialog(context),
            icon: const Icon(Icons.add_rounded),
            label: const Text('إضافة قسم / رف'),
          ),
        );
      },
    );
  }

  void _openAudioQueue(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => AudioQueueScreen(controller: controller),
      ),
    );
  }

  Future<void> _showZoneNameDialog(
    BuildContext context, {
    Zone? existingZone,
  }) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _ZoneNameDialog(
        initialName: existingZone?.name ?? '',
        isRename: existingZone != null,
        suggestions: _suggestedZones,
      ),
    );

    if (result != null && result.trim().isNotEmpty) {
      if (existingZone != null) {
        await controller.renameZone(existingZone.id, result.trim());
      } else {
        await controller.createZone(result.trim());
      }
    }
  }

  Future<void> _confirmDeleteZone(BuildContext context, Zone zone) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف القسم'),
        content: Text(
          'هل تريد حذف قسم «${zone.name}» مع كافة المواد والتسجيلات الصوتية داخله؟ لا يمكن التراجع عن هذا الإجراء.',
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
      await controller.deleteZone(zone.id);
    }
  }

  Future<void> _handleExportAll(BuildContext context) async {
    final pending = controller.pendingAudioCount;
    final parsed = controller.parsedReadyCount;
    final inspection = await controller.inspectExportForAll();
    if (!context.mounted) return;

    if (pending > 0 || parsed > 0 || inspection.totalExcludedSaved > 0) {
      final proceed = await _showExportWarningDialog(
        context,
        pendingCount: pending,
        parsedCount: parsed,
        inspection: inspection,
      );
      if (proceed != true) return;
    }

    if (!context.mounted) return;
    if (inspection.exportableCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'لا توجد مواد محفوظة ومعتمدة (بكمية وسعر أكبر من صفر) للتصدير بعد.',
          ),
        ),
      );
      return;
    }

    try {
      final result = await controller.exportAllZonesAndShare();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تم تصدير ${result.productCount} مادة معتمدة: ${result.file.path.split('/').last}',
          ),
        ),
      );
    } on UnitConflictException catch (e) {
      if (!context.mounted) return;
      await _showUnitConflictDialog(context, e);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر التصدير: $e')),
      );
    }
  }

  Future<void> _handleExportSingleZone(
    BuildContext context,
    ZoneSummary summary,
  ) async {
    final inspection = await controller.inspectExportForZone(summary.zone.id);
    if (!context.mounted) return;

    if (summary.pendingAudioCount > 0 ||
        summary.parsedCount > 0 ||
        inspection.totalExcludedSaved > 0) {
      final proceed = await _showExportWarningDialog(
        context,
        pendingCount: summary.pendingAudioCount,
        parsedCount: summary.parsedCount,
        inspection: inspection,
      );
      if (proceed != true) return;
    }

    if (!context.mounted) return;
    if (inspection.exportableCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'لا توجد مواد محفوظة ومعتمدة في قسم «${summary.zone.name}» للتصدير بعد.',
          ),
        ),
      );
      return;
    }

    try {
      final result = await controller.exportSingleZoneAndShare(summary.zone);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تم تصدير ${result.productCount} مادة من قسم «${summary.zone.name}»: ${result.file.path.split('/').last}',
          ),
        ),
      );
    } on UnitConflictException catch (e) {
      if (!context.mounted) return;
      await _showUnitConflictDialog(context, e);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر التصدير: $e')),
      );
    }
  }

  Future<void> _showUnitConflictDialog(
    BuildContext context,
    UnitConflictException error,
  ) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعارض في وحدات القياس'),
        content: Text(
          'تعذّر دمج التصدير لأن الباركودات التالية مجرودة بالكيلو وبالقطعة معاً:\n\n'
          '${error.barcodes.join('\n')}\n\n'
          'يرجى توحيد الوحدة (كيلو أو قطعة) لهذه المواد ثم إعادة التصدير.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('حسناً'),
          ),
        ],
      ),
    );
  }

  Future<bool?> _showExportWarningDialog(
    BuildContext context, {
    required int pendingCount,
    required int parsedCount,
    required ExportFilterSummary inspection,
  }) {
    final details = <String>[];
    if (pendingCount > 0) {
      details.add('• $pendingCount تسجيل صوتي بانتظار التفريغ.');
    }
    if (parsedCount > 0) {
      details.add('• $parsedCount مادة مفرّغة بانتظار المراجعة والحفظ.');
    }
    if (inspection.excludedZeroQuantityCount > 0) {
      details.add(
        '• ${inspection.excludedZeroQuantityCount} مادة محفوظة بكمية صفر (مستبعدة من التصدير).',
      );
    }
    if (inspection.excludedInvalidPriceOrNameCount > 0) {
      details.add(
        '• ${inspection.excludedInvalidPriceOrNameCount} مادة محفوظة بدون سعر صالح أو اسم (مستبعدة).',
      );
    }

    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تنبيه قبل التصدير'),
        content: Text(
          'سيتم تصدير ${inspection.exportableCount} مادة فقط، وسيُستبعد ما يلي:\n${details.join('\n')}\n\nهل تريد فتح طابور المراجعة أم المتابعة بالتصدير الآن؟',
        ),
        actions: [
          if (pendingCount > 0 || parsedCount > 0)
            TextButton(
              onPressed: () {
                Navigator.pop(ctx, false);
                _openAudioQueue(context);
              },
              child: const Text('فتح طابور المراجعة'),
            )
          else
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('متابعة التصدير'),
          ),
        ],
      ),
    );
  }

  static String _formatQty(double qty) {
    if (qty == qty.roundToDouble()) return qty.round().toString();
    return qty.toStringAsFixed(2);
  }
}

class _ZoneNameDialog extends StatefulWidget {
  final String initialName;
  final bool isRename;
  final List<String> suggestions;

  const _ZoneNameDialog({
    required this.initialName,
    required this.isRename,
    required this.suggestions,
  });

  @override
  State<_ZoneNameDialog> createState() => _ZoneNameDialogState();
}

class _ZoneNameDialogState extends State<_ZoneNameDialog> {
  late final TextEditingController _textCtrl;

  @override
  void initState() {
    super.initState();
    _textCtrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.isRename ? 'إعادة تسمية القسم' : 'إضافة قسم أو رف جديد',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _textCtrl,
              autofocus: true,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'اسم القسم / الرف',
                hintText: 'مثال: رف المشروبات',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (val) {
                if (val.trim().isNotEmpty) {
                  Navigator.pop(context, val.trim());
                }
              },
            ),
            if (!widget.isRename) ...[
              const SizedBox(height: 12),
              const Text(
                'اقتراحات سريعة:',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: widget.suggestions
                    .map(
                      (s) => ActionChip(
                        label: Text(s),
                        onPressed: () {
                          _textCtrl.text = s;
                        },
                      ),
                    )
                    .toList(),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: () {
            final name = _textCtrl.text.trim();
            if (name.isNotEmpty) Navigator.pop(context, name);
          },
          child: Text(widget.isRename ? 'حفظ' : 'إنشاء'),
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;

  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        child: Column(
          children: [
            Icon(icon, size: 20, color: scheme.primary),
            const SizedBox(height: 4),
            Text(
              value,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }
}

class _ZoneCard extends StatelessWidget {
  final ZoneSummary summary;
  final VoidCallback onTap;
  final VoidCallback onRenameZone;
  final VoidCallback onExportZone;
  final VoidCallback onDeleteZone;

  const _ZoneCard({
    required this.summary,
    required this.onTap,
    required this.onRenameZone,
    required this.onExportZone,
    required this.onDeleteZone,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: scheme.primaryContainer,
                child: Icon(Icons.qr_code_scanner_rounded, color: scheme.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summary.zone.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        _MiniChip(
                          label: '${summary.itemCount} مادة',
                          color: scheme.primary.withValues(alpha: 0.12),
                          textColor: scheme.primary,
                        ),
                        _MiniChip(
                          label:
                              '${ZonesScreen._formatQty(summary.totalPieces)} قطعة',
                          color: Colors.blueGrey.withValues(alpha: 0.12),
                          textColor: Colors.blueGrey.shade800,
                        ),
                        if (summary.parsedCount > 0)
                          _MiniChip(
                            label: '${summary.parsedCount} للمراجعة',
                            color: Colors.green.shade50,
                            textColor: Colors.green.shade900,
                          ),
                        if (summary.pendingAudioCount > 0)
                          _MiniChip(
                            label: '${summary.pendingAudioCount} بانتظار التفريغ',
                            color: const Color(0xFFFFF3CD),
                            textColor: const Color(0xFF92400E),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                onSelected: (value) {
                  if (value == 'rename') onRenameZone();
                  if (value == 'export') onExportZone();
                  if (value == 'delete') onDeleteZone();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'rename',
                    child: Row(
                      children: [
                        Icon(Icons.edit_outlined, size: 18),
                        SizedBox(width: 8),
                        Text('إعادة تسمية القسم'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'export',
                    child: Row(
                      children: [
                        Icon(Icons.ios_share_rounded, size: 18),
                        SizedBox(width: 8),
                        Text('تصدير هذا القسم فقط'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(Icons.delete_outline_rounded,
                            size: 18, color: Colors.red),
                        SizedBox(width: 8),
                        Text('حذف القسم', style: TextStyle(color: Colors.red)),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  final String label;
  final Color color;
  final Color textColor;

  const _MiniChip({
    required this.label,
    required this.color,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: textColor,
        ),
      ),
    );
  }
}

class _EmptyZonesPlaceholder extends StatelessWidget {
  final VoidCallback onAddZone;

  const _EmptyZonesPlaceholder({required this.onAddZone});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.inventory_2_outlined,
              size: 72,
              color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.4),
            ),
            const SizedBox(height: 16),
            const Text(
              'ابدأ جرداً نظيفاً ومنظماً',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'أنشئ أول قسم أو رف (مثل: رف المشروبات أو المعلبات) وابدأ المسح السريع بالباركود والصوت.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onAddZone,
              icon: const Icon(Icons.add_rounded),
              label: const Text('إنشاء أول قسم'),
            ),
          ],
        ),
      ),
    );
  }
}
