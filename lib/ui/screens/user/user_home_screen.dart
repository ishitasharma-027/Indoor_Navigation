import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../models/nav_graph.dart';
import '../../../models/nav_route.dart';
import '../../../models/published_map.dart';
import '../../../models/visual_slam_state.dart';
import '../../../services/a_star_router.dart';
import '../../../services/building_repository.dart';
import '../../../services/slam_service.dart';
import '../../../services/sync_service.dart';
import '../../widgets/interactive_map_view.dart';
import 'user_navigation_screen.dart';
import 'visitor_demo_walk_tab.dart';
import '../../theme/app_colors.dart';
import '../../widgets/campus_theme_background.dart';

/// Screen 1B: User Dashboard for First-Time Building Visitors.
///
/// Strictly consumer-facing experience:
/// - 3 Visitor tabs: Floor Plan, Navigate, and Demo Walk
/// - Automatic live camera localization and directional guidance
/// - No separate locate-first workflow required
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

  // Shared navigation selection state kept consistent across Explore, Search, Demo Walk & Camera Nav
  Destination? _selectedStartDestination;
  Destination? _selectedTargetDestination;
  NavRoute? _selectedRoute;

  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final initialBld = _repo.currentBuilding ?? _repo.createFallbackBuilding();
    _currentBuilding = initialBld;
    _allBuildings = [initialBld];
    _activeFloorId = initialBld.floors.isNotEmpty ? initialBld.floors.first.id : 'floor_g';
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
          _selectedStartDestination = null;
          _selectedTargetDestination = null;
          _selectedRoute = null;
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
      backgroundColor: AppColors.surfaceDark,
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
                style: TextStyle(color: AppColors.textPrimary, fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
            ..._allBuildings.map((b) => ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: AppColors.surfaceElevated,
                    child: Icon(Icons.business_rounded, color: AppColors.emerald, size: 20),
                  ),
                  title: Text(b.name, style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold)),
                  subtitle: Text('Published v${b.publishedVersion} • ${b.floors.length} Floors',
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                  selected: b.id == _currentBuilding?.id,
                  onTap: () {
                    Navigator.pop(ctx);
                    _slam.clearNavigationState();
                    setState(() {
                      _currentBuilding = b;
                      _activeFloorId = b.floors.isNotEmpty ? b.floors.first.id : 'floor_g';
                      _selectedStartDestination = null;
                      _selectedTargetDestination = null;
                      _selectedRoute = null;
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

  bool _isFloorNavigable(String floorId) {
    final floor = _currentBuilding?.getFloorById(floorId);
    return floor != null && !floor.isDraft;
  }

  List<Destination> _getFilteredDestinations() {
    if (_currentBuilding == null) return [];
    final allDests = <Destination>[];
    for (final f in _currentBuilding!.floors) {
      if (f.isDraft) continue;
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

  void _startNavigationTo(
    Destination targetDest, [
    Destination? customStart,
    bool isManualStart = false,
  ]) {
    if (_currentBuilding == null) return;
    if (!_isFloorNavigable(targetDest.floorId) ||
        (customStart != null && !_isFloorNavigable(customStart.floorId))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.warningAmber,
          content: Text('Floor 1 navigation is disabled until map links and paths are verified.'),
        ),
      );
      return;
    }
    final bld = _currentBuilding!;
    final graph = NavGraph.fromBuilding(bld);

    // Always clear any Demo Walk simulation or leftover simulated pose before live camera nav
    _slam.stopDemoWalk(clearSimulatedPose: true);
    setState(() {
      _selectedRoute = null;
    });

    Destination? startDest = customStart;

    // Reuse current live pose ONLY if it came from real confirmed camera localization (< 20s),
    // never from Demo Walk simulation or manual test starts.
    final hasRecentConfirmedPose = _slam.currentPose != null &&
        _slam.confidenceLevel.isConfirmed &&
        !_slam.isManualStartPose &&
        DateTime.now().difference(_slam.currentPose!.timestamp).inSeconds <= 20;

    if (customStart == null && hasRecentConfirmedPose) {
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
      if (nearest != null) {
        startDest = nearest;
      }
    }

    if (startDest != null && startDest.id == targetDest.id) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.borderSubtle,
          content: Text('You are already at "${targetDest.name}". Pick a different destination.'),
        ),
      );
      return;
    }

    NavRoute? route;
    if (startDest != null) {
      try {
        route = AStarRouter.findRoute(
          graph: graph,
          building: bld,
          startNodeId: startDest.nodeId,
          targetNodeId: targetDest.nodeId,
          startName: startDest.name,
          destName: targetDest.name,
        );
      } catch (e) {
        debugPrint('[UserHomeScreen] Route calculation failed: $e');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.errorRed,
            content: Text('Could not compute route to "${targetDest.name}": $e'),
          ),
        );
        return;
      }
    }

    // Prepare fallback start ONLY for Demo Walk tab synchronization (never used for Camera Nav!)
    Destination? sharedDemoStart = startDest;
    NavRoute? sharedDemoRoute = route;
    if (sharedDemoStart == null) {
      final activeFloor = bld.getFloorById(_activeFloorId);
      final activeFloorDests = (activeFloor != null && !activeFloor.isDraft)
          ? activeFloor.destinations
          : <Destination>[];
      final allDests = bld.floors
          .where((f) => !f.isDraft)
          .expand((f) => f.destinations)
          .toList();
      sharedDemoStart = activeFloorDests.firstWhere(
        (d) => d.category == 'entrance' && d.id != targetDest.id,
        orElse: () => allDests.firstWhere(
          (d) => d.category == 'entrance' && d.id != targetDest.id,
          orElse: () => allDests.firstWhere(
            (d) => d.id != targetDest.id,
            orElse: () => targetDest,
          ),
        ),
      );
      if (sharedDemoStart.id != targetDest.id) {
        try {
          sharedDemoRoute = AStarRouter.findRoute(
            graph: graph,
            building: bld,
            startNodeId: sharedDemoStart.nodeId,
            targetNodeId: targetDest.nodeId,
            startName: sharedDemoStart.name,
            destName: targetDest.name,
          );
        } catch (_) {}
      }
    }

    // Never assume Main Entrance or fake start in Camera Navigation
    final usingExplicitManualStart = customStart != null && isManualStart;
    if (usingExplicitManualStart && route != null && route.nodes.isNotEmpty) {
      _slam.clearNavigationState(notify: false);
      final startNode = route.nodes.first;
      _slam.setInitialPose(
        UserPose(
          x: startNode.x,
          y: startNode.y,
          floorId: route.startFloorId,
          confidence: 0.8,
          timestamp: DateTime.now(),
        ),
        isManualStart: true,
      );
    } else if (!hasRecentConfirmedPose) {
      _slam.beginInitialLocalization(notify: false);
    }

    setState(() {
      _selectedStartDestination = sharedDemoStart;
      _selectedTargetDestination = targetDest;
      _selectedRoute = sharedDemoRoute;
    });

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserNavigationScreen(
          building: bld,
          initialFloorId: startDest?.floorId ?? _activeFloorId,
          route: route,
          startDestination: startDest,
          targetDestination: targetDest,
          isManualStart: usingExplicitManualStart,
        ),
      ),
    );
  }

  void _showRoutePlannerDialog() {
    if (_currentBuilding == null) return;
    final bld = _currentBuilding!;
    final allDests = <Destination>[];
    for (final f in bld.floors) {
      if (f.isDraft) continue;
      allDests.addAll(f.destinations);
    }

    if (allDests.isEmpty) return;

    Destination? startSelection;

    // Pre-fill ONLY from real confirmed camera localization (never Demo Walk simulation)
    if (_slam.currentPose != null &&
        _slam.confidenceLevel.isConfirmed &&
        !_slam.isManualStartPose &&
        DateTime.now().difference(_slam.currentPose!.timestamp).inSeconds <= 20) {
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
      startSelection = nearest;
    }

    Destination targetSelection = allDests.lastWhere(
      (d) => startSelection == null || d.id != startSelection?.id,
      orElse: () => allDests.first,
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceDark,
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
                      color: AppColors.emerald.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.route_rounded, color: AppColors.emerald, size: 24),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Plan Indoor Route', style: TextStyle(color: AppColors.textPrimary, fontSize: 17, fontWeight: FontWeight.bold)),
                        Text('Uses live camera location or manual test start', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Start Location Dropdown (Auto-Detect vs explicit Manual Start for Testing)
              const Text('Starting Location', style: TextStyle(color: AppColors.textSecondary, fontSize: 12, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: AppColors.bgDark,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: DropdownButton<Destination?>(
                  value: startSelection,
                  isExpanded: true,
                  underline: const SizedBox(),
                  dropdownColor: AppColors.surfaceDark,
                  items: [
                    const DropdownMenuItem<Destination?>(
                      value: null,
                      child: Text(
                        'Auto-Detect via Live Camera (Recommended)',
                        style: TextStyle(color: AppColors.emerald, fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                    ),
                    ...allDests.map((d) {
                      final fName = bld.getFloorById(d.floorId)?.shortName ?? d.floorId;
                      return DropdownMenuItem<Destination?>(
                        value: d,
                        child: Text(
                          'Manual Start (Testing): ${d.name} ($fName)',
                          style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
                        ),
                      );
                    }),
                  ],
                  onChanged: (val) {
                    setDialogState(() => startSelection = val);
                  },
                ),
              ),
              const SizedBox(height: 14),

              // Destination Dropdown
              const Text('Destination', style: TextStyle(color: AppColors.textSecondary, fontSize: 12, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: AppColors.bgDark,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: DropdownButton<Destination>(
                  value: targetSelection,
                  isExpanded: true,
                  underline: const SizedBox(),
                  dropdownColor: AppColors.surfaceDark,
                  items: allDests.map((d) {
                    final fName = bld.getFloorById(d.floorId)?.name ?? d.floorId;
                    return DropdownMenuItem(
                      value: d,
                      child: Text('${d.name} ($fName)', style: const TextStyle(color: AppColors.textPrimary, fontSize: 13)),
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
                label: Text(
                  startSelection == null
                      ? 'Locate Me & Start Navigation'
                      : 'Start with Manual Test Start',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.emerald,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () {
                  Navigator.pop(ctx);
                  _startNavigationTo(
                    targetSelection,
                    startSelection,
                    startSelection != null,
                  );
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
        backgroundColor: AppColors.bgDark,
        body: Center(child: CircularProgressIndicator(color: AppColors.emerald)),
      );
    }

    final bld = _currentBuilding!;

    // 3 Visitor Tabs:
    // 0 = Floor Plan (2D Blueprint, room inspector, floor switcher)
    // 1 = Navigate (Destination search, categories, and live AR navigation)
    // 2 = Demo Walk (Simulated walking preview)
    Widget currentTabBody;
    switch (_selectedTabIndex) {
      case 1:
        currentTabBody = _buildNavigateTabBody(bld);
        break;
      case 2:
        currentTabBody = VisitorDemoWalkTab(
          building: bld,
          initialFloorId: _activeFloorId,
          initialStartDestination: _selectedStartDestination,
          initialTargetDestination: _selectedTargetDestination,
          initialRoute: _selectedRoute,
          onSelectionChanged: (start, target, route) {
            if (!mounted) return;
            setState(() {
              _selectedStartDestination = start;
              _selectedTargetDestination = target;
              _selectedRoute = route;
            });
          },
        );
        break;
      case 0:
      default:
        currentTabBody = _buildExploreTabBody(bld);
        break;
    }

    return Scaffold(
      backgroundColor: AppColors.bgDark,
      body: CampusThemeBackground(child: currentTabBody),
      bottomNavigationBar: NavigationBarTheme(
        data: NavigationBarThemeData(
          backgroundColor: AppColors.surfaceDark,
          indicatorColor: AppColors.emerald.withValues(alpha: 0.2),
          labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
            final isSelected = states.contains(WidgetState.selected);
            return TextStyle(
              color: isSelected ? AppColors.emerald : AppColors.textSecondary,
              fontSize: 11,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            );
          }),
          iconTheme: WidgetStateProperty.resolveWith<IconThemeData>((states) {
            final isSelected = states.contains(WidgetState.selected);
            return IconThemeData(
              color: isSelected ? AppColors.emerald : AppColors.textSecondary,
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
      backgroundColor: AppColors.bgDark,
      appBar: AppBar(
        backgroundColor: AppColors.surfaceDark,
        elevation: 0,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Navigate & Search', style: TextStyle(color: AppColors.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
            Text('Find rooms, offices, departments, stairs & elevators', style: TextStyle(color: AppColors.textSecondary, fontSize: 11)),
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
                gradient: AppColors.emeraldGradient,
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
                        Text('Select start location & destination', style: TextStyle(color: AppColors.textPrimary, fontSize: 11)),
                      ],
                    ),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: AppColors.surfaceElevated,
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
                style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
                onChanged: (val) => setState(() => _searchQuery = val),
                decoration: InputDecoration(
                  hintText: 'Search rooms, labs, offices, stairs, elevators...',
                  hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 12),
                  prefixIcon: const Icon(Icons.search_rounded, color: AppColors.emerald, size: 20),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, color: AppColors.textMuted, size: 16),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: AppColors.surfaceDark,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.borderSubtle)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.borderSubtle)),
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
      backgroundColor: AppColors.bgDark,
      appBar: AppBar(
        backgroundColor: AppColors.surfaceDark,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: _allBuildings.length > 1 ? _showBuildingPicker : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      bld.name,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                    ),
                  ),
                  if (_allBuildings.length > 1)
                    const Icon(Icons.arrow_drop_down, color: AppColors.textPrimary, size: 20),
                ],
              ),
            ),
            Text(
              'Indoor Navigation • Published Map v${bld.publishedVersion}',
              style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          // 1. Sync & Floor Selector Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: const BoxDecoration(
              color: AppColors.surfaceDark,
              border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
            ),
            child: Row(
              children: [
                _buildSyncIcon(),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _sync.message,
                    style: const TextStyle(color: AppColors.textPrimary, fontSize: 11),
                  ),
                ),
                // Floor Segmented Selector
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.bgDark,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: DropdownButton<String>(
                    value: _activeFloorId,
                    dropdownColor: AppColors.surfaceDark,
                    style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold, fontSize: 12),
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

          // 2. Search Box for Destinations
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: TextField(
              controller: _searchController,
              style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
              onChanged: (val) => setState(() => _searchQuery = val),
              decoration: InputDecoration(
                hintText: 'Search rooms, labs, offices, stairs, elevators...',
                hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 12),
                prefixIcon: const Icon(Icons.search_rounded, color: AppColors.emerald, size: 20),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, color: AppColors.textMuted, size: 16),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: AppColors.surfaceDark,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.borderSubtle)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.borderSubtle)),
              ),
            ),
          ),

          // 3. Category Filter Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            child: Row(
              children: [
                _buildCategoryChip('all', 'All Places'),
                _buildCategoryChip('entrance', 'Entrances'),
                _buildCategoryChip('laboratory', 'Labs'),
                _buildCategoryChip('classroom', 'Classrooms'),
                _buildCategoryChip('office', 'Offices'),
                _buildCategoryChip('staircase', 'Stairs'),
                _buildCategoryChip('lift', 'Elevators'),
              ],
            ),
          ),

          // 4. Maximized Interactive Map View & Quick POIs
          Expanded(
            child: _searchQuery.isNotEmpty || _selectedCategory != 'all'
                ? _buildDestinationSearchResults(filteredDests)
                : _buildMapAndQuickDestinations(floor),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.emerald,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.explore_rounded),
        label: const Text('Plan Route', style: TextStyle(fontWeight: FontWeight.bold)),
        onPressed: _showRoutePlannerDialog,
      ),
    );
  }

  Widget _buildSyncIcon() {
    switch (_sync.status) {
      case SyncStatus.downloading:
        return const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.emerald),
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
        selectedColor: AppColors.emerald,
        backgroundColor: AppColors.surfaceDark,
        side: BorderSide(color: isSelected ? AppColors.emerald : AppColors.borderSubtle),
        labelStyle: TextStyle(
          color: isSelected ? Colors.white : AppColors.textSecondary,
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
            // 2D Floor Map View Card (Maximized Screen Area)
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                decoration: BoxDecoration(
                  color: AppColors.surfaceDark,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.borderSubtle),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 10, offset: const Offset(0, 4)),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: InteractiveMapView(
                  floor: floor,
                  showLandmarks: !floor.isDraft,
                  onFloorChanged: (newFloorId) {
                    setState(() => _activeFloorId = newFloorId);
                  },
                  onRoomTap: (room) {
                    final dest = floor.destinations.firstWhere(
                      (d) => d.name.toLowerCase() == room.name.toLowerCase(),
                      orElse: () => Destination(
                        id: 'temp_${room.id}',
                        name: room.name,
                        category: room.category,
                        floorId: floor.id,
                        nodeId: floor.nodes.isNotEmpty ? floor.nodes.first.id : '',
                        x: room.doorX,
                        y: room.doorY,
                        description: floor.isDraft
                            ? '${room.name} (${room.code}) — Navigation disabled pending Floor 1 verification.'
                            : 'Room ${room.code}',
                      ),
                    );
                    _showDestinationModal(dest, isNavigationDisabled: floor.isDraft);
                  },
                  onLandmarkTap: (lm) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Row(
                          children: [
                            const Icon(Icons.camera_alt_rounded, color: AppColors.emerald, size: 18),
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
              ),
            ),

            // Quick POIs horizontal scroll (or Floor Preview Notice when disabled)
            if (showPois && floor.isDraft)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(10, 2, 152, 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.surfaceDark,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.warningAmber.withValues(alpha: 0.45)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.info_outline_rounded, color: AppColors.warningAmber, size: 16),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Floor 1 preview only. Navigation disabled.',
                        style: TextStyle(color: AppColors.textSecondary, fontSize: 11),
                      ),
                    ),
                  ],
                ),
              )
            else if (showPois)
              Container(
                height: 74,
                margin: const EdgeInsets.only(bottom: 4),
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceDark,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderSubtle),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 4, offset: const Offset(0, 2)),
        ],
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: AppColors.emerald.withValues(alpha: 0.15),
            child: Icon(dest.iconData, color: AppColors.emerald, size: 16),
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
                  style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold, fontSize: 11),
                ),
                Text(
                  dest.category.toUpperCase(),
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 9, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                SizedBox(
                  height: 22,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.emerald,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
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
          style: TextStyle(color: AppColors.textSecondary, fontSize: 14),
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
          color: AppColors.surfaceDark,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: AppColors.borderSubtle)),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: AppColors.emerald.withValues(alpha: 0.15),
              child: Icon(dest.iconData, color: AppColors.emerald),
            ),
            title: Text(dest.name, style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold)),
            subtitle: Text(
              '${floor?.name ?? "Level 0"} • Category: ${dest.category}\n${dest.description}',
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
            ),
            trailing: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.emerald,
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

  void _showDestinationModal(Destination dest, {bool isNavigationDisabled = false}) {
    final navBlocked = isNavigationDisabled || !_isFloorNavigable(dest.floorId);
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surfaceDark,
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
                  backgroundColor: AppColors.emerald.withValues(alpha: 0.15),
                  radius: 24,
                  child: Icon(dest.iconData, color: AppColors.emerald, size: 28),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(dest.name, style: const TextStyle(color: AppColors.textPrimary, fontSize: 18, fontWeight: FontWeight.bold)),
                      Text(dest.category.toUpperCase(), style: const TextStyle(color: AppColors.textMuted, fontSize: 11)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (dest.description.isNotEmpty) ...[
              Text(dest.description, style: const TextStyle(color: AppColors.textPrimary, fontSize: 13)),
              const SizedBox(height: 20),
            ],
            ElevatedButton.icon(
              icon: Icon(navBlocked ? Icons.lock_outline_rounded : Icons.navigation_rounded),
              label: Text(navBlocked ? 'Floor 1 Navigation Disabled' : 'Start Navigation Here'),
              style: ElevatedButton.styleFrom(
                backgroundColor: navBlocked ? AppColors.surfaceElevated : AppColors.emerald,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: navBlocked
                  ? null
                  : () {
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
