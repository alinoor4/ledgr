// The app lock is optional and off until it is switched on in Preferences: the setting, the gate over the
// app and the switch, with the phone's answer faked.
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/main.dart' show Home;
import 'package:ledgr/screens/lock.dart';
import 'package:ledgr/screens/preferences.dart';
import 'package:ledgr/theme/app_theme.dart';

void main() {
  late AppDatabase d;
  var asked = 0; // how often the gate asked the phone

  /// The phone's answers to each ask in turn; the last one repeats.
  Future<bool> Function() phone(List<bool> answers) => () async {
    final i = asked++;
    return answers[i < answers.length ? i : answers.length - 1];
  };

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  /// A fresh ledger with the lock on or off, and [screen] drawn under the gate the way main.dart sets it up.
  Future<void> show(
    WidgetTester tester,
    Widget screen, {
    bool lockOn = false,
    List<bool> answers = const [true],
  }) async {
    asked = 0;
    await tester.runAsync(() async {
      d = AppDatabase(NativeDatabase.memory());
      db = d;
      if (lockOn) await d.setLockOn(true);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        builder: (context, child) => LockGate(authenticate: phone(answers), child: child!),
        home: Scaffold(body: screen),
      ),
    );
    await settle(tester);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(d.close);
  }

  test('the lock is off until it is switched on, and off again when switched off', () async {
    final x = AppDatabase(NativeDatabase.memory());
    expect(await x.watchLockOn().first, false);
    await x.setLockOn(true);
    expect(await x.watchLockOn().first, true);
    await x.setLockOn(false);
    expect(await x.watchLockOn().first, false);
    await x.close();
  });

  testWidgets('with the lock off the app opens at once and the phone is never asked', (tester) async {
    await show(tester, const Text('the ledger'));
    expect(find.text('the ledger'), findsOneWidget);
    expect(find.text('LEDGR is locked'), findsNothing);
    expect(asked, 0);
    await finish(tester);
  });

  testWidgets('with the lock on the app stays covered until the phone says yes', (tester) async {
    await show(tester, const Text('the ledger'), lockOn: true, answers: [false, true]);
    expect(find.text('LEDGR is locked'), findsOneWidget);
    expect(find.text('the ledger'), findsNothing); // built underneath, but not shown
    expect(asked, 1);

    await tester.tap(find.text('Unlock'));
    await settle(tester);
    expect(find.text('the ledger'), findsOneWidget);
    expect(find.text('LEDGR is locked'), findsNothing);
    expect(asked, 2);
    await finish(tester);
  });

  testWidgets('the Lock now button is in the app bar only while the lock is on, and Preferences is in the drawer', (
    tester,
  ) async {
    const native = MethodChannel('ledgr/native');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(native, (call) async => null); // Home asks Android for a pending share
    addTearDown(() => messenger.setMockMethodCallHandler(native, null));

    await show(tester, const Home(), lockOn: true);
    expect(find.byTooltip('Lock now'), findsOneWidget);

    await tester.runAsync(() => d.setLockOn(false));
    await settle(tester);
    expect(find.byTooltip('Lock now'), findsNothing);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await settle(tester);
    await tester.tap(find.text('Preferences'));
    await settle(tester);
    expect(find.byType(PreferencesScreen), findsOneWidget);
    await finish(tester);
  });

  testWidgets('the Preferences switch turns the lock on without locking the user out, and off again', (tester) async {
    await show(tester, const PreferencesScreen());
    final lock = find.widgetWithText(SwitchListTile, 'Lock LEDGR');
    bool switched() => tester.widget<SwitchListTile>(lock).value;
    expect(switched(), false);

    await tester.tap(lock);
    await settle(tester);
    expect(switched(), true);
    expect(await tester.runAsync(() => d.watchLockOn().first), true);
    expect(find.text('LEDGR is locked'), findsNothing); // the user is here, so no lock until they leave
    expect(asked, 0);

    await tester.tap(lock);
    await settle(tester);
    expect(switched(), false);
    expect(await tester.runAsync(() => d.watchLockOn().first), false);
    await finish(tester);
  });
}
