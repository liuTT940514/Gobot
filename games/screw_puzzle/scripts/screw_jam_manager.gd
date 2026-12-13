extends Node2D
class_name ScrewJamManager
## Screw Jam 核心调度器：顶部工具箱队列 + 底部临时孔位 + 自动归集 + 胜负与广告钩子。

signal level_completed
signal level_failed(reason: String)
signal toolbox_updated
signal temp_slots_updated

var active_toolboxes: Array[Dictionary] = []
var upcoming_box_colors: Array[String] = []
var temp_slots: Array[Node2D] = []
var temp_slot_screws: Array = []

var max_unlocked_slots: int = 5
var total_screws_in_level: int = 0
var packed_screws_count: int = 0
var is_game_over: bool = false

@export var temp_slots_container_path: NodePath
@export var toolbox_a_path: NodePath
@export var toolbox_b_path: NodePath

var toolbox_nodes: Array[Node2D] = []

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

	var container := get_node_or_null(temp_slots_container_path)
	if container:
		for child in container.get_children():
			if child is Node2D:
				temp_slots.append(child)
				temp_slot_screws.append(null)
	toolbox_nodes.clear()
	for path in [toolbox_a_path, toolbox_b_path]:
		var node := get_node_or_null(path)
		if node is Node2D:
			toolbox_nodes.append(node)
	# 场景里孔位多于 5 个时，默认只解锁 5 个
	max_unlocked_slots = mini(GameConfig.DEFAULT_TEMP_SLOTS, temp_slots.size())
	_refresh_slot_visuals()

func setup_level(box_color_sequence: Array[String], total_screws: int) -> void:
	is_game_over = false
	total_screws_in_level = total_screws
	packed_screws_count = 0
	upcoming_box_colors = box_color_sequence.duplicate()
	active_toolboxes.clear()
	for _i in range(2):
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
	return {"color": color, "count": 0, "capacity": GameConfig.BOX_CAPACITY}

func _fill_empty_boxes() -> void:
	for i in range(active_toolboxes.size()):
		var box: Dictionary = active_toolboxes[i]
		if box["color"] == "none" and upcoming_box_colors.size() > 0:
			active_toolboxes[i] = _make_box(upcoming_box_colors.pop_front())
	toolbox_updated.emit()

## 玩家点击螺丝
func on_screw_clicked(screw: Screw) -> void:
	if is_game_over or not screw.is_pinned or screw.in_temp_slot:
		return

	if screw.is_blocked_by_upper_plank():
		screw.play_blocked_shake()
		AudioManager.play("blocked")
		return

	screw.is_pinned = false
	screw.clear_joints()
	AudioManager.play("unscrew")

	var target_box_idx := _find_matching_toolbox(screw.screw_color)
	if target_box_idx != -1:
		await _move_screw_to_toolbox(screw, target_box_idx)
		return

	var free_slot_idx := _find_free_temp_slot()
	if free_slot_idx != -1:
		temp_slot_screws[free_slot_idx] = screw
		screw.in_temp_slot = true
		await screw.fly_to_position(temp_slots[free_slot_idx].global_position)
		temp_slots_updated.emit()
		_check_fail_condition()
	else:
		_check_fail_condition()

func _find_matching_toolbox(color: String) -> int:
	for i in range(active_toolboxes.size()):
		var box: Dictionary = active_toolboxes[i]
		if box["color"] == color and int(box["count"]) < int(box["capacity"]):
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

	var box: Dictionary = active_toolboxes[box_idx]
	box["count"] = int(box["count"]) + 1
	packed_screws_count += 1

	var target_pos := Vector2(360, 120)
	if box_idx < toolbox_nodes.size():
		target_pos = toolbox_nodes[box_idx].global_position

	await screw.fly_to_position(target_pos)
	screw.queue_free()
	toolbox_updated.emit()

	if packed_screws_count >= total_screws_in_level and total_screws_in_level > 0:
		is_game_over = true
		level_completed.emit()
		return

	if int(box["count"]) >= int(box["capacity"]):
		AudioManager.play("box_full")
		await _replace_full_toolbox(box_idx)
		# 换箱后新颜色可能吃掉临时孔位里的螺丝
		await _auto_collect_from_temp_slots()

func _replace_full_toolbox(box_idx: int) -> void:
	if box_idx >= toolbox_nodes.size():
		_swap_box_data(box_idx)
		return
	var box_node := toolbox_nodes[box_idx]
	var tween := create_tween()
	tween.tween_property(box_node, "scale", Vector2(1.15, 1.15), 0.1)
	tween.tween_property(box_node, "scale", Vector2.ZERO, 0.15)
	await tween.finished
	_swap_box_data(box_idx)
	box_node.scale = Vector2.ONE
	toolbox_updated.emit()

func _swap_box_data(box_idx: int) -> void:
	if upcoming_box_colors.size() > 0:
		active_toolboxes[box_idx] = _make_box(upcoming_box_colors.pop_front())
	else:
		active_toolboxes[box_idx] = _make_box("none")

## 迭代式自动收集：避免原方案的递归换箱导致栈增长和字典引用错乱。
func _auto_collect_from_temp_slots() -> void:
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
			collected = true
			if is_game_over:
				return
		if not collected:
			break

func _check_fail_condition() -> void:
	if is_game_over:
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
				s.queue_free()
			temp_slot_screws[i] = null
		is_game_over = false
		_refresh_slot_visuals()
		temp_slots_updated.emit()
		if packed_screws_count >= total_screws_in_level and total_screws_in_level > 0:
			is_game_over = true
			level_completed.emit()
	)

func _refresh_slot_visuals() -> void:
	for i in range(temp_slots.size()):
		temp_slots[i].modulate.a = 1.0 if i < max_unlocked_slots else 0.35
