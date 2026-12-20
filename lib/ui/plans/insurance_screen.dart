import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/plans.dart';
import '../../email/email_service.dart' show updatePolicyFrom;
import '../../plans/matching.dart';
import '../../plans/reminders.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';
import '../widgets/dialogs.dart';
import 'payment_message.dart';
import 'policy_form.dart';

/// Totals for the Insurance screen and the Home card.
class CoverSummary {
  CoverSummary(List<Policy> policies)
      : cover = policies.fold(0, (s, p) => s + p.sumInsured),
        parts = _parts(policies),
        yearly = policies.fold(0, (s, p) => s + p.yearlyPremium),
        next = (policies.where((p) => p.renewal != null).toList()
              ..sort((a, b) => a.renewal!.compareTo(b.renewal!)))
            .firstOrNull;

  final int cover;
  final int yearly;
  final Policy? next;

  /// Cover by kind, never added across kinds: health cover is what's paid
  /// for hospital bills, a vehicle's is what the vehicle is worth (IDV).
  /// People first, then things.
  final List<(String, int)> parts;

  static String kindOf(PolicyType t) => switch (t) {
        PolicyType.health => 'Health',
        PolicyType.life || PolicyType.term => 'Life',
        PolicyType.bike => 'Bike',
        PolicyType.car => 'Car',
        PolicyType.home => 'Home',
        PolicyType.travel => 'Travel',
        PolicyType.other => 'Other',
      };

  static List<(String, int)> _parts(List<Policy> policies) {
    const order = ['Health', 'Life', 'Travel', 'Other', 'Home', 'Car', 'Bike'];
    final by = <String, int>{};
    for (final p in policies) {
      if (p.sumInsured <= 0) continue;
      by.update(kindOf(p.type), (v) => v + p.sumInsured, ifAbsent: () => p.sumInsured);
    }
    return [for (final k in order) if (by[k] != null) (k, by[k]!)];
  }

  /// One short line however many kinds: "Health ₹15 L · Bike ₹61,560",
  /// or "Health ₹15 L · Life ₹1 Cr · +2 more".
  String get text {
    final shown = parts.length <= 2 ? parts : parts.take(2);
    return [
      for (final e in shown) '${e.$1} ${formatMoneyShort(e.$2)}',
      if (parts.length > 2) '+${parts.length - 2} more',
    ].join(' · ');
  }

  static IconData iconFor(String kind) => switch (kind) {
        'Health' => policyIcon(PolicyType.health),
        'Life' => policyIcon(PolicyType.life),
        'Bike' => policyIcon(PolicyType.bike),
        'Car' => policyIcon(PolicyType.car),
        'Home' => policyIcon(PolicyType.home),
        'Travel' => policyIcon(PolicyType.travel),
        _ => policyIcon(PolicyType.other),
      };
}

IconData policyIcon(PolicyType t) => switch (t) {
      PolicyType.health => Icons.local_hospital_outlined,
      PolicyType.life || PolicyType.term => Icons.favorite_outline,
      PolicyType.bike => Icons.two_wheeler,
      PolicyType.car => Icons.directions_car_outlined,
      PolicyType.home => Icons.home_outlined,
      PolicyType.travel => Icons.flight_outlined,
      PolicyType.other => Icons.health_and_safety_outlined,
    };

/// Your insurance policies: cover, premiums, renewals.
class InsuranceScreen extends StatelessWidget {
  const InsuranceScreen({super.key});

  static void open(BuildContext context, {Policy? policy, FoundPremiums? found, List<MailPolicy> mail = const []}) {
    final repo = RepoScope.read(context);
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RepoScope(repo: repo, child: PolicyForm(policy: policy, found: found, mail: mail))));
  }

  /// "12,00,000 cover (5,00,000 + 7,00,000 bonus)".
  static String coverText(Policy p) => p.bonus > 0
      ? 'cover ${formatMoney(p.sumInsured)} (${formatMoney(p.baseCover)} + ${formatMoney(p.bonus)} bonus)'
      : 'cover ${formatMoney(p.sumInsured)}';

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final policies = repo.policies();
    final found = unmatchedPremiums(repo);
    // Policy emails, one card per policy (its number, or insurer and type).
    final mailGroups = <String, List<MailPolicy>>{};
    for (final m in repo.mailPolicies()) {
      (mailGroups[m.policyKey] ??= []).add(m);
    }
    final sum = CoverSummary(policies);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final date = DateFormat('d MMM yyyy');
    var i = 0;
    Widget item(Widget w) => FadeSlideIn(index: i++, child: w);

    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Insurance')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'add-policy',
        onPressed: () => open(context),
        icon: const Icon(Icons.add),
        label: const Text('Add policy'),
      ),
      body: policies.isEmpty && found.isEmpty && mailGroups.isEmpty
          ? const EmptyState(
              icon: Icons.health_and_safety_outlined,
              title: 'No policies yet',
              message: 'Add your health, life, bike and car insurance to see your cover in one place '
                  'and get reminded before renewals.',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                if (policies.isNotEmpty)
                  item(Card(
                    color: scheme.primaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (sum.parts.isNotEmpty) ...[
                            Text('${sum.parts.first.$1} cover',
                                style: theme.textTheme.labelLarge?.copyWith(color: scheme.onPrimaryContainer)),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: AnimatedMoney(sum.parts.first.$2,
                                  style: theme.textTheme.displaySmall?.copyWith(
                                      fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer)),
                            ),
                            if (sum.parts.length > 1) ...[
                              const SizedBox(height: 8),
                              // The other kinds, small: each policy has its full figure below.
                              Wrap(
                                spacing: 16,
                                runSpacing: 4,
                                children: [
                                  for (final e in sum.parts.skip(1))
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(CoverSummary.iconFor(e.$1), size: 18, color: scheme.onPrimaryContainer),
                                        const SizedBox(width: 6),
                                        Text('${e.$1} ${formatMoneyShort(e.$2)}',
                                            style: theme.textTheme.bodyMedium?.copyWith(
                                                fontWeight: FontWeight.w600, color: scheme.onPrimaryContainer)),
                                      ],
                                    ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 12),
                          ],
                          Text(
                            [
                              'Premiums ${formatMoney(sum.yearly)} a year',
                              if (sum.next != null) 'next renewal ${date.format(sum.next!.renewal!)}',
                            ].join(' · '),
                            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onPrimaryContainer),
                          ),
                          Text('Premiums are spending, not investments',
                              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer)),
                        ],
                      ),
                    ),
                  )),
                if (mailGroups.isNotEmpty) ...[
                  item(const SectionHeader('Found in your email')),
                  for (final g in mailGroups.values.take(6)) item(_MailCard(g, policies)),
                ],
                if (found.isNotEmpty) ...[
                  item(const SectionHeader('Found in your payments')),
                  for (final g in found.take(6)) item(_FoundGroup(g, policies)),
                ],
                if (policies.isNotEmpty) item(const SectionHeader('Your policies')),
                for (final p in policies)
                  item(Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: Icon(policyIcon(p.type)),
                      title: Text(p.title),
                      subtitle: Text([
                        if (p.renewal != null)
                          '${p.every == Every.once ? 'Ends' : 'Renews'} ${date.format(p.renewal!)}',
                        if (p.premium > 0) '${formatMoney(p.premium)} ${p.every.per}',
                        if (p.sumInsured > 0) coverText(p),
                      ].join(' · ')),
                      trailing: p.appPackage.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Open the app',
                              icon: const Icon(Icons.open_in_new),
                              onPressed: () async {
                                final ok = await ReminderService.instance.launchApp(p.appPackage);
                                if (!ok && context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('That app isn\'t installed any more')));
                                }
                              },
                            ),
                      onTap: () => open(context, policy: p),
                    ),
                  )),
              ],
            ),
    );
  }
}

class _FoundGroup extends StatelessWidget {
  const _FoundGroup(this.g, this.policies);

  final FoundPremiums g;
  final List<Policy> policies;

  Future<void> _same(BuildContext context) async {
    final repo = RepoScope.read(context);
    final p = await showKatSheet<Policy>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text('${g.name}: same policy as')),
            for (final p in policies)
              ListTile(
                leading: Icon(policyIcon(p.type)),
                title: Text(p.title),
                subtitle: p.number.isEmpty ? null : Text(p.number),
                onTap: () => Navigator.pop(context, p),
              ),
          ],
        ),
      ),
    );
    if (p == null) return;
    addToPolicy(repo, p, g);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Payments to ${g.words} now count as ${p.title}\'s premiums')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = scheme.onSecondaryContainer;
    final n = g.payments.length;
    return Card(
      color: scheme.secondaryContainer,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(g.name, style: theme.textTheme.titleSmall?.copyWith(color: on)),
            Text(n == 1 ? '1 payment. Tap it to see the message.' : '$n payments, likely one policy. Tap one to see its message.',
                style: theme.textTheme.bodySmall?.copyWith(color: on)),
            const SizedBox(height: 4),
            for (final t in g.payments.take(4)) PaymentLine(t, color: on),
            if (n > 4)
              Text('and ${n - 4} more', style: theme.textTheme.bodySmall?.copyWith(color: on)),
            // Buttons drop below each other if the screen is narrow.
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 4,
              children: [
                TextButton(
                  onPressed: () => ignorePremiums(RepoScope.read(context), g.payments),
                  child: Text('Not a policy', style: TextStyle(color: on)),
                ),
                if (policies.isNotEmpty)
                  TextButton(
                    onPressed: () => _same(context),
                    child: Text('Same policy as…', style: TextStyle(color: on)),
                  ),
                FilledButton(
                  onPressed: () => InsuranceScreen.open(context, found: g),
                  child: const Text('Add policy'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// What an insurer's or broker's emails say about one policy.
class _MailCard extends StatelessWidget {
  const _MailCard(this.mails, this.policies);

  /// Newest first.
  final List<MailPolicy> mails;
  final List<Policy> policies;

  T? _said<T>(T? Function(MailPolicy) f) => mails.map(f).whereType<T>().firstOrNull;

  Future<void> _update(BuildContext context) async {
    final repo = RepoScope.read(context);
    final p = await showKatSheet<Policy>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Update which policy with this?')),
            for (final p in policies)
              ListTile(
                leading: Icon(policyIcon(p.type)),
                title: Text(p.title),
                subtitle: p.number.isEmpty ? null : Text(p.number),
                onTap: () => Navigator.pop(context, p),
              ),
          ],
        ),
      ),
    );
    if (p == null) return;
    final number = _said((m) => m.number.isEmpty ? null : m.number);
    updatePolicyFrom(repo, p, _said((m) => m.renewal), _said((m) => m.premium), _said((m) => m.cover),
        number: number);
    repo.setMailPolicyState(mails.map((m) => m.id), 'used');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${p.title} updated')));
    }
  }

  void _view(BuildContext context) => showKatSheet<void>(
        context: context,
        builder: (context) {
          final theme = Theme.of(context);
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              children: [
                for (final m in mails.take(3)) ...[
                  Text(m.subject, style: theme.textTheme.titleSmall),
                  Text(DateFormat('d MMM yyyy').format(m.received), style: theme.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SelectableText(m.body, style: theme.textTheme.bodySmall),
                  ),
                  const SizedBox(height: 16),
                ],
              ],
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = scheme.onSecondaryContainer;
    final m = mails.first;
    final number = _said((m) => m.number.isEmpty ? null : m.number);
    final renewal = _said((m) => m.renewal);
    final premium = _said((m) => m.premium);
    final cover = _said((m) => m.cover);
    final style = theme.textTheme.bodySmall?.copyWith(color: on);
    return Card(
      color: scheme.secondaryContainer,
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      // Tap the card to read the email.
      child: InkWell(
        onTap: () => _view(context),
        child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(policyIcon(m.type), size: 18, color: on),
              const SizedBox(width: 8),
              Expanded(
                child: Text('${m.type.label} · ${m.insurer}', style: theme.textTheme.titleSmall?.copyWith(color: on)),
              ),
            ]),
            const SizedBox(height: 4),
            Text(
              [
                if (number != null) 'Policy $number',
                if (renewal != null) 'renews ${DateFormat('d MMM yyyy').format(renewal)}',
                if (premium != null) 'premium ${formatMoney(premium)}',
                if (cover != null) 'cover ${formatMoney(cover)}',
              ].join(' · '),
              style: style,
            ),
            Text('From ${mails.length == 1 ? 'an email' : '${mails.length} emails'}, latest '
                '${DateFormat('d MMM yyyy').format(m.received)}', style: style),
            const SizedBox(height: 4),
            // One row at any width: the main step, the email, and the rest
            // in a menu.
            Row(
              children: [
                Expanded(
                  child: Text('Tap to read the email', style: style, overflow: TextOverflow.ellipsis),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  icon: Icon(Icons.more_vert, color: on),
                  onSelected: (v) => v == 'update'
                      ? _update(context)
                      : RepoScope.read(context).setMailPolicyState(mails.map((m) => m.id), 'ignored'),
                  itemBuilder: (_) => [
                    if (policies.isNotEmpty)
                      const PopupMenuItem(value: 'update', child: Text('Update a policy you have')),
                    const PopupMenuItem(value: 'ignore', child: Text('Ignore')),
                  ],
                ),
                const SizedBox(width: 4),
                FilledButton(
                  onPressed: () => InsuranceScreen.open(context, mail: mails),
                  child: const Text('Add policy'),
                ),
              ],
            ),
          ],
        ),
      ),
      ),
    );
  }
}
