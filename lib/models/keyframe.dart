import 'dart:math' as math;
import 'dart:typed_data';
import 'building.dart';
import 'camera_intrinsics.dart';

/// Represents a persistent visual keyframe in the monocular SLAM system.
///
/// Coordinate Conventions:
/// - $T_{cw} = [R_{cw} \mid t_{cw}]$: Transforms 3D points from World frame to Camera frame: $X_c = R_{cw} X_w + t_{cw}$.
/// - $T_{wc} = [R_{wc} \mid t_{wc}]$: Transforms 3D points from Camera frame to World frame: $X_w = R_{wc} X_c + t_{wc}$.
/// - Relationship: $R_{wc} = R_{cw}^T$ and $t_{wc} = -R_{cw}^T t_{cw}$.
/// - Camera center in world coordinates is given directly by $t_{wc}$.
class KeyFrame {
  final int id;
  final DateTime timestamp;

  // World to Camera: X_c = R_cw * X_w + t_cw
  final List<List<double>> rCw; // 3x3 rotation matrix
  final List<double> tCw;       // 3x1 translation vector

  // Camera to World: X_w = R_wc * X_c + t_wc (where R_wc = R_cw^T, t_wc = -R_cw^T * t_cw)
  final List<List<double>> rWc;
  final List<double> tWc;

  // Intrinsics
  final CameraIntrinsics intrinsics;

  // 2D Features
  final List<LandmarkKeypoint> keypoints;
  final Uint8List descriptorBytes;
  final int descriptorRows;
  final int descriptorCols;

  // Feature index -> MapPoint ID
  final Map<int, int> featureToMapPoint;

  KeyFrame({
    required this.id,
    required this.timestamp,
    required this.rCw,
    required this.tCw,
    List<List<double>>? rWc,
    List<double>? tWc,
    required this.intrinsics,
    required this.keypoints,
    required this.descriptorBytes,
    required this.descriptorRows,
    this.descriptorCols = 32,
    Map<int, int>? featureToMapPoint,
  })  : rWc = rWc ?? _transpose3x3(rCw),
        tWc = tWc ?? _computeCameraCenterInWorld(rCw, tCw),
        featureToMapPoint = featureToMapPoint ?? <int, int>{};

  /// Factory for the initial Keyframe 1 (World origin: R_cw = I, t_cw = 0).
  factory KeyFrame.identity({
    required int id,
    required DateTime timestamp,
    required CameraIntrinsics intrinsics,
    required List<LandmarkKeypoint> keypoints,
    required Uint8List descriptorBytes,
    required int descriptorRows,
    int descriptorCols = 32,
    Map<int, int>? featureToMapPoint,
  }) {
    final identityR = [
      [1.0, 0.0, 0.0],
      [0.0, 1.0, 0.0],
      [0.0, 0.0, 1.0],
    ];
    final zeroT = [0.0, 0.0, 0.0];

    return KeyFrame(
      id: id,
      timestamp: timestamp,
      rCw: identityR,
      tCw: zeroT,
      rWc: identityR,
      tWc: zeroT,
      intrinsics: intrinsics,
      keypoints: keypoints,
      descriptorBytes: descriptorBytes,
      descriptorRows: descriptorRows,
      descriptorCols: descriptorCols,
      featureToMapPoint: featureToMapPoint,
    );
  }

  /// Transforms a 3D point from world coordinates to this camera's frame.
  List<double> worldToCamera(double xw, double yw, double zw) {
    return [
      rCw[0][0] * xw + rCw[0][1] * yw + rCw[0][2] * zw + tCw[0],
      rCw[1][0] * xw + rCw[1][1] * yw + rCw[1][2] * zw + tCw[1],
      rCw[2][0] * xw + rCw[2][1] * yw + rCw[2][2] * zw + tCw[2],
    ];
  }

  /// Projects a 3D world point onto this keyframe's image plane.
  List<double>? projectWorldPoint(double xw, double yw, double zw) {
    final cam = worldToCamera(xw, yw, zw);
    final zc = cam[2];
    if (zc <= 1e-4) return null; // Behind camera
    final u = intrinsics.fx * (cam[0] / zc) + intrinsics.cx;
    final v = intrinsics.fy * (cam[1] / zc) + intrinsics.cy;
    return [u, v];
  }

  /// Camera position in world coordinates ($C_w = t_{wc}$).
  List<double> get cameraPositionWorld => tWc;

  /// Euler angles of camera orientation in degrees (Roll, Pitch, Yaw).
  List<double> get eulerAnglesDeg {
    final r00 = rCw[0][0];
    final r02 = rCw[0][2];
    final r10 = rCw[1][0];
    final r12 = rCw[1][2];
    final r22 = rCw[2][2];

    final yaw = math.atan2(r02, r22) * 180.0 / math.pi;
    final pitch = math.atan2(-r12, math.sqrt(r02 * r02 + r22 * r22)) * 180.0 / math.pi;
    final roll = math.atan2(r10, r00) * 180.0 / math.pi;
    return [roll, pitch, yaw];
  }

  // --- Linear Algebra Helpers ---

  static List<List<double>> _transpose3x3(List<List<double>> m) {
    return [
      [m[0][0], m[1][0], m[2][0]],
      [m[0][1], m[1][1], m[2][1]],
      [m[0][2], m[1][2], m[2][2]],
    ];
  }

  static List<double> _computeCameraCenterInWorld(
      List<List<double>> rCw, List<double> tCw) {
    // t_wc = -R_cw^T * t_cw
    final r00 = rCw[0][0];
    final r01 = rCw[0][1];
    final r02 = rCw[0][2];
    final r10 = rCw[1][0];
    final r11 = rCw[1][1];
    final r12 = rCw[1][2];
    final r20 = rCw[2][0];
    final r21 = rCw[2][1];
    final r22 = rCw[2][2];

    final tx = tCw[0];
    final ty = tCw[1];
    final tz = tCw[2];

    return [
      -(r00 * tx + r10 * ty + r20 * tz),
      -(r01 * tx + r11 * ty + r21 * tz),
      -(r02 * tx + r12 * ty + r22 * tz),
    ];
  }

  @override
  String toString() =>
      'KeyFrame(#$id, pos: [${tWc.map((e) => e.toStringAsFixed(2)).join(', ')}], mapPoints: ${featureToMapPoint.length})';
}
