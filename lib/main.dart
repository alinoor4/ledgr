import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import 'backup.dart';
import 'db.dart';
import 'export.dart';
import 'money.dart';
import 'screens/about.dart';
import 'screens/analysis.dart';
import 'screens/budgets.dart';
import 'screens/categories.dart';
import 'screens/edit.dart';
import 'screens/lock.dart';
import 'screens/preferences.dart';
import 'screens/records.dart';
import 'screens/search.dart';
import 'screens/setup.dart';
import 'screens/sync.dart';
import 'screens/wallets.dart';
import 'sync.dart' show scheduleReminder, takeShare, whenQueued;
import 'theme/app_colors.dart';
import 'theme/app_theme.dart';
import 'widgets.dart';

void main() => runApp(const LedgrApp());

/// A group's small grey title in the drawer, as MyMoney's Management and Application.
Widget _group(String title) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
  child: Text(title, style: mutedStyle),
);

/// The app, with the settings that change all of it applied. They live in the ledger, so a restore or a reset applies
/// them too.
class LedgrApp extends StatefulWidget {
  const LedgrApp({super.key});

  @override
  State<LedgrApp> createState() => _LedgrAppState();
}

class _LedgrAppState extends State<LedgrApp> with WidgetsBindingObserver {
  StreamSubscription<Prefs>? _setting;
  Prefs? _prefs; // null until the ledger is read

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _setting = db.watchPrefs().listen(_apply, onError: (_) {}); // a ledger that can't open is reported by the screens
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _setting?.cancel();
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    if (_prefs != null) _apply(_prefs!); // "System default" follows the phone
  }

  void _apply(Prefs p) {
    // Android's alarm is told of a change, and armed again at every launch (a force-stop drops it).
    if (p.reminder != (_prefs?.reminder ?? false)) scheduleReminder(p.reminder);
    _prefs = p;
    showDecimals = p.decimals;
    AppColors.light = switch (p.theme) {
      'light' => true,
      'system' => WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.light,
      _ => false,
    };
    // Screens read these as globals, so every widget builds again. Their state stays: the user is in Preferences.
    void redraw(Element e) {
      e.markNeedsBuild();
      e.visitChildren(redraw);
    }

    redraw(context as Element);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LEDGR',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.theme,
    builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
      // For the screens without an app bar (the lock, first run): status icons that show on the theme's background.
      value: SystemUiOverlayStyle(statusBarIconBrightness: AppColors.light ? Brightness.dark : Brightness.light),
      child: LockGate(child: child!), // above the Navigator, so it covers every screen
    ),
    home: const FirstRun(child: Home()),
  );
}

/// The five tabs, with Sync in the side drawer. IndexedStack keeps each tab alive, so a tab keeps its
/// place when you switch. Pulling down on any of them runs the sync. Text shared to LEDGR from another
/// app (an emailed receipt) opens the add form with it.
class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  int _tab = 0;
  final _lockOn = db.watchLockOn(); // opened once: a new stream on every rebuild would restart the StreamBuilder
  Timer? _queued;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _openShared(); // LEDGR was started by a share
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync()); // runSync wants the finished tree
    whenQueued(() {
      _queued?.cancel();
      _queued = Timer(const Duration(seconds: 1), _sync); // a burst of notifications is one sync
    });
  }

  @override
  void dispose() {
    whenQueued(null);
    _queued?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _openShared(); // a share into the running app brings it forward
      _sync();
    }
  }

  /// The quiet sync: when LEDGR opens or comes back, and when the notification listener queues something. It reads
  /// SMS and imports the queued notifications, so Records is current without a pull-down.
  void _sync() {
    if (mounted) runSync(context, quiet: true);
  }

  /// The form opens under the lock screen if LEDGR is locked, and is there once it is unlocked.
  Future<void> _openShared() async {
    final shared = await takeShare();
    if (shared == null || !mounted) return;
    await openFromText(context, shared.text, subject: shared.subject, receipt: true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('LEDGR', style: AppTheme.heading.copyWith(letterSpacing: 2)),
      actions: [
        IconButton(
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchScreen())),
          icon: const Icon(Icons.search),
          tooltip: 'Search records',
        ),
        StreamBuilder<bool>(
          stream: _lockOn,
          initialData: false, // no lock button until the setting says there is a lock
          builder: (context, on) => on.data == true
              ? IconButton(
                  onPressed: () => LockGate.lock(context),
                  icon: const Icon(Icons.lock_outline),
                  tooltip: 'Lock now',
                )
              : const SizedBox.shrink(),
        ),
      ],
    ),
    drawer: Drawer(
      child: SafeArea(
        child: ListView(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
              child: Text('LEDGR', style: AppTheme.heading.copyWith(letterSpacing: 2)),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Preferences'),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(context, MaterialPageRoute(builder: (_) => const PreferencesScreen()));
              },
            ),
            ListTile(
              leading: const Icon(Icons.sync),
              title: const Text('Sync'),
              onTap: () {
                Navigator.pop(context); // close the drawer, then open the screen
                Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen()));
              },
            ),
            _group('Management'),
            ListTile(
              leading: const Icon(Icons.ios_share),
              title: const Text('Export CSV'),
              onTap: () {
                Navigator.pop(context);
                askExportCsv(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.settings_backup_restore),
              title: const Text('Backup & Restore'),
              onTap: () async {
                Navigator.pop(context);
                await askBackupRestore(context);
                _sync(); // what arrived meanwhile, and after a restore the texts newer than the backup
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_forever_outlined),
              title: const Text('Delete & Reset'),
              onTap: () async {
                Navigator.pop(context);
                if (await askReset(context)) _sync(); // asks "Import the last 6 months?" again
              },
            ),
            _group('Application'),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('About'),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(context, MaterialPageRoute(builder: (_) => const AboutScreen()));
              },
            ),
          ],
        ),
      ),
    ),
    body: RefreshIndicator(
      onRefresh: () => runSync(context),
      child: IndexedStack(
        index: _tab,
        children: [
          const RecordsScreen(),
          const AnalysisScreen(),
          const BudgetsScreen(),
          const WalletsScreen(),
          const CategoriesScreen(),
        ],
      ),
    ),
    floatingActionButton: switch (_tab) {
      0 => FloatingActionButton(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EditScreen())),
        tooltip: 'Add transaction',
        child: const Icon(Icons.add),
      ),
      4 => FloatingActionButton(
        onPressed: () => showCategoryDialog(context),
        tooltip: 'Add category',
        child: const Icon(Icons.add),
      ),
      _ => null,
    },
    bottomNavigationBar: NavigationBar(
      selectedIndex: _tab,
      onDestinationSelected: (i) => setState(() => _tab = i),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.list_alt_outlined),
          selectedIcon: Icon(Icons.list_alt),
          label: 'Records',
        ),
        NavigationDestination(
          icon: Icon(Icons.pie_chart_outline),
          selectedIcon: Icon(Icons.pie_chart),
          label: 'Analysis',
        ),
        NavigationDestination(
          icon: Icon(Icons.calculate_outlined),
          selectedIcon: Icon(Icons.calculate),
          label: 'Budgets',
        ),
        NavigationDestination(
          icon: Icon(Icons.account_balance_wallet_outlined),
          selectedIcon: Icon(Icons.account_balance_wallet),
          label: 'Wallets',
        ),
        NavigationDestination(
          icon: Icon(Icons.category_outlined),
          selectedIcon: Icon(Icons.category),
          label: 'Categories',
        ),
      ],
    ),
  );
}
