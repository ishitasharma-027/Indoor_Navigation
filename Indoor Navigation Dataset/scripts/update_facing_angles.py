import json

with open("assets/data/building_data.json", "r") as f:
    bdata = json.load(f)

f0 = bdata["building"]["floors"][0]

# Physical facing orientations for Floor 0 landmarks
# 0 deg = East (+X)
# -90 deg = North (-Y, up towards Computer Lab / A block)
# +90 deg = South (+Y, down towards Reception / Main entrance)
# 180 deg = West (-X)

ORIENTATIONS = {
    # Corridors
    "lm_F03_01": -90.0, # Northbound corridor near jog
    "lm_F03_02": -90.0, # Central Crossing Northbound
    "lm_F03_03": 90.0,  # Central Crossing Southbound
    "lm_F03_04": 90.0,  # South spine near admin (facing south)
    
    # Entrances
    "lm_F01_01": 180.0, # Auditorium-side entrance facing courtyard/west
    "lm_F01_02": 180.0, # Auditorium-side approach path
    "lm_F01_03": 180.0, # B Block entrance
    "lm_F01_09": -90.0, # Main entrance facade (facing north into building)
    "lm_F01_10": -90.0, # Main entrance steps (facing north)
    "lm_F02_01": 0.0,   # Gate connecting corridor to reception (facing east)
    "lm_F02_02": 180.0, # Reception area west view
    "lm_F02_03": -90.0, # Main gate outside facing north
    "lm_F02_04": 0.0,   # Reception area east view
    "lm_F02_05": 0.0,   # Receptionist desk (facing east)
    
    # Rooms & Labs
    "lm_F05_01": 180.0, # Bentley Lab entrance (west side of corridor)
    "lm_F06_01": 180.0, # Bentley Lab workstations
    "lm_F05_02": 0.0,   # Room 1 inside A Block (east side)
    "lm_F05_03": -90.0, # Adjoining corridor towards Room 1 (northbound)
    "lm_F05_04": 180.0, # Rajinder Sir's office (west side of corridor)
    "lm_F05_05": 0.0,   # Opposite Rajinder Sir's office (east side of corridor)
    "lm_F06_02": -90.0, # Computer Lab (at north end)
    "lm_F07_01": 180.0, # Drinking water area (west side)
    "lm_F08_01": 180.0, # Washroom area ladies (west side)
    "lm_F08_02": 180.0, # Washroom area boys (west side)
    
    # Staircases
    "lm_F04_01": -90.0, # Reception staircase base (looking up north)
    "lm_F04_02": -90.0, # Reception staircase flight
    "lm_F04_03": 0.0,   # Auditorium staircase landing (facing east)
    "lm_F04_04": -90.0, # Auditorium staircase flight (going up north)
    "lm_F04_05": 90.0,  # Auditorium staircase top looking down south
}

updated_count = 0
for lm in f0["landmarks"]:
    if lm["id"] in ORIENTATIONS:
        lm["facingAngleDeg"] = ORIENTATIONS[lm["id"]]
        updated_count += 1

with open("assets/data/building_data.json", "w") as f:
    json.dump(bdata, f, indent=2)

print(f"Updated {updated_count} Floor 0 landmarks with verified physical facing angles!")
