import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/models.dart';
import '../../reports/report_data.dart';
import '../motion.dart';
import '../scopes.dart';
import '../transactions/txn_form.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import '../widgets/hiding_scaffold.dart';

/// Where your money goes: four charts for a month you pick.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, this.now});

  /// For tests; the real clock otherwise.
  final DateTime? now;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late DateTime _month;

  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _month = DateTime(_now.year, _now.month);
  }

  bool get _isCurrent => _month.year == _now.year && _month.month == _now.month;

  void _shift(int by) => setState(() => _month = DateTime(_month.year, _month.month + by));

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final now = _now;
    final from = _month, to = DateTime(_month.year, _month.month + 1);
    final cats = spendingSlices(repo, from, to);
    final months = monthByMonth(repo, _month);
    final daily = dailySpending(repo, _month, now);
    final worth = netWorth(repo, now);
    var i = 0;
    Widget item(Widget w) => FadeSlideIn(index: i++, child: w);

    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Reports')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Row(
            children: [
              IconButton(
                  tooltip: 'Previous month', icon: const Icon(Icons.chevron_left), onPressed: () => _shift(-1)),
              Expanded(
                child: Text(DateFormat('MMMM yyyy').format(_month),
                    textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
              ),
              IconButton(
                  tooltip: 'Next month',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: _isCurrent ? null : () => _shift(1)),
            ],
          ),
          item(_CategoryCard(cats: cats, from: from, to: to)),
          item(_MonthsCard(months: months, picked: _month)),
          item(_DailyCard(daily: daily, current: _isCurrent)),
          item(_WorthCard(points: worth)),
        ],
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.title, this.trailing, this.hint, this.full, this.after, required this.children});

  /// More detail, as its own card below (on the full-screen page).
  final Widget? after;

  final String title;
  final String? trailing;

  /// What tapping the chart does.
  final String? hint;

  /// The same card, bigger, on a page of its own; null on that page.
  final Widget Function()? full;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final card = Card(
      color: theme.colorScheme.surfaceContainerHigh,
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, full == null ? 16 : 4, full == null ? 16 : 4, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
                if (trailing != null) Text(trailing!, style: muted),
                if (full != null)
                  IconButton(
                    tooltip: 'Full screen',
                    icon: const Icon(Icons.open_in_full, size: 20),
                    onPressed: () {
                      final repo = RepoScope.read(context);
                      Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => RepoScope(
                          repo: repo,
                          child: Scaffold(
                            appBar: AppBar(title: Text(title)),
                            body: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [full!()]),
                          ),
                        ),
                      ));
                    },
                  ),
              ],
            ),
            Padding(
              padding: EdgeInsets.only(right: full == null ? 0 : 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hint != null) ...[
                    Text(hint!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                    const SizedBox(height: 8),
                  ] else
                    const SizedBox(height: 12),
                  ...children,
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final more = after;
    return more == null ? card : Column(children: [card, more]);
  }
}

/// A plain card of details under a full-screen chart.
class _DetailCard extends StatelessWidget {
  const _DetailCard({required this.title, this.hint, required this.children});

  final String title;
  final String? hint;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => _ReportCard(title: title, hint: hint, children: children);
}

/// A row of a details table: a label and up to three figures.
Widget _tableRow(BuildContext context, String label, List<(String, Color?)> cells,
    {bool header = false, bool bold = false, VoidCallback? onTap}) {
  final theme = Theme.of(context);
  final style = header
      ? theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)
      : theme.textTheme.bodyMedium?.copyWith(fontWeight: bold ? FontWeight.bold : null);
  final row = Padding(
    padding: EdgeInsets.symmetric(vertical: header ? 0 : 8),
    child: Row(
      children: [
        Expanded(flex: 4, child: Text(label, style: style, maxLines: 1, overflow: TextOverflow.ellipsis)),
        for (final (text, color) in cells)
          Expanded(
            flex: 3,
            child: Text(text, textAlign: TextAlign.end, maxLines: 1, style: style?.copyWith(color: color)),
          ),
      ],
    ),
  );
  return onTap == null ? row : InkWell(borderRadius: BorderRadius.circular(6), onTap: onTap, child: row);
}

String _change(int v) => v == 0 ? '—' : '${v > 0 ? '+' : '−'}${formatMoneyShort(v.abs())}';

/// Each category this month against the month before.
class _CategoryCompare extends StatelessWidget {
  const _CategoryCompare({required this.cats, required this.from});

  final ({List<CategorySlice> slices, int refunds, int total}) cats;
  final DateTime from;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final before = DateTime(from.year, from.month - 1);
    final was = spendingSlices(repo, before, from);
    final wasBy = {for (final c in was.slices) c.id: c};
    final now = {for (final c in cats.slices) c.id: c};
    // This month's categories first, then ones only spent on last month.
    final ids = [...cats.slices.map((c) => c.id), ...was.slices.map((c) => c.id).where((id) => !now.containsKey(id))];
    final to = DateTime(from.year, from.month + 1);
    return _DetailCard(
      title: 'Compared with ${DateFormat('MMMM').format(before)}',
      hint: 'Tap a category to see this month\'s payments.',
      children: [
        _tableRow(context, 'Category', [(DateFormat('MMM').format(from), null), (DateFormat('MMM').format(before), null), ('Change', null)],
            header: true),
        const Divider(height: 12),
        for (final id in ids)
          _tableRow(
            context,
            (now[id] ?? wasBy[id])!.name,
            [
              (formatMoneyShort(now[id]?.amount ?? 0), null),
              (formatMoneyShort(wasBy[id]?.amount ?? 0), null),
              () {
                final d = (now[id]?.amount ?? 0) - (wasBy[id]?.amount ?? 0);
                return (_change(d), d > 0 ? debitColor(context) : d < 0 ? creditColor(context) : null);
              }(),
            ],
            onTap: () => showTxnSheet(context, (now[id] ?? wasBy[id])!.name, DateFormat('MMMM yyyy').format(from), [
              for (final t in repo.transactions(from: from, to: to))
                if (t.type == TxType.expense && (t.categoryId ?? '') == id) t,
            ]),
          ),
        const Divider(height: 12),
        () {
          final d = cats.total - was.total;
          return _tableRow(context, 'Total', [
            (formatMoneyShort(cats.total), null),
            (formatMoneyShort(was.total), null),
            (_change(d), d > 0 ? debitColor(context) : d < 0 ? creditColor(context) : null),
          ], bold: true);
        }(),
      ],
    );
  }
}

Text _muted(BuildContext context, String text) => Text(text,
    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant));

/// A sheet listing [txns] under a heading; each opens for editing.
void showTxnSheet(BuildContext context, String title, String? subtitle, List<Txn> txns, {List<Widget> top = const []}) {
  final repo = RepoScope.read(context);
  final accounts = {for (final a in repo.accounts(includeArchived: true)) a.id: a};
  final categories = repo.categoryMap();
  showKatSheet<void>(
    context: context,
    builder: (sheet) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.92,
      builder: (_, scroll) => ListView(
        controller: scroll,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(sheet).textTheme.titleMedium),
                if (subtitle != null) ...[const SizedBox(height: 2), _muted(sheet, subtitle)],
                ...top,
              ],
            ),
          ),
          if (txns.isEmpty)
            Padding(padding: const EdgeInsets.all(16), child: _muted(sheet, 'No transactions.'))
          else
            for (final t in txns)
              TxnTile(
                txn: t,
                accounts: accounts,
                categories: categories,
                onTap: () => Navigator.of(sheet).push(MaterialPageRoute<void>(
                    builder: (_) => RepoScope(repo: repo, child: TxnForm(txn: t)))),
              ),
        ],
      ),
    ),
  );
}

/// A chart's height: [small] in the list; on its own page, [share] of the
/// screen's height, so it fills the space.
double _chartHeight(BuildContext context, bool big, double small, double share) =>
    big ? math.max(small, MediaQuery.sizeOf(context).height * share) : small;

/// Which of [count] equal slots across [width] a tap at [x] falls in.
int _slot(double x, double width, int count) => (x / width * count).floor().clamp(0, count - 1);

// ---- Spending by category ---------------------------------------------------

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({required this.cats, required this.from, required this.to, this.big = false});

  final ({List<CategorySlice> slices, int refunds, int total}) cats;
  final DateTime from, to;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final slices = cats.slices;
    final gross = slices.fold<int>(0, (s, c) => s + math.max(c.amount, 0));
    final size = big
        ? math.min(MediaQuery.sizeOf(context).width - 96, MediaQuery.sizeOf(context).height * 0.38)
        : 180.0;
    Color colorOf(CategorySlice c) => c.color == null ? theme.colorScheme.outline : Color(c.color!);
    return _ReportCard(
      title: 'Spending by category',
      hint: slices.isEmpty ? null : 'Tap a category to see its payments.',
      full: big ? null : () => _CategoryCard(cats: cats, from: from, to: to, big: true),
      after: big ? _CategoryCompare(cats: cats, from: from) : null,
      children: slices.isEmpty
          ? [_muted(context, 'Nothing spent this month.')]
          : [
              Center(
                child: SizedBox(
                  width: size,
                  height: size,
                  child: CustomPaint(
                    painter: _DonutPainter(
                      [for (final c in slices) if (c.amount > 0) (c.amount, colorOf(c))],
                      theme.colorScheme.surfaceContainerHighest,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _muted(context, 'Spent'),
                          Text(formatMoneyShort(cats.total), style: theme.textTheme.titleLarge),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              for (final c in slices)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => showTxnSheet(
                    context,
                    '${c.name} · ${formatMoney(c.amount)}',
                    DateFormat('MMMM yyyy').format(from),
                    [
                      for (final t in RepoScope.read(context).transactions(from: from, to: to))
                        if (t.type == TxType.expense && (t.categoryId ?? '') == c.id) t,
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                    child: Row(
                      children: [
                        Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(color: colorOf(c), shape: BoxShape.circle)),
                        const SizedBox(width: 12),
                        Expanded(child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                        if (gross > 0 && c.amount > 0)
                          SizedBox(
                            width: 44,
                            child: Text('${(c.amount * 100 / gross).round()}%',
                                textAlign: TextAlign.end,
                                style: theme.textTheme.bodySmall
                                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                          ),
                        const SizedBox(width: 12),
                        Text(formatMoney(c.amount)),
                      ],
                    ),
                  ),
                ),
              if (cats.refunds > 0)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => showTxnSheet(
                    context,
                    'Refunds · ${formatMoney(cats.refunds)}',
                    DateFormat('MMMM yyyy').format(from),
                    [
                      for (final t in RepoScope.read(context).transactions(from: from, to: to))
                        if (t.type == TxType.income && t.categoryId == 'refund') t,
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                    child: Row(
                      children: [
                        Icon(Icons.undo, size: 14, color: theme.colorScheme.onSurfaceVariant),
                        const SizedBox(width: 10),
                        const Expanded(child: Text('Refunds back')),
                        Text('−${formatMoney(cats.refunds)}', style: TextStyle(color: creditColor(context))),
                      ],
                    ),
                  ),
                ),
            ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.parts, this.track);

  final List<(int, Color)> parts;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide * 0.12;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.shortestSide / 2 - stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(rect, 0, math.pi * 2, false, paint..color = track);
    final total = parts.fold<int>(0, (s, p) => s + p.$1);
    if (total <= 0) return;
    // A thin gap between slices, unless there's only one.
    final gap = parts.length > 1 ? 0.02 : 0.0;
    var start = -math.pi / 2;
    for (final (amount, color) in parts) {
      final sweep = amount / total * math.pi * 2;
      if (sweep > gap) canvas.drawArc(rect, start + gap / 2, sweep - gap, false, paint..color = color);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => old.parts != parts || old.track != track;
}

// ---- Month by month ---------------------------------------------------------

class _MonthsCard extends StatelessWidget {
  const _MonthsCard({required this.months, required this.picked, this.big = false});

  final List<(DateTime, MonthTotals)> months;

  /// The month chosen at the top of Reports.
  final DateTime picked;
  final bool big;

  void _open(BuildContext context, DateTime m, MonthTotals t) {
    final txns = RepoScope.read(context).transactions(from: m, to: DateTime(m.year, m.month + 1));
    showTxnSheet(
      context,
      DateFormat('MMMM yyyy').format(m),
      'Spent ${formatMoney(t.spent)} · Income ${formatMoney(t.income)}'
          '${t.invested == 0 ? '' : ' · Invested ${formatMoney(t.invested)}'}',
      txns,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final out = debitColor(context), into = creditColor(context);
    final top = months.fold<int>(0, (m, e) => math.max(m, math.max(e.$2.spent, e.$2.income)));
    final current = months.last;
    Widget legend(Color c, String label, int value) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 6),
            Text('$label ${formatMoney(value)}', style: theme.textTheme.bodySmall),
          ],
        );
    return _ReportCard(
      title: 'Month by month',
      trailing: big ? 'last 12 months' : null,
      hint: 'Tap a month to see its payments.',
      full: big ? null : () => _MonthsCard(months: months, picked: picked, big: true),
      after: big
          ? _DetailCard(
              title: 'Each month',
              hint: 'Tap a month to see its payments.',
              children: [_MonthTable(months: months, picked: picked, onTap: (m, t) => _open(context, m, t))],
            )
          : null,
      children: [
        SizedBox(
          height: _chartHeight(context, big, 150, 0.4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (m, t) in months)
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => _open(context, m, t),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _bar(t.spent, top, out, m == picked, big),
                              const SizedBox(width: 2),
                              _bar(t.income, top, into, m == picked, big),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(big ? DateFormat('MMM').format(m) : DateFormat('MMM').format(m).substring(0, 1),
                            style: theme.textTheme.labelSmall?.copyWith(
                                color: m == picked ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant,
                                fontWeight: m == picked ? FontWeight.bold : null)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            legend(out, 'Spent', current.$2.spent),
            legend(into, 'Income', current.$2.income),
          ],
        ),
        const SizedBox(height: 4),
        _muted(
            context,
            current.$2.net >= 0
                ? '${DateFormat('MMMM').format(current.$1)}: ${formatMoney(current.$2.net)} more came in than went out.'
                : '${DateFormat('MMMM').format(current.$1)}: ${formatMoney(-current.$2.net)} more went out than came in.'),
      ],
    );
  }

  Widget _bar(int value, int top, Color color, bool picked, bool big) => LayoutBuilder(
        builder: (context, box) => Container(
          width: big ? 10 : 6,
          height: top <= 0 || value <= 0 ? 0 : math.max(2, box.maxHeight * value / top),
          decoration: BoxDecoration(
            color: picked ? color : color.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      );
}

/// Each month's spent, income and what was left, newest first; a row opens
/// that month's payments.
class _MonthTable extends StatelessWidget {
  const _MonthTable({required this.months, required this.picked, required this.onTap});

  final List<(DateTime, MonthTotals)> months;
  final DateTime picked;
  final void Function(DateTime, MonthTotals) onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final head = theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    Widget cell(String text, TextStyle? style) =>
        Expanded(flex: 3, child: Text(text, textAlign: TextAlign.end, style: style, maxLines: 1));
    final money = theme.textTheme.bodyMedium;
    return Column(
      children: [
        Row(
          children: [
            Expanded(flex: 2, child: Text('Month', style: head)),
            cell('Spent', head),
            cell('Income', head),
            cell('Left over', head),
          ],
        ),
        const Divider(height: 12),
        for (final (m, t) in months.reversed)
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => onTap(m, t),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Text(DateFormat('MMM yy').format(m),
                        style: m == picked ? money?.copyWith(fontWeight: FontWeight.bold) : money),
                  ),
                  cell(formatMoneyShort(t.spent), money?.copyWith(color: debitColor(context))),
                  cell(formatMoneyShort(t.income), money?.copyWith(color: creditColor(context))),
                  cell(t.net < 0 ? '−${formatMoneyShort(-t.net)}' : formatMoneyShort(t.net), money),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

// ---- Daily spending ---------------------------------------------------------

class _DailyCard extends StatelessWidget {
  const _DailyCard({required this.daily, required this.current, this.big = false});

  final ({List<(DateTime, int)> days, int average, int counted}) daily;
  final bool current;
  final bool big;

  void _open(BuildContext context, (DateTime, int) day) {
    final d = day.$1;
    final txns = RepoScope.read(context).transactions(from: d, to: DateTime(d.year, d.month, d.day + 1));
    showTxnSheet(context, DateFormat('EEEE, d MMMM').format(d), 'Spent ${formatMoney(day.$2)}', txns);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = daily.days;
    final top = days.fold<int>(daily.average, (m, d) => math.max(m, d.$2));
    final biggest = days.isEmpty ? null : days.reduce((a, b) => b.$2 > a.$2 ? b : a);
    return _ReportCard(
      title: 'Daily spending',
      trailing: '${formatMoney(daily.average)} a day',
      hint: 'Tap a day to see its payments.',
      full: big ? null : () => _DailyCard(daily: daily, current: current, big: true),
      after: big ? _DailyDetails(daily: daily, open: (d) => _open(context, d)) : null,
      children: [
        LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: days.isEmpty ? null : (e) => _open(context, days[_slot(e.localPosition.dx, box.maxWidth, days.length)]),
            child: SizedBox(
              height: _chartHeight(context, big, 120, 0.45),
              width: box.maxWidth,
              child: CustomPaint(
                painter: _DailyPainter(
                  [for (final d in days) top <= 0 ? 0 : math.max(d.$2, 0) / top],
                  top <= 0 ? 0 : daily.average / top,
                  debitColor(context),
                  theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        // Day numbers, each centred under its own bar.
        LayoutBuilder(
          builder: (context, box) => SizedBox(
            height: 16,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final n in {1, if (big) ...[5, 10, 15, 20, 25], days.length})
                  if (days.isNotEmpty)
                    Positioned(
                      left: (n - 0.5) / days.length * box.maxWidth - 12,
                      width: 24,
                      child: Text('$n',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        _muted(
          context,
          biggest == null || biggest.$2 <= 0
              ? 'Nothing spent this month.'
              : 'Average ${formatMoney(daily.average)} a day${current ? ' so far' : ''} (dashed line). '
                  'Most on ${DateFormat('d MMM').format(biggest.$1)}: ${formatMoney(biggest.$2)}.',
        ),
      ],
    );
  }
}

/// The biggest days, and what each weekday costs on average.
class _DailyDetails extends StatelessWidget {
  const _DailyDetails({required this.daily, required this.open});

  final ({List<(DateTime, int)> days, int average, int counted}) daily;
  final void Function((DateTime, int)) open;

  @override
  Widget build(BuildContext context) {
    final counted = daily.days.take(daily.counted).toList();
    final biggest = [...counted.where((d) => d.$2 > 0)]..sort((a, b) => b.$2.compareTo(a.$2));
    final spent = counted.fold<int>(0, (s, d) => s + d.$2);
    final none = counted.where((d) => d.$2 <= 0).length;
    // Average for each weekday, over the days of the month so far.
    final weekdays = [
      for (var w = DateTime.monday; w <= DateTime.sunday; w++)
        () {
          final these = counted.where((d) => d.$1.weekday == w).toList();
          final sum = these.fold<int>(0, (s, d) => s + d.$2);
          return (DateFormat('EEEE').format(DateTime(2024, 1, w)), these.isEmpty ? 0 : (sum / these.length).round(), these.length);
        }(),
    ];
    final topWeekday = weekdays.reduce((a, b) => b.$2 > a.$2 ? b : a);
    return Column(
      children: [
        _DetailCard(
          title: 'Biggest days',
          hint: biggest.isEmpty ? null : 'Tap a day to see its payments.',
          children: [
            if (biggest.isEmpty) _muted(context, 'Nothing spent this month.'),
            for (final d in biggest.take(5))
              _tableRow(
                context,
                DateFormat('EEE, d MMM').format(d.$1),
                [
                  (formatMoney(d.$2), null),
                  (spent <= 0 ? '' : '${(d.$2 * 100 / spent).round()}% of month', null),
                ],
                onTap: () => open(d),
              ),
            if (counted.isNotEmpty) ...[
              const Divider(height: 12),
              _muted(context,
                  '${counted.length - none} of ${counted.length} days with spending · $none without'),
            ],
          ],
        ),
        _DetailCard(
          title: 'By day of the week',
          children: [
            _tableRow(context, 'Day', [('Average', null), ('Days', null)], header: true),
            const Divider(height: 12),
            for (final (name, avg, n) in weekdays)
              _tableRow(context, name, [(formatMoney(avg), null), ('$n', null)],
                  bold: topWeekday.$2 > 0 && name == topWeekday.$1),
            if (topWeekday.$2 > 0) ...[
              const SizedBox(height: 4),
              _muted(context, 'You spend most on ${topWeekday.$1}s this month.'),
            ],
          ],
        ),
      ],
    );
  }
}

class _DailyPainter extends CustomPainter {
  _DailyPainter(this.shares, this.average, this.color, this.line);

  final List<double> shares;
  final double average;
  final Color color, line;

  @override
  void paint(Canvas canvas, Size size) {
    if (shares.isEmpty) return;
    final slot = size.width / shares.length;
    final w = math.max(1.5, slot * 0.6);
    final bar = Paint()..color = color;
    for (var k = 0; k < shares.length; k++) {
      if (shares[k] <= 0) continue;
      final h = math.max(2.0, size.height * shares[k]);
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(k * slot + (slot - w) / 2, size.height - h, w, h), const Radius.circular(2)),
          bar);
    }
    if (average > 0) {
      final y = size.height - size.height * average;
      final dash = Paint()
        ..color = line
        ..strokeWidth = 1;
      for (var x = 0.0; x < size.width; x += 8) {
        canvas.drawLine(Offset(x, y), Offset(math.min(x + 4, size.width), y), dash);
      }
    }
  }

  @override
  bool shouldRepaint(_DailyPainter old) =>
      old.shares != shares || old.average != average || old.color != color || old.line != line;
}

// ---- Net worth --------------------------------------------------------------

class _WorthCard extends StatelessWidget {
  const _WorthCard({required this.points, this.big = false});

  final List<NetWorthPoint> points;
  final bool big;

  /// What you had at the end of that month, how it changed from the month
  /// before, and the payments that changed it.
  void _open(BuildContext context, int k) {
    final p = points[k];
    final last = k == points.length - 1;
    final start = DateTime(p.at.year, p.at.month);
    final txns = RepoScope.read(context).transactions(from: start, to: p.at.add(const Duration(milliseconds: 1)));
    final change = k == 0 ? null : p.total - points[k - 1].total;
    showTxnSheet(
      context,
      '${last ? 'Today' : 'End of ${DateFormat('MMMM yyyy').format(p.at)}'} · ${_signed(p.total)}',
      change == null
          ? null
          : '${change >= 0 ? 'Up' : 'Down'} ${formatMoney(change.abs())} from the month before',
      txns,
      top: [
        const SizedBox(height: 8),
        _line(context, 'Banks', p.banks),
        _line(context, 'Investments', p.investments),
        _line(context, p.cards < 0 ? 'Card dues' : 'Cards', p.cards),
        const SizedBox(height: 12),
        Text('Payments that month', style: Theme.of(context).textTheme.titleSmall),
      ],
    );
  }

  static String _signed(int v) => v < 0 ? '−${formatMoney(-v)}' : formatMoney(v);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = points.last;
    final first = points.first;
    final change = now.total - first.total;
    return _ReportCard(
      title: 'Net worth',
      trailing: big ? 'last 12 months' : null,
      hint: 'Tap a month to see what you had then.',
      full: big ? null : () => _WorthCard(points: points, big: true),
      after: big
          ? _DetailCard(
              title: 'Month by month',
              hint: 'Tap a month to see what you had then.',
              children: [
                _tableRow(context, 'Month end', [('Net worth', null), ('Change', null)], header: true),
                const Divider(height: 12),
                for (var k = points.length - 1; k >= 0; k--)
                  _tableRow(
                    context,
                    k == points.length - 1 ? 'Today' : DateFormat('MMM yyyy').format(points[k].at),
                    [
                      (points[k].total < 0 ? '−${formatMoneyShort(-points[k].total)}' : formatMoneyShort(points[k].total), null),
                      () {
                        if (k == 0) return ('', null);
                        final d = points[k].total - points[k - 1].total;
                        return (_change(d), d > 0 ? creditColor(context) : d < 0 ? debitColor(context) : null);
                      }(),
                    ],
                    onTap: () => _open(context, k),
                  ),
              ],
            )
          : null,
      children: [
        Text(_signed(now.total), style: theme.textTheme.headlineSmall),
        Text(
          '${change >= 0 ? '+' : '−'}${formatMoney(change.abs())} since ${DateFormat('MMM yyyy').format(first.at)}',
          style: theme.textTheme.bodySmall?.copyWith(color: change >= 0 ? creditColor(context) : debitColor(context)),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            // Each month's point sits at k/(n−1) across: the nearest one.
            onTapUp: (e) => _open(context,
                (e.localPosition.dx / box.maxWidth * (points.length - 1)).round().clamp(0, points.length - 1)),
            child: SizedBox(
              height: _chartHeight(context, big, 110, 0.4),
              width: box.maxWidth,
              child: CustomPaint(
                painter: _LinePainter([for (final p in points) p.total.toDouble()], theme.colorScheme.primary),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            _muted(context, DateFormat('MMM yy').format(first.at)),
            const Spacer(),
            _muted(context, 'Today'),
          ],
        ),
        const SizedBox(height: 12),
        _line(context, 'Banks', now.banks),
        _line(context, 'Investments', now.investments),
        _line(context, now.cards < 0 ? 'Card dues' : 'Cards', now.cards),
        const SizedBox(height: 8),
        _muted(context,
            'Worked back from today\'s balances through your transactions. Accounts whose balance isn\'t known yet are left out.'),
      ],
    );
  }

  static Widget _line(BuildContext context, String label, int value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            Text(_signed(value), style: value < 0 ? TextStyle(color: debitColor(context)) : null),
          ],
        ),
      );
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.values, this.color);

  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final lo = values.reduce(math.min), hi = values.reduce(math.max);
    final span = hi - lo <= 0 ? 1.0 : hi - lo;
    Offset at(int k) => Offset(size.width * k / (values.length - 1),
        size.height - 4 - (size.height - 8) * ((values[k] - lo) / span));
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var k = 1; k < values.length; k++) {
      path.lineTo(at(k).dx, at(k).dy);
    }
    final fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(fill, Paint()..color = color.withValues(alpha: 0.12));
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round);
    // A dot on every month, so it's clear each can be tapped.
    final dot = Paint()..color = color;
    for (var k = 0; k < values.length; k++) {
      canvas.drawCircle(at(k), k == values.length - 1 ? 4 : 2.5, dot);
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.values != values || old.color != color;
}
