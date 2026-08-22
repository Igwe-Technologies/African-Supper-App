import 'package:flutter/material.dart';

import '../../../core/widgets/placeholder_scaffold.dart';

class ProfileTab extends StatelessWidget {
  const ProfileTab({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScaffold(
      title: 'Profile',
      icon: Icons.person_outline,
      description:
          'Account, profile, security & session management will be '
          'implemented in the Authentication & Profiles sprint.',
    );
  }
}
