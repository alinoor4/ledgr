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

/// The balance card (Records' own, for this month), then a card per wallet. A message-read wallet's balance is what its
/// latest message quoted (with the date, since it can be old); Cash and the wallets the user adds, which no message
/// describes, add up their own entries. (What went in and out of each this month is on Analysis, Net flow.) Cash is
/// seeded, so the list is never empty. A tap opens that wallet's transactions; the `…` menu edits or deletes it.
class WalletsScreen extends StatelessWidget {
  const WalletsScreen({super.key});

  @override
  Widget build(BuildContext context) => Live(
    () => db.watchBalances(),
    (context, list) => ListView(
      physics: const AlwaysScrollableScrollPhysics(), // so a short list can still be pulled to sync
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        BalanceHero(monthRange(DateTime.now()).$1),
        SectionTitle(
          'Wallets',
          action: TextButton.icon(
            onPressed: () => openWalletForm(context),
            icon: const Icon(Icons.add, size: 20),
            label: const Text('Add wallet'),
          ),
        ),
        for (final b in list) _WalletCard(b.wallet, b.balance),
      ],
    ),
  );
}

/// A wallet with its balance, what kind it is, and how old the balance is.
class _WalletCard extends StatelessWidget {
  const _WalletCard(this.wallet, this.balance);
  final Wallet wallet;
  final int? balance; // null until a message from the wallet quotes one

  @override
  Widget build(BuildContext context) {
    final type = walletType(wallet);
    final limit = wallet.creditLimitMinor;
    final facts = [
      if (type != null) walletTypes[type]!.label,
      // The quote's own date: the message may be old, and later payments are not subtracted.
      if (wallet.lastBalanceAt != null) 'as of ${DateFormat('MMM d, h:mm a').format(wallet.lastBalanceAt!)}',
      if (type == 'card' && limit != null) creditLeft(limit, balance),
      if (!wallet.includeInNet) 'Not in net balance',
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: cardBox(radius: 18),
      child: Material(
        type: MaterialType.transparency, // for the ripple, over the card's colour
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => TransactionsScreen(title: wallet.name, walletId: wallet.id),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 2, 12),
            child: Row(
              children: [
                WalletIcon(wallet),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              wallet.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 140), // a big sum shrinks; the name keeps room
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: balance == null
                                  ? Text('No balance yet', style: mutedStyle)
                                  : Text(
                                      formatMinor(balance!),
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: balance! < 0 ? AppColors.expense : AppColors.text,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                      if (facts.isNotEmpty) Text(facts.join(' · '), style: mutedStyle),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert, color: AppColors.muted),
                  tooltip: 'More',
                  onSelected: (what) =>
                      what == 'edit' ? openWalletForm(context, wallet) : _confirmDelete(context, wallet),
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('Edit')),
                    if (canDeleteWallet(wallet)) const PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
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
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: AppColors.expense),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (sure == true) await deleteWallet(db, wallet);
}

/// Add wallet, or Edit wallet for [wallet]: a page in the reference's layout.
Future<void> openWalletForm(BuildContext context, [Wallet? wallet]) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => _WalletForm(wallet)));

class _WalletForm extends StatefulWidget {
  const _WalletForm(this.wallet);
  final Wallet? wallet;

  @override
  State<_WalletForm> createState() => _WalletFormState();
}

class _WalletFormState extends State<_WalletForm> {
  late final Wallet? _old = widget.wallet;
  late String? _type = _old == null ? 'bank' : walletType(_old); // null: a wallet nobody has said the kind of
  // A credit card's initial amount is what it owed: typed as more than zero, stored below zero.
  late final _opening = TextEditingController(text: plainMinor((_card ? -1 : 1) * (_old?.openingBalanceMinor ?? 0)));
  late final _name = TextEditingController(text: _old?.name ?? '');
  late final _limit = TextEditingController(
    text: _old?.creditLimitMinor == null ? '' : plainMinor(_old!.creditLimitMinor!),
  );
  late final _notes = TextEditingController(text: _old?.notes ?? '');
  late bool _inNet = _old?.includeInNet ?? true;
  // An existing wallet keeps the icon it has (none, for a message wallet that never had one) until another is picked.
  late String? _icon = _old == null ? walletTypes['bank']!.icon : _old.icon;
  String? _nameError;
  String? _amountError;
  String? _limitError;

  // A wallet a message describes shows what its messages quote, so an initial amount means nothing there.
  bool get _hasOpening => _old == null || addsUpOwnEntries(_old);
  bool get _card => _type == 'card';

  @override
  void dispose() {
    for (final c in [_opening, _name, _limit, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final limitText = _card ? _limit.text.trim() : '';
    final id = _old?.id;
    final taken = name.isNotEmpty && await db.walletNameTaken(name, exceptId: id);
    if (!mounted) return;
    setState(() {
      _nameError = name.isEmpty ? 'Enter a name' : (taken ? '"$name" is already a wallet' : null);
      _amountError = _hasOpening ? checkAmount(_opening.text, allowZero: true) : null;
      _limitError = limitText.isEmpty ? null : checkAmount(limitText);
    });
    if (_nameError != null || _amountError != null || _limitError != null) return;
    final typed = _hasOpening ? parseMinor(_opening.text.trim())! : null;
    final opening = typed == null ? null : (_card ? -typed : typed);
    final limit = limitText.isEmpty ? null : parseMinor(limitText);
    final notes = _notes.text.trim().isEmpty ? null : _notes.text.trim();
    if (id == null) {
      await db.addWallet(
        name,
        _icon!,
        opening!,
        type: _type,
        creditLimitMinor: limit,
        notes: notes,
        includeInNet: _inNet,
      );
    } else {
      await db.editWallet(
        id,
        name: name,
        icon: _icon,
        openingMinor: opening,
        type: _type,
        creditLimitMinor: limit,
        notes: notes,
        includeInNet: _inNet,
      );
    }
    if (mounted) Navigator.pop(context);
  }

  Widget _amountField(TextEditingController controller, String label, String? error, {String? helper, double? size}) =>
      TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.]'))],
        style: size == null ? null : TextStyle(fontSize: size, fontWeight: FontWeight.w800, color: AppColors.text),
        decoration: InputDecoration(
          labelText: label,
          prefixText: 'Rs ',
          prefixStyle: size == null
              ? null
              : TextStyle(fontSize: size, fontWeight: FontWeight.w700, color: AppColors.muted),
          helperText: helper,
          helperMaxLines: 2,
          errorText: error,
        ),
        onChanged: (_) => setState(() => _amountError = _limitError = null),
      );

  /// A kind of wallet as a tile: its icon over its name, the chosen one in the accent colour. It picks its icon too.
  Widget _typeTile(String key, ({String label, String icon}) t) {
    final on = key == _type;
    final colour = on ? AppColors.accent : AppColors.text;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(color: on ? AppColors.accent : AppColors.border, width: on ? 1.5 : 1),
    );
    return Semantics(
      selected: on,
      child: Material(
        color: on ? AppColors.accentSoft : AppColors.card,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: () => setState(() {
            _type = key;
            _icon = t.icon;
          }),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(walletStyles[t.icon]!.icon, color: on ? AppColors.accent : AppColors.muted),
              const SizedBox(height: 6),
              Text(
                t.label,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: colour),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(
      text,
      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(leading: const CloseButton(), title: Text(_old == null ? 'Add wallet' : 'Edit wallet')),
    body: Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            children: [
              if (_hasOpening) ...[
                _amountField(
                  _opening,
                  _card ? 'Amount owed' : 'Initial amount',
                  _amountError,
                  helper: 'Not counted in any month\'s expense or income',
                  size: 26,
                ),
                const SizedBox(height: 16),
              ],
              TextField(
                controller: _name,
                autofocus: _old == null,
                textCapitalization: TextCapitalization.sentences,
                inputFormatters: [LengthLimitingTextInputFormatter(24)],
                decoration: InputDecoration(labelText: 'Name', errorText: _nameError),
                onChanged: (_) => setState(() => _nameError = null),
              ),
              _label('Type'),
              GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 1.5,
                children: [for (final MapEntry(:key, :value) in walletTypes.entries) _typeTile(key, value)],
              ),
              if (_card) ...[const SizedBox(height: 16), _amountField(_limit, 'Credit limit (optional)', _limitError)],
              const SizedBox(height: 16),
              TextField(
                controller: _notes,
                minLines: 1,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                inputFormatters: [LengthLimitingTextInputFormatter(200)],
                decoration: const InputDecoration(labelText: 'Notes (optional)'),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                value: _inNet,
                onChanged: (on) => setState(() => _inNet = on),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Include in net balance',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text),
                ),
              ),
              _label('Icon'),
              Wrap(
                children: [
                  for (final MapEntry(:key, :value) in walletStyles.entries)
                    IconButton(
                      tooltip: key.replaceAll('_', ' '),
                      onPressed: () => setState(() => _icon = key),
                      style: IconButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: key == _icon ? AppColors.accent : Colors.transparent, width: 2),
                        ),
                      ),
                      icon: IconBadge(value.icon, value.color, size: 40, square: true),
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
