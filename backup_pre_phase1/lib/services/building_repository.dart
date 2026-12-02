import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../models/building.dart';
import '../models/nav_graph.dart';

/// Repository for retrieving and persisting indoor building maps, nodes, and visual landmarks.
class BuildingRepository {
  static BuildingRepository? _instance;
  static BuildingRepository get instance => _instance ??= BuildingRepository._();

  BuildingRepository._();

  Building? _cachedBuilding;
  NavGraph? _cachedGraph;
  final Map<String, Building> _buildingsMap = {};

  Building createFallbackBuilding() => _createFallbackBuilding();

  Future<Directory?> _getStorageDir() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final bldDir = Directory('${docsDir.path}/indoor_buildings');
      if (!await bldDir.exists()) {
        await bldDir.create(recursive: true);
      }
      return bldDir;
    } catch (_) {
      return null;
    }
  }

  /// Loads building data, checking local storage override first, then bundle asset, then fallback.
  Future<Building> loadBuilding({String? buildingId}) async {
    final targetId = buildingId ?? _cachedBuilding?.id ?? 'eng_block';

    if (_buildingsMap.containsKey(targetId)) {
      _cachedBuilding = _buildingsMap[targetId];
      _cachedGraph = NavGraph.fromBuilding(_cachedBuilding!);
      return _cachedBuilding!;
    }

    try {
      // 1. Try local persisted storage
      final dir = await _getStorageDir();
      if (dir != null) {
        final file = File('${dir.path}/$targetId.json');
        if (await file.exists()) {
          final content = await file.readAsString();
          final jsonMap = json.decode(content) as Map<String, dynamic>;
          final building = Building.fromJson(jsonMap);
          _buildingsMap[building.id] = building;
          _cachedBuilding = building;
          _cachedGraph = NavGraph.fromBuilding(building);
          return building;
        }
      }
    } catch (e) {
      debugPrint('[BuildingRepository] Local storage read notice: $e');
    }

    try {
      // 2. Try asset bundle
      final jsonString =
          await rootBundle.loadString('assets/data/building_data.json');
      final Map<String, dynamic> jsonMap = json.decode(jsonString);
      final building = Building.fromJson(jsonMap);
      _buildingsMap[building.id] = building;
      _cachedBuilding = building;
      _cachedGraph = NavGraph.fromBuilding(building);
      return building;
    } catch (e) {
      // 3. Fallback to built-in embedded data with rich visual landmarks
      final fallbackBuilding = _createFallbackBuilding();
      _buildingsMap[fallbackBuilding.id] = fallbackBuilding;
      _cachedBuilding = fallbackBuilding;
      _cachedGraph = NavGraph.fromBuilding(fallbackBuilding);
      return fallbackBuilding;
    }
  }

  /// Loads all available buildings (built-in and user-created).
  Future<List<Building>> loadAllBuildings() async {
    final list = <Building>[];
    final defaultBuilding = await loadBuilding();
    list.add(defaultBuilding);

    try {
      final dir = await _getStorageDir();
      if (dir != null) {
        final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.json'));
        for (final f in files) {
          try {
            final content = await f.readAsString();
            final bld = Building.fromJson(json.decode(content) as Map<String, dynamic>);
            if (bld.id != defaultBuilding.id && !list.any((b) => b.id == bld.id)) {
              list.add(bld);
              _buildingsMap[bld.id] = bld;
            }
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('[BuildingRepository] loadAllBuildings error: $e');
    }

    return list;
  }

  /// Persists a building to local storage.
  Future<void> saveBuilding(Building building) async {
    _buildingsMap[building.id] = building;
    if (_cachedBuilding?.id == building.id || _cachedBuilding == null) {
      _cachedBuilding = building;
      _cachedGraph = NavGraph.fromBuilding(building);
    }

    try {
      final dir = await _getStorageDir();
      if (dir != null) {
        final file = File('${dir.path}/${building.id}.json');
        final jsonStr = json.encode(building.toJson());
        await file.writeAsString(jsonStr);
        debugPrint('[BuildingRepository] Saved building ${building.id} to ${file.path}');
      }
    } catch (e) {
      debugPrint('[BuildingRepository] Failed to save building: $e');
    }
  }

  /// Creates a new user building profile with an initial ground floor.
  Future<Building> createBuilding({
    required String name,
    required String code,
    String description = '',
  }) async {
    final id = 'bld_${DateTime.now().millisecondsSinceEpoch}';
    final groundFloor = Floor(
      id: '${id}_floor_0',
      name: 'Ground Floor',
      shortName: 'Level 0',
      level: 0,
      width: 700.0,
      height: 500.0,
      rooms: const [],
      walls: const [
        WallSegment(x1: 50, y1: 50, x2: 650, y2: 50),
        WallSegment(x1: 650, y1: 50, x2: 650, y2: 450),
        WallSegment(x1: 650, y1: 450, x2: 50, y2: 450),
        WallSegment(x1: 50, y1: 450, x2: 50, y2: 50),
      ],
      destinations: const [],
      nodes: const [
        RawNavNode(id: 'node_init_start', x: 350, y: 400, floorId: 'floor_0', name: 'Entrance Area', type: 'entrance'),
        RawNavNode(id: 'node_init_center', x: 350, y: 250, floorId: 'floor_0', name: 'Central Corridor', type: 'corridor'),
      ],
      edges: const [
        RawNavEdge(from: 'node_init_start', to: 'node_init_center', walkable: true),
      ],
      landmarks: const [],
    );

    final newBuilding = Building(
      id: id,
      name: name,
      code: code,
      description: description,
      scalePixelsPerMeter: 10.0,
      floors: [groundFloor],
      interFloorConnections: const [],
    );

    await saveBuilding(newBuilding);
    return newBuilding;
  }

  /// Adds a new floor to a building.
  Future<void> addFloorToBuilding(String buildingId, Floor newFloor) async {
    final building = await loadBuilding(buildingId: buildingId);
    final updatedFloors = List<Floor>.from(building.floors)..add(newFloor);
    final updated = building.copyWith(floors: updatedFloors);
    await saveBuilding(updated);
  }

  /// Updates an existing floor inside a building.
  Future<void> updateFloor(String buildingId, Floor updatedFloor) async {
    final building = await loadBuilding(buildingId: buildingId);
    final updatedFloors = building.floors.map((f) {
      return f.id == updatedFloor.id ? updatedFloor : f;
    }).toList();

    final updated = building.copyWith(floors: updatedFloors);
    await saveBuilding(updated);
  }

  /// Associates a new visual landmark with a floor in a building.
  Future<void> addVisualLandmark(
    String buildingId,
    String floorId,
    VisualLandmark landmark,
  ) async {
    final building = await loadBuilding(buildingId: buildingId);
    final floor = building.getFloorById(floorId);
    if (floor == null) return;

    final updatedLandmarks = List<VisualLandmark>.from(floor.landmarks)
      ..removeWhere((l) => l.id == landmark.id)
      ..add(landmark);

    final updatedFloor = floor.copyWith(landmarks: updatedLandmarks);
    await updateFloor(buildingId, updatedFloor);
  }

  /// Deletes a landmark from a floor.
  Future<void> deleteLandmark(
    String buildingId,
    String floorId,
    String landmarkId,
  ) async {
    final building = await loadBuilding(buildingId: buildingId);
    final floor = building.getFloorById(floorId);
    if (floor == null) return;

    final updatedLandmarks =
        floor.landmarks.where((l) => l.id != landmarkId).toList();
    final updatedFloor = floor.copyWith(landmarks: updatedLandmarks);
    await updateFloor(buildingId, updatedFloor);
  }

  /// Gets the compiled navigation graph for path planning.
  Future<NavGraph> getNavGraph({String? buildingId}) async {
    if (_cachedGraph != null && (buildingId == null || _cachedBuilding?.id == buildingId)) {
      return _cachedGraph!;
    }
    final building = await loadBuilding(buildingId: buildingId);
    _cachedGraph = NavGraph.fromBuilding(building);
    return _cachedGraph!;
  }

  /// Synchronously returns cached building if already loaded.
  Building? get currentBuilding => _cachedBuilding;

  /// Generates synthetic test camera frame bytes representing a specific landmark.
  static Uint8List createSampleLandmarkFrame(int seed) {
    final rnd = math.Random(seed);
    final bytes = Uint8List(256);
    for (int i = 0; i < bytes.length; i++) {
      bytes[i] = rnd.nextInt(256);
    }
    return bytes;
  }

  String _genDesc(int seed, int rows) {
    final dummyBytes = createSampleLandmarkFrame(seed);
    int derivedSeed = 0;
    for (int i = 0; i < dummyBytes.length; i += 16) {
      derivedSeed = (derivedSeed * 31 + dummyBytes[i]) & 0x7FFFFFFF;
    }
    final descList = <int>[];
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < 32; c++) {
        final bIndex = (r * 32 + c + derivedSeed) % dummyBytes.length;
        descList.add(dummyBytes[bIndex] ^ ((r * 17 + c * 23) & 0xFF));
      }
    }
    return base64Encode(descList);
  }

  /// Embedded fallback building data ensuring 100% offline reliability.
  Building _createFallbackBuilding() {
    return Building(
      id: 'eng_block',
      name: 'Engineering & Technology Block',
      code: 'ETB-01',
      description:
          'Main college academic building with computer labs, robotics labs, library, and faculty rooms.',
      scalePixelsPerMeter: 10.0,
      floors: [
        Floor(
          id: 'floor_g',
          name: 'Ground Floor',
          shortName: 'Level 0',
          level: 0,
          width: 700.0,
          height: 500.0,
          rooms: [
            Room(
              id: 'g_room_computer_lab',
              name: 'Computer Lab',
              code: 'LAB-101',
              category: 'laboratory',
              x: 80.0,
              y: 110.0,
              width: 170.0,
              height: 130.0,
              doorX: 250.0,
              doorY: 180.0,
              color: Color(0xFFE3F2FD),
            ),
            Room(
              id: 'g_room_robotics_lab',
              name: 'Robotics & SLAM Lab',
              code: 'LAB-102',
              category: 'laboratory',
              x: 450.0,
              y: 110.0,
              width: 170.0,
              height: 130.0,
              doorX: 450.0,
              doorY: 180.0,
              color: Color(0xFFEDE7F6),
            ),
            Room(
              id: 'g_room_reception',
              name: 'Reception',
              code: 'REC-01',
              category: 'office',
              x: 270.0,
              y: 320.0,
              width: 160.0,
              height: 70.0,
              doorX: 350.0,
              doorY: 320.0,
              color: Color(0xFFFFF8E1),
            ),
            Room(
              id: 'g_room_faculty',
              name: 'Faculty Room',
              code: 'FAC-01',
              category: 'office',
              x: 80.0,
              y: 290.0,
              width: 170.0,
              height: 130.0,
              doorX: 250.0,
              doorY: 340.0,
              color: Color(0xFFE8F5E9),
            ),
            Room(
              id: 'g_room_auditorium',
              name: 'Auditorium',
              code: 'AUD-01',
              category: 'auditorium',
              x: 450.0,
              y: 290.0,
              width: 170.0,
              height: 130.0,
              doorX: 450.0,
              doorY: 340.0,
              color: Color(0xFFFCE4EC),
            ),
            Room(
              id: 'g_facility_stairs',
              name: 'Staircase',
              code: 'STR-01',
              category: 'staircase',
              x: 270.0,
              y: 110.0,
              width: 65.0,
              height: 90.0,
              doorX: 300.0,
              doorY: 200.0,
              color: Color(0xFFFFE082),
            ),
            Room(
              id: 'g_facility_lift',
              name: 'Lift',
              code: 'LFT-01',
              category: 'lift',
              x: 365.0,
              y: 110.0,
              width: 65.0,
              height: 90.0,
              doorX: 400.0,
              doorY: 200.0,
              color: Color(0xFFB39DDB),
            ),
          ],
          walls: [
            WallSegment(x1: 60, y1: 90, x2: 640, y2: 90),
            WallSegment(x1: 60, y1: 90, x2: 60, y2: 440),
            WallSegment(x1: 640, y1: 90, x2: 640, y2: 440),
            WallSegment(x1: 60, y1: 440, x2: 310, y2: 440),
            WallSegment(x1: 390, y1: 440, x2: 640, y2: 440),
            WallSegment(x1: 310, y1: 440, x2: 310, y2: 480),
            WallSegment(x1: 390, y1: 440, x2: 390, y2: 480),
          ],
          destinations: [
            Destination(
              id: 'dest_g_entrance',
              name: 'Main Entrance',
              category: 'entrance',
              floorId: 'floor_g',
              nodeId: 'node_g_entrance',
              x: 350.0,
              y: 470.0,
              description: 'Main South Entrance',
            ),
            Destination(
              id: 'dest_g_reception',
              name: 'Reception',
              category: 'office',
              floorId: 'floor_g',
              nodeId: 'node_g_reception_door',
              x: 350.0,
              y: 320.0,
              description: 'Visitor Information Desk',
            ),
            Destination(
              id: 'dest_g_comp_lab',
              name: 'Computer Lab',
              category: 'laboratory',
              floorId: 'floor_g',
              nodeId: 'node_g_comp_lab_inside',
              x: 165.0,
              y: 175.0,
              description: 'Computing & Software Lab',
            ),
            Destination(
              id: 'dest_g_robotics_lab',
              name: 'Robotics & SLAM Lab',
              category: 'laboratory',
              floorId: 'floor_g',
              nodeId: 'node_g_robotics_inside',
              x: 535.0,
              y: 175.0,
              description: 'Mobile Robotics & SLAM test facility',
            ),
            Destination(
              id: 'dest_g_faculty',
              name: 'Faculty Room',
              category: 'office',
              floorId: 'floor_g',
              nodeId: 'node_g_faculty_inside',
              x: 165.0,
              y: 355.0,
              description: 'Department Faculty Cabins',
            ),
            Destination(
              id: 'dest_g_auditorium',
              name: 'Auditorium',
              category: 'auditorium',
              floorId: 'floor_g',
              nodeId: 'node_g_auditorium_inside',
              x: 535.0,
              y: 355.0,
              description: 'Main Seminar Hall',
            ),
            Destination(
              id: 'dest_g_staircase',
              name: 'Staircase',
              category: 'staircase',
              floorId: 'floor_g',
              nodeId: 'node_g_stairs',
              x: 300.0,
              y: 155.0,
              description: 'Stairs connecting to First Floor',
            ),
            Destination(
              id: 'dest_g_lift',
              name: 'Lift',
              category: 'lift',
              floorId: 'floor_g',
              nodeId: 'node_g_lift',
              x: 400.0,
              y: 155.0,
              description: 'Elevator to First Floor',
            ),
          ],
          nodes: [
            RawNavNode(id: 'node_g_entrance', x: 350, y: 470, floorId: 'floor_g', name: 'Main Entrance', type: 'entrance'),
            RawNavNode(id: 'node_g_foyer', x: 350, y: 410, floorId: 'floor_g', name: 'Entrance Foyer', type: 'corridor'),
            RawNavNode(id: 'node_g_reception_door', x: 350, y: 320, floorId: 'floor_g', name: 'Reception Desk', type: 'door'),
            RawNavNode(id: 'node_g_central_cross', x: 350, y: 250, floorId: 'floor_g', name: 'Central Crossing', type: 'corridor'),
            RawNavNode(id: 'node_g_west_hall', x: 250, y: 250, floorId: 'floor_g', name: 'West Hallway', type: 'corridor'),
            RawNavNode(id: 'node_g_east_hall', x: 450, y: 250, floorId: 'floor_g', name: 'East Hallway', type: 'corridor'),
            RawNavNode(id: 'node_g_comp_lab_door', x: 250, y: 180, floorId: 'floor_g', name: 'Computer Lab Door', type: 'door'),
            RawNavNode(id: 'node_g_comp_lab_inside', x: 165, y: 175, floorId: 'floor_g', name: 'Computer Lab', type: 'room'),
            RawNavNode(id: 'node_g_robotics_door', x: 450, y: 180, floorId: 'floor_g', name: 'Robotics Lab Door', type: 'door'),
            RawNavNode(id: 'node_g_robotics_inside', x: 535, y: 175, floorId: 'floor_g', name: 'Robotics Lab', type: 'room'),
            RawNavNode(id: 'node_g_faculty_door', x: 250, y: 340, floorId: 'floor_g', name: 'Faculty Room Door', type: 'door'),
            RawNavNode(id: 'node_g_faculty_inside', x: 165, y: 355, floorId: 'floor_g', name: 'Faculty Room', type: 'room'),
            RawNavNode(id: 'node_g_auditorium_door', x: 450, y: 340, floorId: 'floor_g', name: 'Auditorium Door', type: 'door'),
            RawNavNode(id: 'node_g_auditorium_inside', x: 535, y: 355, floorId: 'floor_g', name: 'Auditorium', type: 'room'),
            RawNavNode(id: 'node_g_stairs_landing', x: 300, y: 210, floorId: 'floor_g', name: 'Staircase Landing', type: 'corridor'),
            RawNavNode(id: 'node_g_stairs', x: 300, y: 155, floorId: 'floor_g', name: 'Staircase', type: 'staircase'),
            RawNavNode(id: 'node_g_lift_landing', x: 400, y: 210, floorId: 'floor_g', name: 'Lift Lobby', type: 'corridor'),
            RawNavNode(id: 'node_g_lift', x: 400, y: 155, floorId: 'floor_g', name: 'Lift', type: 'lift'),
          ],
          edges: [
            RawNavEdge(from: 'node_g_entrance', to: 'node_g_foyer', walkable: true),
            RawNavEdge(from: 'node_g_foyer', to: 'node_g_reception_door', walkable: true),
            RawNavEdge(from: 'node_g_reception_door', to: 'node_g_central_cross', walkable: true),
            RawNavEdge(from: 'node_g_central_cross', to: 'node_g_west_hall', walkable: true),
            RawNavEdge(from: 'node_g_central_cross', to: 'node_g_east_hall', walkable: true),
            RawNavEdge(from: 'node_g_central_cross', to: 'node_g_stairs_landing', walkable: true),
            RawNavEdge(from: 'node_g_central_cross', to: 'node_g_lift_landing', walkable: true),
            RawNavEdge(from: 'node_g_west_hall', to: 'node_g_comp_lab_door', walkable: true),
            RawNavEdge(from: 'node_g_comp_lab_door', to: 'node_g_comp_lab_inside', walkable: true),
            RawNavEdge(from: 'node_g_west_hall', to: 'node_g_faculty_door', walkable: true),
            RawNavEdge(from: 'node_g_faculty_door', to: 'node_g_faculty_inside', walkable: true),
            RawNavEdge(from: 'node_g_east_hall', to: 'node_g_robotics_door', walkable: true),
            RawNavEdge(from: 'node_g_robotics_door', to: 'node_g_robotics_inside', walkable: true),
            RawNavEdge(from: 'node_g_east_hall', to: 'node_g_auditorium_door', walkable: true),
            RawNavEdge(from: 'node_g_auditorium_door', to: 'node_g_auditorium_inside', walkable: true),
            RawNavEdge(from: 'node_g_stairs_landing', to: 'node_g_stairs', walkable: true),
            RawNavEdge(from: 'node_g_lift_landing', to: 'node_g_lift', walkable: true),
          ],
          landmarks: [
            VisualLandmark(
              id: 'lm_g_entrance',
              name: 'Main Entrance Arch',
              floorId: 'floor_g',
              x: 350.0,
              y: 470.0,
              facingAngleDeg: 0.0,
              category: 'entrance',
              keypointCount: 145,
              descriptorRows: 145,
              descriptorCols: 32,
              descriptorBase64: _genDesc(101, 145),
              associatedNodeId: 'node_g_entrance',
            ),
            VisualLandmark(
              id: 'lm_g_comp_lab',
              name: 'Computer Lab Door Frame',
              floorId: 'floor_g',
              x: 250.0,
              y: 180.0,
              facingAngleDeg: 90.0,
              category: 'door',
              keypointCount: 130,
              descriptorRows: 130,
              descriptorCols: 32,
              descriptorBase64: _genDesc(102, 130),
              associatedNodeId: 'node_g_comp_lab_door',
            ),
            VisualLandmark(
              id: 'lm_g_robotics',
              name: 'Robotics Lab Notice Board',
              floorId: 'floor_g',
              x: 450.0,
              y: 180.0,
              facingAngleDeg: 270.0,
              category: 'door',
              keypointCount: 160,
              descriptorRows: 160,
              descriptorCols: 32,
              descriptorBase64: _genDesc(103, 160),
              associatedNodeId: 'node_g_robotics_door',
            ),
            VisualLandmark(
              id: 'lm_g_stairs',
              name: 'Ground Floor Staircase Portal',
              floorId: 'floor_g',
              x: 300.0,
              y: 155.0,
              facingAngleDeg: 0.0,
              category: 'staircase',
              keypointCount: 120,
              descriptorRows: 120,
              descriptorCols: 32,
              descriptorBase64: _genDesc(104, 120),
              associatedNodeId: 'node_g_stairs',
            ),
            VisualLandmark(
              id: 'lm_g_lift',
              name: 'Ground Floor Lift Lobby',
              floorId: 'floor_g',
              x: 400.0,
              y: 155.0,
              facingAngleDeg: 0.0,
              category: 'lift',
              keypointCount: 110,
              descriptorRows: 110,
              descriptorCols: 32,
              descriptorBase64: _genDesc(105, 110),
              associatedNodeId: 'node_g_lift',
            ),
          ],
        ),
        Floor(
          id: 'floor_1',
          name: 'First Floor',
          shortName: 'Level 1',
          level: 1,
          width: 700.0,
          height: 500.0,
          rooms: [
            Room(
              id: 'f1_room_library',
              name: 'Library',
              code: 'LIB-201',
              category: 'library',
              x: 80.0,
              y: 110.0,
              width: 170.0,
              height: 140.0,
              doorX: 250.0,
              doorY: 180.0,
              color: Color(0xFFE0F2F1),
            ),
            Room(
              id: 'f1_room_class101',
              name: 'Classroom 101',
              code: 'CR-101',
              category: 'classroom',
              x: 450.0,
              y: 110.0,
              width: 170.0,
              height: 110.0,
              doorX: 450.0,
              doorY: 165.0,
              color: Color(0xFFFFF3E0),
            ),
            Room(
              id: 'f1_room_class102',
              name: 'Classroom 102',
              code: 'CR-102',
              category: 'classroom',
              x: 450.0,
              y: 240.0,
              width: 170.0,
              height: 100.0,
              doorX: 450.0,
              doorY: 280.0,
              color: Color(0xFFFFFDE7),
            ),
            Room(
              id: 'f1_room_faculty',
              name: 'Faculty Room',
              code: 'FAC-02',
              category: 'office',
              x: 80.0,
              y: 290.0,
              width: 170.0,
              height: 130.0,
              doorX: 250.0,
              doorY: 340.0,
              color: Color(0xFFF1F8E9),
            ),
            Room(
              id: 'f1_room_conference',
              name: 'Conference Hall',
              code: 'CONF-01',
              category: 'conference',
              x: 450.0,
              y: 360.0,
              width: 170.0,
              height: 90.0,
              doorX: 450.0,
              doorY: 400.0,
              color: Color(0xFFF3E5F5),
            ),
            Room(
              id: 'f1_facility_stairs',
              name: 'Staircase',
              code: 'STR-02',
              category: 'staircase',
              x: 270.0,
              y: 110.0,
              width: 65.0,
              height: 90.0,
              doorX: 300.0,
              doorY: 200.0,
              color: Color(0xFFFFE082),
            ),
            Room(
              id: 'f1_facility_lift',
              name: 'Lift',
              code: 'LFT-02',
              category: 'lift',
              x: 365.0,
              y: 110.0,
              width: 65.0,
              height: 90.0,
              doorX: 400.0,
              doorY: 200.0,
              color: Color(0xFFB39DDB),
            ),
          ],
          walls: [
            WallSegment(x1: 60, y1: 90, x2: 640, y2: 90),
            WallSegment(x1: 60, y1: 90, x2: 60, y2: 440),
            WallSegment(x1: 640, y1: 90, x2: 640, y2: 440),
            WallSegment(x1: 60, y1: 440, x2: 640, y2: 440),
          ],
          destinations: [
            Destination(
              id: 'dest_f1_library',
              name: 'Library',
              category: 'library',
              floorId: 'floor_1',
              nodeId: 'node_f1_library_inside',
              x: 165.0,
              y: 180.0,
              description: 'Central Library & Reading Hall',
            ),
            Destination(
              id: 'dest_f1_class101',
              name: 'Classroom 101',
              category: 'classroom',
              floorId: 'floor_1',
              nodeId: 'node_f1_class101_inside',
              x: 535.0,
              y: 165.0,
              description: 'Smart Lecture Classroom',
            ),
            Destination(
              id: 'dest_f1_class102',
              name: 'Classroom 102',
              category: 'classroom',
              floorId: 'floor_1',
              nodeId: 'node_f1_class102_inside',
              x: 535.0,
              y: 290.0,
              description: 'Tutorial & Seminar Classroom',
            ),
            Destination(
              id: 'dest_f1_faculty',
              name: 'Faculty Room',
              category: 'office',
              floorId: 'floor_1',
              nodeId: 'node_f1_faculty_inside',
              x: 165.0,
              y: 355.0,
              description: 'Dean Office & Faculty Cabins',
            ),
            Destination(
              id: 'dest_f1_conference',
              name: 'Conference Hall',
              category: 'conference',
              floorId: 'floor_1',
              nodeId: 'node_f1_conference_inside',
              x: 535.0,
              y: 405.0,
              description: 'Executive Conference Room',
            ),
            Destination(
              id: 'dest_f1_staircase',
              name: 'Staircase',
              category: 'staircase',
              floorId: 'floor_1',
              nodeId: 'node_f1_stairs',
              x: 300.0,
              y: 155.0,
              description: 'Stairs connecting to Ground Floor',
            ),
            Destination(
              id: 'dest_f1_lift',
              name: 'Lift',
              category: 'lift',
              floorId: 'floor_1',
              nodeId: 'node_f1_lift',
              x: 400.0,
              y: 155.0,
              description: 'Elevator connecting to Ground Floor',
            ),
          ],
          nodes: [
            RawNavNode(id: 'node_f1_central_cross', x: 350, y: 250, floorId: 'floor_1', name: 'First Floor Crossing', type: 'corridor'),
            RawNavNode(id: 'node_f1_south_hall', x: 350, y: 380, floorId: 'floor_1', name: 'South Hallway', type: 'corridor'),
            RawNavNode(id: 'node_f1_west_hall', x: 250, y: 250, floorId: 'floor_1', name: 'West Hallway L1', type: 'corridor'),
            RawNavNode(id: 'node_f1_east_hall', x: 450, y: 250, floorId: 'floor_1', name: 'East Hallway L1', type: 'corridor'),
            RawNavNode(id: 'node_f1_library_door', x: 250, y: 180, floorId: 'floor_1', name: 'Library Door', type: 'door'),
            RawNavNode(id: 'node_f1_library_inside', x: 165, y: 180, floorId: 'floor_1', name: 'Library', type: 'room'),
            RawNavNode(id: 'node_f1_class101_door', x: 450, y: 165, floorId: 'floor_1', name: 'Classroom 101 Door', type: 'door'),
            RawNavNode(id: 'node_f1_class101_inside', x: 535, y: 165, floorId: 'floor_1', name: 'Classroom 101', type: 'room'),
            RawNavNode(id: 'node_f1_class102_door', x: 450, y: 280, floorId: 'floor_1', name: 'Classroom 102 Door', type: 'door'),
            RawNavNode(id: 'node_f1_class102_inside', x: 535, y: 290, floorId: 'floor_1', name: 'Classroom 102', type: 'room'),
            RawNavNode(id: 'node_f1_faculty_door', x: 250, y: 340, floorId: 'floor_1', name: 'Faculty Room Door L1', type: 'door'),
            RawNavNode(id: 'node_f1_faculty_inside', x: 165, y: 355, floorId: 'floor_1', name: 'Faculty Room L1', type: 'room'),
            RawNavNode(id: 'node_f1_conference_door', x: 450, y: 400, floorId: 'floor_1', name: 'Conference Door', type: 'door'),
            RawNavNode(id: 'node_f1_conference_inside', x: 535, y: 405, floorId: 'floor_1', name: 'Conference Hall', type: 'room'),
            RawNavNode(id: 'node_f1_stairs_landing', x: 300, y: 210, floorId: 'floor_1', name: 'Staircase Landing L1', type: 'corridor'),
            RawNavNode(id: 'node_f1_stairs', x: 300, y: 155, floorId: 'floor_1', name: 'Staircase', type: 'staircase'),
            RawNavNode(id: 'node_f1_lift_landing', x: 400, y: 210, floorId: 'floor_1', name: 'Lift Lobby L1', type: 'corridor'),
            RawNavNode(id: 'node_f1_lift', x: 400, y: 155, floorId: 'floor_1', name: 'Lift', type: 'lift'),
          ],
          edges: [
            RawNavEdge(from: 'node_f1_central_cross', to: 'node_f1_south_hall', walkable: true),
            RawNavEdge(from: 'node_f1_central_cross', to: 'node_f1_west_hall', walkable: true),
            RawNavEdge(from: 'node_f1_central_cross', to: 'node_f1_east_hall', walkable: true),
            RawNavEdge(from: 'node_f1_central_cross', to: 'node_f1_stairs_landing', walkable: true),
            RawNavEdge(from: 'node_f1_central_cross', to: 'node_f1_lift_landing', walkable: true),
            RawNavEdge(from: 'node_f1_west_hall', to: 'node_f1_library_door', walkable: true),
            RawNavEdge(from: 'node_f1_library_door', to: 'node_f1_library_inside', walkable: true),
            RawNavEdge(from: 'node_f1_west_hall', to: 'node_f1_faculty_door', walkable: true),
            RawNavEdge(from: 'node_f1_faculty_door', to: 'node_f1_faculty_inside', walkable: true),
            RawNavEdge(from: 'node_f1_east_hall', to: 'node_f1_class101_door', walkable: true),
            RawNavEdge(from: 'node_f1_class101_door', to: 'node_f1_class101_inside', walkable: true),
            RawNavEdge(from: 'node_f1_east_hall', to: 'node_f1_class102_door', walkable: true),
            RawNavEdge(from: 'node_f1_class102_door', to: 'node_f1_class102_inside', walkable: true),
            RawNavEdge(from: 'node_f1_south_hall', to: 'node_f1_conference_door', walkable: true),
            RawNavEdge(from: 'node_f1_conference_door', to: 'node_f1_conference_inside', walkable: true),
            RawNavEdge(from: 'node_f1_stairs_landing', to: 'node_f1_stairs', walkable: true),
            RawNavEdge(from: 'node_f1_lift_landing', to: 'node_f1_lift', walkable: true),
          ],
          landmarks: [
            VisualLandmark(
              id: 'lm_f1_library',
              name: 'Central Library Glass Doors',
              floorId: 'floor_1',
              x: 250.0,
              y: 180.0,
              facingAngleDeg: 90.0,
              category: 'door',
              keypointCount: 180,
              descriptorRows: 180,
              descriptorCols: 32,
              descriptorBase64: _genDesc(201, 180),
              associatedNodeId: 'node_f1_library_door',
            ),
            VisualLandmark(
              id: 'lm_f1_stairs',
              name: 'First Floor Staircase Landing',
              floorId: 'floor_1',
              x: 300.0,
              y: 155.0,
              facingAngleDeg: 180.0,
              category: 'staircase',
              keypointCount: 125,
              descriptorRows: 125,
              descriptorCols: 32,
              descriptorBase64: _genDesc(202, 125),
              associatedNodeId: 'node_f1_stairs',
            ),
            VisualLandmark(
              id: 'lm_f1_lift',
              name: 'First Floor Elevator Wall',
              floorId: 'floor_1',
              x: 400.0,
              y: 155.0,
              facingAngleDeg: 180.0,
              category: 'lift',
              keypointCount: 115,
              descriptorRows: 115,
              descriptorCols: 32,
              descriptorBase64: _genDesc(203, 115),
              associatedNodeId: 'node_f1_lift',
            ),
          ],
        ),
      ],
      interFloorConnections: [
        InterFloorConnection(
          id: 'conn_stairs_g_to_1',
          name: 'Staircase A',
          type: 'staircase',
          fromFloorId: 'floor_g',
          toFloorId: 'floor_1',
          fromNodeId: 'node_g_stairs',
          toNodeId: 'node_f1_stairs',
          bidirectional: true,
          travelCost: 15.0,
          instruction: 'Take Staircase to First Floor',
        ),
        InterFloorConnection(
          id: 'conn_lift_g_to_1',
          name: 'Central Elevator',
          type: 'lift',
          fromFloorId: 'floor_g',
          toFloorId: 'floor_1',
          fromNodeId: 'node_g_lift',
          toNodeId: 'node_f1_lift',
          bidirectional: true,
          travelCost: 12.0,
          instruction: 'Take Elevator / Lift to First Floor',
        ),
      ],
    );
  }
}
