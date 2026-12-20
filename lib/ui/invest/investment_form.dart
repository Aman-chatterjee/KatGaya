import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/money.dart';
import '../../data/models.dart';
import '../../invest/investment.dart';
import '../../invest/portfolio.dart';
import '../scopes.dart';
import '../widgets/dialogs.dart';
import '../widgets/hiding_scaffold.dart';

/// Adds an investment, or fills in / edits the details of one (an RD found
/// in your messages, say).
class InvestmentForm extends StatefulWidget {
  const InvestmentForm({super.key, this.account, this.rdGuess, this.type});

  /// Null: a new investment.
  final Account? account;

  /// A new one of this kind (from the Add investment choices).
  final InvestType? type;

  /// Suggested from the balances reported so far.
  final ({int installment, DateTime start})? rdGuess;

  @override
  State<InvestmentForm> createState() => _InvestmentFormState();
}

class _InvestmentFormState extends State<InvestmentForm> {
  final _form = GlobalKey<FormState>();
  final _date = DateFormat('d MMM yyyy');
  late final TextEditingController _name;
  late final TextEditingController _institution;
  late final TextEditingController _last4;
  late final TextEditingController _rate;
  late final TextEditingController _installment;
  late final TextEditingController _putIn;
  late final TextEditingController _value;
  late final String _valueAtStart;

  /// What KatGaya works out for an existing investment right now.
  Valuation? _figure;

  late InvestType _type;
  late final bool _picksType;
  DateTime? _start;
  DateTime? _maturity;
  bool _maturityTouched = false;

  /// Whether the balance typed in includes interest (null: the type's usual).
  bool? _withInterest;
  bool get _includesInterest => _withInterest ?? _type != InvestType.rd;
  bool get _asksInterest => _type == InvestType.rd || _type == InvestType.fd;

  bool get _editing => widget.account != null;

  @override
  void initState() {
    super.initState();
    final repo = RepoScope.read(context);
    final a = widget.account;
    final d = a == null ? null : repo.investment(a.id);
    final g = widget.rdGuess;
    _type = d?.type ?? widget.type ?? (g != null ? InvestType.rd : InvestType.fd);
    // Only an investment whose kind isn't settled yet gets to pick it.
    _picksType = a != null && d == null;
    _name = TextEditingController(text: a?.name ?? '');
    _institution = TextEditingController(text: a?.institution ?? '');
    _last4 = TextEditingController(text: a?.last4 ?? '');
    final rate = d?.rate ?? _type.defaultRate;
    _rate = TextEditingController(text: rate == null ? '' : _trim(rate));
    final inst = d?.installment ?? g?.installment;
    _installment = TextEditingController(text: inst == null ? '' : rupeesForInput(inst));
    _putIn = TextEditingController();
    _value = TextEditingController(text: d?.value == null ? '' : rupeesForInput(d!.value!));
    _valueAtStart = _value.text;
    _withInterest = d?.valueWithInterest;
    if (a != null) {
      _figure = Portfolio.of(repo).holdings.where((h) => h.account.id == a.id).firstOrNull?.valuation;
    }
    _start = d?.start ?? g?.start;
    _maturity = d?.maturity;
    _maturityTouched = d?.maturity != null;
    if (_maturity == null) _suggestMaturity();
  }

  @override
  void dispose() {
    for (final c in [_name, _institution, _last4, _rate, _installment, _putIn, _value]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _trim(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';

  void _suggestMaturity() {
    if (_maturityTouched || _start == null || !_type.matures) return;
    final s = _start!;
    _maturity = switch (_type) {
      InvestType.ppf => ppfMaturity(s),
      _ when _type.defaultYears != null => DateTime(s.year + _type.defaultYears!, s.month, s.day),
      _ => _maturity,
    };
  }

  void _setType(InvestType t) {
    setState(() {
      final oldDefault = _type.defaultRate;
      if (_rate.text.isEmpty || (oldDefault != null && _rate.text == _trim(oldDefault))) {
        _rate.text = t.defaultRate == null ? '' : _trim(t.defaultRate!);
      }
      _type = t;
      if (!_type.matures) _maturity = null;
      _suggestMaturity();
    });
  }

  Future<void> _pick(bool start) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: (start ? _start : _maturity) ?? now,
      firstDate: DateTime(1980),
      lastDate: DateTime(now.year + 40),
    );
    if (d == null) return;
    setState(() {
      if (start) {
        _start = d;
        _suggestMaturity();
      } else {
        _maturity = d;
        _maturityTouched = true;
      }
    });
  }

  String? _money(String? v, {bool required = false}) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return required ? 'Enter an amount' : null;
    return parseRupees(t) == null ? 'Enter an amount' : null;
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final repo = RepoScope.read(context);
    final name = _name.text.trim().isEmpty
        ? [_type.label, _institution.text.trim()].where((s) => s.isNotEmpty).join(' · ')
        : _name.text.trim();
    final account = (widget.account ??
            Account(
              id: const Uuid().v4(),
              kind: AccountKind.bank,
              name: name,
              createdAt: DateTime.now(),
            ))
        .copyWith(
      name: name,
      institution: _institution.text.trim(),
      last4: _last4.text.trim(),
      openingBalance: _editing ? null : parseRupees(_putIn.text) ?? 0,
    );
    final old = _editing ? repo.investment(account.id) : null;
    final valueChanged = _value.text.trim() != _valueAtStart.trim();
    final value = _value.text.trim().isEmpty ? null : parseRupees(_value.text);
    repo.batch(() {
      repo.saveAccount(account);
      repo.saveInvestment(Investment(
        accountId: account.id,
        type: _type,
        rate: double.tryParse(_rate.text.trim()),
        start: _start,
        maturity: _type.matures ? _maturity : null,
        installment: parseRupees(_installment.text),
        value: value,
        // A newly entered value is "the value today".
        valueAt: value == null ? null : (valueChanged ? DateTime.now() : old?.valueAt ?? DateTime.now()),
        valueWithInterest: _asksInterest ? _withInterest : null,
      ));
    });
    Navigator.of(context).pop();
  }

  Future<void> _remove() async {
    final repo = RepoScope.read(context);
    final a = widget.account!;
    final used = repo.accountHasTransactions(a.id);
    final ok = await showKatDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(used ? 'Archive ${a.name}?' : 'Delete ${a.name}?'),
        content: Text(used
            ? 'It has payments, so it will be hidden and left out of your totals, '
                'but its history stays.'
            : 'It will be removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(used ? 'Archive' : 'Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    repo.removeAccount(a.id);
    Navigator.of(context)
      ..pop()
      ..maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final amountFormat = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    final t = _type;
    // What each kind asks for.
    final deposit = t == InvestType.fd || t == InvestType.rd || t == InvestType.ppf;
    final market = t == InvestType.mutualFund || t == InvestType.gold || t == InvestType.stocks ||
        t == InvestType.nps || t == InvestType.sgb || t == InvestType.other;
    final (nameLabel, nameHint) = switch (t) {
      InvestType.mutualFund => ('Fund name', 'e.g. Parag Parikh Flexi Cap'),
      InvestType.bond => ('Bond', 'e.g. NHAI 2031, or Wint bonds'),
      InvestType.gold => ('Name (optional)', 'e.g. Digital gold, gold coins'),
      InvestType.stocks => ('Name (optional)', 'e.g. Zerodha shares'),
      InvestType.epf => ('Name', 'e.g. EPF'),
      InvestType.other => ('Name', 'e.g. NPS, chit fund, P2P lending'),
      _ => ('Name (optional)', 'e.g. ${t.label} at SBI'),
    };
    final (heldLabel, heldHint) = switch (t) {
      InvestType.fd || InvestType.rd => ('Bank', 'e.g. SBI, Utkarsh SFB'),
      InvestType.ppf => ('Bank or post office', 'e.g. SBI, India Post'),
      InvestType.stocks => ('Broker', 'e.g. Zerodha, Dhan, Upstox'),
      InvestType.epf => (null, null),
      _ => ('Bought through (optional)', switch (t) {
          InvestType.mutualFund => 'e.g. Groww, Kuvera, the fund house',
          InvestType.gold => 'e.g. Jar, PhonePe, a jeweller',
          _ => 'e.g. Wint Wealth, your bank',
        }),
    };
    final putInLabel = switch (t) {
      InvestType.fd => 'Amount deposited',
      InvestType.rd => 'Deposited so far',
      InvestType.ppf => 'Put in so far',
      InvestType.bond => 'Amount invested',
      _ => 'Invested so far',
    };
    final installmentLabel = switch (t) {
      InvestType.rd => 'Monthly installment',
      InvestType.ppf || InvestType.nps => 'Usual yearly amount (optional)',
      InvestType.mutualFund => 'Monthly SIP (optional)',
      _ => null,
    };
    final asksRate = t.calculated || t == InvestType.sgb;
    final asksStart = t != InvestType.stocks && t != InvestType.epf;
    final title = _editing
        ? (_picksType ? 'Investment details' : '${t.label} details')
        : switch (t) {
            InvestType.fd => 'New fixed deposit',
            InvestType.rd => 'New recurring deposit',
            InvestType.ppf => 'New PPF account',
            InvestType.mutualFund => 'New mutual fund',
            InvestType.bond => 'New bond',
            InvestType.gold => 'New gold',
            InvestType.stocks => 'Stocks in another app',
            InvestType.other => 'New investment',
            _ => 'New ${t.label}',
          };
    final typeChoices = {...InvestType.entered, InvestType.stocks, t}.toList();

    return HidingAppBarScaffold(
      pinned: true,
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (_editing)
            IconButton(
              tooltip: 'Delete or archive',
              onPressed: _remove,
              icon: const Icon(Icons.delete_outline),
            ),
          SaveAction(onPressed: _save, tooltip: _editing ? 'Save details' : 'Add investment'),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.rdGuess != null && _editing) ...[
              Card(
                color: theme.colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Looks like an RD of ${formatMoney(widget.rdGuess!.installment)} a month '
                    'since ${DateFormat('MMM yyyy').format(widget.rdGuess!.start)}. '
                    'Check the rate and dates, then save.',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSecondaryContainer),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (_picksType) ...[
              DropdownButtonFormField<InvestType>(
                isExpanded: true,
                initialValue: t,
                decoration: const InputDecoration(labelText: 'What is it?'),
                items: [
                  for (final x in typeChoices)
                    DropdownMenuItem(value: x, child: Text(x.longLabel, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (x) => x == null ? null : _setType(x),
              ),
              const SizedBox(height: 16),
            ],
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: nameLabel, hintText: nameHint),
              validator: (v) =>
                  (t == InvestType.mutualFund || t == InvestType.bond || t == InvestType.other) &&
                          (v ?? '').trim().isEmpty
                  ? 'Enter its name'
                  : null,
            ),
            if (heldLabel != null) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _institution,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(labelText: heldLabel, hintText: heldHint),
              ),
            ],
            if (!_editing && t != InvestType.epf) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _putIn,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: amountFormat,
                decoration: InputDecoration(
                  labelText: putInLabel,
                  prefixText: '₹ ',
                  helperText: t == InvestType.fd
                      ? null
                      : 'Until today. Later payments are added from your messages, or when you link them.',
                  helperMaxLines: 3,
                ),
                validator: (v) => _money(v, required: t == InvestType.fd || t == InvestType.bond),
              ),
            ],
            if (installmentLabel != null) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _installment,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: amountFormat,
                decoration: InputDecoration(labelText: installmentLabel, prefixText: '₹ '),
                validator: (v) => _money(v, required: t == InvestType.rd),
              ),
            ],
            if (asksRate) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _rate,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                decoration: InputDecoration(
                  labelText: t == InvestType.bond || t == InvestType.sgb ? 'Interest paid out each year' : 'Interest rate',
                  suffixText: '% a year',
                  helperText: t == InvestType.ppf || t == InvestType.epf ? 'Set by the government each quarter' : null,
                ),
                validator: (v) => (v ?? '').trim().isNotEmpty && double.tryParse(v!.trim()) == null
                    ? 'Enter a number, like 7.1'
                    : null,
              ),
            ],
            if (asksStart) ...[
              const SizedBox(height: 16),
              _DateField(
                label: switch (t) {
                  InvestType.fd || InvestType.rd || InvestType.ppf => 'Opened on',
                  InvestType.gold || InvestType.bond => 'Bought on',
                  _ => 'Started on',
                },
                value: _start == null ? null : _date.format(_start!),
                onTap: () => _pick(true),
              ),
            ],
            if (t.matures) ...[
              const SizedBox(height: 16),
              _DateField(
                label: 'Matures on',
                value: _maturity == null ? null : _date.format(_maturity!),
                onTap: () => _pick(false),
              ),
              if (t == InvestType.ppf)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                  child: Text('15 years from the end of the year you opened it.', style: muted),
                ),
            ],
            if (t == InvestType.fd || t == InvestType.rd) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _last4,
                keyboardType: TextInputType.number,
                maxLength: 4,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Last 4 digits of its number (optional)',
                  helperText: 'Messages about this number are added here.',
                ),
                validator: (v) => (v != null && v.isNotEmpty && v.length != 4) ? 'Enter all 4 digits' : null,
              ),
            ],
            // Market prices: you give the value. Deposits: KatGaya works it
            // out, and you can correct it once it's running.
            if (market || (_editing && deposit) || (_editing && t == InvestType.bond)) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _value,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: amountFormat,
                decoration: InputDecoration(
                  labelText: market
                      ? 'Value today'
                      : _asksInterest
                          ? 'Balance today (optional)'
                          : 'Value today (optional)',
                  prefixText: '₹ ',
                  hintText: _figure != null && !market
                      ? rupeesForInput(_asksInterest && !_includesInterest ? _figure!.putIn : _figure!.value)
                      : null,
                  helperText: market
                      ? 'As your app or statement shows it. Update it now and then.'
                      : _asksInterest
                          ? (_includesInterest
                              ? 'What your bank or app shows today, interest included.'
                              : 'What you\'ve deposited so far, as your passbook or SMS shows. '
                                  'KatGaya estimates the interest on top.')
                          : _figure != null
                              ? 'KatGaya\'s figure today: ${formatMoney(_figure!.value)}. Fill this in only '
                                  'if your passbook shows something else.'
                              : 'Only if your passbook shows a different figure.',
                  helperMaxLines: 3,
                ),
                validator: _money,
              ),
              if (_asksInterest) ...[
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Deposited only')),
                    ButtonSegment(value: true, label: Text('With interest')),
                  ],
                  selected: {_includesInterest},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(() => _withInterest = v.single),
                ),
                const SizedBox(height: 4),
                Text(
                  t == InvestType.rd
                      ? 'An RD\'s passbook and SMS usually show only deposits; the interest comes at maturity.'
                      : 'FD apps (like Stable Money) usually show the value with interest.',
                  style: muted,
                ),
              ],
            ],
            if (!_editing && deposit) ...[
              const SizedBox(height: 16),
              Text('KatGaya works out the interest from the rate and dates.', style: muted),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({required this.label, required this.value, required this.onTap});

  final String label;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            suffixIcon: const Icon(Icons.calendar_today_outlined),
          ),
          child: Text(value ?? 'Not set'),
        ),
      );
}
