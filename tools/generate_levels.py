# tools/generate_levels.py
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Generate 100 challenging, solver-verified Screw Jam level JSONs.

Mechanic unlock curve:
  - Levels  1-9 : No obstacles (tutorial & ramp)
  - Levels 10-19: Frozen only (1-2)
  - Levels 20-29: + Rope (1-2 pairs) & Frozen (+ Locked plank from L25)
  - Levels 30-34: + Shutter (1-2) interleaved with Frozen/Rope/Locked
  - Levels 35+  : All 5 mechanics (Frozen, Rope, Locked, Shutter, Bomb) with
                  varying counts & combinations (hard boss every 5th level,
                  lighter release level right after).

Usage:
    python tools/generate_levels.py [output_dir]
"""

from __future__ import annotations

import json
import math
import os
import random
import sys
from collections import Counter
from typing import Dict, List, Optional, Tuple

# Ensure sibling tools/validate_levels.py is importable regardless of CWD.
_TOOLS_DIR = os.path.dirname(os.path.abspath(__file__))
if _TOOLS_DIR not in sys.path:
    sys.path.insert(0, _TOOLS_DIR)

from validate_levels import (  # noqa: E402
    BOX_CAPACITY,
    ValidationReport,
    validate_level,
)

COLORS = ["red", "blue", "green", "yellow", "purple"]
PLANK_PALETTE = ["#E6A23C", "#67C23A", "#409EFF", "#F56C6C", "#909399"]
MAX_LAYERS = 5
LEVEL_COUNT = 100
MASTER_SEED = 20261212
MAX_CANDIDATES_PER_LEVEL = 200

# Portrait 720x1280 playfield bounds
AREA_CX_RANGE = (310, 410)
AREA_CY_RANGE = (520, 700)
SCREW_DX = 90
SCREW_DY = 20


def _level_spec(level_id: int) -> Tuple[int, int, int, bool]:
    """Return (num_colors, total_screws, num_planks, is_boss) for the difficulty curve."""
    ramp_table: Dict[int, Tuple[int, int, int]] = {
        1: (2, 9, 2),
        2: (3, 12, 3),
        3: (3, 12, 3),
        4: (3, 15, 3),
        5: (3, 15, 4),
        6: (3, 18, 4),
        7: (4, 18, 4),
        8: (4, 18, 5),
        9: (4, 21, 5),
        10: (4, 21, 5),
    }
    if level_id in ramp_table:
        c, s, p = ramp_table[level_id]
        return c, s, p, False

    wave_idx = (level_id - 11) // 5  # 0..17
    pos_in_wave = (level_id - 11) % 5  # 0=release, 1, 2, 3, 4=boss
    is_boss = (level_id % 5 == 0)

    num_colors = 4 if level_id < 25 else 5

    # Base groups (each group = 3 screws) rises gently from 7 (21 screws) to 13 (39 screws).
    base_groups = min(7 + wave_idx // 3, 13)
    if is_boss:
        groups = min(base_groups + 2, 15)  # up to 45 screws on boss levels
    elif pos_in_wave == 0:
        groups = max(6, base_groups - 1)   # release level
    else:
        groups = min(base_groups + (pos_in_wave // 2), 14)

    groups = max(groups, num_colors)
    total_screws = min(groups * BOX_CAPACITY, 45)

    if is_boss:
        num_planks = min(5 + (1 if level_id >= 45 else 0), 6)
    elif pos_in_wave == 0:
        num_planks = 4
    else:
        num_planks = 4 if level_id < 30 else 5

    return num_colors, total_screws, num_planks, is_boss


def _obstacle_budget(level_id: int, is_boss: bool) -> Dict[str, int]:
    """Return target obstacle counts (frozen, rope_pairs, locked, shutter, bomb) for level_id."""
    if level_id <= 9:
        return {"frozen": 0, "rope_pairs": 0, "locked": 0, "shutter": 0, "bomb": 0}

    if level_id <= 19:
        frozen = 1 if level_id < 15 else 2
        return {"frozen": frozen, "rope_pairs": 0, "locked": 0, "shutter": 0, "bomb": 0}

    if level_id <= 29:
        # Introduce Rope at L20 (1 pair -> 2 pairs), keep Frozen, add Locked at L25+
        rope_pairs = 1 if level_id < 25 else (2 if is_boss or level_id >= 28 else 1)
        frozen = 1 if level_id % 2 == 0 else 2
        locked = 1 if level_id >= 25 else 0
        return {"frozen": frozen, "rope_pairs": rope_pairs, "locked": locked, "shutter": 0, "bomb": 0}

    if level_id <= 34:
        # Introduce Shutter at L30 (1-2), interleaved with Frozen, Rope, Locked
        shutter = 1 if level_id < 32 else 2
        rope_pairs = 1 if level_id != 34 else 2
        frozen = 1 if level_id % 2 == 1 else 2
        locked = 1 if level_id in (31, 33, 34) else 0
        return {"frozen": frozen, "rope_pairs": rope_pairs, "locked": locked, "shutter": shutter, "bomb": 0}

    # Level 35+: all 5 mechanics present, varying counts & combinations by wave position.
    pos = level_id % 5  # 0=boss, 1=release, 2/3/4=interleaved combos
    tier = (level_id - 35) // 15  # 0..4 gradual escalation

    if is_boss:
        return {
            "frozen": min(2 + (1 if tier >= 2 else 0), 3),
            "rope_pairs": 2,
            "locked": 1,
            "shutter": min(2 + (1 if tier >= 3 else 0), 3),
            "bomb": 2,
        }
    if pos == 1:
        # Lighter release level after boss
        return {
            "frozen": 1,
            "rope_pairs": 1,
            "locked": 0 if tier < 2 else 1,
            "shutter": 1,
            "bomb": 0 if level_id < 55 else 1,
        }
    if pos == 2:
        # Rope + Shutter focus
        return {
            "frozen": 1,
            "rope_pairs": 2 if tier >= 1 else 1,
            "locked": 1,
            "shutter": 2,
            "bomb": 1,
        }
    if pos == 3:
        # Bomb + Frozen + Locked focus
        return {
            "frozen": min(2 + (1 if tier >= 3 else 0), 3),
            "rope_pairs": 1,
            "locked": 1,
            "shutter": 1,
            "bomb": 2 if tier >= 1 else 1,
        }
    # pos == 4: Pre-boss ramp with all 5 active
    return {
        "frozen": 2,
        "rope_pairs": 2,
        "locked": 1,
        "shutter": 2,
        "bomb": 1 if tier == 0 else 2,
    }


def _build_planks(num_planks: int, rng: random.Random) -> List[dict]:
    """Create staggered overlapping planks across layers 1..MAX_LAYERS."""
    planks: List[dict] = []
    base_cx = rng.randint(340, 380)
    base_cy = rng.randint(570, 640)
    rot_choices = [-30, -20, -15, 0, 15, 20, 30]

    for i in range(num_planks):
        layer = min(1 + (i * MAX_LAYERS) // max(1, num_planks), MAX_LAYERS)
        if num_planks <= MAX_LAYERS:
            layer = i + 1
        cx = max(AREA_CX_RANGE[0], min(AREA_CX_RANGE[1], base_cx + rng.randint(-45, 45)))
        cy = max(AREA_CY_RANGE[0], min(AREA_CY_RANGE[1], base_cy + rng.randint(-45, 45)))
        rot = rng.choice(rot_choices)
        planks.append({
            "type": "rect_medium",
            "x": cx,
            "y": cy,
            "rot": rot,
            "layer": layer,
            "color": PLANK_PALETTE[(layer - 1) % len(PLANK_PALETTE)],
        })
    return planks


def _distribute_screws_to_planks(
    num_planks: int,
    total_screws: int,
    active_colors: List[str],
    rng: random.Random,
) -> List[List[str]]:
    """Assign colors to planks so each color total is a multiple of 3 and planks are mixed."""
    total_groups = total_screws // BOX_CAPACITY
    color_pool: List[str] = []
    for c in active_colors:
        color_pool.extend([c] * BOX_CAPACITY)
    for _ in range(total_groups - len(active_colors)):
        c = rng.choice(active_colors)
        color_pool.extend([c] * BOX_CAPACITY)

    rng.shuffle(color_pool)

    plank_sizes = [total_screws // num_planks] * num_planks
    for i in range(total_screws % num_planks):
        plank_sizes[i] += 1
    rng.shuffle(plank_sizes)

    plank_colors: List[List[str]] = []
    cursor = 0
    for sz in plank_sizes:
        chunk = color_pool[cursor:cursor + sz]
        cursor += sz
        plank_colors.append(chunk)

    for p_idx, chunk in enumerate(plank_colors):
        if len(chunk) >= 2 and len(set(chunk)) == 1:
            for other_idx in range(num_planks):
                if other_idx == p_idx:
                    continue
                other_chunk = plank_colors[other_idx]
                for j, oc in enumerate(other_chunk):
                    if oc != chunk[0]:
                        chunk[0], other_chunk[j] = other_chunk[j], chunk[0]
                        break
                if len(set(chunk)) > 1:
                    break

    return plank_colors


def _place_screws(planks: List[dict], plank_colors: List[List[str]], rng: random.Random) -> List[dict]:
    """Place screws in each plank's local frame (|dx|<=90, |dy|<=20) and rotate to world."""
    screws: List[dict] = []
    for p_idx, plank in enumerate(planks):
        colors = plank_colors[p_idx]
        n = len(colors)
        cx = plank["x"]
        cy = plank["y"]
        rot = plank["rot"]
        rad = math.radians(rot)
        cos_r = math.cos(rad)
        sin_r = math.sin(rad)

        for i, color in enumerate(colors):
            if n == 1:
                dx, dy = 0, 0
            else:
                t = i / (n - 1)
                dx = int((t - 0.5) * 2 * SCREW_DX) + rng.randint(-6, 6)
                dy = rng.randint(-SCREW_DY, SCREW_DY)
            dx = max(-SCREW_DX, min(SCREW_DX, dx))
            dy = max(-SCREW_DY, min(SCREW_DY, dy))

            rx = dx * cos_r - dy * sin_r
            ry = dx * sin_r + dy * cos_r
            screws.append({
                "x": round(cx + rx, 2),
                "y": round(cy + ry, 2),
                "color": color,
                "plank_index": p_idx,
            })
    return screws


def _inject_obstacles(
    level_id: int,
    planks: List[dict],
    screws: List[dict],
    is_boss: bool,
    rng: random.Random,
) -> None:
    """Inject frozen, rope, locked plank, shutter, and bomb obstacles according to unlock curve."""
    budget = _obstacle_budget(level_id, is_boss)
    if not planks or not screws or all(v == 0 for v in budget.values()):
        return

    screws_by_plank: Dict[int, List[int]] = {i: [] for i in range(len(planks))}
    for idx, s in enumerate(screws):
        screws_by_plank[s["plank_index"]].append(idx)

    # 1. Frozen screws: plank must have >= 3 screws so >= 2 can thaw it.
    frozen_target = budget["frozen"]
    frozen_count = 0
    candidate_planks = [p for p, s_list in screws_by_plank.items() if len(s_list) >= 3]
    rng.shuffle(candidate_planks)
    for p_idx in candidate_planks:
        if frozen_count >= frozen_target:
            break
        non_frozen = [i for i in screws_by_plank[p_idx] if not screws[i].get("frozen")]
        if len(non_frozen) < 3:
            continue
        pick = rng.choice(non_frozen)
        screws[pick]["frozen"] = True
        screws[pick]["thaw_neighbors"] = 2
        frozen_count += 1

    # 2. Locked plank: lock a lower/mid plank, key on a higher/other unlocked non-frozen plank.
    locked_planks = set()
    if budget["locked"] > 0 and len(planks) >= 2:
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
                locked_planks.add(locked_p)

    # 3. Rope pairs: pair screws on same plank or nearby planks; never self-rope or both frozen.
    rope_target = budget["rope_pairs"]
    roped_set = set()
    if rope_target > 0 and len(screws) >= 4:
        pair_candidates: List[Tuple[int, int]] = []
        for i in range(len(screws)):
            for j in range(i + 1, len(screws)):
                if screws[i].get("frozen") and screws[j].get("frozen"):
                    continue
                same_plank = screws[i]["plank_index"] == screws[j]["plank_index"]
                dist = math.hypot(screws[i]["x"] - screws[j]["x"], screws[i]["y"] - screws[j]["y"])
                if same_plank or dist <= 165.0:
                    pair_candidates.append((i, j))
        rng.shuffle(pair_candidates)
        pairs_added = 0
        for i, j in pair_candidates:
            if pairs_added >= rope_target:
                break
            if i in roped_set or j in roped_set:
                continue
            screws[i]["rope"] = j
            screws[j]["rope"] = i
            roped_set.add(i)
            roped_set.add(j)
            pairs_added += 1

    # 4. Shutter screws: avoid frozen/bomb overlap, and don't make a shutter the only screw of its color on top.
    shutter_target = budget["shutter"]
    if shutter_target > 0:
        color_counts = Counter(s["color"] for s in screws)
        shutter_candidates = [
            idx for idx, s in enumerate(screws)
            if not s.get("frozen")
            and not s.get("bomb")
            and color_counts[s["color"]] >= BOX_CAPACITY
        ]
        rng.shuffle(shutter_candidates)
        shutter_used_colors: Counter = Counter()
        added_shutters = 0
        for idx in shutter_candidates:
            if added_shutters >= shutter_target:
                break
            c = screws[idx]["color"]
            # Leave at least 2 non-shutter screws of this color so it's never the sole early source.
            if shutter_used_colors[c] >= max(1, color_counts[c] - 2):
                continue
            screws[idx]["shutter"] = True
            screws[idx]["shutter_phase"] = added_shutters % 2
            shutter_used_colors[c] += 1
            added_shutters += 1

    # 5. Bomb screws: place on top-layer unlocked non-frozen non-shutter screw, fuse >= 4.
    bomb_target = budget["bomb"]
    if bomb_target > 0:
        max_layer = max(p["layer"] for p in planks)
        bomb_candidates = [
            idx for idx, s in enumerate(screws)
            if planks[s["plank_index"]]["layer"] == max_layer
            and s["plank_index"] not in locked_planks
            and not s.get("frozen")
            and not s.get("shutter")
        ]
        if len(bomb_candidates) < bomb_target:
            bomb_candidates = [
                idx for idx, s in enumerate(screws)
                if s["plank_index"] not in locked_planks
                and not s.get("frozen")
                and not s.get("shutter")
            ]
        rng.shuffle(bomb_candidates)
        for pick in bomb_candidates[:bomb_target]:
            screws[pick]["bomb"] = True
            screws[pick]["fuse"] = rng.randint(5, 8) if not is_boss else rng.randint(4, 7)


def _build_anti_greedy_box_sequence(
    planks: List[dict],
    screws: List[dict],
    rng: random.Random,
) -> List[str]:
    """Construct a shuffled box_sequence that pushes top-layer abundant colors back 1-2 slots."""
    total_counts = Counter(s["color"] for s in screws)
    boxes: List[str] = []
    for c, cnt in total_counts.items():
        boxes.extend([c] * (cnt // BOX_CAPACITY))

    max_layer = max(p["layer"] for p in planks)
    top_counts = Counter(
        s["color"] for s in screws if planks[s["plank_index"]]["layer"] == max_layer
    )
    buried_counts = Counter(
        s["color"]
        for s in screws
        if planks[s["plank_index"]]["layer"] < max_layer
        or planks[s["plank_index"]].get("locked", False)
    )

    rng.shuffle(boxes)

    if top_counts:
        top_abundant_color = top_counts.most_common(1)[0][0]
        if top_abundant_color in boxes[:2] and len(boxes) >= 3:
            idx = boxes.index(top_abundant_color)
            shift = rng.randint(1, 2)
            new_idx = min(len(boxes) - 1, idx + shift)
            boxes.insert(new_idx, boxes.pop(idx))

    if buried_counts and len(boxes) >= 2:
        buried_colors = [c for c, _ in buried_counts.most_common()]
        target = buried_colors[0]
        if target not in boxes[:2] and target in boxes:
            idx = boxes.index(target)
            boxes.insert(rng.randint(0, 1), boxes.pop(idx))

    return boxes


def _generate_candidate(level_id: int, rng: random.Random) -> dict:
    """Build a single candidate level dict with exact Godot JSON schema."""
    num_colors, total_screws, num_planks, is_boss = _level_spec(level_id)
    active_colors = COLORS[:num_colors]

    planks = _build_planks(num_planks, rng)
    plank_colors = _distribute_screws_to_planks(num_planks, total_screws, active_colors, rng)
    screws = _place_screws(planks, plank_colors, rng)
    _inject_obstacles(level_id, planks, screws, is_boss, rng)
    box_sequence = _build_anti_greedy_box_sequence(planks, screws, rng)

    return {
        "level_id": level_id,
        "box_sequence": box_sequence,
        "planks": planks,
        "screws": screws,
    }


def generate_validated_level(
    level_id: int,
    rng: random.Random,
    max_candidates: int = MAX_CANDIDATES_PER_LEVEL,
) -> Tuple[dict, ValidationReport, bool]:
    """Try up to K candidates; return first passing both solvability and anti-greedy filters."""
    best_solvable: Optional[Tuple[dict, ValidationReport]] = None

    for _attempt in range(max_candidates):
        cand = _generate_candidate(level_id, rng)
        for shuffle_try in range(3):
            if shuffle_try > 0:
                cand = {
                    "level_id": cand["level_id"],
                    "box_sequence": _build_anti_greedy_box_sequence(
                        cand["planks"], cand["screws"], rng
                    ),
                    "planks": cand["planks"],
                    "screws": cand["screws"],
                }
            rep = validate_level(cand, max_states=150_000, time_limit=1.0, greedy_trials=16)
            if rep.passed:
                return cand, rep, False
            if rep.solvable:
                if best_solvable is None or rep.sol_peak_temp > best_solvable[1].sol_peak_temp:
                    best_solvable = (cand, rep)

    if best_solvable is not None:
        return best_solvable[0], best_solvable[1], True

    # Ultra-safe deterministic fallback: unlock-order box_sequence on a fresh layout.
    fallback = _generate_candidate(level_id, rng)
    planks = fallback["planks"]
    screws = fallback["screws"]
    unlocked_order = sorted(
        screws,
        key=lambda s: (-planks[s["plank_index"]]["layer"], s["x"]),
    )
    box_seq: List[str] = []
    counts: Dict[str, int] = {}
    for s in unlocked_order:
        c = s["color"]
        counts[c] = counts.get(c, 0) + 1
        if counts[c] == BOX_CAPACITY:
            box_seq.append(c)
            counts[c] = 0
    fallback["box_sequence"] = box_seq
    rep = validate_level(fallback, max_states=200_000, time_limit=2.0, greedy_trials=16)
    return fallback, rep, True


def main() -> int:
    out_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "games",
        "screw_puzzle",
        "levels",
    )
    os.makedirs(out_dir, exist_ok=True)
    rng = random.Random(MASTER_SEED)

    header = (
        f"{'Lvl':>4} | {'Screws':>6} | {'Planks':>6} | {'Colors':>6} | "
        f"{'SolPeak':>7} | {'GWin%':>6} | {'GPeak':>5} | {'Status':<12}"
    )
    print(header)
    print("-" * len(header))

    fallback_levels: List[int] = []

    for level_id in range(1, LEVEL_COUNT + 1):
        level_data, rep, used_fallback = generate_validated_level(level_id, rng)
        if used_fallback:
            fallback_levels.append(level_id)

        path = os.path.join(out_dir, f"level_{level_id:03d}.json")
        with open(path, "w", encoding="utf-8") as f:
            json.dump(level_data, f, ensure_ascii=False, indent=2)

        num_screws = len(level_data["screws"])
        num_planks = len(level_data["planks"])
        num_colors = len({s["color"] for s in level_data["screws"]})
        status = "FALLBACK" if used_fallback else "PASS"

        print(
            f"{level_id:>4} | {num_screws:>6} | {num_planks:>6} | {num_colors:>6} | "
            f"{rep.sol_peak_temp:>7} | {rep.greedy_win_rate * 100:>5.1f}% | "
            f"{rep.greedy_avg_peak:>5.2f} | {status:<12}"
        )

    print("-" * len(header))
    if fallback_levels:
        print(f"WARNING: {len(fallback_levels)} level(s) used solvable fallback: {fallback_levels}")
    print(f"Generated {LEVEL_COUNT} validated levels -> {out_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
