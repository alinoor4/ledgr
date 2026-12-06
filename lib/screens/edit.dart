import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../categorise.dart';
import '../db.dart';
import '../money.dart';
import '../widgets.dart';

/// What a message already tells us, to prefill the add form: a review item, or a pasted message.
class Draft {
  const Draft({
    this.amountMinor,
    this.debit = true,
    this.walletId,
    this.counterparty,
    this.at,
    this.rawText,
    this.sourceRef,
    this.reviewId,
  });
  final int? amountMinor;
  final bool debit;
  final int? walletId;
  final String? counterparty;
  final DateTime? at;
  final String? rawText;

  /// Set for an SMS taken from the review queue: saving under its ref means a later import skips it.
  final String? sourceRef;

  /// The review item to remove once the transaction is saved.
  final int? reviewId;
}

/// Add a transaction (optionally prefilled from a [draft]), or edit and delete [row]. The amount
/// is typed on the phone's own number keyboard and read through parseMinor, so it is stored as
/// integer paisa.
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
    required this.wallets,
    required this.categories,
    required this.merchants,
  });
  final TxRow? row;
  final Draft? draft;
  final List<Wallet> wallets;
  final List<Category> categories;

  /// The user's "always use this category" choices: lowercase merchant → category name.
  final Map<String, String> merchants;

  @override
  State<_EditForm> createState() => _EditFormState();
}

class _EditFormState extends State<_EditForm> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: widget.row != null
        ? _plain(widget.row!.tx.amountMinor)
        : widget.draft?.amountMinor == null
        ? ''
        : _plain(widget.draft!.amountMinor!),
  );
  late final _note = TextEditingController(text: widget.row?.tx.note ?? '');
  late final String? _counterparty = widget.row?.tx.counterparty ?? widget.draft?.counterparty;
  late bool _debit = widget.row != null ? widget.row!.tx.direction != 'credit' : widget.draft?.debit ?? true;
  late int _walletId = widget.row?.tx.walletId ?? widget.draft?.walletId ?? widget.wallets.first.id;
  late int _categoryId;
  late final int _firstCategoryId; // to tell when the user changes it
  late DateTime _at = widget.row?.tx.occurredAt ?? widget.draft?.at ?? DateTime.now();
  bool _always = false; // "always use this category for <counterparty>"

  @override
  void initState() {
    super.initState();
    _categoryId = widget.row?.tx.categoryId ?? _suggestedCategory();
    _firstCategoryId = _categoryId;
  }

  /// The user's own choice for this merchant, then the keywords, then Other (Income for money in).
  int _suggestedCategory() {
    final name = categoryName(_debit ? 'debit' : 'credit', widget.draft?.counterparty, widget.merchants);
    return widget.categories.firstWhere((c) => c.name == name).id;
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  /// 125000 → "1250", 125050 → "1250.50": what the user would have typed.
  static String _plain(int minor) =>
      minor % 100 == 0 ? '${minor ~/ 100}' : '${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';

  int _defaultCategory(bool debit) => widget.categories.firstWhere((c) => c.name == (debit ? 'Other' : 'Income')).id;

  static String? _checkAmount(String? v) {
    final s = (v ?? '').trim();
    if (!RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(s)) return 'Enter an amount like 250 or 250.50';
    return parseMinor(s)! > 0 ? null : 'The amount must be more than zero';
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

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final note = _note.text.trim();
    final direction = _debit ? 'debit' : 'credit';
    final minor = parseMinor(_amount.text)!;
    final row = widget.row;
    final draft = widget.draft;
    if (row == null) {
      // A draft from the review queue is saved under its SMS ref, so a later import skips it, and
      // takes its review item with it, in one transaction.
      await db.transaction(() async {
        await db
            .into(db.transactions)
            .insert(
              TransactionsCompanion.insert(
                walletId: _walletId,
                direction: direction,
                amountMinor: minor,
                categoryId: _categoryId,
                occurredAt: _at,
                source: draft?.sourceRef == null ? 'manual' : 'sms',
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
              direction: direction,
              amountMinor: minor,
              categoryId: _categoryId,
              occurredAt: _at,
              note: Value(note.isEmpty ? null : note),
            ),
          );
    }
    final who = _counterparty;
    if (_always && who != null) {
      await db
          .into(db.merchantCategories)
          .insertOnConflictUpdate(
            MerchantCategoriesCompanion.insert(merchant: who.toLowerCase(), categoryId: _categoryId),
          );
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this transaction?'),
        content: const Text('It is removed from your ledger.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('CANCEL')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('DELETE')),
        ],
      ),
    );
    if (sure != true) return;
    await (db.delete(db.transactions)..where((t) => t.id.equals(widget.row!.tx.id))).go();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: const CloseButton(),
      title: Text(widget.row == null ? 'Add transaction' : 'Edit transaction'),
      actions: [
        if (widget.row != null)
          IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline), tooltip: 'Delete'),
        TextButton.icon(onPressed: _save, icon: const Icon(Icons.check), label: const Text('SAVE')),
      ],
    ),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('EXPENSE')),
              ButtonSegment(value: false, label: Text('INCOME')),
            ],
            selected: {_debit},
            onSelectionChanged: (s) => setState(() {
              // The category follows the type unless the user picked one themselves.
              if (_categoryId == _defaultCategory(_debit)) _categoryId = _defaultCategory(s.first);
              _debit = s.first;
            }),
          ),
          const SizedBox(height: 20),
          TextFormField(
            controller: _amount,
            autofocus: widget.row == null && widget.draft?.amountMinor == null,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.]'))],
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
            decoration: const InputDecoration(labelText: 'Amount', prefixText: 'Rs '),
            validator: _checkAmount,
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<int>(
            initialValue: _walletId,
            decoration: const InputDecoration(labelText: 'Wallet'),
            items: [for (final w in widget.wallets) DropdownMenuItem(value: w.id, child: Text(w.name))],
            onChanged: (v) => _walletId = v!,
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<int>(
            key: ValueKey(_categoryId), // a new key shows the category the type switch just chose
            initialValue: _categoryId,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              for (final c in widget.categories)
                DropdownMenuItem(
                  value: c.id,
                  child: Row(children: [CategoryDisc(c, size: 28), const SizedBox(width: 12), Text(c.name)]),
                ),
            ],
            onChanged: (v) => setState(() => _categoryId = v!),
          ),
          if (_counterparty != null && _categoryId != _firstCategoryId)
            CheckboxListTile(
              value: _always,
              onChanged: (v) => setState(() => _always = v!),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: Text('Always use this category for "$_counterparty"'),
            ),
          const SizedBox(height: 16),
          InkWell(
            onTap: _pickDate,
            child: InputDecorator(
              decoration: const InputDecoration(labelText: 'Date', suffixIcon: Icon(Icons.calendar_today)),
              child: Text(DateFormat('EEE, MMM d, y').format(_at)),
            ),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _note,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
          ),
        ],
      ),
    ),
  );
}
