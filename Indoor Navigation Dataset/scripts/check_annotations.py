import os
import zipfile
import xml.etree.ElementTree as ET

def read_xlsx(path):
    with zipfile.ZipFile(path) as z:
        strings = []
        if 'xl/sharedStrings.xml' in z.namelist():
            tree = ET.fromstring(z.read('xl/sharedStrings.xml'))
            for si in tree.findall('{http://schemas.openxmlformats.org/spreadsheetml/2006/main}si'):
                t = si.find('{http://schemas.openxmlformats.org/spreadsheetml/2006/main}t')
                strings.append(t.text if t is not None else '')
        sheet_tree = ET.fromstring(z.read('xl/worksheets/sheet1.xml'))
        rows = []
        for row in sheet_tree.findall('{http://schemas.openxmlformats.org/spreadsheetml/2006/main}sheetData/{http://schemas.openxmlformats.org/spreadsheetml/2006/main}row'):
            r = []
            for c in row.findall('{http://schemas.openxmlformats.org/spreadsheetml/2006/main}c'):
                v = c.find('{http://schemas.openxmlformats.org/spreadsheetml/2006/main}v')
                val = v.text if v is not None else ''
                if c.get('t') == 's' and val:
                    val = strings[int(val)]
                r.append(val)
            rows.append(r)
        return rows

ann_dir = "Indoor Navigation Dataset/annotations"
for name in ["image_metadata.csv.xlsx", "landmark.csv.xlsx", "location.csv.xlsx"]:
    p = os.path.join(ann_dir, name)
    rows = read_xlsx(p)
    print(f"=== {name} ({len(rows)} rows) ===")
    for r in rows[:5]:
        print(r)
    # Check if any row mentions floor1 or U01, U02, U03
    f1_rows = [r for r in rows if any('floor_1' in str(c).lower() or 'floor 1' in str(c).lower() or 'u0' in str(c).lower() for c in r)]
    print(f"Floor 1 rows: {len(f1_rows)}")
    for r in f1_rows:
        print("  ->", r)
