import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets.dart';

/// What LEDGR reads, where the data goes, and the licences. Worded for what ships: SMS only.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static Widget _para(String text) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(text, style: AppTheme.paragraph),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('About LEDGR')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Automatic. Private.', style: Theme.of(context).textTheme.headlineSmall),
        _para('Your ledger lives on this phone, encrypted, and goes nowhere else.'),
        const SectionTitle('What it reads'),
        _para(
          'Text messages, and only those from your wallets: Mashreq NEO, Meezan and JazzCash, plus any '
          'sender you choose to track when LEDGR asks. It reads the text only of those. For any other '
          'sender it learns only the ID, and only when a message mentions a transfer, so it can ask you first.',
        ),
        _para(
          'Text you share to LEDGR from another app, such as an emailed receipt, only when you share it. '
          'It fills in the add form, and nothing is saved until you press Save.',
        ),
        _para(
          'Notifications from the NayaPay, JazzCash, Meezan and Mashreq NEO apps, only if you turn on notification '
          'access for LEDGR. Android words that as access to every app\'s notifications, and LEDGR is handed all of '
          'them, but it checks which app posted each one first and reads nothing from any app except those four. '
          'A notification that shows a one-time code is dropped before it is written anywhere. A payment that a text '
          'and a notification both report is normally kept once.',
        ),
        _para(
          'The screens of the NayaPay, JazzCash, Meezan and Mashreq NEO apps while you use them, only if you turn on '
          'screen reading for LEDGR under Android\'s Accessibility settings. Android is asked for those four apps\' '
          'screens alone, and LEDGR keeps only a screen that shows a finished payment (none that shows a one-time '
          'code). It never taps or types anything. A payment read off the screen and reported by a text or '
          'notification too is normally kept once. An app that hides its screen is not read, and its payments come '
          'from texts and notifications.',
        ),
        _para('It does not read your contacts, calls, photos, email, or any other app\'s screen.'),
        const SectionTitle('Where it goes'),
        _para(
          'The ledger is encrypted with a key that stays in this phone\'s Keystore. It is not backed up, '
          'and LEDGR has no internet permission, so it cannot send anything.',
        ),
        _para(
          'A wallet notification or screen waits as plain text in LEDGR\'s private storage until the next '
          'sync, then moves into the encrypted ledger.',
        ),
        _para(
          'Two things leave the phone, and only when you send them from the share sheet: an export of your '
          'ledger (a CSV, which is not encrypted) and a message\'s layout with its digits hidden.',
        ),
        const SizedBox(height: 24),
        OutlinedButton(
          onPressed: () => showLicensePage(context: context, applicationName: 'LEDGR'),
          child: const Text('LICENSES'),
        ),
      ],
    ),
  );
}
