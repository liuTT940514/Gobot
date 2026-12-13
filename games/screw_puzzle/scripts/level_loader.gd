# games/screw_puzzle/scripts/level_loader.gd
extends Node2D
class_name LevelLoader
## 关卡 JSON 动态加载器：实例化木板与螺丝、建立 joint、配置障碍物（冰冻/锁板/炸弹/绳索/百叶窗）、初始化箱子队列。

@export var plank_scene: PackedScene
@export var screw_scene: PackedScene
@export var jam_manager: ScrewJamManager
@export var static_board: StaticBody2D
@export var board_container: Node2D

const BoardFitter := preload("res://games/screw_puzzle/scripts/board_fitter.gd")

const LEVELS_DIR := "res://games/screw_puzzle/levels/"
const FALLBACK_POOL_SIZE: int = 100
const PLANK_SCENE_PATH := "res://games/screw_puzzle/scenes/plank.tscn"
const SCREW_SCENE_PATH := "res://games/screw_puzzle/scenes/screw.tscn"

func _resolve_refs() -> void:
	# export 的 Node/PackedScene 引用在 headless 或重导入后可能为空，统一兜底。
	if plank_scene == null:
		plank_scene = load(PLANK_SCENE_PATH) as PackedScene
	if screw_scene == null:
		screw_scene = load(SCREW_SCENE_PATH) as PackedScene
	if jam_manager == null:
		jam_manager = get_node_or_null("/root/MainGame/JamManager") as ScrewJamManager
	if static_board == null:
		static_board = get_node_or_null("/root/MainGame/StaticBoard") as StaticBody2D
	if board_container == null:
		board_container = get_node_or_null("/root/MainGame/BoardContainer") as Node2D

func load_level(level_id: int) -> void:
	_resolve_refs()
	if jam_manager == null or board_container == null or static_board == null:
		push_error("LevelLoader: 场景引用未配置")
		return
	_clear_current_board()

	var path := LEVELS_DIR + ("level_%03d.json" % level_id)
	if not FileAccess.file_exists(path):
		# 超出预设关卡后循环高难度关卡，保证无限关卡体验
		var fallback_id := ((level_id - 1) % FALLBACK_POOL_SIZE) + 1
		path = LEVELS_DIR + ("level_%03d.json" % fallback_id)

	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("LevelLoader: 无法读取关卡 " + path)
		return
	var data = JSON.parse_string(file.get_as_text())
	if not (data is Dictionary):
		push_error("LevelLoader: 关卡解析失败 " + path)
		return

	# 1. 实例化木板（入树前已设好位姿，无需同帧 freeze 切换）。
	var spawned_planks: Array[Plank] = []
	var planks_data: Array = data.get("planks", [])
	for p_info in planks_data:
		var plank := plank_scene.instantiate() as Plank
		if plank == null:
			continue
		plank.position = Vector2(float(p_info.get("x", 360)), float(p_info.get("y", 620)))
		plank.rotation_degrees = float(p_info.get("rot", 0.0))
		plank.apply_layer_physics(int(p_info.get("layer", 1)))
		if p_info.has("color"):
			plank.set_plank_color(Color(str(p_info["color"])))
		plank.key_screw_index = int(p_info.get("key_screw_index", -1))
		plank.set_locked(bool(p_info.get("locked", false)))
		board_container.add_child(plank)
		spawned_planks.append(plank)

	# 2. 实例化螺丝，并记录每颗螺丝要绑定的木板与障碍物字段（兼容旧版无障碍/无形状 JSON）
	var screws_data: Array = data.get("screws", [])
	var spawned_screws: Array[Screw] = []
	var screw_bind_planks: Array = []
	for i in range(screws_data.size()):
		var s_info = screws_data[i]
		var screw := screw_scene.instantiate() as Screw
		if screw == null:
			continue
		screw.screw_index = i
		var p_idx := int(s_info.get("plank_index", -1))
		screw.plank_index = p_idx
		screw.position = Vector2(float(s_info.get("x", 360)), float(s_info.get("y", 620)))
		screw.set_color(str(s_info.get("color", "red")))
		screw.set_shape(s_info.get("shape", "circle"))
		if bool(s_info.get("frozen", false)):
			screw.set_frozen(true, int(s_info.get("thaw_neighbors", 2)))
		if bool(s_info.get("bomb", false)):
			screw.set_bomb(true, int(s_info.get("fuse", 5)), 0)
		if bool(s_info.get("shutter", false)):
			screw.set_shutter(true, int(s_info.get("shutter_phase", 0)), 0)
		screw.clicked.connect(jam_manager.on_screw_clicked)
		board_container.add_child(screw)
		spawned_screws.append(screw)
		var target_plank: Plank = spawned_planks[p_idx] if (p_idx >= 0 and p_idx < spawned_planks.size()) else null
		screw_bind_planks.append(target_plank)

	# 标记锁定木板对应的钥匙螺丝
	for plank in spawned_planks:
		if plank.is_locked and plank.key_screw_index >= 0 and plank.key_screw_index < spawned_screws.size():
			spawned_screws[plank.key_screw_index].set_key_screw(true)

	# 绑定绳索伴侣（双向对称，Line2D 挂在 board_container 上，z_index 高于木板、低于 UI）
	for i in range(screws_data.size()):
		var s_info = screws_data[i]
		if s_info.has("rope") and s_info["rope"] != null:
			var partner_idx := int(s_info["rope"])
			if partner_idx >= 0 and partner_idx < spawned_screws.size() and partner_idx != i:
				spawned_screws[i].set_rope_partner(spawned_screws[partner_idx], partner_idx, board_container)

	# 3. 建立 PinJoint2D：优先用显式木板引用，缺失时才回退到点查询
	for i in range(spawned_screws.size()):
		var screw: Screw = spawned_screws[i]
		var target_plank: Plank = screw_bind_planks[i]
		if target_plank != null:
			screw.bind_to_plank_explicit(target_plank, static_board, board_container)
		else:
			screw.bind_to_planks(static_board, board_container)

	# 3.5 把所有木板钉在关卡设计的姿态上。
	# 旧实现让木板一入树就自由下落 + 绕 PinJoint 旋转，几帧内整堆板塌成一团，
	# 玩家看不清有几层。这里先冻结，等最后一颗螺丝被拧掉时由 Plank 自行解冻。
	for plank in spawned_planks:
		plank.pin_current_pose()

	# 3.6 棋盘自适应：按实际内容测量包围盒，缩放并居中到可用区域。
	# 关卡 JSON 的坐标是按 220x60 的板子在 (360,570) 附近生成的，
	# 直接摆到 720x1280 屏幕上只占 3% 面积，视觉上非常空。
	var fit := BoardFitter.compute_transform(
		BoardFitter.measure(planks_data, screws_data)
	)
	var board_scale: float = float(fit["scale"])
	var board_offset: Vector2 = fit["offset"]
	if board_container:
		board_container.scale = Vector2(board_scale, board_scale)
		board_container.position = board_offset

	# 4. 初始化箱子队列（兼容旧版无 box_shapes 的 JSON）
	var raw_boxes: Array = data.get("box_sequence", [])
	var typed_boxes: Array[String] = []
	for b in raw_boxes:
		typed_boxes.append(str(b))
	var raw_shapes = data.get("box_shapes", [])
	var typed_shapes: Array[String] = []
	if raw_shapes is Array:
		for sh in raw_shapes:
			typed_shapes.append(GameConfig.normalize_shape(sh))
	jam_manager.setup_level(typed_boxes, spawned_screws.size(), typed_shapes)

	# 5. 等待一帧物理空间同步后刷新初始遮挡状态
	call_deferred("_refresh_occlusion_after_physics")

func _refresh_occlusion_after_physics() -> void:
	if not is_inside_tree():
		return
	await get_tree().physics_frame
	refresh_occlusion()

func refresh_occlusion() -> void:
	var tree := get_tree()
	if tree != null:
		tree.call_group("screws", "refresh_occlusion")

func _clear_current_board() -> void:
	for child in board_container.get_children():
		board_container.remove_child(child)
		child.queue_free()
