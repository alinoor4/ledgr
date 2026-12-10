import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db.dart';
import '../money.dart';
import '../theme/app_colors.dart';
import '../theme/category_icons.dart';
import '../widgets.dart';

/// Every category with this month's totals, in MyMoney's sections (Income, then Expense; Transfers, which serves both,
/// last), under the wallets banner; then the merchants LEDGR learned from "Always use this category", where that choice
/// can be undone. The built-in eight can't be changed: the categoriser and the add form find Other, Income and the
/// rest by name.
class CategoriesScreen extends StatelessWidget {
  const CategoriesScreen({super.key});

  static const _sections = [
    ('Income categories', 'income'),
    ('Expense categories', 'expense'),
    ('Between your wallets', 'both'),
  ];

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const AllWalletsBanner(), // pinned: only the list below scrolls
      Expanded(
        child: Live(
          () {
            final (from, to) = monthRange(DateTime.now());
            return db.watchCategoryTotals(from, to);
          },
          (context, list) => ListView(
            physics: const AlwaysScrollableScrollPhysics(), // so a short list can still be pulled to sync
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 96), // room for the + button over the last row
            children: [
              for (final (title, type) in _sections) ...[
                if (list.any((t) => t.category.type == type)) SectionTitle(title),
                for (final t in list)
                  if (t.category.type == type) _CategoryTile(t.category, t.spent, t.received),
              ],
              const SectionTitle('Learned merchants'),
              Live(
                () => db.watchLearned(),
                (context, learned) => learned.isEmpty
                    ? Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'None yet. Change a transaction\'s category and tick "Always use this category" to teach LEDGR a merchant.',
                          style: mutedStyle,
                        ),
                      )
                    : Column(children: [for (final l in learned) _LearnedTile(l.merchant, l.category)]),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile(this.category, this.spent, this.received);
  final Category category;
  final int spent;
  final int received;

  @override
  Widget build(BuildContext context) {
    final builtIn = isSeededCategory(category);
    return Card(
      margin: const EdgeInsets.only(top: 8),
      elevation: 0,
      color: AppColors.card,
      shape: cardShape(),
      child: ListTile(
        leading: CategoryDisc(category),
        title: Text(category.name),
        subtitle: builtIn ? Text('Built in', style: mutedStyle) : null,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (spent > 0) Text('-${formatMinor(spent)}', style: TextStyle(color: AppColors.expense)),
                if (received > 0) Text('+${formatMinor(received)}', style: TextStyle(color: AppColors.income)),
              ],
            ),
            // The built-in ones have no menu; the space keeps their amounts in line with the others.
            builtIn
                ? const SizedBox(width: 48)
                : PopupMenuButton<String>(
                    icon: const Icon(Icons.more_horiz),
                    tooltip: 'More',
                    onSelected: (what) =>
                        what == 'edit' ? showCategoryDialog(context, category) : _confirmDelete(context, category),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
          ],
        ),
      ),
    );
  }
}

class _LearnedTile extends StatelessWidget {
  const _LearnedTile(this.merchant, this.category);
  final String merchant;
  final Category category;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: CategoryDisc(category, size: 32),
    title: Text(merchant),
    subtitle: Text('→ ${category.name}', style: mutedStyle),
    trailing: IconButton(
      onPressed: () => db.forgetMerchant(merchant), // easy to teach again, so no question first
      icon: const Icon(Icons.delete_outline),
      tooltip: 'Forget "$merchant"',
    ),
  );
}

Future<void> _confirmDelete(BuildContext context, Category category) async {
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Delete "${category.name}"?'),
      content: const Text(
        'Money out moves to Other and money in to Income, its learned merchants move with it, and its budgets are removed.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('CANCEL')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('DELETE')),
      ],
    ),
  );
  if (sure == true) await db.deleteCategory(category.id);
}

/// The add dialog, or the edit dialog for one of the user's own [category].
Future<void> showCategoryDialog(BuildContext context, [Category? category]) =>
    showDialog<void>(context: context, builder: (_) => _CategoryDialog(category));

class _CategoryDialog extends StatefulWidget {
  const _CategoryDialog(this.category);
  final Category? category;

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  late final _name = TextEditingController(text: widget.category?.name ?? '');
  late String _icon = widget.category?.icon ?? 'category';
  var _type = 'expense'; // chosen when adding; an existing category keeps its type
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final id = widget.category?.id;
    final taken = name.isNotEmpty && await db.categoryNameTaken(name, exceptId: id);
    if (!mounted) return;
    if (name.isEmpty || taken) {
      setState(() => _error = name.isEmpty ? 'Enter a name' : '"$name" is already a category');
      return;
    }
    await (id == null ? db.addCategory(name, _icon, type: _type) : db.editCategory(id, name, _icon));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.category == null ? 'Add category' : 'Edit category'),
    scrollable: true, // the keyboard leaves little room
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.category == null) ...[
          Text('Type', style: mutedStyle),
          const SizedBox(height: 4),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'income', label: Text('INCOME')),
              ButtonSegment(value: 'expense', label: Text('EXPENSE')),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() => _type = s.first),
          ),
          const SizedBox(height: 16),
        ],
        TextField(
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [LengthLimitingTextInputFormatter(24)],
          decoration: InputDecoration(labelText: 'Name', errorText: _error),
          onChanged: (_) => setState(() => _error = null),
        ),
        const SizedBox(height: 16),
        Text('Icon', style: mutedStyle),
        Wrap(
          children: [
            for (final key in categoryStyles.keys)
              IconButton(
                tooltip: key.replaceAll('_', ' '),
                onPressed: () => setState(() => _icon = key),
                style: IconButton.styleFrom(
                  shape: CircleBorder(
                    side: BorderSide(color: key == _icon ? AppColors.accent : Colors.transparent, width: 2),
                  ),
                ),
                // The disc wants a Category and reads only its icon key.
                icon: CategoryDisc(
                  Category(id: 0, name: key, icon: key, excludeFromTotals: false, type: 'expense'),
                  size: 32,
                ),
              ),
          ],
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL')),
      TextButton(onPressed: _save, child: const Text('SAVE')),
    ],
  );
}
