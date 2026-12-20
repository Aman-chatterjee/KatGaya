import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';

import '../data/models.dart';
import '../data/repository.dart';

/// One cell of the export: text, a number, or a date and time.
sealed class Cell {
  const Cell();
}

class TextCell extends Cell {
  const TextCell(this.text);
  final String text;
}

class NumberCell extends Cell {
  const NumberCell(this.value);
  final double value;
}

class DateCell extends Cell {
  const DateCell(this.at);
  final DateTime at;
}

const exportHeader = [
  'Date', 'Type', 'Amount', 'Signed amount', 'Category', 'Account', 'To account', 'Paid by', 'Description',
  'Note', 'Tags',
];

/// Every transaction between [from] and [to] (oldest first), as rows under
/// [exportHeader]. Amounts are in rupees; "Signed amount" is minus for
/// money out, so a column sum gives the net.
List<List<Cell>> exportRows(Repository repo, DateTime from, DateTime to) {
  final accounts = {for (final a in repo.accounts(includeArchived: true)) a.id: a};
  final cats = repo.categoryMap();
  final txns = repo.transactions(from: from, to: to).reversed;
  return [
    for (final t in txns)
      [
        DateCell(t.occurredAt),
        TextCell(switch (t.type) {
          TxType.expense => 'Expense',
          TxType.income => 'Income',
          TxType.transfer => 'Transfer',
        }),
        NumberCell(t.amount / 100),
        NumberCell(switch (t.type) {
          TxType.expense => -t.amount / 100,
          TxType.income => t.amount / 100,
          TxType.transfer => 0,
        }),
        TextCell(t.type == TxType.transfer ? '' : cats[t.categoryId]?.name ?? ''),
        TextCell(accounts[t.accountId]?.name ?? ''),
        TextCell(accounts[t.toAccountId]?.name ?? ''),
        TextCell(t.method.label),
        TextCell(t.title),
        TextCell(t.note),
        TextCell(t.tags.map((g) => '#$g').join(' ')),
      ],
  ];
}

/// Text a spreadsheet would run as a formula (=, +, -, @ first) gets a
/// leading apostrophe, so a merchant name can never become a formula.
String _safe(String s) => s.isNotEmpty && '=+-@\t\r'.contains(s[0]) ? "'$s" : s;

/// Symbols KatGaya itself puts in names, as plain text: some CSV viewers
/// ignore the UTF-8 mark and would show "â€¢" for a •.
const _plain = {'•': 'X', '₹': 'Rs ', '–': '-', '—': '-', '…': '...', '‘': "'", '’': "'", '“': '"', '”': '"', '·': '-', '→': '->'};
String _ascii(String s) => s.split('').map((c) => _plain[c] ?? c).join();

/// CSV with a byte-order mark, so Excel reads Hindi names right.
Uint8List toCsv(List<List<Cell>> rows) {
  String field(String s) =>
      s.contains(RegExp(r'[",\r\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  final fmt = DateFormat('yyyy-MM-dd HH:mm');
  final out = StringBuffer()..write('\uFEFF');
  out.write(exportHeader.map(field).join(','));
  out.write('\r\n');
  for (final r in rows) {
    out.write(r
        .map((c) => switch (c) {
              TextCell(:final text) => field(_safe(_ascii(text))),
              NumberCell(:final value) => value.toStringAsFixed(2),
              DateCell(:final at) => fmt.format(at),
            })
        .join(','));
    out.write('\r\n');
  }
  return Uint8List.fromList(utf8.encode(out.toString()));
}

/// An Excel workbook (.xlsx) with one sheet: real dates and numbers, so
/// sums and filters work straight away.
Uint8List toXlsx(List<List<Cell>> rows, {String sheet = 'Transactions'}) {
  String esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      // Characters XML can't hold at all.
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');
  String col(int i) {
    var n = i + 1, s = '';
    while (n > 0) {
      s = String.fromCharCode(65 + (n - 1) % 26) + s;
      n = (n - 1) ~/ 26;
    }
    return s;
  }

  // Days since 30 Dec 1899, as Excel counts them (local time as shown).
  double serial(DateTime t) =>
      DateTime.utc(t.year, t.month, t.day, t.hour, t.minute, t.second).difference(DateTime.utc(1899, 12, 30)).inSeconds /
      86400;
  String text(String ref, String s, {int style = 0}) =>
      '<c r="$ref" t="inlineStr"${style == 0 ? '' : ' s="$style"'}><is><t xml:space="preserve">${esc(s)}</t></is></c>';

  final data = StringBuffer();
  data.write('<row r="1">');
  for (var i = 0; i < exportHeader.length; i++) {
    data.write(text('${col(i)}1', exportHeader[i], style: 3));
  }
  data.write('</row>');
  for (var r = 0; r < rows.length; r++) {
    final n = r + 2;
    data.write('<row r="$n">');
    for (var i = 0; i < rows[r].length; i++) {
      final ref = '${col(i)}$n';
      data.write(switch (rows[r][i]) {
        TextCell(:final text) => text.isEmpty ? '' : '<c r="$ref" t="inlineStr"><is><t xml:space="preserve">${esc(text)}</t></is></c>',
        NumberCell(:final value) => '<c r="$ref" s="2"><v>${value.toStringAsFixed(2)}</v></c>',
        DateCell(:final at) => '<c r="$ref" s="1"><v>${serial(at).toStringAsFixed(6)}</v></c>',
      });
    }
    data.write('</row>');
  }
  final last = rows.length + 1;
  final sheetXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
      '<cols><col min="1" max="1" width="17" customWidth="1"/><col min="2" max="2" width="10" customWidth="1"/>'
      '<col min="3" max="4" width="14" customWidth="1"/><col min="5" max="8" width="18" customWidth="1"/>'
      '<col min="9" max="9" width="32" customWidth="1"/><col min="10" max="11" width="20" customWidth="1"/></cols>'
      '<sheetData>$data</sheetData>'
      '<autoFilter ref="A1:${col(exportHeader.length - 1)}$last"/>'
      '</worksheet>';
  const styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<numFmts count="2"><numFmt numFmtId="164" formatCode="dd-mmm-yyyy hh:mm"/>'
      '<numFmt numFmtId="165" formatCode="#,##0.00"/></numFmts>'
      '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
      '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
      '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="4"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
      '<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
      '<xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs>'
      '</styleSheet>';
  final workbook = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets><sheet name="${esc(sheet)}" sheetId="1" r:id="rId1"/></sheets>'
      '<definedNames><definedName name="_xlnm._FilterDatabase" localSheetId="0" hidden="1">'
      '${esc(sheet)}!\$A\$1:\$${col(exportHeader.length - 1)}\$$last</definedName></definedNames>'
      '</workbook>';
  final archive = Archive()
    ..addFile(ArchiveFile.string(
        '[Content_Types].xml',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
            '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
            '<Default Extension="xml" ContentType="application/xml"/>'
            '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
            '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
            '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
            '</Types>'))
    ..addFile(ArchiveFile.string(
        '_rels/.rels',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
            '</Relationships>'))
    ..addFile(ArchiveFile.string('xl/workbook.xml', workbook))
    ..addFile(ArchiveFile.string(
        'xl/_rels/workbook.xml.rels',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
            '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
            '</Relationships>'))
    ..addFile(ArchiveFile.string('xl/worksheets/sheet1.xml', sheetXml))
    ..addFile(ArchiveFile.string('xl/styles.xml', styles));
  return ZipEncoder().encodeBytes(archive);
}
