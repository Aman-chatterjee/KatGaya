import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../ai/model_review.dart';
import '../../ai/sms_model.dart';
import '../../core/money.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';

/// The on-device model that re-reads captured messages: whether it is
/// installed, what it changed, and a place to try it on any message.
class ModelScreen extends StatefulWidget {
  const ModelScreen({super.key});

  @override
  State<ModelScreen> createState() => _ModelScreenState();
}

class _ModelScreenState extends State<ModelScreen> {
  final _reviewer = ModelReviewer.instance;
  final _tryText = TextEditingController();
  ModelStatus? _status;
  bool _trying = false;
  String? _tryResult;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _tryText.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final s = await SmsModel.instance.status();
    if (mounted) setState(() => _status = s);
  }

  Future<void> _try() async {
    final text = _tryText.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _trying = true;
      _tryResult = null;
    });
    final r = await SmsModel.instance.read('', text);
    if (!mounted) return;
    setState(() {
      _trying = false;
      _tryResult = '${r.raw.trim()}\n\n${(r.ms / 1000).toStringAsFixed(1)} s'
          '${SmsModel.instance.loadMs == null ? '' : ' · loaded in ${(SmsModel.instance.loadMs! / 1000).toStringAsFixed(1)} s'}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final theme = Theme.of(context);
    final s = _status;
    final enabled = ModelReviewer.enabled(repo);
    return ListenableBuilder(
      listenable: _reviewer,
      builder: (context, _) {
        final checks = repo.recentModelChecks(limit: 40);
        final pending = repo.pendingModelCount();
        var i = 0;
        Widget item(Widget w) => FadeSlideIn(index: i++, child: w);
        return HidingAppBarScaffold(
          appBar: AppBar(title: const Text('Smarter reading')),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              item(Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  'A small AI model on this phone re-reads each captured message to '
                  'name the merchant, pick the category, find the balance and drop '
                  'messages where no money moved (failed payments, reminders, offers). '
                  'It runs offline; nothing leaves the phone. It never changes an '
                  'amount: if it reads a different amount than the rules, it leaves '
                  'the transaction alone.',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              )),
              item(ListTile(
                leading: const Icon(Icons.memory),
                title: const Text('Paisa 0.8B model'),
                subtitle: Text(s == null
                    ? 'Checking…'
                    : s.present
                        ? 'Installed · ${(s.sizeBytes / 1048576).round()} MB'
                        : 'Missing from this build of the app'),
                isThreeLine: s != null && !s.present,
              )),
              item(SwitchListTile(
                secondary: const Icon(Icons.auto_awesome_outlined),
                title: const Text('Use it on new messages'),
                subtitle: Text(_reviewer.running
                    ? 'Reading ${_reviewer.done} of ${_reviewer.total}…'
                    : pending > 0
                        ? '$pending waiting'
                        : 'Up to date'),
                value: enabled,
                onChanged: (on) {
                  ModelReviewer.setEnabled(repo, on);
                  if (on) {
                    unawaited(_reviewer.run(repo));
                  } else {
                    _reviewer.stop();
                  }
                  setState(() {});
                },
              )),
              AnimatedSwitcher(
                duration: Motion.of(context, Motion.fast),
                child: _reviewer.running
                    ? Padding(
                        key: const ValueKey('progress'),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        child: LinearProgressIndicator(
                          value: _reviewer.total == 0 ? null : _reviewer.done / _reviewer.total,
                        ),
                      )
                    : const SizedBox.shrink(key: ValueKey('idle')),
              ),
              if (_reviewer.error != null)
                item(ListTile(
                  leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
                  title: const Text('The model stopped'),
                  subtitle: Text(_reviewer.error!),
                )),
              item(Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: OutlinedButton.icon(
                  onPressed: s?.present != true || _reviewer.running || !enabled
                      ? null
                      : () {
                          repo.resetModelChecks();
                          unawaited(_reviewer.run(repo));
                        },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Read unreviewed transactions again'),
                ),
              )),
              item(const SectionHeader('Try it on a message')),
              item(Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _tryText,
                  minLines: 2,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    hintText: 'Paste a bank SMS',
                    border: OutlineInputBorder(),
                  ),
                ),
              )),
              item(Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: FilledButton(
                  onPressed: s?.present != true || _trying || _reviewer.running ? null : _try,
                  child: Text(_trying ? 'Reading…' : 'Read it'),
                ),
              )),
              AnimatedSize(
                duration: Motion.of(context, Motion.medium),
                curve: Motion.enter,
                child: _tryResult == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: SelectableText(_tryResult!,
                            style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')),
                      ),
              ),
              if (checks.isNotEmpty) item(const SectionHeader('What it did recently')),
              for (final c in checks)
                ExpansionTile(
                  key: ValueKey(c['txn_id']),
                  leading: Icon(_icon(c)),
                  title: Text(c['state'] == 2
                      ? 'Removed: ${_label(c['cls'] as String?)}'
                      : (c['title'] as String?)?.isNotEmpty == true
                          ? c['title'] as String
                          : _label(c['cls'] as String?)),
                  subtitle: Text([
                    if (c['amount'] != null) formatMoney(c['amount'] as int),
                    _label(c['cls'] as String?),
                    if (c['ms'] != null) '${((c['ms'] as int) / 1000).toStringAsFixed(1)} s',
                  ].join(' · ')),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText((c['output'] as String?) ?? '',
                        style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }

  static IconData _icon(Map<String, Object?> c) => c['state'] == 2
      ? Icons.remove_circle_outline
      : c['cls'] == 'mismatch'
          ? Icons.help_outline
          : Icons.check_circle_outline;

  static String _label(String? cls) => switch (cls) {
        'transaction' => 'Transaction',
        'failed_transaction' => 'Failed payment',
        'bill_reminder' => 'Reminder, no money moved',
        'promo' => 'Offer',
        'otp' => 'OTP',
        'scam' => 'Looks like a scam',
        'account_info' => 'Account info',
        'mismatch' => 'Model read a different amount; left as is',
        'unreadable' => 'Model reply not understood',
        'no_text' => 'No message text kept',
        _ => cls ?? '',
      };
}
