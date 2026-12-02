import cv2
import numpy as np
import os

# Let's inspect crops or color histograms or edges of U01_01 through U01_09
base_dir = "Indoor Navigation Dataset/processed_images/floor1/rooms"
for f in sorted(os.listdir(base_dir)):
    if f.endswith(".jpg"):
        p = os.path.join(base_dir, f)
        img = cv2.imread(p)
        print(f"{f}: mean={np.mean(img):.1f}, std={np.std(img):.1f}")
