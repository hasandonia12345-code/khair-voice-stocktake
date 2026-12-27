import 'package:flutter/material.dart';

import '../models/zone.dart';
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
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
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
                        onAddZone: () => _showAddZoneDialog(context),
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
            onPressed: () => _showAddZoneDialog(context),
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

  Future<void> _showAddZoneDialog(BuildContext context) async {
    final textCtrl = TextEditingController();
    final created = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إضافة قسم أو رف جديد'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: textCtrl,
                autofocus: true,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'اسم القسم / الرف',
                  hintText: 'مثال: رف المشروبات',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (val) {
                  if (val.trim().isNotEmpty) {
                    Navigator.pop(ctx, val.trim());
                  }
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'اقتراحات سريعة:',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _suggestedZones
                    .map(
                      (s) => ActionChip(
                        label: Text(s),
                        onPressed: () {
                          textCtrl.text = s;
                        },
                      ),
                    )
                    .toList(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              final name = textCtrl.text.trim();
              if (name.isNotEmpty) Navigator.pop(ctx, name);
            },
            child: const Text('إنشاء'),
          ),
        ],
      ),
    );

    if (created != null && created.isNotEmpty) {
      await controller.createZone(created);
    }
  }

  Future<void> _confirmDeleteZone(BuildContext context, Zone zone) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف القسم'),
        content: Text(
          'هل تريد حذف قسم «${zone.name}» مع كافة المواد المسجلة داخله؟ لا يمكن التراجع عن هذا الإجراء.',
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
    if (pending > 0) {
      final proceed = await _showPendingWarningDialog(context, pending);
      if (proceed != true) return;
    }
    try {
      final file = await controller.exportAllZonesAndShare();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم تجهيز ملف التصدير المدمج: ${file.path.split('/').last}'),
        ),
      );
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
    if (summary.pendingAudioCount > 0) {
      final proceed =
          await _showPendingWarningDialog(context, summary.pendingAudioCount);
      if (proceed != true) return;
    }
    try {
      final file = await controller.exportSingleZoneAndShare(summary.zone);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم تصدير قسم «${summary.zone.name}»: ${file.path.split('/').last}'),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر التصدير: $e')),
      );
    }
  }

  Future<bool?> _showPendingWarningDialog(
    BuildContext context,
    int pendingCount,
  ) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تنبيه قبل التصدير'),
        content: Text(
          'يوجد $pendingCount تسجيل صوتي بانتظار التفريغ ولم يتم تحويلها لمواد بعد. لن تُدرج التسجيلات غير المفرّغة في ملف التصدير.\n\nهل تريد فتح شاشة الطابور أو المتابعة بالتصدير الآن؟',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx, false);
              _openAudioQueue(context);
            },
            child: const Text('فتح الطابور الصوتي'),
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
  final VoidCallback onExportZone;
  final VoidCallback onDeleteZone;

  const _ZoneCard({
    required this.summary,
    required this.onTap,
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
                  if (value == 'export') onExportZone();
                  if (value == 'delete') onDeleteZone();
                },
                itemBuilder: (_) => const [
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
