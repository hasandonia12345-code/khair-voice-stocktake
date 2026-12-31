import '../models/catalog_product.dart';
import '../models/stocktake_item.dart';

class ItemValidationWarning {
  final String code;
  final String message;

  const ItemValidationWarning({
    required this.code,
    required this.message,
  });
}

class ItemValidator {
  static const double lowConfidenceThreshold = 0.7;
  static const double catalogPriceDiffRatio = 0.5;
  static const double defaultMinSuspiciousSypPrice = 500.0;
  static const double maxNormalQuantity = 1000.0;

  static List<ItemValidationWarning> validate(
    StocktakeItem item, {
    required double exchangeRate,
    CatalogProduct? catalogProduct,
    double minSuspiciousSypPrice = defaultMinSuspiciousSypPrice,
  }) {
    final warnings = <ItemValidationWarning>[];

    if (item.missingFields.contains('quantity')) {
      warnings.add(
        const ItemValidationWarning(
          code: 'missing_quantity',
          message: 'الكمية لم تُذكر بوضوح في الصوت — يرجى التحقق منها.',
        ),
      );
    }

    if (item.effectiveQuantity > maxNormalQuantity) {
      warnings.add(
        ItemValidationWarning(
          code: 'high_quantity',
          message:
              'الكمية مرتفعة جداً (${item.effectiveQuantity.toStringAsFixed(0)} > ${maxNormalQuantity.toStringAsFixed(0)}).',
        ),
      );
    }

    if (item.confidence != null && item.confidence! < lowConfidenceThreshold) {
      final pct = (item.confidence! * 100).round();
      warnings.add(
        ItemValidationWarning(
          code: 'low_confidence',
          message: 'ثقة التفريغ منخفضة ($pct%) — يرجى سماع الصوت ومراجعته.',
        ),
      );
    }

    if (item.rawPrice != null && item.rawPrice! > 0) {
      final priceSyp = item.computePriceSyp(exchangeRate);

      if (item.priceCurrency == 'syp' &&
          minSuspiciousSypPrice > 0 &&
          priceSyp < minSuspiciousSypPrice) {
        warnings.add(
          ItemValidationWarning(
            code: 'low_syp_price',
            message:
                'سعر المبيع بالليرة منخفض جداً (${priceSyp.toStringAsFixed(0)} ل.س).',
          ),
        );
      }

      if (item.rawCost != null && item.rawCost! > 0) {
        final costSyp = item.computeCostPriceSyp(exchangeRate);
        if (costSyp > priceSyp) {
          warnings.add(
            const ItemValidationWarning(
              code: 'cost_exceeds_price',
              message: 'سعر التكلفة أعلى من سعر المبيع (خسارة محتملة).',
            ),
          );
        }
      }

      if (catalogProduct != null && catalogProduct.price > 0) {
        final catSyp = catalogProduct.computePriceSyp(exchangeRate);
        if (catSyp > 0) {
          final diffRatio = (priceSyp - catSyp).abs() / catSyp;
          if (diffRatio > catalogPriceDiffRatio) {
            final pct = (diffRatio * 100).round();
            warnings.add(
              ItemValidationWarning(
                code: 'catalog_price_diff',
                message:
                    'السعر يختلف عن سعر الكتالوج بنسبة $pct% (الكتالوج: ${catSyp.toStringAsFixed(0)} ل.س).',
              ),
            );
          }
        }
      }
    }

    return warnings;
  }
}
