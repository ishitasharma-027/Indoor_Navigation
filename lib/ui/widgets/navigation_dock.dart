import 'package:flutter/material.dart';
import '../../models/building.dart';
import '../../models/robot_state.dart';
import '../theme/app_colors.dart';

/// Bottom control dock for navigating, pausing, stopping, floor switching, and demo speed.
class NavigationDock extends StatelessWidget {
  final NavigationStatus status;
  final Building building;
  final String activeFloorId;
  final double currentSpeed;
  final bool showLidarOverlay;
  final VoidCallback onStart;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onStop;
  final Function(double speed) onSpeedChanged;
  final Function(String floorId) onFloorChanged;
  final VoidCallback onToggleLidar;

  const NavigationDock({
    super.key,
    required this.status,
    required this.building,
    required this.activeFloorId,
    required this.currentSpeed,
    required this.showLidarOverlay,
    required this.onStart,
    required this.onPause,
    required this.onResume,
    required this.onStop,
    required this.onSpeedChanged,
    required this.onFloorChanged,
    required this.onToggleLidar,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Row 1: Floor selector chips + SLAM LiDAR toggle + Speed selector
            Row(
              children: [
                // Floor switcher pills
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: building.floors.map((floor) {
                        final isSelected = floor.id == activeFloorId;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(
                              floor.shortName,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isSelected
                                    ? Colors.white
                                    : const Color(0xFF475569),
                              ),
                            ),
                            selected: isSelected,
                            selectedColor: AppColors.primary,
                            backgroundColor: const Color(0xFFF1F5F9),
                            onSelected: (_) => onFloorChanged(floor.id),
                            visualDensity: VisualDensity.compact,
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),

                // Speed Selector Pill
                PopupMenuButton<double>(
                  initialValue: currentSpeed,
                  tooltip: 'Simulation Speed',
                  onSelected: onSpeedChanged,
                  itemBuilder: (context) => [
                    const PopupMenuItem(value: 1.0, child: Text('1.0x (Real-time)')),
                    const PopupMenuItem(value: 1.5, child: Text('1.5x (Fast)')),
                    const PopupMenuItem(value: 2.5, child: Text('2.5x (Turbo)')),
                    const PopupMenuItem(value: 4.0, child: Text('4.0x (Max Speed)')),
                  ],
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.speed_rounded, size: 16, color: Color(0xFF475569)),
                        const SizedBox(width: 4),
                        Text(
                          '${currentSpeed.toStringAsFixed(1)}x',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),

                // SLAM LiDAR Toggle
                IconButton(
                  icon: Icon(
                    showLidarOverlay ? Icons.radar_rounded : Icons.radio_button_off_rounded,
                    color: showLidarOverlay ? AppColors.accent : const Color(0xFF94A3B8),
                  ),
                  tooltip: showLidarOverlay ? 'Hide LiDAR Scan Rays' : 'Show LiDAR Scan Rays',
                  onPressed: onToggleLidar,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Row 2: Navigation Action Buttons (Start, Pause, Resume, Stop)
            Row(
              children: [
                if (status == NavigationStatus.idle) ...[
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.navigation_rounded),
                      label: const Text('Start Navigation'),
                      onPressed: onStart,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                ] else if (status == NavigationStatus.navigating) ...[
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.pause_rounded),
                      label: const Text('Pause'),
                      onPressed: onPause,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.amber.shade700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.stop_rounded, color: Colors.red),
                      label: const Text('Stop', style: TextStyle(color: Colors.red)),
                      onPressed: onStop,
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Colors.red),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                ] else if (status == NavigationStatus.paused) ...[
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Resume'),
                      onPressed: onResume,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade600,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.stop_rounded, color: Colors.red),
                      label: const Text('Stop', style: TextStyle(color: Colors.red)),
                      onPressed: onStop,
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Colors.red),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                ] else if (status == NavigationStatus.completed) ...[
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.replay_rounded),
                      label: const Text('Navigate Again'),
                      onPressed: onStart,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade600,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                ] else if (status == NavigationStatus.floorTransition) ...[
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'Changing Floors...',
                        style: TextStyle(
                          color: Colors.amber.shade900,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
