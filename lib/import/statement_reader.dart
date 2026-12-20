import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'xls_reader.dart';

/// One line of a bank statement file.
class StatementRow {
  const StatementRow({
    required this.date,
    required this.description,
    required this.amount,
    required this.debit,
    this.ref = '',
    this.balance,
  });

  final DateTime date;
  final String description;
  final String ref;

  /// Paise, always positive.
  final int amount;
  final bool debit;

  /// Paise, after this line, when the statement shows it.
  final int? balance;

  @override
  String toString() =>
      'Row(${date.toIso8601String().substring(0, 10)} ${debit ? '-' : '+'}$amount bal=$balance $description)';
}

class StatementFile {
  const StatementFile({required this.rows, this.accountDigits = ''});

  /// Oldest first.
  final List<StatementRow> rows;

  /// The account number the file names (digits only, maybe masked away).
  final String accountDigits;

  DateTime? get from => rows.isEmpty ? null : rows.first.date;
  DateTime? get to => rows.isEmpty ? null : rows.last.date;
  int? get closingBalance => rows.isEmpty ? null : rows.last.balance;
}

class StatementReadError implements Exception {
  const StatementReadError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads a bank statement: CSV / tab-separated text (SBI's "Excel" download
/// is one), .xlsx, an HTML table saved as .xls, or the text of a PDF.
StatementFile readStatementBytes(String name, Uint8List bytes) {
  if (bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    return readStatementTable(_xlsxRows(bytes), allText: '');
  }
  if (bytes.length > 4 && bytes[0] == 0xD0 && bytes[1] == 0xCF) {
    try {
      return readStatementTable(readXlsRows(bytes), allText: '');
    } on XlsError catch (e) {
      throw StatementReadError('Couldn\'t open this Excel file: ${e.message} Try the PDF instead.');
    }
  }
  final text = utf8.decode(bytes, allowMalformed: true);
  if (RegExp(r'<t[dr]\b', caseSensitive: false).hasMatch(text)) {
    return readStatementTable(_htmlRows(text), allText: text);
  }
  final firstLines = text.split('\n').take(40).join('\n');
  final delim = '\t'.allMatches(firstLines).length > ','.allMatches(firstLines).length ? '\t' : ',';
  return readStatementTable(_delimitedRows(text, delim), allText: text);
}

// ---------------------------------------------------------------- tables

final _dateCell = RegExp(
    r'^\s*(\d{1,2})[-/. ]([a-z]{3,9}|\d{1,2})[-/. ,]*(\d{2,4})\b', caseSensitive: false);
const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

DateTime? parseStatementDate(String s) {
  final m = _dateCell.firstMatch(s.trim());
  if (m == null) return null;
  final d = int.parse(m.group(1)!);
  final mo = m.group(2)!;
  final month = int.tryParse(mo) ?? _months[mo.substring(0, 3).toLowerCase()];
  var y = int.parse(m.group(3)!);
  if (y < 100) y += 2000;
  if (month == null || month < 1 || month > 12 || d < 1 || d > 31 || y < 2000 || y > 2100) {
    return null;
  }
  return DateTime(y, month, d);
}

/// Excel keeps dates as day numbers ("46358" = 2026-12-03).
DateTime? _excelDay(String s) {
  final v = double.tryParse(s.trim());
  if (v == null || v < 36526 || v > 73051) return null; // 2000..2099
  final d = DateTime(1899, 12, 30).add(Duration(days: v.floor()));
  return DateTime(d.year, d.month, d.day);
}

/// "1,23,456.78", "1234", "1,234.00 Dr" -> paise; null if not an amount.
int? parseStatementAmount(String s) {
  final t = s.replaceAll(RegExp(r'(?:rs\.?|inr|₹|\s|cr|dr)', caseSensitive: false), '').replaceAll(',', '');
  if (t.isEmpty || t == '-') return null;
  final m = RegExp(r'^-?\d+(?:\.\d{1,2})?$').firstMatch(t);
  if (m == null) return null;
  return (double.parse(t).abs() * 100).round();
}

StatementFile readStatementTable(List<List<String>> table, {required String allText}) {
  int? headerAt;
  var cols = <String, int>{};
  for (var i = 0; i < table.length && headerAt == null; i++) {
    final c = _columns(table[i]);
    if (c != null) {
      headerAt = i;
      cols = c;
    }
  }
  final textForAccount = StringBuffer(allText);
  if (headerAt == null) {
    // No header: maybe text after all (a PDF pasted into a file).
    return readStatementText(table.map((r) => r.join(' ')).join('\n'));
  }
  for (var i = 0; i < headerAt; i++) {
    textForAccount.writeln(table[i].join(' '));
  }
  final rows = <_Raw>[];
  String cell(List<String> r, String k) => (cols[k] != null && cols[k]! >= 0 && cols[k]! < r.length) ? r[cols[k]!].trim() : '';
  for (final r in table.skip(headerAt + 1)) {
    final date = parseStatementDate(cell(r, 'date')) ?? _excelDay(cell(r, 'date'));
    if (date == null) {
      // A wrapped description line belongs to the row above.
      final extra = cell(r, 'desc');
      if (rows.isNotEmpty && extra.isNotEmpty && r.where((c) => c.trim().isNotEmpty).length == 1) {
        rows.last.desc += ' $extra';
      }
      continue;
    }
    int? debit, credit;
    if (cols.containsKey('amount')) {
      final a = parseStatementAmount(cell(r, 'amount'));
      final kind = '${cell(r, 'drcr')} ${cell(r, 'amount')}'.toLowerCase();
      if (a != null && a > 0) {
        if (RegExp(r'\bcr\b|credit').hasMatch(kind)) {
          credit = a;
        } else if (RegExp(r'\bdr\b|debit').hasMatch(kind) || cell(r, 'amount').trim().startsWith('-')) {
          debit = a;
        } else {
          debit = a; // decided by the balance below, when there is one
        }
      }
    } else {
      debit = parseStatementAmount(cell(r, 'debit'));
      credit = parseStatementAmount(cell(r, 'credit'));
    }
    final amount = (debit ?? 0) > 0 ? debit! : (credit ?? 0);
    if (amount <= 0) continue;
    rows.add(_Raw(date, cell(r, 'desc'), cell(r, 'ref'), amount, (debit ?? 0) > 0,
        parseStatementAmount(cell(r, 'balance')), sure: !cols.containsKey('amount') || cols.containsKey('drcr')));
  }
  return StatementFile(rows: _settle(rows), accountDigits: _accountDigits(textForAccount.toString()));
}

Map<String, int>? _columns(List<String> header) {
  final h = [for (final c in header) c.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim()];
  int? find(bool Function(String) f) {
    for (var i = 0; i < h.length; i++) {
      if (f(h[i])) return i;
    }
    return null;
  }

  final date = find((c) => c.contains('txn date') || c.contains('transaction date') || c == 'date' ||
          c.startsWith('tran date') || c == 'post date') ??
      find((c) => c.contains('date') && !c.contains('value'));
  final debit = find((c) => c.contains('debit') || c.contains('withdrawal') || c == 'dr' || c.contains('dr amount'));
  final credit = find((c) => c.contains('credit') || c.contains('deposit') || c == 'cr' || c.contains('cr amount'));
  final amount = find((c) => c == 'amount' || c.startsWith('amount') || c.contains('txn amount'));
  final balance = find((c) => c.contains('balance'));
  if (date == null || (debit == null || credit == null) && amount == null) return null;
  return {
    'date': date,
    if (debit != null && credit != null) 'debit': debit,
    if (debit != null && credit != null) 'credit': credit,
    if (!(debit != null && credit != null) && amount != null) 'amount': amount,
    'drcr': ?find((c) => c == 'dr/cr' || c == 'cr/dr' || c == 'type' || c.contains('dr / cr')),
    'balance': ?balance,
    'desc': find((c) => c.contains('description') || c.contains('narration') || c.contains('particular') ||
            c.contains('details') || c.contains('remark')) ??
        -1,
    'ref': find((c) => c.contains('ref') || c.contains('cheque') || c.contains('chq')) ?? -1,
  };
}

// ------------------------------------------------------------------ text

final _moneyRe = RegExp(r'(?<![\d.])\d{1,3}(?:,\d{2,3})*\.\d{2}(?!\d)|(?<![\d.,])\d+\.\d{2}(?!\d)');

/// The text of a PDF statement: each line that starts with a date begins a
/// transaction; the amounts at its end are the amount and the balance.
StatementFile readStatementText(String text) {
  final rows = <_Raw>[];
  final lines = text.split(RegExp(r'\r?\n'));
  _Raw? current;
  final head = StringBuffer();
  var started = false;
  for (final raw in lines) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final date = parseStatementDate(line);
    final money = _moneyRe.allMatches(line).toList();
    if (date != null && money.isNotEmpty) {
      started = true;
      // Text between the date(s) and the amounts is the description.
      var desc = line.substring(_dateCell.firstMatch(line)!.end, money.first.start);
      desc = desc.replaceFirst(_dateCell, '').trim(); // a value date
      final values = [for (final m in money) parseStatementAmount(m.group(0)!)!];
      final balance = values.length >= 2 ? values.last : null;
      final amount = values.length >= 2 ? values[values.length - 2] : values.first;
      final lower = line.toLowerCase();
      final cue = RegExp(r'\b(?:by|cr|credit|deposit)\b|/cr/').hasMatch(lower) &&
              !RegExp(r'\b(?:to|dr|debit|withdrawal)\b|/dr/').hasMatch(lower)
          ? false
          : true;
      if (amount > 0) {
        current = _Raw(date, desc, '', amount, cue, balance, sure: false);
        rows.add(current);
      }
    } else if (!started) {
      head.writeln(line);
    } else if (current != null && !RegExp(r'^(page|statement|\*\*|this is|computer generated)', caseSensitive: false).hasMatch(line)) {
      current.desc += ' $line';
    }
  }
  return StatementFile(rows: _settle(rows), accountDigits: _accountDigits('$head\n$text'));
}

// ---------------------------------------------------------------- shared

class _Raw {
  _Raw(this.date, this.desc, this.ref, this.amount, this.debit, this.balance, {required this.sure});
  final DateTime date;
  String desc;
  final String ref;
  final int amount;
  bool debit;
  final int? balance;
  final bool sure;
}

/// Oldest first, and the direction checked against the running balance
/// where the file didn't say it plainly.
List<StatementRow> _settle(List<_Raw> rows) {
  if (rows.length > 1 && rows.first.date.isAfter(rows.last.date)) {
    rows = rows.reversed.toList();
  }
  for (var i = 0; i < rows.length; i++) {
    final r = rows[i];
    if (r.balance == null) continue;
    int? before;
    if (i > 0 && rows[i - 1].balance != null) before = rows[i - 1].balance;
    if (before != null) {
      final delta = r.balance! - before;
      if (delta == -r.amount) r.debit = true;
      if (delta == r.amount) r.debit = false;
    }
  }
  return [
    for (final r in rows)
      StatementRow(
        date: r.date,
        description: r.desc.replaceAll(RegExp(r'\s+'), ' ').trim(),
        ref: r.ref,
        amount: r.amount,
        debit: r.debit,
        balance: r.balance,
      ),
  ];
}

String _accountDigits(String text) {
  final m = RegExp(r'(?:account|a/c|acct)\.?\s*(?:number|no\.?|#)?\s*[:\-]?\s*([x*\d][x*\d ]{3,24}\d)',
          caseSensitive: false)
      .firstMatch(text);
  return m == null ? '' : m.group(1)!.replaceAll(RegExp(r'\D'), '');
}

List<List<String>> _delimitedRows(String text, String delim) {
  final out = <List<String>>[];
  for (final line in text.split(RegExp(r'\r?\n'))) {
    if (line.trim().isEmpty) continue;
    final cells = <String>[];
    final b = StringBuffer();
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (quoted && i + 1 < line.length && line[i + 1] == '"') {
          b.write('"');
          i++;
        } else {
          quoted = !quoted;
        }
      } else if (ch == delim && !quoted) {
        cells.add(b.toString());
        b.clear();
      } else {
        b.write(ch);
      }
    }
    cells.add(b.toString());
    out.add(cells);
  }
  return out;
}

List<List<String>> _htmlRows(String html) {
  String clean(String s) => s
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return [
    for (final tr in RegExp(r'<tr\b[^>]*>(.*?)</tr>', caseSensitive: false, dotAll: true).allMatches(html))
      [
        for (final td in RegExp(r'<t[dh]\b[^>]*>(.*?)</t[dh]>', caseSensitive: false, dotAll: true)
            .allMatches(tr.group(1)!))
          clean(td.group(1)!),
      ],
  ];
}

/// An Excel (.xlsx) file's rows as text: the first sheet, or every sheet
/// one after another.
List<List<String>> readXlsxRows(Uint8List bytes, {bool allSheets = false}) => _xlsxRows(bytes, allSheets: allSheets);

List<List<String>> _xlsxRows(Uint8List bytes, {bool allSheets = false}) {
  final zip = ZipDecoder().decodeBytes(bytes);
  String? read(String name) {
    final f = zip.findFile(name);
    return f == null ? null : utf8.decode(f.content as List<int>, allowMalformed: true);
  }

  String unescape(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
  final shared = <String>[
    for (final si in RegExp(r'<si>(.*?)</si>', dotAll: true).allMatches(read('xl/sharedStrings.xml') ?? ''))
      unescape(RegExp(r'<t[^>]*>(.*?)</t>', dotAll: true).allMatches(si.group(1)!).map((m) => m.group(1)).join()),
  ];
  // The first sheet, whatever it's called (or all of them, in order).
  final names = zip.files.map((f) => f.name).where((n) => RegExp(r'^xl/worksheets/[^/]+\.xml$').hasMatch(n)).toList()
    ..sort((a, b) => a.length != b.length ? a.length - b.length : a.compareTo(b));
  final sheets = [for (final n in allSheets ? names : names.take(1)) ?read(n)];
  if (sheets.isEmpty) throw const StatementReadError('No sheet found in this Excel file.');
  int col(String ref) {
    var n = 0;
    for (final c in RegExp(r'^[A-Z]+').firstMatch(ref)!.group(0)!.codeUnits) {
      n = n * 26 + (c - 64);
    }
    return n - 1;
  }

  final out = <List<String>>[];
  for (final row in [
    for (final sheet in sheets) ...RegExp(r'<row\b[^>]*>(.*?)</row>', dotAll: true).allMatches(sheet),
  ]) {
    final cells = <String>[];
    for (final c in RegExp(r'<c\b([^>]*?)(?:/>|>(.*?)</c>)', dotAll: true).allMatches(row.group(1)!)) {
      final attrs = c.group(1)!;
      final ref = RegExp(r'r="([A-Z]+)\d+"').firstMatch(attrs)?.group(1);
      final i = ref == null ? cells.length : col(ref);
      while (cells.length < i) {
        cells.add('');
      }
      final body = c.group(2) ?? '';
      final v = RegExp(r'<v>(.*?)</v>', dotAll: true).firstMatch(body)?.group(1) ??
          RegExp(r'<t[^>]*>(.*?)</t>', dotAll: true).firstMatch(body)?.group(1) ??
          '';
      var value = unescape(v);
      if (attrs.contains('t="s"')) value = shared[int.parse(v)];
      cells.add(value);
    }
    out.add(cells);
  }
  return out;
}
