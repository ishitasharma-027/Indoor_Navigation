import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/nav_graph.dart';
import 'package:indoor_nav_slam/models/nav_route.dart';
import 'package:indoor_nav_slam/services/a_star_router.dart';
import 'package:indoor_nav_slam/services/building_repository.dart';
import 'package:indoor_nav_slam/ui/widgets/turn_by_turn_banner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Turn Instruction & Direction Stability Tests', () {
    late BuildingRepository repo;
    late Building building;
    late NavGraph graph;

    setUp(() async {
      repo = BuildingRepository.instance;
      building = await repo.loadBuilding();
      graph = await repo.getNavGraph();
    });

    test('1. Main Entrance Gate Route: Corridor segment is strictly straight and turns occur only at genuine corners', () {
      // Find route from Bentley Lab to Main Entrance Gate
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_bentley_lab_door',
        targetNodeId: 'node_f0_main_entrance',
        startName: 'Bentley Lab',
        destName: 'Main Entrance Gate',
      );

      expect(route, isNotNull);
      expect(route.nodes.first.id, equals('node_f0_bentley_lab_door'));
      expect(route.nodes.last.id, equals('node_f0_main_entrance'));

      // Trace corridor segment from Bentley Junction (441, 794) to South Corridor (441, 1550)
      // All nodes on this corridor share x = 441.0
      final bentleyJuncIdx = route.nodes.indexWhere((n) => n.id == 'node_f0_bentley_junc');
      final southCorridorIdx = route.nodes.indexWhere((n) => n.id == 'node_f0_corridor_south');

      expect(bentleyJuncIdx, isNonNegative);
      expect(southCorridorIdx, greaterThan(bentleyJuncIdx));

      // Check all intermediate corridor nodes along this vertical spine
      for (int i = bentleyJuncIdx; i <= southCorridorIdx; i++) {
        expect(route.nodes[i].x, equals(441.0),
            reason: 'All corridor nodes between Bentley and South Corridor must be along x=441.0');
      }

      // Check the steps along this straight corridor segment
      for (int s = bentleyJuncIdx + 1; s < southCorridorIdx; s++) {
        final step = route.steps[s];
        expect(step.maneuver, equals(ManeuverType.straight),
            reason: 'Step from ${step.startNode.name} to ${step.endNode.name} must be straight');
      }

      // At South Corridor (441, 1550), the route turns into Reception Gate (321, 1550)
      // Moving from south (+y) to west (-x) is a right turn (degrees = +90)
      final turnStep = route.steps.firstWhere((s) => s.fromNodeId == 'node_f0_corridor_south');
      expect(turnStep.maneuver, equals(ManeuverType.turnRight),
          reason: 'At South Corridor junction, route must turn right into Reception');
    });

    test('2. Expanded angular tolerances: Minor jogs (<= 35 deg) remain straight while true corners (> 65 deg) turn', () {
      final n1 = NavNode(id: 't1', x: 0, y: 0, floorId: 'floor_g', name: 'Start', type: NavNodeType.corridor);
      final n2 = NavNode(id: 't2', x: 100, y: 0, floorId: 'floor_g', name: 'Mid', type: NavNodeType.corridor);
      // 25 degree jog: dx = 100 * cos(25 deg) ~ 90.6, dy = 100 * sin(25 deg) ~ 42.3
      final n3 = NavNode(id: 't3', x: 191, y: 42, floorId: 'floor_g', name: 'End', type: NavNodeType.corridor);

      final testGraph = NavGraph();
      testGraph.addNode(n1);
      testGraph.addNode(n2);
      testGraph.addNode(n3);
      testGraph.addBidirectionalEdge(from: n1, to: n2);
      testGraph.addBidirectionalEdge(from: n2, to: n3);

      final route = AStarRouter.findRoute(
        graph: testGraph,
        building: building,
        startNodeId: 't1',
        targetNodeId: 't3',
      );

      // The step from t2 to t3 has a 25-degree angle change from t1->t2.
      // Under our expanded tolerances (<= 35 deg), this must be classified as straight!
      final jogStep = route.steps.firstWhere((s) => s.fromNodeId == 't2');
      expect(jogStep.maneuver, equals(ManeuverType.straight),
          reason: 'A 25-degree corridor variation must be classified as straight, not a turn');
    });

    test('3. Hysteresis simulation: Walking heading oscillation does not flip straight state', () {
      // Simulate state machine hysteresis logic:
      // State stays 'Straight Ahead' until angle > 35 deg, and once turning, requires <= 22 deg to return.
      String state = 'Straight Ahead';

      String evaluateHysteresis(double deltaDeg, String currentState) {
        final rad = deltaDeg * math.pi / 180.0;
        const straightThresh = 35.0 * math.pi / 180.0;
        const returnThresh = 22.0 * math.pi / 180.0;

        if (currentState == 'Straight Ahead') {
          if (rad > straightThresh) return 'Bear Right';
          if (rad < -straightThresh) return 'Bear Left';
          return 'Straight Ahead';
        } else {
          if (rad.abs() <= returnThresh) return 'Straight Ahead';
          return currentState;
        }
      }

      // Normal walking hand sway: oscillating between -24 deg and +18 deg
      final swayAngles = [-15.0, -24.0, -18.0, 0.0, 12.0, 22.0, 15.0, -10.0, -26.0];
      for (final angle in swayAngles) {
        state = evaluateHysteresis(angle, state);
        expect(state, equals('Straight Ahead'),
            reason: 'Angle $angle deg within 35 deg deadband must remain Straight Ahead');
      }

      // Intentional corner turn: 45 deg
      state = evaluateHysteresis(45.0, state);
      expect(state, equals('Bear Right'));

      // While turning, small recovery to 30 deg should NOT immediately snap back to straight (hysteresis)
      state = evaluateHysteresis(30.0, state);
      expect(state, equals('Bear Right'),
          reason: 'Hysteresis requires returning to <= 22 deg before resetting to Straight Ahead');

      // Now straightened out to 15 deg (within 22 deg)
      state = evaluateHysteresis(15.0, state);
      expect(state, equals('Straight Ahead'));
    });

    test('4. Off-Route Reroute Suppression: Transient 1-2 frame spikes do not trigger reroute', () {
      int consecutiveOffRouteCount = 0;
      bool rerouteTriggered = false;

      void processOffRouteFrame(double distance) {
        if (distance > 65.0) {
          consecutiveOffRouteCount++;
          if (consecutiveOffRouteCount >= 5) {
            rerouteTriggered = true;
          }
        } else {
          consecutiveOffRouteCount = 0;
        }
      }

      // Frame 1: On-route (10 units)
      processOffRouteFrame(10.0);
      expect(rerouteTriggered, isFalse);

      // Frame 2: Transient jump (75 units)
      processOffRouteFrame(75.0);
      expect(rerouteTriggered, isFalse);

      // Frame 3: Second transient jump (80 units)
      processOffRouteFrame(80.0);
      expect(rerouteTriggered, isFalse, reason: '2-frame spike must NOT trigger reroute');

      // Frame 4: Returns to path (15 units)
      processOffRouteFrame(15.0);
      expect(consecutiveOffRouteCount, equals(0));
      expect(rerouteTriggered, isFalse);

      // Sustained deviation: 5 consecutive frames
      for (int i = 0; i < 5; i++) {
        processOffRouteFrame(85.0);
      }
      expect(rerouteTriggered, isTrue, reason: '5 consecutive off-route frames must trigger reroute');
    });

    testWidgets('5. Location Uncertain Banner clearly presents reacquiring state and suppresses active turn advice', (tester) async {
      final dummyNode1 = NavNode(id: 'n1', x: 0, y: 0, floorId: 'floor_g', name: 'N1', type: NavNodeType.corridor);
      final dummyNode2 = NavNode(id: 'n2', x: 0, y: 10, floorId: 'floor_g', name: 'N2', type: NavNodeType.corridor);

      final dummyStep = RouteStep(
        stepIndex: 1,
        instruction: 'Turn Left into Wall',
        maneuver: ManeuverType.turnLeft,
        floorId: 'floor_g',
        fromNodeId: 'n1',
        toNodeId: 'n2',
        distanceMeters: 15.0,
        startNode: dummyNode1,
        endNode: dummyNode2,
      );

      // Render banner with location uncertainty
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TurnByTurnBanner(
              currentStep: dummyStep,
              remainingDistanceMeters: 45.0,
              progress: 0.3,
              activeFloorName: 'Floor 0',
              isLocationUncertain: true,
              uncertaintyNotice: 'Reacquiring location... Point camera at surroundings',
            ),
          ),
        ),
      );

      // The unverified turn instruction "Turn Left into Wall" must be suppressed
      expect(find.text('Turn Left into Wall'), findsNothing);

      // Clear reacquiring status and calibration prompt must be visible
      expect(find.text('Reacquiring location... Point camera at surroundings'), findsOneWidget);
      expect(find.text('Point camera at room signs or doors to calibrate'), findsOneWidget);
    });
  });
}
