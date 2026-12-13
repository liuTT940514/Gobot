#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""批量生成《Screw Jam》防死局关卡 JSON。

防死局原理：
  1) 每种颜色的螺丝总数严格是 3 的倍数（BOX_CAPACITY）。
  2) 用"逆向拓扑出栈"：先按 layer 从高到低（可拧出顺序）给螺丝染色，
     再按该顺序统计每 3 颗同色生成一个箱子，保证 box_sequence 与可解锁顺序一致。
  3) 打乱只在"同一 layer 内部"做，绝不跨层交换，否则会把底层颜色提到箱序前面导致必死。
  4) 螺丝坐标约束在所属木板碰撞体范围内（plank 碰撞体 220x60 => x±90, y±22），
     否则 point query 打不到木板，PinJoint 建立失败。

用法： python tools/generate_levels.py [输出目录]
"""
import json
import math
import os
import random
import sys

COLORS = ["red", "blue", "green", "yellow", "purple"]
PLANK_PALETTE = ["#E6A23C", "#67C23A", "#409EFF", "#F56C6C", "#909399"]
BOX_CAPACITY = 3
MAX_LAYERS = 5
LEVEL_COUNT = 100

# 竖屏 720x1280，游戏区约 y 480~780
AREA_CX_RANGE = (320, 400)
AREA_CY_RANGE = (520, 720)
PLANK_W = 220
PLANK_H = 60
SCREW_DX = 90
SCREW_DY = 20


def generate_level(level_id: int, rng: random.Random) -> dict:
    num_layers = min(2 + (level_id - 1) // 8, MAX_LAYERS)
    num_colors = min(2 + (level_id - 1) // 6, len(COLORS))
    active_colors = COLORS[:num_colors]

    # 每组 3 颗同色；随关卡增加组数
    groups_per_color = 1 + (level_id - 1) // 12
    # 每层至少 3 颗，保证每块板都有螺丝钉住
    color_groups = []
    for c in active_colors:
        for _ in range(groups_per_color):
            color_groups.append(c)
    # 组数不足以覆盖层数时补齐（保持 3 的倍数）
    min_groups = num_layers
    while len(color_groups) < min_groups:
        color_groups.append(rng.choice(active_colors))
    rng.shuffle(color_groups)

    total_screws = len(color_groups) * BOX_CAPACITY

    # 先把组分配到层：层的颜色序列决定该层螺丝颜色（同层内随机）
    layer_groups: dict = {layer: [] for layer in range(1, num_layers + 1)}
    per_layer = (len(color_groups) + num_layers - 1) // num_layers
    gi = 0
    for layer in range(1, num_layers + 1):
        take = 0
        # 最后一层兜底拿走剩余
        if layer == num_layers:
            take = len(color_groups) - gi
        else:
            take = min(per_layer, len(color_groups) - gi)
        if take <= 0:
            take = 0
        layer_groups[layer] = color_groups[gi:gi + take]
        gi += take

    planks = []
    screws = []
    plank_index_by_layer = {}  # layer -> 木板在 planks 数组中的下标

    # 层号越大越靠上（视觉与物理都更晚解锁）
    for layer in range(1, num_layers + 1):
        cx = rng.randint(*AREA_CX_RANGE)
        cy = rng.randint(*AREA_CY_RANGE)
        rot = rng.choice([-30, -15, 0, 15, 30, -20, 20])
        plank_index_by_layer[layer] = len(planks)
        planks.append({
            "type": "rect_medium",
            "x": cx,
            "y": cy,
            "rot": rot,
            "layer": layer,
            "color": PLANK_PALETTE[(layer - 1) % len(PLANK_PALETTE)],
        })

        groups = layer_groups[layer]
        layer_colors = []
        for c in groups:
            layer_colors.extend([c] * BOX_CAPACITY)
        # 只在同一层内打乱，跨层顺序保持锁定
        rng.shuffle(layer_colors)

        n = len(layer_colors)
        for i, color in enumerate(layer_colors):
            if n == 1:
                dx, dy = 0, 0
            else:
                # 在木板内部均匀横向铺开，叠加轻微抖动
                t = i / (n - 1)
                dx = int((t - 0.5) * 2 * SCREW_DX) + rng.randint(-6, 6)
                dy = rng.randint(-SCREW_DY, SCREW_DY)
            dx = max(-SCREW_DX, min(SCREW_DX, dx))
            # 关键：木板会旋转，螺丝坐标必须按同一 rot 做旋转变换，
            # 否则旋转后螺丝落在木板碰撞体外 -> point query 打不到 -> 钉不住。
            rad = math.radians(rot)
            rx = dx * math.cos(rad) - dy * math.sin(rad)
            ry = dx * math.sin(rad) + dy * math.cos(rad)
            screws.append({
                "x": round(cx + rx, 2),
                "y": round(cy + ry, 2),
                "color": color,
                "layer": layer,  # 生成器辅助字段，loader 忽略
                "plank_index": plank_index_by_layer[layer],  # 显式绑定木板
            })

    # 按可解锁顺序（顶层 layer 最大 -> 底层）扫描，每凑齐 3 颗同色出一个箱子
    unlocked_order = sorted(screws, key=lambda s: (-s["layer"], s["x"]))
    box_sequence = []
    color_counter = {c: 0 for c in active_colors}
    for s in unlocked_order:
        c = s["color"]
        color_counter[c] += 1
        if color_counter[c] == BOX_CAPACITY:
            box_sequence.append(c)
            color_counter[c] = 0

    clean_screws = [{"x": s["x"], "y": s["y"], "color": s["color"],
                     "plank_index": s["plank_index"]} for s in screws]

    return {
        "level_id": level_id,
        "box_sequence": box_sequence,
        "planks": planks,
        "screws": clean_screws,
    }


def main() -> None:
    out_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "games", "screw_puzzle", "levels",
    )
    os.makedirs(out_dir, exist_ok=True)
    rng = random.Random(20261212)  # 固定种子，关卡可复现

    for level_id in range(1, LEVEL_COUNT + 1):
        data = generate_level(level_id, rng)
        # 自检：每种颜色数量必须是 3 的倍数；箱子数 == 螺丝数/3
        counts = {}
        for s in data["screws"]:
            counts[s["color"]] = counts.get(s["color"], 0) + 1
        assert all(v % BOX_CAPACITY == 0 for v in counts.values()), (level_id, counts)
        assert len(data["box_sequence"]) == len(data["screws"]) // BOX_CAPACITY, level_id

        path = os.path.join(out_dir, "level_%03d.json" % level_id)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)

    print("成功生成 %d 个防死局关卡 JSON -> %s" % (LEVEL_COUNT, out_dir))


if __name__ == "__main__":
    main()
