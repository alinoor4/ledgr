import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../db.dart';
import '../widgets.dart';
import 'sms_spike.dart';

/// The review queue: messages LEDGR couldn't turn into a transaction. It fills from M2.
class SyncScreen extends StatelessWidget {
  const SyncScreen({super.key});

  @override
  Widget build(BuildContext context) => Column(
    children: [
      // The M0 spike, for running on the second phone. Debug builds only; deleted with the spike in M2.
      if (kDebugMode)
        ListTile(
          leading: const Icon(Icons.bug_report_outlined),
          title: const Text('SMS spike (M0, debug builds only)'),
          subtitle: const Text('Lists sender IDs and saves a sender\'s messages to a file', style: mutedStyle),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SmsSpikeScreen())),
        ),
      Expanded(
        child: Live(
          () => db.watchReview(),
          (context, items) => items.isEmpty
              ? const EmptyState(Icons.inbox_outlined, 'Nothing to review.\nMessages LEDGR can\'t read wait here.')
              : ListView(
                  children: [
                    for (final i in items)
                      ListTile(
                        title: Text(i.sender),
                        subtitle: Text(i.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                ),
        ),
      ),
    ],
  );
}
