import '../models/parsed_voice_result.dart';

class LocalArabicParser {
  static const Map<String, String> _arabicDigits = {
    '٠': '0',
    '١': '1',
    '٢': '2',
    '٣': '3',
    '٤': '4',
    '٥': '5',
    '٦': '6',
    '٧': '7',
    '٨': '8',
    '٩': '9',
    '۰': '0',
    '۱': '1',
    '۲': '2',
    '۳': '3',
    '۴': '4',
    '۵': '5',
    '۶': '6',
    '۷': '7',
    '۸': '8',
    '۹': '9',
  };

  static const Map<String, double> _onesWords = {
    'صفر': 0,
    'واحد': 1,
    'واحدة': 1,
    'وحدة': 1,
    'اثنين': 2,
    'اثنان': 2,
    'اتنين': 2,
    'تنين': 2,
    'ثلاثة': 3,
    'ثلاث': 3,
    'تلاتة': 3,
    'تلات': 3,
    'تلت': 3,
    'اربعة': 4,
    'اربع': 4,
    'خمسة': 5,
    'خمس': 5,
    'ستة': 6,
    'ست': 6,
    'سبعة': 7,
    'سبع': 7,
    'ثمانية': 8,
    'ثمان': 8,
    'تمانية': 8,
    'تمان': 8,
    'تمن': 8,
    'تسعة': 9,
    'تسع': 9,
    'عشرة': 10,
    'عشر': 10,
    'احدعش': 11,
    'احدى عشر': 11,
    'اثنعش': 12,
    'اتنعش': 12,
    'اثنا عشر': 12,
    'ثلاثة عشر': 13,
    'تلتعش': 13,
    'اربعة عشر': 14,
    'اربعطعش': 14,
    'خمسة عشر': 15,
    'خمسطعش': 15,
    'ستة عشر': 16,
    'سطعش': 16,
    'سبعة عشر': 17,
    'سبعطعش': 17,
    'ثمانية عشر': 18,
    'تمنطعش': 18,
    'تسعة عشر': 19,
    'تسعطعش': 19,
  };

  static const Map<String, double> _tensWords = {
    'عشرين': 20,
    'عشرون': 20,
    'ثلاثين': 30,
    'ثلاثون': 30,
    'تلاتين': 30,
    'اربعين': 40,
    'اربعون': 40,
    'خمسين': 50,
    'خمسون': 50,
    'ستين': 60,
    'ستون': 60,
    'سبعين': 70,
    'سبعون': 70,
    'ثمانين': 80,
    'ثمانون': 80,
    'تمانين': 80,
    'تسعين': 90,
    'تسعون': 90,
  };

  static const Map<String, double> _hundredsWords = {
    'مئة': 100,
    'مائة': 100,
    'مية': 100,
    'ميتين': 200,
    'مئتين': 200,
    'مائتين': 200,
    'تلت مية': 300,
    'تلتمية': 300,
    'تلات مية': 300,
    'تلاتمية': 300,
    'ثلاث مئة': 300,
    'ثلاثمئة': 300,
    'ثلاثمائة': 300,
    'اربع مية': 400,
    'اربعمية': 400,
    'اربع مئة': 400,
    'اربعمئة': 400,
    'اربعمائة': 400,
    'خمس مية': 500,
    'خمسمية': 500,
    'خمس مئة': 500,
    'خمسمئة': 500,
    'خمسمائة': 500,
    'ست مية': 600,
    'ستمية': 600,
    'ست مئة': 600,
    'ستمئة': 600,
    'ستمائة': 600,
    'سبع مية': 700,
    'سبعمية': 700,
    'سبع مئة': 700,
    'سبعمئة': 700,
    'سبعمائة': 700,
    'تمن مية': 800,
    'تمنمية': 800,
    'تمان مية': 800,
    'تمانمية': 800,
    'ثمان مئة': 800,
    'ثمانمئة': 800,
    'ثمانمائة': 800,
    'تسع مية': 900,
    'تسعمية': 900,
    'تسع مئة': 900,
    'تسعمئة': 900,
    'تسعمائة': 900,
  
  };

  ParsedVoiceResult parse(String input) {
    final original = input.trim();
    if (original.isEmpty) {
      return const ParsedVoiceResult(
        transcript: '',
        name: null,
        quantity: null,
        unit: 'piece',
        price: null,
        priceCurrency: 'syp',
        cost: null,
        costCurrency: 'syp',
        category: 'عام',
        confidence: 0.0,
        missingFields: ['name', 'quantity', 'price', 'cost'],
      );
    }

    var text = normalizeArabic(original);

    // 1. Extract cost & price clauses first (multi-word phrases before single words)
    final costMatch = _extractMoneyClause(
      text,
      keywords: const [
        'بسعر التكلفة',
        'بسعر الجملة',
        'بسعر الشراء',
        'سعر التكلفة',
        'سعر تكلفة',
        'سعر الجملة',
        'سعر جملة',
        'سعر الشراء',
        'سعر شراء',
        'سعر المشتراه',
        'راس المال',
        'راس مال',
        'التكلفة',
        'تكلفتها',
        'تكلفته',
        'تكلفة',
        'كلفتها',
        'كلفته',
        'بالجملة',
        'الجملة',
        'جملة',
        'الشراء',
        'مشتراها',
        'مشتراه',
        'شراء',
        'علينا',
      ],
    );
    if (costMatch != null) {
      text = _removeRange(text, costMatch.start, costMatch.end);
    }

    final priceMatch = _extractMoneyClause(
      text,
      keywords: const [
        'بسعر البيع',
        'بسعر المبيع',
        'سعر البيع',
        'سعر المبيع',
        'سعر المفرق',
        'سعر بيع',
        'سعر مبيع',
        'سعر مفرق',
        'يباع ب',
        'المبيع',
        'مبيعها',
        'مبيعه',
        'مبيع',
        'البيع',
        'بيع',
        'بالمفرق',
        'المفرق',
        'مفرق',
        'السعر',
        'سعرها',
        'سعره',
        'سعر',
        'يباع',
        'بـ',
      ],
    );
    if (priceMatch != null) {
      text = _removeRange(text, priceMatch.start, priceMatch.end);
    }

    // 2. Extract explicit category clause (e.g. "تصنيف غذائيات") so it never leaks into name
    final categoryMatch = _extractCategoryClause(text);
    if (categoryMatch != null) {
      text = _removeRange(text, categoryMatch.start, categoryMatch.end);
    }

    // 3. Extract quantity & unit without touching package sizes (e.g. 250 غرام, 1 لتر)
    final qtyResult = _extractQuantityAndUnit(text);
    if (qtyResult != null) {
      text = _removeRange(text, qtyResult.start, qtyResult.end);
    }

    final cleanedName = _cleanProductName(text);
    final name = cleanedName.isEmpty ? null : cleanedName;
    final quantity = qtyResult?.quantity;
    final unit = qtyResult?.unit ?? 'piece';
    final price = priceMatch?.amount;
    final priceCurrency = priceMatch?.currency ?? 'syp';
    final cost = costMatch?.amount;
    final costCurrency = costMatch?.currency ?? 'syp';

    // Explicit spoken category ALWAYS wins over guessing from product name
    final String category;
    if (categoryMatch != null) {
      category = _normalizeExplicitCategory(categoryMatch.value);
    } else {
      category = inferCategory(name ?? original);
    }

    final missing = <String>[];
    if (name == null) missing.add('name');
    if (quantity == null) missing.add('quantity');
    if (price == null) missing.add('price');
    if (cost == null) missing.add('cost');

    final foundScore = (4 - missing.length) / 4.0;
    final confidence = (0.35 + (foundScore * 0.55)).clamp(0.0, 0.9);

    return ParsedVoiceResult(
      transcript: original,
      name: name,
      quantity: quantity,
      unit: unit,
      price: price,
      priceCurrency: priceCurrency,
      cost: cost,
      costCurrency: costCurrency,
      category: category,
      confidence: confidence,
      missingFields: missing,
    );
  }

  String normalizeArabic(String input) {
    var s = input;
    _arabicDigits.forEach((k, v) {
      s = s.replaceAll(k, v);
    });

    // Remove Arabic diacritics (tashkeel) and tatweel
    s = s.replaceAll(RegExp(r'[ً-ٰٟـ]'), '');

    // Normalize Alef & Ya variants
    s = s
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ى', 'ي');

    // Normalize thousand separators like 28,000 or 28.000 -> 28000
    s = s.replaceAllMapped(
      RegExp(r'(\d{1,3})[,.](\d{3})(?!\d)'),
      (m) => '${m.group(1)}${m.group(2)}',
    );

    // Replace Arabic comma and sentence-ending punctuation with standard comma
    // (preserves decimal dots like 2.5 and abbreviations like ل.س)
    s = s
        .replaceAll('،', ',')
        .replaceAll('؛', ',')
        .replaceAll('؟', ',')
        .replaceAll('!', ',');
    s = s.replaceAll(RegExp(r'\.(?=\s|$|,)'), ',');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }

  _MoneyMatch? _extractMoneyClause(
    String text, {
    required List<String> keywords,
  }) {
    final kwPattern = keywords.map(RegExp.escape).join('|');
    final regex = RegExp(
      '(?:^|[\\s,])و?(?:$kwPattern)\\s*[:\\-]?\\s*([^,]+)',
    );
    final match = regex.firstMatch(text);
    if (match == null) return null;

    final phrase = (match.group(1) ?? '').trim();
    final parsed = _parseMoneyExpression(phrase);
    if (parsed == null) return null;

    final consumedEnd = match.start +
        match.group(0)!.indexOf(phrase) +
        parsed.consumedLength;
    return _MoneyMatch(
      amount: parsed.amount,
      currency: parsed.currency,
      start: match.start,
      end: consumedEnd.clamp(match.start, text.length),
    );
  }

  _ParsedMoney? _parseMoneyExpression(String phrase) {
    final p = phrase.trim();
    if (p.isEmpty) return null;

    // Handle "دولارين ونص" / "دولارين وربع" / "دولارين" / "دولار ونص" / "دولار وربع" / "نص دولار"
    final dualDollar = RegExp(
      r'^دولارين(?:\s+و\s*(?:نص|نصف|ربع|ثلاث ارباع|تلت ارباع))?',
    ).firstMatch(p);
    if (dualDollar != null) {
      double val = 2.0;
      val += _extractTrailingFraction(dualDollar.group(0)!);
      return _ParsedMoney(val, 'usd', dualDollar.end);
    }

    final singleDollar = RegExp(
      r'^دولار(?:\s+و\s*(?:نص|نصف|ربع|ثلاث ارباع|تلت ارباع))?',
    ).firstMatch(p);
    if (singleDollar != null) {
      double val = 1.0;
      val += _extractTrailingFraction(singleDollar.group(0)!);
      return _ParsedMoney(val, 'usd', singleDollar.end);
    }

    final halfDollar = RegExp(r'^(?:نص|نصف)\s+دولار').firstMatch(p);
    if (halfDollar != null) {
      return _ParsedMoney(0.5, 'usd', halfDollar.end);
    }

    final quarterDollar = RegExp(r'^ربع\s+دولار').firstMatch(p);
    if (quarterDollar != null) {
      return _ParsedMoney(0.25, 'usd', quarterDollar.end);
    }

    // Handle "الفين ونص" / "الفين و500" / "الفين وخمسمية" / "الفين" / "الف ونص" / "الف"
    final twoThousand = RegExp(
      r'^الفين(?:\s+و\s*(?:(نص|نصف|ربع)|(\d+)|(مئة|مائة|مية|ميتين|مئتين|مائتين|تلت\s*مية|تلتمية|تلات\s*مية|تلاتمية|ثلاثمئة|اربع\s*مية|اربعمية|اربعمئة|خمس\s*مية|خمسمية|خمسمئة|ست\s*مية|ستمية|ستمئة|سبع\s*مية|سبعمية|سبعمئة|تمن\s*مية|تمنمية|ثمانمئة|تسع\s*مية|تسعمية|تسعمئة)))?(?:\s*(?:ليرة|ليرات|ل\.س|سوري|سورية))?',
    ).firstMatch(p);
    if (twoThousand != null) {
      double val = 2000;
      if (twoThousand.group(1) != null) {
        val += _extractTrailingFraction(twoThousand.group(1)!) * 1000;
      } else if (twoThousand.group(2) != null) {
        val += double.tryParse(twoThousand.group(2)!) ?? 0;
      } else if (twoThousand.group(3) != null) {
        final key = twoThousand.group(3)!.replaceAll(RegExp(r'\s+'), ' ');
        val += _hundredsWords[key] ?? 0;
      }
      return _ParsedMoney(val, 'syp', twoThousand.end);
    }

    final oneThousand = RegExp(
      r'^الف(?:\s+و\s*(?:(نص|نصف|ربع)|(\d+)|(مئة|مائة|مية|ميتين|مئتين|مائتين|تلت\s*مية|تلتمية|تلات\s*مية|تلاتمية|ثلاثمئة|اربع\s*مية|اربعمية|اربعمئة|خمس\s*مية|خمسمية|خمسمئة|ست\s*مية|ستمية|ستمئة|سبع\s*مية|سبعمية|سبعمئة|تمن\s*مية|تمنمية|ثمانمئة|تسع\s*مية|تسعمية|تسعمئة)))?(?:\s*(?:ليرة|ليرات|ل\.س|سوري|سورية))?',
    ).firstMatch(p);
    if (oneThousand != null) {
      double val = 1000;
      if (oneThousand.group(1) != null) {
        val += _extractTrailingFraction(oneThousand.group(1)!) * 1000;
      } else if (oneThousand.group(2) != null) {
        val += double.tryParse(oneThousand.group(2)!) ?? 0;
      } else if (oneThousand.group(3) != null) {
        final key = oneThousand.group(3)!.replaceAll(RegExp(r'\s+'), ' ');
        val += _hundredsWords[key] ?? 0;
      }
      return _ParsedMoney(val, 'syp', oneThousand.end);
    }

    // Numeric or spoken number followed by unit/currency/compound hundreds
    final tokens = p.split(RegExp(r'\s+'));
    final numRead = _readNumberFromTokens(tokens);
    if (numRead == null) return null;

    double value = numRead.value;
    int idx = numRead.nextIndex;
    String currency = 'syp';
    bool isThousand = false;

    while (idx < tokens.length) {
      final t = tokens[idx];
      if (t == 'الف' || t == 'الاف' || t == 'الوف') {
        value *= 1000;
        isThousand = true;
        idx++;
      } else if (t == 'دولار' ||
          t == 'دولارات' ||
          t == '\$' ||
          t == 'usd' ||
          t == 'امريكي') {
        currency = 'usd';
        idx++;
      } else if (t == 'ليرة' ||
          t == 'ليرات' ||
          t == 'ل.س' ||
          t == 'سوري' ||
          t == 'سورية') {
        currency = 'syp';
        idx++;
      } else if (t == 'ونص' || t == 'ونصف') {
        value += isThousand ? 500 : 0.5;
        idx++;
      } else if (t == 'وربع') {
        value += isThousand ? 250 : 0.25;
        idx++;
      } else if (t.startsWith('و') && t.length > 1) {
        final rest = t.substring(1);
        final attachedNum = double.tryParse(rest);
        if (attachedNum != null && isThousand && attachedNum < 1000) {
          value += attachedNum;
          idx++;
        } else if (isThousand && _hundredsWords.containsKey(rest)) {
          value += _hundredsWords[rest]!;
          idx++;
        } else if (isThousand &&
            idx + 1 < tokens.length &&
            _hundredsWords.containsKey('$rest ${tokens[idx + 1]}')) {
          value += _hundredsWords['$rest ${tokens[idx + 1]}']!;
          idx += 2;
        } else {
          break;
        }
      } else if (t == 'و' && idx + 1 < tokens.length) {
        final next = tokens[idx + 1];
        final nextNum = double.tryParse(next);
        if (next == 'نص' || next == 'نصف') {
          value += isThousand ? 500 : 0.5;
          idx += 2;
        } else if (next == 'ربع') {
          value += isThousand ? 250 : 0.25;
          idx += 2;
        } else if (isThousand && nextNum != null && nextNum < 1000) {
          value += nextNum;
          idx += 2;
        } else if (_hundredsWords.containsKey(next)) {
          value += _hundredsWords[next]!;
          idx += 2;
        } else if (idx + 2 < tokens.length &&
            _hundredsWords.containsKey('$next ${tokens[idx + 2]}')) {
          value += _hundredsWords['$next ${tokens[idx + 2]}']!;
          idx += 3;
        } else {
          break;
        }
      } else {
        break;
      }
    }

    final consumedPhrase = tokens.sublist(0, idx).join(' ');
    return _ParsedMoney(value, currency, consumedPhrase.length);
  }

  double _extractTrailingFraction(String s) {
    if (s.contains('ثلاث ارباع') || s.contains('تلت ارباع')) return 0.75;
    if (s.contains('نص') || s.contains('نصف')) return 0.5;
    if (s.contains('ربع')) return 0.25;
    return 0.0;
  }

  _QtyMatch? _extractQuantityAndUnit(String text) {
    // 1. Carton / Box multiplication: "كرتونتين ضرب 12", "3 كراتين ضرب 6", "باكيتين ضرب 10"
    final multRegex = RegExp(
      r'(?:^|[\s,])((?:كرتونة|كرتون|كرتونتين|كراتين|صندوق|صندوقين|صناديق|باكيت|باكيتين|طرد|طردين|شوال|شوالين|(?:\d+(?:\.\d+)?|\S+)\s+(?:كرتونة|كراتين|كرتون|صندوق|صناديق|باكيت|باكيتات|طرد|طرود))\s*(?:ضرب|في|x|\*|×)\s*(\d+(?:\.\d+)?))',
    );
    final multMatch = multRegex.firstMatch(text);
    if (multMatch != null) {
      final full = multMatch.group(1)!;
      final right = double.tryParse(multMatch.group(2)!) ?? 1;
      double left = 1;
      if (full.contains('كرتونتين') ||
          full.contains('صندوقين') ||
          full.contains('باكيتين') ||
          full.contains('طردين') ||
          full.contains('شوالين')) {
        left = 2;
      } else {
        final leftNum = RegExp(r'^(\d+(?:\.\d+)?)').firstMatch(full);
        if (leftNum != null) {
          left = double.tryParse(leftNum.group(1)!) ?? 1;
        } else {
          final firstWord = full.split(RegExp(r'\s+')).first;
          left = _onesWords[firstWord] ?? 1;
        }
      }
      return _QtyMatch(
        quantity: left * right,
        unit: 'piece',
        start: multMatch.start,
        end: multMatch.end,
      );
    }

    // 2. Dozens: "دزينتين", "نص دزينة", "3 دزينات", "دزينة"
    final dozenRegex = RegExp(
      r'(?:^|[\s,])(?:(نص|نصف)\s+دزينة|دزينتين|(\d+(?:\.\d+)?)\s+دزين(?:ة|ات)|دزينة)(?=$|[\s,])',
    );
    final dozenMatch = dozenRegex.firstMatch(text);
    if (dozenMatch != null) {
      double qty = 12;
      final full = dozenMatch.group(0)!;
      if (dozenMatch.group(1) != null) {
        qty = 6;
      } else if (full.contains('دزينتين')) {
        qty = 24;
      } else if (dozenMatch.group(2) != null) {
        qty = (double.tryParse(dozenMatch.group(2)!) ?? 1) * 12;
      }
      return _QtyMatch(
        quantity: qty,
        unit: 'piece',
        start: dozenMatch.start,
        end: dozenMatch.end,
      );
    }

    // 3. Explicit piece/container count: "18 قنينة", "24 علبة", "10 حبات", "الكمية 15", "عدد 8"
    // Negative lookahead prevents "الكمية 10 كيلوغرام" from being consumed as 'piece'
    final countRegex = RegExp(
      r'(?:^|[\s,])(?:(?:الكمية|كمية|عدد|العدد)\s+(\d+(?:\.\d+)?)(?!\s*(?:كيلوغرام|كيلو\s+غرام|كيلوجرام|كيلو\s+جرام|كيلو|كغ|كجم))|(\d+(?:\.\d+)?)\s+(?:قنينة|قناني|علبة|علب|حبة|حبات|قطعة|قطع|كيس|اكياس|باكيت|باكيتات|ظرف|ظروف|عبوة|عبوات|قارورة|زجاجة|سطل|تنكة|رغيف|ربطة))(?=$|[\s,])',
    );
    final countMatch = countRegex.firstMatch(text);
    if (countMatch != null) {
      final numStr = countMatch.group(1) ?? countMatch.group(2);
      final qty = double.tryParse(numStr ?? '');
      if (qty != null) {
        return _QtyMatch(
          quantity: qty,
          unit: 'piece',
          start: countMatch.start,
          end: countMatch.end,
        );
      }
    }

    // 4. Bulk kilo stocktake: "10 كيلوغرام", "12 كيلو فرط", "وزن 5 كيلو", "الكمية 10 كيلو"
    // Runs only when no piece/container count was found in steps 1-3.
    final kiloRegex = RegExp(
      r'(?:^|[\s,])(?:(?:وزن|الوزن|كمية|الكمية)?\s*(\d+(?:\.\d+)?)\s*(?:كيلوغرام|كيلو\s+غرام|كيلوجرام|كيلو\s+جرام|كيلو|كغ|كجم)(?:\s*(?:فرط|بالكيلو))?|(?:بالكيلو|فرط))(?=$|[\s,])',
    );
    final kiloMatch = kiloRegex.firstMatch(text);
    if (kiloMatch != null) {
      final matchedStr = kiloMatch.group(0)!;
      final parsedNum = double.tryParse(kiloMatch.group(1) ?? '');
      final isExplicitBulk = matchedStr.contains('فرط') ||
          matchedStr.contains('بالكيلو') ||
          matchedStr.contains('وزن') ||
          matchedStr.contains('كمية') ||
          matchedStr.trimLeft().startsWith(',') ||
          (parsedNum != null && parsedNum > 1);
      if (isExplicitBulk) {
        return _QtyMatch(
          quantity: parsedNum ?? 1,
          unit: 'kg',
          start: kiloMatch.start,
          end: kiloMatch.end,
        );
      }
    }

    // 5. Spoken count before container word or kilo: "خمسة وعشرين حبة", "خمس علب", "عشرة كيلوغرام"
    final spokenContainer = RegExp(
      r'(?:^|[\s,])([^\d,]{2,25})\s+(?:(كيلوغرام|كيلو\s+غرام|كيلوجرام|كيلو\s+جرام|كيلو|كغ|كجم)|قنينة|قناني|علبة|علب|حبة|حبات|قطعة|قطع|كيس|اكياس)(?=$|[\s,])',
    ).firstMatch(text);
    if (spokenContainer != null) {
      final words = spokenContainer.group(1)!.trim().split(RegExp(r'\s+'));
      final read = _readNumberFromTokens(words);
      if (read != null && read.nextIndex == words.length) {
        final isKg = spokenContainer.group(2) != null;
        return _QtyMatch(
          quantity: read.value,
          unit: isKg ? 'kg' : 'piece',
          start: spokenContainer.start,
          end: spokenContainer.end,
        );
      }
    }

    return null;
  }

  _NumberRead? _readNumberFromTokens(List<String> tokens) {
    if (tokens.isEmpty) return null;

    // Direct numeric token
    final firstNum = double.tryParse(tokens.first);
    if (firstNum != null) {
      return _NumberRead(firstNum, 1);
    }

    double total = 0;
    int i = 0;
    bool foundAny = false;

    while (i < tokens.length) {
      final t = tokens[i];
      if (t == 'و' && foundAny) {
        i++;
        continue;
      }

      // Check two-word hundreds like "خمس مية"
      if (i + 1 < tokens.length) {
        final pair = '$t ${tokens[i + 1]}';
        if (_hundredsWords.containsKey(pair)) {
          total += _hundredsWords[pair]!;
          foundAny = true;
          i += 2;
          continue;
        }
      }

      if (_hundredsWords.containsKey(t)) {
        total += _hundredsWords[t]!;
        foundAny = true;
        i++;
      } else if (_tensWords.containsKey(t)) {
        total += _tensWords[t]!;
        foundAny = true;
        i++;
      } else if (_onesWords.containsKey(t)) {
        total += _onesWords[t]!;
        foundAny = true;
        i++;
      } else if (t.startsWith('و') && _hundredsWords.containsKey(t.substring(1))) {
        total += _hundredsWords[t.substring(1)]!;
        foundAny = true;
        i++;
      } else if (t.startsWith('و') && _tensWords.containsKey(t.substring(1))) {
        total += _tensWords[t.substring(1)]!;
        foundAny = true;
        i++;
      } else if (t.startsWith('و') && _onesWords.containsKey(t.substring(1))) {
        total += _onesWords[t.substring(1)]!;
        foundAny = true;
        i++;
      } else {
        break;
      }
    }

    if (!foundAny) return null;
    return _NumberRead(total, i);
  }

  String _removeRange(String text, int start, int end) {
    final before = text.substring(0, start);
    final after = text.substring(end);
    return '$before $after'.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  _CategoryMatch? _extractCategoryClause(String text) {
    final regex = RegExp(
      r'(?:^|[\s,])و?(?:التصنيف|تصنيف|القسم|قسم|الفئة|فئة)\s*[:\-]?\s*([^,]+)',
    );
    final match = regex.firstMatch(text);
    if (match == null) return null;
    final val = (match.group(1) ?? '').replaceAll(RegExp(r'[.،؛]+$'), '').trim();
    if (val.isEmpty) return null;
    return _CategoryMatch(value: val, start: match.start, end: match.end);
  }

  String _normalizeExplicitCategory(String rawCategory) {
    final cleaned = rawCategory.replaceAll(RegExp(r'[.،؛]+$'), '').trim();
    if (cleaned.isEmpty) return 'عام';
    final t = normalizeArabic(cleaned);
    if (RegExp(r'غذائيات|مواد غذائية|غذائية').hasMatch(t)) {
      return 'غذائيات';
    }
    if (RegExp(r'البان|البن.*اجب|اجبان|لبن.*جبن').hasMatch(t)) {
      return 'ألبان وأجبان';
    }
    final inferred = inferCategory(t);
    if (inferred != 'عام') {
      return inferred;
    }
    return cleaned;
  }

  String _cleanProductName(String text) {
    var s = text.replaceAll(',', ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    // Remove leading/trailing stray conjunctions or punctuation
    s = s.replaceAll(RegExp(r'^(?:و|بـ|\.)\s+'), '');
    s = s.replaceAll(RegExp(r'\s+(?:و|بـ|\.)$'), '');
    s = s.replaceAll(RegExp(r'[.،؛]+$'), '');
    return s.trim();
  }

  String inferCategory(String text) {
    final t = normalizeArabic(text);
    if (RegExp(r'شاي|قهوة|متة|عصير|كولا|بيبسي|سفن|ماء|مياه|نسكافيه|كابتشينو|مشروب').hasMatch(t)) {
      return 'مشروبات';
    }
    if (RegExp(r'زيت|سمنة|سمن|زبدة|مارغرين').hasMatch(t)) {
      return 'زيوت وسمنة';
    }
    if (RegExp(r'معلب|تونة|سردين|مرتديلا|فول|حمص|ذرة|فطر|صلصة|دبس|مربى|زيتون').hasMatch(t)) {
      return 'معلبات';
    }
    if (RegExp(r'صابون|شامبو|مسحوق|غسيل|كلور|سائل جلي|منظف|فلاش|ديتول|محارم|فاين|حفاض').hasMatch(t)) {
      return 'منظفات';
    }
    if (RegExp(r'حليب|البان|لبن|لبنة|اجبان|جبنة|جبن|قشطة|بيض').hasMatch(t)) {
      return 'ألبان وأجبان';
    }
    if (RegExp(r'شوكولا|بسكويت|بسكوت|ويفر|شيبس|حلوى|علكة|مارشميلو|كيك|نوتيلا').hasMatch(t)) {
      return 'سكاكر وشوكولا';
    }
    if (RegExp(r'رز|ارز|معكرونة|شعيرية|برغل|عدس|فاصولياء|سكر|طحين|دقيق|سميد').hasMatch(t)) {
      return 'حبوب وبقوليات';
    }
    if (RegExp(r'بهار|فلفل|كمون|ملح|قرفة|زعتر|سماق|كاري|هيل').hasMatch(t)) {
      return 'بهارات وتوابل';
    }
    if (RegExp(r'معجون اسنان|فرشاة|كريم|مزيل عرق|عطر').hasMatch(t)) {
      return 'عناية شخصية';
    }
    return 'عام';
  }
}

class _MoneyMatch {
  final double amount;
  final String currency;
  final int start;
  final int end;
  const _MoneyMatch({
    required this.amount,
    required this.currency,
    required this.start,
    required this.end,
  });
}

class _ParsedMoney {
  final double amount;
  final String currency;
  final int consumedLength;
  const _ParsedMoney(this.amount, this.currency, this.consumedLength);
}

class _QtyMatch {
  final double quantity;
  final String unit;
  final int start;
  final int end;
  const _QtyMatch({
    required this.quantity,
    required this.unit,
    required this.start,
    required this.end,
  });
}

class _NumberRead {
  final double value;
  final int nextIndex;
  const _NumberRead(this.value, this.nextIndex);
}

class _CategoryMatch {
  final String value;
  final int start;
  final int end;
  const _CategoryMatch({
    required this.value,
    required this.start,
    required this.end,
  });
}
