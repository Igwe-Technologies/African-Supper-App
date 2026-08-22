import 'package:flutter/material.dart';

import '../../../core/widgets/placeholder_scaffold.dart';

class WalletTab extends StatelessWidget {
  const WalletTab({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScaffold(
      title: 'Wallet',
      icon: Icons.account_balance_wallet_outlined,
      description:
          'Digital wallet, P2P transfers and virtual gifts will be '
          'implemented in the Wallet & Ledger sprint, backed by an '
          'auditable transaction ledger.',
    );
  }
}
