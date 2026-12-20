import 'dart:convert';
import 'dart:math' as math;

/// EPF from the EPFO member passbook (the PDF from the EPFO site or UMANG):
/// one per financial year, three pots side by side.
///
/// - Employee: your 12% of basic pay, with interest.
/// - Employer: the part of your employer's 12% that goes to PF, with
///   interest. Together these are your PF balance: your money.
/// - Pension (EPS): the rest of your employer's share. It earns no interest
///   and isn't a balance you hold: after 10 years' service it pays a
///   monthly pension from 58; before that, a lump sum when you leave.
///
/// Money is in paise.

/// The three pots, one figure each.
class EpfAmounts {
  const EpfAmounts(this.employee, this.employer, this.pension);
  static const zero = EpfAmounts(0, 0, 0);

  final int employee;
  final int employer;
  final int pension;

  /// Your PF balance: employee and employer shares.
  int get pf => employee + employer;

  EpfAmounts operator +(EpfAmounts o) => EpfAmounts(employee + o.employee, employer + o.employer, pension + o.pension);
  EpfAmounts operator -(EpfAmounts o) => EpfAmounts(employee - o.employee, employer - o.employer, pension - o.pension);

  List<int> toJson() => [employee, employer, pension];
  factory EpfAmounts.fromJson(List<dynamic> j) => EpfAmounts(j[0] as int, j[1] as int, j[2] as int);

  @override
  bool operator ==(Object other) =>
      other is EpfAmounts && other.employee == employee && other.employer == employer && other.pension == pension;
  @override
  int get hashCode => Object.hash(employee, employer, pension);
  @override
  String toString() => 'EpfAmounts($employee, $employer, $pension)';
}

enum EpfEntryKind { contribution, transferIn, withdrawal }

/// One line of the passbook.
class EpfEntry {
  const EpfEntry(this.kind, this.wageMonth, this.date, this.amounts);

  final EpfEntryKind kind;

  /// The month the contribution is for (1st of it); for others, the month of
  /// [date].
  final DateTime wageMonth;

  /// When it was credited (or paid out).
  final DateTime date;

  /// Always positive; [kind] says which way.
  final EpfAmounts amounts;

  Map<String, Object> toJson() => {
        'k': kind.name,
        'm': wageMonth.millisecondsSinceEpoch,
        'd': date.millisecondsSinceEpoch,
        'a': amounts.toJson(),
      };
  factory EpfEntry.fromJson(Map<String, dynamic> j) => EpfEntry(
        EpfEntryKind.values.byName(j['k'] as String),
        DateTime.fromMillisecondsSinceEpoch(j['m'] as int),
        DateTime.fromMillisecondsSinceEpoch(j['d'] as int),
        EpfAmounts.fromJson(j['a'] as List),
      );
}

/// One financial year's passbook.
class EpfPassbook {
  const EpfPassbook({
    required this.year,
    required this.memberId,
    required this.establishment,
    required this.uan,
    required this.opening,
    required this.entries,
    required this.interest,
    required this.closing,
    required this.printed,
  });

  /// The financial year it starts in (2026 for 2026-27).
  final int year;

  /// "TNMAS00123450000012345": one per job; [uan] stays the same.
  final String memberId;
  final String establishment;
  final String uan;

  /// On 1 April, with all interest so far.
  final EpfAmounts opening;
  final List<EpfEntry> entries;

  /// Interest added on 31 March; zero until EPFO adds it.
  final EpfAmounts interest;

  /// On 31 March (with only what's credited so far, for this year).
  final EpfAmounts closing;

  /// When the passbook was printed: it's complete up to then.
  final DateTime? printed;

  DateTime get start => DateTime(year, 4, 1);
  DateTime get end => DateTime(year + 1, 3, 31);

  String toJson() => jsonEncode({
        'y': year,
        'id': memberId,
        'est': establishment,
        'uan': uan,
        'ob': opening.toJson(),
        'e': [for (final e in entries) e.toJson()],
        'int': interest.toJson(),
        'cb': closing.toJson(),
        if (printed != null) 'p': printed!.millisecondsSinceEpoch,
      });

  factory EpfPassbook.fromJson(String s) {
    final j = jsonDecode(s) as Map<String, dynamic>;
    return EpfPassbook(
      year: j['y'] as int,
      memberId: j['id'] as String,
      establishment: j['est'] as String,
      uan: j['uan'] as String,
      opening: EpfAmounts.fromJson(j['ob'] as List),
      entries: [for (final e in j['e'] as List) EpfEntry.fromJson(e as Map<String, dynamic>)],
      interest: EpfAmounts.fromJson(j['int'] as List),
      closing: EpfAmounts.fromJson(j['cb'] as List),
      printed: j['p'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['p'] as int),
    );
  }
}

class EpfReadError implements Exception {
  const EpfReadError(this.message);
  final String message;
  @override
  String toString() => message;
}

int _paise(String s) => (double.parse(s.replaceAll(',', '')) * 100).round();
DateTime _date(String s) {
  final p = s.split(RegExp(r'[-/]'));
  return DateTime(int.parse(p[2]), int.parse(p[1]), int.parse(p[0]));
}

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};
const _n = r'(-?[\d,]+(?:\.\d+)?)';
const _three = '$_n\\s+$_n\\s+$_n';

/// The passbook in [text] (the PDF's text, as the phone reads it).
EpfPassbook parseEpfPassbook(String text) {
  final t = text.replaceAll(RegExp(r'\s+'), ' ');
  final fy = RegExp(r'Financial Year - (\d{4})-(\d{4})').firstMatch(t);
  if (fy == null || !t.contains('Member Passbook')) {
    throw const EpfReadError('This isn\'t an EPF member passbook. Download it from the EPFO member '
        'passbook site or the UMANG app.');
  }
  final memberId = RegExp(r'Member ID/Name ([A-Z0-9]+)').firstMatch(t)?.group(1) ?? '';
  final est = RegExp(r'Establishment ID/Name \S+ / (.+?) (?:\S+ \S+ / \S+ \| )?Member ID').firstMatch(t)?.group(1)?.trim() ??
      '';
  final uan = RegExp(r'UAN (\d{12})').firstMatch(t)?.group(1) ?? '';
  final ob = RegExp('OB Int\\. Updated upto \\S+ $_three').firstMatch(t);
  final close = RegExp('Closing Balance as on \\S+ $_three').firstMatch(t);
  if (ob == null || close == null) {
    throw const EpfReadError('Couldn\'t find the opening and closing balances in this passbook.');
  }
  EpfAmounts three(RegExpMatch m, [int from = 1]) =>
      EpfAmounts(_paise(m.group(from)!), _paise(m.group(from + 1)!), _paise(m.group(from + 2)!));
  final interest = RegExp('(?<!OB )Int\\. Updated upto \\S+ $_three').firstMatch(t);

  // "Apr-2026 01-04-2026 CR Cont. for the Due-Month 202604 15,000 15,000 1,800 550 1,250":
  // wage month, date, CR/DR, what it is, then the numbers (wages and the
  // three pots; the pots are always the last three).
  final entries = <EpfEntry>[];
  final row = RegExp(r'([A-Z][a-z]{2})-(\d{4}) (\d{2}-\d{2}-\d{4}) (CR|DR) (.*?)'
      r'((?: -?[\d,]+(?:\.\d+)?){3,5})(?= [A-Z][a-z]{2}-\d{4} \d{2}-\d{2}-\d{4} | Total |$)');
  for (final m in row.allMatches(t)) {
    final numbers = RegExp(r'-?[\d,]+(?:\.\d+)?').allMatches(m.group(6)!).map((x) => x.group(0)!).toList();
    final pots = numbers.sublist(numbers.length - 3);
    final amounts = EpfAmounts(_paise(pots[0]).abs(), _paise(pots[1]).abs(), _paise(pots[2]).abs());
    final what = m.group(5)!.toLowerCase();
    final kind = m.group(4) == 'DR'
        ? EpfEntryKind.withdrawal
        : what.contains('cont') && !what.contains('transfer')
            ? EpfEntryKind.contribution
            : EpfEntryKind.transferIn;
    entries.add(EpfEntry(kind, DateTime(int.parse(m.group(2)!), _months[m.group(1)!.toLowerCase()]!, 1),
        _date(m.group(3)!), amounts));
  }
  final printed = RegExp(r'Printed On : (\d{2}-\d{2}-\d{4})').firstMatch(t);
  return EpfPassbook(
    year: int.parse(fy.group(1)!),
    memberId: memberId,
    establishment: est,
    uan: uan,
    opening: three(ob),
    entries: entries,
    interest: interest == null ? EpfAmounts.zero : three(interest),
    closing: three(close),
    printed: printed == null ? null : _date(printed.group(1)!),
  );
}

/// Where your EPF stands, from its passbooks.
class EpfSummary {
  const EpfSummary({
    required this.balance,
    required this.accrued,
    required this.putIn,
    required this.lastContribution,
    required this.uptoMonth,
    required this.establishment,
    required this.memberId,
    required this.years,
  });

  /// Credited so far: the three pots (interest added on each 31 March
  /// included).
  final EpfAmounts balance;

  /// PF interest earned since 1 April, not added yet (it's added on 31
  /// March), at the rate given.
  final int accrued;

  /// What went into PF (employee and employer shares), less withdrawals:
  /// the first passbook's opening balance counts as put in.
  final int putIn;

  final EpfEntry? lastContribution;

  /// The last month the passbooks cover.
  final DateTime? uptoMonth;
  final String establishment;
  final String memberId;

  /// The financial years imported (2025 for 2025-26).
  final List<int> years;

  /// PF worth today: the balance with the interest earned so far.
  int get pfValue => balance.pf + accrued;
}

/// Works out [EpfSummary] from [books] at [rate] (8.25 = 8.25%) on [now].
///
/// Interest follows EPFO: each month's contribution earns from the next
/// month; the year's interest is rate/12 on the balance at the start of
/// each month, added on 31 March (this matches real passbooks). A year whose interest isn't in a passbook yet is
/// estimated the same way.
EpfSummary epfSummary(List<EpfPassbook> books, double rate, DateTime now) {
  final sorted = [...books]..sort((a, b) => a.year.compareTo(b.year));
  if (sorted.isEmpty) {
    return const EpfSummary(
        balance: EpfAmounts.zero, accrued: 0, putIn: 0, lastContribution: null, uptoMonth: null,
        establishment: '', memberId: '', years: []);
  }
  var balance = sorted.first.opening;
  var putIn = sorted.first.opening.pf;
  var accrued = 0;
  EpfEntry? last;
  DateTime? upto;
  for (final (i, b) in sorted.indexed) {
    // A later year's passbook knows better (EPFO may have corrected it).
    if (i > 0) balance = b.opening;
    final start = b.start;
    final current = !now.isAfter(DateTime(b.year + 1, 4, 1));
    // Months that have ended (this year: up to last month).
    final months = current ? math.max(0, (now.year - start.year) * 12 + now.month - start.month) : 12;
    var sumEmployee = 0, sumEmployer = 0;
    for (var k = 0; k < months; k++) {
      final monthStart = DateTime(start.year, start.month + k, 1);
      var e = b.opening.employee, r = b.opening.employer;
      for (final x in b.entries) {
        // Contributions by the month they're for; the rest when they happened.
        final at = x.kind == EpfEntryKind.contribution ? x.wageMonth : DateTime(x.date.year, x.date.month, 1);
        if (!at.isBefore(monthStart)) continue;
        final sign = x.kind == EpfEntryKind.withdrawal ? -1 : 1;
        e += sign * x.amounts.employee;
        r += sign * x.amounts.employer;
      }
      sumEmployee += e;
      sumEmployer += r;
    }
    final estimated = EpfAmounts((sumEmployee * rate / 1200).round(), (sumEmployer * rate / 1200).round(), 0);
    var flows = EpfAmounts.zero;
    for (final x in b.entries) {
      flows = x.kind == EpfEntryKind.withdrawal ? flows - x.amounts : flows + x.amounts;
      final pf = x.amounts.pf;
      putIn += x.kind == EpfEntryKind.withdrawal ? -pf : pf;
      if (x.kind == EpfEntryKind.contribution && (last == null || !x.wageMonth.isBefore(last.wageMonth))) last = x;
      final m = x.kind == EpfEntryKind.contribution ? x.wageMonth : DateTime(x.date.year, x.date.month);
      if (upto == null || m.isAfter(upto)) upto = m;
    }
    balance = b.opening + flows;
    if (b.interest.pf > 0) {
      balance = balance + b.interest;
    } else if (i == sorted.length - 1) {
      // Not added yet: this year's so far, or a past year's that EPFO hasn't
      // put in the passbook (a later passbook's opening would include it).
      accrued += estimated.pf;
    }
  }
  final latest = sorted.last;
  return EpfSummary(
    balance: balance,
    accrued: accrued,
    putIn: putIn,
    lastContribution: last,
    uptoMonth: upto,
    establishment: latest.establishment,
    memberId: latest.memberId,
    years: [for (final b in sorted) b.year],
  );
}
