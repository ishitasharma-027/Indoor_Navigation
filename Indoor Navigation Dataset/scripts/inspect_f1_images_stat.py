import os
import cv2
import numpy as np

# We can save thumbnails or check text/visual features of the images
img_dir = "Indoor Navigation Dataset/processed_images/floor1"
for root, dirs, files in os.walk(img_dir):
    for f in files:
        if f.endswith(".jpg"):
            path = os.path.join(root, f)
            img = cv2.imread(path)
            h, w = img.shape[:2]
            print(f"{f}: {w}x{h}, mean brightness: {np.mean(img):.1f}")
