import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/foundation.dart';
import '../models/building.dart';
import '../models/nav_route.dart';
import '../models/visual_slam_state.dart';
import 'opencv_service.dart';

/// Camera-based Visual SLAM and Indoor Localization Engine.
///
/// Implements:
/// 1. Visual feature extraction (ORB via OpenCV)
/// 2. Visual Landmark Recognition & Global Re-localization
/// 3. Visual Odometry (frame-to-frame camera displacement tracking)
/// 4. Map constraint enforcement (projecting pose onto walkable corridor paths)
/// 5. Multi-floor transition detection (staircase / lift arrival)
/// 6. Explicit Demo Mode for simulated walk testing
class SlamEngine extends ChangeNotifier {
  final OpenCvService _openCvService = OpenCvService.instance;

  // Localization and Pose State
  UserPose? _currentPose;
  VisualTrackingState _trackingState = VisualTrackingState.uninitialized;
  VisualLocalizationResult? _lastLocalizationResult;
  String _activeFloorId = 'floor_g';
  double _trackingConfidence = 0.0;
  String _statusMessage = 'Initializing SLAM System...';

  // Navigation State
  NavRoute? _activeRoute;
  Building? _building;
  int _currentStepIndex = 0;
  double _remainingDistanceMeters = 0.0;
  double _totalDistanceMeters = 0.0;
  bool _isNavigating = false;
  bool _isPaused = false;
  bool _hasArrived = false;

  // Floor transition prompt
  bool _waitingForFloorConfirmation = false;
  String? _targetTransitionFloorId;
  String? _transitionInstruction;

  // Frame processing and Visual Odometry cache
  Uint8List? _lastFrameBytes;
  DateTime? _lastFrameTime;
  int _processedFrameCount = 0;
  bool _isProcessingFrame = false;

  // Demo walk simulator timer
  Timer? _demoTimer;
  double _demoSpeedMultiplier = 1.0;

  // Getters
  UserPose? get currentPose => _currentPose;
  VisualTrackingState get trackingState => _trackingState;
  VisualLocalizationResult? get lastLocalizationResult => _lastLocalizationResult;
  String get activeFloorId => _activeFloorId;
  double get trackingConfidence => _trackingConfidence;
  String get statusMessage => _statusMessage;
  NavRoute? get activeRoute => _activeRoute;
  Building? get building => _building;
  int get currentStepIndex => _currentStepIndex;
  double get remainingDistanceMeters => _remainingDistanceMeters;
  double get totalDistanceMeters => _totalDistanceMeters;
  bool get isNavigating => _isNavigating;
  bool get isPaused => _isPaused;
  bool get hasArrived => _hasArrived;
  bool get waitingForFloorConfirmation => _waitingForFloorConfirmation;
  String? get targetTransitionFloorId => _targetTransitionFloorId;
  String? get transitionInstruction => _transitionInstruction;
  int get processedFrameCount => _processedFrameCount;
  DateTime? get lastFrameTime => _lastFrameTime;

  RouteStep? get currentStep {
    if (_activeRoute == null || _activeRoute!.steps.isEmpty) return null;
    if (_currentStepIndex >= _activeRoute!.steps.length) {
      return _activeRoute!.steps.last;
    }
    return _activeRoute!.steps[_currentStepIndex];
  }

  double get progress {
    if (_totalDistanceMeters <= 0.0) return 0.0;
    final p = 1.0 - (_remainingDistanceMeters / _totalDistanceMeters);
    return p.clamp(0.0, 1.0);
  }

  void setActiveFloor(String floorId) {
    if (_activeFloorId != floorId) {
      _activeFloorId = floorId;
      _waitingForFloorConfirmation = false;
      notifyListeners();
    }
  }

  /// Sets the planned route and prepares navigation guidance.
  void prepareRoute(NavRoute route, Building building) {
    stop();
    _activeRoute = route;
    _building = building;
    _totalDistanceMeters = route.totalDistanceMeters;
    _remainingDistanceMeters = route.totalDistanceMeters;
    _currentStepIndex = 0;
    _activeFloorId = route.startFloorId;
    _hasArrived = false;
    _waitingForFloorConfirmation = false;

    // Set initial estimated pose at the start node of the route
    final startNode = route.nodes.first;
    _currentPose = UserPose(
      x: startNode.x,
      y: startNode.y,
      headingRad: 0.0,
      floorId: route.startFloorId,
      confidence: 0.9,
      timestamp: DateTime.now(),
    );
    _trackingState = VisualTrackingState.searchingLandmark;
    _statusMessage = 'Point camera toward corridor or landmarks to localize.';
    _isNavigating = true;
    notifyListeners();
  }

  /// Processes a live camera frame using OpenCV feature extraction and landmark matching.
  Future<void> processLiveFrame(Uint8List frameBytes) async {
    if (_isProcessingFrame || !_isNavigating || _isPaused) return;
    if (_trackingState == VisualTrackingState.demoMode) return;

    _isProcessingFrame = true;
    _processedFrameCount++;

    try {
      final currentFloor = _building?.getFloorById(_activeFloorId);
      final storedLandmarks = currentFloor?.landmarks ?? const [];

      // Step 1: Extract features from current camera frame
      final extraction = await _openCvService.extractFeatures(frameBytes);

      if (!extraction.isSuccess || extraction.descriptorRows == 0) {
        _trackingState = VisualTrackingState.trackingWeak;
        _statusMessage = 'Low visual detail in camera frame';
        notifyListeners();
        return;
      }

      // Step 2: Global landmark matching (Re-localization / Loop Closure)
      VisualLandmark? bestLandmark;
      double bestConfidence = 0.0;
      int bestGoodMatches = 0;

      for (final landmark in storedLandmarks) {
        if (landmark.descriptorBase64 == null || landmark.descriptorRows == 0) {
          continue;
        }

        final landmarkDescBytes = base64Decode(landmark.descriptorBase64!);
        final matchResult = await _openCvService.matchDescriptors(
          queryDescriptors: extraction.descriptorBytes,
          queryRows: extraction.descriptorRows,
          trainDescriptors: landmarkDescBytes,
          trainRows: landmark.descriptorRows,
        );

        if (matchResult.isMatched && matchResult.confidence > bestConfidence) {
          bestConfidence = matchResult.confidence;
          bestLandmark = landmark;
          bestGoodMatches = matchResult.goodMatches;
        }
      }

      if (bestLandmark != null && bestConfidence >= 0.25) {
        // High confidence landmark match! Re-localize user pose directly to landmark location
        final headingRad = bestLandmark.facingAngleDeg * math.pi / 180.0;
        _currentPose = UserPose(
          x: bestLandmark.x,
          y: bestLandmark.y,
          headingRad: headingRad,
          floorId: _activeFloorId,
          confidence: bestConfidence,
          timestamp: DateTime.now(),
        );

        _trackingConfidence = bestConfidence;
        _trackingState = VisualTrackingState.trackingGood;
        _statusMessage =
            'Localized: ${bestLandmark.name} ($bestGoodMatches keypoint matches)';

        _lastLocalizationResult = VisualLocalizationResult(
          isMatched: true,
          matchedLandmark: bestLandmark,
          confidence: bestConfidence,
          goodMatches: bestGoodMatches,
          totalMatches: extraction.descriptorRows,
          estimatedPose: _currentPose,
          statusMessage: _statusMessage,
          timestamp: DateTime.now(),
        );

        _updateRouteProgress();
      } else {
        // Step 3: Visual Odometry fallback (tracking frame-to-frame displacement)
        if (_lastFrameBytes != null && _currentPose != null) {
          final vo = await _openCvService.estimateCameraMotion(
            prevFrameBytes: _lastFrameBytes!,
            currFrameBytes: frameBytes,
          );

          if (vo.isSuccessful) {
            // Apply scale-adjusted motion in user's heading direction
            final scale = _building?.scalePixelsPerMeter ?? 10.0;
            final moveDist = (vo.dy.abs() * 0.05).clamp(0.0, 1.5) * scale;
            final newHeading = _currentPose!.headingRad + (vo.dx * 0.005);

            final newX = _currentPose!.x + moveDist * math.cos(newHeading);
            final newY = _currentPose!.y + moveDist * math.sin(newHeading);

            // Project onto nearest walkable corridor segment
            final constrained = _constrainToWalkableGraph(Offset(newX, newY));

            _currentPose = UserPose(
              x: constrained.dx,
              y: constrained.dy,
              headingRad: newHeading,
              floorId: _activeFloorId,
              confidence: (vo.inliers / 30.0).clamp(0.3, 0.85),
              timestamp: DateTime.now(),
            );

            _trackingConfidence = _currentPose!.confidence;
            _trackingState = vo.trackingQuality == 'good'
                ? VisualTrackingState.trackingGood
                : VisualTrackingState.trackingWeak;
            _statusMessage =
                'Visual Odometry Active (${vo.inliers} tracked features)';
            _updateRouteProgress();
          } else {
            _trackingConfidence = (_trackingConfidence * 0.9).clamp(0.1, 1.0);
            _trackingState = VisualTrackingState.searchingLandmark;
            _statusMessage =
                'Scanning surroundings for landmarks... (${storedLandmarks.length} registered)';
          }
        } else {
          _trackingState = VisualTrackingState.searchingLandmark;
          _statusMessage =
              'Visual SLAM active. Looking for distinctive features...';
        }
      }

      _lastFrameBytes = frameBytes;
      _lastFrameTime = DateTime.now();
      notifyListeners();
    } catch (e) {
      debugPrint('[SlamEngine] processLiveFrame error: $e');
    } finally {
      _isProcessingFrame = false;
    }
  }

  /// Constrains camera pose to walkable corridor network to prevent drifting through walls.
  Offset _constrainToWalkableGraph(Offset target) {
    if (_activeRoute == null || _activeRoute!.nodes.isEmpty) return target;

    // Find nearest point along the route path on the active floor
    Offset closest = target;
    double minDistance = double.infinity;

    final floorNodes = _activeRoute!.nodes
        .where((n) => n.floorId == _activeFloorId)
        .toList();

    for (int i = 0; i < floorNodes.length - 1; i++) {
      final p1 = floorNodes[i].position;
      final p2 = floorNodes[i + 1].position;
      final proj = _projectPointOnSegment(target, p1, p2);
      final dist = (target - proj).distance;
      if (dist < minDistance) {
        minDistance = dist;
        closest = proj;
      }
    }

    // Allow maximum 3.0 meters (30 pixels) drift off center of corridor
    if (minDistance > 30.0) {
      return closest;
    }
    return target;
  }

  Offset _projectPointOnSegment(Offset p, Offset a, Offset b) {
    final ap = p - a;
    final ab = b - a;
    final abLenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (abLenSq == 0) return a;
    final t = (ap.dx * ab.dx + ap.dy * ab.dy) / abLenSq;
    if (t <= 0.0) return a;
    if (t >= 1.0) return b;
    return Offset(a.dx + t * ab.dx, a.dy + t * ab.dy);
  }

  /// Updates navigation progress, remaining distance, and floor transitions along the route.
  void _updateRouteProgress() {
    if (_activeRoute == null || _currentPose == null) return;

    final route = _activeRoute!;
    final userPos = Offset(_currentPose!.x, _currentPose!.y);

    // Check arrival at final destination
    final targetNode = route.nodes.last;
    if (_activeFloorId == targetNode.floorId) {
      final distToTarget = (userPos - targetNode.position).distance;
      final scale = _building?.scalePixelsPerMeter ?? 10.0;
      final metersToTarget = distToTarget / scale;

      if (metersToTarget <= 2.5) {
        _hasArrived = true;
        _remainingDistanceMeters = 0.0;
        _statusMessage = 'You have arrived at your destination!';
        notifyListeners();
        return;
      }
    }

    // Update active step along route
    for (int i = _currentStepIndex; i < route.steps.length; i++) {
      final step = route.steps[i];
      if (step.floorId != _activeFloorId) continue;

      if (step.isFloorTransition) {
        // Approaching stairs or elevator
        final stepPos = step.startNode.position;
        if ((userPos - stepPos).distance < 25.0) {
          _waitingForFloorConfirmation = true;
          _targetTransitionFloorId = step.endNode.floorId;
          _transitionInstruction = step.instruction;
          break;
        }
      }
    }

    // Recalculate remaining distance
    if (_currentPose != null) {
      final scale = _building?.scalePixelsPerMeter ?? 10.0;
      double remaining = 0.0;
      final remainingNodes = route.nodes
          .where((n) => n.floorId == _activeFloorId)
          .toList();

      if (remainingNodes.isNotEmpty) {
        remaining += (userPos - remainingNodes.last.position).distance / scale;
      }
      _remainingDistanceMeters = remaining.clamp(0.0, _totalDistanceMeters);
    }
  }

  /// Confirms vertical transition to a new floor (stairs or lift).
  void confirmFloorTransition() {
    if (_targetTransitionFloorId != null) {
      _activeFloorId = _targetTransitionFloorId!;
      _waitingForFloorConfirmation = false;
      _targetTransitionFloorId = null;

      // Position user at arrival node of the new floor
      final floorNodes = _activeRoute?.nodes
          .where((n) => n.floorId == _activeFloorId)
          .toList();
      if (floorNodes != null && floorNodes.isNotEmpty) {
        _currentPose = UserPose(
          x: floorNodes.first.x,
          y: floorNodes.first.y,
          headingRad: 0.0,
          floorId: _activeFloorId,
          confidence: 0.9,
          timestamp: DateTime.now(),
        );
      }
      _statusMessage = 'Floor transition confirmed. Resuming visual navigation.';
      notifyListeners();
    }
  }

  /// Starts an explicitly labeled Demo Walk simulation for testing routes without a physical building.
  void startDemoWalk({double speedMultiplier = 1.5}) {
    if (_activeRoute == null || _activeRoute!.nodes.length < 2) return;
    _demoTimer?.cancel();
    _demoSpeedMultiplier = speedMultiplier;
    _trackingState = VisualTrackingState.demoMode;
    _statusMessage = 'Demo Mode (Simulated Walk Active)';
    _isNavigating = true;
    _isPaused = false;
    _hasArrived = false;

    int nodeIndex = 0;
    double segmentDistance = 0.0;
    final initialStart = _activeRoute!.nodes.first;
    final initialNext = _activeRoute!.nodes[1];
    double demoHeading = math.atan2(initialNext.y - initialStart.y, initialNext.x - initialStart.x);

    _demoTimer = Timer.periodic(const Duration(milliseconds: 33), (timer) {
      if (_isPaused || _activeRoute == null) return;

      final route = _activeRoute!;
      final nodes = route.nodes;
      if (nodeIndex >= nodes.length - 1) {
        _hasArrived = true;
        _remainingDistanceMeters = 0.0;
        _statusMessage = 'Demo Mode: Destination reached.';
        timer.cancel();
        notifyListeners();
        return;
      }

      const tickSec = 0.033;
      final moveDist = 36.0 * _demoSpeedMultiplier * tickSec;
      double remaining = moveDist;

      while (remaining > 0 && nodeIndex < nodes.length - 1) {
        final n1 = nodes[nodeIndex];
        final n2 = nodes[nodeIndex + 1];

        // Handle floor transition in demo mode
        if (n1.floorId != n2.floorId) {
          _activeFloorId = n2.floorId;
          nodeIndex++;
          segmentDistance = 0.0;
          remaining = 0.0;
          _currentPose = UserPose(
            x: n2.x,
            y: n2.y,
            headingRad: demoHeading,
            floorId: _activeFloorId,
            confidence: 1.0,
            timestamp: DateTime.now(),
          );
          _updateRouteProgress();
          notifyListeners();
          return;
        }

        final p1 = n1.position;
        final p2 = n2.position;
        final segDist = (p2 - p1).distance;

        if (segDist <= 0.001) {
          nodeIndex++;
          segmentDistance = 0.0;
          continue;
        }

        final distLeft = segDist - segmentDistance;
        if (remaining >= distLeft) {
          remaining -= distLeft;
          nodeIndex++;
          segmentDistance = 0.0;
          if (nodeIndex >= nodes.length - 1) {
            _hasArrived = true;
            _remainingDistanceMeters = 0.0;
            _statusMessage = 'Demo Mode: Destination reached.';
            _currentPose = UserPose(
              x: nodes.last.x,
              y: nodes.last.y,
              headingRad: demoHeading,
              floorId: nodes.last.floorId,
              confidence: 1.0,
              timestamp: DateTime.now(),
            );
            timer.cancel();
            _updateRouteProgress();
            notifyListeners();
            return;
          }
        } else {
          segmentDistance += remaining;
          remaining = 0.0;
        }
      }

      if (nodeIndex >= nodes.length - 1) return;

      final n1 = nodes[nodeIndex];
      final n2 = nodes[nodeIndex + 1];
      final p1 = n1.position;
      final p2 = n2.position;
      final segDist = (p2 - p1).distance;
      final progress = (segDist > 0.001) ? (segmentDistance / segDist).clamp(0.0, 1.0) : 0.0;

      final curX = p1.dx + (p2.dx - p1.dx) * progress;
      final curY = p1.dy + (p2.dy - p1.dy) * progress;

      final targetHeading = math.atan2(p2.dy - p1.dy, p2.dx - p1.dx);
      var angleDiff = targetHeading - demoHeading;
      while (angleDiff > math.pi) {
        angleDiff -= 2 * math.pi;
      }
      while (angleDiff < -math.pi) {
        angleDiff += 2 * math.pi;
      }

      final maxTurn = 0.14 * _demoSpeedMultiplier;
      if (angleDiff.abs() <= maxTurn) {
        demoHeading = targetHeading;
      } else {
        demoHeading += angleDiff.sign * maxTurn;
      }
      while (demoHeading > math.pi) {
        demoHeading -= 2 * math.pi;
      }
      while (demoHeading < -math.pi) {
        demoHeading += 2 * math.pi;
      }

      _activeFloorId = n1.floorId;
      _currentPose = UserPose(
        x: curX,
        y: curY,
        headingRad: demoHeading,
        floorId: _activeFloorId,
        confidence: 1.0,
        timestamp: DateTime.now(),
      );

      _trackingConfidence = 1.0;
      _updateRouteProgress();
      notifyListeners();
    });

    notifyListeners();
  }

  void pause() {
    _isPaused = true;
    _statusMessage = 'Navigation Paused';
    notifyListeners();
  }

  void resume() {
    _isPaused = false;
    _statusMessage = 'Navigation Resumed';
    notifyListeners();
  }

  void stop() {
    _demoTimer?.cancel();
    _demoTimer = null;
    _isNavigating = false;
    _isPaused = false;
    _hasArrived = false;
    _waitingForFloorConfirmation = false;
    _lastFrameBytes = null;
    _trackingState = VisualTrackingState.uninitialized;
    _statusMessage = 'Navigation Stopped';
    notifyListeners();
  }

  @override
  void dispose() {
    _demoTimer?.cancel();
    super.dispose();
  }
}
