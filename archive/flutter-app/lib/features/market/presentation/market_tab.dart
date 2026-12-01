import 'package:flutter/material.dart';

import '../../../core/widgets/placeholder_scaffold.dart';

class MarketTab extends StatelessWidget {
  const MarketTab({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScaffold(
      title: 'Market',
      icon: Icons.storefront_outlined,
      description:
          'Marketplace listings, business accounts and orders will be '
          'implemented in the Marketplace sprint.',
    );
  }
}
