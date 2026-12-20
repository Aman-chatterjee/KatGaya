import 'package:intl/intl.dart';

/// Money is stored as whole paise (₹1 = 100) to avoid rounding errors.

final _withPaise =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
final _wholeRupees =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

/// ₹1,23,456.50, or ₹1,23,456 when there are no paise.
String formatMoney(int paise) =>
    (paise % 100 == 0 ? _wholeRupees : _withPaise).format(paise / 100);

/// Short, the Indian way: ₹15 L, ₹1.05 Cr; below a lakh, whole rupees.
String formatMoneyShort(int paise) {
  final r = paise / 100;
  String trim(double v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  if (r.abs() >= 10000000) return '₹${trim(r / 10000000)} Cr';
  if (r.abs() >= 100000) return '₹${trim(r / 100000)} L';
  return _wholeRupees.format(r.round());
}

/// Parses what the user typed ("1,250.5") into paise. Null if invalid.
int? parseRupees(String input) {
  final text = input.replaceAll(',', '').replaceAll('₹', '').trim();
  if (!RegExp(r'^\d{1,12}(\.\d{0,2})?$').hasMatch(text)) return null;
  final parts = text.split('.');
  final rupees = int.parse(parts[0]);
  final paise = parts.length > 1 && parts[1].isNotEmpty
      ? int.parse(parts[1].padRight(2, '0'))
      : 0;
  return rupees * 100 + paise;
}

/// Paise as text for an input field: "1250" or "1250.50".
String rupeesForInput(int paise) => paise % 100 == 0
    ? '${paise ~/ 100}'
    : '${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';
