"""把 revbench 打成可直接上传 GitHub 的源码 zip。

排除：build/ .dart_tool/ .git/ .devflow/ _tools/backup/ 以及审查探针残留。
保留：lib/ android/ ios/ assets/ test/ _tools/ .github/ 与所有 md/yaml。
"""
import os
import zipfile

ROOT = r"D:\123\revbench"
OUT = r"D:\123\revbench-src.zip"

EXCLUDE_DIRS = {"build", ".dart_tool", ".git", ".devflow", "backup", "__pycache__"}
EXCLUDE_SUFFIX = (".iml", ".log", ".pyc", ".swp")


def skip_file(name: str) -> bool:
    if name.endswith(EXCLUDE_SUFFIX):
        return True
    # 审查官的临时探针与 dump
    if name.startswith("_b") and (name.endswith(".txt") or name.endswith(".dart")):
        return True
    if name.startswith("r5_") or name.startswith("audit_"):
        return True
    return False


with zipfile.ZipFile(OUT, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    count = 0
    for dirpath, dirnames, filenames in os.walk(ROOT):
        dirnames[:] = sorted(d for d in dirnames if d not in EXCLUDE_DIRS)
        for f in sorted(filenames):
            if skip_file(f):
                continue
            full = os.path.join(dirpath, f)
            rel = os.path.relpath(full, ROOT).replace("\\", "/")
            z.write(full, rel, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
            count += 1

print("written:", OUT)
print("entries:", count)
print("size MB:", round(os.path.getsize(OUT) / 1048576, 2))
