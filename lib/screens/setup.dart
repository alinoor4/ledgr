import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../db.dart';
import '../sync.dart' show hasStartingPoint, setStartingPoint;
import '../theme/app_theme.dart';
import '../widgets.dart';
import 'sync.dart';

/// Shows the first-run screens until the SMS have a starting point (a new ledger), then [child]. An upgraded ledger
/// and a restored one have it already. Checked once, at launch: after Delete & Reset the questions come back as the
/// sync's own dialogs.
class FirstRun extends StatefulWidget {
  const FirstRun({super.key, required this.child});
  final Widget child;

  @override
  State<FirstRun> createState() => _FirstRunState();
}

class _FirstRunState extends State<FirstRun> {
  bool? _done; // null until the ledger is read

  @override
  void initState() {
    super.initState();
    void show(bool done) {
      if (mounted) setState(() => _done = done);
    }

    hasStartingPoint(db).then(show, onError: (_) => show(true)); // the screens say why the ledger can't open
  }

  @override
  Widget build(BuildContext context) => switch (_done) {
    null => const Scaffold(),
    true => widget.child,
    false => SetupScreen(onDone: () => setState(() => _done = true)),
  };
}

/// MyMoney's first-run screens with LEDGR's own steps: what it is, SMS access, how far back to read, and notification
/// access. Nothing here is required, and the Sync screen offers both switches later.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> with WidgetsBindingObserver {
  static const _last = 3;
  int _page = 0;
  bool _smsAllowed = false;
  bool _sixMonths = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkSms();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkSms(); // allowed in Android's settings, perhaps
  }

  Future<void> _checkSms() async {
    final allowed = await Permission.sms.isGranted;
    if (mounted) setState(() => _smsAllowed = allowed);
  }

  Future<void> _allowSms() async {
    final messenger = ScaffoldMessenger.of(context);
    final status = await Permission.sms.request();
    if (status.isPermanentlyDenied) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('SMS access is off for LEDGR.'),
          action: SnackBarAction(label: 'SETTINGS', onPressed: openAppSettings),
        ),
      );
    }
    await _checkSms();
  }

  Future<void> _finish() async {
    await setStartingPoint(db, sixMonths: _sixMonths);
    widget.onDone();
  }

  List<Widget> _step() => switch (_page) {
    0 => _question(
      Icons.lock_outline,
      'Automatic. Private.',
      'LEDGR reads your wallets\' messages and keeps your ledger on this phone, encrypted. It has no internet '
          'permission and collects nothing.',
    ),
    1 => [
      ..._question(Icons.sms_outlined, 'Read your wallet SMS?', smsAccessWhy),
      _smsAllowed
          ? const ListTile(leading: Icon(Icons.check_circle_outline), title: Text('SMS access is on'))
          : OutlinedButton(onPressed: _allowSms, child: const Text('ALLOW SMS ACCESS')),
    ],
    2 => [
      ..._question(Icons.history, 'Import the last 6 months?', historyWhy),
      SwitchListTile(
        title: const Text('Import the last 6 months'),
        value: _sixMonths,
        onChanged: (v) => setState(() => _sixMonths = v),
      ),
      if (!_smsAllowed)
        Text('This applies once SMS access is allowed.', textAlign: TextAlign.center, style: mutedStyle),
    ],
    _ => [
      ..._question(Icons.notifications_outlined, 'Read wallet notifications?', notifAccessWhy),
      const NotifAccessTile(explain: false),
      const SizedBox(height: 16),
      Text(autoStartAdvice, style: mutedStyle),
    ],
  };

  List<Widget> _question(IconData icon, String title, String about) => [
    Icon(icon, size: 72, color: Theme.of(context).colorScheme.primary),
    const SizedBox(height: 24),
    Text(title, textAlign: TextAlign.center, style: AppTheme.heading),
    const SizedBox(height: 12),
    Text(about, textAlign: TextAlign.center, style: AppTheme.paragraph),
    const SizedBox(height: 24),
  ];

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _page == 0, // Android's back goes to the page before
    onPopInvokedWithResult: (popped, _) {
      if (!popped) setState(() => _page--);
    },
    child: Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: _step()),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              if (_page > 0) TextButton(onPressed: () => setState(() => _page--), child: const Text('BACK')),
              const Spacer(),
              TextButton(
                onPressed: _page < _last ? () => setState(() => _page++) : _finish,
                child: Text(_page < _last ? 'NEXT >' : 'FINISH >'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
