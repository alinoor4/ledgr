// Backup & Restore and Delete & Reset, on real SQLCipher (the host build uses it too), and their drawer rows with the
// Kotlin side, the share sheet and the temp folder faked.
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show ApplyInterceptor, QueryExecutor, QueryInterceptor, Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/backup.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/main.dart' show Home;
import 'package:ledgr/sync.dart';
import 'package:ledgr/theme/app_theme.dart';

const passphrase = 'correct horse';
const _native = MethodChannel('ledgr/native');

/// A NayaPay notification no template reads, so it waits in the review queue.
const _payment = {
  'source': 'notif',
  'package': 'com.nayapay.app',
  'key': '0|com.nayapay.app|7|null|10201',
  'time': 1700000000000,
  'title': 'Payment sent',
  'text': 'Rs 500 sent to a friend',
};

/// Opens a file the way the app does (db.dart): SQLCipher with a raw key.
DatabaseSetup _rawKey(String hex) =>
    (raw) => raw.execute('PRAGMA key = "x\'$hex\'"');

/// A phone too full to rewrite the ledger file.
class _NoVacuum extends QueryInterceptor {
  @override
  Future<void> runCustom(QueryExecutor executor, String statement, List<Object?> args) => statement == 'VACUUM'
      ? Future.error(StateError('database or disk is full'))
      : super.runCustom(executor, statement, args);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase d;
  late Directory tmp;
  late String path;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ledgr_backup');
    path = '${tmp.path}/b.ledgr';
  });
  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in [
      'ledgr/native',
      'flutter.baseflow.com/permissions/methods',
      'plugins.flutter.io/path_provider',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), null);
    }
    messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), null);
    tmp.deleteSync(recursive: true);
  });

  /// A row in every table, with a wallet and a category of the user's own.
  Future<void> fill() async {
    await d.addWallet('Savings', 'savings', 50000); // id 2
    await d.addCategory('Hobbies', 'redeem'); // id 16
    for (final (wallet, minor, at) in [(1, 25000, DateTime(2026, 12, 1, 9)), (2, 90000, DateTime(2026, 12, 5, 9))]) {
      await d
          .into(d.transactions)
          .insert(
            TransactionsCompanion.insert(
              walletId: wallet,
              direction: 'debit',
              amountMinor: minor,
              categoryId: 16,
              occurredAt: at,
              source: 'manual',
            ),
          );
    }
    await d
        .into(d.reviewItems)
        .insert(
          ReviewItemsCompanion.insert(
            source: 'sms',
            sourceRef: '1',
            sender: '8025',
            body: 'x',
            receivedAt: DateTime(2026, 12, 2),
          ),
        );
    await d.into(d.merchantCategories).insert(MerchantCategoriesCompanion.insert(merchant: 'cafe', categoryId: 16));
    await d.setBudget(16, DateTime(2026, 12), 100000);
    await d.setLockOn(false);
    await d.into(d.senders).insert(SendersCompanion.insert(address: '8025', walletId: const Value(2)));
    await d.into(d.settings).insert(SettingsCompanion.insert(key: 'smsCursor', value: '1700000000000'));
  }

  /// Every row of every table, to compare two ledgers whole.
  Future<Map<String, List<Map<String, Object?>>>> dump() async => {
    for (final t in d.allTables)
      t.actualTableName: [
        for (final r in await d.customSelect('SELECT * FROM ${t.actualTableName} ORDER BY rowid').get()) r.data,
      ],
  };

  Future<void> sql(String attachedAs, List<String> statements) async {
    await d.customStatement('ATTACH DATABASE ? AS $attachedAs KEY ?', [path, passphrase]);
    for (final s in statements) {
      await d.customStatement(s);
    }
    await d.customStatement('DETACH DATABASE $attachedAs');
  }

  Matcher backupError({bool tryAgain = false, String says = ''}) => throwsA(
    isA<BackupError>()
        .having((e) => e.tryAgain, 'tryAgain', tryAgain)
        .having((e) => e.message, 'message', contains(says)),
  );

  group('the data', () {
    setUp(() => d = AppDatabase(NativeDatabase.memory()));
    tearDown(() => d.close());

    test('a backup is encrypted, and restoring it brings every table back and tells the streams', () async {
      await fill();
      final before = await dump();
      for (final rows in before.values) {
        expect(rows, isNotEmpty);
      }
      await backupTo(d, path, passphrase);
      expect(String.fromCharCodes(File(path).readAsBytesSync().take(15)), isNot('SQLite format 3'));

      await d.delete(d.transactions).go();
      await d.addCategory('Later', 'category');
      final seen = <int>[];
      final watching = d.select(d.transactions).watch().listen((rows) => seen.add(rows.length));
      await pumpEventQueue();

      final info = await inspectBackup(d, path, passphrase);
      expect((info.transactions, info.wallets, info.latest), (2, 2, DateTime(2026, 12, 5, 9)));
      await restoreBackup(d, path, passphrase);
      await pumpEventQueue();

      expect(await dump(), before);
      expect(seen.last, 2);
      await watching.cancel();
    });

    test('a wrong passphrase, another file and another schema are refused, and nothing changes', () async {
      await fill();
      await backupTo(d, path, passphrase);
      await d.delete(d.transactions).go();
      final now = await dump();

      await expectLater(restoreBackup(d, path, 'wrong horse'), backupError(tryAgain: true));
      final other = File('${tmp.path}/photo.jpg')..writeAsStringSync('not a database ' * 400);
      await expectLater(restoreBackup(d, other.path, passphrase), backupError(tryAgain: true));
      await sql('old', ['PRAGMA old.user_version = 2']);
      await expectLater(restoreBackup(d, path, passphrase), backupError(says: 'schema 2'));
      await sql('newer', ['PRAGMA newer.user_version = ${d.schemaVersion + 1}']);
      await expectLater(restoreBackup(d, path, passphrase), backupError(says: 'from a newer LEDGR'));

      expect(await dump(), now);
      final open = await d.customSelect('PRAGMA database_list').get();
      expect([for (final r in open) r.read<String>('name')], ['main']); // no backup left attached
    });

    test('a restore that fails half-way leaves the ledger as it was', () async {
      await fill();
      await backupTo(d, path, passphrase);
      await sql('cut', ['DROP TABLE cut.senders']); // one table the restore copies is missing
      await d.delete(d.transactions).go();
      final now = await dump();

      await expectLater(restoreBackup(d, path, passphrase), throwsA(anything));
      expect(await dump(), now);
    });

    test('a backup whose rows point at nothing is refused, and nothing changes', () async {
      await fill();
      await backupTo(d, path, passphrase);
      await d.customStatement('PRAGMA foreign_keys = OFF');
      await sql('torn', ['DELETE FROM torn.categories WHERE id = 16']);
      await d.customStatement('PRAGMA foreign_keys = ON');
      final now = await dump();

      await expectLater(restoreBackup(d, path, passphrase), backupError(says: 'damaged'));
      expect(await dump(), now);
    });

    test('a passphrase too short to protect anything writes no file', () async {
      await expectLater(backupTo(d, path, ''), throwsArgumentError); // an empty key would mean no encryption
      await expectLater(backupTo(d, path, 'seven77'), throwsArgumentError);
      expect(File(path).existsSync(), false);
    });

    test('Delete & Reset leaves exactly what a new ledger has, ids and all', () async {
      final fresh = await dump();
      await fill();
      await d.resetAll();

      expect(await dump(), fresh);
      await d.addWallet('Again', 'savings', 0);
      expect((await d.select(d.wallets).get()).last.id, 2);
    });

    test("and set up as the phone's ledger is: a raw-keyed file, worked from a background isolate", () async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      AppDatabase onDisk(String name, String key) =>
          AppDatabase(NativeDatabase.createBackgroundConnection(File('${tmp.path}/$name'), setup: _rawKey(key)));
      await d.close();
      d = onDisk('mine.sqlite', 'a1' * 32);
      final other = onDisk('other.sqlite', 'b2' * 32); // a new phone has its own key
      addTearDown(other.close);
      await fill();
      expect(
        String.fromCharCodes(File('${tmp.path}/mine.sqlite').readAsBytesSync().take(15)),
        isNot('SQLite format 3'),
      );

      await backupTo(d, path, passphrase);
      await expectLater(restoreBackup(other, path, 'wrong horse'), backupError(tryAgain: true));
      await restoreBackup(other, path, passphrase);
      expect(await other.select(other.transactions).get(), await d.select(d.transactions).get());

      await d.customStatement('PRAGMA foreign_keys = OFF');
      await sql('torn', ['DELETE FROM torn.categories WHERE id = 16']);
      await expectLater(restoreBackup(other, path, passphrase), backupError(says: 'damaged'));
      expect(await other.select(other.categories).get(), hasLength(16));

      await other.resetAll();
      expect(await other.select(other.transactions).get(), isEmpty);
      expect(await other.select(other.categories).get(), hasLength(15));
    });

    test('a reset that cannot rewrite the file afterwards has still happened', () async {
      await d.close();
      d = AppDatabase(NativeDatabase.memory().interceptWith(_NoVacuum()));
      await fill();
      await d.resetAll();
      expect(await d.select(d.transactions).get(), isEmpty);
    });

    var reads = 0;
    var reply = Completer<void>();
    Future<Imported> sync() => syncSms(d, askHistory: () async => false, askSenders: (_) async => []);

    /// The Kotlin side of a sync, which stays open until [reply] is completed.
    void holdSyncs() {
      reads = 0;
      reply = Completer<void>();
      addTearDown(() {
        if (!reply.isCompleted) reply.complete(); // a failing test must not leave its sync open for the next
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_native, (call) async {
        if (call.method == 'readNotifs') {
          reads++;
          await reply.future;
        }
        return <Object?>[];
      });
    }

    test('a restore waits for a sync that is already running', () async {
      await fill();
      await backupTo(d, path, passphrase);
      await d.delete(d.transactions).go();
      holdSyncs();
      final running = sync();
      final restoring = restoreBackup(d, path, passphrase);
      await pumpEventQueue(times: 200);
      expect(await d.select(d.transactions).get(), isEmpty);

      reply.complete();
      await running;
      await restoring;
      expect(await d.select(d.transactions).get(), hasLength(2));
    });

    test('no sync starts while the ledger is replaced, and one already running finishes first', () async {
      holdSyncs();
      final running = sync();
      var replaced = false;
      final replacing = withoutSync(() async {
        replaced = true;
        await sync(); // asked for meanwhile: does nothing, so nothing leaves the queue
      });
      await pumpEventQueue(times: 200);
      expect((reads, replaced), (1, false)); // waiting for the running one

      reply.complete();
      await replacing;
      await running;
      expect((reads, replaced), (1, true));
      await sync(); // and syncs run again afterwards
      expect(reads, 2);
    });
  });

  group('the drawer', () {
    var queue = <Map<String, Object?>>[];
    var acked = <int>[];
    String? picked; // what the file picker returns
    String? pickerFails; // or why it can't
    String? sharedPath;
    var sharedWasEncrypted = false;

    setUp(() {
      queue = [];
      acked = [];
      picked = null;
      pickerFails = null;
      sharedPath = null;
      sharedWasEncrypted = false;
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_native, (call) async {
        switch (call.method) {
          case 'readSms' || 'newSenders':
            return <Object?>[];
          case 'readNotifs':
            return List.of(queue);
          case 'ackNotifs':
            acked.add((call.arguments as Map)['count'] as int);
            queue = [];
            return null;
          case 'pickBackup':
            if (pickerFails != null) throw PlatformException(code: 'native', message: pickerFails);
            return picked;
          default:
            return null;
        }
      });
      messenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) async => 1, // SMS access granted
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tmp.path,
      );
      messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), (call) async {
        sharedPath = ((call.arguments as Map)['paths'] as List).single as String;
        final bytes = File(sharedPath!).readAsBytesSync();
        sharedWasEncrypted = String.fromCharCodes(bytes.take(15)) != 'SQLite format 3';
        File(sharedPath!).copySync('${tmp.path}/received.ledgr'); // what the other app gets
        return 'a.files.app';
      });
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    /// A filled ledger with Home open on it, at a phone's size.
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        d = AppDatabase(NativeDatabase.memory());
        db = d;
        await fill();
      });
      await tester.pumpWidget(MaterialApp(theme: AppTheme.theme, home: const Home()));
      await settle(tester);
    }

    Future<void> choose(WidgetTester tester, String row) async {
      await tester.tap(find.byTooltip('Open navigation menu'));
      await settle(tester);
      await tester.tap(find.text(row));
      await settle(tester);
    }

    Future<void> tap(WidgetTester tester, String label) async {
      await tester.tap(find.text(label));
      await settle(tester);
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(d.close);
    }

    Future<int> transactions(WidgetTester tester) async =>
        (await tester.runAsync(() => d.select(d.transactions).get()))!.length;

    testWidgets('Back up now asks for a passphrase twice, shares an encrypted copy and deletes its own', (
      tester,
    ) async {
      await open(tester);
      await choose(tester, 'Backup & Restore');
      await tap(tester, 'Back up now');
      final first = find.byType(TextField).first, again = find.byType(TextField).last;
      await tester.enterText(first, 'seven77');
      await tap(tester, 'OK');
      expect(find.text('Use at least 8 characters'), findsOneWidget);
      await tester.enterText(first, passphrase);
      await tester.enterText(again, 'correct horsf');
      await tap(tester, 'OK');
      expect(find.text("The two don't match"), findsOneWidget);
      expect(sharedPath, null);
      await tester.enterText(again, passphrase);
      await tap(tester, 'OK');

      expect(sharedPath, endsWith('.ledgr'));
      expect(sharedWasEncrypted, true);
      expect(File(sharedPath!).existsSync(), false);
      final info = await tester.runAsync(() => inspectBackup(d, '${tmp.path}/received.ledgr', passphrase));
      expect(info!.transactions, 2);
      await close(tester);
    });

    testWidgets('Restore asks again after a wrong passphrase, says what the file holds, then replaces the ledger', (
      tester,
    ) async {
      await open(tester);
      await tester.runAsync(() async {
        await backupTo(d, path, passphrase);
        await d.delete(d.transactions).go();
      });

      Future<void> pickAndOpen() async {
        picked = File(path).copySync('${tmp.path}/restore.ledgr').path;
        await choose(tester, 'Backup & Restore');
        await tap(tester, 'Restore from a backup');
        await tester.enterText(find.byType(TextField), 'wrong horse');
        await tap(tester, 'OK');
        expect(find.textContaining("doesn't open this file"), findsOneWidget);
        await tester.enterText(find.byType(TextField), passphrase);
        await tap(tester, 'OK');
        expect(
          find.textContaining('holds 2 transactions in 2 wallets, the latest on 5 December 2026.'),
          findsOneWidget,
        );
        expect(find.textContaining('(0 transactions) is replaced'), findsOneWidget);
      }

      await pickAndOpen();
      await tap(tester, 'Cancel');
      expect(await transactions(tester), 0);
      expect(File(picked!).existsSync(), false); // the copy of the picked file goes either way

      await pickAndOpen();
      await tap(tester, 'Restore');
      expect(await transactions(tester), 2);
      expect(find.text('Your backup is restored.'), findsOneWidget);
      expect(File(picked!).existsSync(), false);
      await close(tester);
    });

    testWidgets('a payment notified while a restore is under way lands in the restored ledger, not the old one', (
      tester,
    ) async {
      await open(tester);
      await tester.runAsync(() => backupTo(d, path, passphrase));
      picked = File(path).copySync('${tmp.path}/restore.ledgr').path;
      await choose(tester, 'Backup & Restore');
      await tap(tester, 'Restore from a backup');

      // It arrives while the passphrase is being typed, which is also when coming back from the picker starts a sync.
      queue = [_payment];
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _native.name,
        _native.codec.encodeMethodCall(const MethodCall('queued')),
        (_) {},
      );
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(acked, isEmpty); // not moved into the ledger that is about to be replaced

      await tester.enterText(find.byType(TextField), passphrase);
      await tap(tester, 'OK');
      await tap(tester, 'Restore');
      expect(acked, [1]);
      expect(await tester.runAsync(() => d.select(d.reviewItems).get()), hasLength(2)); // fill()'s one, and this
      await close(tester);
    });

    testWidgets('a picked file Android refuses to copy says why, and syncs go on', (tester) async {
      await open(tester);
      pickerFails = 'That file is too big to be a LEDGR backup.';
      queue = [_payment];
      await choose(tester, 'Backup & Restore');
      await tap(tester, 'Restore from a backup');

      expect(find.textContaining('your ledger is unchanged: That file is too big'), findsOneWidget);
      expect(acked, [1]); // the hold was let go, and the drawer synced afterwards
      expect(await transactions(tester), 2);
      await close(tester);
    });

    testWidgets('Delete & Reset does nothing until confirmed, then empties the ledger and the queue', (tester) async {
      await open(tester);
      queue = [_payment]; // queued after the opening sync, and not imported yet

      await choose(tester, 'Delete & Reset');
      await tap(tester, 'Cancel');
      expect(await transactions(tester), 2);
      expect(acked, isEmpty);

      await choose(tester, 'Delete & Reset');
      await tap(tester, 'Delete everything');
      expect(await transactions(tester), 0);
      expect(acked, [1]);
      expect(find.text('Import the last 6 months?'), findsOneWidget); // a new ledger asks again
      await tap(tester, 'Only new');
      expect(await tester.runAsync(() => d.select(d.reviewItems).get()), isEmpty); // the dropped one never arrived
      await close(tester);
    });
  });
}
