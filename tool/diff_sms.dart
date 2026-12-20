// ignore_for_file: avoid_print
// Debug tool: messages from SENDER that the parser reads (or not), with the
// reading. dart run tool/diff_sms.dart <inbox.json> SENDER parsed|missed [max]
import 'dart:convert';
import 'dart:io';

import 'package:expense_tracker/capture/parser.dart';

void main(List<String> a) {
  final msgs = (jsonDecode(File(a[0]).readAsStringSync()) as List).cast<Map>();
  var n = 0;
  for (final m in msgs) {
    final s = m['sender'] as String;
    if (!s.toUpperCase().contains(a[1])) continue;
    final t = (m['text'] as String).replaceAll(RegExp(r'\s+'), ' ');
    final p = parseMessage(t, sender: s);
    final money = RegExp(r'debited|credited|spent|sent|withdrawn|paid', caseSensitive: false).hasMatch(t);
    if ((a[2] == 'parsed') != (p != null)) continue;
    if (a[2] == 'missed' && !money) continue;
    if (++n > (a.length > 3 ? int.parse(a[3]) : 8)) break;
    print('${p == null ? '-' : '${p.direction.name} ${p.amount} no=${p.last4} m=${p.merchant}'}\n   ${t.length > 200 ? t.substring(0, 200) : t}');
  }
}
