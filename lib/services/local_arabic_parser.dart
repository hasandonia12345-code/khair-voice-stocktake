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
          ],
        ) ??
        _extractBarePrice(text);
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

    s = s.replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '');

    s = s
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ى', 'ي');

    s = _normalizeSeparators(s);
    s = _normalizeSpokenVariants(s);

    s = s
        .replaceAll('،', ',')
        .replaceAll('؛', ',')
        .replaceAll('؟', ',')
        .replaceAll('!', ',');
    s = s.replaceAll(RegExp(r'\.(?=\s|$|,)'), ',');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }

  static String _normalizeSeparators(String input) {
    var s = input
        .replaceAll('٫', '.')
        .replaceAll('٬', ',')
        .replaceAllMapped(RegExp(r'(\d)،(?=\d)'), (m) => '${m.group(1)},');

    s = s.replaceAllMapped(
      RegExp(r'(?<![\d.,])[1-9]\d{0,2}(?:,\d{3})+(?!\d)'),
      (m) => m.group(0)!.replaceAll(',', ''),
    );
    s = s.replaceAllMapped(
      RegExp(r'(?<![\d.,])[1-9]\d{0,2}(?:\.\d{3}){2,}(?!\d)'),
      (m) => m.group(0)!.replaceAll('.', ''),
    );
    s = s.replaceAllMapped(
      RegExp(
        r'(?<![\d.,])([1-9]\d{0,2})\.(\d{3})(?![\d.])(?!\s*(?:كيلو|كغ|كجم|لتر|ليتر))',
      ),
      (m) => '${m.group(1)}${m.group(2)}',
    );
    return s.replaceAllMapped(
      RegExp(r'(?<![\d.,])(\d+),(\d{1,3})(?![\d,])'),
      (m) => '${m.group(1)}.${m.group(2)}',
    );
  }

  static const Map<String, String> _fusedThousands = {
    'تلتلاف': 'تلات الاف',
    'تلتتلاف': 'تلات الاف',
    'اربعتلاف': 'اربع الاف',
    'خمستلاف': 'خمس الاف',
    'ستلاف': 'ست الاف',
    'ستتلاف': 'ست الاف',
    'سبعتلاف': 'سبع الاف',
    'تمنتلاف': 'تمن الاف',
    'تسعتلاف': 'تسع الاف',
    'عشرتلاف': 'عشر الاف',
    'تلاف': 'الاف',
  };

  static String _normalizeSpokenVariants(String input) {
    var s = input.replaceAllMapped(
      RegExp(
        r'(\d)(?=(?:الف|الاف|مليون|ملايين|ليرة|ليره|دولار|كيلو|حبة|حبه|قطعة|قطعه|علبة|علبه))',
      ),
      (m) => '${m.group(1)} ',
    );
    s = s.replaceAllMapped(
      RegExp(
        r'(?<![ء-ي])(و?ب?(?:واحد|وحد|ثلاث|تلات|اربع|خمس|ست|سبع|ثماني|تماني|تسع|عشر|مي|مئ|مائ|(?:تلت|اربع|خمس|ست|سبع|تمن|تسع)مي|دزين|حب|علب|قطع|قنين|كرتون|لير))ه(?![ء-ي])',
      ),
      (m) => '${m.group(1)}ة',
    );
    return s.split(' ').map((word) {
      final hasWaw = word.startsWith('و') && word.length > 1;
      final core = hasWaw ? word.substring(1) : word;
      final expanded = _fusedThousands[core];
      return expanded == null ? word : '${hasWaw ? 'و' : ''}$expanded';
    }).join(' ');
  }

  static final RegExp _correctionPattern = RegExp(
    r'^[\s,]*(?:لا[\s,]+)?(?:عفوا|قصدي|اقصد|اسف)[\s,]*(?:سعر\s+)?',
  );

  _MoneyMatch _applySpokenCorrections(String text, _MoneyMatch initial) {
    var current = initial;
    while (true) {
      final rest = text.substring(current.end);
      final correction = _correctionPattern.firstMatch(rest);
      if (correction == null) return current;
      final phrase = rest.substring(correction.end).split(',').first;
      final parsed = _parseMoneyExpression(phrase);
      if (parsed == null) return current;
      current = _MoneyMatch(
        amount: parsed.amount,
        currency: parsed.currency,
        start: current.start,
        end: current.end + correction.end + parsed.consumedLength,
      );
    }
  }

  _MoneyMatch? _extractBarePrice(String text) {
    for (final match in RegExp(r'(?:^|[\s,])ب\s*(?=\S)').allMatches(text)) {
      final phrase = text.substring(match.end).split(',').first;
      final parsed = _parseMoneyExpression(phrase);
      if (parsed == null) continue;
      return _MoneyMatch(
        amount: parsed.amount,
        currency: parsed.currency,
        start: match.start,
        end: match.end + parsed.consumedLength,
      );
    }
    return null;
  }

  _ParsedMoney? _parseMillions(String phrase) {
    final tokens = phrase.split(' ');
    double millions;
    int idx;
    if (tokens.first == 'مليون') {
      millions = 1;
      idx = 1;
    } else if (tokens.first == 'مليونين') {
      millions = 2;
      idx = 1;
    } else {
      final read = _readNumberFromTokens(tokens);
      if (read == null || read.nextIndex >= tokens.length) return null;
      final word = tokens[read.nextIndex];
      if (word != 'مليون' && word != 'ملايين') return null;
      millions = read.value;
      idx = read.nextIndex + 1;
    }
    final head = tokens.sublist(0, idx).join(' ');
    final tail = phrase.substring(head.length);
    final fraction = RegExp(r'^\s+و\s*(نص|نصف|ربع)(?=\s|$)').firstMatch(tail);
    if (fraction != null) {
      return _ParsedMoney(
        (millions + _extractTrailingFraction(fraction.group(1)!)) * 1000000,
        'syp',
        head.length + fraction.end,
      );
    }
    final joiner = RegExp(r'^\s+و\s*').firstMatch(tail);
    if (joiner != null) {
      final rest = _parseMoneyExpression(tail.substring(joiner.end));
      if (rest != null && rest.amount < 1000000 && rest.currency == 'syp') {
        return _ParsedMoney(
          millions * 1000000 + rest.amount,
          'syp',
          head.length + joiner.end + rest.consumedLength,
        );
      }
    }
    return _ParsedMoney(millions * 1000000, 'syp', head.length);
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
    return _applySpokenCorrections(
      text,
      _MoneyMatch(
        amount: parsed.amount,
        currency: parsed.currency,
        start: match.start,
        end: consumedEnd.clamp(match.start, text.length),
      ),
    );
  }

  _ParsedMoney? _parseMoneyExpression(String phrase) {
    final p = phrase.trim();
    if (p.isEmpty) return null;

    final millions = _parseMillions(p);
    if (millions != null) return millions;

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
          t == r'$' ||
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

    // 3. Explicit piece/container count
    final countRegex = RegExp(
      r'(?:^|[\s,])(?:(?:الكمية|كمية|عدد|العدد)\s+(\d+(?:\.\d+)?)(?!\s*(?:كيلوغرام|كيلو\s+غرام|كيلوجرام|كيلو\s+جرام|كيلوين|كيلو|كغ|كجم))|(\d+(?:\.\d+)?)\s+(?:قنينة|قناني|علبة|علب|حبة|حبات|قطعة|قطع|كيس|اكياس|باكيت|باكيتات|ظرف|ظروف|عبوة|عبوات|قارورة|زجاجة|سطل|تنكة|رغيف|ربطة))(?=$|[\s,])',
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

    // 3b. Spoken count after the keyword: "الكمية خمسة", "عدد عشرين", "الكمية خمسة كيلو ونص"
    final spokenKeyword =
        RegExp(r'(?:^|[\s,])(?:الكمية|كمية|العدد|عدد)\s+(?=[^\d\s])')
            .firstMatch(text);
    if (spokenKeyword != null) {
      final phrase = text.substring(spokenKeyword.end).split(',').first;
      final tokens = phrase.split(' ');
      final read = _readNumberFromTokens(tokens);
      if (read != null) {
        final numberText = tokens.sublist(0, read.nextIndex).join(' ');
        final rest = phrase.substring(numberText.length);
        final kilo = RegExp(
          r'^\s*(?:كيلوغرام|كيلو\s+غرام|كيلوجرام|كيلو\s+جرام|كيلو|كغ|كجم)(?:\s+و\s*(نص|نصف|ربع|ثلاث ارباع|تلت ارباع))?',
        ).firstMatch(rest);
        final frac = kilo?.group(1) != null
            ? _extractTrailingFraction(kilo!.group(1)!)
            : 0.0;
        return _QtyMatch(
          quantity: read.value + frac,
          unit: kilo == null ? 'piece' : 'kg',
          start: spokenKeyword.start,
          end: spokenKeyword.end + numberText.length + (kilo?.end ?? 0),
        );
      }
    }

    // 4a. Dual kilo & explicit fractional kilo (Bug 21)
    final dualKiloRegex = RegExp(
      r'(?:^|[\s,])(?:(?:وزن|الوزن|كمية|الكمية)\s+)?كيلوين(?:\s+و\s*(نص|نصف|ربع|ثلاث ارباع|تلت ارباع))?(?:\s*(?:فرط|بالكيلو))?(?=$|[\s,])',
    );
    final dualKiloMatch = dualKiloRegex.firstMatch(text);
    if (dualKiloMatch != null) {
      final frac = dualKiloMatch.group(1) != null
          ? _extractTrailingFraction(dualKiloMatch.group(1)!)
          : 0.0;
      return _QtyMatch(
        quantity: 2.0 + frac,
        unit: 'kg',
        start: dualKiloMatch.start,
        end: dualKiloMatch.end,
      );
    }

    final explicitSingleOrFracKiloRegex = RegExp(
      r'(?:^|[\s,])(?:وزن|الوزن|كمية|الكمية)\s+(?:(نص|نصف|ربع|ثلاث ارباع|تلت ارباع)\s+(?:كيلوغرام|كيلو\s+غرام|كيلوجرام|كيلو\s+جرام|كيلو|كغ|كجم)|(?:كيلوغرام|كيلو\s+غرام|كيلوجرام|كيلو\s+جرام|كيلو|كغ|كجم)(?:\s+و\s*(نص|نصف|ربع|ثلاث ارباع|تلت ارباع))?)(?:\s*(?:فرط|بالكيلو))?(?=$|[\s,])',
    );
    final explicitKiloMatch = explicitSingleOrFracKiloRegex.firstMatch(text);
    if (explicitKiloMatch != null) {
      final double qty;
      if (explicitKiloMatch.group(1) != null) {
        qty = _extractTrailingFraction(explicitKiloMatch.group(1)!);
      } else {
        final trailing = explicitKiloMatch.group(2);
        qty = 1.0 + (trailing != null ? _extractTrailingFraction(trailing) : 0.0);
      }
      return _QtyMatch(
        quantity: qty,
        unit: 'kg',
        start: explicitKiloMatch.start,
        end: explicitKiloMatch.end,
      );
    }

    // 4b. Numeric bulk kilo with optional spoken trailing fraction (Bug 21)
    final kiloRegex = RegExp(
      r'(?:^|[\s,])(?:(?:وزن|الوزن|كمية|الكمية)?\s*(\d+(?:\.\d+)?)\s*(?:كيلوغرام|كيلو\s+غرام|كيلوجرام|كيلو\s+جرام|كيلو|كغ|كجم)(?:\s+و\s*(نص|نصف|ربع|ثلاث ارباع|تلت ارباع))?(?:\s*(?:فرط|بالكيلو))?|(?:بالكيلو|فرط))(?=$|[\s,])',
    );
    final kiloMatch = kiloRegex.firstMatch(text);
    if (kiloMatch != null) {
      final matchedStr = kiloMatch.group(0)!;
      final parsedNum = double.tryParse(kiloMatch.group(1) ?? '');
      final trailingFracStr = kiloMatch.group(2);
      final trailingFrac = trailingFracStr != null
          ? _extractTrailingFraction(trailingFracStr)
          : 0.0;
      final isExplicitBulk = matchedStr.contains('فرط') ||
          matchedStr.contains('بالكيلو') ||
          matchedStr.contains('وزن') ||
          matchedStr.contains('كمية') ||
          matchedStr.trimLeft().startsWith(',') ||
          trailingFrac > 0 ||
          (parsedNum != null && parsedNum > 1);
      if (isExplicitBulk) {
        return _QtyMatch(
          quantity: (parsedNum ?? 1) + trailingFrac,
          unit: 'kg',
          start: kiloMatch.start,
          end: kiloMatch.end,
        );
      }
    }

    // 5. Spoken count before container word or kilo
    final spokenContainer = RegExp(
      r'(?:^|[\s,])([^\d,]{2,25})\s+(?:(كيلوغرام|كيلو\s+غرام|كيلوجرام|كيلو\s+جرام|كيلو|كغ|كجم)(?:\s+و\s*(نص|نصف|ربع|ثلاث ارباع|تلت ارباع))?|قنينة|قناني|علبة|علب|حبة|حبات|قطعة|قطع|كيس|اكياس)(?=$|[\s,])',
    ).firstMatch(text);
    if (spokenContainer != null) {
      final words = spokenContainer.group(1)!.trim().split(RegExp(r'\s+'));
      final read = _readNumberFromTokens(words);
      if (read != null && read.nextIndex == words.length) {
        final isKg = spokenContainer.group(2) != null;
        final frac = spokenContainer.group(3) != null
            ? _extractTrailingFraction(spokenContainer.group(3)!)
            : 0.0;
        return _QtyMatch(
          quantity: read.value + frac,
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
      } else if (t.startsWith('و') &&
          _hundredsWords.containsKey(t.substring(1))) {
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
      r'(?:^|[\s,])و?(?:التصنيف|تصنيف|القسم|قسم|الفئة|فئة)\s*[:\-]?\s*([^,]+?)(?=\s+(?:الكمية|كمية|العدد|عدد|الوزن|وزن)(?:\s|$)|\s+\d|,|$)',
    );
    final match = regex.firstMatch(text);
    if (match == null) return null;
    final val =
        (match.group(1) ?? '').replaceAll(RegExp(r'[.،؛]+$'), '').trim();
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
    s = s.replaceAll(RegExp(r'^(?:و|بـ|\.)\s+'), '');
    s = s.replaceAll(RegExp(r'\s+(?:و|بـ|\.)$'), '');
    s = s.replaceAll(RegExp(r'[.،؛]+$'), '');
    return s.trim();
  }

  String inferCategory(String text) {
    final t = normalizeArabic(text);
    if (RegExp(
      r'شاي|قهوة|متة|عصير|كولا|بيبسي|سفن|ماء|مياه|نسكافيه|كابتشينو|مشروب',
    ).hasMatch(t)) {
      return 'مشروبات';
    }
    if (RegExp(r'زيت(?!ون)|سمنة|سمن|زبدة|مارغرين').hasMatch(t)) {
      return 'زيوت وسمنة';
    }
    if (RegExp(
      r'معلب|تونة|سردين|مرتديلا|فول|حمص|ذرة|فطر|صلصة|دبس|مربى|زيتون',
    ).hasMatch(t)) {
      return 'معلبات';
    }
    if (RegExp(
      r'صابون|شامبو|مسحوق|غسيل|كلور|سائل جلي|منظف|فلاش|ديتول|محارم|فاين|حفاض',
    ).hasMatch(t)) {
      return 'منظفات';
    }
    if (RegExp(r'حليب|البان|لبن|لبنة|اجبان|جبنة|جبن|قشطة|بيض').hasMatch(t)) {
      return 'ألبان وأجبان';
    }
    if (RegExp(
      r'شوكولا|بسكويت|بسكوت|ويفر|شيبس|حلوى|علكة|مارشميلو|كيك|نوتيلا',
    ).hasMatch(t)) {
      return 'سكاكر وشوكولا';
    }
    if (RegExp(
      r'(?<![ء-ي])(?:ال)?ا?رز(?![ء-ي])|معكرونة|شعيرية|برغل|عدس|فاصولياء|سكر|طحين|دقيق|سميد',
    ).hasMatch(t)) {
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
