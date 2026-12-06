import 'package:flutter/material.dart';

import '../db.dart';
import '../widgets.dart';

/// The banner over every wallet with its balance (opening balance plus credits minus debits). Cash is
/// seeded, so the list is never empty. M2 adds the balance quoted in the wallet's latest message.
class WalletsScreen extends StatelessWidget {
  const WalletsScreen({super.key});

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const AllWalletsBanner(), // pinned: only the list below scrolls
      Expanded(
        child: Live(
          () => db.watchBalances(),
          (context, list) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [for (final b in list) WalletCard(b.wallet, b.balance)],
          ),
        ),
      ),
    ],
  );
}
