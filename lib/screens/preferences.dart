import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../db.dart';
import '../money.dart';
import '../widgets.dart';

/// MyMoney's Preferences, as far as LEDGR needs them: how amounts look, the lock and the daily reminder.
class PreferencesScreen extends StatelessWidget {
  const PreferencesScreen({super.key});

  static const _themes = {'dark': 'Dark', 'light': 'Light', 'system': 'System default'};

  static Future<void> _pickTheme(BuildContext context, String current) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Theme'),
        children: [
          for (final e in _themes.entries)
            ListTile(
              title: Text(e.value),
              trailing: e.key == current ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(context, e.key),
            ),
        ],
      ),
    );
    if (choice != null) await db.setTheme(choice);
  }

  /// Turning the reminder on asks Android first (13 and newer have a question for it); refused, it stays off.
  /// shortcut: a backup restored on an Android 13+ phone that never allowed notifications shows the switch on and
  /// no reminder; ask for the permission after a restore if backups start moving between phones.
  static Future<void> _remind(BuildContext context, bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    if (on && !await Permission.notification.request().isGranted) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Notifications are off for LEDGR.'),
          action: SnackBarAction(label: 'SETTINGS', onPressed: openAppSettings),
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
      padding: const EdgeInsets.all(16),
      children: [
        const SectionTitle('Appearance'),
        Live(
          () => db.watchPrefs(),
          (context, prefs) => Column(
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Theme'),
                subtitle: Text(_themes[prefs.theme] ?? 'Dark', style: mutedStyle),
                onTap: () => _pickTheme(context, prefs.theme),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Show decimals'),
                subtitle: Text('Amounts look like ${formatMinor(125050)}', style: mutedStyle),
                value: prefs.decimals,
                onChanged: db.setDecimals,
              ),
            ],
          ),
        ),
        const SectionTitle('Security'),
        Live(
          () => db.watchLockOn(),
          (context, on) => SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Lock LEDGR'),
            subtitle: Text(
              'Ask for this phone\'s fingerprint, PIN or pattern when LEDGR opens, and after a minute away.',
              style: mutedStyle,
            ),
            value: on,
            onChanged: db.setLockOn,
          ),
        ),
        const SectionTitle('Notification'),
        Live(
          () => db.watchPrefs(),
          (context, prefs) => SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Remind every day'),
            subtitle: Text('A notification at about 9 PM to add what LEDGR can\'t read, like cash.', style: mutedStyle),
            value: prefs.reminder,
            onChanged: (on) => _remind(context, on),
          ),
        ),
      ],
    ),
  );
}
