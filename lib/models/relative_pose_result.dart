import 'dart:math' as math;
import 'camera_intrinsics.dart';

/// Status of the relative camera pose estimation.
enum RelativePoseStatus {
  success,              // Valid relative 6-DoF pose (R, t) recovered with positive depth and sufficient parallax
  insufficientMatches,  // Fewer correspondences than minimum threshold (< 8 or user-specified min)
  essentialMatFailed,   // findEssentialMat failed or returned degenerate matrix
  insufficientInliers,  // Inliers count after RANSAC and cheirality < minInliers threshold
  lowParallax,          // Parallax / optical baseline too small (near pure rotation or stationary camera)
  cheiralityFailed,     // Insufficient triangulated 3D points with positive depth in front of both cameras
  invalidIntrinsics,    // CameraIntrinsics missing, non-positive focal lengths, or invalid matrix
  uninitialized,        // Engine or service not initialized
}

extension RelativePoseStatusExtension on RelativePoseStatus {
  String get label {
    switch (this) {
      case RelativePoseStatus.success:
        return 'Relative Pose Recovered (6-DoF)';
      case RelativePoseStatus.insufficientMatches:
        return 'Insufficient Keypoint Correspondences';
      case RelativePoseStatus.essentialMatFailed:
        return 'Essential Matrix Estimation Failed';
      case RelativePoseStatus.insufficientInliers:
        return 'RANSAC Outlier Rejection: Insufficient Inliers';
      case RelativePoseStatus.lowParallax:
        return 'Degenerate Motion: Insufficient Parallax';
      case RelativePoseStatus.cheiralityFailed:
        return 'Cheirality Violation: Points Behind Camera';
      case RelativePoseStatus.invalidIntrinsics:
        return 'Invalid Camera Calibration Intrinsics';
      case RelativePoseStatus.uninitialized:
        return 'Pose Estimator Uninitialized';
    }
  }

  bool get isSuccess => this == RelativePoseStatus.success;
}

/// Structured relative 6-DoF camera pose result between two consecutive views.
///
/// CRITICAL NOTE: Monocular relative translation recovered via Essential Matrix
/// decomposition has an unknown scale (||t|| = 1.0). It must NEVER be treated
/// as metric movement or converted into floor map meters until metric scale
/// alignment is performed in Milestone 4.
class RelativePoseResult {
  final RelativePoseStatus status;
  final String statusMessage;

  // 3x3 Relative rotation matrix R (from frame 1 to frame 2)
  final List<List<double>>? rotationMatrix;

  // Relative unit translation vector t (||t|| = 1.0)
  final List<double>? translationUnitVector;

  // Euler angles derived from R in degrees
  final double? rollDeg;
  final double? pitchDeg;
  final double? yawDeg;

  // Verification telemetry
  final int inliersCount;
  final int totalCorrespondences;
  final double inlierRatio;
  final double averageParallaxPx;
  final double averageParallaxDeg;
  final int triangulatedPointsCount;
  final double positiveDepthRatio;

  // Scale disclaimer
  final bool isUnitScaleOnly;
  static const String scaleNotice =
      'Monocular camera translation has unknown unit scale (||t|| = 1.0) and requires scale alignment (Milestone 4) before metric coordinates can be computed.';

  // Intrinsics metadata
  final CalibrationSource? intrinsicsSource;
  final CalibrationConfidence? intrinsicsConfidence;
  final String algorithm;
  final DateTime timestamp;

  const RelativePoseResult({
    required this.status,
    required this.statusMessage,
    this.rotationMatrix,
    this.translationUnitVector,
    this.rollDeg,
    this.pitchDeg,
    this.yawDeg,
    this.inliersCount = 0,
    this.totalCorrespondences = 0,
    this.inlierRatio = 0.0,
    this.averageParallaxPx = 0.0,
    this.averageParallaxDeg = 0.0,
    this.triangulatedPointsCount = 0,
    this.positiveDepthRatio = 0.0,
    this.isUnitScaleOnly = true,
    this.intrinsicsSource,
    this.intrinsicsConfidence,
    this.algorithm = 'unspecified',
    required this.timestamp,
  });

  bool get isValid => status == RelativePoseStatus.success;

  /// Translation norm (always 1.0 for valid monocular relative pose, or 0.0 if invalid)
  double get translationNorm {
    if (translationUnitVector == null || translationUnitVector!.length != 3) {
      return 0.0;
    }
    final tx = translationUnitVector![0];
    final ty = translationUnitVector![1];
    final tz = translationUnitVector![2];
    return math.sqrt(tx * tx + ty * ty + tz * tz);
  }

  /// Factory for failed correspondence matches
  factory RelativePoseResult.insufficientMatches({
    required int matchCount,
    required int minRequired,
    CalibrationSource? source,
    CalibrationConfidence? confidence,
  }) {
    return RelativePoseResult(
      status: RelativePoseStatus.insufficientMatches,
      statusMessage:
          'Insufficient feature correspondences between frames ($matchCount found, minimum $minRequired required for 8-point Essential Matrix estimation).',
      totalCorrespondences: matchCount,
      intrinsicsSource: source,
      intrinsicsConfidence: confidence,
      timestamp: DateTime.now(),
    );
  }

  /// Factory for failed Essential matrix estimation
  factory RelativePoseResult.essentialMatFailed({
    required int totalCorrespondences,
    String? reason,
    CalibrationSource? source,
    CalibrationConfidence? confidence,
  }) {
    return RelativePoseResult(
      status: RelativePoseStatus.essentialMatFailed,
      statusMessage:
          'Essential matrix estimation failed: ${reason ?? "findEssentialMat returned degenerate matrix"}',
      totalCorrespondences: totalCorrespondences,
      intrinsicsSource: source,
      intrinsicsConfidence: confidence,
      timestamp: DateTime.now(),
    );
  }

  /// Factory for low parallax (degenerate pure rotation / stationary)
  factory RelativePoseResult.lowParallax({
    required double parallaxPx,
    required double minParallaxPx,
    required int totalCorrespondences,
    CalibrationSource? source,
    CalibrationConfidence? confidence,
  }) {
    return RelativePoseResult(
      status: RelativePoseStatus.lowParallax,
      statusMessage:
          'Insufficient optical baseline parallax (${parallaxPx.toStringAsFixed(2)} px < ${minParallaxPx.toStringAsFixed(2)} px threshold). '
          'Camera is stationary or undergoing pure rotation; monocular epipolar translation cannot be recovered reliably without baseline translation.',
      totalCorrespondences: totalCorrespondences,
      averageParallaxPx: parallaxPx,
      intrinsicsSource: source,
      intrinsicsConfidence: confidence,
      timestamp: DateTime.now(),
    );
  }

  /// Factory for failed cheirality test (points behind camera)
  factory RelativePoseResult.cheiralityFailed({
    required int triangulatedCount,
    required double positiveDepthRatio,
    required double minRequiredRatio,
    int inliers = 0,
    int total = 0,
    CalibrationSource? source,
    CalibrationConfidence? confidence,
  }) {
    return RelativePoseResult(
      status: RelativePoseStatus.cheiralityFailed,
      statusMessage:
          'Cheirality validation failed: only ${(positiveDepthRatio * 100).toStringAsFixed(1)}% of triangulated points lie in front of both cameras (${(minRequiredRatio * 100).toStringAsFixed(0)}% required).',
      inliersCount: inliers,
      totalCorrespondences: total,
      triangulatedPointsCount: triangulatedCount,
      positiveDepthRatio: positiveDepthRatio,
      intrinsicsSource: source,
      intrinsicsConfidence: confidence,
      timestamp: DateTime.now(),
    );
  }

  /// Factory for insufficient RANSAC inliers
  factory RelativePoseResult.insufficientInliers({
    required int inliers,
    required int minRequired,
    required int total,
    required double inlierRatio,
    CalibrationSource? source,
    CalibrationConfidence? confidence,
  }) {
    return RelativePoseResult(
      status: RelativePoseStatus.insufficientInliers,
      statusMessage:
          'RANSAC geometric verification rejected too many correspondences ($inliers inliers < $minRequired required, inlier ratio: ${(inlierRatio * 100).toStringAsFixed(1)}%).',
      inliersCount: inliers,
      totalCorrespondences: total,
      inlierRatio: inlierRatio,
      intrinsicsSource: source,
      intrinsicsConfidence: confidence,
      timestamp: DateTime.now(),
    );
  }

  /// Factory for invalid intrinsics
  factory RelativePoseResult.invalidIntrinsics({
    required String reason,
  }) {
    return RelativePoseResult(
      status: RelativePoseStatus.invalidIntrinsics,
      statusMessage: 'Invalid camera intrinsics: $reason',
      timestamp: DateTime.now(),
    );
  }

  /// Factory for successful relative pose estimation
  factory RelativePoseResult.success({
    required List<List<double>> rotationMatrix,
    required List<double> translationUnitVector,
    required double rollDeg,
    required double pitchDeg,
    required double yawDeg,
    required int inliersCount,
    required int totalCorrespondences,
    required double inlierRatio,
    required double averageParallaxPx,
    required double averageParallaxDeg,
    required int triangulatedPointsCount,
    required double positiveDepthRatio,
    CalibrationSource? intrinsicsSource,
    CalibrationConfidence? intrinsicsConfidence,
    String algorithm = 'unspecified',
  }) {
    // Ensure unit vector normalization
    final tx = translationUnitVector[0];
    final ty = translationUnitVector[1];
    final tz = translationUnitVector[2];
    final norm = math.sqrt(tx * tx + ty * ty + tz * tz);
    final normT = norm > 1e-9
        ? [tx / norm, ty / norm, tz / norm]
        : [0.0, 0.0, 1.0];

    return RelativePoseResult(
      status: RelativePoseStatus.success,
      statusMessage:
          'Relative 6-DoF pose successfully estimated via $algorithm. Inliers: $inliersCount/$totalCorrespondences (${(inlierRatio * 100).toStringAsFixed(1)}%). Positive depth: ${(positiveDepthRatio * 100).toStringAsFixed(1)}%. Note: Translation has unit scale only.',
      rotationMatrix: rotationMatrix,
      translationUnitVector: normT,
      rollDeg: rollDeg,
      pitchDeg: pitchDeg,
      yawDeg: yawDeg,
      inliersCount: inliersCount,
      totalCorrespondences: totalCorrespondences,
      inlierRatio: inlierRatio,
      averageParallaxPx: averageParallaxPx,
      averageParallaxDeg: averageParallaxDeg,
      triangulatedPointsCount: triangulatedPointsCount,
      positiveDepthRatio: positiveDepthRatio,
      isUnitScaleOnly: true,
      intrinsicsSource: intrinsicsSource,
      intrinsicsConfidence: intrinsicsConfidence,
      algorithm: algorithm,
      timestamp: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'status': status.name,
        'statusMessage': statusMessage,
        'isValid': isValid,
        'rotationMatrix': rotationMatrix,
        'translationUnitVector': translationUnitVector,
        'rollDeg': rollDeg,
        'pitchDeg': pitchDeg,
        'yawDeg': yawDeg,
        'inliersCount': inliersCount,
        'totalCorrespondences': totalCorrespondences,
        'inlierRatio': inlierRatio,
        'averageParallaxPx': averageParallaxPx,
        'averageParallaxDeg': averageParallaxDeg,
        'triangulatedPointsCount': triangulatedPointsCount,
        'positiveDepthRatio': positiveDepthRatio,
        'isUnitScaleOnly': isUnitScaleOnly,
        'scaleNotice': scaleNotice,
        'intrinsicsSource': intrinsicsSource?.name,
        'intrinsicsConfidence': intrinsicsConfidence?.name,
        'algorithm': algorithm,
        'timestamp': timestamp.toIso8601String(),
      };

  factory RelativePoseResult.fromJson(Map<String, dynamic> json) {
    final statusStr = json['status'] as String? ?? 'uninitialized';
    final status = RelativePoseStatus.values.firstWhere(
      (e) => e.name == statusStr,
      orElse: () => RelativePoseStatus.uninitialized,
    );

    List<List<double>>? rotMat;
    if (json['rotationMatrix'] != null) {
      final rawList = json['rotationMatrix'] as List;
      rotMat = rawList.map<List<double>>((row) {
        return (row as List).map<double>((e) => (e as num).toDouble()).toList();
      }).toList();
    }

    List<double>? transVec;
    if (json['translationUnitVector'] != null) {
      transVec = (json['translationUnitVector'] as List)
          .map<double>((e) => (e as num).toDouble())
          .toList();
    }

    return RelativePoseResult(
      status: status,
      statusMessage: json['statusMessage'] as String? ?? '',
      rotationMatrix: rotMat,
      translationUnitVector: transVec,
      rollDeg: (json['rollDeg'] as num?)?.toDouble(),
      pitchDeg: (json['pitchDeg'] as num?)?.toDouble(),
      yawDeg: (json['yawDeg'] as num?)?.toDouble(),
      inliersCount: json['inliersCount'] as int? ?? 0,
      totalCorrespondences: json['totalCorrespondences'] as int? ?? 0,
      inlierRatio: (json['inlierRatio'] as num?)?.toDouble() ?? 0.0,
      averageParallaxPx: (json['averageParallaxPx'] as num?)?.toDouble() ?? 0.0,
      averageParallaxDeg: (json['averageParallaxDeg'] as num?)?.toDouble() ?? 0.0,
      triangulatedPointsCount: json['triangulatedPointsCount'] as int? ?? 0,
      positiveDepthRatio: (json['positiveDepthRatio'] as num?)?.toDouble() ?? 0.0,
      isUnitScaleOnly: json['isUnitScaleOnly'] as bool? ?? true,
      intrinsicsSource: json['intrinsicsSource'] != null
          ? CalibrationSource.values.firstWhere(
              (e) => e.name == json['intrinsicsSource'],
              orElse: () => CalibrationSource.approximateDefault,
            )
          : null,
      intrinsicsConfidence: json['intrinsicsConfidence'] != null
          ? CalibrationConfidence.values.firstWhere(
              (e) => e.name == json['intrinsicsConfidence'],
              orElse: () => CalibrationConfidence.approximate,
            )
          : null,
      algorithm: json['algorithm'] as String? ?? 'unspecified',
      timestamp: json['timestamp'] != null
          ? DateTime.tryParse(json['timestamp'] as String) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  @override
  String toString() {
    if (!isValid) {
      return 'RelativePoseResult(status: ${status.name}, msg: $statusMessage)';
    }
    return 'RelativePoseResult(status: success, '
        'rot: [R:${rollDeg?.toStringAsFixed(1)}°, P:${pitchDeg?.toStringAsFixed(1)}°, Y:${yawDeg?.toStringAsFixed(1)}°], '
        't: [${translationUnitVector?.map((e) => e.toStringAsFixed(3)).join(', ')}] (unit scale), '
        'inliers: $inliersCount/$totalCorrespondences, '
        'parallax: ${averageParallaxPx.toStringAsFixed(1)}px, '
        'posDepth: ${(positiveDepthRatio * 100).toStringAsFixed(0)}%)';
  }
}
