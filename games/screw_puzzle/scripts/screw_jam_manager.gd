extends Node2D
class_name ScrewJamManager
## Screw Jam 核心调度器：顶部工具箱队列 + 底部临时孔位 + 自动归集 + 障碍物联动 + 道具与广告钩子。

signal level_completed
signal level_failed(reason: String)
signal toolbox_updated
signal temp_slots_updated
signal hammer_mode_changed(active: bool)

var active_toolboxes: Array[Dictionary] = []
var upcoming_box_colors: Array[String] = []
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

func setup_level(box_color_sequence: Array[String], total_screws: int) -> void:
	_level_token += 1
	_flying_to_box_count = 0
	_is_auto_collecting = false
	_cleared_color_credit.clear()
	is_game_over = false
	hammer_mode = false
	hammer_mode_changed.emit(false)
	total_screws_in_level = total_screws
	packed_screws_count = 0
	boxes_packed_count = 0
	removal_count = 0
	max_active_boxes = 2
	upcoming_box_colors = box_color_sequence.duplicate()
	active_toolboxes.clear()
	for _i in range(max_active_boxes):
		active_toolboxes.append(_make_box("none"))
	_fill_empty_boxes()
	temp_slot_screws.clear()
	for _i in range(temp_slots.size()):
		temp_slot_screws.append(null)
	max_unlocked_slots = mini(GameConfig.DEFAULT_TEMP_SLOTS, temp_slots.size())
	_refresh_slot_visuals()
	toolbox_updated.emit()
	temp_slots_updated.emit()

func _make_box(color: String) -> Dictionary:
	return {
		"color": color,
		"count": 0,
		"reserved": 0,
		"capacity": GameConfig.BOX_CAPACITY,
		"replacing": false
	}

func _apply_color_credit_to_box(box: Dictionary) -> void:
	var color: String = str(box["color"])
	if color == "none":
		return
	var available_credit := int(_cleared_color_credit.get(color, 0))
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
			_cleared_color_credit[color] = remaining
		else:
			_cleared_color_credit.erase(color)

func _fill_empty_boxes() -> void:
	for i in range(active_toolboxes.size()):
		while active_toolboxes[i]["color"] == "none" and upcoming_box_colors.size() > 0:
			var new_box := _make_box(upcoming_box_colors.pop_front())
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
			return node.global_position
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
		is_game_over = false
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

	for s in bound_screws:
		if not is_instance_valid(s):
			continue
		s.is_pinned = false
		s.clear_joints()
		removal_count += 1
		var color: String = s.screw_color
		packed_screws_count += 1
		var matched_box_idx := _find_matching_toolbox(color)
		if matched_box_idx != -1:
			var box: Dictionary = active_toolboxes[matched_box_idx]
			box["count"] = int(box["count"]) + 1
			box["reserved"] = int(box["reserved"]) + 1
			if int(box["count"]) >= int(box["capacity"]) and not bool(box["replacing"]):
				boxes_packed_count += 1
				_swap_box_data(matched_box_idx)
		else:
			_cleared_color_credit[color] = int(_cleared_color_credit.get(color, 0)) + 1
		s.queue_free()

	plank.queue_free()
	AudioManager.play("box_full")
	toolbox_updated.emit()
	temp_slots_updated.emit()

	if packed_screws_count >= total_screws_in_level and total_screws_in_level > 0:
		is_game_over = true
		level_completed.emit()
		return

	if _flying_to_box_count == 0 and not _is_auto_collecting:
		_auto_collect_from_temp_slots()

## 玩家点击螺丝
func on_screw_clicked(screw: Screw) -> void:
	if is_game_over or hammer_mode or not screw.is_pinned or screw.in_temp_slot:
		return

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

	var token := _level_token
	screw.is_pinned = false
	screw.clear_joints()
	AudioManager.play("unscrew")

	# 障碍物联动：计数递增、解冻同板邻居、解锁对应木板、推进炸弹倒计时
	removal_count += 1
	_on_screw_removed_obstacles(screw)
	if is_game_over:
		return

	var target_box_idx := _find_matching_toolbox(screw.screw_color)
	if target_box_idx != -1:
		await _move_screw_to_toolbox(screw, target_box_idx)
		return

	var free_slot_idx := _find_free_temp_slot()
	if free_slot_idx != -1:
		temp_slot_screws[free_slot_idx] = screw
		screw.in_temp_slot = true
		await screw.fly_to_position(temp_slots[free_slot_idx].global_position)
		if token != _level_token:
			return
		temp_slots_updated.emit()
		_check_fail_condition()
	else:
		_check_fail_condition()

func _on_screw_removed_obstacles(removed_screw: Screw) -> void:
	var tree := get_tree()
	if tree == null:
		return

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

	# 3. 推进所有仍在板上的炸弹螺丝倒计时
	for node in tree.get_nodes_in_group("screws"):
		if node is Screw and node != removed_screw and node.is_pinned and node.is_bomb:
			if node.update_bomb_countdown(removal_count):
				AudioManager.play("bomb_tick")
				JuiceFX.shake(0.25, 10.0)
				is_game_over = true
				level_failed.emit("bomb")
				return

func _find_matching_toolbox(color: String) -> int:
	for i in range(active_toolboxes.size()):
		var box: Dictionary = active_toolboxes[i]
		if box["color"] == color and not bool(box["replacing"]) and int(box["reserved"]) < int(box["capacity"]):
			return i
	return -1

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
		# 换箱后新颜色可能吃掉临时孔位里的螺丝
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
			var new_box := _make_box(upcoming_box_colors.pop_front())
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
			var box_idx := _find_matching_toolbox(s.screw_color)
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
	if is_game_over or _flying_to_box_count > 0 or _is_auto_collecting:
		return
	if _find_free_temp_slot() == -1:
		is_game_over = true
		level_failed.emit("temp_slots_full")

## 看激励视频解锁第 6 个临时孔位（失败后可继续）
func unlock_extra_slot_via_ad() -> void:
	AdManager.show_rewarded(func():
		if max_unlocked_slots < temp_slots.size():
			max_unlocked_slots += 1
		is_game_over = false
		_refresh_slot_visuals()
		temp_slots_updated.emit()
	)

## 看激励视频清空临时孔位（孔里的螺丝直接计入装箱）
func clear_temp_slots_via_ad() -> void:
	AdManager.show_rewarded(func():
		for i in range(temp_slot_screws.size()):
			var s = temp_slot_screws[i]
			if s != null and is_instance_valid(s):
				var color: String = s.screw_color
				packed_screws_count += 1
				var matched_box_idx := _find_matching_toolbox(color)
				if matched_box_idx != -1:
					var box: Dictionary = active_toolboxes[matched_box_idx]
					box["count"] = int(box["count"]) + 1
					box["reserved"] = int(box["reserved"]) + 1
					if int(box["count"]) >= int(box["capacity"]) and not bool(box["replacing"]):
						boxes_packed_count += 1
						_swap_box_data(matched_box_idx)
				else:
					_cleared_color_credit[color] = int(_cleared_color_credit.get(color, 0)) + 1
				s.queue_free()
			temp_slot_screws[i] = null
		is_game_over = false
		_refresh_slot_visuals()
		toolbox_updated.emit()
		temp_slots_updated.emit()
		if packed_screws_count >= total_screws_in_level and total_screws_in_level > 0:
			is_game_over = true
			level_completed.emit()
	)

func _refresh_slot_visuals() -> void:
	for i in range(temp_slots.size()):
		temp_slots[i].modulate.a = 1.0 if i < max_unlocked_slots else 0.35
