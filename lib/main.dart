import 'package:flutter/material.dart';

import 'screens/analytics.dart';
import 'screens/budgets.dart';
import 'screens/dashboard.dart';
import 'screens/edit.dart';
import 'screens/lock.dart';
import 'screens/sync.dart';
import 'screens/wallets.dart';
import 'theme/app_theme.dart';

void main() => runApp(const LedgrApp());

class LedgrApp extends StatelessWidget {
  const LedgrApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LEDGR',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.dark,
    builder: (context, child) => LockGate(child: child!), // above the Navigator, so it covers every screen
    home: const Home(),
  );
}

/// The four tabs, with Sync in the side drawer. IndexedStack keeps each tab alive, so a tab keeps its
/// place when you switch. Pulling down on any of them runs the sync.
class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('LEDGR', style: AppTheme.heading.copyWith(letterSpacing: 2)),
      actions: [
        IconButton(onPressed: () => LockGate.lock(context), icon: const Icon(Icons.lock_outline), tooltip: 'Lock now'),
      ],
    ),
    drawer: Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
              child: Text('LEDGR', style: AppTheme.heading.copyWith(letterSpacing: 2)),
            ),
            ListTile(
              leading: const Icon(Icons.sync),
              title: const Text('Sync'),
              onTap: () {
                Navigator.pop(context); // close the drawer, then open the screen
                Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen()));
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
          DashboardScreen(onViewAnalytics: () => setState(() => _tab = 1)),
          const AnalyticsScreen(),
          const BudgetsScreen(),
          const WalletsScreen(),
        ],
      ),
    ),
    floatingActionButton: _tab == 0
        ? FloatingActionButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EditScreen())),
            tooltip: 'Add transaction',
            child: const Icon(Icons.add),
          )
        : null,
    bottomNavigationBar: NavigationBar(
      selectedIndex: _tab,
      onDestinationSelected: (i) => setState(() => _tab = i),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.dashboard_outlined),
          selectedIcon: Icon(Icons.dashboard),
          label: 'Dashboard',
        ),
        NavigationDestination(
          icon: Icon(Icons.pie_chart_outline),
          selectedIcon: Icon(Icons.pie_chart),
          label: 'Analytics',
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
      ],
    ),
  );
}
