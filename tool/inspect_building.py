import json

with open('assets/data/building_data.json', 'r', encoding='utf-8') as f:
    d = json.load(f)

b = d.get('building', d)

print("Building:", b.get("name"))
print("Scale:", b.get("scalePixelsPerMeter"))
for fl in b.get("floors", []):
    print(f"Floor ID: {fl['id']} | Name: {fl['name']} | Level: {fl['level']} | Dimensions: {fl['width']}x{fl['height']}")
    print(f"  Rooms count: {len(fl.get('rooms', []))}")
    for r in fl.get("rooms", [])[:5]:
        print(f"    - {r['id']}: {r['name']} rect=({r['x']}, {r['y']}, {r['width']}, {r['height']}) cat={r['category']}")
    print(f"  Walls: {len(fl.get('walls', []))}")
    print(f"  Destinations: {len(fl.get('destinations', []))}")
    print(f"  Nodes: {len(fl.get('nodes', []))}")
    print(f"  Edges: {len(fl.get('edges', []))}")
    print(f"  Landmarks: {len(fl.get('landmarks', []))}")

print("Inter-floor connections:")
for c in b.get("interFloorConnections", []):
    print(" ", c)
