// The database layer on the laptop: in-memory drift, which also runs on the SQLCipher library the
// build picks (pubspec `hooks`), so a schema or SQL mistake shows up here before it reaches a phone.
import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/backup.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/parser.dart' show providers;
import 'package:ledgr/sync.dart' show saveTransfer;
import 'package:ledgr/theme/category_icons.dart' show walletTypes;

final _from = DateTime(2026, 12);
final _to = DateTime(2027, 1);

void main() {
  late AppDatabase d;
  setUp(() => d = AppDatabase(NativeDatabase.memory()));
  tearDown(() => d.close());

  Future<int> categoryId(String name) async =>
      (await d.select(d.categories).get()).firstWhere((c) => c.name == name).id;

  Future<void> add(String direction, int minor, String category, {String? ref, DateTime? at}) async => d
      .into(d.transactions)
      .insert(
        TransactionsCompanion.insert(
          walletId: 1,
          direction: direction,
          amountMinor: minor,
          categoryId: await categoryId(category),
          occurredAt: at ?? DateTime(2026, 12, 5, 12),
          source: ref == null ? 'manual' : 'sms',
          sourceRef: ref == null ? const Value.absent() : Value(ref),
        ),
      );

  test('the library is SQLCipher, as the pubspec hook asks', () async {
    expect(await d.customSelect('PRAGMA cipher_version').get(), isNotEmpty);
  });

  test('seeds the categories and the Cash wallet; Income is a type, with categories of its own', () async {
    final cats = await d.select(d.categories).get();
    expect(cats.map((c) => c.name), [
      'Food',
      'Transport',
      'Bills',
      'Shopping',
      'Mobile',
      'Transfers',
      'Other',
      'Salary',
      'Business',
      'Freelance',
      'Gifts',
      'Refunds',
      'Rental',
      'Profit',
      'Miscellaneous',
    ]);
    expect(cats.singleWhere((c) => c.excludeFromTotals).name, 'Transfers');
    expect((await d.select(d.wallets).get()).single.name, 'Cash');
    expect(
      {for (final c in cats) c.name: c.type},
      {
        'Food': 'expense',
        'Transport': 'expense',
        'Bills': 'expense',
        'Shopping': 'expense',
        'Mobile': 'expense',
        'Transfers': 'both',
        'Other': 'expense',
        for (final n in ['Salary', 'Business', 'Freelance', 'Gifts', 'Refunds', 'Rental', 'Profit', 'Miscellaneous'])
          n: 'income',
      },
    );
  });

  test('a category is offered for the direction its type names; Transfers for both', () async {
    await d.addCategory('Bonus', 'work', type: 'income');
    await d.addCategory('Rent', 'home'); // expense unless said otherwise
    final offered = {
      for (final c in await d.select(d.categories).get())
        c.name: (fitsDirection(c, 'debit'), fitsDirection(c, 'credit')),
    };
    expect(offered['Food'], (true, false));
    expect(offered['Miscellaneous'], (false, true));
    expect(offered['Bonus'], (false, true));
    expect(offered['Rent'], (true, false));
    expect(offered['Transfers'], (true, true));
  });

  test('balance counts transfers, totals do not', () async {
    await add('credit', 200000, 'Miscellaneous');
    await add('debit', 50050, 'Food');
    await add('debit', 30000, 'Transfers');

    expect((await d.watchBalances().first).single.balance, 200000 - 50050 - 30000);
    expect(await d.watchTotals(_from, _to).first, (expense: 50050, income: 200000));
    expect(await d.watchTotals(DateTime(2027), DateTime(2027, 2)).first, (expense: 0, income: 0));
  });

  test('a stream refreshes when a transaction is added, edited and deleted', () async {
    final seen = <({int expense, int income})>[];
    final sub = d.watchTotals(_from, _to).listen(seen.add);
    Future<void> settle() => Future.delayed(const Duration(milliseconds: 50));

    await settle();
    await add('debit', 1000, 'Food');
    await settle();
    final row = (await d.select(d.transactions).get()).single;
    await d.update(d.transactions).replace(row.copyWith(amountMinor: 2500));
    await settle();
    await (d.delete(d.transactions)..where((t) => t.id.equals(row.id))).go();
    await settle();
    await sub.cancel();

    expect(seen, [
      (expense: 0, income: 0),
      (expense: 1000, income: 0),
      (expense: 2500, income: 0),
      (expense: 0, income: 0),
    ]);
  });

  test('two manual entries are fine, the same SMS twice is not', () async {
    await add('debit', 100, 'Food');
    await add('debit', 100, 'Food');
    await add('debit', 100, 'Food', ref: '7:1700000000000');
    expect(add('debit', 100, 'Food', ref: '7:1700000000000'), throwsA(anything));
  });

  test('the newest transaction comes first and carries its category and wallet', () async {
    await add('debit', 100, 'Food');
    await d
        .into(d.transactions)
        .insert(
          TransactionsCompanion.insert(
            walletId: 1,
            direction: 'credit',
            amountMinor: 900,
            categoryId: await categoryId('Miscellaneous'),
            occurredAt: DateTime(2026, 12, 6),
            source: 'manual',
          ),
        );
    final rows = await d.watchTx().first;
    expect(
      [for (final r in rows) (r.tx.amountMinor, r.category.name, r.wallet.name)],
      [(900, 'Miscellaneous', 'Cash'), (100, 'Food', 'Cash')],
    );
  });

  test('a month is [from, to): its first instant is in, the next month\'s first instant is out', () async {
    await add('debit', 1, 'Food', at: DateTime(2026, 11, 30, 23, 59));
    await add('debit', 2, 'Food', at: _from);
    await add('debit', 3, 'Food', at: DateTime(2026, 12, 31, 23, 59));
    await add('debit', 4, 'Food', at: _to);
    expect([for (final r in await d.watchTx(from: _from, to: _to).first) r.tx.amountMinor], [3, 2]);
    expect(await d.watchTx().first, hasLength(4));
  });

  test('a balance is what the wallet\'s latest message quoted; Cash adds up; any other wallet has none yet', () async {
    await add('credit', 200000, 'Miscellaneous');
    await add('debit', 50050, 'Food');
    final meezan = await d
        .into(d.wallets)
        .insert(WalletsCompanion.insert(name: 'Meezan', provider: const Value('meezan')));
    Future<Map<String, int?>> balances() async => {
      for (final b in await d.watchBalances().first) b.wallet.name: b.balance,
    };
    Future<void> quote(int walletId, int minor) => (d.update(
      d.wallets,
    )..where((w) => w.id.equals(walletId))).write(WalletsCompanion(lastBalanceMinor: Value(minor)));

    expect(await balances(), {'Cash': 149950, 'Meezan': null});
    await quote(meezan, 777700);
    expect(await balances(), {'Cash': 149950, 'Meezan': 777700});
    await quote(1, 5); // a quote wins over adding up, for any wallet
    expect((await balances())['Cash'], 5);
  });

  test(
    'a wallet the user adds adds up its own entries; its initial amount is in the balance and in no month\'s totals',
    () async {
      await d.addWallet('Savings', 'savings', 150000);
      final savings = (await d.select(d.wallets).get()).singleWhere((w) => w.name == 'Savings');
      expect((savings.provider, savings.icon, savings.openingBalanceMinor), ('manual', 'savings', 150000));
      Future<void> into(String direction, int minor, String category) async => d
          .into(d.transactions)
          .insert(
            TransactionsCompanion.insert(
              walletId: savings.id,
              direction: direction,
              amountMinor: minor,
              categoryId: await categoryId(category),
              occurredAt: DateTime(2026, 12, 5, 12),
              source: 'manual',
            ),
          );
      await into('credit', 20000, 'Miscellaneous');
      await into('debit', 5000, 'Food');
      await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'Friend')); // a sender's wallet: no provider

      final balances = {for (final b in await d.watchBalances().first) b.wallet.name: b.balance};
      expect(balances, {'Cash': 0, 'Savings': 165000, 'Friend': null});
      expect(await d.watchTotals(_from, _to).first, (expense: 5000, income: 20000)); // the 1,500.00 is in neither
    },
  );

  test('which wallets add up their entries and which may be deleted', () async {
    await d.addWallet('Savings', 'savings', 0);
    await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'Meezan', provider: const Value('meezan')));
    await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'Friend'));
    final rules = {for (final w in await d.select(d.wallets).get()) w.name: (addsUpOwnEntries(w), canDeleteWallet(w))};
    expect(rules, {
      'Cash': (true, false), // seeded, and the add form needs a wallet
      'Savings': (true, true),
      'Meezan': (false, false), // its next message would make it again
      'Friend': (false, true),
    });
  });

  test(
    'renaming a wallet renames the transfer rows that name it; a name in use is refused; the details are saved',
    () async {
      await d.addWallet('Savings', 'savings', 0);
      final savings = (await d.select(d.wallets).get()).singleWhere((w) => w.name == 'Savings');
      expect((savings.type, savings.creditLimitMinor, savings.notes, savings.includeInNet), (null, null, null, true));
      await saveTransfer(d, fromId: 1, toId: savings.id, minor: 50000, at: DateTime(2026, 12, 5));
      await d.editWallet(
        savings.id,
        name: 'Emergency',
        icon: 'credit_card',
        openingMinor: -700, // what a card owed
        type: 'card',
        creditLimitMinor: 90000,
        notes: 'Joint account',
        includeInNet: false,
      );

      final rows = await d.watchTx().first;
      expect(rows.map((r) => (r.wallet.name, r.tx.counterparty)), [('Emergency', 'Cash'), ('Cash', 'Emergency')]);
      final edited = (await d.select(d.wallets).get()).singleWhere((w) => w.id == savings.id);
      expect(
        (edited.openingBalanceMinor, edited.type, edited.creditLimitMinor, edited.notes, edited.includeInNet),
        (-700, 'card', 90000, 'Joint account', false),
      );
      expect(await d.walletNameTaken('emergency'), isTrue); // ignoring case
      expect(await d.walletNameTaken('Emergency', exceptId: savings.id), isFalse); // itself doesn't count

      await (d.update(
        d.wallets,
      )..where((w) => w.id.equals(1))).write(const WalletsCompanion(openingBalanceMinor: Value(1234)));
      // No icon picked and no amount given: both stay as they were.
      await d.editWallet(
        1,
        name: 'Cash',
        icon: null,
        type: null,
        creditLimitMinor: null,
        notes: null,
        includeInNet: true,
      );
      final cash = (await d.select(d.wallets).get()).first;
      expect((cash.icon, cash.openingBalanceMinor), (null, 1234));
    },
  );

  test("a wallet's kind is the one picked for it, else its provider's; every provider has one", () {
    Wallet w(String? provider, [String? type]) =>
        Wallet(id: 0, name: '', provider: provider, openingBalanceMinor: 0, type: type, includeInNet: true);
    expect(
      [
        for (final p in ['cash', 'meezan', 'mashreq', 'jazzcash', 'nayapay', 'manual', null]) walletType(w(p)),
      ],
      [
        'cash', 'bank', 'bank', 'mobile', 'mobile', null, null, // a wallet the user or a sender made: nobody said
      ],
    );
    expect(walletType(w('meezan', 'savings')), 'savings'); // the one picked wins
    for (final p in providers) {
      expect(walletTypes.keys, contains(walletType(w(p.key))), reason: p.key);
    }
  });

  // The version-1 tables exactly as SQLite stored them, dumped from the last build before wallets had an icon.
  // Version 2 added wallets.icon; version 3 changed categories and budgets; version 4 added the wallet details.
  const v1Tables = [
    'CREATE TABLE "wallets" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "name" TEXT NOT NULL, "provider" TEXT NULL, "opening_balance_minor" INTEGER NOT NULL DEFAULT 0, "last_balance_minor" INTEGER NULL, "last_balance_at" INTEGER NULL)',
    'CREATE TABLE "categories" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "name" TEXT NOT NULL, "icon" TEXT NOT NULL, "exclude_from_totals" INTEGER NOT NULL DEFAULT 0 CHECK ("exclude_from_totals" IN (0, 1)))',
    'CREATE TABLE "transactions" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "wallet_id" INTEGER NOT NULL REFERENCES wallets (id), "direction" TEXT NOT NULL, "amount_minor" INTEGER NOT NULL, "counterparty" TEXT NULL, "category_id" INTEGER NOT NULL REFERENCES categories (id), "occurred_at" INTEGER NOT NULL, "source" TEXT NOT NULL, "source_ref" TEXT NULL, "raw_text" TEXT NULL, "note" TEXT NULL, UNIQUE ("source", "source_ref"))',
    'CREATE TABLE "review_items" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "source" TEXT NOT NULL, "source_ref" TEXT NOT NULL, "sender" TEXT NOT NULL, "body" TEXT NOT NULL, "received_at" INTEGER NOT NULL, UNIQUE ("source", "source_ref"))',
    'CREATE TABLE "merchant_categories" ("merchant" TEXT NOT NULL, "category_id" INTEGER NOT NULL REFERENCES categories (id), PRIMARY KEY ("merchant"))',
    'CREATE TABLE "budgets" ("category_id" INTEGER NOT NULL REFERENCES categories (id), "monthly_limit_minor" INTEGER NOT NULL, PRIMARY KEY ("category_id"))',
    'CREATE TABLE "settings" ("key" TEXT NOT NULL, "value" TEXT NOT NULL, PRIMARY KEY ("key"))',
    'CREATE TABLE "senders" ("address" TEXT NOT NULL, "wallet_id" INTEGER NULL REFERENCES wallets (id), PRIMARY KEY ("address"))',
  ];

  // The version-3 tables exactly as a new version-3 ledger stored them (dumped from the last build of version 3).
  const v3Tables = [
    'CREATE TABLE "wallets" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "name" TEXT NOT NULL, "provider" TEXT NULL, "opening_balance_minor" INTEGER NOT NULL DEFAULT 0, "last_balance_minor" INTEGER NULL, "last_balance_at" INTEGER NULL, "icon" TEXT NULL)',
    'CREATE TABLE "categories" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "name" TEXT NOT NULL, "icon" TEXT NOT NULL, "exclude_from_totals" INTEGER NOT NULL DEFAULT 0 CHECK ("exclude_from_totals" IN (0, 1)), "type" TEXT NOT NULL DEFAULT \'expense\')',
    'CREATE TABLE "transactions" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "wallet_id" INTEGER NOT NULL REFERENCES wallets (id), "direction" TEXT NOT NULL, "amount_minor" INTEGER NOT NULL, "counterparty" TEXT NULL, "category_id" INTEGER NOT NULL REFERENCES categories (id), "occurred_at" INTEGER NOT NULL, "source" TEXT NOT NULL, "source_ref" TEXT NULL, "raw_text" TEXT NULL, "note" TEXT NULL, UNIQUE ("source", "source_ref"))',
    'CREATE TABLE "review_items" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "source" TEXT NOT NULL, "source_ref" TEXT NOT NULL, "sender" TEXT NOT NULL, "body" TEXT NOT NULL, "received_at" INTEGER NOT NULL, UNIQUE ("source", "source_ref"))',
    'CREATE TABLE "merchant_categories" ("merchant" TEXT NOT NULL, "category_id" INTEGER NOT NULL REFERENCES categories (id), PRIMARY KEY ("merchant"))',
    'CREATE TABLE "budgets" ("category_id" INTEGER NOT NULL REFERENCES categories (id), "month" TEXT NOT NULL, "monthly_limit_minor" INTEGER NOT NULL, PRIMARY KEY ("category_id", "month"))',
    'CREATE TABLE "settings" ("key" TEXT NOT NULL, "value" TEXT NOT NULL, PRIMARY KEY ("key"))',
    'CREATE TABLE "senders" ("address" TEXT NOT NULL, "wallet_id" INTEGER NULL REFERENCES wallets (id), PRIMARY KEY ("address"))',
  ];

  // A version-3 ledger's rows: Cash, a bank whose message quoted a balance, a wallet of the user's own.
  const v3Rows = [
    "INSERT INTO categories (name, icon, type) VALUES ('Food', 'restaurant', 'expense'), ('Income', 'work', 'income')",
    "INSERT INTO wallets (name, provider, opening_balance_minor, last_balance_minor, icon) VALUES ('Cash', 'cash', 5000, NULL, NULL), "
        "('Meezan', 'meezan', 0, 777700, NULL), ('Savings', 'manual', 150000, NULL, 'savings')",
    "INSERT INTO transactions (wallet_id, direction, amount_minor, category_id, occurred_at, source) VALUES "
        "(1, 'debit', 250, 1, 1796000000, 'manual'), (3, 'credit', 900, 2, 1796000100, 'manual')",
    "INSERT INTO budgets (category_id, month, monthly_limit_minor) VALUES (1, '2026-12', 300000)",
    "INSERT INTO senders (address, wallet_id) VALUES ('8079', 2)",
    "INSERT INTO settings (key, value) VALUES ('lockOn', '0')",
  ];

  /// Each table's CREATE statement in [db], by name.
  Future<Map<String, String>> tables(AppDatabase db) async => {
    for (final r
        in await db
            .customSelect("SELECT name, sql FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
            .get())
      r.read<String>('name'): r.read<String>('sql'),
  };

  /// Every row of every table in [db], to compare two ledgers whole.
  Future<Map<String, List<Map<String, Object?>>>> rows(AppDatabase db) async => {
    for (final t in db.allTables)
      t.actualTableName: [
        for (final r in await db.customSelect('SELECT * FROM ${t.actualTableName} ORDER BY rowid').get()) r.data,
      ],
  };

  /// Opens a second ledger beside setUp's, made by running [statements] on an empty file.
  AppDatabase opened(List<String> statements) {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final old = AppDatabase(NativeDatabase.memory(setup: (raw) => statements.forEach(raw.execute)));
    addTearDown(old.close);
    return old;
  }

  Future<int> userVersion(AppDatabase db) =>
      db.customSelect('PRAGMA user_version').map((r) => r.read<int>('user_version')).getSingle();

  test(
    'a version-1 ledger upgrades through to the current version: its rows stay, wallets get an empty icon',
    () async {
      final old = opened([
        ...v1Tables,
        "INSERT INTO categories (name, icon) VALUES ('Other', 'category')",
        "INSERT INTO wallets (name, provider, opening_balance_minor, last_balance_minor) VALUES ('Cash', 'cash', 5000, NULL), ('Meezan', 'meezan', 0, 777700)",
        "INSERT INTO transactions (wallet_id, direction, amount_minor, category_id, occurred_at, source) VALUES (1, 'debit', 250, 1, 1796000000, 'manual')",
        "INSERT INTO settings (key, value) VALUES ('smsCursor', '1796000000000')",
        'PRAGMA user_version = 1',
      ]);

      expect(await userVersion(old), 6);
      expect(
        (await old.select(old.wallets).get()).map(
          (w) => (w.name, w.provider, w.openingBalanceMinor, w.lastBalanceMinor, w.icon),
        ),
        [('Cash', 'cash', 5000, null, null), ('Meezan', 'meezan', 0, 777700, null)],
      );
      expect((await old.select(old.transactions).get()).single.amountMinor, 250);
      expect((await old.select(old.settings).get()).single.value, '1796000000000');
      expect((await old.select(old.categories).get()).firstWhere((c) => c.name == 'Other').type, 'expense');
      // Cash still adds up (its 50.00 opening less the 2.50 debit) and Meezan still shows its quote.
      expect([for (final b in await old.watchBalances().first) b.balance], [4750, 777700]);

      await old.addWallet('Savings', 'savings', 0); // the new column works
      expect((await old.select(old.wallets).get()).last.icon, 'savings');
    },
  );

  test('a version-2 ledger upgrades to version 3: categories get a type, and each limit becomes this month\'s', () async {
    // Version 2 as a new install stored it: wallets.icon last, categories without a type, one budget row per category.
    final v2Tables = [
      for (final s in v1Tables)
        s.startsWith('CREATE TABLE "wallets"') ? '${s.substring(0, s.length - 1)}, "icon" TEXT NULL)' : s,
    ];
    // The tables version 3 left alone must read exactly as a new version-3 ledger stores them, or this fixture is wrong.
    final v3 = {for (final s in v3Tables) RegExp(r'CREATE TABLE "(\w+)"').firstMatch(s)![1]!: s};
    for (final s in v2Tables) {
      final name = RegExp(r'CREATE TABLE "(\w+)"').firstMatch(s)![1]!;
      if (name != 'categories' && name != 'budgets') expect(s, v3[name], reason: name);
    }

    final old = opened([
      ...v2Tables,
      "INSERT INTO categories (name, icon, exclude_from_totals) VALUES ('Food', 'restaurant', 0), ('Transfers', 'swap_horiz', 1), ('Income', 'work', 0), ('Other', 'category', 0), "
          "('Salary', 'work', 0), ('Gifts', 'category', 0), ('Rent', 'home', 0)",
      "INSERT INTO wallets (name, provider) VALUES ('Cash', 'cash')",
      // Food: spent; Salary: money in only; Gifts: both ways; Rent: nothing yet.
      "INSERT INTO transactions (wallet_id, direction, amount_minor, category_id, occurred_at, source) VALUES "
          "(1, 'debit', 250, 1, 1796000000, 'manual'), (1, 'credit', 900, 5, 1796000100, 'manual'), "
          "(1, 'credit', 100, 6, 1796000200, 'manual'), (1, 'debit', 300, 6, 1796000300, 'manual')",
      "INSERT INTO budgets (category_id, monthly_limit_minor) VALUES (1, 300000), (7, 5000000)",
      'PRAGMA user_version = 2',
    ]);

    expect(await userVersion(old), 6);
    final types = {for (final c in await old.select(old.categories).get()) c.name: c.type};
    expect(types.containsKey('Income'), isFalse); // Miscellaneous now (version 6)
    expect(
      {
        for (final n in ['Food', 'Transfers', 'Miscellaneous', 'Other', 'Salary', 'Gifts', 'Rent']) n: types[n],
      },
      {
        'Food': 'expense', 'Transfers': 'both', 'Miscellaneous': 'income', 'Other': 'expense',
        'Salary': 'income', // only ever took money in
        'Gifts': 'expense', // both ways, so the default
        'Rent': 'expense', // no history, so the default
      },
    );
    expect((await old.select(old.transactions).get()).length, 4);
    final thisMonth = DateTime(DateTime.now().year, DateTime.now().month);
    expect(
      [for (final b in await old.select(old.budgets).get()) (b.categoryId, b.month, b.monthlyLimitMinor)],
      [(1, monthKey(thisMonth), 300000), (7, monthKey(thisMonth), 5000000)],
    );
    // The limits are this month's only, and a limit for another month sits beside them.
    Future<Map<String, int?>> limits(DateTime month) async => {
      for (final r in await old.watchBudgetRows(month, DateTime(month.year, month.month + 1)).first)
        r.category.name: r.limit,
    };
    expect((await limits(thisMonth))['Food'], 300000);
    expect((await limits(DateTime(thisMonth.year, thisMonth.month - 1)))['Food'], isNull);
    await old.setBudget(1, DateTime(thisMonth.year, thisMonth.month - 1), 123400);
    expect((await old.select(old.budgets).get()).length, 3);
    expect((await limits(thisMonth))['Food'], 300000);
    expect((await old.customSelect('PRAGMA foreign_key_check').get()), isEmpty);

    // The phone's ledger is an upgraded one: its backup must restore into a new ledger as it is.
    final tmp = Directory.systemTemp.createTempSync('ledgr_upgraded');
    addTearDown(() => tmp.deleteSync(recursive: true));
    await backupTo(old, '${tmp.path}/b.ledgr', 'correct horse');
    await restoreBackup(d, '${tmp.path}/b.ledgr', 'correct horse');
    expect(await d.select(d.wallets).get(), await old.select(old.wallets).get());
    expect(await d.select(d.categories).get(), await old.select(old.categories).get());
    expect(await d.select(d.transactions).get(), await old.select(old.transactions).get());
    expect(await d.select(d.budgets).get(), await old.select(old.budgets).get());
  });

  test(
    'a version-3 ledger upgrades to version 4: its rows stay, and every wallet counts in the net with no details',
    () async {
      // The tables version 4 left alone must read exactly as a new version-4 ledger stores them, or this fixture is wrong.
      final fresh = await tables(d);
      for (final s in v3Tables) {
        final name = RegExp(r'CREATE TABLE "(\w+)"').firstMatch(s)![1]!;
        if (name != 'wallets') expect(s, fresh[name], reason: name);
      }

      final old = opened([...v3Tables, ...v3Rows, 'PRAGMA user_version = 3']);
      expect(await userVersion(old), 6);
      final wallets = await old.select(old.wallets).get();
      expect(
        [for (final w in wallets) (w.name, w.icon, w.type, w.creditLimitMinor, w.notes, w.includeInNet)],
        [
          ('Cash', null, null, null, null, true),
          ('Meezan', null, null, null, null, true),
          ('Savings', 'savings', null, null, null, true),
        ],
      );
      expect([for (final w in wallets) walletType(w)], ['cash', 'bank', null]);
      // Cash: 50.00 less 2.50; Meezan: its quote; Savings: 1,500.00 and 9.00 in.
      expect([for (final b in await old.watchBalances().first) b.balance], [4750, 777700, 150900]);
      expect((await old.select(old.budgets).get()).single.monthlyLimitMinor, 300000);
      expect(await old.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
      expect((await tables(old))['wallets'], fresh['wallets']); // the upgraded table is a new ledger's
    },
  );

  test(
    'from version 3: Income becomes Miscellaneous with its rows, and the income categories are added once',
    () async {
      final old = opened([
        ...v3Tables,
        ...v3Rows,
        "INSERT INTO categories (name, icon, type) VALUES ('gifts', 'card_giftcard', 'expense')", // the user's own
        'PRAGMA user_version = 3',
      ]);
      final cats = {for (final c in await old.select(old.categories).get()) c.name: (c.id, c.type, c.icon)};
      expect(cats['Miscellaneous'], (2, 'income', 'category')); // the old Income: same id, so its rows stay
      expect(cats.containsKey('Income'), isFalse);
      expect(cats['gifts'], (3, 'expense', 'card_giftcard')); // kept as theirs: no second Gifts
      expect(cats.containsKey('Gifts'), isFalse);
      expect((await old.select(old.transactions).get()).last.categoryId, 2);
      // the rest is a new ledger's, by name and type
      final fresh = {for (final c in await d.select(d.categories).get()) c.name: c.type};
      expect({for (final e in cats.entries) e.key: e.value.$2}..remove('gifts'), {...fresh}..remove('Gifts'));
      expect(fresh.containsKey('Income'), isFalse);
      await old.seedIncomeCategories(); // again: nothing changes
      expect((await old.select(old.categories).get()).length, cats.length);
    },
  );

  test("version 6: version 5's Other income becomes Miscellaneous, the same category", () async {
    final misc = await categoryId('Miscellaneous');
    await d.customStatement("UPDATE categories SET name = 'Other income' WHERE id = ?", [misc]); // as version 5 left it
    final before = (await d.select(d.categories).get()).length;
    await d.seedIncomeCategories();
    final after = await d.select(d.categories).get();
    expect(after.singleWhere((c) => c.name == 'Miscellaneous').id, misc);
    expect(after.where((c) => c.name == 'Other income'), isEmpty);
    expect(after.length, before);
  });

  test('a backup LEDGR 3 wrote restores into version 4 as that ledger upgraded in place', () async {
    final tmp = Directory.systemTemp.createTempSync('ledgr_v3_backup');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final path = '${tmp.path}/v3.ledgr';
    // What version 3's backupTo wrote: its tables and rows in a passphrase-keyed file, marked version 3.
    await d.customStatement('ATTACH DATABASE ? AS v3 KEY ?', [path, 'correct horse']);
    for (final s in [...v3Tables, ...v3Rows]) {
      await d.customStatement(s.replaceFirstMapped(RegExp(r'^(CREATE TABLE|INSERT INTO) '), (m) => '${m[1]} v3.'));
    }
    await d.customStatement('PRAGMA v3.user_version = 3');
    await d.customStatement('DETACH DATABASE v3');

    expect((await inspectBackup(d, path, 'correct horse')).wallets, 3);
    await restoreBackup(d, path, 'correct horse');
    final upgraded = opened([...v3Tables, ...v3Rows, 'PRAGMA user_version = 3']);
    expect(await rows(d), await rows(upgraded));
    expect((await rows(d))['wallets'], hasLength(3));
  });

  test('a user category is added, renamed and deleted; deleting moves its rows to Other and drops its budget; the built-in ones refuse', () async {
    await d.addCategory('Rent', 'home');
    final rent = (await d.select(d.categories).get()).firstWhere((c) => c.name == 'Rent');
    expect(await d.categoryNameTaken('rent'), isTrue); // ignoring case
    expect(await d.categoryNameTaken('Rent', exceptId: rent.id), isFalse); // itself doesn't count
    await d.editCategory(rent.id, 'Housing', 'home');
    expect(await d.categoryNameTaken('Rent'), isFalse);

    await add('debit', 100, 'Housing');
    await d
        .into(d.merchantCategories)
        .insert(MerchantCategoriesCompanion.insert(merchant: 'landlord', categoryId: rent.id));
    await d.setBudget(rent.id, _from, 5000000);
    await d.setBudget(rent.id, _to, 4000000); // a limit for another month goes too
    await d.deleteCategory(rent.id);

    final other = await categoryId('Other');
    expect((await d.select(d.transactions).get()).single.categoryId, other);
    expect((await d.select(d.merchantCategories).get()).single.categoryId, other);
    expect(await d.select(d.budgets).get(), isEmpty);
    expect((await d.select(d.categories).get()).any((c) => c.name == 'Housing'), isFalse);

    final food = await categoryId('Food');
    await expectLater(d.deleteCategory(food), throwsStateError);
    await expectLater(d.editCategory(food, 'Dining', 'restaurant'), throwsStateError);
    expect(await d.categoryNameTaken('Food'), isTrue);
  });

  test('category totals split what went out from what came in', () async {
    await add('debit', 1000, 'Food');
    await add('debit', 500, 'Food');
    await add('credit', 200, 'Food');
    await add('debit', 700, 'Bills', at: DateTime(2026, 11, 30)); // last month
    final totals = {
      for (final t in await d.watchCategoryTotals(_from, _to).first) t.category.name: (t.spent, t.received),
    };
    expect(totals['Food'], (1500, 200));
    expect(totals['Bills'], (0, 0));
    expect(totals, hasLength(15)); // every category is listed, used or not
  });

  test('a budget is set, replaced and cleared for one month; its row shows that month\'s spending and skips Transfers and Income', () async {
    await add('debit', 1000, 'Food');
    await add('debit', 500, 'Food');
    await add('credit', 200, 'Food'); // money in is not spending
    await add('debit', 700, 'Bills', at: DateTime(2026, 11, 30)); // last month
    await add('debit', 9000, 'Transfers');
    await d.addCategory('Bonus', 'work', type: 'income'); // an income category of the user's own gets no limit either
    Future<Map<String, (int?, int)>> rows([DateTime? from]) async => {
      for (final r
          in await d.watchBudgetRows(from ?? _from, DateTime((from ?? _from).year, (from ?? _from).month + 1)).first)
        r.category.name: (r.limit, r.spent),
    };

    expect((await rows()).keys, ['Food', 'Transport', 'Bills', 'Shopping', 'Mobile', 'Other']);
    final food = await categoryId('Food');
    await d.setBudget(food, _from, 300000);
    await d.setBudget(food, DateTime(2026, 12, 20), 400000); // any day in the month: it replaces the first
    expect(await rows(), containsPair('Food', (400000, 1500)));
    expect(await rows(), containsPair('Bills', (null, 0)));
    expect(await rows(DateTime(2026, 11)), containsPair('Food', (null, 0))); // November has no limits
    expect(await rows(DateTime(2026, 11)), containsPair('Bills', (null, 700)));

    await d.setBudget(food, DateTime(2026, 11), 250000);
    expect(await rows(DateTime(2026, 11)), containsPair('Food', (250000, 0)));
    expect(await rows(), containsPair('Food', (400000, 1500))); // December's is not touched

    await d.clearBudget(food, _from);
    expect(await rows(), containsPair('Food', (null, 1500)));
    expect(await rows(DateTime(2026, 11)), containsPair('Food', (250000, 0))); // November's stays
  });

  test('deleting an income category files its money in under Income and its money out under Other', () async {
    await d.addCategory('Bonus', 'work', type: 'income');
    final salary = await categoryId('Bonus');
    Future<void> into(String direction, int minor) => d
        .into(d.transactions)
        .insert(
          TransactionsCompanion.insert(
            walletId: 1,
            direction: direction,
            amountMinor: minor,
            categoryId: salary,
            occurredAt: DateTime(2026, 12, 5),
            source: 'manual',
          ),
        );
    await into('credit', 900);
    await into('debit', 40); // a reversal, say
    await d
        .into(d.merchantCategories)
        .insert(MerchantCategoriesCompanion.insert(merchant: 'acme ltd', categoryId: salary));
    await d.deleteCategory(salary);

    final rows = await d.select(d.transactions).get();
    expect(
      {for (final t in rows) t.direction: t.categoryId},
      {'credit': await categoryId('Miscellaneous'), 'debit': await categoryId('Other')},
    );
    expect(
      (await d.select(d.merchantCategories).get()).single.categoryId,
      await categoryId('Miscellaneous'),
    ); // an income category's merchants
  });

  test('learned merchants are listed with their category and can be forgotten', () async {
    await d
        .into(d.merchantCategories)
        .insert(MerchantCategoriesCompanion.insert(merchant: 'careem', categoryId: await categoryId('Transport')));
    expect([for (final l in await d.watchLearned().first) (l.merchant, l.category.name)], [('careem', 'Transport')]);
    await d.forgetMerchant('careem');
    expect(await d.watchLearned().first, isEmpty);
  });

  test('the monthly series runs oldest first, keeps empty months and leaves out transfers and other months', () async {
    await add('debit', 100, 'Food', at: DateTime(2026, 9, 30, 23, 59)); // before the window
    await add('debit', 200, 'Food', at: DateTime(2026, 10)); // the window's first instant
    await add('credit', 900, 'Miscellaneous', at: DateTime(2026, 12, 6));
    await add('debit', 50, 'Food', at: DateTime(2026, 12, 6));
    await add('debit', 30000, 'Transfers', at: DateTime(2026, 12, 6));
    final series = await d.watchMonthly(DateTime(2026, 12, 15), 3).first;
    expect(
      [for (final m in series) (m.month, m.expense, m.income)],
      [(DateTime(2026, 10), 200, 0), (DateTime(2026, 11), 0, 0), (DateTime(2026, 12), 50, 900)],
    );
    final overNewYear = await d.watchMonthly(DateTime(2027, 1), 3).first;
    expect([for (final m in overNewYear) m.month], [DateTime(2026, 11), DateTime(2026, 12), DateTime(2027)]);
  });
}
