import 'package:material_ui/material_ui.dart';
import '../settings/email_screen.dart';
import '../settings/categories_screen.dart';
import '../settings/reminders_screen.dart';
import '../plans/insurance_screen.dart';
import '../plans/recurring_screen.dart';
import '../plans/budgets_screen.dart';

import '../../data/models.dart';
import '../accounts/account_check_screen.dart';
import '../accounts/account_form.dart';
import '../motion.dart';
import '../scopes.dart';
import '../review/review_screen.dart';
import '../settings/capture_screen.dart';
import '../settings/model_screen.dart';
import '../settings/settings_screen.dart';
import '../shell_nav.dart';
import '../transactions/txn_form.dart';
import '../widgets/common.dart';
import 'search.dart';

/// Search icon, shown in the Home tab's top bar.
class SearchButton extends StatelessWidget {
  const SearchButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Search',
      icon: const Icon(Icons.search),
      onPressed: () => openSearch(context),
    );
  }
}

/// Opens search; the chosen result switches tab and opens its item.
Future<void> openSearch(BuildContext context) async {
  final repo = RepoScope.read(context);
  final nav = ShellNav.of(context);
  final navigator = Navigator.of(context);
  final hit = await navigator.push<SearchHit>(MaterialPageRoute(
    builder: (_) => RepoScope(repo: repo, child: const SearchScreen()),
  ));
  if (hit == null) return;
  nav.goTo(hit.tab, month: hit.month);
  final open = hit.open;
  if (open == null) return;
  // Let the tab change settle so the item opens on top of the right tab.
  await Future<void>.delayed(Motion.medium);
  navigator.push(MaterialPageRoute<void>(
    builder: (context) => RepoScope(repo: repo, child: open(context)),
  ));
}

/// Places in the app that search knows about.
List<AppPlace> appPlaces() => [
      const AppPlace('Home', 'Available to spend and this month', Icons.home_outlined,
          Tabs.home, keywords: 'overview balance spendable dashboard'),
      const AppPlace('Transactions', 'Everything you spent and earned',
          Icons.receipt_long_outlined, Tabs.transactions,
          keywords: 'history expenses income spends'),
      const AppPlace('Accounts & cards', 'Bank balances and card dues',
          Icons.account_balance_outlined, Tabs.accounts,
          keywords: 'bank credit card due limit'),
      const AppPlace('Investments', 'FD, PPF, EPF, mutual funds…',
          Icons.savings_outlined, Tabs.invest,
          keywords: 'invest fd rd ppf epf epfo nps bonds mutual funds stocks gold sip'),
      const AppPlace('More', 'Extra features', Icons.apps, Tabs.more),
      AppPlace('Add transaction', 'Record an expense, income or transfer',
          Icons.add_circle_outline, Tabs.transactions,
          keywords: 'new expense income transfer spend record',
          open: (_) => const TxnForm()),
      AppPlace('Add bank account', 'Savings or current account',
          Icons.account_balance, Tabs.accounts,
          keywords: 'new account bank', open: (_) => const AccountForm(kind: AccountKind.bank)),
      AppPlace('Add credit card', 'Track dues and limit', Icons.credit_card,
          Tabs.accounts,
          keywords: 'new card credit', open: (_) => const AccountForm(kind: AccountKind.card)),
      AppPlace('Your accounts', 'Which accounts found in messages are yours',
          Icons.manage_search, Tabs.accounts,
          keywords: 'not mine wrong account merge same duplicate check confirm',
          open: (_) => const AccountCheckScreen()),
      AppPlace('Settings', 'Security, data and privacy', Icons.settings_outlined,
          Tabs.home,
          keywords: 'preferences options configuration',
          open: (_) => const SettingsScreen()),
      AppPlace('Change PIN', 'Settings › Security', Icons.pin_outlined, Tabs.home,
          keywords: 'password passcode security lock',
          open: (_) => const ChangePinScreen()),
      AppPlace('Fingerprint unlock', 'Settings › Security', Icons.fingerprint,
          Tabs.home,
          keywords: 'biometric security lock', open: (_) => const SettingsScreen()),
      AppPlace('Lock & auto-lock', 'Settings › Security', Icons.lock_outline,
          Tabs.home,
          keywords: 'security lock now timeout', open: (_) => const SettingsScreen()),
      AppPlace('Backup & restore', 'Settings › Data', Icons.backup_outlined,
          Tabs.home, keywords: 'export import', open: (_) => const SettingsScreen()),
      AppPlace('SMS & notification capture', 'Settings › Automatic capture',
          Icons.sms_outlined, Tabs.home,
          keywords: 'auto detect upi bank permission gpay phonepe scan',
          open: (_) => const CaptureScreen()),
      AppPlace('Smarter reading (on-device AI)', 'Settings › Automatic capture',
          Icons.auto_awesome_outlined, Tabs.home,
          keywords: 'ai model llm paisa merchant category offline',
          open: (_) => const ModelScreen()),
      AppPlace('Review new transactions', 'Captured from SMS and notifications',
          Icons.auto_awesome, Tabs.home,
          keywords: 'new captured detected check', open: (_) => const ReviewScreen()),
      AppPlace('Budgets', 'More › Budgets', Icons.pie_chart_outline, Tabs.more,
          keywords: 'limit alert spending', open: (_) => const BudgetsScreen()),
      AppPlace('Recurring', 'More › Recurring', Icons.event_repeat, Tabs.more,
          keywords: 'rent emi sip subscription salary bills due', open: (_) => const RecurringScreen()),
      AppPlace('Insurance', 'More › Insurance', Icons.health_and_safety_outlined, Tabs.more,
          keywords: 'policy premium health bike car term renewal cover', open: (_) => const InsuranceScreen()),
      AppPlace('Email (Gmail)', 'Settings › Email', Icons.mail_outline, Tabs.home,
          keywords: 'gmail imap mail app password inbox', open: (_) => const EmailScreen()),
      AppPlace('Reminders', 'Settings › Reminders', Icons.notifications_outlined, Tabs.home,
          keywords: 'notification alert remind', open: (_) => const RemindersScreen()),
      AppPlace('Categories', 'Settings › Categories', Icons.category_outlined, Tabs.home,
          keywords: 'category rename hide add', open: (_) => const CategoriesScreen()),
      const AppPlace('Reports', 'More › coming in phase 5', Icons.bar_chart,
          Tabs.more, keywords: 'charts graphs analysis'),
      const AppPlace('Export', 'More › coming in phase 5',
          Icons.table_view_outlined, Tabs.more, keywords: 'excel csv download'),
    ];

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _query = TextEditingController();
  final _places = appPlaces();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _choose(SearchHit hit) => Navigator.of(context).pop(hit);

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final theme = Theme.of(context);
    final q = _query.text;

    final hits = q.trim().isEmpty
        ? const <SearchHit>[]
        : runSearch(
            q,
            places: _places,
            accounts: repo.accounts(),
            balances: repo.balances(),
            transactions: repo.transactions(),
            categories: repo.categoryMap(),
          );
    final txns = repo.transactions(limit: 1);

    final sections = <(String, List<SearchHit>)>[
      ('Screens & settings', [for (final h in hits) if (h.kind == HitKind.screen) h]),
      ('Accounts & cards', [for (final h in hits) if (h.kind == HitKind.account) h]),
      ('Transactions', [for (final h in hits) if (h.kind == HitKind.transaction) h]),
    ].where((s) => s.$2.isNotEmpty).toList();

    var i = 0;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (hits.isNotEmpty) _choose(hits.first);
          },
          decoration: InputDecoration(
            hintText: txns.isEmpty
                ? 'Search screens and settings'
                : 'Search transactions, accounts, settings',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
          ),
        ),
        actions: [
          AnimatedSwitcher(
            duration: Motion.of(context, Motion.fast),
            transitionBuilder: fadeScaleTransition,
            child: q.isEmpty
                ? const SizedBox(key: ValueKey('none'), width: 48)
                : IconButton(
                    key: const ValueKey('clear'),
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(_query.clear),
                  ),
          ),
        ],
      ),
      body: AnimatedSwitcher(
        duration: Motion.of(context, Motion.fast),
        child: q.trim().isEmpty
            ? _Suggestions(
                key: const ValueKey('suggest'),
                places: _places.where((p) => p.open == null || p.title.startsWith('Add')).toList(),
                onPick: (p) => _choose(runSearch(p.title,
                        places: [p],
                        accounts: const [],
                        balances: const {},
                        transactions: const [],
                        categories: const {})
                    .first),
              )
            : hits.isEmpty
                ? EmptyState(
                    key: const ValueKey('empty'),
                    icon: Icons.search_off,
                    title: 'Nothing found',
                    message: 'Try a merchant, amount, tag, account or setting.',
                  )
                : ListView(
                    key: const ValueKey('results'),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      for (final (title, list) in sections) ...[
                        SectionHeader(title),
                        for (final h in list)
                          FadeSlideIn(
                            key: ValueKey(h.id),
                            index: i++,
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: theme.colorScheme.surfaceContainerHigh,
                                child: Icon(h.icon, size: 20),
                              ),
                              title: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(h.subtitle,
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
                              trailing: h.trailing == null
                                  ? const Icon(Icons.north_west, size: 18)
                                  : Text(h.trailing!, style: theme.textTheme.titleSmall),
                              onTap: () => _choose(h),
                            ),
                          ),
                      ],
                    ],
                  ),
      ),
    );
  }
}

class _Suggestions extends StatelessWidget {
  const _Suggestions({super.key, required this.places, required this.onPick});

  final List<AppPlace> places;
  final ValueChanged<AppPlace> onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FadeSlideIn(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in places)
                ActionChip(
                  avatar: Icon(p.icon, size: 18),
                  label: Text(p.title),
                  onPressed: () => onPick(p),
                ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        FadeSlideIn(
          index: 2,
          child: Text(
            'Search by merchant, note, tag, category, account, payment method '
            'or amount (like 499 or ₹1,200), or by any setting.',
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}
