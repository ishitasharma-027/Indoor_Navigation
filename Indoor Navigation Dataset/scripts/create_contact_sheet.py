
import cv2
from pathlib import Path
import math

BASE_DIR = Path(__file__).resolve().parent.parent
IMAGE_DIR = BASE_DIR / "processed_images" / "floor0"
OUTPUT = BASE_DIR / "matching_results" / "floor0_contact_sheet.jpg"

categories = ["entrance", "corridoor", "rooms", "staircase"]

tiles = []

for category in categories:
    folder = IMAGE_DIR / category

    for path in sorted(folder.glob("*.jpg")):
        image = cv2.imread(str(path))

        if image is None:
            continue

        image = cv2.resize(image, (240, 150))
        cv2.rectangle(image, (0, 0), (240, 28), (0, 0, 0), -1)

        cv2.putText(
            image,
            f"{category} - {path.name}",
            (5, 19),
            cv2.FONT_HERSHEY_SIMPLEX,
            0.48,
            (255, 255, 255),
            1
        )

        tiles.append(image)

columns = 4
rows = math.ceil(len(tiles) / columns)

sheet = cv2.copyMakeBorder(
    tiles[0],
    0, 0, 0, 0,
    cv2.BORDER_CONSTANT,
    value=(255, 255, 255)
)

height, width = 150, 240

sheet = 255 * (0 * __import__("numpy").ones(
    (rows * height, columns * width, 3), dtype="uint8"
))

for i, tile in enumerate(tiles):
    r = i // columns
    c = i % columns
    sheet[r*height:(r+1)*height, c*width:(c+1)*width] = tile

OUTPUT.parent.mkdir(parents=True, exist_ok=True)
cv2.imwrite(str(OUTPUT), sheet)

print("Contact sheet created:", OUTPUT)
print("Total images:", len(tiles))