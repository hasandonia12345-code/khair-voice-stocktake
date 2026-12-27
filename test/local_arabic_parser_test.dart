import 'package:flutter_test/flutter_test.dart';
import 'package:khair_voice_stocktake/services/local_arabic_parser.dart';
import 'package:khair_voice_stocktake/services/number_parser.dart';

void main() {
  final parser = LocalArabicParser();

  group('LocalArabicParser - Syrian & Arabic Supermarket Sentences', () {
    test('1. شاي العروسة 250 غرام، كرتونتين ضرب 12، مبيع 28 ألف، جملة 23 ألف', () {
      final res = parser.parse(
        'شاي العروسة 250 غرام، كرتونتين ضرب 12، مبيع 28 ألف، جملة 23 ألف',
      );
      expect(res.name, contains('شاي العروسة 250 غرام'));
      expect(res.quantity, 24);
      expect(res.unit, 'piece');
      expect(res.price, 28000);
      expect(res.priceCurrency, 'syp');
      expect(res.cost, 23000);
      expect(res.costCurrency, 'syp');
      expect(res.category, 'مشروبات');
      expect(res.missingFields, isEmpty);
    });

    test('2. زيت دوار الشمس 1 لتر، 18 قنينة، سعر 2 دولار ونص، تكلفة دولارين', () {
      final res = parser.parse(
        'زيت دوار الشمس 1 لتر، 18 قنينة، سعر 2 دولار ونص، تكلفة دولارين',
      );
      expect(res.name, contains('زيت دوار الشمس 1 لتر'));
      expect(res.quantity, 18);
      expect(res.unit, 'piece');
      expect(res.price, 2.5);
      expect(res.priceCurrency, 'usd');
      expect(res.cost, 2.0);
      expect(res.costCurrency, 'usd');
      expect(res.category, 'زيوت وسمنة');
    });

    test('3. Arabic-Indic numerals and thousand separators', () {
      final res = parser.parse(
        'معجون أسنان سيجنال 100 مل، ١٥ علبة، سعر ٢٥,٠٠٠ ليرة، شراء ٢٠,٠٠٠ ليرة',
      );
      expect(res.name, contains('100 مل'));
      expect(res.quantity, 15);
      expect(res.price, 25000);
      expect(res.cost, 20000);
      expect(res.priceCurrency, 'syp');
    });

    test('4. Dozen quantity (دزينة) and spoken thousands (ألفين ونص)', () {
      final res = parser.parse(
        'بسكويت أولكر 80 غرام، دزينة، سعر ألفين ونص، جملة ألفين',
      );
      expect(res.quantity, 12);
      expect(res.price, 2500);
      expect(res.cost, 2000);
      expect(res.category, 'سكاكر وشوكولا');
    });

    test('5. Two dozens (دزينتين) with missing cost', () {
      final res = parser.parse(
        'عصير برتقال 330 مل، دزينتين، مبيع 6 آلاف',
      );
      expect(res.quantity, 24);
      expect(res.price, 6000);
      expect(res.cost, isNull);
      expect(res.missingFields, contains('cost'));
    });

    test('6. Half dozen (نص دزينة) and mixed currencies (USD price, SYP cost)', () {
      final res = parser.parse(
        'تونة حدائق كاليفورنيا 160 غرام، نص دزينة، مبيع دولار ونص، تكلفة 18 ألف',
      );
      expect(res.quantity, 6);
      expect(res.price, 1.5);
      expect(res.priceCurrency, 'usd');
      expect(res.cost, 18000);
      expect(res.costCurrency, 'syp');
      expect(res.category, 'معلبات');
    });

    test('7. Multi-carton multiplication (3 كراتين ضرب 6)', () {
      final res = parser.parse(
        'سائل جلي فيري 750 مل، 3 كراتين ضرب 6، سعر 35 ألف، راس مال 29 ألف',
      );
      expect(res.quantity, 18);
      expect(res.price, 35000);
      expect(res.cost, 29000);
      expect(res.category, 'منظفات');
    });

    test('8. Bulk kilo item sets unit to kg', () {
      final res = parser.parse(
        'جبنة عكاوي، 12 كيلو فرط، مبيع 95 ألف، مشتراه 80 ألف',
      );
      expect(res.quantity, 12);
      expect(res.unit, 'kg');
      expect(res.price, 95000);
      expect(res.cost, 80000);
      expect(res.category, 'ألبان وأجبان');
    });

    test('9. Spoken Arabic quantity (خمسة وعشرين حبة)', () {
      final res = parser.parse(
        'شوكولا كيت كات 45 غرام، خمسة وعشرين حبة، سعر 12 ألف، جملة 9500',
      );
      expect(res.quantity, 25);
      expect(res.price, 12000);
      expect(res.cost, 9500);
    });

    test('10. Half dollar price (نص دولار)', () {
      final res = parser.parse(
        'علكة إكسترا، 40 علبة، سعر نص دولار',
      );
      expect(res.quantity, 40);
      expect(res.price, 0.5);
      expect(res.priceCurrency, 'usd');
      expect(res.cost, isNull);
    });

    test('11. Explicit quantity keyword (الكمية 30) and dollar cost', () {
      final res = parser.parse(
        'قهوة الحموي 200 غرام، الكمية 30، مبيع 3 دولار، تكلفة دولارين ونص',
      );
      expect(res.name, contains('200 غرام'));
      expect(res.quantity, 30);
      expect(res.price, 3.0);
      expect(res.priceCurrency, 'usd');
      expect(res.cost, 2.5);
      expect(res.costCurrency, 'usd');
    });

    test('12. Empty input marks all core fields missing without fabricating', () {
      final res = parser.parse('   ');
      expect(res.name, isNull);
      expect(res.price, isNull);
      expect(res.cost, isNull);
      expect(res.quantity, isNull);
      expect(res.missingFields, containsAll(['name', 'quantity', 'price', 'cost']));
    });

    test('13. Screenshot 1: سعر التكلفة + تصنيف stripped from name', () {
      final res = parser.parse(
        'لبن، 10 علب، مبيع 50، سعر التكلفة 1000، تصنيف البن وإجباء.',
      );
      expect(res.name, 'لبن');
      expect(res.quantity, 10);
      expect(res.unit, 'piece');
      expect(res.price, 50);
      expect(res.cost, 1000);
      expect(res.category, 'ألبان وأجبان');
      expect(res.missingFields, isEmpty);
    });

    test('14. Screenshot 2: 10 كيلوغرام + سعر المبيع + سعر التكلفة ألف + تصنيف غذائيات', () {
      final res = parser.parse(
        'حليب 10 كيلوغرام، سعر المبيع 50، سعر التكلفة ألف، تصنيف غذائيات.',
      );
      expect(res.name, 'حليب');
      expect(res.quantity, 10);
      expect(res.unit, 'kg');
      expect(res.price, 50);
      expect(res.cost, 1000);
      expect(res.category, 'غذائيات');
      expect(res.missingFields, isEmpty);
    });

    test('15. Definite articles, no commas, and الكمية N كيلوغرام', () {
      final res1 = parser.parse('رز بسمتي 1 كيلو 5 اكياس سعر البيع 30 الف سعر الجملة 25 الف');
      expect(res1.name, 'رز بسمتي 1 كيلو');
      expect(res1.quantity, 5);
      expect(res1.unit, 'piece');
      expect(res1.price, 30000);
      expect(res1.cost, 25000);

      final res2 = parser.parse('سكر، الكمية 15 كيلوغرام، السعر 12 الف والتكلفة 10 الاف تصنيف غذائيات.');
      expect(res2.name, 'سكر');
      expect(res2.quantity, 15);
      expect(res2.unit, 'kg');
      expect(res2.price, 12000);
      expect(res2.cost, 10000);
      expect(res2.category, 'غذائيات');
    });

    test('16. Compound Syrian numbers: 25 ألف و500, خمسمية ليرة, دولار وربع, تلاتة آلاف وخمسمية', () {
      final r1 = parser.parse('شاي، 10 علب، مبيع 25 ألف و500، تكلفة 20 ألف وخمسمية');
      expect(r1.price, 25500);
      expect(r1.cost, 20500);

      final r2 = parser.parse('بسكويت، 12 حبة، سعر خمسمية ليرة، تكلفة تلت مية ليرة');
      expect(r2.price, 500);
      expect(r2.cost, 300);

      final r3 = parser.parse('عصير، 6 علب، سعر دولار وربع، تكلفة دولار');
      expect(r3.price, 1.25);
      expect(r3.priceCurrency, 'usd');
      expect(r3.cost, 1.0);
      expect(r3.costCurrency, 'usd');

      final r4 = parser.parse('معكرونة، 8 أكياس، مبيع تلاتة آلاف وخمسمية، جملة ألفين وخمسمية');
      expect(r4.price, 3500);
      expect(r4.cost, 2500);
    });

    test('17. parseLocalizedDouble handles Arabic/Persian numerals and thousand commas', () {
      expect(parseLocalizedDouble('٢٨٠٠٠'), 28000);
      expect(parseLocalizedDouble('١٥,٠٠٠'), 15000);
      expect(parseLocalizedDouble('٢٫٥'), 2.5);
      expect(parseLocalizedDouble('28,500.75'), 28500.75);
      expect(parseLocalizedDouble('  '), isNull);
    });
  });
}
