import 'package:flutter/material.dart';
import 'nav_graph.dart';

/// Maneuver type for turn-by-turn guidance.
enum ManeuverType {
  start,
  straight,
  turnLeft,
  turnRight,
  slightLeft,
  slightRight,
  takeStairs,
  takeLift,
  arrive,
}

extension ManeuverTypeExtension on ManeuverType {
  IconData get icon {
    switch (this) {
      case ManeuverType.start:
        return Icons.trip_origin_rounded;
      case ManeuverType.straight:
        return Icons.arrow_upward_rounded;
      case ManeuverType.turnLeft:
        return Icons.turn_left_rounded;
      case ManeuverType.turnRight:
        return Icons.turn_right_rounded;
      case ManeuverType.slightLeft:
        return Icons.turn_slight_left_rounded;
      case ManeuverType.slightRight:
        return Icons.turn_slight_right_rounded;
      case ManeuverType.takeStairs:
        return Icons.stairs_rounded;
      case ManeuverType.takeLift:
        return Icons.elevator_rounded;
      case ManeuverType.arrive:
        return Icons.flag_rounded;
    }
  }

  Color get color {
    switch (this) {
      case ManeuverType.start:
        return Colors.green;
      case ManeuverType.arrive:
        return Colors.redAccent;
      case ManeuverType.takeStairs:
      case ManeuverType.takeLift:
        return Colors.amber.shade800;
      default:
        return Colors.blue.shade700;
    }
  }
}

/// A discrete step or maneuver in the navigation route.
class RouteStep {
  final int stepIndex;
  final String instruction;
  final ManeuverType maneuver;
  final String floorId;
  final String fromNodeId;
  final String toNodeId;
  final double distanceMeters;
  final NavNode startNode;
  final NavNode endNode;

  const RouteStep({
    required this.stepIndex,
    required this.instruction,
    required this.maneuver,
    required this.floorId,
    required this.fromNodeId,
    required this.toNodeId,
    required this.distanceMeters,
    required this.startNode,
    required this.endNode,
  });

  bool get isFloorTransition =>
      maneuver == ManeuverType.takeStairs || maneuver == ManeuverType.takeLift;
}

/// A complete planned navigation path from start to destination.
class NavRoute {
  final List<NavNode> nodes;
  final List<RouteStep> steps;
  final double totalDistanceMeters;
  final double estimatedTimeSeconds;
  final String startFloorId;
  final String destinationFloorId;
  final String startDestinationName;
  final String targetDestinationName;

  const NavRoute({
    required this.nodes,
    required this.steps,
    required this.totalDistanceMeters,
    required this.estimatedTimeSeconds,
    required this.startFloorId,
    required this.destinationFloorId,
    required this.startDestinationName,
    required this.targetDestinationName,
  });

  bool get crossesFloors => startFloorId != destinationFloorId;

  Set<String> get involvedFloors => nodes.map((n) => n.floorId).toSet();

  List<NavNode> getNodesForFloor(String floorId) =>
      nodes.where((n) => n.floorId == floorId).toList();

  /// Gets the step corresponding to a given node index in the route.
  RouteStep? getStepForNodeIndex(int index) {
    if (steps.isEmpty) return null;
    if (index >= steps.length) return steps.last;
    return steps[index];
  }
}
