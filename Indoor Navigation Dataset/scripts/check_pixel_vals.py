import cv2
import numpy as np

img = cv2.imread('Indoor Navigation Dataset/maps/floor1_map.png', cv2.IMREAD_GRAYSCALE)
# Invert: white background, black foreground
inv = 255 - img

# Let's check if there are any pixels that are NOT 0 and NOT 255
# or if it's purely geometric blocks
unique_vals = np.unique(img)
print("Unique pixel values in floor1_map.png:", unique_vals)
