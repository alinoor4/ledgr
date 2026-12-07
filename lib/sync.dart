import 'package:drift/drift.dart';
import 'package:flutter/services.dart';

import 'categorise.dart';
import 'db.dart';
import 'parser.dart';

const _native = MethodChannel('ledgr/native');

/// One SMS as Android hands it over, or one wallet notification or screen from the listener's queue.
class Sms {
  const Sms(this.ref, this.sender, this.body, this.date, {this.source = 'sms'});

  /// `<_id>:<date>`: Android doesn't promise an _id is never reused, so the date is part of it. For
  /// a notification, its key and post time.
  final String ref;

  /// The SMS address, or for a notification the app's package name.
  final String sender;
  final String body;
  final DateTime date;

  /// 'sms', 'notif' or 'screen': with [ref], the unique key of what is stored.
  final String source;
}

/// What an import did, for the line under the pull-down.
class Imported {
  int added = 0;
  int review = 0;
  int ignored = 0;
  int confirmed = 0; // two sources (screen, text, notification) that reported the same payment: kept once

  void add(Imported o) {
    added += o.added;
    review += o.review;
    ignored += o.ignored;
    confirmed += o.confirmed;
  }

  String get summary => added + review + confirmed == 0
      ? 'Nothing new'
      : [
          if (added > 0) '$added new',
          if (review > 0) '$review to review',
          if (confirmed > 0) '$confirmed cross-checked',
        ].join(' · ');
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
  for (final msg in msgs) {
    final p = providerFor(msg.sender);
    final read = p == null ? null : parse(p, msg.body);
    // A screen can show old payments (JazzCash's notification inbox lists them in its notifications' words): it is
    // taken as read only when its template finds the payment's own date on it. Any other waits in review like an
    // unread screen, or is dropped as a payment already stored. shortcut: so opening that inbox adds a review item
    // unless its newest payment is stored and within 10 minutes; drop list screens outright if that gets noisy.
    final r = msg.source == 'screen' && read?.kind != 'ignore' && read?.at == null ? null : read;
    // A receipt on screen may be an old one opened again: the date written on it is when its payment happened.
    final m = r?.at == null ? msg : Sms(msg.ref, msg.sender, msg.body, r!.at!, source: msg.source);
    if (r?.kind == 'ignore') {
      out.ignored++;
    } else if (p == null || r == null) {
      // No template matched (or the sender is one the user approved at the prompt): keep it only
      // if it mentions an amount.
      if (!mentionsAmount(m.body)) {
        out.ignored++;
        continue;
      }
      final walletId = p == null ? null : await _providerWallet(db, p); // so the review item's form can preselect it
      if (p != null && await _outranked(db, p, walletId!, m, r, merchants)) {
        out.confirmed++;
        continue;
      }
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
      if (row == null) continue;
      out.review++;
      if (p != null) out.confirmed += await _retire(db, p, m, r);
    } else {
      final walletId = await _providerWallet(db, p);
      if (r.balanceMinor != null) {
        // The newest quoted balance wins, whatever order the messages arrive in, and even from a message that is
        // dropped below because another source's row already holds its payment.
        await (db.update(db.wallets)..where(
              (w) => w.id.equals(walletId) & (w.lastBalanceAt.isNull() | w.lastBalanceAt.isSmallerThanValue(m.date)),
            ))
            .write(WalletsCompanion(lastBalanceMinor: Value(r.balanceMinor), lastBalanceAt: Value(m.date)));
      }
      if (await _outranked(db, p, walletId, m, r, merchants)) {
        out.confirmed++;
        continue;
      }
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
      out.confirmed += await _retire(db, p, m, r);
      await _selfTransfer(db, row, merchants);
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

// A payment can be read off the screen, texted and notified, and it is still one payment. The user's rule (Dec 6):
// the screen is the record, then the text, then the notification, each lower one only counter-checking (_rank). Read
// with what LEDGR can do today, that means: a payment already in the ledger is not added again from another source; a
// message a template reads goes into the ledger and retires the others waiting in review (a review item can't; only
// JazzCash's receipt has a screen template so far); and between unread ones the rank decides, the lower one being
// dropped or retired. Same wallet, direction and amount, close in time.
// shortcut: 10 minutes is a guess, and a text later than that is stored as a second payment, so one of the two is
// ignored by hand; check it once real notifications show how long the texts take. Others: a debit with a fee is
// stored as principal plus fee, so a notification quoting the principal alone isn't matched; one stored row stands for
// every later message of its amount in the window, so a second identical payment within it shows up only through its
// own text (texts of the same source are never matched; marking a matched row needs a column: with the next schema
// change); and an unread screen is compared by the first rupee amount on it, which may be a balance, or miss its paisa
// when they stand in a view of their own.
const _samePayment = Duration(minutes: 10);

/// Highest first: which source is the record when two report one payment.
const _rank = ['screen', 'sms', 'notif'];

typedef _Payment = ({int minor, String kind});

/// What a message says moved: its template's amount and direction, else the first rupee amount in its words and
/// whether they read as a credit. null when there is no amount to compare.
_Payment? _payment(Parsed? r, String body) {
  final minor = r?.amountMinor ?? findAmount(body);
  return minor == null ? null : (minor: minor, kind: r?.kind ?? (looksLikeCredit(body) ? 'credit' : 'debit'));
}

/// The oldest review item from [source] that reports [pay] for [p]'s wallet near [at].
Future<ReviewItem?> _waiting(AppDatabase db, String source, Provider p, _Payment pay, DateTime at) async {
  final items =
      await (db.select(db.reviewItems)
            ..where(
              (i) =>
                  i.source.equals(source) &
                  i.receivedAt.isBetweenValues(at.subtract(_samePayment), at.add(_samePayment)),
            )
            ..orderBy([(i) => OrderingTerm.asc(i.id)]))
          .get();
  return items.where((i) => providerFor(i.sender)?.key == p.key && _payment(null, i.body) == pay).firstOrNull;
}

/// Whether [m] adds nothing: another source's message for its payment is already in the ledger (that row takes the
/// name [m] gives if it has none), or no template read [m] and a source ranked above it waits in review with the payment.
Future<bool> _outranked(
  AppDatabase db,
  Provider p,
  int walletId,
  Sms m,
  Parsed? r,
  Map<String, String> merchants,
) async {
  final pay = _payment(r, m.body);
  if (pay == null) return false;
  final stored =
      await (db.select(db.transactions)
            ..where(
              (t) =>
                  t.walletId.equals(walletId) &
                  t.source.isIn(_rank.where((s) => s != m.source)) &
                  t.direction.equals(pay.kind) &
                  t.amountMinor.equals(pay.minor) &
                  t.occurredAt.isBetweenValues(m.date.subtract(_samePayment), m.date.add(_samePayment)),
            )
            ..limit(1))
          .getSingleOrNull();
  if (stored != null) {
    // A notification stored first may name no one where the receipt does: keep the name, a transfer may hang on it.
    if (stored.counterparty == null && r?.counterparty != null) {
      final named = stored.copyWith(counterparty: Value(r!.counterparty));
      await db.update(db.transactions).replace(named);
      await _selfTransfer(db, named, merchants);
    }
    return true;
  }
  if (r != null) return false;
  for (final s in _rank.takeWhile((s) => s != m.source)) {
    if (await _waiting(db, s, p, pay, m.date) != null) return true;
  }
  return false;
}

/// The user's rule (Dec 7): when the sender's name and the receiver's are the same, it is a transfer, not income or
/// expense. A message names only the other side, so that is a payment out to a name from one wallet and a payment in
/// from the same name to another, for one amount, close in time. That name is the user's own, so (the user's choice,
/// Dec 7) it is remembered like a merchant filed under Transfers, in [merchants] too: every payment to or from it, now,
/// earlier or later, is a transfer, even one to a wallet LEDGR doesn't read. Transfers stay out of every total; the
/// user sees the name under Categories' learned merchants and can forget it there.
/// shortcut: a transfer with a fee doesn't pair (the debit holds the fee), and a friend paying back the same amount
/// into another wallet within the window would be learned as the user; upgrade to a "your name" setting if it happens.
Future<void> _selfTransfer(AppDatabase db, Tx t, Map<String, String> merchants) async {
  final name = t.counterparty?.toLowerCase();
  if (name == null) return;
  final mirror =
      await (db.select(db.transactions)
            ..where(
              (o) =>
                  o.walletId.equals(t.walletId).not() &
                  o.direction.equals(t.direction == 'debit' ? 'credit' : 'debit') &
                  o.amountMinor.equals(t.amountMinor) &
                  o.counterparty.lower().equals(name) &
                  o.occurredAt.isBetweenValues(t.occurredAt.subtract(_samePayment), t.occurredAt.add(_samePayment)),
            )
            ..limit(1))
          .getSingleOrNull();
  if (mirror == null) return;
  final transfers = await (db.select(db.categories)..where((c) => c.name.equals('Transfers'))).getSingle();
  await db
      .into(db.merchantCategories)
      .insertOnConflictUpdate(MerchantCategoriesCompanion.insert(merchant: name, categoryId: transfers.id));
  merchants[name] = 'Transfers';
  await (db.update(
    db.transactions,
  )..where((o) => o.counterparty.lower().equals(name))).write(TransactionsCompanion(categoryId: Value(transfers.id)));
}

/// After [m] is stored: deletes the review item waiting for the same payment from each source [m] beats, every other
/// one when a template read [m], else those ranked below it. One per source, so two identical payments keep two items.
/// How many it deleted.
Future<int> _retire(AppDatabase db, Provider p, Sms m, Parsed? r) async {
  final pay = _payment(r, m.body);
  if (pay == null) return 0;
  var retired = 0;
  for (final s in r != null ? _rank.where((s) => s != m.source) : _rank.skipWhile((s) => s != m.source).skip(1)) {
    final twin = await _waiting(db, s, p, pay, m.date);
    if (twin == null) continue;
    await (db.delete(db.reviewItems)..where((i) => i.id.equals(twin.id))).go();
    retired++;
  }
  return retired;
}

/// Puts every review item through the templates again: the ones that now parse become
/// transactions and the rest come back as review items.
Future<Imported> retryReview(AppDatabase db) => db.transaction(() async {
  final items = await db.select(db.reviewItems).get();
  await db.delete(db.reviewItems).go();
  return importMessages(db, [
    for (final i in items) Sms(i.sourceRef, i.sender, i.body, i.receivedAt, source: i.source),
  ]);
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

/// Imports what the notification listener and the screen reader queued, then tells Android to drop those lines. A
/// crash between the two imports them again next time, and the unique (source, sourceRef) index absorbs that.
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
          source: r['source'] as String,
        ),
  ]);
  await _native.invokeMethod('ackNotifs', {'count': rows.length});
  return out;
}

/// Is LEDGR on Android's list of apps allowed to read notifications? The notification channel needs it.
Future<bool> notifAccess() async => await _native.invokeMethod<bool>('notifAccess') ?? false;

/// Opens Android's notification-access page: only the user can switch it on.
Future<void> openNotifAccess() => _native.invokeMethod('openNotifAccess');

/// Is LEDGR's screen reader switched on under Android's Accessibility settings? NayaPay's screens need it.
Future<bool> screenAccess() async => await _native.invokeMethod<bool>('screenAccess') ?? false;

/// Opens Android's Accessibility settings: only the user can switch the screen reader on.
Future<void> openScreenAccess() => _native.invokeMethod('openScreenAccess');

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
