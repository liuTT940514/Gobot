# games/screw_puzzle/scripts/screw_jam_manager.gd
extends Node2D
class_name ScrewJamManager
## Screw Jam 核心调度器：顶部工具箱队列 + 底部临时孔位 + 自动归集 + 障碍物联动（冰冻/锁板/炸弹/绳索/百叶窗）+ 道具与广告钩子。

signal level_completed
signal level_failed(reason: String)
signal toolbox_updated
signal temp_slots_updated
signal hammer_mode_changed(active: bool)

var active_toolboxes: Array[Dictionary] = []
var upcoming_box_colors: Array[String] = []
var upcoming_box_shapes: Array[String] = []
var temp_slots: Array[Node2D] = []
var temp_slot_screws: Array = []

var max_active_boxes: int = 2
var max_unlocked_slots: int = 5
var total_screws_in_level: int = 0
var packed_screws_count: int = 0
var boxes_packed_count: int = 0
var removal_count: int = 0
var is_game_over: bool = false
var hammer_mode: bool = false
var last_fail_reason: String = ""  ## 供 EGO 恢复时判断是否为炸弹失败

var _level_token: int = 0
var _flying_to_box_count: int = 0
var _is_auto_collecting: bool = false
var _cleared_color_credit: Dictionary = {}

@export var temp_slots_container_path: NodePath
@export var toolbox_a_path: NodePath
@export var toolbox_b_path: NodePath
@export var toolbox_c_path: NodePath
@export var toolbox_d_path: NodePath

var toolbox_nodes: Array[CanvasItem] = []

func _ready() -> void:
	_init_slots()

func _init_slots() -> void:
	temp_slots.clear()
	temp_slot_screws.clear()
	# NodePath 引用兜底：若 .tscn 里的 export 未生效，用固定相对路径。
	if temp_slots_container_path.is_empty():
		temp_slots_container_path = NodePath("/root/MainGame/TempSlotsContainer")
	if toolbox_a_path.is_empty():
		toolbox_a_path = NodePath("/root/MainGame/UILayer/HUD/TopBar/BoxA")
	if toolbox_b_path.is_empty():
		toolbox_b_path = NodePath("/root/MainGame/UILayer/HUD/TopBar/BoxB")
	if toolbox_c_path.is_empty():
		toolbox_c_path = NodePath("/root/MainGame/UILayer/HUD/TopBar/BoxC")
	if toolbox_d_path.is_empty():
		toolbox_d_path = NodePath("/root/MainGame/UILayer/HUD/TopBar/BoxD")

	var container := get_node_or_null(temp_slots_container_path)
	if container:
		for child in container.get_children():
			if child is Node2D:
				temp_slots.append(child)
				temp_slot_screws.append(null)
	toolbox_nodes.clear()
	for path in [toolbox_a_path, toolbox_b_path, toolbox_c_path, toolbox_d_path]:
		var node := get_node_or_null(path)
		if node is CanvasItem:
			toolbox_nodes.append(node)
	# 场景里孔位多于 5 个时，默认只解锁 5 个
	max_unlocked_slots = mini(GameConfig.DEFAULT_TEMP_SLOTS, temp_slots.size())
	_refresh_slot_visuals()

func setup_level(box_color_sequence: Array[String], total_screws: int, box_shape_sequence: Array[String] = []) -> void:
	_level_token += 1
	_flying_to_box_count = 0
	_is_auto_collecting = false
	_cleared_color_credit.clear()
	is_game_over = false
	last_fail_reason = ""
	hammer_mode = false
	hammer_mode_changed.emit(false)
	total_screws_in_level = total_screws
	packed_screws_count = 0
	boxes_packed_count = 0
	removal_count = 0
	max_active_boxes = 2
	upcoming_box_colors = box_color_sequence.duplicate()
	upcoming_box_shapes.clear()
	for i in range(upcoming_box_colors.size()):
		if i < box_shape_sequence.size():
			upcoming_box_shapes.append(GameConfig.normalize_shape(box_shape_sequence[i]))
		else:
			upcoming_box_shapes.append("circle")
	active_toolboxes.clear()
	for _i in range(max_active_boxes):
		active_toolboxes.append(_make_box("none"))
	_fill_empty_boxes()
	temp_slot_screws.clear()
	for _i in range(temp_slots.size()):
		temp_slot_screws.append(null)
	max_unlocked_slots = mini(GameConfig.DEFAULT_TEMP_SLOTS, temp_slots.size())
	_refresh_slot_visuals()
	_refresh_all_shutters()
	toolbox_updated.emit()
	temp_slots_updated.emit()

func _make_box(color: String, shape: String = "circle") -> Dictionary:
	return {
		"color": color,
		"shape": GameConfig.normalize_shape(shape),
		"count": 0,
		"reserved": 0,
		"capacity": GameConfig.BOX_CAPACITY,
		"replacing": false
	}

func _pop_next_box() -> Dictionary:
	var next_color: String = upcoming_box_colors.pop_front()
	var next_shape: String = upcoming_box_shapes.pop_front() if upcoming_box_shapes.size() > 0 else "circle"
	return _make_box(next_color, next_shape)

func _apply_color_credit_to_box(box: Dictionary) -> void:
	var color: String = str(box["color"])
	if color == "none":
		return
	var shape: String = GameConfig.normalize_shape(box.get("shape", "circle"))
	var credit_key := GameConfig.color_shape_key(color, shape)
	var available_credit := int(_cleared_color_credit.get(credit_key, 0))
	if available_credit <= 0:
		return
	var capacity := int(box["capacity"])
	var current_count := int(box["count"])
	var needed := maxi(0, capacity - current_count)
	var applied := mini(available_credit, needed)
	if applied > 0:
		box["count"] = current_count + applied
		box["reserved"] = int(box["reserved"]) + applied
		var remaining := available_credit - applied
		if remaining > 0:
			_cleared_color_credit[credit_key] = remaining
		else:
			_cleared_color_credit.erase(credit_key)

func _fill_empty_boxes() -> void:
	for i in range(active_toolboxes.size()):
		while active_toolboxes[i]["color"] == "none" and upcoming_box_colors.size() > 0:
			var new_box := _pop_next_box()
			_apply_color_credit_to_box(new_box)
			active_toolboxes[i] = new_box
			if int(new_box["count"]) >= int(new_box["capacity"]):
				boxes_packed_count += 1
				active_toolboxes[i] = _make_box("none")
			else:
				break
	toolbox_updated.emit()

func _get_toolbox_center(box_idx: int) -> Vector2:
	if box_idx >= 0 and box_idx < toolbox_nodes.size():
		var node := toolbox_nodes[box_idx]
		if is_instance_valid(node):
			if node is Control:
				return node.global_position + node.size * 0.5
			var rect := node.get_node_or_null("ColorRect") as Control
			if rect != null and is_instance_valid(rect):
				return rect.global_position + rect.size * 0.5
			return node.global_position + Vector2(80.0, 55.0)
	return Vector2(360, 120)

## 解锁额外工具箱槽位（最多 4 个）。source 为 "ad" 或 "coins"；广告调用由调用方处理。
func unlock_extra_box(source: String) -> bool:
	if max_active_boxes >= 4 or active_toolboxes.size() >= 4:
		return false
	if source == "coins":
		if not SaveManager.spend_coins(GameConfig.COST_EXTRA_BOX):
			return false
	max_active_boxes = mini(4, max_active_boxes + 1)
	active_toolboxes.append(_make_box("none"))
	AudioManager.play("extra_box")
	_fill_empty_boxes()
	if is_game_over:
		apply_ad_recovery()
	toolbox_updated.emit()
	_auto_collect_from_temp_slots()
	return true

## 激活锤子模式：下一次点击木板直接砸碎该木板并打包其上所有螺丝。
func activate_hammer(source: String) -> bool:
	if is_game_over or hammer_mode:
		return false
	if source == "coins":
		if not SaveManager.spend_coins(GameConfig.COST_HAMMER):
			return false
	hammer_mode = true
	hammer_mode_changed.emit(true)
	return true

## 锤子模式下点击木板：销毁木板并结算其绑定的全部螺丝。
func on_plank_tapped(plank: Plank) -> void:
	if not hammer_mode or is_game_over:
		return
	if plank == null or not is_instance_valid(plank):
		return
	var token := _level_token
	if _flying_to_box_count > 0 or _is_auto_collecting:
		await _wait_until_slots_settle()
		if token != _level_token or not hammer_mode or is_game_over:
			return
		if plank == null or not is_instance_valid(plank):
			return
	hammer_mode = false
	hammer_mode_changed.emit(false)
	AudioManager.play("smash")
	JuiceFX.shake(0.18, 6.0)

	var plank_path := plank.get_path()
	var bound_screws: Array[Screw] = []
	var tree := get_tree()
	if tree != null:
		for node in tree.get_nodes_in_group("screws"):
			if node is Screw and is_instance_valid(node) and node.is_pinned:
				var is_bound := false
				for joint in node.active_joints:
					if is_instance_valid(joint):
						if joint.node_b == plank_path or joint.get_node_or_null(joint.node_b) == plank:
							is_bound = true
							break
				if is_bound:
					bound_screws.append(node)

	var bomb_exploded := false
	for s in bound_screws:
		if not is_instance_valid(s):
			continue
		# 砸板同样要触发障碍联动：解冻同板邻居、解锁 key 螺丝对应的锁板、推进炸弹、刷新百叶窗。
		s.is_pinned = false
		s.clear_joints()
		removal_count += 1
		if _on_screw_removed_obstacles(s):
			bomb_exploded = true
		var color: String = s.screw_color
		var shape: String = GameConfig.normalize_shape(s.shape)
		packed_screws_count += 1
		var matched_box_idx := _find_matching_toolbox(color, shape)
		if matched_box_idx != -1:
			var box: Dictionary = active_toolboxes[matched_box_idx]
			box["count"] = int(box["count"]) + 1
			box["reserved"] = int(box["reserved"]) + 1
			if int(box["count"]) >= int(box["capacity"]) and not bool(box["replacing"]):
				boxes_packed_count += 1
				_swap_box_data(matched_box_idx)
		else:
			var credit_key := GameConfig.color_shape_key(color, shape)
			_cleared_color_credit[credit_key] = int(_cleared_color_credit.get(credit_key, 0)) + 1
		s.queue_free()

	plank.queue_free()
	_refresh_all_shutters()
	AudioManager.play("box_full")
	toolbox_updated.emit()
	temp_slots_updated.emit()

	if packed_screws_count >= total_screws_in_level and total_screws_in_level > 0:
		is_game_over = true
		level_completed.emit()
		return

	if bomb_exploded:
		_fail_game("bomb")
		return

	if _flying_to_box_count == 0 and not _is_auto_collecting:
		_auto_collect_from_temp_slots()

## 玩家点击螺丝
func on_screw_clicked(screw: Screw) -> void:
	if not is_instance_valid(screw):
		return
	if is_game_over or hammer_mode or not screw.is_pinned or screw.in_temp_slot:
		return

	var token := _level_token

	if screw.is_blocked_by_upper_plank():
		screw.play_blocked_shake()
		AudioManager.play("blocked")
		return

	# 障碍物 1：冰冻螺丝不可点击
	if screw.is_frozen:
		screw.play_frozen_shake()
		AudioManager.play("blocked")
		return

	# 障碍物 2：所属木板处于锁定状态时不可点击
	if screw.is_plank_locked():
		screw.play_blocked_shake()
		AudioManager.play("blocked")
		return

	# 障碍物 3：百叶窗关闭状态不可点击
	if screw.is_shutter and not screw.is_shutter_open(removal_count):
		screw.play_blocked_shake()
		AudioManager.play("blocked")
		return

	# 绳索伴侣：若存在且仍在板上，本次点击将同时拧出两颗螺丝（伴侣无需满足可点击条件）
	var partner: Screw = screw.rope_partner if screw.has_active_rope() else null

	# 先判断第一颗是否有地方放，再解绑螺丝。
	# 若暂存孔已满且正在飞行/自动归集，先等待结算，避免解绑后悬空。
	var target_box_idx := _find_matching_toolbox(screw.screw_color, screw.shape)
	var free_slot_idx := _find_free_temp_slot()
	if target_box_idx == -1 and free_slot_idx == -1:
		if _flying_to_box_count > 0 or _is_auto_collecting:
			await _wait_until_slots_settle()
			if token != _level_token or is_game_over or hammer_mode:
				return
			if not is_instance_valid(screw) or not screw.is_pinned or screw.in_temp_slot:
				return
			if screw.is_shutter and not screw.is_shutter_open(removal_count):
				return
			partner = screw.rope_partner if screw.has_active_rope() else null
			target_box_idx = _find_matching_toolbox(screw.screw_color, screw.shape)
			free_slot_idx = _find_free_temp_slot()
		if target_box_idx == -1 and free_slot_idx == -1:
			_fail_game("temp_slots_full")
			return

	# 解绑主螺丝（以及绳索伴侣），确保两颗都先退出 pinned 状态再执行障碍联动
	var removed_list: Array[Screw] = [screw]
	if partner != null and is_instance_valid(partner) and partner.is_pinned and not partner.in_temp_slot:
		removed_list.append(partner)

	for s in removed_list:
		s.is_pinned = false
		s.clear_joints()

	AudioManager.play("unscrew")

	# 障碍物联动：每颗螺丝独立递增 removal_count 并触发解冻/解锁/炸弹推进（炸弹失败延迟至路由完成）
	var bomb_exploded := false
	for s in removed_list:
		removal_count += 1
		if _on_screw_removed_obstacles(s):
			bomb_exploded = true
	_refresh_all_shutters()

	# 按与求解器完全一致的顺序依次路由主螺丝与伴侣螺丝
	var temp_overflow := false
	for s in removed_list:
		if not is_instance_valid(s):
			continue
		var ok := await _route_removed_screw(s, token)
		if token != _level_token:
			return
		if not ok:
			temp_overflow = true
		if is_game_over:
			return

	if temp_overflow:
		_fail_game("bomb" if bomb_exploded else "temp_slots_full")
		return

	if bomb_exploded:
		_fail_game("bomb")

## 将一颗已解绑的螺丝送入匹配工具箱或临时孔位；无处可放时释放该螺丝并返回 false。
func _route_removed_screw(screw: Screw, token: int) -> bool:
	var box_idx := _find_matching_toolbox(screw.screw_color, screw.shape)
	if box_idx != -1:
		await _move_screw_to_toolbox(screw, box_idx)
		return true

	var free_slot_idx := _find_free_temp_slot()
	if free_slot_idx == -1 and (_flying_to_box_count > 0 or _is_auto_collecting):
		await _wait_until_slots_settle()
		if token != _level_token:
			return true
		box_idx = _find_matching_toolbox(screw.screw_color, screw.shape)
		if box_idx != -1:
			await _move_screw_to_toolbox(screw, box_idx)
			return true
		free_slot_idx = _find_free_temp_slot()

	if free_slot_idx == -1:
		if is_instance_valid(screw):
			screw.queue_free()
		return false

	temp_slot_screws[free_slot_idx] = screw
	screw.in_temp_slot = true
	await screw.fly_to_position(temp_slots[free_slot_idx].global_position)
	if token != _level_token:
		return true
	temp_slots_updated.emit()
	return true

func _refresh_all_shutters() -> void:
	var tree := get_tree()
	if tree != null:
		tree.call_group("screws", "update_shutter_state", removal_count)

## 等待在途的装箱/归集结束，最多等若干帧，避免死等。
func _wait_until_slots_settle() -> void:
	var guard := 0
	while (_flying_to_box_count > 0 or _is_auto_collecting) and guard < 600:
		guard += 1
		await get_tree().process_frame

## 统一失败入口：避免重复触发。
func _fail_game(reason: String) -> void:
	if is_game_over:
		return
	is_game_over = true
	last_fail_reason = reason
	level_failed.emit(reason)

## 广告恢复成功后统一调用：清掉失败态；若上次是炸弹引爆，则给所有在板炸弹延引信，
## 避免下一颗螺丝点击时立刻再次触发失败。
func apply_ad_recovery() -> void:
	is_game_over = false
	if last_fail_reason == "bomb":
		var tree := get_tree()
		if tree != null:
			for node in tree.get_nodes_in_group("screws"):
				if node is Screw and node.is_pinned and node.is_bomb:
					node.bomb_fuse = node.bomb_fuse + 5
					node.set_bomb(true, node.bomb_fuse, removal_count)
	last_fail_reason = ""

func _on_screw_removed_obstacles(removed_screw: Screw) -> bool:
	var tree := get_tree()
	if tree == null:
		return false

	# 1. 解冻同木板上的冰冻螺丝
	if removed_screw.plank_index >= 0:
		for node in tree.get_nodes_in_group("screws"):
			if node is Screw and node != removed_screw and node.is_pinned and node.is_frozen:
				if node.plank_index == removed_screw.plank_index:
					node.decrement_thaw()

	# 2. 若移除的是钥匙螺丝，解锁对应锁定木板
	if removed_screw.screw_index >= 0:
		for node in tree.get_nodes_in_group("planks"):
			if node is Plank and node.is_locked and node.key_screw_index == removed_screw.screw_index:
				node.set_locked(false)

	# 3. 推进所有仍在板上的炸弹螺丝倒计时（不直接判负，返回引爆标记由调用方在结算完成后触发）
	var bomb_exploded := false
	for node in tree.get_nodes_in_group("screws"):
		if node is Screw and node != removed_screw and node.is_pinned and node.is_bomb:
			if node.update_bomb_countdown(removal_count):
				if not bomb_exploded:
					AudioManager.play("bomb_tick")
					JuiceFX.shake(0.25, 10.0)
				bomb_exploded = true
	return bomb_exploded

## 同色同形多箱时优先选择 reserved 最高的箱子（与 validate_levels.py 一致，更快弹出下一箱）。
func _find_matching_toolbox(color: String, shape: String = "circle") -> int:
	var norm_shape := GameConfig.normalize_shape(shape)
	var best_idx := -1
	var best_reserved := -1
	for i in range(active_toolboxes.size()):
		var box: Dictionary = active_toolboxes[i]
		var reserved := int(box["reserved"])
		var box_shape := GameConfig.normalize_shape(box.get("shape", "circle"))
		if box["color"] == color and box_shape == norm_shape and not bool(box["replacing"]) and reserved < int(box["capacity"]):
			if reserved > best_reserved:
				best_reserved = reserved
				best_idx = i
	return best_idx

func _find_free_temp_slot() -> int:
	for i in range(maxi(0, mini(max_unlocked_slots, temp_slot_screws.size()))):
		if temp_slot_screws[i] == null:
			return i
	return -1

func _move_screw_to_toolbox(screw: Screw, box_idx: int) -> void:
	if not is_instance_valid(screw):
		return
	if box_idx < 0 or box_idx >= active_toolboxes.size():
		screw.queue_free()
		return

	var token := _level_token
	var box: Dictionary = active_toolboxes[box_idx]
	box["reserved"] = int(box["reserved"]) + 1
	_flying_to_box_count += 1

	var target_pos := _get_toolbox_center(box_idx)
	await screw.fly_to_position(target_pos)

	if token != _level_token:
		return

	_flying_to_box_count = maxi(0, _flying_to_box_count - 1)
	if is_instance_valid(screw):
		screw.queue_free()

	# 若飞行期间该槽位被外部换箱，避免污染已替换的新箱字典
	if box_idx >= active_toolboxes.size() or active_toolboxes[box_idx] != box:
		return

	box["count"] = int(box["count"]) + 1
	packed_screws_count += 1
	toolbox_updated.emit()

	if packed_screws_count >= total_screws_in_level and total_screws_in_level > 0:
		if int(box["count"]) >= int(box["capacity"]):
			boxes_packed_count += 1
		is_game_over = true
		level_completed.emit()
		return

	if int(box["count"]) >= int(box["capacity"]) and not bool(box["replacing"]):
		box["replacing"] = true
		boxes_packed_count += 1
		AudioManager.play("box_full")
		await _replace_full_toolbox(box_idx)
		if token != _level_token:
			return
		# 换箱后新颜色+形状可能吃掉临时孔位里的螺丝
		await _auto_collect_from_temp_slots()
		if token != _level_token:
			return

	_check_fail_condition()

func _replace_full_toolbox(box_idx: int) -> void:
	var token := _level_token
	if box_idx < 0 or box_idx >= toolbox_nodes.size():
		_swap_box_data(box_idx)
		return
	var box_node := toolbox_nodes[box_idx]
	if not is_instance_valid(box_node):
		_swap_box_data(box_idx)
		return
	if box_node is Control:
		box_node.pivot_offset = box_node.size * 0.5
	var tween := create_tween()
	tween.tween_property(box_node, "scale", Vector2(1.15, 1.15), 0.1)
	tween.tween_property(box_node, "scale", Vector2.ZERO, 0.15)
	await tween.finished
	if token != _level_token:
		return
	_swap_box_data(box_idx)
	box_node.scale = Vector2.ONE
	toolbox_updated.emit()

func _swap_box_data(box_idx: int) -> void:
	if box_idx < 0 or box_idx >= active_toolboxes.size():
		return
	while true:
		if upcoming_box_colors.size() > 0:
			var new_box := _pop_next_box()
			_apply_color_credit_to_box(new_box)
			active_toolboxes[box_idx] = new_box
			if int(new_box["count"]) >= int(new_box["capacity"]):
				boxes_packed_count += 1
				continue
		else:
			active_toolboxes[box_idx] = _make_box("none")
		break
	toolbox_updated.emit()

## 迭代式自动收集：避免原方案的递归换箱导致栈增长和字典引用错乱。
func _auto_collect_from_temp_slots() -> void:
	if _is_auto_collecting:
		return
	var token := _level_token
	_is_auto_collecting = true
	var guard := 0
	while guard < 64:
		guard += 1
		var collected := false
		for i in range(mini(max_unlocked_slots, temp_slot_screws.size())):
			var s = temp_slot_screws[i]
			if s == null or not is_instance_valid(s):
				continue
			var box_idx := _find_matching_toolbox(s.screw_color, s.shape)
			if box_idx == -1:
				continue
			temp_slot_screws[i] = null
			s.in_temp_slot = false
			temp_slots_updated.emit()
			await _move_screw_to_toolbox(s, box_idx)
			if token != _level_token:
				return
			collected = true
			if is_game_over:
				_is_auto_collecting = false
				return
		if not collected:
			break
	if token == _level_token:
		_is_auto_collecting = false
		_check_fail_condition()

func _check_fail_condition() -> void:
	# 求解器允许暂存占满 5 格，失败只在玩家点击一颗既无匹配箱、又无空位的螺丝时触发。
	if is_game_over or _flying_to_box_count > 0 or _is_auto_collecting:
		return
	if _find_free_temp_slot() == -1 and not _has_any_matchable_screw():
		_fail_game("temp_slots_full")

## 场上是否还有任一颗螺丝能被当前激活箱子接收（颜色与形状均须匹配，用于保底失败判定）。
func _has_any_matchable_screw() -> bool:
	var tree := get_tree()
	if tree == null:
		return true
	for node in tree.get_nodes_in_group("screws"):
		if node is Screw and node.is_pinned and not node.in_temp_slot:
			var screw_shape := GameConfig.normalize_shape(node.shape)
			for box in active_toolboxes:
				var d: Dictionary = box
				var box_shape := GameConfig.normalize_shape(d.get("shape", "circle"))
				if d.get("color") == node.screw_color and box_shape == screw_shape and int(d.get("count", 0)) < int(d.get("capacity", 3)):
					return true
	return false

## 看激励视频解锁第 6 个临时孔位（失败后可继续）
func unlock_extra_slot_via_ad(on_success: Callable = Callable()) -> void:
	AdManager.show_rewarded(func():
		if max_unlocked_slots < temp_slots.size():
			max_unlocked_slots += 1
		apply_ad_recovery()
		_refresh_slot_visuals()
		temp_slots_updated.emit()
		if on_success.is_valid():
			on_success.call()
	)

## 看激励视频清空临时孔位（孔里的螺丝直接计入装箱）
func clear_temp_slots_via_ad(on_success: Callable = Callable()) -> void:
	AdManager.show_rewarded(func():
		var token := _level_token
		if _flying_to_box_count > 0 or _is_auto_collecting:
			await _wait_until_slots_settle()
			if token != _level_token:
				return
		for i in range(temp_slot_screws.size()):
			var s = temp_slot_screws[i]
			if s != null and is_instance_valid(s):
				var color: String = s.screw_color
				var shape: String = GameConfig.normalize_shape(s.shape)
				packed_screws_count += 1
				var matched_box_idx := _find_matching_toolbox(color, shape)
				if matched_box_idx != -1:
					var box: Dictionary = active_toolboxes[matched_box_idx]
					box["count"] = int(box["count"]) + 1
					box["reserved"] = int(box["reserved"]) + 1
					if int(box["count"]) >= int(box["capacity"]) and not bool(box["replacing"]):
						boxes_packed_count += 1
						_swap_box_data(matched_box_idx)
				else:
					var credit_key := GameConfig.color_shape_key(color, shape)
					_cleared_color_credit[credit_key] = int(_cleared_color_credit.get(credit_key, 0)) + 1
				s.queue_free()
			temp_slot_screws[i] = null
		apply_ad_recovery()
		_refresh_slot_visuals()
		toolbox_updated.emit()
		temp_slots_updated.emit()
		if on_success.is_valid():
			on_success.call()
		if packed_screws_count >= total_screws_in_level and total_screws_in_level > 0:
			is_game_over = true
			level_completed.emit()
	)

func _refresh_slot_visuals() -> void:
	for i in range(temp_slots.size()):
		temp_slots[i].modulate.a = 1.0 if i < max_unlocked_slots else 0.35
