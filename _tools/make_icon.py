"""把爸爸给的机械蟑螂图标转成 Flutter 启动图标源图（1024x1024 PNG，无 alpha 问题）。"""
from PIL import Image
import os

SRC = r"C:\Users\ZhuanZ.DESKTOP-PH97BKO\.dsh\attachments\v1\objects\1a\1a79aad60b6eae08a48bb313874bdf380de19631cc00ff0c231ed67eeb45afd0"
OUT_DIR = r"D:\123\revbench\assets\icon"
OUT = os.path.join(OUT_DIR, "app_icon.png")

os.makedirs(OUT_DIR, exist_ok=True)
im = Image.open(SRC)
print("source:", im.size, im.mode, im.format)
im = im.convert("RGB").resize((1024, 1024), Image.LANCZOS)
im.save(OUT, "PNG", optimize=True)
print("written:", OUT, os.path.getsize(OUT), "bytes", Image.open(OUT).size)
