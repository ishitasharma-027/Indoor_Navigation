import 'package:flutter/material.dart';
import '../../models/building.dart';
import '../../models/nav_graph.dart';
import '../../models/nav_route.dart';
import '../../services/a_star_router.dart';
import '../theme/app_colors.dart';
import 'live_navigation_screen.dart';

/// Screen 3: Destination selection with start point, search, category filters, and reachability validation.
class DestinationSelectionScreen extends StatefulWidget {
  final Building building;
  final String currentFloorId;
  final Destination? initialStart;

  const DestinationSelectionScreen({
    super.key,
    required this.building,
    required this.currentFloorId,
    this.initialStart,
  });

  @override
  State<DestinationSelectionScreen> createState() =>
      _DestinationSelectionScreenState();
}

class _DestinationSelectionScreenState
    extends State<DestinationSelectionScreen> {
  late final NavGraph _navGraph;
  final TextEditingController _searchController = TextEditingController();

  late Destination _selectedStart;
  Destination? _selectedTarget;
  String _selectedCategory = 'all';
  String _searchQuery = '';

  NavRoute? _calculatedRoute;
  String? _routeError;
  bool _isCalculating = false;

  @override
  void initState() {
    super.initState();
    _navGraph = NavGraph.fromBuilding(widget.building);

    // Default start destination: provided initialStart, or Main Entrance, or first available
    final allDests = _getAllDestinations();
    final defaultStart = widget.initialStart ??
        allDests.firstWhere(
          (d) => d.id == 'dest_g_entrance',
          orElse: () => allDests.first,
        );
    _selectedStart = defaultStart;

    // Default target: Library or Computer Lab
    final defaultTarget = allDests.firstWhere(
      (d) => d.id == 'dest_f1_library',
      orElse: () => allDests.length > 1 ? allDests[1] : allDests.first,
    );
    _selectedTarget = defaultTarget;

    _recalculateRoute();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Destination> _getAllDestinations() {
    final list = <Destination>[];
    for (final f in widget.building.floors) {
      list.addAll(f.destinations);
    }
    return list;
  }

  void _recalculateRoute() {
    if (_selectedTarget == null) {
      setState(() {
        _calculatedRoute = null;
        _routeError = 'Please select a destination.';
      });
      return;
    }

    setState(() {
      _isCalculating = true;
      _routeError = null;
    });

    try {
      final route = AStarRouter.findRoute(
        graph: _navGraph,
        building: widget.building,
        startNodeId: _selectedStart.nodeId,
        targetNodeId: _selectedTarget!.nodeId,
        startName: _selectedStart.name,
        destName: _selectedTarget!.name,
      );

      setState(() {
        _calculatedRoute = route;
        _routeError = null;
        _isCalculating = false;
      });
    } on RouteNotFoundException catch (e) {
      setState(() {
        _calculatedRoute = null;
        _routeError = e.message;
        _isCalculating = false;
      });
    } catch (e) {
      setState(() {
        _calculatedRoute = null;
        _routeError = 'Failed to calculate route: $e';
        _isCalculating = false;
      });
    }
  }

  List<Destination> _getFilteredDestinations() {
    return _getAllDestinations().where((dest) {
      // Category filter
      if (_selectedCategory != 'all' &&
          dest.category.toLowerCase() != _selectedCategory.toLowerCase()) {
        return false;
      }
      // Text query
      if (_searchQuery.isNotEmpty) {
        final query = _searchQuery.toLowerCase();
        final matchName = dest.name.toLowerCase().contains(query);
        final matchDesc = dest.description.toLowerCase().contains(query);
        final matchCategory = dest.category.toLowerCase().contains(query);
        if (!matchName && !matchDesc && !matchCategory) return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final allDestinations = _getAllDestinations();
    final filteredDestinations = _getFilteredDestinations();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Select Route & Destination'),
      ),
      body: Column(
        children: [
          // 1. Start & Target selection header card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
            ),
            child: Column(
              children: [
                // Start Point Selector Dropdown
                Row(
                  children: [
                    const Icon(Icons.my_location_rounded, color: Colors.green, size: 22),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<Destination>(
                        initialValue: _selectedStart,
                        decoration: const InputDecoration(
                          labelText: 'Starting Point',
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          border: OutlineInputBorder(),
                        ),
                        isExpanded: true,
                        items: allDestinations.map((d) {
                          final floor = widget.building.getFloorById(d.floorId);
                          return DropdownMenuItem(
                            value: d,
                            child: Text(
                              '${d.name} (${floor?.shortName ?? ''})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _selectedStart = val;
                            });
                            _recalculateRoute();
                          }
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Search field for destination
                TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: 'Search rooms, labs, stairs, library...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded),
                            onPressed: () {
                              _searchController.clear();
                              setState(() {
                                _searchQuery = '';
                              });
                            },
                          )
                        : null,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  ),
                  onChanged: (val) {
                    setState(() {
                      _searchQuery = val.trim();
                    });
                  },
                ),
                const SizedBox(height: 10),

                // Category Chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildCategoryChip('all', 'All Locations'),
                      _buildCategoryChip('laboratory', 'Labs'),
                      _buildCategoryChip('classroom', 'Classrooms'),
                      _buildCategoryChip('library', 'Library'),
                      _buildCategoryChip('office', 'Offices'),
                      _buildCategoryChip('staircase', 'Stairs & Lifts'),
                      _buildCategoryChip('entrance', 'Entrances'),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // 2. Destinations List
          Expanded(
            child: filteredDestinations.isEmpty
                ? const Center(
                    child: Text(
                      'No matching destinations found.',
                      style: TextStyle(color: Color(0xFF64748B)),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: filteredDestinations.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final dest = filteredDestinations[index];
                      final isSelected = _selectedTarget?.id == dest.id;
                      final floor = widget.building.getFloorById(dest.floorId);
                      final isCurrentFloor = dest.floorId == _selectedStart.floorId;

                      return Card(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: isSelected ? AppColors.primary : const Color(0xFFE2E8F0),
                            width: isSelected ? 2 : 1,
                          ),
                        ),
                        color: isSelected ? AppColors.primaryLight.withValues(alpha: 0.4) : Colors.white,
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: isSelected
                                ? AppColors.primary
                                : const Color(0xFFF1F5F9),
                            foregroundColor: isSelected ? Colors.white : AppColors.primary,
                            child: Icon(dest.iconData, size: 20),
                          ),
                          title: Text(
                            dest.name,
                            style: TextStyle(
                              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                              color: const Color(0xFF0F172A),
                            ),
                          ),
                          subtitle: Text(
                            '${floor?.name ?? dest.floorId} • ${dest.description}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: isCurrentFloor ? Colors.green.shade50 : Colors.blue.shade50,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              floor?.shortName ?? '',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: isCurrentFloor ? Colors.green.shade800 : Colors.blue.shade800,
                              ),
                            ),
                          ),
                          onTap: () {
                            setState(() {
                              _selectedTarget = dest;
                            });
                            _recalculateRoute();
                          },
                        ),
                      );
                    },
                  ),
          ),

          // 3. Bottom Route Preview & Confirmation Dock
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Colors.grey.shade200)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 8,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_isCalculating) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                  ] else if (_routeError != null) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline_rounded, color: Colors.red, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _routeError!,
                              style: TextStyle(color: Colors.red.shade900, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ] else if (_calculatedRoute != null) ...[
                    Row(
                      children: [
                        const Icon(Icons.check_circle_rounded, color: Colors.green, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Route Validated • ${_calculatedRoute!.totalDistanceMeters.toStringAsFixed(1)} m (~${(_calculatedRoute!.estimatedTimeSeconds / 60).ceil()} min)',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                  color: Color(0xFF1E293B),
                                ),
                              ),
                              if (_calculatedRoute!.crossesFloors)
                                const Text(
                                  'Multi-floor transition via Stairs / Elevator',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFFB45309),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Action Button
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.navigation_rounded),
                      label: const Text('Start Camera Navigation'),
                      onPressed: (_calculatedRoute == null || _isCalculating)
                          ? null
                          : () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (context) => LiveNavigationScreen(
                                    building: widget.building,
                                    initialFloorId: _calculatedRoute!.startFloorId,
                                    route: _calculatedRoute!,
                                    startDestination: _selectedStart,
                                    targetDestination: _selectedTarget,
                                  ),
                                ),
                              );
                            },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryChip(String id, String label) {
    final isSelected = _selectedCategory == id;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        label: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: isSelected ? Colors.white : const Color(0xFF334155),
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        selected: isSelected,
        selectedColor: AppColors.primary,
        backgroundColor: const Color(0xFFF1F5F9),
        showCheckmark: false,
        onSelected: (_) {
          setState(() {
            _selectedCategory = id;
          });
        },
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}
