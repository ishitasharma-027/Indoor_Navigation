import json

with open("assets/data/building_data.json") as f:
    data = json.load(f)

f0 = data["building"]["floors"][0]
print(f"Floor 0 landmarks count: {len(f0['landmarks'])}")
for lm in f0["landmarks"]:
    print(f"{lm['id']:12s} | ({lm['x']:6.1f}, {lm['y']:6.1f}) | {lm['category']:10s} | {lm['name']} | img: {lm.get('imagePath')}")
