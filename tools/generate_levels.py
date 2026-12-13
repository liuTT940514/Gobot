# tools/generate_levels.py
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Generate 100 challenging, solver-verified Screw Jam level JSONs.

Mechanic unlock curve:
  - Levels  1-9 : No obstacles (tutorial & ramp)
  - Levels 10-19: Frozen only (1-2)
  - Levels 20-29: + Rope (1-2 pairs) & Frozen (+ Locked plank from L25)
  - Levels 30-34: + Shutter (1-2) interleaved with Frozen/Rope/Locked
  - Levels 35-49: All 5 obstacles (Frozen, Rope, Locked, Shutter, Bomb)
  - Levels 50+  : + Shaped screws (circle / square / triangle) with rising
                  proportion (~1/3 at L50 -> ~2/3 at L100).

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
    SHAPES,
    ValidationReport,
    validate_level,
)

COLORS = ["red", "blue", "green", "yellow", "purple"]
NON_CIRCLE_SHAPES = ["square", "triangle"]
SHAPED_START_LEVEL = 50
PLANK_PALETTE = ["#E6A23C", "#67C23A", "#409EFF", "#F56C6C", "#909399"]
MAX_LAYERS = 5
LEVEL_COUNT = 100
MASTER_SEED = 20261212
MAX_CANDIDATES_PER_LEVEL = 200
MAX_SHAPED_CANDIDATES_PER_LEVEL = 80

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


def _shaped_group_count(level_id: int, total_groups: int) -> int:
    """Return how many 3-screw groups should be non-circle for level_id >= 50."""
    if level_id < SHAPED_START_LEVEL:
        return 0
    progress = min(1.0, max(0.0, (level_id - SHAPED_START_LEVEL) / float(LEVEL_COUNT - SHAPED_START_LEVEL)))
    ratio = (1.0 / 3.0) + (1.0 / 3.0) * progress
    return max(1, min(total_groups, int(round(total_groups * ratio))))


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
    level_id: int,
    num_planks: int,
    total_screws: int,
    active_colors: List[str],
    rng: random.Random,
) -> List[List[Tuple[str, Optional[str]]]]:
    """Assign (color, shape) to planks so each (color, shape) total is a multiple of 3.

    For levels < 50, shape is None so no shape fields are emitted and RNG stays unchanged.
    """
    total_groups = total_screws // BOX_CAPACITY
    group_colors: List[str] = list(active_colors)
    for _ in range(total_groups - len(active_colors)):
        group_colors.append(rng.choice(active_colors))

    if level_id < SHAPED_START_LEVEL:
        pool: List[Tuple[str, Optional[str]]] = []
        for c in group_colors:
            pool.extend([(c, None)] * BOX_CAPACITY)
    else:
        num_shaped = _shaped_group_count(level_id, total_groups)
        group_shapes: List[str] = ["circle"] * total_groups
        shaped_indices = list(range(total_groups))
        rng.shuffle(shaped_indices)
        for k, g_idx in enumerate(shaped_indices[:num_shaped]):
            group_shapes[g_idx] = NON_CIRCLE_SHAPES[k % len(NON_CIRCLE_SHAPES)]
        pool = []
        for c, sh in zip(group_colors, group_shapes):
            pool.extend([(c, sh)] * BOX_CAPACITY)

    rng.shuffle(pool)

    plank_sizes = [total_screws // num_planks] * num_planks
    for i in range(total_screws % num_planks):
        plank_sizes[i] += 1
    rng.shuffle(plank_sizes)

    plank_items: List[List[Tuple[str, Optional[str]]]] = []
    cursor = 0
    for sz in plank_sizes:
        chunk = pool[cursor:cursor + sz]
        cursor += sz
        plank_items.append(chunk)

    for p_idx, chunk in enumerate(plank_items):
        if len(chunk) >= 2 and len({c for c, _ in chunk}) == 1:
            for other_idx in range(num_planks):
                if other_idx == p_idx:
                    continue
                other_chunk = plank_items[other_idx]
                for j, (oc, _osh) in enumerate(other_chunk):
                    if oc != chunk[0][0]:
                        chunk[0], other_chunk[j] = other_chunk[j], chunk[0]
                        break
                if len({c for c, _ in chunk}) > 1:
                    break

    return plank_items


def _place_screws(
    planks: List[dict],
    plank_items: List[List[Tuple[str, Optional[str]]]],
    rng: random.Random,
) -> List[dict]:
    """Place screws in each plank's local frame (|dx|<=90, |dy|<=20) and rotate to world."""
    screws: List[dict] = []
    for p_idx, plank in enumerate(planks):
        items = plank_items[p_idx]
        n = len(items)
        cx = plank["x"]
        cy = plank["y"]
        rot = plank["rot"]
        rad = math.radians(rot)
        cos_r = math.cos(rad)
        sin_r = math.sin(rad)

        for i, (color, shape) in enumerate(items):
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
            screw_dict: dict = {
                "x": round(cx + rx, 2),
                "y": round(cy + ry, 2),
                "color": color,
                "plank_index": p_idx,
            }
            if shape is not None:
                screw_dict["shape"] = shape
            screws.append(screw_dict)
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


def _build_shaped_box_sequence(
    planks: List[dict],
    screws: List[dict],
    rng: random.Random,
    aggression: int = 1,
) -> Tuple[List[str], List[str]]:
    """Build (box_sequence, box_shapes) for L>=50 with controlled accessibility + temp-slot pressure.

    aggression:
      0 = closer to accessibility order (higher solvability)
      1 = balanced opening mismatch + local window swaps
      2 = stronger top-pair delay + wider local window swaps (higher temp peak)
    """
    max_layer = max(p["layer"] for p in planks)

    screw_depth: List[float] = []
    top_colors = set()
    for s in screws:
        p = planks[s["plank_index"]]
        d = float(max_layer - p["layer"])
        if p["layer"] == max_layer:
            top_colors.add(s["color"])
        if p.get("locked", False):
            d += 1.5
        if s.get("frozen", False):
            d += 1.0
        if s.get("shutter", False):
            d += 0.3
        screw_depth.append(d)

    pair_screws: Dict[Tuple[str, str], List[int]] = {}
    for idx, s in enumerate(screws):
        pair = (s["color"], s.get("shape", "circle"))
        pair_screws.setdefault(pair, []).append(idx)

    # Sort each pair's screws by accessibility and chunk into 3-screw box groups.
    # Entry: (sort_key, top_count, pair)
    box_entries: List[Tuple[float, int, Tuple[str, str]]] = []
    jitter_scale = 0.25 if aggression == 0 else (0.45 if aggression == 1 else 0.70)
    for pair, idxs in pair_screws.items():
        idxs.sort(key=lambda i: screw_depth[i])
        for start in range(0, len(idxs), BOX_CAPACITY):
            chunk = idxs[start:start + BOX_CAPACITY]
            depths = [screw_depth[i] for i in chunk]
            comp_depth = depths[-1] * 0.7 + (sum(depths) / len(depths)) * 0.3
            top_cnt = sum(1 for i in chunk if planks[screws[i]["plank_index"]]["layer"] == max_layer)
            box_entries.append((comp_depth + rng.uniform(0.0, jitter_scale), top_cnt, pair))

    box_entries.sort(key=lambda e: e[0])
    box_pairs: List[Tuple[str, str]] = [e[2] for e in box_entries]
    top_cnts: List[int] = [e[1] for e in box_entries]
    n_boxes = len(box_pairs)

    # 1. Push top-layer-abundant pairs out of opening active slots [0, 1] so early clicks buffer.
    if n_boxes >= 4:
        delay_lo, delay_hi = (1, 2) if aggression == 0 else ((2, 3) if aggression == 1 else (2, 4))
        for slot in (0, 1):
            if top_cnts[slot] >= 2:
                shift = rng.randint(delay_lo, delay_hi)
                new_idx = min(n_boxes - 1, slot + shift)
                box_pairs.insert(new_idx, box_pairs.pop(slot))
                top_cnts.insert(new_idx, top_cnts.pop(slot))

    # 2. Promote a reachable pair from [2..5] that has <=1 screw on top (preferring color-on-top,
    #    different-shape mismatch) into opening slot 0 or 1 to force buffering without deadlocking.
    if aggression >= 1 and n_boxes >= 4:
        search_end = min(n_boxes, 5 if aggression == 1 else 6)
        preferred = [
            i for i in range(2, search_end)
            if top_cnts[i] <= 1 and box_pairs[i][0] in top_colors
        ]
        fallback_cands = [i for i in range(2, search_end) if top_cnts[i] <= 1]
        pick_pool = preferred if preferred else fallback_cands
        if pick_pool:
            src = rng.choice(pick_pool)
            dst = rng.randint(0, 1)
            box_pairs.insert(dst, box_pairs.pop(src))
            top_cnts.insert(dst, top_cnts.pop(src))

    # 3. Local-window shuffling on the remainder [2:] to sustain midgame temp pressure
    #    while keeping deeply buried pairs near the back for solvability.
    win_size = 2 if aggression == 0 else (3 if aggression == 1 else 4)
    if n_boxes > 3 and win_size >= 2:
        step = max(2, win_size - 1)
        for start in range(2, n_boxes - 1, step):
            end = min(n_boxes, start + win_size)
            sub = box_pairs[start:end]
            rng.shuffle(sub)
            box_pairs[start:end] = sub

    box_sequence = [c for c, _ in box_pairs]
    box_shapes = [sh for _, sh in box_pairs]
    return box_sequence, box_shapes


def _build_anti_greedy_box_sequence(
    level_id: int,
    planks: List[dict],
    screws: List[dict],
    rng: random.Random,
    aggression: int = 1,
) -> Tuple[List[str], Optional[List[str]]]:
    """Construct a shuffled box_sequence (and parallel box_shapes for L>=50) pushing top-layer abundant groups back."""
    if level_id < SHAPED_START_LEVEL:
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

        return boxes, None

    return _build_shaped_box_sequence(planks, screws, rng, aggression=aggression)


def _make_level_dict(
    level_id: int,
    box_sequence: List[str],
    box_shapes: Optional[List[str]],
    planks: List[dict],
    screws: List[dict],
) -> dict:
    level: dict = {
        "level_id": level_id,
        "box_sequence": box_sequence,
    }
    if box_shapes is not None:
        level["box_shapes"] = box_shapes
    level["planks"] = planks
    level["screws"] = screws
    return level


def _generate_candidate(level_id: int, rng: random.Random) -> dict:
    """Build a single candidate level dict with exact Godot JSON schema."""
    num_colors, total_screws, num_planks, is_boss = _level_spec(level_id)
    active_colors = COLORS[:num_colors]

    planks = _build_planks(num_planks, rng)
    plank_items = _distribute_screws_to_planks(level_id, num_planks, total_screws, active_colors, rng)
    screws = _place_screws(planks, plank_items, rng)
    _inject_obstacles(level_id, planks, screws, is_boss, rng)
    box_sequence, box_shapes = _build_anti_greedy_box_sequence(level_id, planks, screws, rng)

    return _make_level_dict(level_id, box_sequence, box_shapes, planks, screws)


def _assert_level_invariants(level_data: dict) -> None:
    """Self-check assertions for generated levels, including L>=50 shape invariants."""
    level_id = int(level_data["level_id"])
    screws = level_data["screws"]
    box_seq = level_data["box_sequence"]
    assert len(screws) % BOX_CAPACITY == 0, f"L{level_id}: total screws not multiple of 3"
    assert len(box_seq) == len(screws) // BOX_CAPACITY, f"L{level_id}: box_sequence length mismatch"

    if level_id < SHAPED_START_LEVEL:
        assert "box_shapes" not in level_data, f"L{level_id}: unexpected box_shapes on level < 50"
        assert all("shape" not in s for s in screws), f"L{level_id}: unexpected screw shape on level < 50"
    else:
        assert "box_shapes" in level_data, f"L{level_id}: missing box_shapes on level >= 50"
        box_shapes = level_data["box_shapes"]
        assert len(box_shapes) == len(box_seq), f"L{level_id}: len(box_shapes) != len(box_sequence)"
        pair_counts: Counter = Counter()
        for s in screws:
            sh = s.get("shape")
            assert sh in SHAPES, f"L{level_id}: invalid screw shape {sh}"
            pair_counts[(s["color"], sh)] += 1
        for pair, cnt in pair_counts.items():
            assert cnt % BOX_CAPACITY == 0, f"L{level_id}: (color,shape) {pair} count {cnt} % 3 != 0"
        box_pair_counts: Counter = Counter()
        for c, sh in zip(box_seq, box_shapes):
            assert sh in SHAPES, f"L{level_id}: invalid box shape {sh}"
            box_pair_counts[(c, sh)] += BOX_CAPACITY
        assert pair_counts == box_pair_counts, f"L{level_id}: screw/box (color,shape) mismatch"


def generate_validated_level(
    level_id: int,
    rng: random.Random,
    max_candidates: int = MAX_CANDIDATES_PER_LEVEL,
) -> Tuple[dict, ValidationReport, bool]:
    """Try up to K candidates; return first passing both solvability and anti-greedy filters."""
    best_solvable: Optional[Tuple[dict, ValidationReport]] = None

    if level_id < SHAPED_START_LEVEL:
        for _attempt in range(max_candidates):
            cand = _generate_candidate(level_id, rng)
            for shuffle_try in range(3):
                if shuffle_try > 0:
                    box_seq, box_shapes = _build_anti_greedy_box_sequence(
                        level_id, cand["planks"], cand["screws"], rng
                    )
                    cand = _make_level_dict(
                        cand["level_id"], box_seq, box_shapes, cand["planks"], cand["screws"]
                    )
                rep = validate_level(cand, max_states=150_000, time_limit=1.0, greedy_trials=16)
                if rep.passed:
                    _assert_level_invariants(cand)
                    return cand, rep, False
                if rep.solvable:
                    if best_solvable is None or rep.sol_peak_temp > best_solvable[1].sol_peak_temp:
                        best_solvable = (cand, rep)
    else:
        shaped_budget = min(max_candidates, MAX_SHAPED_CANDIDATES_PER_LEVEL)
        for _attempt in range(shaped_budget):
            cand = _generate_candidate(level_id, rng)
            aggression = 1
            for shuffle_try in range(4):
                if shuffle_try > 0:
                    box_seq, box_shapes = _build_shaped_box_sequence(
                        cand["planks"], cand["screws"], rng, aggression=aggression
                    )
                    cand = _make_level_dict(
                        cand["level_id"], box_seq, box_shapes, cand["planks"], cand["screws"]
                    )
                rep = validate_level(cand, max_states=50_000, time_limit=0.35, greedy_trials=16)
                if rep.passed:
                    # Confirm with full validator settings so standalone validate_levels.py agrees.
                    full_rep = validate_level(cand, max_states=200_000, time_limit=2.0, greedy_trials=20)
                    if full_rep.passed:
                        _assert_level_invariants(cand)
                        return cand, full_rep, False
                    rep = full_rep

                if rep.solvable:
                    if best_solvable is None or (
                        rep.sol_peak_temp > best_solvable[1].sol_peak_temp
                        or (
                            rep.sol_peak_temp == best_solvable[1].sol_peak_temp
                            and rep.greedy_win_rate < best_solvable[1].greedy_win_rate
                        )
                    ):
                        best_solvable = (cand, rep)
                    # Solvable but failed anti-greedy -> increase temp-slot pressure.
                    aggression = 2
                else:
                    # Unsolvable within budget -> relax toward accessibility order.
                    aggression = 0

    if best_solvable is not None:
        cand_fb, rep_fb = best_solvable
        _assert_level_invariants(cand_fb)
        print(
            f"WARNING: L{level_id} exhausted candidates without full pass; "
            f"using best solvable fallback (solvable={rep_fb.solvable}, "
            f"anti_greedy={rep_fb.anti_greedy_ok}, sol_peak={rep_fb.sol_peak_temp}, "
            f"g_win={rep_fb.greedy_win_rate * 100:.1f}%)",
            file=sys.stderr,
        )
        return cand_fb, rep_fb, True

    # Ultra-safe deterministic fallback: unlock-order box_sequence on a fresh layout.
    fallback = _generate_candidate(level_id, rng)
    planks = fallback["planks"]
    screws = fallback["screws"]
    unlocked_order = sorted(
        screws,
        key=lambda s: (-planks[s["plank_index"]]["layer"], s["x"]),
    )
    if level_id < SHAPED_START_LEVEL:
        box_seq: List[str] = []
        counts: Dict[str, int] = {}
        for s in unlocked_order:
            c = s["color"]
            counts[c] = counts.get(c, 0) + 1
            if counts[c] == BOX_CAPACITY:
                box_seq.append(c)
                counts[c] = 0
        fallback["box_sequence"] = box_seq
    else:
        box_seq = []
        box_shapes: List[str] = []
        pair_counts: Dict[Tuple[str, str], int] = {}
        for s in unlocked_order:
            pair = (s["color"], s.get("shape", "circle"))
            pair_counts[pair] = pair_counts.get(pair, 0) + 1
            if pair_counts[pair] == BOX_CAPACITY:
                box_seq.append(pair[0])
                box_shapes.append(pair[1])
                pair_counts[pair] = 0
        fallback["box_sequence"] = box_seq
        fallback["box_shapes"] = box_shapes

    _assert_level_invariants(fallback)
    rep = validate_level(fallback, max_states=200_000, time_limit=2.0, greedy_trials=20)
    print(
        f"WARNING: L{level_id} exhausted all candidates and found no solvable layout; "
        f"using unlock-order fallback (solvable={rep.solvable}, "
        f"anti_greedy={rep.anti_greedy_ok}, sol_peak={rep.sol_peak_temp})",
        file=sys.stderr,
    )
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
