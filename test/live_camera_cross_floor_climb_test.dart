import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/nav_graph.dart';
import 'package:indoor_nav_slam/models/visual_slam_state.dart';
import 'package:indoor_nav_slam/services/a_star_router.dart';
import 'package:indoor_nav_slam/services/building_repository.dart';
import 'package:indoor_nav_slam/services/slam_service.dart';
import 'package:indoor_nav_slam/ui/screens/user/user_navigation_screen.dart';
import 'package:indoor_nav_slam/ui/theme/app_theme.dart';

/// Helper to build a tagged frame payload recognized by the test OpenCV channel mock.
Uint8List _taggedFrame(int sceneId, {int size = 128}) {
  final bytes = Uint8List(size);
  bytes[0] = 0xAA;
  bytes[1] = sceneId & 0xFF;
  for (int i = 2; i < size; i++) {
    bytes[i] = (sceneId * 31 + i) & 0xFF;
  }
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const openCvChannel = MethodChannel('com.indoor.nav/opencv_slam');

  late Building building;
  late NavGraph graph;
  late SlamService slam;

  // Map landmark ID -> first 32-byte descriptor header from building_data.json
  final Map<String, Uint8List> landmarkSigById = {};
  // Mock routing table: sceneId -> list of landmark IDs that visually match that scene
  final Map<int, List<String>> sceneMatches = {};
  final Set<int> blurredScenes = {};

  Uint8List? sigForLandmark(VisualLandmark lm) {
    if (lm.descriptorBase64 == null || lm.descriptorBase64!.isEmpty) return null;
    final raw = base64Decode(lm.descriptorBase64!);
    if (raw.length < 32) return null;
    return Uint8List.fromList(raw.sublist(0, 32));
  }

  setUpAll(() async {
    building = await BuildingRepository.instance.loadBuilding();
    graph = await BuildingRepository.instance.getNavGraph();
    for (final f in building.floors) {
      for (final lm in f.landmarks) {
        final sig = sigForLandmark(lm);
        if (sig != null) {
          landmarkSigById[lm.id] = sig;
        }
      }
    }

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(openCvChannel, (MethodCall call) async {
      switch (call.method) {
        case 'isOpenCvAvailable':
          return true;

        case 'extractFeatures':
          final args = call.arguments as Map<dynamic, dynamic>;
          final imageBytes = args['imageBytes'] as Uint8List;
          final isTagged = imageBytes.length >= 2 && imageBytes[0] == 0xAA;
          final sceneId = isTagged ? imageBytes[1] : -1;
          final isBlurred = blurredScenes.contains(sceneId);

          if (isBlurred) {
            return <String, dynamic>{
              'keypointsCount': 4,
              'sampleKeypoints': <Map<String, dynamic>>[],
              'descriptorRows': 4,
              'descriptorCols': 32,
              'descriptorBytes': Uint8List(4 * 32),
              'isBlurred': true,
              'blurScore': 7.5,
              'meanBrightness': 92.0,
            };
          }

          final matchedIds = sceneMatches[sceneId] ?? const <String>[];
          const rows = 40;
          final desc = Uint8List(rows * 32);
          // Encode all matched landmark signatures across initial rows so RANSAC matcher checks them
          for (int i = 0; i < rows; i++) {
            final src = i < matchedIds.length ? landmarkSigById[matchedIds[i]] : null;
            for (int c = 0; c < 32; c++) {
              desc[i * 32 + c] = src != null ? src[c] : ((sceneId + i + c) & 0xFF);
            }
          }
          final kps = List.generate(
            rows,
            (i) => <String, dynamic>{
              'x': 80.0 + (i % 10) * 40.0,
              'y': 100.0 + (i ~/ 10) * 60.0,
              'size': 12.0,
              'angle': 0.0,
              'response': 1.0,
            },
          );
          return <String, dynamic>{
            'keypointsCount': rows,
            'sampleKeypoints': kps,
            'descriptorRows': rows,
            'descriptorCols': 32,
            'descriptorBytes': desc,
            'isBlurred': false,
            'blurScore': 140.0,
            'meanBrightness': 125.0,
          };

        case 'matchDescriptorsWithRansac':
          final args = call.arguments as Map<dynamic, dynamic>;
          final qDesc = args['queryDescriptors'] as Uint8List;
          final tDesc = args['trainDescriptors'] as Uint8List;
          final qRows = args['queryRows'] as int;

          bool matched = false;
          if (tDesc.length >= 32) {
            final checkRows = math.min(qRows, 8);
            for (int r = 0; r < checkRows; r++) {
              final qStart = r * 32;
              if (qStart + 32 > qDesc.length) break;
              bool rowMatches = true;
              for (int c = 0; c < 32; c++) {
                if (qDesc[qStart + c] != tDesc[c]) {
                  rowMatches = false;
                  break;
                }
              }
              if (rowMatches) {
                matched = true;
                break;
              }
            }
          }
          return <String, dynamic>{
            'goodMatches': matched ? 42 : 2,
            'totalMatches': matched ? 50 : 12,
            'inliers': matched ? 34 : 0,
            'inlierRatio': matched ? 0.81 : 0.0,
            'confidence': matched ? 0.88 : 0.05,
            'isMatched': matched,
            'meanReprojectionError': matched ? 1.1 : 999.0,
          };

        case 'estimateCameraMotion':
          final args = call.arguments as Map<dynamic, dynamic>;
          final curr = args['currFrameBytes'] as Uint8List;
          final sceneId = (curr.length >= 2 && curr[0] == 0xAA) ? curr[1] : -1;
          final isBlurred = blurredScenes.contains(sceneId);
          return <String, dynamic>{
            'dx': isBlurred ? 0.0 : 14.0,
            'dy': isBlurred ? 0.0 : -180.0, // simulate strong stair vertical bounce when climbing
            'dTheta': 0.02,
            'scale': 1.0,
            'inliers': isBlurred ? 0 : 18,
            'trackingState': isBlurred ? 'blurred' : 'good',
            'isBlurred': isBlurred,
            'blurScore': isBlurred ? 8.0 : 130.0,
          };

        default:
          return null;
      }
    });
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(openCvChannel, null);
  });

  setUp(() {
    slam = SlamService.instance;
    slam.clearNavigationState(notify: false);
    sceneMatches.clear();
    blurredScenes.clear();
  });

  tearDown(() {
    slam.clearNavigationState(notify: false);
  });

  List<VisualLandmark> verifiedLandmarks({String? floorId}) {
    final result = <VisualLandmark>[];
    for (final f in building.floors) {
      if (f.isDraft) continue;
      if (floorId != null && f.id != floorId) continue;
      result.addAll(f.landmarks.where((l) => !l.isDraft));
    }
    return result;
  }

  group('Live Camera Cross-Floor Navigation During Physical Stair Climb', () {
    test('1. Floor 0 -> Floor 1 climb transitions explicitly through all 5 stair states without flipping from staircase match alone', () async {
      final allVerified = verifiedLandmarks();
      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_aud_entrance',
        targetNodeId: 'node_f1_apple_lab_door',
        startName: 'Auditorium-side Entrance',
        destName: 'Apple Lab',
      );
      expect(route.crossesFloors, isTrue);

      final stairStep = route.steps.firstWhere((s) => s.isFloorTransition);
      expect(stairStep.startNode.id, equals('node_f0_aud_stairs'));
      expect(stairStep.endNode.id, equals('node_f1_stairs_downstairs'));

      // Phase 1: Approaching the verified staircase on Floor 0
      final landingApproachNode = route.nodes.firstWhere(
        (n) => n.floorId == 'floor_g' && n.id == 'node_f0_aud_stairs_landing',
      );
      slam.setInitialPose(
        UserPose(
          x: landingApproachNode.x,
          y: landingApproachNode.y,
          floorId: 'floor_g',
          confidence: 0.9,
          timestamp: DateTime.now(),
        ),
        notify: false,
      );
      final approachStep = route.steps.firstWhere((s) => s.toNodeId == 'node_f0_aud_stairs');
      slam.updateCrossFloorStairContext(
        route: route,
        currentStep: approachStep,
        activeFloorId: 'floor_g',
        notify: false,
      );
      expect(slam.stairTransitionPhase, equals(StairTransitionPhase.approachingStaircase));

      // Phase 2: Camera confirms origin staircase entrance -> Entering / Climbing Stairs
      sceneMatches[1] = ['lm_F04_03'];
      await slam.processCameraFrame(
        frameBytes: _taggedFrame(1),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
        allBuildingLandmarks: allVerified,
        expectedTransitionTargetFloorId: 'floor_1',
        isAtRouteStaircaseStep: true,
      );
      expect(slam.stairTransitionPhase, equals(StairTransitionPhase.climbingStairs));
      expect(slam.currentPose?.floorId, equals('floor_g'));
      final lockedX = slam.currentPose!.x;
      final lockedY = slam.currentPose!.y;

      // Motion blur / stair vertical bounce during climb: must NOT invent 2D corridor movement or flip floor
      blurredScenes.add(2);
      await Future.delayed(const Duration(milliseconds: 650));
      await slam.processCameraFrame(
        frameBytes: _taggedFrame(2),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
        allBuildingLandmarks: allVerified,
        expectedTransitionTargetFloorId: 'floor_1',
        isAtRouteStaircaseStep: true,
      );
      expect(slam.currentPose?.x, equals(lockedX));
      expect(slam.currentPose?.y, equals(lockedY));
      expect(slam.currentPose?.floorId, equals('floor_g'));

      // Even non-blurred VO bounce on stairs must NOT fabricate planar corridor coordinates
      sceneMatches[3] = const [];
      await slam.processCameraFrame(
        frameBytes: _taggedFrame(3),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
        allBuildingLandmarks: allVerified,
        expectedTransitionTargetFloorId: 'floor_1',
        isAtRouteStaircaseStep: true,
      );
      expect(slam.currentPose?.x, equals(lockedX));
      expect(slam.currentPose?.y, equals(lockedY));
      expect(slam.confidenceLevel, isNot(equals(LocalizationConfidenceLevel.confirmed)));

      // Phase 3: Destination staircase image matches ALONE (lm_U03_01) -> reachedLanding, NOT committed floor flip!
      sceneMatches[4] = ['lm_U03_01'];
      await Future.delayed(const Duration(milliseconds: 650));
      await slam.processCameraFrame(
        frameBytes: _taggedFrame(4),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
        allBuildingLandmarks: allVerified,
        expectedTransitionTargetFloorId: 'floor_1',
        isAtRouteStaircaseStep: true,
      );
      expect(slam.stairTransitionPhase, equals(StairTransitionPhase.reachedLanding));
      expect(slam.currentPose?.floorId, equals('floor_g'));
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.searching));
      expect(slam.pendingLandingStairLandmark?.id, equals('lm_U03_01'));

      // Overlapping Floor 0 + Floor 1 stairwell images ALSO never silently flip floors
      sceneMatches[5] = ['lm_F04_05', 'lm_U03_01'];
      await Future.delayed(const Duration(milliseconds: 650));
      await slam.processCameraFrame(
        frameBytes: _taggedFrame(5),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
        allBuildingLandmarks: allVerified,
        expectedTransitionTargetFloorId: 'floor_1',
        isAtRouteStaircaseStep: true,
      );
      expect(slam.currentPose?.floorId, equals('floor_g'));
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.searching));

      // Phase 4 & 5: Verified non-staircase Floor 1 landmark (T&P Cell lm_U01_08) confirms Floor 1 & resumes guidance!
      sceneMatches[6] = ['lm_U01_08'];
      await Future.delayed(const Duration(milliseconds: 650));
      await slam.processCameraFrame(
        frameBytes: _taggedFrame(6),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
        allBuildingLandmarks: allVerified,
        expectedTransitionTargetFloorId: 'floor_1',
        isAtRouteStaircaseStep: true,
      );
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(slam.currentPose?.floorId, equals('floor_1'));
      expect(slam.lastConfirmedLandmark?.id, equals('lm_U01_08'));
      expect(slam.stairTransitionPhase, equals(StairTransitionPhase.resumingGuidance));
    });

    test('2. Reverse Climb (Floor 1 -> Floor 0): Downstairs to Auditorium Staircase recovers cleanly onto Floor 0 corridor', () async {
      final allVerified = verifiedLandmarks();
      final f1Landmarks = verifiedLandmarks(floorId: 'floor_1');
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f1_apple_lab_door',
        targetNodeId: 'node_f0_bentley_lab_inside',
        startName: 'Apple Lab',
        destName: 'Bentley Lab',
      );
      expect(route.crossesFloors, isTrue);
      final stairStep = route.steps.firstWhere((s) => s.isFloorTransition);
      expect(stairStep.startNode.id, equals('node_f1_stairs_downstairs'));
      expect(stairStep.endNode.id, equals('node_f0_aud_stairs'));

      // Start approaching Downstairs on Floor 1
      slam.setInitialPose(
        UserPose(
          x: 275.0,
          y: 550.0,
          floorId: 'floor_1',
          confidence: 0.9,
          timestamp: DateTime.now(),
        ),
        notify: false,
      );
      slam.updateCrossFloorStairContext(
        route: route,
        currentStep: stairStep,
        activeFloorId: 'floor_1',
        notify: false,
      );
      expect(slam.stairTransitionPhase, equals(StairTransitionPhase.climbingStairs));

      // Floor 0 staircase image matches alone during descent -> stays Floor 1 in reachedLanding until corridor sign confirms
      sceneMatches[10] = ['lm_F04_05'];
      await slam.processCameraFrame(
        frameBytes: _taggedFrame(10),
        landmarksOnFloor: f1Landmarks,
        activeFloorId: 'floor_1',
        allBuildingLandmarks: allVerified,
        expectedTransitionTargetFloorId: 'floor_g',
        isAtRouteStaircaseStep: true,
      );
      expect(slam.stairTransitionPhase, equals(StairTransitionPhase.reachedLanding));
      expect(slam.currentPose?.floorId, equals('floor_1'));

      // Exit stairs onto Floor 0 and camera recognizes Adjoining Corridor (lm_F05_03) -> confirms Floor 0!
      sceneMatches[11] = ['lm_F05_03'];
      await Future.delayed(const Duration(milliseconds: 650));
      await slam.processCameraFrame(
        frameBytes: _taggedFrame(11),
        landmarksOnFloor: f1Landmarks,
        activeFloorId: 'floor_1',
        allBuildingLandmarks: allVerified,
        expectedTransitionTargetFloorId: 'floor_g',
        isAtRouteStaircaseStep: true,
      );
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(slam.currentPose?.floorId, equals('floor_g'));
      expect(slam.lastConfirmedLandmark?.id, equals('lm_F05_03'));
      expect(slam.stairTransitionPhase, equals(StairTransitionPhase.resumingGuidance));
    });

    test('3. Prolonged motion blur / feature loss transitions cleanly to Relocalizing (lost) without fabricated pose', () async {
      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_aud_entrance',
        targetNodeId: 'node_f1_tp_cell_door',
        startName: 'Auditorium-side Entrance',
        destName: 'T&P Cell',
      );
      final stairStep = route.steps.firstWhere((s) => s.isFloorTransition);
      final stairLm = f0Landmarks.firstWhere((l) => l.id == 'lm_F04_03');
      slam.relocalizeWithLandmark(stairLm);
      slam.updateCrossFloorStairContext(
        route: route,
        currentStep: stairStep,
        activeFloorId: 'floor_g',
      );
      final startX = slam.currentPose!.x;
      final startY = slam.currentPose!.y;

      // Feed consecutive blurred frames while climbing
      blurredScenes.add(20);
      for (int i = 0; i < 4; i++) {
        await Future.delayed(const Duration(milliseconds: 50));
        await slam.processCameraFrame(
          frameBytes: _taggedFrame(20),
          landmarksOnFloor: f0Landmarks,
          activeFloorId: 'floor_g',
          allBuildingLandmarks: verifiedLandmarks(),
          expectedTransitionTargetFloorId: 'floor_1',
          isAtRouteStaircaseStep: true,
        );
      }

      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.lost));
      expect(slam.statusMessage.toLowerCase(), contains('relocalizing'));
      expect(slam.currentPose?.x, equals(startX));
      expect(slam.currentPose?.y, equals(startY));
      expect(slam.currentPose?.floorId, equals('floor_g'));
    });

    testWidgets('4. UserNavigationScreen pauses turn guidance on stairs/lost tracking and recovers via cross-floor landmark sheet', (tester) async {
      final startDest = building.getDestinationById('dest_aud_entrance')!;
      final targetDest = building.getDestinationById('dest_f1_apple_lab')!;
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: startDest.nodeId,
        targetNodeId: targetDest.nodeId,
        startName: startDest.name,
        destName: targetDest.name,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: UserNavigationScreen(
            building: building,
            initialFloorId: 'floor_g',
            route: route,
            startDestination: startDest,
            targetDestination: targetDest,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Arrive at Auditorium-side Staircase landmark -> pauses guidance & suppresses directional arrow
      final audStairLm = verifiedLandmarks(floorId: 'floor_g')
          .firstWhere((l) => l.id == 'lm_F04_03');
      slam.relocalizeWithLandmark(audStairLm);
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.text('Floor Transition — Action Required'), findsOneWidget);
      expect(find.text('SEARCH'), findsOneWidget);
      expect(find.text('Recover via Landmark'), findsOneWidget);

      // Tap Recover via Landmark -> sheet must offer Floor 1 landmarks (like Corridor Steps / T&P Cell)
      await tester.tap(find.text('Recover via Landmark'));
      await tester.pumpAndSettle();

      expect(find.textContaining('T&P Cell Entrance Door & Corridor'), findsOneWidget);

      // Match T&P Cell -> confirms Floor 1, enters resumingGuidance, and resumes EN ROUTE turn guidance
      await tester.tap(find.text('Match').at(1)); // non-staircase Floor 1 corridor/office landmark
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.currentPose?.floorId, equals('floor_1'));
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(find.text('EN ROUTE'), findsOneWidget);

      // Explicitly verify Reception-side Staircase remains disabled from cross-floor connections
      expect(
        building.interFloorConnections.any(
          (c) => c.fromNodeId == 'node_f0_rec_stairs' || c.toNodeId == 'node_f0_rec_stairs',
        ),
        isFalse,
      );
    });

    testWidgets('5. Persistent stairwell match failure surfaces manual fallback only after 3+ checks, handles cancel, unverified stairs & wrong direction', (tester) async {
      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      final allVerified = verifiedLandmarks();
      final startDest = building.getDestinationById('dest_aud_entrance')!;
      final targetDest = building.getDestinationById('dest_f1_apple_lab')!;
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: startDest.nodeId,
        targetNodeId: targetDest.nodeId,
        startName: startDest.name,
        destName: targetDest.name,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: UserNavigationScreen(
            building: building,
            initialFloorId: 'floor_g',
            route: route,
            startDestination: startDest,
            targetDestination: targetDest,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Establish reliable pose on Auditorium-side Staircase on Floor 0
      final audStairLm = f0Landmarks.firstWhere((l) => l.id == 'lm_F04_03');
      slam.relocalizeWithLandmark(audStairLm);
      await tester.pump(const Duration(milliseconds: 120));
      final retainedX = slam.currentPose!.x;
      final retainedY = slam.currentPose!.y;

      // 1-2 brief unmatched checks must NOT trigger the manual stair fallback prompt
      sceneMatches[50] = const [];
      await tester.runAsync(() async {
        for (int i = 0; i < 2; i++) {
          await Future.delayed(const Duration(milliseconds: 900));
          await slam.processCameraFrame(
            frameBytes: _taggedFrame(50),
            landmarksOnFloor: f0Landmarks,
            activeFloorId: 'floor_g',
            allBuildingLandmarks: allVerified,
            expectedTransitionTargetFloorId: 'floor_1',
            isAtRouteStaircaseStep: true,
          );
        }
      });
      await tester.pump(const Duration(milliseconds: 120));
      expect(slam.consecutiveStairUnmatchedChecks, equals(2));
      expect(find.text('Having trouble locating you?'), findsNothing);
      expect(find.text('Use stair transition'), findsNothing);

      // 3rd consecutive unmatched check in stairwell triggers fallback while retaining origin pose
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 900));
        await slam.processCameraFrame(
          frameBytes: _taggedFrame(50),
          landmarksOnFloor: f0Landmarks,
          activeFloorId: 'floor_g',
          allBuildingLandmarks: allVerified,
          expectedTransitionTargetFloorId: 'floor_1',
          isAtRouteStaircaseStep: true,
        );
      });
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.isPersistentStairMatchFailure, isTrue);
      expect(slam.currentPose?.floorId, equals('floor_g'));
      expect(slam.currentPose?.x, equals(retainedX));
      expect(slam.currentPose?.y, equals(retainedY));
      expect(find.text('Having trouble locating you?'), findsWidgets);
      expect(find.text('Use stair transition'), findsWidgets);

      // Tap "Use stair transition" -> check unverified stair is disabled & Cancel changes nothing
      await tester.tap(find.text('Use stair transition').first);
      await tester.pumpAndSettle();

      expect(find.text('Manual Floor Transition'), findsOneWidget);
      expect(find.text('Auditorium-side Staircase'), findsOneWidget);
      expect(find.text('Reception-side / Left Wing Staircase'), findsOneWidget);
      expect(find.text('DISABLED'), findsOneWidget);

      // Tapping unverified Reception-side stair shows refusal note without switching
      await tester.tap(find.text('Reception-side / Left Wing Staircase'));
      await tester.pumpAndSettle();
      expect(find.textContaining('unverified and disabled'), findsOneWidget);

      // Tapping wrong direction (Going Down from Floor 0) shows validation warning and blocks Confirm
      await tester.tap(find.text('Going Down (to Floor 0)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Already on Floor 0'), findsOneWidget);

      // Tap Confirm while disabled -> modal stays open, zero state changes
      await tester.tap(find.text('Confirm Transition'));
      await tester.pumpAndSettle();
      expect(find.text('Manual Floor Transition'), findsOneWidget);

      // Cancel closes cleanly without mutating pose or floor
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(slam.isManualFloorTransition, isFalse);
      expect(slam.currentPose?.floorId, equals('floor_g'));
    });

    testWidgets('6. Confirming manual Up transition switches to Floor 1 from Downstairs node, keeps honest unavailable status, and resumes on real landmark', (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      final f1Landmarks = verifiedLandmarks(floorId: 'floor_1');
      final allVerified = verifiedLandmarks();
      final startDest = building.getDestinationById('dest_aud_entrance')!;
      final targetDest = building.getDestinationById('dest_f1_apple_lab')!;
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: startDest.nodeId,
        targetNodeId: targetDest.nodeId,
        startName: startDest.name,
        destName: targetDest.name,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: UserNavigationScreen(
            building: building,
            initialFloorId: 'floor_g',
            route: route,
            startDestination: startDest,
            targetDestination: targetDest,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final audStairLm = f0Landmarks.firstWhere((l) => l.id == 'lm_F04_03');
      slam.relocalizeWithLandmark(audStairLm);
      await tester.pump(const Duration(milliseconds: 120));

      // Trigger persistent stair failure (3 unmatched checks)
      sceneMatches[60] = const [];
      await tester.runAsync(() async {
        for (int i = 0; i < 3; i++) {
          await Future.delayed(const Duration(milliseconds: 900));
          await slam.processCameraFrame(
            frameBytes: _taggedFrame(60),
            landmarksOnFloor: f0Landmarks,
            activeFloorId: 'floor_g',
            allBuildingLandmarks: allVerified,
            expectedTransitionTargetFloorId: 'floor_1',
            isAtRouteStaircaseStep: true,
          );
        }
      });
      await tester.pump(const Duration(milliseconds: 120));

      await tester.tap(find.text('Use stair transition').first);
      await tester.pumpAndSettle();

      // Default direction Going Up -> confirm transition
      expect(find.textContaining('Destination Floor: Floor 1'), findsOneWidget);
      await tester.tap(find.text('Confirm Transition'));
      await tester.pumpAndSettle();

      expect(slam.isManualFloorTransition, isTrue);
      expect(slam.isSimulationActive, isFalse);
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.unavailable));
      expect(slam.currentPose?.floorId, equals('floor_1'));
      expect(slam.manualTransitionLandingNode?.id, equals('node_f1_stairs_downstairs'));
      expect(find.text('MANUAL FLOOR TRANSITION'), findsOneWidget);
      expect(find.text('Camera position unavailable—manual transition active'), findsWidgets);
      expect(find.text('Retry Localization'), findsWidgets);
      expect(find.text('Return to Map'), findsOneWidget);

      // Even if destination-floor frames still fail OR match only staircase photo (lm_U03_01),
      // manual state stays honest and does NOT falsely confirm position.
      sceneMatches[61] = const [];
      sceneMatches[62] = ['lm_U03_01'];
      await tester.runAsync(() async {
        for (int i = 0; i < 3; i++) {
          await Future.delayed(const Duration(milliseconds: 450));
          await slam.processCameraFrame(
            frameBytes: _taggedFrame(61),
            landmarksOnFloor: f1Landmarks,
            activeFloorId: 'floor_1',
            allBuildingLandmarks: allVerified,
          );
        }
        await Future.delayed(const Duration(milliseconds: 450));
        await slam.processCameraFrame(
          frameBytes: _taggedFrame(62),
          landmarksOnFloor: f1Landmarks,
          activeFloorId: 'floor_1',
          allBuildingLandmarks: allVerified,
        );
      });
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.isManualFloorTransition, isTrue);
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.unavailable));
      expect(find.text('MANUAL FLOOR TRANSITION'), findsOneWidget);

      // Test Return to Map button keeps manual state visible in map mode, then return & Retry Localization
      await tester.ensureVisible(find.text('Return to Map'));
      await tester.tap(find.text('Return to Map'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('MANUAL FLOOR TRANSITION'), findsOneWidget);
      expect(find.text('Retry Localization'), findsWidgets);

      // Tap Retry Localization and feed a real non-stair Floor 1 landmark (T&P Cell lm_U01_08) -> confirms!
      await tester.tap(find.text('Retry Localization').first);
      await tester.pump();
      sceneMatches[63] = ['lm_U01_08'];
      await tester.runAsync(() async {
        await slam.processCameraFrame(
          frameBytes: _taggedFrame(63),
          landmarksOnFloor: f1Landmarks,
          activeFloorId: 'floor_1',
          allBuildingLandmarks: allVerified,
        );
      });
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.isManualFloorTransition, isFalse);
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(slam.currentPose?.floorId, equals('floor_1'));
      expect(slam.lastConfirmedLandmark?.id, equals('lm_U01_08'));
      expect(find.text('EN ROUTE'), findsOneWidget);
    });

    testWidgets('7. Reverse manual Down transition (Floor 1 -> Floor 0) blocks Going Up and routes from Floor 0 Auditorium stairs', (tester) async {
      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      final f1Landmarks = verifiedLandmarks(floorId: 'floor_1');
      final allVerified = verifiedLandmarks();
      final startDest = building.getDestinationById('dest_f1_apple_lab')!;
      final targetDest = building.getDestinationById('dest_main_entrance')!;
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: startDest.nodeId,
        targetNodeId: targetDest.nodeId,
        startName: startDest.name,
        destName: targetDest.name,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: UserNavigationScreen(
            building: building,
            initialFloorId: 'floor_1',
            route: route,
            startDestination: startDest,
            targetDestination: targetDest,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final f1DownStairLm = f1Landmarks.firstWhere((l) => l.id == 'lm_U03_01');
      slam.relocalizeWithLandmark(f1DownStairLm);
      await tester.pump(const Duration(milliseconds: 120));

      // Persistent failure in Floor 1 stairwell
      sceneMatches[70] = const [];
      await tester.runAsync(() async {
        for (int i = 0; i < 3; i++) {
          await Future.delayed(const Duration(milliseconds: 900));
          await slam.processCameraFrame(
            frameBytes: _taggedFrame(70),
            landmarksOnFloor: f1Landmarks,
            activeFloorId: 'floor_1',
            allBuildingLandmarks: allVerified,
            expectedTransitionTargetFloorId: 'floor_g',
            isAtRouteStaircaseStep: true,
          );
        }
      });
      await tester.pump(const Duration(milliseconds: 120));

      await tester.tap(find.text('Use stair transition').first);
      await tester.pumpAndSettle();

      // Selecting Going Up from Floor 1 must show warning and disable confirmation
      await tester.tap(find.text('Going Up (to Floor 1)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Already on Floor 1'), findsOneWidget);

      // Select Going Down -> Confirm Transition to Floor 0 Auditorium-side Staircase
      await tester.tap(find.text('Going Down (to Floor 0)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Destination Floor: Floor 0'), findsOneWidget);

      await tester.tap(find.text('Confirm Transition'));
      await tester.pumpAndSettle();

      expect(slam.isManualFloorTransition, isTrue);
      expect(slam.currentPose?.floorId, equals('floor_g'));
      expect(slam.manualTransitionLandingNode?.id, equals('node_f0_aud_stairs'));
      expect(find.text('Camera position unavailable—manual transition active'), findsWidgets);

      // Real Floor 0 corridor match resumes confirmed Floor 0 navigation
      sceneMatches[71] = ['lm_F05_03'];
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 450));
        await slam.processCameraFrame(
          frameBytes: _taggedFrame(71),
          landmarksOnFloor: f0Landmarks,
          activeFloorId: 'floor_g',
          allBuildingLandmarks: allVerified,
        );
      });
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.isManualFloorTransition, isFalse);
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(slam.currentPose?.floorId, equals('floor_g'));
      expect(find.text('EN ROUTE'), findsOneWidget);
    });
  });
}
