import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import '../models/building.dart';
import '../models/visual_slam_state.dart';
import 'opencv_service.dart';

/// Result of matching live camera query against stored visual landmarks.
class LandmarkMatchResult {
  final bool isMatched;
  final VisualLandmark? matchedLandmark;
  final double confidence; // 0.0 to 1.0 (continuous data-driven score)
  final int goodMatches;
  final int totalMatches;
  final int inliers;
  final double inlierRatio;
  final double estimatedLateralOffsetMeters;
  final double uncertaintyMeters;
  final String statusMessage;
  final DateTime timestamp;
  final int extractMs;
  final int matchMs;
  final int candidateCount;
  final String? rejectionReason;
  final String? rejectionCode;

  const LandmarkMatchResult({
    required this.isMatched,
    this.matchedLandmark,
    this.confidence = 0.0,
    this.goodMatches = 0,
    this.totalMatches = 0,
    this.inliers = 0,
    this.inlierRatio = 0.0,
    this.estimatedLateralOffsetMeters = 0.0,
    this.uncertaintyMeters = 5.0,
    required this.statusMessage,
    required this.timestamp,
    this.extractMs = 0,
    this.matchMs = 0,
    this.candidateCount = 0,
    this.rejectionReason,
    this.rejectionCode,
  });

  factory LandmarkMatchResult.unmatched(
    String reason, {
    int extractMs = 0,
    int matchMs = 0,
    int candidateCount = 0,
    int goodMatches = 0,
    int inliers = 0,
    double confidence = 0.0,
    String? rejectionCode,
  }) {
    return LandmarkMatchResult(
      isMatched: false,
      goodMatches: goodMatches,
      inliers: inliers,
      confidence: confidence,
      statusMessage: reason,
      timestamp: DateTime.now(),
      uncertaintyMeters: 99.0,
      extractMs: extractMs,
      matchMs: matchMs,
      candidateCount: candidateCount,
      rejectionReason: reason,
      rejectionCode: rejectionCode,
    );
  }
}

/// Dedicated Computer Vision Landmark Recognition Service.
///
/// Kept strictly separate from the SLAM engine. Compares live camera frames against
/// stored reference landmark descriptors using OpenCV ORB feature extraction and
/// Hamming distance matching with Lowe's ratio test and RANSAC geometric verification.
class VisionService {
  static VisionService? _instance;
  static VisionService get instance => _instance ??= VisionService._();

  VisionService._();

  final OpenCvService _openCv = OpenCvService.instance;
  final Map<String, Uint8List> _decodedDescriptorCache = {};
  final Set<String> _registeredNativeIds = {};
  Future<void>? _inFlightRegistration;

  static bool _isStrongerMatch(
    DescriptorMatchResult candidate,
    double bestConfidence,
    int bestInliers,
    int bestGoodMatches,
  ) {
    if (candidate.confidence > bestConfidence + 0.005) return true;
    if ((candidate.confidence - bestConfidence).abs() <= 0.005) {
      if (candidate.inliers != bestInliers) {
        return candidate.inliers > bestInliers;
      }
      if (candidate.goodMatches != bestGoodMatches) {
        return candidate.goodMatches > bestGoodMatches;
      }
    }
    return false;
  }

  // Strict geometric verification thresholds
  static const int minGoodMatchesThreshold = 12;
  static const int minInliersThreshold = 15;
  static const double minInlierRatioThreshold = 0.40;
  static const double minConfidenceThreshold = 0.50;

  Uint8List? _getTrainBytes(VisualLandmark landmark) {
    final b64 = landmark.descriptorBase64;
    if (b64 == null || landmark.descriptorRows == 0) return null;
    final cached = _decodedDescriptorCache[landmark.id];
    if (cached != null) return cached;
    try {
      final decoded = base64Decode(b64);
      _decodedDescriptorCache[landmark.id] = decoded;
      return decoded;
    } catch (_) {
      return null;
    }
  }

  /// Pre-decodes and registers landmarks in native OpenCV memory for fast single-call matching.
  Future<void> registerLandmarks(List<VisualLandmark> landmarks) async {
    final prev = _inFlightRegistration;
    if (prev != null) {
      await prev;
    }
    final Future<void> job = () async {
      final payload = <Map<String, dynamic>>[];
      final ids = <String>[];
      for (final lm in landmarks) {
        final bytes = _getTrainBytes(lm);
        if (bytes == null) continue;
        final pts = <double>[];
        for (final kp in lm.keypoints) {
          pts.add(kp.x);
          pts.add(kp.y);
        }
        payload.add({
          'id': lm.id,
          'trainDescriptors': bytes,
          'trainRows': lm.descriptorRows,
          'trainCols': lm.descriptorCols,
          if (pts.isNotEmpty) 'trainPoints': pts,
        });
        ids.add(lm.id);
      }
      if (payload.isEmpty) return;
      final ok = await _openCv.registerLandmarks(payload);
      _registeredNativeIds.clear();
      if (ok) {
        _registeredNativeIds.addAll(ids);
      }
    }();
    _inFlightRegistration = job;
    try {
      await job;
    } finally {
      if (identical(_inFlightRegistration, job)) {
        _inFlightRegistration = null;
      }
    }
  }

  /// Extracts query ORB features once so callers can evaluate multiple candidate sets without duplicate extraction.
  Future<FeatureExtractionResult> extractQueryFeatures({
    required Uint8List frameBytes,
    bool isYuv = false,
    int? width,
    int? height,
    int? bytesPerRow,
    int rotationDegrees = 0,
  }) {
    return _openCv.extractFeatures(
      frameBytes,
      isYuv: isYuv,
      width: width,
      height: height,
      bytesPerRow: bytesPerRow,
      rotationDegrees: rotationDegrees,
    );
  }

  /// Compares live camera frame bytes against a list of landmarks on the floor.
  /// Rejects unreliable or ambiguous matches and returns the highest-confidence geometrically verified landmark.
  Future<LandmarkMatchResult> matchLandmarks({
    required Uint8List frameBytes,
    required List<VisualLandmark> landmarksOnFloor,
    bool isYuv = false,
    int? width,
    int? height,
    int? bytesPerRow,
    int rotationDegrees = 0,
    UserPose? currentPose,
  }) async {
    if (landmarksOnFloor.isEmpty) {
      return LandmarkMatchResult.unmatched(
        'No reference landmarks registered on this floor.',
        rejectionCode: 'no_reference_descriptors',
      );
    }

    final extractWatch = Stopwatch()..start();
    final queryExtraction = await extractQueryFeatures(
      frameBytes: frameBytes,
      isYuv: isYuv,
      width: width,
      height: height,
      bytesPerRow: bytesPerRow,
      rotationDegrees: rotationDegrees,
    );
    extractWatch.stop();

    return matchExtractedFeatures(
      queryExtraction: queryExtraction,
      landmarks: landmarksOnFloor,
      width: width,
      height: height,
      rotationDegrees: rotationDegrees,
      currentPose: currentPose,
      extractMs: extractWatch.elapsedMilliseconds,
    );
  }

  /// Matches an already-extracted query frame against [landmarks], avoiding redundant ORB extractions.
  Future<LandmarkMatchResult> matchExtractedFeatures({
    required FeatureExtractionResult queryExtraction,
    required List<VisualLandmark> landmarks,
    int? width,
    int? height,
    int rotationDegrees = 0,
    UserPose? currentPose,
    int extractMs = 0,
  }) async {
    if (landmarks.isEmpty) {
      return LandmarkMatchResult.unmatched(
        'No reference landmarks registered on this floor.',
        extractMs: extractMs,
        rejectionCode: 'no_reference_descriptors',
      );
    }

    if (queryExtraction.isBlurred && queryExtraction.keypointsCount < 20) {
      return LandmarkMatchResult.unmatched(
        'Motion blur detected — hold camera steady to recognize landmarks.',
        extractMs: extractMs,
        rejectionCode: 'blurred',
      );
    }
    if (!queryExtraction.isSuccess || queryExtraction.keypointsCount < 6) {
      return LandmarkMatchResult.unmatched(
        'Insufficient visual keypoints detected in camera frame (${queryExtraction.keypointsCount} found).',
        extractMs: extractMs,
        rejectionCode: 'no_features',
      );
    }

    final matchWatch = Stopwatch()..start();

    // Spatial Proximity Optimization: Prioritize landmarks closest to user's known position
    final sortedLandmarks = List<VisualLandmark>.from(landmarks);
    if (currentPose != null) {
      sortedLandmarks.sort((a, b) {
        final da = (a.x - currentPose.x) * (a.x - currentPose.x) + (a.y - currentPose.y) * (a.y - currentPose.y);
        final db = (b.x - currentPose.x) * (b.x - currentPose.x) + (b.y - currentPose.y) * (b.y - currentPose.y);
        return da.compareTo(db);
      });
    }

    // Wait if a native landmark registration call is mid-flight, then use batch matching when available.
    if (_inFlightRegistration != null) {
      await _inFlightRegistration;
    }
    Map<String, DescriptorMatchResult>? batchResults;
    final allRegistered = sortedLandmarks.every((l) => _registeredNativeIds.contains(l.id));
    if (allRegistered) {
      batchResults = await _openCv.matchRegisteredLandmarks(
        queryDescriptors: queryExtraction.descriptorBytes,
        queryRows: queryExtraction.descriptorRows,
        queryKeypoints: queryExtraction.keypoints,
        candidateIds: sortedLandmarks.map((l) => l.id).toList(),
      );
      if (batchResults == null) {
        // Native cache was invalidated or incomplete; drop stale IDs so we don't repeat cache misses.
        _registeredNativeIds.clear();
      }
    }

    VisualLandmark? bestLandmark;
    double highestConfidence = 0.0;
    int bestGoodMatches = 0;
    int bestTotalMatches = 0;
    int bestInliers = 0;
    double bestInlierRatio = 0.0;
    double bestOffset = 0.0;
    double bestUncertainty = 99.0;

    VisualLandmark? secondBestLandmark;
    double secondHighestConfidence = 0.0;
    int secondBestInliers = 0;
    int secondBestGoodMatches = 0;

    int peakRejectedInliers = 0;
    int peakRejectedGood = 0;
    double peakRejectedConfidence = 0.0;
    int evaluatedCount = 0;

    final imgW = (rotationDegrees == 90 || rotationDegrees == 270)
        ? ((height != null && height > 0) ? height.toDouble() : 640.0)
        : ((width != null && width > 0) ? width.toDouble() : 640.0);

    for (final landmark in sortedLandmarks) {
      DescriptorMatchResult matchResult;
      if (batchResults != null) {
        evaluatedCount++;
        final hit = batchResults[landmark.id];
        if (hit == null) continue;
        matchResult = hit;
      } else {
        final trainBytes = _getTrainBytes(landmark);
        if (trainBytes == null) continue;
        evaluatedCount++;
        matchResult = await _openCv.matchDescriptorsWithRansac(
          queryDescriptors: queryExtraction.descriptorBytes,
          queryRows: queryExtraction.descriptorRows,
          trainDescriptors: trainBytes,
          trainRows: landmark.descriptorRows,
          queryKeypoints: queryExtraction.keypoints,
          trainKeypoints: landmark.keypoints,
          descriptorCols: landmark.descriptorCols,
        );
      }

      if (matchResult.confidence > peakRejectedConfidence) {
        peakRejectedConfidence = matchResult.confidence;
        peakRejectedInliers = matchResult.inliers;
        peakRejectedGood = matchResult.goodMatches;
      }

      // Verify that match meets Lowe ratio AND geometric RANSAC inliers thresholds
      if (matchResult.isMatched &&
          matchResult.goodMatches >= minGoodMatchesThreshold &&
          matchResult.inliers >= minInliersThreshold &&
          matchResult.inlierRatio >= minInlierRatioThreshold &&
          matchResult.confidence >= minConfidenceThreshold) {
        if (_isStrongerMatch(
          matchResult,
          highestConfidence,
          bestInliers,
          bestGoodMatches,
        )) {
          secondHighestConfidence = highestConfidence;
          secondBestInliers = bestInliers;
          secondBestGoodMatches = bestGoodMatches;
          secondBestLandmark = bestLandmark;

          highestConfidence = matchResult.confidence;
          bestGoodMatches = matchResult.goodMatches;
          bestTotalMatches = matchResult.totalMatches;
          bestInliers = matchResult.inliers;
          bestInlierRatio = matchResult.inlierRatio;
          bestLandmark = landmark;

          if (queryExtraction.keypoints.isNotEmpty) {
            double sumX = 0.0;
            for (final kp in queryExtraction.keypoints) {
              sumX += kp.x;
            }
            final avgX = sumX / queryExtraction.keypoints.length;
            bestOffset = ((avgX - (imgW / 2)) / (imgW / 2) * 1.5).clamp(-2.0, 2.0);
          } else {
            bestOffset = 0.0;
          }

          bestUncertainty = (0.5 + 2.5 * (1.0 - matchResult.confidence)).clamp(0.4, 3.5);

          // Early termination ONLY when not using cached batch AND rock-solid
          if (batchResults == null && bestInliers >= 35 && highestConfidence >= 0.75) {
            break;
          }
        } else if (_isStrongerMatch(
          matchResult,
          secondHighestConfidence,
          secondBestInliers,
          secondBestGoodMatches,
        )) {
          secondHighestConfidence = matchResult.confidence;
          secondBestInliers = matchResult.inliers;
          secondBestGoodMatches = matchResult.goodMatches;
          secondBestLandmark = landmark;
        }
      }
    }

    matchWatch.stop();
    final matchMs = matchWatch.elapsedMilliseconds;

    // 3. Ambiguity Rejection:
    // Multi-angle reference images anchored at the SAME physical node/zone are reinforcing
    // evidence, not ambiguity. Only reject when two *distinct* locations tie closely without
    // clear geometric dominance by the best match.
    if (bestLandmark != null && secondBestLandmark != null && secondBestInliers >= 14) {
      final sameFloor = bestLandmark.floorId == secondBestLandmark.floorId;
      final sameNode = bestLandmark.associatedNodeId != null &&
          bestLandmark.associatedNodeId == secondBestLandmark.associatedNodeId;
      final dx = bestLandmark.x - secondBestLandmark.x;
      final dy = bestLandmark.y - secondBestLandmark.y;
      final closeSpatial = sameFloor && (dx * dx + dy * dy <= 60.0 * 60.0);
      final isDistinctLocation = !sameFloor || (!sameNode && !closeSpatial);
      final clearlyDominates = (bestInliers >= secondBestInliers + 10 && bestInliers >= 25) ||
          (bestGoodMatches >= secondBestGoodMatches + 14 && bestInliers >= secondBestInliers + 6);

      if (!clearlyDominates &&
          isDistinctLocation &&
          (secondHighestConfidence / highestConfidence) > 0.88) {
        return LandmarkMatchResult.unmatched(
          'Position uncertain: Ambiguous visual match (${bestLandmark.name} vs ${secondBestLandmark.name}). Scan surroundings for clearer signs.',
          extractMs: extractMs,
          matchMs: matchMs,
          candidateCount: sortedLandmarks.length,
          goodMatches: bestGoodMatches,
          inliers: bestInliers,
          confidence: highestConfidence,
          rejectionCode: 'ambiguous_match',
        );
      }
    }

    if (bestLandmark != null) {
      return LandmarkMatchResult(
        isMatched: true,
        matchedLandmark: bestLandmark,
        confidence: highestConfidence,
        goodMatches: bestGoodMatches,
        totalMatches: bestTotalMatches,
        inliers: bestInliers,
        inlierRatio: bestInlierRatio,
        estimatedLateralOffsetMeters: bestOffset,
        uncertaintyMeters: bestUncertainty,
        statusMessage:
            'Recognized: "${bestLandmark.name}" ($bestInliers inliers, ${(highestConfidence * 100).toStringAsFixed(0)}% confidence, ±${bestUncertainty.toStringAsFixed(1)}m)',
        timestamp: DateTime.now(),
        extractMs: extractMs,
        matchMs: matchMs,
        candidateCount: sortedLandmarks.length,
      );
    }

    if (evaluatedCount == 0) {
      return LandmarkMatchResult.unmatched(
        'No valid reference descriptors loaded for floor landmarks.',
        extractMs: extractMs,
        matchMs: matchMs,
        candidateCount: sortedLandmarks.length,
        rejectionCode: 'no_reference_descriptors',
      );
    }

    return LandmarkMatchResult.unmatched(
      'Scanning... No known visual landmarks recognized in current view.',
      extractMs: extractMs,
      matchMs: matchMs,
      candidateCount: sortedLandmarks.length,
      goodMatches: peakRejectedGood,
      inliers: peakRejectedInliers,
      confidence: peakRejectedConfidence,
      rejectionCode: 'low_match_score',
    );
  }
}
