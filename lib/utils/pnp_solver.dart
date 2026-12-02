import 'dart:math' as math;
import 'dart:typed_data';
import '../models/camera_intrinsics.dart';
import '../models/pnp_tracking_result.dart';

/// Pure mathematical PnP (Perspective-n-Point) and 3D triangulation solver in Dart.
///
/// Implements:
/// 1. DLT PnP with RANSAC outlier rejection for 6-DoF camera pose estimation.
/// 2. Iterative non-linear pose refinement (Gauss-Newton on Lie algebra / rotation vector).
/// 3. DLT multi-view 3D point triangulation with cheirality verification.
/// 4. Hamming distance ORB descriptor matcher with Lowe's ratio test.
class PnpSolver {
  /// Estimates 6-DoF camera pose (R_cw, t_cw) from 3D-2D correspondences using PnP RANSAC.
  static PnpTrackingResult solvePnPRansac({
    required List<List<double>> objectPoints, // 3D points in world coordinates [X, Y, Z]
    required List<Point2D> imagePoints,        // 2D points in pixels [u, v]
    required CameraIntrinsics intrinsics,
    double ransacThresholdPx = 3.0,
    int ransacIterations = 150,
    int minInliers = 8,
    int activeMapPointsCount = 0,
  }) {
    final startTime = DateTime.now();
    final n = math.min(objectPoints.length, imagePoints.length);

    if (n < 6) {
      return PnpTrackingResult.lost(
        reason: 'Insufficient 3D-2D correspondences ($n points, minimum 6 required for PnP)',
        correspondences: n,
        inliers: 0,
        activeMapPoints: activeMapPointsCount,
        processingTimeMs: 0.0,
      );
    }

    if (!intrinsics.isValid) {
      return PnpTrackingResult.lost(
        reason: 'Invalid camera intrinsics: fx=${intrinsics.fx}, fy=${intrinsics.fy}',
        correspondences: n,
        inliers: 0,
        activeMapPoints: activeMapPointsCount,
      );
    }

    // Convert image points to normalized camera coordinates: x = (u - cx)/fx, y = (v - cy)/fy
    final normPoints = <Point2D>[];
    for (int i = 0; i < n; i++) {
      normPoints.add(intrinsics.pixelToNormalized(imagePoints[i].x, imagePoints[i].y));
    }

    List<int> bestInliers = [];
    List<List<double>>? bestR;
    List<double>? bestT;
    final random = math.Random(101);

    // RANSAC Loop
    for (int it = 0; it < ransacIterations; it++) {
      // Sample 6 random points
      final sampleSet = <int>{};
      while (sampleSet.length < 6) {
        sampleSet.add(random.nextInt(n));
      }
      final sampleList = sampleSet.toList();

      final subObj = sampleList.map((i) => objectPoints[i]).toList();
      final subNorm = sampleList.map((i) => normPoints[i]).toList();

      final candidatePose = _solveDltPnp(subObj, subNorm);
      if (candidatePose == null) continue;

      // Evaluate inliers using reprojection error in pixel coordinates
      final inliers = <int>[];
      for (int i = 0; i < n; i++) {
        final err = _computeReprojectionErrorPx(
          objectPoints[i],
          imagePoints[i],
          candidatePose.r,
          candidatePose.t,
          intrinsics,
        );
        if (err < ransacThresholdPx) {
          inliers.add(i);
        }
      }

      if (inliers.length > bestInliers.length) {
        bestInliers = inliers;
        bestR = candidatePose.r;
        bestT = candidatePose.t;

        if (bestInliers.length >= (n * 0.90).toInt()) break;
      }
    }

    if (bestR == null || bestT == null || bestInliers.length < minInliers) {
      final elapsed = DateTime.now().difference(startTime).inMicroseconds / 1000.0;
      return PnpTrackingResult.lost(
        reason: 'PnP RANSAC found insufficient inliers (${bestInliers.length} < $minInliers required)',
        correspondences: n,
        inliers: bestInliers.length,
        activeMapPoints: activeMapPointsCount,
        processingTimeMs: elapsed,
      );
    }

    // Non-linear pose refinement on inliers
    final refinedPose = _refinePoseGaussNewton(
      inlierObj: bestInliers.map((i) => objectPoints[i]).toList(),
      inlierImg: bestInliers.map((i) => imagePoints[i]).toList(),
      initialR: bestR,
      initialT: bestT,
      intrinsics: intrinsics,
    );

    // Recompute exact inlier statistics and mean reprojection error
    double sumErr = 0.0;
    int validPositiveDepth = 0;
    for (final idx in bestInliers) {
      final err = _computeReprojectionErrorPx(
        objectPoints[idx],
        imagePoints[idx],
        refinedPose.r,
        refinedPose.t,
        intrinsics,
      );
      sumErr += err;

      // Check depth in camera coordinates: Z_c = r20*X + r21*Y + r22*Z + tz
      final zc = refinedPose.r[2][0] * objectPoints[idx][0] +
          refinedPose.r[2][1] * objectPoints[idx][1] +
          refinedPose.r[2][2] * objectPoints[idx][2] +
          refinedPose.t[2];
      if (zc > 1e-4) validPositiveDepth++;
    }

    final meanErr = bestInliers.isNotEmpty ? sumErr / bestInliers.length : 0.0;
    final inlierRatio = bestInliers.length / n.toDouble();

    // Check cheirality: points must be in front of the camera
    if (validPositiveDepth < (bestInliers.length * 0.7).toInt()) {
      final elapsed = DateTime.now().difference(startTime).inMicroseconds / 1000.0;
      return PnpTrackingResult.lost(
        reason: 'Cheirality failed: triangulated points fall behind camera optical plane',
        correspondences: n,
        inliers: bestInliers.length,
        activeMapPoints: activeMapPointsCount,
        processingTimeMs: elapsed,
      );
    }

    // Camera to World: R_wc = R_cw^T, t_wc = -R_cw^T * t_cw
    final rWc = _transpose3x3(refinedPose.r);
    final tWc = _computeCameraCenterInWorld(refinedPose.r, refinedPose.t);
    final euler = _rotationMatrixToEulerDegrees(refinedPose.r);

    final elapsed = DateTime.now().difference(startTime).inMicroseconds / 1000.0;

    return PnpTrackingResult.success(
      rCw: refinedPose.r,
      tCw: refinedPose.t,
      rWc: rWc,
      tWc: tWc,
      rollDeg: euler[0],
      pitchDeg: euler[1],
      yawDeg: euler[2],
      inliersCount: bestInliers.length,
      totalCorrespondences: n,
      inlierRatio: inlierRatio,
      meanReprojectionErrorPx: meanErr,
      inlierIndices: bestInliers,
      processingTimeMs: elapsed,
      activeMapPointsCount: activeMapPointsCount,
    );
  }

  /// Direct Linear Transformation (DLT) for PnP with 6 or more 3D-2D points.
  static _Pose? _solveDltPnp(
      List<List<double>> objPts, List<Point2D> normPts) {
    final count = math.min(objPts.length, normPts.length);
    if (count < 6) return null;

    // Build 2*N x 12 matrix A
    // Row 1: [X, Y, Z, 1, 0, 0, 0, 0, -u*X, -u*Y, -u*Z, -u]
    // Row 2: [0, 0, 0, 0, X, Y, Z, 1, -v*X, -v*Y, -v*Z, -v]
    final ata = List.generate(12, (_) => List.filled(12, 0.0));

    for (int i = 0; i < count; i++) {
      final x = objPts[i][0];
      final y = objPts[i][1];
      final z = objPts[i][2];
      final u = normPts[i].x;
      final v = normPts[i].y;

      final a1 = [x, y, z, 1.0, 0.0, 0.0, 0.0, 0.0, -u * x, -u * y, -u * z, -u];
      final a2 = [0.0, 0.0, 0.0, 0.0, x, y, z, 1.0, -v * x, -v * y, -v * z, -v];

      for (int r = 0; r < 12; r++) {
        for (int c = 0; c < 12; c++) {
          ata[r][c] += a1[r] * a1[c] + a2[r] * a2[c];
        }
      }
    }

    final eig = _eigenSymmetricJacobi(ata, 12);
    // Eigenvector corresponding to smallest eigenvalue
    final pVec = List.generate(12, (r) => eig.eigenvectors[r][0]);

    // Unpack 3x4 projection matrix P = [R | t]
    var rMat = [
      [pVec[0], pVec[1], pVec[2]],
      [pVec[4], pVec[5], pVec[6]],
      [pVec[8], pVec[9], pVec[10]],
    ];
    var tVec = [pVec[3], pVec[7], pVec[11]];

    // Orthogonalize R to SO(3) via SVD
    final svd = _svd3x3(rMat);
    var rOrth = _mult3x3(svd.u, svd.vt);
    var det = _det3x3(rOrth);

    // If det < 0, negate to make it a proper rotation
    if (det < 0) {
      rOrth = List.generate(3, (r) => List.generate(3, (c) => -rOrth[r][c]));
      tVec = [-tVec[0], -tVec[1], -tVec[2]];
    }

    // Scale t: compare scale factor of Frobenius norm of R
    final normR = math.sqrt(
      pVec[0] * pVec[0] + pVec[1] * pVec[1] + pVec[2] * pVec[2] +
      pVec[4] * pVec[4] + pVec[5] * pVec[5] + pVec[6] * pVec[6] +
      pVec[8] * pVec[8] + pVec[9] * pVec[9] + pVec[10] * pVec[10],
    );
    final scale = normR > 1e-9 ? math.sqrt(3.0) / normR : 1.0;
    tVec = [tVec[0] * scale, tVec[1] * scale, tVec[2] * scale];

    // Ensure positive depth: test first few points
    int positiveCount = 0;
    for (int i = 0; i < count; i++) {
      final zc = rOrth[2][0] * objPts[i][0] +
          rOrth[2][1] * objPts[i][1] +
          rOrth[2][2] * objPts[i][2] +
          tVec[2];
      if (zc > 0) positiveCount++;
    }

    if (positiveCount < count / 2) {
      rOrth = List.generate(3, (r) => List.generate(3, (c) => -rOrth[r][c]));
      tVec = [-tVec[0], -tVec[1], -tVec[2]];
    }

    return _Pose(r: rOrth, t: tVec);
  }

  /// Non-linear pose refinement via Gauss-Newton on rotation and translation.
  static _Pose _refinePoseGaussNewton({
    required List<List<double>> inlierObj,
    required List<Point2D> inlierImg,
    required List<List<double>> initialR,
    required List<double> initialT,
    required CameraIntrinsics intrinsics,
    int maxIterations = 8,
  }) {
    var curR = List.generate(3, (r) => List.generate(3, (c) => initialR[r][c]));
    var curT = List<double>.from(initialT);

    for (int iter = 0; iter < maxIterations; iter++) {
      // 6 parameters: delta_omega (3), delta_t (3)
      final jtJ = List.generate(6, (_) => List.filled(6, 0.0));
      final jtR = List.filled(6, 0.0);

      for (int i = 0; i < inlierObj.length; i++) {
        final xw = inlierObj[i][0];
        final yw = inlierObj[i][1];
        final zw = inlierObj[i][2];

        final xc = curR[0][0] * xw + curR[0][1] * yw + curR[0][2] * zw + curT[0];
        final yc = curR[1][0] * xw + curR[1][1] * yw + curR[1][2] * zw + curT[1];
        final zc = curR[2][0] * xw + curR[2][1] * yw + curR[2][2] * zw + curT[2];

        if (zc <= 1e-4) continue;

        final invZ = 1.0 / zc;
        final invZ2 = invZ * invZ;

        final uProj = intrinsics.fx * (xc * invZ) + intrinsics.cx;
        final vProj = intrinsics.fy * (yc * invZ) + intrinsics.cy;

        final du = inlierImg[i].x - uProj;
        final dv = inlierImg[i].y - vProj;

        // Jacobian of projection wrt camera point [xc, yc, zc]:
        // dp/dXc = [fx*invZ, 0, -fx*xc*invZ2]
        //          [0, fy*invZ, -fy*yc*invZ2]
        // Jacobian of Xc wrt delta_t = I
        // Jacobian of Xc wrt delta_omega = -[Xc]x = [0, zc, -yc; -zc, 0, xc; yc, -xc, 0]
        final j00 = -intrinsics.fx * xc * yc * invZ2;
        final j01 = intrinsics.fx * (1.0 + xc * xc * invZ2);
        final j02 = -intrinsics.fx * yc * invZ;
        final j03 = intrinsics.fx * invZ;
        final j04 = 0.0;
        final j05 = -intrinsics.fx * xc * invZ2;

        final j10 = -intrinsics.fy * (1.0 + yc * yc * invZ2);
        final j11 = intrinsics.fy * xc * yc * invZ2;
        final j12 = intrinsics.fy * xc * invZ;
        final j13 = 0.0;
        final j14 = intrinsics.fy * invZ;
        final j15 = -intrinsics.fy * yc * invZ2;

        final jRow1 = [j00, j01, j02, j03, j04, j05];
        final jRow2 = [j10, j11, j12, j13, j14, j15];

        for (int r = 0; r < 6; r++) {
          jtR[r] += jRow1[r] * du + jRow2[r] * dv;
          for (int c = 0; c < 6; c++) {
            jtJ[r][c] += jRow1[r] * jRow1[c] + jRow2[r] * jRow2[c];
          }
        }
      }

      // Add Levenberg-Marquardt damping
      for (int d = 0; d < 6; d++) {
        jtJ[d][d] += 0.01 * (jtJ[d][d] + 1.0);
      }

      // Solve J^T * J * delta = J^T * r
      final delta = _solveLinearSystem6x6(jtJ, jtR);
      if (delta == null) break;

      // Update translation
      curT[0] += delta[3];
      curT[1] += delta[4];
      curT[2] += delta[5];

      // Update rotation using Rodrigues exponential map
      final dR = _rodriguesExp([delta[0], delta[1], delta[2]]);
      curR = _mult3x3(dR, curR);

      // Convergence check
      final stepNorm = math.sqrt(
        delta[0] * delta[0] + delta[1] * delta[1] + delta[2] * delta[2] +
        delta[3] * delta[3] + delta[4] * delta[4] + delta[5] * delta[5],
      );
      if (stepNorm < 1e-4) break;
    }

    return _Pose(r: curR, t: curT);
  }

  /// Triangulates a 3D point in world frame from two viewing poses using DLT.
  static List<double>? triangulatePointDlt({
    required List<List<double>> r1,
    required List<double> t1,
    required Point2D p1Norm,
    required List<List<double>> r2,
    required List<double> t2,
    required Point2D p2Norm,
    double minParallaxDeg = 1.0,
  }) {
    // Check angular parallax between viewing rays in world coordinates
    final ray1World = _multMatVec(_transpose3x3(r1), [p1Norm.x, p1Norm.y, 1.0], 1.0);
    final ray2World = _multMatVec(_transpose3x3(r2), [p2Norm.x, p2Norm.y, 1.0], 1.0);

    final dot = ray1World[0] * ray2World[0] + ray1World[1] * ray2World[1] + ray1World[2] * ray2World[2];
    final len1 = math.sqrt(ray1World[0] * ray1World[0] + ray1World[1] * ray1World[1] + ray1World[2] * ray1World[2]);
    final len2 = math.sqrt(ray2World[0] * ray2World[0] + ray2World[1] * ray2World[1] + ray2World[2] * ray2World[2]);
    final cosA = (dot / (len1 * len2)).clamp(-1.0, 1.0);
    final parallaxDeg = math.acos(cosA) * 180.0 / math.pi;

    if (parallaxDeg < minParallaxDeg) return null; // Too small baseline parallax

    // P1 = [R1 | t1], P2 = [R2 | t2]
    final p10 = [r1[0][0], r1[0][1], r1[0][2], t1[0]];
    final p11 = [r1[1][0], r1[1][1], r1[1][2], t1[1]];
    final p12 = [r1[2][0], r1[2][1], r1[2][2], t1[2]];

    final p20 = [r2[0][0], r2[0][1], r2[0][2], t2[0]];
    final p21 = [r2[1][0], r2[1][1], r2[1][2], t2[1]];
    final p22 = [r2[2][0], r2[2][1], r2[2][2], t2[2]];

    final aMat = [
      [
        p1Norm.x * p12[0] - p10[0],
        p1Norm.x * p12[1] - p10[1],
        p1Norm.x * p12[2] - p10[2],
        p1Norm.x * p12[3] - p10[3],
      ],
      [
        p1Norm.y * p12[0] - p11[0],
        p1Norm.y * p12[1] - p11[1],
        p1Norm.y * p12[2] - p11[2],
        p1Norm.y * p12[3] - p11[3],
      ],
      [
        p2Norm.x * p22[0] - p20[0],
        p2Norm.x * p22[1] - p20[1],
        p2Norm.x * p22[2] - p20[2],
        p2Norm.x * p22[3] - p20[3],
      ],
      [
        p2Norm.y * p22[0] - p21[0],
        p2Norm.y * p22[1] - p21[1],
        p2Norm.y * p22[2] - p21[2],
        p2Norm.y * p22[3] - p21[3],
      ],
    ];

    final ata = List.generate(4, (_) => List.filled(4, 0.0));
    for (int r = 0; r < 4; r++) {
      for (int c = 0; c < 4; c++) {
        double sum = 0.0;
        for (int k = 0; k < 4; k++) {
          sum += aMat[k][r] * aMat[k][c];
        }
        ata[r][c] = sum;
      }
    }

    final eig = _eigenSymmetricJacobi(ata, 4);
    final xVec = List.generate(4, (r) => eig.eigenvectors[r][0]);

    if (xVec[3].abs() < 1e-9) return null;
    final w = xVec[3];
    final xw = xVec[0] / w;
    final yw = xVec[1] / w;
    final zw = xVec[2] / w;

    // Check optical depth in both cameras
    final z1 = r1[2][0] * xw + r1[2][1] * yw + r1[2][2] * zw + t1[2];
    final z2 = r2[2][0] * xw + r2[2][1] * yw + r2[2][2] * zw + t2[2];

    if (z1 <= 1e-3 || z2 <= 1e-3) return null; // Behind one or both cameras

    return [xw, yw, zw];
  }

  /// Calculates reprojection error in pixels of a 3D world point.
  static double _computeReprojectionErrorPx(
    List<double> pt3d,
    Point2D pt2d,
    List<List<double>> rCw,
    List<double> tCw,
    CameraIntrinsics intrinsics,
  ) {
    final xw = pt3d[0];
    final yw = pt3d[1];
    final zw = pt3d[2];

    final xc = rCw[0][0] * xw + rCw[0][1] * yw + rCw[0][2] * zw + tCw[0];
    final yc = rCw[1][0] * xw + rCw[1][1] * yw + rCw[1][2] * zw + tCw[1];
    final zc = rCw[2][0] * xw + rCw[2][1] * yw + rCw[2][2] * zw + tCw[2];

    if (zc <= 1e-4) return 999.0;

    final u = intrinsics.fx * (xc / zc) + intrinsics.cx;
    final v = intrinsics.fy * (yc / zc) + intrinsics.cy;

    final du = pt2d.x - u;
    final dv = pt2d.y - v;
    return math.sqrt(du * du + dv * dv);
  }

  /// Hamming distance between two 32-byte ORB descriptors.
  static int hammingDistance(Uint8List desc1, Uint8List desc2, {int offset1 = 0, int offset2 = 0}) {
    int dist = 0;
    for (int i = 0; i < 32; i++) {
      int xor = desc1[offset1 + i] ^ desc2[offset2 + i];
      while (xor > 0) {
        dist += xor & 1;
        xor >>= 1;
      }
    }
    return dist;
  }

  // --- Linear Algebra & SVD Utilities ---

  static List<List<double>> _transpose3x3(List<List<double>> m) {
    return [
      [m[0][0], m[1][0], m[2][0]],
      [m[0][1], m[1][1], m[2][1]],
      [m[0][2], m[1][2], m[2][2]],
    ];
  }

  static List<double> _computeCameraCenterInWorld(
      List<List<double>> rCw, List<double> tCw) {
    final r00 = rCw[0][0]; final r01 = rCw[0][1]; final r02 = rCw[0][2];
    final r10 = rCw[1][0]; final r11 = rCw[1][1]; final r12 = rCw[1][2];
    final r20 = rCw[2][0]; final r21 = rCw[2][1]; final r22 = rCw[2][2];
    final tx = tCw[0]; final ty = tCw[1]; final tz = tCw[2];

    return [
      -(r00 * tx + r10 * ty + r20 * tz),
      -(r01 * tx + r11 * ty + r21 * tz),
      -(r02 * tx + r12 * ty + r22 * tz),
    ];
  }

  static List<double> _rotationMatrixToEulerDegrees(List<List<double>> rot) {
    final r00 = rot[0][0]; final r02 = rot[0][2];
    final r10 = rot[1][0]; final r12 = rot[1][2];
    final r22 = rot[2][2];

    final yaw = math.atan2(r02, r22) * 180.0 / math.pi;
    final pitch = math.atan2(-r12, math.sqrt(r02 * r02 + r22 * r22)) * 180.0 / math.pi;
    final roll = math.atan2(r10, r00) * 180.0 / math.pi;
    return [roll, pitch, yaw];
  }

  static double _det3x3(List<List<double>> m) {
    return m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) -
        m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0]) +
        m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0]);
  }

  static List<List<double>> _mult3x3(List<List<double>> a, List<List<double>> b) {
    final res = List.generate(3, (_) => List.filled(3, 0.0));
    for (int r = 0; r < 3; r++) {
      for (int c = 0; c < 3; c++) {
        res[r][c] = a[r][0] * b[0][c] + a[r][1] * b[1][c] + a[r][2] * b[2][c];
      }
    }
    return res;
  }

  static List<double> _multMatVec(List<List<double>> m, List<double> v, double scale) {
    return [
      (m[0][0] * v[0] + m[0][1] * v[1] + m[0][2] * v[2]) * scale,
      (m[1][0] * v[0] + m[1][1] * v[1] + m[1][2] * v[2]) * scale,
      (m[2][0] * v[0] + m[2][1] * v[1] + m[2][2] * v[2]) * scale,
    ];
  }

  /// Rodrigues exponential map: converts 3-vector omega into 3x3 rotation matrix.
  static List<List<double>> _rodriguesExp(List<double> w) {
    final theta = math.sqrt(w[0] * w[0] + w[1] * w[1] + w[2] * w[2]);
    if (theta < 1e-7) {
      return [
        [1.0, -w[2], w[1]],
        [w[2], 1.0, -w[0]],
        [-w[1], w[0], 1.0],
      ];
    }
    final kx = w[0] / theta;
    final ky = w[1] / theta;
    final kz = w[2] / theta;

    final cosT = math.cos(theta);
    final sinT = math.sin(theta);
    final invCos = 1.0 - cosT;

    return [
      [cosT + kx * kx * invCos, kx * ky * invCos - kz * sinT, kx * kz * invCos + ky * sinT],
      [ky * kx * invCos + kz * sinT, cosT + ky * ky * invCos, ky * kz * invCos - kx * sinT],
      [kz * kx * invCos - ky * sinT, kz * ky * invCos + kx * sinT, cosT + kz * kz * invCos],
    ];
  }

  /// Solves 6x6 linear system A * x = b via Gauss-Jordan elimination.
  static List<double>? _solveLinearSystem6x6(List<List<double>> aIn, List<double> bIn) {
    const n = 6;
    final m = List.generate(n, (r) => List.generate(n + 1, (c) => c < n ? aIn[r][c] : bIn[r]));

    for (int p = 0; p < n; p++) {
      int maxRow = p;
      double maxVal = m[p][p].abs();
      for (int r = p + 1; r < n; r++) {
        if (m[r][p].abs() > maxVal) {
          maxVal = m[r][p].abs();
          maxRow = r;
        }
      }
      if (maxVal < 1e-12) return null; // Singular

      final temp = m[p];
      m[p] = m[maxRow];
      m[maxRow] = temp;

      final pivot = m[p][p];
      for (int c = p; c <= n; c++) {
        m[p][c] /= pivot;
      }

      for (int r = 0; r < n; r++) {
        if (r != p) {
          final factor = m[r][p];
          for (int c = p; c <= n; c++) {
            m[r][c] -= factor * m[p][c];
          }
        }
      }
    }

    return List.generate(n, (r) => m[r][n]);
  }

  static _SvdResult _svd3x3(List<List<double>> aMat) {
    final ata = List.generate(3, (_) => List.filled(3, 0.0));
    for (int r = 0; r < 3; r++) {
      for (int c = 0; c < 3; c++) {
        ata[r][c] = aMat[0][r] * aMat[0][c] + aMat[1][r] * aMat[1][c] + aMat[2][r] * aMat[2][c];
      }
    }

    final eig = _eigenSymmetricJacobi(ata, 3);
    final idx = [2, 1, 0]; // Sort descending

    final s = [
      math.sqrt(math.max(0.0, eig.eigenvalues[idx[0]])),
      math.sqrt(math.max(0.0, eig.eigenvalues[idx[1]])),
      math.sqrt(math.max(0.0, eig.eigenvalues[idx[2]])),
    ];

    final v0 = List.generate(3, (r) => eig.eigenvectors[r][idx[0]]);
    final v1 = List.generate(3, (r) => eig.eigenvectors[r][idx[1]]);
    var v2 = [
      v0[1] * v1[2] - v0[2] * v1[1],
      v0[2] * v1[0] - v0[0] * v1[2],
      v0[0] * v1[1] - v0[1] * v1[0],
    ];

    final vtMat = [
      [v0[0], v0[1], v0[2]],
      [v1[0], v1[1], v1[2]],
      [v2[0], v2[1], v2[2]],
    ];

    final u0 = s[0] > 1e-7 ? _multMatVec(aMat, v0, 1.0 / s[0]) : [1.0, 0.0, 0.0];
    final u1 = s[1] > 1e-7 ? _multMatVec(aMat, v1, 1.0 / s[1]) : [0.0, 1.0, 0.0];
    final u2 = [
      u0[1] * u1[2] - u0[2] * u1[1],
      u0[2] * u1[0] - u0[0] * u1[2],
      u0[0] * u1[1] - u0[1] * u1[0],
    ];

    final uMat = [
      [u0[0], u1[0], u2[0]],
      [u0[1], u1[1], u2[1]],
      [u0[2], u1[2], u2[2]],
    ];

    return _SvdResult(u: uMat, s: s, vt: vtMat);
  }

  static _EigenResult _eigenSymmetricJacobi(List<List<double>> aIn, int n) {
    final aMat = List.generate(n, (r) => List.generate(n, (c) => aIn[r][c]));
    final vMat = List.generate(n, (r) => List.generate(n, (c) => r == c ? 1.0 : 0.0));

    for (int iter = 0; iter < 120; iter++) {
      int p = 0, q = 1;
      double maxVal = 0.0;
      for (int r = 0; r < n - 1; r++) {
        for (int c = r + 1; c < n; c++) {
          final val = aMat[r][c].abs();
          if (val > maxVal) {
            maxVal = val;
            p = r;
            q = c;
          }
        }
      }

      if (maxVal < 1e-12) break;

      final app = aMat[p][p];
      final aqq = aMat[q][q];
      final apq = aMat[p][q];

      final phi = 0.5 * math.atan2(2.0 * apq, aqq - app);
      final c = math.cos(phi);
      final s = math.sin(phi);

      final newApp = c * c * app - 2.0 * s * c * apq + s * s * aqq;
      final newAqq = s * s * app + 2.0 * s * c * apq + c * c * aqq;
      aMat[p][p] = newApp;
      aMat[q][q] = newAqq;
      aMat[p][q] = 0.0;
      aMat[q][p] = 0.0;

      for (int k = 0; k < n; k++) {
        if (k != p && k != q) {
          final akp = aMat[k][p];
          final akq = aMat[k][q];
          aMat[k][p] = c * akp - s * akq;
          aMat[p][k] = aMat[k][p];
          aMat[k][q] = s * akp + c * akq;
          aMat[q][k] = aMat[k][q];
        }
      }

      for (int k = 0; k < n; k++) {
        final vkp = vMat[k][p];
        final vkq = vMat[k][q];
        vMat[k][p] = c * vkp - s * vkq;
        vMat[k][q] = s * vkp + c * vkq;
      }
    }

    final idx = List.generate(n, (i) => i);
    idx.sort((a, b) => aMat[a][a].compareTo(aMat[b][b]));

    final sortedVals = idx.map((i) => aMat[i][i]).toList();
    final sortedVecs = List.generate(n, (r) => idx.map((c) => vMat[r][c]).toList());

    return _EigenResult(eigenvalues: sortedVals, eigenvectors: sortedVecs);
  }
}

class _Pose {
  final List<List<double>> r;
  final List<double> t;
  const _Pose({required this.r, required this.t});
}

class _SvdResult {
  final List<List<double>> u;
  final List<double> s;
  final List<List<double>> vt;
  const _SvdResult({required this.u, required this.s, required this.vt});
}

class _EigenResult {
  final List<double> eigenvalues;
  final List<List<double>> eigenvectors;
  const _EigenResult({required this.eigenvalues, required this.eigenvectors});
}
