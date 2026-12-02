import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/camera_intrinsics.dart';
import 'package:indoor_nav_slam/models/relative_pose_result.dart';
import 'package:indoor_nav_slam/services/opencv_service.dart';
import 'package:indoor_nav_slam/utils/epipolar_geometry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 3, Milestone 2: Monocular Relative Pose & Epipolar Geometry Tests', () {
    late CameraIntrinsics testIntrinsics;

    setUp(() {
      // 320x240 camera intrinsics with nominal focal length 125.0 px (from Milestone 1)
      testIntrinsics = const CameraIntrinsics(
        fx: 125.0,
        fy: 125.0,
        cx: 160.0,
        cy: 120.0,
        imageWidth: 320,
        imageHeight: 240,
        source: CalibrationSource.fovDerived,
        confidence: CalibrationConfidence.approximate,
      );
    });

    test('1. Known synthetic relative motion: recovers rotation and unit translation direction', () {
      // Create 24 synthetic 3D points in front of the camera (Z between 1.2m and 3.0m)
      final points3D = <List<double>>[];
      final rng = math.Random(12345);
      for (int i = 0; i < 24; i++) {
        points3D.add([
          -0.5 + rng.nextDouble() * 1.0,  // X in [-0.5, 0.5]
          -0.4 + rng.nextDouble() * 0.8,  // Y in [-0.4, 0.4]
          1.2 + rng.nextDouble() * 1.8,   // Z in [1.2, 3.0]
        ]);
      }

      // Ground truth motion: 3.0 degree yaw rotation and forward-right translation t = [0.10, 0.0, 0.30]
      const trueYawDeg = 3.0;
      final trueYawRad = trueYawDeg * math.pi / 180.0;
      final cosY = math.cos(trueYawRad);
      final sinY = math.sin(trueYawRad);
      final trueR = [
        [cosY, 0.0, sinY],
        [0.0, 1.0, 0.0],
        [-sinY, 0.0, cosY],
      ];
      final trueT = [0.10, 0.0, 0.30];
      final trueTNorm = math.sqrt(trueT[0] * trueT[0] + trueT[1] * trueT[1] + trueT[2] * trueT[2]);
      final trueTUnit = [trueT[0] / trueTNorm, trueT[1] / trueTNorm, trueT[2] / trueTNorm];

      // Project points into camera 1 and camera 2
      final pts1 = <Point2D>[];
      final pts2 = <Point2D>[];
      for (final p in points3D) {
        // Camera 1: P1 = K * [X, Y, Z]^T
        final u1 = testIntrinsics.fx * (p[0] / p[2]) + testIntrinsics.cx;
        final v1 = testIntrinsics.fy * (p[1] / p[2]) + testIntrinsics.cy;
        pts1.add(Point2D(u1, v1));

        // Camera 2: X2 = trueR * X + trueT
        final x2 = trueR[0][0] * p[0] + trueR[0][1] * p[1] + trueR[0][2] * p[2] + trueT[0];
        final y2 = trueR[1][0] * p[0] + trueR[1][1] * p[1] + trueR[1][2] * p[2] + trueT[1];
        final z2 = trueR[2][0] * p[0] + trueR[2][1] * p[1] + trueR[2][2] * p[2] + trueT[2];

        final u2 = testIntrinsics.fx * (x2 / z2) + testIntrinsics.cx;
        final v2 = testIntrinsics.fy * (y2 / z2) + testIntrinsics.cy;
        pts2.add(Point2D(u2, v2));
      }

      final result = EpipolarGeometrySolver.estimateRelativePose(
        points1: pts1,
        points2: pts2,
        intrinsics: testIntrinsics,
      );

      expect(result.isValid, isTrue);
      expect(result.status, equals(RelativePoseStatus.success));
      expect(result.inliersCount, greaterThanOrEqualTo(16));
      expect(result.positiveDepthRatio, greaterThanOrEqualTo(0.85));

      // Assert unit scale constraint (||t|| = 1.0)
      expect(result.isUnitScaleOnly, isTrue);
      expect((result.translationNorm - 1.0).abs(), lessThan(1e-4));

      // Assert recovered translation is collinear with ground truth unit vector
      final recoveredT = result.translationUnitVector!;
      final dotProduct = recoveredT[0] * trueTUnit[0] +
          recoveredT[1] * trueTUnit[1] +
          recoveredT[2] * trueTUnit[2];
      expect(dotProduct, greaterThan(0.90)); // High alignment with true direction

      // Assert recovered yaw is within 1.5 degrees of true yaw
      expect((result.yawDeg! - trueYawDeg).abs(), lessThan(1.5));
    });

    test('2. RANSAC outlier rejection: rejects 30% corrupt correspondences and recovers pose', () {
      final points3D = <List<double>>[];
      final rng = math.Random(54321);
      for (int i = 0; i < 20; i++) {
        points3D.add([
          -0.6 + rng.nextDouble() * 1.2,
          -0.4 + rng.nextDouble() * 0.8,
          1.5 + rng.nextDouble() * 1.5,
        ]);
      }

      final pts1 = <Point2D>[];
      final pts2 = <Point2D>[];
      const tx = 0.12;
      const tz = 0.28;

      for (final p in points3D) {
        final u1 = testIntrinsics.fx * (p[0] / p[2]) + testIntrinsics.cx;
        final v1 = testIntrinsics.fy * (p[1] / p[2]) + testIntrinsics.cy;
        pts1.add(Point2D(u1, v1));

        final x2 = p[0] + tx;
        final y2 = p[1];
        final z2 = p[2] + tz;

        final u2 = testIntrinsics.fx * (x2 / z2) + testIntrinsics.cx;
        final v2 = testIntrinsics.fy * (y2 / z2) + testIntrinsics.cy;
        pts2.add(Point2D(u2, v2));
      }

      // Inject 8 corrupt outlier correspondences (approx 28% outliers)
      for (int i = 0; i < 8; i++) {
        pts1.add(Point2D(rng.nextDouble() * 320.0, rng.nextDouble() * 240.0));
        pts2.add(Point2D(rng.nextDouble() * 320.0, rng.nextDouble() * 240.0));
      }

      final result = EpipolarGeometrySolver.estimateRelativePose(
        points1: pts1,
        points2: pts2,
        intrinsics: testIntrinsics,
        minInliers: 12,
        minInlierRatio: 0.35,
      );

      expect(result.isValid, isTrue);
      expect(result.totalCorrespondences, equals(28));
      // True inliers were 20; RANSAC must reject the vast majority of corrupt outliers
      expect(result.inliersCount, greaterThanOrEqualTo(16));
      expect(result.inliersCount, lessThanOrEqualTo(24));
      expect(result.status, equals(RelativePoseStatus.success));
    });

    test('3. Insufficient correspondences (< 8) triggers immediate rejection', () {
      final fewPts1 = [
        const Point2D(100.0, 100.0),
        const Point2D(120.0, 100.0),
        const Point2D(140.0, 120.0),
        const Point2D(160.0, 130.0),
        const Point2D(180.0, 140.0),
      ];
      final fewPts2 = [
        const Point2D(105.0, 102.0),
        const Point2D(125.0, 101.0),
        const Point2D(145.0, 122.0),
        const Point2D(166.0, 131.0),
        const Point2D(185.0, 142.0),
      ];

      final result = EpipolarGeometrySolver.estimateRelativePose(
        points1: fewPts1,
        points2: fewPts2,
        intrinsics: testIntrinsics,
        minCorrespondences: 10,
      );

      expect(result.isValid, isFalse);
      expect(result.status, equals(RelativePoseStatus.insufficientMatches));
      expect(result.totalCorrespondences, equals(5));
      expect(result.statusMessage, contains('Insufficient feature correspondences'));
    });

    test('4. Degenerate low-parallax / stationary camera triggers lowParallax rejection', () {
      // 15 correspondences with tiny sub-pixel displacement (< 0.2 px)
      final pts1 = <Point2D>[];
      final pts2 = <Point2D>[];
      for (int i = 0; i < 15; i++) {
        final x = 50.0 + i * 15.0;
        final y = 60.0 + i * 10.0;
        pts1.add(Point2D(x, y));
        // Sub-pixel shift of 0.1 px
        pts2.add(Point2D(x + 0.08, y + 0.06));
      }

      final result = EpipolarGeometrySolver.estimateRelativePose(
        points1: pts1,
        points2: pts2,
        intrinsics: testIntrinsics,
        minParallaxPx: 1.5,
      );

      expect(result.isValid, isFalse);
      expect(result.status, equals(RelativePoseStatus.lowParallax));
      expect(result.averageParallaxPx, lessThan(0.2));
      expect(result.statusMessage, contains('Insufficient optical baseline parallax'));
    });

    test('5. Cheirality check: rejects points synthesized behind camera (Z < 0)', () {
      // Create 16 3D points placed behind the camera (Z = -2.0)
      final pointsBehind = <List<double>>[];
      for (int i = 0; i < 16; i++) {
        pointsBehind.add([
          -0.4 + i * 0.05,
          -0.3 + i * 0.04,
          -2.0, // Behind camera!
        ]);
      }

      final pts1 = <Point2D>[];
      final pts2 = <Point2D>[];
      for (final p in pointsBehind) {
        // Projecting mathematically without clipping produces flipped rays
        final u1 = testIntrinsics.fx * (p[0] / p[2]) + testIntrinsics.cx;
        final v1 = testIntrinsics.fy * (p[1] / p[2]) + testIntrinsics.cy;
        pts1.add(Point2D(u1, v1));

        // Reverse translation
        final x2 = p[0] - 0.2;
        final y2 = p[1];
        final z2 = p[2] - 0.3;

        final u2 = testIntrinsics.fx * (x2 / z2) + testIntrinsics.cx;
        final v2 = testIntrinsics.fy * (y2 / z2) + testIntrinsics.cy;
        pts2.add(Point2D(u2, v2));
      }

      final result = EpipolarGeometrySolver.estimateRelativePose(
        points1: pts1,
        points2: pts2,
        intrinsics: testIntrinsics,
      );

      // Must be rejected either by cheiralityFailed, insufficientInliers, or essentialMatFailed
      expect(result.isValid, isFalse);
      expect(
        result.status == RelativePoseStatus.cheiralityFailed ||
            result.status == RelativePoseStatus.insufficientInliers ||
            result.status == RelativePoseStatus.essentialMatFailed,
        isTrue,
      );
    });

    test('6. Approximate intrinsics handling preserves metadata flags', () {
      expect(testIntrinsics.source, equals(CalibrationSource.fovDerived));
      expect(testIntrinsics.confidence, equals(CalibrationConfidence.approximate));

      final pts1 = <Point2D>[];
      final pts2 = <Point2D>[];
      for (int i = 0; i < 15; i++) {
        pts1.add(Point2D(50.0 + i * 15.0, 50.0 + i * 10.0));
        pts2.add(Point2D(55.0 + i * 15.0, 53.0 + i * 10.0));
      }

      final result = EpipolarGeometrySolver.estimateRelativePose(
        points1: pts1,
        points2: pts2,
        intrinsics: testIntrinsics,
      );

      // Metadata must correctly identify fovDerived and approximate confidence
      expect(result.intrinsicsSource, equals(CalibrationSource.fovDerived));
      expect(result.intrinsicsConfidence, equals(CalibrationConfidence.approximate));
    });

    test('7. Unit scale guarantee: translation is strictly scale-ambiguous and never meters', () {
      final pose = RelativePoseResult.success(
        rotationMatrix: [
          [1.0, 0.0, 0.0],
          [0.0, 1.0, 0.0],
          [0.0, 0.0, 1.0],
        ],
        translationUnitVector: [0.0, 0.0, 5.0], // Non-unit input
        rollDeg: 0.0,
        pitchDeg: 0.0,
        yawDeg: 0.0,
        inliersCount: 18,
        totalCorrespondences: 20,
        inlierRatio: 0.90,
        averageParallaxPx: 8.5,
        averageParallaxDeg: 3.2,
        triangulatedPointsCount: 18,
        positiveDepthRatio: 1.0,
      );

      // Verify that factory normalizes translation vector to unit norm 1.0
      expect(pose.translationNorm, closeTo(1.0, 1e-6));
      expect(pose.isUnitScaleOnly, isTrue);
      expect(RelativePoseResult.scaleNotice, contains('unknown unit scale'));
    });

    test('8. OpenCvService estimateRelativePose integrates with fallback and returns structured result', () async {
      final openCv = OpenCvService.instance;

      final pts1 = <Point2D>[
        const Point2D(80.0, 60.0),
        const Point2D(120.0, 70.0),
        const Point2D(160.0, 80.0),
        const Point2D(200.0, 90.0),
        const Point2D(240.0, 100.0),
      ];
      final pts2 = <Point2D>[
        const Point2D(85.0, 62.0),
        const Point2D(125.0, 72.0),
        const Point2D(165.0, 82.0),
        const Point2D(205.0, 92.0),
        const Point2D(245.0, 102.0),
      ];

      final result = await openCv.estimateRelativePose(
        points1: pts1,
        points2: pts2,
        intrinsics: testIntrinsics,
        minCorrespondences: 10,
      );

      expect(result, isNotNull);
      expect(result.isValid, isFalse);
      expect(result.status, equals(RelativePoseStatus.insufficientMatches));
    });
  });
}
