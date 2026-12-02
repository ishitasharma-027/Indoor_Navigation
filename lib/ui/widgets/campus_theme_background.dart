import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

/// Wraps application screens in an Elegant Light base with a subtle (4–5% opacity)
/// compass rose and abstract campus silhouette background motif.
///
/// Designed to be static and lightweight to eliminate rendering lag.
class CampusThemeBackground extends StatelessWidget {
  final Widget child;
  final bool showMotif;
  final double motifOpacity;

  const CampusThemeBackground({
    super.key,
    required this.child,
    this.showMotif = true,
    this.motifOpacity = 0.045, // 4.5% opacity: subtle texture without reducing text contrast
  });

  @override
  Widget build(BuildContext context) {
    if (!showMotif) {
      return Container(
        color: AppColors.background,
        child: child,
      );
    }

    return Container(
      color: AppColors.background,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Static, lightweight background motif
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: motifOpacity,
                child: Image.asset(
                  'assets/images/campus_motif.png',
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                  filterQuality: FilterQuality.low,
                ),
              ),
            ),
          ),
          // Screen Foreground
          child,
        ],
      ),
    );
  }
}
