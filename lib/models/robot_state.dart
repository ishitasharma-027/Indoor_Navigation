import 'dart:ui';

/// Connection mode between phone and navigation system.
enum ConnectionMode {
  demo, // Fully offline simulated robot
  robot, // Connected to ROS 2 + Nav2 + SLAM Toolbox FastAPI bridge
}

/// Navigation lifecycle status.
enum NavigationStatus {
  idle,
  planning,
  navigating,
  paused,
  floorTransition,
  completed,
  error,
}

/// Pose and telemetry of the robot or user tracking marker.
class RobotPose {
  final double x;
  final double y;
  final double theta; // Heading in radians (0 = pointing right / East)
  final String floorId;
  final double speedMetersPerSec;
  final double batteryPercent;
  final DateTime timestamp;

  const RobotPose({
    required this.x,
    required this.y,
    required this.theta,
    required this.floorId,
    this.speedMetersPerSec = 0.0,
    this.batteryPercent = 94.0,
    required this.timestamp,
  });

  Offset get position => Offset(x, y);

  factory RobotPose.initial(String floorId, Offset position) {
    return RobotPose(
      x: position.dx,
      y: position.dy,
      theta: 0.0,
      floorId: floorId,
      timestamp: DateTime.now(),
    );
  }

  factory RobotPose.fromJson(Map<String, dynamic> json) {
    return RobotPose(
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      theta: (json['theta'] as num?)?.toDouble() ?? 0.0,
      floorId: json['floor_id'] as String? ?? 'floor_g',
      speedMetersPerSec: (json['speed'] as num?)?.toDouble() ?? 0.0,
      batteryPercent: (json['battery'] as num?)?.toDouble() ?? 100.0,
      timestamp: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'x': x,
        'y': y,
        'theta': theta,
        'floor_id': floorId,
        'speed': speedMetersPerSec,
        'battery': batteryPercent,
      };

  RobotPose copyWith({
    double? x,
    double? y,
    double? theta,
    String? floorId,
    double? speedMetersPerSec,
    double? batteryPercent,
    DateTime? timestamp,
  }) {
    return RobotPose(
      x: x ?? this.x,
      y: y ?? this.y,
      theta: theta ?? this.theta,
      floorId: floorId ?? this.floorId,
      speedMetersPerSec: speedMetersPerSec ?? this.speedMetersPerSec,
      batteryPercent: batteryPercent ?? this.batteryPercent,
      timestamp: timestamp ?? this.timestamp,
    );
  }
}
