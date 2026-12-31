import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/stocktake_item.dart';

class KhairExportResult {
  final File file;
  final int productCount;

  const KhairExportResult({
    required this.file,
    required this.productCount,
  });
}

class ExportFilterSummary {
  final int exportableCount;
  final int excludedZeroQuantityCount;
  final int excludedInvalidPriceOrNameCount;

  const ExportFilterSummary({
    required this.exportableCount,
    required this.excludedZeroQuantityCount,
    required this.excludedInvalidPriceOrNameCount,
  });

  int get totalExcludedSaved =>
      excludedZeroQuantityCount + excludedInvalidPriceOrNameCount;
}

class UnitConflictException implements Exception {
  final Set<String> barcodes;
  const UnitConflictException(this.barcodes);

  @override
  String toString() =>
      'باركود مجرود بالكيلو وبالقطعة معاً: ${barcodes.join('، ')}';
}

class KhairExporter {
  static const int schemaVersion = 4;
  static const String appId = 'khair-al-sham';

  ExportFilterSummary inspectExportable(
    List<StocktakeItem> items, {
    bool savedOnly = true,
  }) {
    var exportableCount = 0;
    var zeroQtyCount = 0;
    var invalidPriceOrNameCount = 0;

    for (final item in items) {
      if (savedOnly && item.status != StocktakeItemStatus.saved) continue;
      if (item.name.trim().isEmpty ||
          item.rawPrice == null ||
          item.rawPrice! <= 0) {
        invalidPriceOrNameCount++;
      } else if (item.quantity <= 0) {
        zeroQtyCount++;
      } else {
        exportableCount++;
      }
    }

    return ExportFilterSummary(
      exportableCount: exportableCount,
      excludedZeroQuantityCount: zeroQtyCount,
      excludedInvalidPriceOrNameCount: invalidPriceOrNameCount,
    );
  }

  List<StocktakeItem> filterExportable(
    List<StocktakeItem> items, {
    bool savedOnly = true,
  }) {
    return items.where((item) {
      if (savedOnly && item.status != StocktakeItemStatus.saved) {
        return false;
      }
      return item.name.trim().isNotEmpty &&
          item.rawPrice != null &&
          item.rawPrice! > 0 &&
          item.quantity > 0;
    }).toList();
  }

  Set<String> findUnitConflicts(List<StocktakeItem> exportable) {
    final unitsByBarcode = <String, Set<String>>{};
    for (final item in exportable) {
      final barcode = item.barcode.trim();
      if (barcode.isEmpty) continue;
      unitsByBarcode.putIfAbsent(barcode, () => {}).add(item.unit);
    }
    return {
      for (final entry in unitsByBarcode.entries)
        if (entry.value.length > 1) entry.key,
    };
  }

  Map<String, dynamic> buildExportMap({
    required List<StocktakeItem> items,
    required double exchangeRate,
    bool mergeDuplicateBarcodes = true,
    bool savedOnly = true,
    DateTime? exportedAt,
  }) {
    final now = (exportedAt ?? DateTime.now()).toUtc();
    final exportable = filterExportable(items, savedOnly: savedOnly);

    if (mergeDuplicateBarcodes) {
      final conflicts = findUnitConflicts(exportable);
      if (conflicts.isNotEmpty) throw UnitConflictException(conflicts);
    }

    final List<StocktakeItem> normalizedItems;
    if (mergeDuplicateBarcodes) {
      final Map<String, StocktakeItem> mergedByBarcode = {};
      for (final item in exportable) {
        final key = item.barcode.trim();
        if (key.isEmpty || !mergedByBarcode.containsKey(key)) {
          mergedByBarcode[key.isEmpty ? item.id : key] = item;
        } else {
          final existing = mergedByBarcode[key]!;
          final latest = item.updatedAt.isAfter(existing.updatedAt)
              ? item
              : existing;
          final other = identical(latest, item) ? existing : item;
          final earliestCreated = item.createdAt.isBefore(existing.createdAt)
              ? item.createdAt
              : existing.createdAt;
          final preservedCost = latest.rawCost ?? other.rawCost;
          final preservedCostCurrency = latest.rawCost != null
              ? latest.costCurrency
              : other.costCurrency;

          mergedByBarcode[key] = latest.copyWith(
            quantity: existing.quantity + item.quantity,
            rawCost: preservedCost,
            costCurrency: preservedCostCurrency,
            createdAt: earliestCreated,
            updatedAt: latest.updatedAt,
          );
        }
      }
      normalizedItems = mergedByBarcode.values.toList();
    } else {
      normalizedItems = exportable;
    }

    final products = normalizedItems.map((item) {
      final priceSyp = item.computePriceSyp(exchangeRate);
      final priceUsd = item.computePriceUsd(exchangeRate);
      final costSyp = item.computeCostPriceSyp(exchangeRate);
      final costUsd = item.computeCostPriceUsd(exchangeRate);

      return {
        'id': item.id,
        'name': item.name.trim(),
        'barcode': item.barcode.trim(),
        'priceUsd': priceUsd,
        'price': _cleanNumber(priceSyp),
        'priceCurrency': item.priceCurrency,
        'costPrice': _cleanNumber(costSyp),
        'costPriceUsd': costUsd,
        'costCurrency': item.costCurrency,
        'quantity': _cleanNumber(item.quantity),
        'minStock': 0,
        'unit': item.unit == 'kg' ? 'kg' : 'piece',
        'category': item.category.trim().isEmpty ? 'عام' : item.category.trim(),
        'expiryDate': '',
        'createdAt': item.createdAt.toUtc().toIso8601String(),
        'updatedAt': item.updatedAt.toUtc().toIso8601String(),
      };
    }).toList();

    return {
      'schemaVersion': schemaVersion,
      'app': appId,
      'exportedAt': now.toIso8601String(),
      'settings': {
        'currency': 'ل.س',
        'exchangeRate': _cleanNumber(exchangeRate),
      },
      'products': products,
      'shifts': <dynamic>[],
      'sales': <dynamic>[],
      'shortages': <dynamic>[],
      'customers': <dynamic>[],
      'debtEntries': <dynamic>[],
    };
  }

  String buildExportJson({
    required List<StocktakeItem> items,
    required double exchangeRate,
    bool mergeDuplicateBarcodes = true,
    bool savedOnly = true,
    DateTime? exportedAt,
  }) {
    final map = buildExportMap(
      items: items,
      exchangeRate: exchangeRate,
      mergeDuplicateBarcodes: mergeDuplicateBarcodes,
      savedOnly: savedOnly,
      exportedAt: exportedAt,
    );
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  String buildFileName({DateTime? date, String? zoneSuffix}) {
    final d = date ?? DateTime.now();
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    if (zoneSuffix != null && zoneSuffix.trim().isNotEmpty) {
      final safe = zoneSuffix
          .trim()
          .replaceAll(RegExp(r'[^\w\u0600-\u06FF\-]+'), '_');
      return 'khair-al-sham-stocktake-$y-$m-$day-$safe.json';
    }
    return 'khair-al-sham-stocktake-$y-$m-$day.json';
  }

  Future<KhairExportResult> saveExportFileWithCount({
    required List<StocktakeItem> items,
    required double exchangeRate,
    bool mergeDuplicateBarcodes = true,
    bool savedOnly = true,
    String? zoneSuffix,
  }) async {
    final dir = await getApplicationDocumentsDirectory();
    final exportsDir = Directory(p.join(dir.path, 'exports'));
    if (!await exportsDir.exists()) {
      await exportsDir.create(recursive: true);
    }

    final exportMap = buildExportMap(
      items: items,
      exchangeRate: exchangeRate,
      mergeDuplicateBarcodes: mergeDuplicateBarcodes,
      savedOnly: savedOnly,
    );
    final products = exportMap['products'] as List<dynamic>;
    final fileName = buildFileName(zoneSuffix: zoneSuffix);
    final file = File(p.join(exportsDir.path, fileName));
    final jsonText = const JsonEncoder.withIndent('  ').convert(exportMap);
    await file.writeAsString(jsonText, encoding: utf8);
    return KhairExportResult(file: file, productCount: products.length);
  }

  Future<File> saveExportFile({
    required List<StocktakeItem> items,
    required double exchangeRate,
    bool mergeDuplicateBarcodes = true,
    bool savedOnly = true,
    String? zoneSuffix,
  }) async {
    final result = await saveExportFileWithCount(
      items: items,
      exchangeRate: exchangeRate,
      mergeDuplicateBarcodes: mergeDuplicateBarcodes,
      savedOnly: savedOnly,
      zoneSuffix: zoneSuffix,
    );
    return result.file;
  }

  Future<KhairExportResult> exportAndShareWithCount({
    required List<StocktakeItem> items,
    required double exchangeRate,
    bool mergeDuplicateBarcodes = true,
    bool savedOnly = true,
    String? zoneSuffix,
  }) async {
    final result = await saveExportFileWithCount(
      items: items,
      exchangeRate: exchangeRate,
      mergeDuplicateBarcodes: mergeDuplicateBarcodes,
      savedOnly: savedOnly,
      zoneSuffix: zoneSuffix,
    );

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(result.file.path, mimeType: 'application/json')],
        subject: 'ملف جرد خير الشام',
        text:
            'ملف الجرد المتوافق مع تطبيق خير الشام (schemaVersion: 4) — ${result.productCount} مادة',
      ),
    );
    return result;
  }

  Future<File> exportAndShare({
    required List<StocktakeItem> items,
    required double exchangeRate,
    bool mergeDuplicateBarcodes = true,
    bool savedOnly = true,
    String? zoneSuffix,
  }) async {
    final res = await exportAndShareWithCount(
      items: items,
      exchangeRate: exchangeRate,
      mergeDuplicateBarcodes: mergeDuplicateBarcodes,
      savedOnly: savedOnly,
      zoneSuffix: zoneSuffix,
    );
    return res.file;
  }

  num _cleanNumber(double value) {
    if (value == value.roundToDouble()) {
      return value.round();
    }
    return value;
  }
}
