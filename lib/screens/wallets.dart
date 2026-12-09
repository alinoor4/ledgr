import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../money.dart';
import '../sync.dart' show deleteWallet;
import '../theme/app_colors.dart';
import '../theme/category_icons.dart';
import '../widgets.dart';
import 'records.dart';

/// The banner over every wallet, then a card each, then ADD NEW WALLET. A message-read wallet's balance is what its
/// latest message quoted (with the date, since it can be old); Cash and the wallets the user adds, which no message
/// describes, add up their own entries. Under each balance, what went out of the wallet and came into it this month.
/// Cash is seeded, so the list is never empty. A tap opens that wallet's transactions; the `…` menu edits or deletes it.
class WalletsScreen extends StatelessWidget {
  const WalletsScreen({super.key});

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const AllWalletsBanner(), // pinned: only the list below scrolls
      Expanded(
        child: Live(
          () => db.watchBalances(),
          (context, list) => Live(
            () {
              final (from, to) = monthRange(DateTime.now());
              return db.watchTx(from: from, to: to);
            },
            (context, rows) {
              final (:out, :into) = walletSums([
                for (final b in list) b.wallet,
              ], rows.where((r) => !r.category.excludeFromTotals));
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(), // so a short list can still be pulled to sync
                padding: const EdgeInsets.all(16),
                children: [
                  for (final b in list) _WalletCard(b.wallet, b.balance, out[b.wallet.id]!, into[b.wallet.id]!),
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Center(
                      child: OutlinedButton.icon(
                        onPressed: () => showWalletDialog(context),
                        icon: const Icon(Icons.add_circle_outline),
                        label: const Text('ADD NEW WALLET'),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ],
  );
}

/// A wallet with its balance and how old that is, and its month's chips; tapping opens that wallet's transactions.
class _WalletCard extends StatelessWidget {
  const _WalletCard(this.wallet, this.balance, this.out, this.into);
  final Wallet wallet;
  final int? balance; // null until a message from the wallet quotes one
  final int out;
  final int into;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(top: 8),
    elevation: 0,
    color: AppColors.card,
    shape: cardShape(),
    child: Column(
      children: [
        ListTile(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => TransactionsScreen(title: wallet.name, walletId: wallet.id),
            ),
          ),
          leading: WalletIcon(wallet),
          title: Text(wallet.name),
          subtitle: balance == null
              ? const Text('No balance in its messages yet', style: mutedStyle)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Balance: ${formatMinor(balance!)}',
                      style: TextStyle(color: balance! < 0 ? AppColors.expense : AppColors.income),
                    ),
                    // The quote's own date: the message may be old, and later payments are not subtracted.
                    if (wallet.lastBalanceAt != null)
                      Text('as of ${DateFormat('MMM d, h:mm a').format(wallet.lastBalanceAt!)}', style: mutedStyle),
                  ],
                ),
          trailing: PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz),
            tooltip: 'More',
            onSelected: (what) => what == 'edit' ? showWalletDialog(context, wallet) : _confirmDelete(context, wallet),
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'edit', child: Text('Edit')),
              if (canDeleteWallet(wallet)) const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ),
        // Under the tile, not in it: the chips get the card's whole width.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SpentReceived(out, into, label: 'This month:'),
          ),
        ),
      ],
    ),
  );
}

Future<void> _confirmDelete(BuildContext context, Wallet wallet) async {
  final count = (await db.getTx(walletId: wallet.id)).length;
  if (!context.mounted) return;
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Delete "${wallet.name}"?'),
      content: Text(
        '${count == 1 ? '1 transaction' : '$count transactions'} in it will be deleted too. '
        'A transfer to or from it is removed from the other wallet as well.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('CANCEL')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('DELETE')),
      ],
    ),
  );
  if (sure == true) await deleteWallet(db, wallet);
}

/// The add dialog, or the edit dialog for [wallet]. MyMoney's Add new account: an initial amount, a name and an icon.
Future<void> showWalletDialog(BuildContext context, [Wallet? wallet]) =>
    showDialog<void>(context: context, builder: (_) => _WalletDialog(wallet));

class _WalletDialog extends StatefulWidget {
  const _WalletDialog(this.wallet);
  final Wallet? wallet;

  @override
  State<_WalletDialog> createState() => _WalletDialogState();
}

class _WalletDialogState extends State<_WalletDialog> {
  late final _name = TextEditingController(text: widget.wallet?.name ?? '');
  late final _opening = TextEditingController(text: plainMinor(widget.wallet?.openingBalanceMinor ?? 0));
  // An existing wallet keeps the icon it has (none, for a message wallet that never had one) until another is picked.
  late String? _icon = widget.wallet == null ? 'account_balance_wallet' : widget.wallet!.icon;
  String? _nameError;
  String? _amountError;

  // A wallet a message describes shows what its messages quote, so an initial amount means nothing there.
  bool get _hasOpening => widget.wallet == null || addsUpOwnEntries(widget.wallet!);

  @override
  void dispose() {
    _name.dispose();
    _opening.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final id = widget.wallet?.id;
    final taken = name.isNotEmpty && await db.walletNameTaken(name, exceptId: id);
    if (!mounted) return;
    setState(() {
      _nameError = name.isEmpty ? 'Enter a name' : (taken ? '"$name" is already a wallet' : null);
      _amountError = _hasOpening ? checkAmount(_opening.text, allowZero: true) : null;
    });
    if (_nameError != null || _amountError != null) return;
    final opening = _hasOpening ? parseMinor(_opening.text.trim()) : null;
    if (id == null) {
      await db.addWallet(name, _icon!, opening!);
    } else {
      await db.editWallet(id, name: name, icon: _icon, openingMinor: opening);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.wallet == null ? 'Add new wallet' : 'Edit wallet'),
    scrollable: true, // the keyboard leaves little room
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_hasOpening)
          TextField(
            controller: _opening,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.]'))],
            decoration: InputDecoration(
              labelText: 'Initial amount',
              helperText: 'Not counted in any month\'s expense or income',
              helperMaxLines: 2,
              errorText: _amountError,
            ),
            onChanged: (_) => setState(() => _amountError = null),
          ),
        TextField(
          controller: _name,
          autofocus: widget.wallet == null,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [LengthLimitingTextInputFormatter(24)],
          decoration: InputDecoration(labelText: 'Name', errorText: _nameError),
          onChanged: (_) => setState(() => _nameError = null),
        ),
        const SizedBox(height: 16),
        const Text('Icon', style: mutedStyle),
        Wrap(
          children: [
            for (final key in walletStyles.keys)
              IconButton(
                tooltip: key.replaceAll('_', ' '),
                onPressed: () => setState(() => _icon = key),
                style: IconButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: key == _icon ? AppColors.accent : Colors.transparent, width: 2),
                  ),
                ),
                // The tile wants a Wallet and reads only its icon key.
                icon: WalletIcon(Wallet(id: 0, name: key, openingBalanceMinor: 0, icon: key)),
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
