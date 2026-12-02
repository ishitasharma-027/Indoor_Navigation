import 'dart:math' as math;
import 'dart:ui';
import '../models/building.dart';
import '../models/nav_graph.dart';
import '../models/nav_route.dart';

/// Exception thrown when no walkable path exists between selected locations.
class RouteNotFoundException implements Exception {
  final String message;
  const RouteNotFoundException(this.message);

  @override
  String toString() => message;
}

/// Priority item for A* Open Set.
class _AStarNode implements Comparable<_AStarNode> {
  final String id;
  final double fScore;

  _AStarNode(this.id, this.fScore);

  @override
  int compareTo(_AStarNode other) => fScore.compareTo(other.fScore);
}

/// Graph-based A* pathfinding and turn-by-turn guidance router.
class AStarRouter {
  /// Finds the shortest walkable path between two navigation nodes.
  static NavRoute findRoute({
    required NavGraph graph,
    required Building building,
    required String startNodeId,
    required String targetNodeId,
    String? startName,
    String? destName,
  }) {
    final startNode = graph.getNode(startNodeId);
    final targetNode = graph.getNode(targetNodeId);

    if (startNode == null) {
      throw RouteNotFoundException('Start location "$startNodeId" not found in navigation graph.');
    }
    if (targetNode == null) {
      throw RouteNotFoundException('Destination "$targetNodeId" not found in navigation graph.');
    }

    if (startNode.id == targetNode.id) {
      // Already at the destination
      return NavRoute(
        nodes: [startNode],
        steps: [
          RouteStep(
            stepIndex: 0,
            instruction: 'You are already at ${destName ?? targetNode.name}.',
            maneuver: ManeuverType.arrive,
            floorId: startNode.floorId,
            fromNodeId: startNode.id,
            toNodeId: targetNode.id,
            distanceMeters: 0.0,
            startNode: startNode,
            endNode: targetNode,
          ),
        ],
        totalDistanceMeters: 0.0,
        estimatedTimeSeconds: 0.0,
        startFloorId: startNode.floorId,
        destinationFloorId: targetNode.floorId,
        startDestinationName: startName ?? startNode.name,
        targetDestinationName: destName ?? targetNode.name,
      );
    }

    // A* Data structures
    final openSet = <_AStarNode>[];
    final openSetIds = <String>{};
    final cameFrom = <String, String>{};
    final gScore = <String, double>{};
    final fScore = <String, double>{};

    gScore[startNode.id] = 0.0;
    final initialF = _heuristic(startNode, targetNode, building);
    fScore[startNode.id] = initialF;

    openSet.add(_AStarNode(startNode.id, initialF));
    openSetIds.add(startNode.id);

    final closedSet = <String>{};

    while (openSet.isNotEmpty) {
      // Pop node with smallest fScore
      openSet.sort();
      final current = openSet.removeAt(0);
      openSetIds.remove(current.id);

      if (current.id == targetNode.id) {
        // Reconstruct path
        final pathNodes = _reconstructPath(cameFrom, current.id, graph);
        return _compileRoute(
          nodes: pathNodes,
          building: building,
          startName: startName ?? startNode.name,
          destName: destName ?? targetNode.name,
        );
      }

      closedSet.add(current.id);

      for (final edge in graph.getEdgesFrom(current.id)) {
        final neighborId = edge.toId;
        if (closedSet.contains(neighborId)) continue;

        final neighborNode = graph.getNode(neighborId);
        if (neighborNode == null) continue;

        final tentativeG = (gScore[current.id] ?? double.infinity) + edge.weight;

        if (tentativeG < (gScore[neighborId] ?? double.infinity)) {
          cameFrom[neighborId] = current.id;
          gScore[neighborId] = tentativeG;
          final f = tentativeG + _heuristic(neighborNode, targetNode, building);
          fScore[neighborId] = f;

          if (!openSetIds.contains(neighborId)) {
            openSet.add(_AStarNode(neighborId, f));
            openSetIds.add(neighborId);
          }
        }
      }
    }

    throw RouteNotFoundException(
      'No valid walkable route exists between "${startName ?? startNode.name}" and "${destName ?? targetNode.name}". Check door access or connections.',
    );
  }

  /// Admissible A* heuristic considering Euclidean 2D distance and floor levels.
  static double _heuristic(NavNode current, NavNode target, Building building) {
    final dx = current.x - target.x;
    final dy = current.y - target.y;
    final euclidean = math.sqrt(dx * dx + dy * dy);

    if (current.floorId == target.floorId) {
      return euclidean;
    }

    // Floor transition penalty
    final floorCurrent = building.getFloorById(current.floorId);
    final floorTarget = building.getFloorById(target.floorId);
    final levelDiff = ((floorCurrent?.level ?? 0) - (floorTarget?.level ?? 0)).abs();

    return euclidean + (levelDiff * 200.0);
  }

  static List<NavNode> _reconstructPath(
    Map<String, String> cameFrom,
    String currentId,
    NavGraph graph,
  ) {
    final totalPath = <NavNode>[graph.getNode(currentId)!];
    var curr = currentId;
    while (cameFrom.containsKey(curr)) {
      curr = cameFrom[curr]!;
      totalPath.insert(0, graph.getNode(curr)!);
    }
    return totalPath;
  }

  /// Compiles turn-by-turn guidance, distances, and floor transitions from node path.
  static NavRoute _compileRoute({
    required List<NavNode> nodes,
    required Building building,
    required String startName,
    required String destName,
  }) {
    final steps = <RouteStep>[];
    double totalDistancePixels = 0.0;
    double extraTransitionSeconds = 0.0;
    final scale = building.scalePixelsPerMeter > 0 ? building.scalePixelsPerMeter : 10.0;

    for (int i = 0; i < nodes.length - 1; i++) {
      final from = nodes[i];
      final to = nodes[i + 1];

      final isFloorChange = from.floorId != to.floorId;
      final distPx = isFloorChange ? 0.0 : from.distanceTo(to);
      totalDistancePixels += distPx;
      final distMeters = distPx / scale;

      ManeuverType maneuver;
      String instruction;

      if (isFloorChange) {
        final fromFloor = building.getFloorById(from.floorId);
        final targetFloor = building.getFloorById(to.floorId);
        final targetFloorName = targetFloor?.name ?? 'Next Floor';
        final fromLevel = fromFloor?.level ?? 0;
        final toLevel = targetFloor?.level ?? (fromLevel + 1);
        final isGoingUp = toLevel > fromLevel;
        final isGoingDown = toLevel < fromLevel;
        final isLift = from.type == NavNodeType.lift || to.type == NavNodeType.lift;

        InterFloorConnection? matchingConn;
        for (final c in building.interFloorConnections) {
          if ((c.fromNodeId == from.id && c.toNodeId == to.id) ||
              (c.bidirectional && c.fromNodeId == to.id && c.toNodeId == from.id)) {
            matchingConn = c;
            break;
          }
        }
        final connName = matchingConn?.name ?? (isLift ? 'Elevator / Lift' : from.name);

        maneuver = isLift ? ManeuverType.takeLift : ManeuverType.takeStairs;
        if (isLift) {
          final dirText = isGoingUp ? 'up' : (isGoingDown ? 'down' : '');
          instruction = dirText.isNotEmpty
              ? 'Take $connName $dirText to $targetFloorName'
              : 'Take $connName to $targetFloorName';
        } else {
          final dirText = isGoingUp ? 'upstairs' : (isGoingDown ? 'downstairs' : 'stairs');
          instruction = 'Go $dirText at $connName to $targetFloorName';
        }
        extraTransitionSeconds += isLift ? 12.0 : 18.0;
      } else if (i == 0) {
        maneuver = ManeuverType.start;
        instruction = 'Start at $startName and head along corridor';
      } else if (nodes[i - 1].floorId != from.floorId) {
        // First horizontal segment after a floor transition: do NOT compare 2D coordinates across different floors
        maneuver = ManeuverType.straight;
        instruction = 'Continue from ${from.name} towards ${to.name}';
      } else {
        // Compute angle change from previous segment
        final prev = nodes[i - 1];
        final v1 = Offset(from.x - prev.x, from.y - prev.y);
        final v2 = Offset(to.x - from.x, to.y - from.y);

        final angle1 = math.atan2(v1.dy, v1.dx);
        final angle2 = math.atan2(v2.dy, v2.dx);
        var diff = angle2 - angle1;

        // Normalize angle to [-pi, pi]
        while (diff > math.pi) {
          diff -= 2 * math.pi;
        }
        while (diff < -math.pi) {
          diff += 2 * math.pi;
        }

        final degrees = diff * 180 / math.pi;

        // Expanded angular tolerances reflecting meaningful turns along corridors
        // rather than small micro-angle deviations or corridor jogs
        if (degrees > 65) {
          maneuver = ManeuverType.turnRight;
          instruction = 'Turn right towards ${to.name}';
        } else if (degrees < -65) {
          maneuver = ManeuverType.turnLeft;
          instruction = 'Turn left towards ${to.name}';
        } else if (degrees > 35) {
          maneuver = ManeuverType.slightRight;
          instruction = 'Bear slight right towards ${to.name}';
        } else if (degrees < -35) {
          maneuver = ManeuverType.slightLeft;
          instruction = 'Bear slight left towards ${to.name}';
        } else {
          maneuver = ManeuverType.straight;
          instruction = 'Continue straight past ${from.name}';
        }
      }

      steps.add(RouteStep(
        stepIndex: steps.length,
        instruction: instruction,
        maneuver: maneuver,
        floorId: from.floorId,
        fromNodeId: from.id,
        toNodeId: to.id,
        distanceMeters: distMeters,
        startNode: from,
        endNode: to,
      ));
    }

    // Add final destination step
    final finalNode = nodes.last;
    steps.add(RouteStep(
      stepIndex: steps.length,
      instruction: 'Arrive at $destName',
      maneuver: ManeuverType.arrive,
      floorId: finalNode.floorId,
      fromNodeId: finalNode.id,
      toNodeId: finalNode.id,
      distanceMeters: 0.0,
      startNode: finalNode,
      endNode: finalNode,
    ));

    final totalMeters = totalDistancePixels / scale;
    // Walking speed: ~1.1 m/s + floor transition delays
    final estimatedSeconds = (totalMeters / 1.1) + extraTransitionSeconds;

    return NavRoute(
      nodes: nodes,
      steps: steps,
      totalDistanceMeters: totalMeters,
      estimatedTimeSeconds: estimatedSeconds,
      startFloorId: nodes.first.floorId,
      destinationFloorId: nodes.last.floorId,
      startDestinationName: startName,
      targetDestinationName: destName,
    );
  }
}
