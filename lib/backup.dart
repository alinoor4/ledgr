import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'db.dart';
import 'sync.dart' show dropQueuedNotifs, pickBackupFile, withoutSync;
import 'widgets.dart';

// A backup is the whole ledger in a second SQLCipher file, locked with a passphrase the user chooses instead of the
// Keystore key, which never leaves this phone. So it is the one copy that survives a new phone or a reinstall.

const minPassphrase = 8;

/// What a backup holds, for the "replace your ledger?" question.
typedef BackupInfo = ({int transactions, int wallets, DateTime? latest});

class BackupError implements Exception {
  const BackupError(this.message, {this.tryAgain = false});
  final String message;
  final bool tryAgain; // another passphrase might open it
  @override
  String toString() => message;
}

/// Writes the ledger to [path], replacing a file already there, encrypted with [passphrase].
Future<void> backupTo(AppDatabase d, String path, String passphrase) async {
  // An empty KEY means no encryption at all, so a short passphrase must never get this far.
  if (passphrase.length < minPassphrase) throw ArgumentError('A passphrase needs $minPassphrase characters');
  final file = File(path);
  if (file.existsSync()) file.deleteSync();
  await d.customStatement('ATTACH DATABASE ? AS backup KEY ?', [path, passphrase]);
  try {
    await d.customSelect("SELECT sqlcipher_export('backup')").get();
    await d.customStatement('PRAGMA backup.user_version = ${d.schemaVersion}'); // the export leaves it at 0
  } finally {
    await d.customStatement('DETACH DATABASE backup');
  }
}

/// The oldest schema a backup can be restored from: version 3 is the first that wrote backups.
const _oldestBackup = 3;

/// Opens [path] as `backup` next to the ledger, runs [work] with the backup's schema version and closes it again.
Future<T> _withBackup<T>(AppDatabase d, String path, String passphrase, Future<T> Function(int version) work) async {
  try {
    await d.customStatement('ATTACH DATABASE ? AS backup KEY ?', [path, passphrase]);
  } catch (_) {
    // SQLCipher can't tell a wrong passphrase from a file that is no database. (Not `on SqliteException`: in the
    // app the database runs in its own isolate, which wraps the error.)
    throw const BackupError("That passphrase doesn't open this file, or it isn't a LEDGR backup.", tryAgain: true);
  }
  try {
    final version = (await d.customSelect('PRAGMA backup.user_version').getSingle()).read<int>('user_version');
    if (version > d.schemaVersion) {
      throw BackupError(
        'This backup is from a newer LEDGR (schema $version, this one ${d.schemaVersion}). Update LEDGR, then restore it.',
      );
    }
    if (version < _oldestBackup) {
      throw BackupError('This backup is from another version of LEDGR (schema $version), which this one can\'t read.');
    }
    return await work(version);
  } finally {
    await d.customStatement('DETACH DATABASE backup');
  }
}

/// What the backup at [path] holds. Reads it only.
Future<BackupInfo> inspectBackup(AppDatabase d, String path, String passphrase) => _withBackup(d, path, passphrase, (
  _,
) async {
  final row = await d
      .customSelect(
        'SELECT (SELECT count(*) FROM backup.transactions) AS tx, (SELECT count(*) FROM backup.wallets) AS wallets, '
        '(SELECT max(occurred_at) FROM backup.transactions) AS latest',
      )
      .getSingle();
  return (
    transactions: row.read<int>('tx'),
    wallets: row.read<int>('wallets'),
    latest: row.readNullable<DateTime>('latest'),
  );
});

/// Replaces every row of the ledger with the backup's, in one transaction: afterwards it is the old ledger or the
/// backup's, never half of each. The Keystore key stays, so only the rows change.
Future<void> restoreBackup(AppDatabase d, String path, String passphrase) => withoutSync(
  () => _withBackup(d, path, passphrase, (version) async {
    await d.transaction(() async {
      await d.clearRows();
      for (final t in d.allTables) {
        var names = [for (final c in t.$columns) c.$name];
        // shortcut: an older backup gives the columns it has and the newer ones take their defaults, which is its
        // upgrade only while every version after 3 just adds columns (4: the wallet details). Run the migration on
        // the backup instead once one changes more. A backup of this version must have every column.
        if (version < d.schemaVersion) {
          final theirs = {
            for (final r in await d.customSelect('PRAGMA backup.table_info("${t.actualTableName}")').get())
              r.read<String>('name'),
          };
          if (theirs.isEmpty) throw const BackupError('This backup is damaged. Your ledger is unchanged.');
          names = [
            for (final n in names)
              if (theirs.contains(n)) n,
          ];
        }
        final columns = names.map((n) => '"$n"').join(', ');
        await d.customStatement(
          'INSERT INTO main.${t.actualTableName} ($columns) SELECT $columns FROM backup.${t.actualTableName}',
        );
      }
      if (version < 6) await d.seedIncomeCategories(); // the one upgrade step that changes rows, not columns
      if ((await d.customSelect('PRAGMA main.foreign_key_check').get()).isNotEmpty) {
        throw const BackupError('This backup is damaged. Your ledger is unchanged.');
      }
    });
    d.markTablesUpdated(d.allTables); // plain statements don't tell the streams that watch these tables
  }),
);

/// The drawer's Backup & Restore. The caller syncs afterwards: a restore holds syncs while it is under way.
Future<void> askBackupRestore(BuildContext context) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Backup & Restore'),
      children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'backup'), child: const Text('Back up now')),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, 'restore'),
          child: const Text('Restore from a backup'),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  await (choice == 'restore' ? _restore(context) : _backUp(context));
}

/// Writes an encrypted copy to the cache and hands it to the share sheet (Drive, Files, …).
Future<void> _backUp(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final passphrase = await _askPassphrase(context, choosing: true);
  if (passphrase == null) return;
  File? file;
  try {
    final name = 'ledgr-backup-${DateFormat('yyyy-MM-dd').format(DateTime.now())}.ledgr';
    file = File(p.join((await getTemporaryDirectory()).path, name));
    await withoutSync(() => backupTo(db, file!.path, passphrase));
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/octet-stream')],
        subject: 'LEDGR backup',
      ),
    );
  } catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Backup failed: $e')));
  } finally {
    // share_plus has copied it for the receiving app (and drops that copy at its next share).
    if (file != null && file.existsSync()) file.deleteSync();
  }
}

String _count(int n, String thing) => '$n $thing${n == 1 ? '' : 's'}';

/// Picks a file, asks for its passphrase until it opens, shows what is in it and, if the user agrees, restores it.
/// No sync runs until that is over: coming back from the file picker starts one, and a notification it moved into
/// the ledger about to be replaced would be lost.
Future<void> _restore(BuildContext context) {
  final messenger = ScaffoldMessenger.of(context); // before the first await, while the context is surely there
  void say(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  return withoutSync(() => _pickAndRestore(context, say));
}

Future<void> _pickAndRestore(BuildContext context, void Function(String) say) async {
  String? path;
  try {
    path = await pickBackupFile();
    if (path == null) return;
    String? wrong;
    String passphrase;
    BackupInfo info;
    while (true) {
      if (!context.mounted) return;
      final typed = await _askPassphrase(context, choosing: false, error: wrong);
      if (typed == null) return;
      try {
        info = await inspectBackup(db, path, typed);
        passphrase = typed;
        break;
      } on BackupError catch (e) {
        if (!e.tryAgain) rethrow;
        wrong = e.message;
      }
    }
    final mine = (await db.select(db.transactions).get()).length;
    if (!context.mounted) return;
    final latest = info.latest == null ? '' : ', the latest on ${DateFormat('d MMMM yyyy').format(info.latest!)}';
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Replace your ledger?'),
        content: Text(
          'The backup holds ${_count(info.transactions, 'transaction')} in ${_count(info.wallets, 'wallet')}$latest.\n\n'
          'Everything in LEDGR now (${_count(mine, 'transaction')}) is replaced by it. This can\'t be undone.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Restore')),
        ],
      ),
    );
    if (go != true) return;
    await restoreBackup(db, path, passphrase);
    say('Your backup is restored.');
  } catch (e) {
    final why = e is PlatformException ? e.message : e; // Android's words, not the exception's wrapping
    say(e is BackupError ? e.message : 'Restore failed, your ledger is unchanged: $why');
  } finally {
    if (path != null && File(path).existsSync()) File(path).deleteSync();
  }
}

/// The drawer's Delete & Reset. True once the ledger is empty again.
Future<bool> askReset(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Delete everything?'),
      content: const Text(
        'Every transaction, wallet, category, budget and setting in LEDGR is deleted, with the wallet notifications '
        'still waiting to be read. This can\'t be undone: make a backup first if you may want it back.\n\n'
        'Your text messages stay on the phone.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete everything')),
      ],
    ),
  );
  if (go != true) return false;
  try {
    await withoutSync(() async {
      await db.resetAll();
      await dropQueuedNotifs(); // only once the ledger is empty: a failed reset must not cost a payment
    });
  } catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Delete & Reset failed: $e')));
    return false;
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(content: Text('LEDGR is empty again.')));
  return true;
}

/// The backup's passphrase. With [choosing] it is typed twice and held to [minPassphrase].
Future<String?> _askPassphrase(BuildContext context, {required bool choosing, String? error}) => showDialog<String>(
  context: context,
  builder: (_) => _PassphraseDialog(choosing: choosing, error: error),
);

class _PassphraseDialog extends StatefulWidget {
  const _PassphraseDialog({required this.choosing, this.error});

  final bool choosing;
  final String? error; // why the last one didn't open the file

  @override
  State<_PassphraseDialog> createState() => _PassphraseDialogState();
}

class _PassphraseDialogState extends State<_PassphraseDialog> {
  final _first = TextEditingController();
  final _again = TextEditingController();
  late String? _error = widget.error;

  @override
  void dispose() {
    _first.dispose();
    _again.dispose();
    super.dispose();
  }

  void _done() {
    final typed = _first.text;
    if (widget.choosing) {
      final wrong = typed.length < minPassphrase
          ? 'Use at least $minPassphrase characters'
          : (typed != _again.text ? "The two don't match" : null);
      if (wrong != null) return setState(() => _error = wrong);
    } else if (typed.isEmpty) {
      return;
    }
    Navigator.pop(context, typed);
  }

  Widget _field(TextEditingController controller, String label, {String? error, bool autofocus = false}) => TextField(
    controller: controller,
    autofocus: autofocus,
    obscureText: true,
    onSubmitted: (_) => _done(),
    decoration: InputDecoration(labelText: label, errorText: error, errorMaxLines: 3),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.choosing ? 'Choose a passphrase' : 'Backup passphrase'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.choosing)
          Text(
            'The backup is encrypted with it. LEDGR can\'t recover a forgotten passphrase, and without it the backup '
            'can\'t be opened.',
            style: mutedStyle,
          ),
        _field(_first, 'Passphrase', error: _error, autofocus: true),
        if (widget.choosing) _field(_again, 'Type it again'),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      TextButton(onPressed: _done, child: const Text('OK')),
    ],
  );
}
