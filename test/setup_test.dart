// The first-run screens: shown to a new ledger only, their answer to "Import the last 6 months?" is where the first
// sync starts reading (it doesn't ask again), and Android's back goes a page back.
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/main.dart' show LedgrApp;

const _native = MethodChannel('ledgr/native');
const _permissions = MethodChannel('flutter.baseflow.com/permissions/methods');

void main() {
  late AppDatabase d;
  final calls = <MethodCall>[]; // what LEDGR asked Kotlin for
  var smsAllowed = false;

  setUp(() {
    calls.clear();
    smsAllowed = false;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_native, (call) async {
      calls.add(call);
      return switch (call.method) {
        'readSms' || 'newSenders' || 'readNotifs' => <Object?>[],
        'notifAccess' => false,
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(_permissions, (call) async {
      if (call.method == 'checkPermissionStatus') return smsAllowed ? 1 : 0;
      smsAllowed = true; // requestPermissions: the user taps Allow
      return <Object?, Object?>{13: 1}; // Permission.sms
    });
  });
  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_native, null);
    messenger.setMockMethodCallHandler(_permissions, null);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> open(WidgetTester tester, {String? cursor}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      d = AppDatabase(NativeDatabase.memory());
      db = d;
      if (cursor != null) {
        await d.into(d.settings).insert(SettingsCompanion.insert(key: 'smsCursor', value: cursor));
      }
    });
    await tester.pumpWidget(const LedgrApp());
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(d.close);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label)); // the test font is wide: a page's control can sit below the fold
    await tester.pump();
    await tester.tap(find.text(label));
    await settle(tester);
  }

  /// Where the SMS reading starts, as the ledger stores it.
  Future<DateTime> start(WidgetTester tester) async {
    final row = await tester.runAsync(
      () => (d.select(d.settings)..where((s) => s.key.equals('smsCursor'))).getSingle(),
    );
    return DateTime.fromMillisecondsSinceEpoch(int.parse(row!.value));
  }

  testWidgets('a new ledger walks through the steps, then syncs from the answer without asking again', (tester) async {
    await open(tester);
    expect(find.text('Automatic. Private.'), findsOneWidget);
    expect(find.text('Step 1 of 4'), findsOneWidget);
    expect(find.text('Back'), findsNothing);
    await tap(tester, 'Next');
    expect(find.text('Read your wallet SMS?'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    await tap(tester, 'Allow');
    expect(find.text('On'), findsOneWidget);
    expect(find.text('Allow'), findsNothing);
    await tap(tester, 'Next');
    await tester.tap(find.byType(SwitchListTile)); // only new messages
    await settle(tester);
    await tap(tester, 'Next');
    expect(find.text('Notification access'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    await tap(tester, 'Turn on');
    expect(calls.map((c) => c.method), contains('openNotifAccess'));
    expect(calls.map((c) => c.method), isNot(contains('readSms')), reason: 'no sync while the screens are up');

    await tap(tester, 'Finish');
    expect(find.text('Records'), findsOneWidget); // Home
    expect(find.byType(AlertDialog), findsNothing, reason: '"Import the last 6 months?" was answered');
    final from = await start(tester);
    expect(DateTime.now().difference(from).inMinutes, lessThan(5));
    final read = calls.firstWhere((c) => c.method == 'readSms');
    expect((read.arguments as Map)['afterMs'], from.millisecondsSinceEpoch);
    await close(tester);
  });

  testWidgets('the last 6 months unless the user says otherwise, and back goes a page back', (tester) async {
    await open(tester);
    await tap(tester, 'Next');
    await tap(tester, 'Next');
    expect(find.text('Import the last 6 months?'), findsOneWidget);
    expect(find.text('This applies once SMS access is allowed.'), findsOneWidget);
    await tester.binding.handlePopRoute(); // Android's back
    await settle(tester);
    expect(find.text('Read your wallet SMS?'), findsOneWidget);
    await tap(tester, 'Next');
    await tap(tester, 'Next');
    await tap(tester, 'Finish');
    final now = DateTime.now();
    expect(await start(tester), DateTime(now.year, now.month - 6, now.day));
    await close(tester);
  });

  testWidgets('a ledger that has synced before opens straight on Records', (tester) async {
    await open(tester, cursor: '1700000000000');
    expect(find.text('Records'), findsOneWidget);
    expect(find.text('Automatic. Private.'), findsNothing);
    await close(tester);
  });
}
