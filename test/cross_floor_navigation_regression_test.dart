import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/nav_graph.dart';
import 'package:indoor_nav_slam/services/a_star_router.dart';
import 'package:indoor_nav_slam/services/building_repository.dart';
import 'package:indoor_nav_slam/services/slam_service.dart';
import 'package:indoor_nav_slam/ui/screens/user/user_home_screen.dart';
import 'package:indoor_nav_slam/ui/screens/user/user_navigation_screen.dart';
import 'package:indoor_nav_slam/ui/screens/user/visitor_demo_walk_tab.dart';
import 'package:indoor_nav_slam/ui/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BuildingRepository repo;
  late Building building;
  late NavGraph graph;
  late SlamService slam;

  setUp(() async {
    repo = BuildingRepository.instance;
    building = await repo.loadBuilding();
    graph = await repo.getNavGraph();
    slam = SlamService.instance;
    slam.clearNavigationState(notify: false);
  });

  tearDown(() {
    slam.clearNavigationState(notify: false);
  });

  group('Floor 0 + Floor 1 Integration, Demo Walk & Camera Localization Tests', () {
    test('1. Floor 1 updated map, all 11 rooms + Downstairs resolve valid nodes, and Reception stair remains disabled', () {
      final floor1 = building.getFloorById('floor_1')!;
      expect(floor1.mapImagePath, equals('assets/maps/floor1_map.png'));
      expect(floor1.width, equals(417.0));
      expect(floor1.height, equals(1872.0));
      expect(floor1.isDraft, isFalse);

      final destNames = floor1.destinations.map((d) => d.name).toSet();
      expect(destNames, containsAll([
        'Admission Room',
        'Coffee Room',
        'Female Washroom',
        'Male Washroom',
        'Downstairs (Auditorium Stairs)',
        'T&P Cell',
        'Prof. Ajay Khajuria Cabin',
        'Apple Lab',
        'CRIE Lab',
        'Conference Hall',
        'Prof. Sahil Sawhney Cabin',
        "Director's Room",
      ]));

      for (final dest in floor1.destinations) {
        expect(dest.nodeId, isNotEmpty);
        expect(graph.getNode(dest.nodeId), isNotNull,
            reason: 'NavGraph must include ${dest.nodeId} for ${dest.name}');
      }

      // Only verified Auditorium-side <-> Downstairs inter-floor connection is active;
      // Reception-side left unlabeled stair block stays intentionally disabled.
      expect(building.interFloorConnections.length, equals(1));
      expect(building.interFloorConnections.first.fromNodeId, equals('node_f0_aud_stairs'));
      expect(building.interFloorConnections.first.toNodeId, equals('node_f1_stairs_downstairs'));
      expect(graph.getNode('node_f1_rec_stairs'), isNull);
    });

    test('2. Demo Walk completes Floor 0 -> Floor 0 AND Floor 1 -> Floor 1 same-floor walks', () async {
      // Floor 0 -> Floor 0
      final f0Route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_main_entrance',
        targetNodeId: 'node_f0_bentley_lab_inside',
        startName: 'Main Entrance Gate',
        destName: 'Bentley Lab',
      );
      slam.startDemoWalk(f0Route, speedMultiplier: 40.0);
      var deadline = DateTime.now().add(const Duration(seconds: 4));
      while (slam.isSimulationActive && DateTime.now().isBefore(deadline)) {
        await Future.delayed(const Duration(milliseconds: 30));
      }
      expect(slam.isSimulationActive, isFalse);
      expect(slam.currentPose?.floorId, equals('floor_g'));
      expect(slam.currentPose?.x, closeTo(f0Route.nodes.last.x, 1.0));
      expect(slam.currentPose?.y, closeTo(f0Route.nodes.last.y, 1.0));

      // Floor 1 -> Floor 1 along central corridor (Admission Room -> Director's Room)
      final f1Route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f1_admission_door',
        targetNodeId: 'node_f1_directors_cabin_door',
        startName: 'Admission Room',
        destName: "Director's Room",
      );
      expect(f1Route.crossesFloors, isFalse);
      for (final node in f1Route.nodes) {
        if (node.type == NavNodeType.corridor) {
          expect(node.x, equals(205.0));
        }
      }

      slam.startDemoWalk(f1Route, speedMultiplier: 40.0);
      deadline = DateTime.now().add(const Duration(seconds: 4));
      while (slam.isSimulationActive && DateTime.now().isBefore(deadline)) {
        await Future.delayed(const Duration(milliseconds: 30));
      }
      expect(slam.isSimulationActive, isFalse);
      expect(slam.currentPose?.floorId, equals('floor_1'));
      expect(slam.currentPose?.x, closeTo(f1Route.nodes.last.x, 1.0));
      expect(slam.currentPose?.y, closeTo(f1Route.nodes.last.y, 1.0));
    });

    test('3. Floor 0 -> Floor 1 and Floor 1 -> Floor 0 Demo Walks route through Auditorium Staircase and dwell at transition', () async {
      // Floor 0 -> Floor 1
      final upRoute = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_aud_entrance',
        targetNodeId: 'node_f1_apple_lab_door',
        startName: 'Auditorium-side Entrance',
        destName: 'Apple Lab',
      );
      expect(upRoute.crossesFloors, isTrue);
      final upStair = upRoute.steps.firstWhere((s) => s.isFloorTransition);
      expect(upStair.instruction.toLowerCase(), contains('upstairs'));
      expect(upStair.startNode.id, equals('node_f0_aud_stairs'));
      expect(upStair.endNode.id, equals('node_f1_stairs_downstairs'));

      final observedUpFloors = <String>[];
      var sawTransitionIndicator = false;
      void listener() {
        if (slam.isSimulationTransitioningFloors) {
          sawTransitionIndicator = true;
        }
        final f = slam.currentPose?.floorId;
        if (f != null && (observedUpFloors.isEmpty || observedUpFloors.last != f)) {
          observedUpFloors.add(f);
        }
      }
      slam.addListener(listener);

      slam.startDemoWalk(upRoute, speedMultiplier: 25.0);
      var deadline = DateTime.now().add(const Duration(seconds: 5));
      while (slam.isSimulationActive && DateTime.now().isBefore(deadline)) {
        await Future.delayed(const Duration(milliseconds: 25));
      }
      expect(sawTransitionIndicator, isTrue);
      expect(observedUpFloors, equals(['floor_g', 'floor_1']));
      expect(slam.currentPose?.floorId, equals('floor_1'));

      // Floor 1 -> Floor 0
      final downRoute = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f1_crie_lab_door',
        targetNodeId: 'node_f0_bentley_lab_inside',
        startName: 'CRIE Lab',
        destName: 'Bentley Lab',
      );
      expect(downRoute.crossesFloors, isTrue);
      final downStair = downRoute.steps.firstWhere((s) => s.isFloorTransition);
      expect(downStair.instruction.toLowerCase(), contains('downstairs'));
      expect(downStair.startNode.id, equals('node_f1_stairs_downstairs'));
      expect(downStair.endNode.id, equals('node_f0_aud_stairs'));

      final observedDownFloors = <String>[];
      slam.removeListener(listener);
      slam.addListener(() {
        final f = slam.currentPose?.floorId;
        if (f != null && (observedDownFloors.isEmpty || observedDownFloors.last != f)) {
          observedDownFloors.add(f);
        }
      });

      slam.startDemoWalk(downRoute, speedMultiplier: 30.0);
      deadline = DateTime.now().add(const Duration(seconds: 5));
      while (slam.isSimulationActive && DateTime.now().isBefore(deadline)) {
        await Future.delayed(const Duration(milliseconds: 25));
      }
      expect(observedDownFloors, equals(['floor_1', 'floor_g']));
      expect(slam.currentPose?.floorId, equals('floor_g'));
    });

    testWidgets('4. VisitorDemoWalkTab allows Floor 1 start & target and clears stale route on selection change', (tester) async {
      final f0Start = building.getDestinationById('dest_main_entrance')!;
      final f0Target = building.getDestinationById('dest_bentley_lab')!;
      final f0Route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: f0Start.nodeId,
        targetNodeId: f0Target.nodeId,
        startName: f0Start.name,
        destName: f0Target.name,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: VisitorDemoWalkTab(
            building: building,
            initialFloorId: 'floor_g',
            initialStartDestination: f0Start,
            initialTargetDestination: f0Target,
            initialRoute: f0Route,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Same-floor route'), findsOneWidget);

      await tester.tap(find.text('Start Demo Walk'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(slam.isSimulationActive, isTrue);

      // Select Floor 1 destination (Admission Room) in Destination dropdown
      final destDropdownFinder = find.byType(DropdownButton<Destination>).last;
      await tester.tap(destDropdownFinder);
      await tester.pumpAndSettle();
      final admissionMenuItem = find.textContaining('Admission Room').last;
      await tester.ensureVisible(admissionMenuItem);
      await tester.tap(admissionMenuItem);
      await tester.pumpAndSettle();

      expect(slam.isSimulationActive, isFalse);
      expect(slam.currentPose?.floorId, equals('floor_g'));
      expect(find.textContaining('Cross-floor route'), findsOneWidget);
    });

    testWidgets('5. Camera Navigation: Floor 0 -> Floor 1 pauses at Auditorium stairs, switches on confirm, and relocalizes on Floor 1', (tester) async {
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

      expect(slam.currentPose?.floorId, equals('floor_g'));
      expect(find.text('View Next Floor'), findsNothing);

      // Confirm Floor 0 Auditorium Staircase landmark -> enters transition pause
      final f0StairsLm = building.getFloorById('floor_g')!.landmarks.firstWhere(
            (l) => l.associatedNodeId == 'node_f0_aud_stairs',
          );
      slam.relocalizeWithLandmark(f0StairsLm);
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.text('Floor Transition — Action Required'), findsOneWidget);
      expect(find.text('Confirm Level 1'), findsOneWidget);
      expect(slam.currentPose?.floorId, equals('floor_g'));

      // Explicit floor confirmation places user on verified Downstairs landing in searching state
      await tester.tap(find.text('Confirm Level 1'));
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.currentPose?.floorId, equals('floor_1'));
      final landingNode = building.getFloorById('floor_1')!.nodes.firstWhere(
            (n) => n.id == 'node_f1_stairs_downstairs',
          );
      expect(slam.currentPose?.x, closeTo(landingNode.x, 1.0));
      expect(slam.currentPose?.y, closeTo(landingNode.y, 1.0));
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.searching));
      expect(find.text('SEARCH'), findsOneWidget);

      // Camera relocalizes on verified Floor 1 T&P Cell landmark -> EN ROUTE on Floor 1
      final f1Landmark = building.getFloorById('floor_1')!.landmarks.firstWhere(
            (l) => l.id == 'lm_U01_08',
          );
      slam.relocalizeWithLandmark(f1Landmark);
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(slam.currentPose?.floorId, equals('floor_1'));
      expect(find.text('EN ROUTE'), findsOneWidget);
    });

    testWidgets('6. Initial unconfirmed camera navigation identifies Floor 1 vs Floor 0 from verified landmarks', (tester) async {
      final f1Target = building.getDestinationById('dest_f1_directors_cabin')!;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: UserNavigationScreen(
            building: building,
            initialFloorId: 'floor_g',
            targetDestination: f1Target,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // User is physically on Floor 1 near Apple Lab (lm_U01_03) when app opened on Floor 0
      final appleLm = building.getFloorById('floor_1')!.landmarks.firstWhere(
            (l) => l.id == 'lm_U01_03',
          );
      slam.relocalizeWithLandmark(appleLm);
      await tester.pump(const Duration(milliseconds: 120));

      expect(slam.currentPose?.floorId, equals('floor_1'));
      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(find.text('Floor 1 (First Floor)'), findsWidgets);
      expect(find.text('EN ROUTE'), findsOneWidget);
    });

    testWidgets('7. UserHomeScreen search selects Floor 1 destinations and syncs to Demo Walk', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const UserHomeScreen(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Navigate'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Conference Hall');
      await tester.pumpAndSettle();

      expect(find.text('Conference Hall'), findsWidgets);
      await tester.tap(find.text('Go').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Conference Hall'), findsWidgets);
      expect(find.text('Floor 0 (Ground Floor)'), findsWidgets);

      await tester.tap(find.text('Exit'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Demo Walk'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Conference Hall'), findsWidgets);
      expect(find.textContaining('Cross-floor route'), findsOneWidget);
    });
  });
}
