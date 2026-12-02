 import os
import glob
import json
import base64
import numpy as np
import zipfile
import xml.etree.ElementTree as ET

def read_xlsx(path):
    with zipfile.ZipFile(path) as z:
        strings = []
        if 'xl/sharedStrings.xml' in z.namelist():
            tree = ET.fromstring(z.read('xl/sharedStrings.xml'))
            for si in tree.findall('{http://schemas.openxmlformats.org/spreadsheetml/2006/main}si'):
                t = si.find('{http://schemas.openxmlformats.org/spreadsheetml/2006/main}t')
                strings.append(t.text if t is not None else '')
        sheet_tree = ET.fromstring(z.read('xl/worksheets/sheet1.xml'))
        rows = []
        for row in sheet_tree.findall('{http://schemas.openxmlformats.org/spreadsheetml/2006/main}sheetData/{http://schemas.openxmlformats.org/spreadsheetml/2006/main}row'):
            r = []
            for c in row.findall('{http://schemas.openxmlformats.org/spreadsheetml/2006/main}c'):
                v = c.find('{http://schemas.openxmlformats.org/spreadsheetml/2006/main}v')
                val = v.text if v is not None else ''
                if c.get('t') == 's' and val:
                    val = strings[int(val)]
                r.append(val)
            rows.append(r)
        return rows

base_dir = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
dataset_dir = os.path.join(base_dir, 'Indoor Navigation Dataset')

meta_rows = read_xlsx(os.path.join(dataset_dir, 'annotations', 'image_metadata.csv.xlsx'))
lm_rows = read_xlsx(os.path.join(dataset_dir, 'annotations', 'landmark.csv.xlsx'))

meta_dict = {}
for m, l in zip(meta_rows[1:], lm_rows[1:]):
    img_id = m[0]
    meta_dict[img_id] = {
        'img_id': m[0],
        'img_name': m[1],
        'floor_id': m[2],
        'location_id': m[3],
        'landmark_id': m[4],
        'cam_dir': m[5],
        'quality': m[6],
        'desc': l[3]
    }

# Audited physical mapping based on confirmed descriptions:
AUDITED_MAPPING = {
    # 1. Auditorium-side entrance
    'F01_01': {
        'name': 'Auditorium-side Entrance (Outer Courtyard)',
        'node': 'node_f0_aud_entrance',
        'x': 243.0, 'y': 410.0,
        'cat': 'entrance',
        'floor': 'floor_g',
        'loc_id': 'LOC_AUD_ENTRANCE'
    },
    'F01_02': {
        'name': 'Auditorium-side Entrance (Approach Path)',
        'node': 'node_f0_aud_entrance',
        'x': 243.0, 'y': 410.0,
        'cat': 'entrance',
        'floor': 'floor_g',
        'loc_id': 'LOC_AUD_ENTRANCE'
    },
    # 2. B Block entrance
    'F01_03': {
        'name': 'B Block Entrance',
        'node': 'node_f0_b_block_entrance',
        'x': 657.0, 'y': 561.0,
        'cat': 'entrance',
        'floor': 'floor_g',
        'loc_id': 'LOC_B_BLOCK_ENTRANCE'
    },
    # 3. Main entrance
    'F01_09': {
        'name': 'Main Entrance (Facade View)',
        'node': 'node_f0_main_entrance',
        'x': 45.0, 'y': 1530.0,
        'cat': 'entrance',
        'floor': 'floor_g',
        'loc_id': 'LOC_MAIN_ENTRANCE'
    },
    'F01_10': {
        'name': 'Main Entrance (Steps & Portico)',
        'node': 'node_f0_main_entrance',
        'x': 45.0, 'y': 1530.0,
        'cat': 'entrance',
        'floor': 'floor_g',
        'loc_id': 'LOC_MAIN_ENTRANCE'
    },
    # 4. Reception & Gates
    'F02_01': {
        'name': 'Gate Connecting Corridor & Reception',
        'node': 'node_f0_reception_door',
        'x': 321.0, 'y': 1550.0,
        'cat': 'door',
        'floor': 'floor_g',
        'loc_id': 'LOC_RECEPTION_GATE'
    },
    'F02_02': {
        'name': 'Reception Area (West View)',
        'node': 'node_f0_reception_inside',
        'x': 200.0, 'y': 1555.0,
        'cat': 'office',
        'floor': 'floor_g',
        'loc_id': 'LOC_RECEPTION'
    },
    'F02_03': {
        'name': 'Main Gate (Captured from Outside)',
        'node': 'node_f0_main_entrance',
        'x': 45.0, 'y': 1530.0,
        'cat': 'entrance',
        'floor': 'floor_g',
        'loc_id': 'LOC_MAIN_ENTRANCE'
    },
    'F02_04': {
        'name': 'Reception Area (East View)',
        'node': 'node_f0_reception_inside',
        'x': 200.0, 'y': 1555.0,
        'cat': 'office',
        'floor': 'floor_g',
        'loc_id': 'LOC_RECEPTION'
    },
    'F02_05': {
        'name': 'Receptionist Desk',
        'node': 'node_f0_reception_inside',
        'x': 200.0, 'y': 1555.0,
        'cat': 'office',
        'floor': 'floor_g',
        'loc_id': 'LOC_RECEPTION'
    },
    # 5. Floor 0 Corridor
    'F03_01': {
        'name': 'Floor 0 Corridor (Near Jog / CO)',
        'node': 'node_f0_corridor_jog',
        'x': 480.0, 'y': 794.0,
        'cat': 'corridor',
        'floor': 'floor_g',
        'loc_id': 'LOC_CORRIDOR_F0'
    },
    'F03_02': {
        'name': 'Floor 0 Corridor (Central Crossing Northbound)',
        'node': 'node_f0_corridor_cross',
        'x': 480.0, 'y': 410.0,
        'cat': 'corridor',
        'floor': 'floor_g',
        'loc_id': 'LOC_CORRIDOR_F0'
    },
    'F03_03': {
        'name': 'Floor 0 Corridor (Central Crossing Southbound)',
        'node': 'node_f0_corridor_cross',
        'x': 480.0, 'y': 410.0,
        'cat': 'corridor',
        'floor': 'floor_g',
        'loc_id': 'LOC_CORRIDOR_F0'
    },
    'F03_04': {
        'name': 'Floor 0 Corridor (South Spine near Admin)',
        'node': 'node_f0_print_junc',
        'x': 441.0, 'y': 1050.0,
        'cat': 'corridor',
        'floor': 'floor_g',
        'loc_id': 'LOC_CORRIDOR_F0'
    },
    # 6. F03_05 Floor 1 corridor (EXCLUDED from Floor 0)
    'F03_05': {
        'name': 'Floor 1 Corridor (Excluded from Floor 0)',
        'node': 'node_f1_central_cross',
        'x': 480.0, 'y': 410.0,
        'cat': 'corridor',
        'floor': 'floor_1',
        'loc_id': 'LOC_CORRIDOR_F1'
    },
    # 7. Reception-side staircase
    'F04_01': {
        'name': 'Reception-side Staircase (Base View)',
        'node': 'node_f0_rec_stairs',
        'x': 243.0, 'y': 1253.0,
        'cat': 'staircase',
        'floor': 'floor_g',
        'loc_id': 'LOC_REC_STAIRS'
    },
    'F04_02': {
        'name': 'Reception-side Staircase (Flight View)',
        'node': 'node_f0_rec_stairs',
        'x': 243.0, 'y': 1253.0,
        'cat': 'staircase',
        'floor': 'floor_g',
        'loc_id': 'LOC_REC_STAIRS'
    },
    # 8. Auditorium-side staircase (Floor 0 leading up)
    'F04_03': {
        'name': 'Auditorium-side Staircase (Entrance Landing)',
        'node': 'node_f0_aud_stairs',
        'x': 687.0, 'y': 414.0,
        'cat': 'staircase',
        'floor': 'floor_g',
        'loc_id': 'LOC_AUD_STAIRS'
    },
    'F04_04': {
        'name': 'Auditorium-side Staircase (Middle Flight)',
        'node': 'node_f0_aud_stairs',
        'x': 687.0, 'y': 414.0,
        'cat': 'staircase',
        'floor': 'floor_g',
        'loc_id': 'LOC_AUD_STAIRS'
    },
    'F04_05': {
        'name': 'Auditorium-side Staircase (Top View looking down)',
        'node': 'node_f0_aud_stairs',
        'x': 687.0, 'y': 414.0,
        'cat': 'staircase',
        'floor': 'floor_g',
        'loc_id': 'LOC_AUD_STAIRS'
    },
    # 9. Bentley Lab
    'F05_01': {
        'name': 'Bentley Lab (Main Entrance & Interior)',
        'node': 'node_f0_bentley_lab_inside',
        'x': 217.0, 'y': 804.0,
        'cat': 'laboratory',
        'floor': 'floor_g',
        'loc_id': 'LOC_BENTLEY_LAB'
    },
    'F06_01': {
        'name': 'Bentley Lab (Equipment & Workstations)',
        'node': 'node_f0_bentley_lab_inside',
        'x': 217.0, 'y': 804.0,
        'cat': 'laboratory',
        'floor': 'floor_g',
        'loc_id': 'LOC_BENTLEY_LAB'
    },
    # 10. First room and adjoining corridor after entering A Block from auditorium gate (Room 1)
    'F05_02': {
        'name': 'Room 1 (First Room entering A Block)',
        'node': 'node_f0_room1_inside',
        'x': 617.0, 'y': 112.0,
        'cat': 'classroom',
        'floor': 'floor_g',
        'loc_id': 'LOC_ROOM_1'
    },
    'F05_03': {
        'name': 'Adjoining Corridor from Auditorium Gate to Room 1',
        'node': 'node_f0_aud_stairs_landing',
        'x': 578.0, 'y': 410.0,
        'cat': 'corridor',
        'floor': 'floor_g',
        'loc_id': 'LOC_ROOM_1'
    },
    # 11. Rajinder Sir's Office
    'F05_04': {
        'name': "Rajinder Sir's Office (Dy. Registrar Admin)",
        'node': 'node_f0_rajinder_office_inside',
        'x': 286.0, 'y': 1050.0,
        'cat': 'office',
        'floor': 'floor_g',
        'loc_id': 'LOC_RAJINDER_OFFICE'
    },
    # 12. Location opposite Rajinder Sir's Office (Print / Office)
    'F05_05': {
        'name': "Location Opposite Rajinder Sir's Office (Print & Admin)",
        'node': 'node_f0_print_inside',
        'x': 726.0, 'y': 1050.0,
        'cat': 'office',
        'floor': 'floor_g',
        'loc_id': 'LOC_OPPOSITE_RAJINDER'
    },
    # 13. Computer Lab near washrooms and drinking water (LAB-A at top)
    'F06_02': {
        'name': 'Computer Lab (Near Washrooms & Drinking Water)',
        'node': 'node_f0_computer_lab',
        'x': 480.0, 'y': 27.0,
        'cat': 'laboratory',
        'floor': 'floor_g',
        'loc_id': 'LOC_COMP_LAB'
    },
    # 14. Drinking Water Area
    'F07_01': {
        'name': 'Drinking Water Area',
        'node': 'node_f0_drinking_water',
        'x': 338.0, 'y': 95.0,
        'cat': 'facility',
        'floor': 'floor_g',
        'loc_id': 'LOC_DRINKING_WATER'
    },
    # 15. Washroom Area
    'F08_01': {
        'name': 'Washroom Area (Ladies Washroom Angle)',
        'node': 'node_f0_ladies_washroom',
        'x': 342.0, 'y': 203.0,
        'cat': 'washroom',
        'floor': 'floor_g',
        'loc_id': 'LOC_WASHROOMS'
    },
    'F08_02': {
        'name': 'Washroom Area (Boys Washroom Angle)',
        'node': 'node_f0_boys_washroom',
        'x': 342.0, 'y': 281.0,
        'cat': 'washroom',
        'floor': 'floor_g',
        'loc_id': 'LOC_WASHROOMS'
    }
}

# Collect and encode landmarks
floor0_landmarks = []
floor1_landmarks = []

npz_files = glob.glob(os.path.join(dataset_dir, 'features', 'floor0', '**', '*.npz'), recursive=True)

for npz_path in sorted(npz_files):
    base_name = os.path.splitext(os.path.basename(npz_path))[0]
    data = np.load(npz_path)
    kps = data['keypoints']
    desc = data['descriptors']
    
    meta_info = meta_dict.get(base_name, {})
    mapping = AUDITED_MAPPING.get(base_name, {})
    target_floor = mapping.get('floor', 'floor_g')
    
    # Base64 encode descriptors
    desc_bytes = desc.tobytes()
    desc_b64 = base64.b64encode(desc_bytes).decode('ascii')
    
    # Store sample keypoints
    sample_kps = []
    for kp in kps[:20]:
        sample_kps.append({
            'x': round(float(kp[0]), 2),
            'y': round(float(kp[1]), 2),
            'size': round(float(kp[2]), 2),
            'angle': round(float(kp[3]), 2),
            'response': 1.0
        })
    
    category_folder = os.path.basename(os.path.dirname(npz_path))
    relative_img_path = f"assets/reference_images/floor0/{category_folder}/{base_name}.jpg"
    
    lm_obj = {
        'id': f"lm_{base_name}",
        'name': f"{mapping.get('name', base_name)} ({base_name})",
        'floorId': target_floor,
        'locationId': mapping.get('loc_id', meta_info.get('location_id', '')),
        'landmarksId': meta_info.get('landmark_id', ''),
        'x': mapping.get('x', 400.0),
        'y': mapping.get('y', 800.0),
        'facingAngleDeg': 0.0,
        'imagePath': relative_img_path,
        'descriptorBase64': desc_b64,
        'descriptorRows': desc.shape[0],
        'descriptorCols': desc.shape[1],
        'keypointCount': len(kps),
        'keypoints': sample_kps,
        'category': mapping.get('cat', 'general'),
        'associatedNodeId': mapping.get('node', 'node_f0_corridor_cross'),
        'isDraft': False
    }
    
    if target_floor == 'floor_1':
        floor1_landmarks.append(lm_obj)
    else:
        floor0_landmarks.append(lm_obj)

print(f"Audited Floor 0 landmarks: {len(floor0_landmarks)}")
print(f"Audited Floor 1 landmarks: {len(floor1_landmarks)}")

# Rooms on Floor 0
floor0_rooms = [
    {
        'id': 'g_room_main_entrance',
        'name': 'Main Entrance Gate',
        'code': 'ENTRANCE-MAIN',
        'category': 'entrance',
        'x': 23.0, 'y': 1510.0, 'width': 44.0, 'height': 40.0,
        'doorX': 67.0, 'doorY': 1530.0,
        'color': '#E0F2FE'
    },
    {
        'id': 'g_room_reception',
        'name': 'Reception',
        'code': 'REC-01',
        'category': 'office',
        'x': 78.0, 'y': 1520.0, 'width': 243.0, 'height': 71.0,
        'doorX': 321.0, 'doorY': 1550.0,
        'color': '#FFFBEB'
    },
    {
        'id': 'g_room_rec_stairs',
        'name': 'Reception-side Staircase',
        'code': 'STR-REC',
        'category': 'staircase',
        'x': 0.0, 'y': 1208.0, 'width': 243.0, 'height': 89.0,
        'doorX': 243.0, 'doorY': 1253.0,
        'color': '#F1F5F9'
    },
    {
        'id': 'g_room_rajinder_office',
        'name': "Rajinder Sir's Office (Dy. Registrar Admin)",
        'code': 'OFFICE-R',
        'category': 'office',
        'x': 225.0, 'y': 1006.0, 'width': 122.0, 'height': 87.0,
        'doorX': 347.0, 'doorY': 1040.0,
        'color': '#FEF3C7'
    },
    {
        'id': 'g_room_print',
        'name': "Location Opposite Rajinder Sir's Office (Print & Admin)",
        'code': 'PRINT-ADMIN',
        'category': 'office',
        'x': 648.0, 'y': 1027.0, 'width': 156.0, 'height': 45.0,
        'doorX': 648.0, 'doorY': 1050.0,
        'color': '#F3F4F6'
    },
    {
        'id': 'g_room_bentley_lab',
        'name': 'Bentley Lab',
        'code': 'LAB-BENTLEY',
        'category': 'laboratory',
        'x': 165.0, 'y': 768.0, 'width': 104.0, 'height': 71.0,
        'doorX': 269.0, 'doorY': 794.0,
        'color': '#E0E7FF'
    },
    {
        'id': 'g_room_legal_aid',
        'name': 'Legal Aid Counsel Room',
        'code': 'LEGAL-AID',
        'category': 'office',
        'x': 234.0, 'y': 604.0, 'width': 87.0, 'height': 87.0,
        'doorX': 321.0, 'doorY': 657.0,
        'color': '#ECFDF5'
    },
    {
        'id': 'g_room_aud_entrance',
        'name': 'Auditorium-side Entrance',
        'code': 'ENTRANCE-AUD',
        'category': 'entrance',
        'x': 174.0, 'y': 328.0, 'width': 69.0, 'height': 148.0,
        'doorX': 243.0, 'doorY': 410.0,
        'color': '#E0F2FE'
    },
    {
        'id': 'g_room_b_block_entrance',
        'name': 'B Block Entrance',
        'code': 'ENTRANCE-B',
        'category': 'entrance',
        'x': 657.0, 'y': 535.0, 'width': 70.0, 'height': 75.0,
        'doorX': 657.0, 'doorY': 561.0,
        'color': '#E0F2FE'
    },
    {
        'id': 'g_room_aud_stairs',
        'name': 'Auditorium-side Staircase',
        'code': 'STR-AUD',
        'category': 'staircase',
        'x': 578.0, 'y': 363.0, 'width': 218.0, 'height': 103.0,
        'doorX': 578.0, 'doorY': 410.0,
        'color': '#F1F5F9'
    },
    {
        'id': 'g_room_washrooms',
        'name': 'Washroom Area (Ladies & Boys)',
        'code': 'WASHROOMS',
        'category': 'facility',
        'x': 303.0, 'y': 164.0, 'width': 78.0, 'height': 156.0,
        'doorX': 381.0, 'doorY': 210.0,
        'color': '#FCE7F3'
    },
    {
        'id': 'g_room_drinking_water',
        'name': 'Drinking Water Area',
        'code': 'WATER',
        'category': 'facility',
        'x': 303.0, 'y': 61.0, 'width': 69.0, 'height': 69.0,
        'doorX': 372.0, 'doorY': 103.0,
        'color': '#E0F2FE'
    },
    {
        'id': 'g_room_1',
        'name': 'Room 1 (A Block Entrance Gate)',
        'code': 'ROOM-1',
        'category': 'classroom',
        'x': 579.0, 'y': 77.0, 'width': 77.0, 'height': 71.0,
        'doorX': 579.0, 'doorY': 112.0,
        'color': '#FEF9C3'
    },
    {
        'id': 'g_room_computer_lab',
        'name': 'Computer Lab (Near Washrooms & Water)',
        'code': 'LAB-COMPUTER',
        'category': 'laboratory',
        'x': 428.0, 'y': 1.0, 'width': 105.0, 'height': 52.0,
        'doorX': 480.0, 'doorY': 53.0,
        'color': '#EDE9FE'
    }
]

# Audited Destinations
floor0_destinations = [
    {
        'id': 'dest_main_entrance',
        'name': 'Main Entrance Gate',
        'category': 'entrance',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_main_entrance',
        'x': 45.0, 'y': 1530.0,
        'description': 'Main building entry gate (F01_09, F01_10, F02_03)'
    },
    {
        'id': 'dest_aud_entrance',
        'name': 'Auditorium-side Entrance',
        'category': 'entrance',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_aud_entrance',
        'x': 243.0, 'y': 410.0,
        'description': 'Auditorium outer entrance gate (F01_01, F01_02)'
    },
    {
        'id': 'dest_b_block_entrance',
        'name': 'B Block Entrance',
        'category': 'entrance',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_b_block_entrance',
        'x': 657.0, 'y': 561.0,
        'description': 'Entrance gate connecting to B Block (F01_03)'
    },
    {
        'id': 'dest_reception',
        'name': 'Reception & Receptionist Desk',
        'category': 'office',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_reception_inside',
        'x': 200.0, 'y': 1555.0,
        'description': 'Reception hall and front desk (F02_01, F02_02, F02_04, F02_05)'
    },
    {
        'id': 'dest_rec_stairs',
        'name': 'Reception-side Staircase',
        'category': 'staircase',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_rec_stairs',
        'x': 243.0, 'y': 1253.0,
        'description': 'Staircase near Reception to upper floors (F04_01, F04_02)'
    },
    {
        'id': 'dest_aud_stairs',
        'name': 'Auditorium-side Staircase',
        'category': 'staircase',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_aud_stairs',
        'x': 687.0, 'y': 414.0,
        'description': 'Staircase near Auditorium (F04_03, F04_04, F04_05)'
    },
    {
        'id': 'dest_bentley_lab',
        'name': 'Bentley Lab',
        'category': 'laboratory',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_bentley_lab_inside',
        'x': 217.0, 'y': 804.0,
        'description': 'Bentley Engineering and CAD Laboratory (F05_01, F06_01)'
    },
    {
        'id': 'dest_room1',
        'name': 'Room 1 (A Block Entrance)',
        'category': 'classroom',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_room1_inside',
        'x': 617.0, 'y': 112.0,
        'description': 'First room & adjoining corridor after entering A Block (F05_02, F05_03)'
    },
    {
        'id': 'dest_rajinder_office',
        'name': "Rajinder Sir's Office",
        'category': 'office',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_rajinder_office_inside',
        'x': 286.0, 'y': 1050.0,
        'description': "Dy. Registrar Admin office (F05_04)"
    },
    {
        'id': 'dest_opposite_rajinder',
        'name': "Location Opposite Rajinder Sir's Office",
        'category': 'office',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_print_inside',
        'x': 726.0, 'y': 1050.0,
        'description': "Print & admin office directly opposite Rajinder Sir's Office (F05_05)"
    },
    {
        'id': 'dest_computer_lab',
        'name': 'Computer Lab',
        'category': 'laboratory',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_computer_lab',
        'x': 480.0, 'y': 27.0,
        'description': 'Computer Lab situated near washrooms and drinking water (F06_02)'
    },
    {
        'id': 'dest_drinking_water',
        'name': 'Drinking Water Area',
        'category': 'facility',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_drinking_water',
        'x': 338.0, 'y': 95.0,
        'description': 'Drinking water dispenser area (F07_01)'
    },
    {
        'id': 'dest_washrooms',
        'name': 'Washroom Area',
        'category': 'washroom',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_ladies_washroom',
        'x': 342.0, 'y': 203.0,
        'description': 'Ladies & Boys washrooms (F08_01, F08_02)'
    },
    {
        'id': 'dest_legal_aid',
        'name': 'Legal Aid Counsel Room',
        'category': 'office',
        'floorId': 'floor_g',
        'nodeId': 'node_f0_legal_aid_inside',
        'x': 277.0, 'y': 648.0,
        'description': 'Legal Aid Clinic & Consultation Room'
    }
]

# Audited Floor 0 Navigation Nodes
floor0_nodes = [
    # Corridor Backbone
    {'id': 'node_f0_corridor_south', 'x': 441.0, 'y': 1550.0, 'floorId': 'floor_g', 'name': 'South Corridor (Reception Junction)', 'type': 'corridor'},
    {'id': 'node_f0_rec_stairs_junc', 'x': 441.0, 'y': 1253.0, 'floorId': 'floor_g', 'name': 'Reception Stairs Junction', 'type': 'corridor'},
    {'id': 'node_f0_print_junc', 'x': 441.0, 'y': 1050.0, 'floorId': 'floor_g', 'name': 'Rajinder Office Junction', 'type': 'corridor'},
    {'id': 'node_f0_bentley_junc', 'x': 441.0, 'y': 794.0, 'floorId': 'floor_g', 'name': 'Bentley Lab Junction', 'type': 'corridor'},
    {'id': 'node_f0_corridor_jog', 'x': 480.0, 'y': 794.0, 'floorId': 'floor_g', 'name': 'Mid-Corridor Jog (CO)', 'type': 'corridor'},
    {'id': 'node_f0_legal_aid_junc', 'x': 480.0, 'y': 657.0, 'floorId': 'floor_g', 'name': 'Legal Aid Junction', 'type': 'corridor'},
    {'id': 'node_f0_mid_door_junc', 'x': 480.0, 'y': 561.0, 'floorId': 'floor_g', 'name': 'B Block Door Junction', 'type': 'corridor'},
    {'id': 'node_f0_corridor_cross', 'x': 480.0, 'y': 410.0, 'floorId': 'floor_g', 'name': 'Central Corridor Cross', 'type': 'corridor'},
    {'id': 'node_f0_washrooms_junc', 'x': 480.0, 'y': 210.0, 'floorId': 'floor_g', 'name': 'Washrooms Junction', 'type': 'corridor'},
    {'id': 'node_f0_water_room1_junc', 'x': 480.0, 'y': 112.0, 'floorId': 'floor_g', 'name': 'Drinking Water & Room 1 Junction', 'type': 'corridor'},
    {'id': 'node_f0_comp_lab_junc', 'x': 480.0, 'y': 53.0, 'floorId': 'floor_g', 'name': 'Computer Lab Junction', 'type': 'corridor'},
    
    # Entrances (Strictly separated)
    {'id': 'node_f0_main_entrance', 'x': 45.0, 'y': 1530.0, 'floorId': 'floor_g', 'name': 'Main Entrance Gate', 'type': 'door'},
    {'id': 'node_f0_aud_entrance', 'x': 243.0, 'y': 410.0, 'floorId': 'floor_g', 'name': 'Auditorium-side Entrance', 'type': 'door'},
    {'id': 'node_f0_b_block_entrance', 'x': 657.0, 'y': 561.0, 'floorId': 'floor_g', 'name': 'B Block Entrance', 'type': 'door'},
    
    # Reception & Rooms
    {'id': 'node_f0_reception_door', 'x': 321.0, 'y': 1550.0, 'floorId': 'floor_g', 'name': 'Reception Gate / Door', 'type': 'door'},
    {'id': 'node_f0_reception_inside', 'x': 200.0, 'y': 1555.0, 'floorId': 'floor_g', 'name': 'Reception Desk & Area', 'type': 'room'},
    {'id': 'node_f0_rec_stairs', 'x': 243.0, 'y': 1253.0, 'floorId': 'floor_g', 'name': 'Reception-side Staircase', 'type': 'staircase'},
    {'id': 'node_f0_rajinder_office_door', 'x': 347.0, 'y': 1040.0, 'floorId': 'floor_g', 'name': 'Rajinder Office Door', 'type': 'door'},
    {'id': 'node_f0_rajinder_office_inside', 'x': 286.0, 'y': 1050.0, 'floorId': 'floor_g', 'name': "Rajinder Sir's Office", 'type': 'room'},
    {'id': 'node_f0_print_door', 'x': 648.0, 'y': 1050.0, 'floorId': 'floor_g', 'name': 'Print Room Door', 'type': 'door'},
    {'id': 'node_f0_print_inside', 'x': 726.0, 'y': 1050.0, 'floorId': 'floor_g', 'name': "Location Opposite Rajinder Sir's Office", 'type': 'room'},
    {'id': 'node_f0_bentley_lab_door', 'x': 269.0, 'y': 794.0, 'floorId': 'floor_g', 'name': 'Bentley Lab Door', 'type': 'door'},
    {'id': 'node_f0_bentley_lab_inside', 'x': 217.0, 'y': 804.0, 'floorId': 'floor_g', 'name': 'Bentley Lab', 'type': 'room'},
    {'id': 'node_f0_legal_aid_door', 'x': 321.0, 'y': 657.0, 'floorId': 'floor_g', 'name': 'Legal Aid Door', 'type': 'door'},
    {'id': 'node_f0_legal_aid_inside', 'x': 277.0, 'y': 648.0, 'floorId': 'floor_g', 'name': 'Legal Aid Counsel Room', 'type': 'room'},
    {'id': 'node_f0_aud_stairs_landing', 'x': 578.0, 'y': 410.0, 'floorId': 'floor_g', 'name': 'Auditorium Stairs Landing', 'type': 'corridor'},
    {'id': 'node_f0_aud_stairs', 'x': 687.0, 'y': 414.0, 'floorId': 'floor_g', 'name': 'Auditorium-side Staircase', 'type': 'staircase'},
    {'id': 'node_f0_washroom_door', 'x': 381.0, 'y': 210.0, 'floorId': 'floor_g', 'name': 'Washrooms Door', 'type': 'door'},
    {'id': 'node_f0_ladies_washroom', 'x': 342.0, 'y': 203.0, 'floorId': 'floor_g', 'name': 'Ladies Washroom', 'type': 'room'},
    {'id': 'node_f0_boys_washroom', 'x': 342.0, 'y': 281.0, 'floorId': 'floor_g', 'name': 'Boy Washroom', 'type': 'room'},
    {'id': 'node_f0_water_door', 'x': 372.0, 'y': 103.0, 'floorId': 'floor_g', 'name': 'Drinking Water Door', 'type': 'door'},
    {'id': 'node_f0_drinking_water', 'x': 338.0, 'y': 95.0, 'floorId': 'floor_g', 'name': 'Drinking Water Area', 'type': 'room'},
    {'id': 'node_f0_room1_door', 'x': 579.0, 'y': 112.0, 'floorId': 'floor_g', 'name': 'Room 1 Door', 'type': 'door'},
    {'id': 'node_f0_room1_inside', 'x': 617.0, 'y': 112.0, 'floorId': 'floor_g', 'name': 'Room 1 (A Block Entrance)', 'type': 'room'},
    {'id': 'node_f0_computer_lab', 'x': 480.0, 'y': 27.0, 'floorId': 'floor_g', 'name': 'Computer Lab (near Washrooms & Water)', 'type': 'room'},
    
    # Backwards-compatibility aliases for existing test suite
    {'id': 'node_g_entrance', 'x': 45.0, 'y': 1530.0, 'floorId': 'floor_g', 'name': 'Main Entrance Gate (Alias)', 'type': 'door'},
    {'id': 'node_g_comp_lab_inside', 'x': 480.0, 'y': 27.0, 'floorId': 'floor_g', 'name': 'Computer Lab (Alias)', 'type': 'room'}
]

# Audited Floor 0 Navigation Edges
floor0_edges = [
    # 1. Main Entrance & Reception
    {'from': 'node_f0_main_entrance', 'to': 'node_f0_reception_inside', 'walkable': True},
    {'from': 'node_g_entrance', 'to': 'node_f0_reception_inside', 'walkable': True},
    {'from': 'node_f0_reception_inside', 'to': 'node_f0_reception_door', 'walkable': True},
    {'from': 'node_f0_reception_door', 'to': 'node_f0_corridor_south', 'walkable': True},
    
    # 2. Reception Corridor South to Reception-side Stairs
    {'from': 'node_f0_corridor_south', 'to': 'node_f0_rec_stairs_junc', 'walkable': True},
    {'from': 'node_f0_rec_stairs_junc', 'to': 'node_f0_rec_stairs', 'walkable': True},
    
    # 3. Reception Stairs to Rajinder Office & Print
    {'from': 'node_f0_rec_stairs_junc', 'to': 'node_f0_print_junc', 'walkable': True},
    {'from': 'node_f0_print_junc', 'to': 'node_f0_rajinder_office_door', 'walkable': True},
    {'from': 'node_f0_rajinder_office_door', 'to': 'node_f0_rajinder_office_inside', 'walkable': True},
    {'from': 'node_f0_print_junc', 'to': 'node_f0_print_door', 'walkable': True},
    {'from': 'node_f0_print_door', 'to': 'node_f0_print_inside', 'walkable': True},
    
    # 4. Print Junction to Bentley Lab & Jog
    {'from': 'node_f0_print_junc', 'to': 'node_f0_bentley_junc', 'walkable': True},
    {'from': 'node_f0_bentley_junc', 'to': 'node_f0_bentley_lab_door', 'walkable': True},
    {'from': 'node_f0_bentley_lab_door', 'to': 'node_f0_bentley_lab_inside', 'walkable': True},
    {'from': 'node_f0_bentley_junc', 'to': 'node_f0_corridor_jog', 'walkable': True},
    
    # 5. Jog to Legal Aid
    {'from': 'node_f0_corridor_jog', 'to': 'node_f0_legal_aid_junc', 'walkable': True},
    {'from': 'node_f0_legal_aid_junc', 'to': 'node_f0_legal_aid_door', 'walkable': True},
    {'from': 'node_f0_legal_aid_door', 'to': 'node_f0_legal_aid_inside', 'walkable': True},
    
    # 6. Legal Aid to B Block Door
    {'from': 'node_f0_legal_aid_junc', 'to': 'node_f0_mid_door_junc', 'walkable': True},
    {'from': 'node_f0_mid_door_junc', 'to': 'node_f0_b_block_entrance', 'walkable': True},
    
    # 7. Mid Door to Central Corridor Cross
    {'from': 'node_f0_mid_door_junc', 'to': 'node_f0_corridor_cross', 'walkable': True},
    
    # 8. Central Corridor Cross to Auditorium Entrance & Auditorium Stairs
    {'from': 'node_f0_corridor_cross', 'to': 'node_f0_aud_entrance', 'walkable': True},
    {'from': 'node_f0_corridor_cross', 'to': 'node_f0_aud_stairs_landing', 'walkable': True},
    {'from': 'node_f0_aud_stairs_landing', 'to': 'node_f0_aud_stairs', 'walkable': True},
    
    # 9. Adjoining corridor from Auditorium Stairs to Room 1
    {'from': 'node_f0_aud_stairs_landing', 'to': 'node_f0_room1_door', 'walkable': True},
    
    # 10. Central Cross to Washrooms
    {'from': 'node_f0_corridor_cross', 'to': 'node_f0_washrooms_junc', 'walkable': True},
    {'from': 'node_f0_washrooms_junc', 'to': 'node_f0_washroom_door', 'walkable': True},
    {'from': 'node_f0_washroom_door', 'to': 'node_f0_ladies_washroom', 'walkable': True},
    {'from': 'node_f0_washroom_door', 'to': 'node_f0_boys_washroom', 'walkable': True},
    
    # 11. Washrooms to Drinking Water & Room 1
    {'from': 'node_f0_washrooms_junc', 'to': 'node_f0_water_room1_junc', 'walkable': True},
    {'from': 'node_f0_water_room1_junc', 'to': 'node_f0_water_door', 'walkable': True},
    {'from': 'node_f0_water_door', 'to': 'node_f0_drinking_water', 'walkable': True},
    {'from': 'node_f0_water_room1_junc', 'to': 'node_f0_room1_door', 'walkable': True},
    {'from': 'node_f0_room1_door', 'to': 'node_f0_room1_inside', 'walkable': True},
    
    # 12. Drinking Water to Computer Lab (near Washrooms & Water)
    {'from': 'node_f0_water_room1_junc', 'to': 'node_f0_comp_lab_junc', 'walkable': True},
    {'from': 'node_f0_comp_lab_junc', 'to': 'node_f0_computer_lab', 'walkable': True},
    {'from': 'node_f0_comp_lab_junc', 'to': 'node_g_comp_lab_inside', 'walkable': True}
]

# Floor 1 Definition
floor1_nodes = [
    {'id': 'node_f1_rec_stairs', 'x': 243.0, 'y': 1253.0, 'floorId': 'floor_1', 'name': 'First Floor Stairs (Reception side)', 'type': 'staircase'},
    {'id': 'node_f1_aud_stairs', 'x': 687.0, 'y': 414.0, 'floorId': 'floor_1', 'name': 'First Floor Stairs (Auditorium side)', 'type': 'staircase'},
    {'id': 'node_f1_central_cross', 'x': 480.0, 'y': 410.0, 'floorId': 'floor_1', 'name': 'First Floor Crossing', 'type': 'corridor'},
    {'id': 'node_f1_library_door', 'x': 579.0, 'y': 112.0, 'floorId': 'floor_1', 'name': 'Library Door L1', 'type': 'door'},
    {'id': 'node_f1_library_inside', 'x': 617.0, 'y': 112.0, 'floorId': 'floor_1', 'name': 'Central Library L1', 'type': 'room'}
]

floor1_edges = [
    {'from': 'node_f1_rec_stairs', 'to': 'node_f1_central_cross', 'walkable': True},
    {'from': 'node_f1_aud_stairs', 'to': 'node_f1_central_cross', 'walkable': True},
    {'from': 'node_f1_central_cross', 'to': 'node_f1_library_door', 'walkable': True},
    {'from': 'node_f1_library_door', 'to': 'node_f1_library_inside', 'walkable': True}
]

floor1_destinations = [
    {
        'id': 'dest_f1_library',
        'name': 'Central Library',
        'category': 'laboratory',
        'floorId': 'floor_1',
        'nodeId': 'node_f1_library_inside',
        'x': 617.0, 'y': 112.0,
        'description': 'First floor campus library and reading hall'
    },
    {
        'id': 'dest_f1_aud_stairs',
        'name': 'Auditorium Stairs L1',
        'category': 'staircase',
        'floorId': 'floor_1',
        'nodeId': 'node_f1_aud_stairs',
        'x': 687.0, 'y': 414.0,
        'description': 'Stairs landing to ground floor'
    }
]

# Inter-floor Connections
inter_floor_conns = [
    {
        'id': 'conn_rec_stairs_0_to_1',
        'name': 'Reception Staircase',
        'type': 'staircase',
        'fromFloorId': 'floor_g',
        'toFloorId': 'floor_1',
        'fromNodeId': 'node_f0_rec_stairs',
        'toNodeId': 'node_f1_rec_stairs',
        'bidirectional': True,
        'travelCost': 15.0,
        'instruction': 'Take Reception Staircase to First Floor'
    },
    {
        'id': 'conn_aud_stairs_0_to_1',
        'name': 'Auditorium Staircase',
        'type': 'staircase',
        'fromFloorId': 'floor_g',
        'toFloorId': 'floor_1',
        'fromNodeId': 'node_f0_aud_stairs',
        'toNodeId': 'node_f1_aud_stairs',
        'bidirectional': True,
        'travelCost': 15.0,
        'instruction': 'Take Auditorium Staircase to First Floor'
    }
]

# Assembled Building Structure
building_data = {
    'building': {
        'id': 'eng_block',
        'name': 'Engineering & Technology Block (Academic Block A)',
        'code': 'BLOCK-A',
        'description': 'Audited Floor 0 layout: Separate Main, Auditorium and B Block entrances, Bentley Lab, Rajinder Sir Office, Opposite Office, Computer Lab near Washrooms and Drinking Water, Room 1, and Staircases.',
        'scalePixelsPerMeter': 25.0,
        'publishedVersion': 3,
        'isDraft': False,
        'floors': [
            {
                'id': 'floor_g',
                'name': 'Floor 0 (Ground Floor)',
                'shortName': 'Level 0',
                'level': 0,
                'width': 814.0,
                'height': 1600.0,
                'mapImagePath': 'assets/maps/floor0_map.jpeg',
                'isDraft': False,
                'rooms': floor0_rooms,
                'walls': [],
                'destinations': floor0_destinations,
                'nodes': floor0_nodes,
                'edges': floor0_edges,
                'landmarks': floor0_landmarks
            },
            {
                'id': 'floor_1',
                'name': 'Floor 1 (First Floor)',
                'shortName': 'Level 1',
                'level': 1,
                'width': 814.0,
                'height': 1600.0,
                'isDraft': False,
                'rooms': [],
                'walls': [],
                'destinations': floor1_destinations,
                'nodes': floor1_nodes,
                'edges': floor1_edges,
                'landmarks': floor1_landmarks
            }
        ],
        'interFloorConnections': inter_floor_conns
    }
}

output_path = os.path.join(base_dir, 'assets', 'data', 'building_data.json')
with open(output_path, 'w', encoding='utf-8') as f:
    json.dump(building_data, f, indent=2)

print(f"Successfully generated audited dataset in {output_path} (size: {os.path.getsize(output_path)} bytes)")
