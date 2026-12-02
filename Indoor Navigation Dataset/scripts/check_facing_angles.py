import json

with open("assets/data/building_data.json") as f:
    d = json.load(f)

for lm in d["building"]["floors"][0]["landmarks"]:
    print(f"{lm['id']:12s} | facing: {lm.get('facingAngleDeg'):6.1f} deg | name: {lm['name']}")
