import 'package:flutter/material.dart';

import '../models/stocktake_item.dart';
import '../services/number_parser.dart';

class DuplicateActionResult {
  final String type;
  final double? customDelta;

  const DuplicateActionResult(this.type, {this.customDelta});
}

class DuplicateGuardSheet extends StatefulWidget {
  final StocktakeItem existing;
  final String sourceZoneName;
  final String currentZoneId;
  final String currentZoneName;

  const DuplicateGuardSheet({
    super.key,
    required this.existing,
    required this.sourceZoneName,
    required this.currentZoneId,
    required this.currentZoneName,
  });

  @override
  State<DuplicateGuardSheet> createState() => _DuplicateGuardSheetState();
}

class _DuplicateGuardSheetState extends State<DuplicateGuardSheet> {
  final TextEditingController _customQtyCtrl = TextEditingController(text: '1');
  String? _qtyError;

  @override
  void dispose() {
    _customQtyCtrl.dispose();
    super.dispose();
  }

  double? _validatePositiveDelta() {
    final v = parseLocalizedDouble(_customQtyCtrl.text);
    if (v == null || v <= 0) {
      setState(() => _qtyError = 'أدخل كمية أكبر من صفر');
      return null;
    }
    setState(() => _qtyError = null);
    return v;
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    final isDifferentZone = existing.zoneId != widget.currentZoneId;
    final qtyText = formatEditableNumber(existing.effectiveQuantity);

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
              Icon(
                Icons.warning_amber_rounded,
                color: Colors.amber.shade800,
                size: 28,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isDifferentZone
                      ? 'المادة موجودة في قسم آخر'
                      : 'تنبيه: باركود مكرر في هذا القسم!',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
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
                Text('القسم المسجّل فيه: ${widget.sourceZoneName}'),
                Text(
                  'الكمية الحالية: $qtyText ${existing.unit == 'kg' ? 'كيلو' : 'قطعة'}',
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (isDifferentZone) ...[
            Row(
              children: [
                SizedBox(
                  width: 96,
                  child: TextField(
                    controller: _customQtyCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'الكمية هنا',
                      errorText: _qtyError,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 56,
                    child: FilledButton.icon(
                      onPressed: () {
                        final delta = _validatePositiveDelta();
                        if (delta == null) return;
                        Navigator.pop(
                          context,
                          DuplicateActionResult(
                            'add_to_current_zone',
                            customDelta: delta,
                          ),
                        );
                      },
                      icon: const Icon(Icons.add_business_rounded),
                      label: Text(
                        'أضف لهذا القسم (${widget.currentZoneName})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () {
                final delta = _validatePositiveDelta();
                if (delta == null) return;
                Navigator.pop(
                  context,
                  DuplicateActionResult('inc_custom', customDelta: delta),
                );
              },
              icon: const Icon(Icons.add_rounded),
              label: Text('زيادة في «${widget.sourceZoneName}»'),
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 56,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(
                        context,
                        const DuplicateActionResult('inc_1'),
                      ),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('زيادة +1'),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 92,
                  child: TextField(
                    controller: _customQtyCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'إضافة',
                      errorText: _qtyError,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                SizedBox(
                  height: 56,
                  child: FilledButton.tonal(
                    onPressed: () {
                      final delta = _validatePositiveDelta();
                      if (delta == null) return;
                      Navigator.pop(
                        context,
                        DuplicateActionResult('inc_custom', customDelta: delta),
                      );
                    },
                    child: const Text('تطبيق'),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(
              context,
              const DuplicateActionResult('edit'),
            ),
            icon: const Icon(Icons.edit_outlined),
            label: const Text('فتح المادة وتعديلها'),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              const DuplicateActionResult('ignore'),
            ),
            child: const Text('تجاهل المسح'),
          ),
        ],
      ),
    );
  }
}
