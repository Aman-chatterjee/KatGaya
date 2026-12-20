/// Reads Indian bank, card and UPI messages (SMS or app notifications) and
/// pulls out the transaction in them. Pure Dart, no I/O, fully tested.
library;

import '../data/models.dart';

enum Direction { debit, credit }

/// A transaction found in one message.
class ParsedTxn {
  const ParsedTxn({
    required this.direction,
    required this.amount,
    required this.method,
    this.last4 = '',
    this.isCard = false,
    this.bank = '',
    this.merchant = '',
    this.ref = '',
    this.balance,
    this.isCardBillPayment = false,
    this.isRefund = false,
    this.available,
    this.titleHint = '',
  });

  final Direction direction;

  /// Paise.
  final int amount;
  final PayMethod method;

  /// Your account or card number's last digits, if the message gives them.
  final String last4;

  /// The account in the message is a credit card.
  final bool isCard;

  /// Bank name from the sender or text, e.g. "HDFC Bank".
  final String bank;

  /// Who was paid or who paid you (shop, person, UPI ID).
  final String merchant;

  /// UPI / UTR / reference number.
  final String ref;

  /// Balance after the transaction, in paise, if the bank reported it.
  final int? balance;

  /// Paying a credit card bill (a transfer, not spending).
  final bool isCardBillPayment;
  final bool isRefund;

  /// Card messages: available credit limit after the transaction (paise).
  final int? available;

  /// A better title than the merchant when we know what it was for,
  /// e.g. "Two-wheeler insurance".
  final String titleHint;

  @override
  String toString() =>
      'ParsedTxn(${direction.name} $amount ${method.name} last4=$last4 '
      'card=$isCard bank=$bank merchant=$merchant ref=$ref bal=$balance '
      'bill=$isCardBillPayment refund=$isRefund)';
}

/// Bank short codes used in SMS sender IDs (e.g. "VM-HDFCBK-S").
const _senderBanks = <String, String>{
  'HDFC': 'HDFC Bank', 'ICICI': 'ICICI Bank', 'SBI': 'SBI', 'AXIS': 'Axis Bank',
  'KOTAK': 'Kotak Bank', 'KMB': 'Kotak Bank', 'PNB': 'PNB', 'BOB': 'Bank of Baroda',
  'BARODA': 'Bank of Baroda', 'YES': 'Yes Bank', 'IDFC': 'IDFC First Bank',
  'INDUS': 'IndusInd Bank', 'CANARA': 'Canara Bank', 'CANBNK': 'Canara Bank',
  'UNION': 'Union Bank', 'UBOI': 'Union Bank', 'IDBI': 'IDBI Bank',
  'FED': 'Federal Bank', 'SCB': 'Standard Chartered', 'SCBANK': 'Standard Chartered',
  'CITI': 'Citibank', 'HSBC': 'HSBC', 'AUBANK': 'AU Bank', 'AUSFB': 'AU Bank',
  'RBL': 'RBL Bank', 'PAYTM': 'Paytm Payments Bank', 'AIRTEL': 'Airtel Payments Bank',
  'INDBNK': 'Indian Bank', 'IOB': 'Indian Overseas Bank', 'CENTRAL': 'Central Bank',
  'BOI': 'Bank of India', 'ONECARD': 'OneCard', 'AMEX': 'American Express',
  'SLICE': 'Slice', 'JUPITER': 'Jupiter', 'FI': 'Fi',
  // Seen on real phones: older SBI IDs, India Post, Suryoday.
  'SCISMS': 'SBI', 'SBMSMS': 'SBI', 'IPBMSG': 'India Post Payments Bank',
  'IPPB': 'India Post Payments Bank', 'DOPBNK': 'India Post', 'SSFBNK': 'Suryoday SFB',
  'SURYOD': 'Suryoday SFB',
};

/// True for business sender IDs like "VM-HDFCBK", false for phone numbers.
bool isBusinessSender(String address) {
  final a = address.replaceAll(RegExp(r'[\s+\-()]'), '');
  if (a.isEmpty) return false;
  return !RegExp(r'^\d+$').hasMatch(a);
}

String bankFromSender(String address) {
  // "VM-HDFCBK-S" -> "HDFCBK"
  final parts = address.toUpperCase().split('-');
  final core = parts.length >= 2 ? parts[1] : parts.first;
  for (final e in _senderBanks.entries) {
    // Short keys only at the start: "FI" is inside many unrelated IDs.
    if (core.startsWith(e.key) || ((e.key.length > 3 || e.key == 'SBI') && core.contains(e.key))) {
      return e.value;
    }
  }
  return '';
}

String _bankFromText(String lower) {
  const names = {
    'hdfc': 'HDFC Bank', 'icici': 'ICICI Bank', 'sbi': 'SBI', 'state bank': 'SBI',
    'axis': 'Axis Bank', 'kotak': 'Kotak Bank', 'yes bank': 'Yes Bank',
    'idfc': 'IDFC First Bank', 'indusind': 'IndusInd Bank', 'canara': 'Canara Bank',
    'union bank': 'Union Bank', 'bank of baroda': 'Bank of Baroda', 'pnb': 'PNB',
    'punjab national': 'PNB', 'federal': 'Federal Bank', 'rbl': 'RBL Bank',
    'au small': 'AU Bank', 'idbi': 'IDBI Bank', 'citi': 'Citibank', 'hsbc': 'HSBC',
  };
  for (final e in names.entries) {
    // Whole words: "cities" or "citizen" is not Citibank.
    final key = e.key == 'citi' ? r'citi(?:bank)?' : RegExp.escape(e.key);
    if (RegExp('\\b$key\\b').hasMatch(lower)) return e.value;
  }
  return '';
}

final _amountRe = RegExp(
    r'(?:rs\.?|inr|₹)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
    caseSensitive: false);

/// Messages that mention money but are not a completed transaction.
/// SBI and some others omit the currency: "debited by 250.0".
final _bareAmountRe = RegExp(
    r'(?:debited|credited)\s+(?:by|for|with)\s+([0-9][0-9,]*(?:\.[0-9]{1,2})?)\b',
    caseSensitive: false);

final _ignoreRe = RegExp(
  r'\botp\b|one[- ]time password|verification code|'
  r'will be (?:debited|deducted|charged)|is due|due (?:on|date|by)|'
  r'minimum (?:amount )?due|total (?:amount )?due|statement (?:for|of|is|generated)|'
  r'\bfailed\b|\bdeclined\b|unsuccessful|could not be|has been reversed|\breversal\b|'
  r'requested (?:money|rs|inr|₹|payment)|collect request|is requesting|has requested|'
  r'pre-?approved|you are eligible|eligible for|apply now|click here|t&c|'
  r'emi of rs .* available|loan of|limit (?:increased|enhanced)|win |offer|'
  // Promises and set-ups, not money moving: "will be credited to your A/c",
  // "mandate set ... has been paused".
  r'will be (?:credited|transferred|refunded)|credited to your \w+ (?:number|mobile)|'
  r'recharge of (?:rs|inr|₹).{0,20}success|\bmandate\b.*\b(?:set|created|registered|paused|'
  r'revoked|cancell?ed|modified)\b|has been (?:paused|revoked)',
  caseSensitive: false,
);

final _debitRe = RegExp(
  r'\b(?:debited|spent|paid|sent|withdrawn|withdrawal|deducted|purchase|'
  r'transferred|txn of|used (?:at|for|on)|charged|dr\.?|done at)\b|'
  r'\bby (?:\w+ )?debit card\b|'
  r'debit(?:ed)? (?:by|for|with)|towards',
  caseSensitive: false,
);

/// A message the rules couldn't read that may still be money moving: it has
/// an amount and talks like a payment, and isn't an OTP, offer, reminder or
/// promise. The on-device model reads these.
bool worthModelReading(String text) {
  final body = text.replaceAll(RegExp(r'\s+'), ' ');
  if (_amountRe.firstMatch(body) == null) return false;
  if (_ignoreRe.hasMatch(body)) return false;
  return RegExp(
    r'\b(?:a/?c|acct|account|card|upi|paid|pay(?:ment)?|transfer(?:red)?|txn|transaction|'
    r'debit|credit|neft|imps|rtgs|withdraw\w*|deposit\w*|sent|received|spent)\b',
    caseSensitive: false,
  ).hasMatch(body);
}

/// The card company confirming your bill payment reached the card.
final _cardBillPaidRe = RegExp(
  r'payment (?:of .{0,25})?(?:has been |is )?received (?:towards|on|for) (?:your )?.{0,20}card|'
  r'received (?:a )?payment .{0,30}card|card .{0,30}payment .{0,10}received|'
  r'thank you for (?:the |your )?payment\b.{0,90}\b(?:credit card|card|cc)\b',
  caseSensitive: false,
);

final _creditRe = RegExp(
  r'\b(?:credited|received|deposited|refund(?:ed)?|cr\.?|added to)\b',
  caseSensitive: false,
);

final _last4Re = RegExp(
  r'\b(?:a/?c|acct|account|card|cc|ac)\s*(?:no\.?|number)?\s*'
  r'(?:ending(?: with| in)?|end(?:ing)?|xx+|x+|\*+|\.+)?\s*[x*.]*\s*([0-9]{3,6})\b',
  caseSensitive: false,
);

String _tail4(String d) => d.length > 4 ? d.substring(d.length - 4) : d;

final _yourRe = RegExp(r'\byour\b[^.]{0,12}$');
final _payeeRe = RegExp(
    r'(?:beneficiary|\bbenef\w*|\bbene\b|\bpayee|favou?r of|'
    r'(?:transferred|transfer|trf|sent|paid|imps|neft|rtgs|upi)\s+to)\b[^.]{0,8}$');
final _toRe = RegExp(r'\b(?:to|towards)\b[^.]{0,8}$');
final _fromRe = RegExp(r'\b(?:from|by)\b[^.]{0,8}$');
final _intoRe = RegExp(r'\b(?:in|into)\b[^.]{0,8}$');
final _debitedAfterRe = RegExp(r'^[^.]{0,14}\bdebited');
final _creditedAfterRe = RegExp(r'^[^.]{0,14}\bcredited');

/// The last digits of *your* account or card in [body], or '' if the only
/// numbers belong to the other party ("transferred to A/c XX5678",
/// "received from A/c ..."). [debit]: money left your account (null for
/// statements and balance messages, where every number is yours).
String ownAccountNumber(String body, {bool? debit}) {
  final lower = body.toLowerCase();
  String? strong, own, neutral;
  for (final m in _last4Re.allMatches(body)) {
    final digits = m.group(1)!;
    final pre = lower.substring(m.start < 30 ? 0 : m.start - 30, m.start);
    final post = lower.substring(m.end, m.end + 20 > lower.length ? lower.length : m.end + 20);
    if (_yourRe.hasMatch(pre)) {
      strong ??= digits;
      continue;
    }
    if (_payeeRe.hasMatch(pre)) continue; // the other party
    // A debit card's number isn't the account's: the bank account is found
    // from the bank instead.
    if (RegExp(r'debit\s*$').hasMatch(pre)) continue;
    if (debit == true) {
      if (_toRe.hasMatch(pre)) continue;
      if (_fromRe.hasMatch(pre) || _debitedAfterRe.hasMatch(post)) {
        own ??= digits;
        continue;
      }
    } else if (debit == false) {
      if (_fromRe.hasMatch(pre)) continue;
      if (_toRe.hasMatch(pre) || _intoRe.hasMatch(pre) || _creditedAfterRe.hasMatch(post)) {
        own ??= digits;
        continue;
      }
    }
    neutral ??= digits;
  }
  return _tail4(strong ?? own ?? neutral ?? '');
}

final _refRe = RegExp(
  r'(?:upi\s*ref(?:erence)?(?:\s*no\.?)?|ref(?:erence)?\s*(?:no\.?|number|id)?|'
  r'utr(?:\s*no\.?)?|rrn|txn\s*(?:id|no\.?)|transaction\s*id|imps\s*ref)'
  r'\s*[:.#-]?\s*([A-Za-z0-9]{6,})',
  caseSensitive: false,
);

final _balanceRe = RegExp(
  r'(?:avl\.?\s*bal(?:ance)?|avail(?:able)?\.?\s+bal(?:ance)?|a/?c\s*bal(?:ance)?|'
  r'(?<!limit\s)\bbal(?:ance)?)'
  // "Avail Bal in A/c xxx321: Rs. 1,234" (SBI mini statement)
  r'(?:\s+(?:in|of|for)\s+(?:your\s+)?a/?c\.?\s*(?:no\.?)?\s*[x*\d]+)?'
  r'\s*(?:is|:|-)?\s*(?:rs\.?|inr|₹)\s*'
  r'(-?[0-9][0-9,]*(?:\.[0-9]{1,2})?)',
  caseSensitive: false,
);

final _vpaRe = RegExp(r'\b([a-z0-9.\-_]{2,}@[a-z][a-z0-9]{1,})\b',
    caseSensitive: false);

/// Text after "to"/"at"/"from"... up to the next keyword.
final _merchantRes = <RegExp>[
  RegExp(r'\b(?:at|@)\s+([A-Za-z0-9][A-Za-z0-9 &.\x27*_/-]{1,40}?)\s*'
      r'(?:on|via|using|ref|txn|\.|,|$)', caseSensitive: false),
  RegExp(r'\b(?:to|towards|trf to|transfer to|paid to)\s+(?:vpa\s+)?'
      r'([A-Za-z0-9][A-Za-z0-9 &.\x27@_-]{1,40}?)\s*'
      r'(?:on|via|ref|upi|using|from|\(|\.|,|$)', caseSensitive: false),
  RegExp(r'\b(?:from|by)\s+(?:vpa\s+)?([A-Za-z0-9][A-Za-z0-9 &.\x27@_-]{1,40}?)\s*'
      r'(?:on|via|ref|upi|to|\(|\.|,|$)', caseSensitive: false),
  RegExp(r'\binfo[:\s]+([A-Za-z0-9][A-Za-z0-9 &.\x27*@/_-]{1,40}?)\s*(?:\.|,|$)',
      caseSensitive: false),
];

const _notMerchant = {
  'policy', 'premium', 'your policy', 'renewal', 'payment', 'bill', 'purchase',
  'your', 'you', 'a', 'ac', 'a/c', 'account', 'acct', 'card', 'the', 'rs', 'inr',
  'upi', 'imps', 'neft', 'rtgs', 'bank', 'self', 'beneficiary', 'mobile', 'vpa',
};

int _paise(String s) {
  final clean = s.replaceAll(',', '');
  final parts = clean.split('.');
  final rupees = int.parse(parts[0]);
  final frac = parts.length > 1 ? parts[1].padRight(2, '0').substring(0, 2) : '00';
  return rupees * 100 + int.parse(frac);
}

bool _isGeneric(String m) => RegExp(
        r'^(?:upi|imps|neft|rtgs|bill ?pay|billdesk|razorpay|payu|cashfree|ccavenue|'
        r'paytm|phonepe|gpay|google pay|bank|policy|premium)$',
        caseSensitive: false)
    .hasMatch(m.trim());

/// "SWIGGY LIMITED" -> "Swiggy Limited"; '' for things that aren't names.
String cleanMerchantName(String m) => _cleanMerchant(m);

String _cleanMerchant(String m) {
  var s = m.trim().replaceAll(RegExp(r'\s+'), ' ');
  s = s.replaceAll(RegExp(r'[.\-_/*]+$'), '').trim();
  final lower = s.toLowerCase();
  if (_notMerchant.contains(lower)) return '';
  if (RegExp(r'^(?:a/?c|acct|account|card)\b', caseSensitive: false).hasMatch(s)) {
    return '';
  }
  if (RegExp(r'^[x*\d\s]+$', caseSensitive: false).hasMatch(s)) return '';
  // "debited by Rs30", "to block UPI".
  if (RegExp(r'^(?:rs\.?|inr|₹)\s*\d|^(?:to )?block\b|^\d{5,}|\bto block\b', caseSensitive: false).hasMatch(s)) return '';
  if (s.length < 2) return '';
  // Title-case shouty names: "SWIGGY LIMITED" -> "Swiggy Limited".
  if (s == s.toUpperCase() && !s.contains('@')) {
    s = s
        .toLowerCase()
        .split(' ')
        .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
        .join(' ');
  }
  return s;
}

/// Finds a transaction in [text]. [sender] is the SMS sender ID or the
/// notifying app's package; it helps name the bank. Returns null for OTPs,
/// promotions, reminders, failed payments and anything that isn't a
/// completed transaction.
ParsedTxn? parseMessage(String text, {String sender = ''}) {
  final body = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (body.isEmpty) return null;
  final lower = body.toLowerCase();

  final amountMatch = _amountRe.firstMatch(body) ?? _bareAmountRe.firstMatch(body);
  if (amountMatch == null) return null;
  if (_ignoreRe.hasMatch(body)) return null;

  final debitAt = _debitRe.firstMatch(body)?.start;
  final creditAt = _creditRe.firstMatch(body)?.start;
  // "Thank you for payment of Rs 1500 for ... Credit Card 1234" says
  // neither debited nor credited, but it's the card being paid off.
  if (debitAt == null && creditAt == null && !_cardBillPaidRe.hasMatch(body)) return null;

  final isRefund = RegExp(r'\brefund', caseSensitive: false).hasMatch(body);
  // Cashback/rewards put into your account or card are money in, never a
  // spend. "You earned cashback on your purchase" alone moves no money.
  final cashback = RegExp(r'cash ?back|reward', caseSensitive: false).hasMatch(body);
  final cashbackIn = cashback &&
      RegExp(r'\b(?:credited|added|received|deposited|reversed to)\b', caseSensitive: false)
          .hasMatch(body);
  if (cashback && !cashbackIn &&
      RegExp(r'\b(?:earned|eligible|win|get|upto|up to)\b', caseSensitive: false).hasMatch(body)) {
    return null;
  }
  final cardBillPaid = _cardBillPaidRe.hasMatch(body);
  final payingCardBill = RegExp(
    r'(?:credit card|cc) (?:bill|payment|dues?)|bill ?desk.{0,20}card|cred\b.{0,20}card|'
    r'towards (?:your )?(?:\w+ )?credit card',
    caseSensitive: false,
  ).hasMatch(body);

  // Which comes first decides: "debited ... credited to X" is a debit.
  Direction direction;
  if (isRefund || cardBillPaid || cashbackIn) {
    direction = Direction.credit;
  } else if (debitAt != null && (creditAt == null || debitAt < creditAt)) {
    direction = Direction.debit;
  } else {
    direction = Direction.credit;
  }

  var amount = _paise(amountMatch.group(1)!);
  if (cashbackIn) {
    final m = RegExp(
            r'(?:cash ?back|reward)s?\s*(?:of|worth|amount)?\s*(?:rs\.?|inr|₹)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)|'
            r'(?:rs\.?|inr|₹)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*(?:as\s*)?(?:cash ?back|reward)',
            caseSensitive: false)
        .firstMatch(body);
    final v = m?.group(1) ?? m?.group(2);
    if (v != null) amount = _paise(v);
  }
  if (amount <= 0) return null;

  final isCard = !(direction == Direction.debit && payingCardBill) &&
      RegExp(r'credit card|\bcc\b|card (?:no|ending|xx|\*)|card\s*x',
              caseSensitive: false)
          .hasMatch(body) &&
      !RegExp(r'debit card', caseSensitive: false).hasMatch(body);

  final PayMethod method;
  if (RegExp(r'\bupi\b|vpa|@[a-z]{2,}\b|gpay|phonepe|paytm',
          caseSensitive: false)
      .hasMatch(body)) {
    method = PayMethod.upi;
  } else if (RegExp(r'\b(?:neft|imps|rtgs|net ?banking|netbanking)\b',
          caseSensitive: false)
      .hasMatch(body)) {
    method = PayMethod.netbanking;
  } else if (RegExp(
          r'\b(?:nach|ecs|ach dr|auto[- ]?debit(?:ed)?|autopay|e-?mandate|mandate|'
          r'standing instruction|si (?:executed|debit)|emi (?:debited|paid|deducted)|cheque|chq)\b',
          caseSensitive: false)
      .hasMatch(body)) {
    method = PayMethod.autodebit;
  } else if (RegExp(r'card|\bpos\b|\batm\b', caseSensitive: false)
      .hasMatch(body)) {
    method = PayMethod.card;
  } else {
    method = PayMethod.netbanking;
  }

  // Your own account, never the other party's.
  final last4 = ownAccountNumber(body, debit: direction == Direction.debit);

  var merchant = '';
  final vpa = _vpaRe.firstMatch(body)?.group(1);
  for (final re in _merchantRes) {
    for (final m in re.allMatches(body)) {
      // "to VPA swiggy@icici SWIGGY": the name after the UPI ID.
      final c = _cleanMerchant(m.group(1)!.replaceFirst(
          RegExp(r'^[a-z0-9.\-_]{2,}@[a-z][a-z0-9]+\s+(?=[a-z])', caseSensitive: false), ''));
      if (c.isNotEmpty) {
        merchant = c;
        break;
      }
    }
    if (merchant.isNotEmpty) break;
  }
  // Billers and insurers named anywhere in the message.
  for (final e in _knownPayees.entries) {
    if (lower.contains(e.key)) {
      if (merchant.isEmpty || merchant.length < 4 || _isGeneric(merchant)) merchant = e.value;
      break;
    }
  }
  if (merchant.isEmpty) {
    final m = RegExp(
            r'\b(?:bil|billpay|bpay|nach|ach|ecs|onl|pos|ecom)[\s*/:\-]+(?:[A-Z]{2,4}[\s*/:\-]+)?'
            r'([A-Za-z][A-Za-z0-9 &.]{2,30}?)(?:[\s*/:\-]+\d|\s*(?:on|ref|\.|,|$))',
            caseSensitive: false)
        .firstMatch(body);
    if (m != null) merchant = _cleanMerchant(m.group(1)!);
  }
  if (merchant.isEmpty && vpa != null) merchant = vpa;
  if (lower.contains('atm') && direction == Direction.debit && merchant.isEmpty) {
    merchant = 'ATM withdrawal';
  }

  final ref = _refRe.firstMatch(body)?.group(1) ?? '';

  int? balance;
  final balMatch = _balanceRe.firstMatch(body);
  if (balMatch != null && !isCard) {
    balance = _paise(balMatch.group(1)!.replaceFirst('-', ''));
    if (balMatch.group(1)!.startsWith('-')) balance = -balance;
  }

  int? available;
  final avl = _availableRe.firstMatch(body);
  if (avl != null) available = _paise(avl.group(1)!);

  var bank = bankFromSender(sender);
  if (bank.isEmpty) bank = _bankFromText(lower);

  return ParsedTxn(
    direction: direction,
    amount: amount,
    method: method,
    last4: last4,
    isCard: isCard,
    bank: bank,
    merchant: merchant,
    ref: ref,
    balance: balance,
    isCardBillPayment: direction == Direction.debit && payingCardBill || cardBillPaid,
    isRefund: isRefund,
    available: isCard ? available : null,
    titleHint: _titleHint(lower),
  );
}

final _availableRe = RegExp(
  r'(?:(?:avl\.?|available|avail\.?)\s*(?:credit\s*)?(?:lmt|limit)|avlb\.?(?:\s*(?:lmt|limit))?)'
  r'\s*(?:is|:|-)?\s*'
  r'(?:rs\.?|inr|₹)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
  caseSensitive: false,
);

/// Insurers and billers, so titles read "ICICI Lombard" not "Bank transfer".
const _knownPayees = <String, String>{
  'icici lombard': 'ICICI Lombard', 'lombard': 'ICICI Lombard',
  'hdfc ergo': 'HDFC ERGO', 'bajaj allianz': 'Bajaj Allianz', 'bajaj general': 'Bajaj Allianz',
  'tata aig': 'Tata AIG', 'acko': 'ACKO', 'go digit': 'Digit Insurance',
  'digit insurance': 'Digit Insurance', 'new india': 'New India Assurance',
  'united india': 'United India Insurance', 'oriental insurance': 'Oriental Insurance',
  'national insurance': 'National Insurance', 'reliance general': 'Reliance General',
  'sbi general': 'SBI General', 'iffco tokio': 'IFFCO Tokio', 'star health': 'Star Health',
  'niva bupa': 'Niva Bupa', 'care health': 'Care Health', 'policybazaar': 'Policybazaar',
  'royal sundaram': 'Royal Sundaram', 'kotak general': 'Kotak General', 'zuno': 'Zuno',
  'lic of india': 'LIC', 'life insurance corp': 'LIC', 'max life': 'Max Life',
  'hdfc life': 'HDFC Life', 'icici pru': 'ICICI Prudential', 'sbi life': 'SBI Life',
  'bescom': 'BESCOM', 'tata power': 'Tata Power',
  'adani electricity': 'Adani Electricity', 'mahanagar gas': 'Mahanagar Gas',
  'indane': 'Indane Gas', 'bharat gas': 'Bharat Gas', 'fastag': 'FASTag',
};

/// A bank's own fee ("renewal of premium account subscription charges",
/// "debit card annual fee"): not an insurance premium.
bool isBankCharge(String lower) => RegExp(
        r'premium account|subscription charge|service charge|annual (?:fee|charge|maintenance)|'
        r'\bamc\b|account maintenance|maintenance charge|sms charge|card (?:annual )?fee|'
        r'debit card (?:annual|renewal)|issuance charge|charges? for')
    .hasMatch(lower);

String _titleHint(String lower) {
  final insurance = RegExp(r'insurance|policy|premium|insurer|lombard|ergo|assurance')
      .hasMatch(lower);
  if (!insurance || isBankCharge(lower)) return '';
  if (RegExp(r'two[- ]?wheeler|\bbike\b|\b2w\b|motorcycle|scooter').hasMatch(lower)) {
    return 'Two-wheeler insurance';
  }
  if (RegExp(r'\bcar\b|private car|four[- ]?wheeler|\b4w\b').hasMatch(lower)) {
    return 'Car insurance';
  }
  if (lower.contains('motor')) return 'Motor insurance';
  if (RegExp(r'health|mediclaim|medical').hasMatch(lower)) return 'Health insurance';
  if (RegExp(r'\bterm\b|\blife\b').hasMatch(lower)) return 'Life insurance';
  if (lower.contains('travel')) return 'Travel insurance';
  return 'Insurance premium';
}

/// One line of a bank mini statement.
class StatementLine {
  const StatementLine(this.date, this.amount, this.direction);
  final DateTime date;
  final int amount;
  final Direction direction;
}

class ParsedStatement {
  const ParsedStatement(
      {required this.lines, this.balance, this.last4 = '', this.bank = ''});
  final List<StatementLine> lines;

  /// Closing balance (paise), if given.
  final int? balance;
  final String last4;
  final String bank;
}

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

final _stmtLineRe = RegExp(
  r'(\d{1,2})[-/ ]?([A-Za-z]{3}|\d{1,2})(?:[-/ ]?(\d{2,4}))?\s*[:,\-]?\s*'
  r'(?:(CR|DR|Cr|Dr|cr|dr|Credit|Debit|CREDIT|DEBIT|credit|debit)\.?\s*(?:of\s*)?(?:rs\.?|inr|₹)?\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)'
  r'|(?:rs\.?|inr|₹)?\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*\(?(CR|DR|Cr|Dr|cr|dr|Credit|Debit|CREDIT|DEBIT|credit|debit)\b\)?)',
);

/// Reads a mini statement ("last 5 transactions") into its lines and the
/// closing balance. Returns null if [text] is not a statement.
ParsedStatement? parseStatement(String text, {String sender = '', DateTime? received}) {
  final body = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final lower = body.toLowerCase();
  final looksLike = RegExp(
          r'mini ?statement|last (?:\d+|five|5|ten) (?:txns?|transactions)|recent transactions')
      .hasMatch(lower);
  final now = received ?? DateTime.now();
  final lines = <StatementLine>[];
  for (final m in _stmtLineRe.allMatches(body)) {
    final day = int.parse(m.group(1)!);
    final mon = m.group(2)!;
    final month = int.tryParse(mon) ?? _months[mon.toLowerCase()];
    if (month == null || month < 1 || month > 12 || day < 1 || day > 31) continue;
    var year = now.year;
    final y = m.group(3);
    if (y != null) {
      year = int.parse(y);
      if (year < 100) year += 2000;
    }
    var date = DateTime(year, month, day, 12);
    if (y == null && date.isAfter(now.add(const Duration(days: 1)))) {
      date = DateTime(year - 1, month, day, 12);
    }
    final dir = (m.group(4) ?? m.group(7))!.toLowerCase().startsWith('c')
        ? Direction.credit
        : Direction.debit;
    final amt = _paise((m.group(5) ?? m.group(6))!);
    if (amt <= 0) continue;
    lines.add(StatementLine(date, amt, dir));
  }
  if (lines.isEmpty || (!looksLike && lines.length < 2)) return null;
  int? balance;
  final b = _balanceRe.firstMatch(body) ??
      RegExp(r'\bbal(?:ance)?\.?\s*(?:is|:|-)?\s*(?:rs\.?|inr|₹)?\s*(-?[0-9][0-9,]*(?:\.[0-9]{1,2})?)',
              caseSensitive: false)
          .firstMatch(body);
  if (b != null) {
    final raw = b.group(1)!;
    balance = _paise(raw.replaceFirst('-', ''));
    if (raw.startsWith('-')) balance = -balance;
  }
  final last4Raw = _last4Re.firstMatch(body)?.group(1) ?? '';
  var bank = bankFromSender(sender);
  if (bank.isEmpty) bank = _bankFromText(lower);
  return ParsedStatement(
    lines: lines,
    balance: balance,
    last4: last4Raw.length > 4 ? last4Raw.substring(last4Raw.length - 4) : last4Raw,
    bank: bank,
  );
}

/// Built-in merchant → category guesses. Learned rules take priority.
const merchantCategoryHints = <String, String>{
  'swiggy': 'food', 'zomato': 'food', 'dominos': 'food', 'domino': 'food',
  'mcdonald': 'food', 'kfc': 'food', 'pizza': 'food', 'starbucks': 'food',
  'cafe': 'food', 'restaurant': 'food', 'eatclub': 'food', 'box8': 'food',
  'blinkit': 'groceries', 'zepto': 'groceries', 'bigbasket': 'groceries',
  'instamart': 'groceries', 'dmart': 'groceries', 'jiomart': 'groceries',
  'grofers': 'groceries', 'more retail': 'groceries', 'reliance fresh': 'groceries',
  'uber': 'transport', 'ola': 'transport', 'rapido': 'transport', 'metro': 'transport',
  'irctc': 'travel', 'redbus': 'travel', 'makemytrip': 'travel', 'goibibo': 'travel',
  'indigo': 'travel', 'air india': 'travel', 'cleartrip': 'travel', 'ixigo': 'travel',
  'oyo': 'travel', 'fastag': 'transport',
  'petrol': 'fuel', 'fuel': 'fuel', 'hpcl': 'fuel', 'bpcl': 'fuel', 'iocl': 'fuel',
  'indian oil': 'fuel', 'shell': 'fuel',
  'amazon': 'shopping', 'flipkart': 'shopping', 'myntra': 'shopping', 'ajio': 'shopping',
  'meesho': 'shopping', 'nykaa': 'personal', 'tata cliq': 'shopping', 'croma': 'shopping',
  'decathlon': 'shopping', 'ikea': 'shopping',
  'airtel': 'bills', 'jio': 'bills', 'vodafone': 'bills', 'vi ': 'bills', 'bsnl': 'bills',
  'electricity': 'bills', 'bescom': 'bills', 'tata power': 'bills', 'adani': 'bills',
  'gas': 'bills', 'broadband': 'bills', 'act fibernet': 'bills', 'recharge': 'bills',
  'netflix': 'subscriptions', 'spotify': 'subscriptions', 'hotstar': 'subscriptions',
  'prime video': 'subscriptions', 'youtube': 'subscriptions', 'apple': 'subscriptions',
  'google play': 'subscriptions', 'sonyliv': 'subscriptions', 'zee5': 'subscriptions',
  'bookmyshow': 'entertainment', 'pvr': 'entertainment', 'inox': 'entertainment',
  'apollo': 'health', 'pharmeasy': 'health', 'netmeds': 'health', '1mg': 'health',
  'pharmacy': 'health', 'hospital': 'health', 'medical': 'health', 'clinic': 'health',
  'lic': 'insurance', 'policybazaar': 'insurance', 'insurance': 'insurance',
  'acko': 'insurance', 'digit': 'insurance',
  'emi': 'emi', 'loan': 'emi', 'bajaj finserv': 'emi', 'home credit': 'emi',
  'rent': 'rent', 'nobroker': 'rent',
  'salary': 'salary', 'sal ': 'salary', 'interest': 'interest', 'int.pd': 'interest',
  'cashback': 'cashback', 'reward': 'cashback',
  'stable money': 'investment', 'stablemoney': 'investment', 'groww': 'investment',
  'zerodha': 'investment', 'upstox': 'investment', 'kuvera': 'investment',
  'smallcase': 'investment', 'indmoney': 'investment', 'paytm money': 'investment',
  'mutual fund': 'investment', 'sip ': 'investment', 'ppf': 'investment',
  'recurring deposit': 'investment', 'rd instal': 'investment',
  'fixed deposit': 'investment', 'fd booked': 'investment', 'nps ': 'investment',
  'bse star': 'investment', 'nse clearing': 'investment', 'iccl': 'investment',
  'icicisecurities': 'investment', 'icici securities': 'investment', 'icicidirect': 'investment',
  'angel one': 'investment', 'angelone': 'investment', 'dhan': 'investment',
};

/// "Rs 250 spent on Stable Money Suryoday SFB CC 1234": a card spend. The
/// card's brand is not where the money went.
bool looksLikeCardSpend(String text) =>
    RegExp(r'spent on .{0,40}\b(?:cc|credit card)\b', caseSensitive: false).hasMatch(text);

final _investPhrase = RegExp(
    r'mutual fund|sip |ppf|recurring deposit|rd instal|fixed deposit|fd booked|nps ');

/// The payee or the message really points at an investment. Used to check
/// the on-device AI, which takes "Download YONO" for one.
bool looksLikeInvestment(String merchant, String text) =>
    guessCategory(merchant, text, Direction.debit) == 'investment' ||
    _investPhrase.hasMatch(merchant.toLowerCase());

/// Guesses a category id for a merchant/message; null when unsure.
String? guessCategory(String merchant, String text, Direction direction,
    {bool isRefund = false}) {
  if (direction == Direction.credit) {
    final l = '${merchant.toLowerCase()} ${text.toLowerCase()}';
    if (l.contains('cashback') || l.contains('cash back')) return 'cashback';
    if (isRefund) return 'refund';
    if (l.contains('salary') || l.contains(' sal ')) return 'salary';
    if (l.contains('interest') || l.contains('int.pd')) return 'interest';
    if (l.contains('cashback') || l.contains('reward')) return 'cashback';
    return 'other_income';
  }
  final m = merchant.toLowerCase();
  final cardSpend = looksLikeCardSpend(text);
  for (final e in merchantCategoryHints.entries) {
    if (cardSpend && e.value == 'investment') continue;
    if (m.contains(e.key)) return e.value;
  }
  final l = text.toLowerCase();
  if (l.contains('atm')) return 'other_expense';
  for (final e in merchantCategoryHints.entries) {
    if (e.value == 'salary' || e.value == 'interest' || e.value == 'cashback') continue;
    // Investment apps only as the payee: "Stable Money" is also the name of
    // a credit card, and spending on it isn't investing.
    if (e.value == 'investment' && !_investPhrase.hasMatch(e.key)) continue;
    if (e.key.length >= 4 && l.contains(e.key)) return e.value;
  }
  return null;
}

/// Normalised merchant used as the key for learned category rules.
String merchantKey(String merchant) => merchant
    .toLowerCase()
    .replaceAll(RegExp(r'@.*$'), '')
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .replaceAll(RegExp(r'\b(?:pvt|ltd|limited|private|india|technologies|payments?)\b'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();


/// A message that only tells the balance ("Your A/c XX1234 has an available
/// balance of INR 51,000.00 as on 19-12-26"), with no money moving.
class BalanceReport {
  const BalanceReport({required this.balance, this.last4 = '', this.bank = ''});

  /// Paise (negative when overdrawn).
  final int balance;
  final String last4;
  final String bank;
}

final _balanceOnlyRe = RegExp(
  r'\b(?:bal(?:ance)?|bal\.)\b.{0,60}?(?:rs\.?|inr|₹)\s*(-?[0-9][0-9,]*(?:\.[0-9]{1,2})?)',
  caseSensitive: false,
);

final _movedRe = RegExp(
  r'\b(?:debited|credited|debit(?:ed)? by|credit(?:ed)? by|spent|paid|withdrawn|'
  r'withdrawal|sent|received|transferred|deposited|purchase|txn of|transaction of)\b|'
  r'\b(?:dr|cr)\b\.?\s*(?:rs|inr|₹)',
  caseSensitive: false,
);

final _notBalanceRe = RegExp(
  r'minimum|maintain|average|\bamb\b|\bmab\b|charges?|penalty|shortfall|'
  r'insufficient|low balance|\botp\b|limit|reward|points|loan|offer',
  caseSensitive: false,
);

/// Reads a balance-only message; null if money moved in it or it isn't one.
BalanceReport? parseBalanceReport(String text, {String sender = ''}) {
  final body = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (_movedRe.hasMatch(body) || _notBalanceRe.hasMatch(body)) return null;
  if (!RegExp(r'a/?c|acct|account', caseSensitive: false).hasMatch(body)) return null;
  final m = _balanceOnlyRe.firstMatch(body);
  if (m == null) return null;
  final raw = m.group(1)!;
  var paise = _paise(raw.replaceFirst('-', ''));
  if (raw.startsWith('-')) paise = -paise;
  final acct = RegExp(r'(?:a/?c|acct|account)\s*(?:no\.?|number)?\s*[:.\-]?\s*[x*]*\s*(\d{3,6})',
          caseSensitive: false)
      .firstMatch(body);
  final digits = acct?.group(1) ?? '';
  return BalanceReport(
    balance: paise,
    last4: digits.length > 4 ? digits.substring(digits.length - 4) : digits,
    bank: bankFromSender(sender),
  );
}

