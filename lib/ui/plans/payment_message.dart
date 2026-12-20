import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/models.dart';
import '../scopes.dart';
import '../widgets/dialogs.dart';

/// Shows what a payment was read from: the SMS or notification, or the
/// line of the bank statement it was imported from.
Future<void> showPaymentMessage(BuildContext context, Txn t) {
  final repo = RepoScope.read(context);
  final account = repo.account(t.accountId);
  const statement = 'From your bank statement:';
  final (label, text) = t.raw.trim().isNotEmpty
      ? ('The message', t.raw.trim())
      : t.note.startsWith(statement)
          ? ('The bank statement line', t.note.substring(statement.length).trim())
          : ('Message', '');
  return showKatSheet<void>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                [
                  formatMoney(t.amount),
                  DateFormat('d MMM yyyy, h:mm a').format(t.occurredAt),
                  if (account != null) account.displayName,
                ].join(' · '),
                style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Text(label, style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary)),
              const SizedBox(height: 6),
              if (text.isEmpty)
                Text('No message was saved with this payment. It was added by hand or before KatGaya kept messages.',
                    style: theme.textTheme.bodyMedium)
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(text, style: theme.textTheme.bodyMedium),
                ),
              if (t.note.trim().isNotEmpty && !t.note.startsWith(statement)) ...[
                const SizedBox(height: 12),
                Text('Your note: ${t.note}', style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
      );
    },
  );
}

/// A payment as one tappable line: date, amount, and a way to its message.
class PaymentLine extends StatelessWidget {
  const PaymentLine(this.t, {super.key, this.color});

  final Txn t;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(color: color);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => showPaymentMessage(context, t),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(Icons.sms_outlined, size: 16, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${DateFormat('d MMM yyyy').format(t.occurredAt)} · ${t.title}',
                  overflow: TextOverflow.ellipsis, style: style),
            ),
            const SizedBox(width: 8),
            Text(formatMoney(t.amount), style: style),
          ],
        ),
      ),
    );
  }
}
