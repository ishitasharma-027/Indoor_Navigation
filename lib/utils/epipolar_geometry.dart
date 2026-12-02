import 'dart:math' as math;
import '../models/camera_intrinsics.dart';
import '../models/relative_pose_result.dart';

/// Pure mathematical epipolar geometry and relative pose solver.
///
/// Implements the normalized 8-point algorithm with RANSAC outlier rejection,
/// Essential matrix singular value constraint enforcement via Jacobi SVD,
/// 4-hypothesis rotation/translation decomposition,
/// and DLT triangulation with cheirality (positive-depth) verification.
class EpipolarGeometrySolver {
  /// Estimates 6-DoF relative camera pose from 2D point correspondences in pixel coordinates.
  static RelativePoseResult estimateRelativePose({
    required List<Point2D> points1,
    required List<Point2D> points2,
    required CameraIntrinsics intrinsics,
    double ransacThresholdPx = 2.0,
    int ransacIterations = 120,
    int minCorrespondences = 10,
    int minInliers = 8,
    double minInlierRatio = 0.35,
    double minParallaxPx = 1.5,
    double minPositiveDepthRatio = 0.70,
  }) {
    final n = math.min(points1.length, points2.length);

    // 1. Check intrinsics validity
    if (!intrinsics.isValid) {
      return RelativePoseResult.invalidIntrinsics(
        reason:
            'Focal lengths or principal points are invalid: fx=${intrinsics.fx}, fy=${intrinsics.fy}, cx=${intrinsics.cx}, cy=${intrinsics.cy}',
      );
    }

    // 2. Check minimum correspondence count
    if (n < minCorrespondences) {
      return RelativePoseResult.insufficientMatches(
        matchCount: n,
        minRequired: minCorrespondences,
        source: intrinsics.source,
        confidence: intrinsics.confidence,
      );
    }

    // 3. Parallax and motion check
    final parallaxValues = <double>[];
    for (int i = 0; i < n; i++) {
      final dx = points2[i].x - points1[i].x;
      final dy = points2[i].y - points1[i].y;
      parallaxValues.add(math.sqrt(dx * dx + dy * dy));
    }
    parallaxValues.sort();
    final medianParallax = parallaxValues[n ~/ 2];
    final meanParallax = parallaxValues.reduce((a, b) => a + b) / n;

    if (medianParallax < minParallaxPx) {
      return RelativePoseResult.lowParallax(
        parallaxPx: medianParallax,
        minParallaxPx: minParallaxPx,
        totalCorrespondences: n,
        source: intrinsics.source,
        confidence: intrinsics.confidence,
      );
    }

    // 4. Convert pixel points to normalized rays (K^-1 * [u, v, 1]^T)
    final norm1 = <Point2D>[];
    final norm2 = <Point2D>[];
    for (int i = 0; i < n; i++) {
      norm1.add(intrinsics.pixelToNormalized(points1[i].x, points1[i].y));
      norm2.add(intrinsics.pixelToNormalized(points2[i].x, points2[i].y));
    }

    // Normalized threshold: convert pixel error threshold to normalized plane
    final avgFocal = (intrinsics.fx + intrinsics.fy) / 2.0;
    final normThresh = ransacThresholdPx / avgFocal;
    final normThreshSq = normThresh * normThresh;

    // 5. RANSAC Loop for Essential Matrix
    List<List<double>>? bestE;
    List<int> bestInliers = [];
    final random = math.Random(42);

    for (int it = 0; it < ransacIterations; it++) {
      final sampleIndices = <int>{};
      while (sampleIndices.length < 8) {
        sampleIndices.add(random.nextInt(n));
      }
      final sampleList = sampleIndices.toList();

      final s1 = sampleList.map((i) => norm1[i]).toList();
      final s2 = sampleList.map((i) => norm2[i]).toList();

      final candidateE = _computeEssential8Point(s1, s2);
      if (candidateE == null) continue;

      final currentInliers = <int>[];
      for (int i = 0; i < n; i++) {
        final d = _sampsonDistanceSq(candidateE, norm1[i], norm2[i]);
        if (d < normThreshSq) {
          currentInliers.add(i);
        }
      }

      if (currentInliers.length > bestInliers.length) {
        bestInliers = currentInliers;
        bestE = candidateE;
        if (bestInliers.length >= (n * 0.95).toInt()) break;
      }
    }

    if (bestE == null) {
      return RelativePoseResult.essentialMatFailed(
        totalCorrespondences: n,
        reason: 'RANSAC was unable to find an Essential matrix hypothesis.',
        source: intrinsics.source,
        confidence: intrinsics.confidence,
      );
    }

    // Refine E on inliers if we have >= 8 inliers
    if (bestInliers.length >= 8) {
      final inlierNorm1 = bestInliers.map((i) => norm1[i]).toList();
      final inlierNorm2 = bestInliers.map((i) => norm2[i]).toList();
      final refinedE = _computeEssential8Point(inlierNorm1, inlierNorm2);
      if (refinedE != null) {
        // Re-evaluate inliers with refined E
        final refinedInliers = <int>[];
        for (int i = 0; i < n; i++) {
          final d = _sampsonDistanceSq(refinedE, norm1[i], norm2[i]);
          if (d < normThreshSq) {
            refinedInliers.add(i);
          }
        }
        if (refinedInliers.length >= bestInliers.length) {
          bestE = refinedE;
          bestInliers = refinedInliers;
        }
      }
    }

    final inlierRatio = bestInliers.length / n.toDouble();
    if (bestInliers.length < minInliers || inlierRatio < minInlierRatio) {
      return RelativePoseResult.insufficientInliers(
        inliers: bestInliers.length,
        minRequired: minInliers,
        total: n,
        inlierRatio: inlierRatio,
        source: intrinsics.source,
        confidence: intrinsics.confidence,
      );
    }

    // 6. Decompose Essential Matrix into 4 (R, t) hypotheses
    final hypotheses = _decomposeEssentialMatrix(bestE);
    if (hypotheses.isEmpty) {
      return RelativePoseResult.essentialMatFailed(
        totalCorrespondences: n,
        reason: 'SVD decomposition of Essential matrix failed.',
        source: intrinsics.source,
        confidence: intrinsics.confidence,
      );
    }

    // 7. Cheirality test: Triangulate inlier points for each hypothesis
    int bestHypothesisIdx = -1;
    int maxPositiveDepthCount = 0;
    final inlierN1 = bestInliers.map((i) => norm1[i]).toList();
    final inlierN2 = bestInliers.map((i) => norm2[i]).toList();

    for (int h = 0; h < hypotheses.length; h++) {
      final hyp = hypotheses[h];
      int positiveCount = 0;
      for (int i = 0; i < inlierN1.length; i++) {
        final pt3d = _triangulatePointDlt(hyp.r, hyp.t, inlierN1[i], inlierN2[i]);
        if (pt3d != null) {
          final z1 = pt3d[2];
          final z2 = hyp.r[2][0] * pt3d[0] +
              hyp.r[2][1] * pt3d[1] +
              hyp.r[2][2] * pt3d[2] +
              hyp.t[2];
          if (z1 > 1e-4 && z2 > 1e-4) {
            positiveCount++;
          }
        }
      }
      if (positiveCount > maxPositiveDepthCount) {
        maxPositiveDepthCount = positiveCount;
        bestHypothesisIdx = h;
      }
    }

    final positiveDepthRatio = bestInliers.isNotEmpty
        ? maxPositiveDepthCount / bestInliers.length.toDouble()
        : 0.0;

    if (bestHypothesisIdx < 0 || positiveDepthRatio < minPositiveDepthRatio) {
      return RelativePoseResult.cheiralityFailed(
        triangulatedCount: bestInliers.length,
        positiveDepthRatio: positiveDepthRatio,
        minRequiredRatio: minPositiveDepthRatio,
        inliers: bestInliers.length,
        total: n,
        source: intrinsics.source,
        confidence: intrinsics.confidence,
      );
    }

    final selectedHyp = hypotheses[bestHypothesisIdx];

    // 8. Compute Euler angles (Roll, Pitch, Yaw in degrees) from R
    final euler = _rotationMatrixToEulerDegrees(selectedHyp.r);

    // 9. Angular parallax calculation using viewing rays aligned to common coordinate frame (Camera 2)
    // Ray 1 rotated into Camera 2 reference frame: r1_c2 = R * [p1.x, p1.y, 1.0]^T
    double sumAngularParallaxDeg = 0.0;
    for (final idx in bestInliers) {
      final p1 = norm1[idx];
      final p2 = norm2[idx];
      final r1Rotated = _multMatVec(selectedHyp.r, [p1.x, p1.y, 1.0], 1.0);
      final dot = r1Rotated[0] * p2.x + r1Rotated[1] * p2.y + r1Rotated[2] * 1.0;
      final len1 = math.sqrt(r1Rotated[0] * r1Rotated[0] + r1Rotated[1] * r1Rotated[1] + r1Rotated[2] * r1Rotated[2]);
      final len2 = math.sqrt(p2.x * p2.x + p2.y * p2.y + 1.0);
      final cosAngle = (dot / (len1 * len2)).clamp(-1.0, 1.0);
      sumAngularParallaxDeg += math.acos(cosAngle) * 180.0 / math.pi;
    }
    final avgAngularParallax = sumAngularParallaxDeg / bestInliers.length;

    return RelativePoseResult.success(
      rotationMatrix: selectedHyp.r,
      translationUnitVector: selectedHyp.t,
      rollDeg: euler[0],
      pitchDeg: euler[1],
      yawDeg: euler[2],
      inliersCount: bestInliers.length,
      totalCorrespondences: n,
      inlierRatio: inlierRatio,
      averageParallaxPx: meanParallax,
      averageParallaxDeg: avgAngularParallax,
      triangulatedPointsCount: bestInliers.length,
      positiveDepthRatio: positiveDepthRatio,
      intrinsicsSource: intrinsics.source,
      intrinsicsConfidence: intrinsics.confidence,
      algorithm: 'Normalized-8pt-JacobiSVD-RANSAC',
    );
  }

  /// 8-Point Algorithm for Essential Matrix in normalized coordinates using Jacobi eigendecomposition.
  static List<List<double>>? _computeEssential8Point(
      List<Point2D> pts1, List<Point2D> pts2) {
    final count = math.min(pts1.length, pts2.length);
    if (count < 8) return null;

    final ata = List.generate(9, (_) => List.filled(9, 0.0));

    for (int i = 0; i < count; i++) {
      final x1 = pts1[i].x;
      final y1 = pts1[i].y;
      final x2 = pts2[i].x;
      final y2 = pts2[i].y;

      final a = [
        x2 * x1,
        x2 * y1,
        x2,
        y2 * x1,
        y2 * y1,
        y2,
        x1,
        y1,
        1.0,
      ];

      for (int r = 0; r < 9; r++) {
        for (int c = 0; c < 9; c++) {
          ata[r][c] += a[r] * a[c];
        }
      }
    }

    // Eigendecomposition of A^T * A.
    // The eigenvector corresponding to the smallest eigenvalue gives E.
    final eig = _eigenSymmetricJacobi(ata, 9);
    // index 0 has the smallest eigenvalue
    final eVec = List.generate(9, (r) => eig.eigenvectors[r][0]);

    var eMat = [
      [eVec[0], eVec[1], eVec[2]],
      [eVec[3], eVec[4], eVec[5]],
      [eVec[6], eVec[7], eVec[8]],
    ];

    eMat = _projectToEssentialSpace(eMat);
    return eMat;
  }

  /// Sampson distance squared for epipolar geometry verification.
  static double _sampsonDistanceSq(
      List<List<double>> eMat, Point2D p1, Point2D p2) {
    final ex1 = [
      eMat[0][0] * p1.x + eMat[0][1] * p1.y + eMat[0][2],
      eMat[1][0] * p1.x + eMat[1][1] * p1.y + eMat[1][2],
      eMat[2][0] * p1.x + eMat[2][1] * p1.y + eMat[2][2],
    ];

    final num = p2.x * ex1[0] + p2.y * ex1[1] + ex1[2];
    final numSq = num * num;

    final etx2 = [
      eMat[0][0] * p2.x + eMat[1][0] * p2.y + eMat[2][0],
      eMat[0][1] * p2.x + eMat[1][1] * p2.y + eMat[2][1],
    ];

    final denom = ex1[0] * ex1[0] +
        ex1[1] * ex1[1] +
        etx2[0] * etx2[0] +
        etx2[1] * etx2[1];

    if (denom < 1e-12) return 9999.0;
    return numSq / denom;
  }

  /// Projects a 3x3 matrix into the Essential matrix manifold by enforcing singular values [1, 1, 0].
  static List<List<double>> _projectToEssentialSpace(List<List<double>> eMat) {
    final svd = _svd3x3(eMat);
    final uMat = svd.u;
    final vtMat = svd.vt;

    final result = List.generate(3, (_) => List.filled(3, 0.0));
    for (int r = 0; r < 3; r++) {
      for (int c = 0; c < 3; c++) {
        result[r][c] = uMat[r][0] * vtMat[0][c] + uMat[r][1] * vtMat[1][c];
      }
    }
    return result;
  }

  /// Decomposes Essential matrix E into 4 possible (R, t) hypotheses using Hartley & Zisserman formulation.
  static List<_PoseHypothesis> _decomposeEssentialMatrix(List<List<double>> eMat) {
    final svd = _svd3x3(eMat);
    final uMat = svd.u;
    final vtMat = svd.vt;

    final wMat = [
      [0.0, -1.0, 0.0],
      [1.0, 0.0, 0.0],
      [0.0, 0.0, 1.0],
    ];

    final wtMat = [
      [0.0, 1.0, 0.0],
      [-1.0, 0.0, 0.0],
      [0.0, 0.0, 1.0],
    ];

    var r1 = _mult3x3(_mult3x3(uMat, wMat), vtMat);
    var r2 = _mult3x3(_mult3x3(uMat, wtMat), vtMat);

    if (_det3x3(r1) < 0) {
      r1 = List.generate(3, (r) => List.generate(3, (c) => -r1[r][c]));
    }
    if (_det3x3(r2) < 0) {
      r2 = List.generate(3, (r) => List.generate(3, (c) => -r2[r][c]));
    }

    final tx = uMat[0][2];
    final ty = uMat[1][2];
    final tz = uMat[2][2];
    final norm = math.sqrt(tx * tx + ty * ty + tz * tz);
    final t1 = norm > 1e-9 ? [tx / norm, ty / norm, tz / norm] : [0.0, 0.0, 1.0];
    final t2 = [-t1[0], -t1[1], -t1[2]];

    return [
      _PoseHypothesis(r: r1, t: t1),
      _PoseHypothesis(r: r1, t: t2),
      _PoseHypothesis(r: r2, t: t1),
      _PoseHypothesis(r: r2, t: t2),
    ];
  }

  /// DLT Triangulation of a single 3D point given relative pose [R | t] and normalized rays.
  static List<double>? _triangulatePointDlt(
    List<List<double>> rot,
    List<double> trans,
    Point2D p1,
    Point2D p2,
  ) {
    final p20 = [rot[0][0], rot[0][1], rot[0][2], trans[0]];
    final p21 = [rot[1][0], rot[1][1], rot[1][2], trans[1]];
    final p22 = [rot[2][0], rot[2][1], rot[2][2], trans[2]];

    final aMat = [
      [-1.0, 0.0, p1.x, 0.0],
      [0.0, -1.0, p1.y, 0.0],
      [
        p2.x * p22[0] - p20[0],
        p2.x * p22[1] - p20[1],
        p2.x * p22[2] - p20[2],
        p2.x * p22[3] - p20[3]
      ],
      [
        p2.y * p22[0] - p21[0],
        p2.y * p22[1] - p21[1],
        p2.y * p22[2] - p21[2],
        p2.y * p22[3] - p21[3]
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
    return [xVec[0] / w, xVec[1] / w, xVec[2] / w];
  }

  /// Converts a 3x3 rotation matrix to Euler angles [Roll, Pitch, Yaw] in degrees.
  /// Camera coordinate convention: +Z forward, +Y down, +X right.
  /// - Yaw: rotation around Y (horizontal pan / heading)
  /// - Pitch: rotation around X (vertical tilt)
  /// - Roll: rotation around Z (in-plane tilt)
  static List<double> _rotationMatrixToEulerDegrees(List<List<double>> rot) {
    final r00 = rot[0][0];
    final r02 = rot[0][2];
    final r10 = rot[1][0];
    final r12 = rot[1][2];
    final r22 = rot[2][2];

    final yaw = math.atan2(r02, r22) * 180.0 / math.pi;
    final pitch = math.atan2(-r12, math.sqrt(r02 * r02 + r22 * r22)) * 180.0 / math.pi;
    final roll = math.atan2(r10, r00) * 180.0 / math.pi;

    return [roll, pitch, yaw];
  }

  // --- Linear Algebra Utilities ---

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

  /// Robust SVD for 3x3 matrix: A = U * S * Vt
  static _SvdResult _svd3x3(List<List<double>> aMat) {
    // Form A^T * A (3x3)
    final ata = List.generate(3, (_) => List.filled(3, 0.0));
    for (int r = 0; r < 3; r++) {
      for (int c = 0; c < 3; c++) {
        ata[r][c] = aMat[0][r] * aMat[0][c] + aMat[1][r] * aMat[1][c] + aMat[2][r] * aMat[2][c];
      }
    }

    final eig = _eigenSymmetricJacobi(ata, 3);
    // Sort descending for SVD
    final idx = [2, 1, 0]; // since _eigenSymmetricJacobi sorts ascending

    final s = [
      math.sqrt(math.max(0.0, eig.eigenvalues[idx[0]])),
      math.sqrt(math.max(0.0, eig.eigenvalues[idx[1]])),
      math.sqrt(math.max(0.0, eig.eigenvalues[idx[2]])),
    ];

    // V columns
    final v0 = List.generate(3, (r) => eig.eigenvectors[r][idx[0]]);
    final v1 = List.generate(3, (r) => eig.eigenvectors[r][idx[1]]);
    var v2 = _crossProduct(v0, v1); // ensure det(V) = 1

    final vtMat = [
      [v0[0], v0[1], v0[2]],
      [v1[0], v1[1], v1[2]],
      [v2[0], v2[1], v2[2]],
    ];

    // Compute U columns: u_i = (1 / sigma_i) * A * v_i
    final u0 = s[0] > 1e-7 ? _multMatVec(aMat, v0, 1.0 / s[0]) : [1.0, 0.0, 0.0];
    final u1 = s[1] > 1e-7 ? _multMatVec(aMat, v1, 1.0 / s[1]) : [0.0, 1.0, 0.0];
    final u2 = _crossProduct(u0, u1); // ensure det(U) = 1

    final uMat = [
      [u0[0], u1[0], u2[0]],
      [u0[1], u1[1], u2[1]],
      [u0[2], u1[2], u2[2]],
    ];

    return _SvdResult(u: uMat, s: s, vt: vtMat);
  }

  static List<double> _crossProduct(List<double> a, List<double> b) {
    return [
      a[1] * b[2] - a[2] * b[1],
      a[2] * b[0] - a[0] * b[2],
      a[0] * b[1] - a[1] * b[0],
    ];
  }

  static List<double> _multMatVec(List<List<double>> m, List<double> v, double scale) {
    return [
      (m[0][0] * v[0] + m[0][1] * v[1] + m[0][2] * v[2]) * scale,
      (m[1][0] * v[0] + m[1][1] * v[1] + m[1][2] * v[2]) * scale,
      (m[2][0] * v[0] + m[2][1] * v[1] + m[2][2] * v[2]) * scale,
    ];
  }

  /// General Jacobi eigenvalue algorithm for N x N symmetric matrix.
  /// Returns eigenvalues sorted ASCENDING and corresponding eigenvectors as columns.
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

    // Sort ascending
    final idx = List.generate(n, (i) => i);
    idx.sort((a, b) => aMat[a][a].compareTo(aMat[b][b]));

    final sortedVals = idx.map((i) => aMat[i][i]).toList();
    final sortedVecs = List.generate(n, (r) => idx.map((c) => vMat[r][c]).toList());

    return _EigenResult(eigenvalues: sortedVals, eigenvectors: sortedVecs);
  }
}

class _PoseHypothesis {
  final List<List<double>> r;
  final List<double> t;

  const _PoseHypothesis({required this.r, required this.t});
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
