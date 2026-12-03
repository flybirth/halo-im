import os
import sys
import traceback

log_path = os.path.join(os.path.dirname(__file__), "convert-meeting-icons.log")

def log(msg):
    with open(log_path, "a", encoding="utf-8") as handle:
        handle.write(str(msg) + "\n")

try:
    from svglib.svglib import svg2rlg
    from reportlab.graphics import renderPM
    from PIL import Image
except Exception:
    log(traceback.format_exc())
    sys.exit(1)

root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
src_dir = r"E:\yn-work\im\gwoVVbJy5uLyL5LK-grok-workspace\native-ui-spec\icons"
extra_dir = r"E:\yn-work\im\gwoVVbJy5uLyL5LK-grok-workspace\public\icons"
static_dir = os.path.join(root, "static", "meeting-icons")
drawable_dir = os.path.join(root, "uni_modules", "Linkx-TRTC", "utssdk", "app-android", "res", "drawable")
os.makedirs(static_dir, exist_ok=True)
os.makedirs(drawable_dir, exist_ok=True)

names = set()
for folder in (src_dir, extra_dir):
    for filename in os.listdir(folder):
        if filename.endswith(".svg"):
            names.add(filename)

log("files %s" % sorted(names))

def convert(src, dest, size=192):
    drawing = svg2rlg(src)
    if drawing is None:
        raise RuntimeError("svg2rlg returned None for %s" % src)
    width = float(drawing.width or size)
    height = float(drawing.height or size)
    scale = min(size / width, size / height)
    drawing.width = size
    drawing.height = size
    drawing.scale(scale, scale)
    drawing.translate((size - width * scale) / 2.0, (size - height * scale) / 2.0)
    renderPM.drawToFile(drawing, dest, fmt="PNG")
    image = Image.open(dest).convert("RGBA")
    image = image.resize((size, size), Image.Resampling.LANCZOS)
    image.save(dest, "PNG")

ok = 0
fail = 0
for filename in sorted(names):
    src = os.path.join(src_dir, filename)
    if not os.path.exists(src):
        src = os.path.join(extra_dir, filename)
    stem = os.path.splitext(filename)[0]
    static_path = os.path.join(static_dir, stem + ".png")
    drawable_name = "meeting_ic_" + stem.replace("-", "_") + ".png"
    drawable_path = os.path.join(drawable_dir, drawable_name)
    try:
        convert(src, static_path)
        convert(src, drawable_path)
        ok += 1
        log("ok %s" % filename)
    except Exception:
        fail += 1
        log("fail %s\n%s" % (filename, traceback.format_exc()))

log("done ok=%s fail=%s" % (ok, fail))
print("done ok=%s fail=%s log=%s" % (ok, fail, log_path))
