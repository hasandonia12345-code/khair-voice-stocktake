import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/stocktake_item.dart';

class KhairExporter {
  static const int schemaVersion = 4;
  static const String appId = 'khair-al-sham';

  Map<String, dynamic> buildExportMap({
    required List<StocktakeItem> items,
    required double exchangeRate,
    bool mergeDuplicateBarcodes = true,
    DateTime? exportedAt,
  }) {
    final now = (exportedAt ?? DateTime.now()).toUtc();
    final exportable = items
        .where((item) => item.name.trim().isNotEmpty && item.rawPrice != null)
        .toList();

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
          final earliestCreated = item.createdAt.isBefore(existing.createdAt)
              ? item.createdAt
              : existing.createdAt;
          mergedByBarcode[key] = latest.copyWith(
            quantity: existing.quantity + item.quantity,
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
    DateTime? exportedAt,
  }) {
    final map = buildExportMap(
      items: items,
      exchangeRate: exchangeRate,
      mergeDuplicateBarcodes: mergeDuplicateBarcodes,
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
          .replaceAll(RegExp(r'[^\w؀-ۿ\-]+'), '_');
      return 'khair-al-sham-stocktake-$y-$m-$day-$safe.json';
    }
    return 'khair-al-sham-stocktake-$y-$m-$day.json';
  }

  Future<File> saveExportFile({
    required List<StocktakeItem> items,
    required double exchangeRate,
    bool mergeDuplicateBarcodes = true,
    String? zoneSuffix,
  }) async {
    final dir = await getApplicationDocumentsDirectory();
    final exportsDir = Directory(p.join(dir.path, 'exports'));
    if (!await exportsDir.exists()) {
      await exportsDir.create(recursive: true);
    }

    final fileName = buildFileName(zoneSuffix: zoneSuffix);
    final file = File(p.join(exportsDir.path, fileName));
    final jsonText = buildExportJson(
      items: items,
      exchangeRate: exchangeRate,
      mergeDuplicateBarcodes: mergeDuplicateBarcodes,
    );
    await file.writeAsString(jsonText, encoding: utf8);
    return file;
  }

  Future<File> exportAndShare({
    required List<StocktakeItem> items,
    required double exchangeRate,
    bool mergeDuplicateBarcodes = true,
    String? zoneSuffix,
  }) async {
    final file = await saveExportFile(
      items: items,
      exchangeRate: exchangeRate,
      mergeDuplicateBarcodes: mergeDuplicateBarcodes,
      zoneSuffix: zoneSuffix,
    );

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/json')],
        subject: 'ملف جرد خير الشام',
        text: 'ملف الجرد المتوافق مع تطبيق خير الشام (schemaVersion: 4)',
      ),
    );
    return file;
  }

  num _cleanNumber(double value) {
    if (value == value.roundToDouble()) {
      return value.round();
    }
    return value;
  }
}
