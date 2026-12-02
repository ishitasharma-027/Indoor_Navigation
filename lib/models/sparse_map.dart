import 'dart:typed_data';
import 'keyframe.dart';
import 'map_point.dart';

/// Represents the persistent sparse 3D landmark map in monocular SLAM.
///
/// Features bounded point and keyframe retention to prevent unbounded memory growth.
class SparseMap {
  final Map<int, MapPoint> _points = {};
  final Map<int, KeyFrame> _keyframes = {};

  final int maxMapPoints;
  final int maxKeyframes;

  int _nextPointId = 1;
  int _nextKeyframeId = 1;

  SparseMap({
    this.maxMapPoints = 800,
    this.maxKeyframes = 50,
  });

  Map<int, MapPoint> get points => Map.unmodifiable(_points);
  Map<int, KeyFrame> get keyframes => Map.unmodifiable(_keyframes);

  int get mapPointCount => _points.length;
  int get keyframeCount => _keyframes.length;

  int get nextPointId => _nextPointId++;
  int get nextKeyframeId => _nextKeyframeId++;

  void addMapPoint(MapPoint point) {
    if (_points.length >= maxMapPoints) {
      _pruneOldestOrWeakestPoints(1);
    }
    _points[point.id] = point;
  }

  void addKeyFrame(KeyFrame keyframe) {
    if (_keyframes.length >= maxKeyframes) {
      _pruneOldestKeyframe();
    }
    _keyframes[keyframe.id] = keyframe;
  }

  MapPoint? getMapPoint(int id) => _points[id];
  KeyFrame? getKeyFrame(int id) => _keyframes[id];

  void removeMapPoint(int id) {
    _points.remove(id);
    for (final kf in _keyframes.values) {
      kf.featureToMapPoint.removeWhere((_, mpId) => mpId == id);
    }
  }

  /// Prunes invalid map points and those with excessive reprojection error.
  int pruneOutliers({
    double maxReprojectionError = 3.5,
    int minObservationsForMature = 2,
    Duration matureAge = const Duration(seconds: 5),
  }) {
    final now = DateTime.now();
    final toRemove = <int>[];

    for (final mp in _points.values) {
      if (!mp.isValid) {
        toRemove.add(mp.id);
        continue;
      }

      if (mp.reprojectionError > maxReprojectionError) {
        toRemove.add(mp.id);
        continue;
      }

      // If point has been around longer than matureAge but has too few observations, prune it
      if (now.difference(mp.createdAt) > matureAge &&
          mp.observationCount < minObservationsForMature) {
        toRemove.add(mp.id);
      }
    }

    for (final id in toRemove) {
      removeMapPoint(id);
    }

    return toRemove.length;
  }

  /// Removes the weakest points to maintain bounded memory.
  void _pruneOldestOrWeakestPoints(int count) {
    if (_points.isEmpty) return;

    final sorted = _points.values.toList()
      ..sort((a, b) {
        // Prefer keeping points with higher observation count and lower error
        final scoreA = a.observationCount / (a.reprojectionError + 0.1);
        final scoreB = b.observationCount / (b.reprojectionError + 0.1);
        return scoreA.compareTo(scoreB);
      });

    for (int i = 0; i < count && i < sorted.length; i++) {
      removeMapPoint(sorted[i].id);
    }
  }

  /// Removes the oldest keyframe (excluding the initial reference Keyframe 1).
  void _pruneOldestKeyframe() {
    if (_keyframes.length <= 2) return;

    // Find oldest keyframe that is not ID 1
    final candidates = _keyframes.values.where((kf) => kf.id != 1).toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    if (candidates.isNotEmpty) {
      final toRemove = candidates.first;
      _keyframes.remove(toRemove.id);

      // Decrement observation counts on affected map points
      for (final mpId in toRemove.featureToMapPoint.values) {
        final mp = _points[mpId];
        if (mp != null) {
          mp.keyframeIds.remove(toRemove.id);
        }
      }
    }
  }

  /// Returns all active 3D point positions as a flat list: [X1, Y1, Z1, X2, Y2, Z2, ...].
  List<double> getFlattenedPositions() {
    final out = <double>[];
    for (final mp in _points.values) {
      if (mp.isValid) {
        out.addAll([mp.x, mp.y, mp.z]);
      }
    }
    return out;
  }

  /// Returns packed descriptors of all active map points.
  Uint8List getPackedDescriptors() {
    final validPoints = _points.values.where((mp) => mp.isValid).toList();
    final out = Uint8List(validPoints.length * 32);
    for (int i = 0; i < validPoints.length; i++) {
      final desc = validPoints[i].descriptor;
      for (int b = 0; b < 32 && b < desc.length; b++) {
        out[i * 32 + b] = desc[b];
      }
    }
    return out;
  }

  void clear() {
    _points.clear;
    _keyframes.clear;
    _nextPointId = 1;
    _nextKeyframeId = 1;
  }
}
