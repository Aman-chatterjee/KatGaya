import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/models.dart';
import '../../data/plans.dart';
import '../../data/repository.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import '../widgets/hiding_scaffold.dart';
import 'notify_permission.dart';

/// Where a budget stands this month.
class BudgetUse {
  const BudgetUse(this.budget, this.spent, this.name);
  final Budget budget;
  final int spent;
  final String name;

  double get share => budget.amount <= 0 ? 0 : spent / budget.amount;
  int get left => budget.amount - spent;

  static List<BudgetUse> of(Repository repo, DateTime now) {
    final month = DateTime(now.year, now.month);
    final spent = repo.spentByCategory(month, DateTime(now.year, now.month + 1));
    // Same figure as Home's month card (refunds taken off).
    final total = repo.totals(month, DateTime(now.year, now.month + 1)).spent;
    final names = repo.categoryMap();
    final out = [
      for (final b in repo.budgets())
        BudgetUse(b, b.overall ? total : spent[b.categoryId] ?? 0,
            b.overall ? 'All spending' : names[b.categoryId]?.name ?? 'Category'),
    ]..sort((a, b) => a.budget.overall ? -1 : b.budget.overall ? 1 : b.share.compareTo(a.share));
    return out;
  }
}

/// Theme colour for how far through a budget is.
Color budgetColor(BuildContext context, double share) {
  final s = Theme.of(context).colorScheme;
  return share >= 1 ? s.error : share >= 0.8 ? s.tertiary : s.primary;
}

/// Monthly limits, overall and per category.
class BudgetsScreen extends StatelessWidget {
  const BudgetsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final now = DateTime.now();
    final uses = BudgetUse.of(repo, now);
    final daysLeft = DateTime(now.year, now.month + 1, 0).day - now.day + 1;
    var i = 0;
    Widget item(Widget w) => FadeSlideIn(index: i++, child: w);

    return HidingAppBarScaffold(
      appBar: AppBar(title: Text('Budgets · ${DateFormat('MMMM').format(now)}')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'add-budget',
        onPressed: () => editBudget(context),
        icon: const Icon(Icons.add),
        label: const Text('Add budget'),
      ),
      body: uses.isEmpty
          ? const EmptyState(
              icon: Icons.pie_chart_outline,
              title: 'No budgets yet',
              message: 'Set a monthly limit for all your spending, or for food, shopping and the '
                  'rest. You\'ll be told at 80% and 100%.',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                for (final u in uses)
                  item(Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => editBudget(context, u.budget),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: BudgetBar(use: u, daysLeft: daysLeft, big: u.budget.overall),
                      ),
                    ),
                  )),
                item(Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text('Money put into investments doesn\'t count as spending.',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                )),
              ],
            ),
    );
  }
}

/// A budget's name, bar and what's left.
class BudgetBar extends StatelessWidget {
  const BudgetBar({super.key, required this.use, required this.daysLeft, this.big = false});

  final BudgetUse use;
  final int daysLeft;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = budgetColor(context, use.share);
    final left = use.left;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(use.name, style: big ? theme.textTheme.titleMedium : theme.textTheme.titleSmall),
            ),
            Text('${formatMoney(use.spent)} of ${formatMoney(use.budget.amount)}',
                style: theme.textTheme.bodyMedium),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: use.share.clamp(0.0, 1.0),
            minHeight: big ? 10 : 6,
            color: color,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          left >= 0
              ? '${formatMoney(left)} left · about ${formatMoney(left ~/ daysLeft)} a day for the rest of the month'
              : '${formatMoney(-left)} over',
          style: theme.textTheme.bodySmall?.copyWith(
              color: left >= 0 ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.error),
        ),
      ],
    );
  }
}

/// Adds a budget, or changes / removes [budget].
Future<void> editBudget(BuildContext context, [Budget? budget]) async {
  final repo = RepoScope.read(context);
  final taken = {for (final b in repo.budgets()) b.categoryId};
  final cats = repo.categories(TxType.expense).where((c) => c.id != 'investment').toList();
  String category = budget?.categoryId ?? (taken.contains('') ? cats.firstWhere((c) => !taken.contains(c.id), orElse: () => cats.first).id : '');
  final amount = TextEditingController(text: budget == null ? '' : rupeesForInput(budget.amount));
  final formKey = GlobalKey<FormState>();
  final result = await showKatDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(budget == null ? 'New budget' : 'Budget'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: category,
                decoration: const InputDecoration(labelText: 'For'),
                items: [
                  if (budget == null ? !taken.contains('') : budget.overall)
                    const DropdownMenuItem(value: '', child: Text('All spending')),
                  for (final c in cats)
                    if (budget == null ? !taken.contains(c.id) : budget.categoryId == c.id)
                      DropdownMenuItem(value: c.id, child: Text(c.name)),
                ],
                onChanged: budget != null ? null : (v) => setState(() => category = v ?? category),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: amount,
                autofocus: budget == null,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                decoration: const InputDecoration(labelText: 'A month', prefixText: '₹ '),
                validator: (v) => (parseRupees(v ?? '') ?? 0) <= 0 ? 'Enter an amount' : null,
              ),
            ],
          ),
        ),
        actions: [
          if (budget != null)
            TextButton(onPressed: () => Navigator.pop(context, 'delete'), child: const Text('Remove')),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(context, 'save');
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  if (result == 'delete') {
    repo.deleteBudget(budget!.categoryId);
  } else if (result == 'save') {
    repo.saveBudget(Budget(category, parseRupees(amount.text)!));
    if (context.mounted) await offerNotifications(context);
  }
}
