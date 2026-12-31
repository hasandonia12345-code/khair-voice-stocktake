class ParsedVoiceResult {
  final String transcript;
  final String? name;
  final double? quantity;
  final String unit;
  final double? price;
  final String priceCurrency;
  final double? cost;
  final String costCurrency;
  final String category;
  final double confidence;
  final List<String> missingFields;
  final String? warning;

  const ParsedVoiceResult({
    required this.transcript,
    required this.name,
    required this.quantity,
    required this.unit,
    required this.price,
    required this.priceCurrency,
    required this.cost,
    required this.costCurrency,
    required this.category,
    required this.confidence,
    required this.missingFields,
    this.warning,
  });

  ParsedVoiceResult copyWithWarning(String message) => ParsedVoiceResult(
        transcript: transcript,
        name: name,
        quantity: quantity,
        unit: unit,
        price: price,
        priceCurrency: priceCurrency,
        cost: cost,
        costCurrency: costCurrency,
        category: category,
        confidence: confidence,
        missingFields: missingFields,
        warning: message,
      );

  factory ParsedVoiceResult.fromJson(Map<String, dynamic> json) {
    final transcript = (json['transcript'] ?? '').toString().trim();
    final rawName = json['name']?.toString().trim();
    final name = (rawName == null || rawName.isEmpty) ? null : rawName;

    final quantity = _toDouble(json['quantity']);
    final rawUnit = (json['unit'] ?? 'piece').toString().trim().toLowerCase();
    final unit = (rawUnit == 'kg') ? 'kg' : 'piece';

    final price = _toDouble(json['price']);
    final priceCurrency = _normalizeCurrency(json['priceCurrency']);

    final cost = _toDouble(json['cost']);
    final costCurrency = _normalizeCurrency(json['costCurrency']);

    final rawCategory = json['category']?.toString().trim();
    final category =
        (rawCategory == null || rawCategory.isEmpty) ? 'عام' : rawCategory;

    final confidence = (_toDouble(json['confidence']) ?? 0.5).clamp(0.0, 1.0);

    final missing = <String>{};
    if (json['missingFields'] is List) {
      for (final item in (json['missingFields'] as List)) {
        final key = item.toString().trim();
        if (key.isNotEmpty) missing.add(key);
      }
    }
    if (name == null) missing.add('name');
    if (price == null) missing.add('price');
    if (cost == null) missing.add('cost');
    if (quantity == null) missing.add('quantity');

    return ParsedVoiceResult(
      transcript: transcript,
      name: name,
      quantity: quantity,
      unit: unit,
      price: price,
      priceCurrency: priceCurrency,
      cost: cost,
      costCurrency: costCurrency,
      category: category,
      confidence: confidence,
      missingFields: missing.toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'transcript': transcript,
      'name': name,
      'quantity': quantity,
      'unit': unit,
      'price': price,
      'priceCurrency': priceCurrency,
      'cost': cost,
      'costCurrency': costCurrency,
      'category': category,
      'confidence': confidence,
      'missingFields': missingFields,
    };
  }

  static double? _toDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    final cleaned = value.toString().replaceAll(',', '').trim();
    if (cleaned.isEmpty || cleaned.toLowerCase() == 'null') return null;
    return double.tryParse(cleaned);
  }

  static String _normalizeCurrency(dynamic value) {
    final s = (value ?? 'syp').toString().trim().toLowerCase();
    if (s == 'usd' || s == r'$' || s.contains('دولار')) {
      return 'usd';
    }
    return 'syp';
  }
}
