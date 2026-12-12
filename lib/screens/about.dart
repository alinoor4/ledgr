import 'package:flutter/material.dart';

import '../parser.dart' show notifAppNames;
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets.dart';

/// What LEDGR reads, where the data goes, and the licences. Worded for what ships: keep it in step with the code.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  /// One paragraph on a card, behind an outline icon.
  static Widget _row(IconData icon, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: AppColors.muted),
        const SizedBox(width: 16),
        Expanded(child: Text(text, style: AppTheme.paragraph.copyWith(fontSize: 15))),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('About LEDGR')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        Text('Automatic. Private.', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text('Your ledger lives on this phone, encrypted, and goes nowhere else.', style: AppTheme.paragraph),
        const SectionTitle('What it reads'),
        groupCard(indent: 56, [
          _row(
            Icons.sms_outlined,
            'Text messages, and only those from your wallets: Mashreq NEO, Meezan and JazzCash, plus any '
            'sender you choose to track when LEDGR asks. It reads the text only of those. For any other '
            'sender it learns only the ID, and only when a message mentions a transfer, so it can ask you first.',
          ),
          _row(
            Icons.share_outlined,
            'Text you share to LEDGR from another app, such as an emailed receipt, only when you share it. '
            'It fills in the add form, and nothing is saved until you press Save.',
          ),
          _row(
            Icons.notifications_outlined,
            'Notifications from the $notifAppNames apps, only if you turn on notification '
            'access for LEDGR. Android words that as access to every app\'s notifications, and LEDGR is handed all of '
            'them, but it checks which app posted each one first and reads nothing from any other app. '
            'A notification that shows a one-time code is dropped before it is written anywhere. A payment that a text '
            'and a notification both report is normally kept once.',
          ),
          _row(Icons.block, 'It does not read your screen, contacts, calls, photos or email.'),
        ]),
        const SectionTitle('Where it goes'),
        groupCard(indent: 56, [
          _row(
            Icons.lock_outline,
            'The ledger is encrypted with a key that stays in this phone\'s Keystore. Android\'s own backup '
            'leaves it out, and LEDGR has no internet permission, so it cannot send anything.',
          ),
          _row(
            Icons.schedule,
            'A wallet notification waits as plain text in LEDGR\'s private storage until the next '
            'sync, then moves into the encrypted ledger.',
          ),
          _row(
            Icons.ios_share,
            'Four things leave the phone, and only when you send them from the share sheet: a backup of your '
            'ledger (encrypted with a passphrase you choose), an export of it (a CSV, which is not encrypted), '
            'a message\'s layout with its digits hidden, and samples of your bank messages for improving LEDGR, '
            'with the names LEDGR can spot and every number except the amounts hidden, shown to you in full before you send '
            'them.',
          ),
        ]),
        const SizedBox(height: 24),
        groupCard([
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Licenses'),
            onTap: () => showLicensePage(context: context, applicationName: 'LEDGR'),
          ),
        ]),
      ],
    ),
  );
}
