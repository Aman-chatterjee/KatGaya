// ignore_for_file: avoid_print
// Debug tool: runs the app's SMS parser over an exported inbox (JSON list of
// {id, sender, time, text}) and prints what it finds, per sender. The inbox
// file stays outside the project; never commit one.
//   dart run tool/replay_sms.dart <inbox.json>
import 'dart:convert';
import 'dart:io';

import 'package:expense_tracker/capture/parser.dart';

final _moneyWord = RegExp(
    r'debited|credited|spent|sent|withdrawn|paid|received|deposited|transferred',
    caseSensitive: false);
final _amount = RegExp(r'(?:rs\.?|inr|₹)\s*[0-9]', caseSensitive: false);
final _noise = RegExp(r'otp|one time password|verification code', caseSensitive: false);

void main(List<String> args) {
  final msgs = (jsonDecode(File(args.first).readAsStringSync()) as List).cast<Map>();
  final perSender = <String, List<int>>{}; // total, moneyish, parsed, ownNum, bankSender, statement, balanceOnly
  final missed = <String, List<String>>{};
  final numbers = <String, Map<String, int>>{};
  String core(String s) {
    final p = s.toUpperCase().split('-');
    return p.length >= 2 ? p[1] : p.first;
  }

  for (final m in msgs) {
    final sender = m['sender'] as String;
    final text = m['text'] as String;
    if (!isBusinessSender(sender)) continue;
    final k = core(sender);
    final c = perSender.putIfAbsent(k, () => List.filled(7, 0));
    c[0]++;
    final moneyish = _moneyWord.hasMatch(text) && _amount.hasMatch(text) && !_noise.hasMatch(text);
    if (moneyish) c[1]++;
    final st = parseStatement(text, sender: sender, received: DateTime.fromMillisecondsSinceEpoch(m['time'] as int));
    if (st != null) {
      c[5]++;
      continue;
    }
    final p = parseMessage(text, sender: sender);
    if (p == null) {
      if (parseBalanceReport(text, sender: sender) != null) c[6]++;
      if (moneyish) (missed[k] ??= []).add(text.replaceAll(RegExp(r'\s+'), ' '));
      continue;
    }
    c[2]++;
    if (p.last4.isNotEmpty) {
      c[3]++;
      (numbers[p.last4] ??= {})[k] = ((numbers[p.last4] ?? {})[k] ?? 0) + 1;
    }
    if (bankFromSender(sender).isNotEmpty) c[4]++;
  }

  print('SENDER          total money parsed ownNo bankSender stmt balOnly  bank');
  final keys = perSender.keys.toList()
    ..sort((a, b) => perSender[b]![1].compareTo(perSender[a]![1]));
  for (final k in keys) {
    final c = perSender[k]!;
    if (c[1] == 0 && c[2] == 0 && c[5] == 0 && c[6] == 0) continue;
    print('${k.padRight(14)} ${c.map((x) => '$x'.padLeft(5)).join(' ')}  ${bankFromSender('XX-$k')}');
  }
  print('\nOWN NUMBERS (last4: sender counts)');
  for (final e in numbers.entries) {
    print('  ${e.key}: ${e.value}');
  }
  print('\nMISSED (money-like but not read), up to 6 per sender');
  for (final e in missed.entries) {
    print('== ${e.key} (${e.value.length})');
    for (final t in e.value.take(6)) {
      print('   ${t.length > 220 ? t.substring(0, 220) : t}');
    }
  }
}
