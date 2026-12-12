import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../money.dart';
import '../sync.dart' show transferPeer;
import '../theme/app_colors.dart';
import '../widgets.dart';
import 'edit.dart';

const _sources = {
  'sms': 'Text message',
  'notif': 'Notification',
  'email': 'Email',
  'screen': 'Screen reading',
  'manual': 'Typed in',
  'transfer': 'Added as a transfer',
};

/// A record's details, from its card (MyMoney's pop-up), with the message it was read from. [other] is the second leg
/// when the card is a whole transfer.
Future<void> showRecord(BuildContext context, TxRow row, TxRow? other) {
  final t = row.tx;
  final debit = t.direction == 'debit';
  final legs = [row, ?other];
  final lines = [
    if (other == null)
      ('Wallet', row.wallet.name)
    else ...[
      ('From', debit ? row.wallet.name : other.wallet.name),
      ('To', debit ? other.wallet.name : row.wallet.name),
    ],
    if (row.category.type != 'both') ('Category', row.category.name), // a transfer has none
    if (other == null && t.counterparty != null) ('Name', t.counterparty!),
    if ((t.note ?? '').isNotEmpty) ('Note', t.note!),
    ('When', DateFormat('EEE, MMM d, yyyy · h:mm a').format(t.occurredAt)),
    ('Source', {for (final l in legs) _sources[l.tx.source] ?? l.tx.source}.join(' and ')),
  ];
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Row(
        children: [
          CategoryDisc(row.category, size: 48),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.category.name == 'Transfers' ? 'Transfer' : (debit ? 'Expense' : 'Income'),
                  style: mutedStyle.copyWith(fontWeight: FontWeight.w600),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    other == null ? '${debit ? '-' : '+'}${formatMinor(t.amountMinor)}' : formatMinor(t.amountMinor),
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: other != null ? AppColors.text : (debit ? AppColors.expense : AppColors.income),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, value) in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: '$label: ', style: mutedStyle.copyWith(fontSize: 14)),
                      TextSpan(text: value),
                    ],
                  ),
                  style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.text),
                ),
              ),
            for (final l in legs)
              if (l.tx.rawText != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: AppColors.tint, borderRadius: BorderRadius.circular(12)),
                  child: SelectableText(l.tx.rawText!, style: mutedStyle.copyWith(height: 1.45)),
                ),
          ],
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween, // Delete apart at the left, out of the way of Edit
      actions: [
        IconButton(
          color: AppColors.expense,
          onPressed: () async {
            final linked = await transferPeer(db, t) != null;
            if (!context.mounted) return;
            if (await confirmDelete(context, t, linked: linked) && context.mounted) Navigator.pop(context);
          },
          icon: const Icon(Icons.delete_outline),
          tooltip: 'Delete',
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () =>
                  Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => EditScreen(row: row))),
              child: const Text('Edit'),
            ),
          ],
        ),
      ],
    ),
  );
}
