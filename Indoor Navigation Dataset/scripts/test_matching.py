
import cv2
import numpy as np
import os

# =====================================
# 1. PROJECT PATHS
# =====================================

script_dir = os.path.dirname(os.path.abspath(__file__))

dataset_dir = os.path.abspath(
    os.path.join(script_dir, "..")
)

# Select floor, category and images
floor = "floor0"
category = "rooms"

image1_name = "F05_02.jpg"
image2_name = "F05_03.jpg"

# =====================================
# 2. IMAGE AND FEATURE PATHS
# =====================================

image_folder = os.path.join(
    dataset_dir,
    "processed_images",
    floor,
    category
)

feature_folder = os.path.join(
    dataset_dir,
    "features",
    floor,
    category
)

image1_path = os.path.join(
    image_folder, image1_name
)

image2_path = os.path.join(
    image_folder, image2_name
)

feature1_path = os.path.join(
    feature_folder,
    os.path.splitext(image1_name)[0] + ".npz"
)

feature2_path = os.path.join(
    feature_folder,
    os.path.splitext(image2_name)[0] + ".npz"
)

# =====================================
# 3. CHECK FILES
# =====================================

paths = [
    image1_path,
    image2_path,
    feature1_path,
    feature2_path
]

for path in paths:

    if not os.path.exists(path):
        raise FileNotFoundError(
            f"File not found: {path}"
        )

print("All four files found successfully!")

# =====================================
# 4. LOAD IMAGES
# =====================================

img1 = cv2.imread(image1_path)
img2 = cv2.imread(image2_path)

if img1 is None or img2 is None:
    raise ValueError("Unable to read images")

# =====================================
# 5. LOAD ORB FEATURES
# =====================================

data1 = np.load(feature1_path)
data2 = np.load(feature2_path)

points1 = data1["keypoints"]
points2 = data2["keypoints"]

des1 = data1["descriptors"]
des2 = data2["descriptors"]

print("Image 1 keypoints:", len(points1))
print("Image 2 keypoints:", len(points2))

if len(des1) == 0 or len(des2) == 0:
    raise ValueError("No descriptors available")

# =====================================
# 6. BF MATCHER
# =====================================

matcher = cv2.BFMatcher(
    cv2.NORM_HAMMING,
    crossCheck=False
)

matches = matcher.knnMatch(
    des1, des2, k=2
)

# =====================================
# 7. FILTER GOOD MATCHES
# =====================================

good_matches = []

for pair in matches:

    if len(pair) == 2:

        m, n = pair

        if m.distance < 0.75 * n.distance:
            good_matches.append(m)

print("\nTotal match pairs:", len(matches))
print("Good matches:", len(good_matches))

# =====================================
# 8. GEOMETRIC VERIFICATION
# =====================================

inlier_matches = []

if len(good_matches) >= 4:

    src_points = np.float32([
        points1[m.queryIdx][:2]
        for m in good_matches
    ]).reshape(-1, 1, 2)

    dst_points = np.float32([
        points2[m.trainIdx][:2]
        for m in good_matches
    ]).reshape(-1, 1, 2)

    homography, mask = cv2.findHomography(
        src_points,
        dst_points,
        cv2.RANSAC,
        5.0
    )

    if homography is not None and mask is not None:

        inlier_matches = [
            m for m, keep in zip(
                good_matches, mask.ravel()
            ) if keep
        ]

        print("Geometric inliers:", len(inlier_matches))

        ratio = len(inlier_matches) / len(good_matches)

        print("Inlier ratio:", round(ratio, 3))

    else:
        print("Homography estimation failed")

else:
    print("Insufficient matches for geometric verification")

# =====================================
# 9. DRAW MATCHES
# =====================================

result = cv2.drawMatches(
    img1,
    [
        cv2.KeyPoint(
            float(p[0]),
            float(p[1]),
            float(p[2]),
            float(p[3])
        )
        for p in points1
    ],
    img2,
    [
        cv2.KeyPoint(
            float(p[0]),
            float(p[1]),
            float(p[2]),
            float(p[3])
        )
        for p in points2
    ],
    inlier_matches if inlier_matches else good_matches,
    None,
    flags=cv2.DrawMatchesFlags_NOT_DRAW_SINGLE_POINTS
)

# =====================================
# 10. SAVE RESULT
# =====================================

result_folder = os.path.join(
    dataset_dir,
    "matching_results"
)

os.makedirs(result_folder, exist_ok=True)

result_path = os.path.join(
    result_folder,
    "test6_matching.jpg"
)

cv2.imwrite(result_path, result)

print("\nResult saved:", result_path)
print("Feature matching completed!")
