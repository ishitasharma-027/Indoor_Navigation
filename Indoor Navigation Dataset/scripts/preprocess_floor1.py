import os
import hashlib
import json
import csv
import numpy as np
import cv2
from PIL import Image, ImageOps
import pillow_heif

# Register HEIF opener with Pillow
pillow_heif.register_heif_opener()

# Directory configuration
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
DATASET_DIR = os.path.abspath(os.path.join(SCRIPT_DIR, '..'))

RAW_FLOOR1_DIR = os.path.join(DATASET_DIR, 'raw_images', 'floor1')
PROCESSED_FLOOR1_DIR = os.path.join(DATASET_DIR, 'processed_images', 'floor1')
FEATURES_FLOOR1_DIR = os.path.join(DATASET_DIR, 'features', 'floor1')
ANNOTATIONS_DIR = os.path.join(DATASET_DIR, 'annotations')

# Ensure target directories exist
os.makedirs(PROCESSED_FLOOR1_DIR, exist_ok=True)
os.makedirs(FEATURES_FLOOR1_DIR, exist_ok=True)
os.makedirs(ANNOTATIONS_DIR, exist_ok=True)

# Quality review thresholds (Flags only - no silent drops)
BLUR_THRESHOLD = 60.0
MIN_FEATURE_THRESHOLD = 200

# Target resolution for Floor 1: 480x640 (Portrait 3:4, Zero Distortion)
TARGET_WIDTH = 480
TARGET_HEIGHT = 640

# ORB detector matching Floor 0 pipeline
orb = cv2.ORB_create(nfeatures=1500)

manifest = []

print("=" * 80)
print("FLOOR 1 DEDICATED PREPROCESSING PIPELINE (ASPECT-PRESERVING PORTRAIT 480x640)")
print(f"Source Folder:    {RAW_FLOOR1_DIR}")
print(f"Processed Folder: {PROCESSED_FLOOR1_DIR}")
print(f"Features Folder:  {FEATURES_FLOOR1_DIR}")
print(f"Target Output:    {TARGET_WIDTH}x{TARGET_HEIGHT} (Portrait 3:4, 1.000x Distortion)")
print("=" * 80)

# Step 1: Scan and sort all Floor 1 raw images
all_raw_files = []
for root, dirs, files in os.walk(RAW_FLOOR1_DIR):
    for f in sorted(files):
        all_raw_files.append(os.path.join(root, f))

# Step 2: Calculate MD5 hashes and identify duplicates
md5_map = {}
for path in all_raw_files:
    rel_path = os.path.relpath(path, RAW_FLOOR1_DIR)
    with open(path, 'rb') as fp:
        md5 = hashlib.md5(fp.read()).hexdigest()
    if md5 not in md5_map:
        md5_map[md5] = []
    md5_map[md5].append(rel_path)

print(f"Total raw images discovered: {len(all_raw_files)}")

# Process each file
for path in all_raw_files:
    rel_path = os.path.relpath(path, RAW_FLOOR1_DIR)
    subfolder = os.path.dirname(rel_path)
    file_name = os.path.basename(path)
    file_stem = os.path.splitext(file_name)[0]
    file_ext = os.path.splitext(file_name)[1].lower()
    file_size = os.path.getsize(path)

    with open(path, 'rb') as fp:
        file_md5 = hashlib.md5(fp.read()).hexdigest()

    entry = {
        "file_name": file_name,
        "stem": file_stem,
        "subfolder": subfolder,
        "rel_path": rel_path.replace("\\", "/"),
        "raw_format": file_ext,
        "raw_size_bytes": file_size,
        "md5": file_md5,
        "decode_status": "PENDING",
        "raw_width": None,
        "raw_height": None,
        "processed_width": None,
        "processed_height": None,
        "aspect_ratio": None,
        "distortion_factor": None,
        "blur_variance": None,
        "orb_feature_count": None,
        "processed_file": None,
        "feature_file": None,
        "is_duplicate": False,
        "duplicate_of": None,
        "action": "PROCESS",
        "review_flags": [],
        "notes": ""
    }

    # Check for duplicate relationships
    duplicates = [p.replace("\\", "/") for p in md5_map[file_md5] if p != rel_path]
    if duplicates:
        entry["is_duplicate"] = True
        # Explicit policy: Exclude rooms/U01_10.HEIC, retain corridoor/U02_02.HEIC
        if rel_path.replace("\\", "/") == "rooms/U01_10.HEIC":
            entry["action"] = "EXCLUDE_DUPLICATE"
            entry["duplicate_of"] = "corridoor/U02_02.HEIC"
            entry["review_flags"].append("DUPLICATE_EXCLUDED_FROM_MATCHING")
            entry["notes"] = "Byte-identical duplicate of corridoor/U02_02.HEIC. Excluded from matching set to prevent ambiguous room/corridor localization."
        else:
            entry["notes"] = f"Byte-identical duplicate exists at: {', '.join(duplicates)}"

    # Decode image preserving orientation
    decoded_rgb = None
    try:
        if file_ext in ['.heic', '.heif']:
            pil_img = Image.open(path)
            # Transpose orientation based on EXIF tag
            pil_img = ImageOps.exif_transpose(pil_img)
            decoded_rgb = np.array(pil_img.convert('RGB'))
            entry["decode_status"] = "SUCCESS_HEIC"
        elif file_ext in ['.jpg', '.jpeg', '.png']:
            pil_img = Image.open(path)
            pil_img = ImageOps.exif_transpose(pil_img)
            decoded_rgb = np.array(pil_img.convert('RGB'))
            entry["decode_status"] = "SUCCESS_JPEG"
        else:
            entry["decode_status"] = "UNSUPPORTED_FORMAT"
            entry["review_flags"].append("UNSUPPORTED_FORMAT")
    except Exception as e:
        entry["decode_status"] = f"DECODE_ERROR: {str(e)}"
        entry["review_flags"].append("DECODE_FAILURE")

    if decoded_rgb is not None:
        raw_h, raw_w, _ = decoded_rgb.shape
        entry["raw_width"] = raw_w
        entry["raw_height"] = raw_h
        entry["aspect_ratio"] = round(raw_w / raw_h, 3)

        # Compute blur variance on raw grayscale image
        gray_raw = cv2.cvtColor(decoded_rgb, cv2.COLOR_RGB2GRAY)
        lap_var = float(cv2.Laplacian(gray_raw, cv2.CV_64F).var())
        entry["blur_variance"] = round(lap_var, 2)
        if lap_var < BLUR_THRESHOLD:
            entry["review_flags"].append(f"LOW_BLUR_SCORE ({lap_var:.1f} < {BLUR_THRESHOLD})")

        # Floor 1 aspect-preserving standardization: resize to exactly (width=480, height=640)
        # Note: cv2.resize takes (width, height)
        resized_rgb = cv2.resize(decoded_rgb, (TARGET_WIDTH, TARGET_HEIGHT), interpolation=cv2.INTER_AREA)
        resized_bgr = cv2.cvtColor(resized_rgb, cv2.COLOR_RGB2BGR)
        resized_gray = cv2.cvtColor(resized_rgb, cv2.COLOR_RGB2GRAY)

        # Compute ORB features on standardized 480x640 portrait grayscale
        kp, des = orb.detectAndCompute(resized_gray, None)
        feature_count = len(kp) if kp is not None else 0
        entry["orb_feature_count"] = feature_count
        if feature_count < MIN_FEATURE_THRESHOLD:
            entry["review_flags"].append(f"LOW_FEATURE_COUNT ({feature_count} < {MIN_FEATURE_THRESHOLD})")

        # Save outputs if not excluded
        if entry["action"] != "EXCLUDE_DUPLICATE":
            entry["processed_width"] = TARGET_WIDTH
            entry["processed_height"] = TARGET_HEIGHT
            entry["distortion_factor"] = round((TARGET_WIDTH / TARGET_HEIGHT) / (raw_w / raw_h), 3)

            # Save standardized processed JPEG
            out_subfolder = os.path.join(PROCESSED_FLOOR1_DIR, subfolder)
            os.makedirs(out_subfolder, exist_ok=True)
            out_jpg_name = f"{file_stem}.jpg"
            out_jpg_path = os.path.join(out_subfolder, out_jpg_name)
            # High quality JPEG save (quality 95)
            cv2.imwrite(out_jpg_path, resized_bgr, [int(cv2.IMWRITE_JPEG_QUALITY), 95])
            entry["processed_file"] = os.path.relpath(out_jpg_path, DATASET_DIR).replace("\\", "/")

            # Save ORB features as .npz (matching Floor 0 format)
            feat_subfolder = os.path.join(FEATURES_FLOOR1_DIR, subfolder)
            os.makedirs(feat_subfolder, exist_ok=True)
            out_npz_name = f"{file_stem}.npz"
            out_npz_path = os.path.join(feat_subfolder, out_npz_name)

            if des is not None and len(kp) > 0:
                points = np.array([
                    [p.pt[0], p.pt[1], p.size, p.angle]
                    for p in kp
                ], dtype=np.float32)
                np.savez_compressed(out_npz_path, keypoints=points, descriptors=des)
                entry["feature_file"] = os.path.relpath(out_npz_path, DATASET_DIR).replace("\\", "/")
        else:
            print(f"Skipping output generation for excluded duplicate: {rel_path}")

    # Determine overall status
    if "DECODE_FAILURE" in entry["review_flags"] or "UNSUPPORTED_FORMAT" in entry["review_flags"]:
        entry["status"] = "FAILED"
    elif entry["action"] == "EXCLUDE_DUPLICATE":
        entry["status"] = "EXCLUDED_DUPLICATE"
    elif len(entry["review_flags"]) > 0:
        entry["status"] = "FLAGGED_FOR_REVIEW"
    else:
        entry["status"] = "PASSED"

    manifest.append(entry)
    flags_str = f" [FLAGS: {', '.join(entry['review_flags'])}]" if entry['review_flags'] else ""
    proc_dim_str = f"-> Proc: {entry['processed_width']}x{entry['processed_height']} (Distortion: {entry['distortion_factor']}x)" if entry['processed_width'] else "-> EXCLUDED"
    print(f"[{entry['status']:<18}] {rel_path:<28} {proc_dim_str} | Blur: {entry['blur_variance']} | ORB: {entry['orb_feature_count']}{flags_str}")

# Save JSON manifest
json_path = os.path.join(ANNOTATIONS_DIR, "floor1_metadata.json")
with open(json_path, "w", encoding="utf-8") as f:
    json.dump({
        "floor_id": "floor_1",
        "description": "Floor 1 image preprocessing manifest and review audit (Aspect-Preserving Portrait 480x640)",
        "total_source_images": len(manifest),
        "processed_matching_count": sum(1 for e in manifest if e["action"] == "PROCESS"),
        "excluded_duplicate_count": sum(1 for e in manifest if e["action"] == "EXCLUDE_DUPLICATE"),
        "quality_thresholds": {
            "blur_variance_threshold": BLUR_THRESHOLD,
            "min_orb_features": MIN_FEATURE_THRESHOLD,
            "target_resolution": [TARGET_WIDTH, TARGET_HEIGHT],
            "target_aspect_ratio": "3:4 (0.750)",
            "distortion_factor": 1.0
        },
        "images": manifest
    }, f, indent=2)

# Save CSV manifest
csv_path = os.path.join(ANNOTATIONS_DIR, "floor1_image_manifest.csv")
fieldnames = [
    "file_name", "subfolder", "rel_path", "raw_format", "raw_size_bytes", "md5",
    "decode_status", "raw_width", "raw_height", "processed_width", "processed_height",
    "aspect_ratio", "distortion_factor", "blur_variance", "orb_feature_count",
    "status", "action", "is_duplicate", "duplicate_of", "processed_file", "feature_file",
    "review_flags", "notes"
]
with open(csv_path, "w", newline="", encoding="utf-8") as f:
    writer = csv.DictWriter(f, fieldnames=fieldnames)
    writer.writeheader()
    for row in manifest:
        row_copy = row.copy()
        row_copy["review_flags"] = "; ".join(row_copy["review_flags"])
        del row_copy["stem"]
        writer.writerow(row_copy)

print("=" * 80)
print(f"Manifest written to: {json_path}")
print(f"Manifest CSV written to: {csv_path}")
print("=" * 80)
