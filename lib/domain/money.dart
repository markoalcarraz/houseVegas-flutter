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
int? parseSoles(String input) => _parseFixed(input.replaceAll(RegExp(r'[S/\s]'), ''), 2);

/// Meter value "1234.567" -> 1234567 (milli-units). Empty -> null.
int? parseMilli(String input) => _parseFixed(input.trim(), 3);

/// 1234567 -> "1234.567"
String formatMilli(int milli) =>
    '${milli ~/ 1000}.${(milli % 1000).toString().padLeft(3, '0')}';

int? _parseFixed(String s, int decimals) {
  if (s.isEmpty) return null;
  // Comma as decimal separator only when there is no dot and it ends the number.
  if (!s.contains('.') && RegExp(',\\d{1,$decimals}\$').hasMatch(s)) {
    s = s.replaceFirst(',', '.');
  }
  s = s.replaceAll(',', '');
  final m = RegExp('^(\\d+)(?:\\.(\\d{1,$decimals}))?\$').firstMatch(s);
  if (m == null) throw FormatException('Valor inválido: $s');
  var scale = 1;
  for (var i = 0; i < decimals; i++) {
    scale *= 10;
  }
  return int.parse(m[1]!) * scale + int.parse((m[2] ?? '0').padRight(decimals, '0'));
}
