import '../data/models.dart';
import '../data/repository.dart';
import 'broker.dart';
import 'epf.dart';
import 'investment.dart';

/// One investment and where it stands.
class Holding {
  const Holding(this.account, this.details, this.valuation, this.flows,
      {this.rdGuess, this.assumed, this.epf, this.broker});

  /// From its EPF passbooks, if you imported them.
  final EpfSummary? epf;

  /// From a broker's holdings report, if you imported one.
  final BrokerHoldings? broker;

  final Account account;

  /// Null until you've said what kind of investment it is.
  final Investment? details;
  final Valuation valuation;
  final List<Flow> flows;

  /// Looks like an RD (same amount added each time): a suggestion for the
  /// details form.
  final ({int installment, DateTime start})? rdGuess;

  /// Until you confirm the details: what KatGaya assumes from your messages
  /// (an RD at the usual post-office rate, five years from its start).
  final Investment? assumed;

  /// The confirmed details, or else the assumed ones.
  Investment? get effective => details ?? assumed;

  /// Its figures are KatGaya's estimate, not details you confirmed.
  bool get estimated => details == null && assumed != null;

  InvestType get type => effective?.type ?? InvestType.other;
  bool get needsDetails => details == null;
}

enum ReminderKind { maturesSoon, matured, yearlyMinimum, needsDetails }

class InvestReminder {
  const InvestReminder(this.kind, this.holding, this.date, this.text);
  final ReminderKind kind;
  final Holding holding;
  final DateTime date;
  final String text;
}

/// Everything you've invested, worked out for [now].
class Portfolio {
  Portfolio._(this.holdings, this.reminders);

  final List<Holding> holdings;
  final List<InvestReminder> reminders;

  int get value => holdings.fold(0, (s, h) => s + h.valuation.value);
  int get putIn => holdings.fold(0, (s, h) => s + h.valuation.putIn);
  int get gain => value - putIn;

  /// Interest the deposits (PPF, FD, RD…) have earned so far.
  int get interestSoFar =>
      holdings.where((h) => h.type.calculated).fold(0, (s, h) => s + h.valuation.interestSoFar);

  /// What everything with a maturity should earn in all by then.
  int get expectedGain => holdings.fold(0, (s, h) => s + (h.valuation.expectedGain ?? 0));

  /// Some values are only what was put in (market investments with no value
  /// entered, or accounts without details).
  bool get partial => holdings.any((h) => !h.valuation.valueKnown || (h.needsDetails && !h.estimated));

  /// Some figures are KatGaya's estimate from your messages.
  bool get hasEstimates => holdings.any((h) => h.estimated);

  static Portfolio of(Repository repo, {DateTime? now}) {
    final today = now ?? DateTime.now();
    final details = repo.investments();
    final epfBooks = repo.accountsWithStatements('epf');
    final brokerAccounts = repo.accountsWithStatements('holdings');
    final holdings = <Holding>[];
    for (final a in repo.accounts(deposits: true)) {
      final d = details[a.id];
      final flows = repo.investmentFlows(a.id);
      final guess = d == null ? guessRd(repo.reportedSteps(a.id)) : null;
      final assumed = guess == null ? null : assumedRd(a.id, guess);
      // An imported passbook or holdings report is the truth.
      final books = epfBooks.contains(a.id) ? repo.statements(a.id, 'epf') : const <String>[];
      final held = brokerAccounts.contains(a.id) ? repo.statements(a.id, 'holdings') : const <String>[];
      if (books.isNotEmpty) {
        final s = epfSummary([for (final b in books) EpfPassbook.fromJson(b)],
            d?.rate ?? InvestType.epf.defaultRate!, today);
        final v = Valuation(putIn: s.putIn, value: s.pfValue, accrued: s.accrued, interestEstimated: true);
        holdings.add(Holding(a, d, v, flows, epf: s));
        continue;
      }
      if (held.isNotEmpty) {
        final b = BrokerHoldings.fromJson(held.last);
        holdings.add(Holding(a, d, Valuation(putIn: b.bought, value: b.value), flows, broker: b));
        continue;
      }
      final v = valueOf(d ?? assumed ?? Investment(accountId: a.id, type: InvestType.other), flows, today);
      holdings.add(Holding(a, d, v, flows, rdGuess: guess, assumed: assumed));
    }
    holdings.sort((a, b) => b.valuation.value.compareTo(a.valuation.value));
    return Portfolio._(holdings, _reminders(holdings, today));
  }

  /// An RD as KatGaya guesses it from the balances reported.
  static Investment assumedRd(String accountId, ({int installment, DateTime start}) g) => Investment(
        accountId: accountId,
        type: InvestType.rd,
        rate: InvestType.rd.defaultRate,
        start: g.start,
        maturity: DateTime(g.start.year + InvestType.rd.defaultYears!, g.start.month, g.start.day),
        installment: g.installment,
      );

  static List<InvestReminder> _reminders(List<Holding> holdings, DateTime now) {
    final out = <InvestReminder>[];
    final today = DateTime(now.year, now.month, now.day);
    for (final h in holdings) {
      final d = h.effective;
      if (d == null) continue;
      final m = d.maturity;
      // Added from a booking message that left out the rate or the date.
      if (h.details != null && (d.type == InvestType.fd || d.type == InvestType.rd) &&
          (d.rate == null || m == null)) {
        final missing = [if (d.rate == null) 'interest rate', if (m == null) 'maturity date'].join(' and ');
        out.add(InvestReminder(ReminderKind.needsDetails, h, d.start ?? today, 'needs its $missing'));
      }
      if (m != null && d.type.matures) {
        final days = m.difference(today).inDays;
        if (days >= 0 && days <= 45) {
          out.add(InvestReminder(ReminderKind.maturesSoon, h, m,
              days == 0 ? 'matures today' : 'matures in $days day${days == 1 ? '' : 's'}'));
        } else if (days < 0 && days >= -90) {
          out.add(InvestReminder(ReminderKind.matured, h, m,
              'matured ${-days} day${days == -1 ? '' : 's'} ago. Renew it or move the money'));
        }
      }
      // PPF and NPS close (or need a fee) without the yearly minimum by 31 March.
      final minimum = switch (d.type) {
        InvestType.ppf => 50000,
        InvestType.nps => 100000,
        _ => 0,
      };
      if (minimum > 0 && now.month >= 1 && now.month <= 3 && h.valuation.value > 0) {
        final fy = financialYear(now);
        final paid = h.flows
            .where((f) => f.amount > 0 && financialYear(f.at) == fy)
            .fold<int>(0, (s, f) => s + f.amount);
        if (paid < minimum) {
          out.add(InvestReminder(ReminderKind.yearlyMinimum, h, DateTime(now.year, 3, 31),
              'needs at least ₹${minimum ~/ 100} by 31 March to stay active'));
        }
      }
    }
    out.sort((a, b) => a.date.compareTo(b.date));
    return out;
  }
}

/// Money put into investments between [from] and [to]: payments filed under
/// Investments, and transfers into an investment account.
List<Txn> investedBetween(Repository repo, DateTime from, DateTime to) {
  final into = {for (final a in repo.accounts(deposits: true, includeArchived: true)) a.id};
  return repo
      .transactions(from: from, to: to)
      .where((t) =>
          (t.type == TxType.expense && t.categoryId == 'investment') ||
          (t.type == TxType.transfer && into.contains(t.toAccountId) && !into.contains(t.accountId)))
      .toList();
}
