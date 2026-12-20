import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/models.dart';
import '../motion.dart';

const _categoryIcons = <String, IconData>{
  'restaurant': Icons.restaurant,
  'cart': Icons.shopping_cart,
  'bus': Icons.directions_bus,
  'fuel': Icons.local_gas_station,
  'bag': Icons.shopping_bag,
  'bolt': Icons.bolt,
  'home': Icons.home,
  'health': Icons.medical_services,
  'movie': Icons.movie,
  'flight': Icons.flight,
  'school': Icons.school,
  'subscriptions': Icons.subscriptions,
  'spa': Icons.spa,
  'gift': Icons.card_giftcard,
  'bank': Icons.account_balance,
  'shield': Icons.shield,
  'savings': Icons.savings,
  'people': Icons.people_alt_outlined,
  'untracked': Icons.help_outline,
  'work': Icons.work,
  'percent': Icons.percent,
  'undo': Icons.undo,
  'star': Icons.star,
  'other': Icons.category,
  'atm': Icons.local_atm,
};

IconData categoryIcon(String key) => _categoryIcons[key] ?? Icons.category;

/// Icons a category can have, by key.
List<String> get categoryIconKeys => _categoryIcons.keys.where((k) => k != 'untracked').toList();

/// Red for money going out, green for money coming in.
Color debitColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFEF9A9A)
        : const Color(0xFFC62828);

Color creditColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFA5D6A7)
        : const Color(0xFF2E7D32);

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FadeSlideIn(child: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text(title,
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text(message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    ));
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(title,
                style: theme.textTheme.titleSmall
                    ?.copyWith(color: theme.colorScheme.primary)),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// One row in a transaction list.
class TxnTile extends StatelessWidget {
  const TxnTile({
    super.key,
    required this.txn,
    required this.accounts,
    required this.categories,
    this.onTap,
  });

  final Txn txn;
  final Map<String, Account> accounts;
  final Map<String, Category> categories;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final category = categories[txn.categoryId];
    final from = accounts[txn.accountId];
    final to = accounts[txn.toAccountId];

    final IconData icon;
    final Color color;
    final String title;
    final String subtitle;
    final String amount;
    final Color amountColor;

    switch (txn.type) {
      case TxType.transfer:
        icon = Icons.swap_horiz;
        color = theme.colorScheme.secondary;
        title = txn.title.isNotEmpty ? txn.title : 'Transfer';
        subtitle = '${from?.name ?? '?'} → ${to?.name ?? '?'}';
        amount = formatMoney(txn.amount);
        amountColor = theme.colorScheme.onSurface;
      case TxType.expense:
      case TxType.income:
        icon = categoryIcon(category?.icon ?? 'other');
        color = Color(category?.color ?? 0xFFB0BEC5);
        title = txn.title.isNotEmpty ? txn.title : (category?.name ?? '');
        subtitle = [category?.name, from?.name]
            .whereType<String>()
            .join(' · ');
        final out = txn.type == TxType.expense;
        amount = '${out ? '−' : '+'}${formatMoney(txn.amount)}';
        amountColor = out ? debitColor(context) : creditColor(context);
    }

    return ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: 0.18),
        child: Icon(icon, color: color),
      ),
      title: Row(
        children: [
          Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (txn.isNew) ...[
            const SizedBox(width: 6),
            Badge(label: const Text('New'), backgroundColor: theme.colorScheme.tertiary),
          ],
        ],
      ),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Text(amount,
          style: theme.textTheme.titleMedium?.copyWith(color: amountColor)),
    );
  }
}
