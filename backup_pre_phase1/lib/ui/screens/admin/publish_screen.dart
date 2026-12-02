import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../services/building_repository.dart';
import '../../../services/supabase_service.dart';
import '../../../services/sync_service.dart';

/// Screen for managing map draft versions, reviewing change logs, and publishing updates to Android visitors.
class PublishScreen extends StatefulWidget {
  final Building building;

  const PublishScreen({super.key, required this.building});

  @override
  State<PublishScreen> createState() => _PublishScreenState();
}

class _PublishScreenState extends State<PublishScreen> {
  final SupabaseService _supabase = SupabaseService.instance;
  final BuildingRepository _repo = BuildingRepository.instance;
  final SyncService _sync = SyncService.instance;

  late Building _building;
  final TextEditingController _summaryCtrl =
      TextEditingController(text: 'Updated corridor waypoints and visual landmarks');

  bool _isPublishing = false;
  String? _statusMessage;
  int? _remoteVersion;

  @override
  void initState() {
    super.initState();
    _building = widget.building;
    _checkRemoteVersion();
  }

  @override
  void dispose() {
    _summaryCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkRemoteVersion() async {
    final v = await _supabase.getLatestPublishedVersion(_building.id);
    if (mounted) setState(() => _remoteVersion = v);
  }

  Future<void> _saveDraftsLocally() async {
    setState(() => _isPublishing = true);
    try {
      final updated = _building.copyWith(isDraft: true);
      await _repo.saveBuilding(updated);
      setState(() {
        _building = updated;
        _isPublishing = false;
        _statusMessage = 'Drafts saved to local storage.';
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Changes saved as draft. Visitors will not see them until published.')),
        );
      }
    } catch (e) {
      setState(() {
        _isPublishing = false;
        _statusMessage = 'Error saving drafts: $e';
      });
    }
  }

  Future<void> _publishToVisitors() async {
    final summary = _summaryCtrl.text.trim();
    if (summary.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please provide a short change summary.')),
      );
      return;
    }

    setState(() {
      _isPublishing = true;
      _statusMessage = 'Publishing version to Supabase backend...';
    });

    try {
      int newVersion;
      if (_supabase.isConfigured && _supabase.isInitialized) {
        newVersion = await _supabase.publishBuilding(
          building: _building,
          changeSummary: summary,
        );
      } else {
        // Local sandbox publishing: increment version locally
        newVersion = _building.publishedVersion + 1;
      }

      final publishedBuilding = _building.copyWith(
        publishedVersion: newVersion,
        publishedAt: DateTime.now(),
        isDraft: false,
      );

      await _repo.saveBuilding(publishedBuilding);

      setState(() {
        _building = publishedBuilding;
        _remoteVersion = newVersion;
        _isPublishing = false;
        _statusMessage = 'Version $newVersion successfully published! Visitor devices will auto-sync.';
      });

      // Notify sync service
      await _sync.checkForUpdates(_building.id);

      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(Icons.check_circle_rounded, color: Color(0xFF10B981)),
                SizedBox(width: 10),
                Text('Map Published!'),
              ],
            ),
            content: Text(
              'Published Version: $newVersion\n\n'
              'All visitor Android applications subscribed to this building will automatically '
              'detect this new version, download updated floor maps and landmarks, and refresh their dashboards.',
            ),
            actions: [
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      setState(() {
        _isPublishing = false;
        _statusMessage = 'Publishing error: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        title: const Text('Save Drafts & Publish Map'),
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Current Version Status Card
            Card(
              color: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 24,
                          backgroundColor: const Color(0xFF2563EB).withValues(alpha: 0.2),
                          child: const Icon(Icons.cloud_upload_rounded, color: Color(0xFF60A5FA), size: 28),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _building.name,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                'Building Code: ${_building.code}',
                                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const Divider(color: Color(0xFF334155), height: 32),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildVersionInfo(
                          'Local Version',
                          'v${_building.publishedVersion}',
                          const Color(0xFF38BDF8),
                        ),
                        _buildVersionInfo(
                          'Remote Published',
                          _remoteVersion != null ? 'v$_remoteVersion' : 'Checking...',
                          const Color(0xFF34D399),
                        ),
                        _buildVersionInfo(
                          'Draft Edits',
                          _building.isDraft ? 'Pending' : 'Clean',
                          _building.isDraft ? Colors.amber : const Color(0xFF94A3B8),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // Publishing Workflow Description
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B).withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Atomic Publishing Workflow',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '1. Unfinished changes stay as drafts so visitors are not disrupted.\n'
                    '2. Publishing creates a frozen immutable snapshot with an incremented version number.\n'
                    '3. Android visitor apps detect the update via Supabase Realtime and download only modified assets.\n'
                    '4. No APK re-installation is required.',
                    style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 12, height: 1.5),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Change Summary Field
            TextField(
              controller: _summaryCtrl,
              maxLines: 2,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                labelText: 'Change Summary / Release Notes',
                labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                hintText: 'e.g. Added new AI lab landmarks, updated second floor corridor nodes',
                filled: true,
                fillColor: const Color(0xFF1E293B),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 20),

            if (_statusMessage != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F766E).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF14B8A6)),
                ),
                child: Text(_statusMessage!, style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
              const SizedBox(height: 20),
            ],

            // Action Buttons
            ElevatedButton.icon(
              icon: _isPublishing
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.publish_rounded),
              label: const Text('Publish New Version (Broadcast to Visitors)'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _isPublishing ? null : _publishToVisitors,
            ),
            const SizedBox(height: 12),

            OutlinedButton.icon(
              icon: const Icon(Icons.save_rounded),
              label: const Text('Save as Draft (Do Not Publish Yet)'),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF94A3B8),
                side: const BorderSide(color: Color(0xFF475569)),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _isPublishing ? null : _saveDraftsLocally,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVersionInfo(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.bold),
        ),
      ],
    );
  }
}
