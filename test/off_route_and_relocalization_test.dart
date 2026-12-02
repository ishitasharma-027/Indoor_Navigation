import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/visual_slam_state.dart';
import 'package:indoor_nav_slam/services/a_star_router.dart';
import 'package:indoor_nav_slam/services/building_repository.dart';
import 'package:indoor_nav_slam/services/slam_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Off-Route Detection & Real-Time Relocalization Tests', () {
    late BuildingRepository repo;
    late SlamService slam;
    late Building building;

    setUp(() {
      repo = BuildingRepository.instance;
      slam = SlamService.instance;
      building = repo.createFallbackBuilding();
    });

    test('1. Accurate distance calculation from user pose to planned route', () async {
      final graph = await repo.getNavGraph();
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_g_entrance',
        targetNodeId: 'node_g_comp_lab_inside',
      );

      // Pose directly at the entrance node (x: 350, y: 470)
      final onRoutePose = UserPose(
        x: 350.0,
        y: 470.0,
        floorId: 'floor_g',
        confidence: 0.9,
        timestamp: DateTime.now(),
      );
      final distOnRoute = SlamService.distanceToRoute(onRoutePose, route);
      expect(distOnRoute, lessThan(1.0));

      // Pose displaced 80 pixels east (off-path in auditorium corridor)
      final offRoutePose = UserPose(
        x: 430.0,
        y: 470.0,
        floorId: 'floor_g',
        confidence: 0.8,
        timestamp: DateTime.now(),
      );
      final distOffRoute = SlamService.distanceToRoute(offRoutePose, route);
      expect(distOffRoute, greaterThanOrEqualTo(79.0));
      expect(distOffRoute, greaterThan(55.0)); // Exceeds reroute threshold
    });

    test('2. Dynamic rerouting calculates valid redirected path from off-route position', () async {
      final graph = await repo.getNavGraph();

      // Original destination was Computer Lab
      final targetNodeId = 'node_g_comp_lab_inside';

      // Visitor wandered off into East Hallway near Auditorium
      final lostX = 450.0;
      final lostY = 340.0;
      final currentFloor = building.getFloorById('floor_g')!;

      // Find closest node to visitor's off-route coordinates
      RawNavNode closestNode = currentFloor.nodes.first;
      double minD = double.infinity;
      for (final n in currentFloor.nodes) {
        final d = math.sqrt(math.pow(lostX - n.x, 2) + math.pow(lostY - n.y, 2));
        if (d < minD) {
          minD = d;
          closestNode = n;
        }
      }

      expect(closestNode.id, equals('node_g_auditorium_door'));

      // Calculate rerouted path from closest node back to intended destination
      final reroutedPath = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: closestNode.id,
        targetNodeId: targetNodeId,
      );

      expect(reroutedPath, isNotNull);
      expect(reroutedPath.nodes.first.id, equals('node_g_auditorium_door'));
      expect(reroutedPath.nodes.last.id, equals('node_g_comp_lab_inside'));
      expect(reroutedPath.totalDistanceMeters, greaterThan(0));
    });

    test('3. Cross-floor camera landmark match correctly switches active floor and updates pose', () async {
      // Set initial user pose on Ground Floor at Staircase transition
      slam.setInitialPose(
        UserPose(
          x: 300.0,
          y: 155.0,
          floorId: 'floor_g',
          confidence: 0.8,
          timestamp: DateTime.now(),
        ),
      );
      expect(slam.currentPose?.floorId, equals('floor_g'));

      // Generate test camera frame corresponding to First Floor Staircase landmark (seed 202)
      final stairsFrame = BuildingRepository.createSampleLandmarkFrame(202);
      final allLandmarks = <VisualLandmark>[];
      for (final f in building.floors) {
        allLandmarks.addAll(f.landmarks);
      }

      final floorG = building.getFloorById('floor_g')!;
      await slam.processCameraFrame(
        frameBytes: stairsFrame,
        landmarksOnFloor: floorG.landmarks,
        activeFloorId: 'floor_g',
        allBuildingLandmarks: allLandmarks,
      );

      // Verify user was accurately relocalized to First Floor Staircase
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(slam.currentPose?.floorId, equals('floor_1'));
      expect(slam.lastConfirmedLandmark?.name, equals('First Floor Staircase Landing'));
      expect(slam.currentPose?.x, equals(300.0));
      expect(slam.currentPose?.y, equals(155.0));
    });

    test('4. Manual relocalizeWithLandmark and deviatePose methods function reliably', () {
      final lm = VisualLandmark(
        id: 'lm_test_robotics',
        name: 'Robotics Lab Notice Board',
        floorId: 'floor_g',
        x: 450.0,
        y: 180.0,
        facingAngleDeg: 270.0,
        category: 'door',
      );

      bool notified = false;
      slam.addListener(() => notified = true);

      slam.relocalizeWithLandmark(lm, confidence: 0.98);
      expect(notified, isTrue);
      expect(slam.currentPose?.x, equals(450.0));
      expect(slam.currentPose?.y, equals(180.0));
      expect(slam.currentPose?.floorId, equals('floor_g'));
      expect(slam.confidenceLevel.isConfirmed, isTrue);

      // Test deviation (wrong turn simulation)
      slam.deviatePose(50.0, -20.0);
      expect(slam.currentPose?.x, equals(500.0));
      expect(slam.currentPose?.y, equals(160.0));
    });
  });
}

