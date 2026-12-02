import 'dart:math' as math;
import 'building.dart';

/// User position and heading state in the 2D floor metric system.
class UserPose {
  final double x;
  final double y;
  final double headingRad; // Direction user is facing in radians (0 = East, pi/2 = South, etc.)
  final String floorId;
  final double confidence; // 0.0 to 1.0
  final DateTime timestamp;

  const UserPose({
    required this.x,
    required this.y,
    this.headingRad = 0.0,
    required this.floorId,
    this.confidence = 1.0,
    required this.timestamp,
  });

  double get headingDegrees => headingRad * 180.0 / math.pi;

  UserPose copyWith({
    double? x,
    double? y,
    double? headingRad,
    String? floorId,
    double? confidence,
    DateTime? timestamp,
  }) {
    return UserPose(
      x: x ?? this.x,
      y: y ?? this.y,
      headingRad: headingRad ?? this.headingRad,
      floorId: floorId ?? this.floorId,
      confidence: confidence ?? this.confidence,
      timestamp: timestamp ?? this.timestamp,
    );
  }

  @override
  String toString() =>
      'UserPose(x: ${x.toStringAsFixed(1)}, y: ${y.toStringAsFixed(1)}, floor: $floorId, conf: ${(confidence * 100).toStringAsFixed(0)}%)';
}

/// Tracking status of the visual camera SLAM system.
enum VisualTrackingState {
  uninitialized,
  searchingLandmark,
  trackingGood,
  trackingWeak,
  lost,
  demoMode,
}

extension VisualTrackingStateExtension on VisualTrackingState {
  String get label {
    switch (this) {
      case VisualTrackingState.uninitialized:
        return 'Camera Initializing';
      case VisualTrackingState.searchingLandmark:
        return 'Scanning for Visual Landmarks';
      case VisualTrackingState.trackingGood:
        return 'Visual Tracking: High Confidence';
      case VisualTrackingState.trackingWeak:
        return 'Visual Tracking: Low Confidence';
      case VisualTrackingState.lost:
        return 'Tracking Lost - Re-localizing';
      case VisualTrackingState.demoMode:
        return 'Demo Mode (Simulated Walk)';
    }
  }

  bool get isReliable => this == VisualTrackingState.trackingGood;
}

/// Explicit stair-transition lifecycle for camera-based cross-floor navigation.
enum StairTransitionPhase {
  none,
  approachingStaircase,
  climbingStairs,
  reachedLanding,
  reacquiringOnDestFloor,
  resumingGuidance,
}

extension StairTransitionPhaseExtension on StairTransitionPhase {
  String get label {
    switch (this) {
      case StairTransitionPhase.none:
        return 'Standard Corridor Tracking';
      case StairTransitionPhase.approachingStaircase:
        return 'Approaching Verified Staircase';
      case StairTransitionPhase.climbingStairs:
        return 'Entering / Climbing Stairs';
      case StairTransitionPhase.reachedLanding:
        return 'Destination Landing Reached';
      case StairTransitionPhase.reacquiringOnDestFloor:
        return 'Reacquiring Destination Floor';
      case StairTransitionPhase.resumingGuidance:
        return 'Floor Confirmed — Resuming Guidance';
    }
  }

  bool get isActiveTransition => this != StairTransitionPhase.none;
  bool get suppressesTurnGuidance =>
      this == StairTransitionPhase.climbingStairs ||
      this == StairTransitionPhase.reachedLanding ||
      this == StairTransitionPhase.reacquiringOnDestFloor;
}

/// Result of matching live camera frame against stored landmark descriptors.
class VisualLocalizationResult {
  final bool isMatched;
  final VisualLandmark? matchedLandmark;
  final double confidence; // 0.0 to 1.0
  final int goodMatches;
  final int totalMatches;
  final UserPose? estimatedPose;
  final String statusMessage;
  final DateTime timestamp;

  const VisualLocalizationResult({
    required this.isMatched,
    this.matchedLandmark,
    this.confidence = 0.0,
    this.goodMatches = 0,
    this.totalMatches = 0,
    this.estimatedPose,
    required this.statusMessage,
    required this.timestamp,
  });

  factory VisualLocalizationResult.unmatched(String reason) {
    return VisualLocalizationResult(
      isMatched: false,
      confidence: 0.0,
      goodMatches: 0,
      totalMatches: 0,
      statusMessage: reason,
      timestamp: DateTime.now(),
    );
  }
}

/// Visual odometry step between consecutive frames.
class VisualOdometryStep {
  final double dx;
  final double dy;
  final double dTheta;
  final int inliers;
  final String trackingQuality; // 'good', 'weak', 'lost', 'blurred'
  final bool isBlurred;
  final double blurScore;

  const VisualOdometryStep({
    required this.dx,
    required this.dy,
    required this.dTheta,
    required this.inliers,
    required this.trackingQuality,
    this.isBlurred = false,
    this.blurScore = 100.0,
  });

  bool get isSuccessful =>
      !isBlurred && inliers >= 6 && trackingQuality != 'lost' && trackingQuality != 'blurred';
}
