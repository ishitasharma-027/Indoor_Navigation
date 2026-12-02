import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/nav_graph.dart';
import 'package:indoor_nav_slam/services/a_star_router.dart';
import 'package:indoor_nav_slam/services/building_repository.dart';
import 'package:indoor_nav_slam/services/slam_service.dart';
import 'package:indoor_nav_slam/ui/screens/user/user_home_screen.dart';
import 'package:indoor_nav_slam/ui/screens/user/user_navigation_screen.dart';
import 'package:indoor_nav_slam/ui/theme/app_theme.dart';

Uint8List _sceneBytes(int sceneId, {int size = 128}) {
  final bytes = Uint8List(size);
  bytes[0] = 0xAB;
  bytes[1] = sceneId & 0xFF;
  for (int i = 2; i < size; i++) {
    bytes[i] = (sceneId * 37 + i) & 0xFF;
  }
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const openCvChannel = MethodChannel('com.indoor.nav/opencv_slam');

  late Building building;
  late NavGraph graph;
  late SlamService slam;

  final Map<String, Uint8List> landmarkSigById = {};
  final Map<int, List<String>> sceneMatches = {};
  final Set<int> blurredScenes = {};
  final Map<String, double> customConfidenceByLm = {};
  final Map<String, int> customInliersByLm = {};

  double mockVoDx = 0.0;
  double mockVoDy = 0.0;
  double mockVoTheta = 0.0;
  int mockVoInliers = 20;
  String mockVoState = 'good';

  setUpAll(() async {
    building = await BuildingRepository.instance.loadBuilding();
    graph = await BuildingRepository.instance.getNavGraph();
    for (final f in building.floors) {
      for (final lm in f.landmarks) {
        if (lm.descriptorBase64 != null && lm.descriptorBase64!.isNotEmpty) {
          final raw = base64Decode(lm.descriptorBase64!);
          if (raw.length >= 32) {
            landmarkSigById[lm.id] = Uint8List.fromList(raw.sublist(0, 32));
          }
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
          final sceneId = (imageBytes.length >= 2 && imageBytes[0] == 0xAB) ? imageBytes[1] : -1;
          if (blurredScenes.contains(sceneId)) {
            return <String, dynamic>{
              'keypointsCount': 3,
              'sampleKeypoints': <Map<String, dynamic>>[],
              'descriptorRows': 3,
              'descriptorCols': 32,
              'descriptorBytes': Uint8List(3 * 32),
              'isBlurred': true,
              'blurScore': 6.0,
              'meanBrightness': 90.0,
            };
          }
          final ids = sceneMatches[sceneId] ?? const <String>[];
          const rows = 40;
          final desc = Uint8List(rows * 32);
          for (int i = 0; i < rows; i++) {
            final src = i < ids.length ? landmarkSigById[ids[i]] : null;
            for (int c = 0; c < 32; c++) {
              desc[i * 32 + c] = src != null ? src[c] : ((sceneId * 13 + i + c) & 0xFF);
            }
          }
          final kps = List.generate(
            rows,
            (i) => <String, dynamic>{
              'x': 60.0 + (i % 10) * 45.0,
              'y': 90.0 + (i ~/ 10) * 65.0,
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
            'meanBrightness': 128.0,
          };

        case 'matchDescriptorsWithRansac':
          final args = call.arguments as Map<dynamic, dynamic>;
          final qDesc = args['queryDescriptors'] as Uint8List;
          final tDesc = args['trainDescriptors'] as Uint8List;
          final qRows = args['queryRows'] as int;
          bool matched = false;
          String? matchedLmId;
          if (tDesc.length >= 32) {
            final checkRows = math.min(qRows, 8);
            for (int r = 0; r < checkRows; r++) {
              final qStart = r * 32;
              if (qStart + 32 > qDesc.length) break;
              bool ok = true;
              for (int c = 0; c < 32; c++) {
                if (qDesc[qStart + c] != tDesc[c]) {
                  ok = false;
                  break;
                }
              }
              if (ok) {
                matched = true;
                for (final e in landmarkSigById.entries) {
                  bool sigOk = true;
                  for (int c = 0; c < 32; c++) {
                    if (e.value[c] != tDesc[c]) {
                      sigOk = false;
                      break;
                    }
                  }
                  if (sigOk) {
                    matchedLmId = e.key;
                    break;
                  }
                }
                break;
              }
            }
          }
          final confOut = matched
              ? (customConfidenceByLm[matchedLmId] ?? 0.87)
              : 0.04;
          final inliersOut = matched
              ? (customInliersByLm[matchedLmId] ?? 32)
              : 0;
          return <String, dynamic>{
            'goodMatches': matched ? 40 : 1,
            'totalMatches': matched ? 48 : 10,
            'inliers': inliersOut,
            'inlierRatio': matched ? (inliersOut / 40.0) : 0.0,
            'confidence': confOut,
            'isMatched': matched,
            'meanReprojectionError': matched ? 1.2 : 999.0,
          };

        case 'estimateCameraMotion':
          final args = call.arguments as Map<dynamic, dynamic>;
          final curr = args['currFrameBytes'] as Uint8List;
          final sceneId = (curr.length >= 2 && curr[0] == 0xAB) ? curr[1] : -1;
          final isBlurred = blurredScenes.contains(sceneId);
          return <String, dynamic>{
            'dx': isBlurred ? 0.0 : mockVoDx,
            'dy': isBlurred ? 0.0 : mockVoDy,
            'dTheta': isBlurred ? 0.0 : mockVoTheta,
            'scale': 1.0,
            'inliers': isBlurred ? 0 : mockVoInliers,
            'trackingState': isBlurred ? 'blurred' : mockVoState,
            'isBlurred': isBlurred,
            'blurScore': isBlurred ? 7.0 : 140.0,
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
    slam.clearDiagnosticTrace();
    sceneMatches.clear();
    blurredScenes.clear();
    customConfidenceByLm.clear();
    customInliersByLm.clear();
    mockVoDx = 0.0;
    mockVoDy = 0.0;
    mockVoTheta = 0.0;
    mockVoInliers = 20;
    mockVoState = 'good';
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

  group('Live Camera Localization: Real Start, Stationary Stability & Honest Recovery', () {
    test('1. Stationary camera jitter and pan do not drift user pose down the route', () async {
      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      final startLm = f0Landmarks.firstWhere((l) => l.id == 'lm_F03_02');
      slam.relocalizeWithLandmark(startLm);
      final originX = slam.currentPose!.x;
      final originY = slam.currentPose!.y;

      // Sub-threshold jitter (< 6 px) over 10 frames must produce zero coordinate drift
      sceneMatches[1] = const [];
      mockVoDx = 3.2;
      mockVoDy = -4.1;
      mockVoTheta = 0.01;
      mockVoInliers = 22;

      for (int i = 0; i < 10; i++) {
        await Future.delayed(const Duration(milliseconds: 25));
        await slam.processCameraFrame(
          frameBytes: _sceneBytes(1),
          landmarksOnFloor: f0Landmarks,
          activeFloorId: 'floor_g',
        );
      }

      expect(slam.currentPose?.x, equals(originX));
      expect(slam.currentPose?.y, equals(originY));

      // Pure in-place camera rotation / sideways pan must not translate floor position either
      mockVoDx = 14.0;
      mockVoDy = 4.0;
      mockVoTheta = 0.22;
      for (int i = 0; i < 4; i++) {
        await Future.delayed(const Duration(milliseconds: 25));
        await slam.processCameraFrame(
          frameBytes: _sceneBytes(1),
          landmarksOnFloor: f0Landmarks,
          activeFloorId: 'floor_g',
        );
      }

      expect(slam.currentPose?.x, equals(originX));
      expect(slam.currentPose?.y, equals(originY));
    });

    test('2. Real walking updates pose smoothly by estimated displacement without jumping to next checkpoint', () async {
      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_main_entrance',
        targetNodeId: 'node_f0_bentley_lab_inside',
        startName: 'Main Entrance Gate',
        destName: 'Bentley Lab',
      );
      final startLm = f0Landmarks.firstWhere((l) => l.id == 'lm_F01_09');
      slam.relocalizeWithLandmark(startLm);
      final initialX = slam.currentPose!.x;
      final initialY = slam.currentPose!.y;
      final nextCheckpoint = route.nodes[1];

      // Simulate physical forward walking (strong optical flow dy = -25 px along facing heading)
      sceneMatches[2] = const [];
      mockVoDx = 0.0;
      mockVoDy = -25.0;
      mockVoTheta = 0.0;
      mockVoInliers = 24;

      await slam.processCameraFrame(
        frameBytes: _sceneBytes(2),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
      );
      await Future.delayed(const Duration(milliseconds: 25));
      await slam.processCameraFrame(
        frameBytes: _sceneBytes(2),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
      );

      final movedDist = math.sqrt(
        math.pow(slam.currentPose!.x - initialX, 2) +
            math.pow(slam.currentPose!.y - initialY, 2),
      );
      final distToCheckpoint = math.sqrt(
        math.pow(slam.currentPose!.x - nextCheckpoint.x, 2) +
            math.pow(slam.currentPose!.y - nextCheckpoint.y, 2),
      );

      // Pose moved incrementally with user motion, did NOT jump to next checkpoint
      expect(movedDist, greaterThan(0.5));
      expect(movedDist, lessThan(20.0));
      expect(distToCheckpoint, greaterThan(10.0));
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.estimated));
    });

    testWidgets('3. Starting outside mapped building shows "Couldn’t locate you on this map" instead of assuming Main Entrance', (tester) async {
      final targetDest = building.getDestinationById('dest_f1_apple_lab')!;
      slam.beginInitialLocalization(notify: false);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: UserNavigationScreen(
            building: building,
            initialFloorId: 'floor_g',
            targetDestination: targetDest,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Initially locates without assuming a fixed entrance or route
      expect(find.textContaining('Locating you…'), findsWidgets);
      expect(slam.currentPose, isNull);
      expect(find.text('EN ROUTE'), findsNothing);

      // Feed max unmatched attempts representing being outside the mapped building (e.g., at home)
      sceneMatches[30] = const [];
      await tester.runAsync(() async {
        for (int i = 0; i < SlamService.maxInitialLocalizationAttempts; i++) {
          await Future.delayed(const Duration(milliseconds: 620));
          await slam.processCameraFrame(
            frameBytes: _sceneBytes(30),
            landmarksOnFloor: verifiedLandmarks(floorId: 'floor_g'),
            activeFloorId: 'floor_g',
            allBuildingLandmarks: verifiedLandmarks(),
          );
        }
      });
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.hasInitialLocalizationFailed, isTrue);
      expect(slam.currentPose, isNull);
      expect(find.text('Couldn’t locate you on this map'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Manual Start (Testing)'), findsOneWidget);

      // Choosing explicit Manual Start (Testing) builds a route clearly labeled as manual test start
      await tester.tap(find.text('Manual Start (Testing)'));
      await tester.pumpAndSettle();
      expect(find.text('Select Manual Start (Testing Only)'), findsOneWidget);

      await tester.tap(find.text('Use').first);
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.isManualStartPose, isTrue);
      expect(find.textContaining('MANUAL START (TESTING)'), findsOneWidget);
      expect(find.text('MANUAL START'), findsOneWidget);
    });

    testWidgets('4. Temporary tracking loss freezes progression ("Tracking lost—relocalizing") and resumes only after recovery', (tester) async {
      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      final targetDest = building.getDestinationById('dest_bentley_lab')!;
      final startDest = building.getDestinationById('dest_main_entrance')!;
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

      // Confirm real start landmark via camera
      final entranceLm = f0Landmarks.firstWhere((l) => l.id == 'lm_F01_09');
      slam.relocalizeWithLandmark(entranceLm);
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('EN ROUTE'), findsOneWidget);

      // Lose tracking due to prolonged blur/occlusion
      blurredScenes.add(40);
      await tester.runAsync(() async {
        for (int i = 0; i < 6; i++) {
          await Future.delayed(const Duration(milliseconds: 50));
          await slam.processCameraFrame(
            frameBytes: _sceneBytes(40),
            landmarksOnFloor: f0Landmarks,
            activeFloorId: 'floor_g',
          );
        }
      });
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.lost));
      expect(find.text('Tracking lost—relocalizing'), findsWidgets);
      expect(find.text('EN ROUTE'), findsNothing);

      // Recover localization cleanly via verified corridor landmark (Reception lm_F02_02)
      sceneMatches[41] = ['lm_F02_02'];
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 650));
        await slam.processCameraFrame(
          frameBytes: _sceneBytes(41),
          landmarksOnFloor: f0Landmarks,
          activeFloorId: 'floor_g',
        );
      });
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(find.text('EN ROUTE'), findsOneWidget);
    });

    testWidgets('5. Switching from Demo Walk to Camera Navigation never inherits simulated pose', (tester) async {
      final f0Start = building.getDestinationById('dest_main_entrance')!;
      final f1Target = building.getDestinationById('dest_f1_apple_lab')!;
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: f0Start.nodeId,
        targetNodeId: f1Target.nodeId,
        startName: f0Start.name,
        destName: f1Target.name,
      );

      // Run and stop simulation on Floor 1 node
      await tester.runAsync(() async {
        slam.startDemoWalk(route, speedMultiplier: 40.0);
        final deadline = DateTime.now().add(const Duration(seconds: 4));
        while (slam.isSimulationActive && DateTime.now().isBefore(deadline)) {
          await Future.delayed(const Duration(milliseconds: 25));
        }
      });
      expect(slam.currentPose?.floorId, equals('floor_1'));
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.simulation));

      // Open UserHomeScreen and tap Go to a Floor 0 room -> must NOT inherit Demo Walk's Floor 1 pose
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const UserHomeScreen(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Go').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(slam.isSimulationActive, isFalse);
      expect(slam.currentPose, isNull);
      expect(find.textContaining('Locating you…'), findsWidgets);
    });

    test('6. Multi-photo landmarks at the same node reinforce instead of ambiguity-rejecting', () async {
      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      // Group two landmarks at Main Entrance (same associatedNodeId / close spatial coordinates)
      final mainEntranceLms = f0Landmarks.where((l) => l.id == 'lm_F01_09' || l.id == 'lm_F01_10').toList();
      expect(mainEntranceLms.length, equals(2));

      // Both reference angles score identically (0.87) for scene 60
      sceneMatches[60] = ['lm_F01_09', 'lm_F01_10'];
      slam.beginInitialLocalization(notify: false);

      await Future.delayed(const Duration(milliseconds: 500));
      await slam.processCameraFrame(
        frameBytes: _sceneBytes(60),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
        allBuildingLandmarks: verifiedLandmarks(),
      );

      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(slam.lastConfirmedLandmark?.id, anyOf('lm_F01_09', 'lm_F01_10'));

      // Contrast: two truly distant locations (> 200u apart) tying at equal score still trigger ambiguity rejection
      final farDestLm = f0Landmarks.reduce((a, b) {
        final dA = math.pow(a.x - mainEntranceLms.first.x, 2) + math.pow(a.y - mainEntranceLms.first.y, 2);
        final dB = math.pow(b.x - mainEntranceLms.first.x, 2) + math.pow(b.y - mainEntranceLms.first.y, 2);
        return dA >= dB ? a : b;
      });
      expect(
        math.sqrt(math.pow(farDestLm.x - mainEntranceLms.first.x, 2) + math.pow(farDestLm.y - mainEntranceLms.first.y, 2)),
        greaterThan(220.0),
      );
      slam.beginInitialLocalization(notify: false);
      sceneMatches[61] = ['lm_F01_09', farDestLm.id];
      await Future.delayed(const Duration(milliseconds: 500));
      await slam.processCameraFrame(
        frameBytes: _sceneBytes(61),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
        allBuildingLandmarks: verifiedLandmarks(),
      );
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.searching));
      expect(slam.lastConfirmedLandmark, isNull);
    });

    testWidgets('7. Backward-angled corridor landmarks do not trigger false "Turn Around"', (tester) async {
      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      final startDest = building.getDestinationById('dest_main_entrance')!;
      final targetDest = building.getDestinationById('dest_bentley_lab')!;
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

      // Move along corridor heading forward (lm_F01_09 -> lm_F02_02), then match a wall-facing
      // Floor 0 snapshot whose raw photo facingAngleDeg faces opposite corridor travel.
      final backwardWallLm = f0Landmarks.firstWhere(
        (l) => l.id == 'lm_F03_04',
        orElse: () => f0Landmarks.last,
      );
      sceneMatches[70] = ['lm_F01_09'];
      sceneMatches[71] = ['lm_F02_02'];
      sceneMatches[72] = [backwardWallLm.id];

      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 500));
        await slam.processCameraFrame(
          frameBytes: _sceneBytes(70),
          landmarksOnFloor: f0Landmarks,
          activeFloorId: 'floor_g',
        );
        await Future.delayed(const Duration(milliseconds: 950));
        await slam.processCameraFrame(
          frameBytes: _sceneBytes(71),
          landmarksOnFloor: f0Landmarks,
          activeFloorId: 'floor_g',
        );
        await Future.delayed(const Duration(milliseconds: 950));
        await slam.processCameraFrame(
          frameBytes: _sceneBytes(72),
          landmarksOnFloor: f0Landmarks,
          activeFloorId: 'floor_g',
        );
      });
      await tester.pump(const Duration(milliseconds: 160));

      expect(find.text('Turn Around'), findsNothing);
    });

    test('8. Spatial consistency gate blocks distant moderate-confidence teleport matches', () async {
      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      final anchorLm = f0Landmarks.firstWhere((l) => l.id == 'lm_F01_09');
      final farthestLm = f0Landmarks.reduce((a, b) {
        final dA = math.pow(a.x - anchorLm.x, 2) + math.pow(a.y - anchorLm.y, 2);
        final dB = math.pow(b.x - anchorLm.x, 2) + math.pow(b.y - anchorLm.y, 2);
        return dA >= dB ? a : b;
      });
      final jumpDist = math.sqrt(
        math.pow(farthestLm.x - anchorLm.x, 2) + math.pow(farthestLm.y - anchorLm.y, 2),
      );
      expect(jumpDist, greaterThan(550.0));

      // Establish confirmed pose at anchorLm
      sceneMatches[80] = [anchorLm.id];
      await Future.delayed(const Duration(milliseconds: 500));
      await slam.processCameraFrame(
        frameBytes: _sceneBytes(80),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
      );
      expect(slam.lastConfirmedLandmark?.id, equals(anchorLm.id));
      final anchoredX = slam.currentPose!.x;
      final anchoredY = slam.currentPose!.y;

      // Feed a moderate-confidence match (0.65, 18 inliers) that passes VisionService (>=15)
      // to a landmark > 550u away -> must be rejected by SlamService's spatial consistency gate
      customConfidenceByLm[farthestLm.id] = 0.65;
      customInliersByLm[farthestLm.id] = 18;
      sceneMatches[81] = [farthestLm.id];

      await Future.delayed(const Duration(milliseconds: 950));
      await slam.processCameraFrame(
        frameBytes: _sceneBytes(81),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
      );

      expect(slam.lastConfirmedLandmark?.id, equals(anchorLm.id));
      expect((slam.currentPose!.x - anchoredX).abs(), lessThan(5.0));
      expect((slam.currentPose!.y - anchoredY).abs(), lessThan(5.0));
      expect(
        slam.traceLog.any(
          (e) => !e.accepted && (e.rejectionReason ?? '').toLowerCase().contains('spatial'),
        ),
        isTrue,
      );
    });

    test('9. Diagnostic trace, timing metrics & Ground-Truth checkpoint recording work end-to-end', () async {
      final f0Landmarks = verifiedLandmarks(floorId: 'floor_g');
      final anchorLm = f0Landmarks.firstWhere((l) => l.id == 'lm_F01_09');
      final startDest = building.getDestinationById('dest_main_entrance')!;
      final targetDest = building.getDestinationById('dest_f1_apple_lab')!;
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: startDest.nodeId,
        targetNodeId: targetDest.nodeId,
        startName: startDest.name,
        destName: targetDest.name,
      );

      slam.beginInitialLocalization(notify: false);
      sceneMatches[90] = [anchorLm.id];
      await Future.delayed(const Duration(milliseconds: 500));
      await slam.processCameraFrame(
        frameBytes: _sceneBytes(90),
        landmarksOnFloor: f0Landmarks,
        activeFloorId: 'floor_g',
      );

      slam.recordRouteCalculationTiming(isReroute: false, durationMs: 14, route: route);
      slam.recordRouteCalculationTiming(isReroute: true, durationMs: 9, route: route);
      slam.recordInstructionChange(routeSegment: 'Main Entrance -> Reception', instruction: 'Straight Ahead');
      final gt = slam.recordGroundTruthCheckpoint(
        expectedName: anchorLm.name,
        expectedFloorId: anchorLm.floorId,
        expectedX: anchorLm.x,
        expectedY: anchorLm.y,
      );

      expect(slam.lastLocateDurationMs, isNotNull);
      expect(slam.lastInitialRouteMs, equals(14));
      expect(slam.lastRerouteMs, equals(9));
      expect(slam.groundTruthRecords.length, equals(1));
      expect(gt.floorMatched, isTrue);
      expect(gt.mapUnitError, lessThan(1.0));
      expect(slam.traceLog.any((e) => e.eventType == 'ground_truth'), isTrue);
      expect(slam.traceLog.any((e) => e.eventType == 'reroute'), isTrue);
    });
  });
}
