import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/nav_graph.dart';
import 'package:indoor_nav_slam/services/a_star_router.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Audited Floor 0 Dataset & Physical Verification Tests', () {
    late Building building;
    late Floor floor0;
    late Floor floor1;
    late NavGraph graph;

    setUp(() {
      final file = File('assets/data/building_data.json');
      expect(file.existsSync(), isTrue, reason: 'assets/data/building_data.json must exist');
      final jsonMap = json.decode(file.readAsStringSync()) as Map<String, dynamic>;
      building = Building.fromJson(jsonMap);
      floor0 = building.getFloorById('floor_g')!;
      floor1 = building.getFloorById('floor_1')!;
      graph = NavGraph.fromBuilding(building);
    });

    test('1. Floor 0 dataset structure and exact counts after Phase 1.1 audit', () {
      expect(building.floors.length, equals(2));
      expect(floor0.width, equals(814.0));
      expect(floor0.height, equals(1600.0));
      expect(floor0.mapImagePath, equals('assets/maps/floor0_map.jpeg'));

      // Exact counts
      expect(floor0.rooms.length, equals(14)); // 14 confirmed rooms
      expect(floor0.destinations.length, equals(14)); // 14 confirmed destinations
      expect(floor0.landmarks.length, equals(29)); // All Floor 0 landmarks including F04_03, F04_04, F04_05
      expect(floor1.landmarks.length, greaterThanOrEqualTo(1)); // Floor 1 landmarks including F03_05 and verified Floor 1 landmarks
    });

    test('1b. Verified Entrance Coordinates on Floor 0', () {
      final audNode = floor0.nodes.firstWhere((n) => n.id == 'node_f0_aud_entrance');
      final bBlockNode = floor0.nodes.firstWhere((n) => n.id == 'node_f0_b_block_entrance');

      // East side door = Auditorium Entrance
      expect(audNode.x, equals(657.0));
      expect(audNode.y, equals(561.0));

      // West side door = B Block Entrance
      expect(bBlockNode.x, equals(243.0));
      expect(bBlockNode.y, equals(410.0));
    });

    test('2. F03_05 is strictly excluded from Floor 0 and assigned to Floor 1', () {
      final f0305OnFloor0 = floor0.landmarks.where((l) => l.id == 'lm_F03_05').toList();
      expect(f0305OnFloor0, isEmpty, reason: 'F03_05 must NOT be in Floor 0 landmarks');

      final f0305OnFloor1 = floor1.landmarks.where((l) => l.id == 'lm_F03_05').toList();
      expect(f0305OnFloor1.length, equals(1), reason: 'F03_05 belongs to Floor 1');
      expect(f0305OnFloor1.first.floorId, equals('floor_1'));
    });

    test('3. F04_03, F04_04, and F04_05 are all assigned to Floor 0 Auditorium Staircase', () {
      final audStairLms = floor0.landmarks.where((l) => ['lm_F04_03', 'lm_F04_04', 'lm_F04_05'].contains(l.id)).toList();
      expect(audStairLms.length, equals(3), reason: 'F04_03, F04_04, F04_05 must all be on Floor 0');
      for (final lm in audStairLms) {
        expect(lm.floorId, equals('floor_g'));
        expect(lm.associatedNodeId, equals('node_f0_aud_stairs'));
      }
    });

    test('4. All confirmed destinations are present and distinctly defined', () {
      final destIds = floor0.destinations.map((d) => d.id).toSet();
      expect(destIds, containsAll([
        'dest_main_entrance',
        'dest_aud_entrance',
        'dest_b_block_entrance',
        'dest_reception',
        'dest_rec_stairs',
        'dest_aud_stairs',
        'dest_bentley_lab',
        'dest_room1',
        'dest_rajinder_office',
        'dest_opposite_rajinder',
        'dest_computer_lab',
        'dest_drinking_water',
        'dest_washrooms',
        'dest_legal_aid',
      ]));
    });

    test('5. Routes: Main Entrance -> Bentley Lab', () {
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_main_entrance',
        targetNodeId: 'node_f0_bentley_lab_inside',
        startName: 'Main Entrance Gate',
        destName: 'Bentley Lab',
      );

      expect(route, isNotNull);
      expect(route.nodes.first.id, equals('node_f0_main_entrance'));
      expect(route.nodes.last.id, equals('node_f0_bentley_lab_inside'));
      expect(route.crossesFloors, isFalse);
    });

    test('6. Routes: Auditorium-side Entrance -> Room 1 (A Block Entrance)', () {
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_aud_entrance',
        targetNodeId: 'node_f0_room1_inside',
        startName: 'Auditorium Entrance',
        destName: 'Room 1',
      );

      expect(route, isNotNull);
      expect(route.nodes.first.id, equals('node_f0_aud_entrance'));
      expect(route.nodes.last.id, equals('node_f0_room1_inside'));
    });

    test('7. Routes: B Block Entrance -> Reception', () {
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_b_block_entrance',
        targetNodeId: 'node_f0_reception_inside',
        startName: 'B Block Entrance',
        destName: 'Reception',
      );

      expect(route, isNotNull);
      expect(route.nodes.first.id, equals('node_f0_b_block_entrance'));
      expect(route.nodes.last.id, equals('node_f0_reception_inside'));
    });

    test('8. Routes: Reception -> Location Opposite Rajinder Sir Office', () {
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_reception_inside',
        targetNodeId: 'node_f0_print_inside',
        startName: 'Reception',
        destName: "Opposite Rajinder Sir's Office",
      );

      expect(route, isNotNull);
      expect(route.nodes.first.id, equals('node_f0_reception_inside'));
      expect(route.nodes.last.id, equals('node_f0_print_inside'));
    });

    test('9. Routes: Main Entrance -> Computer Lab (near Washrooms & Water)', () {
      final route = AStarRouter.findRoute(
        graph: graph,
        building: building,
        startNodeId: 'node_f0_main_entrance',
        targetNodeId: 'node_f0_computer_lab',
        startName: 'Main Entrance Gate',
        destName: 'Computer Lab',
      );

      expect(route, isNotNull);
      expect(route.nodes.first.id, equals('node_f0_main_entrance'));
      expect(route.nodes.last.id, equals('node_f0_computer_lab'));
    });
  });
}
