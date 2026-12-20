import 'dart:convert';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../email/email_service.dart';
import '../../email/gmail_reader.dart' show gmailHost;
import '../../email/senders.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import '../widgets/hiding_scaffold.dart';

/// Gmail: connect with an app password, see what it read, turn it off.
class EmailScreen extends StatefulWidget {
  const EmailScreen({super.key});

  @override
  State<EmailScreen> createState() => _EmailScreenState();
}

class _EmailScreenState extends State<EmailScreen> {
  final _address = TextEditingController();
  final _password = TextEditingController();
  final _extra = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _adding = false;
  bool _working = false;
  bool _hide = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _extra.text = EmailService.extraSenders(RepoScope.read(context)).join(', ');
    });
  }

  @override
  void dispose() {
    _address.dispose();
    _password.dispose();
    _extra.dispose();
    super.dispose();
  }

  void _say(String s) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(s)));

  String _resultText(MailResult? r) {
    if (r == null) return 'Already checking';
    return switch (r.error) {
      'login' => 'Gmail didn\'t accept an address and app password',
      'offline' => 'No internet connection. KatGaya will try again next time you open it',
      'error' => 'Couldn\'t read your mail this time. It will try again',
      _ => r.read == 0
          ? 'No new emails from your banks, shops or insurers'
          : 'Read ${r.read} emails: ${r.added} new payments, ${r.orders} orders, ${r.policies} policy emails',
    };
  }

  Future<void> _connect() async {
    if (!_form.currentState!.validate()) return;
    final repo = RepoScope.read(context);
    final address = _address.text.trim().toLowerCase();
    setState(() => _working = true);
    await EmailService.instance.addAccount(repo, address, _password.text.trim());
    _password.clear();
    final r = await EmailService.instance.check(repo, force: true, only: address);
    if (!mounted) return;
    final refused = r?.error == 'login';
    // A wrong password isn't kept.
    if (refused) await EmailService.instance.removeAccount(repo, address);
    if (!mounted) return;
    setState(() {
      _working = false;
      if (!refused) {
        _adding = false;
        _address.clear();
      }
    });
    _say(refused ? 'Gmail didn\'t accept that address and app password' : _resultText(r));
  }

  Future<void> _checkNow() async {
    final repo = RepoScope.read(context);
    setState(() => _working = true);
    final r = await EmailService.instance.check(repo, force: true);
    if (!mounted) return;
    setState(() => _working = false);
    _say(_resultText(r));
  }

  Future<void> _remove(MailAccount a) async {
    final yes = await showKatDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Disconnect this account?'),
        content: Text('KatGaya stops reading ${a.address} and deletes its app password from this phone. '
            'Payments already added stay.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Disconnect')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await EmailService.instance.removeAccount(RepoScope.read(context), a.address);
    if (!mounted) return;
    _say('${a.address} disconnected and its app password deleted');
  }

  String _status(MailAccount a) {
    if (a.checked == 0) return 'Not checked yet';
    final when = DateFormat('d MMM, h:mm a').format(DateTime.fromMillisecondsSinceEpoch(a.checked));
    final c = a.counts.split('|');
    return switch (a.state) {
      'login' => 'Gmail refused the app password ($when). Disconnect it and add it again',
      'offline' => 'No internet at the last try ($when)',
      'error' => 'The last check didn\'t finish ($when)',
      _ => c.length == 4
          ? 'Checked $when: ${c[0]} emails, ${c[1]} new payments, ${c[2]} orders, ${c[3]} policy emails'
          : 'Checked $when',
    };
  }

  List<Widget> _connectForm(ThemeData theme, TextStyle? small, bool first) => [
        SectionHeader(first ? 'Connect Gmail' : 'Add another Gmail account'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Gmail needs an app password, not your Google password:\n'
            '1. Turn on 2-Step Verification in that Google Account.\n'
            '2. In a browser signed in to it, open myaccount.google.com/apppasswords.\n'
            '3. Name it KatGaya, then copy the 16-letter password and paste it below.\n'
            'You can delete that app password in Google any time to cut KatGaya off.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
        const SizedBox(height: 16),
        Form(
          key: _form,
          child: Column(
            children: [
              TextFormField(
                controller: _address,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Gmail address'),
                validator: (v) {
                  final a = (v ?? '').trim().toLowerCase();
                  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(a)) return 'Enter your Gmail address';
                  return null;
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _password,
                obscureText: _hide,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'App password',
                  helperText: 'Kept encrypted on this phone and never shown again',
                  suffixIcon: IconButton(
                    tooltip: _hide ? 'Show' : 'Hide',
                    icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _hide = !_hide),
                  ),
                ),
                validator: (v) => (v ?? '').replaceAll(' ', '').length == 16 ? null : 'An app password has 16 letters',
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: 8,
          children: [
            if (!first)
              TextButton(
                onPressed: _working ? null : () => setState(() => _adding = false),
                child: const Text('Cancel'),
              ),
            FilledButton.icon(
              onPressed: _working ? null : _connect,
              icon: _working
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.link),
              label: Text(_working ? 'Reading your mail…' : 'Connect and read'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text('The first check reads 3 months of payments and orders, and 13 months of insurance mail. '
            'It can take a minute.', style: small),
      ];

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accounts = EmailService.accounts(repo);
    var i = 0;
    Widget item(Widget w) => FadeSlideIn(index: i++, child: w);
    final small = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);

    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Email (Gmail)')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          item(Card(
            color: scheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'KatGaya reads emails from your banks, shops and insurers: payments, what you '
                'bought, and policy renewals. It opens Gmail read-only (nothing is sent, deleted '
                'or marked as read), each time you open the app (at most every 15 minutes), and '
                'connects to nothing but $gmailHost. Emails from anyone else are never downloaded.',
                style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onPrimaryContainer),
              ),
            ),
          )),
          if (accounts.isEmpty)
            for (final w in _connectForm(theme, small, true)) item(w)
          else ...[
            item(SectionHeader(accounts.length == 1 ? 'Your Gmail account' : 'Your Gmail accounts')),
            for (final a in accounts)
              item(Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 4, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(a.address, style: theme.textTheme.titleMedium, overflow: TextOverflow.ellipsis),
                            ),
                            Switch(
                              value: a.on,
                              onChanged: _working ? null : (v) => EmailService.setOn(repo, a.address, v),
                            ),
                            IconButton(
                              tooltip: 'Disconnect',
                              icon: Icon(Icons.link_off, color: scheme.error),
                              onPressed: _working ? null : () => _remove(a),
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Text(a.on ? _status(a) : 'Paused. ${_status(a)}', style: small),
                        ),
                      ],
                    ),
                  ),
                ),
              )),
            if (_adding)
              for (final w in _connectForm(theme, small, false)) item(w)
            else ...[
              item(OverflowBar(
                spacing: 8,
                overflowSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: !EmailService.anyOn(repo) || _working ? null : _checkNow,
                    icon: _working
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh),
                    label: Text(_working ? 'Checking…' : 'Check now'),
                  ),
                  TextButton.icon(
                    onPressed: _working ? null : () => setState(() => _adding = true),
                    icon: const Icon(Icons.add),
                    label: const Text('Add another Gmail account'),
                  ),
                ],
              )),
            ],
            item(_ReadList(repo.meta('mail_log'))),
            item(const SectionHeader('More bank senders')),
            item(TextField(
              controller: _extra,
              decoration: const InputDecoration(
                labelText: 'Other banks\' email domains (optional)',
                hintText: 'e.g. mybank.co.in',
                helperText: 'If your bank isn\'t listed below. Separate several with commas.',
              ),
              onChanged: (v) => repo.setMeta('mail_extra', v),
            )),
            item(ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Senders KatGaya reads'),
              children: [
                for (final k in SenderKind.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '${switch (k) {
                        SenderKind.bank => 'Banks and cards',
                        SenderKind.shop => 'Shops and food',
                        SenderKind.insurance => 'Insurance',
                        SenderKind.invest => 'Investments (later)',
                      }}: ${[for (final s in knownSenders) if (s.kind == k) s.domain].join(', ')}',
                      style: small,
                    ),
                  ),
              ],
            )),
          ],
        ],
      ),
    );
  }
}

/// The emails the last checks read, and what KatGaya did with each.
class _ReadList extends StatelessWidget {
  const _ReadList(this.json);
  final String? json;

  @override
  Widget build(BuildContext context) {
    var rows = const <List<dynamic>>[];
    try {
      if (json != null && json!.isNotEmpty) rows = (jsonDecode(json!) as List).cast<List<dynamic>>();
    } on FormatException {
      rows = const [];
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text('Emails read (${rows.length})'),
      subtitle: Text('Sender, subject, and what KatGaya did with it', style: small),
      children: [
        for (final r in rows)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${r[2]}', maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text('${DateFormat('d MMM').format(DateTime.fromMillisecondsSinceEpoch(r[0] as int))} · '
                '${r[1]} · ${r[3]}'),
          ),
      ],
    );
  }
}
