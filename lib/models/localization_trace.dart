/// Timestamped diagnostic trace record for live camera localization and routing.
class LocalizationTraceEntry {
  final DateTime timestamp;
  final int elapsedFromStartMs;
  final String eventType; // 'frame', 'landmark_check', 'pose_update', 'route_calc', 'reroute', 'instruction', 'ground_truth'
  final String? matchedLandmarkId;
  final String? matchedLandmarkName;
  final int inliers;
  final int goodMatches;
  final double confidence;
  final String? floorId;
  final double? x;
  final double? y;
  final double? headingDeg;
  final String? routeSegment;
  final String? displayedInstruction;
  final bool accepted;
  final String? rejectionReason;
  final int? durationMs;

  const LocalizationTraceEntry({
    required this.timestamp,
    required this.elapsedFromStartMs,
    required this.eventType,
    this.matchedLandmarkId,
    this.matchedLandmarkName,
    this.inliers = 0,
    this.goodMatches = 0,
    this.confidence = 0.0,
    this.floorId,
    this.x,
    this.y,
    this.headingDeg,
    this.routeSegment,
    this.displayedInstruction,
    required this.accepted,
    this.rejectionReason,
    this.durationMs,
  });

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'elapsedMs': elapsedFromStartMs,
        'eventType': eventType,
        if (matchedLandmarkId != null) 'matchedLandmarkId': matchedLandmarkId,
        if (matchedLandmarkName != null) 'matchedLandmarkName': matchedLandmarkName,
        'inliers': inliers,
        'goodMatches': goodMatches,
        'confidence': double.parse(confidence.toStringAsFixed(3)),
        if (floorId != null) 'floorId': floorId,
        if (x != null) 'x': double.parse(x!.toStringAsFixed(1)),
        if (y != null) 'y': double.parse(y!.toStringAsFixed(1)),
        if (headingDeg != null) 'headingDeg': double.parse(headingDeg!.toStringAsFixed(1)),
        if (routeSegment != null) 'routeSegment': routeSegment,
        if (displayedInstruction != null) 'displayedInstruction': displayedInstruction,
        'accepted': accepted,
        if (rejectionReason != null) 'rejectionReason': rejectionReason,
        if (durationMs != null) 'durationMs': durationMs,
      };
}

/// Comparison record between a user-selected ground-truth checkpoint and live pose estimate.
class GroundTruthCheckpointRecord {
  final DateTime timestamp;
  final String expectedName;
  final String expectedFloorId;
  final double expectedX;
  final double expectedY;
  final String? estimatedFloorId;
  final double? estimatedX;
  final double? estimatedY;
  final double? mapUnitError;
  final bool floorMatched;
  final String? lastMatchedLandmark;

  const GroundTruthCheckpointRecord({
    required this.timestamp,
    required this.expectedName,
    required this.expectedFloorId,
    required this.expectedX,
    required this.expectedY,
    this.estimatedFloorId,
    this.estimatedX,
    this.estimatedY,
    this.mapUnitError,
    required this.floorMatched,
    this.lastMatchedLandmark,
  });

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'expectedName': expectedName,
        'expectedFloorId': expectedFloorId,
        'expectedX': expectedX,
        'expectedY': expectedY,
        'estimatedFloorId': estimatedFloorId,
        'estimatedX': estimatedX,
        'estimatedY': estimatedY,
        if (mapUnitError != null) 'mapUnitError': double.parse(mapUnitError!.toStringAsFixed(1)),
        'floorMatched': floorMatched,
        if (lastMatchedLandmark != null) 'lastMatchedLandmark': lastMatchedLandmark,
      };
}
