import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../categorise.dart';
import '../db.dart';
import '../money.dart';
import '../sync.dart';
import '../theme/app_colors.dart';
import '../widgets.dart';
import 'categories.dart' show openCategoryForm;

/// What a message already tells us, to prefill the add form: a review item, or a pasted message.
class Draft {
  const Draft({
    this.amountMinor,
    this.debit = true,
    this.walletId,
    this.counterparty,
    this.at,
    this.rawText,
    this.note,
    this.sourceRef,
    this.source = 'sms',
    this.reviewId,
  });
  final int? amountMinor;
  final bool debit;
  final int? walletId;
  final String? counterparty;
  final DateTime? at;
  final String? rawText;

  /// The note to start with: the subject of an email shared with LEDGR.
  final String? note;

  /// Set for a message taken from the review queue: saving under its ref means a later import skips it.
  final String? sourceRef;

  /// Where that message came from ('sms', 'notif' or 'screen'): the other half of its unique key.
  final String source;

  /// The review item to remove once the transaction is saved.
  final int? reviewId;
}

/// Asks, then deletes [tx], and with [linked] its whole transfer (deleteTransfer). The form's bin and a record's
/// details both come here. False if the user backed out.
Future<bool> confirmDelete(BuildContext context, Tx tx, {required bool linked}) async {
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(linked ? 'Delete this transfer?' : 'Delete this transaction?'),
      content: Text(
        linked
            ? 'The rows LEDGR added for it are removed. A payment read from a text or notification stays in your ledger.'
            : 'It is removed from your ledger.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: AppColors.expense),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (sure != true) return false;
  if (linked) {
    await deleteTransfer(db, tx);
  } else {
    await (db.delete(db.transactions)..where((t) => t.id.equals(tx.id))).go();
  }
  return true;
}

/// Add a transaction (optionally prefilled from a [draft]), or edit and delete [row]: MyMoney's add screen, with its
/// Expense | Income | Transfer switch and calculator keypad. The keypad's sum is worked out by evalMinor, so the
/// amount is stored as integer paisa. A transfer is two linked rows (saveTransfer in sync.dart).
class EditScreen extends StatefulWidget {
  const EditScreen({super.key, this.row, this.draft});
  final TxRow? row;
  final Draft? draft;

  @override
  State<EditScreen> createState() => _EditScreenState();
}

class _EditScreenState extends State<EditScreen> {
  late final _lookups = (
    db.select(db.wallets).get(),
    db.select(db.categories).get(),
    db.select(db.merchantCategories).get(),
    widget.row == null ? Future<Tx?>.value() : transferPeer(db, widget.row!.tx),
  ).wait;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _lookups,
    builder: (context, snap) {
      final data = snap.data;
      if (data == null) {
        return Scaffold(
          appBar: AppBar(leading: const CloseButton()),
          body: Center(child: snap.hasError ? Text('${snap.error}') : const CircularProgressIndicator()),
        );
      }
      final names = {for (final c in data.$2) c.id: c.name};
      return _EditForm(
        row: widget.row,
        draft: widget.draft,
        peer: data.$4,
        wallets: data.$1,
        categories: data.$2,
        merchants: {for (final m in data.$3) m.merchant: names[m.categoryId]!},
      );
    },
  );
}

class _EditForm extends StatefulWidget {
  const _EditForm({
    required this.row,
    required this.draft,
    required this.peer,
    required this.wallets,
    required this.categories,
    required this.merchants,
  });
  final TxRow? row;
  final Draft? draft;

  /// The transfer's other leg, when [row] is one of a linked pair.
  final Tx? peer;
  final List<Wallet> wallets;
  final List<Category> categories;

  /// The user's "always use this category" choices: lowercase merchant → category name.
  final Map<String, String> merchants;

  @override
  State<_EditForm> createState() => _EditFormState();
}

// MyMoney's keypad: the operators down the left, = at the bottom right.
const _keys = [
  ['+', '7', '8', '9'],
  ['−', '4', '5', '6'],
  ['×', '1', '2', '3'],
  ['÷', '0', '.', '='],
];
const _spoken = {'+': 'plus', '−': 'minus', '×': 'times', '÷': 'divided by', '.': 'point', '=': 'equals'};

class _EditFormState extends State<_EditForm> {
  late String _sum; // what the keypad typed: "450", "450+120.5"
  late final _note = TextEditingController(text: widget.row?.tx.note ?? widget.draft?.note ?? '');
  late final String? _counterparty = widget.row?.tx.counterparty ?? widget.draft?.counterparty;
  late bool _transfer = widget.peer != null;
  // Expense or income; in a transfer, whether the row's wallet is the From side (a debit) or the To side.
  late bool _debit = widget.row != null ? widget.row!.tx.direction != 'credit' : widget.draft?.debit ?? true;
  late int _walletId = widget.row?.tx.walletId ?? widget.draft?.walletId ?? widget.wallets.first.id;
  late int? _otherId = widget.peer?.walletId; // a transfer's other wallet
  late int _categoryId;
  late List<Category> _categories = widget.categories; // grows when a category is added from the picker
  late final int _firstCategoryId; // to tell when the user changes it
  late DateTime _at = widget.row?.tx.occurredAt ?? widget.draft?.at ?? DateTime.now();
  bool _always = false; // "always use this category for <counterparty>"
  String? _error; // why the last SAVE or = didn't go through

  @override
  void initState() {
    super.initState();
    final minor = widget.row?.tx.amountMinor ?? widget.draft?.amountMinor;
    _sum = minor == null ? '' : plainMinor(minor);
    _categoryId = widget.row?.tx.categoryId ?? _suggestedCategory();
    _firstCategoryId = _categoryId;
  }

  /// The user's own choice for this merchant, then the keywords, then Other (Income for money in).
  int _suggestedCategory() {
    final name = categoryName(_debit ? 'debit' : 'credit', widget.draft?.counterparty, widget.merchants);
    return _categories.firstWhere((c) => c.name == name).id;
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  int _defaultCategory(bool debit) => _categories.firstWhere((c) => c.name == (debit ? 'Other' : 'Income')).id;

  String get _direction => _debit ? 'debit' : 'credit';

  /// A transfer's From wallet ([from]) or To wallet: the row's own wallet is the From side when the row is a debit.
  int? _side(bool from) => from == _debit ? _walletId : _otherId;

  void _setSide(bool from, int id) {
    if (from == _debit) {
      _walletId = id;
    } else {
      _otherId = id;
    }
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _at,
      firstDate: DateTime(2000),
      lastDate: DateTime(DateTime.now().year + 1),
    );
    if (d != null) setState(() => _at = DateTime(d.year, d.month, d.day, _at.hour, _at.minute));
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
    if (t != null) setState(() => _at = DateTime(_at.year, _at.month, _at.day, t.hour, t.minute));
  }

  /// One keypad key. A number takes up to 9 digits and 2 decimals, a second operator replaces the first, and = works
  /// the sum out (evalMinor).
  void _press(String k) => setState(() {
    _error = null;
    if (k == '=') {
      _error = _amountError;
      if (_error == null) _sum = plainMinor(evalMinor(_sum)!);
      return;
    }
    final number = RegExp(r'[\d.]*$').firstMatch(_sum)![0]!; // the one being typed
    if ('+−×÷'.contains(k)) {
      if (_sum.isNotEmpty) _sum = (number.isEmpty ? _sum.substring(0, _sum.length - 1) : _sum) + k;
    } else if (k == '.') {
      if (!number.contains('.')) _sum += number.isEmpty ? '0.' : '.';
    } else if (number == '0') {
      _sum = _sum.substring(0, _sum.length - 1) + k;
    } else if (number.contains('.') ? number.length - number.indexOf('.') <= 2 : number.length < 9) {
      _sum += k;
    }
  });

  void _backspace() => setState(() {
    _error = null;
    if (_sum.isNotEmpty) _sum = _sum.substring(0, _sum.length - 1);
  });

  /// Why the keypad's sum can't be saved, or null.
  String? get _amountError {
    final minor = evalMinor(_sum);
    if (minor == null) return 'Enter an amount like 250 or 250.50';
    return minor < 0 ? 'The amount must be more than zero' : checkAmount(plainMinor(minor));
  }

  Future<void> _save() async {
    final error =
        _amountError ??
        (_transfer && (_otherId == null || _otherId == _walletId)
            ? 'Pick the two wallets the money moved between'
            : null);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final minor = evalMinor(_sum)!;
    final note = _note.text.trim();
    final row = widget.row;
    final draft = widget.draft;
    if (_transfer) {
      await saveTransfer(
        db,
        fromId: _side(true)!,
        toId: _side(false)!,
        minor: minor,
        at: _at,
        note: note.isEmpty ? null : note,
        row: row?.tx,
      );
    } else if (row == null) {
      // A draft from the review queue is saved under its SMS ref, so a later import skips it, and
      // takes its review item with it, in one transaction.
      await db.transaction(() async {
        await db
            .into(db.transactions)
            .insert(
              TransactionsCompanion.insert(
                walletId: _walletId,
                direction: _debit ? 'debit' : 'credit',
                amountMinor: minor,
                categoryId: _categoryId,
                occurredAt: _at,
                source: draft?.sourceRef == null ? 'manual' : draft!.source,
                sourceRef: Value(draft?.sourceRef),
                counterparty: Value(draft?.counterparty),
                rawText: Value(draft?.rawText),
                note: Value(note.isEmpty ? null : note),
              ),
            );
        if (draft?.reviewId != null) {
          await (db.delete(db.reviewItems)..where((r) => r.id.equals(draft!.reviewId!))).go();
        }
      });
    } else {
      await db
          .update(db.transactions)
          .replace(
            row.tx.copyWith(
              walletId: _walletId,
              direction: _debit ? 'debit' : 'credit',
              amountMinor: minor,
              categoryId: _categoryId,
              occurredAt: _at,
              note: Value(note.isEmpty ? null : note),
            ),
          );
    }
    final who = _counterparty;
    if (!_transfer && _always && who != null) {
      await db
          .into(db.merchantCategories)
          .insertOnConflictUpdate(
            MerchantCategoriesCompanion.insert(merchant: who.toLowerCase(), categoryId: _categoryId),
          );
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (await confirmDelete(context, widget.row!.tx, linked: widget.peer != null) && mounted) Navigator.pop(context);
  }

  /// A picker field, MyMoney's: [label] over a button that shows the choice (or the label until there is one) and
  /// opens a sheet.
  Widget _choice(String label, Widget icon, String? name, VoidCallback onPressed) => Expanded(
    child: Column(
      children: [
        Text(label, style: mutedStyle),
        const SizedBox(height: 6),
        OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            backgroundColor: AppColors.card,
            minimumSize: const Size.fromHeight(52),
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              icon,
              const SizedBox(width: 10),
              Flexible(child: Text(name ?? label, maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
      ],
    ),
  );

  /// A bottom sheet under a centred [title], at most most of the screen tall.
  Future<T?> _sheet<T>(String title, Widget Function(BuildContext) body) => showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Flexible(child: body(context)),
      ],
    ),
  );

  Widget _walletIcon(Wallet? w, {double size = 30}) =>
      IconBadge(walletLook(w).icon, walletLook(w).color, size: size, square: true);

  /// The wallet field [label], showing wallet [id]; [set] takes the one picked from "Select an account", where each
  /// wallet shows its balance (a wallet whose messages haven't said one yet shows none).
  Widget _walletChoice(String label, int? id, void Function(int) set) {
    final w = widget.wallets.where((w) => w.id == id).firstOrNull;
    return _choice(label, _walletIcon(w), w?.name, () async {
      final balances = {for (final b in await db.watchBalances().first) b.wallet.id: b.balance};
      if (!mounted) return;
      final picked = await _sheet<int>(
        'Select an account',
        (context) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            for (final w in widget.wallets)
              ListTile(
                leading: _walletIcon(w, size: 44),
                title: Text(w.name),
                trailing: balances[w.id] == null
                    ? null
                    : Text(
                        formatMinor(balances[w.id]!),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: balances[w.id]! < 0 ? AppColors.expense : AppColors.income,
                        ),
                      ),
                onTap: () => Navigator.pop(context, w.id),
              ),
          ],
        ),
      );
      if (picked != null) setState(() => set(picked));
    });
  }

  /// "Select a category": the type's categories as a grid of discs, three across, and Add new category, which
  /// opens the category form on this type and picks what it saves.
  Future<void> _pickCategory() async {
    const add = -1;
    final picked = await _sheet<int>(
      'Select a category',
      (context) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
        children: [
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.05,
            children: [
              for (final c in _categories)
                // Transfers is no category to pick: Transfer at the top makes one. An old row may hold one that
                // doesn't suit its type, so the one chosen is always there.
                if ((fitsDirection(c, _direction) && c.type != 'both') || c.id == _categoryId)
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => Navigator.pop(context, c.id),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CategoryDisc(c, size: 52),
                        const SizedBox(height: 8),
                        Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: OutlinedButton.icon(
              onPressed: () => Navigator.pop(context, add),
              icon: const Icon(Icons.add_circle_outline),
              label: const Text('Add new category'),
            ),
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    if (picked != add) {
      setState(() => _categoryId = picked);
      return;
    }
    final before = {for (final c in _categories) c.id};
    await openCategoryForm(context, type: _debit ? 'expense' : 'income');
    final now = await db.select(db.categories).get();
    final added = now.where((c) => !before.contains(c.id)).firstOrNull;
    if (!mounted) return;
    setState(() {
      _categories = now;
      if (added != null && fitsDirection(added, _direction)) _categoryId = added.id;
    });
  }

  /// A keypad key: a digit plain, an operator (and =) on a tint, as MyMoney shades them.
  Widget _key(String k) {
    final op = !'0123456789.'.contains(k);
    return Padding(
      padding: const EdgeInsets.all(3),
      child: Material(
        color: op ? AppColors.accentSoft : AppColors.card,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: () => _press(k),
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 52,
            child: Center(
              child: Text(
                k,
                semanticsLabel: _spoken[k],
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: op ? AppColors.accent : AppColors.text,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final category = _categories.firstWhere((c) => c.id == _categoryId);
    final shown = _sum.isEmpty ? '0' : _sum;
    final type = _transfer ? 'transfer' : _direction;
    final box = BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppColors.border),
    );
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leadingWidth: 120,
        leading: TextButton.icon(
          onPressed: () => Navigator.maybePop(context),
          icon: const Icon(Icons.close),
          label: const Text('Cancel'),
        ),
        actions: [
          if (widget.row != null)
            IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline), tooltip: 'Delete'),
          TextButton.icon(onPressed: _save, icon: const Icon(Icons.check), label: const Text('Save')),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              children: [
                PillTabs<String>(
                  const [('credit', 'Income'), ('debit', 'Expense'), ('transfer', 'Transfer')],
                  type,
                  (t) => setState(() {
                    _transfer = t == 'transfer';
                    if (_transfer) return;
                    _debit = t == 'debit';
                    // The category follows the type, unless the one chosen suits it.
                    if (!fitsDirection(category, _direction)) _categoryId = _defaultCategory(_debit);
                  }),
                  expand: true,
                  fills: {
                    'debit': AppColors.expensePill,
                    'credit': AppColors.incomePill,
                    'transfer': AppColors.primary,
                  },
                  // A linked transfer stays one (delete it to undo it). A review item is saved as its message first.
                  disabled: {
                    if (widget.peer != null) ...{'debit', 'credit'},
                    if (widget.draft?.sourceRef != null) 'transfer',
                  },
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: _transfer
                      ? [
                          _walletChoice('From', _side(true), (id) => _setSide(true, id)),
                          const SizedBox(width: 10),
                          _walletChoice('To', _side(false), (id) => _setSide(false, id)),
                        ]
                      : [
                          _walletChoice('Account', _walletId, (id) => _walletId = id),
                          const SizedBox(width: 10),
                          _choice('Category', CategoryDisc(category, size: 30), category.name, _pickCategory),
                        ],
                ),
                if (!_transfer && _counterparty != null && _categoryId != _firstCategoryId)
                  CheckboxListTile(
                    value: _always,
                    onChanged: (v) => setState(() => _always = v!),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    title: Text('Always use this category for "$_counterparty"'),
                  ),
                const SizedBox(height: 10),
                TextField(
                  controller: _note,
                  minLines: 3,
                  maxLines: 4,
                  decoration: const InputDecoration(hintText: 'Add notes'),
                ),
                const SizedBox(height: 10),
                Container(
                  decoration: box,
                  padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                shown,
                                semanticsLabel: 'Amount $shown',
                                style: TextStyle(fontSize: 40, fontWeight: FontWeight.w800, color: AppColors.text),
                              ),
                            ),
                            if (_error != null)
                              Semantics(
                                liveRegion: true,
                                child: Text(
                                  _error!,
                                  textAlign: TextAlign.end,
                                  style: TextStyle(color: AppColors.expense),
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: _backspace,
                        icon: const Icon(Icons.backspace_outlined),
                        tooltip: 'Backspace',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.background,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(9, 6, 9, 0),
                child: Column(
                  children: [
                    for (final keys in _keys) Row(children: [for (final k in keys) Expanded(child: _key(k))]),
                    IntrinsicHeight(
                      child: Row(
                        children: [
                          Expanded(
                            child: TextButton(onPressed: _pickDate, child: Text(DateFormat('MMM d, y').format(_at))),
                          ),
                          VerticalDivider(color: AppColors.border, indent: 10, endIndent: 10),
                          Expanded(
                            child: TextButton(onPressed: _pickTime, child: Text(DateFormat.jm().format(_at))),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
