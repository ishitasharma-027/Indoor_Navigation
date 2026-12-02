import os
import json
import numpy as np
import cv2
from PIL import Image, ImageOps
import pillow_heif

pillow_heif.register_heif_opener()

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
DATASET_DIR = os.path.abspath(os.path.join(SCRIPT_DIR, '..'))

RAW_F1 = os.path.join(DATASET_DIR, 'raw_images', 'floor1')
PROC_F1 = os.path.join(DATASET_DIR, 'processed_images', 'floor1')
FEAT_F1 = os.path.join(DATASET_DIR, 'features', 'floor1')
ANNOT_DIR = os.path.join(DATASET_DIR, 'annotations')

print("=" * 100)
print("AUDIT: FLOOR 1 PROCESSED IMAGES, FEATURES, AND ORIENTATION")
print("=" * 100)

audit_results = []

for root, dirs, files in os.walk(RAW_F1):
    for f in sorted(files):
        raw_p = os.path.join(root, f)
        rel = os.path.relpath(raw_p, RAW_F1).replace("\\", "/")
        stem = os.path.splitext(f)[0]
        ext = os.path.splitext(f)[1].lower()
        subfolder = os.path.dirname(rel)

        # 1. Inspect Raw Image
        pil_raw = Image.open(raw_p)
        raw_w, raw_h = pil_raw.size
        exif = pil_raw.getexif()
        orientation_tag = exif.get(0x0112, 1) if exif else 1

        # Check oriented dimensions
        pil_oriented = ImageOps.exif_transpose(pil_raw)
        oriented_w, oriented_h = pil_oriented.size

        raw_ar = oriented_w / oriented_h

        # 2. Inspect Processed Image
        proc_rel = f"{subfolder}/{stem}.jpg"
        proc_p = os.path.join(PROC_F1, subfolder, f"{stem}.jpg")
        proc_exists = os.path.exists(proc_p)

        proc_shape = None
        proc_ar = None
        distortion_factor = None
        if proc_exists:
            proc_img = cv2.imread(proc_p)
            if proc_img is not None:
                proc_h, proc_w, _ = proc_img.shape
                proc_shape = (proc_w, proc_h)
                proc_ar = proc_w / proc_h
                distortion_factor = round(proc_ar / raw_ar, 3)

        # 3. Inspect Feature Archive
        feat_rel = f"{subfolder}/{stem}.npz"
        feat_p = os.path.join(FEAT_F1, subfolder, f"{stem}.npz")
        feat_exists = os.path.exists(feat_p)

        feat_kps_count = 0
        feat_des_shape = None
        kps_x_range = None
        kps_y_range = None

        if feat_exists:
            npz = np.load(feat_p)
            if 'keypoints' in npz and 'descriptors' in npz:
                kps = npz['keypoints']
                des = npz['descriptors']
                feat_kps_count = len(kps)
                feat_des_shape = des.shape
                if len(kps) > 0:
                    kps_x_range = (round(float(kps[:, 0].min()), 1), round(float(kps[:, 0].max()), 1))
                    kps_y_range = (round(float(kps[:, 1].min()), 1), round(float(kps[:, 1].max()), 1))

        audit_results.append({
            "file": rel,
            "raw_size": (raw_w, raw_h),
            "exif_orientation": orientation_tag,
            "oriented_size": (oriented_w, oriented_h),
            "raw_aspect_ratio": round(raw_ar, 3),
            "raw_orientation_type": "PORTRAIT" if oriented_h > oriented_w else "LANDSCAPE",
            "proc_exists": proc_exists,
            "proc_shape": proc_shape,
            "proc_aspect_ratio": round(proc_ar, 3) if proc_ar else None,
            "distortion_factor": distortion_factor,
            "feat_exists": feat_exists,
            "feat_kps_count": feat_kps_count,
            "feat_des_shape": feat_des_shape,
            "kps_x_range": kps_x_range,
            "kps_y_range": kps_y_range
        })

print(f"{'Source Image':<25} | {'Raw Oriented':<12} | {'Raw AR':<7} | {'Proc Size':<10} | {'Proc AR':<8} | {'Distortion':<10} | {'Features':<10}")
print("-" * 105)
for r in audit_results:
    proc_sz_str = f"{r['proc_shape'][0]}x{r['proc_shape'][1]}" if r['proc_shape'] else "EXCLUDED"
    proc_ar_str = str(r['proc_aspect_ratio']) if r['proc_aspect_ratio'] else "-"
    dist_str = f"{r['distortion_factor']}x" if r['distortion_factor'] else "-"
    feat_str = f"{r['feat_kps_count']} kps" if r['feat_exists'] else "NONE"
    print(f"{r['file']:<25} | {r['oriented_size'][0]}x{r['oriented_size'][1]:<7} | {r['raw_aspect_ratio']:<7} | {proc_sz_str:<10} | {proc_ar_str:<8} | {dist_str:<10} | {feat_str:<10}")

print("\n" + "=" * 100)
print("METADATA & DUPLICATE EXCLUSION AUDIT:")
with open(os.path.join(ANNOT_DIR, 'floor1_metadata.json')) as f:
    meta_json = json.load(f)

print(f"Total in JSON: {len(meta_json['images'])}")
print(f"Reported Processed Matching Count: {meta_json['processed_matching_count']}")
print(f"Reported Excluded Duplicate Count: {meta_json['excluded_duplicate_count']}")

u10 = [img for img in meta_json['images'] if 'U01_10' in img['file_name']][0]
u02 = [img for img in meta_json['images'] if 'U02_02' in img['file_name']][0]

print(f"\nU01_10 Status: {u10['status']}, Action: {u10['action']}")
print(f"  Processed File: {u10['processed_file']}")
print(f"  Feature File: {u10['feature_file']}")
print(f"  Duplicate of: {u10['duplicate_of']}")

print(f"\nU02_02 Status: {u02['status']}, Action: {u02['action']}")
print(f"  Processed File: {u02['processed_file']}")
print(f"  Feature File: {u02['feature_file']}")
print(f"  Notes: {u02['notes']}")
