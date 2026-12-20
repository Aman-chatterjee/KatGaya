import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../widgets/dialogs.dart';
import 'package:uuid/uuid.dart';

import '../../core/dates.dart';
import '../../core/money.dart';
import '../../data/models.dart';
import '../../capture/parser.dart' show merchantKey;
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';

/// Adds or edits an expense, income or transfer.
class TxnForm extends StatefulWidget {
  const TxnForm({super.key, this.txn});

  final Txn? txn;

  @override
  State<TxnForm> createState() => _TxnFormState();
}

class _TxnFormState extends State<TxnForm> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _amount;
  late final TextEditingController _title;
  late final TextEditingController _note;
  late final TextEditingController _tags;

  late TxType _type;
  String? _accountId;
  String? _toAccountId;
  String? _categoryId;

  /// An Investments payment: the investment it went into, if you pick one.
  String? _investInto;
  late PayMethod _method;
  bool _methodTouched = false;
  late DateTime _when;

  bool get _editing => widget.txn != null;

  @override
  void initState() {
    super.initState();
    final t = widget.txn;
    final repo = RepoScope.read(context);
    final accounts = repo.accounts();
    _type = t?.type ?? TxType.expense;
    _amount = TextEditingController(text: t == null ? '' : rupeesForInput(t.amount));
    _title = TextEditingController(text: t?.title ?? '');
    _note = TextEditingController(text: t?.note ?? '');
    _tags = TextEditingController(text: t?.tags.map((e) => '#$e').join(' ') ?? '');
    _accountId = t?.accountId ??
        (accounts.where((a) => !a.isCard).firstOrNull ?? accounts.firstOrNull)?.id;
    _toAccountId = t?.toAccountId;
    _categoryId = t?.categoryId;
    _method = t?.method ?? _defaultMethod(repo.account(_accountId ?? ''));
    _methodTouched = t != null;
    _when = t?.occurredAt ?? DateTime.now();
  }

  @override
  void dispose() {
    for (final c in [_amount, _title, _note, _tags]) {
      c.dispose();
    }
    super.dispose();
  }

  PayMethod _defaultMethod(Account? a) {
    if (_type == TxType.transfer) return PayMethod.netbanking;
    return a?.isCard == true ? PayMethod.card : PayMethod.upi;
  }

  void _setType(TxType type) {
    setState(() {
      _type = type;
      _categoryId = null;
      if (!_methodTouched) {
        _method = _defaultMethod(RepoScope.read(context).account(_accountId ?? ''));
      }
    });
  }

  void _setAccount(String? id) {
    setState(() {
      _accountId = id;
      if (_toAccountId == id) _toAccountId = null;
      if (!_methodTouched) {
        _method = _defaultMethod(RepoScope.read(context).account(id ?? ''));
      }
    });
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _when,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 366)),
    );
    if (d != null) {
      setState(() => _when = DateTime(d.year, d.month, d.day, _when.hour, _when.minute));
    }
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_when));
    if (t != null) {
      setState(() => _when = DateTime(_when.year, _when.month, _when.day, t.hour, t.minute));
    }
  }

  List<String> _parseTags(String text) => text
      .split(RegExp(r'[\s,]+'))
      .map((t) => t.replaceAll('#', '').trim().toLowerCase())
      .where((t) => t.isNotEmpty)
      .toSet()
      .toList();

  void _save() {
    if (!_form.currentState!.validate()) return;
    if (_type != TxType.transfer && _categoryId == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Pick a category')));
      return;
    }
    final repo = RepoScope.read(context);
    final old = widget.txn;
    // Remember this shop's category for future automatic captures.
    if (_type != TxType.transfer && _categoryId != null && _title.text.trim().isNotEmpty) {
      repo.learnCategory(merchantKey(_title.text), _categoryId!);
    }
    // Paid into one of your investments: it's money moved there, and the
    // next payment to the same payee goes there too.
    final into = _type == TxType.expense && _categoryId == 'investment' ? _investInto : null;
    if (into != null && _title.text.trim().isNotEmpty) {
      repo.learnInvestRule(merchantKey(_title.text), into);
    }
    final type = into != null ? TxType.transfer : _type;
    repo.saveTxn(Txn(
      id: widget.txn?.id ?? const Uuid().v4(),
      type: type,
      amount: parseRupees(_amount.text)!,
      accountId: _accountId!,
      toAccountId: into ?? (_type == TxType.transfer ? _toAccountId : null),
      categoryId: type == TxType.transfer ? null : _categoryId,
      raw: old?.raw ?? '',
      method: _method,
      title: _title.text.trim(),
      note: _note.text.trim(),
      tags: _parseTags(_tags.text),
      occurredAt: _when,
      source: widget.txn?.source ?? TxSource.manual,
      // Saving from the form counts as reviewed.
      isNew: false,
      ref: old?.ref ?? '',
      sourceKey: old?.sourceKey,
    ));
    Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final ok = await showKatDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this transaction?'),
        content: const Text('Account balances will be updated.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    RepoScope.read(context).deleteTxn(widget.txn!.id);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final theme = Theme.of(context);
    final accounts = repo.accounts();
    // Keep an archived account selectable when editing its old transaction.
    for (final id in [_accountId, _toAccountId]) {
      if (id != null && accounts.every((a) => a.id != id)) {
        final a = repo.account(id);
        if (a != null) accounts.add(a);
      }
    }
    final categories = _type == TxType.transfer ? <Category>[] : repo.categories(_type);

    DropdownMenuItem<String> accountItem(Account a) => DropdownMenuItem(
          value: a.id,
          child: Row(children: [
            Icon(a.isCard ? Icons.credit_card : Icons.account_balance, size: 20),
            const SizedBox(width: 8),
            Flexible(child: Text(a.displayName, overflow: TextOverflow.ellipsis)),
          ]),
        );

    final (titleLabel, fromLabel) = switch (_type) {
      TxType.expense => ('Paid to / for', 'Paid from'),
      TxType.income => ('Received from', 'Received in'),
      TxType.transfer => ('Description (optional)', 'From'),
    };

    return HidingAppBarScaffold(
      pinned: true,
      appBar: AppBar(
        title: Text(_editing ? 'Edit transaction' : 'New transaction'),
        actions: [
          if (_editing)
            IconButton(tooltip: 'Delete', onPressed: _delete, icon: const Icon(Icons.delete_outline)),
          SaveAction(onPressed: _save, tooltip: _editing ? 'Save changes' : 'Save'),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SegmentedButton<TxType>(
              segments: const [
                ButtonSegment(value: TxType.expense, label: Text('Expense'), icon: Icon(Icons.north_east)),
                ButtonSegment(value: TxType.income, label: Text('Income'), icon: Icon(Icons.south_west)),
                ButtonSegment(value: TxType.transfer, label: Text('Transfer'), icon: Icon(Icons.swap_horiz)),
              ],
              selected: {_type},
              onSelectionChanged: (s) => _setType(s.first),
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: _amount,
              autofocus: !_editing,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              style: theme.textTheme.headlineSmall,
              decoration: const InputDecoration(labelText: 'Amount', prefixText: '₹ '),
              validator: (v) {
                final p = parseRupees(v ?? '');
                if (p == null) return 'Enter an amount';
                if (p <= 0) return 'Must be more than zero';
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _title,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: titleLabel,
                hintText: switch (_type) {
                  TxType.expense => 'e.g. Swiggy, Electricity bill',
                  TxType.income => 'e.g. Employer, Friend',
                  TxType.transfer => 'e.g. Card bill payment',
                },
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              key: ValueKey('from-$_accountId'),
              initialValue: _accountId,
              isExpanded: true,
              decoration: InputDecoration(labelText: fromLabel),
              items: [for (final a in accounts) accountItem(a)],
              onChanged: _setAccount,
              validator: (v) => v == null ? 'Pick an account' : null,
            ),
            // Sections that depend on the type grow/shrink smoothly.
            AnimatedSize(
              duration: Motion.of(context, Motion.medium),
              curve: Motion.move,
              alignment: Alignment.topCenter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
            if (_type == TxType.transfer) ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                key: ValueKey('to-$_accountId-$_toAccountId'),
                initialValue: _toAccountId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'To',
                  helperText: 'Paying a card bill? Pick the card here.',
                ),
                items: [for (final a in accounts.where((a) => a.id != _accountId)) accountItem(a)],
                onChanged: (v) => setState(() => _toAccountId = v),
                validator: (v) => v == null ? 'Pick where the money went' : null,
              ),
            ],
            if (categories.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text('Category', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in categories)
                    ChoiceChip(
                      // The highlight shows the choice; no extra checkmark.
                      showCheckmark: false,
                      avatar: Icon(categoryIcon(c.icon), size: 18, color: Color(c.color)),
                      label: Text(c.name),
                      selected: _categoryId == c.id,
                      onSelected: (_) => setState(() => _categoryId = c.id),
                    ),
                ],
              ),
              if (_type == TxType.expense && _categoryId == 'investment') ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<String?>(
                  initialValue: _investInto,
                  decoration: const InputDecoration(
                    labelText: 'Into which investment?',
                    helperText: 'Adds it to that investment, and remembers this payee',
                  ),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Not tracked')),
                    for (final a in repo.accounts(deposits: true))
                      if (a.id != _accountId)
                        DropdownMenuItem<String?>(value: a.id, child: Text(a.displayName)),
                  ],
                  onChanged: (v) => setState(() => _investInto = v),
                ),
              ],
            ],
                ],
              ),
            ),
            const SizedBox(height: 20),
            DropdownButtonFormField<PayMethod>(
              key: ValueKey('method-$_method'),
              initialValue: _method,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Payment method'),
              items: [
                for (final m in PayMethod.values) DropdownMenuItem(value: m, child: Text(m.label)),
              ],
              onChanged: (m) => setState(() {
                _method = m!;
                _methodTouched = true;
              }),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_today),
                    title: Text(formatDate(_when)),
                    onTap: _pickDate,
                  ),
                ),
                Expanded(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.schedule),
                    title: Text(formatTime(_when)),
                    onTap: _pickTime,
                  ),
                ),
              ],
            ),
            TextFormField(
              controller: _note,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _tags,
              decoration: const InputDecoration(
                labelText: 'Tags (optional)',
                hintText: '#trip-goa #office',
              ),
            ),
            if (widget.txn != null && widget.txn!.raw.isNotEmpty) ...[
              const SizedBox(height: 16),
              _OriginalMessage(txn: widget.txn!),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}


/// The SMS or notification a captured transaction was read from.
class _OriginalMessage extends StatelessWidget {
  const _OriginalMessage({required this.txn});

  final Txn txn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final from = switch (txn.source) {
      TxSource.sms => 'SMS',
      TxSource.notification => 'notification',
      TxSource.email => 'email',
      TxSource.manual => 'message',
    };
    return Card(
      color: theme.colorScheme.surfaceContainerHigh,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        leading: const Icon(Icons.sms_outlined),
        title: Text('Read from $from'),
        subtitle: txn.ref.isEmpty ? null : Text('Ref ${txn.ref}'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          SelectableText(txn.raw, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}
