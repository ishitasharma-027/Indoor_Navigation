import cv2
import numpy as np

img = cv2.imread('Indoor Navigation Dataset/maps/floor1_map.png', cv2.IMREAD_GRAYSCALE)
# Threshold to find non-black
_, thresh = cv2.threshold(img, 10, 255, cv2.THRESH_BINARY)
contours, _ = cv2.findContours(thresh, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)

print(f"Total external contours: {len(contours)}")
# For each contour, print bounding box and whether it has internal holes/contours
for i, c in enumerate(contours):
    x, y, w, h = cv2.boundingRect(c)
    area = cv2.contourArea(c)
    # If it's small, it might be text
    if area < 500:
        print(f"Small contour {i}: bbox=({x},{y},{w},{h}), area={area}")
