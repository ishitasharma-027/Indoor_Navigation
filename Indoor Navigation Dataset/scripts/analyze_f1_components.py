import cv2
import numpy as np

img1 = cv2.imread('Indoor Navigation Dataset/maps/floor1_map.png')
h, w = img1.shape[:2]
gray = cv2.cvtColor(img1, cv2.COLOR_BGR2GRAY)

# Find connected components of white pixels (walls/shapes)
num_labels, labels, stats, centroids = cv2.connectedComponentsWithStats(gray)
print(f"Image shape: {w}x{h}, total components: {num_labels}")

# Sort components by y-coordinate
components = []
for i in range(1, num_labels):
    x, y, cw, ch, area = stats[i]
    if area > 50:
        components.append((x, y, cw, ch, area))

components.sort(key=lambda c: (c[1], c[0]))
for c in components:
    print(f"y={c[1]:4d}, x={c[0]:4d}, w={c[2]:4d}, h={c[3]:4d}, area={c[4]:6d}")
