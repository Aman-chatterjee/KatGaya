import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import '../../core/money.dart';
import '../../data/models.dart';
import '../accounts/account_form.dart';
import '../transactions/txn_form.dart';

/// Tab positions in the home shell.
abstract final class Tabs {
  static const home = 0;
  static const transactions = 1;
  static const accounts = 2;
  static const invest = 3;
  static const more = 4;
}

enum HitKind { screen, account, transaction }

/// One search result. Choosing it switches to [tab] and then, if set,
/// opens [open] on top (a form, Settings…). [month] tells the
/// Transactions tab which month to show.
class SearchHit {
  const SearchHit({
    required this.id,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tab,
    this.trailing,
    this.month,
    this.open,
  });

  final String id;
  final HitKind kind;
  final String title;
  final String subtitle;
  final IconData icon;
  final int tab;
  final String? trailing;
  final DateTime? month;
  final WidgetBuilder? open;
}

/// A place in the app that search can jump to.
class AppPlace {
  const AppPlace(this.title, this.subtitle, this.icon, this.tab,
      {this.keywords = '', this.open});

  final String title;
  final String subtitle;
  final IconData icon;
  final int tab;
  final String keywords;
  final WidgetBuilder? open;
}

String _norm(String s) => s.toLowerCase().trim();

/// Every word of the query must appear somewhere in [haystack].
bool _matches(List<String> words, String haystack) {
  final h = _norm(haystack);
  return words.every(h.contains);
}

/// Searches screens and settings, accounts and cards, and transactions
/// (title, note, tags, category, account, method and amount).
List<SearchHit> runSearch(
  String query, {
  required List<AppPlace> places,
  required List<Account> accounts,
  required Map<String, int> balances,
  required List<Txn> transactions,
  required Map<String, Category> categories,
  int maxTransactions = 60,
}) {
  final words = _norm(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  // "₹1,200" and "1200" both find a ₹1,200 transaction.
  final digits = query.replaceAll(RegExp(r'[^0-9.]'), '');
  final amountQuery = digits.isNotEmpty && RegExp(r'^[\d.,₹\s]+$').hasMatch(query.trim());

  final hits = <SearchHit>[];

  for (final p in places) {
    if (_matches(words, '${p.title} ${p.subtitle} ${p.keywords}')) {
      hits.add(SearchHit(
        id: 'place-${p.title}',
        kind: HitKind.screen,
        title: p.title,
        subtitle: p.subtitle,
        icon: p.icon,
        tab: p.tab,
        open: p.open,
      ));
    }
  }

  final byId = {for (final a in accounts) a.id: a};
  for (final a in accounts.where((a) => !a.archived)) {
    final text = '${a.name} ${a.institution} ${a.last4} ${a.kind.label}';
    if (_matches(words, text)) {
      final bal = balances[a.id] ?? 0;
      hits.add(SearchHit(
        id: 'acc-${a.id}',
        kind: HitKind.account,
        title: a.name,
        subtitle: [
          a.kind.label,
          if (a.institution.isNotEmpty) a.institution,
          if (a.last4.isNotEmpty) '•• ${a.last4}',
        ].join(' · '),
        icon: a.kind == AccountKind.card ? Icons.credit_card : Icons.account_balance,
        tab: Tabs.accounts,
        trailing: a.kind == AccountKind.card
            ? '${formatMoney(-bal)} due'
            : formatMoney(bal),
        open: (_) => AccountForm(kind: a.kind, account: a),
      ));
    }
  }

  var found = 0;
  for (final t in transactions) {
    if (found >= maxTransactions) break;
    final cat = t.categoryId == null ? null : categories[t.categoryId];
    final from = byId[t.accountId];
    final to = t.toAccountId == null ? null : byId[t.toAccountId];
    final text = [
      t.title, t.note, t.tags.join(' '), cat?.name ?? '', from?.name ?? '',
      to?.name ?? '', t.method.label, t.type.label,
    ].join(' ');
    final rupees = (t.amount / 100).toStringAsFixed(t.amount % 100 == 0 ? 0 : 2);
    final hit = amountQuery
        ? rupees.startsWith(digits) || _matches(words, text)
        : _matches(words, text);
    if (!hit) continue;
    found++;
    final title = t.title.isNotEmpty
        ? t.title
        : (cat?.name ?? (t.type == TxType.transfer ? 'Transfer' : t.type.label));
    hits.add(SearchHit(
      id: 'txn-${t.id}',
      kind: HitKind.transaction,
      title: title,
      subtitle: [
        formatDate(t.occurredAt),
        if (t.type == TxType.transfer)
          '${from?.name ?? '?'} → ${to?.name ?? '?'}'
        else if (from != null)
          from.name,
        if (cat != null && t.title.isNotEmpty) cat.name,
      ].join(' · '),
      icon: t.type == TxType.transfer
          ? Icons.swap_horiz
          : t.type == TxType.income
              ? Icons.south_west
              : Icons.north_east,
      tab: Tabs.transactions,
      month: monthStart(t.occurredAt),
      open: (_) => TxnForm(txn: t),
      trailing: '${switch (t.type) {
        TxType.income => '+',
        TxType.expense => '−',
        TxType.transfer => '',
      }}${formatMoney(t.amount)}',
    ));
  }
  return hits;
}
