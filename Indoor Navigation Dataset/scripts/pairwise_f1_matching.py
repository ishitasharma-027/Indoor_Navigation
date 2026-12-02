import cv2
import numpy as np
import os

orb = cv2.ORB_create(nfeatures=1500)
bf = cv2.BFMatcher(cv2.NORM_HAMMING, crossCheck=False)

def get_des(p):
    img = cv2.imread(p, cv2.IMREAD_GRAYSCALE)
    if img is None: return None
    _, des = orb.detectAndCompute(img, None)
    return des

def match(des1, des2):
    if des1 is None or des2 is None or len(des1) < 2 or len(des2) < 2: return 0
    m = bf.knnMatch(des1, des2, k=2)
    return len([x for x, y in m if x.distance < 0.75 * y.distance])

# Gather all 18 images
all_imgs = []
base_dir = "Indoor Navigation Dataset/processed_images/floor1"
for sub in ["corridoor", "rooms", "staircase"]:
    sub_dir = os.path.join(base_dir, sub)
    for f in sorted(os.listdir(sub_dir)):
        if f.endswith(".jpg"):
            stem = os.path.splitext(f)[0]
            all_imgs.append((f"{sub[:4]}_{stem}", os.path.join(sub_dir, f)))

print(f"Loaded {len(all_imgs)} images. Extracting descriptors...")
descriptors = [get_des(p) for _, p in all_imgs]

# Matrix
N = len(all_imgs)
mat = np.zeros((N, N), dtype=int)
for i in range(N):
    for j in range(i+1, N):
        m = match(descriptors[i], descriptors[j])
        mat[i, j] = m
        mat[j, i] = m

print("\nStrong pairwise matches (matches >= 25):")
for i in range(N):
    for j in range(i+1, N):
        if mat[i, j] >= 20:
            print(f"  {all_imgs[i][0]:12s} <--> {all_imgs[j][0]:12s} : {mat[i, j]} matches")
