import 'dart:math' as math;
import 'dart:ui';
import 'building.dart';

/// Node type classification for routing and instruction generation.
enum NavNodeType {
  corridor,
  door,
  room,
  staircase,
  lift,
  entrance,
}

NavNodeType parseNodeType(String type) {
  switch (type.toLowerCase()) {
    case 'door':
      return NavNodeType.door;
    case 'room':
      return NavNodeType.room;
    case 'staircase':
    case 'stairs':
      return NavNodeType.staircase;
    case 'lift':
    case 'elevator':
      return NavNodeType.lift;
    case 'entrance':
      return NavNodeType.entrance;
    default:
      return NavNodeType.corridor;
  }
}

/// A node in the indoor topological navigation graph.
class NavNode {
  final String id;
  final double x;
  final double y;
  final String floorId;
  final String name;
  final NavNodeType type;

  const NavNode({
    required this.id,
    required this.x,
    required this.y,
    required this.floorId,
    required this.name,
    required this.type,
  });

  Offset get position => Offset(x, y);

  double distanceTo(NavNode other) {
    if (floorId != other.floorId) {
      // Inter-floor synthetic distance: 2D Euclidean distance + fixed floor change cost
      final dx = x - other.x;
      final dy = y - other.y;
      return math.sqrt(dx * dx + dy * dy) + 150.0;
    }
    final dx = x - other.x;
    final dy = y - other.y;
    return math.sqrt(dx * dx + dy * dy);
  }

  @override
  String toString() => 'NavNode($id, floor: $floorId, type: $type)';
}

/// An edge connecting two nodes in the navigation graph.
class NavEdge {
  final String fromId;
  final String toId;
  final double weight;
  final bool isVertical; // True if crossing floors (staircase or lift)
  final String connectionType; // 'walk', 'staircase', 'lift'

  const NavEdge({
    required this.fromId,
    required this.toId,
    required this.weight,
    required this.isVertical,
    required this.connectionType,
  });

  @override
  String toString() => 'NavEdge($fromId -> $toId, weight: ${weight.toStringAsFixed(1)}, type: $connectionType)';
}

/// Topological indoor graph of connected locations.
class NavGraph {
  final Map<String, NavNode> nodes = {};
  final Map<String, List<NavEdge>> adjacencyList = {};

  NavGraph();

  void addNode(NavNode node) {
    nodes[node.id] = node;
    adjacencyList.putIfAbsent(node.id, () => []);
  }

  void addEdge(NavEdge edge) {
    adjacencyList.putIfAbsent(edge.fromId, () => []);
    adjacencyList[edge.fromId]!.add(edge);
  }

  void addBidirectionalEdge({
    required NavNode from,
    required NavNode to,
    double? customWeight,
    bool isVertical = false,
    String connectionType = 'walk',
  }) {
    addNode(from);
    addNode(to);

    final weight = customWeight ?? from.distanceTo(to);
    addEdge(NavEdge(
      fromId: from.id,
      toId: to.id,
      weight: weight,
      isVertical: isVertical,
      connectionType: connectionType,
    ));
    addEdge(NavEdge(
      fromId: to.id,
      toId: from.id,
      weight: weight,
      isVertical: isVertical,
      connectionType: connectionType,
    ));
  }

  NavNode? getNode(String id) => nodes[id];

  List<NavEdge> getEdgesFrom(String nodeId) =>
      adjacencyList[nodeId] ?? const [];

  /// Compiles a NavGraph from a structured Building object.
  /// Excludes draft/unverified floors and inter-floor links touching draft floors.
  factory NavGraph.fromBuilding(Building building) {
    final graph = NavGraph();
    final disabledFloorIds = <String>{
      for (final f in building.floors)
        if (f.isDraft) f.id,
    };

    // 1. Add verified floor nodes
    for (final floor in building.floors) {
      if (floor.isDraft) continue;
      for (final rawNode in floor.nodes) {
        final node = NavNode(
          id: rawNode.id,
          x: rawNode.x,
          y: rawNode.y,
          floorId: rawNode.floorId,
          name: rawNode.name,
          type: parseNodeType(rawNode.type),
        );
        graph.addNode(node);
      }
    }

    // 2. Add intra-floor edges for verified floors
    for (final floor in building.floors) {
      if (floor.isDraft) continue;
      for (final rawEdge in floor.edges) {
        if (!rawEdge.walkable) continue;
        final fromNode = graph.getNode(rawEdge.from);
        final toNode = graph.getNode(rawEdge.to);

        if (fromNode != null && toNode != null) {
          final distance = fromNode.distanceTo(toNode);
          graph.addEdge(NavEdge(
            fromId: fromNode.id,
            toId: toNode.id,
            weight: distance,
            isVertical: false,
            connectionType: 'walk',
          ));
          graph.addEdge(NavEdge(
            fromId: toNode.id,
            toId: fromNode.id,
            weight: distance,
            isVertical: false,
            connectionType: 'walk',
          ));
        }
      }
    }

    // 3. Add verified inter-floor transitions (stairs, elevators)
    for (final conn in building.interFloorConnections) {
      if (disabledFloorIds.contains(conn.fromFloorId) ||
          disabledFloorIds.contains(conn.toFloorId)) {
        continue;
      }
      final fromNode = graph.getNode(conn.fromNodeId);
      final toNode = graph.getNode(conn.toNodeId);

      if (fromNode != null && toNode != null) {
        final cost = conn.travelCost * building.scalePixelsPerMeter;
        graph.addEdge(NavEdge(
          fromId: fromNode.id,
          toId: toNode.id,
          weight: cost,
          isVertical: true,
          connectionType: conn.type,
        ));
        if (conn.bidirectional) {
          graph.addEdge(NavEdge(
            fromId: toNode.id,
            toId: fromNode.id,
            weight: cost,
            isVertical: true,
            connectionType: conn.type,
          ));
        }
      }
    }

    return graph;
  }
}
