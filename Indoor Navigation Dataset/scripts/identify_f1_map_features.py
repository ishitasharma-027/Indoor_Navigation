import cv2
import numpy as np

img = cv2.imread('Indoor Navigation Dataset/maps/floor1_map.png')
h, w = img.shape[:2]
print(f"Floor 1 Map Image Dimensions: Width={w}, Height={h}")

# Invert to examine if needed
gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)

# Find all bounding boxes of white regions
contours, hierarchy = cv2.findContours(gray, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)

print(f"\n--- Discovered Rooms and Architectural Features on Floor 1 Map ---")
rects = []
for c in contours:
    x, y, rw, rh = cv2.boundingRect(c)
    area = cv2.contourArea(c)
    if area > 1000: # major features
        rects.append((x, y, rw, rh, area))

rects.sort(key=lambda r: r[1]) # sort top to bottom

for idx, (x, y, rw, rh, area) in enumerate(rects):
    print(f"Feature {idx+1}: Bounding Box = Rect({x}, {y}, {rw}, {rh}), Area = {area}")
