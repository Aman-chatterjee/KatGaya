import '../capture/parser.dart';
import '../data/models.dart';
import '../data/plans.dart';
import '../data/repository.dart';

/// Words too common to tell one payee from another.
const _generic = {
  'insurance', 'health', 'life', 'general', 'premium', 'policy', 'renewal', 'payment', 'company',
  'corp', 'bank', 'upi', 'the', 'and', 'for', 'from', 'plan', 'cover', 'base', 'lakh', 'transfer',
  'trf', 'dr', 'cr', 'pm', 'am', 'ref', 'refno', 'via', 'to', 'by', 'on', 'at', 'of', 'debited',
};

/// The words that name a payee: lower case, no digits, nothing generic.
List<String> keyWords(String s) => [
      for (final w in merchantKey(s).split(' '))
        if (w.length >= 3 && !RegExp(r'\d').hasMatch(w) && !_generic.contains(w)) w,
    ];

/// The same name, even cut short: bank lines often keep only the first
/// letters ("PolicyBa", "policybaza" for Policybazaar).
bool _sameWord(String a, String b) {
  if (a == b) return true;
  final short = a.length < b.length ? a : b;
  final long = a.length < b.length ? b : a;
  return short.length >= 5 && long.startsWith(short);
}

/// Everything a payment says about who it went to: title, message, and
/// the bank statement line.
String _text(Txn t) => '${t.title} ${t.raw} ${t.note}';

/// "airtel, landlord (flat 2)" → [["airtel"], ["landlord"]]: phrases, each
/// as the words that must all be in the payment. Notes in brackets left out.
List<List<String>> _phrases(String s) => [
      for (final ph in s.replaceAll(RegExp(r'\([^)]*\)'), ' ').split(','))
        if (keyWords(ph).isNotEmpty) keyWords(ph),
    ];

/// The payment is to (or from) one of the comma-separated [words]: in its
/// title, its message or its statement line.
bool paymentMatches(String words, Txn t) {
  final have = keyWords(_text(t));
  if (have.isEmpty) return false;
  for (final ph in _phrases(words)) {
    if (ph.every((w) => have.any((h) => _sameWord(w, h)))) return true;
  }
  return false;
}

String _digits(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// The payment is this policy's: its number is in the message, or it went
/// to whom the policy is paid.
bool policyMatches(Policy p, Txn t) {
  final n = _digits(p.number);
  if (n.length >= 5 && _digits('${t.raw} ${t.note}').contains(n)) return true;
  return paymentMatches(p.matchWords, t);
}

/// Premiums are alike from one payment to the next (a little dearer most
/// years); a payment of a very different size to the same broker is a
/// different policy (a bike's and a health policy, both via Policybazaar).
const _premiumDrift = 0.35;

/// Payments you said are [p]'s ("Same policy as…"), whatever their size.
Set<String> _linked(Repository repo, String policyId) =>
    (repo.meta('policy_txns_$policyId') ?? '').split('|').where((s) => s.isNotEmpty).toSet();

/// Premiums paid for [p] so far, newest first.
List<Txn> policyPayments(Repository repo, Policy p, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final linked = _linked(repo, p.id);
  final n = _digits(p.number);
  final candidates = [
    for (final t in repo.transactions(from: DateTime(today.year - 6), to: today.add(const Duration(days: 1))))
      if (t.type == TxType.expense && (linked.contains(t.id) || policyMatches(p, t))) t,
  ]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  final out = <Txn>[];
  int? ref = p.premium > 0 ? p.premium : null;
  for (final t in candidates) {
    final sure = linked.contains(t.id) || (n.length >= 5 && _digits('${t.raw} ${t.note}').contains(n));
    if (sure || ref == null || _closeTo(t.amount, ref, _premiumDrift)) {
      out.add(t);
      ref = t.amount;
    }
  }
  return out;
}

bool _closeTo(int amount, int expected, double share) =>
    expected <= 0 || (amount - expected).abs() <= expected * share;

/// How early a payment can come and still count for a due date.
Duration _early(Every e) => switch (e) {
      Every.week => const Duration(days: 2),
      Every.month => const Duration(days: 10),
      _ => const Duration(days: 30),
    };

/// Marks recurring items and insurance premiums paid when a matching
/// payment shows up, and moves their next date on. Returns how many moved.
int matchPayments(Repository repo, {DateTime? now}) {
  final today = now ?? DateTime.now();
  var moved = 0;
  repo.batch(() {
    for (final r in repo.recurring()) {
      final from = r.nextDue.subtract(_early(r.every));
      final since = r.lastPaid != null && r.lastPaid!.isAfter(from) ? r.lastPaid! : from;
      Txn? hit;
      for (final t in repo.transactions(from: since.add(const Duration(seconds: 1)), to: today.add(const Duration(days: 1)))) {
        final kindOk = r.type == TxType.income
            ? t.type == TxType.income
            : t.type == TxType.expense || t.type == TxType.transfer;
        if (!kindOk || !_closeTo(t.amount, r.amount, 0.2) || !paymentMatches(r.matchWords, t)) continue;
        if (hit == null || t.occurredAt.isAfter(hit.occurredAt)) hit = t;
      }
      if (hit == null) continue;
      var next = r.nextDue;
      if (r.every == Every.once) {
        repo.saveRecurring(r.copyWith(lastPaid: hit.occurredAt, active: false));
      } else {
        // Paid for this due date (even if a few days early): the next one.
        while (!next.subtract(_early(r.every)).isAfter(hit.occurredAt)) {
          next = r.every.after(next);
        }
        repo.saveRecurring(r.copyWith(lastPaid: hit.occurredAt, nextDue: next));
      }
      moved++;
    }
    for (final p in repo.policies()) {
      final renewal = p.renewal;
      if (renewal == null || p.premium <= 0 || p.every == Every.once) continue;
      final from = renewal.subtract(const Duration(days: 60));
      final since = p.lastPaid != null && p.lastPaid!.isAfter(from) ? p.lastPaid! : from;
      Txn? hit;
      for (final t in repo.transactions(from: since.add(const Duration(seconds: 1)), to: today.add(const Duration(days: 1)))) {
        if (t.type != TxType.expense || !_closeTo(t.amount, p.premium, 0.25)) continue;
        if (!policyMatches(p, t)) continue;
        if (hit == null || t.occurredAt.isAfter(hit.occurredAt)) hit = t;
      }
      if (hit == null) continue;
      var next = renewal;
      while (!next.subtract(const Duration(days: 60)).isAfter(hit.occurredAt)) {
        next = p.every.after(next);
      }
      // Premiums go up most years: the next one is compared with this one.
      repo.savePolicy(p.copyWith(renewal: next, lastPaid: hit.occurredAt, premium: hit.amount));
      moved++;
    }
  });
  return moved;
}

/// Payments in your history that come back on a schedule (same payee,
/// similar amount, every week / month / quarter / year) and aren't set up
/// as recurring yet.
List<Recurring> findRecurring(Repository repo, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final ignored = (repo.meta('recurring_ignored') ?? '').split('|').where((s) => s.isNotEmpty).toSet();
  final known = [
    for (final r in repo.recurring(includeStopped: true))
      for (final w in r.matchWords.split(','))
        if (merchantKey(w).length >= 3) merchantKey(w),
  ];
  final groups = <String, List<Txn>>{};
  for (final t in repo.transactions(from: today.subtract(const Duration(days: 400)), to: today)) {
    if (t.type == TxType.transfer || (t.sourceKey ?? '').startsWith('gap:')) continue;
    final key = merchantKey(t.title);
    if (key.length < 3 || key == 'payment' || key.contains('not known')) continue;
    if (t.categoryId == 'other_expense' && key.split(' ').length > 4) continue;
    (groups['${t.type.name}|$key'] ??= []).add(t);
  }
  final out = <Recurring>[];
  for (final e in groups.entries) {
    final key = e.key.split('|')[1];
    if (ignored.contains(key) || known.any((w) => key.contains(w) || w.contains(key))) continue;
    final ts = e.value..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    if (ts.length < 2) continue;
    final gaps = [for (var i = 1; i < ts.length; i++) ts[i].occurredAt.difference(ts[i - 1].occurredAt).inDays]
      ..sort();
    final gap = gaps[gaps.length ~/ 2];
    final every = switch (gap) {
      >= 6 && <= 8 => Every.week,
      >= 26 && <= 35 => Every.month,
      >= 85 && <= 95 => Every.quarter,
      >= 350 && <= 380 => Every.year,
      _ => null,
    };
    if (every == null) continue;
    if (ts.length < (every == Every.year ? 2 : 3)) continue;
    // Most of the gaps are like that, and the amounts are alike.
    final steady = gaps.where((g) => (g - gap).abs() <= gap * 0.25 + 2).length;
    if (steady < gaps.length * 0.7) continue;
    final amounts = [for (final t in ts) t.amount]..sort();
    final amount = amounts[amounts.length ~/ 2];
    if (amounts.where((a) => _closeTo(a, amount, 0.2)).length < amounts.length * 0.7) continue;
    // Still going: the last one wasn't long ago.
    final last = ts.last;
    if (today.difference(last.occurredAt).inDays > gap * 1.6) continue;
    var next = every.after(last.occurredAt);
    while (next.isBefore(today.subtract(const Duration(days: 3)))) {
      next = every.after(next);
    }
    out.add(Recurring(
      id: '',
      title: last.title,
      type: last.type,
      amount: amount,
      categoryId: last.categoryId,
      accountId: last.accountId,
      every: every,
      nextDue: DateTime(next.year, next.month, next.day),
      payee: key,
      createdAt: today,
    ));
  }
  out.sort((a, b) => a.nextDue.compareTo(b.nextDue));
  return out;
}

/// "Not recurring": stop suggesting it.
void ignoreRecurring(Repository repo, Recurring r) {
  final s = (repo.meta('recurring_ignored') ?? '').split('|').where((s) => s.isNotEmpty).toSet()
    ..add(merchantKey(r.matchWords));
  repo.setMeta('recurring_ignored', s.join('|'), notify: true);
}

/// Insurance payments to one payee that no policy covers yet.
class FoundPremiums {
  FoundPremiums(this.payments);

  /// Newest first.
  final List<Txn> payments;

  Txn get latest => payments.first;

  /// The payee's name, without the time some statements put after it.
  String get name {
    final t = latest.title
        .split(' · ')
        .last
        .replaceAll(RegExp(r'\b\d{1,2}:\d{2}(\s*[AaPp][Mm])?\b'), '')
        .trim();
    return t.isEmpty ? latest.title : t;
  }

  /// Words for the policy's "payments are to", e.g. "policybazaar".
  String get words {
    final counts = <String, int>{};
    for (final t in payments) {
      for (final w in keyWords(t.title).toSet()) {
        counts[w] = (counts[w] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) return merchantKey(latest.title);
    final best = counts.entries.toList()
      ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : b.key.length.compareTo(a.key.length));
    // The fullest spelling of it ("policybazaar", not "policyba").
    final w = best.first.key;
    return counts.keys.where((k) => _sameWord(k, w)).reduce((a, b) => a.length >= b.length ? a : b);
  }
}

/// Insurance payments with no policy behind them yet, one group per payee
/// (however the bank cut its name short), newest first.
List<FoundPremiums> unmatchedPremiums(Repository repo, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final claimed = {
    for (final p in repo.policies(includeArchived: true))
      for (final t in policyPayments(repo, p, now: today)) t.id,
  };
  final ignored = (repo.meta('premium_ignored') ?? '').split('|').toSet();
  final groups = <(List<String>, List<Txn>)>[];
  final ts = repo.transactions(from: today.subtract(const Duration(days: 800)), to: today)
    ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  for (final t in ts) {
    if (t.type != TxType.expense || t.categoryId != 'insurance') continue;
    if (ignored.contains(t.id) || claimed.contains(t.id)) continue;
    final words = keyWords(t.title);
    // Same payee and a premium of about the same size: the same policy.
    final g = groups
        .where((g) =>
            words.any((w) => g.$1.any((x) => _sameWord(w, x))) &&
            _closeTo(t.amount, g.$2.last.amount, _premiumDrift))
        .firstOrNull;
    if (g == null) {
      groups.add((words.isEmpty ? [merchantKey(t.title)] : words, [t]));
    } else {
      g.$1.addAll(words);
      g.$2.add(t);
    }
  }
  return [
    for (final g in groups) FoundPremiums(g.$2..sort((a, b) => b.occurredAt.compareTo(a.occurredAt))),
  ]..sort((a, b) => b.latest.occurredAt.compareTo(a.latest.occurredAt));
}

/// "Not a policy": stop offering these payments.
void ignorePremiums(Repository repo, Iterable<Txn> ts) {
  final s = (repo.meta('premium_ignored') ?? '').split('|').where((s) => s.isNotEmpty).toSet()
    ..addAll(ts.map((t) => t.id));
  repo.setMeta('premium_ignored', s.join('|'), notify: true);
}

/// "Same policy as…": these payments are [p]'s, whatever their size.
void addToPolicy(Repository repo, Policy p, FoundPremiums found) {
  final ids = _linked(repo, p.id)..addAll(found.payments.map((t) => t.id));
  repo.setMeta('policy_txns_${p.id}', ids.join('|'));
  repo.savePolicy(p);
  matchPayments(repo);
}

/// Bank fees an older version read as insurance ("renewal of premium
/// account subscription charges"): moved to Bills, once.
int fixBankFees(Repository repo) {
  var n = 0;
  repo.batch(() {
    for (final t in repo.transactions()) {
      if (t.categoryId != 'insurance' || !isBankCharge('${t.raw} ${t.note}'.toLowerCase())) continue;
      repo.saveTxn(t.copyWith(
        categoryId: () => 'bills',
        title: t.title.startsWith('Insurance premium · ') ? 'Bank charges · ${t.title.substring(20)}' : null,
      ));
      n++;
    }
  });
  return n;
}
