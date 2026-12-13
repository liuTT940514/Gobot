# games/screw_puzzle/scripts/main_game.gd
# Fixes: FIX 3 (do not hide fail/recovery panels before ad; hide only on reward success,
#        and re-show fail panel via AdManager.ad_finished if ad is dismissed/fails)
extends Node2D
## 主场景控制器：驱动关卡、HUD 刷新、道具按钮、EGO 失败恢复弹窗、经济与生命值。
## UI 改版：所有视觉样式在运行时由 UITheme / UIWidgets 注入，.tscn 只保留结构与坐标。

const UIIcons := preload("res://core/ui_icons.gd")
const UIWidgets := preload("res://core/ui_widgets.gd")

@export var level_loader: LevelLoader
@export var jam_manager: ScrewJamManager
# 场景里 export 的 Node 引用在某些导出/headless 场景下可能为空，
# 用固定节点路径兜底，保证工程一定能跑起来。
const LEVEL_LOADER_PATH := NodePath("LevelLoader")
const JAM_MANAGER_PATH := NodePath("JamManager")

var _box_roots: Array[Node2D] = []
var _box_labels: Array[Label] = []

var _level_label: Label
var _coins_label: Label
var _lives_label: Label
var _btn_extra_box: Button
var _btn_hammer: Button
var _top_left_pill: Panel
var _top_mid_pill: Panel
var _scrim: ColorRect
var _lives_pill: Panel
var _level_flag: Node2D
var _coin_glyph: Node2D
var _heart_glyph: Node2D

var _result_panel: Panel
var _result_title: Label
var _result_subtitle: Label
var _result_badge: Control
var _win_next: Button
var _fail_retry: Button
var _fail_ad_slot: Button
var _fail_ad_clear: Button

var _recovery_panel: Panel
var _recovery_title: Label
var _recovery_subtitle: Label
var _recovery_badge: Control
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
	_apply_ui_skin()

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
	_box_labels.clear()
	for box_name in ["BoxA", "BoxB", "BoxC", "BoxD"]:
		var root := get_node_or_null("UILayer/HUD/TopBar/" + box_name) as Node2D
		var label := get_node_or_null("UILayer/HUD/TopBar/" + box_name + "/Label") as Label
		_box_roots.append(root)
		_box_labels.append(label)

	_level_label = get_node_or_null("UILayer/HUD/LevelLabel") as Label
	_coins_label = get_node_or_null("UILayer/HUD/CoinsLabel") as Label
	_lives_label = get_node_or_null("UILayer/HUD/LivesLabel") as Label
	_top_left_pill = get_node_or_null("UILayer/HUD/TopLeftPill") as Panel
	_top_mid_pill = get_node_or_null("UILayer/HUD/TopMidPill") as Panel
	_lives_pill = get_node_or_null("UILayer/HUD/LivesPill") as Panel
	_scrim = get_node_or_null("UILayer/HUD/Scrim") as ColorRect
	_btn_extra_box = get_node_or_null("UILayer/HUD/ExtraBox") as Button
	_btn_hammer = get_node_or_null("UILayer/HUD/Hammer") as Button

	_result_panel = get_node_or_null("UILayer/HUD/ResultPanel") as Panel
	_result_title = get_node_or_null("UILayer/HUD/ResultPanel/Title") as Label
	_result_subtitle = get_node_or_null("UILayer/HUD/ResultPanel/Subtitle") as Label
	_result_badge = get_node_or_null("UILayer/HUD/ResultPanel/Badge") as Control
	_win_next = get_node_or_null("UILayer/HUD/ResultPanel/BtnNext") as Button
	_fail_retry = get_node_or_null("UILayer/HUD/ResultPanel/BtnRetry") as Button
	_fail_ad_slot = get_node_or_null("UILayer/HUD/ResultPanel/BtnAdSlot") as Button
	_fail_ad_clear = get_node_or_null("UILayer/HUD/ResultPanel/BtnAdClear") as Button

	_recovery_panel = get_node_or_null("UILayer/HUD/RecoveryPanel") as Panel
	_recovery_title = get_node_or_null("UILayer/HUD/RecoveryPanel/Title") as Label
	_recovery_subtitle = get_node_or_null("UILayer/HUD/RecoveryPanel/Subtitle") as Label
	_recovery_badge = get_node_or_null("UILayer/HUD/RecoveryPanel/Badge") as Control
	_btn_continue = get_node_or_null("UILayer/HUD/RecoveryPanel/BtnContinue") as Button
	_btn_retry_life = get_node_or_null("UILayer/HUD/RecoveryPanel/BtnRetryLife") as Button
	_btn_refill = get_node_or_null("UILayer/HUD/RecoveryPanel/BtnRefill") as Button


## 把所有默认控件的皮肤统一刷一遍（颜色、圆角、字体、图标）
func _apply_ui_skin() -> void:
	# 顶栏三个胶囊：同族样式（金币 / 关卡 / 生命）
	if _top_left_pill:
		_top_left_pill.add_theme_stylebox_override("panel", UITheme.top_pill(48.0))
	if _top_mid_pill:
		_top_mid_pill.add_theme_stylebox_override("panel", UITheme.top_pill(48.0))
	if _level_label:
		UITheme.style_label(_level_label, 26, UITheme.INK)

	# 金币 / 生命数值
	if _coins_label:
		UITheme.style_label(_coins_label, 26, UITheme.INK)
	if _lives_label:
		UITheme.style_label(_lives_label, 26, UITheme.INK)

	# 金币图标（胶囊左端）
	_coin_glyph = _spawn_glyph("coin", Vector2(36, 42), 28.0)
	_heart_glyph = _spawn_glyph("heart", Vector2(586, 42), 26.0)
	# 关卡胶囊的旗帜图标
	if _level_flag == null or not is_instance_valid(_level_flag):
		_level_flag = _spawn_glyph("flag", Vector2(186, 26), 30.0)
	# 生命胶囊底板（与金币胶囊对称靠右）
	if _lives_pill == null:
		_lives_pill = Panel.new()
		_lives_pill.name = "LivesPill"
		_lives_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var hud := get_node_or_null("UILayer/HUD")
		if hud:
			hud.add_child(_lives_pill)
			hud.move_child(_lives_pill, 3)
	if _lives_pill:
		_lives_pill.add_theme_stylebox_override("panel", UITheme.top_pill(48.0))
		_lives_pill.position = Vector2(570, 18)
		_lives_pill.size = Vector2(132, 48)

	# 道具按钮：加箱（金色）/ 砸板（蓝灰）
	if _btn_extra_box:
		UITheme.style_button(_btn_extra_box, UITheme.GOLD, 26, 5)
		_btn_extra_box.add_theme_font_size_override("font_size", 24)
		_attach_glyph(_btn_extra_box, "plus", Color(1, 1, 1, 0.95), Vector2(30, 28), 22.0)
	if _btn_hammer:
		UITheme.style_button(_btn_hammer, UITheme.SLATE, 26, 5)
		_btn_hammer.add_theme_font_size_override("font_size", 24)
		_attach_glyph(_btn_hammer, "hammer", Color.WHITE, Vector2(672, 28), 24.0)

	# 弹窗卡片
	if _result_panel:
		_result_panel.add_theme_stylebox_override("panel", UITheme.card(UITheme.CARD, 34, 3, UITheme.CARD_EDGE))
	if _recovery_panel:
		_recovery_panel.add_theme_stylebox_override("panel", UITheme.card(UITheme.CARD, 34, 3, UITheme.CARD_EDGE))

	if _result_title:
		UITheme.style_label(_result_title, 44, UITheme.INK)
	if _result_subtitle:
		UITheme.style_label(_result_subtitle, 30, UITheme.GOLD_DEEP)
	if _recovery_title:
		UITheme.style_label(_recovery_title, 42, UITheme.INK)
	if _recovery_subtitle:
		UITheme.style_label(_recovery_subtitle, 24, UITheme.INK_SOFT)

	# 弹窗按钮配色：主行动=青绿，广告=金色，次要=描边灰
	if _win_next:
		UITheme.style_button(_win_next, UITheme.TEAL, 28, 6)
		_win_next.add_theme_font_size_override("font_size", 32)
	if _fail_retry:
		UITheme.style_button(_fail_retry, UITheme.SLATE, 28, 6)
		_fail_retry.add_theme_font_size_override("font_size", 32)
	if _fail_ad_slot:
		UITheme.style_button(_fail_ad_slot, UITheme.GOLD, 26, 5)
		_fail_ad_slot.add_theme_font_size_override("font_size", 26)
	if _fail_ad_clear:
		UITheme.style_button(_fail_ad_clear, UITheme.GOLD, 26, 5)
		_fail_ad_clear.add_theme_font_size_override("font_size", 26)
	if _btn_continue:
		UITheme.style_button(_btn_continue, UITheme.TEAL, 28, 6)
		_btn_continue.add_theme_font_size_override("font_size", 30)
	if _btn_retry_life:
		UITheme.style_button(_btn_retry_life, UITheme.SLATE, 26, 5)
		_btn_retry_life.add_theme_font_size_override("font_size", 24)
	if _btn_refill:
		UITheme.style_button(_btn_refill, UITheme.GOLD, 26, 5)
		_btn_refill.add_theme_font_size_override("font_size", 24)

	# 弹窗按钮上的图标
	if _fail_ad_slot:
		_attach_glyph(_fail_ad_slot, "play", Color.WHITE, Vector2(56, 28), 22.0)
	if _fail_ad_clear:
		_attach_glyph(_fail_ad_clear, "play", Color.WHITE, Vector2(56, 28), 22.0)
	if _btn_continue:
		_attach_glyph(_btn_continue, "play", Color.WHITE, Vector2(64, 32), 26.0)
	if _btn_refill:
		_attach_glyph(_btn_refill, "heart", Color.WHITE, Vector2(60, 28), 24.0)

	# 提示文案本地化
	if _btn_extra_box:
		_btn_extra_box.text = "加箱"
	if _btn_hammer:
		_btn_hammer.text = "砸板"
	if _fail_ad_slot:
		_fail_ad_slot.text = "加一个孔位"
	if _fail_ad_clear:
		_fail_ad_clear.text = "清空暂存孔"
	if _btn_continue:
		_btn_continue.text = "看广告继续"
	if _btn_retry_life:
		_btn_retry_life.text = "重试（消耗 1 生命）"
	if _btn_refill:
		_btn_refill.text = "补满生命"
	if _win_next:
		_win_next.text = "下一关"
	if _fail_retry:
		_fail_retry.text = "重试"

	# 弹窗顶部徽章：过关=星星，失败挽回=爱心（"帮你一把"的语气，
	# 比播放三角更贴合挽回页的语义）
	if _result_badge:
		_fill_badge(_result_badge, "star", UITheme.GOLD)
	if _recovery_badge:
		_fill_badge(_recovery_badge, "heart", UITheme.CORAL)


## 给弹窗徽章位置填一个矢量图标
func _fill_badge(holder: Control, kind: String, tint: Color) -> void:
	if holder == null:
		return
	for c in holder.get_children():
		c.queue_free()
	var glyph := UIIcons.Glyph.new()
	glyph.kind = kind
	glyph.tint = tint
	var s := minf(holder.size.x, holder.size.y)
	glyph.size = s * 0.78
	holder.add_child(glyph)
	glyph.position = holder.size * 0.5
	# 徽章底圆：双层（浅底 + 深底），增加质感
	var ring := Control.new()
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(ring)
	ring.set_anchors_preset(Control.PRESET_FULL_RECT)


func _spawn_glyph(kind: String, pos: Vector2, size: float) -> Node2D:
	var hud := get_node_or_null("UILayer/HUD")
	if hud == null:
		return null
	var holder := Control.new()
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.position = pos - Vector2(size, size) * 0.5
	holder.size = Vector2(size, size)
	hud.add_child(holder)
	var glyph := UIIcons.Glyph.new()
	glyph.kind = kind
	glyph.size = size
	holder.add_child(glyph)
	glyph.position = Vector2(size, size) * 0.5
	return glyph


func _attach_glyph(btn: Button, kind: String, tint: Color, pos: Vector2, size: float) -> void:
	if btn == null:
		return
	var glyph := UIIcons.Glyph.new()
	glyph.kind = kind
	glyph.tint = tint
	glyph.size = size
	glyph.position = pos
	btn.add_child(glyph)


func _start_level(level_id: int) -> void:
	current_level = level_id
	_hide_fail_panels()
	if _level_label:
		_level_label.text = "第 %d 关" % current_level
	_refresh_economy_labels()
	level_loader.load_level(current_level)
	_refresh_toolboxes()

func _refresh_economy_labels() -> void:
	if _coins_label:
		_coins_label.text = "%d" % SaveManager.get_coins()
	if _lives_label:
		_lives_label.text = "%d" % SaveManager.get_lives()

func _refresh_toolboxes() -> void:
	var boxes := jam_manager.active_toolboxes
	for i in range(_box_roots.size()):
		var root := _box_roots[i]
		if i < boxes.size():
			if root:
				root.show()
			_refresh_one_box(boxes, i, root)
		else:
			if root:
				root.hide()
	_layout_toolboxes(boxes.size())
	if _btn_extra_box:
		_btn_extra_box.visible = jam_manager.max_active_boxes < 4


## 工具箱卡片按可见数量重新排布并居中。
## 场景里 4 个卡位是按 4 个箱子排的，实际常见只有 2~3 个，
## 不重排就会挤在左边、右边留一大片空，看起来很歪。
func _layout_toolboxes(count: int) -> void:
	if count <= 0:
		return
	var card_w := 160.0
	var gap := 12.0
	# 可用宽度：留 18px 边距
	var avail := 720.0 - 36.0
	# 卡片超过可用宽度就等比缩小间距，最小留 6px
	var total := card_w * count + gap * (count - 1)
	if total > avail:
		gap = maxf(6.0, (avail - card_w * count) / float(count - 1))
		total = card_w * count + gap * (count - 1)
	var start_x := (720.0 - total) * 0.5
	for i in range(mini(count, _box_roots.size())):
		var root := _box_roots[i]
		if root == null:
			continue
		var card: Node2D = root
		# 卡片以自身中心为锚点，位置要减去半个卡宽
		card.position = Vector2(start_x + card_w * 0.5 + i * (card_w + gap), 156.0)

func _refresh_one_box(boxes: Array, idx: int, card: Node2D) -> void:
	if idx >= boxes.size() or card == null:
		return
	var box: Dictionary = boxes[idx]
	# 新卡片：一次把颜色/形状/计数交给 box_card 自己画
	if card.has_method("set_data"):
		card.set_data(
			str(box.get("color", "none")),
			str(box.get("shape", "circle")),
			int(box.get("count", 0)),
			int(box.get("capacity", 3))
		)

func _on_hammer_mode_changed(active: bool) -> void:
	if _btn_hammer:
		_btn_hammer.text = "点一块木板" if active else "砸板"
		UITheme.style_button(_btn_hammer, UITheme.CORAL if active else UITheme.SLATE, 26, 5)
		_btn_hammer.add_theme_font_size_override("font_size", 24)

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
	if _scrim:
		_scrim.hide()

func _show_scrim() -> void:
	if _scrim == null:
		return
	# 遮罩必须压在所有弹窗之下：把它移到 HUD 的最底部
	var hud := get_node_or_null("UILayer/HUD")
	if hud:
		hud.move_child(_scrim, 0)
	_scrim.show()
	_scrim.modulate.a = 0.0
	var t := create_tween()
	t.tween_property(_scrim, "modulate:a", 1.0, 0.14)

func _show_fail_panel() -> void:
	if _result_panel:
		_result_panel.hide()
	if _recovery_panel:
		_show_scrim()
		if _recovery_title:
			_recovery_title.text = "需要帮忙？"
		if _recovery_subtitle:
			_recovery_subtitle.text = "看个短视频，继续这一关"
		if _btn_continue:
			_btn_continue.show()
		if _btn_retry_life:
			_btn_retry_life.show()
		if _btn_refill:
			_btn_refill.visible = SaveManager.get_lives() <= 0
		_recovery_panel.show()
		JuiceFX.pop(_recovery_panel, 0.8)
	elif _result_panel:
		_show_scrim()
		if _result_title:
			_result_title.text = "孔位塞满了"
		if _result_subtitle:
			_result_subtitle.text = "试试看广告救一下这一关"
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
	_show_scrim()
	if _result_title:
		_result_title.text = "过关！"
	if _result_subtitle:
		_result_subtitle.text = "金币 +%d" % reward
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
			_recovery_title.text = "生命不够了"
		if _recovery_subtitle:
			_recovery_subtitle.text = "看个短视频补满，继续闯关"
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
