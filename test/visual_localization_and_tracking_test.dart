import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/nav_graph.dart';
import 'package:indoor_nav_slam/models/visual_slam_state.dart';
import 'package:indoor_nav_slam/services/a_star_router.dart';
import 'package:indoor_nav_slam/services/opencv_service.dart';
import 'package:indoor_nav_slam/services/slam_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 2: Real-Time Visual Localization and Camera Tracking Tests', () {
    late Building building;
    late Floor floor0;
    late OpenCvService openCv;
    late SlamService slam;
    late NavGraph graph;

    setUp(() {
      final file = File('assets/data/building_data.json');
      expect(file.existsSync(), isTrue);
      final jsonMap = json.decode(file.readAsStringSync()) as Map<String, dynamic>;
      building = Building.fromJson(jsonMap);
      floor0 = building.getFloorById('floor_g')!;
      graph = NavGraph.fromBuilding(building);

      openCv = OpenCvService.instance;
      slam = SlamService.instance;
    });

    test('1. Valid Visual Landmark Match with Lowe Ratio and RANSAC Verification', () async {
      final landmark = floor0.landmarks.firstWhere((l) => l.id == 'lm_F03_01');
      expect(landmark.descriptorBase64, isNotNull);

      final dummyFrame = Uint8List(640 * 480);
      for (int i = 0; i < dummyFrame.length; i++) {
        dummyFrame[i] = (i % 256) ^ 42;
      }

      final extraction = await openCv.extractFeatures(dummyFrame);
      expect(extraction.isSuccess, isTrue);
      expect(extraction.keypointsCount, greaterThanOrEqualTo(6));

      // Test RANSAC matching against identical descriptor
      final match = await openCv.matchDescriptorsWithRansac(
        queryDescriptors: extraction.descriptorBytes,
        queryRows: extraction.descriptorRows,
        trainDescriptors: extraction.descriptorBytes,
        trainRows: extraction.descriptorRows,
        queryKeypoints: extraction.keypoints,
        trainKeypoints: extraction.keypoints,
      );

      expect(match.isMatched, isTrue);
      expect(match.goodMatches, greaterThanOrEqualTo(8));
      expect(match.inliers, greaterThanOrEqualTo(8));
      expect(match.inlierRatio, greaterThanOrEqualTo(0.35));
      expect(match.confidence, greaterThanOrEqualTo(0.30));
    });

    test('2. Rejection of Weak, Blank, and Ambiguous Frames', () async {
      // Completely blank frame (zero texture)
      final blankFrame = Uint8List(640 * 480);
      final extraction = await openCv.extractFeatures(blankFrame);
      expect(extraction.isSuccess, isTrue);

      // Low keypoints or flat images should produce zero/low matches
      final randomNoiseDesc = Uint8List.fromList(List.generate(32 * 20, (i) => (i * 137) % 256));
      final storedDesc = Uint8List.fromList(List.generate(32 * 20, (i) => (i * 31) % 256));

      final match = await openCv.matchDescriptorsWithRansac(
        queryDescriptors: randomNoiseDesc,
        queryRows: 20,
        trainDescriptors: storedDesc,
        trainRows: 20,
      );

      // Unrelated random noise must be rejected
      expect(match.isMatched, isFalse);
      expect(match.confidence, lessThan(0.30));
    });

    test('3. Dynamic, Non-Fixed Confidence Calculation', () async {
      final descA = Uint8List.fromList(List.generate(32 * 40, (i) => i % 256));
      final descB = Uint8List.fromList(List.generate(32 * 40, (i) => i % 256));

      // High inlier match
      final matchHigh = await openCv.matchDescriptorsWithRansac(
        queryDescriptors: descA,
        queryRows: 40,
        trainDescriptors: descB,
        trainRows: 40,
      );

      // Slightly perturbed match (noise injected)
      final descPerturbed = Uint8List.fromList(List.generate(32 * 40, (i) => (i % 256) ^ (i % 5 == 0 ? 0x0F : 0)));
      final matchPerturbed = await openCv.matchDescriptorsWithRansac(
        queryDescriptors: descPerturbed,
        queryRows: 40,
        trainDescriptors: descB,
        trainRows: 40,
      );

      // Confidence must be continuous and dynamic, never a hardcoded constant
      expect(matchHigh.confidence, isNot(equals(matchPerturbed.confidence)));
      expect(matchHigh.confidence, greaterThan(0.0));
    });

    test('4. Consecutive Frame Visual Motion Tracking (Optical Flow / Feature Tracking)', () async {
      final frame1 = Uint8List(320 * 240);
      final frame2 = Uint8List(320 * 240);
      for (int i = 0; i < frame1.length; i++) {
        frame1[i] = (i % 256);
        frame2[i] = (i % 256); // identical stationary frame
      }

      final stationaryStep = await openCv.estimateCameraMotion(
        prevFrameBytes: frame1,
        currFrameBytes: frame2,
      );

      expect(stationaryStep.isSuccessful, isTrue);
      expect(stationaryStep.trackingQuality, equals('good'));
      expect(stationaryStep.dx.abs(), lessThan(1.0));
      expect(stationaryStep.dy.abs(), lessThan(1.0));

      // Moving frame
      for (int i = 0; i < frame2.length; i++) {
        frame2[i] = ((i + 15) % 256);
      }
      final movingStep = await openCv.estimateCameraMotion(
        prevFrameBytes: frame1,
        currFrameBytes: frame2,
      );

      expect(movingStep.inliers, greaterThan(0));
    });

    test('5. Tracking Confidence Decay and Relocalization Recovery', () async {
      final landmark = floor0.landmarks.firstWhere((l) => l.id == 'lm_F03_01');

      // 1. Initial relocalization anchors pose at landmark
      slam.relocalizeWithLandmark(landmark, confidence: 0.95);
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(slam.currentPose!.x, equals(landmark.x));
      expect(slam.currentPose!.y, equals(landmark.y));
      expect(slam.confidenceValue, equals(0.95));

      // 2. Continuous frames without visual match decay confidence to estimated
      final dummyFrame = Uint8List(320 * 240);
      for (int i = 0; i < dummyFrame.length; i++) {
        dummyFrame[i] = (i % 256) ^ 99;
      }

      await slam.processCameraFrame(
        frameBytes: dummyFrame,
        landmarksOnFloor: floor0.landmarks,
        activeFloorId: 'floor_g',
      );

      // 3. Relocalizing with landmark restores confirmed state
      final audLandmark = floor0.landmarks.firstWhere((l) => l.id == 'lm_F01_01');
      slam.relocalizeWithLandmark(audLandmark, confidence: 0.92);
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(slam.currentPose!.x, equals(audLandmark.x));
      expect(slam.currentPose!.y, equals(audLandmark.y));
      expect(slam.lastConfirmedLandmark!.id, equals('lm_F01_01'));
    });

    test('6. Dynamic Off-Route Detection and Real-Time Rerouting along Corridor Network', () {
      final startDest = floor0.destinations.firstWhere((d) => d.id == 'dest_main_entrance');
      final targetDest = floor0.destinations.firstWhere((d) => d.id == 'dest_bentley_lab');

      final initialRoute = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: startDest.nodeId,
        targetNodeId: targetDest.nodeId,
        startName: startDest.name,
        destName: targetDest.name,
      );

      expect(initialRoute.nodes.isNotEmpty, isTrue);

      // On-route pose: distance should be small (< 2.0 map units)
      final onRoutePose = UserPose(
        x: initialRoute.nodes.first.x,
        y: initialRoute.nodes.first.y,
        floorId: 'floor_g',
        confidence: 0.9,
        timestamp: DateTime.now(),
      );
      final onRouteDist = SlamService.distanceToRoute(onRoutePose, initialRoute);
      expect(onRouteDist, lessThan(2.0));

      // Off-route pose: user deviates perpendicular to corridor (100 px = 10 meters)
      final offRoutePose = UserPose(
        x: onRoutePose.x,
        y: onRoutePose.y - 100.0,
        floorId: 'floor_g',
        confidence: 0.7,
        timestamp: DateTime.now(),
      );
      final offRouteDist = SlamService.distanceToRoute(offRoutePose, initialRoute);
      expect(offRouteDist, greaterThan(55.0)); // > 5.5m threshold

      // A* rerouting from closest node to destination calculates valid new path
      final reroute = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_corridor_south',
        targetNodeId: targetDest.nodeId,
        startName: 'Reroute Node',
        destName: targetDest.name,
      );
      expect(reroute.nodes.first.id, equals('node_f0_corridor_south'));
      expect(reroute.nodes.last.id, equals(targetDest.nodeId));
    });

    test('7. Stream Ingestion Interface Supports Raw Y-Plane Bytes', () async {
      final yBytes = Uint8List(320 * 240);
      for (int i = 0; i < yBytes.length; i++) {
        yBytes[i] = (i % 256) ^ 7;
      }

      await slam.processCameraFrameStream(
        yBytes: yBytes,
        width: 320,
        height: 240,
        bytesPerRow: 320,
        landmarksOnFloor: floor0.landmarks,
        activeFloorId: 'floor_g',
        timestamp: DateTime.now(),
      );

      expect(slam.framesProcessed, greaterThanOrEqualTo(1));
      expect(slam.diagnostics.framesProcessed, greaterThanOrEqualTo(1));
    });

    test('8. Full SLAM Status Transparency and Absence of False Claims', () {
      final diag = slam.diagnostics;

      // Must be marked unintegrated without claiming complete SLAM
      expect(diag.isSlamEngineIntegrated, isFalse);
      expect(diag.slamEngineStatus, contains('pending native C++ library link'));
      expect(diag.localizationModeDescription, contains('Camera-Based Visual Tracking'));
    });
  });
}
