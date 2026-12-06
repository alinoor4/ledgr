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
  TextColumn get source => text()(); // sms | notif | email | screen | manual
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

@DriftDatabase(
  tables: [Wallets, Categories, Transactions, ReviewItems, MerchantCategories, Budgets, Settings, Senders],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? LazyDatabase(_open));

  // Stays 1 until the first release build (plan Section 3): change the schema and reinstall.
  @override
  int get schemaVersion => 1;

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
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );

  // Every stream below re-fires when a table it reads changes. For customSelect that only works
  // because readsFrom names the tables, so keep it in step with the SQL.

  /// Newest first, with each row's category and wallet; [walletId] and the range [from, to) are optional.
  Stream<List<TxRow>> watchTx({int? walletId, DateTime? from, DateTime? to}) {
    final q = select(transactions).join([
      innerJoin(categories, categories.id.equalsExp(transactions.categoryId)),
      innerJoin(wallets, wallets.id.equalsExp(transactions.walletId)),
    ])..orderBy([OrderingTerm.desc(transactions.occurredAt), OrderingTerm.desc(transactions.id)]);
    if (walletId != null) q.where(transactions.walletId.equals(walletId));
    if (from != null) q.where(transactions.occurredAt.isBiggerOrEqualValue(from));
    if (to != null) q.where(transactions.occurredAt.isSmallerThanValue(to));
    return q.watch().map(
      (rows) => [for (final r in rows) TxRow(r.readTable(transactions), r.readTable(categories), r.readTable(wallets))],
    );
  }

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

  /// Opening balance plus credits minus debits. Transfers count here: they do move money.
  Stream<List<({Wallet wallet, int balance})>> watchBalances() =>
      customSelect(
        '''SELECT w.*, w.opening_balance_minor + COALESCE((
             SELECT SUM(CASE t.direction WHEN 'credit' THEN t.amount_minor ELSE -t.amount_minor END)
             FROM transactions t WHERE t.wallet_id = w.id), 0) AS balance
           FROM wallets w ORDER BY w.id''',
        readsFrom: {wallets, transactions},
      ).watch().map(
        (rows) => [for (final r in rows) (wallet: wallets.map(r.data), balance: r.read<int>('balance'))],
      );

  /// Spending per category in [from, to), biggest first, without Transfers.
  Stream<List<({Category category, int total})>> watchSpend(DateTime from, DateTime to) =>
      customSelect(
        '''SELECT c.*, SUM(t.amount_minor) AS total
           FROM transactions t JOIN categories c ON c.id = t.category_id
           WHERE t.direction = 'debit' AND c.exclude_from_totals = 0
             AND t.occurred_at >= ? AND t.occurred_at < ?
           GROUP BY c.id ORDER BY total DESC''',
        variables: [Variable.withDateTime(from), Variable.withDateTime(to)],
        readsFrom: {transactions, categories},
      ).watch().map(
        (rows) => [for (final r in rows) (category: categories.map(r.data), total: r.read<int>('total'))],
      );

  Stream<List<({Category category, int limit})>> watchBudgets() =>
      select(budgets)
          .join([innerJoin(categories, categories.id.equalsExp(budgets.categoryId))])
          .watch()
          .map(
            (rows) => [
              for (final r in rows) (category: r.readTable(categories), limit: r.readTable(budgets).monthlyLimitMinor),
            ],
          );

  Stream<List<ReviewItem>> watchReview() => select(reviewItems).watch();
}

/// The one database. It opens on first use, so a failure (missing key, no SQLCipher) reaches the
/// screens as a stream error.
final db = AppDatabase();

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
