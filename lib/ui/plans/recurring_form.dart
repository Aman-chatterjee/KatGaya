import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/money.dart';
import '../../data/models.dart';
import '../../data/plans.dart';
import '../scopes.dart';
import '../widgets/dialogs.dart';
import '../widgets/hiding_scaffold.dart';
import 'notify_permission.dart';

/// Adds or edits a recurring payment. [draft] is a suggestion found in
/// your payments (id '').
class RecurringForm extends StatefulWidget {
  const RecurringForm({super.key, this.item});

  final Recurring? item;

  @override
  State<RecurringForm> createState() => _RecurringFormState();
}

class _RecurringFormState extends State<RecurringForm> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _title, _amount, _payee;
  late TxType _type;
  String? _categoryId;
  String? _accountId;
  late Every _every;
  late DateTime _due;
  late int _remind;

  bool get _editing => (widget.item?.id ?? '').isNotEmpty;

  @override
  void initState() {
    super.initState();
    final r = widget.item;
    _title = TextEditingController(text: r?.title ?? '');
    _amount = TextEditingController(text: r == null ? '' : rupeesForInput(r.amount));
    _payee = TextEditingController(text: r?.payee ?? '');
    _type = r?.type ?? TxType.expense;
    _categoryId = r?.categoryId;
    _accountId = r?.accountId;
    _every = r?.every ?? Every.month;
    final now = DateTime.now();
    _due = r?.nextDue ?? DateTime(now.year, now.month + 1, 1);
    _remind = r?.remindDays ?? 2;
  }

  @override
  void dispose() {
    for (final c in [_title, _amount, _payee]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDue() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _due,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
    );
    if (d != null) setState(() => _due = d);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final repo = RepoScope.read(context);
    final old = widget.item;
    repo.saveRecurring(Recurring(
      id: _editing ? old!.id : const Uuid().v4(),
      title: _title.text.trim(),
      type: _type,
      amount: parseRupees(_amount.text)!,
      categoryId: _categoryId,
      accountId: _accountId,
      every: _every,
      nextDue: DateTime(_due.year, _due.month, _due.day),
      payee: _payee.text.trim(),
      remindDays: _remind,
      lastPaid: old?.lastPaid,
      active: true,
      createdAt: old?.createdAt ?? DateTime.now(),
    ));
    final nav = Navigator.of(context);
    await offerNotifications(context);
    nav.pop();
  }

  Future<void> _delete() async {
    final ok = await showKatDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Stop tracking this?'),
        content: const Text('Its past payments stay in your transactions.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    RepoScope.read(context).deleteRecurring(widget.item!.id);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final categories = repo.categories(_type);
    if (_categoryId != null && categories.every((c) => c.id != _categoryId)) _categoryId = null;
    return HidingAppBarScaffold(
      pinned: true,
      appBar: AppBar(
        title: Text(_editing ? 'Edit recurring' : 'New recurring'),
        actions: [
          if (_editing)
            IconButton(tooltip: 'Delete', onPressed: _delete, icon: const Icon(Icons.delete_outline)),
          SaveAction(onPressed: _save, tooltip: _editing ? 'Save' : 'Add recurring'),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SegmentedButton<TxType>(
              segments: const [
                ButtonSegment(value: TxType.expense, label: Text('Money out'), icon: Icon(Icons.north_east)),
                ButtonSegment(value: TxType.income, label: Text('Money in'), icon: Icon(Icons.south_west)),
              ],
              selected: {_type},
              onSelectionChanged: (s) => setState(() => _type = s.first),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _title,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'What is it?',
                hintText: _type == TxType.income ? 'e.g. Salary' : 'e.g. Rent, Netflix, Bike EMI',
              ),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Give it a name' : null,
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _amount,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                    decoration: const InputDecoration(labelText: 'Amount', prefixText: '₹ '),
                    validator: (v) => parseRupees(v ?? '') == null ? 'Enter an amount' : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<Every>(
                    isExpanded: true,
                    initialValue: _every,
                    decoration: const InputDecoration(labelText: 'How often'),
                    items: [
                      for (final e in Every.values)
                        DropdownMenuItem(value: e, child: Text(e.label, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (e) => setState(() => _every = e ?? _every),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            InkWell(
              onTap: _pickDue,
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Next due',
                  suffixIcon: Icon(Icons.calendar_today_outlined),
                ),
                child: Text(DateFormat('EEE, d MMM yyyy').format(_due)),
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: _remind,
              decoration: const InputDecoration(labelText: 'Remind me'),
              items: [
                for (final d in const [0, 1, 2, 3, 5, 7])
                  DropdownMenuItem(
                      value: d,
                      child: Text(d == 0 ? 'On the day' : '$d day${d == 1 ? '' : 's'} before')),
              ],
              onChanged: (d) => setState(() => _remind = d ?? _remind),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String?>(
              isExpanded: true,
              initialValue: _categoryId,
              decoration: const InputDecoration(labelText: 'Category (optional)'),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('None')),
                for (final c in categories) DropdownMenuItem<String?>(value: c.id, child: Text(c.name)),
              ],
              onChanged: (c) => setState(() => _categoryId = c),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String?>(
              isExpanded: true,
              initialValue: _accountId,
              decoration: const InputDecoration(labelText: 'Account (optional)'),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('Any')),
                for (final a in repo.accounts()) DropdownMenuItem<String?>(value: a.id, child: Text(a.displayName)),
              ],
              onChanged: (a) => setState(() => _accountId = a),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _payee,
              decoration: const InputDecoration(
                labelText: 'Payments are to/from (optional)',
                hintText: 'e.g. airtel, landlord name',
                helperText: 'When a payment like this arrives, it\'s marked paid and the next due date moves '
                    'on. Empty: the name above. Separate several with commas.',
                helperMaxLines: 3,
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
