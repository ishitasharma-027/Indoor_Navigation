import os
import hashlib

root_dir = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', 'raw_images', 'floor1'))
files_info = []

for root, dirs, files in os.walk(root_dir):
    for f in files:
        full_path = os.path.join(root, f)
        rel_path = os.path.relpath(full_path, root_dir)
        size = os.path.getsize(full_path)
        with open(full_path, 'rb') as fp:
            data = fp.read()
            md5 = hashlib.md5(data).hexdigest()
            header = data[:16]
        
        # Check magic bytes
        # JPEG: ff d8 ff
        # PNG: 89 50 4e 47
        # HEIC / ftypheic: header contains b'ftyp'
        fmt = 'UNKNOWN'
        if header.startswith(b'\xff\xd8\xff'):
            fmt = 'JPEG'
        elif header.startswith(b'\x89PNG'):
            fmt = 'PNG'
        elif b'ftyp' in header:
            fmt = 'HEIF/HEIC'

        files_info.append({
            'rel_path': rel_path,
            'name': f,
            'ext': os.path.splitext(f)[1].lower(),
            'size': size,
            'md5': md5,
            'header': header.hex(),
            'detected_format': fmt,
            'folder': os.path.dirname(rel_path)
        })

print(f"Total Floor 1 raw files found: {len(files_info)}")
print("=" * 100)
for info in sorted(files_info, key=lambda x: x['rel_path']):
    print(f"{info['rel_path']:<35} | Ext: {info['ext']:<5} | Format: {info['detected_format']:<9} | Size: {info['size']:>9} bytes | MD5: {info['md5']}")

print("=" * 100)
# Check for duplicate MD5s
seen = {}
duplicates = []
for info in files_info:
    if info['md5'] in seen:
        duplicates.append((seen[info['md5']], info))
    else:
        seen[info['md5']] = info

print(f"Duplicates found by exact MD5: {len(duplicates)}")
for d1, d2 in duplicates:
    print(f"  DUPLICATE DETECTED:")
    print(f"    File A: {d1['rel_path']} (Size: {d1['size']} bytes, MD5: {d1['md5']})")
    print(f"    File B: {d2['rel_path']} (Size: {d2['size']} bytes, MD5: {d2['md5']})")

print("=" * 100)
# Group by folder and extension
folder_counts = {}
ext_counts = {}
for info in files_info:
    folder_counts[info['folder']] = folder_counts.get(info['folder'], 0) + 1
    ext_counts[info['ext']] = ext_counts.get(info['ext'], 0) + 1

print("Counts by Subfolder:")
for folder, count in sorted(folder_counts.items()):
    print(f"  - {folder}: {count} files")

print("\nCounts by Extension:")
for ext, count in sorted(ext_counts.items()):
    print(f"  - {ext}: {count} files")
