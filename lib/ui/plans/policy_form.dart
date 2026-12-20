import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../capture/capture_service.dart';
import '../../plans/matching.dart';
import '../../core/money.dart';
import '../../data/models.dart';
import '../../data/plans.dart';
import '../scopes.dart';
import '../widgets/dialogs.dart';
import '../widgets/hiding_scaffold.dart';
import 'notify_permission.dart';
import 'payment_message.dart';

/// Guesses the kind of policy from a payment's title and message.
PolicyType guessPolicyType(String text) {
  final l = text.toLowerCase();
  if (RegExp(r'two.?wheeler|\bbike\b|scooter|motor ?cycle').hasMatch(l)) return PolicyType.bike;
  if (RegExp(r'\bcar\b|four.?wheeler|private car').hasMatch(l)) return PolicyType.car;
  if (RegExp(r'health|medi|star health|care health|niva').hasMatch(l)) return PolicyType.health;
  if (RegExp(r'\bterm\b').hasMatch(l)) return PolicyType.term;
  if (RegExp(r'\blic\b|life').hasMatch(l)) return PolicyType.life;
  if (RegExp(r'travel').hasMatch(l)) return PolicyType.travel;
  return PolicyType.other;
}

/// Adds or edits an insurance policy. [found] fills it in from premiums
/// you paid.
class PolicyForm extends StatefulWidget {
  const PolicyForm({super.key, this.policy, this.found, this.mail = const []});

  final Policy? policy;
  final FoundPremiums? found;

  /// Emails about this policy (newest first) it's being made from.
  final List<MailPolicy> mail;

  @override
  State<PolicyForm> createState() => _PolicyFormState();
}

class _PolicyFormState extends State<PolicyForm> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _insurer, _number, _covers, _sum, _base, _premium, _payee;
  late PolicyType _type;
  late Every _every;
  DateTime? _renewal;
  String _app = '';
  String _appLabel = '';

  @override
  void initState() {
    super.initState();
    final p = widget.policy;
    final f = widget.found;
    final t = f?.latest;
    final m = widget.mail.firstOrNull;
    // The newest email that says each thing.
    T? said<T>(T? Function(MailPolicy) f) => widget.mail.map(f).whereType<T>().firstOrNull;
    final mailCover = said((x) => x.cover);
    final mailPremium = said((x) => x.premium);
    final mailRenewal = said((x) => x.renewal);
    _type = p?.type ?? m?.type ?? (t == null ? PolicyType.health : guessPolicyType('${t.title} ${t.raw} ${t.note}'));
    _insurer = TextEditingController(text: p?.insurer ?? m?.insurer ?? (f == null ? '' : f.name));
    _number = TextEditingController(text: p?.number ?? said((x) => x.number.isEmpty ? null : x.number) ?? '');
    _covers = TextEditingController(text: p?.covers ?? '');
    _sum = TextEditingController(
        text: p != null ? (p.sumInsured == 0 ? '' : rupeesForInput(p.sumInsured)) : mailCover == null ? '' : rupeesForInput(mailCover));
    _base = TextEditingController(text: p == null || p.baseCover == 0 ? '' : rupeesForInput(p.baseCover));
    _premium = TextEditingController(
        text: p != null
            ? (p.premium == 0 ? '' : rupeesForInput(p.premium))
            : mailPremium != null
                ? rupeesForInput(mailPremium)
                : (t == null ? '' : rupeesForInput(t.amount)));
    _payee = TextEditingController(text: p?.payee ?? f?.words ?? '');
    _every = p?.every ?? Every.year;
    _renewal = p?.renewal ??
        mailRenewal ??
        (t == null ? null : DateTime(t.occurredAt.year + 1, t.occurredAt.month, t.occurredAt.day));
    _app = p?.appPackage ?? '';
    _appLabel = _app;
    if (_app.isNotEmpty) _loadAppLabel();
  }

  Future<void> _loadAppLabel() async {
    final apps = await CaptureController.instance.installedApps();
    final a = apps.where((a) => a.package == _app).firstOrNull;
    if (mounted && a != null) setState(() => _appLabel = a.label);
  }

  @override
  void dispose() {
    for (final c in [_insurer, _number, _covers, _sum, _base, _premium, _payee]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickApp() async {
    final apps = await CaptureController.instance.installedApps();
    if (!mounted) return;
    final picked = await showModalBottomSheet<InstalledApp?>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (context, scroll) => ListView(
          controller: scroll,
          children: [
            const ListTile(title: Text('Open which app for this policy?')),
            ListTile(
              leading: const Icon(Icons.block),
              title: const Text('No app'),
              onTap: () => Navigator.pop(context, const InstalledApp('', '')),
            ),
            for (final a in apps)
              ListTile(
                leading: const Icon(Icons.apps),
                title: Text(a.label),
                onTap: () => Navigator.pop(context, a),
              ),
          ],
        ),
      ),
    );
    if (picked != null) {
      setState(() {
        _app = picked.package;
        _appLabel = picked.label;
      });
    }
  }

  Future<void> _pickRenewal() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _renewal ?? now,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 30),
    );
    if (d != null) setState(() => _renewal = d);
  }

  String? _money(String? v) {
    final t = (v ?? '').trim();
    return t.isNotEmpty && parseRupees(t) == null ? 'Enter an amount' : null;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final repo = RepoScope.read(context);
    final old = widget.policy;
    repo.savePolicy(Policy(
      id: old?.id ?? const Uuid().v4(),
      type: _type,
      insurer: _insurer.text.trim(),
      number: _number.text.trim(),
      covers: _covers.text.trim(),
      sumInsured: parseRupees(_sum.text) ?? 0,
      baseCover: parseRupees(_base.text) ?? 0,
      premium: parseRupees(_premium.text) ?? 0,
      every: _every,
      renewal: _renewal,
      appPackage: _app,
      payee: _payee.text.trim(),
      // Made from a payment: that one is this period's premium.
      lastPaid: old?.lastPaid ?? widget.found?.latest.occurredAt,
      archived: old?.archived ?? false,
      createdAt: old?.createdAt ?? DateTime.now(),
    ));
    if (widget.mail.isNotEmpty) repo.setMailPolicyState(widget.mail.map((m) => m.id), 'used');
    final nav = Navigator.of(context);
    await offerNotifications(context);
    nav.pop();
  }

  Future<void> _delete() async {
    final ok = await showKatDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this policy?'),
        content: const Text('Its premium payments stay in your transactions.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    RepoScope.read(context).deletePolicy(widget.policy!.id);
    Navigator.of(context).pop();
  }

  /// Premiums already paid for it, each with its message.
  List<Widget> _paid(BuildContext context) {
    final p = widget.policy;
    final paid = p != null
        ? policyPayments(RepoScope.read(context), p)
        : widget.found?.payments ?? const <Txn>[];
    if (paid.isEmpty) return const [];
    return [
      const SizedBox(height: 16),
      Text('Premiums paid', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      for (final t in paid.take(10)) PaymentLine(t),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final amount = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    final editing = widget.policy != null;
    return HidingAppBarScaffold(
      pinned: true,
      appBar: AppBar(
        title: Text(editing ? 'Edit policy' : 'New policy'),
        actions: [
          if (editing)
            IconButton(tooltip: 'Delete', onPressed: _delete, icon: const Icon(Icons.delete_outline)),
          SaveAction(onPressed: _save, tooltip: editing ? 'Save policy' : 'Add policy'),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<PolicyType>(
              isExpanded: true,
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Type'),
              items: [for (final t in PolicyType.values) DropdownMenuItem(value: t, child: Text(t.label))],
              onChanged: (t) => setState(() => _type = t ?? _type),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _insurer,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Insurer', hintText: 'e.g. ICICI Lombard, LIC, Star Health'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Who is it with?' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _number,
              decoration: const InputDecoration(labelText: 'Policy number (optional)'),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _covers,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                  labelText: 'Covers (optional)', hintText: 'e.g. Self and parents, or the bike\'s number'),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _sum,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: amount,
                    decoration: const InputDecoration(labelText: 'Cover now', prefixText: '₹ '),
                    validator: _money,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _base,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: amount,
                    decoration: const InputDecoration(labelText: 'Base cover', prefixText: '₹ '),
                    validator: (v) {
                      final base = parseRupees(v ?? '') ?? 0;
                      final now = parseRupees(_sum.text) ?? 0;
                      if (_money(v) != null) return _money(v);
                      return base > 0 && now > 0 && base > now ? 'More than cover now' : null;
                    },
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Text(
                'Cover now: what you can claim this year, the base plus any no-claim bonus. '
                'Base cover: what you bought. Both optional.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _premium,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: amount,
                    decoration: const InputDecoration(labelText: 'Premium', prefixText: '₹ '),
                    validator: _money,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<Every>(
                    isExpanded: true,
                    initialValue: _every,
                    decoration: const InputDecoration(labelText: 'Paid'),
                    items: [
                      for (final e in Every.values)
                        if (e != Every.week) DropdownMenuItem(value: e, child: Text(e.label, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (e) => setState(() => _every = e ?? _every),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            InkWell(
              onTap: _pickRenewal,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: _every == Every.once ? 'Cover ends on' : 'Renews / next premium on',
                  suffixIcon: const Icon(Icons.calendar_today_outlined),
                ),
                child: Text(_renewal == null ? 'Not set' : DateFormat('d MMM yyyy').format(_renewal!)),
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _payee,
              decoration: const InputDecoration(
                labelText: 'Paid to (optional)',
                hintText: 'e.g. policybazaar, icici lombard',
                helperText: 'Names only, as in your bank messages. A payment to one of these, or one that '
                    'mentions the policy number, counts as this policy\'s premium. Separate several with commas.',
                helperMaxLines: 4,
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.open_in_new),
              title: const Text('App to open'),
              subtitle: Text(_app.isEmpty ? 'None. Pick the insurer\'s app or Policybazaar' : _appLabel),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickApp,
            ),
            ..._paid(context),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
