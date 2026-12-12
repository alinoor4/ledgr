import 'package:flutter/material.dart';

import '../db.dart';
import '../money.dart';
import '../sync.dart' show pairTransfers;
import '../theme/app_colors.dart';
import '../widgets.dart';
import 'records.dart';

/// Whether a card (a transaction, or a transfer's two legs as one) passes the search box and the filters. [type] is
/// 'expense', 'income' or 'transfer'. The box finds names, notes, the message itself, categories, wallets and amounts.
bool recordMatches((TxRow, TxRow?) card, {String query = '', String? type, int? walletId, int? categoryId}) {
  final (row, other) = card;
  final legs = [row, ?other];
  final kind = row.category.name == 'Transfers' ? 'transfer' : (row.tx.direction == 'debit' ? 'expense' : 'income');
  if (type != null && type != kind) return false;
  if (walletId != null && !legs.any((l) => l.wallet.id == walletId)) return false;
  if (categoryId != null && row.category.id != categoryId) return false;
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final amount = q.replaceAll(',', ''); // "1,250" finds Rs 1,250.00
  return legs.any(
    (l) =>
        [
          l.tx.counterparty,
          l.tx.note,
          l.tx.rawText,
          l.category.name,
          l.wallet.name,
        ].any((s) => s != null && s.toLowerCase().contains(q)) ||
        (amount.isNotEmpty &&
            // the exact paisa, or the figure as the card shows it ("1251" when decimals are hidden)
            ((l.tx.amountMinor / 100).toStringAsFixed(2).contains(amount) ||
                formatMinor(l.tx.amountMinor).substring(3).replaceAll(',', '').contains(amount))),
  );
}

/// Search and filter every record, from the app bar's search icon (where MyMoney has it).
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static final _round = OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none);
  final _query = TextEditingController();
  String? _type;
  int? _wallet;
  int? _category;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  /// A drop-down of [items] by id, with [all] first for no filter.
  Widget _pick(String all, List<(int, String)> items, int? value, ValueChanged<int?> onChanged) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: DropdownButton<int?>(
        isExpanded: true,
        underline: const SizedBox.shrink(),
        borderRadius: BorderRadius.circular(14),
        dropdownColor: AppColors.card,
        value: value,
        items: [
          DropdownMenuItem(value: null, child: Text(all)),
          for (final (id, name) in items)
            DropdownMenuItem(
              value: id,
              child: Text(name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => setState(() => onChanged(v)),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: TextField(
        controller: _query,
        autofocus: true,
        decoration: InputDecoration(
          hintText: 'Search records',
          prefixIcon: const Icon(Icons.search),
          isDense: true,
          enabledBorder: _round,
          focusedBorder: _round,
        ),
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        if (_query.text.isNotEmpty)
          IconButton(onPressed: () => setState(_query.clear), icon: const Icon(Icons.close), tooltip: 'Clear'),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(
            children: [
              PillTabs<String?>(
                const [(null, 'All'), ('expense', 'Expense'), ('income', 'Income'), ('transfer', 'Transfer')],
                _type,
                (t) => setState(() => _type = t),
                expand: true,
              ),
              const SizedBox(height: 10),
              Live(
                () => db.select(db.wallets).watch(),
                (context, wallets) => Live(
                  () => db.select(db.categories).watch(),
                  (context, categories) => Row(
                    children: [
                      _pick('All wallets', [for (final w in wallets) (w.id, w.name)], _wallet, (v) => _wallet = v),
                      const SizedBox(width: 10),
                      _pick(
                        'All categories',
                        [
                          for (final c in categories)
                            if (c.type != 'both') (c.id, c.name), // the Transfer pill finds transfers
                        ],
                        _category,
                        (v) => _category = v,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          // shortcut: reads and filters the whole ledger in memory; move the filters into SQL if it gets slow
          child: Live(() => db.watchTx(), (context, rows) {
            final found = [
              for (final card in pairTransfers(rows))
                if (recordMatches(card, query: _query.text, type: _type, walletId: _wallet, categoryId: _category))
                  card,
            ];
            return found.isEmpty
                ? const EmptyState(Icons.search_off, 'Nothing found.')
                : ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: dayRows(found));
          }),
        ),
      ],
    ),
  );
}
