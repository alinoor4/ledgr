import 'package:flutter/material.dart';

import '../db.dart';
import '../widgets.dart';

/// The banner over every wallet, then a card each. A wallet's balance is what its latest message quoted
/// (with the date, since it can be old); Cash, which no message describes, adds up its own entries.
/// Cash is seeded, so the list is never empty. A tap opens that wallet's transactions.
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
