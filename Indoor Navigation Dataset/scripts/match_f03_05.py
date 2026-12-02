import cv2
import numpy as np

orb = cv2.ORB_create(nfeatures=1500)
bf = cv2.BFMatcher(cv2.NORM_HAMMING, crossCheck=False)

def get_des(p):
    img = cv2.imread(p, cv2.IMREAD_GRAYSCALE)
    if img is None: return None
    _, des = orb.detectAndCompute(img, None)
    return des

def match(des1, des2):
    if des1 is None or des2 is None: return 0
    m = bf.knnMatch(des1, des2, k=2)
    return len([x for x, y in m if x.distance < 0.75 * y.distance])

f03_05_des = get_des("assets/reference_images/floor0/corridoor/F03_05.jpg")

print("Matching F03_05 vs Floor 1 corridor images:")
for i in range(1, 8):
    fname = f"U02_{i:02d}.jpg"
    p = f"Indoor Navigation Dataset/processed_images/floor1/corridoor/{fname}"
    des = get_des(p)
    cnt = match(f03_05_des, des)
    print(f"  vs {fname}: {cnt} good matches")
