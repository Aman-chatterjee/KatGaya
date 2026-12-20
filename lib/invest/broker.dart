import 'dart:convert';

/// Shares or funds held with a broker, as its report lists them on a date.
/// Money is in paise.
class BrokerHoldings {
  const BrokerHoldings({required this.broker, required this.asOf, required this.items, this.funds = false});

  /// "Groww".
  final String broker;

  /// Mutual funds (units of schemes), not shares.
  final bool funds;
  final DateTime asOf;
  final List<HeldStock> items;

  /// What you paid for what you still hold.
  int get bought => items.fold(0, (s, i) => s + i.bought);

  /// Worth at the report's closing prices.
  int get value => items.fold(0, (s, i) => s + i.value);

  String toJson() => jsonEncode({
        'b': broker,
        if (funds) 'f': true,
        'at': asOf.millisecondsSinceEpoch,
        'i': [for (final i in items) [i.name, i.isin, i.quantity, i.bought, i.value]],
      });

  factory BrokerHoldings.fromJson(String s) {
    final j = jsonDecode(s) as Map<String, dynamic>;
    return BrokerHoldings(
      broker: j['b'] as String,
      funds: j['f'] == true,
      asOf: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
      items: [
        for (final i in j['i'] as List)
          HeldStock(i[0] as String, i[1] as String, (i[2] as num).toDouble(), i[3] as int, i[4] as int),
      ],
    );
  }
}

class HeldStock {
  const HeldStock(this.name, this.isin, this.quantity, this.bought, this.value);
  final String name;
  final String isin;
  final double quantity;
  final int bought;
  final int value;
}

class BrokerReadError implements Exception {
  const BrokerReadError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Groww's stocks P&L report (Excel), its "Unrealised (Holdings as on
/// 19-12-2026)" table: stock name, ISIN, quantity, average buy price, buy
/// value, closing price, closing value, P&L. [rows] are every sheet's rows.
BrokerHoldings parseGrowwHoldings(List<List<String>> rows) {
  int? at;
  DateTime? asOf;
  for (final (i, r) in rows.indexed) {
    final m = RegExp(r'Holdings as on (\d{2})-(\d{2})-(\d{4})', caseSensitive: false)
        .firstMatch(r.isEmpty ? '' : r.first);
    if (m != null) {
      at = i;
      asOf = DateTime(int.parse(m.group(3)!), int.parse(m.group(2)!), int.parse(m.group(1)!));
      break;
    }
  }
  if (at == null || asOf == null) {
    throw const BrokerReadError('This isn\'t a Groww stocks P&L report. In Groww, download the stocks '
        'P&L report (Excel) from Reports.');
  }
  // The header row after it says which column is which.
  final header = rows.length > at + 1 ? rows[at + 1].map((c) => c.toLowerCase().trim()).toList() : <String>[];
  int col(String name) => header.indexWhere((c) => c.startsWith(name));
  final name = col('stock name'), isin = col('isin'), qty = col('quantity');
  final buy = col('buy value'), close = col('closing value');
  if ([name, qty, buy, close].contains(-1)) {
    throw const BrokerReadError('The holdings table in this report has columns KatGaya doesn\'t know.');
  }
  int paise(String s) => ((double.tryParse(s.replaceAll(',', '')) ?? 0) * 100).round();
  final items = <HeldStock>[];
  for (final r in rows.skip(at + 2)) {
    String cell(int i) => i >= 0 && i < r.length ? r[i].trim() : '';
    final n = cell(name);
    if (n.isEmpty || n.toLowerCase() == 'total') break;
    items.add(HeldStock(n, cell(isin), double.tryParse(cell(qty)) ?? 0, paise(cell(buy)), paise(cell(close))));
  }
  return BrokerHoldings(broker: 'Groww', asOf: asOf, items: items);
}

/// Groww's mutual fund holdings statement (Excel): a table headed "Scheme
/// Name" with the units, the invested value and the current value
/// (Groww's columns: Scheme Name, AMC, Category, Sub-category, Folio No.,
/// Source, Units, Invested Value, Current Value, Returns, XIRR). The date
/// is the "as on" date above it, else [today].
BrokerHoldings parseGrowwFunds(List<List<String>> rows, DateTime today) {
  final at = rows.indexWhere((r) => r.any((c) => RegExp(r'^\s*scheme( name)?\s*$', caseSensitive: false).hasMatch(c)));
  if (at < 0) {
    throw const BrokerReadError('This isn\'t a Groww mutual fund holdings statement. In Groww, download it '
        'from Reports (Mutual funds, holdings statement, Excel).');
  }
  final header = rows[at].map((c) => c.toLowerCase().trim()).toList();
  int col(List<String> names) => header.indexWhere((c) => names.any(c.startsWith));
  final name = col(['scheme']);
  final units = col(['units', 'balance units']);
  final bought = col(['invested value', 'invested amount', 'investment', 'cost value', 'purchase value', 'invested']);
  final value = col(['current value', 'market value', 'value']);
  if (bought < 0 || value < 0) {
    throw const BrokerReadError('The holdings table in this statement has columns KatGaya doesn\'t know.');
  }
  DateTime? asOf;
  for (final r in rows.take(at)) {
    final m = RegExp(r'as (?:on|of)\s*:?\s*(\d{1,2})[-/ ](\d{1,2}|[A-Za-z]{3})[-/ ](\d{4})', caseSensitive: false)
        .firstMatch(r.join(' '));
    if (m != null) {
      const months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
      final mo = int.tryParse(m.group(2)!) ?? months.indexOf(m.group(2)!.toLowerCase()) + 1;
      if (mo > 0) asOf = DateTime(int.parse(m.group(3)!), mo, int.parse(m.group(1)!));
      break;
    }
  }
  int paise(String s) => ((double.tryParse(s.replaceAll(RegExp(r'[,₹\s]'), '')) ?? 0) * 100).round();
  final items = <HeldStock>[];
  for (final r in rows.skip(at + 1)) {
    String cell(int i) => i >= 0 && i < r.length ? r[i].trim() : '';
    final n = cell(name);
    if (n.isEmpty || n.toLowerCase().startsWith('total')) break;
    items.add(HeldStock(n, '', double.tryParse(cell(units).replaceAll(',', '')) ?? 0, paise(cell(bought)),
        paise(cell(value))));
  }
  return BrokerHoldings(broker: 'Groww', asOf: asOf ?? today, items: items, funds: true);
}
