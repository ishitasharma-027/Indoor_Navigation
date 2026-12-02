import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../models/building.dart';
import '../models/localization_trace.dart';
import '../models/nav_graph.dart';
import '../models/nav_route.dart';
import '../models/visual_slam_state.dart';
import 'monocular_slam_service.dart';
import 'opencv_service.dart';
import 'vision_service.dart';

/// User localization confidence tier in visitor navigation.
enum LocalizationConfidenceLevel {
  confirmed,    // High confidence: Matched against a registered OpenCV visual landmark with RANSAC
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
        return 'Tracking lost—relocalizing';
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
  final int inliersCount;
  final double inlierRatio;
  final double estimatedUncertaintyMeters;
  final String trackingState;
  final String localizationModeDescription;
  // 6-DoF Monocular SLAM Telemetry
  final bool isMonocularSlamActive;
  final String monocularSlamState;
  final int monocularSlamMapPoints;
  final List<double> monocularSlamPose;
  final List<double> monocularSlamEuler;

  const SlamEngineDiagnostics({
    required this.isSlamEngineIntegrated,
    required this.slamEngineStatus,
    required this.openCvBackend,
    required this.framesProcessed,
    required this.landmarksTested,
    this.lastMatchedLandmarkName,
    required this.confidenceScore,
    this.inliersCount = 0,
    this.inlierRatio = 0.0,
    this.estimatedUncertaintyMeters = 5.0,
    this.trackingState = 'searching',
    required this.localizationModeDescription,
    this.isMonocularSlamActive = false,
    this.monocularSlamState = 'Uninitialized',
    this.monocularSlamMapPoints = 0,
    this.monocularSlamPose = const [0.0, 0.0, 0.0],
    this.monocularSlamEuler = const [0.0, 0.0, 0.0],
  });

  int get goodMatchesCount => inliersCount;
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
/// 1. Landmark recognition (discrete relocalization fixes via OpenCV ORB + RANSAC matching).
/// 2. Frame-to-frame visual odometry motion tracking between consecutive frames.
/// 3. Transparent diagnostics clearly identifying full 3D visual SLAM as pending integration.
class SlamService extends ChangeNotifier {
  static SlamService? _instance;
  static SlamService get instance => _instance ??= SlamService._();

  SlamService._();

  final VisionService _visionService = VisionService.instance;
  final OpenCvService _openCvService = OpenCvService.instance;
  final MonocularSlamService _monocularSlam = MonocularSlamService.instance;

  // Pose and tracking state
  UserPose? _currentPose;
  LocalizationConfidenceLevel _confidenceLevel = LocalizationConfidenceLevel.searching;
  double _confidenceValue = 0.0;
  String _statusMessage = 'Point camera towards room doors, signs, or elevators...';
  VisualLandmark? _lastConfirmedLandmark;

  // RANSAC & tracking diagnostics
  int _lastInliersCount = 0;
  double _lastInlierRatio = 0.0;
  double _estimatedUncertaintyMeters = 5.0;
  String _trackingState = 'searching';

  // Frame processing buffer
  Uint8List? _previousFrameBytes;
  int _framesProcessed = 0;
  DateTime? _lastConfirmedTime;
  DateTime? _lastLandmarkCheckTime;
  int _consecutiveWeakOrBlurredFrames = 0;
  double _smoothedVoForward = 0.0;
  double _smoothedVoLateral = 0.0;

  // Live initial localization & manual test start provenance
  static const int maxInitialLocalizationAttempts = 12;
  static const Duration initialLocalizationTimeout = Duration(seconds: 12);
  bool _isManualStartPose = false;
  bool _hasInitialLocalizationFailed = false;
  int _initialLocalizationAttempts = 0;
  DateTime? _initialLocalizationStartedAt;

  // Diagnostic trace & stage timings (live camera performance & ground-truth validation)
  static const int _maxTraceEntries = 250;
  final List<LocalizationTraceEntry> _traceLog = [];
  final List<GroundTruthCheckpointRecord> _groundTruthRecords = [];
  DateTime? _locateSessionStartedAt;
  int? _lastLocateDurationMs;
  int? _lastInitialRouteMs;
  int? _lastRerouteMs;
  int? _lastExtractMs;
  int? _lastMatchMs;
  NavRoute? _activeRouteHint;
  String? _activeSegmentHint;
  String? _activeInstructionHint;

  // Cross-floor staircase transition state machine (Live camera navigation)
  static const int persistentStairFailureThreshold = 3;
  StairTransitionPhase _stairTransitionPhase = StairTransitionPhase.none;
  String? _transitionTargetFloorId;
  String? _transitionStairName;
  String? _transitionLandingName;
  VisualLandmark? _pendingLandingStairLandmark;
  DateTime? _resumingGuidanceSince;
  bool _isManualFloorTransition = false;
  int _consecutiveStairUnmatchedChecks = 0;
  int _consecutiveDestUnmatchedChecks = 0;
  NavNode? _manualTransitionLandingNode;

  // Genuine visual SLAM status
  final bool _isFullSlamEngineIntegrated = false;
  final String _slamEngineStatusNotice =
      'Native visual SLAM (continuous 6-DoF pose graph, local mapping, bundle adjustment, '
      'and loop closure) is pending native C++ library link. Currently operating with '
      'discrete OpenCV ORB + RANSAC landmark relocalization + frame-to-frame visual odometry.';

  // Simulated walk state
  Timer? _simulationTimer;
  bool _isSimulationActive = false;
  bool _isSimulationTransitioningFloors = false;
  int _simulationTransitionHoldTicks = 0;
  NavRoute? _simulatedRoute;
  int _simulationNodeIndex = 0;
  double _simulationSegmentDistance = 0.0;
  double _simulationHeading = 0.0;
  double _simulationSpeedMultiplier = 1.0;

  // Getters
  UserPose? get currentPose => _currentPose;
  LocalizationConfidenceLevel get confidenceLevel => _confidenceLevel;
  double get confidenceValue => _confidenceValue;
  String get statusMessage => _statusMessage;
  VisualLandmark? get lastConfirmedLandmark => _lastConfirmedLandmark;
  bool get isSimulationActive => _isSimulationActive;
  bool get isSimulationTransitioningFloors => _isSimulationTransitioningFloors;
  NavRoute? get simulatedRoute => _simulatedRoute;
  int get simulationStepIndex => _simulationNodeIndex;
  double get simulationStepProgress => _simulationSegmentDistance;
  bool get isFullSlamEngineIntegrated => _isFullSlamEngineIntegrated;
  String get slamEngineStatusNotice => _slamEngineStatusNotice;
  int get framesProcessed => _framesProcessed;
  double get estimatedUncertaintyMeters => _estimatedUncertaintyMeters;
  int get lastInliersCount => _lastInliersCount;
  double get lastInlierRatio => _lastInlierRatio;
  String get trackingState => _trackingState;
  bool get isManualStartPose => _isManualStartPose;
  bool get hasInitialLocalizationFailed => _hasInitialLocalizationFailed;
  int get initialLocalizationAttempts => _initialLocalizationAttempts;
  List<LocalizationTraceEntry> get traceLog => List.unmodifiable(_traceLog);
  List<GroundTruthCheckpointRecord> get groundTruthRecords => List.unmodifiable(_groundTruthRecords);
  int? get lastLocateDurationMs => _lastLocateDurationMs;
  int? get lastInitialRouteMs => _lastInitialRouteMs;
  int? get lastRerouteMs => _lastRerouteMs;
  int? get lastExtractMs => _lastExtractMs;
  int? get lastMatchMs => _lastMatchMs;
  StairTransitionPhase get stairTransitionPhase => _stairTransitionPhase;
  bool get isInStairTransition =>
      _stairTransitionPhase.isActiveTransition &&
      _stairTransitionPhase != StairTransitionPhase.resumingGuidance;
  String? get transitionTargetFloorId => _transitionTargetFloorId;
  String? get transitionStairName => _transitionStairName;
  String? get transitionLandingName => _transitionLandingName;
  VisualLandmark? get pendingLandingStairLandmark => _pendingLandingStairLandmark;
  bool get isManualFloorTransition => _isManualFloorTransition;
  int get consecutiveStairUnmatchedChecks => _consecutiveStairUnmatchedChecks;
  int get consecutiveDestUnmatchedChecks => _consecutiveDestUnmatchedChecks;
  bool get isPersistentStairMatchFailure =>
      !_isSimulationActive &&
      !_isManualFloorTransition &&
      _consecutiveStairUnmatchedChecks >= persistentStairFailureThreshold;
  NavNode? get manualTransitionLandingNode => _manualTransitionLandingNode;
  MonocularSlamService get monocularSlam => _monocularSlam;

  SlamEngineDiagnostics get diagnostics => SlamEngineDiagnostics(
        isSlamEngineIntegrated: _isFullSlamEngineIntegrated,
        slamEngineStatus: _slamEngineStatusNotice,
        openCvBackend: 'OpenCV 4.x NDK (MethodChannel) + Pure Dart Fallback',
        framesProcessed: _framesProcessed,
        landmarksTested: _lastConfirmedLandmark != null ? 1 : 0,
        lastMatchedLandmarkName: _lastConfirmedLandmark?.name,
        confidenceScore: _confidenceValue,
        inliersCount: _lastInliersCount,
        inlierRatio: _lastInlierRatio,
        estimatedUncertaintyMeters: _estimatedUncertaintyMeters,
        trackingState: _trackingState,
        localizationModeDescription: _isSimulationActive
            ? 'Simulated Walk Testing (Artificial progression along route)'
            : 'Camera-Based Visual Tracking (OpenCV ORB + RANSAC & Visual Odometry)',
        isMonocularSlamActive: _monocularSlam.state.isTracking,
        monocularSlamState: _monocularSlam.state.label,
        monocularSlamMapPoints: _monocularSlam.mapPointCount,
        monocularSlamPose: _monocularSlam.cameraPositionWorld,
        monocularSlamEuler: _monocularSlam.cameraEulerDeg,
      );

  void _resetStairTransitionState() {
    _consecutiveStairUnmatchedChecks = 0;
    _consecutiveDestUnmatchedChecks = 0;
    _isManualFloorTransition = false;
    _manualTransitionLandingNode = null;
    _pendingLandingStairLandmark = null;
    _stairTransitionPhase = StairTransitionPhase.none;
    _transitionTargetFloorId = null;
    _transitionStairName = null;
    _transitionLandingName = null;
    _resumingGuidanceSince = null;
  }

  void _logRejectionDiagnostic({
    required String code,
    required String activeFloorId,
    required String detail,
    String? landmarkId,
    int keypointsCount = 0,
    bool isBlurred = false,
    int inliers = 0,
    int goodMatches = 0,
    double confidence = 0.0,
  }) {
    final lmPart = landmarkId != null ? ' lm=$landmarkId' : '';
    debugPrint(
      '[SlamService] REJECTED [$code] floor=$activeFloorId$lmPart '
      'kp=$keypointsCount blur=$isBlurred inl=$inliers good=$goodMatches '
      'conf=${confidence.toStringAsFixed(2)} — $detail',
    );
  }

  /// Sets initial pose (e.g. from starting destination or entrance).
  void setInitialPose(UserPose pose, {bool notify = true, bool isManualStart = false}) {
    _resetStairTransitionState();
    _currentPose = pose;
    _isManualStartPose = isManualStart;
    _hasInitialLocalizationFailed = false;
    _initialLocalizationAttempts = 0;
    _initialLocalizationStartedAt = null;
    _smoothedVoForward = 0.0;
    _smoothedVoLateral = 0.0;
    _confidenceLevel = LocalizationConfidenceLevel.searching;
    _confidenceValue = 0.8;
    _estimatedUncertaintyMeters = 2.0;
    _trackingState = isManualStart ? 'manual_start' : 'searching';
    _statusMessage = isManualStart
        ? 'Manual start (Testing) — Scan surroundings or walk to confirm live camera position.'
        : 'Initial position set. Scan surroundings to confirm.';
    if (notify) {
      notifyListeners();
    }
  }

  /// Starts live camera initial localization without assuming any fixed entrance or pose.
  void beginInitialLocalization({bool notify = true}) {
    clearNavigationState(notify: false);
    final now = DateTime.now();
    _initialLocalizationStartedAt = now;
    _locateSessionStartedAt = now;
    _lastLocateDurationMs = null;
    _trackingState = 'locating';
    _statusMessage = 'Locating you… Point camera at doors, corridor signs, or landmarks.';
    if (notify) {
      notifyListeners();
    }
  }

  /// Appends a timestamped diagnostic entry cleanly to the trace ring buffer.
  void _appendTrace(LocalizationTraceEntry entry) {
    _traceLog.add(entry);
    if (_traceLog.length > _maxTraceEntries) {
      _traceLog.removeRange(0, _traceLog.length - _maxTraceEntries);
    }
  }

  int _elapsedFromSessionStart(DateTime now) {
    final base = _locateSessionStartedAt ?? _initialLocalizationStartedAt;
    return base != null ? now.difference(base).inMilliseconds : 0;
  }

  void recordRouteCalculationTiming({
    required bool isReroute,
    required int durationMs,
    required NavRoute route,
    String? instruction,
  }) {
    final now = DateTime.now();
    if (isReroute) {
      _lastRerouteMs = durationMs;
    } else {
      _lastInitialRouteMs = durationMs;
    }
    _activeRouteHint = route;
    if (!route.crossesFloors && _stairTransitionPhase != StairTransitionPhase.none) {
      _resetStairTransitionState();
    }
    if (instruction != null) {
      _activeInstructionHint = instruction;
    }
    final seg = route.steps.isNotEmpty
        ? '${route.steps.first.startNode.name} -> ${route.steps.first.endNode.name}'
        : null;
    _appendTrace(
      LocalizationTraceEntry(
        timestamp: now,
        elapsedFromStartMs: _elapsedFromSessionStart(now),
        eventType: isReroute ? 'reroute' : 'route_calc',
        floorId: route.startFloorId,
        x: _currentPose?.x,
        y: _currentPose?.y,
        headingDeg: _currentPose?.headingDegrees,
        confidence: _confidenceValue,
        routeSegment: seg,
        displayedInstruction: instruction ?? (route.steps.isNotEmpty ? route.steps.first.instruction : null),
        accepted: true,
        durationMs: durationMs,
      ),
    );
  }

  void recordInstructionChange({
    required String routeSegment,
    required String instruction,
  }) {
    if (_activeSegmentHint == routeSegment && _activeInstructionHint == instruction) {
      return;
    }
    _activeSegmentHint = routeSegment;
    _activeInstructionHint = instruction;
    final now = DateTime.now();
    _appendTrace(
      LocalizationTraceEntry(
        timestamp: now,
        elapsedFromStartMs: _elapsedFromSessionStart(now),
        eventType: 'instruction',
        matchedLandmarkId: _lastConfirmedLandmark?.id,
        matchedLandmarkName: _lastConfirmedLandmark?.name,
        floorId: _currentPose?.floorId,
        x: _currentPose?.x,
        y: _currentPose?.y,
        headingDeg: _currentPose?.headingDegrees,
        confidence: _confidenceValue,
        routeSegment: routeSegment,
        displayedInstruction: instruction,
        accepted: true,
      ),
    );
  }

  GroundTruthCheckpointRecord recordGroundTruthCheckpoint({
    required String expectedName,
    required String expectedFloorId,
    required double expectedX,
    required double expectedY,
  }) {
    final now = DateTime.now();
    final pose = _currentPose;
    double? errorUnits;
    if (pose != null && pose.floorId == expectedFloorId) {
      errorUnits = math.sqrt(
        math.pow(pose.x - expectedX, 2) + math.pow(pose.y - expectedY, 2),
      );
    }
    final rec = GroundTruthCheckpointRecord(
      timestamp: now,
      expectedName: expectedName,
      expectedFloorId: expectedFloorId,
      expectedX: expectedX,
      expectedY: expectedY,
      estimatedFloorId: pose?.floorId,
      estimatedX: pose?.x,
      estimatedY: pose?.y,
      mapUnitError: errorUnits,
      floorMatched: pose != null && pose.floorId == expectedFloorId,
      lastMatchedLandmark: _lastConfirmedLandmark?.name,
    );
    _groundTruthRecords.add(rec);
    _appendTrace(
      LocalizationTraceEntry(
        timestamp: now,
        elapsedFromStartMs: _elapsedFromSessionStart(now),
        eventType: 'ground_truth',
        matchedLandmarkId: _lastConfirmedLandmark?.id,
        matchedLandmarkName: expectedName,
        floorId: pose?.floorId,
        x: pose?.x,
        y: pose?.y,
        headingDeg: pose?.headingDegrees,
        confidence: _confidenceValue,
        routeSegment: _activeSegmentHint,
        displayedInstruction: 'GT=$expectedName ($expectedFloorId) err=${errorUnits?.toStringAsFixed(1) ?? "floor_mismatch"}',
        accepted: rec.floorMatched,
      ),
    );
    notifyListeners();
    return rec;
  }

  void clearDiagnosticTrace() {
    _traceLog.clear();
    _groundTruthRecords.clear();
    _lastLocateDurationMs = null;
    _lastInitialRouteMs = null;
    _lastRerouteMs = null;
    notifyListeners();
  }

  /// Retries initial localization after failing to find mapped landmarks nearby.
  void retryInitialLocalization({bool notify = true}) {
    beginInitialLocalization(notify: notify);
  }

  /// Clears all stale pose, simulation, landmark confirmation, and tracking state
  /// when switching destinations or starting a fresh navigation session.
  void clearNavigationState({bool notify = true}) {
    _simulationTimer?.cancel();
    _simulationTimer = null;
    _isSimulationActive = false;
    _isSimulationTransitioningFloors = false;
    _simulationTransitionHoldTicks = 0;
    _simulatedRoute = null;
    _simulationNodeIndex = 0;
    _simulationSegmentDistance = 0.0;
    _simulationHeading = 0.0;

    _currentPose = null;
    _lastConfirmedLandmark = null;
    _lastConfirmedTime = null;
    _lastLandmarkCheckTime = null;
    _previousFrameBytes = null;
    _lastInliersCount = 0;
    _lastInlierRatio = 0.0;
    _consecutiveWeakOrBlurredFrames = 0;
    _smoothedVoForward = 0.0;
    _smoothedVoLateral = 0.0;
    _isManualStartPose = false;
    _hasInitialLocalizationFailed = false;
    _initialLocalizationAttempts = 0;
    _initialLocalizationStartedAt = null;
    _activeRouteHint = null;
    _activeSegmentHint = null;
    _activeInstructionHint = null;
    _stairTransitionPhase = StairTransitionPhase.none;
    _transitionTargetFloorId = null;
    _transitionStairName = null;
    _transitionLandingName = null;
    _pendingLandingStairLandmark = null;
    _resumingGuidanceSince = null;
    _isManualFloorTransition = false;
    _consecutiveStairUnmatchedChecks = 0;
    _consecutiveDestUnmatchedChecks = 0;
    _manualTransitionLandingNode = null;
    _confidenceLevel = LocalizationConfidenceLevel.searching;
    _confidenceValue = 0.0;
    _estimatedUncertaintyMeters = 5.0;
    _trackingState = 'searching';
    _statusMessage = 'Locating you… Point camera towards room doors, signs, or landmarks.';
    if (notify) {
      notifyListeners();
    }
  }

  /// Synchronizes the explicit cross-floor stair-transition state machine with the active
  /// route step and user proximity without ever switching floors solely from route progress.
  void updateCrossFloorStairContext({
    NavRoute? route,
    RouteStep? currentStep,
    required String activeFloorId,
    bool notify = true,
  }) {
    if (_isSimulationActive) return;
    _activeRouteHint = route;
    if (currentStep != null) {
      _activeSegmentHint = '${currentStep.startNode.name} -> ${currentStep.endNode.name}';
    }

    if (route == null || !route.crossesFloors) {
      if (_stairTransitionPhase == StairTransitionPhase.resumingGuidance) {
        if (_resumingGuidanceSince != null &&
            DateTime.now().difference(_resumingGuidanceSince!).inMilliseconds >= 3500) {
          _stairTransitionPhase = StairTransitionPhase.none;
          _transitionTargetFloorId = null;
          _transitionStairName = null;
          _transitionLandingName = null;
          _pendingLandingStairLandmark = null;
          _resumingGuidanceSince = null;
          if (notify) notifyListeners();
        }
        return;
      }
      if (_stairTransitionPhase != StairTransitionPhase.none) {
        _stairTransitionPhase = StairTransitionPhase.none;
        _transitionTargetFloorId = null;
        _transitionStairName = null;
        _transitionLandingName = null;
        _pendingLandingStairLandmark = null;
        if (notify) notifyListeners();
      }
      return;
    }

    if (_stairTransitionPhase == StairTransitionPhase.resumingGuidance) {
      if (activeFloorId == route.destinationFloorId &&
          _resumingGuidanceSince != null &&
          DateTime.now().difference(_resumingGuidanceSince!).inMilliseconds >= 3500) {
        _stairTransitionPhase = StairTransitionPhase.none;
        _transitionTargetFloorId = null;
        _transitionStairName = null;
        _transitionLandingName = null;
        _pendingLandingStairLandmark = null;
        _resumingGuidanceSince = null;
        if (notify) notifyListeners();
      }
      return;
    }

    RouteStep? stairStep;
    for (final s in route.steps) {
      if (s.isFloorTransition && s.startNode.floorId == activeFloorId) {
        stairStep = s;
        break;
      }
    }

    if (stairStep == null) {
      // Already on destination floor (or no transition remaining from activeFloorId)
      if (activeFloorId == route.destinationFloorId &&
          (_stairTransitionPhase == StairTransitionPhase.climbingStairs ||
              _stairTransitionPhase == StairTransitionPhase.reachedLanding)) {
        _stairTransitionPhase = StairTransitionPhase.reacquiringOnDestFloor;
        if (notify) notifyListeners();
      }
      return;
    }

    var nextPhase = _stairTransitionPhase;
    _transitionTargetFloorId = stairStep.endNode.floorId;
    _transitionStairName = stairStep.startNode.name;
    _transitionLandingName = stairStep.endNode.name;

    double distToStair = double.infinity;
    if (_currentPose != null && _currentPose!.floorId == activeFloorId) {
      final dx = _currentPose!.x - stairStep.startNode.x;
      final dy = _currentPose!.y - stairStep.startNode.y;
      distToStair = math.sqrt(dx * dx + dy * dy);
    }

    final isConfirmedOnOriginStair = _lastConfirmedLandmark != null &&
        _lastConfirmedLandmark!.floorId == activeFloorId &&
        _lastConfirmedLandmark!.category == 'staircase' &&
        (_lastConfirmedLandmark!.associatedNodeId == null ||
            _lastConfirmedLandmark!.associatedNodeId == stairStep.startNode.id);

    final isStepAtStair =
        currentStep != null && currentStep.isFloorTransition && currentStep.startNode.floorId == activeFloorId;
    final isStepHeadingIntoStair =
        currentStep != null && currentStep.toNodeId == stairStep.startNode.id;

    if (nextPhase == StairTransitionPhase.none) {
      if (isStepAtStair || isConfirmedOnOriginStair || distToStair <= 45.0) {
        nextPhase = StairTransitionPhase.climbingStairs;
      } else if (isStepHeadingIntoStair || distToStair <= 115.0) {
        nextPhase = StairTransitionPhase.approachingStaircase;
      }
    } else if (nextPhase == StairTransitionPhase.approachingStaircase) {
      if (isStepAtStair || isConfirmedOnOriginStair || distToStair <= 45.0) {
        nextPhase = StairTransitionPhase.climbingStairs;
      }
    }

    if (nextPhase != _stairTransitionPhase) {
      _stairTransitionPhase = nextPhase;
      if (notify) notifyListeners();
    }
  }

  /// Places the user at a verified staircase landing on the destination floor after a
  /// floor transition, keeping confidence in a relocalizing/searching state until
  /// visual landmarks on the destination floor confirm the position.
  void enterFloorAtStaircaseLanding({
    required NavNode landingNode,
    double headingRad = 0.0,
    String? statusNotice,
  }) {
    _simulationTimer?.cancel();
    _simulationTimer = null;
    _isSimulationActive = false;
    _isSimulationTransitioningFloors = false;
    _simulationTransitionHoldTicks = 0;
    _simulatedRoute = null;
    _simulationNodeIndex = 0;
    _simulationSegmentDistance = 0.0;

    _lastConfirmedLandmark = null;
    _lastConfirmedTime = null;
    _lastLandmarkCheckTime = null;
    _previousFrameBytes = null;
    _consecutiveWeakOrBlurredFrames = 0;
    _consecutiveStairUnmatchedChecks = 0;
    _consecutiveDestUnmatchedChecks = 0;
    _isManualFloorTransition = false;
    _manualTransitionLandingNode = null;
    _pendingLandingStairLandmark = null;
    _stairTransitionPhase = StairTransitionPhase.reacquiringOnDestFloor;
    _transitionTargetFloorId = landingNode.floorId;
    _transitionLandingName = landingNode.name;
    _resumingGuidanceSince = null;

    _currentPose = UserPose(
      x: landingNode.x,
      y: landingNode.y,
      headingRad: headingRad,
      floorId: landingNode.floorId,
      confidence: 0.4,
      timestamp: DateTime.now(),
    );
    _confidenceLevel = LocalizationConfidenceLevel.searching;
    _confidenceValue = 0.4;
    _estimatedUncertaintyMeters = 3.0;
    _trackingState = 'searching';
    _statusMessage = statusNotice ??
        'At ${landingNode.name}. Point camera at destination floor landmarks to relocalize.';
    notifyListeners();
  }

  /// Commits an explicit user-confirmed manual stair transition ONLY to a verified
  /// destination-side stair node. Retains an honest manual/unconfirmed camera state
  /// while continuing live landmark scanning on the destination floor.
  void confirmManualStairTransition({
    required NavNode destinationLandingNode,
    double headingRad = 0.0,
    String? staircaseName,
  }) {
    _simulationTimer?.cancel();
    _simulationTimer = null;
    _isSimulationActive = false;
    _isSimulationTransitioningFloors = false;
    _simulationTransitionHoldTicks = 0;
    _simulatedRoute = null;
    _simulationNodeIndex = 0;
    _simulationSegmentDistance = 0.0;

    final now = DateTime.now();
    _lastConfirmedLandmark = null;
    _lastConfirmedTime = null;
    _lastLandmarkCheckTime = null;
    _previousFrameBytes = null;
    _consecutiveWeakOrBlurredFrames = 0;
    _consecutiveStairUnmatchedChecks = 0;
    _consecutiveDestUnmatchedChecks = 0;
    _hasInitialLocalizationFailed = false;
    _initialLocalizationAttempts = 0;
    _initialLocalizationStartedAt = null;
    _smoothedVoForward = 0.0;
    _smoothedVoLateral = 0.0;
    _pendingLandingStairLandmark = null;
    _resumingGuidanceSince = null;

    _isManualFloorTransition = true;
    _manualTransitionLandingNode = destinationLandingNode;
    _stairTransitionPhase = StairTransitionPhase.reacquiringOnDestFloor;
    _transitionTargetFloorId = destinationLandingNode.floorId;
    _transitionLandingName = destinationLandingNode.name;
    _transitionStairName = staircaseName ?? destinationLandingNode.name;

    _currentPose = UserPose(
      x: destinationLandingNode.x,
      y: destinationLandingNode.y,
      headingRad: headingRad,
      floorId: destinationLandingNode.floorId,
      confidence: 0.0,
      timestamp: now,
    );
    _confidenceLevel = LocalizationConfidenceLevel.unavailable;
    _confidenceValue = 0.0;
    _estimatedUncertaintyMeters = 4.0;
    _trackingState = 'manual_transition';
    _statusMessage = 'Camera position unavailable—manual transition active';

    _appendTrace(
      LocalizationTraceEntry(
        timestamp: now,
        elapsedFromStartMs: _elapsedFromSessionStart(now),
        eventType: 'manual_stair_transition',
        floorId: destinationLandingNode.floorId,
        x: destinationLandingNode.x,
        y: destinationLandingNode.y,
        headingDeg: headingRad * 180.0 / math.pi,
        confidence: 0.0,
        routeSegment: _transitionStairName,
        displayedInstruction: 'Manual floor transition to ${destinationLandingNode.name}',
        accepted: true,
      ),
    );
    notifyListeners();
  }

  /// Resets landmark check throttling to immediately rescan destination-floor landmarks
  /// while keeping manual floor transition provenance intact until camera confirms.
  void retryPostTransitionLocalization({bool notify = true}) {
    _lastLandmarkCheckTime = null;
    _consecutiveDestUnmatchedChecks = 0;
    _consecutiveWeakOrBlurredFrames = 0;
    if (_isManualFloorTransition) {
      _confidenceLevel = LocalizationConfidenceLevel.unavailable;
      _trackingState = 'manual_transition';
      _statusMessage = 'Camera position unavailable—manual transition active';
    } else {
      _confidenceLevel = LocalizationConfidenceLevel.searching;
      _trackingState = 'searching';
      _statusMessage = 'Scanning destination floor landmarks...';
    }
    if (notify) notifyListeners();
  }

  /// Processes a live camera frame stream (raw YUV luminance plane) without file I/O.
  Future<void> processCameraFrameStream({
    required Uint8List yBytes,
    required int width,
    required int height,
    required int bytesPerRow,
    required List<VisualLandmark> landmarksOnFloor,
    required String activeFloorId,
    List<VisualLandmark>? allBuildingLandmarks,
    String? expectedTransitionTargetFloorId,
    bool isAtRouteStaircaseStep = false,
    DateTime? timestamp,
    int rotationDegrees = 0,
  }) async {
    return _processFrameInternal(
      frameBytes: yBytes,
      isYuv: true,
      width: width,
      height: height,
      bytesPerRow: bytesPerRow,
      rotationDegrees: rotationDegrees,
      landmarksOnFloor: landmarksOnFloor,
      activeFloorId: activeFloorId,
      allBuildingLandmarks: allBuildingLandmarks,
      expectedTransitionTargetFloorId: expectedTransitionTargetFloorId,
      isAtRouteStaircaseStep: isAtRouteStaircaseStep,
    );
  }

  /// Processes compressed camera frame bytes (JPEG/PNG, e.g. for testing and fallback).
  Future<void> processCameraFrame({
    required Uint8List frameBytes,
    required List<VisualLandmark> landmarksOnFloor,
    required String activeFloorId,
    List<VisualLandmark>? allBuildingLandmarks,
    String? expectedTransitionTargetFloorId,
    bool isAtRouteStaircaseStep = false,
    int rotationDegrees = 0,
  }) async {
    return _processFrameInternal(
      frameBytes: frameBytes,
      isYuv: false,
      rotationDegrees: rotationDegrees,
      landmarksOnFloor: landmarksOnFloor,
      activeFloorId: activeFloorId,
      allBuildingLandmarks: allBuildingLandmarks,
      expectedTransitionTargetFloorId: expectedTransitionTargetFloorId,
      isAtRouteStaircaseStep: isAtRouteStaircaseStep,
    );
  }

  Future<void> _processFrameInternal({
    required Uint8List frameBytes,
    required bool isYuv,
    int? width,
    int? height,
    int? bytesPerRow,
    int rotationDegrees = 0,
    required List<VisualLandmark> landmarksOnFloor,
    required String activeFloorId,
    List<VisualLandmark>? allBuildingLandmarks,
    String? expectedTransitionTargetFloorId,
    bool isAtRouteStaircaseStep = false,
  }) async {
    if (_isSimulationActive) return;

    _framesProcessed++;

    // Forward frame to Monocular 6-DoF SLAM pipeline (asynchronous, non-blocking)
    if (_monocularSlam.isLiveSlamActive) {
      if (isYuv && width != null && height != null) {
        _monocularSlam.processLiveFrameStream(
          yBytes: frameBytes,
          width: width,
          height: height,
          bytesPerRow: bytesPerRow ?? width,
          timestamp: DateTime.now(),
        ).ignore();
      } else {
        _monocularSlam.processLiveFrameCompressed(
          frameBytes: frameBytes,
          timestamp: DateTime.now(),
        ).ignore();
      }
    }

    // 1. Throttled Landmark Matching on active floor with ORB + RANSAC
    // Extract query ORB ONCE per check (~400ms when searching/lost, ~850ms when confirmed/tracking).
    final now = DateTime.now();
    final landmarkIntervalMs = (_confidenceLevel == LocalizationConfidenceLevel.searching ||
            _confidenceLevel == LocalizationConfidenceLevel.lost ||
            _confidenceLevel == LocalizationConfidenceLevel.unavailable)
        ? 400
        : 850;

    final shouldAttemptLandmarkMatching = _lastLandmarkCheckTime == null ||
        now.difference(_lastLandmarkCheckTime!).inMilliseconds >= landmarkIntervalMs;

    LandmarkMatchResult? matchResult;
    if (shouldAttemptLandmarkMatching) {
      _lastLandmarkCheckTime = now;

      final extractWatch = Stopwatch()..start();
      final queryExtraction = await _visionService.extractQueryFeatures(
        frameBytes: frameBytes,
        isYuv: isYuv,
        width: width,
        height: height,
        bytesPerRow: bytesPerRow,
        rotationDegrees: rotationDegrees,
      );
      extractWatch.stop();
      _lastExtractMs = extractWatch.elapsedMilliseconds;

      matchResult = await _visionService.matchExtractedFeatures(
        queryExtraction: queryExtraction,
        landmarks: landmarksOnFloor,
        width: width,
        height: height,
        rotationDegrees: rotationDegrees,
        currentPose: _currentPose,
        extractMs: _lastExtractMs!,
      );
      _lastMatchMs = matchResult.matchMs;

      // Allow cross-floor identification either:
      // 1) during initial unconfirmed localization across verified floors, OR
      // 2) when approaching/climbing/reacquiring at a verified staircase transition.
      final isInitialUnconfirmed =
          _lastConfirmedLandmark == null && !_confidenceLevel.isConfirmed;
      final isNearStaircase = isAtRouteStaircaseStep ||
          _stairTransitionPhase.isActiveTransition ||
          _isAtStaircaseTransition(landmarksOnFloor);
      final hasActiveStairContext = isAtRouteStaircaseStep ||
          _stairTransitionPhase == StairTransitionPhase.climbingStairs ||
          _stairTransitionPhase == StairTransitionPhase.reachedLanding ||
          _stairTransitionPhase == StairTransitionPhase.reacquiringOnDestFloor;
      final effectiveTargetFloorId =
          expectedTransitionTargetFloorId ?? _transitionTargetFloorId;

      if (allBuildingLandmarks != null &&
          allBuildingLandmarks.isNotEmpty &&
          !_isManualFloorTransition &&
          queryExtraction.isSuccess &&
          (!queryExtraction.isBlurred || queryExtraction.keypointsCount >= 20) &&
          (isNearStaircase || isInitialUnconfirmed)) {
        // When at an active route staircase transition, evaluate non-draft landmarks on
        // the expected destination floor. During initial unconfirmed scanning, evaluate
        // all non-draft landmarks on other floors. Otherwise only evaluate staircase landmarks.
        final List<VisualLandmark> candidateOtherFloorLandmarks;
        if (effectiveTargetFloorId != null &&
            (isAtRouteStaircaseStep || _stairTransitionPhase.isActiveTransition)) {
          candidateOtherFloorLandmarks = allBuildingLandmarks
              .where((l) => !l.isDraft && l.floorId == effectiveTargetFloorId)
              .toList();
        } else if (isInitialUnconfirmed) {
          candidateOtherFloorLandmarks = allBuildingLandmarks
              .where((l) => !l.isDraft && l.floorId != activeFloorId)
              .toList();
        } else {
          candidateOtherFloorLandmarks = allBuildingLandmarks
              .where((l) =>
                  !l.isDraft &&
                  l.floorId != activeFloorId &&
                  (l.id.toLowerCase().contains('stair') || l.name.toLowerCase().contains('stair')))
              .toList();
        }

        if (candidateOtherFloorLandmarks.isNotEmpty &&
            (!matchResult.isMatched || hasActiveStairContext)) {
          final crossFloorMatch = await _visionService.matchExtractedFeatures(
            queryExtraction: queryExtraction,
            landmarks: candidateOtherFloorLandmarks,
            width: width,
            height: height,
            rotationDegrees: rotationDegrees,
            currentPose: _currentPose,
            extractMs: _lastExtractMs!,
          );
          _lastMatchMs = (_lastMatchMs ?? 0) + crossFloorMatch.matchMs;

          if (crossFloorMatch.isMatched && crossFloorMatch.matchedLandmark != null) {
            final crossLm = crossFloorMatch.matchedLandmark!;
            final bothStaircasesOverlap = matchResult.isMatched &&
                crossLm.category == 'staircase' &&
                matchResult.matchedLandmark?.category == 'staircase';
            final isSameFloorRouteActive =
                _activeRouteHint != null && !_activeRouteHint!.crossesFloors;

            if (hasActiveStairContext &&
                (bothStaircasesOverlap || crossLm.category == 'staircase')) {
              // Stairwell visuals share features across Floor 0 and Floor 1; never switch floors
              // solely because a staircase image matches during an active cross-floor climb.
              _pendingLandingStairLandmark = crossLm;
              _stairTransitionPhase = StairTransitionPhase.reachedLanding;
              _confidenceLevel = LocalizationConfidenceLevel.searching;
              _confidenceValue = math.min(0.45, crossFloorMatch.confidence);
              _estimatedUncertaintyMeters = 3.5;
              _trackingState = 'relocalizing';
              _statusMessage = bothStaircasesOverlap
                  ? 'Stairwell matches multiple landings. Scan a destination-floor sign/door or confirm landing.'
                  : 'Possible ${crossLm.name} detected. Scan a corridor or room sign to confirm destination floor.';
              const stairDetail =
                  'Stairwell overlap / awaiting destination corridor landmark';
              _logRejectionDiagnostic(
                code: 'stair_guard',
                activeFloorId: activeFloorId,
                landmarkId: crossLm.id,
                keypointsCount: queryExtraction.keypointsCount,
                isBlurred: queryExtraction.isBlurred,
                inliers: crossFloorMatch.inliers,
                goodMatches: crossFloorMatch.goodMatches,
                confidence: crossFloorMatch.confidence,
                detail: stairDetail,
              );
              _appendTrace(
                LocalizationTraceEntry(
                  timestamp: now,
                  elapsedFromStartMs: _elapsedFromSessionStart(now),
                  eventType: 'landmark_check',
                  matchedLandmarkId: crossLm.id,
                  matchedLandmarkName: crossLm.name,
                  inliers: crossFloorMatch.inliers,
                  goodMatches: crossFloorMatch.goodMatches,
                  confidence: crossFloorMatch.confidence,
                  floorId: crossLm.floorId,
                  x: crossLm.x,
                  y: crossLm.y,
                  headingDeg: crossLm.facingAngleDeg,
                  routeSegment: _activeSegmentHint,
                  displayedInstruction: _activeInstructionHint,
                  accepted: false,
                  rejectionReason: '[stair_guard] $stairDetail',
                  durationMs: _lastExtractMs! + (_lastMatchMs ?? 0),
                ),
              );
              _previousFrameBytes = frameBytes;
              notifyListeners();
              return;
            } else if (crossLm.category == 'staircase' &&
                !hasActiveStairContext &&
                isSameFloorRouteActive) {
              _logRejectionDiagnostic(
                code: 'wrong_floor',
                activeFloorId: activeFloorId,
                landmarkId: crossLm.id,
                keypointsCount: queryExtraction.keypointsCount,
                isBlurred: queryExtraction.isBlurred,
                inliers: crossFloorMatch.inliers,
                goodMatches: crossFloorMatch.goodMatches,
                confidence: crossFloorMatch.confidence,
                detail:
                    'Cross-floor staircase landmark ignored on same-floor route (${crossLm.floorId})',
              );
            } else if (crossLm.category != 'staircase' &&
                (!hasActiveStairContext || crossLm.associatedNodeId != null) &&
                (!matchResult.isMatched ||
                    crossFloorMatch.confidence >= matchResult.confidence)) {
              matchResult = crossFloorMatch;
            } else if (!matchResult.isMatched && !hasActiveStairContext) {
              // Preserves standalone unguided floor-discovery when no active stair transition is underway
              matchResult = crossFloorMatch;
            }
          }
        }
      }

      if (matchResult.isMatched && matchResult.matchedLandmark != null) {
        final lm = matchResult.matchedLandmark!;
        if (_isManualFloorTransition && lm.category == 'staircase') {
          // Wait for a corridor or doorway landmark to confirm exact destination floor position
          // rather than claiming confirmed camera localization from a stairwell image alone.
          _consecutiveDestUnmatchedChecks++;
          _confidenceLevel = LocalizationConfidenceLevel.unavailable;
          _confidenceValue = 0.0;
          _trackingState = 'manual_transition';
          _statusMessage = 'Camera position unavailable—manual transition active';
          const transitionDetail =
              'Stairwell match ignored during manual transition; awaiting corridor/room sign';
          _logRejectionDiagnostic(
            code: 'transition_guard',
            activeFloorId: activeFloorId,
            landmarkId: lm.id,
            keypointsCount: queryExtraction.keypointsCount,
            isBlurred: queryExtraction.isBlurred,
            inliers: matchResult.inliers,
            goodMatches: matchResult.goodMatches,
            confidence: matchResult.confidence,
            detail: transitionDetail,
          );
          _appendTrace(
            LocalizationTraceEntry(
              timestamp: now,
              elapsedFromStartMs: _elapsedFromSessionStart(now),
              eventType: 'landmark_check',
              matchedLandmarkId: lm.id,
              matchedLandmarkName: lm.name,
              inliers: matchResult.inliers,
              goodMatches: matchResult.goodMatches,
              confidence: matchResult.confidence,
              floorId: lm.floorId,
              x: lm.x,
              y: lm.y,
              accepted: false,
              rejectionReason: '[transition_guard] $transitionDetail',
              durationMs: (_lastExtractMs ?? 0) + (_lastMatchMs ?? 0),
            ),
          );
          _previousFrameBytes = frameBytes;
          notifyListeners();
          return;
        }

        final wasManualTransition = _isManualFloorTransition;
        final confirmedDestFloorAfterClimb = (hasActiveStairContext || wasManualTransition) &&
            (effectiveTargetFloorId == null || lm.floorId == effectiveTargetFloorId) &&
            lm.category != 'staircase';

        // Spatial consistency check against current recent confirmed pose
        String? spatialRejectReason;
        if (_currentPose != null &&
            _confidenceLevel == LocalizationConfidenceLevel.confirmed &&
            _lastConfirmedTime != null &&
            now.difference(_lastConfirmedTime!).inSeconds < 12 &&
            !confirmedDestFloorAfterClimb &&
            !isInStairTransition) {
          final sameFloor = _currentPose!.floorId == lm.floorId;
          final dist = sameFloor
              ? math.sqrt(math.pow(_currentPose!.x - lm.x, 2) + math.pow(_currentPose!.y - lm.y, 2))
              : 9999.0;
          if (dist > 550.0 && (matchResult.confidence < 0.72 || matchResult.inliers < 22)) {
            spatialRejectReason =
                '[spatial_gate] Spatial consistency reject (${dist.toInt()}u jump at ${(matchResult.confidence * 100).toInt()}% / ${matchResult.inliers} inliers)';
          }
        }

        if (spatialRejectReason != null) {
          _logRejectionDiagnostic(
            code: 'spatial_gate',
            activeFloorId: activeFloorId,
            landmarkId: lm.id,
            keypointsCount: queryExtraction.keypointsCount,
            isBlurred: queryExtraction.isBlurred,
            inliers: matchResult.inliers,
            goodMatches: matchResult.goodMatches,
            confidence: matchResult.confidence,
            detail: spatialRejectReason,
          );
          _appendTrace(
            LocalizationTraceEntry(
              timestamp: now,
              elapsedFromStartMs: _elapsedFromSessionStart(now),
              eventType: 'landmark_check',
              matchedLandmarkId: lm.id,
              matchedLandmarkName: lm.name,
              inliers: matchResult.inliers,
              goodMatches: matchResult.goodMatches,
              confidence: matchResult.confidence,
              floorId: lm.floorId,
              x: lm.x,
              y: lm.y,
              headingDeg: lm.facingAngleDeg,
              routeSegment: _activeSegmentHint,
              displayedInstruction: _activeInstructionHint,
              accepted: false,
              rejectionReason: spatialRejectReason,
              durationMs: (_lastExtractMs ?? 0) + (_lastMatchMs ?? 0),
            ),
          );
          _previousFrameBytes = frameBytes;
          notifyListeners();
          return;
        }

        final prevLm = _lastConfirmedLandmark;
        final prevTime = _lastConfirmedTime;
        final resolvedHeadingRad = _resolveConsistentHeadingRad(lm, prevLm, prevTime);

        if (prevLm == null && _locateSessionStartedAt != null && _lastLocateDurationMs == null) {
          _lastLocateDurationMs = now.difference(_locateSessionStartedAt!).inMilliseconds;
        }

        _lastConfirmedLandmark = lm;
        _lastConfirmedTime = now;
        _consecutiveWeakOrBlurredFrames = 0;
        _consecutiveStairUnmatchedChecks = 0;
        _consecutiveDestUnmatchedChecks = 0;
        _isManualFloorTransition = false;
        _manualTransitionLandingNode = null;
        _isManualStartPose = false;
        _hasInitialLocalizationFailed = false;
        _initialLocalizationAttempts = 0;
        _initialLocalizationStartedAt = null;
        _smoothedVoForward = 0.0;
        _smoothedVoLateral = 0.0;
        _confidenceLevel = LocalizationConfidenceLevel.confirmed;
        _confidenceValue = matchResult.confidence;
        _lastInliersCount = matchResult.inliers;
        _lastInlierRatio = matchResult.inlierRatio;
        _estimatedUncertaintyMeters = matchResult.uncertaintyMeters;
        _trackingState = 'confirmed';

        if (confirmedDestFloorAfterClimb) {
          _stairTransitionPhase = StairTransitionPhase.resumingGuidance;
          _resumingGuidanceSince = now;
          _pendingLandingStairLandmark = null;
          _statusMessage =
              'Destination floor confirmed: ${lm.name} (${matchResult.inliers} inliers). Resuming guidance.';
        } else {
          if (lm.floorId == activeFloorId &&
              lm.category == 'staircase' &&
              (_stairTransitionPhase == StairTransitionPhase.approachingStaircase ||
                  isAtRouteStaircaseStep)) {
            _stairTransitionPhase = StairTransitionPhase.climbingStairs;
          } else if (_stairTransitionPhase == StairTransitionPhase.reachedLanding &&
              lm.floorId == activeFloorId &&
              lm.category != 'staircase' &&
              effectiveTargetFloorId != activeFloorId) {
            // Visitor returned back to verified origin-floor corridor landmark
            _stairTransitionPhase = StairTransitionPhase.approachingStaircase;
            _pendingLandingStairLandmark = null;
          }
          _statusMessage =
              'Confirmed: ${lm.name} (${matchResult.inliers} inliers, ${(matchResult.confidence * 100).toStringAsFixed(0)}% conf)';
        }

        _currentPose = UserPose(
          x: lm.x,
          y: lm.y,
          headingRad: resolvedHeadingRad,
          floorId: lm.floorId,
          confidence: matchResult.confidence,
          timestamp: now,
        );

        _appendTrace(
          LocalizationTraceEntry(
            timestamp: now,
            elapsedFromStartMs: _elapsedFromSessionStart(now),
            eventType: 'pose_update',
            matchedLandmarkId: lm.id,
            matchedLandmarkName: lm.name,
            inliers: matchResult.inliers,
            goodMatches: matchResult.goodMatches,
            confidence: matchResult.confidence,
            floorId: lm.floorId,
            x: lm.x,
            y: lm.y,
            headingDeg: resolvedHeadingRad * 180.0 / math.pi,
            routeSegment: _activeSegmentHint,
            displayedInstruction: _activeInstructionHint,
            accepted: true,
            durationMs: (_lastExtractMs ?? 0) + (_lastMatchMs ?? 0),
          ),
        );

        _previousFrameBytes = frameBytes;
        notifyListeners();
        return;
      } else {
        // Keep normal Floor 0 same-floor matching completely independent of stair-fallback failure tracking.
        // Only increment stair unmatched counter when the user is actually in a confirmed stair/cross-floor context.
        final hasConfirmedStairContext = isAtRouteStaircaseStep ||
            _stairTransitionPhase.isActiveTransition ||
            _lastConfirmedLandmark?.category == 'staircase' ||
            (isNearStaircase && (_activeRouteHint?.crossesFloors ?? false));

        if (_isManualFloorTransition) {
          _consecutiveDestUnmatchedChecks++;
        } else {
          if (hasConfirmedStairContext) {
            _consecutiveStairUnmatchedChecks++;
          }
          if (matchResult.statusMessage.contains('Position uncertain')) {
            _statusMessage = matchResult.statusMessage;
            _trackingState = 'uncertain';
          } else if (matchResult.statusMessage.contains('Motion blur detected')) {
            _statusMessage = matchResult.statusMessage;
            _trackingState = 'blurred';
          }
        }
        final diagCode = _isManualFloorTransition
            ? 'transition_guard'
            : (matchResult.rejectionCode ??
                (hasConfirmedStairContext ? 'stair_guard' : 'low_match_score'));
        final rawReason = matchResult.rejectionReason ?? matchResult.statusMessage;
        _logRejectionDiagnostic(
          code: diagCode,
          activeFloorId: activeFloorId,
          keypointsCount: queryExtraction.keypointsCount,
          isBlurred: queryExtraction.isBlurred,
          inliers: matchResult.inliers,
          goodMatches: matchResult.goodMatches,
          confidence: matchResult.confidence,
          detail: rawReason,
        );
        _appendTrace(
          LocalizationTraceEntry(
            timestamp: now,
            elapsedFromStartMs: _elapsedFromSessionStart(now),
            eventType: 'landmark_check',
            inliers: matchResult.inliers,
            goodMatches: matchResult.goodMatches,
            confidence: matchResult.confidence,
            floorId: activeFloorId,
            x: _currentPose?.x,
            y: _currentPose?.y,
            headingDeg: _currentPose?.headingDegrees,
            routeSegment: _activeSegmentHint,
            displayedInstruction: _activeInstructionHint,
            accepted: false,
            rejectionReason: '[$diagCode] $rawReason',
            durationMs: (_lastExtractMs ?? 0) + (_lastMatchMs ?? 0),
          ),
        );
      }

      // Track unsuccessful initial localization attempts when user has not yet localized
      if (_lastConfirmedLandmark == null &&
          !_isManualStartPose &&
          !_isManualFloorTransition &&
          !_confidenceLevel.isConfirmed) {
        _initialLocalizationStartedAt ??= now;
        _initialLocalizationAttempts++;
        final elapsed = now.difference(_initialLocalizationStartedAt!);
        if (_initialLocalizationAttempts >= maxInitialLocalizationAttempts ||
            elapsed >= initialLocalizationTimeout) {
          _hasInitialLocalizationFailed = true;
          _confidenceLevel = LocalizationConfidenceLevel.lost;
          _confidenceValue = 0.0;
          _estimatedUncertaintyMeters = 99.0;
          _trackingState = 'unmapped';
          _statusMessage =
              'Couldn’t locate you on this map. Move inside a mapped corridor or select a Manual Start (Testing).';
          _previousFrameBytes = frameBytes;
          notifyListeners();
          return;
        }
      }
    }

    // 2. If no landmark matched, attempt Visual Odometry ONLY when anchored by a confirmed visual landmark
    if (_isManualFloorTransition) {
      // Preserve verified destination stair node anchor & honest unavailable state while manual transition is active
      _confidenceLevel = LocalizationConfidenceLevel.unavailable;
      _confidenceValue = 0.0;
      _estimatedUncertaintyMeters = 4.0;
      _trackingState = 'manual_transition';
      _statusMessage = 'Camera position unavailable—manual transition active';
      if (_manualTransitionLandingNode != null && _currentPose != null) {
        _currentPose = _currentPose!.copyWith(
          x: _manualTransitionLandingNode!.x,
          y: _manualTransitionLandingNode!.y,
          floorId: _manualTransitionLandingNode!.floorId,
          confidence: 0.0,
        );
      }
      _previousFrameBytes = frameBytes;
      notifyListeners();
      return;
    }

    final isStairZoneActive = isAtRouteStaircaseStep ||
        _stairTransitionPhase == StairTransitionPhase.climbingStairs ||
        _stairTransitionPhase == StairTransitionPhase.reachedLanding ||
        _stairTransitionPhase == StairTransitionPhase.reacquiringOnDestFloor;

    if (_previousFrameBytes != null && _currentPose != null && _lastConfirmedTime != null) {
      try {
        final voStep = await _openCvService.estimateCameraMotion(
          prevFrameBytes: _previousFrameBytes!,
          currFrameBytes: frameBytes,
          isYuv: isYuv,
          width: width,
          height: height,
          bytesPerRow: bytesPerRow,
          rotationDegrees: rotationDegrees,
        );

        final secondsSinceConfirmed =
            DateTime.now().difference(_lastConfirmedTime!).inSeconds;

        if (voStep.isSuccessful && !voStep.isBlurred && voStep.inliers >= 10) {
          _consecutiveWeakOrBlurredFrames = 0;

          if (isStairZoneActive) {
            // Do not convert stair pitch/vertical bounce into bogus 2D floor (x, y) travel;
            // hold planar position at verified staircase/landing zone until destination landmark confirms floor.
            _smoothedVoForward = 0.0;
            _smoothedVoLateral = 0.0;
            _confidenceLevel = LocalizationConfidenceLevel.searching;
            _confidenceValue = 0.45;
            _estimatedUncertaintyMeters = 3.5;
            _trackingState = 'relocalizing';
            _statusMessage = _stairTransitionPhase == StairTransitionPhase.reacquiringOnDestFloor
                ? 'On landing — Scan corridor doors or signs to confirm floor.'
                : 'Stair movement tracked — Climb safely and scan landing signs upon arrival.';
          } else {
            final heading = _currentPose!.headingRad;
            final rawMag = math.sqrt(voStep.dx * voStep.dx + voStep.dy * voStep.dy);
            final isPureRotationOrPan =
                voStep.dTheta.abs() > 0.12 && voStep.dy.abs() < 12.0;

            double deltaX = 0.0;
            double deltaY = 0.0;
            // Use gentle horizontal optical flow pan for yaw instead of image-plane roll (dTheta)
            final deltaHeading = (voStep.dx.abs() >= 8.0 && voStep.dx.abs() <= 70.0)
                ? (-voStep.dx * 0.002).clamp(-0.08, 0.08)
                : 0.0;

            // Deadband & noise filter: when stationary (< 6px) or rotating in place, hold exact (x, y)
            if (rawMag < 6.0 || isPureRotationOrPan) {
              _smoothedVoForward = 0.0;
              _smoothedVoLateral = 0.0;
            } else {
              // Subtract stationary noise floor, convert to floor units, clamp, and smooth active motion
              final effectiveScale = (rawMag - 5.0) / rawMag;
              var rawForward = -voStep.dy * effectiveScale * 0.08;
              var rawLateral = voStep.dx * effectiveScale * 0.08;
              final stepMag = math.sqrt(rawForward * rawForward + rawLateral * rawLateral);
              if (stepMag > 14.0) {
                final clampScale = 14.0 / stepMag;
                rawForward *= clampScale;
                rawLateral *= clampScale;
              }
              _smoothedVoForward = 0.5 * _smoothedVoForward + 0.5 * rawForward;
              _smoothedVoLateral = 0.5 * _smoothedVoLateral + 0.5 * rawLateral;
              deltaX = (_smoothedVoForward * math.cos(heading) -
                  _smoothedVoLateral * math.sin(heading));
              deltaY = (_smoothedVoForward * math.sin(heading) +
                  _smoothedVoLateral * math.cos(heading));
            }

            final newX = _currentPose!.x + deltaX;
            final newY = _currentPose!.y + deltaY;

            if (secondsSinceConfirmed > 20) {
              _confidenceLevel = LocalizationConfidenceLevel.lost;
              _confidenceValue = 0.2;
              _estimatedUncertaintyMeters = 8.0;
              _trackingState = 'lost';
              _statusMessage =
                  'Tracking lost—relocalizing. Point camera toward a known door, sign, or landing.';
            } else {
              _confidenceLevel = LocalizationConfidenceLevel.estimated;
              _confidenceValue = math.max(0.3, 0.85 - (secondsSinceConfirmed * 0.02));
              _estimatedUncertaintyMeters = math.min(6.0, 1.0 + secondsSinceConfirmed * 0.15);
              _trackingState = voStep.trackingQuality;
              _statusMessage = (deltaX == 0.0 && deltaY == 0.0)
                  ? 'Camera stationary (${voStep.inliers} inliers). Scanning for landmarks...'
                  : 'Tracking movement via visual odometry (${voStep.inliers} inliers)...';
            }

            _lastInliersCount = voStep.inliers;
            _currentPose = _currentPose!.copyWith(
              x: newX,
              y: newY,
              headingRad: heading + deltaHeading,
              confidence: _confidenceValue,
              timestamp: DateTime.now(),
            );
          }
        } else {
          _smoothedVoForward = 0.0;
          _smoothedVoLateral = 0.0;
          _consecutiveWeakOrBlurredFrames++;
          final weakThreshold = isStairZoneActive ? 4 : 5;
          if (_consecutiveWeakOrBlurredFrames >= weakThreshold || secondsSinceConfirmed > 20) {
            _confidenceLevel = LocalizationConfidenceLevel.lost;
            _confidenceValue = 0.15;
            _estimatedUncertaintyMeters = 8.0;
            _trackingState = voStep.isBlurred ? 'blurred' : 'lost';
            _statusMessage = voStep.isBlurred
                ? 'Tracking lost—relocalizing (motion blur). Hold steady near a sign or landing.'
                : 'Tracking lost—relocalizing. Move to a well-lit sign/doorway or use recovery.';
          } else {
            _confidenceLevel = LocalizationConfidenceLevel.searching;
            _trackingState = voStep.isBlurred ? 'blurred' : 'weak';
            _statusMessage = voStep.isBlurred
                ? 'Motion blur detected — Hold steady to reacquire tracking...'
                : 'Visual tracking weak — Scanning surroundings for landmarks...';
          }
        }
      } catch (_) {}
    } else {
      final sawBlurOrLowFeatures = _trackingState == 'blurred' ||
          _statusMessage.toLowerCase().contains('motion blur');
      if (sawBlurOrLowFeatures) {
        _consecutiveWeakOrBlurredFrames++;
      }
      final weakThreshold = isStairZoneActive ? 4 : 5;
      if (_consecutiveWeakOrBlurredFrames >= weakThreshold) {
        _confidenceLevel = LocalizationConfidenceLevel.lost;
        _confidenceValue = 0.15;
        _estimatedUncertaintyMeters = 8.0;
        _trackingState = 'blurred';
        _statusMessage =
            'Tracking lost—relocalizing (motion blur). Hold camera steady near a recognizable sign or landing.';
      } else {
        _confidenceLevel = LocalizationConfidenceLevel.searching;
        _trackingState = sawBlurOrLowFeatures ? 'blurred' : 'locating';
        _statusMessage = isStairZoneActive
            ? 'Relocalizing on stairs — Point camera at landing or corridor signs...'
            : (_isManualStartPose
                ? 'Manual start (Testing) — Scan a nearby landmark to track live movement.'
                : 'Locating you… Scanning visual landmarks ($_initialLocalizationAttempts/$maxInitialLocalizationAttempts)...');
      }
    }

    _previousFrameBytes = frameBytes;
    notifyListeners();
  }

  /// Computes a physically consistent heading without snapping into false 180-deg "Turn Around"
  /// from reference photos facing doors/walls or opposite ends of a corridor.
  double _resolveConsistentHeadingRad(
    VisualLandmark lm,
    VisualLandmark? prevLm,
    DateTime? prevTime,
  ) {
    final snapshotRad = lm.facingAngleDeg * math.pi / 180.0;
    const pairedDirectionalCorridorIds = {'lm_F03_02', 'lm_F03_03'};

    // 1. If we moved noticeably between two confirmed landmarks on the same floor, travel direction wins
    if (prevLm != null &&
        prevTime != null &&
        prevLm.floorId == lm.floorId &&
        DateTime.now().difference(prevTime).inSeconds <= 30) {
      final dx = lm.x - prevLm.x;
      final dy = lm.y - prevLm.y;
      if (dx * dx + dy * dy >= 35.0 * 35.0) {
        return math.atan2(dy, dx);
      }
    }

    // 2. Paired opposite corridor views retain explicit camera-facing evidence
    if (pairedDirectionalCorridorIds.contains(lm.id)) {
      return snapshotRad;
    }

    // 3. When guiding along an active route and confirming a non-corridor doorway/entrance/landing
    // (whose photo angle faces a door/facade rather than the walk path), align initial heading
    // with the walkable route edge leaving that landmark so "Turn Around" isn't shown falsely.
    final route = _activeRouteHint;
    if (route != null && lm.category != 'corridor') {
      final floorNodes = route.nodes.where((n) => n.floorId == lm.floorId).toList();
      if (floorNodes.length >= 2) {
        int bestIdx = 0;
        double bestDist = double.infinity;
        for (int i = 0; i < floorNodes.length - 1; i++) {
          final n = floorNodes[i];
          if (lm.associatedNodeId != null && n.id == lm.associatedNodeId) {
            bestIdx = i;
            break;
          }
          final d = math.pow(n.x - lm.x, 2) + math.pow(n.y - lm.y, 2);
          if (d < bestDist) {
            bestDist = d.toDouble();
            bestIdx = i;
          }
        }
        final p1 = floorNodes[bestIdx];
        final p2 = floorNodes[bestIdx + 1];
        final segDx = p2.x - p1.x;
        final segDy = p2.y - p1.y;
        if (segDx * segDx + segDy * segDy > 1.0) {
          return math.atan2(segDy, segDx);
        }
      }
    }

    return snapshotRad;
  }

  /// Instantly relocalizes the user to a confirmed landmark (e.g., manual trigger or test).
  void relocalizeWithLandmark(VisualLandmark lm, {double confidence = 0.95}) {
    _lastConfirmedLandmark = lm;
    _lastConfirmedTime = DateTime.now();
    _consecutiveWeakOrBlurredFrames = 0;
    _consecutiveStairUnmatchedChecks = 0;
    _consecutiveDestUnmatchedChecks = 0;
    _isManualFloorTransition = false;
    _manualTransitionLandingNode = null;
    _isManualStartPose = false;
    _hasInitialLocalizationFailed = false;
    _initialLocalizationAttempts = 0;
    _initialLocalizationStartedAt = null;
    _activeRouteHint = null;
    _activeSegmentHint = null;
    _activeInstructionHint = null;
    _smoothedVoForward = 0.0;
    _smoothedVoLateral = 0.0;
    _confidenceLevel = LocalizationConfidenceLevel.confirmed;
    _confidenceValue = confidence;
    _lastInliersCount = lm.keypointCount;
    _lastInlierRatio = 0.85;
    _estimatedUncertaintyMeters = 0.5;
    _trackingState = 'confirmed';

    if (_transitionTargetFloorId != null &&
        lm.floorId == _transitionTargetFloorId &&
        (_stairTransitionPhase == StairTransitionPhase.climbingStairs ||
            _stairTransitionPhase == StairTransitionPhase.reachedLanding ||
            _stairTransitionPhase == StairTransitionPhase.reacquiringOnDestFloor)) {
      _stairTransitionPhase = StairTransitionPhase.resumingGuidance;
      _resumingGuidanceSince = DateTime.now();
      _pendingLandingStairLandmark = null;
      _statusMessage = 'Confirmed: ${lm.name} on destination floor. Resuming guidance.';
    } else if (lm.category == 'staircase' &&
        _stairTransitionPhase == StairTransitionPhase.approachingStaircase) {
      _stairTransitionPhase = StairTransitionPhase.climbingStairs;
      _statusMessage = 'Confirmed: ${lm.name} (${(confidence * 100).toStringAsFixed(0)}% confidence)';
    } else {
      _statusMessage = 'Confirmed: ${lm.name} (${(confidence * 100).toStringAsFixed(0)}% confidence)';
    }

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

  /// Determines if the user is in the immediate vicinity of a verified staircase.
  /// Strictly prevents cross-floor matching during normal corridor navigation.
  bool _isAtStaircaseTransition(List<VisualLandmark> landmarksOnFloor) {
    if (_lastConfirmedLandmark != null &&
        (_lastConfirmedLandmark!.id.toLowerCase().contains('stair') ||
         _lastConfirmedLandmark!.name.toLowerCase().contains('stair'))) {
      return true;
    }
    if (_currentPose != null) {
      for (final lm in landmarksOnFloor) {
        if (lm.id.toLowerCase().contains('stair') || lm.name.toLowerCase().contains('stair')) {
          final dx = lm.x - _currentPose!.x;
          final dy = lm.y - _currentPose!.y;
          if (dx * dx + dy * dy <= 90.0 * 90.0) { // within ~3.6 meters
            return true;
          }
        }
      }
    }
    return false;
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
  /// Advances smoothly and monotonically along the polyline segments without backward snapping.
  void startDemoWalk(NavRoute route, {double speedMultiplier = 1.0}) {
    stopDemoWalk();
    if (route.nodes.length < 2) return;

    _isSimulationActive = true;
    _isManualFloorTransition = false;
    _manualTransitionLandingNode = null;
    _consecutiveStairUnmatchedChecks = 0;
    _consecutiveDestUnmatchedChecks = 0;
    _stairTransitionPhase = StairTransitionPhase.none;
    _simulatedRoute = route;
    _simulationNodeIndex = 0;
    _simulationSegmentDistance = 0.0;
    _simulationSpeedMultiplier = speedMultiplier;
    _lastConfirmedLandmark = null;
    _lastConfirmedTime = null;
    _previousFrameBytes = null;
    _confidenceLevel = LocalizationConfidenceLevel.simulation;
    _confidenceValue = 1.0;
    _statusMessage = 'Simulation Mode: Navigating to ${route.targetDestinationName}';

    final start = route.nodes.first;
    final next = route.nodes[1];
    _simulationHeading = math.atan2(next.y - start.y, next.x - start.x);

    _currentPose = UserPose(
      x: start.x,
      y: start.y,
      headingRad: _simulationHeading,
      floorId: start.floorId,
      confidence: 1.0,
      timestamp: DateTime.now(),
    );
    notifyListeners();

    // 33ms interval (~30 FPS) provides continuous, fluid animation
    const intervalMs = 33;
    _simulationTimer = Timer.periodic(const Duration(milliseconds: intervalMs), (_) {
      _stepSimulation();
    });
  }

  void _stepSimulation() {
    if (_simulatedRoute == null || _simulatedRoute!.nodes.length < 2) {
      stopDemoWalk();
      return;
    }

    final nodes = _simulatedRoute!.nodes;
    if (_simulationNodeIndex >= nodes.length - 1) {
      _statusMessage = 'Simulation complete: Reached destination.';
      stopDemoWalk(isComplete: true);
      return;
    }

    // Steady physical speed: ~36 map units per second at 1.0x
    const tickSec = 0.033;
    final moveDist = 36.0 * _simulationSpeedMultiplier * tickSec;
    double remainingAdvance = moveDist;

    while (remainingAdvance > 0 && _simulationNodeIndex < nodes.length - 1) {
      final from = nodes[_simulationNodeIndex];
      final to = nodes[_simulationNodeIndex + 1];

      // Handle floor transition with a clear visual transition dwell before switching floors
      if (from.floorId != to.floorId) {
        if (!_isSimulationTransitioningFloors) {
          _isSimulationTransitioningFloors = true;
          _simulationTransitionHoldTicks =
              (36 / _simulationSpeedMultiplier).round().clamp(1, 36);
          _statusMessage =
              'Changing floors (Simulation): Moving from ${from.floorId == 'floor_1' ? 'Floor 1' : 'Floor 0'} to ${to.floorId == 'floor_1' ? 'Floor 1' : 'Floor 0'} via ${to.name}';
          _currentPose = UserPose(
            x: from.x,
            y: from.y,
            headingRad: _simulationHeading,
            floorId: from.floorId,
            confidence: 1.0,
            timestamp: DateTime.now(),
          );
          notifyListeners();
          return;
        }

        if (_simulationTransitionHoldTicks > 1) {
          _simulationTransitionHoldTicks--;
          return;
        }

        _isSimulationTransitioningFloors = false;
        _simulationTransitionHoldTicks = 0;
        _simulationNodeIndex++;
        _simulationSegmentDistance = 0.0;
        remainingAdvance = 0.0;

        // Immediately orient heading along the first segment on the destination floor
        if (_simulationNodeIndex < nodes.length - 1) {
          final nextOnNewFloor = nodes[_simulationNodeIndex + 1];
          if (nextOnNewFloor.floorId == to.floorId) {
            final ndx = nextOnNewFloor.x - to.x;
            final ndy = nextOnNewFloor.y - to.y;
            if (ndx * ndx + ndy * ndy > 0.001) {
              _simulationHeading = math.atan2(ndy, ndx);
            }
          }
        }

        _statusMessage = 'Simulation Mode: Transitioned to ${to.floorId == 'floor_1' ? 'Floor 1' : 'Floor 0'} at ${to.name}';
        _currentPose = UserPose(
          x: to.x,
          y: to.y,
          headingRad: _simulationHeading,
          floorId: to.floorId,
          confidence: 1.0,
          timestamp: DateTime.now(),
        );
        notifyListeners();
        return;
      }

      final dx = to.x - from.x;
      final dy = to.y - from.y;
      final segLen = math.sqrt(dx * dx + dy * dy);

      if (segLen <= 0.001) {
        _simulationNodeIndex++;
        _simulationSegmentDistance = 0.0;
        continue;
      }

      final distLeftOnSeg = segLen - _simulationSegmentDistance;

      if (remainingAdvance >= distLeftOnSeg) {
        // Monotonically roll over to next segment; never reset to earlier checkpoint
        remainingAdvance -= distLeftOnSeg;
        _simulationNodeIndex++;
        _simulationSegmentDistance = 0.0;

        if (_simulationNodeIndex >= nodes.length - 1) {
          _currentPose = UserPose(
            x: nodes.last.x,
            y: nodes.last.y,
            headingRad: _simulationHeading,
            floorId: nodes.last.floorId,
            confidence: 1.0,
            timestamp: DateTime.now(),
          );
          _statusMessage = 'Simulation complete: Reached destination.';
          stopDemoWalk(isComplete: true);
          notifyListeners();
          return;
        }
      } else {
        _simulationSegmentDistance += remainingAdvance;
        remainingAdvance = 0.0;
      }
    }

    if (_simulationNodeIndex >= nodes.length - 1) return;

    final curFrom = nodes[_simulationNodeIndex];
    final curTo = nodes[_simulationNodeIndex + 1];
    final curDx = curTo.x - curFrom.x;
    final curDy = curTo.y - curFrom.y;
    final curSegLen = math.sqrt(curDx * curDx + curDy * curDy);

    final progressFraction = (curSegLen > 0.001)
        ? (_simulationSegmentDistance / curSegLen).clamp(0.0, 1.0)
        : 0.0;

    final currX = curFrom.x + curDx * progressFraction;
    final currY = curFrom.y + curDy * progressFraction;

    // Smooth shortest-arc heading rotation towards segment direction
    final targetHeading = math.atan2(curDy, curDx);
    var angleDiff = targetHeading - _simulationHeading;
    while (angleDiff > math.pi) {
      angleDiff -= 2 * math.pi;
    }
    while (angleDiff < -math.pi) {
      angleDiff += 2 * math.pi;
    }

    final maxTurn = 0.14 * _simulationSpeedMultiplier;
    if (angleDiff.abs() <= maxTurn) {
      _simulationHeading = targetHeading;
    } else {
      _simulationHeading += angleDiff.sign * maxTurn;
    }
    while (_simulationHeading > math.pi) {
      _simulationHeading -= 2 * math.pi;
    }
    while (_simulationHeading < -math.pi) {
      _simulationHeading += 2 * math.pi;
    }

    _currentPose = UserPose(
      x: currX,
      y: currY,
      headingRad: _simulationHeading,
      floorId: curFrom.floorId,
      confidence: 1.0,
      timestamp: DateTime.now(),
    );
    notifyListeners();
  }

  void stopDemoWalk({
    bool isComplete = false,
    bool notify = true,
    bool clearSimulatedPose = false,
  }) {
    _simulationTimer?.cancel();
    _simulationTimer = null;
    _isSimulationTransitioningFloors = false;
    _simulationTransitionHoldTicks = 0;
    _simulatedRoute = null;
    _simulationNodeIndex = 0;
    _simulationSegmentDistance = 0.0;
    if (_isSimulationActive) {
      _isSimulationActive = false;
      if (!isComplete) {
        _confidenceLevel = LocalizationConfidenceLevel.searching;
        _statusMessage = 'Simulation stopped. Live camera tracking active.';
      }
    }
    if (clearSimulatedPose) {
      if (_confidenceLevel == LocalizationConfidenceLevel.simulation) {
        _currentPose = null;
        _lastConfirmedLandmark = null;
        _lastConfirmedTime = null;
        _confidenceLevel = LocalizationConfidenceLevel.searching;
        _confidenceValue = 0.0;
      }
      _isManualStartPose = false;
      _isManualFloorTransition = false;
      _manualTransitionLandingNode = null;
      _consecutiveStairUnmatchedChecks = 0;
      _consecutiveDestUnmatchedChecks = 0;
      _hasInitialLocalizationFailed = false;
      _initialLocalizationAttempts = 0;
      _initialLocalizationStartedAt = null;
      _smoothedVoForward = 0.0;
      _smoothedVoLateral = 0.0;
    }
    if (notify) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _simulationTimer?.cancel();
    super.dispose();
  }
}
