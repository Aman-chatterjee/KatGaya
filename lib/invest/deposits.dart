import 'dart:math' as math;

/// FD and RD arithmetic, by calendar months the way banks and India Post
/// work it out: each deposit grows by (1 + rate/4) for every quarter it
/// stays in, a part-quarter counting as its share of one. For ₹10,000 a
/// month over 5 years at 6.7% this gives India Post's ₹7,13,659.
///
/// Money is in paise. Every figure here is checked so that interest is
/// never below zero and nothing is counted twice.

/// [d] moved by [n] months, the day kept where the month has it (31 Jan
/// + 1 month = 28 or 29 Feb).
DateTime addMonths(DateTime d, int n) {
  final y = d.year + ((d.month - 1 + n) ~/ 12);
  final m = (d.month - 1 + n) % 12 + 1;
  final last = DateTime(y, m + 1, 0).day;
  return DateTime(y, m, math.min(d.day, last), d.hour, d.minute);
}

/// Months from [a] to [b], with a fraction for the days into the next one.
/// Zero if [b] isn't after [a].
double monthsBetween(DateTime a, DateTime b) {
  if (!b.isAfter(a)) return 0;
  var m = (b.year - a.year) * 12 + b.month - a.month;
  if (addMonths(a, m).isAfter(b)) m--;
  final from = addMonths(a, m);
  final to = addMonths(a, m + 1);
  return m + b.difference(from).inMinutes / to.difference(from).inMinutes;
}

/// What ₹1 becomes after [months] at [rate] (0.067 = 6.7%) a year,
/// compounded every quarter.
double quarterlyGrowth(double rate, double months) => math.pow(1 + rate / 4, months / 3).toDouble();

/// One sum of money that went in.
class Deposit {
  const Deposit(this.at, this.amount);
  final DateTime at;
  final int amount;
}

/// [deposits] grown at [rate] until [when] (later ones don't count).
/// Short FDs (under 6 months in all) earn simple interest, as banks pay.
double grownTo(List<Deposit> deposits, double rate, DateTime when, {bool simple = false}) {
  var total = 0.0;
  for (final d in deposits) {
    if (d.at.isAfter(when)) continue;
    final months = monthsBetween(d.at, when);
    total += d.amount * (simple ? 1 + rate * months / 12 : quarterlyGrowth(rate, months));
  }
  return total;
}

/// Whole days from [a] to [b] by the calendar (times of day ignored).
int calendarDays(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

/// What ₹1 in an FD becomes from [from] to [to], the way banks (and apps
/// like Stable Money) show it.
///
/// At maturity ([atMaturity]): compounded for each whole quarter by the
/// calendar, then simple interest for the days left over (a 365-day year).
///
/// Before maturity, interest earned so far: compounded by the day, a
/// quarter being 365/4 days (as FD apps show it).
///
/// [simple]: short FDs (under 6 months) earn simple interest, by the day.
double fdGrowth(double rate, DateTime from, DateTime to, {bool atMaturity = false, bool simple = false}) {
  final days = calendarDays(from, to);
  if (days <= 0) return 1;
  if (simple) return 1 + rate * days / 365;
  if (!atMaturity) return math.pow(1 + rate / 4, days / 91.25).toDouble();
  var quarters = 0;
  while (!addMonths(from, 3 * (quarters + 1)).isAfter(to)) {
    quarters++;
  }
  final left = calendarDays(addMonths(from, 3 * quarters), to);
  return math.pow(1 + rate / 4, quarters) * (1 + rate * left / 365);
}

/// [deposits] in an FD grown at [rate] until [when] (later ones don't
/// count); see [fdGrowth].
double fdGrownTo(List<Deposit> deposits, double rate, DateTime when,
    {bool atMaturity = false, bool simple = false}) {
  var total = 0.0;
  for (final d in deposits) {
    if (d.at.isAfter(when)) continue;
    total += d.amount * fdGrowth(rate, d.at, when, atMaturity: atMaturity, simple: simple);
  }
  return total;
}

/// How an RD stands.
class RdFigures {
  const RdFigures({
    required this.deposited,
    required this.value,
    required this.maturityValue,
    required this.maturityDeposits,
    required this.instalmentsPaid,
    required this.instalments,
    this.mismatch,
  });

  /// Paid in so far.
  final int deposited;

  /// With the interest earned so far.
  final int value;

  /// At maturity, with every remaining instalment paid on time; null once
  /// matured.
  final int? maturityValue;

  /// Everything paid in by maturity.
  final int maturityDeposits;

  /// Instalments due so far, and in all.
  final int instalmentsPaid;
  final int instalments;

  /// When what you said you've deposited doesn't fit the monthly amount:
  /// what it would be on that plan.
  final int? mismatch;
}

/// An RD of [instalment] a month from [start] until [maturity], at [rate]
/// (0.067), worked out for [now].
///
/// What you've deposited is [deposited] (a passbook balance, deposits
/// only), or, if you gave the balance with interest instead,
/// [balanceWithInterest] on [balanceAt]. Without either, the plan is
/// assumed kept.
///
/// Deposits so far are spread evenly over the months due so far. If they
/// match the plan, that's the plan exactly; if not, the interest is still
/// worked out on what was actually paid, and [RdFigures.mismatch] says
/// what the plan would have.
RdFigures rdFigures({
  required DateTime start,
  required DateTime maturity,
  required int instalment,
  required double rate,
  required DateTime now,
  int? deposited,
  DateTime? depositedAt,
  List<Deposit>? paidOn,
  int? balanceWithInterest,
  DateTime? balanceAt,
}) {
  final first = DateTime(start.year, start.month, start.day);
  final total = math.max(1, monthsBetween(first, maturity).round());
  final dates = [for (var k = 0; k < total; k++) addMonths(first, k)];
  final end = now.isAfter(maturity) ? maturity : now;
  final due = dates.where((d) => !d.isAfter(end)).length;
  final planned = due * instalment;

  if (balanceWithInterest != null && balanceAt != null) {
    // A balance with interest: it grows from that day, and instalments due
    // after it are added. What went in before it is the plan's figure, but
    // never more than the balance itself (interest isn't below zero).
    final at = balanceAt.isAfter(end) ? end : balanceAt;
    final inPlan = dates.where((d) => !d.isAfter(at)).length * instalment;
    final before = math.min(inPlan, balanceWithInterest);
    final dueAfter = [for (final d in dates.take(due)) if (d.isAfter(at)) Deposit(d, instalment)];
    final after = [for (final d in dates.skip(due)) if (d.isAfter(at)) Deposit(d, instalment)];
    final base = Deposit(at, balanceWithInterest);
    final deposited = before + dueAfter.length * instalment;
    final value = grownTo([base, ...dueAfter], rate, end).round();
    final atMaturity =
        now.isBefore(maturity) ? grownTo([base, ...dueAfter, ...after], rate, maturity).round() : null;
    return RdFigures(
      deposited: deposited,
      value: math.max(value, deposited),
      maturityValue: atMaturity == null ? null : math.max(atMaturity, value),
      maturityDeposits: deposited + after.length * instalment,
      instalmentsPaid: due,
      instalments: total,
      mismatch: balanceWithInterest < inPlan ? inPlan : null,
    );
  }

  // Payments with their own dates (from your messages). Money in after
  // maturity sits there (it earns nothing more).
  // A jump of exactly 2, 3… instalments means SMS for the months between
  // never came: each instalment goes back on its own month (not before
  // the start), so it earns from when it was really paid.
  final known = <Deposit>[];
  for (final d0 in paidOn ?? const <Deposit>[]) {
    final d = d0.at.isAfter(maturity) ? Deposit(maturity, d0.amount) : d0;
    final k = (d.amount / instalment).round();
    if (k >= 2 && (d.amount - k * instalment).abs() < 100) {
      for (var j = k - 1; j >= 0; j--) {
        final at = addMonths(d.at, -j);
        known.add(Deposit(at.isBefore(first) ? first : at, instalment + (j == 0 ? d.amount - k * instalment : 0)));
      }
    } else {
      known.add(d);
    }
  }
  final knownSum = known.fold<int>(0, (t, d) => t + d.amount);

  // A deposits-only balance, as of [depositedAt] (fixed, so the figures
  // don't shift as months pass). Nothing at all known: the plan, kept.
  final ref = depositedAt == null || depositedAt.isAfter(end) ? end : depositedAt;
  final refDue = dates.where((d) => !d.isAfter(ref)).length;
  final basePaid = deposited ?? (known.isEmpty ? planned : 0);
  // A whole number of instalments, within a month of the plan (this
  // month's can be paid until its end): that many, on their dates.
  // Anything else: spread evenly over the months due by then.
  final byAmount = (basePaid / instalment).round();
  final onPlan = (byAmount - refDue).abs() <= 1 &&
      byAmount <= total &&
      (basePaid - byAmount * instalment).abs() * 2 < instalment;
  final baseCount = basePaid <= 0 ? 0 : (onPlan ? byAmount : math.min(refDue, total));
  final past = <Deposit>[];
  if (baseCount > 0) {
    // The last one takes the paise left over, so they add up exactly.
    final each = basePaid ~/ baseCount;
    for (var k = 0; k < baseCount; k++) {
      past.add(Deposit(dates[k], k == baseCount - 1 ? basePaid - each * (baseCount - 1) : each));
    }
  } else if (basePaid > 0) {
    // Money in before any instalment was due (a start date later than it
    // really was): counted from then, never lost.
    past.add(Deposit(ref, basePaid));
  }
  past.addAll(known);
  final paid = basePaid + knownSum;
  // Instalments those payments cover; the rest are still to come.
  final count = math.min(total, baseCount + (knownSum / instalment).round());
  final future = [for (final d in dates.skip(count)) Deposit(d, instalment)];
  final fits = (basePaid <= 0 || onPlan) && (count - due).abs() <= 1;
  final value = grownTo(past, rate, end).round();
  final atMaturity = now.isBefore(maturity) ? grownTo([...past, ...future], rate, maturity).round() : null;
  return RdFigures(
    deposited: paid,
    value: math.max(value, paid),
    maturityValue: atMaturity,
    maturityDeposits: paid + future.length * instalment,
    instalmentsPaid: count,
    instalments: total,
    mismatch: fits ? null : planned,
  );
}
