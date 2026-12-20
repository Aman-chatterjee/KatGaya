import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/models.dart';
import '../../import/statement_import.dart';
import '../../import/statement_reader.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import '../widgets/hiding_scaffold.dart';

const _files = MethodChannel('katgaya/files');

/// Import a bank statement file into one account. Everything happens on the
/// phone: the file is read, matched against what KatGaya already has, and
/// only the lines it's missing are added.
class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key, required this.account});
  final Account account;

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  bool _busy = false;
  String? _error;
  String _fileName = '';
  ImportPlan? _plan;

  Future<void> _pick() async {
    setState(() {
      _error = null;
      _plan = null;
    });
    final picked = await _files.invokeMapMethod<String, Object?>('pick');
    if (picked == null || !mounted) return;
    if (picked['error'] != null) return setState(() => _error = '${picked['error']}');
    final name = picked['name'] as String? ?? '';
    final bytes = picked['bytes'] as Uint8List;
    setState(() {
      _busy = true;
      _fileName = name;
    });
    try {
      final StatementFile file;
      final isPdf = bytes.length > 4 && String.fromCharCodes(bytes.sublist(0, 4)) == '%PDF';
      if (isPdf) {
        final text = await _pdfText(bytes);
        if (text == null) return;
        file = readStatementText(text);
      } else {
        file = readStatementBytes(name, bytes);
      }
      if (file.rows.isEmpty) {
        throw const StatementReadError('No transactions found in this file. Is it an account statement?');
      }
      if (!mounted) return;
      _plan = planImport(RepoScope.of(context), widget.account.id, file);
    } on StatementReadError catch (e) {
      _error = e.message;
    } catch (e) {
      _error = 'Couldn\'t read this file ($e).';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The PDF's text, asking for its password when it has one.
  Future<String?> _pdfText(Uint8List bytes) async {
    var password = '';
    while (true) {
      final r = await _files.invokeMapMethod<String, Object?>('pdfText', {'bytes': bytes, 'password': password});
      if (r?['text'] != null) return r!['text'] as String;
      if (r?['error'] != 'password') throw StatementReadError('Couldn\'t open this PDF (${r?['error']}).');
      if (!mounted) return null;
      final entered = await _askPassword(retry: password.isNotEmpty);
      if (entered == null) return null;
      password = entered;
    }
  }

  Future<String?> _askPassword({required bool retry}) {
    final c = TextEditingController();
    return showKatDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(retry ? 'Wrong password' : 'This PDF has a password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Banks lock emailed statements. For SBI it\'s usually the last 5 digits '
                'of your registered mobile number followed by your date of birth as DDMMYY. '
                'It\'s only used to open the file, on this phone, and isn\'t saved.'),
            const SizedBox(height: 16),
            TextField(
              controller: c,
              autofocus: true,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'PDF password', border: OutlineInputBorder()),
              onSubmitted: (v) => Navigator.pop(context, v),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text), child: const Text('Open')),
        ],
      ),
    );
  }

  void _import() {
    final plan = _plan!;
    final repo = RepoScope.of(context);
    final added = applyImport(repo, plan);
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(added == 0
          ? 'Nothing new: KatGaya already had every line.'
          : 'Added $added from the statement. Recent ones are in Review.'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = _plan;
    final canSave = plan != null && (plan.fresh.isNotEmpty || plan.joins.isNotEmpty || plan.pairs.isNotEmpty || plan.file.closingBalance != null);
    return HidingAppBarScaffold(
      pinned: true,
      appBar: AppBar(
        title: const Text('Import statement'),
        actions: [if (canSave) SaveAction(onPressed: _import, tooltip: 'Import')],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          FadeSlideIn(
            child: Text(
              'Add the payments your bank never sent a message for. Download a statement for '
              '${widget.account.displayName} (in YONO: Accounts › Account statement; or OnlineSBI '
              '› Account Statement as Excel or PDF), then pick the file here. It\'s read on this '
              'phone only; lines KatGaya already has are skipped.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          const SizedBox(height: 16),
          FadeSlideIn(
            index: 1,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.upload_file),
              label: Text(_fileName.isEmpty ? 'Choose statement file' : 'Choose another file'),
            ),
          ),
          if (_busy) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(_error!, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error)),
            ),
          if (plan != null) ..._preview(context, plan),
        ],
      ),
    );
  }

  List<Widget> _preview(BuildContext context, ImportPlan plan) {
    final theme = Theme.of(context);
    final f = plan.file;
    final day = DateFormat('d MMM yyyy');
    final digits = f.accountDigits;
    final mine = widget.account.last4;
    final otherAccount = digits.length >= 4 && mine.isNotEmpty && !digits.endsWith(mine);
    return [
      const SizedBox(height: 20),
      FadeSlideIn(
        child: Card(
          color: theme.colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_fileName, style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text('${day.format(f.from!)} to ${day.format(f.to!)} · ${f.rows.length} lines'),
                const SizedBox(height: 12),
                Text('${plan.fresh.length} new', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text('${plan.known.length} already in KatGaya'
                    '${plan.joins.length + plan.pairs.length == 0 ? '' : ' · ${plan.joins.length + plan.pairs.length} between your own accounts'}'
                    '${plan.cardPayments.isEmpty ? '' : ' · ${plan.cardPayments.length} card bill payments'}'),
                if (f.closingBalance != null)
                  Text('Balance at the end: ${formatMoney(f.closingBalance!)}'),
              ],
            ),
          ),
        ),
      ),
      if (otherAccount)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            'This statement is for account ••${digits.substring(digits.length - 4)}, not '
            '••$mine. Check you picked the right file before importing.',
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
          ),
        ),
      if (plan.fresh.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text('Will be added', style: theme.textTheme.titleSmall),
        for (final (i, r) in plan.fresh.indexed)
          FadeSlideIn(
            index: i < 12 ? i + 1 : 12,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(plan.cardPayments[r] != null
                  ? 'Card bill payment · ${plan.cardPayments[r]!.displayName}'
                  : payeeFromDescription(r.description).ifEmpty(r.debit ? 'Payment' : 'Money received')),
              subtitle: Text('${day.format(r.date)} · ${r.description}', maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Text('${r.debit ? '−' : '+'}${formatMoney(r.amount)}',
                  style: theme.textTheme.titleSmall?.copyWith(
                      color: r.debit ? theme.colorScheme.onSurface : creditColor(context))),
            ),
          ),
      ],
    ];
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
