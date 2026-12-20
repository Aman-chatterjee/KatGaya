import 'package:material_ui/material_ui.dart';

import '../../core/phone_files.dart';
import '../../import/statement_reader.dart';
import '../../invest/broker.dart';
import '../../invest/epf.dart';
import '../../invest/invest_import.dart';
import '../../invest/investment.dart';
import '../scopes.dart';
import '../widgets/dialogs.dart';
import 'investment_detail.dart';
import 'investment_form.dart';

/// What a file you import is.
enum InvestFile { epfPassbook, growwReport, growwFunds }

/// "Add investment": the kinds you enter (FD, RD, PPF, mutual funds,
/// bonds, gold), your EPF from its passbook, and stocks (Groww's report, or
/// by hand for another app).
Future<void> showAddInvestment(BuildContext context) async {
  final repo = RepoScope.read(context);
  void openForm(InvestType t) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => RepoScope(repo: repo, child: InvestmentForm(type: t))));

  final choice = await showKatSheet<Object>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      // EPF comes from its passbook: a small upload mark says so.
      Widget tile(InvestType t, {Object? pick, bool upload = false}) => Card(
            margin: EdgeInsets.zero,
            color: scheme.surfaceContainerHigh,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => Navigator.of(context).pop(pick ?? t),
              child: Stack(children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(investIcon(t), color: scheme.primary),
                      const SizedBox(height: 6),
                      Text(t.label,
                          textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge),
                    ]),
                  ),
                ),
                if (upload)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Icon(Icons.upload_file_outlined, size: 16, color: scheme.onSurfaceVariant),
                  ),
              ]),
            ),
          );
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Add an investment', style: theme.textTheme.titleLarge),
              const SizedBox(height: 16),
              GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 1.25,
                children: [
                  for (final t in InvestType.entered)
                    if (t != InvestType.mutualFund) tile(t),
                ],
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                color: scheme.surfaceContainerHigh,
                child: Column(children: [
                  ListTile(
                    leading: Icon(investIcon(InvestType.epf), color: scheme.primary),
                    title: const Text('EPF'),
                    subtitle: const Text('From your passbook PDF (EPFO site or UMANG)'),
                    trailing: const Icon(Icons.upload_file_outlined),
                    onTap: () => Navigator.of(context).pop(InvestFile.epfPassbook),
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  ListTile(
                    leading: Icon(investIcon(InvestType.stocks), color: scheme.primary),
                    title: const Text('Stocks / Mutual funds'),
                    subtitle: const Text('From your Groww report, or by hand'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).pop(InvestType.stocks),
                  ),
                ]),
              ),
            ],
          ),
        ),
      );
    },
  );
  if (!context.mounted || choice == null) return;
  if (choice is InvestFile) return importInvestmentFile(context, choice);
  if (choice == InvestType.stocks) return _addStocks(context, openForm);
  openForm(choice as InvestType);
}

/// The broker apps whose reports KatGaya reads.
const _readsReports = {'Groww'};

/// Stocks or mutual funds, and which app they're in. Groww's report is
/// read; for another app you fill in the usual form.
Future<void> _addStocks(BuildContext context, void Function(InvestType) openForm) async {
  var what = InvestType.stocks;
  var broker = _readsReports.first;
  final go = await showKatSheet<bool>(
    context: context,
    builder: (context) => StatefulBuilder(builder: (context, setState) {
      final theme = Theme.of(context);
      final reads = _readsReports.contains(broker);
      final funds = what == InvestType.mutualFund;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Stocks / Mutual funds', style: theme.textTheme.titleLarge),
              const SizedBox(height: 16),
              DropdownButtonFormField<InvestType>(
                initialValue: what,
                decoration: const InputDecoration(labelText: 'What'),
                items: const [
                  DropdownMenuItem(value: InvestType.stocks, child: Text('Stocks')),
                  DropdownMenuItem(value: InvestType.mutualFund, child: Text('Mutual funds')),
                ],
                onChanged: (t) => setState(() => what = t ?? what),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: broker,
                decoration: const InputDecoration(labelText: 'Held in'),
                items: [
                  for (final b in [..._readsReports, 'Another app'])
                    DropdownMenuItem(value: b, child: Text(b)),
                ],
                onChanged: (b) => setState(() => broker = b ?? broker),
              ),
              const SizedBox(height: 12),
              Text(
                reads
                    ? funds
                        ? 'In the $broker app, open Reports and download the mutual funds holdings statement '
                            '(Excel). KatGaya reads your funds and their value from it.'
                        : 'In the $broker app, open Reports and download the Stocks P&L report (Excel). '
                            'KatGaya reads what you hold from it, at the prices on its date.'
                    : 'Reports from other apps can\'t be read yet. Enter what you\'ve put in and what it\'s '
                        'worth today, and update the value now and then.',
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(true),
                icon: Icon(reads ? Icons.upload_file_outlined : Icons.edit_outlined),
                label: Text(reads ? 'Pick the report' : 'Enter the details'),
              ),
            ],
          ),
        ),
      );
    }),
  );
  if (!context.mounted || go != true) return;
  if (!_readsReports.contains(broker)) return openForm(what);
  return importInvestmentFile(
      context, what == InvestType.mutualFund ? InvestFile.growwFunds : InvestFile.growwReport);
}

/// The icon for each kind of investment.
IconData investIcon(InvestType t) => switch (t) {
      InvestType.fd => Icons.savings_outlined,
      InvestType.rd => Icons.event_repeat,
      InvestType.ppf || InvestType.epf || InvestType.nps => Icons.account_balance_outlined,
      InvestType.mutualFund => Icons.pie_chart_outline,
      InvestType.stocks => Icons.show_chart,
      InvestType.bond => Icons.receipt_long_outlined,
      InvestType.sgb || InvestType.gold => Icons.workspace_premium_outlined,
      InvestType.other => Icons.savings_outlined,
    };

/// Picks the [kind] of file and reads it into your investments, then
/// opens the investment.
Future<void> importInvestmentFile(BuildContext context, InvestFile kind) async {
  final repo = RepoScope.read(context);
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context);
  void say(String s) => messenger.showSnackBar(SnackBar(content: Text(s)));

  final picked = await const PhoneFiles().pick();
  if (picked == null) return;
  final (name, bytes) = picked;
  final isPdf = bytes.length > 4 && bytes[0] == 0x25 && bytes[1] == 0x50 && bytes[2] == 0x44 && bytes[3] == 0x46;
  final isXlsx = bytes.length > 2 && bytes[0] == 0x50 && bytes[1] == 0x4B;
  if (kind == InvestFile.epfPassbook && !isPdf) {
    return say('"$name" isn\'t a PDF. Pick the EPF passbook PDF from the EPFO site or UMANG.');
  }
  if (kind != InvestFile.epfPassbook && !isXlsx) {
    return say('"$name" isn\'t an Excel file. Pick the ${kind == InvestFile.growwFunds ? 'mutual funds holdings '
        'statement' : 'Stocks P&L report'} (Excel) from Reports in Groww.');
  }
  try {
    final String id;
    final String done;
    if (kind == InvestFile.epfPassbook) {
      final (text, error) = await const PhoneFiles().pdfText(bytes);
      if (text == null) {
        return say(error == 'password'
            ? 'This PDF has a password. EPF passbooks don\'t, so it may be another document.'
            : 'Couldn\'t open this PDF ($error).');
      }
      final book = parseEpfPassbook(text);
      final a = importEpfPassbook(repo, book);
      id = a.id;
      done = 'EPF passbook for ${book.year}-${(book.year + 1) % 100} added to ${a.name}';
    } else {
      final rows = readXlsxRows(bytes, allSheets: true);
      final h = kind == InvestFile.growwFunds ? parseGrowwFunds(rows, DateTime.now()) : parseGrowwHoldings(rows);
      final a = importBrokerHoldings(repo, h);
      id = a.id;
      done = h.items.isEmpty
          ? 'Nothing held in this report: ${a.name} is now ₹0'
          : '${h.items.length} ${h.funds ? 'fund' : 'holding'}${h.items.length == 1 ? '' : 's'} added to ${a.name}';
    }
    say(done);
    nav.push(MaterialPageRoute<void>(builder: (_) => RepoScope(repo: repo, child: InvestmentDetail(accountId: id))));
  } on EpfReadError catch (e) {
    say(e.message);
  } on BrokerReadError catch (e) {
    say(e.message);
  } on StatementReadError catch (e) {
    say(e.message);
  } catch (e) {
    say('Couldn\'t read "$name" ($e).');
  }
}
