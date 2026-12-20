import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/repository.dart';
import '../motion.dart';
import '../plans/budgets_screen.dart';
import '../plans/insurance_screen.dart';
import '../plans/recurring_screen.dart';
import '../reports/export_screen.dart';
import '../reports/reports_screen.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';

/// Extra features of KatGaya, each with where it stands right now.
/// Settings live behind the gear icon on Home.
class MoreTab extends StatelessWidget {
  const MoreTab({super.key, this.now});

  /// For tests; the real clock otherwise.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final at = now ?? DateTime.now();
    var i = 0;
    Widget item(Widget w) => FadeSlideIn(index: i++, child: w);
    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('More')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          item(const SectionHeader('Plan')),
          item(_FeatureTile(Icons.pie_chart_outline, 'Budgets', 'Monthly limits, alerts at 80% and 100%',
              _budgets(repo, at), BudgetsScreen.new)),
          item(_FeatureTile(Icons.event_repeat, 'Recurring', 'Rent, SIPs, EMIs, subscriptions, salary',
              _recurring(repo), RecurringScreen.new)),
          item(_FeatureTile(Icons.health_and_safety_outlined, 'Insurance', 'Policies, premiums and renewals',
              _insurance(repo), InsuranceScreen.new)),
          item(const SectionHeader('Your data')),
          item(_FeatureTile(Icons.bar_chart, 'Reports', 'Where your money goes, month by month',
              _reports(repo, at), ReportsScreen.new)),
          item(_FeatureTile(Icons.table_view_outlined, 'Export', 'Excel or CSV for any dates',
              _export(repo, at), ExportScreen.new)),
        ],
      ),
    );
  }

  static String? _budgets(Repository repo, DateTime at) {
    final uses = BudgetUse.of(repo, at);
    if (uses.isEmpty) return null;
    final top = uses.first;
    return '${formatMoney(top.spent)} of ${formatMoney(top.budget.amount)} used'
        '${top.budget.overall ? '' : ' · ${top.name}'}';
  }

  static String? _recurring(Repository repo) {
    final all = repo.recurring()..sort((a, b) => a.nextDue.compareTo(b.nextDue));
    if (all.isEmpty) return null;
    final next = all.first;
    return '${all.length} active · next ${next.title}, ${DateFormat('d MMM').format(next.nextDue)}';
  }

  static String? _insurance(Repository repo) {
    final policies = repo.policies();
    if (policies.isEmpty) return null;
    final c = CoverSummary(policies);
    return '${policies.length} ${policies.length == 1 ? 'policy' : 'policies'}'
        '${c.next?.renewal == null ? '' : ' · renews ${DateFormat('d MMM').format(c.next!.renewal!)}'}';
  }

  static String _reports(Repository repo, DateTime at) {
    final m = repo.totals(DateTime(at.year, at.month), DateTime(at.year, at.month + 1));
    return '${formatMoney(m.spent)} spent in ${DateFormat('MMMM').format(at)}';
  }

  static String _export(Repository repo, DateTime at) {
    final n = repo.transactions(from: DateTime(at.year, at.month), to: DateTime(at.year, at.month + 1)).length;
    return '$n ${n == 1 ? 'transaction' : 'transactions'} this month';
  }
}

class _FeatureTile extends StatelessWidget {
  const _FeatureTile(this.icon, this.title, this.description, this.status, this.screen);

  final IconData icon;
  final String title;
  final String description;

  /// Where it stands now; null when nothing is set up yet.
  final String? status;
  final Widget Function({Key? key}) screen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      color: scheme.surfaceContainerHigh,
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          final repo = RepoScope.read(context);
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => RepoScope(repo: repo, child: screen())));
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, size: 26, color: scheme.onPrimaryContainer),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                    const SizedBox(height: 4),
                    Text(status ?? 'Not set up yet',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge
                            ?.copyWith(color: status == null ? scheme.onSurfaceVariant : scheme.primary)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
