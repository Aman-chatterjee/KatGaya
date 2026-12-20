import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../core/money.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../invest/investment.dart';
import '../invest/portfolio.dart';
import 'matching.dart';

/// Kinds of reminder you can switch off one by one.
enum ReminderKind {
  bills('Bills and recurring payments', 'Rent, EMIs, subscriptions, SIPs and salary, before they\'re due'),
  insurance('Insurance renewals', '15 days, 3 days and on the day a policy renews'),
  investments('Investments', 'A week before something matures, and the PPF/NPS yearly minimum'),
  budgets('Budgets', 'When a budget reaches 80% and 100%');

  const ReminderKind(this.label, this.description);
  final String label;
  final String description;
}

/// One phone notification, at a moment.
class PlannedReminder {
  const PlannedReminder(this.key, this.kind, this.at, this.title, this.body);

  /// Stable across runs, so a reminder isn't shown twice.
  final String key;
  final ReminderKind kind;
  final DateTime at;
  final String title;
  final String body;

  int get id => stableId(key);

  Map<String, Object> toJson() =>
      {'id': id, 'at': at.millisecondsSinceEpoch, 'title': title, 'body': body};
}

/// A 31-bit number from [s] that stays the same between app versions.
int stableId(String s) {
  var h = 0x811c9dc5;
  for (final c in utf8.encode(s)) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h & 0x7fffffff;
}

class ReminderPrefs {
  const ReminderPrefs({this.off = const {}, this.hour = 9});

  final Set<ReminderKind> off;

  /// Time of day reminders come (24-hour clock).
  final int hour;

  bool on(ReminderKind k) => !off.contains(k);

  static ReminderPrefs of(Repository repo) => ReminderPrefs(
        off: {
          for (final s in (repo.meta('reminders_off') ?? '').split(','))
            for (final k in ReminderKind.values)
              if (k.name == s) k,
        },
        hour: int.tryParse(repo.meta('reminder_hour') ?? '') ?? 9,
      );

  static void set(Repository repo, ReminderKind k, bool on) {
    final p = of(repo);
    final off = {...p.off};
    on ? off.remove(k) : off.add(k);
    repo.setMeta('reminders_off', off.map((k) => k.name).join(','));
  }
}

String _days(int n) => n == 0 ? 'today' : n == 1 ? 'tomorrow' : 'in $n days';

/// Every reminder due in the next [horizon], given your settings.
List<PlannedReminder> planReminders(Repository repo,
    {DateTime? now, Duration horizon = const Duration(days: 60)}) {
  final today = now ?? DateTime.now();
  final prefs = ReminderPrefs.of(repo);
  final end = today.add(horizon);
  final date = DateFormat('d MMM');
  final out = <PlannedReminder>[];
  DateTime at(DateTime day) => DateTime(day.year, day.month, day.day, prefs.hour);
  void add(String key, ReminderKind kind, DateTime day, String title, String body) {
    final when = at(day);
    if (when.isAfter(today) && when.isBefore(end) && prefs.on(kind)) {
      out.add(PlannedReminder(key, kind, when, title, body));
    }
  }

  for (final r in repo.recurring()) {
    final due = r.nextDue;
    final ahead = r.remindDays.clamp(0, 30);
    final day = due.subtract(Duration(days: ahead));
    final body = r.type == TxType.income
        ? '${formatMoney(r.amount)} expected on ${date.format(due)}'
        : '${formatMoney(r.amount)} due on ${date.format(due)}';
    add('rec:${r.id}:${due.millisecondsSinceEpoch}', ReminderKind.bills, day,
        r.type == TxType.income ? '${r.title} expected ${_days(ahead)}' : '${r.title} due ${_days(ahead)}', body);
  }

  for (final p in repo.policies()) {
    final r = p.renewal;
    if (r == null) continue;
    for (final before in const [15, 3, 0]) {
      add('pol:${p.id}:${r.millisecondsSinceEpoch}:$before', ReminderKind.insurance,
          r.subtract(Duration(days: before)),
          '${p.title} renews ${_days(before)}',
          [
            if (p.premium > 0) 'Premium ${formatMoney(p.premium)}',
            'due ${date.format(r)}',
            if (p.number.isNotEmpty) 'policy ${p.number}',
          ].join(' · '));
    }
  }

  for (final h in Portfolio.of(repo, now: today).holdings) {
    final d = h.effective;
    if (d == null) continue;
    final m = d.maturity;
    if (m != null && d.type.matures) {
      for (final before in const [7, 0]) {
        add('inv:${h.account.id}:${m.millisecondsSinceEpoch}:$before', ReminderKind.investments,
            m.subtract(Duration(days: before)),
            '${h.account.name} matures ${_days(before)}',
            'Expected about ${formatMoney(h.valuation.maturityValue ?? h.valuation.value)}. '
                'Renew it or move the money.');
      }
    }
    final minimum = switch (d.type) {
      InvestType.ppf => 50000,
      InvestType.nps => 100000,
      _ => 0,
    };
    if (minimum > 0 && h.valuation.value > 0) {
      final fy = financialYear(today);
      final paid = h.flows
          .where((f) => f.amount > 0 && financialYear(f.at) == fy)
          .fold<int>(0, (s, f) => s + f.amount);
      if (paid < minimum) {
        for (final day in [DateTime(fy + 1, 3, 1), DateTime(fy + 1, 3, 25)]) {
          add('min:${h.account.id}:$fy:${day.day}', ReminderKind.investments, day,
              '${h.account.name}: yearly minimum',
              'Put at least ${formatMoney(minimum)} in by 31 March to keep it active.');
        }
      }
    }
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}

/// Budgets that crossed 80% or 100% this month and haven't been told yet.
/// Marks them told.
List<PlannedReminder> takeBudgetAlerts(Repository repo, {DateTime? now}) {
  final today = now ?? DateTime.now();
  if (!ReminderPrefs.of(repo).on(ReminderKind.budgets)) return const [];
  final month = DateTime(today.year, today.month);
  final tag = DateFormat('yyyyMM').format(month);
  final sentKey = 'budget_sent_$tag';
  final sent = (repo.meta(sentKey) ?? '').split(',').where((s) => s.isNotEmpty).toSet();
  final spent = repo.spentByCategory(month, DateTime(today.year, today.month + 1));
  // Same figure as Home's month card (refunds taken off).
  final total = repo.totals(month, DateTime(today.year, today.month + 1)).spent;
  final names = repo.categoryMap();
  final out = <PlannedReminder>[];
  for (final b in repo.budgets()) {
    if (b.amount <= 0) continue;
    final used = b.overall ? total : (spent[b.categoryId] ?? 0);
    final name = b.overall ? 'Monthly budget' : '${names[b.categoryId]?.name ?? 'Category'} budget';
    for (final level in const [100, 80]) {
      if (used * 100 < b.amount * level) continue;
      final key = '${b.categoryId}:$level';
      if (sent.contains(key)) break;
      sent.add(key);
      if (level == 100) sent.add('${b.categoryId}:80');
      out.add(PlannedReminder('bud:$tag:$key', ReminderKind.budgets, today,
          level == 100 ? '$name used up' : '$name 80% used',
          'Spent ${formatMoney(used)} of ${formatMoney(b.amount)} this month.'));
      break;
    }
  }
  if (out.isNotEmpty) repo.setMeta(sentKey, sent.join(','));
  return out;
}

class NotificationStatus {
  const NotificationStatus({this.granted = false, this.asked = false});
  final bool granted;

  /// Android asked once already (a second "no" means only Settings can).
  final bool asked;
}

/// Phone notifications. Everything is worked out on the phone; Android only
/// holds the alarms.
class ReminderService {
  ReminderService._();
  static final instance = ReminderService._();
  static const _channel = MethodChannel('katgaya/reminders');

  Future<NotificationStatus> status() async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('status');
      return NotificationStatus(granted: m?['granted'] == true, asked: m?['asked'] == true);
    } on MissingPluginException {
      return const NotificationStatus();
    }
  }

  /// Android's own "Allow notifications?" question. True if allowed.
  Future<bool> request() async {
    try {
      return await _channel.invokeMethod<bool>('request') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> openSettings() => _channel.invokeMethod('openSettings');

  /// Opens an installed app (an insurer's). False if it isn't installed.
  Future<bool> launchApp(String package) async {
    try {
      return await _channel.invokeMethod<bool>('launchApp', package) ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Marks payments, works out what's coming and hands it to Android, and
  /// sends budget alerts now. Call after each unlock and sync.
  Future<void> refresh(Repository repo) async {
    try {
      final moved = matchPayments(repo);
      if (moved > 0) debugPrint('KG: $moved recurring or premiums marked paid');
      final plan = planReminders(repo);
      await _channel.invokeMethod('schedule', jsonEncode([for (final r in plan) r.toJson()]));
      for (final a in takeBudgetAlerts(repo)) {
        await _channel.invokeMethod('showNow', jsonEncode(a.toJson()));
      }
    } on MissingPluginException {
      // Tests and desktop: no notifications.
    } on PlatformException catch (e) {
      debugPrint('KG: reminders: ${e.message}');
    }
  }
}
