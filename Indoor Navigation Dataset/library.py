
import os
import cv2

dataset_path = "../raw_images"

valid_images = 0
invalid_images = 0

for root, dirs, files in os.walk(dataset_path):

    for file in files:

        if file.lower().endswith((".jpg", ".jpeg", ".png")):

            image_path = os.path.join(root, file)

            image = cv2.imread(image_path)

            if image is None:
                print("Invalid:", file)
                invalid_images += 1

            else:
                print(
                    "Valid:",
                    file,
                    "Size:",
                    image.shape
                )
                valid_images += 1

print("\nDataset Report")
print("Valid images:", valid_images)
print("Invalid images:", invalid_images)