import 'package:flutter/material.dart';
import '../../models/nav_route.dart';
import '../theme/app_colors.dart';

/// Modal dialog shown upon reaching the destination.
class CompletionDialog extends StatelessWidget {
  final NavRoute route;
  final VoidCallback onNavigateAgain;
  final VoidCallback onSelectNewDestination;
  final VoidCallback onReturnHome;

  const CompletionDialog({
    super.key,
    required this.route,
    required this.onNavigateAgain,
    required this.onSelectNewDestination,
    required this.onReturnHome,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Success circular badge
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.green.shade300, width: 2),
              ),
              child: Icon(
                Icons.check_circle_rounded,
                color: Colors.green.shade600,
                size: 44,
              ),
            ),
            const SizedBox(height: 16),

            // Title
            const Text(
              'Destination Reached!',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),

            // Destination Name
            Text(
              route.targetDestinationName,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppColors.primary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),

            // Journey summary card
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildStatItem(
                    label: 'Total Distance',
                    value: '${route.totalDistanceMeters.toStringAsFixed(1)} m',
                    icon: Icons.straighten_rounded,
                  ),
                  Container(width: 1, height: 32, color: const Color(0xFFCBD5E1)),
                  _buildStatItem(
                    label: 'Floors Cross',
                    value: route.crossesFloors ? 'Yes (2)' : '1 (Level 0)',
                    icon: Icons.layers_rounded,
                  ),
                  Container(width: 1, height: 32, color: const Color(0xFFCBD5E1)),
                  _buildStatItem(
                    label: 'Steps',
                    value: '${route.steps.length}',
                    icon: Icons.directions_walk_rounded,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Action Buttons
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.explore_rounded),
                label: const Text('Choose New Destination'),
                onPressed: () {
                  Navigator.of(context).pop();
                  onSelectNewDestination();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.replay_rounded),
                    label: const Text('Replay'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      onNavigateAgain();
                    },
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextButton.icon(
                    icon: const Icon(Icons.home_rounded),
                    label: const Text('Home'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      onReturnHome();
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      foregroundColor: const Color(0xFF64748B),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatItem({
    required String label,
    required String value,
    required IconData icon,
  }) {
    return Column(
      children: [
        Icon(icon, size: 18, color: const Color(0xFF64748B)),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: Color(0xFF1E293B),
          ),
        ),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            color: Color(0xFF94A3B8),
          ),
        ),
      ],
    );
  }
}
