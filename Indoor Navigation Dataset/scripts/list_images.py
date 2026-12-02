
import os

script_dir = os.path.dirname(os.path.abspath(__file__))

dataset_dir = os.path.abspath(
    os.path.join(script_dir, "..")
)

for base in ["processed_images", "features"]:

    folder = os.path.join(dataset_dir, base)

    print(f"\n========== {base} ==========")

    for root, dirs, files in os.walk(folder):

        for file in sorted(files):

            if file.lower().endswith(
                (".jpg", ".jpeg", ".png", ".npz")
            ):
                relative_path = os.path.relpath(
                    os.path.join(root, file), folder
                )
                print(relative_path)
