import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db.dart';
import '../money.dart';
import '../theme/app_colors.dart';
import '../theme/category_icons.dart';
import '../widgets.dart';

/// The categories on two tabs, Expense and Income (Transfers, which serves both, ends each), with this month's totals;
/// then the merchants LEDGR learned from "Always use this category", where that choice can be undone. The built-in
/// eight can't be changed: the categoriser and the add form find Other, Income and the rest by name.
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  var _type = 'expense'; // the tab: 'expense' or 'income'

  Future<void> _add() async {
    final saved = await openCategoryForm(context, type: _type);
    if (saved != null && mounted) setState(() => _type = saved); // the tab it went to, if the form changed it
  }

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(), // so a short list can still be pulled to sync
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
    children: [
      PillTabs<String>(
        const [('expense', 'Expense'), ('income', 'Income')],
        _type,
        (t) => setState(() => _type = t),
        fills: {'expense': AppColors.expensePill, 'income': AppColors.incomePill},
        expand: true,
      ),
      SectionTitle(
        _type == 'income' ? 'Income categories' : 'Expense categories',
        action: TextButton.icon(
          onPressed: _add,
          icon: const Icon(Icons.add, size: 20),
          label: const Text('Add category'),
        ),
      ),
      Live(
        () {
          final (from, to) = monthRange(DateTime.now());
          return db.watchCategoryTotals(from, to);
        },
        (context, list) {
          // Transfers ('both') is LEDGR's own mark for money between the user's wallets, not a category (MyMoney's way).
          final shown = [
            for (final t in list)
              if (t.category.type == _type) t,
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              groupCard([for (final t in shown) _CategoryRow(t.category, t.spent, t.received)]),
              if (shown.any((t) => t.spent > 0 || t.received > 0))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Amounts are for this month.', style: mutedStyle),
                ),
            ],
          );
        },
      ),
      const SectionTitle('Learned merchants'),
      Live(
        () => db.watchLearned(),
        (context, learned) => learned.isEmpty
            ? Text(
                'None yet. Change a transaction\'s category and tick "Always use this category" to teach LEDGR a merchant.',
                style: mutedStyle,
              )
            : groupCard([
                for (final l in learned)
                  _row(l.category, l.merchant, '→ ${l.category.name}', [
                    IconButton(
                      onPressed: () => db.forgetMerchant(l.merchant), // easy to teach again, so no question first
                      icon: Icon(Icons.delete_outline, color: AppColors.muted),
                      tooltip: 'Forget "${l.merchant}"',
                    ),
                  ]),
              ]),
      ),
    ],
  );
}

/// A row of this screen's cards: [category]'s disc, [title] over a muted [subtitle], then [trailing], which ends in
/// something 48 high (a button, or the space of one) so that every row is as tall.
Widget _row(Category category, String title, String? subtitle, List<Widget> trailing) => Padding(
  padding: const EdgeInsets.fromLTRB(14, 6, 2, 6),
  child: Row(
    children: [
      CategoryDisc(category),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.text),
            ),
            if (subtitle != null) Text(subtitle, style: mutedStyle),
          ],
        ),
      ),
      ...trailing,
    ],
  ),
);

/// A category with what went out of it and came into it this month. The user's own have a menu.
class _CategoryRow extends StatelessWidget {
  const _CategoryRow(this.category, this.spent, this.received);
  final Category category;
  final int spent;
  final int received;

  @override
  Widget build(BuildContext context) {
    final builtIn = isSeededCategory(category);
    return _row(category, category.name, builtIn ? 'Built in' : null, [
      if (spent > 0 || received > 0)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 120), // a big sum shrinks; the name keeps room
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (spent > 0)
                  Text(
                    '-${formatMinor(spent)}',
                    style: TextStyle(color: AppColors.expense, fontWeight: FontWeight.w700),
                  ),
                if (received > 0)
                  Text(
                    '+${formatMinor(received)}',
                    style: TextStyle(color: AppColors.income, fontWeight: FontWeight.w700),
                  ),
              ],
            ),
          ),
        ),
      // The built-in ones have no menu; the space keeps their amounts in line with the others.
      builtIn
          ? const SizedBox.square(dimension: 48)
          : PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, color: AppColors.muted),
              tooltip: 'More',
              onSelected: (what) =>
                  what == 'edit' ? openCategoryForm(context, category: category) : _confirmDelete(context, category),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
    ]);
  }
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
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: AppColors.expense),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (sure == true) await db.deleteCategory(category.id);
}

/// Add category, starting on [type] (the tab it was opened from), or Edit category for one of the user's own
/// [category]: a page like the wallet form. Returns the saved category's type, or null when nothing was saved.
Future<String?> openCategoryForm(BuildContext context, {Category? category, String type = 'expense'}) =>
    Navigator.push(context, MaterialPageRoute<String>(builder: (_) => _CategoryForm(category, type)));

class _CategoryForm extends StatefulWidget {
  const _CategoryForm(this.category, this.type);
  final Category? category;
  final String type;

  @override
  State<_CategoryForm> createState() => _CategoryFormState();
}

class _CategoryFormState extends State<_CategoryForm> {
  late final Category? _old = widget.category;
  late final _name = TextEditingController(text: _old?.name ?? '');
  late String _icon = _old?.icon ?? 'category';
  late String _type = _old?.type ?? widget.type; // chosen when adding; a category keeps it
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final id = _old?.id;
    final taken = name.isNotEmpty && await db.categoryNameTaken(name, exceptId: id);
    if (!mounted) return;
    if (name.isEmpty || taken) {
      setState(() => _error = name.isEmpty ? 'Enter a name' : '"$name" is already a category');
      return;
    }
    await (id == null ? db.addCategory(name, _icon, type: _type) : db.editCategory(id, name, _icon));
    if (mounted) Navigator.pop(context, _type);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(leading: const CloseButton(), title: Text(_old == null ? 'Add category' : 'Edit category')),
    body: Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            children: [
              if (_old == null) ...[
                PillTabs<String>(
                  const [('expense', 'Expense'), ('income', 'Income')],
                  _type,
                  (t) => setState(() => _type = t),
                  fills: {'expense': AppColors.expensePill, 'income': AppColors.incomePill},
                  expand: true,
                ),
                const SizedBox(height: 16),
              ],
              TextField(
                controller: _name,
                autofocus: _old == null,
                textCapitalization: TextCapitalization.sentences,
                inputFormatters: [LengthLimitingTextInputFormatter(24)],
                decoration: InputDecoration(labelText: 'Name', errorText: _error),
                onChanged: (_) => setState(() => _error = null),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 20, bottom: 8),
                child: Text(
                  'Icon',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text),
                ),
              ),
              GridView.count(
                crossAxisCount: 6,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (final key in categoryStyles.keys)
                    // the type's own icons, and the one the category has
                    if (key == _icon || sharedIcons.contains(key) || incomeIcons.contains(key) == (_type == 'income'))
                      IconButton(
                        tooltip: key.replaceAll('_', ' '),
                        isSelected: key == _icon,
                        onPressed: () => setState(() => _icon = key),
                        style: IconButton.styleFrom(
                          shape: CircleBorder(
                            side: BorderSide(color: key == _icon ? AppColors.accent : Colors.transparent, width: 2),
                          ),
                        ),
                        // The disc wants a Category and reads only its icon key.
                        icon: CategoryDisc(
                          Category(id: 0, name: key, icon: key, excludeFromTotals: false, type: 'expense'),
                          size: 36,
                        ),
                      ),
                ],
              ),
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.card,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(15, 10, 15, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: _save, child: const Text('Save')),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
