import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';
import '../models/building.dart';
import '../models/robot_state.dart';

/// Client interface for communicating with ROS 2 + Nav2 + SLAM Toolbox FastAPI bridge.
class RoboticsApiClient extends ChangeNotifier {
  static RoboticsApiClient? _instance;
  static RoboticsApiClient get instance => _instance ??= RoboticsApiClient._();

  RoboticsApiClient._();

  String _baseUrl = 'http://192.168.1.100:8000';
  ConnectionMode _mode = ConnectionMode.demo;
  bool _isConnected = false;
  String _lastStatusMessage = 'Running in Offline Demo Mode';
  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSubscription;

  final StreamController<RobotPose> _poseStreamController =
      StreamController<RobotPose>.broadcast();

  String get baseUrl => _baseUrl;
  ConnectionMode get mode => _mode;
  bool get isConnected => _isConnected;
  bool get isDemoMode => _mode == ConnectionMode.demo;
  String get lastStatusMessage => _lastStatusMessage;
  Stream<RobotPose> get poseStream => _poseStreamController.stream;

  void setBaseUrl(String url) {
    var cleaned = url.trim();
    if (cleaned.endsWith('/')) {
      cleaned = cleaned.substring(0, cleaned.length - 1);
    }
    _baseUrl = cleaned;
    notifyListeners();
  }

  void setMode(ConnectionMode mode) {
    _mode = mode;
    if (_mode == ConnectionMode.demo) {
      _disconnectWebSocket();
      _isConnected = false;
      _lastStatusMessage = 'Running in Offline Demo Mode';
    }
    notifyListeners();
  }

  /// Pings backend health endpoint to check connection.
  Future<bool> checkHealth() async {
    if (_mode == ConnectionMode.demo) {
      _lastStatusMessage = 'Offline Demo Mode (No robot connected)';
      return false;
    }

    try {
      final response = await http
          .get(Uri.parse('$_baseUrl/api/v1/health'))
          .timeout(const Duration(seconds: 3));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        _isConnected = true;
        _lastStatusMessage =
            'Connected to ROS 2: ${data['ros_status'] ?? 'Ready'} (${data['robot_name'] ?? 'Robot'})';
        notifyListeners();
        return true;
      } else {
        _isConnected = false;
        _lastStatusMessage = 'Backend error (${response.statusCode})';
        notifyListeners();
        return false;
      }
    } catch (e) {
      _isConnected = false;
      _lastStatusMessage = 'Cannot connect to $_baseUrl. Make sure FastAPI is running.';
      notifyListeners();
      return false;
    }
  }

  /// Fetches building map from FastAPI backend if available.
  Future<Building?> fetchRemoteBuilding() async {
    if (!_isConnected) return null;
    try {
      final response = await http
          .get(Uri.parse('$_baseUrl/api/v1/building'))
          .timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        return Building.fromJson(data);
      }
    } catch (e) {
      debugPrint('Failed to fetch remote building: $e');
    }
    return null;
  }

  /// Sends navigation goal command to ROS 2 Nav2.
  Future<bool> sendNav2Goal({
    required String targetNodeId,
    required double targetX,
    required double targetY,
    required String floorId,
  }) async {
    if (!_isConnected) return false;
    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/api/v1/navigation/start'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'target_node_id': targetNodeId,
          'x': targetX,
          'y': targetY,
          'floor_id': floorId,
        }),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('Error sending Nav2 goal: $e');
      return false;
    }
  }

  /// Connects to real-time telemetry WebSocket from ROS 2 SLAM Toolbox.
  void connectTelemetryStream() {
    if (_mode == ConnectionMode.demo) return;
    _disconnectWebSocket();

    try {
      final wsUrl = '${_baseUrl.replaceFirst('http', 'ws')}/ws/robot-pose';
      _wsChannel = WebSocketChannel.connect(Uri.parse(wsUrl));

      _wsSubscription = _wsChannel?.stream.listen(
        (message) {
          try {
            final data = json.decode(message as String);
            final pose = RobotPose.fromJson(data);
            _poseStreamController.add(pose);
          } catch (e) {
            debugPrint('Error parsing robot pose: $e');
          }
        },
        onError: (error) {
          debugPrint('WebSocket error: $error');
          _isConnected = false;
          _lastStatusMessage = 'WebSocket disconnected';
          notifyListeners();
        },
        onDone: () {
          debugPrint('WebSocket closed');
        },
      );
    } catch (e) {
      debugPrint('Failed to open WebSocket: $e');
    }
  }

  void _disconnectWebSocket() {
    _wsSubscription?.cancel();
    _wsSubscription = null;
    _wsChannel?.sink.close();
    _wsChannel = null;
  }

  @override
  void dispose() {
    _disconnectWebSocket();
    _poseStreamController.close();
    super.dispose();
  }
}
