
import cv2
import os

script_dir = os.path.dirname(os.path.abspath(__file__))

input_folder = os.path.join(
    script_dir, "..", "raw_images"
)

output_folder = os.path.join(
    script_dir, "..", "processed_images"
)

for root, dirs, files in os.walk(input_folder):

    for file in files:

        if file.lower().endswith((".jpg", ".jpeg", ".png")):

            input_path = os.path.join(root, file)

            relative_path = os.path.relpath(
                root, input_folder
            )

            save_folder = os.path.join(
                output_folder, relative_path
            )

            os.makedirs(save_folder, exist_ok=True)

            image = cv2.imread(input_path)

            if image is None:
                print("Could not read:", file)
                continue

            resized = cv2.resize(
                image, (640, 480)
            )

            output_path = os.path.join(
                save_folder, file
            )

            cv2.imwrite(output_path, resized)

            print("Processed:", file)

print("\nPreprocessing completed!")
