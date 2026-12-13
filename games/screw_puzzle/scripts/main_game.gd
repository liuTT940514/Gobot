extends Node2D
## 主场景控制器：驱动关卡、HUD 刷新、胜负弹窗、激励广告按钮。

@export var level_loader: LevelLoader
@export var jam_manager: ScrewJamManager
# 场景里 export 的 Node 引用在某些导出/headless 场景下可能为空，
# 用固定节点路径兜底，保证工程一定能跑起来。
const LEVEL_LOADER_PATH := NodePath("LevelLoader")
const JAM_MANAGER_PATH := NodePath("JamManager")

@onready var _box_a_label: Label = $UILayer/HUD/TopBar/BoxA/Label
@onready var _box_b_label: Label = $UILayer/HUD/TopBar/BoxB/Label
@onready var _box_a_icon: ColorRect = $UILayer/HUD/TopBar/BoxA/ColorRect
@onready var _box_b_icon: ColorRect = $UILayer/HUD/TopBar/BoxB/ColorRect
@onready var _level_label: Label = $UILayer/HUD/LevelLabel
@onready var _result_panel: Panel = $UILayer/HUD/ResultPanel
@onready var _result_title: Label = $UILayer/HUD/ResultPanel/Title
@onready var _win_next: Button = $UILayer/HUD/ResultPanel/BtnNext
@onready var _fail_retry: Button = $UILayer/HUD/ResultPanel/BtnRetry
@onready var _fail_ad_slot: Button = $UILayer/HUD/ResultPanel/BtnAdSlot
@onready var _fail_ad_clear: Button = $UILayer/HUD/ResultPanel/BtnAdClear

var current_level: int = 1

func _ready() -> void:
	if level_loader == null:
		level_loader = get_node_or_null(LEVEL_LOADER_PATH) as LevelLoader
	if jam_manager == null:
		jam_manager = get_node_or_null(JAM_MANAGER_PATH) as ScrewJamManager
	if level_loader == null or jam_manager == null:
		push_error("MainGame: 场景引用未配置（LevelLoader/JamManager 均找不到）")
		return

	jam_manager.toolbox_updated.connect(_refresh_toolboxes)
	jam_manager.level_completed.connect(_on_level_completed)
	jam_manager.level_failed.connect(_on_level_failed)

	_win_next.pressed.connect(_on_next_pressed)
	_fail_retry.pressed.connect(_on_retry_pressed)
	_fail_ad_slot.pressed.connect(_on_ad_slot_pressed)
	_fail_ad_clear.pressed.connect(_on_ad_clear_pressed)

	_result_panel.hide()
	current_level = maxi(1, SaveManager.get_level())
	await get_tree().process_frame
	_start_level(current_level)

func _start_level(level_id: int) -> void:
	current_level = level_id
	_result_panel.hide()
	_level_label.text = "LEVEL %d" % current_level
	level_loader.load_level(current_level)
	# GameSnacks 首帧上报（仅 Web 生效）
	AdManager.notify_first_frame_ready()

func _refresh_toolboxes() -> void:
	var boxes := jam_manager.active_toolboxes
	_refresh_one_box(boxes, 0, _box_a_icon, _box_a_label)
	_refresh_one_box(boxes, 1, _box_b_icon, _box_b_label)

func _refresh_one_box(boxes: Array, idx: int, icon: ColorRect, label: Label) -> void:
	if idx >= boxes.size():
		return
	var box: Dictionary = boxes[idx]
	var color_key := str(box.get("color", "none"))
	if color_key == "none":
		icon.color = Color("#DDDDDD")
		label.text = "—"
	else:
		icon.color = GameConfig.color_for(color_key)
		label.text = "%d/%d" % [int(box.get("count", 0)), int(box.get("capacity", 3))]

func _on_level_completed() -> void:
	AudioManager.play("win")
	SaveManager.set_level(current_level + 1)
	_result_title.text = "LEVEL CLEAR"
	_win_next.show()
	_fail_retry.hide()
	_fail_ad_slot.hide()
	_fail_ad_clear.hide()
	_result_panel.show()
	JuiceFX.pop(_result_panel, 0.8)

func _on_level_failed(_reason: String) -> void:
	AudioManager.play("fail")
	_result_title.text = "OUT OF SLOTS"
	_win_next.hide()
	_fail_retry.show()
	_fail_ad_slot.show()
	_fail_ad_clear.show()
	_result_panel.show()
	JuiceFX.pop(_result_panel, 0.8)

func _on_next_pressed() -> void:
	_start_level(current_level + 1)

func _on_retry_pressed() -> void:
	_start_level(current_level)

func _on_ad_slot_pressed() -> void:
	_result_panel.hide()
	jam_manager.unlock_extra_slot_via_ad()

func _on_ad_clear_pressed() -> void:
	_result_panel.hide()
	jam_manager.clear_temp_slots_via_ad()
