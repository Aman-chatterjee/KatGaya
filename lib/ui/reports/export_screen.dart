import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/phone_files.dart';
import '../../reports/export.dart';
import '../scopes.dart';
import '../widgets/hiding_scaffold.dart';

enum ExportFormat { excel, csv }

/// Saves your transactions for a date range as an Excel or CSV file, where
/// you choose on the phone.
class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key, this.now, this.files = const PhoneFiles()});

  final DateTime? now;
  final PhoneFiles files;

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  late final DateTime _now = widget.now ?? DateTime.now();
  late String _range = 'This month';
  DateTimeRange? _custom;
  ExportFormat _format = ExportFormat.excel;
  bool _busy = false;

  Map<String, (DateTime, DateTime)> get _ranges {
    final today = DateTime(_now.year, _now.month, _now.day);
    final fy = _now.month >= 4 ? _now.year : _now.year - 1;
    return {
      'This month': (DateTime(_now.year, _now.month), DateTime(_now.year, _now.month + 1)),
      'Last month': (DateTime(_now.year, _now.month - 1), DateTime(_now.year, _now.month)),
      'This financial year': (DateTime(fy, 4), DateTime(fy + 1, 4)),
      'Last financial year': (DateTime(fy - 1, 4), DateTime(fy, 4)),
      'Last 12 months': (DateTime(_now.year - 1, _now.month, _now.day + 1), today.add(const Duration(days: 1))),
      'Everything': (DateTime(1970), DateTime(2200)),
      if (_custom != null)
        'Custom': (_custom!.start, DateTime(_custom!.end.year, _custom!.end.month, _custom!.end.day + 1)),
    };
  }

  Future<void> _pickCustom() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(_now.year + 1),
      initialDateRange: _custom ?? DateTimeRange(start: DateTime(_now.year, _now.month), end: _now),
    );
    if (r != null) setState(() => (_custom = r, _range = 'Custom'));
  }

  Future<void> _export() async {
    final repo = RepoScope.read(context);
    final (from, to) = _ranges[_range]!;
    final rows = exportRows(repo, from, to);
    final excel = _format == ExportFormat.excel;
    final stamp = _range == 'Everything'
        ? 'all'
        : '${DateFormat('yyyy-MM-dd').format(from)}_to_${DateFormat('yyyy-MM-dd').format(to.subtract(const Duration(days: 1)))}';
    final name = 'KatGaya_$stamp.${excel ? 'xlsx' : 'csv'}';
    setState(() => _busy = true);
    String? saved;
    Object? failed;
    try {
      saved = await widget.files.save(
          name,
          excel ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' : 'text/csv',
          excel ? toXlsx(rows) : toCsv(rows));
    } catch (e) {
      failed = e;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved == null && failed == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(failed != null
              ? 'Couldn\'t save the file: $failed'
              : 'Saved ${rows.length} transactions as $saved')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final repo = RepoScope.of(context);
    final (from, to) = _ranges[_range]!;
    final count = repo.transactions(from: from, to: to).length;
    final shown = _range == 'Everything'
        ? 'All your transactions'
        : '${DateFormat('d MMM yyyy').format(from)} – ${DateFormat('d MMM yyyy').format(to.subtract(const Duration(days: 1)))}';
    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Export')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text('Dates', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in _ranges.keys.where((k) => k != 'Custom'))
                ChoiceChip(label: Text(r), selected: _range == r, onSelected: (_) => setState(() => _range = r)),
              ChoiceChip(
                avatar: const Icon(Icons.date_range, size: 18),
                label: const Text('Pick dates'),
                selected: _range == 'Custom',
                onSelected: (_) => _pickCustom(),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('$shown · $count ${count == 1 ? 'transaction' : 'transactions'}',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 24),
          Text('File', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<ExportFormat>(
            segments: const [
              ButtonSegment(value: ExportFormat.excel, label: Text('Excel'), icon: Icon(Icons.grid_on)),
              ButtonSegment(value: ExportFormat.csv, label: Text('CSV'), icon: Icon(Icons.description_outlined)),
            ],
            selected: {_format},
            onSelectionChanged: (s) => setState(() => _format = s.first),
          ),
          const SizedBox(height: 8),
          Text(
            'Date, type, amount, category, account, how it was paid, description, note and tags. '
            '"Signed amount" is minus for money out, so adding up that column gives what you saved.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _busy || count == 0 ? null : _export,
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.save_alt),
            label: const Text('Save file'),
          ),
          const SizedBox(height: 12),
          Text(
            'Android asks where to save it. The file isn\'t encrypted: keep it somewhere private.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
