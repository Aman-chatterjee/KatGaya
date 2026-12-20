/// Who KatGaya reads mail from. Nothing else in the mailbox is fetched.
library;

enum SenderKind { bank, shop, insurance, invest }

class KnownSender {
  const KnownSender(this.domain, this.kind, [this.bankKey = '']);

  /// Matches this domain and its subdomains ("alerts.hdfcbank.net").
  final String domain;
  final SenderKind kind;

  /// For banks: the same short name their SMS IDs use ("HDFC"), so bank
  /// mail is read exactly like bank SMS.
  final String bankKey;
}

const knownSenders = <KnownSender>[
  // Banks and cards.
  KnownSender('hdfcbank.net', SenderKind.bank, 'HDFC'),
  KnownSender('hdfcbank.com', SenderKind.bank, 'HDFC'),
  KnownSender('hdfcbank.bank.in', SenderKind.bank, 'HDFC'),
  KnownSender('icicibank.com', SenderKind.bank, 'ICICI'),
  KnownSender('icici.bank.in', SenderKind.bank, 'ICICI'),
  KnownSender('sbi.co.in', SenderKind.bank, 'SBI'),
  KnownSender('sbi.bank.in', SenderKind.bank, 'SBI'),
  KnownSender('sbicard.com', SenderKind.bank, 'SBI'),
  KnownSender('axisbank.com', SenderKind.bank, 'AXIS'),
  KnownSender('axis.bank.in', SenderKind.bank, 'AXIS'),
  KnownSender('kotak.com', SenderKind.bank, 'KOTAK'),
  KnownSender('kotak.bank.in', SenderKind.bank, 'KOTAK'),
  KnownSender('yesbank.in', SenderKind.bank, 'YES'),
  KnownSender('idfcfirstbank.com', SenderKind.bank, 'IDFC'),
  KnownSender('indusind.com', SenderKind.bank, 'INDUS'),
  KnownSender('pnb.co.in', SenderKind.bank, 'PNB'),
  KnownSender('pnb.bank.in', SenderKind.bank, 'PNB'),
  KnownSender('bankofbaroda.com', SenderKind.bank, 'BARODA'),
  KnownSender('bankofbaroda.co.in', SenderKind.bank, 'BARODA'),
  KnownSender('canarabank.com', SenderKind.bank, 'CANARA'),
  KnownSender('unionbankofindia.co.in', SenderKind.bank, 'UNION'),
  KnownSender('idbibank.co.in', SenderKind.bank, 'IDBI'),
  KnownSender('federalbank.co.in', SenderKind.bank, 'FED'),
  KnownSender('rblbank.com', SenderKind.bank, 'RBL'),
  KnownSender('aubank.in', SenderKind.bank, 'AUBANK'),
  KnownSender('sc.com', SenderKind.bank, 'SCB'),
  KnownSender('hsbc.co.in', SenderKind.bank, 'HSBC'),
  KnownSender('americanexpress.com', SenderKind.bank, 'AMEX'),
  KnownSender('ippbonline.in', SenderKind.bank, 'IPPB'),
  KnownSender('ippbonline.com', SenderKind.bank, 'IPPB'),
  KnownSender('indiapost.gov.in', SenderKind.bank, 'DOPBNK'),
  KnownSender('getonecard.app', SenderKind.bank, 'ONECARD'),
  KnownSender('suryodaybank.com', SenderKind.bank, 'SURYOD'),
  KnownSender('utkarsh.bank', SenderKind.bank, 'UTKSFB'),
  // Shopping and food: they tell what was bought.
  KnownSender('amazon.in', SenderKind.shop),
  KnownSender('flipkart.com', SenderKind.shop),
  KnownSender('myntra.com', SenderKind.shop),
  KnownSender('swiggy.in', SenderKind.shop),
  KnownSender('zomato.com', SenderKind.shop),
  KnownSender('bigbasket.com', SenderKind.shop),
  KnownSender('blinkit.com', SenderKind.shop),
  KnownSender('zeptonow.com', SenderKind.shop),
  KnownSender('jiomart.com', SenderKind.shop),
  KnownSender('nykaa.com', SenderKind.shop),
  KnownSender('ajio.com', SenderKind.shop),
  KnownSender('meesho.com', SenderKind.shop),
  KnownSender('tatacliq.com', SenderKind.shop),
  KnownSender('croma.com', SenderKind.shop),
  // Insurance.
  KnownSender('policybazaar.com', SenderKind.insurance),
  KnownSender('adityabirlacapital.com', SenderKind.insurance),
  KnownSender('adityabirlahealth.com', SenderKind.insurance),
  KnownSender('icicilombard.com', SenderKind.insurance),
  KnownSender('hdfcergo.com', SenderKind.insurance),
  KnownSender('starhealth.in', SenderKind.insurance),
  KnownSender('careinsurance.com', SenderKind.insurance),
  KnownSender('nivabupa.com', SenderKind.insurance),
  KnownSender('godigit.com', SenderKind.insurance),
  KnownSender('acko.com', SenderKind.insurance),
  KnownSender('licindia.in', SenderKind.insurance),
  KnownSender('bajajallianz.co.in', SenderKind.insurance),
  KnownSender('bajajgeneral.com', SenderKind.insurance),
  KnownSender('tataaig.com', SenderKind.insurance),
  KnownSender('sbigeneral.in', SenderKind.insurance),
  KnownSender('maxlifeinsurance.com', SenderKind.insurance),
  KnownSender('axismaxlife.com', SenderKind.insurance),
  KnownSender('hdfclife.com', SenderKind.insurance),
  KnownSender('iciciprulife.com', SenderKind.insurance),
  KnownSender('reliancegeneral.co.in', SenderKind.insurance),
  KnownSender('newindia.co.in', SenderKind.insurance),
  KnownSender('kotakgeneral.com', SenderKind.insurance),
  KnownSender('royalsundaram.in', SenderKind.insurance),
  KnownSender('chola.murugappa.com', SenderKind.insurance),
  KnownSender('herofincorp.com', SenderKind.insurance),
  KnownSender('heroinsurance.com', SenderKind.insurance),
  // Investments (kept for the polish phase: statements, NAVs).
  KnownSender('camsonline.com', SenderKind.invest),
  KnownSender('kfintech.com', SenderKind.invest),
  KnownSender('nsdl.co.in', SenderKind.invest),
  KnownSender('cdslindia.com', SenderKind.invest),
  // FD booking apps: "your fixed deposit ... is created".
  KnownSender('stablemoney.in', SenderKind.invest),
];

/// The sender this address belongs to, or null if KatGaya doesn't read it.
KnownSender? senderFor(String address, {List<String> extra = const []}) {
  final at = address.lastIndexOf('@');
  final domain = (at < 0 ? address : address.substring(at + 1)).toLowerCase().trim();
  bool under(String d) => domain == d || domain.endsWith('.$d');
  for (final s in knownSenders) {
    if (under(s.domain)) return s;
  }
  for (final e in extra) {
    final d = e.trim().toLowerCase().replaceFirst(RegExp(r'^.*@'), '');
    if (d.contains('.') && under(d)) return KnownSender(d, SenderKind.bank);
  }
  return null;
}

/// Gmail search for the senders of [kinds] after [since]
/// ("from:(hdfcbank.net OR sbi.co.in) after:2026/09/20 -category:promotions").
String gmailQuery(Iterable<SenderKind> kinds, DateTime since, {List<String> extra = const []}) {
  final domains = [
    for (final s in knownSenders)
      if (kinds.contains(s.kind)) s.domain,
    if (kinds.contains(SenderKind.bank))
      for (final e in extra)
        if (e.trim().contains('.')) e.trim().toLowerCase().replaceFirst(RegExp(r'^.*@'), ''),
  ];
  final d = '${since.year}/${since.month.toString().padLeft(2, '0')}/${since.day.toString().padLeft(2, '0')}';
  return 'from:(${domains.join(' OR ')}) after:$d -category:promotions';
}
