#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""批量生成《Screw Jam》防死局关卡 JSON（含 C-route 难度曲线与 3 种递进障碍）。

防死局原理：
  1) 每种颜色的螺丝总数严格是 3 的倍数（BOX_CAPACITY）。
  2) 用"逆向拓扑出栈"：先按 layer 从高到低（可拧出顺序）给螺丝染色，
     再按该顺序统计每 3 颗同色生成一个箱子，保证 box_sequence 与可解锁顺序一致。
  3) 打乱只在"同一 layer 内部"做，绝不跨层交换，否则会把底层颜色提到箱序前面导致必死。
  4) 螺丝坐标约束在所属木板碰撞体范围内（plank 碰撞体 220x60 => x±90, y±20），
     否则 point query 打不到木板，PinJoint 建立失败。
  5) 障碍物防死局约束：
     - 冰冻螺丝（level >= 10）：所在木板至少有 2 颗非冰冻邻居螺丝可供解冻。
     - 锁定木板（level >= 20）：钥匙螺丝位于其他未锁定木板（优先高层）且非冰冻。
     - 炸弹螺丝（level >= 35）：优先放在顶层未锁定木板上，fuse >= 3，确保步数内可达。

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
    num_layers = min(2 + (level_id - 1) // 12, MAX_LAYERS)
    # C-route 难度曲线：颜色 2~5，每色 1~3 组，总螺丝数上限 3*5*3 = 45（可控在 36~60 区间内）
    num_colors = min(2 + (level_id - 1) // 20, len(COLORS))
    groups_per_color = max(1, min(1 + (level_id - 1) // 10, 3))
    active_colors = COLORS[:num_colors]

    color_groups = []
    for c in active_colors:
        for _ in range(groups_per_color):
            color_groups.append(c)

    # 组数不足以覆盖层数时补齐（保持 3 的倍数）
    min_groups = num_layers
    while len(color_groups) < min_groups:
        color_groups.append(rng.choice(active_colors))
    rng.shuffle(color_groups)

    # 先把组分配到层：层的颜色序列决定该层螺丝颜色（同层内随机）
    layer_groups: dict = {layer: [] for layer in range(1, num_layers + 1)}
    per_layer = (len(color_groups) + num_layers - 1) // num_layers
    gi = 0
    for layer in range(1, num_layers + 1):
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
                "layer": layer,  # 生成器辅助字段，输出前剔除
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

    clean_screws = [
        {
            "x": s["x"],
            "y": s["y"],
            "color": s["color"],
            "plank_index": s["plank_index"],
        }
        for s in screws
    ]

    # 按关卡进度注入 3 种递进障碍（1-9 无；10-19 冰冻；20-34 +锁定；35+ +炸弹）
    _inject_obstacles(level_id, planks, clean_screws, rng)

    return {
        "level_id": level_id,
        "box_sequence": box_sequence,
        "planks": planks,
        "screws": clean_screws,
    }


def _inject_obstacles(
    level_id: int,
    planks: list,
    screws: list,
    rng: random.Random,
) -> None:
    if level_id < 10 or not planks or not screws:
        return

    screws_by_plank: dict = {i: [] for i in range(len(planks))}
    for idx, s in enumerate(screws):
        screws_by_plank[s["plank_index"]].append(idx)

    # 1. FROZEN 螺丝（level >= 10）：每关 1~2 颗，所在木板需至少 3 颗螺丝以保证 2 颗邻居可解冻
    frozen_target = 1 if level_id < 15 else 2
    frozen_count = 0
    candidate_planks = [
        p_idx for p_idx, s_indices in screws_by_plank.items() if len(s_indices) >= 3
    ]
    rng.shuffle(candidate_planks)
    for p_idx in candidate_planks:
        if frozen_count >= frozen_target:
            break
        s_indices = screws_by_plank[p_idx]
        # 同一木板上最多冰冻 len - 2 颗，确保至少留 2 颗可拧螺丝
        non_frozen = [i for i in s_indices if not screws[i].get("frozen")]
        if len(non_frozen) < 3:
            continue
        pick = rng.choice(non_frozen)
        screws[pick]["frozen"] = True
        screws[pick]["thaw_neighbors"] = 2
        frozen_count += 1

    # 2. LOCKED 木板（level >= 20）：每关 1 块，钥匙螺丝位于其他高层未锁定木板且非冰冻
    locked_plank_indices = set()
    if level_id >= 20 and len(planks) >= 2:
        # 优先锁定非顶层木板，钥匙放在更高层木板上，避免互锁
        sorted_p = sorted(range(len(planks)), key=lambda i: planks[i]["layer"])
        lock_candidates = [i for i in sorted_p[:-1] if len(screws_by_plank[i]) > 0]
        if lock_candidates:
            locked_p = rng.choice(lock_candidates)
            locked_layer = planks[locked_p]["layer"]
            key_candidates = [
                idx for idx, s in enumerate(screws)
                if s["plank_index"] != locked_p
                and planks[s["plank_index"]]["layer"] >= locked_layer
                and not s.get("frozen")
            ]
            if key_candidates:
                key_idx = rng.choice(key_candidates)
                planks[locked_p]["locked"] = True
                planks[locked_p]["key_screw_index"] = key_idx
                locked_plank_indices.add(locked_p)

    # 3. BOMB 螺丝（level >= 35）：每关 1~2 颗，放在顶层未锁定木板的非冰冻螺丝上
    if level_id >= 35:
        bomb_target = 1 if level_id < 60 else 2
        max_layer = max(p["layer"] for p in planks)
        bomb_candidates = [
            idx for idx, s in enumerate(screws)
            if planks[s["plank_index"]]["layer"] == max_layer
            and s["plank_index"] not in locked_plank_indices
            and not s.get("frozen")
        ]
        # 若顶层候选不足，放宽到所有未锁定且非冰冻螺丝
        if not bomb_candidates:
            bomb_candidates = [
                idx for idx, s in enumerate(screws)
                if s["plank_index"] not in locked_plank_indices
                and not s.get("frozen")
            ]
        rng.shuffle(bomb_candidates)
        for pick in bomb_candidates[:bomb_target]:
            screws[pick]["bomb"] = True
            screws[pick]["fuse"] = rng.randint(5, 8)


def main() -> None:
    out_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "games", "screw_puzzle", "levels",
    )
    os.makedirs(out_dir, exist_ok=True)
    rng = random.Random(20261212)  # 固定种子，关卡可复现

    for level_id in range(1, LEVEL_COUNT + 1):
        data = generate_level(level_id, rng)
        # 自检 1：每种颜色数量必须是 3 的倍数；箱子数 == 螺丝数/3
        counts = {}
        for s in data["screws"]:
            counts[s["color"]] = counts.get(s["color"], 0) + 1
        assert all(v % BOX_CAPACITY == 0 for v in counts.values()), (level_id, counts)
        assert len(data["box_sequence"]) == len(data["screws"]) // BOX_CAPACITY, level_id

        # 自检 2：障碍物字段合法性
        num_screws = len(data["screws"])
        for p_idx, p in enumerate(data["planks"]):
            if p.get("locked"):
                key_idx = p.get("key_screw_index", -1)
                assert isinstance(key_idx, int) and 0 <= key_idx < num_screws, (level_id, p_idx, key_idx)
                assert data["screws"][key_idx]["plank_index"] != p_idx, (level_id, p_idx, key_idx)
        for s_idx, s in enumerate(data["screws"]):
            if s.get("frozen"):
                assert int(s.get("thaw_neighbors", 0)) >= 1, (level_id, s_idx, s)
            if s.get("bomb"):
                assert int(s.get("fuse", 0)) >= 3, (level_id, s_idx, s)

        path = os.path.join(out_dir, "level_%03d.json" % level_id)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)

    print("成功生成 %d 个防死局关卡 JSON -> %s" % (LEVEL_COUNT, out_dir))


if __name__ == "__main__":
    main()
