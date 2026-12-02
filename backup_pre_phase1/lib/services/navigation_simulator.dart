import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/building.dart';
import '../models/nav_graph.dart';
import '../models/nav_route.dart';
import '../models/robot_state.dart';

/// Manages simulated robot movement along a calculated route with floor transitions.
class NavigationSimulator extends ChangeNotifier {
  NavigationStatus _status = NavigationStatus.idle;
  RobotPose? _currentPose;
  NavRoute? _activeRoute;
  Building? _building;

  int _currentSegmentIndex = 0;
  double _segmentProgress = 0.0; // 0.0 to 1.0 along current segment
  double _remainingDistanceMeters = 0.0;
  double _totalDistanceMeters = 0.0;
  double _speedMultiplier = 1.5; // 1.0x, 1.5x, 2.5x, 4.0x
  String _activeFloorId = 'floor_g';
  String? _floorTransitionMessage;

  Timer? _timer;
  static const int _tickRateMs = 33; // ~30 fps update

  NavigationStatus get status => _status;
  RobotPose? get currentPose => _currentPose;
  NavRoute? get activeRoute => _activeRoute;
  int get currentSegmentIndex => _currentSegmentIndex;
  double get remainingDistanceMeters => _remainingDistanceMeters;
  double get totalDistanceMeters => _totalDistanceMeters;
  double get speedMultiplier => _speedMultiplier;
  String get activeFloorId => _activeFloorId;
  String? get floorTransitionMessage => _floorTransitionMessage;

  bool get isNavigating => _status == NavigationStatus.navigating;
  bool get isPaused => _status == NavigationStatus.paused;
  bool get isCompleted => _status == NavigationStatus.completed;
  bool get isFloorTransitioning => _status == NavigationStatus.floorTransition;

  double get progress {
    if (_totalDistanceMeters <= 0.0) return 0.0;
    final p = 1.0 - (_remainingDistanceMeters / _totalDistanceMeters);
    return p.clamp(0.0, 1.0);
  }

  RouteStep? get currentStep {
    if (_activeRoute == null || _activeRoute!.steps.isEmpty) return null;
    if (_currentSegmentIndex >= _activeRoute!.steps.length) {
      return _activeRoute!.steps.last;
    }
    return _activeRoute!.steps[_currentSegmentIndex];
  }

  void setSpeedMultiplier(double speed) {
    _speedMultiplier = speed;
    notifyListeners();
  }

  void setActiveFloor(String floorId) {
    if (_activeFloorId != floorId) {
      _activeFloorId = floorId;
      notifyListeners();
    }
  }

  /// Initializes a planned route ready for navigation.
  void prepareRoute(NavRoute route, Building building) {
    stop();
    _activeRoute = route;
    _building = building;
    _totalDistanceMeters = route.totalDistanceMeters;
    _remainingDistanceMeters = route.totalDistanceMeters;
    _currentSegmentIndex = 0;
    _segmentProgress = 0.0;
    _activeFloorId = route.startFloorId;
    _floorTransitionMessage = null;

    final startNode = route.nodes.first;
    _currentPose = RobotPose(
      x: startNode.x,
      y: startNode.y,
      theta: _calculateInitialTheta(route),
      floorId: startNode.floorId,
      timestamp: DateTime.now(),
    );
    _status = NavigationStatus.idle;
    notifyListeners();
  }

  double _calculateInitialTheta(NavRoute route) {
    if (route.nodes.length >= 2) {
      final p1 = route.nodes[0];
      final p2 = route.nodes[1];
      if (p1.floorId == p2.floorId) {
        return math.atan2(p2.y - p1.y, p2.x - p1.x);
      }
    }
    return 0.0;
  }

  /// Starts or resumes navigation simulation.
  void start() {
    if (_activeRoute == null) return;
    if (_status == NavigationStatus.completed) {
      // Re-start from beginning
      _currentSegmentIndex = 0;
      _segmentProgress = 0.0;
      _remainingDistanceMeters = _totalDistanceMeters;
      final startNode = _activeRoute!.nodes.first;
      _currentPose = RobotPose(
        x: startNode.x,
        y: startNode.y,
        theta: _calculateInitialTheta(_activeRoute!),
        floorId: startNode.floorId,
        timestamp: DateTime.now(),
      );
    }

    _status = NavigationStatus.navigating;
    _startTimer();
    notifyListeners();
  }

  void pause() {
    if (_status == NavigationStatus.navigating) {
      _status = NavigationStatus.paused;
      _timer?.cancel();
      notifyListeners();
    }
  }

  void resume() {
    if (_status == NavigationStatus.paused) {
      _status = NavigationStatus.navigating;
      _startTimer();
      notifyListeners();
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _status = NavigationStatus.idle;
    _floorTransitionMessage = null;
    notifyListeners();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: _tickRateMs), _onTick);
  }

  void _onTick(Timer timer) {
    if (_activeRoute == null || _status != NavigationStatus.navigating) return;

    final nodes = _activeRoute!.nodes;
    if (_currentSegmentIndex >= nodes.length - 1) {
      _completeNavigation();
      return;
    }

    final fromNode = nodes[_currentSegmentIndex];
    final toNode = nodes[_currentSegmentIndex + 1];

    // Check if current segment is an inter-floor transition (stairs/lift)
    if (fromNode.floorId != toNode.floorId) {
      _handleFloorTransition(fromNode, toNode);
      return;
    }

    // Normal intra-floor movement
    final distPx = fromNode.distanceTo(toNode);
    // Base speed: 45 pixels/sec (~4.5 m/s demo speed scaled by multiplier)
    final stepPx = (45.0 * _speedMultiplier) * (_tickRateMs / 1000.0);
    final increment = distPx > 0 ? (stepPx / distPx) : 1.0;

    _segmentProgress += increment;

    if (_segmentProgress >= 1.0) {
      _segmentProgress = 0.0;
      _currentSegmentIndex++;

      if (_currentSegmentIndex >= nodes.length - 1) {
        _currentPose = _currentPose?.copyWith(
          x: toNode.x,
          y: toNode.y,
          floorId: toNode.floorId,
        );
        _completeNavigation();
        return;
      }
    }

    // Interpolate current position
    final currentFrom = nodes[_currentSegmentIndex];
    final currentTo = nodes[_currentSegmentIndex + 1];

    if (currentFrom.floorId == currentTo.floorId) {
      final currentX = currentFrom.x + (currentTo.x - currentFrom.x) * _segmentProgress;
      final currentY = currentFrom.y + (currentTo.y - currentFrom.y) * _segmentProgress;
      final theta = math.atan2(currentTo.y - currentFrom.y, currentTo.x - currentFrom.x);

      _currentPose = _currentPose?.copyWith(
        x: currentX,
        y: currentY,
        theta: theta,
        floorId: currentFrom.floorId,
        speedMetersPerSec: 1.2 * _speedMultiplier,
      );
      _activeFloorId = currentFrom.floorId;
    }

    _updateRemainingDistance();
    notifyListeners();
  }

  void _handleFloorTransition(NavNode from, NavNode to) {
    _timer?.cancel();
    _status = NavigationStatus.floorTransition;

    final isLift = from.type == NavNodeType.lift || to.type == NavNodeType.lift;
    final targetFloor = _building?.getFloorById(to.floorId);
    final targetName = targetFloor?.name ?? 'Next Floor';

    _floorTransitionMessage = isLift
        ? 'Using Elevator to $targetName...'
        : 'Using Staircase to $targetName...';
    notifyListeners();

    // 2-second transition simulation delay
    Timer(const Duration(milliseconds: 2000), () {
      if (_status != NavigationStatus.floorTransition) return;

      _activeFloorId = to.floorId;
      _currentPose = _currentPose?.copyWith(
        x: to.x,
        y: to.y,
        floorId: to.floorId,
      );

      _currentSegmentIndex++;
      _segmentProgress = 0.0;
      _floorTransitionMessage = null;
      _status = NavigationStatus.navigating;

      _updateRemainingDistance();
      _startTimer();
      notifyListeners();
    });
  }

  void _completeNavigation() {
    _timer?.cancel();
    _status = NavigationStatus.completed;
    _remainingDistanceMeters = 0.0;
    if (_activeRoute != null && _activeRoute!.nodes.isNotEmpty) {
      final dest = _activeRoute!.nodes.last;
      _currentPose = _currentPose?.copyWith(
        x: dest.x,
        y: dest.y,
        floorId: dest.floorId,
        speedMetersPerSec: 0.0,
      );
      _activeFloorId = dest.floorId;
    }
    notifyListeners();
  }

  void _updateRemainingDistance() {
    if (_activeRoute == null) return;
    final nodes = _activeRoute!.nodes;
    final scale = _building?.scalePixelsPerMeter ?? 10.0;

    double remainingPx = 0.0;
    // Remainder of current segment
    if (_currentSegmentIndex < nodes.length - 1) {
      final from = nodes[_currentSegmentIndex];
      final to = nodes[_currentSegmentIndex + 1];
      if (from.floorId == to.floorId) {
        remainingPx += from.distanceTo(to) * (1.0 - _segmentProgress);
      }
    }
    // Future segments
    for (int i = _currentSegmentIndex + 1; i < nodes.length - 1; i++) {
      final f = nodes[i];
      final t = nodes[i + 1];
      if (f.floorId == t.floorId) {
        remainingPx += f.distanceTo(t);
      }
    }
    _remainingDistanceMeters = remainingPx / scale;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
