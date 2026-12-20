// ignore_for_file: avoid_print
import 'dart:io';
import 'package:expense_tracker/capture/parser.dart';
// Counts the skipped messages the on-device model would be asked to read.
void main(List<String> a) {
  final rows = File(a[0]).readAsStringSync().split(RegExp(r'\nRow: \d+ '));
  var n = 0; final by = <String, int>{};
  for (final r in rows) {
    final m = RegExp(r'address=([^,]*), body=(.*)', dotAll: true).firstMatch(r);
    if (m == null) continue;
    final sender = m.group(1)!, body = m.group(2)!;
    if (bankFromSender(sender).isEmpty) continue;
    if (parseMessage(body, sender: sender) != null) continue;
    if (parseStatement(body, sender: sender, received: DateTime.now()) != null) continue;
    if (parseBalanceReport(body, sender: sender) != null) continue;
    if (!worthModelReading(body)) continue;
    print("  $sender | ${body.replaceAll(RegExp(r"\\d"), "#").replaceAll("\n", " ").substring(0, body.length.clamp(0, 140))}");
    n++; final k = sender.replaceAll(RegExp(r'^[A-Z]{2}-|-[A-Z]$'), ''); by[k] = (by[k] ?? 0) + 1;
  }
  print('queued $n of ${rows.length}');
  print((by.entries.toList()..sort((x, y) => y.value - x.value)).take(12).join('\n'));
}
