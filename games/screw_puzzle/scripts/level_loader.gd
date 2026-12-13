extends Node2D
class_name LevelLoader
## 关卡 JSON 动态加载器：实例化木板与螺丝、建立 joint、初始化箱子队列。

@export var plank_scene: PackedScene
@export var screw_scene: PackedScene
@export var jam_manager: ScrewJamManager
@export var static_board: StaticBody2D
@export var board_container: Node2D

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

	# 1. 实例化木板。先冻结，避免入树后重力下坠导致螺丝与木板错位。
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
		plank.freeze = true  # 绑定 joint 前保持静止
		board_container.add_child(plank)
		spawned_planks.append(plank)

	# 2. 实例化螺丝，并记录每颗螺丝要绑定的木板（关卡数据显式给出）
	var screws_data: Array = data.get("screws", [])
	var spawned_screws: Array[Screw] = []
	var screw_bind_planks: Array = []
	for s_info in screws_data:
		var screw := screw_scene.instantiate() as Screw
		if screw == null:
			continue
		screw.position = Vector2(float(s_info.get("x", 360)), float(s_info.get("y", 620)))
		screw.set_color(str(s_info.get("color", "red")))
		screw.clicked.connect(jam_manager.on_screw_clicked)
		board_container.add_child(screw)
		spawned_screws.append(screw)
		var p_idx := int(s_info.get("plank_index", -1))
		var target_plank: Plank = spawned_planks[p_idx] if (p_idx >= 0 and p_idx < spawned_planks.size()) else null
		screw_bind_planks.append(target_plank)

	# 3. 建立 PinJoint2D：优先用显式木板引用，缺失时才回退到点查询
	for i in range(spawned_screws.size()):
		var screw: Screw = spawned_screws[i]
		var target_plank: Plank = screw_bind_planks[i]
		if target_plank != null:
			screw.bind_to_plank_explicit(target_plank, static_board, board_container)
		else:
			screw.bind_to_planks(static_board, board_container)

	# 4. 全部绑定完成后解冻，木板由 joint 约束（单螺丝可下垂，多螺丝固定）
	for plank in spawned_planks:
		plank.freeze = false

	# 5. 初始化箱子队列
	var raw_boxes: Array = data.get("box_sequence", [])
	var typed_boxes: Array[String] = []
	for b in raw_boxes:
		typed_boxes.append(str(b))
	jam_manager.setup_level(typed_boxes, spawned_screws.size())

func _clear_current_board() -> void:
	for child in board_container.get_children():
		child.queue_free()
