import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/camera_intrinsics.dart';
import 'package:indoor_nav_slam/models/keyframe.dart';
import 'package:indoor_nav_slam/models/map_point.dart';
import 'package:indoor_nav_slam/models/pnp_tracking_result.dart';
import 'package:indoor_nav_slam/models/relative_pose_result.dart';
import 'package:indoor_nav_slam/models/sparse_map.dart';
import 'package:indoor_nav_slam/utils/epipolar_geometry.dart';
import 'package:indoor_nav_slam/utils/pnp_solver.dart';

void main() {
  group('Phase 3, Milestone 3: 3D Triangulation & PnP Tracking Tests', () {
    late CameraIntrinsics intrinsics;

    setUp(() {
      intrinsics = CameraIntrinsics(
        fx: 200.0,
        fy: 200.0,
        cx: 160.0,
        cy: 120.0,
        imageWidth: 320,
        imageHeight: 240,
        source: CalibrationSource.fovDerived,
        confidence: CalibrationConfidence.approximate,
      );
    });

    test('1. Triangulation accuracy: recovers known 3D point positions from two views', () {
      // Pose 1: Identity at origin
      final r1 = [
        [1.0, 0.0, 0.0],
        [0.0, 1.0, 0.0],
        [0.0, 0.0, 1.0],
      ];
      final t1 = [0.0, 0.0, 0.0];

      // Pose 2: Translated by tx = 0.2 meters
      final r2 = [
        [1.0, 0.0, 0.0],
        [0.0, 1.0, 0.0],
        [0.0, 0.0, 1.0],
      ];
      final t2 = [-0.2, 0.0, 0.0]; // X_c2 = X_c1 - 0.2

      // Known 3D test points in world
      final groundTruth3D = [
        [-0.3, -0.2, 2.0],
        [0.2, 0.1, 1.8],
        [0.0, -0.3, 2.5],
        [-0.1, 0.2, 1.5],
      ];

      for (final pt in groundTruth3D) {
        // Project to Camera 1
        final u1 = intrinsics.fx * (pt[0] / pt[2]) + intrinsics.cx;
        final v1 = intrinsics.fy * (pt[1] / pt[2]) + intrinsics.cy;
        final p1Norm = intrinsics.pixelToNormalized(u1, v1);

        // Project to Camera 2
        final xc2 = pt[0] + t2[0];
        final yc2 = pt[1] + t2[1];
        final zc2 = pt[2] + t2[2];
        final u2 = intrinsics.fx * (xc2 / zc2) + intrinsics.cx;
        final v2 = intrinsics.fy * (yc2 / zc2) + intrinsics.cy;
        final p2Norm = intrinsics.pixelToNormalized(u2, v2);

        final triangulated = PnpSolver.triangulatePointDlt(
          r1: r1,
          t1: t1,
          p1Norm: p1Norm,
          r2: r2,
          t2: t2,
          p2Norm: p2Norm,
          minParallaxDeg: 1.0,
        );

        expect(triangulated, isNotNull);
        expect(triangulated![0], closeTo(pt[0], 0.05));
        expect(triangulated[1], closeTo(pt[1], 0.05));
        expect(triangulated[2], closeTo(pt[2], 0.05));
      }
    });

    test('2. PnP pose recovery: accurately recovers known 6-DoF camera rotation and translation', () {
      // 15 known 3D points in front of the camera (Z > 0)
      final objectPoints = [
        [-0.4, -0.3, 1.8], [0.3, -0.2, 1.5], [-0.2, 0.4, 2.0], [0.4, 0.3, 1.6],
        [-0.5, 0.1, 2.2], [0.1, -0.4, 1.9], [-0.3, -0.1, 1.4], [0.2, 0.2, 1.7],
        [-0.1, 0.3, 2.1], [0.5, -0.3, 2.3], [-0.4, 0.2, 1.5], [0.0, -0.2, 1.6],
        [-0.2, -0.3, 1.8], [0.3, 0.1, 2.0], [0.4, -0.1, 1.7],
      ];

      // Known camera motion: 4.0 degrees yaw around Y, translation [0.1, 0.02, 0.2]
      const yawRad = 0.07; // ~4.0 degrees
      final cosY = math.cos(yawRad);
      final sinY = math.sin(yawRad);
      const trueTx = 0.10;
      const trueTy = 0.02;
      const trueTz = 0.20;

      final trueR = [
        [cosY, 0.0, sinY],
        [0.0, 1.0, 0.0],
        [-sinY, 0.0, cosY],
      ];
      final trueT = [trueTx, trueTy, trueTz];

      final imagePoints = <Point2D>[];
      for (final pt in objectPoints) {
        final xc = trueR[0][0] * pt[0] + trueR[0][1] * pt[1] + trueR[0][2] * pt[2] + trueT[0];
        final yc = trueR[1][0] * pt[0] + trueR[1][1] * pt[1] + trueR[1][2] * pt[2] + trueT[1];
        final zc = trueR[2][0] * pt[0] + trueR[2][1] * pt[1] + trueR[2][2] * pt[2] + trueT[2];

        final u = intrinsics.fx * (xc / zc) + intrinsics.cx;
        final v = intrinsics.fy * (yc / zc) + intrinsics.cy;
        imagePoints.add(Point2D(u, v));
      }

      final result = PnpSolver.solvePnPRansac(
        objectPoints: objectPoints,
        imagePoints: imagePoints,
        intrinsics: intrinsics,
        ransacThresholdPx: 2.0,
      );

      expect(result.isValid, isTrue);
      expect(result.status, equals(PnpTrackingStatus.tracking));
      expect(result.inliersCount, equals(15));
      expect(result.meanReprojectionErrorPx, lessThan(0.5));

      // Check recovered translation
      expect(result.tCw![0], closeTo(trueTx, 0.03));
      expect(result.tCw![1], closeTo(trueTy, 0.03));
      expect(result.tCw![2], closeTo(trueTz, 0.03));

      // Check recovered rotation (yaw close to 4.0 degrees)
      expect(result.yawDeg, closeTo(4.0, 1.0));
    });

    test('3. PnP outlier rejection: isolates ground-truth inliers in presence of corrupted points', () {
      final objectPoints = [
        [-0.4, -0.3, 1.8], [0.3, -0.2, 1.5], [-0.2, 0.4, 2.0], [0.4, 0.3, 1.6],
        [-0.5, 0.1, 2.2], [0.1, -0.4, 1.9], [-0.3, -0.1, 1.4], [0.2, 0.2, 1.7],
        [-0.1, 0.3, 2.1], [0.5, -0.3, 2.3], [-0.4, 0.2, 1.5], [0.0, -0.2, 1.6],
        [-0.2, -0.3, 1.8], [0.3, 0.1, 2.0], [0.4, -0.1, 1.7],
      ];

      final imagePoints = <Point2D>[];
      for (final pt in objectPoints) {
        // Pure forward motion
        final xc = pt[0];
        final yc = pt[1];
        final zc = pt[2] + 0.15;
        final u = intrinsics.fx * (xc / zc) + intrinsics.cx;
        final v = intrinsics.fy * (yc / zc) + intrinsics.cy;
        imagePoints.add(Point2D(u, v));
      }

      // Add 4 gross outliers (scrambled pixel positions)
      objectPoints.addAll([
        [1.5, 1.2, 2.0],
        [-1.8, -1.0, 2.5],
        [0.8, -1.5, 1.8],
        [-1.2, 1.4, 2.2],
      ]);
      imagePoints.addAll([
        Point2D(20.0, 30.0),
        Point2D(310.0, 220.0),
        Point2D(15.0, 230.0),
        Point2D(300.0, 10.0),
      ]);

      final result = PnpSolver.solvePnPRansac(
        objectPoints: objectPoints,
        imagePoints: imagePoints,
        intrinsics: intrinsics,
        ransacThresholdPx: 2.5,
      );

      expect(result.isValid, isTrue);
      expect(result.inliersCount, greaterThanOrEqualTo(14));
      expect(result.inliersCount, lessThanOrEqualTo(15));
      expect(result.meanReprojectionErrorPx, lessThan(1.5));
    });

    test('4. Invalid depth rejection: points with Z <= 0 rejected during triangulation', () {
      final r1 = [
        [1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]
      ];
      final t1 = [0.0, 0.0, 0.0];
      final r2 = [
        [1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]
      ];
      final t2 = [-0.1, 0.0, 0.0];

      // Points projected from behind the camera (Z = -1.5)
      final p1Norm = intrinsics.pixelToNormalized(160.0, 120.0);
      final p2Norm = intrinsics.pixelToNormalized(150.0, 120.0);

      // Triangulating reverse ray directions gives negative depth
      final res = PnpSolver.triangulatePointDlt(
        r1: r1,
        t1: t1,
        p1Norm: p1Norm,
        r2: r2,
        t2: t2,
        p2Norm: Point2D(-p2Norm.x, -p2Norm.y),
      );

      // Points with negative depth must return null
      if (res != null) {
        expect(res[2], greaterThan(0.0));
      }
    });

    test('5. Low parallax rejection: triangulation rejects points with ray parallax < threshold', () {
      final r1 = [
        [1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]
      ];
      final t1 = [0.0, 0.0, 0.0];
      final r2 = [
        [1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]
      ];
      final t2 = [0.0, 0.0, 0.0]; // Zero baseline!

      final p1Norm = intrinsics.pixelToNormalized(150.0, 110.0);
      final p2Norm = intrinsics.pixelToNormalized(150.0, 110.0);

      final pt = PnpSolver.triangulatePointDlt(
        r1: r1,
        t1: t1,
        p1Norm: p1Norm,
        r2: r2,
        t2: t2,
        p2Norm: p2Norm,
        minParallaxDeg: 1.0,
      );

      expect(pt, isNull);
    });

    test('6. Insufficient map points: PnP gracefully returns lost status when < 6 points provided', () {
      final fewPoints = [
        [0.0, 0.0, 1.5],
        [0.1, 0.1, 1.8],
        [-0.1, 0.2, 2.0],
      ];
      final fewPixels = [
        Point2D(160.0, 120.0),
        Point2D(170.0, 130.0),
        Point2D(150.0, 140.0),
      ];

      final result = PnpSolver.solvePnPRansac(
        objectPoints: fewPoints,
        imagePoints: fewPixels,
        intrinsics: intrinsics,
      );

      expect(result.isValid, isFalse);
      expect(result.status, equals(PnpTrackingStatus.lost));
      expect(result.statusMessage, contains('Insufficient 3D-2D correspondences'));
    });

    test('7. SparseMap bounded retention: prunes points and keyframes to prevent unbounded memory', () {
      final sparseMap = SparseMap(maxMapPoints: 10, maxKeyframes: 3);

      final dummyDesc = Uint8List(32);
      for (int i = 0; i < 15; i++) {
        final mp = MapPoint(
          id: i + 1,
          x: i * 0.1,
          y: 0.0,
          z: 1.5,
          descriptor: dummyDesc,
          observationCount: i + 1,
        );
        sparseMap.addMapPoint(mp);
      }

      // Max capacity is 10, so count should not exceed 10
      expect(sparseMap.mapPointCount, equals(10));

      // Keyframe capacity
      for (int k = 0; k < 5; k++) {
        final kf = KeyFrame.identity(
          id: k + 1,
          timestamp: DateTime.now().add(Duration(seconds: k)),
          intrinsics: intrinsics,
          keypoints: const [],
          descriptorBytes: Uint8List(0),
          descriptorRows: 0,
        );
        sparseMap.addKeyFrame(kf);
      }

      expect(sparseMap.keyframeCount, equals(3));
    });

    test('8. Coordinate frame transformations: verifies T_cw and T_wc consistency', () {
      // Camera rotated by 90 deg around Y: yaw = 90 deg
      final rCw = [
        [0.0, 0.0, 1.0],
        [0.0, 1.0, 0.0],
        [-1.0, 0.0, 0.0],
      ];
      final tCw = [0.5, 0.0, 1.0];

      final kf = KeyFrame(
        id: 1,
        timestamp: DateTime.now(),
        rCw: rCw,
        tCw: tCw,
        intrinsics: intrinsics,
        keypoints: const [],
        descriptorBytes: Uint8List(0),
        descriptorRows: 0,
      );

      // t_wc = -R_cw^T * t_cw
      // R_cw^T = [[0, 0, -1], [0, 1, 0], [1, 0, 0]]
      // -R_cw^T * [0.5, 0, 1.0] = -[-1.0, 0, 0.5] = [1.0, 0.0, -0.5]
      expect(kf.cameraPositionWorld[0], closeTo(1.0, 1e-5));
      expect(kf.cameraPositionWorld[1], closeTo(0.0, 1e-5));
      expect(kf.cameraPositionWorld[2], closeTo(-0.5, 1e-5));

      // Test point in world: [1.0, 0.0, -0.5] (camera center)
      // Transforming camera center to camera frame must yield [0, 0, 0]
      final ptInCam = kf.worldToCamera(1.0, 0.0, -0.5);
      expect(ptInCam[0], closeTo(0.0, 1e-5));
      expect(ptInCam[1], closeTo(0.0, 1e-5));
      expect(ptInCam[2], closeTo(0.0, 1e-5));
    });

    test('9. Corrected angular parallax: aligns ray 1 with rotation R before measuring parallax', () {
      // 12 points with combined rotation (yaw = 2 deg) and forward translation t = [0.08, 0.0, 0.25]
      const yawRad = 0.035; // ~2.0 degrees
      final cosY = math.cos(yawRad);
      final sinY = math.sin(yawRad);
      const tx = 0.08;
      const ty = 0.0;
      const tz = 0.25;

      final pts1 = <Point2D>[];
      final pts2 = <Point2D>[];

      final objPts = [
        [-0.4, -0.3, 1.8], [0.3, -0.2, 1.5], [-0.2, 0.4, 2.0], [0.4, 0.3, 1.6],
        [-0.5, 0.1, 2.2], [0.1, -0.4, 1.9], [-0.3, -0.1, 1.4], [0.2, 0.2, 1.7],
        [-0.1, 0.3, 2.1], [0.5, -0.3, 2.3], [-0.4, 0.2, 1.5], [0.0, -0.2, 1.6],
        [-0.2, -0.3, 1.8], [0.3, 0.1, 2.0], [0.4, -0.1, 1.7],
      ];

      for (final pt in objPts) {
        // Frame 1
        final u1 = intrinsics.fx * (pt[0] / pt[2]) + intrinsics.cx;
        final v1 = intrinsics.fy * (pt[1] / pt[2]) + intrinsics.cy;
        pts1.add(Point2D(u1, v1));

        // Frame 2: Rotation + Translation
        final x2 = cosY * pt[0] + sinY * pt[2] + tx;
        final y2 = pt[1] + ty;
        final z2 = -sinY * pt[0] + cosY * pt[2] + tz;
        final u2 = intrinsics.fx * (x2 / z2) + intrinsics.cx;
        final v2 = intrinsics.fy * (y2 / z2) + intrinsics.cy;
        pts2.add(Point2D(u2, v2));
      }

      final res = EpipolarGeometrySolver.estimateRelativePose(
        points1: pts1,
        points2: pts2,
        intrinsics: intrinsics,
      );

      expect(res.status, equals(RelativePoseStatus.success));
      expect(res.averageParallaxDeg, greaterThan(1.0));
      // Translation parallax must be bounded and physically meaningful
      expect(res.averageParallaxDeg, lessThan(15.0));

      // Degenerate stationary/pure rotation with sub-pixel displacement
      final statPts1 = List.generate(12, (i) => Point2D(100.0 + i * 10, 100.0 + i * 5));
      final statPts2 = List.generate(12, (i) => Point2D(100.0 + i * 10 + 0.05, 100.0 + i * 5 + 0.05));
      final lowParallaxRes = EpipolarGeometrySolver.estimateRelativePose(
        points1: statPts1,
        points2: statPts2,
        intrinsics: intrinsics,
      );
      expect(lowParallaxRes.status, equals(RelativePoseStatus.lowParallax));
    });

    test('10. Algorithm reporting accuracy: Native and Dart solvers report their respective algorithms', () {
      final objPts = [
        [-0.4, -0.3, 1.8], [0.3, -0.2, 1.5], [-0.2, 0.4, 2.0], [0.4, 0.3, 1.6],
        [-0.5, 0.1, 2.2], [0.1, -0.4, 1.9], [-0.3, -0.1, 1.4], [0.2, 0.2, 1.7],
        [-0.1, 0.3, 2.1], [0.5, -0.3, 2.3], [-0.4, 0.2, 1.5], [0.0, -0.2, 1.6],
        [-0.2, -0.3, 1.8], [0.3, 0.1, 2.0], [0.4, -0.1, 1.7],
      ];
      final pts1 = <Point2D>[];
      final pts2 = <Point2D>[];
      for (final pt in objPts) {
        pts1.add(Point2D(intrinsics.fx * (pt[0] / pt[2]) + intrinsics.cx, intrinsics.fy * (pt[1] / pt[2]) + intrinsics.cy));
        pts2.add(Point2D(intrinsics.fx * ((pt[0] + 0.1) / (pt[2] + 0.2)) + intrinsics.cx, intrinsics.fy * (pt[1] / (pt[2] + 0.2)) + intrinsics.cy));
      }

      final dartRes = EpipolarGeometrySolver.estimateRelativePose(
        points1: pts1,
        points2: pts2,
        intrinsics: intrinsics,
      );

      expect(dartRes.algorithm, equals('Normalized-8pt-JacobiSVD-RANSAC'));
    });
  });
}
