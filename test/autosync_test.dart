// LEDGR syncs by itself: when it opens, when it comes back, and when the notification listener queues a payment.
// It never asks for anything (SMS is read only with access already allowed) and speaks only when it found something.
// Both channels are faked: the Kotlin side ('ledgr/native') and permission_handler's.
import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/main.dart' show Home;
import 'package:ledgr/theme/app_theme.dart';
import 'package:ledgr/widgets.dart' show PillTabs;

const _native = MethodChannel('ledgr/native');
const _permissions = MethodChannel('flutter.baseflow.com/permissions/methods');

/// A NayaPay notification no template reads, so it waits in the review queue.
const _payment = {
  'source': 'notif',
  'package': 'com.nayapay.app',
  'key': '0|com.nayapay.app|7|null|10201',
  'time': 1700000000000,
  'title': 'Payment sent',
  'text': 'Rs 500 sent to a friend',
};

void main() {
  late AppDatabase d;
  final calls = <String>[]; // what LEDGR asked Kotlin for, in order
  final permissionCalls = <String>[];
  var queue = <Map<String, Object?>>[]; // what the listener has queued
  var senders = <String>[]; // who texted about a transfer, as Android's query finds them
  var smsAllowed = true;
  Completer<void>? hold; // while set, the reply to a readNotifs waits for it, so that sync stays open

  setUp(() {
    calls.clear();
    permissionCalls.clear();
    queue = [];
    senders = [];
    smsAllowed = true;
    hold = null;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_permissions, (call) async {
      permissionCalls.add(call.method);
      if (call.method != 'checkPermissionStatus') throw StateError('a quiet sync asked for ${call.method}');
      return smsAllowed ? 1 : 0; // PermissionStatus.granted, denied
    });
    messenger.setMockMethodCallHandler(_native, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'readSms':
          return <Object?>[];
        case 'newSenders': // Android leaves out the senders LEDGR names as known
          final known = (call.arguments as Map)['known'] as List;
          return [
            for (final s in senders)
              if (!known.contains(s)) s,
          ];
        case 'readNotifs':
          final read = List.of(queue); // what the listener had queued when this was asked
          await hold?.future;
          return read;
        case 'ackNotifs':
          queue = [];
          return null;
        default:
          return null; // takeShare: nothing shared
      }
    });
  });
  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_permissions, null);
    messenger.setMockMethodCallHandler(_native, null);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  /// A fresh ledger that has synced before (so the first-run question isn't asked), with Home open on it.
  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      d = AppDatabase(NativeDatabase.memory());
      db = d;
      await d
          .into(d.settings)
          .insert(SettingsCompanion(key: const Value('smsCursor'), value: const Value('1700000000000')));
    });
    await tester.pumpWidget(MaterialApp(theme: AppTheme.theme, home: const Home()));
    await settle(tester);
  }

  /// The listener telling LEDGR it queued something.
  Future<void> queued(WidgetTester tester) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _native.name,
    _native.codec.encodeMethodCall(const MethodCall('queued')),
    (_) {},
  );

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(d.close);
  }

  testWidgets('opening LEDGR imports a queued notification without a pull-down, and says so', (tester) async {
    queue = [_payment];
    await open(tester);
    expect(calls, containsAll(['readSms', 'newSenders', 'readNotifs', 'ackNotifs']));
    expect(find.text('1 to review'), findsOneWidget);
    expect(await tester.runAsync(() => d.select(d.reviewItems).get()), hasLength(1));
    await close(tester);
  });

  testWidgets('with nothing new it says nothing', (tester) async {
    await open(tester);
    expect(calls, contains('readSms'));
    expect(find.byType(SnackBar), findsNothing);
    await close(tester);
  });

  testWidgets('without SMS access it asks for nothing and reads no SMS, but imports the notifications', (tester) async {
    smsAllowed = false;
    queue = [_payment];
    await open(tester);
    expect(permissionCalls, ['checkPermissionStatus']);
    expect(calls, isNot(anyOf(contains('readSms'), contains('newSenders'))));
    expect(calls, containsAll(['readNotifs', 'ackNotifs'])); // notification access is its own switch
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('1 to review'), findsOneWidget);
    await close(tester);
  });

  testWidgets('new senders wait for an answer each, none chosen for the user; Track adds the wallet named', (
    tester,
  ) async {
    senders = ['0300111', '0300222'];
    await open(tester); // the opening sync finds them
    expect(find.text('Some senders sent messages about a transfer'), findsOneWidget);
    final done = find.widgetWithText(TextButton, 'Done');
    bool canFinish() => tester.widget<TextButton>(done).onPressed != null;
    Finder pill(String label) =>
        find.descendant(of: find.byWidgetPredicate((w) => w is PillTabs), matching: find.text(label));
    expect(canFinish(), isFalse, reason: 'an Ignore can\'t be undone in the app, so nothing is picked to start with');

    await tester.tap(pill('Track').first); // 0300111
    await settle(tester);
    expect(canFinish(), isFalse);
    await tester.enterText(find.byType(TextField), 'Friend'); // the new wallet's name
    await tester.ensureVisible(pill('Ignore').last); // the dialog scrolls, and the next frame puts it there
    await tester.pump();
    await tester.tap(pill('Ignore').last); // 0300222
    await settle(tester);
    expect(canFinish(), isTrue);
    await tester.tap(done);
    await settle(tester);

    expect(find.byType(AlertDialog), findsNothing);
    final wallets = await tester.runAsync(() => d.select(d.wallets).get());
    final rows = await tester.runAsync(() => d.select(d.senders).get());
    expect(
      {for (final r in rows!) r.address: r.walletId},
      {'0300111': wallets!.singleWhere((w) => w.name == 'Friend').id, '0300222': null},
    );
    await close(tester);
  });

  testWidgets('coming back to LEDGR syncs again', (tester) async {
    await open(tester);
    calls.clear();
    queue = [_payment]; // posted while LEDGR was in the background
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(calls, contains('readSms'));
    expect(find.text('1 to review'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a notification queued while LEDGR is open is imported a second later, a burst as one sync', (
    tester,
  ) async {
    await open(tester);
    calls.clear();
    queue = [_payment];
    await queued(tester);
    await queued(tester);
    await queued(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, isEmpty, reason: 'it waits a second for the rest of the burst');
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(calls.where((c) => c == 'readNotifs'), hasLength(1));
    expect(find.text('1 to review'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a notification queued after the running sync read the queue is read by the next one', (tester) async {
    hold = Completer<void>(); // the opening sync has read an empty queue, and its reply is slow
    await open(tester);
    expect(calls.where((c) => c == 'readNotifs'), hasLength(1));
    queue = [_payment]; // the listener queues it after that read, and tells LEDGR
    await queued(tester);
    await tester.pump(const Duration(seconds: 2)); // the sync that poke asks for falls due while the first one runs
    hold!.complete();
    await settle(tester);
    expect(calls.where((c) => c == 'readNotifs'), hasLength(2));
    expect(find.text('1 to review'), findsOneWidget);
    await close(tester);
  });
}
