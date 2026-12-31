const String _arabicIndicDigits = '٠١٢٣٤٥٦٧٨٩';
const String _persianDigits = '۰۱۲۳۴۵۶۷۸۹';

/// Parses user-entered numbers. A comma is a thousands separator only when it
/// splits groups of exactly three digits ("28,000"); otherwise it is a decimal
/// mark ("2,5" -> 2.5, "0,500" -> 0.5). Ambiguous input returns null.
double? parseLocalizedDouble(String? input) {
  if (input == null) return null;
  var s = input.trim();
  if (s.isEmpty) return null;
  for (var i = 0; i < 10; i++) {
    s = s
        .replaceAll(_arabicIndicDigits[i], '$i')
        .replaceAll(_persianDigits[i], '$i');
  }
  s = s
      .replaceAll('٫', '.')
      .replaceAll('٬', ',')
      .replaceAll('،', ',')
      .replaceAll(RegExp(r'\s+'), '');

  if (RegExp(r'^-?[1-9]\d{0,2}(,\d{3})+(\.\d+)?$').hasMatch(s)) {
    s = s.replaceAll(',', '');
  } else if (RegExp(r'^-?\d+,\d+$').hasMatch(s)) {
    s = s.replaceAll(',', '.');
  }
  return double.tryParse(s);
}

/// Text for editable fields: never rounds, so open + save cannot change a value.
String formatEditableNumber(double value) {
  if (value == value.roundToDouble()) return value.round().toString();
  return value.toString();
}
