// Draws the README's screenshots from an in-memory ledger of invented payments: no real data can reach the repo.
// Run: flutter test tool/screenshots_test.dart   (writes docs/screenshots/*.png; not part of the test suite)
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/main.dart' show Home;
import 'package:ledgr/theme/app_colors.dart';
import 'package:ledgr/theme/app_theme.dart';

const _native = MethodChannel('ledgr/native');
const _permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
final _frame = GlobalKey();

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(File(f).readAsBytes().then((b) => ByteData.sublistView(b)));
  }
  await loader.load();
}

void main() {
  late AppDatabase d;

  setUpAll(() async {
    await _font('PlusJakartaSans', [
      for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) 'assets/fonts/PlusJakartaSans-$w.ttf',
    ]);
    final sdkFonts = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    await _font('MaterialIcons', ['$sdkFonts/materialicons-regular.otf']);
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(_permissions, (_) async => 0); // SMS not allowed: the quiet sync reads nothing
    m.setMockMethodCallHandler(_native, (call) async => call.method == 'takeShare' ? null : <Object?>[]);
    Directory('docs/screenshots').createSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 150)));
      await tester.pump(const Duration(milliseconds: 600));
    }
  }

  Future<void> shot(WidgetTester tester, String name) async {
    await settle(tester);
    final boundary = _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('docs/screenshots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  /// A month of invented payments across four wallets, with three budgets.
  Future<void> seed() async {
    d = AppDatabase(NativeDatabase.memory());
    db = d;
    await d.into(d.settings).insert(SettingsCompanion(key: const Value('smsCursor'), value: const Value('1')));
    final cat = {for (final c in await d.select(d.categories).get()) c.name: c.id};
    await (d.update(d.wallets)..where((w) => w.id.equals(1))).write(const WalletsCompanion(openingBalanceMinor: Value(1500000)));
    await d.addWallet('Meezan', 'account_balance', 8500000, type: 'bank');
    await d.addWallet('JazzCash', 'smartphone', 1200000, type: 'mobile');
    await d.addWallet('NayaPay', 'smartphone', 2000000, type: 'mobile');
    final now = DateTime.now();
    // five earlier months, so the trend chart has bars
    final earlier = [
      for (var m = 1; m <= 5; m++) ...[
        (2, false, 6000000 + m * 700000, 'Bills', 'House rent', DateTime(now.year, now.month - m, 5, 10)),
        (2, false, 900000 + m * 350000, 'Food', 'Groceries', DateTime(now.year, now.month - m, 15, 18)),
        (2, true, 18000000, 'Salary', 'Employer Ltd', DateTime(now.year, now.month - m, 1, 10)),
      ],
    ];
    DateTime day(int back, int hour) => DateTime(now.year, now.month, (now.day - back).clamp(1, 31), hour);
    for (final (wallet, credit, minor, category, who, at) in [
      (2, true, 18000000, 'Salary', 'Employer Ltd', day(11, 10)),
      (3, true, 2500000, 'Freelance', 'Upwork', day(6, 16)),
      (1, false, 185000, 'Food', 'Student Biryani', day(0, 13)),
      (3, false, 65000, 'Transport', 'Careem', day(0, 9)),
      (4, false, 349900, 'Shopping', 'Daraz', day(1, 20)),
      (2, false, 1250000, 'Bills', 'K-Electric', day(2, 11)),
      (3, false, 100000, 'Mobile', 'Jazz bundle', day(2, 18)),
      (1, false, 240000, 'Food', 'Cafe Aylanto', day(3, 21)),
      (2, false, 4500000, 'Bills', 'House rent', day(4, 10)),
      (3, false, 90000, 'Transport', 'Bykea', day(5, 8)),
      (4, false, 780000, 'Shopping', 'Khaadi', day(7, 17)),
      (1, false, 120000, 'Food', 'Chaaye Khana', day(8, 19)),
      (2, false, 350000, 'Bills', 'SNGPL gas', day(9, 12)),
      ...earlier,
    ]) {
      await d
          .into(d.transactions)
          .insert(
            TransactionsCompanion.insert(
              walletId: wallet,
              direction: credit ? 'credit' : 'debit',
              amountMinor: minor,
              categoryId: cat[category]!,
              occurredAt: at,
              source: wallet == 1 ? 'manual' : 'sms',
              counterparty: Value(who),
            ),
          );
    }
    for (final (category, limit) in [('Food', 2500000), ('Transport', 800000), ('Shopping', 1500000)]) {
      await d.setBudget(cat[category]!, now, limit);
    }
  }

  Future<void> open(WidgetTester tester, {required bool light}) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    AppColors.light = light;
    debugDisableShadows = false; // tests draw shadows as solid black outlines by default; reset in close
    await tester.runAsync(seed);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _frame,
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.theme, home: const Home()),
      ),
    );
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(d.close);
    tester.view.reset();
    debugDisableShadows = true;
  }

  testWidgets('dark: every tab and the add form', (tester) async {
    await open(tester, light: false);
    await shot(tester, 'records');
    for (final tab in ['Analysis', 'Budgets', 'Wallets', 'Categories']) {
      await tester.tap(find.text(tab).last);
      await shot(tester, tab.toLowerCase());
    }
    await tester.tap(find.text('Records').last);
    await settle(tester);
    await tester.tap(find.byTooltip('Add transaction'));
    await settle(tester);
    for (final k in ['8', '5', '0']) {
      await tester.tap(find.text(k).last);
      await tester.pump();
    }
    await shot(tester, 'add');
    await close(tester);
  });

  testWidgets('light: Records', (tester) async {
    await open(tester, light: true);
    await shot(tester, 'records-light');
    await close(tester);
  });
}
