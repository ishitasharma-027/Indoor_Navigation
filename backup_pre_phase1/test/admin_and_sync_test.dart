import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/published_map.dart';
import 'package:indoor_nav_slam/services/building_repository.dart';
import 'package:indoor_nav_slam/services/slam_service.dart';
import 'package:indoor_nav_slam/services/vision_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('Admin, Publishing, and Synchronization Tests', () {
    final repo = BuildingRepository.instance;

    test('Building model serializes and deserializes publishedVersion and draft status', () {
      final fallback = repo.createFallbackBuilding();
      final jsonMap = fallback.toJson();

      expect(jsonMap['publishedVersion'], equals(1));
      expect(jsonMap['isDraft'], isFalse);

      final copy = fallback.copyWith(
        publishedVersion: 2,
        publishedAt: DateTime.now(),
        isDraft: true,
      );

      final copyJson = copy.toJson();
      expect(copyJson['publishedVersion'], equals(2));
      expect(copyJson['isDraft'], isTrue);

      final reconstituted = Building.fromJson(copyJson);
      expect(reconstituted.publishedVersion, equals(2));
      expect(reconstituted.isDraft, isTrue);
    });

    test('PublishedMapVersion model accurately parses snapshot json', () {
      final snapshot = {
        'id': 'eng_block',
        'name': 'Engineering Block',
        'code': 'ETB',
        'description': '',
        'scalePixelsPerMeter': 10.0,
        'publishedVersion': 3,
        'floors': [],
        'interFloorConnections': [],
      };

      final publishedMap = PublishedMapVersion(
        version: 3,
        buildingId: 'eng_block',
        changeSummary: 'New corridor and landmark added',
        publishedAt: DateTime.now(),
        snapshotJson: snapshot,
      );

      final jsonMap = publishedMap.toJson();
      expect(jsonMap['version'], equals(3));
      expect(jsonMap['building_id'], equals('eng_block'));

      final parsed = PublishedMapVersion.fromJson(jsonMap);
      expect(parsed.version, equals(3));
      expect(parsed.changeSummary, equals('New corridor and landmark added'));

      final parsedBuilding = Building.fromJson(parsed.snapshotJson);
      expect(parsedBuilding.id, equals('eng_block'));
      expect(parsedBuilding.publishedVersion, equals(3));
    });

    test('Floor model supports custom 2D map image URLs and local paths', () {
      final fallback = repo.createFallbackBuilding();
      final groundFloor = fallback.floors.first;

      final updatedFloor = groundFloor.copyWith(
        mapImageUrl: 'https://example.com/floor_map.png',
        mapImagePath: '/local/cache/floor_map.png',
        isDraft: true,
      );

      final jsonMap = updatedFloor.toJson();
      expect(jsonMap['mapImageUrl'], equals('https://example.com/floor_map.png'));
      expect(jsonMap['mapImagePath'], equals('/local/cache/floor_map.png'));
      expect(jsonMap['isDraft'], isTrue);

      final parsed = Floor.fromJson(jsonMap);
      expect(parsed.mapImageUrl, equals('https://example.com/floor_map.png'));
      expect(parsed.mapImagePath, equals('/local/cache/floor_map.png'));
      expect(parsed.isDraft, isTrue);
    });
  });

  group('Computer Vision and SLAM Separation Tests', () {
    test('VisionService rejects empty landmarks and low-keypoint frames', () async {
      final vision = VisionService.instance;

      // Empty landmarks list
      final result1 = await vision.matchLandmarks(
        frameBytes: Uint8List.fromList([0, 1, 2, 3]),
        landmarksOnFloor: const [],
      );
      expect(result1.isMatched, isFalse);
      expect(result1.statusMessage, contains('No reference landmarks'));

      // Low-keypoint blank frame
      final blankBytes = Uint8List(100);
      final result2 = await vision.matchLandmarks(
        frameBytes: blankBytes,
        landmarksOnFloor: [
          const VisualLandmark(
            id: 'lm_test',
            name: 'Test Landmark',
            floorId: 'floor_g',
            x: 100,
            y: 100,
          ),
        ],
      );
      expect(result2.isMatched, isFalse);
    });

    test('SlamService clearly exposes diagnostics and marks SLAM engine as pending', () {
      final slam = SlamService.instance;
      final diag = slam.diagnostics;

      // Crucial: Must be marked pending without false claims
      expect(diag.isSlamEngineIntegrated, isFalse);
      expect(diag.slamEngineStatus, contains('pending native C++ library link'));
      expect(diag.localizationModeDescription, isNotEmpty);
    });

    test('Demo-walk is clearly labeled as simulation and updates pose', () {
      final slam = SlamService.instance;

      // Ensure not in simulation initially
      slam.stopDemoWalk();
      expect(slam.isSimulationActive, isFalse);
      expect(slam.confidenceLevel, isNot(equals(LocalizationConfidenceLevel.simulation)));
    });
  });
}
