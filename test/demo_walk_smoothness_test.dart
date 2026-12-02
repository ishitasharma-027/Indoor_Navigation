import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/nav_graph.dart';
import 'package:indoor_nav_slam/models/nav_route.dart';
import 'package:indoor_nav_slam/models/visual_slam_state.dart';
import 'package:indoor_nav_slam/services/slam_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Demo Walk Smoothness, Monotonicity & Checkpoint Transition Tests', () {
    late SlamService slam;

    setUp(() {
      slam = SlamService.instance;
      slam.stopDemoWalk();
    });

    tearDown(() {
      slam.stopDemoWalk();
    });

    NavRoute createMultiNodeRoute() {
      // Creates a route with 4 nodes forming an L-shaped corridor:
      // Node 0: (100, 100) -> Node 1: (200, 100) [Length 100, Heading 0 rad]
      // Node 1: (200, 100) -> Node 2: (200, 250) [Length 150, Heading pi/2 rad]
      // Node 2: (200, 250) -> Node 3: (350, 250) [Length 150, Heading 0 rad]
      final navNodes = [
        const NavNode(
          id: 'n0',
          name: 'Start Checkpoint',
          x: 100,
          y: 100,
          floorId: 'floor_0',
          type: NavNodeType.entrance,
        ),
        const NavNode(
          id: 'n1',
          name: 'Checkpoint 1',
          x: 200,
          y: 100,
          floorId: 'floor_0',
          type: NavNodeType.corridor,
        ),
        const NavNode(
          id: 'n2',
          name: 'Checkpoint 2',
          x: 200,
          y: 250,
          floorId: 'floor_0',
          type: NavNodeType.corridor,
        ),
        const NavNode(
          id: 'n3',
          name: 'Goal Checkpoint',
          x: 350,
          y: 250,
          floorId: 'floor_0',
          type: NavNodeType.room,
        ),
      ];

      return NavRoute(
        startFloorId: 'floor_0',
        destinationFloorId: 'floor_0',
        startDestinationName: 'Start Checkpoint',
        targetDestinationName: 'Goal Checkpoint',
        totalDistanceMeters: 40.0,
        estimatedTimeSeconds: 40.0,
        nodes: navNodes,
        steps: [
          RouteStep(
            stepIndex: 0,
            instruction: 'Walk straight',
            maneuver: ManeuverType.start,
            floorId: 'floor_0',
            fromNodeId: 'n0',
            toNodeId: 'n1',
            distanceMeters: 10.0,
            startNode: navNodes[0],
            endNode: navNodes[1],
          ),
          RouteStep(
            stepIndex: 1,
            instruction: 'Turn right',
            maneuver: ManeuverType.turnRight,
            floorId: 'floor_0',
            fromNodeId: 'n1',
            toNodeId: 'n2',
            distanceMeters: 15.0,
            startNode: navNodes[1],
            endNode: navNodes[2],
          ),
          RouteStep(
            stepIndex: 2,
            instruction: 'Turn left to destination',
            maneuver: ManeuverType.arrive,
            floorId: 'floor_0',
            fromNodeId: 'n2',
            toNodeId: 'n3',
            distanceMeters: 15.0,
            startNode: navNodes[2],
            endNode: navNodes[3],
          ),
        ],
      );
    }

    test('1. Initial demo pose and heading align with first route segment', () {
      final route = createMultiNodeRoute();
      slam.startDemoWalk(route, speedMultiplier: 1.0);

      expect(slam.isSimulationActive, isTrue);
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.simulation));

      final pose = slam.currentPose;
      expect(pose, isNotNull);
      expect(pose!.x, equals(100.0));
      expect(pose.y, equals(100.0));
      expect(pose.floorId, equals('floor_0'));
      // Initial heading points directly towards n1 (dx=100, dy=0 => 0 rad)
      expect(pose.headingRad, closeTo(0.0, 0.01));
    });

    test('2. Progress along segment is continuous and strictly forward', () async {
      final route = createMultiNodeRoute();
      slam.startDemoWalk(route, speedMultiplier: 2.0);

      final positions = <UserPose>[];
      slam.addListener(() {
        if (slam.currentPose != null) {
          positions.add(slam.currentPose!);
        }
      });

      // Let simulation run for 300ms (~9 ticks)
      await Future.delayed(const Duration(milliseconds: 300));
      slam.stopDemoWalk();

      expect(positions.length, greaterThan(3));

      // On segment 0 (x moves from 100 to 200, y stays 100):
      // Each recorded x position must be strictly greater than or equal to the previous x
      for (int i = 1; i < positions.length; i++) {
        final prev = positions[i - 1];
        final curr = positions[i];
        if (curr.x <= 200 && prev.x <= 200) {
          expect(curr.x, greaterThanOrEqualTo(prev.x),
              reason: 'Progress must be monotonic: x went from ${prev.x} to ${curr.x}');
          expect(curr.y, closeTo(100.0, 0.05),
              reason: 'Should stay on segment line y=100');
        }
      }
    });

    test('3. Checkpoint transition is monotonic: arrow NEVER snaps back to previous checkpoint', () async {
      final route = createMultiNodeRoute();
      // Use higher speed multiplier to cross checkpoint n1 (at x=200, y=100) into segment 1
      slam.startDemoWalk(route, speedMultiplier: 5.0);

      final poses = <UserPose>[];
      slam.addListener(() {
        if (slam.currentPose != null) {
          poses.add(slam.currentPose!);
        }
      });

      // Wait until it crosses n1 and enters segment 1 (y > 100)
      await Future.delayed(const Duration(milliseconds: 800));
      slam.stopDemoWalk();

      expect(poses.length, greaterThan(10));

      bool crossedN1 = false;
      for (int i = 1; i < poses.length; i++) {
        final p = poses[i];
        if (p.x >= 199.0 && p.y > 100.5) {
          crossedN1 = true;
        }

        // CRITICAL CHECK: After crossing checkpoint n1, y must never jump back to < 100.0,
        // and x must never snap back to the start node (x=100)
        if (crossedN1) {
          expect(p.x, greaterThanOrEqualTo(190.0),
              reason: 'Arrow must not snap back to start checkpoint x=100 after reaching n1');
          expect(p.y, greaterThanOrEqualTo(100.0),
              reason: 'Arrow must not snap back to y < 100 once on vertical segment');
        }
      }
      expect(crossedN1, isTrue, reason: 'Route should have crossed checkpoint 1 during demo walk');
    });

    test('4. Heading changes smoothly around corners without 360-degree spinning or jumping', () async {
      final route = createMultiNodeRoute();
      slam.startDemoWalk(route, speedMultiplier: 4.0);

      final headings = <double>[];
      slam.addListener(() {
        if (slam.currentPose != null) {
          headings.add(slam.currentPose!.headingRad);
        }
      });

      await Future.delayed(const Duration(milliseconds: 700));
      slam.stopDemoWalk();

      expect(headings.length, greaterThan(8));

      // Turning from 0 to pi/2 (90 deg turn at n1):
      // Delta heading per frame must be bounded (no sudden 180 or 360 degree snap)
      for (int i = 1; i < headings.length; i++) {
        var diff = (headings[i] - headings[i - 1]).abs();
        while (diff > math.pi) {
          diff -= 2 * math.pi;
        }
        expect(diff.abs(), lessThanOrEqualTo(0.6),
            reason: 'Heading turn per frame must be smooth and bounded, observed jump of $diff rad');
      }
    });

    test('5. Demo walk completes at exact destination node and stops automatically', () async {
      final route = createMultiNodeRoute();
      // Fast demo walk to completion
      slam.startDemoWalk(route, speedMultiplier: 12.0);

      // Total distance is 400 map units; at 12x (36 * 12 = 432 units/sec), takes ~1 second
      await Future.delayed(const Duration(milliseconds: 1400));

      expect(slam.isSimulationActive, isFalse);
      expect(slam.statusMessage, contains('Simulation complete'));

      final finalPose = slam.currentPose;
      expect(finalPose, isNotNull);
      // Destination is n3 at (350, 250)
      expect(finalPose!.x, closeTo(350.0, 0.5));
      expect(finalPose.y, closeTo(250.0, 0.5));
    });

    test('6. Stopping demo walk restores searching confidence level cleanly', () {
      final route = createMultiNodeRoute();
      slam.startDemoWalk(route, speedMultiplier: 1.0);
      expect(slam.isSimulationActive, isTrue);

      slam.stopDemoWalk();
      expect(slam.isSimulationActive, isFalse);
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.searching));
      expect(slam.statusMessage, contains('Simulation stopped'));
    });
  });
}
