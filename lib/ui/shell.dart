import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../backup/backup.dart';
import 'widgets/dialogs.dart';

import '../capture/capture_service.dart';
import '../data/models.dart';
import 'accounts/account_form.dart';
import 'accounts/accounts_tab.dart';
import 'home/home_tab.dart';
import 'invest/invest_tab.dart';
import '../data/repository.dart';
import '../email/email_service.dart';
import '../plans/reminders.dart';
import 'more/more_tab.dart';
import 'motion.dart';
import 'scopes.dart';
import 'settings/capture_setup_screen.dart';
import 'shell_nav.dart';
import 'transactions/transactions_tab.dart';
import 'transactions/txn_form.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final _pages = PageController();
  final _transactionsMonth = ValueNotifier<DateTime?>(null);
  int _index = 0;
  late final AppLifecycleListener _lifecycle;
  Repository? _repo;
  Timer? _remindersSoon;

  /// Something changed (a policy, a payment...): plan reminders again soon.
  void _repoChanged() {
    _remindersSoon?.cancel();
    _remindersSoon = Timer(const Duration(seconds: 3), () {
      final repo = _repo;
      if (repo != null) ReminderService.instance.refresh(repo);
    });
  }

  @override
  void initState() {
    super.initState();
    // New SMS and notifications are filed in whenever the app is open
    // and unlocked: now, on every return to the app, and as they arrive.
    _lifecycle = AppLifecycleListener(onResume: _capture);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final repo = RepoScope.read(context);
      CaptureController.instance.attach(repo);
      _repo = repo..addListener(_repoChanged);
      _capture();
      // One-time: offer automatic capture right after PIN setup (or on
      // the first unlock after updating).
      if (repo.meta(CaptureSetupScreen.seenKey) == null) {
        Navigator.of(context).push(MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => RepoScope(repo: repo, child: const CaptureSetupScreen()),
        ));
      }
    });
  }

  Future<void> _capture() async {
    var added = await CaptureController.instance.sync();
    if (!mounted) return;
    final repo = _repo;
    // Gmail, if it's on (at most every 15 minutes).
    if (repo != null) added += (await EmailService.instance.check(repo))?.added ?? 0;
    // The weekly backup, if it's on and due.
    if (repo != null) await Backup.instance.runIfDue(repo);
    if (!mounted) return;
    // New payments may settle a bill or a premium; then reminders are
    // planned afresh and handed to Android.
    if (repo != null) await ReminderService.instance.refresh(repo);
    if (!mounted || added == 0) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(added == 1
            ? '1 new transaction captured'
            : '$added new transactions captured'),
      ));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _remindersSoon?.cancel();
    _repo?.removeListener(_repoChanged);
    CaptureController.instance.attach(null);
    _pages.dispose();
    _transactionsMonth.dispose();
    super.dispose();
  }

  void _navigate(int tab, {DateTime? month}) {
    if (month != null) _transactionsMonth.value = month;
    _goTo(tab);
  }

  /// Tapping a tab slides to it; neighbours animate, far tabs jump.
  void _goTo(int i) {
    if (i == _index) return;
    if ((i - _index).abs() == 1) {
      _pages.animateToPage(i,
          duration: Motion.of(context, Motion.medium), curve: Motion.move);
    } else {
      _pages.jumpToPage(i);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [
      HomeTab(
          onSeeAll: () => _goTo(1), onOpenAccounts: () => _goTo(2), onOpenInvest: () => _goTo(3)),
      TransactionsTab(jumpToMonth: _transactionsMonth),
      const AccountsTab(),
      const InvestTab(),
      const MoreTab(),
    ];
    return ShellNav(
      goTo: _navigate,
      transactionsMonth: _transactionsMonth,
      child: Scaffold(
      // Swipe left/right to change tab. Each tab keeps its state (scroll
      // position, chosen month) while off screen.
      body: PageView(
        controller: _pages,
        onPageChanged: (i) => setState(() => _index = i),
        children: [for (final t in tabs) _KeepAlive(child: t)],
      ),
      // The button scales/fades when its action changes between tabs.
      floatingActionButton: AnimatedSwitcher(
        duration: Motion.of(context, Motion.medium),
        switchInCurve: Motion.enter,
        switchOutCurve: Motion.exit,
        transitionBuilder: (child, a) => ScaleTransition(
            scale: a, child: FadeTransition(opacity: a, child: child)),
        child: switch (_index) {
          0 || 1 => FloatingActionButton.extended(
              key: const ValueKey('add-txn'),
              heroTag: 'add-txn',
              onPressed: () => openNewTransaction(context),
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          2 => FloatingActionButton.extended(
              key: const ValueKey('add-account'),
              heroTag: 'add-account',
              onPressed: () => openNewAccount(context),
              icon: const Icon(Icons.add),
              label: const Text('Add account'),
            ),
          3 => FloatingActionButton.extended(
              key: const ValueKey('add-investment'),
              heroTag: 'add-investment',
              onPressed: () => openNewInvestment(context),
              icon: const Icon(Icons.add),
              label: const Text('Add investment'),
            ),
          _ => const SizedBox.shrink(key: ValueKey('none')),
        },
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _goTo,
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Home'),
          NavigationDestination(
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long),
              label: 'Transactions'),
          NavigationDestination(
              icon: Icon(Icons.account_balance_outlined),
              selectedIcon: Icon(Icons.account_balance),
              label: 'Accounts'),
          NavigationDestination(
              icon: Icon(Icons.savings_outlined),
              selectedIcon: Icon(Icons.savings),
              label: 'Invest'),
          NavigationDestination(
              icon: Icon(Icons.more_horiz), label: 'More'),
        ],
      ),
    ));
  }
}

class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});

  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// Opens the add-transaction form, or asks for an account first.
Future<void> openNewTransaction(BuildContext context) async {
  final repo = RepoScope.read(context);
  if (repo.accounts().isEmpty) {
    final add = await showKatDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add an account first'),
        content: const Text(
            'Transactions are paid from a bank account or credit card. '
            'Add one to get started.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Add account')),
        ],
      ),
    );
    if (add == true && context.mounted) await openNewAccount(context);
    return;
  }
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => RepoScope(repo: repo, child: const TxnForm()),
  ));
}

/// Asks bank account or credit card, then opens the form.
Future<void> openNewAccount(BuildContext context) async {
  final repo = RepoScope.read(context);
  final kind = await showKatSheet<AccountKind>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.account_balance),
            title: const Text('Bank account'),
            subtitle: const Text('Savings or current account'),
            onTap: () => Navigator.pop(context, AccountKind.bank),
          ),
          ListTile(
            leading: const Icon(Icons.credit_card),
            title: const Text('Credit card'),
            subtitle: const Text('Track its due and available limit'),
            onTap: () => Navigator.pop(context, AccountKind.card),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (kind == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => RepoScope(repo: repo, child: AccountForm(kind: kind)),
  ));
}
