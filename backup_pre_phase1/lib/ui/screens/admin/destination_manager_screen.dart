import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../services/building_repository.dart';

/// Screen for managing destinations (rooms, offices, departments, entrances, stairs, lifts).
class DestinationManagerScreen extends StatefulWidget {
  final Building building;
  final String floorId;

  const DestinationManagerScreen({
    super.key,
    required this.building,
    required this.floorId,
  });

  @override
  State<DestinationManagerScreen> createState() => _DestinationManagerScreenState();
}

class _DestinationManagerScreenState extends State<DestinationManagerScreen> {
  final BuildingRepository _repo = BuildingRepository.instance;
  late Building _building;
  late String _activeFloorId;

  @override
  void initState() {
    super.initState();
    _building = widget.building;
    _activeFloorId = widget.floorId;
  }

  Floor get _currentFloor =>
      _building.getFloorById(_activeFloorId) ?? _building.floors.first;

  Future<void> _deleteDestination(Destination dest) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Destination'),
        content: Text('Are you sure you want to delete "${dest.name}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final updatedDests = _currentFloor.destinations.where((d) => d.id != dest.id).toList();
      final updatedFloor = _currentFloor.copyWith(destinations: updatedDests, isDraft: true);
      final updatedFloors = _building.floors.map((f) => f.id == updatedFloor.id ? updatedFloor : f).toList();
      final updatedBuilding = _building.copyWith(floors: updatedFloors, isDraft: true);

      await _repo.saveBuilding(updatedBuilding);
      setState(() => _building = updatedBuilding);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Destination "${dest.name}" removed.')),
        );
      }
    }
  }

  void _showAddEditDestinationDialog([Destination? existing]) {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final xCtrl = TextEditingController(text: existing?.x.toStringAsFixed(1) ?? '350.0');
    final yCtrl = TextEditingController(text: existing?.y.toStringAsFixed(1) ?? '250.0');
    String category = existing?.category ?? 'office';
    String nodeId = existing?.nodeId ?? (_currentFloor.nodes.isNotEmpty ? _currentFloor.nodes.first.id : 'node_start');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add New Destination' : 'Edit Destination'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Destination Name (e.g. Dean Office)'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: const [
                    DropdownMenuItem(value: 'entrance', child: Text('Entrance')),
                    DropdownMenuItem(value: 'laboratory', child: Text('Laboratory / Research Lab')),
                    DropdownMenuItem(value: 'classroom', child: Text('Lecture Room / Classroom')),
                    DropdownMenuItem(value: 'library', child: Text('Library')),
                    DropdownMenuItem(value: 'office', child: Text('Office / Faculty Suite')),
                    DropdownMenuItem(value: 'auditorium', child: Text('Auditorium / Hall')),
                    DropdownMenuItem(value: 'staircase', child: Text('Staircase')),
                    DropdownMenuItem(value: 'lift', child: Text('Elevator / Lift')),
                    DropdownMenuItem(value: 'general', child: Text('General Point of Interest')),
                  ],
                  onChanged: (val) {
                    if (val != null) setDialogState(() => category = val);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _currentFloor.nodes.any((n) => n.id == nodeId) ? nodeId : (_currentFloor.nodes.isNotEmpty ? _currentFloor.nodes.first.id : null),
                  decoration: const InputDecoration(labelText: 'Nearest Corridor Node'),
                  items: _currentFloor.nodes.map((n) {
                    return DropdownMenuItem(
                      value: n.id,
                      child: Text('${n.name.isNotEmpty ? n.name : n.id} (${n.x.toInt()}, ${n.y.toInt()})'),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) setDialogState(() => nodeId = val);
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: xCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Map X (px)'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: yCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Map Y (px)'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(labelText: 'Description (optional)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;

                final x = double.tryParse(xCtrl.text) ?? 350.0;
                final y = double.tryParse(yCtrl.text) ?? 250.0;
                final desc = descCtrl.text.trim();
                final id = existing?.id ?? 'dest_${_currentFloor.id}_${DateTime.now().millisecondsSinceEpoch % 10000}';

                final newDest = Destination(
                  id: id,
                  name: name,
                  category: category,
                  floorId: _currentFloor.id,
                  nodeId: nodeId,
                  x: x,
                  y: y,
                  description: desc,
                  isDraft: true,
                );

                final updatedDests = List<Destination>.from(_currentFloor.destinations);
                if (existing != null) {
                  final idx = updatedDests.indexWhere((d) => d.id == existing.id);
                  if (idx >= 0) updatedDests[idx] = newDest;
                } else {
                  updatedDests.add(newDest);
                }

                final updatedFloor = _currentFloor.copyWith(destinations: updatedDests, isDraft: true);
                final updatedFloors =
                    _building.floors.map((f) => f.id == updatedFloor.id ? updatedFloor : f).toList();
                final updatedBuilding = _building.copyWith(floors: updatedFloors, isDraft: true);

                await _repo.saveBuilding(updatedBuilding);
                if (!mounted) return;
                setState(() => _building = updatedBuilding);

                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(existing == null ? 'Add Destination' : 'Save Changes'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dests = _currentFloor.destinations;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        title: const Text('Destinations & POI Manager'),
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
      ),
      body: Column(
        children: [
          // Floor selector bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: const Color(0xFF1E293B),
            child: Row(
              children: [
                DropdownButton<String>(
                  value: _activeFloorId,
                  dropdownColor: const Color(0xFF0F172A),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  underline: const SizedBox(),
                  items: _building.floors.map((f) {
                    return DropdownMenuItem(
                      value: f.id,
                      child: Text('${f.name} (${f.destinations.length} POIs)'),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _activeFloorId = val);
                  },
                ),
                const Spacer(),
                Text(
                  '${dests.length} destinations',
                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                ),
              ],
            ),
          ),

          // Destinations List
          Expanded(
            child: dests.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.place_outlined, size: 64, color: Color(0xFF475569)),
                        const SizedBox(height: 12),
                        const Text(
                          'No destinations created for this floor yet.',
                          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Add rooms, offices, laboratories, or elevators.',
                          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          icon: const Icon(Icons.add_location_alt_rounded),
                          label: const Text('Add First Destination'),
                          onPressed: () => _showAddEditDestinationDialog(),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: dests.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (ctx, index) {
                      final dest = dests[index];
                      return Card(
                        color: const Color(0xFF1E293B),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: const Color(0xFF10B981).withValues(alpha: 0.2),
                            child: Icon(dest.iconData, color: const Color(0xFF34D399)),
                          ),
                          title: Text(
                            dest.name,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            'Category: ${dest.category} • Location: (${dest.x.toInt()}, ${dest.y.toInt()})\n'
                            'Connected to corridor node: ${dest.nodeId}',
                            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                          ),
                          isThreeLine: true,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_rounded, color: Color(0xFF38BDF8), size: 20),
                                onPressed: () => _showAddEditDestinationDialog(dest),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 20),
                                onPressed: () => _deleteDestination(dest),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add_location_alt_rounded),
        label: const Text('Add Destination'),
        backgroundColor: const Color(0xFF10B981),
        onPressed: () => _showAddEditDestinationDialog(),
      ),
    );
  }
}
