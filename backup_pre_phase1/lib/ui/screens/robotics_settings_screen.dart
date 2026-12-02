import 'package:flutter/material.dart';
import '../../models/robot_state.dart';
import '../../services/robotics_api_client.dart';
import '../theme/app_colors.dart';

/// Robotics Settings & Architecture Inspector for ROS 2 / SLAM Toolbox / Nav2 bridge.
class RoboticsSettingsScreen extends StatefulWidget {
  const RoboticsSettingsScreen({super.key});

  @override
  State<RoboticsSettingsScreen> createState() => _RoboticsSettingsScreenState();
}

class _RoboticsSettingsScreenState extends State<RoboticsSettingsScreen> {
  final RoboticsApiClient _client = RoboticsApiClient.instance;
  late final TextEditingController _urlController;
  bool _isTesting = false;
  String? _testResult;
  bool _testSuccess = false;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: _client.baseUrl);
    _client.addListener(_onClientUpdated);
  }

  @override
  void dispose() {
    _client.removeListener(_onClientUpdated);
    _urlController.dispose();
    super.dispose();
  }

  void _onClientUpdated() {
    if (mounted) setState(() {});
  }

  Future<void> _testConnection() async {
    setState(() {
      _isTesting = true;
      _testResult = null;
    });

    _client.setBaseUrl(_urlController.text);
    _client.setMode(ConnectionMode.robot);

    final success = await _client.checkHealth();

    setState(() {
      _isTesting = false;
      _testSuccess = success;
      _testResult = _client.lastStatusMessage;
    });

    if (success) {
      _client.connectTelemetryStream();
    }
  }

  void _switchToDemoMode() {
    _client.setMode(ConnectionMode.demo);
    setState(() {
      _testResult = 'Switched to Offline Simulation Mode (Demo Mode)';
      _testSuccess = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Robotics & SLAM Architecture'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Mode Banner
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _client.isDemoMode
                    ? Colors.amber.shade50
                    : Colors.green.shade50,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _client.isDemoMode
                      ? Colors.amber.shade400
                      : Colors.green.shade400,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    _client.isDemoMode
                        ? Icons.laptop_chromebook_rounded
                        : Icons.smart_toy_rounded,
                    color: _client.isDemoMode
                        ? Colors.amber.shade900
                        : Colors.green.shade900,
                    size: 32,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _client.isDemoMode
                              ? 'Standalone Demo Mode (Active)'
                              : 'Connected to ROS 2 Nav2',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: _client.isDemoMode
                                ? Colors.amber.shade900
                                : Colors.green.shade900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _client.isDemoMode
                              ? 'Operating completely offline. No robot hardware, ROS 2, or internet connection required.'
                              : _client.lastStatusMessage,
                          style: TextStyle(
                            fontSize: 12,
                            color: _client.isDemoMode
                                ? Colors.amber.shade900
                                : Colors.green.shade900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // FastAPI Server Config Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'FastAPI / ROS 2 Bridge Endpoint',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Specify IP address of the PC running Gazebo & the Python bridge server.',
                      style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 14),

                    TextField(
                      controller: _urlController,
                      decoration: const InputDecoration(
                        labelText: 'Bridge Base URL',
                        hintText: 'http://192.168.1.100:8000',
                        prefixIcon: Icon(Icons.link_rounded),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 14),

                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            icon: _isTesting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      valueColor: AlwaysStoppedAnimation(Colors.white),
                                    ),
                                  )
                                : const Icon(Icons.wifi_find_rounded),
                            label: const Text('Test Connection'),
                            onPressed: _isTesting ? null : _testConnection,
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: _switchToDemoMode,
                          child: const Text('Use Demo Mode'),
                        ),
                      ],
                    ),

                    if (_testResult != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _testSuccess
                              ? Colors.green.shade50
                              : Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _testSuccess
                                ? Colors.green.shade200
                                : Colors.red.shade200,
                          ),
                        ),
                        child: Text(
                          _testResult!,
                          style: TextStyle(
                            fontSize: 12,
                            color: _testSuccess
                                ? Colors.green.shade900
                                : Colors.red.shade900,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // Robotics Pipeline Architecture Card
            const Text(
              'End-to-End Robotics System Pipeline',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 10),

            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    _buildPipelineStep(
                      step: '1',
                      title: 'Gazebo Simulation (ROS 2 Humble / Iron)',
                      desc:
                          'Simulates mobile robot kinematics (TurtleBot4 / customized AMR), lidar scans, and wheel odometry in a college building world.',
                      icon: Icons.view_in_ar_rounded,
                    ),
                    _buildPipelineConnector(),
                    _buildPipelineStep(
                      step: '2',
                      title: 'Simulated 2D LiDAR Scan',
                      desc:
                          'Publishes sensor_msgs/LaserScan on /scan topic with 360-degree field-of-view and obstacle detection.',
                      icon: Icons.radar_rounded,
                    ),
                    _buildPipelineConnector(),
                    _buildPipelineStep(
                      step: '3',
                      title: 'SLAM Toolbox (Localization & Mapping)',
                      desc:
                          'Performs synchronous/asynchronous 2D graph SLAM, generating occupancy grid (/map) and providing amcl/slam robot pose.',
                      icon: Icons.map_rounded,
                    ),
                    _buildPipelineConnector(),
                    _buildPipelineStep(
                      step: '4',
                      title: 'Nav2 (Navigation Stack)',
                      desc:
                          'Computes intra-floor global and local paths using NavFn/DWB planners, executing collision avoidance.',
                      icon: Icons.alt_route_rounded,
                    ),
                    _buildPipelineConnector(),
                    _buildPipelineStep(
                      step: '5',
                      title: 'FastAPI Python Integration Bridge',
                      desc:
                          'Subscribes to ROS 2 topics (/amcl_pose, /map, /nav_status) and exposes REST endpoints & WebSockets.',
                      icon: Icons.api_rounded,
                    ),
                    _buildPipelineConnector(),
                    _buildPipelineStep(
                      step: '6',
                      title: 'Flutter Android App (Indoor Nav)',
                      desc:
                          'Renders multi-floor 2D maps, performs inter-floor A* routing, guides users, and streams real-time pose.',
                      icon: Icons.phone_android_rounded,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPipelineStep({
    required String step,
    required String title,
    required String desc,
    required IconData icon,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 16,
          backgroundColor: AppColors.primaryLight,
          foregroundColor: AppColors.primary,
          child: Text(
            step,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 16, color: AppColors.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                desc,
                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPipelineConnector() {
    return Container(
      margin: const EdgeInsets.only(left: 15, top: 4, bottom: 4),
      height: 18,
      width: 2,
      color: const Color(0xFFCBD5E1),
    );
  }
}
