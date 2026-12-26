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
  });
}
