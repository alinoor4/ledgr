// Preferences that change the whole app, applied by LedgrApp: the theme, showing decimals, and the daily reminder
// (Android's alarm, faked on the 'ledgr/native' channel).
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/main.dart' show LedgrApp;
import 'package:ledgr/money.dart';
import 'package:ledgr/screens/wallets.dart' show WalletsScreen;
import 'package:ledgr/theme/app_colors.dart';
import 'package:ledgr/widgets.dart' show TransactionTile;

const _native = MethodChannel('ledgr/native');
const _permissions = MethodChannel('flutter.baseflow.com/permissions/methods');

void main() {
  late AppDatabase d;
  final alarms = <bool>[]; // what Android was told about the reminder, in order
  var allowNotifications = true;

  setUp(() {
    alarms.clear();
    allowNotifications = true;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_native, (call) async {
      if (call.method == 'scheduleReminder') alarms.add((call.arguments as Map)['on'] as bool);
      return switch (call.method) {
        'readSms' || 'newSenders' || 'readNotifs' => <Object?>[],
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(_permissions, (call) async {
      if (call.method == 'checkPermissionStatus') return 1; // SMS access granted
      return <Object?, Object?>{17: allowNotifications ? 1 : 0}; // requestPermissions: Permission.notification
    });
  });
  tearDown(() {
    showDecimals = true;
    AppColors.light = false;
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

  /// The whole app on a ledger that has synced before and holds one cash payment of Rs 1,250.50.
  Future<void> open(WidgetTester tester, {Map<String, String> settings = const {}}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      d = AppDatabase(NativeDatabase.memory());
      db = d;
      for (final e in {'smsCursor': '1700000000000', ...settings}.entries) {
        await d.into(d.settings).insert(SettingsCompanion.insert(key: e.key, value: e.value));
      }
      final cash = (await d.select(d.wallets).getSingle()).id;
      final food = (await d.select(d.categories).get()).firstWhere((c) => c.name == 'Food').id;
      await d
          .into(d.transactions)
          .insert(
            TransactionsCompanion.insert(
              walletId: cash,
              direction: 'debit',
              amountMinor: 125050,
              categoryId: food,
              occurredAt: DateTime.now(),
              source: 'manual',
              counterparty: const Value('Lunch'),
            ),
          );
    });
    await tester.pumpWidget(const LedgrApp());
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(d.close);
  }

  Future<void> preferences(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Open navigation menu'));
    await settle(tester);
    await tester.tap(find.text('Preferences'));
    await settle(tester);
  }

  Future<void> flip(WidgetTester tester, String title) async {
    await tester.ensureVisible(find.widgetWithText(SwitchListTile, title));
    await tester.tap(find.widgetWithText(SwitchListTile, title));
    await settle(tester);
  }

  /// An amount on a Records card (the strip above it shows the same figure as the month's total).
  Finder card(String amount) => find.descendant(of: find.byType(TransactionTile), matching: find.text(amount));

  /// [amount] on the Cash card of the Wallets tab (the balance card over it has its own).
  Finder walletCard(String amount) => find.descendant(
    of: find
        .ancestor(
          of: find.descendant(
            of: find.byType(WalletsScreen, skipOffstage: false),
            matching: find.text('Cash', skipOffstage: false),
          ),
          matching: find.byType(InkWell, skipOffstage: false),
        )
        .first,
    matching: find.text(amount, skipOffstage: false),
  );

  testWidgets('hiding decimals redraws every screen, and leaves the user in Preferences', (tester) async {
    await open(tester);
    expect(card('-Rs 1,250.50'), findsOneWidget); // Records
    await preferences(tester);
    await flip(tester, 'Show decimals');
    expect(find.text('Amounts look like Rs 1,251'), findsOneWidget); // a no-break space after Rs
    await tester.pageBack();
    await settle(tester);
    expect(card('-Rs 1,251'), findsOneWidget);
    expect(find.textContaining('1,250.50', skipOffstage: false), findsNothing);
    await tester.tap(find.text('Wallets')); // built only now: it reads the setting as it opens
    await settle(tester);
    expect(walletCard('-Rs 1,251'), findsOneWidget);
    await close(tester);
  });

  const darkCard = Color(0xFF161B2C), lightCard = Color(0xFFFFFFFF);

  /// The colour of the card around [what], on the tab shown or one kept off stage: the Material a Card paints, which
  /// takes the theme's colour when the Card names none.
  Color? cardColour(WidgetTester tester, Finder what) {
    final card = find.ancestor(of: what, matching: find.byType(Card, skipOffstage: false)).first;
    return tester
        .widget<Material>(find.descendant(of: card, matching: find.byType(Material, skipOffstage: false)).first)
        .color;
  }

  /// The colour of the cardBox around [what] (the nearest Container), on the tab shown or one kept off stage.
  Color? boxColour(WidgetTester tester, Finder what) =>
      (tester
                  .widget<Container>(
                    find.ancestor(of: what, matching: find.byType(Container, skipOffstage: false)).first,
                  )
                  .decoration
              as BoxDecoration?)
          ?.color;

  testWidgets('choosing Light recolours every screen at once, and leaves the user in Preferences', (tester) async {
    await open(tester);
    final record = find.text('Lunch'), wallet = walletCard('-Rs 1,250.50');
    expect(cardColour(tester, record), darkCard);
    await preferences(tester);
    // A heading under no stream (the cards' streams all read the settings table the theme is written to, so they rebuild
    // anyway): only the app-wide redraw can recolour it on the page that is open.
    Color? heading() => tester.widget<Text>(find.text('Security')).style?.color;
    final dark = heading();
    await tester.tap(find.text('Light'));
    await settle(tester);
    expect(heading(), allOf(equals(AppColors.text), isNot(equals(dark))));
    expect(find.text('Show decimals'), findsOneWidget);
    expect(Theme.of(tester.element(find.text('Show decimals'))).brightness, Brightness.light);
    await tester.pageBack();
    await settle(tester);
    expect(cardColour(tester, record), lightCard);
    await tester.tap(find.text('Wallets'));
    await settle(tester);
    expect(boxColour(tester, wallet), lightCard);
    await close(tester);
  });

  testWidgets('the theme System follows the phone, also when the phone changes', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await open(tester, settings: {'theme': 'system'});
    expect(cardColour(tester, find.text('Lunch')), lightCard);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await settle(tester);
    expect(cardColour(tester, find.text('Lunch')), darkCard);
    await close(tester);
  });

  testWidgets('the balance and budget cards show on Records only with Summary on Records', (tester) async {
    await open(tester);
    expect(find.text('Net balance'), findsNothing);
    expect(find.text('EXPENSE'), findsOneWidget); // MyMoney's strip is always there
    await preferences(tester);
    await flip(tester, 'Summary on Records');
    await tester.pageBack();
    await settle(tester);
    expect(find.text('Net balance'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the saved choices apply when LEDGR opens', (tester) async {
    await open(tester, settings: {'decimals': '0', 'reminder': '1'});
    expect(card('-Rs 1,251'), findsOneWidget);
    expect(alarms, [true], reason: 'a force-stop drops the alarm, so every launch arms it again');
    await close(tester);
  });

  testWidgets('the reminder switch asks Android, and the alarm follows the setting', (tester) async {
    await open(tester);
    expect(alarms, isEmpty, reason: 'off, as on a new ledger: nothing to tell Android');
    await preferences(tester);

    allowNotifications = false;
    await flip(tester, 'Remind every day');
    expect(find.text('Notifications are off for LEDGR.'), findsOneWidget);
    expect(alarms, isEmpty);

    allowNotifications = true;
    // the switch sits low on the page now, under where that message shows
    tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).removeCurrentSnackBar();
    await settle(tester);
    await flip(tester, 'Remind every day');
    expect(alarms, [true]);
    // Not in runAsync: the app's streams run on the test's clock, and a write that waits for one would never finish.
    final write = d.into(d.settings).insertOnConflictUpdate(SettingsCompanion.insert(key: 'smsCursor', value: '1'));
    await settle(tester);
    await write;
    expect(alarms, [true], reason: 'a sync writing its cursor is not a change of Preferences');

    final reset = d.resetAll(); // Delete & Reset: the setting goes, so the alarm does
    await settle(tester);
    await reset;
    expect(alarms, [true, false]);
    await close(tester);
  });
}
