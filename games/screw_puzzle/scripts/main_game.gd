# games/screw_puzzle/scripts/main_game.gd
# Fixes: FIX 3 (do not hide fail/recovery panels before ad; hide only on reward success,
#        and re-show fail panel via AdManager.ad_finished if ad is dismissed/fails)
extends Node2D
## 主场景控制器：驱动关卡、HUD 刷新、道具按钮、EGO 失败恢复弹窗、经济与生命值。

@export var level_loader: LevelLoader
@export var jam_manager: ScrewJamManager
# 场景里 export 的 Node 引用在某些导出/headless 场景下可能为空，
# 用固定节点路径兜底，保证工程一定能跑起来。
const LEVEL_LOADER_PATH := NodePath("LevelLoader")
const JAM_MANAGER_PATH := NodePath("JamManager")

var _box_roots: Array[Node2D] = []
var _box_icons: Array[ColorRect] = []
var _box_labels: Array[Label] = []

var _level_label: Label
var _coins_label: Label
var _lives_label: Label
var _btn_extra_box: Button
var _btn_hammer: Button

var _result_panel: Panel
var _result_title: Label
var _win_next: Button
var _fail_retry: Button
var _fail_ad_slot: Button
var _fail_ad_clear: Button

var _recovery_panel: Panel
var _recovery_title: Label
var _btn_continue: Button
var _btn_retry_life: Button
var _btn_refill: Button

var current_level: int = 1

func _ready() -> void:
	if level_loader == null:
		level_loader = get_node_or_null(LEVEL_LOADER_PATH) as LevelLoader
	if jam_manager == null:
		jam_manager = get_node_or_null(JAM_MANAGER_PATH) as ScrewJamManager
	if level_loader == null or jam_manager == null:
		push_error("MainGame: 场景引用未配置（LevelLoader/JamManager 均找不到）")
		return

	_bind_ui_nodes()

	jam_manager.toolbox_updated.connect(_refresh_toolboxes)
	jam_manager.level_completed.connect(_on_level_completed)
	jam_manager.level_failed.connect(_on_level_failed)
	jam_manager.hammer_mode_changed.connect(_on_hammer_mode_changed)
	AdManager.ad_finished.connect(_on_ad_finished)

	if _win_next:
		_win_next.pressed.connect(_on_next_pressed)
	if _fail_retry:
		_fail_retry.pressed.connect(_on_retry_pressed)
	if _fail_ad_slot:
		_fail_ad_slot.pressed.connect(_on_ad_slot_pressed)
	if _fail_ad_clear:
		_fail_ad_clear.pressed.connect(_on_ad_clear_pressed)
	if _btn_extra_box:
		_btn_extra_box.pressed.connect(_on_extra_box_pressed)
	if _btn_hammer:
		_btn_hammer.pressed.connect(_on_hammer_pressed)
	if _btn_continue:
		_btn_continue.pressed.connect(_on_recovery_continue_pressed)
	if _btn_retry_life:
		_btn_retry_life.pressed.connect(_on_recovery_retry_life_pressed)
	if _btn_refill:
		_btn_refill.pressed.connect(_on_recovery_refill_pressed)

	if _result_panel:
		_result_panel.hide()
	if _recovery_panel:
		_recovery_panel.hide()

	_refresh_economy_labels()
	current_level = maxi(1, SaveManager.get_level())
	await get_tree().process_frame
	_start_level(current_level)
	# GameSnacks 首帧上报：仅在首次启动时调用一次
	AdManager.notify_first_frame_ready()

func _bind_ui_nodes() -> void:
	_box_roots.clear()
	_box_icons.clear()
	_box_labels.clear()
	for box_name in ["BoxA", "BoxB", "BoxC", "BoxD"]:
		var root := get_node_or_null("UILayer/HUD/TopBar/" + box_name) as Node2D
		var icon := get_node_or_null("UILayer/HUD/TopBar/" + box_name + "/ColorRect") as ColorRect
		var label := get_node_or_null("UILayer/HUD/TopBar/" + box_name + "/Label") as Label
		_box_roots.append(root)
		_box_icons.append(icon)
		_box_labels.append(label)

	_level_label = get_node_or_null("UILayer/HUD/LevelLabel") as Label
	_coins_label = get_node_or_null("UILayer/HUD/CoinsLabel") as Label
	_lives_label = get_node_or_null("UILayer/HUD/LivesLabel") as Label
	_btn_extra_box = get_node_or_null("UILayer/HUD/ExtraBox") as Button
	_btn_hammer = get_node_or_null("UILayer/HUD/Hammer") as Button

	_result_panel = get_node_or_null("UILayer/HUD/ResultPanel") as Panel
	_result_title = get_node_or_null("UILayer/HUD/ResultPanel/Title") as Label
	_win_next = get_node_or_null("UILayer/HUD/ResultPanel/BtnNext") as Button
	_fail_retry = get_node_or_null("UILayer/HUD/ResultPanel/BtnRetry") as Button
	_fail_ad_slot = get_node_or_null("UILayer/HUD/ResultPanel/BtnAdSlot") as Button
	_fail_ad_clear = get_node_or_null("UILayer/HUD/ResultPanel/BtnAdClear") as Button

	_recovery_panel = get_node_or_null("UILayer/HUD/RecoveryPanel") as Panel
	_recovery_title = get_node_or_null("UILayer/HUD/RecoveryPanel/Title") as Label
	_btn_continue = get_node_or_null("UILayer/HUD/RecoveryPanel/BtnContinue") as Button
	_btn_retry_life = get_node_or_null("UILayer/HUD/RecoveryPanel/BtnRetryLife") as Button
	_btn_refill = get_node_or_null("UILayer/HUD/RecoveryPanel/BtnRefill") as Button

func _start_level(level_id: int) -> void:
	current_level = level_id
	_hide_fail_panels()
	if _level_label:
		_level_label.text = "LEVEL %d" % current_level
	_refresh_economy_labels()
	level_loader.load_level(current_level)
	_refresh_toolboxes()

func _refresh_economy_labels() -> void:
	if _coins_label:
		_coins_label.text = "COINS %d" % SaveManager.get_coins()
	if _lives_label:
		_lives_label.text = "LIVES %d" % SaveManager.get_lives()

func _refresh_toolboxes() -> void:
	var boxes := jam_manager.active_toolboxes
	for i in range(_box_roots.size()):
		var root := _box_roots[i]
		var icon := _box_icons[i]
		var label := _box_labels[i]
		if i < boxes.size():
			if root:
				root.show()
			_refresh_one_box(boxes, i, icon, label)
		else:
			if root:
				root.hide()
	if _btn_extra_box:
		_btn_extra_box.visible = jam_manager.max_active_boxes < 4

func _refresh_one_box(boxes: Array, idx: int, icon: ColorRect, label: Label) -> void:
	if idx >= boxes.size() or icon == null or label == null:
		return
	var box: Dictionary = boxes[idx]
	var color_key := str(box.get("color", "none"))
	if color_key == "none":
		icon.color = Color("#DDDDDD")
		label.text = "—"
	else:
		icon.color = GameConfig.color_for(color_key)
		var shape_sym := GameConfig.shape_symbol(box.get("shape", "circle"))
		label.text = "%s %d/%d" % [shape_sym, int(box.get("count", 0)), int(box.get("capacity", 3))]

func _on_hammer_mode_changed(active: bool) -> void:
	if _btn_hammer:
		_btn_hammer.text = "TAP A PLANK" if active else "HAMMER (AD)"

func _unhandled_input(event: InputEvent) -> void:
	if jam_manager == null or not jam_manager.hammer_mode or jam_manager.is_game_over:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var params := PhysicsPointQueryParameters2D.new()
		params.position = get_global_mouse_position()
		# 木板占据物理 Layer 2~6（bit 1~5），必须包含 bit 5 才能点到第 5 层板
		params.collision_mask = (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 5)
		params.collide_with_bodies = true
		params.collide_with_areas = false
		var hits := get_world_2d().direct_space_state.intersect_point(params, 16)
		var top_plank: Plank = null
		for hit in hits:
			var collider = hit.get("collider")
			if collider is Plank:
				if top_plank == null or collider.z_index > top_plank.z_index:
					top_plank = collider
		if top_plank != null:
			jam_manager.on_plank_tapped(top_plank)
			get_viewport().set_input_as_handled()

func _hide_fail_panels() -> void:
	if _recovery_panel:
		_recovery_panel.hide()
	if _result_panel:
		_result_panel.hide()

func _show_fail_panel() -> void:
	if _result_panel:
		_result_panel.hide()
	if _recovery_panel:
		if _recovery_title:
			_recovery_title.text = "NEED A HAND?"
		if _btn_continue:
			_btn_continue.show()
		if _btn_retry_life:
			_btn_retry_life.show()
		if _btn_refill:
			_btn_refill.visible = SaveManager.get_lives() <= 0
		_recovery_panel.show()
		JuiceFX.pop(_recovery_panel, 0.8)
	elif _result_panel:
		if _result_title:
			_result_title.text = "OUT OF SLOTS"
		if _win_next:
			_win_next.hide()
		if _fail_retry:
			_fail_retry.show()
		if _fail_ad_slot:
			_fail_ad_slot.show()
		if _fail_ad_clear:
			_fail_ad_clear.show()
		_result_panel.show()
		JuiceFX.pop(_result_panel, 0.8)

func _on_ad_finished(rewarded: bool) -> void:
	if not rewarded and jam_manager != null and jam_manager.is_game_over:
		_show_fail_panel()

func _on_level_completed() -> void:
	AudioManager.play("win")
	var reward := GameConfig.COIN_PER_LEVEL + GameConfig.COIN_PER_BOX * jam_manager.boxes_packed_count
	SaveManager.add_coins(reward)
	SaveManager.set_level(current_level + 1)
	_refresh_economy_labels()
	if _recovery_panel:
		_recovery_panel.hide()
	if _result_title:
		_result_title.text = "LEVEL CLEAR (+%d)" % reward
	if _win_next:
		_win_next.show()
	if _fail_retry:
		_fail_retry.hide()
	if _fail_ad_slot:
		_fail_ad_slot.hide()
	if _fail_ad_clear:
		_fail_ad_clear.hide()
	if _result_panel:
		_result_panel.show()
		JuiceFX.pop(_result_panel, 0.8)

func _on_level_failed(_reason: String) -> void:
	AudioManager.play("fail")
	_show_fail_panel()

func _on_extra_box_pressed() -> void:
	if jam_manager == null or jam_manager.is_game_over or jam_manager.max_active_boxes >= 4:
		return
	AdManager.show_rewarded(func():
		jam_manager.unlock_extra_box("ad")
		_refresh_toolboxes()
		_refresh_economy_labels()
	)

func _on_hammer_pressed() -> void:
	if jam_manager == null or jam_manager.is_game_over or jam_manager.hammer_mode:
		return
	AdManager.show_rewarded(func():
		jam_manager.activate_hammer("ad")
	)

func _on_recovery_continue_pressed() -> void:
	if jam_manager.max_unlocked_slots < jam_manager.temp_slots.size():
		jam_manager.unlock_extra_slot_via_ad(func():
			_hide_fail_panels()
		)
	elif jam_manager.max_active_boxes < 4:
		AdManager.show_rewarded(func():
			jam_manager.unlock_extra_box("ad")
			_refresh_toolboxes()
			_hide_fail_panels()
		)
	else:
		jam_manager.clear_temp_slots_via_ad(func():
			_hide_fail_panels()
		)

func _on_recovery_retry_life_pressed() -> void:
	if SaveManager.spend_lives(1):
		AudioManager.play("life_lost")
		_refresh_economy_labels()
		if _recovery_panel:
			_recovery_panel.hide()
		_start_level(current_level)
	else:
		if _recovery_title:
			_recovery_title.text = "NO LIVES"
		if _btn_retry_life:
			_btn_retry_life.hide()
		if _btn_refill:
			_btn_refill.show()

func _on_recovery_refill_pressed() -> void:
	AdManager.show_rewarded(func():
		SaveManager.set_lives(GameConfig.MAX_LIVES)
		_refresh_economy_labels()
		if _recovery_panel:
			_recovery_panel.hide()
		_start_level(current_level)
	)

func _on_next_pressed() -> void:
	_start_level(current_level + 1)

func _on_retry_pressed() -> void:
	_start_level(current_level)

func _on_ad_slot_pressed() -> void:
	jam_manager.unlock_extra_slot_via_ad(func():
		_hide_fail_panels()
	)

func _on_ad_clear_pressed() -> void:
	jam_manager.clear_temp_slots_via_ad(func():
		_hide_fail_panels()
	)
