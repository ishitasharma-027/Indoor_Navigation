import cv2
import numpy as np
import os

orb = cv2.ORB_create(nfeatures=1500)
bf = cv2.BFMatcher(cv2.NORM_HAMMING, crossCheck=False)

def get_descriptors(path):
    img = cv2.imread(path, cv2.IMREAD_GRAYSCALE)
    if img is None:
        return None, None
    kp, des = orb.detectAndCompute(img, None)
    return kp, des

def match(des1, des2):
    if des1 is None or des2 is None or len(des1) < 2 or len(des2) < 2:
        return 0
    matches = bf.knnMatch(des1, des2, k=2)
    good = []
    for m, n in matches:
        if m.distance < 0.75 * n.distance:
            good.append(m)
    return len(good)

f0_stairs = [
    ("F04_01 (Rec base)", "assets/reference_images/floor0/staircase/F04_01.jpg"),
    ("F04_02 (Rec flight)", "assets/reference_images/floor0/staircase/F04_02.jpg"),
    ("F04_03 (Aud base)", "assets/reference_images/floor0/staircase/F04_03.jpg"),
    ("F04_04 (Aud flight)", "assets/reference_images/floor0/staircase/F04_04.jpg"),
    ("F04_05 (Aud top)", "assets/reference_images/floor0/staircase/F04_05.jpg"),
]

f1_stairs = [
    ("U03_01", "Indoor Navigation Dataset/processed_images/floor1/staircase/U03_01.jpg"),
    ("U03_02", "Indoor Navigation Dataset/processed_images/floor1/staircase/U03_02.jpg"),
]

f0_descs = [(name, get_descriptors(path)[1]) for name, path in f0_stairs]

for f1_name, f1_path in f1_stairs:
    kp, des1 = get_descriptors(f1_path)
    print(f"\nMatching {f1_name}:")
    for f0_name, des0 in f0_descs:
        cnt = match(des1, des0)
        print(f"  vs {f0_name}: {cnt} good matches")
