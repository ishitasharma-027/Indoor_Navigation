import 'dart:math' as math;
import 'dart:ui';

/// Mathematical 2.5D Isometric (Axonometric) Projection Engine.
///
/// Converts verified 2D floor plan coordinates (x, y) into a 3D isometric perspective (isoX, isoY)
/// with visual rendering depth (z).
///
/// NOTE: All extrusion heights, elevations, and shadow offsets are strictly
/// rendering-only visual parameters and do not represent physical building measurements.
class IsometricProjection {
  final double canvasWidth;
  final double canvasHeight;
  final double originX;
  final double originY;
  final double scale;
  final double angleRad;

  static const double defaultAngleDeg = 28.0;
  static const double defaultScale = 0.52;

  // Strictly rendering-only visual depth parameters (NOT physical measurements)
  static const double renderingWallExtrusion = 24.0;
  static const double renderingRouteElevation = 10.0;
  static const double renderingUserElevation = 22.0;
  static const double renderingSlabThickness = 14.0;

  final double cosA;
  final double sinA;

  IsometricProjection({
    required this.canvasWidth,
    required this.canvasHeight,
    double? originX,
    double? originY,
    this.scale = defaultScale,
    double angleDeg = defaultAngleDeg,
  })  : originX = originX ?? (canvasWidth / 2.0),
        originY = originY ?? (canvasHeight / 2.0),
        angleRad = angleDeg * (math.pi / 180.0),
        cosA = math.cos(angleDeg * (math.pi / 180.0)),
        sinA = math.sin(angleDeg * (math.pi / 180.0));

  /// Projects verified 2D coordinate (x, y) and rendering height (z) to 2.5D isometric screen position.
  Offset project(double x, double y, [double z = 0.0]) {
    final dx = (x - 407.0) * scale;
    final dy = (y - 800.0) * scale;

    final isoX = (dx - dy) * cosA + originX;
    final isoY = (dx + dy) * sinA - z + originY;
    return Offset(isoX, isoY);
  }

  /// Inverts 2.5D isometric screen coordinate (isoX, isoY) back to verified 2D floor plan coordinate (x, y).
  Offset unproject(double isoX, double isoY, [double z = 0.0]) {
    final effectiveX = isoX - originX;
    final effectiveY = isoY + z - originY;

    final term1 = effectiveX / (cosA * scale);
    final term2 = effectiveY / (sinA * scale);

    final dx = (term1 + term2) / 2.0;
    final dy = (term2 - term1) / 2.0;

    return Offset(dx + 407.0, dy + 800.0);
  }
}
