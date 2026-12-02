import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../models/building.dart';
import '../../../models/nav_graph.dart';
import '../../../models/nav_route.dart';
import '../../../models/visual_slam_state.dart';
import '../../../services/a_star_router.dart';
import '../../../services/slam_service.dart';
import '../../../services/vision_service.dart';
import '../../widgets/interactive_map_view.dart';
import '../../widgets/turn_by_turn_banner.dart';
import '../../theme/app_colors.dart';

class _PendingStreamFrame {
  final Uint8List yBytes;
  final int width;
  final int height;
  final int bytesPerRow;
  final int rotationDegrees;

  const _PendingStreamFrame({
    required this.yBytes,
    required this.width,
    required this.height,
    required this.bytesPerRow,
    required this.rotationDegrees,
  });
}

enum NavViewLayout { split, mapOnly, cameraOnly }

/// Screen 4B: Live Visitor Indoor Navigation Screen.
///
/// Implements:
/// - Step-by-step turn-by-turn guidance along calculated A* route
/// - OpenCV camera landmark recognition & visual odometry
/// - Live tracking confidence indicator (Confirmed, Estimated, Searching, Lost & Relocalizing)
/// - Multi-floor guidance for staircases and elevators
/// - Distinct simulated walk testing clearly separated from camera localization
class UserNavigationScreen extends StatefulWidget {
  final Building building;
  final String initialFloorId;
  final NavRoute? route;
  final Destination? startDestination;
  final Destination? targetDestination;
  final bool isManualStart;

  const UserNavigationScreen({
    super.key,
    required this.building,
    required this.initialFloorId,
    this.route,
    this.startDestination,
    this.targetDestination,
    this.isManualStart = false,
  });

  @override
  State<UserNavigationScreen> createState() => _UserNavigationScreenState();
}

class _UserNavigationScreenState extends State<UserNavigationScreen> {
  final SlamService _slam = SlamService.instance;

  CameraController? _cameraController;
  bool _isCameraReady = false;
  String? _cameraNotice;

  Timer? _frameSamplingTimer;
  bool _isCapturingFrame = false;
  DateTime? _lastProcessedFrameTime;
  bool _isStreaming = false;
  NavViewLayout _layout = NavViewLayout.cameraOnly;

  late String _activeFloorId;
  NavRoute? _activeRoute;
  int _currentStepIndex = 0;
  bool _hasArrived = false;
  bool _isAwaitingLocalization = false;
  bool _isManualStartMode = false;
  bool _awaitingPostTransitionRelocalization = false;

  // Off-route detection & dynamic rerouting state
  String? _rerouteNotice;
  Timer? _rerouteNoticeTimer;
  int _consecutiveOffRouteCount = 0;
  bool _isReroutingInProgress = false;

  // UI performance & rendering throttling
  Timer? _uiThrottleTimer;
  bool _hasPendingUiUpdate = false;
  List<VisualLandmark>? _cachedBuildingLandmarks;
  UserPose? _lastEvaluatedDeviationPose;
  DateTime? _lastEvaluatedDeviationTime;
  double _cachedDistanceToRoute = 0.0;

  // Heading smoothing, lookahead targeting & turn hysteresis
  double? _smoothedDeltaAngle;
  String _activeTurnDesc = 'Straight Ahead';
  IconData _activeTurnIcon = Icons.arrow_upward_rounded;
  int _consecutiveUturnCount = 0;
  _PendingStreamFrame? _pendingStreamFrame;

  @override
  void initState() {
    super.initState();
    // Always discard any leftover simulation state or simulated pose before live camera navigation
    _slam.stopDemoWalk(clearSimulatedPose: true, notify: false);

    _activeFloorId = widget.initialFloorId;
    _activeRoute = widget.route;
    _currentStepIndex = 0;
    _hasArrived = false;
    _isAwaitingLocalization = widget.route == null;
    _isManualStartMode = widget.isManualStart && widget.route != null && widget.startDestination != null;
    _awaitingPostTransitionRelocalization = false;
    _slam.addListener(_onSlamStateUpdated);

    // Pre-cache verified non-draft building landmarks once to avoid re-allocating on every camera frame
    _cachedBuildingLandmarks = <VisualLandmark>[];
    for (final f in widget.building.floors) {
      if (f.isDraft) continue;
      _cachedBuildingLandmarks!.addAll(f.landmarks.where((l) => !l.isDraft));
    }
    unawaited(VisionService.instance.registerLandmarks(_cachedBuildingLandmarks!));

    // Never reuse Demo Walk, stale, or manual-test poses as confirmed live camera position
    final existingPose = _slam.currentPose;
    final hasFreshConfirmedPose = existingPose != null &&
        _slam.confidenceLevel.isConfirmed &&
        !_slam.isManualStartPose &&
        DateTime.now().difference(existingPose.timestamp).inSeconds <= 20;

    if (widget.route != null && widget.route!.nodes.isNotEmpty) {
      _activeFloorId = widget.route!.startFloorId;
      if (widget.startDestination != null || existingPose == null || !hasFreshConfirmedPose) {
        final start = widget.route!.nodes.first;
        _slam.setInitialPose(
          UserPose(
            x: start.x,
            y: start.y,
            floorId: widget.route!.startFloorId,
            confidence: 0.8,
            timestamp: DateTime.now(),
          ),
          notify: false,
          isManualStart: _isManualStartMode,
        );
      }
      _slam.updateCrossFloorStairContext(
        route: _activeRoute,
        currentStep: _currentStep,
        activeFloorId: _activeFloorId,
        notify: false,
      );
    } else if (!hasFreshConfirmedPose) {
      _slam.beginInitialLocalization(notify: false);
    } else if (_isAwaitingLocalization && widget.targetDestination != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _slam.currentPose != null) {
          _activeFloorId = _slam.currentPose!.floorId;
          _calculateRouteFromPose(_slam.currentPose!);
        }
      });
    }

    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isNotEmpty) {
        final backCam = cameras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
          orElse: () => cameras.first,
        );

        _cameraController = CameraController(
          backCam,
          ResolutionPreset.medium,
          enableAudio: false,
          imageFormatGroup: ImageFormatGroup.yuv420,
        );

        await _cameraController!.initialize();
        if (mounted) {
          setState(() => _isCameraReady = true);
          _startCameraSampling();
        }
      } else {
        setState(() => _cameraNotice = 'No camera hardware detected. Visual odometry will run in standby.');
      }
    } catch (e) {
      setState(() => _cameraNotice = 'Camera standby: $e');
    }
  }

  void _startCameraSampling() {
    _frameSamplingTimer?.cancel();
    if (_cameraController == null || !_isCameraReady) return;

    try {
      _cameraController!.startImageStream((CameraImage image) {
        if (!mounted || !_isCameraReady || _cameraController == null) return;
        if (_slam.isSimulationActive) return;

        final now = DateTime.now();
        final plane = image.planes[0];
        final sensorRotation = _cameraController?.description.sensorOrientation ?? 90;

        // If native matching is currently in flight, keep ONLY the newest Y-plane snapshot
        // so stale queued frames are discarded immediately rather than blocking newer scenes.
        if (_isCapturingFrame) {
          _pendingStreamFrame = _PendingStreamFrame(
            yBytes: Uint8List.fromList(plane.bytes),
            width: image.width,
            height: image.height,
            bytesPerRow: plane.bytesPerRow,
            rotationDegrees: sensorRotation,
          );
          return;
        }

        // Throttle active stream dispatches to ~11 FPS (~90ms)
        if (_lastProcessedFrameTime != null &&
            now.difference(_lastProcessedFrameTime!).inMilliseconds < 90) {
          return;
        }

        _isCapturingFrame = true;
        _lastProcessedFrameTime = now;

        _processRawStreamFrame(
          yBytes: plane.bytes,
          width: image.width,
          height: image.height,
          bytesPerRow: plane.bytesPerRow,
          rotationDegrees: sensorRotation,
        );
      });
      _isStreaming = true;
    } catch (e) {
      debugPrint('[UserNav] startImageStream fallback: $e');
      _startFallbackPeriodicSampling();
    }
  }

  String? _expectedTransitionTargetFloorId() {
    if (_activeRoute == null || !_activeRoute!.crossesFloors) return null;
    for (final step in _activeRoute!.steps) {
      if (step.isFloorTransition && step.startNode.floorId == _activeFloorId) {
        return step.endNode.floorId;
      }
    }
    return null;
  }

  bool _isAtOrApproachingStaircaseTransition() {
    if (_activeRoute == null || !_activeRoute!.crossesFloors) return false;
    if (_slam.isInStairTransition) return true;
    final step = _currentStep;
    if (step != null && step.isFloorTransition) return true;
    final pose = _slam.currentPose;
    for (final s in _activeRoute!.steps) {
      if (s.isFloorTransition && s.startNode.floorId == _activeFloorId) {
        if (step != null && step.toNodeId == s.startNode.id) return true;
        if (pose != null && pose.floorId == s.startNode.floorId) {
          final dx = pose.x - s.startNode.x;
          final dy = pose.y - s.startNode.y;
          if (dx * dx + dy * dy <= 115.0 * 115.0) {
            return true;
          }
        }
      }
    }
    return false;
  }

  Future<void> _processRawStreamFrame({
    required Uint8List yBytes,
    required int width,
    required int height,
    required int bytesPerRow,
    required int rotationDegrees,
  }) async {
    try {
      final currentFloor = widget.building.getFloorById(_activeFloorId) ?? widget.building.floors.first;

      await _slam.processCameraFrameStream(
        yBytes: yBytes,
        width: width,
        height: height,
        bytesPerRow: bytesPerRow,
        rotationDegrees: rotationDegrees,
        landmarksOnFloor: currentFloor.landmarks,
        activeFloorId: _activeFloorId,
        allBuildingLandmarks: _cachedBuildingLandmarks,
        expectedTransitionTargetFloorId: _expectedTransitionTargetFloorId(),
        isAtRouteStaircaseStep: _isAtOrApproachingStaircaseTransition(),
        timestamp: DateTime.now(),
      );
    } catch (e) {
      debugPrint('[CameraSampling] stream frame drop: $e');
    } finally {
      if (!mounted) {
        _pendingStreamFrame = null;
        _isCapturingFrame = false;
      } else {
        final nextPending = _pendingStreamFrame;
        _pendingStreamFrame = null;
        if (nextPending != null && !_slam.isSimulationActive) {
          _lastProcessedFrameTime = DateTime.now();
          unawaited(
            _processRawStreamFrame(
              yBytes: nextPending.yBytes,
              width: nextPending.width,
              height: nextPending.height,
              bytesPerRow: nextPending.bytesPerRow,
              rotationDegrees: nextPending.rotationDegrees,
            ),
          );
        } else {
          _isCapturingFrame = false;
        }
      }
    }
  }

  void _startFallbackPeriodicSampling() {
    _frameSamplingTimer?.cancel();
    _frameSamplingTimer = Timer.periodic(const Duration(milliseconds: 550), (_) async {
      if (!mounted || _isCapturingFrame || !_isCameraReady || _cameraController == null) return;
      if (_slam.isSimulationActive) return;

      _isCapturingFrame = true;
      try {
        final photo = await _cameraController!.takePicture();
        final bytes = await photo.readAsBytes();

        final currentFloor = widget.building.getFloorById(_activeFloorId) ?? widget.building.floors.first;
        final allBuildingLandmarks = <VisualLandmark>[];
        for (final f in widget.building.floors) {
          if (f.isDraft) continue;
          allBuildingLandmarks.addAll(f.landmarks.where((l) => !l.isDraft));
        }

        final sensorRotation = _cameraController?.description.sensorOrientation ?? 90;

        await _slam.processCameraFrame(
          frameBytes: bytes,
          rotationDegrees: sensorRotation,
          landmarksOnFloor: currentFloor.landmarks,
          activeFloorId: _activeFloorId,
          allBuildingLandmarks: allBuildingLandmarks,
          expectedTransitionTargetFloorId: _expectedTransitionTargetFloorId(),
          isAtRouteStaircaseStep: _isAtOrApproachingStaircaseTransition(),
        );
      } catch (e) {
        debugPrint('[CameraSampling] frame drop: $e');
      } finally {
        if (mounted) _isCapturingFrame = false;
      }
    });
  }

  @override
  void dispose() {
    _uiThrottleTimer?.cancel();
    _rerouteNoticeTimer?.cancel();
    _frameSamplingTimer?.cancel();
    if (_isStreaming && _cameraController != null) {
      try {
        _cameraController!.stopImageStream();
      } catch (_) {}
    }
    _cameraController?.dispose();
    _slam.removeListener(_onSlamStateUpdated);
    _slam.stopDemoWalk(notify: false);
    super.dispose();
  }

  void _onSlamStateUpdated() {
    if (!mounted) return;

    final pose = _slam.currentPose;
    if (pose != null) {
      if (_slam.confidenceLevel.isConfirmed && !_slam.isManualStartPose) {
        _isManualStartMode = false;
      }

      // Switch active floor map ONLY when simulated walk crosses floors or camera confirms a transition
      if (pose.floorId != _activeFloorId &&
          (_slam.isSimulationActive || _slam.confidenceLevel.isConfirmed)) {
        _activeFloorId = pose.floorId;
        _smoothedDeltaAngle = null;
        if (_activeRoute != null && !_slam.isSimulationActive) {
          final matchedNodeId = _slam.lastConfirmedLandmark?.associatedNodeId;
          int destFloorStepIdx = -1;
          if (matchedNodeId != null) {
            destFloorStepIdx = _activeRoute!.steps.indexWhere(
              (s) => s.floorId == pose.floorId && s.startNode.id == matchedNodeId,
            );
          }
          if (destFloorStepIdx < 0) {
            destFloorStepIdx = _activeRoute!.steps.indexWhere((s) => s.floorId == pose.floorId);
          }
          if (destFloorStepIdx >= 0) {
            _currentStepIndex = destFloorStepIdx;
          }
        }
      }

      if (_slam.confidenceLevel.isConfirmed &&
          _awaitingPostTransitionRelocalization &&
          pose.floorId == _activeFloorId) {
        _awaitingPostTransitionRelocalization = false;
      }

      // If awaiting initial localization and we just obtained a confirmed live landmark position:
      if (_isAwaitingLocalization &&
          _slam.confidenceLevel.isConfirmed &&
          !_slam.isManualStartPose &&
          widget.targetDestination != null) {
        _calculateRouteFromPose(pose);
      } else if (_activeRoute != null) {
        if (_slam.isSimulationActive) {
          // Keep banner/HUD step synchronized directly with Demo Walk progression
          _currentStepIndex = _slam.simulationStepIndex.clamp(0, _activeRoute!.steps.length - 1);
          _updateRouteStep();
        } else {
          // Synchronize stair-climb phase before checking deviation
          _slam.updateCrossFloorStairContext(
            route: _activeRoute,
            currentStep: _currentStep,
            activeFloorId: _activeFloorId,
            notify: false,
          );

          // 1. Off-Route & Wrong Path Detection (paused on staircases / while relocalizing)
          final onStairsOrRelocalizing = _slam.stairTransitionPhase.suppressesTurnGuidance ||
              (_currentStep?.isFloorTransition ?? false);
          if (!onStairsOrRelocalizing) {
            _checkRouteDeviation(pose);
          } else {
            _consecutiveOffRouteCount = 0;
          }

          // 2. Advance turn-by-turn guidance ONLY from fresh valid live localization updates
          _updateRouteStep();
        }
      }
    }

    final bool forceImmediateUiRefresh = _slam.confidenceLevel.isConfirmed ||
        _slam.isManualFloorTransition ||
        _slam.hasInitialLocalizationFailed;

    // Coalesce / throttle routine VO UI rebuilds to ~12 FPS (~85ms),
    // while committing milestone transitions (confirmed pose / manual stair state) immediately.
    if (forceImmediateUiRefresh || _uiThrottleTimer == null || !_uiThrottleTimer!.isActive) {
      _uiThrottleTimer?.cancel();
      _hasPendingUiUpdate = false;
      setState(() {});
      _uiThrottleTimer = Timer(const Duration(milliseconds: 85), () {
        if (_hasPendingUiUpdate && mounted) {
          _hasPendingUiUpdate = false;
          setState(() {});
        }
      });
    } else {
      _hasPendingUiUpdate = true;
    }
  }

  void _calculateRouteFromPose(UserPose pose) {
    if (widget.targetDestination == null) return;
    final floor = widget.building.getFloorById(pose.floorId) ?? _currentFloor;
    if (floor.nodes.isEmpty) return;

    // Find nearest reachable navigation node
    RawNavNode closestNode = floor.nodes.first;
    double minD = double.infinity;
    for (final node in floor.nodes) {
      final d = math.sqrt(math.pow(pose.x - node.x, 2) + math.pow(pose.y - node.y, 2));
      if (d < minD) {
        minD = d;
        closestNode = node;
      }
    }

    try {
      final sw = Stopwatch()..start();
      final graph = NavGraph.fromBuilding(widget.building);
      final newRoute = AStarRouter.findRoute(
        graph: graph,
        building: widget.building,
        startNodeId: closestNode.id,
        targetNodeId: widget.targetDestination!.nodeId,
        startName: _slam.lastConfirmedLandmark?.name ?? closestNode.name,
        destName: widget.targetDestination!.name,
      );
      sw.stop();

      _slam.recordRouteCalculationTiming(
        isReroute: false,
        durationMs: sw.elapsedMilliseconds,
        route: newRoute,
      );

      setState(() {
        _activeRoute = newRoute;
        _activeFloorId = newRoute.startFloorId;
        _currentStepIndex = 0;
        _isAwaitingLocalization = false;
        _isManualStartMode = false;
        _smoothedDeltaAngle = null;
        _consecutiveUturnCount = 0;
        _rerouteNotice = '📍 Location established: ${_slam.lastConfirmedLandmark?.name ?? closestNode.name}. Navigation started!';
      });

      _rerouteNoticeTimer?.cancel();
      _rerouteNoticeTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _rerouteNotice = null);
      });
    } catch (e) {
      debugPrint('[AutoLocalization] A* recalculation notice: $e');
    }
  }

  void _checkRouteDeviation(UserPose pose) {
    if (_hasArrived || _isReroutingInProgress || _slam.isSimulationActive || _activeRoute == null) return;
    if (widget.targetDestination == null) return;

    // Reject rerouting from untrusted, lost, searching, or stale poses
    final conf = _slam.confidenceLevel;
    if (conf == LocalizationConfidenceLevel.lost ||
        conf == LocalizationConfidenceLevel.unavailable ||
        conf == LocalizationConfidenceLevel.searching) {
      _consecutiveOffRouteCount = 0;
      return;
    }
    final isStale = DateTime.now().difference(pose.timestamp).inSeconds > 4;
    if (isStale) {
      _consecutiveOffRouteCount = 0;
      return;
    }

    // Cache distance calculation: only recompute when pose moved >= 6 map units or after 300ms
    final now = DateTime.now();
    if (_lastEvaluatedDeviationPose == null ||
        now.difference(_lastEvaluatedDeviationTime ?? now).inMilliseconds > 300 ||
        math.sqrt(math.pow(pose.x - _lastEvaluatedDeviationPose!.x, 2) +
            math.pow(pose.y - _lastEvaluatedDeviationPose!.y, 2)) >= 6.0) {
      _cachedDistanceToRoute = SlamService.distanceToRoute(pose, _activeRoute!);
      _lastEvaluatedDeviationPose = pose;
      _lastEvaluatedDeviationTime = now;
    }

    // Trigger immediate reroute on a verified landmark fix off-route (> 55 units),
    // or after 3 consecutive off-route VO frames (> 65 units).
    final isConfirmedFixOffRoute =
        conf == LocalizationConfidenceLevel.confirmed &&
        _slam.confidenceValue >= 0.65 &&
        _cachedDistanceToRoute > 55.0;

    if (isConfirmedFixOffRoute) {
      _triggerDynamicReroute(pose);
      return;
    }

    if (_cachedDistanceToRoute > 65.0 && _cachedDistanceToRoute != double.infinity) {
      _consecutiveOffRouteCount++;
      if (_consecutiveOffRouteCount >= 3) {
        _triggerDynamicReroute(pose);
      }
    } else {
      _consecutiveOffRouteCount = 0;
    }
  }

  void _triggerDynamicReroute(UserPose pose) {
    if (_isReroutingInProgress || widget.targetDestination == null) return;
    _isReroutingInProgress = true;
    _consecutiveOffRouteCount = 0;

    final floor = _currentFloor;
    if (floor.nodes.isEmpty) {
      _isReroutingInProgress = false;
      return;
    }

    // Find nearest walkable corridor / navigation node on the current floor to visitor's current coordinates
    RawNavNode closestNode = floor.nodes.first;
    double minD = double.infinity;
    for (final node in floor.nodes) {
      final d = math.sqrt(math.pow(pose.x - node.x, 2) + math.pow(pose.y - node.y, 2));
      if (d < minD) {
        minD = d;
        closestNode = node;
      }
    }

    try {
      final sw = Stopwatch()..start();
      final graph = NavGraph.fromBuilding(widget.building);
      final newRoute = AStarRouter.findRoute(
        graph: graph,
        building: widget.building,
        startNodeId: closestNode.id,
        targetNodeId: widget.targetDestination!.nodeId,
        startName: 'Current Position (${closestNode.name})',
        destName: widget.targetDestination!.name,
      );
      sw.stop();

      _slam.recordRouteCalculationTiming(
        isReroute: true,
        durationMs: sw.elapsedMilliseconds,
        route: newRoute,
      );

      setState(() {
        _activeRoute = newRoute;
        _currentStepIndex = 0;
        _smoothedDeltaAngle = null;
        _consecutiveUturnCount = 0;
        _rerouteNotice = 'Off route — updated path via ${closestNode.name}.';
      });

      _rerouteNoticeTimer?.cancel();
      _rerouteNoticeTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _rerouteNotice = null);
      });
    } catch (e) {
      debugPrint('[DynamicReroute] A* recalculation notice: $e');
    } finally {
      _isReroutingInProgress = false;
    }
  }

  void _updateRouteStep() {
    if (_hasArrived || _activeRoute == null || _activeRoute!.steps.isEmpty) return;
    final pose = _slam.currentPose;
    if (pose == null) return;

    // Pause route & step progression completely whenever camera tracking is lost,
    // locating/unconfirmed, or stale (never advance purely from time/open camera).
    if (!_slam.isSimulationActive) {
      final conf = _slam.confidenceLevel;
      final isStale = DateTime.now().difference(pose.timestamp).inSeconds > 4;
      if (isStale ||
          (conf != LocalizationConfidenceLevel.confirmed &&
              conf != LocalizationConfidenceLevel.estimated)) {
        return;
      }
    }

    final targetNode = _activeRoute!.nodes.last;
    final distToTarget = math.sqrt(
      math.pow(pose.x - targetNode.x, 2) + math.pow(pose.y - targetNode.y, 2),
    );

    // If within 25 units of target
    if (distToTarget < 25.0 && pose.floorId == _activeRoute!.destinationFloorId) {
      _hasArrived = true;
      _showArrivalDialog();
      return;
    }

    // Check step advancement (allow advancing across multiple steps if camera matched a landmark ahead)
    if (!_slam.isSimulationActive &&
        _slam.confidenceLevel.isConfirmed &&
        _slam.lastConfirmedLandmark?.associatedNodeId != null) {
      final matchedNodeId = _slam.lastConfirmedLandmark!.associatedNodeId!;
      for (int i = _currentStepIndex; i < _activeRoute!.steps.length - 1; i++) {
        final s = _activeRoute!.steps[i];
        if (s.startNode.floorId == pose.floorId && s.startNode.id == matchedNodeId) {
          _currentStepIndex = i;
          return;
        }
      }
    }

    while (_currentStepIndex < _activeRoute!.steps.length - 1) {
      final step = _activeRoute!.steps[_currentStepIndex];

      // Never auto-advance past a staircase/lift transition via 2D coordinate proximity alone!
      // Only advance past a floor transition once the pose's floor matches the destination floor.
      if (step.isFloorTransition) {
        if (pose.floorId == step.endNode.floorId) {
          _currentStepIndex++;
          continue;
        }
        break;
      }

      if (step.floorId != pose.floorId) {
        final floorStepIdx = _activeRoute!.steps.indexWhere((s) => s.floorId == pose.floorId);
        if (floorStepIdx >= 0) {
          _currentStepIndex = floorStepIdx;
        }
        break;
      }

      final distToStepEnd = math.sqrt(
        math.pow(pose.x - step.endNode.x, 2) + math.pow(pose.y - step.endNode.y, 2),
      );

      // Proximity check
      if (distToStepEnd < 35.0) {
        _currentStepIndex++;
        continue;
      }

      // Segment progress check: advance if user has moved past the step's endNode along corridor
      final segDx = step.endNode.x - step.startNode.x;
      final segDy = step.endNode.y - step.startNode.y;
      final segLenSq = segDx * segDx + segDy * segDy;
      if (segLenSq > 1.0) {
        final pastDx = pose.x - step.endNode.x;
        final pastDy = pose.y - step.endNode.y;
        final dot = pastDx * segDx + pastDy * segDy;
        if (dot > 0) {
          _currentStepIndex++;
          continue;
        }
      }
      break;
    }
  }

  void _showArrivalDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 28),
            SizedBox(width: 10),
            Text('You Have Arrived!'),
          ],
        ),
        content: Text(
          'You have reached ${widget.targetDestination?.name ?? "your destination"}.\n\nThank you for using Indoor Navigation!',
          style: const TextStyle(fontSize: 14),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pop(context);
            },
            child: const Text('Finish Navigation'),
          ),
        ],
      ),
    );
  }

  RouteStep? get _currentStep {
    if (_activeRoute == null || _activeRoute!.steps.isEmpty) return null;
    if (_currentStepIndex >= _activeRoute!.steps.length) return _activeRoute!.steps.last;
    return _activeRoute!.steps[_currentStepIndex];
  }

  Floor get _currentFloor =>
      widget.building.getFloorById(_activeFloorId) ?? widget.building.floors.first;

  bool get _shouldShowStairTroublePrompt {
    if (_slam.isSimulationActive || _slam.isManualFloorTransition) return false;
    if (_slam.confidenceLevel.isConfirmed) return false;
    if (!_slam.isPersistentStairMatchFailure) return false;
    if (widget.building.interFloorConnections.isEmpty) return false;
    return (_activeRoute?.crossesFloors ?? false) ||
        _isAtOrApproachingStaircaseTransition() ||
        _slam.stairTransitionPhase.isActiveTransition ||
        _slam.lastConfirmedLandmark?.category == 'staircase' ||
        (widget.targetDestination != null && widget.targetDestination!.floorId != _activeFloorId);
  }

  bool get _isMultiFloorTransitionNeeded {
    return (_activeRoute != null &&
            _activeRoute!.crossesFloors &&
            _activeFloorId != _activeRoute!.destinationFloorId) ||
        (!_slam.isSimulationActive &&
            (_slam.stairTransitionPhase.isActiveTransition ||
                _slam.isManualFloorTransition ||
                _shouldShowStairTroublePrompt));
  }

  void _showRelocalizeSheet() {
    final floor = _currentFloor;
    final destFloorId = _slam.transitionTargetFloorId ?? _activeRoute?.destinationFloorId;
    final destFloor = (destFloorId != null && destFloorId != floor.id)
        ? widget.building.getFloorById(destFloorId)
        : null;

    // Prioritize verified non-draft landmarks; during cross-floor transition show destination-floor
    // corridor/room signs alongside current floor landmarks for safe explicit recovery.
    final candidateLandmarks = <VisualLandmark>[
      if (destFloor != null && !destFloor.isDraft) ...[
        ...destFloor.landmarks.where((l) => !l.isDraft && l.category != 'staircase'),
        ...destFloor.landmarks.where((l) => !l.isDraft && l.category == 'staircase'),
      ],
      ...floor.landmarks.where((l) => !l.isDraft),
    ];

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF131D33),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.camera_alt_rounded, color: Color(0xFF38BDF8), size: 22),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Calibrate / Relocalize via Landmark',
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const Text(
                'Point camera at a door, corridor sign, or select a verified landmark where you are standing:',
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: candidateLandmarks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    final lm = candidateLandmarks[idx];
                    final lmFloor = widget.building.getFloorById(lm.floorId);
                    return ListTile(
                      tileColor: const Color(0xFF0A0F1D),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: const BorderSide(color: Color(0xFF1E293B)),
                      ),
                      leading: CircleAvatar(
                        backgroundColor: lm.floorId != floor.id
                            ? const Color(0xFF1E3A8A)
                            : const Color(0xFF065F46),
                        child: Icon(
                          Icons.location_on_rounded,
                          color: lm.floorId != floor.id
                              ? const Color(0xFF60A5FA)
                              : const Color(0xFF34D399),
                          size: 20,
                        ),
                      ),
                      title: Text(lm.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                      subtitle: Text(
                        '${lmFloor?.shortName ?? lm.floorId} • ${lm.category.toUpperCase()} • ${lm.keypointCount} ORB Keypoints',
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                      ),
                      trailing: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981), foregroundColor: Colors.white),
                        child: const Text('Match', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _slam.relocalizeWithLandmark(lm);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: const Color(0xFF065F46),
                              content: Text('📍 Position calibrated to "${lm.name}" on ${lmFloor?.name ?? lm.floorId}'),
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showManualStartPicker() {
    final destinations = widget.building.floors
        .where((f) => !f.isDraft)
        .expand((f) => f.destinations)
        .where((d) => widget.targetDestination == null || d.id != widget.targetDestination!.id)
        .toList();

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF131D33),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.science_rounded, color: Color(0xFFF59E0B), size: 22),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Select Manual Start (Testing Only)',
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const Text(
                'Not detected by camera. Sets an explicit manual starting location purely for testing routes:',
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: destinations.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    final startDest = destinations[idx];
                    final startFloor = widget.building.getFloorById(startDest.floorId);
                    return ListTile(
                      tileColor: const Color(0xFF0A0F1D),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: const BorderSide(color: Color(0xFF1E293B)),
                      ),
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFF78350F),
                        child: Icon(Icons.flag_outlined, color: Color(0xFFFBBF24), size: 18),
                      ),
                      title: Text(startDest.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                      subtitle: Text('${startFloor?.name ?? startDest.floorId} • Manual Start (Testing)', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                      trailing: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706), foregroundColor: Colors.white),
                        child: const Text('Use', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _applyManualStart(startDest);
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _applyManualStart(Destination startDest) {
    if (widget.targetDestination == null) return;
    try {
      final sw = Stopwatch()..start();
      final graph = NavGraph.fromBuilding(widget.building);
      final manualRoute = AStarRouter.findRoute(
        graph: graph,
        building: widget.building,
        startNodeId: startDest.nodeId,
        targetNodeId: widget.targetDestination!.nodeId,
        startName: startDest.name,
        destName: widget.targetDestination!.name,
      );
      sw.stop();
      if (manualRoute.nodes.isEmpty) return;
      final startNode = manualRoute.nodes.first;
      _slam.setInitialPose(
        UserPose(
          x: startNode.x,
          y: startNode.y,
          floorId: manualRoute.startFloorId,
          confidence: 0.8,
          timestamp: DateTime.now(),
        ),
        isManualStart: true,
      );
      _slam.recordRouteCalculationTiming(
        isReroute: false,
        durationMs: sw.elapsedMilliseconds,
        route: manualRoute,
      );
      setState(() {
        _activeRoute = manualRoute;
        _activeFloorId = manualRoute.startFloorId;
        _currentStepIndex = 0;
        _isAwaitingLocalization = false;
        _isManualStartMode = true;
        _smoothedDeltaAngle = null;
        _consecutiveUturnCount = 0;
      });
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.errorRed,
          content: Text('Could not compute manual test route: $e'),
        ),
      );
    }
  }

  void _showDiagnosticsSheet() {
    final destinations = widget.building.floors
        .where((f) => !f.isDraft)
        .expand((f) => f.destinations)
        .toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0F172A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final pose = _slam.currentPose;
          final traces = _slam.traceLog.reversed.take(40).toList();
          final gtRecords = _slam.groundTruthRecords.reversed.toList();

          String fmtMs(int? ms) => ms == null ? '—' : '${ms}ms';

          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.72,
            minChildSize: 0.4,
            maxChildSize: 0.92,
            builder: (ctx, scrollCtrl) => SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.bug_report_outlined, color: Color(0xFF38BDF8), size: 20),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Localization Diagnostics & Ground Truth',
                            style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFF94A3B8), size: 18),
                          tooltip: 'Clear Trace',
                          onPressed: () {
                            _slam.clearDiagnosticTrace();
                            setSheetState(() {});
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.copy_rounded, color: Color(0xFF34D399), size: 18),
                          tooltip: 'Copy JSON Trace',
                          onPressed: () {
                            final payload = jsonEncode({
                              'timingsMs': {
                                'locate': _slam.lastLocateDurationMs,
                                'extract': _slam.lastExtractMs,
                                'match': _slam.lastMatchMs,
                                'initialRoute': _slam.lastInitialRouteMs,
                                'reroute': _slam.lastRerouteMs,
                              },
                              'pose': pose == null
                                  ? null
                                  : {
                                      'floorId': pose.floorId,
                                      'x': pose.x,
                                      'y': pose.y,
                                      'headingDeg': pose.headingDegrees,
                                      'confidenceLevel': _slam.confidenceLevel.name,
                                      'confidenceScore': _slam.confidenceValue,
                                      'matchedLandmark': _slam.lastConfirmedLandmark?.name,
                                    },
                              'groundTruthCheckpoints': _slam.groundTruthRecords.map((r) => r.toJson()).toList(),
                              'trace': _slam.traceLog.map((e) => e.toJson()).toList(),
                            });
                            Clipboard.setData(ClipboardData(text: payload));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Diagnostic JSON trace copied to clipboard.'),
                                duration: Duration(seconds: 2),
                              ),
                            );
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white70),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _diagChip('Locate: ${fmtMs(_slam.lastLocateDurationMs)}'),
                        _diagChip('Extract: ${fmtMs(_slam.lastExtractMs)}'),
                        _diagChip('Match: ${fmtMs(_slam.lastMatchMs)}'),
                        _diagChip('Route: ${fmtMs(_slam.lastInitialRouteMs)}'),
                        _diagChip('Reroute: ${fmtMs(_slam.lastRerouteMs)}'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      pose == null
                          ? 'Pose: none • State: ${_slam.confidenceLevel.label}'
                          : 'Pose: ${pose.floorId} (${pose.x.toStringAsFixed(0)}, ${pose.y.toStringAsFixed(0)}) '
                              '• Hdg ${pose.headingDegrees.toStringAsFixed(0)}° '
                              '• ${_slam.confidenceLevel.label} (${(_slam.confidenceValue * 100).toStringAsFixed(0)}%)',
                      style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Record Ground-Truth Checkpoint:',
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ),
                        PopupMenuButton<Destination>(
                          color: const Color(0xFF1E293B),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0284C7),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.add_location_alt_rounded, color: Colors.white, size: 15),
                                SizedBox(width: 4),
                                Text('Log Checkpoint', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                          onSelected: (dest) {
                            final node = widget.building.getFloorById(dest.floorId)?.nodes.firstWhere(
                                  (n) => n.id == dest.nodeId,
                                  orElse: () => RawNavNode(
                                    id: dest.nodeId,
                                    name: dest.name,
                                    x: dest.x,
                                    y: dest.y,
                                    floorId: dest.floorId,
                                    type: 'destination',
                                  ),
                                );
                            _slam.recordGroundTruthCheckpoint(
                              expectedName: dest.name,
                              expectedFloorId: dest.floorId,
                              expectedX: node?.x ?? dest.x,
                              expectedY: node?.y ?? dest.y,
                            );
                            setSheetState(() {});
                          },
                          itemBuilder: (_) => destinations
                              .map((d) => PopupMenuItem<Destination>(
                                    value: d,
                                    child: Text(
                                      '${d.name} (${widget.building.getFloorById(d.floorId)?.shortName ?? d.floorId})',
                                      style: const TextStyle(color: Colors.white, fontSize: 12),
                                    ),
                                  ))
                              .toList(),
                        ),
                      ],
                    ),
                    if (gtRecords.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      ...gtRecords.take(4).map((gt) => Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              'GT "${gt.expectedName}" (${gt.expectedFloorId}): '
                              '${gt.floorMatched ? "floor OK" : "WRONG FLOOR ${gt.estimatedFloorId ?? "?"}"} '
                              '• err=${gt.mapUnitError != null ? "${gt.mapUnitError!.toStringAsFixed(1)}u (~${(gt.mapUnitError! / 25.0).toStringAsFixed(1)}m)" : "no pose"}',
                              style: TextStyle(
                                color: gt.floorMatched && (gt.mapUnitError ?? 999) < 75 ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                                fontSize: 11,
                              ),
                            ),
                          )),
                    ],
                    const Divider(color: Color(0xFF1E293B), height: 18),
                    const Text(
                      'Recent Trace Events (Newest First)',
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: traces.isEmpty
                          ? const Center(
                              child: Text('No live camera localization events logged yet.', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                            )
                          : ListView.builder(
                              controller: scrollCtrl,
                              itemCount: traces.length,
                              itemBuilder: (_, i) {
                                final t = traces[i];
                                final color = t.accepted ? const Color(0xFF34D399) : const Color(0xFFF87171);
                                return Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 3),
                                  child: Text(
                                    '[+${(t.elapsedFromStartMs / 1000.0).toStringAsFixed(1)}s] ${t.eventType} '
                                    '${t.matchedLandmarkName ?? ""} '
                                    '${t.inliers > 0 ? "(inl=${t.inliers}/${t.goodMatches}) " : ""}'
                                    '${t.durationMs != null ? "(${t.durationMs}ms) " : ""}'
                                    '${t.displayedInstruction ?? ""} '
                                    '${t.rejectionReason != null ? "• REJECTED: ${t.rejectionReason}" : ""}',
                                    style: TextStyle(color: color, fontSize: 11),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _diagChip(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label, style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 10, fontWeight: FontWeight.w600)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final floor = _currentFloor;
    final step = _currentStep;
    final pose = _slam.currentPose;
    final isSimulation = _slam.isSimulationActive;

    return Scaffold(
      backgroundColor: AppColors.bgDark,
      appBar: AppBar(
        backgroundColor: AppColors.surfaceDark,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: AppColors.textPrimary),
          tooltip: 'End Navigation',
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.targetDestination?.name ?? 'Live Navigation',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
            ),
            Text(
              step != null && step.endNode.name.isNotEmpty
                  ? 'Towards ${step.endNode.name} • ${floor.name}'
                  : 'To: ${widget.targetDestination?.name ?? "Destination"} • ${floor.name}',
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.bug_report_outlined, color: Color(0xFF94A3B8), size: 20),
            tooltip: 'Diagnostics & Ground Truth',
            onPressed: _showDiagnosticsSheet,
          ),
          // View Layout Switcher
          IconButton(
            icon: Icon(
              _layout == NavViewLayout.cameraOnly
                  ? Icons.map_rounded
                  : (_layout == NavViewLayout.mapOnly ? Icons.vertical_split_rounded : Icons.camera_alt_rounded),
              color: Colors.white,
            ),
            tooltip: _layout == NavViewLayout.cameraOnly ? 'Switch to Map' : 'Switch Layout',
            onPressed: () {
              setState(() {
                if (_layout == NavViewLayout.cameraOnly) {
                  _layout = NavViewLayout.mapOnly;
                } else if (_layout == NavViewLayout.mapOnly) {
                  _layout = NavViewLayout.split;
                } else {
                  _layout = NavViewLayout.cameraOnly;
                }
              });
            },
          ),
          TextButton.icon(
            icon: const Icon(Icons.close_rounded, color: Color(0xFFF87171), size: 18),
            label: const Text('Exit', style: TextStyle(color: Color(0xFFF87171), fontWeight: FontWeight.bold, fontSize: 13)),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // 1. Simulation Warning OR Manual Start (Testing) Banner
            if (isSimulation) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: const Color(0xFFD97706),
                child: Row(
                  children: [
                    const Icon(Icons.warning_rounded, color: Colors.white, size: 18),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'SIMULATION MODE: Simulated route movement. This is NOT real camera localization.',
                        style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: Colors.white24,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        minimumSize: Size.zero,
                      ),
                      onPressed: () => _slam.stopDemoWalk(),
                      child: const Text('Exit Demo', style: TextStyle(color: Colors.white, fontSize: 11)),
                    ),
                  ],
                ),
              ),
            ] else if (_isManualStartMode && !_slam.confidenceLevel.isConfirmed) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                color: const Color(0xFF92400E),
                child: Row(
                  children: [
                    const Icon(Icons.science_rounded, color: Color(0xFFFDE68A), size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'MANUAL START (TESTING): Started at ${widget.startDestination?.name ?? "selected point"} — NOT camera-detected.',
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // 1b. Dynamic Off-Route / Wrong Path Rerouting Banner
            if (_rerouteNotice != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: const BoxDecoration(
                  color: Color(0xFFDC2626),
                  boxShadow: [
                    BoxShadow(color: Colors.black45, blurRadius: 6, offset: Offset(0, 3)),
                  ],
                ),
                child: Row(
                  children: [
                    const Icon(Icons.alt_route_rounded, color: Colors.white, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'WRONG PATH DETECTED',
                            style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                          ),
                          Text(
                            _rerouteNotice!,
                            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(6)),
                      child: const Text('REROUTED', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ),
            ],

            // 2. Turn-by-Turn Instruction Banner
            if (_activeRoute != null && step != null) ...[
              TurnByTurnBanner(
                currentStep: step,
                remainingDistanceMeters: _activeRoute!.totalDistanceMeters,
                progress: (_activeRoute!.steps.isNotEmpty)
                    ? ((_currentStepIndex + 1) / _activeRoute!.steps.length).clamp(0.0, 1.0)
                    : 0.0,
                activeFloorName: floor.name,
                isLocationUncertain: (_slam.isManualFloorTransition && !_slam.isSimulationActive) ||
                    (_awaitingPostTransitionRelocalization &&
                        !_slam.confidenceLevel.isConfirmed &&
                        !_slam.isSimulationActive) ||
                    (_slam.stairTransitionPhase.suppressesTurnGuidance &&
                        !_slam.isSimulationActive) ||
                    ((pose == null ||
                            DateTime.now().difference(pose.timestamp).inSeconds > 4 ||
                            _slam.confidenceLevel == LocalizationConfidenceLevel.lost ||
                            _slam.confidenceLevel == LocalizationConfidenceLevel.searching ||
                            _slam.confidenceLevel == LocalizationConfidenceLevel.unavailable) &&
                        !_slam.isSimulationActive),
                uncertaintyNotice: _slam.isManualFloorTransition
                    ? 'Camera position unavailable—manual transition active. Follow route to ${step.endNode.name} on map or scan ${floor.name} landmarks.'
                    : _awaitingPostTransitionRelocalization ||
                            _slam.stairTransitionPhase == StairTransitionPhase.reacquiringOnDestFloor
                        ? 'On ${floor.name} landing — Point camera at ${floor.name} landmarks to relocalize'
                        : _slam.stairTransitionPhase == StairTransitionPhase.reachedLanding
                            ? 'Reached stair landing — Scan a corridor/room sign to confirm floor'
                            : _slam.stairTransitionPhase == StairTransitionPhase.climbingStairs
                                ? 'Climbing stairs — Guidance paused until destination floor is confirmed'
                                : (_slam.confidenceLevel == LocalizationConfidenceLevel.lost
                                    ? 'Relocalizing — Tracking lost. Move camera to a recognizable door or landing'
                                    : 'Reacquiring location... Point camera at surroundings'),
              ),
            ] else if (_isAwaitingLocalization) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                color: _slam.hasInitialLocalizationFailed
                    ? const Color(0xFF7F1D1D)
                    : const Color(0xFF1E293B),
                child: Row(
                  children: [
                    if (_slam.hasInitialLocalizationFailed)
                      const Icon(Icons.location_off_rounded, color: Color(0xFFFCA5A5), size: 20)
                    else
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _slam.hasInitialLocalizationFailed
                            ? 'Couldn’t locate you on this map — No route started'
                            : 'Locating you… Target: ${widget.targetDestination?.name ?? "Destination"}',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // 3. Localization Confidence & Status Badge
            _buildLocalizationStatusBar(),

            // 4. Floor Change Guidance Card (for stairs / lifts)
            if (_isMultiFloorTransitionNeeded) ...[
              _buildFloorTransitionGuidanceCard(),
            ],

            // 5. Navigation Views (Map & Camera)
            Expanded(
              child: Stack(
                children: [
                  _buildNavigationBody(floor, pose, step),

                  // Floating controls: Floor indicator, Relocalize, End Navigation & Demo Walk
                  Positioned(
                    bottom: 16,
                    left: 12,
                    right: 12,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          // Floor chip
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: const Color(0xFF334155)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.layers_rounded, color: Color(0xFF38BDF8), size: 15),
                                const SizedBox(width: 5),
                                Text(
                                  floor.name,
                                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),

                          // ⚡ Relocalize Landmark Scanner Button
                          ElevatedButton.icon(
                            icon: const Icon(Icons.center_focus_strong_rounded, size: 15),
                            label: const Text('Relocalize'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0284C7),
                              foregroundColor: Colors.white,
                              textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              minimumSize: Size.zero,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            ),
                            onPressed: _showRelocalizeSheet,
                          ),
                          const SizedBox(width: 8),

                          // 🚪 Accessible End Navigation Button
                          ElevatedButton.icon(
                            icon: const Icon(Icons.close_rounded, size: 15),
                            label: const Text('End Navigation'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFDC2626),
                              foregroundColor: Colors.white,
                              textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              minimumSize: Size.zero,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            ),
                            onPressed: () => Navigator.pop(context),
                          ),
                          const SizedBox(width: 8),

                          // Demo walk simulation button
                          if (!isSimulation && (_activeRoute != null || widget.targetDestination != null))
                            ElevatedButton.icon(
                              icon: const Icon(Icons.play_circle_outline_rounded, size: 15),
                              label: const Text('Simulate Walk'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFD97706),
                                foregroundColor: Colors.white,
                                textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                minimumSize: Size.zero,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                              ),
                              onPressed: _startInScreenDemoWalk,
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocalizationStatusBar() {
    final conf = _slam.confidenceLevel;
    Color bgColor;
    Color iconColor;
    IconData iconData;

    switch (conf) {
      case LocalizationConfidenceLevel.confirmed:
        bgColor = const Color(0xFF064E3B);
        iconColor = const Color(0xFF34D399);
        iconData = Icons.verified_rounded;
        break;
      case LocalizationConfidenceLevel.estimated:
        bgColor = const Color(0xFF0C4A6E);
        iconColor = const Color(0xFF38BDF8);
        iconData = Icons.explore_rounded;
        break;
      case LocalizationConfidenceLevel.searching:
        bgColor = const Color(0xFF78350F);
        iconColor = const Color(0xFFFBBF24);
        iconData = Icons.center_focus_weak_rounded;
        break;
      case LocalizationConfidenceLevel.lost:
        bgColor = const Color(0xFF7F1D1D);
        iconColor = const Color(0xFFF87171);
        iconData = Icons.warning_amber_rounded;
        break;
      case LocalizationConfidenceLevel.simulation:
        bgColor = const Color(0xFF78350F);
        iconColor = const Color(0xFFFBBF24);
        iconData = Icons.smart_toy_rounded;
        break;
      case LocalizationConfidenceLevel.unavailable:
        bgColor = const Color(0xFF334155);
        iconColor = const Color(0xFF94A3B8);
        iconData = Icons.videocam_off_rounded;
        break;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: bgColor,
      child: Row(
        children: [
          Icon(iconData, color: iconColor, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _slam.isManualFloorTransition
                      ? 'Manual Floor Transition'
                      : conf.label,
                  style: TextStyle(color: iconColor, fontSize: 11, fontWeight: FontWeight.bold),
                ),
                Text(
                  _slam.isManualFloorTransition
                      ? 'Camera position unavailable—manual transition active'
                      : _slam.statusMessage,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ],
            ),
          ),
          Container(
            margin: const EdgeInsets.only(left: 8),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: iconColor.withValues(alpha: 0.45)),
            ),
            child: Text(
              _slam.isSimulationActive
                  ? 'SIMULATION'
                  : _slam.isManualFloorTransition
                      ? 'MANUAL FLOOR TRANSITION'
                      : (_isManualStartMode && conf != LocalizationConfidenceLevel.confirmed)
                          ? 'MANUAL START'
                          : (conf == LocalizationConfidenceLevel.confirmed
                              ? 'LIVE • ${(_slam.confidenceValue * 100).toStringAsFixed(0)}%'
                              : 'LIVE CAMERA'),
              style: TextStyle(color: iconColor, fontSize: 10, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  void _startInScreenDemoWalk() {
    NavRoute? routeToSimulate = _activeRoute;
    if (routeToSimulate == null && widget.targetDestination != null) {
      final allDests = widget.building.floors.expand((f) => f.destinations).toList();
      if (allDests.isNotEmpty) {
        final startDest = allDests.firstWhere(
          (d) => d.category == 'entrance' && d.id != widget.targetDestination!.id,
          orElse: () => allDests.firstWhere(
            (d) => d.id != widget.targetDestination!.id,
            orElse: () => allDests.first,
          ),
        );
        try {
          final graph = NavGraph.fromBuilding(widget.building);
          routeToSimulate = AStarRouter.findRoute(
            graph: graph,
            building: widget.building,
            startNodeId: startDest.nodeId,
            targetNodeId: widget.targetDestination!.nodeId,
            startName: startDest.name,
            destName: widget.targetDestination!.name,
          );
          setState(() {
            _activeRoute = routeToSimulate;
            _activeFloorId = routeToSimulate!.startFloorId;
            _currentStepIndex = 0;
            _isAwaitingLocalization = false;
            _awaitingPostTransitionRelocalization = false;
          });
        } catch (e) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppColors.errorRed,
              content: Text('Cannot simulate route: $e'),
            ),
          );
          return;
        }
      }
    }
    if (routeToSimulate != null) {
      setState(() {
        _activeFloorId = routeToSimulate!.startFloorId;
        _currentStepIndex = 0;
        _hasArrived = false;
        _awaitingPostTransitionRelocalization = false;
        if (!_isCameraReady && _layout == NavViewLayout.cameraOnly) {
          _layout = NavViewLayout.split;
        }
      });
      _slam.startDemoWalk(routeToSimulate, speedMultiplier: 1.5);
    }
  }

  ({
    String? errorMessage,
    String? sourceFloorId,
    String? destFloorId,
    String? destNodeId,
    RawNavNode? destRawNode,
  }) _validateManualStairTransition({
    required InterFloorConnection? connection,
    required bool goingUp,
  }) {
    if (connection == null) {
      return (
        errorMessage: 'Select a verified staircase connection first.',
        sourceFloorId: null,
        destFloorId: null,
        destNodeId: null,
        destRawNode: null,
      );
    }
    final isVerifiedInBuilding = widget.building.interFloorConnections.any((c) => c.id == connection.id);
    if (!isVerifiedInBuilding) {
      return (
        errorMessage: 'Unverified staircase cannot be used for navigation.',
        sourceFloorId: null,
        destFloorId: null,
        destNodeId: null,
        destRawNode: null,
      );
    }

    final fromFloor = widget.building.getFloorById(connection.fromFloorId);
    final toFloor = widget.building.getFloorById(connection.toFloorId);
    if (fromFloor == null || toFloor == null) {
      return (
        errorMessage: 'Connected floor data unavailable for ${connection.name}.',
        sourceFloorId: null,
        destFloorId: null,
        destNodeId: null,
        destRawNode: null,
      );
    }

    final String lowerFloorId;
    final String lowerNodeId;
    final String upperFloorId;
    final String upperNodeId;
    if (fromFloor.level <= toFloor.level) {
      lowerFloorId = fromFloor.id;
      lowerNodeId = connection.fromNodeId;
      upperFloorId = toFloor.id;
      upperNodeId = connection.toNodeId;
    } else {
      lowerFloorId = toFloor.id;
      lowerNodeId = connection.toNodeId;
      upperFloorId = fromFloor.id;
      upperNodeId = connection.fromNodeId;
    }

    final sourceFloorId = goingUp ? lowerFloorId : upperFloorId;
    final destFloorId = goingUp ? upperFloorId : lowerFloorId;
    final destNodeId = goingUp ? upperNodeId : lowerNodeId;

    if (!connection.bidirectional && sourceFloorId != connection.fromFloorId) {
      return (
        errorMessage: '${connection.name} does not allow ${goingUp ? "upward" : "downward"} travel.',
        sourceFloorId: null,
        destFloorId: null,
        destNodeId: null,
        destRawNode: null,
      );
    }

    if (goingUp && _activeFloorId == upperFloorId) {
      return (
        errorMessage: 'Already on ${toFloor.id == upperFloorId ? toFloor.name : fromFloor.name}. Select Down to descend.',
        sourceFloorId: null,
        destFloorId: null,
        destNodeId: null,
        destRawNode: null,
      );
    }
    if (!goingUp && _activeFloorId == lowerFloorId) {
      return (
        errorMessage: 'Already on ${fromFloor.id == lowerFloorId ? fromFloor.name : toFloor.name}. Select Up to climb.',
        sourceFloorId: null,
        destFloorId: null,
        destNodeId: null,
        destRawNode: null,
      );
    }

    final destFloor = widget.building.getFloorById(destFloorId);
    RawNavNode? destRawNode;
    if (destFloor != null) {
      for (final n in destFloor.nodes) {
        if (n.id == destNodeId) {
          destRawNode = n;
          break;
        }
      }
    }
    if (destFloor == null || destRawNode == null) {
      return (
        errorMessage: 'Verified destination stair node ($destNodeId) not found on $destFloorId.',
        sourceFloorId: null,
        destFloorId: null,
        destNodeId: null,
        destRawNode: null,
      );
    }

    return (
      errorMessage: null,
      sourceFloorId: sourceFloorId,
      destFloorId: destFloorId,
      destNodeId: destNodeId,
      destRawNode: destRawNode,
    );
  }

  bool _executeVerifiedManualStairTransition({
    required InterFloorConnection? connection,
    required bool goingUp,
  }) {
    final validation = _validateManualStairTransition(
      connection: connection,
      goingUp: goingUp,
    );
    if (validation.errorMessage != null ||
        validation.destFloorId == null ||
        validation.destNodeId == null ||
        validation.destRawNode == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.errorRed,
            content: Text(validation.errorMessage ?? 'Invalid stair transition.'),
          ),
        );
      }
      return false;
    }

    final destFloorId = validation.destFloorId!;
    final destNodeId = validation.destNodeId!;
    final destRawNode = validation.destRawNode!;
    final landingNavNode = NavNode(
      id: destRawNode.id,
      name: destRawNode.name,
      x: destRawNode.x,
      y: destRawNode.y,
      floorId: destRawNode.floorId,
      type: NavNodeType.staircase,
    );

    NavRoute? updatedRoute = _activeRoute;
    int nextStepIdx = 0;

    if (widget.targetDestination != null) {
      try {
        final sw = Stopwatch()..start();
        final graph = NavGraph.fromBuilding(widget.building);
        updatedRoute = AStarRouter.findRoute(
          graph: graph,
          building: widget.building,
          startNodeId: destNodeId,
          targetNodeId: widget.targetDestination!.nodeId,
          startName: '${destRawNode.name} (Manual Transition)',
          destName: widget.targetDestination!.name,
        );
        sw.stop();
        _slam.recordRouteCalculationTiming(
          isReroute: true,
          durationMs: sw.elapsedMilliseconds,
          route: updatedRoute,
          instruction: 'Manual transition via ${connection!.name}',
        );
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppColors.errorRed,
              content: Text('Cannot route from ${destRawNode.name}: $e'),
            ),
          );
        }
        return false;
      }
    } else if (_activeRoute != null) {
      final idx = _activeRoute!.steps.indexWhere((s) => s.floorId == destFloorId);
      if (idx >= 0) nextStepIdx = idx;
    }

    double initialHeading = 0.0;
    if (updatedRoute != null && nextStepIdx < updatedRoute.steps.length) {
      final firstStep = updatedRoute.steps[nextStepIdx];
      final dx = firstStep.endNode.x - firstStep.startNode.x;
      final dy = firstStep.endNode.y - firstStep.startNode.y;
      if (dx * dx + dy * dy > 0.001) {
        initialHeading = math.atan2(dy, dx);
      }
    }

    _slam.confirmManualStairTransition(
      destinationLandingNode: landingNavNode,
      headingRad: initialHeading,
      staircaseName: connection!.name,
    );

    setState(() {
      _activeFloorId = destFloorId;
      _activeRoute = updatedRoute;
      _currentStepIndex = nextStepIdx;
      _isAwaitingLocalization = false;
      _awaitingPostTransitionRelocalization = true;
      _hasArrived = false;
      _smoothedDeltaAngle = null;
      _consecutiveOffRouteCount = 0;
      _consecutiveUturnCount = 0;
      _rerouteNotice = null;
    });
    return true;
  }

  void _showManualStairTransitionSheet() {
    final verifiedConnections = widget.building.interFloorConnections;
    InterFloorConnection? selectedConn =
        verifiedConnections.isNotEmpty ? verifiedConnections.first : null;
    final currentLevel = widget.building.getFloorById(_activeFloorId)?.level ?? 0;
    bool goingUp = currentLevel == 0;
    String? unverifiedWarning;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF131D33),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final validation = _validateManualStairTransition(
            connection: selectedConn,
            goingUp: goingUp,
          );
          final destFloor = validation.destFloorId != null
              ? widget.building.getFloorById(validation.destFloorId!)
              : null;

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.stairs_rounded, color: Color(0xFFF59E0B), size: 22),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Manual Floor Transition',
                          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const Text(
                    'Confirm the verified staircase and direction you are taking. Only verified floor connections can be selected; camera localization will resume after switching floors.',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Staircase',
                    style: TextStyle(color: Color(0xFFE2E8F0), fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  ...verifiedConnections.map((conn) {
                    final isSelected = selectedConn?.id == conn.id;
                    final fA = widget.building.getFloorById(conn.fromFloorId)?.shortName ?? conn.fromFloorId;
                    final fB = widget.building.getFloorById(conn.toFloorId)?.shortName ?? conn.toFloorId;
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => setSheetState(() {
                        selectedConn = conn;
                        unverifiedWarning = null;
                      }),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: isSelected ? const Color(0xFF064E3B) : const Color(0xFF0A0F1D),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSelected ? AppColors.emerald : const Color(0xFF1E293B),
                            width: isSelected ? 1.5 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                              color: isSelected ? AppColors.emerald : const Color(0xFF64748B),
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(conn.name, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                  Text('$fA ↔ $fB • Verified stair link', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.emerald.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text('VERIFIED', style: TextStyle(color: Color(0xFF34D399), fontSize: 9, fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                  // Unverified staircase explicitly surfaced as disabled (cannot be used)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setSheetState(() {
                      unverifiedWarning =
                          'Reception-side / Left Wing Staircase is unverified and disabled to avoid inaccurate cross-floor routing.';
                    }),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A0F1D).withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.block_rounded, color: Color(0xFF64748B), size: 18),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Reception-side / Left Wing Staircase',
                                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  'Unverified connection — disabled',
                                  style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text('DISABLED', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 9, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (unverifiedWarning != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        unverifiedWarning!,
                        style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ),
                  const Text(
                    'Direction',
                    style: TextStyle(color: Color(0xFFE2E8F0), fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('Going Up (to Floor 1)')),
                          selected: goingUp,
                          selectedColor: const Color(0xFF0284C7),
                          backgroundColor: const Color(0xFF0A0F1D),
                          labelStyle: TextStyle(
                            color: goingUp ? Colors.white : const Color(0xFF94A3B8),
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                          onSelected: (_) => setSheetState(() => goingUp = true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('Going Down (to Floor 0)')),
                          selected: !goingUp,
                          selectedColor: const Color(0xFF0284C7),
                          backgroundColor: const Color(0xFF0A0F1D),
                          labelStyle: TextStyle(
                            color: !goingUp ? Colors.white : const Color(0xFF94A3B8),
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                          onSelected: (_) => setSheetState(() => goingUp = false),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (validation.errorMessage != null)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF7F1D1D),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFEF4444)),
                      ),
                      child: Text(
                        validation.errorMessage!,
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    )
                  else
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: Text(
                        'Destination Floor: ${destFloor?.name ?? validation.destFloorId} • Stair Node: ${validation.destRawNode?.name ?? validation.destNodeId}',
                        style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white70,
                            side: const BorderSide(color: Color(0xFF475569)),
                          ),
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          icon: const Icon(Icons.check_rounded, size: 16),
                          label: const Text('Confirm Transition'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF10B981),
                            disabledBackgroundColor: const Color(0xFF334155),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: validation.errorMessage == null
                              ? () {
                                  Navigator.pop(ctx);
                                  _executeVerifiedManualStairTransition(
                                    connection: selectedConn,
                                    goingUp: goingUp,
                                  );
                                }
                              : null,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _confirmManualFloorTransition(RouteStep transitionStep) {
    final destFloorId = transitionStep.endNode.floorId;
    final steps = _activeRoute?.steps ?? const <RouteStep>[];
    final nextIdx = steps.indexWhere((s) => s.floorId == destFloorId);
    final destFloor = widget.building.getFloorById(destFloorId);
    double initialHeading = 0.0;
    if (nextIdx >= 0 && nextIdx < steps.length) {
      final firstStepOnNewFloor = steps[nextIdx];
      final dx = firstStepOnNewFloor.endNode.x - firstStepOnNewFloor.startNode.x;
      final dy = firstStepOnNewFloor.endNode.y - firstStepOnNewFloor.startNode.y;
      if (dx * dx + dy * dy > 0.001) {
        initialHeading = math.atan2(dy, dx);
      }
    }
    _slam.enterFloorAtStaircaseLanding(
      landingNode: transitionStep.endNode,
      headingRad: initialHeading,
      statusNotice:
          'On ${destFloor?.name ?? destFloorId} at ${transitionStep.endNode.name}. Point camera at landmarks to confirm position.',
    );
    setState(() {
      _activeFloorId = destFloorId;
      if (nextIdx >= 0) {
        _currentStepIndex = nextIdx;
      }
      _smoothedDeltaAngle = null;
      _awaitingPostTransitionRelocalization = true;
    });
  }

  Widget _buildFloorTransitionGuidanceCard() {
    RouteStep? transitionStep;
    if (_activeRoute != null) {
      for (final s in _activeRoute!.steps) {
        if (s.isFloorTransition && s.startNode.floorId == _activeFloorId) {
          transitionStep = s;
          break;
        }
      }
    }
    final targetFloorId =
        _slam.transitionTargetFloorId ??
        transitionStep?.endNode.floorId ??
        _activeRoute?.destinationFloorId ??
        '';
    final targetFloor = widget.building.getFloorById(targetFloorId);
    final phase = _slam.stairTransitionPhase;
    final isAtTransitionStep = !_slam.isSimulationActive &&
        ((_currentStep != null &&
                _currentStep!.isFloorTransition &&
                _currentStep!.startNode.floorId == _activeFloorId) ||
            phase == StairTransitionPhase.climbingStairs ||
            phase == StairTransitionPhase.reachedLanding);

    String title;
    String subtitle;
    Color cardColor;
    Color borderColor;
    IconData icon;

    if (_slam.isManualFloorTransition) {
      title = 'Camera position unavailable—manual transition active';
      subtitle =
          'Manual floor transition to ${_currentFloor.name} (${_slam.transitionLandingName ?? "Stair Landing"}). Routing from verified stair node; scanning landmarks...';
      cardColor = const Color(0xFF78350F);
      borderColor = AppColors.warningAmber;
      icon = Icons.stairs_rounded;
    } else if (_shouldShowStairTroublePrompt) {
      title = 'Having trouble locating you?';
      subtitle =
          'Landmarks not matched reliably on stairs. Use a verified manual stair transition or scan a landing sign.';
      cardColor = const Color(0xFF78350F);
      borderColor = AppColors.warningAmber;
      icon = Icons.stairs_rounded;
    } else if (phase == StairTransitionPhase.resumingGuidance) {
      title = 'Destination Floor Confirmed';
      subtitle =
          'Localized on ${_currentFloor.name} (${_slam.lastConfirmedLandmark?.name ?? "Verified Landmark"}). Resuming route guidance.';
      cardColor = const Color(0xFF064E3B);
      borderColor = AppColors.emerald;
      icon = Icons.check_circle_rounded;
    } else if (phase == StairTransitionPhase.reacquiringOnDestFloor) {
      title = 'Reacquiring on ${_currentFloor.name}';
      subtitle =
          'Reached ${_slam.transitionLandingName ?? "stair landing"}. Scan corridor doors or signs (or tap Relocalize) to resume AR guidance.';
      cardColor = const Color(0xFF78350F);
      borderColor = AppColors.warningAmber;
      icon = Icons.center_focus_strong_rounded;
    } else if (phase == StairTransitionPhase.reachedLanding) {
      title = 'Floor Transition — Action Required';
      subtitle =
          'Landing view detected (${_slam.pendingLandingStairLandmark?.name ?? "Stairs"}). Scan a ${targetFloor?.name ?? "destination floor"} sign/door or tap Confirm to verify floor.';
      cardColor = const Color(0xFF4C1D95);
      borderColor = const Color(0xFFA855F7);
      icon = Icons.stairs_rounded;
    } else if (isAtTransitionStep) {
      title = 'Floor Transition — Action Required';
      subtitle =
          '${phase.label}: ${transitionStep?.instruction ?? "Use stairs"}. Guidance paused until ${targetFloor?.name ?? "next floor"} landmarks confirm arrival.';
      cardColor = const Color(0xFF4C1D95);
      borderColor = const Color(0xFFA855F7);
      icon = transitionStep?.maneuver == ManeuverType.takeLift
          ? Icons.elevator_rounded
          : Icons.stairs_rounded;
    } else if (phase == StairTransitionPhase.approachingStaircase) {
      title = 'Approaching Verified Staircase';
      subtitle =
          'Head towards ${transitionStep?.startNode.name ?? "stairs"} (${targetFloor?.shortName ?? "next floor"} connection). Camera tracking active.';
      cardColor = AppColors.surfaceElevated;
      borderColor = AppColors.emerald;
      icon = Icons.stairs_rounded;
    } else {
      title = 'Cross-Floor Route';
      subtitle =
          '${transitionStep?.instruction ?? "Follow path to staircase"} after reaching ${transitionStep?.startNode.name ?? "stairs"}.';
      cardColor = AppColors.surfaceElevated;
      borderColor = AppColors.emerald.withValues(alpha: 0.45);
      icon = transitionStep?.maneuver == ManeuverType.takeLift
          ? Icons.elevator_rounded
          : Icons.stairs_rounded;
    }

    Widget? actionBtn;
    if (_slam.isManualFloorTransition) {
      actionBtn = ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF0284C7),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: Size.zero,
        ),
        onPressed: () => _slam.retryPostTransitionLocalization(),
        child: const Text(
          'Retry Localization',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
        ),
      );
    } else if (_shouldShowStairTroublePrompt) {
      actionBtn = ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF10B981),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: Size.zero,
        ),
        onPressed: _showManualStairTransitionSheet,
        child: const Text(
          'Use stair transition',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
        ),
      );
    } else if (isAtTransitionStep && transitionStep != null) {
      actionBtn = ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF10B981),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: Size.zero,
        ),
        onPressed: () => _confirmManualFloorTransition(transitionStep!),
        child: Text(
          'Confirm ${targetFloor?.shortName ?? "Floor"}',
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
        ),
      );
    } else if (phase == StairTransitionPhase.reacquiringOnDestFloor) {
      actionBtn = ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.emerald,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: Size.zero,
        ),
        onPressed: _showRelocalizeSheet,
        child: const Text(
          'Recover',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            color: (isAtTransitionStep || phase.isActiveTransition || _shouldShowStairTroublePrompt)
                ? Colors.white
                : AppColors.emerald,
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                ),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isAtTransitionStep ? const Color(0xFFE9D5FF) : AppColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          if (actionBtn != null) ...[
            const SizedBox(width: 8),
            actionBtn,
          ],
        ],
      ),
    );
  }

  Widget _buildNavigationBody(Floor floor, UserPose? pose, RouteStep? step) {
    if (_layout == NavViewLayout.split) {
      return Column(
        children: [
          Expanded(flex: 3, child: _buildCameraView(floor, pose, step)),
          Expanded(flex: 4, child: _buildMapView(floor, pose)),
        ],
      );
    }

    return Stack(
      children: [
        // Camera view is kept alive and streaming even when mapOnly is active
        Offstage(
          offstage: _layout == NavViewLayout.mapOnly,
          child: _buildCameraView(floor, pose, step),
        ),
        if (_layout == NavViewLayout.mapOnly)
          _buildMapView(floor, pose),
      ],
    );
  }

  bool _computeIsPoseStaleOrLost(UserPose? pose) {
    if (_slam.isSimulationActive) return false;
    if (pose == null) return true;
    final conf = _slam.confidenceLevel;
    if (conf == LocalizationConfidenceLevel.lost ||
        conf == LocalizationConfidenceLevel.searching ||
        conf == LocalizationConfidenceLevel.unavailable) {
      return true;
    }
    return DateTime.now().difference(pose.timestamp).inSeconds > 5;
  }

  bool _isArTrackingActive(UserPose? pose, RouteStep? step) {
    final conf = _slam.confidenceLevel;
    final isPoseRecent = pose != null && DateTime.now().difference(pose.timestamp).inSeconds <= 5;
    final isPausedForStairs = !_slam.isSimulationActive &&
        ((step != null && step.isFloorTransition) ||
            _slam.stairTransitionPhase.suppressesTurnGuidance);
    final isAwaitingRelocAfterFloorChange =
        !_slam.isSimulationActive && _awaitingPostTransitionRelocalization && !conf.isConfirmed;
    return !_isAwaitingLocalization &&
        !isPausedForStairs &&
        !isAwaitingRelocAfterFloorChange &&
        _activeRoute != null &&
        pose != null &&
        step != null &&
        step.floorId == pose.floorId &&
        isPoseRecent &&
        (conf == LocalizationConfidenceLevel.confirmed ||
            conf == LocalizationConfidenceLevel.estimated ||
            conf == LocalizationConfidenceLevel.simulation);
  }

  Widget _buildCameraView(Floor floor, UserPose? pose, RouteStep? step) {
    final isTrackingActive = _isArTrackingActive(pose, step);
    final isPausedOrRelocalizing = !_slam.isSimulationActive &&
        (_isAwaitingLocalization ||
            _slam.hasInitialLocalizationFailed ||
            _slam.isManualFloorTransition ||
            _shouldShowStairTroublePrompt ||
            (step != null && step.isFloorTransition) ||
            _awaitingPostTransitionRelocalization ||
            _slam.stairTransitionPhase.suppressesTurnGuidance ||
            _slam.confidenceLevel == LocalizationConfidenceLevel.lost);

    if (_isCameraReady && _cameraController != null) {

      return Stack(
        fit: StackFit.expand,
        children: [
          // Crisp, undistorted preview preserving camera aspect ratio
          ClipRect(
            child: RepaintBoundary(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final previewSize = _cameraController!.value.previewSize;
                  if (previewSize == null) {
                    return const SizedBox.expand();
                  }
                  final isPortrait = MediaQuery.of(context).orientation == Orientation.portrait;
                  final camWidth = isPortrait ? previewSize.height : previewSize.width;
                  final camHeight = isPortrait ? previewSize.width : previewSize.height;

                  return SizedBox(
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    child: FittedBox(
                      fit: BoxFit.cover,
                      child: SizedBox(
                        width: camWidth,
                        height: camHeight,
                        child: CameraPreview(_cameraController!),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),

          // Top Vision Status Overlay Bar
          Positioned(
            top: 10,
            left: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white24),
              ),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(color: Color(0xFF10B981), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Live OpenCV Camera Stream • Frames: ${_slam.framesProcessed} • Landmark Matcher Active',
                      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Center AR HUD: Real-Time Directional Arrow if tracking active; Scanning Radar if searching/lost
          if (isTrackingActive)
            _buildArDirectionalArrow(pose!, step!)
          else
            _buildTrackingStatusHud(),

          // Mini-Map Picture-In-Picture (PIP) in bottom-right corner when in cameraOnly mode
          if (_layout == NavViewLayout.cameraOnly)
            Positioned(
              bottom: 60,
              right: 12,
              child: RepaintBoundary(
                child: GestureDetector(
                  onTap: () {
                    setState(() => _layout = NavViewLayout.mapOnly);
                  },
                  child: Container(
                    width: 120,
                    height: 155,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceDark,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _computeIsPoseStaleOrLost(pose)
                            ? const Color(0xFFF59E0B).withValues(alpha: 0.75)
                            : AppColors.emerald.withValues(alpha: 0.6),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.5),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      children: [
                        IgnorePointer(
                          child: InteractiveMapView(
                            floor: floor,
                            route: _activeRoute,
                            userPose: pose,
                            startDestination: widget.startDestination,
                            targetDestination: widget.targetDestination,
                            showLandmarks: false,
                            isCompactPip: true,
                            followUserPose: true,
                            isPoseStaleOrLost: _computeIsPoseStaleOrLost(pose),
                          ),
                        ),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.7),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.fullscreen_rounded, color: Colors.white, size: 11),
                                SizedBox(width: 2),
                                Text('Map', style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    return Container(
      color: AppColors.bgCanvas,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!isTrackingActive && !isPausedOrRelocalizing)
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.videocam_off_rounded, size: 36, color: Color(0xFF64748B)),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      _cameraNotice ?? 'Camera standby mode',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry Camera'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1E293B),
                      foregroundColor: Colors.white,
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    onPressed: _initCamera,
                  ),
                ],
              ),
            ),
          if (isTrackingActive)
            _buildArDirectionalArrow(pose!, step!)
          else if (isPausedOrRelocalizing)
            _buildTrackingStatusHud(),
        ],
      ),
    );
  }

  /// Calculates a forward lookahead point along the planned route polyline ahead of user.
  /// This prevents target point inversion or sideways snap when walking past raw graph nodes.
  Offset _calculateLookaheadTarget(UserPose pose, RouteStep step) {
    if (_activeRoute == null || _activeRoute!.nodes.length < 2) {
      return Offset(step.endNode.x, step.endNode.y);
    }
    final nodes = _activeRoute!.nodes;

    // Find the closest point on the planned route polyline near current step
    int bestSeg = _currentStepIndex.clamp(0, nodes.length - 2);
    double minD = double.infinity;
    double bestT = 0.0;

    // Search only current and forward segments to guarantee strictly monotonic progress without snapping backwards
    final searchStart = _currentStepIndex.clamp(0, nodes.length - 2);
    final searchEnd = (_currentStepIndex + 2).clamp(0, nodes.length - 2);

    for (int i = searchStart; i <= searchEnd; i++) {
      final p1 = nodes[i];
      final p2 = nodes[i + 1];
      if (p1.floorId != pose.floorId || p2.floorId != pose.floorId) continue;
      final sx = p2.x - p1.x;
      final sy = p2.y - p1.y;
      final lenSq = sx * sx + sy * sy;
      if (lenSq < 1e-4) continue;

      var t = ((pose.x - p1.x) * sx + (pose.y - p1.y) * sy) / lenSq;
      t = t.clamp(0.0, 1.0);
      final px = p1.x + t * sx;
      final py = p1.y + t * sy;
      final dist = math.sqrt(math.pow(pose.x - px, 2) + math.pow(pose.y - py, 2));
      if (dist < minD) {
        minD = dist;
        bestSeg = i;
        bestT = t;
      }
    }

    // Now project lookahead distance (60.0 map units ~ 2.4 meters) along polyline on the SAME floor
    double lookaheadRemaining = 60.0;
    int currSeg = bestSeg;
    double currT = bestT;
    final initialEnd = (step.startNode.floorId == pose.floorId && step.endNode.floorId == pose.floorId)
        ? Offset(step.endNode.x, step.endNode.y)
        : Offset(step.startNode.x, step.startNode.y);
    Offset target = initialEnd;

    while (currSeg < nodes.length - 1 && lookaheadRemaining > 0) {
      final p1 = nodes[currSeg];
      final p2 = nodes[currSeg + 1];
      if (p1.floorId != pose.floorId || p2.floorId != pose.floorId) break;
      final segTotalDist = p1.distanceTo(p2);
      final segRemainingDist = segTotalDist * (1.0 - currT);

      if (lookaheadRemaining <= segRemainingDist && segTotalDist > 0) {
        final frac = currT + (lookaheadRemaining / segTotalDist);
        target = Offset(p1.x + frac * (p2.x - p1.x), p1.y + frac * (p2.y - p1.y));
        lookaheadRemaining = 0;
        break;
      } else {
        lookaheadRemaining -= segRemainingDist;
        currSeg++;
        currT = 0.0;
        target = Offset(nodes[currSeg].x, nodes[currSeg].y);
      }
    }

    return target;
  }

  /// Stabilizes turn instruction classification using a hysteresis deadband
  /// and requires 3 consecutive sustained >155° readings before emitting "Turn Around"
  /// so momentary landmark-yaw or doorway-angle spikes never invert active corridor guidance.
  void _updateActiveTurnManeuver(double sDelta, {RouteStep? step}) {
    const double straightThreshold = 35 * math.pi / 180; // 35 deg
    const double returnStraightThreshold = 22 * math.pi / 180; // 22 deg
    const double turnThreshold = 65 * math.pi / 180; // 65 deg
    const double sharpThreshold = 120 * math.pi / 180; // 120 deg
    const double uturnThreshold = 155 * math.pi / 180; // 155 deg

    final absDelta = sDelta.abs();
    if (absDelta > uturnThreshold) {
      _consecutiveUturnCount++;
    } else {
      _consecutiveUturnCount = 0;
    }

    if (_activeTurnDesc == 'Straight Ahead') {
      if (absDelta > uturnThreshold && _consecutiveUturnCount >= 3) {
        _activeTurnDesc = 'Turn Around';
        _activeTurnIcon = Icons.u_turn_left_rounded;
      } else if (sDelta > sharpThreshold) {
        _activeTurnDesc = 'Sharp Right';
        _activeTurnIcon = Icons.turn_sharp_right_rounded;
      } else if (sDelta > turnThreshold) {
        _activeTurnDesc = 'Turn Right';
        _activeTurnIcon = Icons.turn_right_rounded;
      } else if (sDelta > straightThreshold) {
        _activeTurnDesc = 'Bear Right';
        _activeTurnIcon = Icons.turn_slight_right_rounded;
      } else if (sDelta < -sharpThreshold) {
        _activeTurnDesc = 'Sharp Left';
        _activeTurnIcon = Icons.turn_sharp_left_rounded;
      } else if (sDelta < -turnThreshold) {
        _activeTurnDesc = 'Turn Left';
        _activeTurnIcon = Icons.turn_left_rounded;
      } else if (sDelta < -straightThreshold) {
        _activeTurnDesc = 'Bear Left';
        _activeTurnIcon = Icons.turn_slight_left_rounded;
      }
    } else {
      // Currently in a turning or bearing state. Use returnStraightThreshold for hysteresis
      if (absDelta <= returnStraightThreshold) {
        _activeTurnDesc = 'Straight Ahead';
        _activeTurnIcon = Icons.arrow_upward_rounded;
      } else if (absDelta > uturnThreshold && _consecutiveUturnCount >= 3) {
        _activeTurnDesc = 'Turn Around';
        _activeTurnIcon = Icons.u_turn_left_rounded;
      } else if (sDelta > 0) {
        if (sDelta > sharpThreshold) {
          _activeTurnDesc = 'Sharp Right';
          _activeTurnIcon = Icons.turn_sharp_right_rounded;
        } else if (sDelta > turnThreshold) {
          _activeTurnDesc = 'Turn Right';
          _activeTurnIcon = Icons.turn_right_rounded;
        } else {
          _activeTurnDesc = 'Bear Right';
          _activeTurnIcon = Icons.turn_slight_right_rounded;
        }
      } else {
        if (sDelta < -sharpThreshold) {
          _activeTurnDesc = 'Sharp Left';
          _activeTurnIcon = Icons.turn_sharp_left_rounded;
        } else if (sDelta < -turnThreshold) {
          _activeTurnDesc = 'Turn Left';
          _activeTurnIcon = Icons.turn_left_rounded;
        } else {
          _activeTurnDesc = 'Bear Left';
          _activeTurnIcon = Icons.turn_slight_left_rounded;
        }
      }
    }

    if (step != null) {
      _slam.recordInstructionChange(
        routeSegment: '${step.startNode.name} -> ${step.endNode.name}',
        instruction: _activeTurnDesc,
      );
    }
  }

  /// Real-Time AR Directional Arrow HUD Overlay
  ///
  /// Employs forward path lookahead, exponential moving average (EMA) angular smoothing,
  /// compositor-driven TweenAnimationBuilder interpolation, and hysteresis deadband filtering.
  /// Eliminates heavy box-shadow blurs, spread radii, and multi-stop gradients for maximum frame rates.
  Widget _buildArDirectionalArrow(UserPose pose, RouteStep step) {
    // 1. Calculate forward path lookahead target point
    final targetPoint = _calculateLookaheadTarget(pose, step);
    final dx = targetPoint.dx - pose.x;
    final dy = targetPoint.dy - pose.y;
    final targetAngle = math.atan2(dy, dx);

    // 2. Relative angle between target vector and camera heading
    var rawDelta = targetAngle - pose.headingRad;
    while (rawDelta > math.pi) {
      rawDelta -= 2 * math.pi;
    }
    while (rawDelta < -math.pi) {
      rawDelta += 2 * math.pi;
    }

    // 3. Exponential moving average (EMA) angular smoothing with shortest-arc handling
    if (_smoothedDeltaAngle == null) {
      _smoothedDeltaAngle = rawDelta;
    } else {
      var diff = rawDelta - _smoothedDeltaAngle!;
      while (diff > math.pi) {
        diff -= 2 * math.pi;
      }
      while (diff < -math.pi) {
        diff += 2 * math.pi;
      }
      _smoothedDeltaAngle = _smoothedDeltaAngle! + 0.35 * diff;
      while (_smoothedDeltaAngle! > math.pi) {
        _smoothedDeltaAngle = _smoothedDeltaAngle! - 2 * math.pi;
      }
      while (_smoothedDeltaAngle! < -math.pi) {
        _smoothedDeltaAngle = _smoothedDeltaAngle! + 2 * math.pi;
      }
    }

    final sDelta = _smoothedDeltaAngle!;

    // 4. Update stabilized turn instruction with hysteresis
    _updateActiveTurnManeuver(sDelta, step: step);

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Lightweight, high-contrast AR arrow rotated smoothly via compositor animation
          TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: sDelta, end: sDelta),
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOutCubic,
            builder: (context, angle, child) {
              return Transform.rotate(
                angle: angle,
                child: child,
              );
            },
            child: Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xD9101620), // 85% solid dark graphite
                border: Border.all(
                  color: AppColors.emerald,
                  width: 2.5,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black45,
                    blurRadius: 8,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              child: Icon(
                Icons.navigation_rounded,
                size: 52,
                color: AppColors.emerald,
              ),
            ),
          ),
          const SizedBox(height: 14),

          // High-contrast guidance badge pill displaying stabilized instruction without fake numeric units
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xE6101620),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: AppColors.emerald.withValues(alpha: 0.6), width: 1.5),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black45,
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_activeTurnIcon, color: AppColors.emerald, size: 20),
                const SizedBox(width: 8),
                Text(
                  _activeTurnDesc,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                if (step.endNode.name.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Container(
                    width: 4,
                    height: 14,
                    decoration: BoxDecoration(
                      color: AppColors.borderMedium,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      step.endNode.name,
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Tracking Status HUD for Searching / Lost / Relocalizing / Floor Transition states.
  /// Suppresses the directional arrow to prevent misleading instructions and surfaces explicit recovery.
  Widget _buildTrackingStatusHud() {
    final conf = _slam.confidenceLevel;
    final isLost = conf == LocalizationConfidenceLevel.lost;
    final isAwaiting = _isAwaitingLocalization || _activeRoute == null;
    final step = _currentStep;
    final phase = _slam.stairTransitionPhase;
    final isPausedAtStairs = !_slam.isSimulationActive && step != null && step.isFloorTransition;

    final String title;
    final String subtitle;
    final Color badgeColor;
    final IconData iconData;
    bool showRecoveryButton = false;
    bool showUnmappedRecoveryButtons = false;
    bool showManualTransitionControls = false;
    bool showStairFallbackButton = _shouldShowStairTroublePrompt;

    if (_slam.isManualFloorTransition) {
      title = 'Camera position unavailable—manual transition active';
      subtitle = _slam.consecutiveDestUnmatchedChecks >= 3
          ? 'Manual floor transition active on ${_currentFloor.name} (${_slam.transitionLandingName ?? "stair node"}).\nDestination landmarks not matched yet — retry localization or view the map.'
          : 'Manual floor transition active on ${_currentFloor.name} from ${_slam.transitionLandingName ?? "verified stair node"}.\nPoint camera at ${_currentFloor.name} signs or doors to confirm position.';
      badgeColor = const Color(0xFFF59E0B);
      iconData = Icons.stairs_rounded;
      showManualTransitionControls = true;
    } else if (isAwaiting && _slam.hasInitialLocalizationFailed) {
      title = 'Couldn’t locate you on this map';
      subtitle =
          'No mapped visual landmarks were recognized nearby (outside building or unclear view).\nGuidance did not start at a guessed entrance.';
      badgeColor = const Color(0xFFEF4444);
      iconData = Icons.location_off_rounded;
      showUnmappedRecoveryButtons = true;
    } else if (_shouldShowStairTroublePrompt) {
      title = 'Having trouble locating you?';
      subtitle =
          'Landmarks not matched repeatedly in stairwell.\nUse a verified stair transition fallback or point camera at a corridor sign.';
      badgeColor = const Color(0xFFF59E0B);
      iconData = Icons.stairs_rounded;
      showRecoveryButton = true;
    } else if (phase == StairTransitionPhase.reachedLanding) {
      final targetFloor = widget.building.getFloorById(
        _slam.transitionTargetFloorId ?? step?.endNode.floorId ?? '',
      );
      title = 'Reached Stair Landing';
      subtitle =
          'Point camera at ${targetFloor?.name ?? "destination floor"} signs/doors to confirm floor,\nor tap Confirm / Relocalize below.';
      badgeColor = const Color(0xFFA855F7);
      iconData = Icons.stairs_rounded;
      showRecoveryButton = true;
    } else if (_awaitingPostTransitionRelocalization && !conf.isConfirmed ||
        phase == StairTransitionPhase.reacquiringOnDestFloor) {
      title = 'Relocalize on ${_currentFloor.name}';
      subtitle =
          'Arrived at ${_slam.transitionLandingName ?? "staircase landing"}.\nPoint camera at ${_currentFloor.name} signs or doors to confirm position before resuming guidance.';
      badgeColor = const Color(0xFFF59E0B);
      iconData = Icons.center_focus_strong_rounded;
      showRecoveryButton = true;
    } else if (isPausedAtStairs || phase == StairTransitionPhase.climbingStairs) {
      final targetFloor = widget.building.getFloorById(
        _slam.transitionTargetFloorId ?? step?.endNode.floorId ?? '',
      );
      title = step?.instruction ?? 'Climbing Verified Staircase';
      subtitle =
          'Entering / climbing stairs — turn guidance paused.\nWalk to ${targetFloor?.name ?? "next floor"} and point camera at landmarks upon arrival.';
      badgeColor = const Color(0xFFA855F7);
      iconData = Icons.stairs_rounded;
      showRecoveryButton = true;
    } else if (isAwaiting) {
      title = 'Locating you…';
      subtitle =
          'Point camera at doors, corridor signs, or landmarks.\nEstimating your current floor and position before routing...';
      badgeColor = const Color(0xFFF59E0B);
      iconData = Icons.radar_rounded;
    } else if (isLost) {
      title = 'Tracking lost—relocalizing';
      subtitle =
          'Confidence insufficient (blur or low visual features).\nRoute progression paused — move to a recognizable sign/landing or tap Recover.';
      badgeColor = const Color(0xFFEF4444);
      iconData = Icons.warning_amber_rounded;
      showRecoveryButton = true;
    } else {
      title = 'Searching Landmarks...';
      subtitle = 'Point camera at surroundings to confirm position.\nVisual odometry active...';
      badgeColor = const Color(0xFF38BDF8);
      iconData = Icons.center_focus_weak_rounded;
    }

    return Padding(
      padding: EdgeInsets.only(top: _isCameraReady ? 36 : 4, bottom: 72),
      child: Center(
        child: SingleChildScrollView(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 24),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: badgeColor,
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: badgeColor.withValues(alpha: 0.3),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  iconData,
                  color: badgeColor,
                  size: 22,
                ),
                const SizedBox(height: 4),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: badgeColor,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
                if (showManualTransitionControls) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ElevatedButton.icon(
                        icon: const Icon(Icons.refresh_rounded, size: 14),
                        label: const Text('Retry Localization', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          minimumSize: Size.zero,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        ),
                        onPressed: () => _slam.retryPostTransitionLocalization(),
                      ),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.center_focus_strong_rounded, size: 14),
                        label: const Text('Recover via Landmark', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFD97706),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          minimumSize: Size.zero,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        ),
                        onPressed: _showRelocalizeSheet,
                      ),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.map_rounded, size: 14),
                        label: const Text('Return to Map', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          minimumSize: Size.zero,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        ),
                        onPressed: () => setState(() => _layout = NavViewLayout.mapOnly),
                      ),
                    ],
                  ),
                ] else if (showUnmappedRecoveryButtons) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ElevatedButton.icon(
                        icon: const Icon(Icons.refresh_rounded, size: 14),
                        label: const Text('Retry', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          minimumSize: Size.zero,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        ),
                        onPressed: () => _slam.retryInitialLocalization(),
                      ),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.science_rounded, size: 14),
                        label: const Text('Manual Start (Testing)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFD97706),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          minimumSize: Size.zero,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        ),
                        onPressed: _showManualStartPicker,
                      ),
                      if (showStairFallbackButton)
                        ElevatedButton.icon(
                          icon: const Icon(Icons.stairs_rounded, size: 14),
                          label: const Text('Use stair transition', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF10B981),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            minimumSize: Size.zero,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          onPressed: _showManualStairTransitionSheet,
                        ),
                    ],
                  ),
                ] else if (showRecoveryButton || showStairFallbackButton) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (showStairFallbackButton)
                        ElevatedButton.icon(
                          icon: const Icon(Icons.stairs_rounded, size: 14),
                          label: const Text('Use stair transition', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF10B981),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            minimumSize: Size.zero,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          onPressed: _showManualStairTransitionSheet,
                        ),
                      if (showRecoveryButton)
                        ElevatedButton.icon(
                          icon: const Icon(Icons.center_focus_strong_rounded, size: 14),
                          label: const Text('Recover via Landmark', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: badgeColor,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            minimumSize: Size.zero,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          onPressed: _showRelocalizeSheet,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMapView(Floor floor, UserPose? pose) {
    return Container(
      color: const Color(0xFF0F172A),
      child: InteractiveMapView(
        floor: floor,
        route: _activeRoute,
        userPose: pose,
        startDestination: widget.startDestination,
        targetDestination: widget.targetDestination,
        matchedLandmarkId: _slam.lastConfirmedLandmark?.id,
        showLandmarks: true,
        followUserPose: true,
        isPoseStaleOrLost: _computeIsPoseStaleOrLost(pose),
      ),
    );
  }
}
