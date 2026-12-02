
import cv2
import os
import numpy as np

# Get current script directory
script_dir = os.path.dirname(os.path.abspath(__file__))

# Input and output folders
input_folder = os.path.join(
    script_dir, "..", "processed_images"
)

output_folder = os.path.join(
    script_dir, "..", "features"
)

# Create ORB detector
orb = cv2.ORB_create(nfeatures=1500)

total_images = 0
successful_images = 0

# Process all images
for root, dirs, files in os.walk(input_folder):

    for file in files:

        if file.lower().endswith((".jpg", ".jpeg", ".png")):

            total_images += 1

            image_path = os.path.join(root, file)

            image = cv2.imread(image_path)

            if image is None:
                print("Cannot read:", file)
                continue

            # Convert image to grayscale
            gray = cv2.cvtColor(
                image, cv2.COLOR_BGR2GRAY
            )

            # Extract ORB features
            keypoints, descriptors = orb.detectAndCompute(
                gray, None
            )

            # Preserve folder structure
            relative_path = os.path.relpath(
                root, input_folder
            )

            save_folder = os.path.join(
                output_folder, relative_path
            )

            os.makedirs(save_folder, exist_ok=True)

            # Save feature data
            if descriptors is not None and len(keypoints) > 0:

                points = np.array([
                    [kp.pt[0], kp.pt[1],
                     kp.size, kp.angle]
                    for kp in keypoints
                ], dtype=np.float32)

                output_name = os.path.splitext(file)[0] + ".npz"

                output_path = os.path.join(
                    save_folder, output_name
                )

                np.savez_compressed(
                    output_path,
                    keypoints=points,
                    descriptors=descriptors
                )

                successful_images += 1

                print(
                    f"{file}: {len(keypoints)} features extracted"
                )

            else:
                print("No features detected:", file)

print("\n========== FEATURE EXTRACTION REPORT ==========")
print("Total images:", total_images)
print("Successful images:", successful_images)
print("Failed images:", total_images - successful_images)

print("\nFeature extraction completed!")
