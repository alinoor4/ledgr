import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../money.dart';
import '../widgets.dart';

/// Add a transaction, or edit and delete [row]. The amount is typed on the phone's own number
/// keyboard and read through parseMinor, so it is stored as integer paisa.
class EditScreen extends StatefulWidget {
  const EditScreen({super.key, this.row});
  final TxRow? row;

  @override
  State<EditScreen> createState() => _EditScreenState();
}

class _EditScreenState extends State<EditScreen> {
  late final _lookups = (db.select(db.wallets).get(), db.select(db.categories).get()).wait;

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
      return _EditForm(row: widget.row, wallets: data.$1, categories: data.$2);
    },
  );
}

class _EditForm extends StatefulWidget {
  const _EditForm({required this.row, required this.wallets, required this.categories});
  final TxRow? row;
  final List<Wallet> wallets;
  final List<Category> categories;

  @override
  State<_EditForm> createState() => _EditFormState();
}

class _EditFormState extends State<_EditForm> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(text: widget.row == null ? '' : _plain(widget.row!.tx.amountMinor));
  late final _note = TextEditingController(text: widget.row?.tx.note ?? '');
  late bool _debit = widget.row?.tx.direction != 'credit';
  late int _walletId = widget.row?.tx.walletId ?? widget.wallets.first.id;
  late int _categoryId = widget.row?.tx.categoryId ?? _defaultCategory(_debit);
  late DateTime _at = widget.row?.tx.occurredAt ?? DateTime.now();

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
    if (row == null) {
      await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          walletId: _walletId,
          direction: direction,
          amountMinor: minor,
          categoryId: _categoryId,
          occurredAt: _at,
          source: 'manual',
          note: Value(note.isEmpty ? null : note),
        ),
      );
    } else {
      await db.update(db.transactions).replace(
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
            autofocus: widget.row == null,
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
