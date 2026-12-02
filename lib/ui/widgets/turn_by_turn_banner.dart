import 'package:flutter/material.dart';
import '../../models/nav_route.dart';
import '../theme/app_colors.dart';

/// Top HUD banner rendering real-time turn-by-turn guidance and qualitative progress.
/// Displays semantic navigation guidance without uncalibrated or misleading numeric meter values.
class TurnByTurnBanner extends StatelessWidget {
  final RouteStep? currentStep;
  final double remainingDistanceMeters;
  final double progress;
  final String activeFloorName;
  final String? transitionNotice;
  final bool isLocationUncertain;
  final String? uncertaintyNotice;

  const TurnByTurnBanner({
    super.key,
    required this.currentStep,
    this.remainingDistanceMeters = 0.0,
    required this.progress,
    required this.activeFloorName,
    this.transitionNotice,
    this.isLocationUncertain = false,
    this.uncertaintyNotice,
  });

  @override
  Widget build(BuildContext context) {
    if (transitionNotice != null) {
      return _buildFloorTransitionCard(context, transitionNotice!);
    }

    final step = currentStep;
    final bool uncertain = isLocationUncertain;
    final maneuver = uncertain ? ManeuverType.start : (step?.maneuver ?? ManeuverType.start);
    final instruction = uncertain
        ? (uncertaintyNotice ?? 'Reacquiring location...')
        : (step?.instruction ?? 'Proceed along calculated route');
    final iconData = uncertain ? Icons.radar_rounded : maneuver.icon;
    final iconColor = uncertain ? AppColors.warningAmber : AppColors.emerald;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: uncertain
              ? AppColors.warningAmber.withValues(alpha: 0.6)
              : AppColors.borderSubtle,
          width: 1.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              // Maneuver / Status Icon Container
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: iconColor.withValues(alpha: 0.5), width: 1.5),
                ),
                child: Icon(iconData, color: iconColor, size: 26),
              ),
              const SizedBox(width: 14),

              // Instruction Text & Qualitative Target / Status
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      instruction,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        if (uncertain) ...[
                          const Expanded(
                            child: Text(
                              'Point camera at room signs or doors to calibrate',
                              style: TextStyle(
                                color: AppColors.warningAmber,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ] else ...[
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: step != null && step.endNode.name.isNotEmpty
                                        ? 'Next: ${step.endNode.name}'
                                        : 'Follow indicated path',
                                    style: const TextStyle(
                                      color: AppColors.emerald,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const TextSpan(
                                    text: ' • ',
                                    style: TextStyle(color: AppColors.textMuted),
                                  ),
                                  TextSpan(
                                    text: activeFloorName,
                                    style: const TextStyle(
                                      color: AppColors.textSecondary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              // Non-numeric Route Status Chip
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: uncertain
                        ? AppColors.warningAmber.withValues(alpha: 0.4)
                        : AppColors.emerald.withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: uncertain ? AppColors.warningAmber : AppColors.emerald,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          uncertain ? 'SEARCH' : 'EN ROUTE',
                          style: TextStyle(
                            color: uncertain ? AppColors.warningAmber : AppColors.emerald,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      step != null ? 'Step ${(step.stepIndex + 1)}' : 'Active',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Route progress indicator
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              backgroundColor: AppColors.borderSubtle,
              valueColor: const AlwaysStoppedAnimation<Color>(AppColors.emerald),
              minHeight: 4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFloorTransitionCard(BuildContext context, String message) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.coralOrange,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Changing Floor Level',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  message,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
