import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../widgets/dialogs.dart';
import 'package:uuid/uuid.dart';

import '../../core/money.dart';
import '../../data/models.dart';
import '../scopes.dart';
import '../widgets/hiding_scaffold.dart';

/// Adds or edits a bank account or credit card.
///
/// The balance (or card due) field always shows the *current* figure. If the
/// user changes it, that figure is recorded as the balance right now; only
/// transactions after this moment change it. Earlier transactions stay as
/// they are.
class AccountForm extends StatefulWidget {
  const AccountForm({super.key, required this.kind, this.account});

  final AccountKind kind;
  final Account? account;

  @override
  State<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<AccountForm> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _institution;
  late final TextEditingController _last4;
  late final TextEditingController _amount;
  late final TextEditingController _limit;
  int? _dueDay;
  late final int _currentBalance;
  late final String _initialAmountText;

  /// Card whose limit isn't known yet, so its due can't be worked out.
  late final bool _dueUnknown;

  bool get _isCard => widget.kind == AccountKind.card;
  bool get _editing => widget.account != null;

  @override
  void initState() {
    super.initState();
    final a = widget.account;
    final money = a == null ? null : RepoScope.read(context).money()[a.id];
    _currentBalance = money?.balance ?? 0;
    _dueUnknown = money != null && !money.dueKnown;
    // For a card, the user thinks in "amount owed".
    final shown = _isCard ? -_currentBalance : _currentBalance;
    _name = TextEditingController(text: a?.name ?? '');
    _institution = TextEditingController(text: a?.institution ?? '');
    _last4 = TextEditingController(text: a?.last4 ?? '');
    _amount = TextEditingController(
        text: a == null || _dueUnknown
            ? ''
            : (shown < 0 ? '-' : '') + rupeesForInput(shown.abs()));
    _initialAmountText = _amount.text;
    _limit = TextEditingController(
        text: a == null || a.creditLimit == 0 ? '' : rupeesForInput(a.creditLimit));
    _dueDay = a?.dueDay;
  }

  @override
  void dispose() {
    for (final c in [_name, _institution, _last4, _amount, _limit]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _parseSigned(String text) {
    final t = text.trim();
    if (t.isEmpty) return 0;
    final negative = t.startsWith('-');
    final v = parseRupees(negative ? t.substring(1) : t);
    if (v == null) return null;
    return negative ? -v : v;
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final repo = RepoScope.read(context);
    final entered = _parseSigned(_amount.text)!;
    final targetBalance = _isCard ? -entered : entered;
    final a = widget.account;
    final opening = a == null ? targetBalance : a.openingBalance;
    // A changed figure becomes "the balance as of now".
    final balanceChanged = a != null &&
        _amount.text.trim() != _initialAmountText.trim() &&
        !(_dueUnknown && _amount.text.trim().isEmpty);

    final account = (a ??
            Account(
              id: const Uuid().v4(),
              kind: widget.kind,
              name: '',
              createdAt: DateTime.now(),
            ))
        .copyWith(
      name: _name.text.trim(),
      institution: _institution.text.trim(),
      last4: _last4.text.trim(),
      openingBalance: opening,
      creditLimit: _isCard ? parseRupees(_limit.text) ?? 0 : 0,
      dueDay: () => _isCard ? _dueDay : null,
    );
    repo.saveAccount(account);
    if (balanceChanged) {
      repo.addSnapshot(account.id, DateTime.now(), SnapshotKind.balance, targetBalance);
    }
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
            ? 'It has transactions, so it will be hidden and left out of your '
                'totals, but its history stays.'
            : 'This account has no transactions and will be removed.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(used ? 'Archive' : 'Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    repo.removeAccount(a.id);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final noun = _isCard ? 'credit card' : 'bank account';
    return HidingAppBarScaffold(
      pinned: true,
      appBar: AppBar(
        title: Text(_editing ? 'Edit $noun' : 'New $noun'),
        actions: [
          if (_editing)
            IconButton(
              tooltip: 'Delete or archive',
              onPressed: _remove,
              icon: const Icon(Icons.delete_outline),
            ),
          SaveAction(onPressed: _save, tooltip: _editing ? 'Save changes' : 'Add $noun'),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'Name',
                hintText: _isCard ? 'e.g. HDFC Millennia' : 'e.g. SBI Savings',
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Give it a name' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _institution,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: _isCard ? 'Card issuer (optional)' : 'Bank (optional)',
                hintText: _isCard ? 'e.g. HDFC Bank' : 'e.g. State Bank of India',
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _last4,
              keyboardType: TextInputType.number,
              maxLength: 4,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Last 4 digits (optional)',
                helperText: _isCard
                    ? 'Of the card number. Used later to match bank SMS.'
                    : 'Of the account number. Used later to match bank SMS.',
              ),
              validator: (v) => (v != null && v.isNotEmpty && v.length != 4)
                  ? 'Enter all 4 digits'
                  : null,
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                  decimal: true, signed: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\-]')),
              ],
              decoration: InputDecoration(
                labelText: _isCard ? 'Amount owed now' : 'Current balance',
                prefixText: '₹ ',
                hintText: _dueUnknown ? 'Unknown until you set the limit' : null,
                helperText: _editing
                    ? 'Correct it to what ${_isCard ? 'the card app' : 'the bank'} shows now. '
                        'Only later transactions will change it.'
                    : (_isCard
                        ? 'Your current outstanding, or 0.'
                        : 'What the bank shows today.'),
                helperMaxLines: 2,
              ),
              validator: (v) =>
                  _parseSigned(v ?? '') == null ? 'Enter an amount' : null,
            ),
            if (_isCard) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _limit,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                ],
                decoration: const InputDecoration(
                    labelText: 'Credit limit', prefixText: '₹ '),
                validator: (v) {
                  final limit = parseRupees(v ?? '');
                  if (limit == null || limit <= 0) return 'Enter the card limit';
                  return null;
                },
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int?>(
                initialValue: _dueDay,
                decoration: const InputDecoration(
                    labelText: 'Bill due on (day of month)'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Not set')),
                  for (var d = 1; d <= 31; d++)
                    DropdownMenuItem(value: d, child: Text('$d')),
                ],
                onChanged: (v) => setState(() => _dueDay = v),
              ),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
