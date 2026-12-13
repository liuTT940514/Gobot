# tools/validate_levels.py
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Standalone solver and anti-greedy validator for Screw Jam level JSONs.

Supports all mechanics with exact runtime parity:
  - Color + Shape box matching (circle/square/triangle; missing defaults to circle)
  - Geometric plank occlusion
  - Frozen screws (same-plank neighbor thaw)
  - Locked planks (key screw unlock)
  - Bomb screws (removal_count countdown)
  - Rope pairs (one-drags-two, partner forced regardless of occlusion/ice/lock/shutter)
  - Shutter screws (open/closed alternating on (removal_count + shutter_phase) % 2 == 0)

Usage:
    python tools/validate_levels.py [levels_dir]

Importable by tools/generate_levels.py for online validation during generation.
"""

from __future__ import annotations

import glob
import json
import math
import os
import random
import sys
import time
from dataclasses import dataclass
from typing import Dict, List, Optional, Sequence, Tuple

BOX_CAPACITY = 3
ACTIVE_BOX_SLOTS = 2
MAX_TEMP_SLOTS = 5
PLANK_HALF_W = 110.0  # 220 / 2
PLANK_HALF_H = 30.0   # 60 / 2

SHAPES = ("circle", "square", "triangle")
SHAPE_TO_ID: Dict[str, int] = {name: idx for idx, name in enumerate(SHAPES)}


@dataclass
class LevelModel:
    """Precomputed, solver-friendly representation of a Screw Jam level."""

    level_id: int
    num_screws: int
    num_planks: int
    colors: Tuple[str, ...]
    color_to_id: Dict[str, int]
    box_sequence: Tuple[int, ...]
    box_shapes: Tuple[int, ...]
    screw_color: Tuple[int, ...]
    screw_shape: Tuple[int, ...]
    screw_plank: Tuple[int, ...]
    screw_layer: Tuple[int, ...]
    screw_x: Tuple[float, ...]
    screw_y: Tuple[float, ...]
    # For each screw i, tuple of plank indices p with layer(p) > layer(screw i)
    # whose 220x60 rotated rectangle contains (x_i, y_i).
    occluders: Tuple[Tuple[int, ...], ...]
    # For each plank p, bitmask of all screws belonging to plank p.
    plank_screw_mask: Tuple[int, ...]
    # Frozen screws: tuple of (screw_idx, initial_thaw_left)
    frozen_screws: Tuple[Tuple[int, int], ...]
    # Map screw_idx -> index in frozen_screws (or -1)
    frozen_pos: Tuple[int, ...]
    # For each plank p, tuple of frozen_pos indices on that plank
    plank_frozen_positions: Tuple[Tuple[int, ...], ...]
    # Locked planks: map plank_idx -> key_screw_idx
    plank_key_screw: Tuple[int, ...]
    # Bomb screws: tuple of (screw_idx, fuse)
    bomb_screws: Tuple[Tuple[int, int], ...]
    # Rope partner index per screw (-1 if unroped)
    screw_rope: Tuple[int, ...]
    # Shutter screws: tuple of (screw_idx, phase)
    shutter_screws: Tuple[Tuple[int, int], ...]
    # Shutter phase per screw (-1 if not shutter, else 0 or 1)
    screw_shutter_phase: Tuple[int, ...]
    # Number of screws that each screw's plank occludes (heuristic aid)
    plank_occluded_count: Tuple[int, ...]


@dataclass
class SolveResult:
    solvable: bool
    peak_temp: int
    states_visited: int
    elapsed_sec: float
    solution_path: List[int]


@dataclass
class ValidationReport:
    level_id: int
    schema_ok: bool
    schema_error: str
    solvable: bool
    sol_peak_temp: int
    states_visited: int
    greedy_win_rate: float
    greedy_avg_peak: float
    greedy_max_peak: int
    anti_greedy_ok: bool
    passed: bool


def check_schema(level: dict) -> Tuple[bool, str]:
    """Verify hard structural invariants required by the Godot loader."""
    for key in ("level_id", "box_sequence", "planks", "screws"):
        if key not in level:
            return False, f"missing required key '{key}'"

    planks = level["planks"]
    screws = level["screws"]
    box_seq = level["box_sequence"]
    box_shapes_raw = level.get("box_shapes")
    num_planks = len(planks)
    num_screws = len(screws)

    if num_screws == 0 or num_screws % BOX_CAPACITY != 0:
        return False, f"total screws ({num_screws}) must be a positive multiple of {BOX_CAPACITY}"

    if len(box_seq) != num_screws // BOX_CAPACITY:
        return False, f"len(box_sequence)={len(box_seq)} != {num_screws // BOX_CAPACITY}"

    if box_shapes_raw is not None:
        if not isinstance(box_shapes_raw, list):
            return False, "box_shapes must be a list when present"
        if len(box_shapes_raw) != len(box_seq):
            return False, f"len(box_shapes)={len(box_shapes_raw)} != len(box_sequence)={len(box_seq)}"
        for bi, sh in enumerate(box_shapes_raw):
            if not isinstance(sh, str) or sh not in SHAPE_TO_ID:
                return False, f"box_shapes[{bi}] has invalid shape={sh}"
        box_shapes = box_shapes_raw
    else:
        box_shapes = ["circle"] * len(box_seq)

    screw_pair_counts: Dict[Tuple[str, str], int] = {}
    for idx, s in enumerate(screws):
        p_idx = s.get("plank_index")
        if not isinstance(p_idx, int) or not (0 <= p_idx < num_planks):
            return False, f"screw {idx} has invalid plank_index={p_idx}"
        c = s.get("color")
        if not isinstance(c, str) or not c:
            return False, f"screw {idx} has invalid color={c}"
        sh = s.get("shape", "circle")
        if sh is None:
            sh = "circle"
        if not isinstance(sh, str) or sh not in SHAPE_TO_ID:
            return False, f"screw {idx} has invalid shape={sh}"
        pair = (c, sh)
        screw_pair_counts[pair] = screw_pair_counts.get(pair, 0) + 1
        if s.get("frozen") and int(s.get("thaw_neighbors", 0)) < 1:
            return False, f"frozen screw {idx} has thaw_neighbors < 1"
        if s.get("bomb") and int(s.get("fuse", 0)) < 3:
            return False, f"bomb screw {idx} has fuse < 3"
        if "rope" in s and s["rope"] is not None:
            partner = s["rope"]
            if not isinstance(partner, int) or not (0 <= partner < num_screws) or partner == idx:
                return False, f"screw {idx} has invalid rope partner={partner}"
            if screws[partner].get("rope") != idx:
                return False, f"screw {idx} rope link to {partner} is not symmetric"
        if "shutter_phase" in s and s["shutter_phase"] not in (0, 1):
            return False, f"screw {idx} has invalid shutter_phase={s['shutter_phase']}"

    box_pair_counts: Dict[Tuple[str, str], int] = {}
    for c, sh in zip(box_seq, box_shapes):
        pair = (c, sh)
        box_pair_counts[pair] = box_pair_counts.get(pair, 0) + BOX_CAPACITY

    for pair, cnt in screw_pair_counts.items():
        if cnt % BOX_CAPACITY != 0:
            return False, f"(color, shape) {pair} count ({cnt}) is not a multiple of {BOX_CAPACITY}"
    if screw_pair_counts != box_pair_counts:
        return False, f"screw (color, shape) counts {screw_pair_counts} != box counts {box_pair_counts}"

    for p_idx, p in enumerate(planks):
        if p.get("locked"):
            key_idx = p.get("key_screw_index", -1)
            if not isinstance(key_idx, int) or not (0 <= key_idx < num_screws):
                return False, f"locked plank {p_idx} has invalid key_screw_index={key_idx}"
            if screws[key_idx]["plank_index"] == p_idx:
                return False, f"locked plank {p_idx} key_screw_index points to itself"

    return True, ""


def _point_in_plank(px: float, py: float, plank: dict) -> bool:
    """Inverse-rotate world point (px, py) into plank's local 220x60 frame."""
    dx = px - float(plank["x"])
    dy = py - float(plank["y"])
    rad = math.radians(float(plank.get("rot", 0.0)))
    cos_r = math.cos(rad)
    sin_r = math.sin(rad)
    lx = dx * cos_r + dy * sin_r
    ly = -dx * sin_r + dy * cos_r
    return abs(lx) <= PLANK_HALF_W and abs(ly) <= PLANK_HALF_H


def compile_level(level: dict) -> LevelModel:
    """Precompute geometric occlusion tables and bitmasks for fast simulation."""
    planks = level["planks"]
    screws = level["screws"]
    box_seq_raw = level["box_sequence"]
    box_shapes_raw = level.get("box_shapes")

    palette: List[str] = []
    color_to_id: Dict[str, int] = {}
    for c in box_seq_raw:
        if c not in color_to_id:
            color_to_id[c] = len(palette)
            palette.append(c)
    for s in screws:
        c = s["color"]
        if c not in color_to_id:
            color_to_id[c] = len(palette)
            palette.append(c)

    if box_shapes_raw is not None:
        box_shapes = tuple(SHAPE_TO_ID.get(str(sh), 0) for sh in box_shapes_raw)
    else:
        box_shapes = tuple(0 for _ in box_seq_raw)

    num_planks = len(planks)
    num_screws = len(screws)

    plank_screw_mask = [0] * num_planks
    screw_color: List[int] = []
    screw_shape: List[int] = []
    screw_plank: List[int] = []
    screw_layer: List[int] = []
    screw_x: List[float] = []
    screw_y: List[float] = []

    frozen_screws: List[Tuple[int, int]] = []
    frozen_pos = [-1] * num_screws
    plank_frozen_positions: List[List[int]] = [[] for _ in range(num_planks)]
    bomb_screws: List[Tuple[int, int]] = []
    screw_rope = [-1] * num_screws
    shutter_screws: List[Tuple[int, int]] = []
    screw_shutter_phase = [-1] * num_screws

    for i, s in enumerate(screws):
        p_idx = int(s["plank_index"])
        plank_screw_mask[p_idx] |= (1 << i)
        screw_color.append(color_to_id[s["color"]])
        raw_sh = s.get("shape", "circle")
        screw_shape.append(SHAPE_TO_ID.get(str(raw_sh) if raw_sh is not None else "circle", 0))
        screw_plank.append(p_idx)
        screw_layer.append(int(planks[p_idx]["layer"]))
        screw_x.append(float(s["x"]))
        screw_y.append(float(s["y"]))

        if s.get("frozen"):
            f_idx = len(frozen_screws)
            thaw = max(1, int(s.get("thaw_neighbors", 2)))
            frozen_screws.append((i, thaw))
            frozen_pos[i] = f_idx
            plank_frozen_positions[p_idx].append(f_idx)

        if s.get("bomb"):
            fuse = max(3, int(s.get("fuse", 5)))
            bomb_screws.append((i, fuse))

        if "rope" in s and s["rope"] is not None:
            partner = int(s["rope"])
            if not (0 <= partner < num_screws) or partner == i:
                raise ValueError(f"Invalid rope partner {partner} on screw {i}")
            screw_rope[i] = partner

        if s.get("shutter"):
            phase = int(s.get("shutter_phase", 0)) & 1
            shutter_screws.append((i, phase))
            screw_shutter_phase[i] = phase

    # Validate rope symmetry strictly.
    for i, partner in enumerate(screw_rope):
        if partner >= 0 and screw_rope[partner] != i:
            raise ValueError(f"Asymmetric rope link: screw {i} -> {partner}, but {partner} -> {screw_rope[partner]}")

    plank_key_screw = [-1] * num_planks
    for p_idx, p in enumerate(planks):
        if p.get("locked"):
            plank_key_screw[p_idx] = int(p["key_screw_index"])

    occluders: List[Tuple[int, ...]] = []
    plank_occluded_count = [0] * num_planks
    for i in range(num_screws):
        s_layer = screw_layer[i]
        sx, sy = screw_x[i], screw_y[i]
        occ: List[int] = []
        for p_idx, p in enumerate(planks):
            if int(p["layer"]) > s_layer and _point_in_plank(sx, sy, p):
                occ.append(p_idx)
                plank_occluded_count[p_idx] += 1
        occluders.append(tuple(occ))

    return LevelModel(
        level_id=int(level.get("level_id", 0)),
        num_screws=num_screws,
        num_planks=num_planks,
        colors=tuple(palette),
        color_to_id=color_to_id,
        box_sequence=tuple(color_to_id[c] for c in box_seq_raw),
        box_shapes=box_shapes,
        screw_color=tuple(screw_color),
        screw_shape=tuple(screw_shape),
        screw_plank=tuple(screw_plank),
        screw_layer=tuple(screw_layer),
        screw_x=tuple(screw_x),
        screw_y=tuple(screw_y),
        occluders=tuple(occluders),
        plank_screw_mask=tuple(plank_screw_mask),
        frozen_screws=tuple(frozen_screws),
        frozen_pos=tuple(frozen_pos),
        plank_frozen_positions=tuple(tuple(v) for v in plank_frozen_positions),
        plank_key_screw=tuple(plank_key_screw),
        bomb_screws=tuple(bomb_screws),
        screw_rope=tuple(screw_rope),
        shutter_screws=tuple(shutter_screws),
        screw_shutter_phase=tuple(screw_shutter_phase),
        plank_occluded_count=tuple(plank_occluded_count),
    )


def _init_boxes(model: LevelModel) -> Tuple[Tuple[Tuple[int, int, int], ...], int]:
    boxes: List[Tuple[int, int, int]] = []
    q_idx = 0
    while len(boxes) < ACTIVE_BOX_SLOTS and q_idx < len(model.box_sequence):
        boxes.append((model.box_sequence[q_idx], model.box_shapes[q_idx], 0))
        q_idx += 1
    boxes.sort()
    return tuple(boxes), q_idx


def _get_clickable_screws(
    model: LevelModel,
    pinned_mask: int,
    thaw_state: Tuple[int, ...],
    removal_count: int,
) -> List[int]:
    """Return all currently clickable screw indices under exact runtime rules."""
    clickable: List[int] = []
    plank_masks = model.plank_screw_mask
    key_screws = model.plank_key_screw
    occluders = model.occluders
    frozen_pos = model.frozen_pos
    shutter_phase = model.screw_shutter_phase

    for i in range(model.num_screws):
        if not (pinned_mask & (1 << i)):
            continue
        f_pos = frozen_pos[i]
        if f_pos >= 0 and thaw_state[f_pos] > 0:
            continue
        p_idx = model.screw_plank[i]
        key_idx = key_screws[p_idx]
        if key_idx >= 0 and (pinned_mask & (1 << key_idx)):
            continue
        s_phase = shutter_phase[i]
        if s_phase >= 0 and ((removal_count + s_phase) % 2) != 0:
            continue
        # Geometrically occluded if any higher-layer covering plank still has >=1 pinned screw.
        blocked = False
        for occ_p in occluders[i]:
            if pinned_mask & plank_masks[occ_p]:
                blocked = True
                break
        if not blocked:
            clickable.append(i)
    return clickable


def _route_single_screw(
    model: LevelModel,
    s_color: int,
    s_shape: int,
    box_list: List[Tuple[int, int, int]],
    q_idx: int,
    temp_list: List[Tuple[int, int]],
) -> Optional[Tuple[int, int]]:
    """Route one screw (color, shape) into active boxes or temp slots, then run box-replace & auto-collect.

    Mutates box_list and temp_list in place. Returns (new_q_idx, peak_temp_this_screw) or None on overflow.
    """
    best_box = -1
    best_cnt = -1
    for bi, (bc, bs, cnt) in enumerate(box_list):
        if bc == s_color and bs == s_shape and cnt < BOX_CAPACITY and cnt > best_cnt:
            best_box = bi
            best_cnt = cnt

    if best_box >= 0:
        bc, bs, cnt = box_list[best_box]
        box_list[best_box] = (bc, bs, cnt + 1)
    else:
        if len(temp_list) >= MAX_TEMP_SLOTS:
            return None
        temp_list.append((s_color, s_shape))

    peak_step = len(temp_list)

    # Box replacement + auto-collect loop until fixed point.
    while True:
        changed = False
        for bi in range(len(box_list) - 1, -1, -1):
            if box_list[bi][2] >= BOX_CAPACITY:
                if q_idx < len(model.box_sequence):
                    box_list[bi] = (model.box_sequence[q_idx], model.box_shapes[q_idx], 0)
                    q_idx += 1
                else:
                    box_list.pop(bi)
                changed = True

        if temp_list and box_list:
            for ti in range(len(temp_list)):
                tc, ts = temp_list[ti]
                target_bi = -1
                target_cnt = -1
                for bi, (bc, bs, cnt) in enumerate(box_list):
                    if bc == tc and bs == ts and cnt < BOX_CAPACITY and cnt > target_cnt:
                        target_bi = bi
                        target_cnt = cnt
                if target_bi >= 0:
                    bc, bs, cnt = box_list[target_bi]
                    box_list[target_bi] = (bc, bs, cnt + 1)
                    temp_list.pop(ti)
                    changed = True
                    break

        if not changed:
            break

    return q_idx, peak_step


def _step_state(
    model: LevelModel,
    pinned_mask: int,
    thaw_state: Tuple[int, ...],
    boxes: Tuple[Tuple[int, int, int], ...],
    q_idx: int,
    temp_slots: Tuple[Tuple[int, int], ...],
    removal_count: int,
    screw_idx: int,
) -> Optional[Tuple[int, Tuple[int, ...], Tuple[Tuple[int, int, int], ...], int, Tuple[Tuple[int, int], ...], int, int]]:
    """Apply clicking screw_idx (and its rope partner, if any, in the same action).

    Returns (new_pinned, new_thaw, new_boxes, new_q_idx, new_temp, new_removals, peak_temp_step)
    or None if the move causes a failure (bomb exploded or temp slots overflow).
    """
    partner_idx = model.screw_rope[screw_idx]
    removed: List[int] = [screw_idx]
    if partner_idx >= 0 and (pinned_mask & (1 << partner_idx)):
        removed.append(partner_idx)

    new_pinned = pinned_mask
    for r_idx in removed:
        new_pinned &= ~(1 << r_idx)

    new_removals = removal_count + len(removed)

    # 1. Thaw frozen screws on each removed screw's plank (excluding both removed screws).
    thaw_list: Optional[List[int]] = None
    for r_idx in removed:
        p_idx = model.screw_plank[r_idx]
        f_positions = model.plank_frozen_positions[p_idx]
        if f_positions:
            if thaw_list is None:
                thaw_list = list(thaw_state)
            for f_pos in f_positions:
                f_screw = model.frozen_screws[f_pos][0]
                if (new_pinned & (1 << f_screw)) and thaw_list[f_pos] > 0:
                    thaw_list[f_pos] -= 1
    new_thaw = tuple(thaw_list) if thaw_list is not None else thaw_state

    # 2. Unlock is automatic: a plank's lock checks whether key_screw_index is still in new_pinned.

    # 3. Bomb check: any still-pinned bomb screw with new_removals >= fuse explodes.
    for b_idx, fuse in model.bomb_screws:
        if (new_pinned & (1 << b_idx)) and new_removals >= fuse:
            return None

    # 4. Route each removed screw sequentially (matches runtime order).
    box_list = list(boxes)
    temp_list = list(temp_slots)
    peak_step = len(temp_list)

    for r_idx in removed:
        routed = _route_single_screw(
            model,
            model.screw_color[r_idx],
            model.screw_shape[r_idx],
            box_list,
            q_idx,
            temp_list,
        )
        if routed is None:
            return None
        q_idx, step_peak = routed
        if step_peak > peak_step:
            peak_step = step_peak

    box_list.sort()
    temp_list.sort()
    return (
        new_pinned,
        new_thaw,
        tuple(box_list),
        q_idx,
        tuple(temp_list),
        new_removals,
        peak_step,
    )


def solve_level(
    level: dict,
    max_states: int = 200_000,
    time_limit: float = 2.0,
) -> SolveResult:
    """Prove solvability using heuristic DFS with exact state memoization (5 temp slots max)."""
    t0 = time.perf_counter()
    model = compile_level(level)

    init_pinned = (1 << model.num_screws) - 1
    init_thaw = tuple(thaw for _, thaw in model.frozen_screws)
    init_boxes, init_q = _init_boxes(model)
    init_temp: Tuple[Tuple[int, int], ...] = ()

    visited = set()
    states_visited = 0
    deadline = t0 + time_limit

    box_seq = model.box_sequence
    box_shapes = model.box_shapes
    seq_len = len(box_seq)

    def next_pair_dist(color_id: int, shape_id: int, q_idx: int) -> int:
        for k in range(q_idx, seq_len):
            if box_seq[k] == color_id and box_shapes[k] == shape_id:
                return k - q_idx
        return seq_len + 1

    is_key_screw = [False] * model.num_screws
    for k_idx in model.plank_key_screw:
        if k_idx >= 0:
            is_key_screw[k_idx] = True

    bomb_fuse_by_screw = {b_idx: fuse for b_idx, fuse in model.bomb_screws}

    def dfs(
        pinned_mask: int,
        thaw_state: Tuple[int, ...],
        boxes: Tuple[Tuple[int, int, int], ...],
        q_idx: int,
        temp_slots: Tuple[Tuple[int, int], ...],
        removal_count: int,
        peak_so_far: int,
    ) -> Optional[Tuple[int, List[int]]]:
        nonlocal states_visited

        if pinned_mask == 0 and not temp_slots:
            return peak_so_far, []

        if states_visited >= max_states or time.perf_counter() > deadline:
            return None

        # removal_count == num_screws - popcount(pinned_mask), so pinned_mask uniquely determines it.
        state_key = (pinned_mask, thaw_state, boxes, q_idx, temp_slots)
        if state_key in visited:
            return None
        visited.add(state_key)
        states_visited += 1

        clickable = _get_clickable_screws(model, pinned_mask, thaw_state, removal_count)
        if not clickable:
            return None

        # Bomb urgency pruning (rope-aware):
        # Any pinned bomb with fuse <= removal_count + 1 MUST be removed on this step.
        urgent_bombs = [
            b_idx for b_idx, fuse in model.bomb_screws
            if (pinned_mask & (1 << b_idx)) and (removal_count + 1 >= fuse)
        ]
        if len(urgent_bombs) > 2:
            return None
        if len(urgent_bombs) == 2:
            if model.screw_rope[urgent_bombs[0]] != urgent_bombs[1]:
                return None
            clickable = [s for s in clickable if s in urgent_bombs]
            if not clickable:
                return None
        elif len(urgent_bombs) == 1:
            b = urgent_bombs[0]
            allowed = {b}
            if model.screw_rope[b] >= 0:
                allowed.add(model.screw_rope[b])
            clickable = [s for s in clickable if s in allowed]
            if not clickable:
                return None

        # Heuristic move ordering: higher score tried first.
        active_pair_max_cnt: Dict[Tuple[int, int], int] = {}
        for bc, bs, cnt in boxes:
            pair = (bc, bs)
            if cnt < BOX_CAPACITY and cnt > active_pair_max_cnt.get(pair, -1):
                active_pair_max_cnt[pair] = cnt

        scored_moves: List[Tuple[int, int]] = []
        for s_idx in clickable:
            c = model.screw_color[s_idx]
            sh = model.screw_shape[s_idx]
            pair = (c, sh)
            score = 0
            if pair in active_pair_max_cnt:
                score += 1000 + active_pair_max_cnt[pair] * 120
            else:
                dist = next_pair_dist(c, sh, q_idx)
                score += max(0, 200 - dist * 20)

            partner = model.screw_rope[s_idx]
            if partner >= 0 and (pinned_mask & (1 << partner)):
                p_pair = (model.screw_color[partner], model.screw_shape[partner])
                if p_pair in active_pair_max_cnt:
                    score += 400
                else:
                    score -= 120

            if s_idx in bomb_fuse_by_screw:
                slack = bomb_fuse_by_screw[s_idx] - removal_count
                score += max(0, 600 - slack * 60)
            if is_key_screw[s_idx]:
                score += 180
            p_idx = model.screw_plank[s_idx]
            if model.plank_frozen_positions[p_idx]:
                score += 60
            score += model.plank_occluded_count[p_idx] * 12
            scored_moves.append((score, s_idx))

        scored_moves.sort(reverse=True)

        for _, s_idx in scored_moves:
            nxt = _step_state(
                model,
                pinned_mask,
                thaw_state,
                boxes,
                q_idx,
                temp_slots,
                removal_count,
                s_idx,
            )
            if nxt is None:
                continue
            n_pin, n_thaw, n_boxes, n_q, n_temp, n_rem, step_peak = nxt
            res = dfs(
                n_pin,
                n_thaw,
                n_boxes,
                n_q,
                n_temp,
                n_rem,
                max(peak_so_far, step_peak),
            )
            if res is not None:
                final_peak, path = res
                path.append(s_idx)
                return final_peak, path

        return None

    old_limit = sys.getrecursionlimit()
    if old_limit < model.num_screws + 200:
        sys.setrecursionlimit(model.num_screws + 200)
    try:
        res = dfs(init_pinned, init_thaw, init_boxes, init_q, init_temp, 0, 0)
    finally:
        if sys.getrecursionlimit() != old_limit:
            sys.setrecursionlimit(old_limit)

    elapsed = time.perf_counter() - t0
    if res is None:
        return SolveResult(False, 0, states_visited, elapsed, [])
    peak_temp, rev_path = res
    rev_path.reverse()
    return SolveResult(True, peak_temp, states_visited, elapsed, rev_path)


def greedy_play(level: dict, seed: int) -> Tuple[bool, int]:
    """Simulate a naive greedy player (random clickable screw, no planning).

    Returns (win: bool, peak_slots: int).
    """
    model = compile_level(level)
    rng = random.Random(seed)

    pinned_mask = (1 << model.num_screws) - 1
    thaw_state = tuple(thaw for _, thaw in model.frozen_screws)
    boxes, q_idx = _init_boxes(model)
    temp_slots: Tuple[Tuple[int, int], ...] = ()
    removal_count = 0
    peak_slots = 0

    while pinned_mask != 0:
        clickable = _get_clickable_screws(model, pinned_mask, thaw_state, removal_count)
        if not clickable:
            return False, peak_slots

        if seed == 0:
            clickable.sort(key=lambda idx: (-model.screw_layer[idx], model.screw_y[idx], model.screw_x[idx]))
            pick = clickable[0]
        else:
            pick = rng.choice(clickable)

        nxt = _step_state(
            model,
            pinned_mask,
            thaw_state,
            boxes,
            q_idx,
            temp_slots,
            removal_count,
            pick,
        )
        if nxt is None:
            return False, max(peak_slots, len(temp_slots))

        pinned_mask, thaw_state, boxes, q_idx, temp_slots, removal_count, step_peak = nxt
        if step_peak > peak_slots:
            peak_slots = step_peak

    won = (pinned_mask == 0 and len(temp_slots) == 0)
    return won, peak_slots


def evaluate_anti_greedy(
    level: dict,
    sol_peak_temp: int,
    num_trials: int = 20,
    base_seed: int = 1000,
) -> Tuple[bool, float, float, int]:
    """Run N greedy playouts and decide whether the level passes the anti-greedy filter.

    Returns (passed, win_rate, avg_peak, max_peak).
    """
    level_id = int(level.get("level_id", 1))
    wins = 0
    peaks: List[int] = []
    for i in range(num_trials):
        seed = 0 if i == 0 else (base_seed + level_id * 97 + i)
        w, p = greedy_play(level, seed)
        if w:
            wins += 1
        peaks.append(p)

    win_rate = wins / max(1, num_trials)
    avg_peak = sum(peaks) / max(1, len(peaks))
    max_peak = max(peaks) if peaks else 0

    if win_rate >= 0.75 and max_peak <= 1:
        return False, win_rate, avg_peak, max_peak

    if level_id <= 2:
        ok = sol_peak_temp >= 1 and max_peak >= 1
        return ok, win_rate, avg_peak, max_peak

    if level_id <= 10:
        ok = (sol_peak_temp >= 3) and (win_rate <= 0.80 or avg_peak >= 2.5)
        return ok, win_rate, avg_peak, max_peak

    ok = (sol_peak_temp >= 3) and (win_rate <= 0.70 or avg_peak >= 3.0)
    return ok, win_rate, avg_peak, max_peak


def validate_level(
    level: dict,
    max_states: int = 200_000,
    time_limit: float = 2.0,
    greedy_trials: int = 20,
) -> ValidationReport:
    """Run schema check, solvability solver, and anti-greedy filter on a level dict."""
    level_id = int(level.get("level_id", 0))
    schema_ok, schema_err = check_schema(level)
    if not schema_ok:
        return ValidationReport(
            level_id=level_id,
            schema_ok=False,
            schema_error=schema_err,
            solvable=False,
            sol_peak_temp=0,
            states_visited=0,
            greedy_win_rate=0.0,
            greedy_avg_peak=0.0,
            greedy_max_peak=0,
            anti_greedy_ok=False,
            passed=False,
        )

    sol = solve_level(level, max_states=max_states, time_limit=time_limit)
    if not sol.solvable:
        return ValidationReport(
            level_id=level_id,
            schema_ok=True,
            schema_error="",
            solvable=False,
            sol_peak_temp=0,
            states_visited=sol.states_visited,
            greedy_win_rate=0.0,
            greedy_avg_peak=0.0,
            greedy_max_peak=0,
            anti_greedy_ok=False,
            passed=False,
        )

    ag_ok, win_rate, avg_peak, max_peak = evaluate_anti_greedy(
        level,
        sol_peak_temp=sol.peak_temp,
        num_trials=greedy_trials,
    )
    return ValidationReport(
        level_id=level_id,
        schema_ok=True,
        schema_error="",
        solvable=True,
        sol_peak_temp=sol.peak_temp,
        states_visited=sol.states_visited,
        greedy_win_rate=win_rate,
        greedy_avg_peak=avg_peak,
        greedy_max_peak=max_peak,
        anti_greedy_ok=ag_ok,
        passed=sol.solvable and ag_ok,
    )


def main(argv: Sequence[str] = ()) -> int:
    args = list(argv) if argv else sys.argv[1:]
    if args:
        levels_dir = args[0]
    else:
        levels_dir = os.path.join(
            os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
            "games",
            "screw_puzzle",
            "levels",
        )

    pattern = os.path.join(levels_dir, "level_*.json")
    files = sorted(glob.glob(pattern))
    if not files:
        print(f"No level JSON files found in: {levels_dir}")
        return 1

    header = (
        f"{'Lvl':>4} | {'Screws':>6} | {'Planks':>6} | {'Colors':>6} | "
        f"{'Solve':>5} | {'SolPeak':>7} | {'GWin%':>6} | {'GPeak':>5} | {'Result':<16}"
    )
    print(header)
    print("-" * len(header))

    total = 0
    passed_count = 0
    solvable_count = 0
    for path in files:
        with open(path, "r", encoding="utf-8") as f:
            level = json.load(f)
        rep = validate_level(level)
        total += 1
        if rep.solvable:
            solvable_count += 1
        if rep.passed:
            passed_count += 1

        num_screws = len(level.get("screws", []))
        num_planks = len(level.get("planks", []))
        num_colors = len({s["color"] for s in level.get("screws", [])})
        if not rep.schema_ok:
            status = "FAIL(schema)"
        elif not rep.solvable:
            status = "FAIL(unsolvable)"
        elif not rep.anti_greedy_ok:
            status = "FAIL(too_greedy)"
        else:
            status = "PASS"

        print(
            f"{rep.level_id:>4} | {num_screws:>6} | {num_planks:>6} | {num_colors:>6} | "
            f"{'YES' if rep.solvable else 'NO':>5} | {rep.sol_peak_temp:>7} | "
            f"{rep.greedy_win_rate * 100:>5.1f}% | {rep.greedy_avg_peak:>5.2f} | {status:<16}"
        )

    print("-" * len(header))
    print(
        f"Summary: {passed_count}/{total} PASS | "
        f"{solvable_count}/{total} solvable | "
        f"{total - passed_count} failed"
    )
    return 0 if passed_count == total else 2


if __name__ == "__main__":
    raise SystemExit(main())
