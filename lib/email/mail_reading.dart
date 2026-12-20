import '../data/plans.dart';
import 'gmail_reader.dart';
import 'senders.dart';

final _money = RegExp(r'(?:₹|\bRs\.?|\bINR)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)', caseSensitive: false);

/// "₹1,23,456.50" → 12345650 paise.
int? moneyIn(String s) {
  final m = _money.firstMatch(s);
  if (m == null) return null;
  final v = double.tryParse(m.group(1)!.replaceAll(',', ''));
  return v == null ? null : (v * 100).round();
}

/// "15 Lakh", "₹15,00,000", "1 Crore" → paise.
int? coverIn(String s) {
  final lakh = RegExp(r'([0-9]+(?:\.[0-9]+)?)\s*(lakhs?|lacs?|l|crores?|cr)\b', caseSensitive: false).firstMatch(s);
  int? v;
  if (lakh != null) {
    final n = double.parse(lakh.group(1)!);
    final unit = lakh.group(2)!.toLowerCase().startsWith('c') ? 10000000 : 100000;
    v = (n * unit * 100).round();
  } else {
    v = moneyIn(s);
  }
  // No real cover is under ₹10,000: that's a misread ("5" of "5 lakh").
  return v != null && v >= 1000000 ? v : null;
}

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

/// The first date in [s]: "05 Dec 2027", "05-Dec-27", "05/12/2027",
/// "December 5, 2027", "2027-12-05".
DateTime? dateIn(String s) {
  int year(String y) => y.length == 2 ? 2000 + int.parse(y) : int.parse(y);
  DateTime? ok(int y, int m, int d) =>
      m >= 1 && m <= 12 && d >= 1 && d <= 31 && y >= 2000 && y <= 2100 ? DateTime(y, m, d) : null;
  final patterns = <(RegExp, DateTime? Function(Match))>[
    (RegExp(r'\b(\d{1,2})(?:st|nd|rd|th)?[\s\-/.]+([A-Za-z]{3})[A-Za-z]*[\s\-/.,]+(\d{4}|\d{2})\b'),
        (m) => _months[m[2]!.toLowerCase()] == null ? null : ok(year(m[3]!), _months[m[2]!.toLowerCase()]!, int.parse(m[1]!))),
    (RegExp(r'\b([A-Za-z]{3})[A-Za-z]*\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})\b'),
        (m) => _months[m[1]!.toLowerCase()] == null ? null : ok(int.parse(m[3]!), _months[m[1]!.toLowerCase()]!, int.parse(m[2]!))),
    (RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b'), (m) => ok(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!))),
    (RegExp(r'\b(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{4})\b'), (m) => ok(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!))),
  ];
  (int, DateTime)? best;
  for (final (re, f) in patterns) {
    for (final m in re.allMatches(s)) {
      final d = f(m);
      if (d != null && (best == null || m.start < best.$1)) best = (m.start, d);
      if (d != null) break;
    }
  }
  return best?.$2;
}

final _moneyWords = RegExp(
    r'debited|credited|spent|withdrawn|withdrawal|paid|received|transferred|sent|deposited|refund|reversed|charged|'
    r'txn|transaction|purchase|used',
    caseSensitive: false);

/// A bank email as the short message the SMS reader understands: the
/// subject and the lines that say money moved. Null if none do.
String? bankMailText(MailItem m) {
  final lines = m.text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (_money.hasMatch(l) && _moneyWords.hasMatch(l)) {
      final end = (i + 3).clamp(0, lines.length);
      final body = lines.sublist(i, end).join(' ');
      return '${m.subject}. ${body.length > 700 ? body.substring(0, 700) : body}';
    }
  }
  if (_money.hasMatch(m.subject) && _moneyWords.hasMatch(m.subject)) return m.subject;
  return null;
}

/// What an order email says was bought.
class OrderInfo {
  const OrderInfo(this.shop, this.items, this.total, this.date);
  final String shop;
  final String items;

  /// Paise; null if the email doesn't say.
  final int? total;
  final DateTime date;
}

String _shopName(String domain) => switch (domain.split('.').first) {
      'amazon' => 'Amazon',
      'flipkart' => 'Flipkart',
      'swiggy' => 'Swiggy',
      'zomato' => 'Zomato',
      'bigbasket' => 'BigBasket',
      'zeptonow' => 'Zepto',
      'jiomart' => 'JioMart',
      final s => s[0].toUpperCase() + s.substring(1),
    };

OrderInfo? readOrder(MailItem m, KnownSender s) {
  final subject = m.subject;
  // The order itself; shipped / out for delivery / delivered mails repeat it.
  if (!RegExp(r'^ordered\b|order\b.*\b(placed|confirmed|received)|receipt|invoice|your .*order (of|for)',
          caseSensitive: false)
      .hasMatch(subject.trim())) {
    return null;
  }
  if (RegExp(r'shipped|delivered|out for delivery|dispatched|arriving', caseSensitive: false).hasMatch(subject)) {
    return null;
  }
  // Items: the subject usually names them ("Your Amazon.in order of
  // "boAt Airdopes 141"..." / "Your order for Redmi 13 has been placed").
  String items = '';
  final quoted = RegExp(r'''["“]([^"”]{3,120})["”]''').firstMatch(subject);
  final ofFor = RegExp(r'\border (?:of|for)\s+(.{3,100}?)(?:\s+(?:has|is|was|and)\b|\.\.\.|$)', caseSensitive: false)
      .firstMatch(subject);
  if (quoted != null) {
    items = quoted.group(1)!;
  } else if (ofFor != null && !RegExp(r'^#?\d').hasMatch(ofFor.group(1)!)) {
    items = ofFor.group(1)!;
  }
  // The total: on the label's line or just after it (a table cell).
  final lines = m.text.split('\n');
  final label = RegExp(r'(grand|order|item\(s\)|final) total|total (amount|paid|payable|price)|amount paid|you paid|'
      r'bill total|^total\b', caseSensitive: false);
  int? total;
  for (var i = 0; i < lines.length && total == null; i++) {
    if (!label.hasMatch(lines[i])) continue;
    for (var j = i; j < lines.length && j <= i + 2 && total == null; j++) {
      total = moneyIn(j == i ? lines[i].substring(label.firstMatch(lines[i])!.start) : lines[j]);
    }
  }
  // No label, but only one amount in the whole mail: that's it.
  if (total == null) {
    final all = RegExp(r'(?:₹|\bRs\.?|\bINR)\s*[0-9][0-9,]*(?:\.[0-9]{1,2})?', caseSensitive: false)
        .allMatches(m.text)
        .map((x) => moneyIn(x.group(0)!))
        .toSet();
    if (all.length == 1) total = all.single;
  }
  if (items.isEmpty && total == null) return null;
  return OrderInfo(_shopName(s.domain), items.trim(), total, m.date);
}

/// Policy details an insurer's or broker's email gives.
class PolicyInfo {
  const PolicyInfo({
    required this.insurer,
    required this.type,
    this.number = '',
    this.cover,
    this.premium,
    this.renewal,
  });

  final String insurer;
  final PolicyType type;
  final String number;
  final int? cover;
  final int? premium;
  final DateTime? renewal;

  bool get useful => number.isNotEmpty || premium != null || renewal != null;
}

const _insurers = {
  'policybazaar': 'Policybazaar', 'adityabirla': 'Aditya Birla Health', 'icicilombard': 'ICICI Lombard',
  'hdfcergo': 'HDFC ERGO', 'starhealth': 'Star Health', 'careinsurance': 'Care Health', 'nivabupa': 'Niva Bupa',
  'godigit': 'Digit', 'acko': 'Acko', 'licindia': 'LIC', 'bajajallianz': 'Bajaj Allianz', 'bajajgeneral': 'Bajaj General',
  'tataaig': 'Tata AIG', 'sbigeneral': 'SBI General', 'maxlifeinsurance': 'Max Life', 'axismaxlife': 'Axis Max Life',
  'hdfclife': 'HDFC Life', 'iciciprulife': 'ICICI Prudential Life', 'reliancegeneral': 'Reliance General',
  'newindia': 'New India Assurance', 'kotakgeneral': 'Kotak General', 'royalsundaram': 'Royal Sundaram',
  'chola': 'Chola MS', 'heroinsurance': 'Hero Insurance', 'herofincorp': 'Hero Insurance',
};

/// The insurer: named in the text if the mail is from a broker, else
/// the sender.
String insurerFor(MailItem m, KnownSender s) {
  final key = s.domain.split('.').first;
  final lower = '${m.subject}\n${m.text}'.toLowerCase().replaceAll(' ', '');
  if (key == 'policybazaar') {
    for (final e in _insurers.entries) {
      if (e.key != 'policybazaar' && lower.contains(e.key)) return e.value;
    }
  }
  return _insurers[key] ?? (m.fromName.isNotEmpty ? m.fromName : key);
}

PolicyType _type(String text) {
  final l = text.toLowerCase();
  if (RegExp(r'two.?wheeler|\bbike\b|scooter|motor ?cycle').hasMatch(l)) return PolicyType.bike;
  if (RegExp(r'\bcar\b|four.?wheeler|private car').hasMatch(l)) return PolicyType.car;
  if (RegExp(r'health|medi|hospital').hasMatch(l)) return PolicyType.health;
  if (RegExp(r'\bterm\b').hasMatch(l)) return PolicyType.term;
  if (RegExp(r'\blife\b').hasMatch(l)) return PolicyType.life;
  if (RegExp(r'travel').hasMatch(l)) return PolicyType.travel;
  return PolicyType.other;
}

/// The value after a label on the same line, or on the next one (tables
/// turned into text often put it there): the first one [read] can read.
T? _after<T>(List<String> lines, RegExp label, T? Function(String) read) {
  for (var i = 0; i < lines.length; i++) {
    for (final m in label.allMatches(lines[i])) {
      final rest = lines[i].substring(m.end).replaceFirst(RegExp(r'^[\s:\-–]+'), '');
      final v = rest.trim().isNotEmpty ? read(rest) : (i + 1 < lines.length ? read(lines[i + 1]) : null);
      if (v != null) return v;
    }
  }
  return null;
}

PolicyInfo? readPolicy(MailItem m, KnownSender s) {
  final subject = m.subject;
  // Only mail about a policy of yours: renewal, issue, payment, the policy
  // itself. Not greetings, sign-in codes, tips, fraud warnings or offers.
  if (!RegExp(r'renew|issued|policy (copy|no|number|document|is ready|details)|is ready|premium|payment success|'
          r'due|expir|total cover|sum insured|policy update',
          caseSensitive: false)
      .hasMatch(subject)) {
    return null;
  }
  if (RegExp(r'\b(otp|one.time password|birthday|happy|greetings|fraud|privacy|awareness|tips?|guide|reasons|'
          r'checklist|offer|discount|quote|save up to|buy now|explore plans|one step left|make the payment|'
          r'complete your|service request|we couldn.t reach)\b',
          caseSensitive: false)
      .hasMatch(subject)) {
    return null;
  }
  // The broker's footer (licence "valid till …", registered office) isn't
  // about your policy.
  final lines = '$subject\n${m.text}'
      .split('\n')
      .where((l) => !RegExp(r'licen[cs]e|irdai|registered office|\bcin\b|unsubscribe|copyright|©', caseSensitive: false)
          .hasMatch(l))
      .toList();
  final all = lines.join('\n');
  final number = _after(lines, RegExp(r'policy\s*(?:no\.?|number|#)\s*', caseSensitive: false), (s) {
    final n = RegExp(r'^[A-Z0-9][A-Z0-9/\-]{5,30}', caseSensitive: false).firstMatch(s.trim())?.group(0);
    return n != null && RegExp(r'\d').hasMatch(n) ? n.toUpperCase() : null;
  });
  final info = PolicyInfo(
    insurer: insurerFor(m, s),
    type: _type(all),
    number: number ?? '',
    cover: _after(lines, RegExp(r'sum insured|sum assured|cover(?:age)? amount|total cover', caseSensitive: false), coverIn),
    premium: _after(lines, RegExp(r'(?:total |renewal |net )?premium(?: amount| payable| paid)?', caseSensitive: false), moneyIn),
    renewal: _after(
        lines,
        RegExp(r'\b(?:renewal|due|expiry|expires?|valid till|valid upto|policy end|policy expiry|end)\b\s*(?:date|on)?',
            caseSensitive: false),
        // A renewal before the email was sent is an old one.
        (s) {
          final d = dateIn(s);
          return d != null && d.isAfter(m.date.subtract(const Duration(days: 1))) ? d : null;
        }),
  );
  return info.useful ? info : null;
}
