import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'db.dart';
import 'money.dart';
import 'parser.dart' show rupeeAmounts;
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
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Export')),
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

// A word that introduces a person: the capitalised words after it are a name, by their shape.
final _introducer = RegExp(r'^(to|from|by|dear|beneficiary|sender|receiver|recipient|name|mr|ms|mrs)$');
// Words that look like a name after one of those but are the banks, wallets and the message's own words: kept.
final _notNames = RegExp(
  r'^(you|your|account|acc|a/c|ac|wallet|bank|card|iban|raast|ibft|mobile|number|no|rs|pkr|pak|pakistan|jazzcash|'
  r'easypaisa|nayapay|sadapay|upaisa|meezan|mashreq|neo|hbl|ubl|mcb|nbp|js|alfalah|habib|al|metro|habibmetro|'
  r'standard|chartered|askari|faysal|allied|islami|bankislami|digital|app|debit|credit|atm|pos|ref|tid|id|via|own|'
  r'self|customer|valued|merchant|online|transfer|payment|name)$',
  caseSensitive: false,
);

/// [s] with the name-shaped words after "to", "from", "Dear"… replaced by NAME: up to four capitalised words, ending
/// at a lower-case word, a bank's or the message's own word, a word with digits, or punctuation after a word.
String _hideNames(String s) {
  final tokens = RegExp(r'\S+|\s+').allMatches(s).map((m) => m[0]!).toList();
  final out = StringBuffer();
  for (var i = 0; i < tokens.length; i++) {
    out.write(tokens[i]);
    // (a NAME put in already is not the word "name")
    if (tokens[i].startsWith('NAME') ||
        !_introducer.hasMatch(tokens[i].toLowerCase().replaceAll(RegExp(r'[.:]+$'), ''))) {
      continue;
    }
    var j = i, words = 0; // j: the last token taken
    String? tail;
    while (words < 4 && j + 2 < tokens.length && tail == null) {
      // initials too: "Z.ABBAS", and "M." before "Usman Riaz" (its dot doesn't end the name)
      final m = RegExp(r"^((?:[A-Z]\.)*[A-Z][A-Za-z'-]*)([.,:;!?)]*)$").firstMatch(tokens[j + 2]);
      if (m == null || _notNames.hasMatch(m[1]!)) break;
      words++;
      j += 2;
      if (m[2]!.isNotEmpty && !(m[1]!.length == 1 && m[2] == '.')) tail = m[2];
    }
    if (words == 0) continue;
    out
      ..write(tokens[i + 1])
      ..write('NAME${tail ?? ''}');
    i = j;
  }
  return out.toString();
}

/// A message ready for the corpus, made on the phone before it is shared: amounts and balances stay (a number after
/// Rs or PKR, as the parser reads it), and every other digit becomes N (account, card, phone and CNIC numbers, IBANs,
/// transaction ids, dates). [names] (the counterparty the parser found) and name-shaped words after "to", "from",
/// "Dear"… become NAME, emails become EMAIL. shortcut: a name in another place or in lower case gets through, which
/// is why the user sees every line before sharing and the corpus is checked again before it is committed.
String anonymise(String text, {Iterable<String?> names = const []}) {
  var s = text;
  for (final n in names) {
    if (n != null && n.trim().length > 1) {
      s = s.replaceAll(RegExp(RegExp.escape(n.trim()), caseSensitive: false), 'NAME');
    }
  }
  s = s.replaceAll(RegExp(r'[\w.+-]+@[\w-]+\.[\w.]+'), 'EMAIL');
  s = _hideNames(s);
  // Digits outside an amount become N.
  final out = StringBuffer();
  var at = 0;
  for (final m in rupeeAmounts.allMatches(s)) {
    out
      ..write(maskDigits(s.substring(at, m.start)))
      ..write(m[0]);
    at = m.end;
  }
  return (out..write(maskDigits(s.substring(at)))).toString();
}

/// A sender as the corpus may keep it: a short code or a name like "8025" or "JazzCash", but a person's phone number
/// becomes PHONE.
String anonymousSender(String sender) => RegExp(r'^\+?\d{7,}$').hasMatch(sender.trim()) ? 'PHONE' : sender;

/// Every message LEDGR holds (the payments read from texts and notifications, and those waiting in review) as JSON
/// lines for the corpus, anonymised: where it came from, what LEDGR made of it (the amount in paisa, or "review"),
/// and the text. No dates and no wallet names of the user's own.
Future<List<String>> sampleLines(AppDatabase d) async {
  final lines = <String>[];
  for (final r in await d.watchTx().first) {
    final t = r.tx;
    if (t.rawText == null || (t.source != 'sms' && t.source != 'notif')) continue;
    lines.add(
      jsonEncode({
        'channel': t.source,
        'provider': r.wallet.provider,
        'kind': t.direction,
        'amountMinor': t.amountMinor,
        'text': anonymise(t.rawText!, names: [t.counterparty]),
      }),
    );
  }
  for (final i in await d.select(d.reviewItems).get()) {
    lines.add(
      jsonEncode({'channel': i.source, 'from': anonymousSender(i.sender), 'kind': 'review', 'text': anonymise(i.body)}),
    );
  }
  return lines;
}

/// Shows every line that would be sent, anonymised, and shares them as one file only if the user agrees. For
/// building the parser's test corpus from other people's phones (plan M0).
Future<void> askShareSamples(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final lines = await sampleLines(db);
  if (!context.mounted) return;
  if (lines.isEmpty) {
    messenger.showSnackBar(const SnackBar(content: Text('No bank messages yet. Sync first.')));
    return;
  }
  final send = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Share ${lines.length} samples?'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Your bank messages, to help LEDGR learn new banks. Amounts and balances stay; account, card and '
            'phone numbers, ids and dates become N, and names become NAME. Check them: this is exactly what you '
            'would send, to an app you pick next.',
            style: mutedStyle,
          ),
          for (final l in lines) ...[
            const Divider(),
            Text((jsonDecode(l) as Map)['text'] as String, style: const TextStyle(fontSize: 13)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Share')),
      ],
    ),
  );
  if (send != true) return;
  final file = File(p.join((await getTemporaryDirectory()).path, 'ledgr-samples.jsonl'));
  await file.writeAsString('${lines.join('\n')}\n');
  try {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'text/plain')],
        subject: 'LEDGR samples',
      ),
    );
  } finally {
    await file.delete();
  }
}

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
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Share')),
      ],
    ),
  );
  if (send == true) await SharePlus.instance.share(ShareParams(text: masked, subject: 'LEDGR message layout'));
}
