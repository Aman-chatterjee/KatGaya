import 'dart:math' as math;

import 'deposits.dart';

/// What kind of investment an account is. Decides how its value grows.
enum InvestType {
  ppf('PPF', 'Public Provident Fund', Growth.yearly, 7.1, 15),
  epf('EPF', 'Employees\' Provident Fund', Growth.yearly, 8.25, null),
  nps('NPS', 'National Pension System', Growth.manual, null, null),
  fd('FD', 'Fixed deposit', Growth.quarterly, 7.0, null),
  rd('RD', 'Recurring deposit', Growth.quarterly, 6.7, 5),
  bond('Bonds', 'Bonds (govt or corporate)', Growth.none, 7.0, null),
  sgb('SGB', 'Sovereign Gold Bonds', Growth.manual, 2.5, 8),
  mutualFund('Mutual funds', 'Mutual funds and SIPs', Growth.manual, null, null),
  stocks('Stocks', 'Shares', Growth.manual, null, null),
  gold('Gold', 'Gold, digital gold', Growth.manual, null, null),
  other('Other', 'Other investment', Growth.manual, null, null);

  const InvestType(this.label, this.longLabel, this.growth, this.defaultRate, this.defaultYears);
  final String label;
  final String longLabel;
  final Growth growth;

  /// Yearly % rate to start the form with (the current small-savings or a
  /// typical bank rate); the user can change it.
  final double? defaultRate;

  /// Usual lock-in, to suggest a maturity date.
  final int? defaultYears;

  /// The app works the value out itself.
  bool get calculated => growth != Growth.manual;

  /// Has a fixed end date.
  bool get matures => this == fd || this == rd || this == ppf || this == bond || this == sgb;

  /// The kinds you add by entering the details. EPF comes from its
  /// passbook and stocks from a broker report (or by hand, from Stocks).
  /// Other is anything else, with the general fields; NPS and SGB stay
  /// only for investments saved as them before.
  static const entered = [fd, rd, ppf, mutualFund, bond, gold, other];

  static InvestType? byNameOrNull(String? s) {
    for (final t in values) {
      if (t.name == s) return t;
    }
    return null;
  }
}

enum Growth {
  /// Interest added every quarter (bank and post-office FD/RD).
  quarterly,

  /// Interest worked out monthly, added once a year on 31 March (PPF, EPF).
  yearly,

  /// Interest paid out, so the value stays at what was put in (bonds).
  none,

  /// Market prices: the value is what you last entered.
  manual,
}

/// The details that make an account an investment.
class Investment {
  const Investment({
    required this.accountId,
    required this.type,
    this.rate,
    this.start,
    this.maturity,
    this.installment,
    this.value,
    this.valueAt,
    this.valueWithInterest,
  });

  final String accountId;
  final InvestType type;

  /// Yearly interest rate in percent (7.1 = 7.1%).
  final double? rate;
  final DateTime? start;
  final DateTime? maturity;

  /// Paise put in each month (RD, SIP) or year (PPF), for projections.
  final int? installment;

  /// What it was worth on [valueAt], as you entered it (paise). For market
  /// investments it's the value; for the rest it corrects the calculation.
  final int? value;
  final DateTime? valueAt;

  /// Whether [value] includes the interest earned so far (an FD app's
  /// current value) or is only what was deposited (an RD passbook, the
  /// post office's SMS). Null: an RD's is deposits only, others' include it.
  final bool? valueWithInterest;

  bool get valueIncludesInterest => valueWithInterest ?? type != InvestType.rd;

  Investment copyWith({
    InvestType? type,
    double? Function()? rate,
    DateTime? Function()? start,
    DateTime? Function()? maturity,
    int? Function()? installment,
    int? Function()? value,
    DateTime? Function()? valueAt,
    bool? Function()? valueWithInterest,
  }) =>
      Investment(
        accountId: accountId,
        type: type ?? this.type,
        rate: rate != null ? rate() : this.rate,
        start: start != null ? start() : this.start,
        maturity: maturity != null ? maturity() : this.maturity,
        installment: installment != null ? installment() : this.installment,
        value: value != null ? value() : this.value,
        valueAt: valueAt != null ? valueAt() : this.valueAt,
        valueWithInterest: valueWithInterest != null ? valueWithInterest() : this.valueWithInterest,
      );
}

/// Money into (+) or out of (−) an investment on a day, in paise.
class Flow {
  const Flow(this.at, this.amount);
  final DateTime at;
  final int amount;
  @override
  String toString() => 'Flow($at, $amount)';
}

/// Where an investment stands.
class Valuation {
  const Valuation({
    required this.putIn,
    required this.value,
    this.valueKnown = true,
    this.accrued = 0,
    this.maturityValue,
    this.maturityPutIn,
    this.interestEstimated = false,
    this.mismatch,
  });

  /// Everything paid in, less withdrawals.
  final int putIn;

  /// What it's worth today.
  final int value;

  /// False for a market investment with no value entered: [value] is then
  /// just what was put in.
  final bool valueKnown;

  /// PPF/EPF: interest earned this year, added on 31 March (inside [value]).
  final int accrued;

  /// Expected at maturity, if the installments continue.
  final int? maturityValue;

  /// Everything put in by maturity, the installments still to come too.
  final int? maturityPutIn;

  /// [value] is KatGaya's estimate of the interest earned so far, not a
  /// figure from the bank.
  final bool interestEstimated;

  /// An RD whose deposits don't fit its monthly amount: what the plan
  /// would have by now. Worth checking the details.
  final int? mismatch;

  int get gain => value - putIn;

  /// Interest earned so far (deposits): [value] less what went in.
  int get interestSoFar => value - putIn;

  /// What it should earn in all, by maturity.
  int? get expectedGain =>
      maturityValue == null || maturityPutIn == null ? null : maturityValue! - maturityPutIn!;
}

/// Works out the value of [inv] today from the money that went in.
Valuation valueOf(Investment inv, List<Flow> flows, DateTime now) {
  // Nothing dated after [now] counts yet.
  final sorted = [for (final f in flows) if (!f.at.isAfter(now)) f]..sort((a, b) => a.at.compareTo(b.at));
  final putIn = sorted.fold<int>(0, (s, f) => s + f.amount);

  // A value you entered is the starting point; only later money is added.
  final base = inv.value != null && inv.valueAt != null && !inv.valueAt!.isAfter(now)
      ? Flow(inv.valueAt!, inv.value!)
      : null;
  final grow = [
    ?base,
    for (final f in sorted)
      if (base == null || f.at.isAfter(base.at)) f,
  ];
  final rate = (inv.rate ?? inv.type.defaultRate ?? 0) / 100;
  final end = inv.maturity != null && inv.maturity!.isBefore(now) ? inv.maturity! : now;

  switch (inv.type.growth) {
    case Growth.manual:
      if (base == null) return Valuation(putIn: putIn, value: putIn, valueKnown: false);
      final v = grow.fold(0, (s, f) => s + f.amount);
      // Nothing known about what went in: no gain or loss is claimed.
      return Valuation(putIn: putIn > 0 ? putIn : v, value: v);
    case Growth.none:
      // Interest is paid out: what's in is what was put in. A value you
      // entered already holds the money paid before it.
      final v = grow.fold(0, (s, f) => s + f.amount);
      return Valuation(putIn: base != null || putIn <= 0 ? v : putIn, value: v);
    case Growth.quarterly:
      final m = inv.maturity;
      final inst = inv.installment ?? 0;
      final withInterest = base != null && inv.valueIncludesInterest;
      final later = base == null
          ? const <Flow>[]
          : [for (final f in sorted) if (f.at.isAfter(base.at)) f];
      final laterSum = later.fold<int>(0, (t, f) => t + f.amount);

      // An RD with its plan: worked out instalment by instalment.
      if (inv.type == InvestType.rd && inst > 0 && inv.start != null && m != null) {
        final r = rdFigures(
          start: inv.start!,
          maturity: m,
          instalment: inst,
          rate: rate,
          now: now,
          deposited: base != null && !withInterest ? base.amount : null,
          depositedAt: base?.at,
          // Payments your messages show, on their dates (after the balance
          // you entered, if any).
          paidOn: withInterest
              ? null
              : [for (final f in base == null ? sorted : later) Deposit(f.at, f.amount)],
          balanceWithInterest: withInterest ? base.amount : null,
          balanceAt: withInterest ? base.at : null,
        );
        return Valuation(
          putIn: r.deposited,
          value: r.value,
          maturityValue: r.maturityValue,
          maturityPutIn: r.maturityValue == null ? null : r.maturityDeposits,
          interestEstimated: !withInterest,
          mismatch: r.mismatch,
        );
      }

      // An FD (or an RD without its plan): each sum grows from when it
      // went in.
      final List<Deposit> deposits;
      final int principal;
      if (withInterest) {
        deposits = [Deposit(base.at, base.amount), for (final f in later) Deposit(f.at, f.amount)];
        final before = putIn - laterSum;
        principal = before > 0
            ? before + laterSum
            // Not known: worked back from the balance, if the start is known.
            : (inv.start != null && inv.start!.isBefore(base.at)
                    ? (base.amount /
                            (inv.type == InvestType.fd
                                ? fdGrowth(rate, inv.start!, base.at)
                                : quarterlyGrowth(rate, monthsBetween(inv.start!, base.at))))
                        .round()
                    : base.amount) +
                laterSum;
      } else if (base != null) {
        // Deposits only: put in on the start date, if known.
        final at = inv.start != null && inv.start!.isBefore(base.at) ? inv.start! : base.at;
        deposits = [Deposit(at, base.amount), for (final f in later) Deposit(f.at, f.amount)];
        principal = base.amount + laterSum;
      } else {
        deposits = [for (final f in sorted) Deposit(f.at, f.amount)];
        principal = putIn;
      }
      // FDs under 6 months earn simple interest.
      final simple = inv.type == InvestType.fd &&
          inv.start != null &&
          m != null &&
          monthsBetween(inv.start!, m) < 6;
      // FDs the way banks work them out (see fdGrowth); an RD without its
      // plan by calendar months, as before.
      final fd = inv.type == InvestType.fd;
      double grown(DateTime when, {bool atMaturity = false}) => fd
          ? fdGrownTo(deposits, rate, when, atMaturity: atMaturity, simple: simple)
          : grownTo(deposits, rate, when, simple: simple);
      final matured = m != null && !end.isBefore(m);
      final value = math.max(grown(end, atMaturity: matured).round(), principal);
      final atMaturity = m != null && m.isAfter(now)
          ? math.max(grown(m, atMaturity: true).round(), value)
          : null;
      return Valuation(
        putIn: principal,
        value: value,
        maturityValue: atMaturity,
        maturityPutIn: atMaturity == null ? null : principal,
        interestEstimated: !withInterest,
      );
    case Growth.yearly:
      // A passbook balance includes the interest added each 31 March. It
      // stood all month (from the 1st), except money paid in that month
      // after the 5th, which earns from the next month.
      final List<Flow> yearly;
      if (base == null) {
        yearly = grow;
      } else {
        final monthStart = DateTime(base.at.year, base.at.month, 1);
        final lateThisMonth = [
          for (final f in sorted)
            if (!f.at.isAfter(base.at) && !f.at.isBefore(monthStart) && f.at.day > 5 && f.amount > 0) f,
        ];
        final lateSum = lateThisMonth.fold<int>(0, (t, f) => t + f.amount);
        yearly = [
          Flow(monthStart, base.amount - lateSum),
          ...lateThisMonth,
          for (final f in sorted)
            if (f.at.isAfter(base.at)) f,
        ];
      }
      final ppf = inv.type == InvestType.ppf;
      final (credited, accrued) = yearlyInterest(yearly, rate, end, ppfRule: ppf);
      final value = credited + accrued;
      // What went in: your payments. If none are known, no interest is claimed.
      final paidIn = putIn > 0 ? math.min(putIn, value) : value;
      // At maturity, with only what's in now (more paid in earns more).
      final m = inv.maturity;
      int? atMaturity;
      if (m != null && m.isAfter(now) && yearly.isNotEmpty) {
        final (c, a) = yearlyInterest(yearly, rate, m, ppfRule: ppf);
        atMaturity = math.max(c + a, value);
      }
      return Valuation(
          putIn: paidIn,
          value: value,
          accrued: accrued,
          maturityValue: atMaturity,
          maturityPutIn: atMaturity == null ? null : paidIn,
          interestEstimated: true);
  }
}

/// PPF/EPF interest: worked out on each month's balance, added to the
/// account on 31 March. For PPF, money paid in by the 5th earns interest
/// that month; later, from the next month. Returns (balance with interest
/// added so far, interest earned this year not yet added).
(int, int) yearlyInterest(List<Flow> flows, double rate, DateTime until, {required bool ppfRule}) {
  if (flows.isEmpty) return (0, 0);
  final byMonth = <int, List<Flow>>{};
  int key(DateTime d) => d.year * 12 + d.month - 1;
  for (final f in flows) {
    (byMonth[key(f.at)] ??= []).add(f);
  }
  final first = key(flows.first.at);
  final last = key(until);
  var balance = 0.0, interest = 0.0;
  for (var m = first; m <= last; m++) {
    final month = m % 12 + 1;
    final ins = byMonth[m] ?? const <Flow>[];
    final early = ppfRule ? ins.where((f) => f.at.day <= 5).fold<int>(0, (s, f) => s + f.amount) : 0;
    // The month in progress hasn't earned its interest yet.
    if (m < last) interest += (balance + early) * rate / 12;
    balance += ins.fold<int>(0, (s, f) => s + f.amount);
    if (month == 3 && m < last) {
      balance += interest;
      interest = 0;
    }
  }
  return (balance.round(), interest.round());
}

/// India's financial year (1 April to 31 March) that [d] falls in, by its
/// starting year: 15 Jan 2027 → 2026.
int financialYear(DateTime d) => d.month >= 4 ? d.year : d.year - 1;

/// PPF matures after 15 full financial years from the end of the year it
/// was opened in.
DateTime ppfMaturity(DateTime opened) => DateTime(financialYear(opened) + 16, 4, 1);

/// A deposit whose reported balance climbs by the same amount each time
/// looks like an RD: that amount, and roughly when it started.
({int installment, DateTime start})? guessRd(List<Flow> reports) {
  if (reports.length < 4) return null;
  final steps = <int, int>{};
  for (final f in reports) {
    if (f.amount > 0) steps[f.amount] = (steps[f.amount] ?? 0) + 1;
  }
  if (steps.isEmpty) return null;
  final top = steps.entries.reduce((a, b) => a.value >= b.value ? a : b);
  if (top.value < reports.length * 0.6) return null;
  final first = reports.first;
  final before = (first.amount ~/ top.key) - 1;
  return (
    installment: top.key,
    start: DateTime(first.at.year, first.at.month - (before < 0 ? 0 : before), 1),
  );
}
