import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// Placeholder Home feed. Real content (social feed, stories rail,
/// business/marketplace highlights) is implemented in later sprints
/// once the corresponding backend modules exist.
class HomeTab extends StatelessWidget {
  const HomeTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sankofa Connect')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _StoriesPlaceholder(),
            const SizedBox(height: 20),
            Text('Feed', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            const _PlaceholderCard(
              icon: Icons.forum_outlined,
              title: 'Community & social feed',
              subtitle: 'Coming in a future sprint',
            ),
            const SizedBox(height: 12),
            const _PlaceholderCard(
              icon: Icons.storefront_outlined,
              title: 'Marketplace highlights',
              subtitle: 'Coming in a future sprint',
            ),
          ],
        ),
      ),
    );
  }
}

class _StoriesPlaceholder extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 88,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: 6,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          return Column(
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: AppColors.gold.withValues(alpha: 0.25),
                child: Icon(
                  index == 0 ? Icons.add : Icons.person,
                  color: AppColors.primaryDark,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                index == 0 ? 'Your story' : 'User $index',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PlaceholderCard extends StatelessWidget {
  const _PlaceholderCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(icon, color: AppColors.primary, size: 32),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
