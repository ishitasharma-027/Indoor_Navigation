import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../models/nav_graph.dart';
import '../../../models/published_map.dart';
import '../../../services/a_star_router.dart';
import '../../../services/building_repository.dart';
import '../../../services/slam_service.dart';
import '../../../services/sync_service.dart';
import '../../widgets/interactive_map_view.dart';
import '../auth/admin_login_screen.dart';
import 'user_navigation_screen.dart';
import 'visitor_demo_walk_tab.dart';
import 'visitor_locate_me_tab.dart';

/// Screen 1B: User Dashboard for First-Time Building Visitors.
///
/// Strictly consumer-facing experience:
/// - 4 Visitor-only tabs: Floor Plan, Locate Me, Navigate, and Demo Walk
/// - No map editor or landmark modification controls shown to visitors
/// - Landmark matching is strictly used for determining visitor's exact location
/// - Admin access is protected behind the authenticated Admin Login screen
class UserHomeScreen extends StatefulWidget {
  const UserHomeScreen({super.key});

  @override
  State<UserHomeScreen> createState() => _UserHomeScreenState();
}

class _UserHomeScreenState extends State<UserHomeScreen> {
  final BuildingRepository _repo = BuildingRepository.instance;
  final SyncService _sync = SyncService.instance;
  final SlamService _slam = SlamService.instance;

  int _selectedTabIndex = 0;
  Building? _currentBuilding;
  List<Building> _allBuildings = [];
  String _activeFloorId = 'floor_g';
  String _searchQuery = '';
  String _selectedCategory = 'all';
  bool _isLoading = true;

  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final fallback = _repo.createFallbackBuilding();
    _currentBuilding = fallback;
    _allBuildings = [fallback];
    _activeFloorId = fallback.floors.isNotEmpty ? fallback.floors.first.id : 'floor_g';
    _isLoading = false;
    _loadData();
    _sync.addListener(_onSyncUpdate);
    _slam.addListener(_onSlamUpdate);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _sync.removeListener(_onSyncUpdate);
    _slam.removeListener(_onSlamUpdate);
    super.dispose();
  }

  void _onSlamUpdate() {
    if (mounted) setState(() {});
  }

  void _onSyncUpdate() {
    if (!mounted) return;
    if (_sync.status == SyncStatus.updated) {
      _loadData();
    } else {
      setState(() {});
    }
  }

  Future<void> _loadData() async {
    try {
      final buildings = await _repo.loadAllBuildings();
      final defaultBld = buildings.isNotEmpty ? buildings.first : _repo.createFallbackBuilding();

      if (mounted) {
        setState(() {
          _allBuildings = buildings;
          _currentBuilding = defaultBld;
          _activeFloorId = defaultBld.floors.isNotEmpty ? defaultBld.floors.first.id : 'floor_g';
          _isLoading = false;
        });
      }

      await _sync.initForBuilding(defaultBld.id);
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showBuildingPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF131D33),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.all(18),
              child: Text(
                'Select Campus Building',
                style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
            ..._allBuildings.map((b) => ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFF1E3A8A),
                    child: Icon(Icons.business_rounded, color: Color(0xFF60A5FA), size: 20),
                  ),
                  title: Text(b.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  subtitle: Text('Published v${b.publishedVersion} • ${b.floors.length} Floors',
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                  selected: b.id == _currentBuilding?.id,
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _currentBuilding = b;
                      _activeFloorId = b.floors.isNotEmpty ? b.floors.first.id : 'floor_g';
                    });
                    _sync.initForBuilding(b.id);
                  },
                )),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Floor get _currentFloor {
    if (_currentBuilding == null || _currentBuilding!.floors.isEmpty) {
      return _repo.createFallbackBuilding().floors.first;
    }
    return _currentBuilding!.getFloorById(_activeFloorId) ?? _currentBuilding!.floors.first;
  }

  List<Destination> _getFilteredDestinations() {
    if (_currentBuilding == null) return [];
    final allDests = <Destination>[];
    for (final f in _currentBuilding!.floors) {
      allDests.addAll(f.destinations);
    }

    return allDests.where((d) {
      final matchesQuery = _searchQuery.isEmpty ||
          d.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          d.category.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          d.description.toLowerCase().contains(_searchQuery.toLowerCase());

      final matchesCategory = _selectedCategory == 'all' ||
          d.category.toLowerCase() == _selectedCategory.toLowerCase();

      return matchesQuery && matchesCategory;
    }).toList();
  }

  void _startNavigationTo(Destination targetDest, [Destination? customStart]) {
    if (_currentBuilding == null) return;
    final bld = _currentBuilding!;
    final graph = NavGraph.fromBuilding(bld);

    final allDests = <Destination>[];
    for (final f in bld.floors) {
      allDests.addAll(f.destinations);
    }

    Destination startDest = customStart ??
        allDests.firstWhere(
          (d) => d.id == 'dest_g_entrance' || d.category == 'entrance',
          orElse: () => allDests.firstWhere(
            (d) => d.floorId == _activeFloorId,
            orElse: () => allDests.first,
          ),
        );

    // If starting from current confirmed visual pose
    if (customStart == null && _slam.currentPose != null && _slam.confidenceLevel.isConfirmed) {
      final pose = _slam.currentPose!;
      final floorDests = bld.getFloorById(pose.floorId)?.destinations ?? [];
      Destination? nearest;
      double minD = double.infinity;
      for (final d in floorDests) {
        final dist = math.sqrt(math.pow(pose.x - d.x, 2) + math.pow(pose.y - d.y, 2));
        if (dist < minD) {
          minD = dist;
          nearest = d;
        }
      }
      if (nearest != null && nearest.id != targetDest.id) {
        startDest = nearest;
      }
    }

    if (startDest.id == targetDest.id) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF1E293B),
          content: Text('You are already at "${targetDest.name}". Pick a different destination.'),
        ),
      );
      return;
    }

    try {
      final route = AStarRouter.findRoute(
        graph: graph,
        building: bld,
        startNodeId: startDest.nodeId,
        targetNodeId: targetDest.nodeId,
        startName: startDest.name,
        destName: targetDest.name,
      );

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => UserNavigationScreen(
            building: bld,
            initialFloorId: startDest.floorId,
            route: route,
            startDestination: startDest,
            targetDestination: targetDest,
          ),
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not calculate route: $e')),
      );
    }
  }

  void _locateVisitorWithCamera() {
    if (_currentBuilding == null) return;
    final bld = _currentBuilding!;

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF131D33),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF059669).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.center_focus_strong_rounded, color: Color(0xFF34D399), size: 24),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Camera Relocalization', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                        Text('Find your exact position using OpenCV camera frames', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text(
                'Point camera at room doors, elevators, or hallway signs to relocalize:',
                style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 12),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                icon: const Icon(Icons.camera_alt_rounded),
                label: const Text('Open Landmark Camera View'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () {
                  Navigator.pop(ctx);
                  setState(() => _selectedTabIndex = 1);
                },
              ),
              const SizedBox(height: 16),
              const Text(
                'Or simulate sighting a registered landmark anchor:',
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView(
                  shrinkWrap: true,
                  children: bld.floors.expand((f) => f.landmarks).map((lm) {
                    final fName = bld.getFloorById(lm.floorId)?.name ?? lm.floorId;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: ListTile(
                        tileColor: const Color(0xFF0A0F1D),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: const BorderSide(color: Color(0xFF1E293B)),
                        ),
                        dense: true,
                        leading: const CircleAvatar(
                          radius: 14,
                          backgroundColor: Color(0xFF1E3A8A),
                          child: Icon(Icons.location_on_rounded, color: Color(0xFF60A5FA), size: 16),
                        ),
                        title: Text(lm.name, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                        subtitle: Text('$fName • ${lm.keypointCount} Features', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10)),
                        trailing: const Icon(Icons.check_circle_outline_rounded, color: Color(0xFF38BDF8), size: 18),
                        onTap: () {
                          Navigator.pop(ctx);
                          _slam.relocalizeWithLandmark(lm);
                          setState(() => _activeFloorId = lm.floorId);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: const Color(0xFF065F46),
                              content: Text('📍 Located near "${lm.name}" on $fName! Select destination to navigate.'),
                              duration: const Duration(seconds: 4),
                              action: SnackBarAction(
                                label: 'Plan Route',
                                textColor: Colors.white,
                                onPressed: _showRoutePlannerDialog,
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showRoutePlannerDialog() {
    if (_currentBuilding == null) return;
    final bld = _currentBuilding!;
    final allDests = <Destination>[];
    for (final f in bld.floors) {
      allDests.addAll(f.destinations);
    }

    if (allDests.isEmpty) return;

    Destination startSelection = allDests.firstWhere(
      (d) => d.category == 'entrance',
      orElse: () => allDests.first,
    );

    // If visitor is already localized via OpenCV landmark matching, default start to their current position
    if (_slam.currentPose != null) {
      final pose = _slam.currentPose!;
      Destination? nearest;
      double minD = double.infinity;
      for (final d in allDests.where((d) => d.floorId == pose.floorId)) {
        final dist = math.sqrt(math.pow(pose.x - d.x, 2) + math.pow(pose.y - d.y, 2));
        if (dist < minD) {
          minD = dist;
          nearest = d;
        }
      }
      if (nearest != null) {
        startSelection = nearest;
      }
    }

    Destination targetSelection = allDests.lastWhere(
      (d) => d.id != startSelection.id,
      orElse: () => allDests.first,
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF131D33),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2563EB).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.route_rounded, color: Color(0xFF38BDF8), size: 24),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Plan Indoor Route', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold)),
                        Text('Calculates shortest path using A* navigation graph', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Start Location Dropdown
              const Text('Starting Location', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A0F1D),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF1E293B)),
                ),
                child: DropdownButton<Destination>(
                  value: startSelection,
                  isExpanded: true,
                  underline: const SizedBox(),
                  dropdownColor: const Color(0xFF131D33),
                  items: allDests.map((d) {
                    final fName = bld.getFloorById(d.floorId)?.name ?? d.floorId;
                    return DropdownMenuItem(
                      value: d,
                      child: Text('${d.name} ($fName)', style: const TextStyle(color: Colors.white, fontSize: 13)),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) setDialogState(() => startSelection = val);
                  },
                ),
              ),
              const SizedBox(height: 14),

              // Destination Dropdown
              const Text('Destination', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A0F1D),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF1E293B)),
                ),
                child: DropdownButton<Destination>(
                  value: targetSelection,
                  isExpanded: true,
                  underline: const SizedBox(),
                  dropdownColor: const Color(0xFF131D33),
                  items: allDests.map((d) {
                    final fName = bld.getFloorById(d.floorId)?.name ?? d.floorId;
                    return DropdownMenuItem(
                      value: d,
                      child: Text('${d.name} ($fName)', style: const TextStyle(color: Colors.white, fontSize: 13)),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) setDialogState(() => targetSelection = val);
                  },
                ),
              ),
              const SizedBox(height: 22),

              ElevatedButton.icon(
                icon: const Icon(Icons.navigation_rounded, color: Colors.white),
                label: const Text('Start Turn-by-Turn Navigation', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () {
                  Navigator.pop(ctx);
                  _startNavigationTo(targetSelection, startSelection);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading || _currentBuilding == null) {
      return const Scaffold(
        backgroundColor: Color(0xFF0A0F1D),
        body: Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8))),
      );
    }

    final bld = _currentBuilding!;

    // 4 Visitor-Only Tabs:
    // 0 = Floor Plan (2D Blueprint, room inspector, floor switcher)
    // 1 = Locate Me (OpenCV camera landmark matching ONLY for user location)
    // 2 = Navigate (Destination search, categories, and route calculation)
    // 3 = Demo Walk (Simulated walking preview)
    Widget currentTabBody;
    switch (_selectedTabIndex) {
      case 1:
        currentTabBody = VisitorLocateMeTab(
          building: bld,
          activeFloorId: _activeFloorId,
          onNavigateFromLandmark: (lm) {
            setState(() {
              _activeFloorId = lm.floorId;
              _selectedTabIndex = 2; // Switch to Navigate
            });
            _showRoutePlannerDialog();
          },
        );
        break;
      case 2:
        currentTabBody = _buildNavigateTabBody(bld);
        break;
      case 3:
        currentTabBody = VisitorDemoWalkTab(
          building: bld,
          initialFloorId: _activeFloorId,
        );
        break;
      case 0:
      default:
        currentTabBody = _buildExploreTabBody(bld);
        break;
    }

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F1D),
      body: currentTabBody,
      bottomNavigationBar: NavigationBarTheme(
        data: NavigationBarThemeData(
          backgroundColor: const Color(0xFF10172A),
          indicatorColor: const Color(0xFF2563EB).withValues(alpha: 0.3),
          labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
            final isSelected = states.contains(WidgetState.selected);
            return TextStyle(
              color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
              fontSize: 11,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            );
          }),
          iconTheme: WidgetStateProperty.resolveWith<IconThemeData>((states) {
            final isSelected = states.contains(WidgetState.selected);
            return IconThemeData(
              color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
              size: 22,
            );
          }),
        ),
        child: NavigationBar(
          selectedIndex: _selectedTabIndex,
          onDestinationSelected: (idx) {
            setState(() => _selectedTabIndex = idx);
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.map_outlined),
              selectedIcon: Icon(Icons.map_rounded),
              label: 'Floor Plan',
            ),
            NavigationDestination(
              icon: Icon(Icons.center_focus_strong_outlined),
              selectedIcon: Icon(Icons.center_focus_strong_rounded),
              label: 'Locate Me',
            ),
            NavigationDestination(
              icon: Icon(Icons.navigation_outlined),
              selectedIcon: Icon(Icons.navigation_rounded),
              label: 'Navigate',
            ),
            NavigationDestination(
              icon: Icon(Icons.play_circle_outline_rounded),
              selectedIcon: Icon(Icons.play_circle_rounded),
              label: 'Demo Walk',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNavigateTabBody(Building bld) {
    final filteredDests = _getFilteredDestinations();

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F1D),
      appBar: AppBar(
        backgroundColor: const Color(0xFF10172A),
        elevation: 0,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Navigate & Search', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
            Text('Find rooms, offices, departments, stairs & elevators', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Plan Route Action Banner
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF1E3A8A), Color(0xFF2563EB)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.route_rounded, color: Colors.white, size: 24),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Plan Custom Route', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                        Text('Select start location & destination', style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11)),
                      ],
                    ),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF1E3A8A),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      textStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                    onPressed: _showRoutePlannerDialog,
                    child: const Text('Plan Route'),
                  ),
                ],
              ),
            ),

            // Search Box
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: TextField(
                controller: _searchController,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                onChanged: (val) => setState(() => _searchQuery = val),
                decoration: InputDecoration(
                  hintText: 'Search rooms, labs, offices, stairs, elevators...',
                  hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                  prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 20),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, color: Color(0xFF64748B), size: 16),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: const Color(0xFF131D33),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF1E293B))),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF1E293B))),
                ),
              ),
            ),

            // Category Filter Chips
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  _buildCategoryChip('all', 'All Places'),
                  _buildCategoryChip('entrance', 'Entrances'),
                  _buildCategoryChip('laboratory', 'Labs'),
                  _buildCategoryChip('classroom', 'Classrooms'),
                  _buildCategoryChip('office', 'Offices'),
                  _buildCategoryChip('library', 'Library'),
                  _buildCategoryChip('staircase', 'Stairs'),
                  _buildCategoryChip('lift', 'Elevators'),
                ],
              ),
            ),

            // Destination Results List
            Expanded(
              child: _buildDestinationSearchResults(filteredDests),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExploreTabBody(Building bld) {
    final floor = _currentFloor;
    final filteredDests = _getFilteredDestinations();

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F1D),
      appBar: AppBar(
        backgroundColor: const Color(0xFF10172A),
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: _allBuildings.length > 1 ? _showBuildingPicker : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    bld.name,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  if (_allBuildings.length > 1)
                    const Icon(Icons.arrow_drop_down, color: Colors.white, size: 20),
                ],
              ),
            ),
            Text(
              'Indoor Navigation • Published Map v${bld.publishedVersion}',
              style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
            ),
          ],
        ),
        actions: [
          // Admin portal button (compatible with widget tests)
          TextButton.icon(
            icon: const Icon(Icons.admin_panel_settings_rounded, size: 18, color: Color(0xFF60A5FA)),
            label: const Text('Admin', style: TextStyle(color: Color(0xFF60A5FA), fontSize: 13, fontWeight: FontWeight.bold)),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AdminLoginScreen()),
              );
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          // 1. Sync & Floor Selector Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFF131D33),
              border: Border(bottom: BorderSide(color: Color(0xFF1E293B))),
            ),
            child: Row(
              children: [
                _buildSyncIcon(),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _sync.message,
                    style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11),
                  ),
                ),
                // Modern Floor Segmented Selector
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A0F1D),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF1E293B)),
                  ),
                  child: DropdownButton<String>(
                    value: _activeFloorId,
                    dropdownColor: const Color(0xFF131D33),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                    underline: const SizedBox(),
                    items: bld.floors.map((f) {
                      return DropdownMenuItem(
                        value: f.id,
                        child: Text(f.name),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) setState(() => _activeFloorId = val);
                    },
                  ),
                ),
              ],
            ),
          ),

          // 1b. Hero Banner: "Lost in the Building? Locate Me via Camera"
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF1E3A8A), Color(0xFF131D33)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF2563EB).withValues(alpha: 0.5)),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.2),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2563EB).withValues(alpha: 0.3),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.explore_rounded, color: Color(0xFF38BDF8), size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Lost in the building?',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                      Text(
                        _slam.confidenceLevel.isConfirmed
                            ? '📍 Confirmed: ${_slam.lastConfirmedLandmark?.name ?? "Landmark Match"}'
                            : 'Scan walls or doors with OpenCV to locate yourself.',
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                ElevatedButton.icon(
                  icon: const Icon(Icons.camera_alt_rounded, size: 13),
                  label: const Text('Locate Me'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    minimumSize: Size.zero,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: _locateVisitorWithCamera,
                ),
              ],
            ),
          ),

          // 2. Visitor Quick-Action Cards Row (Locate Me, Navigate, Demo Walk)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: _buildQuickActionButton(
                    icon: Icons.center_focus_strong_rounded,
                    label: 'Locate Me',
                    gradient: const [Color(0xFF059669), Color(0xFF10B981)],
                    onTap: () => setState(() => _selectedTabIndex = 1),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildQuickActionButton(
                    icon: Icons.navigation_rounded,
                    label: 'Navigate',
                    gradient: const [Color(0xFF2563EB), Color(0xFF38BDF8)],
                    onTap: () => setState(() => _selectedTabIndex = 2),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildQuickActionButton(
                    icon: Icons.play_circle_outline_rounded,
                    label: 'Demo Walk',
                    gradient: const [Color(0xFFD97706), Color(0xFFF59E0B)],
                    onTap: () => setState(() => _selectedTabIndex = 3),
                  ),
                ),
              ],
            ),
          ),

          // 3. Search Box for Destinations
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: TextField(
              controller: _searchController,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              onChanged: (val) => setState(() => _searchQuery = val),
              decoration: InputDecoration(
                hintText: 'Search rooms, labs, offices, stairs, elevators...',
                hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 20),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, color: Color(0xFF64748B), size: 16),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: const Color(0xFF131D33),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF1E293B))),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF1E293B))),
              ),
            ),
          ),

          // 4. Category Filter Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                _buildCategoryChip('all', 'All Places'),
                _buildCategoryChip('entrance', 'Entrances'),
                _buildCategoryChip('laboratory', 'Labs'),
                _buildCategoryChip('classroom', 'Classrooms'),
                _buildCategoryChip('office', 'Offices'),
                _buildCategoryChip('library', 'Library'),
                _buildCategoryChip('staircase', 'Stairs'),
                _buildCategoryChip('lift', 'Elevators'),
              ],
            ),
          ),
          const SizedBox(height: 4),

          // 5. Main Body: Split between Map & Destination Search List
          Expanded(
            child: _searchQuery.isNotEmpty || _selectedCategory != 'all'
                ? _buildDestinationSearchResults(filteredDests)
                : _buildMapAndQuickDestinations(floor),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFF2563EB),
        foregroundColor: Colors.white,
        icon: const Icon(Icons.explore_rounded),
        label: const Text('Plan Route', style: TextStyle(fontWeight: FontWeight.bold)),
        onPressed: _showRoutePlannerDialog,
      ),
    );
  }

  Widget _buildQuickActionButton({
    required IconData icon,
    required String label,
    required List<Color> gradient,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: gradient, begin: Alignment.topLeft, end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(color: gradient.first.withValues(alpha: 0.3), blurRadius: 6, offset: const Offset(0, 3)),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSyncIcon() {
    switch (_sync.status) {
      case SyncStatus.downloading:
        return const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
        );
      case SyncStatus.updated:
        return const Icon(Icons.check_circle_rounded, color: Color(0xFF34D399), size: 16);
      case SyncStatus.offlineCached:
        return const Icon(Icons.cloud_off_rounded, color: Colors.amber, size: 16);
      default:
        return const Icon(Icons.cloud_done_rounded, color: Color(0xFF34D399), size: 16);
    }
  }

  Widget _buildCategoryChip(String category, String label) {
    final isSelected = _selectedCategory == category;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: FilterChip(
        selected: isSelected,
        label: Text(label),
        selectedColor: const Color(0xFF2563EB),
        backgroundColor: const Color(0xFF131D33),
        side: BorderSide(color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF1E293B)),
        labelStyle: TextStyle(
          color: isSelected ? Colors.white : const Color(0xFF94A3B8),
          fontSize: 11,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        ),
        onSelected: (_) => setState(() => _selectedCategory = category),
      ),
    );
  }

  Widget _buildMapAndQuickDestinations(Floor floor) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final showPois = constraints.maxHeight >= 190;
        return Column(
          children: [
            // 2D Floor Map View Card
            Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF131D33),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF1E293B)),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 10, offset: const Offset(0, 4)),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    InteractiveMapView(
                      floor: floor,
                      showLandmarks: true,
                      onRoomTap: (room) {
                        final dest = floor.destinations.firstWhere(
                          (d) => d.name.toLowerCase() == room.name.toLowerCase(),
                          orElse: () => Destination(
                            id: 'temp_${room.id}',
                            name: room.name,
                            category: room.category,
                            floorId: floor.id,
                            nodeId: floor.nodes.first.id,
                            x: room.doorX,
                            y: room.doorY,
                            description: 'Room ${room.code}',
                          ),
                        );
                        _showDestinationModal(dest);
                      },
                      onLandmarkTap: (lm) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Row(
                              children: [
                                const Icon(Icons.camera_alt_rounded, color: Color(0xFF38BDF8), size: 18),
                                const SizedBox(width: 8),
                                Expanded(child: Text('Landmark: "${lm.name}" (Registered OpenCV visual anchor)')),
                              ],
                            ),
                            action: SnackBarAction(
                              label: 'Locate Me',
                              onPressed: () => setState(() => _selectedTabIndex = 1),
                            ),
                            duration: const Duration(seconds: 3),
                          ),
                        );
                      },
                    ),
                    // Floor indicator overlay badge
                    Positioned(
                      top: 10,
                      left: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: Text(
                          '${floor.name} • Tap rooms or landmarks',
                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Quick POIs horizontal scroll
            if (showPois)
              Container(
                height: 90,
                margin: const EdgeInsets.only(bottom: 4),
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                  scrollDirection: Axis.horizontal,
                  itemCount: floor.destinations.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (ctx, i) {
                    final dest = floor.destinations[i];
                    return _buildDestinationCard(dest);
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildDestinationCard(Destination dest) {
    return Container(
      width: 175,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF131D33),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1E293B)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.15), blurRadius: 4, offset: const Offset(0, 2)),
        ],
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: const Color(0xFF2563EB).withValues(alpha: 0.2),
            child: Icon(dest.iconData, color: const Color(0xFF60A5FA), size: 18),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  dest.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                ),
                Text(
                  dest.category.toUpperCase(),
                  style: const TextStyle(color: Color(0xFF64748B), fontSize: 9, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 24,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                    ),
                    onPressed: () => _startNavigationTo(dest),
                    child: const Text('Go', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDestinationSearchResults(List<Destination> results) {
    if (results.isEmpty) {
      return const Center(
        child: Text(
          'No destinations matching search criteria.',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: results.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final dest = results[i];
        final floor = _currentBuilding?.getFloorById(dest.floorId);
        return Card(
          color: const Color(0xFF131D33),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: Color(0xFF1E293B))),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: const Color(0xFF2563EB).withValues(alpha: 0.2),
              child: Icon(dest.iconData, color: const Color(0xFF60A5FA)),
            ),
            title: Text(dest.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            subtitle: Text(
              '${floor?.name ?? "Level 0"} • Category: ${dest.category}\n${dest.description}',
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
            ),
            trailing: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => _startNavigationTo(dest),
              child: const Text('Go', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        );
      },
    );
  }

  void _showDestinationModal(Destination dest) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF131D33),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: const Color(0xFF2563EB).withValues(alpha: 0.2),
                  radius: 24,
                  child: Icon(dest.iconData, color: const Color(0xFF60A5FA), size: 28),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(dest.name, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                      Text(dest.category.toUpperCase(), style: const TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (dest.description.isNotEmpty) ...[
              Text(dest.description, style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13)),
              const SizedBox(height: 20),
            ],
            ElevatedButton.icon(
              icon: const Icon(Icons.navigation_rounded),
              label: const Text('Start Navigation Here'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () {
                Navigator.pop(ctx);
                _startNavigationTo(dest);
              },
            ),
          ],
        ),
      ),
    );
  }
}
