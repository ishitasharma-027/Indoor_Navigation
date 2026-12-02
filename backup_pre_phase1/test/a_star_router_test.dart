import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/nav_route.dart';
import 'package:indoor_nav_slam/services/a_star_router.dart';
import 'package:indoor_nav_slam/services/building_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('A* Indoor Navigation Router Tests', () {
    late BuildingRepository repo;

    setUp(() {
      repo = BuildingRepository.instance;
    });

    test('Loads building data and compiles navigation graph', () async {
      final building = await repo.loadBuilding();
      expect(building.floors.length, greaterThanOrEqualTo(2));

      final graph = await repo.getNavGraph();
      expect(graph.nodes.length, greaterThan(10));
      expect(graph.getNode('node_g_entrance'), isNotNull);
      expect(graph.getNode('node_f1_library_inside'), isNotNull);
    });

    test('Calculates valid intra-floor route on Ground Floor', () async {
      final building = await repo.loadBuilding();
      final graph = await repo.getNavGraph();

      // Route from Main Entrance to Computer Lab
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_g_entrance',
        targetNodeId: 'node_g_comp_lab_inside',
        startName: 'Main Entrance',
        destName: 'Computer Lab',
      );

      expect(route, isNotNull);
      expect(route.nodes.first.id, equals('node_g_entrance'));
      expect(route.nodes.last.id, equals('node_g_comp_lab_inside'));
      expect(route.crossesFloors, isFalse);
      expect(route.totalDistanceMeters, greaterThan(0.0));
      expect(route.steps.length, greaterThan(1));

      // First step should be start, last step should be arrive
      expect(route.steps.first.maneuver, equals(ManeuverType.start));
      expect(route.steps.last.maneuver, equals(ManeuverType.arrive));
    });

    test('Calculates valid multi-floor route with staircase transition', () async {
      final building = await repo.loadBuilding();
      final graph = await repo.getNavGraph();

      // Route from Ground Floor Main Entrance to First Floor Central Library
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_g_entrance',
        targetNodeId: 'node_f1_library_inside',
        startName: 'Main Entrance',
        destName: 'Central Library',
      );

      expect(route, isNotNull);
      expect(route.crossesFloors, isTrue);
      expect(route.involvedFloors.contains('floor_g'), isTrue);
      expect(route.involvedFloors.contains('floor_1'), isTrue);

      // Verify that at least one transition step is takeStairs or takeLift
      final hasFloorTransition = route.steps.any((s) => s.isFloorTransition);
      expect(hasFloorTransition, isTrue);
    });

    test('Throws RouteNotFoundException for disconnected / non-existent nodes', () async {
      final building = await repo.loadBuilding();
      final graph = await repo.getNavGraph();

      expect(
        () => AStarRouter.findRoute(
          graph: graph,
          building: building,
          startNodeId: 'invalid_node_start',
          targetNodeId: 'node_g_entrance',
        ),
        throwsA(isA<RouteNotFoundException>()),
      );
    });
  });
}
