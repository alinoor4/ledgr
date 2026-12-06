import 'package:drift/drift.dart';
import 'package:flutter/services.dart';

import 'categorise.dart';
import 'db.dart';
import 'parser.dart';

const _native = MethodChannel('ledgr/native');

/// One SMS as Android hands it over, or one wallet notification from the listener's queue.
class Sms {
  const Sms(this.ref, this.sender, this.body, this.date, {this.source = 'sms'});

  /// `<_id>:<date>`: Android doesn't promise an _id is never reused, so the date is part of it. For
  /// a notification, its key and post time.
  final String ref;

  /// The SMS address, or for a notification the app's package name.
  final String sender;
  final String body;
  final DateTime date;

  /// 'sms' or 'notif': with [ref], the unique key of what is stored.
  final String source;
}

/// What an import did, for the line under the pull-down.
class Imported {
  int added = 0;
  int review = 0;
  int ignored = 0;

  void add(Imported o) {
    added += o.added;
    review += o.review;
    ignored += o.ignored;
  }

  String get summary => added + review == 0
      ? 'Nothing new'
      : [if (added > 0) '$added new', if (review > 0) '$review to review'].join(' · ');
}

/// Parses each message and writes it, all in one drift transaction, so a crash can't leave half an
/// import. Safe to repeat: a message already stored (same source and ref) is skipped. When
/// [cursorTo] is given the SMS cursor moves in the same transaction.
Future<Imported> importMessages(AppDatabase db, List<Sms> msgs, {DateTime? cursorTo}) => db.transaction(() async {
  final out = Imported();
  final categories = await db.select(db.categories).get();
  final ids = {for (final c in categories) c.name: c.id};
  final names = {for (final c in categories) c.id: c.name};
  final merchants = {for (final m in await db.select(db.merchantCategories).get()) m.merchant: names[m.categoryId]!};
  for (final m in msgs) {
    final p = providerFor(m.sender);
    final r = p == null ? null : parse(p, m.body);
    if (r?.kind == 'ignore') {
      out.ignored++;
    } else if (p == null || r == null) {
      // No template matched (or the sender is one the user approved at the prompt): keep it only
      // if it mentions an amount.
      if (!mentionsAmount(m.body)) {
        out.ignored++;
        continue;
      }
      if (p != null) await _providerWallet(db, p); // so the review item's form can preselect it
      final row = await db
          .into(db.reviewItems)
          .insertReturningOrNull(
            ReviewItemsCompanion.insert(
              source: m.source,
              sourceRef: m.ref,
              sender: m.sender,
              body: m.body,
              receivedAt: m.date,
            ),
            mode: InsertMode.insertOrIgnore,
          );
      if (row != null) out.review++;
    } else {
      final walletId = await _providerWallet(db, p);
      final row = await db
          .into(db.transactions)
          .insertReturningOrNull(
            TransactionsCompanion.insert(
              walletId: walletId,
              direction: r.kind,
              amountMinor: r.amountMinor,
              categoryId: ids[categoryName(r.kind, r.counterparty, merchants)] ?? ids['Other']!,
              occurredAt: m.date,
              source: m.source,
              // The bank's own id when it sends one, so a payment it texts twice is one row. The
              // direction is in the key because a reversal carries the TID of the payment it undoes.
              sourceRef: Value(r.ref == null ? m.ref : '${p.key}:${r.kind}:${r.ref}'),
              counterparty: Value(r.counterparty),
              rawText: Value(m.body),
            ),
            mode: InsertMode.insertOrIgnore,
          );
      if (row == null) continue;
      out.added++;
      if (r.balanceMinor != null) {
        // The newest quoted balance wins, whatever order the messages arrive in.
        await (db.update(db.wallets)..where(
              (w) => w.id.equals(walletId) & (w.lastBalanceAt.isNull() | w.lastBalanceAt.isSmallerThanValue(m.date)),
            ))
            .write(WalletsCompanion(lastBalanceMinor: Value(r.balanceMinor), lastBalanceAt: Value(m.date)));
      }
    }
  }
  if (cursorTo != null) {
    await db
        .into(db.settings)
        .insertOnConflictUpdate(SettingsCompanion.insert(key: _cursorKey, value: '${cursorTo.millisecondsSinceEpoch}'));
  }
  return out;
});

/// A provider's wallet, created on its first message (plan Section 3).
Future<int> _providerWallet(AppDatabase db, Provider p) async {
  final existing =
      await (db.select(db.wallets)
            ..where((w) => w.provider.equals(p.key))
            ..limit(1))
          .getSingleOrNull();
  if (existing != null) return existing.id;
  return db.into(db.wallets).insert(WalletsCompanion.insert(name: p.name, provider: Value(p.key)));
}

/// Puts every review item through the templates again: the ones that now parse become
/// transactions and the rest come back as review items.
Future<Imported> retryReview(AppDatabase db) => db.transaction(() async {
  final items = await db.select(db.reviewItems).get();
  await db.delete(db.reviewItems).go();
  return importMessages(db, [for (final i in items) Sms(i.sourceRef, i.sender, i.body, i.receivedAt, source: i.source)]);
});

/// The user's answer for one new sender: track it into an existing wallet or a new one, or ignore it.
class SenderChoice {
  const SenderChoice(this.address, {this.walletId, this.newWalletName});
  final String address;
  final int? walletId;
  final String? newWalletName;

  bool get track => walletId != null || newWalletName != null;
}

const _cursorKey = 'smsCursor';

Future<DateTime?> _cursor(AppDatabase db) async {
  final row = await (db.select(db.settings)..where((s) => s.key.equals(_cursorKey))).getSingleOrNull();
  return row == null ? null : DateTime.fromMillisecondsSinceEpoch(int.parse(row.value));
}

Future<Imported>? _running;

/// Reads the SMS of the wallets LEDGR knows, imports them, asks about any new sender, then imports
/// the wallet notifications the listener has queued. Only one runs at a time: a pull-down and the
/// Sync screen can overlap, and the second caller gets the first's result.
/// [askHistory] is the first-run question "Import the last 6 months?"; [askSenders] is the
/// first-time prompt and must come back with an answer for every sender.
Future<Imported> syncSms(
  AppDatabase db, {
  required Future<bool> Function() askHistory,
  required Future<List<SenderChoice>> Function(List<String> senders) askSenders,
}) => _running ??= _syncAll(db, askHistory, askSenders).whenComplete(() => _running = null);

// Outside _sync, which returns early whenever no new sender turned up (nearly every time).
Future<Imported> _syncAll(
  AppDatabase db,
  Future<bool> Function() askHistory,
  Future<List<SenderChoice>> Function(List<String> senders) askSenders,
) async {
  final out = await _sync(db, askHistory, askSenders);
  out.add(await _drainNotifs(db));
  return out;
}

/// Imports what the notification listener queued, then tells it to drop those lines. A crash between
/// the two imports them again next time, and the unique (source, sourceRef) index absorbs that.
Future<Imported> _drainNotifs(AppDatabase db) async {
  final rows = await _native.invokeListMethod<Map>('readNotifs') ?? [];
  if (rows.isEmpty) return Imported();
  final out = await importMessages(db, [
    for (final r in rows)
      if (r['package'] != null) // a line that didn't parse comes back as an empty map
        Sms(
          '${r['key']}:${r['time']}',
          r['package'] as String,
          [r['title'], r['text']].whereType<String>().where((s) => s.isNotEmpty).join('\n'),
          DateTime.fromMillisecondsSinceEpoch(r['time'] as int),
          source: 'notif',
        ),
  ]);
  await _native.invokeMethod('ackNotifs', {'count': rows.length});
  return out;
}

/// Is LEDGR on Android's list of apps allowed to read notifications? The NayaPay channel needs it.
Future<bool> notifAccess() async => await _native.invokeMethod<bool>('notifAccess') ?? false;

/// Opens Android's notification-access page: only the user can switch it on.
Future<void> openNotifAccess() => _native.invokeMethod('openNotifAccess');

Future<Imported> _sync(
  AppDatabase db,
  Future<bool> Function() askHistory,
  Future<List<SenderChoice>> Function(List<String> senders) askSenders,
) async {
  final out = Imported();
  final now = DateTime.now();
  final sixMonthsAgo = DateTime(now.year, now.month - 6, now.day);
  final answered = await db.select(db.senders).get();
  // Wallet senders are read. Ignored ones (null wallet) and the network promo senders are only
  // "known", so their text never reaches the app.
  final read = [
    for (final p in providers)
      if (p.channel == 'sms') ...p.senders,
    for (final s in answered)
      if (s.walletId != null) s.address,
  ];

  final cursor = await _cursor(db) ?? (await askHistory() ? sixMonthsAgo : now);
  final msgs = await _readSms(cursor, read);
  out.add(await importMessages(db, msgs, cursorTo: msgs.isEmpty ? cursor : msgs.last.date));

  final known = {...read, ...ignoredSenders, for (final s in answered) s.address};
  final found = await _newSenders(known.toList(), sixMonthsAgo);
  if (found.isEmpty) return out;
  final choices = await askSenders(found);
  await db.transaction(() async {
    for (final c in choices) {
      final walletId = c.newWalletName == null
          ? c.walletId
          : await db.into(db.wallets).insert(WalletsCompanion.insert(name: c.newWalletName!));
      await db
          .into(db.senders)
          .insert(
            SendersCompanion.insert(address: c.address, walletId: Value(walletId)),
            mode: InsertMode.insertOrReplace,
          );
    }
  });
  // A newly tracked sender's history is older than the cursor, so it gets its own read.
  for (final c in choices.where((c) => c.track)) {
    out.add(await importMessages(db, await _readSms(sixMonthsAgo, [c.address])));
  }
  return out;
}

/// Oldest first, as Android's query returns them.
Future<List<Sms>> _readSms(DateTime after, List<String> senders) async {
  final rows =
      await _native.invokeListMethod<Map>('readSms', {'afterMs': after.millisecondsSinceEpoch, 'senders': senders}) ??
      [];
  return [
    for (final r in rows)
      Sms(
        '${r['id']}:${r['date']}',
        r['sender'] as String,
        (r['body'] as String?) ?? '',
        DateTime.fromMillisecondsSinceEpoch(r['date'] as int),
      ),
  ];
}

/// Addresses outside [known] that sent a message about a transfer. Android does the matching
/// inside its own query and hands back only the addresses, never any text.
Future<List<String>> _newSenders(List<String> known, DateTime after) async =>
    await _native.invokeListMethod<String>('newSenders', {'afterMs': after.millisecondsSinceEpoch, 'known': known}) ??
    [];

/// Text another app shared with LEDGR through the share sheet (the subject too, when it sent one), or
/// null. Android hands it over once: asking again gives null.
Future<({String text, String? subject})?> takeShare() async {
  final shared = await _native.invokeMapMethod<String, String?>('takeShare');
  final text = shared?['text'];
  return text == null ? null : (text: text, subject: shared!['subject']);
}
