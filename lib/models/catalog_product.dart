class CatalogProduct {
  final String barcode;
  final String name;
  final double price;
  final String priceCurrency;
  final double? cost;
  final String costCurrency;
  final String unit;
  final String category;

  const CatalogProduct({
    required this.barcode,
    required this.name,
    required this.price,
    this.priceCurrency = 'syp',
    this.cost,
    this.costCurrency = 'syp',
    this.unit = 'piece',
    this.category = 'عام',
  });

  double computePriceSyp(double exchangeRate) {
    if (priceCurrency == 'usd') return (price * exchangeRate).roundToDouble();
    return price;
  }

  Map<String, Object?> toMap() {
    return {
      'barcode': barcode,
      'name': name,
      'price': price,
      'price_currency': priceCurrency,
      'cost': cost,
      'cost_currency': costCurrency,
      'unit': unit,
      'category': category,
    };
  }

  factory CatalogProduct.fromMap(Map<String, Object?> map) {
    return CatalogProduct(
      barcode: map['barcode'] as String,
      name: (map['name'] as String?) ?? '',
      price: ((map['price'] as num?) ?? 0).toDouble(),
      priceCurrency: (map['price_currency'] as String?) ?? 'syp',
      cost: (map['cost'] as num?)?.toDouble(),
      costCurrency: (map['cost_currency'] as String?) ?? 'syp',
      unit: (map['unit'] as String?) ?? 'piece',
      category: (map['category'] as String?) ?? 'عام',
    );
  }

  static CatalogProduct? fromKhairProductJson(Map<String, dynamic> json) {
    final barcode = (json['barcode'] ?? '').toString().trim();
    final name = (json['name'] ?? '').toString().trim();
    if (barcode.isEmpty || name.isEmpty) return null;

    final priceCurrency =
        (json['priceCurrency'] ?? 'syp').toString().toLowerCase() == 'usd'
            ? 'usd'
            : 'syp';
    final rawPrice = priceCurrency == 'usd'
        ? _num(json['priceUsd']) ?? _num(json['price']) ?? 0
        : _num(json['price']) ?? 0;

    final costCurrency =
        (json['costCurrency'] ?? 'syp').toString().toLowerCase() == 'usd'
            ? 'usd'
            : 'syp';
    final rawCost = costCurrency == 'usd'
        ? _num(json['costPriceUsd'])
        : _num(json['costPrice']);
    final effectiveCost = (rawCost != null && rawCost > 0) ? rawCost : null;

    final unit = (json['unit'] ?? 'piece').toString().toLowerCase() == 'kg'
        ? 'kg'
        : 'piece';
    final rawCategory = (json['category'] ?? '').toString().trim();

    return CatalogProduct(
      barcode: barcode,
      name: name,
      price: rawPrice,
      priceCurrency: priceCurrency,
      cost: effectiveCost,
      costCurrency: costCurrency,
      unit: unit,
      category: rawCategory.isEmpty ? 'عام' : rawCategory,
    );
  }

  static double? _num(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().trim());
  }
}
