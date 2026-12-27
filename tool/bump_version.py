"""发版前调用：把 pubspec.yaml 的 patch 版本 +1，并打印新版本号给构建脚本。"""
from __future__ import annotations

import pathlib
import re

root = pathlib.Path(__file__).resolve().parent.parent
pub = root / "pubspec.yaml"
text = pub.read_text(encoding="utf-8")
match = re.search(r"^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)", text, re.MULTILINE)
if match is None:
    raise SystemExit("pubspec.yaml 里找不到 version: x.y.z+n")

major, minor, patch, build = (int(part) for part in match.groups())
new_version = f"{major}.{minor}.{patch + 1}+{build + 1}"
text = text[: match.start()] + f"version: {new_version}" + text[match.end() :]
pub.write_text(text, encoding="utf-8")
print(new_version.split("+")[0])
