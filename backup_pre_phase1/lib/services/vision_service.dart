import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import '../models/building.dart';
import 'opencv_service.dart';

/// Result of matching live camera query against stored visual landmarks.
class LandmarkMatchResult {
  final bool isMatched;
  final VisualLandmark? matchedLandmark;
  final double confidence; // 0.0 to 1.0
  final int goodMatches;
  final int totalMatches;
  final String statusMessage;
  final DateTime timestamp;

  const LandmarkMatchResult({
    required this.isMatched,
    this.matchedLandmark,
    this.confidence = 0.0,
    this.goodMatches = 0,
    this.totalMatches = 0,
    required this.statusMessage,
    required this.timestamp,
  });

  factory LandmarkMatchResult.unmatched(String reason) {
    return LandmarkMatchResult(
      isMatched: false,
      statusMessage: reason,
      timestamp: DateTime.now(),
    );
  }
}

/// Dedicated Computer Vision Landmark Recognition Service.
///
/// Kept strictly separate from the SLAM engine. Compares live camera frames against
/// stored reference landmark descriptors using OpenCV ORB feature extraction and
/// Hamming distance matching with Lowe's ratio test.
class VisionService {
  static VisionService? _instance;
  static VisionService get instance => _instance ??= VisionService._();

  VisionService._();

  final OpenCvService _openCv = OpenCvService.instance;

  // Confidence thresholds
  static const int minGoodMatchesThreshold = 8;
  static const double minConfidenceThreshold = 0.30;

  /// Compares live camera frame bytes against a list of landmarks on the floor.
  /// Rejects unreliable matches and returns the highest-confidence matched landmark.
  Future<LandmarkMatchResult> matchLandmarks({
    required Uint8List frameBytes,
    required List<VisualLandmark> landmarksOnFloor,
  }) async {
    if (landmarksOnFloor.isEmpty) {
      return LandmarkMatchResult.unmatched('No reference landmarks registered on this floor.');
    }

    // 1. Extract ORB features from live camera frame
    final queryExtraction = await _openCv.extractFeatures(frameBytes);
    if (!queryExtraction.isSuccess || queryExtraction.keypointsCount < 6) {
      return LandmarkMatchResult.unmatched(
        'Insufficient visual keypoints detected in camera frame (${queryExtraction.keypointsCount} found).',
      );
    }

    VisualLandmark? bestLandmark;
    double highestConfidence = 0.0;
    int bestGoodMatches = 0;
    int bestTotalMatches = 0;

    // 2. Compare against each stored landmark descriptor
    for (final landmark in landmarksOnFloor) {
      if (landmark.descriptorBase64 == null || landmark.descriptorRows == 0) {
        continue;
      }

      Uint8List trainBytes;
      try {
        trainBytes = base64Decode(landmark.descriptorBase64!);
      } catch (_) {
        continue;
      }

      final matchResult = await _openCv.matchDescriptors(
        queryDescriptors: queryExtraction.descriptorBytes,
        queryRows: queryExtraction.descriptorRows,
        trainDescriptors: trainBytes,
        trainRows: landmark.descriptorRows,
        descriptorCols: landmark.descriptorCols,
      );

      // Check if match meets confidence threshold
      if (matchResult.goodMatches >= minGoodMatchesThreshold &&
          matchResult.confidence >= minConfidenceThreshold &&
          matchResult.confidence > highestConfidence) {
        highestConfidence = matchResult.confidence;
        bestGoodMatches = matchResult.goodMatches;
        bestTotalMatches = matchResult.totalMatches;
        bestLandmark = landmark;
      }
    }

    if (bestLandmark != null) {
      return LandmarkMatchResult(
        isMatched: true,
        matchedLandmark: bestLandmark,
        confidence: highestConfidence,
        goodMatches: bestGoodMatches,
        totalMatches: bestTotalMatches,
        statusMessage:
            'Recognized: "${bestLandmark.name}" ($bestGoodMatches good matches, ${(highestConfidence * 100).toStringAsFixed(0)}% confidence)',
        timestamp: DateTime.now(),
      );
    }

    return LandmarkMatchResult.unmatched(
      'Scanning... No known visual landmarks recognized in current view.',
    );
  }
}
