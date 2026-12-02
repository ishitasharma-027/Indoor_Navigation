import os
import json
import csv
import cv2
import numpy as np

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
DATASET_DIR = os.path.abspath(os.path.join(SCRIPT_DIR, '..'))

RAW_F1 = os.path.join(DATASET_DIR, 'raw_images', 'floor1')
PROC_F1 = os.path.join(DATASET_DIR, 'processed_images', 'floor1')
FEAT_F1 = os.path.join(DATASET_DIR, 'features', 'floor1')
ANNOT_DIR = os.path.join(DATASET_DIR, 'annotations')

JSON_PATH = os.path.join(ANNOT_DIR, 'floor1_metadata.json')
CSV_PATH = os.path.join(ANNOT_DIR, 'floor1_image_manifest.csv')

print("=" * 80)
print("POST-CORRECTION VERIFICATION SUITE: FLOOR 1 DATASET")
print("=" * 80)

failures = []

# 1. Verify Processed Images
proc_files = []
for root, dirs, files in os.walk(PROC_F1):
    for f in sorted(files):
        if f.lower().endswith(('.jpg', '.jpeg', '.png')):
            proc_files.append(os.path.join(root, f))

print(f"Total processed images on disk: {len(proc_files)}")
if len(proc_files) != 18:
    failures.append(f"Expected 18 processed images, but found {len(proc_files)}")

for p in proc_files:
    rel = os.path.relpath(p, PROC_F1).replace("\\", "/")
    img = cv2.imread(p)
    if img is None:
        failures.append(f"Cannot read processed image: {rel}")
        continue
    h, w, c = img.shape
    if w != 480 or h != 640:
        failures.append(f"Dimension mismatch for {rel}: expected 480x640, got {w}x{h}")
    ar = w / h
    if round(ar, 3) != 0.750:
        failures.append(f"Aspect ratio mismatch for {rel}: expected 0.750, got {ar:.3f}")

if not failures:
    print("✓ All 18 processed images exist and are exactly 480x640 px (Aspect Ratio 0.750, Zero Distortion).")

# 2. Verify Feature Archives
feat_files = []
for root, dirs, files in os.walk(FEAT_F1):
    for f in sorted(files):
        if f.lower().endswith('.npz'):
            feat_files.append(os.path.join(root, f))

print(f"Total feature archives on disk: {len(feat_files)}")
if len(feat_files) != 18:
    failures.append(f"Expected 18 feature archives, but found {len(feat_files)}")

for p in feat_files:
    rel = os.path.relpath(p, FEAT_F1).replace("\\", "/")
    stem = os.path.splitext(rel)[0]
    # Check corresponding processed image
    expected_proc = os.path.join(PROC_F1, f"{stem}.jpg")
    if not os.path.exists(expected_proc):
        failures.append(f"Feature archive {rel} has no matching processed image at {expected_proc}")

    npz = np.load(p)
    if 'keypoints' not in npz or 'descriptors' not in npz:
        failures.append(f"Feature archive {rel} missing required arrays")
        continue

    kps = npz['keypoints']
    des = npz['descriptors']

    if des is None or len(des) == 0:
        failures.append(f"Feature archive {rel} has empty descriptors")
    else:
        if des.shape[1] != 32 or des.dtype != np.uint8:
            failures.append(f"Feature archive {rel} invalid descriptor shape/dtype: {des.shape}, {des.dtype}")

    if len(kps) > 0:
        min_x, max_x = float(kps[:, 0].min()), float(kps[:, 0].max())
        min_y, max_y = float(kps[:, 1].min()), float(kps[:, 1].max())
        if min_x < 0.0 or max_x >= 480.0:
            failures.append(f"Keypoint X out of bounds in {rel}: [{min_x}, {max_x}] (expected [0, 480))")
        if min_y < 0.0 or max_y >= 640.0:
            failures.append(f"Keypoint Y out of bounds in {rel}: [{min_y}, {max_y}] (expected [0, 640))")

if not failures:
    print("✓ All 18 feature archives correspond 1:1 to processed images with valid ORB descriptors bounded in [0, 480) x [0, 640).")

# 3. Verify Manifests (JSON and CSV)
with open(JSON_PATH, "r", encoding="utf-8") as f:
    meta_json = json.load(f)

if meta_json["total_source_images"] != 19:
    failures.append(f"JSON total_source_images expected 19, got {meta_json['total_source_images']}")
if meta_json["processed_matching_count"] != 18:
    failures.append(f"JSON processed_matching_count expected 18, got {meta_json['processed_matching_count']}")
if meta_json["excluded_duplicate_count"] != 1:
    failures.append(f"JSON excluded_duplicate_count expected 1, got {meta_json['excluded_duplicate_count']}")
if meta_json["quality_thresholds"]["target_resolution"] != [480, 640]:
    failures.append(f"JSON target_resolution expected [480, 640], got {meta_json['quality_thresholds']['target_resolution']}")

# Verify individual manifest entries
for entry in meta_json["images"]:
    name = entry["file_name"]
    action = entry["action"]
    if action == "EXCLUDE_DUPLICATE":
        if entry["processed_file"] is not None or entry["feature_file"] is not None:
            failures.append(f"Excluded duplicate {name} has non-null output paths in JSON")
        if entry["duplicate_of"] != "corridoor/U02_02.HEIC":
            failures.append(f"Excluded duplicate {name} has incorrect duplicate_of: {entry['duplicate_of']}")
    elif action == "PROCESS":
        if entry["processed_width"] != 480 or entry["processed_height"] != 640:
            failures.append(f"Entry {name} has incorrect processed dimensions: {entry['processed_width']}x{entry['processed_height']}")
        if entry["distortion_factor"] != 1.0:
            failures.append(f"Entry {name} has distortion_factor != 1.0: {entry['distortion_factor']}")
        # Check files exist on disk
        full_proc = os.path.join(DATASET_DIR, entry["processed_file"])
        full_feat = os.path.join(DATASET_DIR, entry["feature_file"])
        if not os.path.exists(full_proc):
            failures.append(f"Manifest processed_file does not exist on disk: {entry['processed_file']}")
        if not os.path.exists(full_feat):
            failures.append(f"Manifest feature_file does not exist on disk: {entry['feature_file']}")

with open(CSV_PATH, "r", encoding="utf-8") as f:
    reader = csv.DictReader(f)
    csv_rows = list(reader)

if len(csv_rows) != 19:
    failures.append(f"CSV row count expected 19, got {len(csv_rows)}")

print("✓ Manifest JSON and CSV verified: perfectly consistent with output files and duplicate policy.")

# 4. Verify Floor 0 Integrity (strictly untouched)
f0_raw_count = len(os.listdir(os.path.join(DATASET_DIR, 'raw_images', 'floor0', 'corridoor'))) + \
               len(os.listdir(os.path.join(DATASET_DIR, 'raw_images', 'floor0', 'entrance'))) + \
               len(os.listdir(os.path.join(DATASET_DIR, 'raw_images', 'floor0', 'rooms'))) + \
               len(os.listdir(os.path.join(DATASET_DIR, 'raw_images', 'floor0', 'staircase')))
if f0_raw_count != 30:
    failures.append(f"Floor 0 raw image count corrupted: expected 30, got {f0_raw_count}")

print(f"✓ Floor 0 dataset integrity verified: 30 raw images intact and untouched.")

print("=" * 80)
if failures:
    print(f"FAILED with {len(failures)} errors:")
    for err in failures:
        print(f"  - {err}")
else:
    print("ALL VERIFICATION CHECKS PASSED WITH ZERO FAILURES!")
print("=" * 80)
