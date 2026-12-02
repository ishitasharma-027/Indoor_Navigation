import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../models/building.dart';
import '../models/nav_route.dart';
import '../models/visual_slam_state.dart';
import 'opencv_service.dart';
import 'vision_service.dart';

/// User localization confidence tier in visitor navigation.
enum LocalizationConfidenceLevel {
  confirmed,    // High confidence: Matched against a registered OpenCV visual landmark
  estimated,    // Medium confidence: Interpolated via frame-to-frame visual odometry
  searching,    // Scanning: Actively seeking recognizable visual landmarks
  lost,         // Tracking lost: Displaced beyond confidence bounds; relocalization required
  unavailable,  // Camera or sensors offline
  simulation,   // Explicit simulated demo-walk (not real localization)
}

extension LocalizationConfidenceLevelExt on LocalizationConfidenceLevel {
  String get label {
    switch (this) {
      case LocalizationConfidenceLevel.confirmed:
        return 'Confirmed Position (Landmark Match)';
      case LocalizationConfidenceLevel.estimated:
        return 'Estimated (Visual Odometry)';
      case LocalizationConfidenceLevel.searching:
        return 'Searching for Visual Landmarks';
      case LocalizationConfidenceLevel.lost:
        return 'Visual Tracking Lost - Please Relocalize';
      case LocalizationConfidenceLevel.unavailable:
        return 'Camera Unavailable';
      case LocalizationConfidenceLevel.simulation:
        return 'Simulated Walk (Demo Mode)';
    }
  }

  bool get isConfirmed => this == LocalizationConfidenceLevel.confirmed;
  bool get isLost => this == LocalizationConfidenceLevel.lost;
}

/// Detailed diagnostics of the Computer Vision & Visual SLAM pipeline.
class SlamEngineDiagnostics {
  final bool isSlamEngineIntegrated;
  final String slamEngineStatus;
  final String openCvBackend;
  final int framesProcessed;
  final int landmarksTested;
  final String? lastMatchedLandmarkName;
  final double confidenceScore;
  final int goodMatchesCount;
  final String localizationModeDescription;

  const SlamEngineDiagnostics({
    required this.isSlamEngineIntegrated,
    required this.slamEngineStatus,
    required this.openCvBackend,
    required this.framesProcessed,
    required this.landmarksTested,
    this.lastMatchedLandmarkName,
    required this.confidenceScore,
    required this.goodMatchesCount,
    required this.localizationModeDescription,
  });
}

/// Interface for native camera-only visual SLAM integration.
abstract class ICameraVisualSlamBridge {
  bool get isReady;
  String get implementationName;
  Future<void> feedFrame(Uint8List frameBytes);
  Future<void> resetTracking();
}

/// Dedicated Camera-Only Visual Localization and SLAM Service.
///
/// Implements:
/// 1. Landmark recognition (discrete relocalization fixes via OpenCV ORB matching).
/// 2. Frame-to-frame visual odometry dead-reckoning.
/// 3. Transparent diagnostics clearly identifying full 3D visual SLAM as pending integration.
class SlamService extends ChangeNotifier {
  static SlamService? _instance;
  static SlamService get instance => _instance ??= SlamService._();

  SlamService._();

  final VisionService _visionService = VisionService.instance;
  final OpenCvService _openCvService = OpenCvService.instance;

  // Pose and tracking state
  UserPose? _currentPose;
  LocalizationConfidenceLevel _confidenceLevel = LocalizationConfidenceLevel.searching;
  double _confidenceValue = 0.0;
  String _statusMessage = 'Point camera towards room doors, signs, or elevators...';
  VisualLandmark? _lastConfirmedLandmark;

  // Frame processing buffer
  Uint8List? _previousFrameBytes;
  int _framesProcessed = 0;
  DateTime? _lastConfirmedTime;

  // Visual SLAM implementation status flag
  // (Clearly identifies camera-only SLAM engine integration status without false claims)
  final bool _isFullSlamEngineIntegrated = false;
  final String _slamEngineStatusNotice =
      'Native camera-only visual SLAM (e.g. ORB-SLAM3 / Stella V-SLAM bundle adjustment) '
      'is pending native C++ library link. Currently operating with discrete OpenCV ORB '
      'landmark relocalization + frame-to-frame visual odometry displacement.';

  // Simulated walk state
  Timer? _simulationTimer;
  bool _isSimulationActive = false;
  NavRoute? _simulatedRoute;
  int _simulationStepIndex = 0;
  double _simulationStepProgress = 0.0;

  // Getters
  UserPose? get currentPose => _currentPose;
  LocalizationConfidenceLevel get confidenceLevel => _confidenceLevel;
  double get confidenceValue => _confidenceValue;
  String get statusMessage => _statusMessage;
  VisualLandmark? get lastConfirmedLandmark => _lastConfirmedLandmark;
  bool get isSimulationActive => _isSimulationActive;
  bool get isFullSlamEngineIntegrated => _isFullSlamEngineIntegrated;
  String get slamEngineStatusNotice => _slamEngineStatusNotice;
  int get framesProcessed => _framesProcessed;

  SlamEngineDiagnostics get diagnostics => SlamEngineDiagnostics(
        isSlamEngineIntegrated: _isFullSlamEngineIntegrated,
        slamEngineStatus: _slamEngineStatusNotice,
        openCvBackend: 'OpenCV 4.x NDK (MethodChannel) + Pure Dart Fallback',
        framesProcessed: _framesProcessed,
        landmarksTested: _lastConfirmedLandmark != null ? 1 : 0,
        lastMatchedLandmarkName: _lastConfirmedLandmark?.name,
        confidenceScore: _confidenceValue,
        goodMatchesCount: _lastConfirmedLandmark?.keypointCount ?? 0,
        localizationModeDescription: _isSimulationActive
            ? 'Simulated Walk Testing (Artificial progression along route)'
            : 'Camera-Based Visual Matching (OpenCV ORB feature extraction)',
      );

  /// Sets initial pose (e.g. from starting destination or entrance).
  void setInitialPose(UserPose pose) {
    _currentPose = pose;
    _confidenceLevel = LocalizationConfidenceLevel.searching;
    _confidenceValue = 0.8;
    _statusMessage = 'Initial position set. Scan surroundings to confirm.';
    notifyListeners();
  }

  /// Processes a live camera frame for landmark matching and visual displacement.
  Future<void> processCameraFrame({
    required Uint8List frameBytes,
    required List<VisualLandmark> landmarksOnFloor,
    required String activeFloorId,
    List<VisualLandmark>? allBuildingLandmarks,
  }) async {
    if (_isSimulationActive) return; // Ignore camera during simulation

    _framesProcessed++;

    // 1. Attempt Landmark Matching on active floor first
    var matchResult = await _visionService.matchLandmarks(
      frameBytes: frameBytes,
      landmarksOnFloor: landmarksOnFloor,
    );

    // If not matched on current floor and allBuildingLandmarks provided, check other floors (visitor might be on another floor)
    if (!matchResult.isMatched && allBuildingLandmarks != null && allBuildingLandmarks.isNotEmpty) {
      final otherLandmarks = allBuildingLandmarks.where((l) => l.floorId != activeFloorId).toList();
      if (otherLandmarks.isNotEmpty) {
        final crossFloorMatch = await _visionService.matchLandmarks(
          frameBytes: frameBytes,
          landmarksOnFloor: otherLandmarks,
        );
        if (crossFloorMatch.isMatched) {
          matchResult = crossFloorMatch;
        }
      }
    }

    if (matchResult.isMatched && matchResult.matchedLandmark != null) {
      final lm = matchResult.matchedLandmark!;
      _lastConfirmedLandmark = lm;
      _lastConfirmedTime = DateTime.now();
      _confidenceLevel = LocalizationConfidenceLevel.confirmed;
      _confidenceValue = matchResult.confidence;
      _statusMessage =
          'Confirmed: ${lm.name} (${(matchResult.confidence * 100).toStringAsFixed(0)}% confidence)';

      // Update pose to landmark location
      _currentPose = UserPose(
        x: lm.x,
        y: lm.y,
        headingRad: lm.facingAngleDeg * math.pi / 180.0,
        floorId: lm.floorId,
        confidence: matchResult.confidence,
        timestamp: DateTime.now(),
      );

      _previousFrameBytes = frameBytes;
      notifyListeners();
      return;
    }

    // 2. If no landmark matched, attempt Visual Odometry frame displacement
    if (_previousFrameBytes != null && _currentPose != null) {
      try {
        final voStep = await _openCvService.estimateCameraMotion(
          prevFrameBytes: _previousFrameBytes!,
          currFrameBytes: frameBytes,
        );

        if (voStep.isSuccessful) {
          // Update pose via visual odometry displacement
          final newX = _currentPose!.x + voStep.dx * 0.1;
          final newY = _currentPose!.y + voStep.dy * 0.1;

          // Confidence decays over distance from last confirmed landmark
          final secondsSinceConfirmed = _lastConfirmedTime != null
              ? DateTime.now().difference(_lastConfirmedTime!).inSeconds
              : 30;

          if (secondsSinceConfirmed > 45) {
            _confidenceLevel = LocalizationConfidenceLevel.lost;
            _confidenceValue = 0.2;
            _statusMessage =
                'Visual tracking lost. Please point camera toward a known door or sign to relocalize.';
          } else {
            _confidenceLevel = LocalizationConfidenceLevel.estimated;
            _confidenceValue = math.max(0.3, 0.85 - (secondsSinceConfirmed * 0.015));
            _statusMessage =
                'Position estimated via visual odometry. Looking for landmarks...';
          }

          _currentPose = _currentPose!.copyWith(
            x: newX,
            y: newY,
            headingRad: _currentPose!.headingRad + voStep.dTheta * 0.05,
            confidence: _confidenceValue,
            timestamp: DateTime.now(),
          );
        } else {
          // Tracking degraded
          _confidenceLevel = LocalizationConfidenceLevel.searching;
          _statusMessage = 'Visual tracking weak. Scan surroundings for landmarks.';
        }
      } catch (_) {}
    } else {
      _confidenceLevel = LocalizationConfidenceLevel.searching;
      _statusMessage = 'Scanning for landmarks...';
    }

    _previousFrameBytes = frameBytes;
    notifyListeners();
  }

  /// Instantly relocalizes the user to a confirmed landmark (e.g., manual trigger or test).
  void relocalizeWithLandmark(VisualLandmark lm, {double confidence = 0.95}) {
    _lastConfirmedLandmark = lm;
    _lastConfirmedTime = DateTime.now();
    _confidenceLevel = LocalizationConfidenceLevel.confirmed;
    _confidenceValue = confidence;
    _statusMessage = 'Confirmed: ${lm.name} (${(confidence * 100).toStringAsFixed(0)}% confidence)';

    _currentPose = UserPose(
      x: lm.x,
      y: lm.y,
      headingRad: lm.facingAngleDeg * math.pi / 180.0,
      floorId: lm.floorId,
      confidence: confidence,
      timestamp: DateTime.now(),
    );
    notifyListeners();
  }

  /// Manually displaces the current pose (for testing off-route detection and dynamic rerouting).
  void deviatePose(double dx, double dy) {
    if (_currentPose != null) {
      _currentPose = _currentPose!.copyWith(
        x: _currentPose!.x + dx,
        y: _currentPose!.y + dy,
        timestamp: DateTime.now(),
      );
      notifyListeners();
    }
  }

  /// Calculates perpendicular distance from a point to a 2D line segment.
  static double distancePointToSegment(double px, double py, double x1, double y1, double x2, double y2) {
    final dx = x2 - x1;
    final dy = y2 - y1;
    final lengthSquared = dx * dx + dy * dy;
    if (lengthSquared == 0) {
      return math.sqrt(math.pow(px - x1, 2) + math.pow(py - y1, 2));
    }
    final t = math.max(0.0, math.min(1.0, ((px - x1) * dx + (py - y1) * dy) / lengthSquared));
    final projX = x1 + t * dx;
    final projY = y1 + t * dy;
    return math.sqrt(math.pow(px - projX, 2) + math.pow(py - projY, 2));
  }

  /// Computes shortest distance from current user pose to the planned route on that floor.
  static double distanceToRoute(UserPose pose, NavRoute route) {
    if (route.nodes.isEmpty) return double.infinity;
    final floorNodes = route.nodes.where((n) => n.floorId == pose.floorId).toList();
    if (floorNodes.isEmpty) return double.infinity;
    if (floorNodes.length == 1) {
      return math.sqrt(math.pow(pose.x - floorNodes.first.x, 2) + math.pow(pose.y - floorNodes.first.y, 2));
    }

    double minDist = double.infinity;
    for (int i = 0; i < floorNodes.length - 1; i++) {
      final p1 = floorNodes[i];
      final p2 = floorNodes[i + 1];
      final d = distancePointToSegment(pose.x, pose.y, p1.x, p1.y, p2.x, p2.y);
      if (d < minDist) minDist = d;
    }
    return minDist;
  }

  // =========================================================================
  // SIMULATION / DEMO-WALK FEATURE (Strictly labeled as simulation)
  // =========================================================================

  /// Starts a clearly labeled simulated demo-walk along a route for map validation.
  void startDemoWalk(NavRoute route, {double speedMultiplier = 1.0}) {
    stopDemoWalk();
    _isSimulationActive = true;
    _simulatedRoute = route;
    _simulationStepIndex = 0;
    _simulationStepProgress = 0.0;
    _confidenceLevel = LocalizationConfidenceLevel.simulation;
    _confidenceValue = 1.0;
    _statusMessage = 'Simulation Mode Active (Demonstrating route progression)';

    if (route.nodes.isNotEmpty) {
      final start = route.nodes.first;
      _currentPose = UserPose(
        x: start.x,
        y: start.y,
        floorId: route.startFloorId,
        confidence: 1.0,
        timestamp: DateTime.now(),
      );
    }
    notifyListeners();

    final intervalMs = (100 / speedMultiplier).clamp(50, 300).toInt();
    _simulationTimer = Timer.periodic(Duration(milliseconds: intervalMs), (timer) {
      _stepSimulation();
    });
  }

  void _stepSimulation() {
    if (_simulatedRoute == null || _simulatedRoute!.nodes.length < 2) {
      stopDemoWalk();
      return;
    }

    final nodes = _simulatedRoute!.nodes;
    if (_simulationStepIndex >= nodes.length - 1) {
      // Reached destination in simulation
      _statusMessage = 'Simulation complete: Reached destination.';
      stopDemoWalk();
      return;
    }

    final fromNode = nodes[_simulationStepIndex];
    final toNode = nodes[_simulationStepIndex + 1];

    _simulationStepProgress += 0.05;
    if (_simulationStepProgress >= 1.0) {
      _simulationStepProgress = 0.0;
      _simulationStepIndex++;
      if (_simulationStepIndex >= nodes.length - 1) {
        _statusMessage = 'Simulation complete: Reached destination.';
        stopDemoWalk();
        return;
      }
    }

    final currX = fromNode.x + (toNode.x - fromNode.x) * _simulationStepProgress;
    final currY = fromNode.y + (toNode.y - fromNode.y) * _simulationStepProgress;
    final heading = math.atan2(toNode.y - fromNode.y, toNode.x - fromNode.x);

    _currentPose = UserPose(
      x: currX,
      y: currY,
      headingRad: heading,
      floorId: fromNode.floorId,
      confidence: 1.0,
      timestamp: DateTime.now(),
    );
    notifyListeners();
  }

  void stopDemoWalk() {
    _simulationTimer?.cancel();
    _simulationTimer = null;
    if (_isSimulationActive) {
      _isSimulationActive = false;
      _confidenceLevel = LocalizationConfidenceLevel.searching;
      _statusMessage = 'Simulation stopped. Live camera tracking active.';
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _simulationTimer?.cancel();
    super.dispose();
  }
}
