import os
import av
import cv2
import numpy as np

def extract_primary_heic_image(heic_path):
    container = av.open(heic_path)
    # Find the primary video stream (highest resolution)
    best_stream = None
    best_area = 0
    for s in container.streams.video:
        area = s.codec_context.width * s.codec_context.height
        if area > best_area:
            best_area = area
            best_stream = s
    
    if best_stream is None:
        return None, "No video stream"
    
    for frame in container.decode(best_stream):
        # Convert to numpy array (RGB)
        img_rgb = frame.to_ndarray(format='rgb24')
        return img_rgb, f"Success {img_rgb.shape}"
    
    return None, "No frames decoded"

sample_path = 'Indoor Navigation Dataset/raw_images/floor1/corridoor/U02_01.HEIC'
img, msg = extract_primary_heic_image(sample_path)
print(f"Sample extraction: {msg}")
if img is not None:
    # Check OpenCV processing on this extracted frame
    gray = cv2.cvtColor(img, cv2.COLOR_RGB2GRAY)
    resized = cv2.resize(gray, (640, 480))
    orb = cv2.ORB_create(nfeatures=1500)
    kp, des = orb.detectAndCompute(resized, None)
    print(f"ORB features at 640x480: {len(kp) if kp is not None else 0}")
    lap_var = cv2.Laplacian(gray, cv2.CV_64F).var()
    print(f"Laplacian blur variance: {lap_var:.1f}")
