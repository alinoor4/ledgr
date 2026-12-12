import 'dart:async';

import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle, rootBundle;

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

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Plus Jakarta Sans'], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  // The saved look before the first frame, so a light theme doesn't start dark. A ledger that is slow or can't open
  // doesn't hold the start: LedgrApp applies the settings when they come, and the screens report the error.
  try {
    _look(await db.watchPrefs().first.timeout(const Duration(seconds: 2)));
  } catch (_) {}
  runApp(const LedgrApp());
}

/// Sets the globals the screens read.
void _look(Prefs p) {
  showDecimals = p.decimals;
  AppColors.light = switch (p.theme) {
    'light' => true,
    'system' => WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.light,
    _ => false,
  };
}

/// A group's small title in the drawer, as the reference's FINANCES and PREFERENCES & TOOLS.
Widget _group(String title) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
  child: Text(
    title.toUpperCase(),
    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1, color: AppColors.muted),
  ),
);

/// A drawer row: icon and title.
Widget _item(IconData icon, String title, VoidCallback onTap) =>
    ListTile(leading: Icon(icon), title: Text(title), onTap: onTap);

/// LEDGR in the reference's title style, one plain colour: deep indigo, or white in dark.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 24});
  final double size;

  @override
  Widget build(BuildContext context) => Text(
    'LEDGR',
    style: TextStyle(
      fontSize: size,
      fontWeight: FontWeight.w800,
      letterSpacing: 1.5,
      color: AppColors.light ? const Color(0xFF2E2A7E) : Colors.white,
    ),
  );
}

/// The five tabs: outline icons, the chosen one filled in indigo with a dot under its name.
class _TabBar extends StatelessWidget {
  const _TabBar(this.tab, this.onTap);
  final int tab;
  final ValueChanged<int> onTap;

  static const _tabs = [
    (Icons.receipt_long_outlined, Icons.receipt_long, 'Records'),
    (Icons.insert_chart_outlined, Icons.insert_chart, 'Analysis'),
    (Icons.savings_outlined, Icons.savings, 'Budgets'),
    (Icons.account_balance_wallet_outlined, Icons.account_balance_wallet, 'Wallets'),
    (Icons.widgets_outlined, Icons.widgets, 'Categories'),
  ];

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: AppColors.card,
      border: Border(top: BorderSide(color: AppColors.border)),
    ),
    child: SafeArea(
      top: false,
      child: SizedBox(
        height: 66,
        child: Row(
          children: [
            for (final (i, (off, on, label)) in _tabs.indexed)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == tab,
                  child: InkWell(
                    onTap: () => onTap(i),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(i == tab ? on : off, color: i == tab ? AppColors.accent : AppColors.muted),
                        const SizedBox(height: 3),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: i == tab ? FontWeight.w700 : FontWeight.w600,
                            color: i == tab ? AppColors.accent : AppColors.muted,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: i == tab ? AppColors.accent : Colors.transparent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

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
    if (_prefs != null) _apply(_prefs!); // the theme "System" follows the phone
  }

  void _apply(Prefs p) {
    // Android's alarm is told of a change, and armed again at every launch (a force-stop drops it).
    if (p.reminder != (_prefs?.reminder ?? false)) scheduleReminder(p.reminder);
    _prefs = p;
    final before = (showDecimals, AppColors.light);
    _look(p);
    // main() applied the saved look already, and other settings redraw only what reads them: no whole-app redraw then
    if (before == (showDecimals, AppColors.light)) return;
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
      // Android's own bar at the bottom takes the tab bar's colour.
      value: SystemUiOverlayStyle(
        statusBarIconBrightness: AppColors.light ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: AppColors.card,
        systemNavigationBarIconBrightness: AppColors.light ? Brightness.dark : Brightness.light,
      ),
      child: LockGate(child: child!), // above the Navigator, so it covers every screen
    ),
    home: const FirstRun(child: Home()),
  );
}

/// The five tabs, with Sync in the side drawer. Only the open one is built; a tab keeps its scroll place
/// when you switch back. Pulling down on any of them runs the sync. Text shared to LEDGR from another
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

  /// Closes the drawer, then opens [screen].
  void _open(Widget screen) {
    Navigator.pop(context);
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Wordmark(),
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
        const SizedBox(width: 4),
      ],
    ),
    drawer: Drawer(
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 4), child: Wordmark(size: 26)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('Automatic. Private.', style: mutedStyle),
            ),
            _group('Tools'),
            _item(Icons.tune, 'Preferences', () => _open(const PreferencesScreen())),
            _item(Icons.sync, 'Sync', () => _open(const SyncScreen())),
            _group('Management'),
            _item(Icons.ios_share, 'Export CSV', () {
              Navigator.pop(context);
              askExportCsv(context);
            }),
            _item(Icons.science_outlined, 'Share samples', () {
              Navigator.pop(context);
              askShareSamples(context);
            }),
            _item(Icons.settings_backup_restore, 'Backup & Restore', () async {
              Navigator.pop(context);
              await askBackupRestore(context);
              _sync(); // what arrived meanwhile, and after a restore the texts newer than the backup
            }),
            _item(Icons.delete_forever_outlined, 'Delete & Reset', () async {
              Navigator.pop(context);
              if (await askReset(context)) _sync(); // asks "Import the last 6 months?" again
            }),
            _group('Application'),
            _item(Icons.info_outline, 'About', () => _open(const AboutScreen())),
          ],
        ),
      ),
    ),
    body: RefreshIndicator(
      onRefresh: () => runSync(context),
      // Only the open tab is built: kept alive, the other four held their charts and live queries in memory, and every
      // sync's writes ran all their queries again. The key keeps each tab's scroll place apart.
      child: KeyedSubtree(
        key: PageStorageKey(_tab),
        child: switch (_tab) {
          0 => const RecordsScreen(),
          1 => const AnalysisScreen(),
          2 => const BudgetsScreen(),
          3 => const WalletsScreen(),
          _ => const CategoriesScreen(),
        },
      ),
    ),
    floatingActionButton: switch (_tab) {
      0 => FloatingActionButton(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EditScreen())),
        tooltip: 'Add transaction',
        child: const Icon(Icons.add),
      ),
      _ => null,
    },
    bottomNavigationBar: _TabBar(_tab, (i) => setState(() => _tab = i)),
  );
}
