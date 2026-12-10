import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'db.dart';
import 'money.dart';
import 'widgets.dart';

// With the encrypted backup (backup.dart), what leaves the phone, and only when the user sends it: the ledger
// as a CSV, and a message's layout with its digits masked. All go through the share sheet, so LEDGR needs no
// INTERNET.

/// One CSV field: quoted when it holds a comma, a quote or a line break (quotes doubled). A leading
/// = + - @ gets a ' in front, or a spreadsheet would run the field as a formula: a counterparty is
/// whatever name the other person's bank sent.
String csvField(String? s) {
  var f = s ?? '';
  if (f.startsWith(RegExp(r'[=+\-@\t\r]'))) f = "'$f";
  return RegExp(r'[",\r\n]').hasMatch(f) ? '"${f.replaceAll('"', '""')}"' : f;
}

/// [rows] as CSV text, in the order given. The wallet's own message text is left out: it carries
/// account numbers and balances.
String ledgerCsv(List<TxRow> rows) {
  final out = StringBuffer('Date,Wallet,Category,Type,Amount,Counterparty,Note,Source\r\n');
  for (final r in rows) {
    final t = r.tx;
    out.write(
      [
        DateFormat('yyyy-MM-dd HH:mm').format(t.occurredAt),
        csvField(r.wallet.name),
        csvField(r.category.name),
        // A transfer is neither (the totals leave it out); the direction stays, as the amount has no sign.
        r.category.excludeFromTotals
            ? (t.direction == 'debit' ? 'Transfer out' : 'Transfer in')
            : (t.direction == 'debit' ? 'Expense' : 'Income'),
        plainMinor(t.amountMinor),
        csvField(t.counterparty),
        csvField(t.note),
        t.source,
      ].join(','),
    );
    out.write('\r\n');
  }
  return out.toString();
}

/// Asks first, because the file is not encrypted, then opens the share sheet with the whole ledger as a CSV.
Future<void> askExportCsv(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Export your ledger?'),
      content: const Text(
        'This makes a CSV of every transaction. The file is not encrypted: it goes to whichever app you '
        'pick next, and that app keeps it. The text of your bank messages is left out.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('CANCEL')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('EXPORT')),
      ],
    ),
  );
  if (go != true) return;
  try {
    final rows = await db.watchTx().first;
    final name = 'ledgr-${DateFormat('yyyy-MM-dd').format(DateTime.now())}.csv';
    final file = File(p.join((await getTemporaryDirectory()).path, name));
    // The BOM makes Excel read names in other scripts as UTF-8.
    await file.writeAsString('﻿${ledgerCsv(rows.reversed.toList())}');
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/csv')],
          subject: 'LEDGR export',
        ),
      );
    } finally {
      // share_plus has copied it for the receiving app (and drops that copy at its next share).
      await file.delete();
    }
  } catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Export failed: $e')));
  }
}

/// [body] with every digit replaced by N: the layout of a message without its amounts, balances or numbers.
String maskDigits(String body) => body.replaceAll(RegExp(r'\d'), 'N');

/// Shows what would be sent, the message with its digits masked, and shares it only if the user agrees.
/// Names and other words stay in it, which is why the user sees it first.
Future<void> shareLayout(BuildContext context, String body) async {
  final masked = maskDigits(body);
  final send = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Share this layout?'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Every digit is replaced by N, so no amount, balance or number is in it. Names and other '
            'words are. This is exactly what you would send, to an app you pick next:',
            style: mutedStyle,
          ),
          const SizedBox(height: 12),
          Text(masked),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('CANCEL')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('SHARE')),
      ],
    ),
  );
  if (send == true) await SharePlus.instance.share(ShareParams(text: masked, subject: 'LEDGR message layout'));
}
