import os
import hashlib
import cv2
import av
from PIL import Image

root_dir = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', 'raw_images', 'floor1'))

results = []

for root, dirs, files in os.walk(root_dir):
    for f in sorted(files):
        path = os.path.join(root, f)
        rel_path = os.path.relpath(path, root_dir)
        size = os.path.getsize(path)
        ext = os.path.splitext(f)[1].lower()
        
        with open(path, 'rb') as fp:
            data = fp.read()
            md5 = hashlib.md5(data).hexdigest()
            header = data[:16]

        status = {}
        status['rel_path'] = rel_path
        status['ext'] = ext
        status['size'] = size
        status['md5'] = md5

        if ext in ['.jpg', '.jpeg', '.png']:
            img = cv2.imread(path)
            if img is not None:
                status['readable_cv2'] = True
                status['width'] = img.shape[1]
                status['height'] = img.shape[0]
                status['channels'] = img.shape[2]
                
                # Check blur / Laplacian variance
                gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
                lap_var = cv2.Laplacian(gray, cv2.CV_64F).var()
                status['blur_variance'] = round(lap_var, 1)

                # Check ORB feature count on resized 640x480 (Floor 0 standard)
                resized = cv2.resize(gray, (640, 480))
                orb = cv2.ORB_create(nfeatures=1500)
                kp, des = orb.detectAndCompute(resized, None)
                status['orb_features_at_640x480'] = len(kp) if kp is not None else 0
            else:
                status['readable_cv2'] = False
                status['error'] = 'cv2.imread failed'
        elif ext == '.heic':
            status['readable_cv2'] = False
            status['cv2_note'] = 'cv2 cannot decode HEIC directly'
            try:
                container = av.open(path)
                streams_info = []
                for s in container.streams.video:
                    w = s.codec_context.width
                    h = s.codec_context.height
                    streams_info.append((w, h))
                status['readable_av'] = True
                status['video_streams_count'] = len(streams_info)
                # Find maximum stream resolution
                max_res = max(streams_info, key=lambda x: x[0] * x[1]) if streams_info else (0, 0)
                status['primary_dimensions'] = max_res
            except Exception as e:
                status['readable_av'] = False
                status['error'] = str(e)

        results.append(status)

print("INSPECTION RESULTS:")
for r in results:
    print(r)
