import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../db.dart';
import '../export.dart';
import '../parser.dart';
import '../sync.dart';
import '../widgets.dart';
import 'edit.dart';

/// The one plain paragraph the plan asks for, before Android's own permission dialog.
const smsAccessWhy =
    'LEDGR reads the text only of SMS from senders you\'ve approved, and the filter runs inside '
    'Android\'s own query. For any other sender it learns only the ID, and only when a message '
    'mentions a transfer, so it can ask you first.';

const historyWhy =
    'LEDGR can read your older wallet messages once, so Analysis has history from day one. Otherwise it starts '
    'from now.';

final notifAccessWhy =
    'Payments from the $notifAppNames apps arrive as notifications, and a text message that reports the same '
    'payment is normally counted once. Android warns that this access covers every app\'s; LEDGR keeps only those '
    'apps\' and drops the rest before reading them.';

const autoStartAdvice =
    'Payments stop arriving after the phone has been idle for a while? Allow LEDGR to start automatically in '
    'the phone\'s app or battery settings (the name differs by brand). LEDGR reconnects whenever you open it. '
    'On Android 13 or newer the switch can be greyed out for an app installed from a file: open LEDGR\'s App '
    'info, tap ⋮ and choose "Allow restricted settings".';

Completer<void>? _busy; // the run in progress

/// Pulling down on a tab and "Sync now" both end up here: ask for SMS access if LEDGR doesn't have
/// it, sync, and say what happened. One run at a time. LEDGR also calls it [quiet] each time it opens and
/// whenever a notification is queued: that run never asks for anything, speaks only when it found
/// something and fails without a word (a pull-down shows why). Without SMS access a quiet run still imports the
/// queued notifications, which need only their own switch.
Future<void> runSync(BuildContext context, {bool quiet = false}) async {
  final messenger = ScaffoldMessenger.of(context); // before the first await, while the context is surely there
  // Every run waits its turn, a quiet one too: the notification that poked it may have been queued after the run in
  // progress read the queue, and dropping out would leave it there until the next open.
  while (_busy != null) {
    await _busy!.future;
  }
  final mine = _busy = Completer<void>();
  void say(String text, {SnackBarAction? action}) {
    // A quiet run shows its line after whatever is up (a restore's result, say) instead of wiping it.
    if (!quiet) messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(text), action: action));
  }

  try {
    var sms = await Permission.sms.isGranted;
    if (!sms && !quiet) {
      if (!context.mounted || !await _explain(context)) return;
      final status = await Permission.sms.request();
      if (!status.isGranted) {
        say(
          status.isPermanentlyDenied ? 'SMS access is off for LEDGR.' : 'SMS access was not allowed.',
          action: status.isPermanentlyDenied
              ? const SnackBarAction(label: 'Settings', onPressed: openAppSettings)
              : null,
        );
        return;
      }
      sms = true;
    }
    if (!context.mounted) return;
    final result = await syncSms(
      db,
      sms: sms,
      askHistory: () => _askHistory(context),
      askSenders: (senders) => _askSenders(context, senders),
    );
    if (!quiet || result.changed) say(result.summary);
  } catch (e) {
    if (!quiet) say('Sync failed: $e'); // never a message text: errors here come from Android or the database
  } finally {
    _busy = null;
    mine.complete();
  }
}

Future<bool> _explain(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Read your wallet SMS?'),
        content: const Text(smsAccessWhy),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continue')),
        ],
      ),
    ) ??
    false;

Future<bool> _askHistory(BuildContext context) async {
  if (!context.mounted) throw StateError('Sync was interrupted');
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Import the last 6 months?'),
          content: const Text(historyWhy),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Only new')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Import')),
          ],
        ),
      ) ??
      false;
}

Future<List<SenderChoice>> _askSenders(BuildContext context, List<String> senders) async {
  final wallets = await db.select(db.wallets).get();
  if (!context.mounted) throw StateError('Sync was interrupted');
  return (await showDialog<List<SenderChoice>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SenderPrompt(senders, wallets),
  ))!;
}

/// The first-time prompt (plan M2): one dialog for every new sender found together, which can't be
/// dismissed until each one is answered.
class _SenderPrompt extends StatefulWidget {
  const _SenderPrompt(this.senders, this.wallets);
  final List<String> senders;
  final List<Wallet> wallets;

  @override
  State<_SenderPrompt> createState() => _SenderPromptState();
}

class _SenderPromptState extends State<_SenderPrompt> {
  static const _newWallet = -1;
  final _track = <String, bool>{}; // sender → answer; missing until answered
  final _wallet = <String, int>{}; // sender → wallet id, or _newWallet
  late final _names = {for (final s in widget.senders) s: TextEditingController(text: s)};

  @override
  void dispose() {
    for (final c in _names.values) {
      c.dispose();
    }
    super.dispose();
  }

  List<SenderChoice> _choices() => [
    for (final s in widget.senders)
      if (_track[s]! && (_wallet[s] ?? _newWallet) != _newWallet)
        SenderChoice(s, walletId: _wallet[s])
      else if (_track[s]!)
        SenderChoice(s, newWalletName: _names[s]!.text.trim().isEmpty ? s : _names[s]!.text.trim())
      else
        SenderChoice(s),
  ];

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: AlertDialog(
      title: Text(
        widget.senders.length == 1
            ? '"${widget.senders.first}" sent a message about a transfer'
            : 'Some senders sent messages about a transfer',
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(
              'Track a sender to add its transfers to your ledger. If you ignore it, LEDGR never asks about it again.',
              style: mutedStyle,
            ),
            for (final s in widget.senders) ...[
              const Divider(height: 28),
              Text(s, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              PillTabs<bool?>(
                const [(true, 'Track'), (false, 'Ignore')],
                _track[s], // none chosen to start with: nothing in the app undoes an Ignore
                (v) => setState(() => _track[s] = v!),
                expand: true,
              ),
              if (_track[s] == true) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: _wallet[s] ?? _newWallet,
                  decoration: const InputDecoration(labelText: 'Wallet'),
                  items: [
                    const DropdownMenuItem(value: _newWallet, child: Text('New wallet')),
                    for (final w in widget.wallets) DropdownMenuItem(value: w.id, child: Text(w.name)),
                  ],
                  onChanged: (v) => setState(() => _wallet[s] = v!),
                ),
                if ((_wallet[s] ?? _newWallet) == _newWallet) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _names[s],
                    decoration: const InputDecoration(labelText: 'Wallet name'),
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: widget.senders.every(_track.containsKey) ? () => Navigator.pop(context, _choices()) : null,
          child: const Text('Done'),
        ),
      ],
    ),
  );
}

/// Sync now and the notification switch on a card, with what that switch lets LEDGR read folded under them; a message
/// to paste; and the review queue. Opened from the side drawer.
class SyncScreen extends StatelessWidget {
  const SyncScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Sync')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        groupCard(indent: 56, [
          ListTile(
            leading: const Icon(Icons.sync),
            title: const Text('Sync now'),
            subtitle: const Text('Pulling down on any tab does the same'),
            onTap: () => runSync(context),
          ),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: NotifAccessTile()),
          ExpansionTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('About notification access'),
            shape: const Border(), // no lines of its own when open: the card has them
            collapsedShape: const Border(),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            children: [
              Text(notifAccessWhy, style: mutedStyle),
              const SizedBox(height: 8),
              Text(autoStartAdvice, style: mutedStyle),
            ],
          ),
        ]),
        const SizedBox(height: 24),
        const _PasteBox(),
        SectionTitle(
          'Needs a look',
          action: TextButton(onPressed: () => _retry(context), child: const Text('Retry all')),
        ),
        Live(
          () => db.watchReview(),
          (context, items) => items.isEmpty
              ? const EmptyState(Icons.inbox_outlined, 'Nothing to review.\nMessages LEDGR can\'t read wait here.')
              : groupCard(indent: 16, [for (final i in items) _ReviewTile(i)]),
        ),
      ],
    ),
  );

  Future<void> _retry(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final r = await retryReview(db);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(r.added == 0 ? 'Nothing could be read yet' : '${r.added} added')));
  }
}

/// Whether LEDGR may read notifications. Only the user can switch it on, on Android's own page; this tile opens it
/// and looks again when the user comes back. The page it is on says what is read ([notifAccessWhy]).
class NotifAccessTile extends StatefulWidget {
  const NotifAccessTile({super.key});

  @override
  State<NotifAccessTile> createState() => _NotifAccessTileState();
}

class _NotifAccessTileState extends State<NotifAccessTile> with WidgetsBindingObserver {
  bool _on = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final on = await notifAccess();
    if (mounted) setState(() => _on = on);
  }

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.notifications_outlined),
    title: const Text('Notification access'),
    subtitle: Text(_on ? 'On' : 'Off'),
    trailing: TextButton(onPressed: openNotifAccess, child: Text(_on ? 'Manage' : 'Turn on')),
  );
}

/// A message LEDGR couldn't read: tap to add it by hand with the amount filled in, or ignore it.
class _ReviewTile extends StatelessWidget {
  const _ReviewTile(this.item);
  final ReviewItem item;

  @override
  Widget build(BuildContext context) => ListTile(
    onTap: () async {
      final walletId = await _walletFor(item.sender);
      if (!context.mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => EditScreen(
            draft: Draft(
              amountMinor: findAmount(item.body),
              debit: !looksLikeCredit(item.body),
              walletId: walletId,
              at: item.receivedAt,
              rawText: item.body,
              sourceRef: item.sourceRef,
              source: item.source,
              reviewId: item.id,
            ),
          ),
        ),
      );
    },
    title: Text('${item.sender} · ${whenLabel(item.receivedAt)}'),
    subtitle: Text(item.body, maxLines: 4, overflow: TextOverflow.ellipsis),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(Icons.ios_share),
          tooltip: 'Share its layout, digits hidden',
          onPressed: () => shareLayout(context, item.body),
        ),
        IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Ignore',
          onPressed: () => (db.delete(db.reviewItems)..where((r) => r.id.equals(item.id))).go(),
        ),
      ],
    ),
  );
}

/// The wallet a sender's messages belong to: its provider's wallet, or the one chosen at the prompt.
Future<int?> _walletFor(String sender) async {
  final p = providerFor(sender);
  if (p != null) {
    return (await (db.select(db.wallets)..where((w) => w.provider.equals(p.key))).getSingleOrNull())?.id;
  }
  return (await (db.select(db.senders)..where((s) => s.address.equals(sender))).getSingleOrNull())?.walletId;
}

/// What a pasted or shared [text] makes of an add form, or [say], why it can't be one. Every provider's
/// templates read it first (a pasted SMS), then the amount found in it. [receipt] is for text shared
/// from an email: it takes the receipt's total rather than its first amount, is an expense unless it
/// says credited or refund ("received" is on most receipts), and the text itself isn't kept.
/// [subject], an email's, becomes the note.
Future<({Draft? draft, String? say})> readText(String text, {String? subject, bool receipt = false}) async {
  final keep = receipt ? null : text;
  for (final p in providers) {
    final r = parse(p, text);
    if (r == null) continue;
    if (r.kind == 'ignore') {
      return (draft: null, say: 'LEDGR would ignore that message: a promo, an OTP or a declined payment.');
    }
    final draft = Draft(
      amountMinor: r.amountMinor,
      debit: r.kind == 'debit',
      walletId: await _walletFor(p.senders.first),
      counterparty: r.counterparty,
      at: DateTime.now(),
      rawText: keep,
      note: subject,
    );
    return (draft: draft, say: null);
  }
  final amount = receipt ? findTotal(text) : findAmount(text);
  if (amount == null) return (draft: null, say: 'No amount found in that text.');
  final credit = receipt ? RegExp(r'credited|refund', caseSensitive: false).hasMatch(text) : looksLikeCredit(text);
  final draft = Draft(amountMinor: amount, debit: !credit, at: DateTime.now(), rawText: keep, note: subject);
  return (draft: draft, say: null);
}

/// Reads [text] (see [readText]) and opens the add form with it, or says why it can't. True once the
/// form was opened and has been closed again.
Future<bool> openFromText(BuildContext context, String text, {String? subject, bool receipt = false}) async {
  final messenger = ScaffoldMessenger.of(context);
  final r = await readText(text, subject: subject, receipt: receipt);
  if (r.draft == null) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(r.say!)));
    return false;
  }
  if (!context.mounted) return false;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => EditScreen(draft: r.draft)));
  return true;
}

/// "Paste a message": the same reading as a text shared to LEDGR, from the Sync screen.
class _PasteBox extends StatefulWidget {
  const _PasteBox();

  @override
  State<_PasteBox> createState() => _PasteBoxState();
}

class _PasteBoxState extends State<_PasteBox> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    if (await openFromText(context, text) && mounted) _text.clear();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      TextField(
        controller: _text,
        maxLines: 4,
        minLines: 2,
        decoration: const InputDecoration(labelText: 'Paste a message', hintText: 'Rs 500 sent to …'),
      ),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: _read, child: const Text('Read it')),
    ],
  );
}
