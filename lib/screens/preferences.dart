import 'package:flutter/material.dart';

import '../db.dart';
import '../widgets.dart';

/// The one setting there is: whether LEDGR asks for the phone's screen lock when it opens.
class PreferencesScreen extends StatelessWidget {
  const PreferencesScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Preferences')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SectionTitle('Security'),
        Live(
          () => db.watchLockOn(),
          (context, on) => SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Lock LEDGR'),
            subtitle: const Text(
              'Ask for your fingerprint, PIN or pattern when LEDGR opens and when you come back after a minute away. '
              'While this is off, anyone holding your unlocked phone can open LEDGR.',
              style: mutedStyle,
            ),
            value: on,
            onChanged: db.setLockOn,
          ),
        ),
      ],
    ),
  );
}
