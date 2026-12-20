import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../data/default_categories.dart';
import '../../data/models.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import '../widgets/hiding_scaffold.dart';

/// Your categories: add your own, rename any, hide the ones you don't use.
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  TxType _kind = TxType.expense;

  // Categories the app relies on for its sums; they can be renamed but not hidden.
  static const _fixed = {'investment', 'from_people', 'untracked', 'untracked_in', 'other_expense', 'other_income'};

  Future<void> _edit([Category? c]) async {
    final repo = RepoScope.read(context);
    final name = TextEditingController(text: c?.name ?? '');
    var icon = c?.icon ?? 'star';
    final formKey = GlobalKey<FormState>();
    final ok = await showKatDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(c == null ? 'New category' : 'Edit category'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: name,
                    autofocus: c == null,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Name'),
                    validator: (v) => (v ?? '').trim().isEmpty ? 'Give it a name' : null,
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final k in categoryIconKeys)
                        ChoiceChip(
                          showCheckmark: false,
                          label: Icon(categoryIcon(k), size: 20),
                          selected: icon == k,
                          onSelected: (_) => setState(() => icon = k),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) Navigator.pop(context, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    // New ones take a colour from the starter set, never a new one.
    final palette = [for (final d in defaultCategories) d.color];
    final count = repo.categories(_kind, includeHidden: true).length;
    repo.saveCategory(c == null
        ? Category(
            id: 'c_${const Uuid().v4().substring(0, 8)}',
            name: name.text.trim(),
            kind: _kind,
            icon: icon,
            color: palette[count % palette.length],
            sort: 900 + count,
          )
        : Category(
            id: c.id,
            name: name.text.trim(),
            kind: c.kind,
            icon: icon,
            color: c.color,
            sort: c.sort,
            hidden: c.hidden,
            builtin: c.builtin,
          ));
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final cats = repo.categories(_kind, includeHidden: true);
    final theme = Theme.of(context);
    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Categories')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'add-category',
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          SegmentedButton<TxType>(
            segments: const [
              ButtonSegment(value: TxType.expense, label: Text('Money out')),
              ButtonSegment(value: TxType.income, label: Text('Money in')),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          const SizedBox(height: 8),
          Text('Tap one to rename it. Hidden ones stay on old transactions but aren\'t offered.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          for (final (i, c) in cats.indexed)
            FadeSlideIn(
              index: i,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(categoryIcon(c.icon), color: c.hidden ? theme.disabledColor : Color(c.color)),
                title: Text(c.name, style: c.hidden ? TextStyle(color: theme.disabledColor) : null),
                trailing: _fixed.contains(c.id)
                    ? null
                    : Switch(
                        value: !c.hidden,
                        onChanged: (on) => repo.saveCategory(Category(
                          id: c.id,
                          name: c.name,
                          kind: c.kind,
                          icon: c.icon,
                          color: c.color,
                          sort: c.sort,
                          hidden: !on,
                          builtin: c.builtin,
                        )),
                      ),
                onTap: () => _edit(c),
              ),
            ),
        ],
      ),
    );
  }
}
