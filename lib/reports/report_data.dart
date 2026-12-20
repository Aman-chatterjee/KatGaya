import '../data/models.dart';
import '../data/repository.dart';
import '../invest/portfolio.dart';

/// One slice of the spending donut.
class CategorySlice {
  const CategorySlice(this.id, this.name, this.color, this.amount);

  /// Category id; '' for spending without one.
  final String id;
  final String name;

  /// The category's own colour (yours too, for categories you added); null
  /// for none, which the chart draws in a theme colour.
  final int? color;
  final int amount;
}

/// Spending by category in [from]..[to], biggest first. Every category
/// counts, your own and hidden ones too. Refunds are taken off the total
/// (they have no category of their own to come off), shown as [refunds].
({List<CategorySlice> slices, int refunds, int total}) spendingSlices(Repository repo, DateTime from, DateTime to) {
  final cats = repo.categoryMap();
  final by = repo.spendingByCategory(from, to);
  final refunds = -(by.remove('refund') ?? 0);
  final slices = [
    for (final e in by.entries)
      if (e.value != 0)
        CategorySlice(e.key, cats[e.key]?.name ?? (e.key.isEmpty ? 'No category' : e.key), cats[e.key]?.color,
            e.value),
  ]..sort((a, b) => b.amount.compareTo(a.amount));
  final total = slices.fold<int>(0, (s, c) => s + c.amount) - refunds;
  return (slices: slices, refunds: refunds, total: total);
}

/// Spent and income for each of the [count] months up to [month], oldest
/// first: the same figures as Home's month card.
List<(DateTime, MonthTotals)> monthByMonth(Repository repo, DateTime month, {int count = 12}) => [
      for (var k = count - 1; k >= 0; k--)
        (
          DateTime(month.year, month.month - k),
          repo.totals(DateTime(month.year, month.month - k), DateTime(month.year, month.month - k + 1)),
        ),
    ];

/// Spending on each day of [month] (up to [now] in the current month),
/// and the average a day over the days so far.
({List<(DateTime, int)> days, int average, int counted}) dailySpending(Repository repo, DateTime month, DateTime now) {
  final start = DateTime(month.year, month.month);
  final next = DateTime(month.year, month.month + 1);
  final by = repo.spendingByDay(start, next);
  final lastDay = DateTime(month.year, month.month + 1, 0).day;
  final current = now.year == month.year && now.month == month.month;
  final upTo = current ? now.day : lastDay;
  final days = [for (var d = 1; d <= lastDay; d++) (DateTime(month.year, month.month, d), by[DateTime(month.year, month.month, d)] ?? 0)];
  final spent = days.take(upTo).fold<int>(0, (s, d) => s + d.$2);
  return (days: days, average: upTo == 0 ? 0 : (spent / upTo).round(), counted: upTo);
}

/// What you had at a month's end.
class NetWorthPoint {
  const NetWorthPoint(this.at, this.banks, this.cards, this.investments);
  final DateTime at;
  final int banks;

  /// Card balances: below zero when you owe.
  final int cards;
  final int investments;
  int get total => banks + cards + investments;
}

/// Net worth at the end of each of the [count] months up to now (the last
/// one is today): banks + investments − card dues. Worked back from today's
/// balances through the transactions since, so it's as good as those are.
/// Accounts KatGaya doesn't know the balance of yet are left out.
List<NetWorthPoint> netWorth(Repository repo, DateTime now, {int count = 12}) {
  final money = repo.money();
  final unconfirmed = {for (final a in repo.accountsToCheck()) a.id};
  final accounts = [
    for (final a in repo.accounts(deposits: false))
      if (money[a.id]?.known != false && !unconfirmed.contains(a.id)) a,
  ];
  final out = <NetWorthPoint>[];
  for (var k = count - 1; k >= 0; k--) {
    final at = k == 0 ? now : DateTime(now.year, now.month - k + 1).subtract(const Duration(milliseconds: 1));
    var banks = 0, cards = 0;
    for (final a in accounts) {
      final b = (money[a.id]?.balance ?? 0) - (k == 0 ? 0 : repo.netAfter(a.id, at));
      if (a.isCard) {
        cards += b;
      } else {
        banks += b;
      }
    }
    out.add(NetWorthPoint(at, banks, cards, Portfolio.of(repo, now: at).value));
  }
  return out;
}
