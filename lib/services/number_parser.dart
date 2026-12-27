/// Parses user-entered numbers supporting Arabic-Indic (٠-٩),
/// Eastern Arabic/Persian (۰-۹) digits, Arabic decimal separator (٫),
/// and thousand separators (',' or '،' or spaces).
double? parseLocalizedDouble(String? input) {
  if (input == null) return null;
  var s = input.trim();
  if (s.isEmpty) return null;

  const digitMap = {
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

  digitMap.forEach((k, v) {
    s = s.replaceAll(k, v);
  });

  // Replace Arabic decimal mark with standard dot
  s = s.replaceAll('٫', '.');
  // Remove thousand separators and whitespace
  s = s.replaceAll(',', '').replaceAll('،', '').replaceAll(RegExp(r'\s+'), '');

  return double.tryParse(s);
}
