// All money is PEN in integer céntimos. Never use double for amounts.

/// 123456 -> "S/ 1,234.56"
String formatSoles(int cents) {
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  final soles = (abs ~/ 100)
      .toString()
      .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return '${sign}S/ $soles.${(abs % 100).toString().padLeft(2, '0')}';
}

/// "1234.5" / "1234,50" / "S/ 1,234.50" -> 123450. Empty -> null. Invalid -> FormatException.
int? parseSoles(String input) {
  var s = input.replaceAll(RegExp(r'[S/\s]'), '');
  if (s.isEmpty) return null;
  // Comma as decimal separator only when there is no dot and ≤2 trailing digits.
  if (!s.contains('.') && RegExp(r',\d{1,2}$').hasMatch(s)) {
    s = s.replaceFirst(',', '.');
  }
  s = s.replaceAll(',', '');
  final m = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(s);
  if (m == null) throw FormatException('Monto inválido: $input');
  return int.parse(m[1]!) * 100 + int.parse((m[2] ?? '0').padRight(2, '0'));
}
