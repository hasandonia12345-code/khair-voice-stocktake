import 'dart:convert';
import 'dart:math' as math;

enum StocktakeItemStatus {
  pendingAudio('pending_audio'),
  parsed('parsed'),
  saved('saved');

  final String dbValue;
  const StocktakeItemStatus(this.dbValue);

  static StocktakeItemStatus fromDb(String? value) {
    switch (value) {
      case 'pending_audio':
        return StocktakeItemStatus.pendingAudio;
      case 'parsed':
        return StocktakeItemStatus.parsed;
      case 'saved':
      default:
        return StocktakeItemStatus.saved;
    }
  }
}

class StocktakeItem {
  final String id;
  final String zoneId;
  final String barcode;
  final String name;
  final double quantity;
  final String unit; // 'piece' or 'kg'
  final double? rawPrice;
  final String priceCurrency; // 'syp' or 'usd'
  final double? rawCost;
  final String costCurrency; // 'syp' or 'usd'
  final String category;
  final String? transcript;
  final String? audioPath;
  final StocktakeItemStatus status;
  final double? confidence;
  final List<String> missingFields;

  /// Amount added while the recording is still waiting for transcription.
  final double pendingQuantityDelta;
  final DateTime createdAt;
  final DateTime updatedAt;

  const StocktakeItem({
    required this.id,
    required this.zoneId,
    required this.barcode,
    this.name = '',
    this.quantity = 1,
    this.unit = 'piece',
    this.rawPrice,
    this.priceCurrency = 'syp',
    this.rawCost,
    this.costCurrency = 'syp',
    this.category = 'عام',
    this.transcript,
    this.audioPath,
    this.status = StocktakeItemStatus.saved,
    this.confidence,
    this.missingFields = const [],
    this.pendingQuantityDelta = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  double get effectiveQuantity => quantity + pendingQuantityDelta;

  bool get isCompleteForAutoSave =>
      name.trim().isNotEmpty &&
      rawPrice != null &&
      rawPrice! > 0 &&
      quantity >= 0 &&
      !missingFields.contains('quantity');

  double computePriceSyp(double exchangeRate) {
    final p = rawPrice ?? 0;
    if (priceCurrency == 'usd') {
      return (p * exchangeRate).roundToDouble();
    }
    return p;
  }

  double computePriceUsd(double exchangeRate) {
    final p = rawPrice ?? 0;
    if (priceCurrency == 'usd') {
      return _roundTo(p, 6);
    }
    if (exchangeRate <= 0) return 0;
    return _roundTo(p / exchangeRate, 6);
  }

  double computeCostPriceSyp(double exchangeRate) {
    final c = rawCost;
    if (c == null) return 0;
    if (costCurrency == 'usd') {
      return (c * exchangeRate).roundToDouble();
    }
    return c;
  }

  double? computeCostPriceUsd(double exchangeRate) {
    final c = rawCost;
    if (c == null) return null;
    if (costCurrency == 'usd') {
      return _roundTo(c, 6);
    }
    // Khair Al-Sham rule: when costCurrency == 'syp', costPriceUsd MUST be null
    return null;
  }

  double? expectedUnitProfitSyp(double exchangeRate) {
    if (rawPrice == null || rawCost == null) return null;
    return computePriceSyp(exchangeRate) - computeCostPriceSyp(exchangeRate);
  }

  StocktakeItem copyWith({
    String? id,
    String? zoneId,
    String? barcode,
    String? name,
    double? quantity,
    String? unit,
    double? rawPrice,
    bool clearRawPrice = false,
    String? priceCurrency,
    double? rawCost,
    bool clearRawCost = false,
    String? costCurrency,
    String? category,
    String? transcript,
    String? audioPath,
    bool clearAudioPath = false,
    StocktakeItemStatus? status,
    double? confidence,
    List<String>? missingFields,
    double? pendingQuantityDelta,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return StocktakeItem(
      id: id ?? this.id,
      zoneId: zoneId ?? this.zoneId,
      barcode: barcode ?? this.barcode,
      name: name ?? this.name,
      quantity: quantity ?? this.quantity,
      unit: unit ?? this.unit,
      rawPrice: clearRawPrice ? null : (rawPrice ?? this.rawPrice),
      priceCurrency: priceCurrency ?? this.priceCurrency,
      rawCost: clearRawCost ? null : (rawCost ?? this.rawCost),
      costCurrency: costCurrency ?? this.costCurrency,
      category: category ?? this.category,
      transcript: transcript ?? this.transcript,
      audioPath: clearAudioPath ? null : (audioPath ?? this.audioPath),
      status: status ?? this.status,
      confidence: confidence ?? this.confidence,
      missingFields: missingFields ?? this.missingFields,
      pendingQuantityDelta: pendingQuantityDelta ?? this.pendingQuantityDelta,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'zone_id': zoneId,
      'barcode': barcode,
      'name': name,
      'quantity': quantity,
      'unit': unit,
      'raw_price': rawPrice,
      'price_currency': priceCurrency,
      'raw_cost': rawCost,
      'cost_currency': costCurrency,
      'category': category,
      'transcript': transcript,
      'audio_path': audioPath,
      'status': status.dbValue,
      'confidence': confidence,
      'missing_fields': jsonEncode(missingFields),
      'pending_quantity_delta': pendingQuantityDelta,
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
    };
  }

  factory StocktakeItem.fromMap(Map<String, Object?> map) {
    List<String> parsedMissing = const [];
    final rawMissing = map['missing_fields'] as String?;
    if (rawMissing != null && rawMissing.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMissing);
        if (decoded is List) {
          parsedMissing = decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {}
    }

    return StocktakeItem(
      id: map['id'] as String,
      zoneId: map['zone_id'] as String,
      barcode: map['barcode'] as String,
      name: (map['name'] as String?) ?? '',
      quantity: ((map['quantity'] as num?) ?? 1).toDouble(),
      unit: (map['unit'] as String?) ?? 'piece',
      rawPrice: (map['raw_price'] as num?)?.toDouble(),
      priceCurrency: (map['price_currency'] as String?) ?? 'syp',
      rawCost: (map['raw_cost'] as num?)?.toDouble(),
      costCurrency: (map['cost_currency'] as String?) ?? 'syp',
      category: (map['category'] as String?) ?? 'عام',
      transcript: map['transcript'] as String?,
      audioPath: map['audio_path'] as String?,
      status: StocktakeItemStatus.fromDb(map['status'] as String?),
      confidence: (map['confidence'] as num?)?.toDouble(),
      missingFields: parsedMissing,
      pendingQuantityDelta:
          ((map['pending_quantity_delta'] as num?) ?? 0).toDouble(),
      createdAt: DateTime.parse(map['created_at'] as String),
      updatedAt: DateTime.parse(map['updated_at'] as String),
    );
  }

  static double _roundTo(double value, int decimals) {
    final factor = math.pow(10, decimals);
    return (value * factor).round() / factor;
  }
}
