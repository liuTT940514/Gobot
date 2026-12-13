#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""重新裁剪中文字体，生成 assets/fonts/ScrewJamCJK-Bold.otf。

为什么要裁剪：
    完整思源黑体 8.6MB，直接打进 Web 包会让包体失控（小游戏渠道普遍要求 <10MB）。
    实际游戏用到的中英文字符只有 170 个左右，裁剪后 70KB。

用法：
    # 1. 修改游戏文案后，先收集字符集
    python tools/subset_font.py --collect
    # 2. 用 fontTools 裁剪（需要 pip install fonttools）
    python -m fontTools.subset assets/fonts/SourceHanSansCN-Bold.otf \
        --text-file=subset_chars.txt \
        --output-file=assets/fonts/ScrewJamCJK-Bold.otf \
        --layout-features='*' --no-hinting --desubroutinize --name-IDs='*' --drop-tables+=DSIG
    # 3. 在 Godot 里重新导入

注意：源字体不入库（体积大），需要时从 C:/Windows/Fonts/SourceHanSansCN-Bold.otf 拷贝一份。
"""

import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_CHARS = os.path.join(ROOT, "subset_chars.txt")

# 兜底字符集：即使静态扫描漏了，运行时也可能拼出的符号
EXTRA = (
    "0123456789"
    "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    "abcdefghijklmnopqrstuvwxyz"
    " .,!?:;()[]{}/+-*=%#&@$"
    "，。！？：；、（）《》「」『』【】—…·×÷±°％"
)


def collect() -> str:
    chars = set()
    patterns = [
        ("games/**/*.gd", r'"([^"]*)"'),
        ("core/*.gd", r'"([^"]*)"'),
        ("games/**/*.tscn", r'text = "([^"]*)"'),
    ]
    for pattern, rx in patterns:
        for path in glob.glob(os.path.join(ROOT, pattern), recursive=True):
            try:
                src = open(path, encoding="utf-8").read()
            except (OSError, UnicodeDecodeError):
                continue
            for m in re.findall(rx, src):
                chars.update(m)
    chars.update(EXTRA)
    chars.discard("")
    chars.discard("\n")
    chars.discard("\r")
    chars.discard("\t")
    return "".join(sorted(chars))


def main() -> int:
    if "--collect" not in sys.argv:
        print(__doc__)
        return 1
    text = collect()
    with open(OUT_CHARS, "w", encoding="utf-8") as f:
        f.write(text)
    print("unique chars: %d -> %s" % (len(text), OUT_CHARS))
    return 0


if __name__ == "__main__":
    sys.exit(main())
