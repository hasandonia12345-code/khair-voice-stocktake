import 'package:flutter_test/flutter_test.dart';
import 'package:khair_voice_stocktake/models/stocktake_item.dart';
import 'package:khair_voice_stocktake/services/khair_exporter.dart';

void main() {
  final exporter = KhairExporter();
  const exchangeRate = 15000.0;

  group('KhairExporter - Currency Rules & Schema v4', () {
    test('SYP price and fixed SYP cost keep costPriceUsd == null', () {
      final now = DateTime.utc(2026, 12, 27, 10, 0, 0);
      final item = StocktakeItem(
        id: 'p1',
        zoneId: 'z1',
        barcode: '621004501',
        name: 'شاي العروسة 250 غرام',
        quantity: 24,
        unit: 'piece',
        rawPrice: 28000,
        priceCurrency: 'syp',
        rawCost: 23000,
        costCurrency: 'syp',
        category: 'مشروبات',
        createdAt: now,
        updatedAt: now,
      );

      final exported = exporter.buildExportMap(
        items: [item],
        exchangeRate: exchangeRate,
        exportedAt: now,
      );

      expect(exported['schemaVersion'], 4);
      expect(exported['app'], 'khair-al-sham');
      expect(exported['settings'], {'currency': 'ل.س', 'exchangeRate': 15000});
      expect(exported['shifts'], isEmpty);
      expect(exported['sales'], isEmpty);
      expect(exported['shortages'], isEmpty);
      expect(exported['customers'], isEmpty);
      expect(exported['debtEntries'], isEmpty);

      final products = exported['products'] as List<dynamic>;
      expect(products.length, 1);
      final p = products.first as Map<String, dynamic>;
      expect(p['price'], 28000);
      expect(p['priceUsd'], 1.866667);
      expect(p['priceCurrency'], 'syp');
      expect(p['costPrice'], 23000);
      expect(p['costPriceUsd'], isNull);
      expect(p['costCurrency'], 'syp');
      expect(p['quantity'], 24);
      expect(p['minStock'], 0);
      expect(p['unit'], 'piece');
    });

    test('USD price and USD cost compute SYP equivalents properly', () {
      final now = DateTime.utc(2026, 12, 27, 10, 0, 0);
      final item = StocktakeItem(
        id: 'p2',
        zoneId: 'z1',
        barcode: '621004502',
        name: 'زيت دوار الشمس 1 لتر',
        quantity: 18,
        unit: 'piece',
        rawPrice: 2.5,
        priceCurrency: 'usd',
        rawCost: 2.0,
        costCurrency: 'usd',
        category: 'زيوت وسمنة',
        createdAt: now,
        updatedAt: now,
      );

      final exported = exporter.buildExportMap(
        items: [item],
        exchangeRate: exchangeRate,
        exportedAt: now,
      );
      final p = (exported['products'] as List).first as Map<String, dynamic>;

      expect(p['priceUsd'], 2.5);
      expect(p['price'], 37500);
      expect(p['priceCurrency'], 'usd');
      expect(p['costPriceUsd'], 2.0);
      expect(p['costPrice'], 30000);
      expect(p['costCurrency'], 'usd');
    });

    test('Merges duplicate barcodes across multiple zones by summing quantity', () {
      final t1 = DateTime.utc(2026, 12, 27, 8, 0, 0);
      final t2 = DateTime.utc(2026, 12, 27, 9, 0, 0);

      final shelfItem = StocktakeItem(
        id: 'p_shelf',
        zoneId: 'zone_shelf',
        barcode: '621004501',
        name: 'شاي العروسة 250 غرام',
        quantity: 10,
        rawPrice: 28000,
        priceCurrency: 'syp',
        rawCost: 23000,
        costCurrency: 'syp',
        createdAt: t1,
        updatedAt: t1,
      );
      final warehouseItem = StocktakeItem(
        id: 'p_wh',
        zoneId: 'zone_warehouse',
        barcode: '621004501',
        name: 'شاي العروسة 250 غرام',
        quantity: 24,
        rawPrice: 28000,
        priceCurrency: 'syp',
        rawCost: 23000,
        costCurrency: 'syp',
        createdAt: t2,
        updatedAt: t2,
      );

      final exported = exporter.buildExportMap(
        items: [shelfItem, warehouseItem],
        exchangeRate: exchangeRate,
        mergeDuplicateBarcodes: true,
      );

      final products = exported['products'] as List<dynamic>;
      expect(products.length, 1);
      final merged = products.first as Map<String, dynamic>;
      expect(merged['barcode'], '621004501');
      expect(merged['quantity'], 34);
    });

    test('savedOnly excludes pending_audio, unreviewed parsed, and zero-price items', () {
      final now = DateTime.utc(2026, 12, 27, 10, 0, 0);
      final savedValid = StocktakeItem(
        id: 'ok1',
        zoneId: 'z1',
        barcode: '1001',
        name: 'سكر',
        quantity: 5,
        rawPrice: 12000,
        status: StocktakeItemStatus.saved,
        createdAt: now,
        updatedAt: now,
      );
      final unreviewedParsed = StocktakeItem(
        id: 'p_unrev',
        zoneId: 'z1',
        barcode: '1002',
        name: 'رز',
        quantity: 4,
        rawPrice: 18000,
        status: StocktakeItemStatus.parsed,
        createdAt: now,
        updatedAt: now,
      );
      final zeroPrice = StocktakeItem(
        id: 'z_price',
        zoneId: 'z1',
        barcode: '1003',
        name: 'ملح',
        quantity: 2,
        rawPrice: 0,
        status: StocktakeItemStatus.saved,
        createdAt: now,
        updatedAt: now,
      );

      final exported = exporter.buildExportMap(
        items: [savedValid, unreviewedParsed, zeroPrice],
        exchangeRate: exchangeRate,
      );
      final products = exported['products'] as List<dynamic>;
      expect(products.length, 1);
      expect((products.first as Map)['barcode'], '1001');
    });

    test('Merging duplicate barcodes preserves non-null cost if latest has null cost', () {
      final t1 = DateTime.utc(2026, 12, 27, 8, 0, 0);
      final t2 = DateTime.utc(2026, 12, 27, 9, 0, 0);
      final olderWithCost = StocktakeItem(
        id: 'i1',
        zoneId: 'z1',
        barcode: '9999',
        name: 'قهوة',
        quantity: 5,
        rawPrice: 50000,
        rawCost: 42000,
        costCurrency: 'syp',
        status: StocktakeItemStatus.saved,
        createdAt: t1,
        updatedAt: t1,
      );
      final newerNoCost = StocktakeItem(
        id: 'i2',
        zoneId: 'z2',
        barcode: '9999',
        name: 'قهوة',
        quantity: 3,
        rawPrice: 50000,
        rawCost: null,
        status: StocktakeItemStatus.saved,
        createdAt: t2,
        updatedAt: t2,
      );

      final exported = exporter.buildExportMap(
        items: [olderWithCost, newerNoCost],
        exchangeRate: exchangeRate,
      );
      final merged = (exported['products'] as List).first as Map<String, dynamic>;
      expect(merged['quantity'], 8);
      expect(merged['costPrice'], 42000);
    });
  });
}
