import os
import cv2
import numpy as np

img_dir = "Indoor Navigation Dataset/processed_images/floor1"
artifact_dir = r"C:\Users\ishit\.gemini\antigravity\brain\046994dd-d9e2-4166-9945-602481b41b4c"

# List all processed images
subfolders = ["rooms", "corridoor", "staircase"]
images = []
for sub in subfolders:
    folder = os.path.join(img_dir, sub)
    if os.path.exists(folder):
        for f in sorted(os.listdir(folder)):
            if f.endswith(".jpg"):
                images.append((sub, f, os.path.join(folder, f)))

print(f"Total processed images: {len(images)}")

# Create contact sheet (3 columns, 6 rows)
cols = 3
rows = (len(images) + cols - 1) // cols
cell_w, cell_h = 240, 320
sheet = np.zeros((rows * (cell_h + 30), cols * cell_w, 3), dtype=np.uint8)

for idx, (sub, fname, fpath) in enumerate(images):
    r = idx // cols
    c = idx % cols
    im = cv2.imread(fpath)
    if im is not None:
        im_resized = cv2.resize(im, (cell_w, cell_h))
        y_start = r * (cell_h + 30)
        x_start = c * cell_w
        sheet[y_start:y_start+cell_h, x_start:x_start+cell_w] = im_resized
        # Put text
        label = f"{sub}/{fname}"
        cv2.putText(sheet, label, (x_start + 5, y_start + cell_h + 20),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.5, (255, 255, 255), 1, cv2.LINE_AA)

contact_path = os.path.join(artifact_dir, "floor1_images_contact_sheet.png")
cv2.imwrite(contact_path, sheet)
print(f"Saved contact sheet to {contact_path}")
