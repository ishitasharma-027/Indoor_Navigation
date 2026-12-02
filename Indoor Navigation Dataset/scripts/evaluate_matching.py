
import cv2
import csv
import numpy as np
from pathlib import Path
from collections import defaultdict

# ---------------------------------
# 1. Dataset paths
# ---------------------------------

BASE_DIR = Path(__file__).resolve().parent.parent

PAIR_FILE = BASE_DIR / "matching_results" / "pairs.csv"
OUTPUT_FILE = BASE_DIR / "matching_results" / "evaluation_results.csv"
SUMMARY_FILE = BASE_DIR / "matching_results" / "category_summary.csv"

VISUAL_DIR = BASE_DIR / "matching_results" / "visual_results"

# ---------------------------------
# 2. ORB configuration
# ---------------------------------

orb = cv2.ORB_create(nfeatures=1500)

matcher = cv2.BFMatcher(
    cv2.NORM_HAMMING,
    crossCheck=False
)

VALID_LABELS = {"same", "nearby", "different"}


# ---------------------------------
# 3. Calculate spatial coverage
# ---------------------------------

def calculate_spatial_coverage(
    keypoints,
    inlier_matches,
    image_shape,
    use_train_index=False
):
    """
    Divides an image into a 4x4 grid.

    Calculates the percentage of grid cells
    containing at least one matching inlier.
    """

    height, width = image_shape[:2]

    if not inlier_matches:
        return 0.0

    occupied_cells = set()

    for match in inlier_matches:

        if use_train_index:
            x, y = keypoints[match.trainIdx].pt
        else:
            x, y = keypoints[match.queryIdx].pt

        column = min(int(x / width * 4), 3)
        row = min(int(y / height * 4), 3)

        occupied_cells.add((row, column))

    coverage = len(occupied_cells) / 16

    return coverage


# ---------------------------------
# 4. Evaluate one image pair
# ---------------------------------

def evaluate_pair(path_a, path_b, pair_number):

    image_a = cv2.imread(
        str(path_a),
        cv2.IMREAD_GRAYSCALE
    )

    image_b = cv2.imread(
        str(path_b),
        cv2.IMREAD_GRAYSCALE
    )

    if image_a is None or image_b is None:
        raise ValueError("Could not read one of the images.")

    keypoints_a, descriptors_a = orb.detectAndCompute(
        image_a, None
    )

    keypoints_b, descriptors_b = orb.detectAndCompute(
        image_b, None
    )

    if descriptors_a is None or descriptors_b is None:
        return 0, 0, 0.0, 0.0, 0.0, 0.0, 0.0

    if len(descriptors_a) < 2 or len(descriptors_b) < 2:
        return 0, 0, 0.0, 0.0, 0.0, 0.0, 0.0

    # Feature matching
    matches = matcher.knnMatch(
        descriptors_a,
        descriptors_b,
        k=2
    )

    # Lowe's ratio test
    good_matches = [
        m for pair in matches
        if len(pair) == 2
        for m, n in [pair]
        if m.distance < 0.75 * n.distance
    ]

    good_count = len(good_matches)

    # Create visual results folder
    VISUAL_DIR.mkdir(parents=True, exist_ok=True)

    # Save all good feature matches
    all_matches_image = cv2.drawMatches(
        image_a,
        keypoints_a,
        image_b,
        keypoints_b,
        good_matches,
        None,
        flags=cv2.DrawMatchesFlags_NOT_DRAW_SINGLE_POINTS
    )

    cv2.imwrite(
        str(VISUAL_DIR / f"pair_{pair_number:02d}_all_matches.jpg"),
        all_matches_image
    )

    if good_count < 4:
        return good_count, 0, 0.0, 0.0, 0.0, 0.0, 0.0

    # Convert matched keypoints into coordinate arrays
    points_a = np.float32([
        keypoints_a[m.queryIdx].pt
        for m in good_matches
    ]).reshape(-1, 1, 2)

    points_b = np.float32([
        keypoints_b[m.trainIdx].pt
        for m in good_matches
    ]).reshape(-1, 1, 2)

    # RANSAC geometric verification
    homography, mask = cv2.findHomography(
        points_a,
        points_b,
        cv2.RANSAC,
        5.0
    )

    if homography is None or mask is None:
        return good_count, 0, 0.0, 0.0, 0.0, 0.0, 0.0

    # Calculate reprojection error
    projected_points = cv2.perspectiveTransform(points_a, homography)

    errors = np.linalg.norm(
        projected_points.reshape(-1, 2) - points_b.reshape(-1, 2),
        axis=1
    )

    inlier_mask = mask.ravel().astype(bool)
    inlier_errors = errors[inlier_mask]

    if len(inlier_errors) > 0:
        mean_reprojection_error = float(np.mean(inlier_errors))
        median_reprojection_error = float(np.median(inlier_errors))
    else:
        mean_reprojection_error = 0.0
        median_reprojection_error = 0.0

    # Calculate inlier count and ratio
    inliers = int(mask.sum())
    ratio = inliers / good_count if good_count > 0 else 0.0

    # Keep geometrically consistent matches
    inlier_matches = [
        match
        for match, is_inlier in zip(
            good_matches,
            mask.ravel()
        )
        if is_inlier
    ]

    # Calculate spatial coverage in Image A
    coverage_a = calculate_spatial_coverage(
        keypoints_a,
        inlier_matches,
        image_a.shape
    )

    # Calculate spatial coverage in Image B
    coverage_b = calculate_spatial_coverage(
        keypoints_b,
        inlier_matches,
        image_b.shape,
        use_train_index=True
    )

    # Save RANSAC inlier visualisation
    inlier_image = cv2.drawMatches(
        image_a,
        keypoints_a,
        image_b,
        keypoints_b,
        inlier_matches,
        None,
        flags=cv2.DrawMatchesFlags_NOT_DRAW_SINGLE_POINTS
    )

    cv2.imwrite(
        str(VISUAL_DIR / f"pair_{pair_number:02d}_inliers.jpg"),
        inlier_image
    )

    return (
        good_count,
        inliers,
        ratio,
        coverage_a,
        coverage_b,
        mean_reprojection_error,
        median_reprojection_error
    )


# ---------------------------------
# 5. Run evaluation
# ---------------------------------

def run_evaluation():

    print("\nTHREE-CATEGORY FEATURE MATCHING EVALUATION")
    print("=" * 60)

    if not PAIR_FILE.exists():
        print("ERROR: pairs.csv not found.")
        return

    with open(
        PAIR_FILE,
        newline="",
        encoding="utf-8-sig"
    ) as file:

        pairs = list(csv.DictReader(file))

    print(f"Total pairs in CSV: {len(pairs)}")

    results = []
    category_data = defaultdict(list)

    for index, pair in enumerate(pairs, start=1):

        image_a = pair["image_a"].strip()
        image_b = pair["image_b"].strip()
        relation = pair["expected_relation"].strip().lower()

        if relation not in VALID_LABELS:
            print(
                f"Pair {index}: Invalid category '{relation}'"
            )
            continue

        path_a = BASE_DIR / image_a
        path_b = BASE_DIR / image_b

        if not path_a.is_file() or not path_b.is_file():
            print(f"Pair {index}: Image path not found.")
            continue

        try:

            (
                good,
                inliers,
                ratio,
                coverage_a,
                coverage_b,
                mean_reprojection_error,
                median_reprojection_error
            ) = evaluate_pair(
                path_a,
                path_b,
                index
            )

            result = {
                "pair_number": index,
                "image_a": image_a,
                "image_b": image_b,
                "expected_relation": relation,
                "good_matches": good,
                "ransac_inliers": inliers,
                "inlier_ratio": round(ratio, 4),
                "spatial_coverage_a": round(coverage_a, 4),
                "spatial_coverage_b": round(coverage_b, 4),
                "mean_reprojection_error": round(mean_reprojection_error, 4),
                "median_reprojection_error": round(median_reprojection_error, 4)
            }

            results.append(result)
            category_data[relation].append(result)

            print(
                f"\nPair {index} [{relation.upper()}]"
            )

            print(f"Good matches: {good}")
            print(f"RANSAC inliers: {inliers}")
            print(f"Inlier ratio: {ratio:.2%}")

            print(
                f"Spatial coverage A: {coverage_a:.2%}"
            )

            print(
                f"Spatial coverage B: {coverage_b:.2%}"
            )
            print(
                f"Mean reprojection error: {mean_reprojection_error:.4f} pixels"
            )
            print(
                f"Median reprojection error: {median_reprojection_error:.4f} pixels"
            )

        except Exception as error:

            print(f"Pair {index}: Error: {error}")

    if not results:
        print("\nNo valid pairs evaluated.")
        return

    # ---------------------------------
    # 6. Save individual results
    # ---------------------------------

    fields = [
        "pair_number",
        "image_a",
        "image_b",
        "expected_relation",
        "good_matches",
        "ransac_inliers",
        "inlier_ratio",
        "spatial_coverage_a",
        "spatial_coverage_b",
        "mean_reprojection_error",
        "median_reprojection_error"
    ]

    with open(
        OUTPUT_FILE,
        "w",
        newline="",
        encoding="utf-8"
    ) as file:

        writer = csv.DictWriter(
            file,
            fieldnames=fields
        )

        writer.writeheader()
        writer.writerows(results)

    # ---------------------------------
    # 7. Category-wise summary
    # ---------------------------------

    summary = []

    print("\n\nCATEGORY-WISE SUMMARY")
    print("=" * 60)

    for category in ["same", "nearby", "different"]:

        data = category_data.get(category, [])

        if not data:
            continue

        count = len(data)

        avg_good = sum(
            r["good_matches"] for r in data
        ) / count

        avg_inliers = sum(
            r["ransac_inliers"] for r in data
        ) / count

        avg_ratio = sum(
            r["inlier_ratio"] for r in data
        ) / count

        avg_coverage_a = sum(
            r["spatial_coverage_a"] for r in data
        ) / count

        avg_coverage_b = sum(
            r["spatial_coverage_b"] for r in data
        ) / count

        avg_mean_reprojection_error = sum(
            r["mean_reprojection_error"] for r in data
        ) / count

        avg_median_reprojection_error = sum(
            r["median_reprojection_error"] for r in data
        ) / count

        summary.append({
            "category": category,
            "pair_count": count,
            "average_good_matches": round(avg_good, 2),
            "average_inliers": round(avg_inliers, 2),
            "average_inlier_ratio": round(avg_ratio, 4),
            "average_spatial_coverage_a": round(avg_coverage_a, 4),
            "average_spatial_coverage_b": round(avg_coverage_b, 4),
            "average_mean_reprojection_error": round(avg_mean_reprojection_error, 4),
            "average_median_reprojection_error": round(avg_median_reprojection_error, 4)
        })

        print(f"\nCategory: {category.upper()}")
        print(f"Number of pairs: {count}")
        print(f"Average good matches: {avg_good:.2f}")
        print(f"Average inliers: {avg_inliers:.2f}")
        print(f"Average inlier ratio: {avg_ratio:.2%}")

        print(
            f"Average spatial coverage A: "
            f"{avg_coverage_a:.2%}"
        )

        print(
            f"Average spatial coverage B: "
            f"{avg_coverage_b:.2%}"
        )
        print(
            f"Average mean reprojection error: "
            f"{avg_mean_reprojection_error:.4f} pixels"
        )
        print(
            f"Average median reprojection error: "
            f"{avg_median_reprojection_error:.4f} pixels"
        )

    # Save category summary
    with open(
        SUMMARY_FILE,
        "w",
        newline="",
        encoding="utf-8"
    ) as file:

        writer = csv.DictWriter(
            file,
            fieldnames=[
                "category",
                "pair_count",
                "average_good_matches",
                "average_inliers",
                "average_inlier_ratio",
                "average_spatial_coverage_a",
                "average_spatial_coverage_b",
                "average_mean_reprojection_error",
                "average_median_reprojection_error"
            ]
        )

        writer.writeheader()
        writer.writerows(summary)

    # ---------------------------------
    # 8. Completion
    # ---------------------------------

    print("\n" + "=" * 60)
    print("EVALUATION COMPLETED")

    print(f"Pairs evaluated: {len(results)}")
    print(f"Detailed results: {OUTPUT_FILE}")
    print(f"Category summary: {SUMMARY_FILE}")
    print(f"Visual results: {VISUAL_DIR}")


# ---------------------------------
# 9. Program entry point
# ---------------------------------

if __name__ == "__main__":
    run_evaluation()
