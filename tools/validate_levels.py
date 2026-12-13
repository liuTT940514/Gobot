# tools/validate_levels.py
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Standalone solver and anti-greedy validator for Screw Jam level JSONs.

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


@dataclass
class LevelModel:
    """Precomputed, solver-friendly representation of a Screw Jam level."""

    level_id: int
    num_screws: int
    num_planks: int
    colors: Tuple[str, ...]
    color_to_id: Dict[str, int]
    box_sequence: Tuple[int, ...]
    screw_color: Tuple[int, ...]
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
    num_planks = len(planks)
    num_screws = len(screws)

    if num_screws == 0 or num_screws % BOX_CAPACITY != 0:
        return False, f"total screws ({num_screws}) must be a positive multiple of {BOX_CAPACITY}"

    if len(box_seq) != num_screws // BOX_CAPACITY:
        return False, f"len(box_sequence)={len(box_seq)} != {num_screws // BOX_CAPACITY}"

    screw_counts: Dict[str, int] = {}
    for idx, s in enumerate(screws):
        p_idx = s.get("plank_index")
        if not isinstance(p_idx, int) or not (0 <= p_idx < num_planks):
            return False, f"screw {idx} has invalid plank_index={p_idx}"
        c = s.get("color")
        if not isinstance(c, str) or not c:
            return False, f"screw {idx} has invalid color={c}"
        screw_counts[c] = screw_counts.get(c, 0) + 1
        if s.get("frozen") and int(s.get("thaw_neighbors", 0)) < 1:
            return False, f"frozen screw {idx} has thaw_neighbors < 1"
        if s.get("bomb") and int(s.get("fuse", 0)) < 3:
            return False, f"bomb screw {idx} has fuse < 3"

    box_counts: Dict[str, int] = {}
    for c in box_seq:
        box_counts[c] = box_counts.get(c, 0) + BOX_CAPACITY

    for c, cnt in screw_counts.items():
        if cnt % BOX_CAPACITY != 0:
            return False, f"color '{c}' count ({cnt}) is not a multiple of {BOX_CAPACITY}"
    if screw_counts != box_counts:
        return False, f"screw color counts {screw_counts} != box_sequence counts {box_counts}"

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

    num_planks = len(planks)
    num_screws = len(screws)

    plank_screw_mask = [0] * num_planks
    screw_color: List[int] = []
    screw_plank: List[int] = []
    screw_layer: List[int] = []
    screw_x: List[float] = []
    screw_y: List[float] = []

    frozen_screws: List[Tuple[int, int]] = []
    frozen_pos = [-1] * num_screws
    plank_frozen_positions: List[List[int]] = [[] for _ in range(num_planks)]
    bomb_screws: List[Tuple[int, int]] = []

    for i, s in enumerate(screws):
        p_idx = int(s["plank_index"])
        plank_screw_mask[p_idx] |= (1 << i)
        screw_color.append(color_to_id[s["color"]])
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
        screw_color=tuple(screw_color),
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
        plank_occluded_count=tuple(plank_occluded_count),
    )


def _init_boxes(model: LevelModel) -> Tuple[Tuple[Tuple[int, int], ...], int]:
    boxes: List[Tuple[int, int]] = []
    q_idx = 0
    while len(boxes) < ACTIVE_BOX_SLOTS and q_idx < len(model.box_sequence):
        boxes.append((model.box_sequence[q_idx], 0))
        q_idx += 1
    boxes.sort()
    return tuple(boxes), q_idx


def _get_clickable_screws(
    model: LevelModel,
    pinned_mask: int,
    thaw_state: Tuple[int, ...],
) -> List[int]:
    """Return all currently clickable screw indices under exact runtime rules."""
    clickable: List[int] = []
    plank_masks = model.plank_screw_mask
    key_screws = model.plank_key_screw
    occluders = model.occluders
    frozen_pos = model.frozen_pos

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
        # Geometrically occluded if any higher-layer covering plank still has >=1 pinned screw.
        blocked = False
        for occ_p in occluders[i]:
            if pinned_mask & plank_masks[occ_p]:
                blocked = True
                break
        if not blocked:
            clickable.append(i)
    return clickable


def _step_state(
    model: LevelModel,
    pinned_mask: int,
    thaw_state: Tuple[int, ...],
    boxes: Tuple[Tuple[int, int], ...],
    q_idx: int,
    temp_slots: Tuple[int, ...],
    removal_count: int,
    screw_idx: int,
) -> Optional[Tuple[int, Tuple[int, ...], Tuple[Tuple[int, int], ...], int, Tuple[int, ...], int, int]]:
    """Apply clicking screw_idx.

    Returns (new_pinned, new_thaw, new_boxes, new_q_idx, new_temp, new_removals, peak_temp_step)
    or None if the move causes a failure (bomb exploded or temp slots overflow).
    """
    new_pinned = pinned_mask & ~(1 << screw_idx)
    new_removals = removal_count + 1

    # 1. Thaw frozen screws on the same plank.
    p_idx = model.screw_plank[screw_idx]
    f_positions = model.plank_frozen_positions[p_idx]
    if f_positions:
        thaw_list = list(thaw_state)
        for f_pos in f_positions:
            f_screw = model.frozen_screws[f_pos][0]
            if (new_pinned & (1 << f_screw)) and thaw_list[f_pos] > 0:
                thaw_list[f_pos] -= 1
        new_thaw = tuple(thaw_list)
    else:
        new_thaw = thaw_state

    # 2. Unlock is automatic: a plank's lock checks whether key_screw_index is still in new_pinned.

    # 3. Bomb check: any still-pinned bomb screw with removal_count >= fuse explodes.
    for b_idx, fuse in model.bomb_screws:
        if (new_pinned & (1 << b_idx)) and new_removals >= fuse:
            return None

    # 4. Route the clicked screw to an active box or temp slot.
    s_color = model.screw_color[screw_idx]
    box_list = list(boxes)
    temp_list = list(temp_slots)

    best_box = -1
    best_cnt = -1
    for bi, (bc, cnt) in enumerate(box_list):
        if bc == s_color and cnt < BOX_CAPACITY and cnt > best_cnt:
            best_box = bi
            best_cnt = cnt

    if best_box >= 0:
        bc, cnt = box_list[best_box]
        box_list[best_box] = (bc, cnt + 1)
    else:
        if len(temp_list) >= MAX_TEMP_SLOTS:
            return None
        temp_list.append(s_color)

    peak_step = len(temp_list)

    # 5. Box replacement + auto-collect loop until fixed point.
    while True:
        changed = False
        # Replace any completed boxes (count == 3).
        for bi in range(len(box_list) - 1, -1, -1):
            if box_list[bi][1] >= BOX_CAPACITY:
                if q_idx < len(model.box_sequence):
                    box_list[bi] = (model.box_sequence[q_idx], 0)
                    q_idx += 1
                else:
                    box_list.pop(bi)
                changed = True

        # Auto-collect matching screws from temp slots into active boxes.
        if temp_list and box_list:
            # Prefer filling the matching box with highest current count.
            for ti in range(len(temp_list)):
                tc = temp_list[ti]
                target_bi = -1
                target_cnt = -1
                for bi, (bc, cnt) in enumerate(box_list):
                    if bc == tc and cnt < BOX_CAPACITY and cnt > target_cnt:
                        target_bi = bi
                        target_cnt = cnt
                if target_bi >= 0:
                    bc, cnt = box_list[target_bi]
                    box_list[target_bi] = (bc, cnt + 1)
                    temp_list.pop(ti)
                    changed = True
                    break

        if not changed:
            break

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
    init_temp: Tuple[int, ...] = ()

    visited = set()
    states_visited = 0
    deadline = t0 + time_limit

    # Precompute next-appearance lookup for heuristic move ordering.
    box_seq = model.box_sequence
    seq_len = len(box_seq)

    def next_color_dist(color_id: int, q_idx: int) -> int:
        for k in range(q_idx, seq_len):
            if box_seq[k] == color_id:
                return k - q_idx
        return seq_len + 1

    # Map screw_idx -> True if it is a key screw for any locked plank.
    is_key_screw = [False] * model.num_screws
    for k_idx in model.plank_key_screw:
        if k_idx >= 0:
            is_key_screw[k_idx] = True

    bomb_fuse_by_screw = {b_idx: fuse for b_idx, fuse in model.bomb_screws}

    def dfs(
        pinned_mask: int,
        thaw_state: Tuple[int, ...],
        boxes: Tuple[Tuple[int, int], ...],
        q_idx: int,
        temp_slots: Tuple[int, ...],
        removal_count: int,
        peak_so_far: int,
    ) -> Optional[Tuple[int, List[int]]]:
        nonlocal states_visited

        if pinned_mask == 0 and not temp_slots:
            return peak_so_far, []

        if states_visited >= max_states or time.perf_counter() > deadline:
            return None

        state_key = (pinned_mask, thaw_state, boxes, q_idx, temp_slots)
        if state_key in visited:
            return None
        visited.add(state_key)
        states_visited += 1

        clickable = _get_clickable_screws(model, pinned_mask, thaw_state)
        if not clickable:
            return None

        # Quick bomb urgency check: if any pinned bomb has fuse == removal_count + 1,
        # we MUST click it right now (if multiple, impossible).
        urgent_bombs = [
            b_idx for b_idx, fuse in model.bomb_screws
            if (pinned_mask & (1 << b_idx)) and (removal_count + 1 >= fuse)
        ]
        if len(urgent_bombs) > 1:
            return None
        if len(urgent_bombs) == 1:
            if urgent_bombs[0] not in clickable:
                return None
            clickable = urgent_bombs

        # Heuristic move ordering: higher score tried first.
        active_color_max_cnt: Dict[int, int] = {}
        for bc, cnt in boxes:
            if cnt < BOX_CAPACITY and cnt > active_color_max_cnt.get(bc, -1):
                active_color_max_cnt[bc] = cnt

        scored_moves: List[Tuple[int, int]] = []
        for s_idx in clickable:
            c = model.screw_color[s_idx]
            score = 0
            if c in active_color_max_cnt:
                # Direct box match: strongly preferred, especially completing a box (cnt==2).
                score += 1000 + active_color_max_cnt[c] * 120
            else:
                # Going to temp slot: prefer colors needed soonest in box_sequence.
                dist = next_color_dist(c, q_idx)
                score += max(0, 200 - dist * 20)

            if s_idx in bomb_fuse_by_screw:
                slack = bomb_fuse_by_screw[s_idx] - removal_count
                score += max(0, 600 - slack * 60)
            if is_key_screw[s_idx]:
                score += 180
            p_idx = model.screw_plank[s_idx]
            if model.plank_frozen_positions[p_idx]:
                score += 60
            # Prefer clearing planks that occlude other screws.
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

    # Allow deep recursion for up to ~80 screws.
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
    temp_slots: Tuple[int, ...] = ()
    removal_count = 0
    peak_slots = 0

    while pinned_mask != 0:
        clickable = _get_clickable_screws(model, pinned_mask, thaw_state)
        if not clickable:
            return False, peak_slots

        # Pure naive player: pick a random available screw (or top-left on seed == 0).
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
            # If failure was due to temp slot overflow, peak reached MAX_TEMP_SLOTS.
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
        # seed 0 tests top-left naive clicking; 1..N-1 test random naive clicking.
        seed = 0 if i == 0 else (base_seed + level_id * 97 + i)
        w, p = greedy_play(level, seed)
        if w:
            wins += 1
        peaks.append(p)

    win_rate = wins / max(1, num_trials)
    avg_peak = sum(peaks) / max(1, len(peaks))
    max_peak = max(peaks) if peaks else 0

    # Hard rejection rule: greedy wins easily AND peak temp-slot usage <= 1.
    if win_rate >= 0.75 and max_peak <= 1:
        return False, win_rate, avg_peak, max_peak

    if level_id <= 2:
        # Tutorial levels: must force at least 1 temp-slot use on the solution path.
        ok = sol_peak_temp >= 1 and max_peak >= 1
        return ok, win_rate, avg_peak, max_peak

    if level_id <= 10:
        # Ramp levels: solution peak temp pressure must reach 3-4+, and not trivial.
        ok = (sol_peak_temp >= 3) and (win_rate <= 0.80 or avg_peak >= 2.5)
        return ok, win_rate, avg_peak, max_peak

    # Levels 11-100: target solution peak 3-5, greedy frequently fails or hits >= 3 slots.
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
            status = f"FAIL(schema)"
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
