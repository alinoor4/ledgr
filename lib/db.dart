import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'db.g.dart';

// The schema of plan Section 3. Money is int paisa; times are stored as epoch seconds and shown local.

class Wallets extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get provider => text().nullable()();
  IntColumn get openingBalanceMinor => integer().withDefault(const Constant(0))();
  IntColumn get lastBalanceMinor => integer().nullable()();
  DateTimeColumn get lastBalanceAt => dateTime().nullable()();
  TextColumn get icon => text().nullable()(); // a key of walletStyles (schema v2); null: the plain wallet in its provider's colour
}

class Categories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get icon => text()(); // a key of categoryStyles, not an icon code point
  BoolColumn get excludeFromTotals => boolean().withDefault(const Constant(false))();
}

@DataClassName('Tx')
class Transactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get walletId => integer().references(Wallets, #id)();
  TextColumn get direction => text()(); // 'debit' | 'credit'
  IntColumn get amountMinor => integer()();
  TextColumn get counterparty => text().nullable()();
  IntColumn get categoryId => integer().references(Categories, #id)();
  DateTimeColumn get occurredAt => dateTime()();
  TextColumn get source => text()(); // sms | notif | email | screen | manual | transfer (a leg LEDGR links: sync.dart)
  TextColumn get sourceRef => text().nullable()();
  TextColumn get rawText => text().nullable()();
  TextColumn get note => text().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {source, sourceRef},
  ];
}

class ReviewItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get source => text()();
  TextColumn get sourceRef => text()();
  TextColumn get sender => text()();
  TextColumn get body => text()();
  DateTimeColumn get receivedAt => dateTime()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {source, sourceRef},
  ];
}

class MerchantCategories extends Table {
  TextColumn get merchant => text()();
  IntColumn get categoryId => integer().references(Categories, #id)();

  @override
  Set<Column> get primaryKey => {merchant};
}

class Budgets extends Table {
  IntColumn get categoryId => integer().references(Categories, #id)();
  IntColumn get monthlyLimitMinor => integer()();

  @override
  Set<Column> get primaryKey => {categoryId};
}

class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

const _lockKey = 'lockOn'; // '1' or '0'; the SMS cursor's key is in sync.dart

/// The user's answer to the first-time sender prompt (M2). A null walletId means Ignore.
class Senders extends Table {
  TextColumn get address => text()();
  IntColumn get walletId => integer().nullable().references(Wallets, #id)();

  @override
  Set<Column> get primaryKey => {address};
}

/// A transaction with the rows its tile shows.
class TxRow {
  const TxRow(this.tx, this.category, this.wallet);
  final Tx tx;
  final Category category;
  final Wallet wallet;
}

// name, icon key, excludeFromTotals
const _seedCategories = [
  ('Food', 'restaurant', false),
  ('Transport', 'directions_car', false),
  ('Bills', 'receipt_long', false),
  ('Shopping', 'shopping_bag', false),
  ('Mobile', 'smartphone', false),
  ('Transfers', 'swap_horiz', true),
  ('Income', 'work', false),
  ('Other', 'category', false),
];

/// One of the eight seeded categories. The categoriser and the add form find Other, Income and the
/// rest by name, so these are never renamed or deleted; the user's own categories are free to be.
bool isSeededCategory(Category c) => _seedCategories.any((s) => s.$1 == c.name);

/// `wallets.provider` of a wallet the user adds themselves. No parser provider has this key.
const manualProvider = 'manual';

/// Whether [w] is a book LEDGR keeps itself (Cash, and the wallets the user adds): no message describes it, so its
/// balance is its initial amount plus its own credits minus its debits. Any other wallet shows what a message quoted.
bool addsUpOwnEntries(Wallet w) => w.provider == 'cash' || w.provider == manualProvider;

/// Whether [w] may be deleted: not Cash, and not a wallet a message provider fills (its next message would make it
/// again, and the history that was read could not be read a second time).
bool canDeleteWallet(Wallet w) => w.provider == null || w.provider == manualProvider;

@DriftDatabase(
  tables: [Wallets, Categories, Transactions, ReviewItems, MerchantCategories, Budgets, Settings, Senders],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? LazyDatabase(_open));

  // The ledger on the phone is real, so every change from here on is a migration, never a reinstall (plan M6).
  // 2: wallets.icon.
  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await batch((b) {
        b.insertAll(categories, [
          for (final (name, icon, excluded) in _seedCategories)
            CategoriesCompanion.insert(name: name, icon: icon, excludeFromTotals: Value(excluded)),
        ]);
        b.insert(wallets, WalletsCompanion.insert(name: 'Cash', provider: const Value('cash')));
      });
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) await m.addColumn(wallets, wallets.icon);
    },
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );

  // Every stream below re-fires when a table it reads changes. For customSelect that only works
  // because readsFrom names the tables, so keep it in step with the SQL.

  /// Newest first, with each row's category and wallet; [walletId] and the range [from, to) are optional.
  Stream<List<TxRow>> watchTx({int? walletId, DateTime? from, DateTime? to}) =>
      _txQuery(walletId, from, to).watch().map(_txRows);

  /// What watchTx shows, read once: usable inside a transaction, where a stream would wait for it to end.
  Future<List<TxRow>> getTx({int? walletId, DateTime? from, DateTime? to}) =>
      _txQuery(walletId, from, to).get().then(_txRows);

  JoinedSelectStatement _txQuery(int? walletId, DateTime? from, DateTime? to) {
    final q = select(transactions).join([
      innerJoin(categories, categories.id.equalsExp(transactions.categoryId)),
      innerJoin(wallets, wallets.id.equalsExp(transactions.walletId)),
    ])..orderBy([OrderingTerm.desc(transactions.occurredAt), OrderingTerm.desc(transactions.id)]);
    if (walletId != null) q.where(transactions.walletId.equals(walletId));
    if (from != null) q.where(transactions.occurredAt.isBiggerOrEqualValue(from));
    if (to != null) q.where(transactions.occurredAt.isSmallerThanValue(to));
    return q;
  }

  List<TxRow> _txRows(List<TypedResult> rows) => [
    for (final r in rows) TxRow(r.readTable(transactions), r.readTable(categories), r.readTable(wallets)),
  ];

  /// Expense and income in [from, to), leaving out categories flagged excludeFromTotals (Transfers).
  Stream<({int expense, int income})> watchTotals(DateTime from, DateTime to) =>
      customSelect(
        '''SELECT t.direction AS d, SUM(t.amount_minor) AS s
           FROM transactions t JOIN categories c ON c.id = t.category_id
           WHERE t.occurred_at >= ? AND t.occurred_at < ? AND c.exclude_from_totals = 0
           GROUP BY t.direction''',
        variables: [Variable.withDateTime(from), Variable.withDateTime(to)],
        readsFrom: {transactions, categories},
      ).watch().map((rows) {
        final sums = {for (final r in rows) r.read<String>('d'): r.read<int>('s')};
        return (expense: sums['debit'] ?? 0, income: sums['credit'] ?? 0);
      });

  /// What the wallet's latest message quoted as its balance (see lastBalanceAt for how old that is).
  /// Cash and the wallets the user adds (addsUpOwnEntries), which no message describes, are their opening
  /// balance plus credits minus debits; transfers count there, they do move money. Any other wallet has none
  /// until a message quotes one: its imported history is only part of the account, so adding that up would
  /// show a wrong figure.
  Stream<List<({Wallet wallet, int? balance})>> watchBalances() =>
      customSelect(
        '''SELECT w.*, CASE
             WHEN w.last_balance_minor IS NOT NULL THEN w.last_balance_minor
             WHEN w.provider IN ('cash', '$manualProvider') THEN w.opening_balance_minor + COALESCE((
               SELECT SUM(CASE t.direction WHEN 'credit' THEN t.amount_minor ELSE -t.amount_minor END)
               FROM transactions t WHERE t.wallet_id = w.id), 0)
           END AS balance
           FROM wallets w ORDER BY w.id''',
        readsFrom: {wallets, transactions},
      ).watch().map(
        (rows) => [for (final r in rows) (wallet: wallets.map(r.data), balance: r.readNullable<int>('balance'))],
      );

  /// Whether another wallet already has [name], ignoring case: a transfer names the other wallet, so two with one
  /// name would read as one.
  Future<bool> walletNameTaken(String name, {int? exceptId}) async =>
      (await select(wallets).get()).any((w) => w.id != exceptId && w.name.toLowerCase() == name.toLowerCase());

  /// A wallet the user keeps by hand. [openingMinor] is what was in it before the first entry: it is part of the
  /// balance and of no month's expense or income.
  Future<void> addWallet(String name, String icon, int openingMinor) => into(wallets).insert(
    WalletsCompanion.insert(
      name: name,
      provider: const Value(manualProvider),
      icon: Value(icon),
      openingBalanceMinor: Value(openingMinor),
    ),
  );

  /// Renames a wallet and changes its icon (null: none, the plain wallet in its provider's colour), and its initial
  /// amount when [openingMinor] is given. The rows LEDGR added for a transfer are named after the other wallet, so
  /// they follow the new name.
  Future<void> editWallet(int id, {required String name, required String? icon, int? openingMinor}) =>
      transaction(() async {
        final old = await (select(wallets)..where((w) => w.id.equals(id))).getSingle();
        await (update(wallets)..where((w) => w.id.equals(id))).write(
          WalletsCompanion(
            name: Value(name),
            icon: Value(icon),
            openingBalanceMinor: openingMinor == null ? const Value.absent() : Value(openingMinor),
          ),
        );
        if (old.name != name) {
          await (update(transactions)..where((t) => t.source.equals('transfer') & t.counterparty.equals(old.name)))
              .write(TransactionsCompanion(counterparty: Value(name)));
        }
      });

  /// The categories a limit makes sense for (not Transfers, not Income), each with its monthly limit (null
  /// if it has none) and what went out of it in [from, to).
  Stream<List<({Category category, int? limit, int spent})>> watchBudgetRows(DateTime from, DateTime to) =>
      customSelect(
        '''SELECT c.*, b.monthly_limit_minor AS lim,
             COALESCE(SUM(CASE WHEN t.direction = 'debit' THEN t.amount_minor END), 0) AS spent
           FROM categories c
           LEFT JOIN budgets b ON b.category_id = c.id
           LEFT JOIN transactions t ON t.category_id = c.id AND t.occurred_at >= ? AND t.occurred_at < ?
           WHERE c.exclude_from_totals = 0 AND c.name <> 'Income'
           GROUP BY c.id ORDER BY c.id''',
        variables: [Variable.withDateTime(from), Variable.withDateTime(to)],
        readsFrom: {categories, budgets, transactions},
      ).watch().map(
        (rows) => [
          for (final r in rows)
            (category: categories.map(r.data), limit: r.readNullable<int>('lim'), spent: r.read<int>('spent')),
        ],
      );

  Stream<List<ReviewItem>> watchReview() => select(reviewItems).watch();

  /// Whether the app lock is on: off until the user turns it on in Preferences (no row means off).
  Stream<bool> watchLockOn() =>
      (select(settings)..where((s) => s.key.equals(_lockKey))).watchSingleOrNull().map((s) => s?.value == '1');

  Future<void> setLockOn(bool on) =>
      into(settings).insertOnConflictUpdate(SettingsCompanion.insert(key: _lockKey, value: on ? '1' : '0'));

  /// Sets the monthly limit of a category, or replaces it.
  Future<void> setBudget(int categoryId, int limitMinor) => into(
    budgets,
  ).insertOnConflictUpdate(BudgetsCompanion.insert(categoryId: Value(categoryId), monthlyLimitMinor: limitMinor));

  Future<void> clearBudget(int categoryId) => (delete(budgets)..where((b) => b.categoryId.equals(categoryId))).go();

  /// Every category with what went out of it and into it in [from, to), for the Categories tab.
  Stream<List<({Category category, int spent, int received})>> watchCategoryTotals(DateTime from, DateTime to) =>
      customSelect(
        '''SELECT c.*,
             COALESCE(SUM(CASE WHEN t.direction = 'debit' THEN t.amount_minor END), 0) AS spent,
             COALESCE(SUM(CASE WHEN t.direction = 'credit' THEN t.amount_minor END), 0) AS received
           FROM categories c
           LEFT JOIN transactions t ON t.category_id = c.id AND t.occurred_at >= ? AND t.occurred_at < ?
           GROUP BY c.id ORDER BY c.id''',
        variables: [Variable.withDateTime(from), Variable.withDateTime(to)],
        readsFrom: {categories, transactions},
      ).watch().map(
        (rows) => [
          for (final r in rows)
            (category: categories.map(r.data), spent: r.read<int>('spent'), received: r.read<int>('received')),
        ],
      );

  /// Whether another category already has [name], ignoring case. Names stay unique because the
  /// categoriser and the add form look a category up by name.
  Future<bool> categoryNameTaken(String name, {int? exceptId}) async =>
      (await select(categories).get()).any((c) => c.id != exceptId && c.name.toLowerCase() == name.toLowerCase());

  Future<void> addCategory(String name, String icon) =>
      into(categories).insert(CategoriesCompanion.insert(name: name, icon: icon));

  /// Renames one of the user's own categories and changes its icon.
  Future<void> editCategory(int id, String name, String icon) async {
    await _ownCategory(id);
    await (update(categories)..where((c) => c.id.equals(id))).write(
      CategoriesCompanion(name: Value(name), icon: Value(icon)),
    );
  }

  /// Deletes one of the user's own categories. Its transactions and learned merchants move to Other. Its
  /// budget is dropped rather than moved: Other may have one already, and a budget is one row per category.
  Future<void> deleteCategory(int id) => transaction(() async {
    await _ownCategory(id);
    final other = await (select(categories)..where((c) => c.name.equals('Other'))).getSingle();
    await (update(transactions)..where((t) => t.categoryId.equals(id))).write(
      TransactionsCompanion(categoryId: Value(other.id)),
    );
    await (update(merchantCategories)..where((m) => m.categoryId.equals(id))).write(
      MerchantCategoriesCompanion(categoryId: Value(other.id)),
    );
    await (delete(budgets)..where((b) => b.categoryId.equals(id))).go();
    await (delete(categories)..where((c) => c.id.equals(id))).go();
  });

  Future<void> _ownCategory(int id) async {
    final c = await (select(categories)..where((c) => c.id.equals(id))).getSingle();
    if (isSeededCategory(c)) throw StateError('"${c.name}" is a built-in category');
  }

  /// The merchants whose category the user fixed with "always use this category".
  Stream<List<({String merchant, Category category})>> watchLearned() =>
      select(merchantCategories)
          .join([innerJoin(categories, categories.id.equalsExp(merchantCategories.categoryId))])
          .watch()
          .map(
            (rows) => [
              for (final r in rows)
                (merchant: r.readTable(merchantCategories).merchant, category: r.readTable(categories)),
            ],
          );

  Future<void> forgetMerchant(String merchant) =>
      (delete(merchantCategories)..where((m) => m.merchant.equals(merchant))).go();

  /// Expense and income of each of the [count] months up to and including the one that contains
  /// [last], oldest first, without Transfers. The months are cut here in Dart, as monthRange does,
  /// and not with SQLite's 'localtime', so they can't disagree with the Records strip.
  Stream<List<({DateTime month, int expense, int income})>> watchMonthly(DateTime last, int count) {
    final first = DateTime(last.year, last.month - count + 1);
    final q = select(transactions).join([innerJoin(categories, categories.id.equalsExp(transactions.categoryId))])
      ..where(
        categories.excludeFromTotals.equals(false) &
            transactions.occurredAt.isBiggerOrEqualValue(first) &
            transactions.occurredAt.isSmallerThanValue(DateTime(last.year, last.month + 1)),
      );
    return q.watch().map((rows) {
      final months = [for (var i = 0; i < count; i++) DateTime(first.year, first.month + i)];
      final expense = {for (final m in months) m: 0};
      final income = {for (final m in months) m: 0};
      for (final r in rows) {
        final t = r.readTable(transactions);
        final bucket = t.direction == 'debit' ? expense : income;
        final m = DateTime(t.occurredAt.year, t.occurredAt.month);
        bucket[m] = bucket[m]! + t.amountMinor;
      }
      return [for (final m in months) (month: m, expense: expense[m]!, income: income[m]!)];
    });
  }
}

/// The one database. It opens on first use, so a failure (missing key, no SQLCipher) reaches the
/// screens as a stream error. Not final only so a widget test can swap in an in-memory one.
AppDatabase db = AppDatabase();

const _name = 'ledgr'; // drift_flutter keeps it as ledgr.sqlite in the app's documents folder

Future<QueryExecutor> _open() async => driftDatabase(name: _name, native: _options(await _key()));

// setup runs inside drift's background isolate, which has no platform channels, so the closure
// must capture nothing but the key string.
DriftNativeOptions _options(String key) => DriftNativeOptions(
  setup: (db) {
    // Plain SQLite ignores PRAGMA key without an error: check before trusting it.
    if (db.select('PRAGMA cipher_version').isEmpty) {
      throw StateError('SQLCipher is not linked in this build, so LEDGR will not open an unencrypted ledger.');
    }
    db.execute('PRAGMA key = "x\'$key\'"'); // a raw 256-bit key: skips the slow passphrase derivation
  },
);

/// The database key lives in the Android Keystore through flutter_secure_storage. It is created once.
Future<String> _key() async {
  const store = FlutterSecureStorage();
  final saved = await store.read(key: 'db_key');
  if (saved != null) return saved;
  // A fresh key over an old file would lock the user out of that data for good: stop instead.
  final dir = await getApplicationDocumentsDirectory();
  if (File(p.join(dir.path, '$_name.sqlite')).existsSync()) {
    throw StateError(
      "The ledger file exists but its encryption key is gone, so it can't be opened. "
      'Uninstall LEDGR to start over (the old data is lost).',
    );
  }
  final rnd = Random.secure();
  final key = [for (var i = 0; i < 32; i++) rnd.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  await store.write(key: 'db_key', value: key);
  return key;
}
