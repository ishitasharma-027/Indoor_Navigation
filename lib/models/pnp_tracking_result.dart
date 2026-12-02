/// Tracking status of the 6-DoF monocular visual SLAM system.
enum PnpTrackingStatus {
  tracking,                 // High confidence tracking (>= 12 inliers, low reprojection error)
  degraded,                 // Degraded tracking (8 to 11 inliers, caution recommended)
  relocalizationRequired,   // Insufficient inliers (less than 8 inliers; relocalization required)
  lost,                     // PnP solver failed or tracking lost completely
  uninitialized,            // Map not yet initialized from initial keyframe pair
}

extension PnpTrackingStatusExtension on PnpTrackingStatus {
  String get label {
    switch (this) {
      case PnpTrackingStatus.tracking:
        return '6-DoF Visual Tracking (High Confidence)';
      case PnpTrackingStatus.degraded:
        return '6-DoF Visual Tracking (Degraded / Low Inliers)';
      case PnpTrackingStatus.relocalizationRequired:
        return 'Tracking Weak: Relocalization Required';
      case PnpTrackingStatus.lost:
        return 'Visual Tracking Lost';
      case PnpTrackingStatus.uninitialized:
        return 'SLAM Map Uninitialized (Keyframe Pair Required)';
    }
  }

  bool get isTracking => this == PnpTrackingStatus.tracking || this == PnpTrackingStatus.degraded;
  bool get isLost => this == PnpTrackingStatus.lost || this == PnpTrackingStatus.relocalizationRequired;
}

/// Structured result of camera pose tracking against the 3D sparse map via solvePnPRansac.
///
/// Coordinate Conventions:
/// - $T_{cw} = [R_{cw} \mid t_{cw}]$: World-to-Camera transformation: $X_c = R_{cw} X_w + t_{cw}$.
/// - $T_{wc} = [R_{wc} \mid t_{wc}]$: Camera-to-World transformation: $X_w = R_{wc} X_c + t_{wc}$.
/// - Camera center in world space is given by $t_{wc} = -R_{cw}^T t_{cw}$.
/// - Euler angles (Roll, Pitch, Yaw) describe camera orientation in the SLAM world frame.
class PnpTrackingResult {
  final PnpTrackingStatus status;
  final String statusMessage;
  final bool isValid;

  // 6-DoF Pose
  final List<List<double>>? rCw; // 3x3 World-to-Camera
  final List<double>? tCw;       // 3x1 World-to-Camera
  final List<List<double>>? rWc; // 3x3 Camera-to-World
  final List<double>? tWc;       // 3x1 Camera Center in World

  // Euler angles in degrees
  final double? rollDeg;
  final double? pitchDeg;
  final double? yawDeg;

  // Telemetry
  final int inliersCount;
  final int totalCorrespondences;
  final double inlierRatio;
  final double meanReprojectionErrorPx;
  final List<int> inlierIndices;
  final double processingTimeMs;
  final int activeMapPointsCount;
  final DateTime timestamp;

  const PnpTrackingResult({
    required this.status,
    required this.statusMessage,
    this.isValid = false,
    this.rCw,
    this.tCw,
    this.rWc,
    this.tWc,
    this.rollDeg,
    this.pitchDeg,
    this.yawDeg,
    this.inliersCount = 0,
    this.totalCorrespondences = 0,
    this.inlierRatio = 0.0,
    this.meanReprojectionErrorPx = 0.0,
    this.inlierIndices = const [],
    this.processingTimeMs = 0.0,
    this.activeMapPointsCount = 0,
    required this.timestamp,
  });

  factory PnpTrackingResult.uninitialized({String? message}) {
    return PnpTrackingResult(
      status: PnpTrackingStatus.uninitialized,
      statusMessage: message ?? 'Sparse map is empty. Initialize from two consecutive keyframes first.',
      isValid: false,
      timestamp: DateTime.now(),
    );
  }

  factory PnpTrackingResult.lost({
    required String reason,
    int correspondences = 0,
    int inliers = 0,
    int activeMapPoints = 0,
    double processingTimeMs = 0.0,
  }) {
    return PnpTrackingResult(
      status: PnpTrackingStatus.lost,
      statusMessage: 'PnP tracking failed: $reason',
      isValid: false,
      totalCorrespondences: correspondences,
      inliersCount: inliers,
      activeMapPointsCount: activeMapPoints,
      processingTimeMs: processingTimeMs,
      timestamp: DateTime.now(),
    );
  }

  factory PnpTrackingResult.success({
    required List<List<double>> rCw,
    required List<double> tCw,
    required List<List<double>> rWc,
    required List<double> tWc,
    required double rollDeg,
    required double pitchDeg,
    required double yawDeg,
    required int inliersCount,
    required int totalCorrespondences,
    required double inlierRatio,
    required double meanReprojectionErrorPx,
    required List<int> inlierIndices,
    required double processingTimeMs,
    required int activeMapPointsCount,
  }) {
    final status = inliersCount >= 12
        ? PnpTrackingStatus.tracking
        : PnpTrackingStatus.degraded;

    final msg = status == PnpTrackingStatus.tracking
        ? '6-DoF pose tracked via solvePnPRansac ($inliersCount/$totalCorrespondences inliers, err: ${meanReprojectionErrorPx.toStringAsFixed(2)} px)'
        : '6-DoF pose tracking degraded ($inliersCount inliers, minimum 12 recommended)';

    return PnpTrackingResult(
      status: status,
      statusMessage: msg,
      isValid: true,
      rCw: rCw,
      tCw: tCw,
      rWc: rWc,
      tWc: tWc,
      rollDeg: rollDeg,
      pitchDeg: pitchDeg,
      yawDeg: yawDeg,
      inliersCount: inliersCount,
      totalCorrespondences: totalCorrespondences,
      inlierRatio: inlierRatio,
      meanReprojectionErrorPx: meanReprojectionErrorPx,
      inlierIndices: inlierIndices,
      processingTimeMs: processingTimeMs,
      activeMapPointsCount: activeMapPointsCount,
      timestamp: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'status': status.name,
        'statusMessage': statusMessage,
        'isValid': isValid,
        'rCw': rCw,
        'tCw': tCw,
        'rWc': rWc,
        'tWc': tWc,
        'rollDeg': rollDeg,
        'pitchDeg': pitchDeg,
        'yawDeg': yawDeg,
        'inliersCount': inliersCount,
        'totalCorrespondences': totalCorrespondences,
        'inlierRatio': inlierRatio,
        'meanReprojectionErrorPx': meanReprojectionErrorPx,
        'inlierIndices': inlierIndices,
        'processingTimeMs': processingTimeMs,
        'activeMapPointsCount': activeMapPointsCount,
        'timestamp': timestamp.toIso8601String(),
      };

  factory PnpTrackingResult.fromJson(Map<String, dynamic> json) {
    final statusStr = json['status'] as String? ?? 'lost';
    final status = PnpTrackingStatus.values.firstWhere(
      (e) => e.name == statusStr,
      orElse: () => PnpTrackingStatus.lost,
    );

    List<List<double>>? parseMat(dynamic val) {
      if (val == null) return null;
      return (val as List).map<List<double>>((row) {
        return (row as List).map<double>((e) => (e as num).toDouble()).toList();
      }).toList();
    }

    List<double>? parseVec(dynamic val) {
      if (val == null) return null;
      return (val as List).map<double>((e) => (e as num).toDouble()).toList();
    }

    return PnpTrackingResult(
      status: status,
      statusMessage: json['statusMessage'] as String? ?? '',
      isValid: json['isValid'] as bool? ?? false,
      rCw: parseMat(json['rCw']),
      tCw: parseVec(json['tCw']),
      rWc: parseMat(json['rWc']),
      tWc: parseVec(json['tWc']),
      rollDeg: (json['rollDeg'] as num?)?.toDouble(),
      pitchDeg: (json['pitchDeg'] as num?)?.toDouble(),
      yawDeg: (json['yawDeg'] as num?)?.toDouble(),
      inliersCount: json['inliersCount'] as int? ?? 0,
      totalCorrespondences: json['totalCorrespondences'] as int? ?? 0,
      inlierRatio: (json['inlierRatio'] as num?)?.toDouble() ?? 0.0,
      meanReprojectionErrorPx: (json['meanReprojectionErrorPx'] as num?)?.toDouble() ?? 0.0,
      inlierIndices: (json['inlierIndices'] as List<dynamic>?)?.cast<int>() ?? const [],
      processingTimeMs: (json['processingTimeMs'] as num?)?.toDouble() ?? 0.0,
      activeMapPointsCount: json['activeMapPointsCount'] as int? ?? 0,
      timestamp: json['timestamp'] != null
          ? DateTime.tryParse(json['timestamp'] as String) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  @override
  String toString() {
    if (!isValid) return 'PnpTrackingResult(status: ${status.name}, msg: $statusMessage)';
    return 'PnpTrackingResult(status: ${status.name}, '
        'pos: [${tWc?.map((e) => e.toStringAsFixed(2)).join(', ')}], '
        'rot: [R:${rollDeg?.toStringAsFixed(1)}°, P:${pitchDeg?.toStringAsFixed(1)}°, Y:${yawDeg?.toStringAsFixed(1)}°], '
        'inliers: $inliersCount/$totalCorrespondences, err: ${meanReprojectionErrorPx.toStringAsFixed(2)}px)';
  }
}
