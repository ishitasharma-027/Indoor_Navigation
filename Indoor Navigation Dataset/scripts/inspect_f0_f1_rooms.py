import json

with open("assets/data/building_data.json", "r") as f:
    data = json.load(f)

print("=== FLOOR 0 ROOMS ===")
for r in data["building"]["floors"][0]["rooms"]:
    print(f"{r['name']}: x={r['x']}, y={r['y']}, w={r['width']}, h={r['height']}, door=({r.get('doorX')}, {r.get('doorY')})")

print("\n=== FLOOR 1 ROOMS ===")
for r in data["building"]["floors"][1]["rooms"]:
    print(f"{r['name']}: x={r['x']}, y={r['y']}, w={r['width']}, h={r['height']}, door=({r.get('doorX')}, {r.get('doorY')})")

print("\n=== INTER-FLOOR CONNECTIONS ===")
for conn in data["building"].get("interFloorConnections", []):
    print(conn)
