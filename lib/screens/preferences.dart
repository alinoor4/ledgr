import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../db.dart';
import '../money.dart';
import '../widgets.dart';

/// MyMoney's Preferences, as far as LEDGR needs them, a card per section: the theme and how amounts look, the lock, and
/// the daily reminder.
class PreferencesScreen extends StatelessWidget {
  const PreferencesScreen({super.key});

  /// Turning the reminder on asks Android first (13 and newer have a question for it); refused, it stays off.
  /// shortcut: a backup restored on an Android 13+ phone that never allowed notifications shows the switch on and
  /// no reminder; ask for the permission after a restore if backups start moving between phones.
  static Future<void> _remind(BuildContext context, bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    if (on && !await Permission.notification.request().isGranted) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Notifications are off for LEDGR.'),
          action: SnackBarAction(label: 'Settings', onPressed: openAppSettings),
        ),
      );
      return;
    }
    await db.setReminderOn(on);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Preferences')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        const SectionTitle('Appearance'),
        Live(
          () => db.watchPrefs(),
          (context, prefs) => groupCard(indent: 56, [
            Column(
              children: [
                const ListTile(leading: Icon(Icons.palette_outlined), title: Text('Theme')),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: PillTabs<String>(
                    const [('dark', 'Dark'), ('light', 'Light'), ('system', 'System')],
                    prefs.theme == 'light' || prefs.theme == 'system' ? prefs.theme : 'dark', // as LEDGR reads it
                    db.setTheme,
                    expand: true,
                  ),
                ),
              ],
            ),
            SwitchListTile(
              secondary: const Icon(Icons.numbers),
              title: const Text('Show decimals'),
              // A no-break space, so a narrow phone wraps before "Rs" and not between it and the number.
              subtitle: Text('Amounts look like ${formatMinor(125050).replaceAll(' ', ' ')}'),
              value: prefs.decimals,
              onChanged: db.setDecimals,
            ),
            SwitchListTile(
              secondary: const Icon(Icons.dashboard_outlined),
              title: const Text('Summary on Records'),
              subtitle: const Text('The net balance and the month\'s budget over the list.'),
              value: prefs.summary,
              onChanged: db.setSummary,
            ),
          ]),
        ),
        const SectionTitle('Security'),
        Live(
          () => db.watchLockOn(),
          (context, on) => groupCard(indent: 56, [
            SwitchListTile(
              secondary: const Icon(Icons.lock_outline),
              title: const Text('Lock LEDGR'),
              subtitle: const Text(
                'Ask for this phone\'s fingerprint, PIN or pattern when LEDGR opens, and after a minute away.',
              ),
              value: on,
              onChanged: db.setLockOn,
            ),
          ]),
        ),
        const SectionTitle('Notification'),
        Live(
          () => db.watchPrefs(),
          (context, prefs) => groupCard(indent: 56, [
            SwitchListTile(
              secondary: const Icon(Icons.notifications_outlined),
              title: const Text('Remind every day'),
              subtitle: const Text('A notification at about 9 PM to add what LEDGR can\'t read, like cash.'),
              value: prefs.reminder,
              onChanged: (on) => _remind(context, on),
            ),
          ]),
        ),
      ],
    ),
  );
}
