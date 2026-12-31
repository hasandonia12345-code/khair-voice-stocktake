/// Utilities for internal barcode generation and EAN-13 / EAN-8 check-digit verification.
class BarcodeUtils {
  static String formatInternalBarcode(int sequence) {
    final padded = sequence.toString().padLeft(6, '0');
    return 'INT-$padded';
  }

  /// Returns null when the barcode is not an 8-digit or 13-digit numeric EAN,
  /// true when its check digit is valid, and false when the check digit fails.
  static bool? checkEanChecksum(String rawCode) {
    final code = rawCode.trim();
    if (!RegExp(r'^\d+$').hasMatch(code)) return null;
    if (code.length != 13 && code.length != 8) return null;

    final digits = code.codeUnits.map((c) => c - 48).toList();
    final checkDigit = digits.last;
    var sum = 0;

    if (code.length == 13) {
      for (var i = 0; i < 12; i++) {
        sum += digits[i] * (i.isEven ? 1 : 3);
      }
    } else {
      for (var i = 0; i < 7; i++) {
        sum += digits[i] * (i.isEven ? 3 : 1);
      }
    }

    final expected = (10 - (sum % 10)) % 10;
    return checkDigit == expected;
  }
}
