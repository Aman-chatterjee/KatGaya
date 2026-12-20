// ignore_for_file: avoid_print
// Debug tool: prints how the parser reads messages from given senders.
//   dart run tool/peek_sms.dart <inbox.json> SENDER1,SENDER2 [max]
import 'dart:convert';
import 'dart:io';

import 'package:expense_tracker/capture/parser.dart';

void main(List<String> args) {
  final msgs = (jsonDecode(File(args[0]).readAsStringSync()) as List).cast<Map>();
  final want = args[1].split(',').toSet();
  final max = args.length > 2 ? int.parse(args[2]) : 5;
  final seen = <String, int>{};
  for (final m in msgs) {
    final s = m['sender'] as String;
    final p = s.toUpperCase().split('-');
    final k = p.length >= 2 ? p[1] : p.first;
    if (!want.contains(k)) continue;
    if ((seen[k] = (seen[k] ?? 0) + 1) > max) continue;
    final t = (m['text'] as String).replaceAll(RegExp(r'\s+'), ' ');
    final r = parseMessage(t, sender: s);
    final b = parseBalanceReport(t, sender: s);
    final d = DateTime.fromMillisecondsSinceEpoch(m['time'] as int).toString().substring(0, 10);
    print('[$k $d] ${r == null ? '-' : '${r.direction.name} ${r.amount} no=${r.last4} bank=${r.bank} m=${r.merchant} bal=${r.balance} av=${r.available}'}'
        '${b == null ? '' : ' BALREPORT ${b.balance} no=${b.last4}'}');
    print('    ${t.length > 200 ? t.substring(0, 200) : t}');
  }
}
