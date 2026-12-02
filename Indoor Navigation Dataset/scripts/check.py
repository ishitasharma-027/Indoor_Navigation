
import os
import cv2

# Get the location of this Python script
script_dir = os.path.dirname(os.path.abspath(__file__))

# Find raw_images folder
dataset_path = os.path.abspath(
    os.path.join(script_dir, "..", "raw_images")
)

print("Searching in:", dataset_path)
print("Folder exists:", os.path.exists(dataset_path))

valid_images = 0
invalid_images = 0

for root, dirs, files in os.walk(dataset_path):

    print("\nChecking folder:", root)

    for file in files:

        print("Found file:", file)

        if file.lower().endswith(
            (".jpg", ".jpeg", ".png")
        ):

            image_path = os.path.join(root, file)

            image = cv2.imread(image_path)

            if image is None:
                print("Invalid image:", file)
                invalid_images += 1

            else:
                print("Valid image:", file)
                print("Image dimensions:", image.shape)
                valid_images += 1

print("\n========== DATASET REPORT ==========")
print("Valid images:", valid_images)
print("Invalid images:", invalid_images)