# games/screw_puzzle/scripts/screw.gd
extends Area2D
class_name Screw
## 螺丝：点击拧出、遮挡防呆、PinJoint2D 绑定、飞行动画，以及冰冻/钥匙/炸弹/绳索/百叶窗障碍表现。
## 颜色从 GameConfig 读取（Autoload），避免与 ScrewJamManager 形成 class_name 循环引用。

signal clicked(screw: Screw)

@export var screw_color: String = "red"
@export var shape: String = "circle"
@export var screw_radius: float = 18.0

var is_pinned: bool = true
var max_bound_layer: int = 0
var active_joints: Array[PinJoint2D] = []
var in_temp_slot: bool = false

# 关卡元数据与障碍状态
var screw_index: int = -1
var plank_index: int = -1
var bound_plank: Plank = null
var _registered_planks: Array[Plank] = []
var is_occluded: bool = false

var is_frozen: bool = false
var thaw_left: int = 0
var is_key_screw: bool = false

var is_bomb: bool = false
var bomb_fuse: int = 5
var spawn_removal_count: int = 0
var _bomb_remaining: int = 5
var _pulse_time: float = 0.0

# 绳索机制（一拉二）
var rope_partner_index: int = -1
var rope_partner: Screw = null
var _rope_line: Line2D = null

# 百叶窗机制（每步开合交替）
var is_shutter: bool = false
var shutter_phase: int = 0
var _shutter_open: bool = true

var _base_x: float = 0.0
var _shake_tween: Tween = null

func _ready() -> void:
	shape = GameConfig.normalize_shape(shape)
	add_to_group("screws")
	input_event.connect(_on_input_event)
	# 螺丝 Area2D 放在 Layer 7，只检测点击，不与木板碰撞
	collision_layer = 1 << 6
	collision_mask = 1 << 6
	monitoring = true
	monitorable = true
	input_pickable = true
	_base_x = position.x
	z_index = 60
	_update_visual_state()
	queue_redraw()

func _exit_tree() -> void:
	_clear_rope_line()

func _process(delta: float) -> void:
	if is_bomb and is_pinned and not in_temp_slot:
		_pulse_time += delta
		var wave := 0.5 + 0.5 * sin(_pulse_time * 7.0)
		var pulse_color := Color(1.0, 0.35 + 0.45 * wave, 0.35 + 0.45 * wave, 1.0)
		if is_occluded or (is_shutter and not _shutter_open):
			modulate = Color(pulse_color.r * 0.55, pulse_color.g * 0.55, pulse_color.b * 0.55, 0.75)
		else:
			modulate = pulse_color

	_update_rope_line()

func _draw() -> void:
	# 程序化绘制螺丝帽：按形状绘制底盘与外轮廓 + 高光 + 十字槽，零外部贴图
	var base := GameConfig.color_for(screw_color)
	var norm_shape := GameConfig.normalize_shape(shape)
	var outline_color := base.darkened(0.42)
	var highlight_color := base.lightened(0.40)
	var mid_color := base.darkened(0.06)

	# 投影：让螺丝从木板上"浮"起来，层次更清楚
	_draw_shadow()

	match norm_shape:
		"square":
			var half := screw_radius * 0.90
			var rect := Rect2(-half, -half, half * 2.0, half * 2.0)
			# 底板（深一档，做金属厚度）
			draw_rect(Rect2(-half, -half + 3.0, half * 2.0, half * 2.0), mid_color.darkened(0.30), true)
			draw_rect(rect, base, true)
			# 斜向渐变感：左上高光块 + 右下暗块
			draw_rect(Rect2(-half * 0.78, -half * 0.78, half * 0.74, half * 0.74), highlight_color, true)
			draw_rect(Rect2(half * 0.10, half * 0.10, half * 0.70, half * 0.70), mid_color, true)
			draw_rect(rect, outline_color, false, 2.5)
		"triangle":
			var p_top := Vector2(0.0, -screw_radius * 1.10)
			var p_right := Vector2(screw_radius * 1.00, screw_radius * 0.84)
			var p_left := Vector2(-screw_radius * 1.00, screw_radius * 0.84)
			var tri := PackedVector2Array([p_top, p_right, p_left])
			var tri_low := PackedVector2Array([
				p_top + Vector2(0, 3), p_right + Vector2(0, 3), p_left + Vector2(0, 3)
			])
			draw_colored_polygon(tri_low, mid_color.darkened(0.32))
			draw_colored_polygon(tri, base)
			draw_colored_polygon(
				PackedVector2Array([
					p_top.lerp(p_left, 0.22), p_top.lerp(p_right, 0.22),
					p_top.lerp(p_right, 0.52), p_top.lerp(p_left, 0.52),
				]),
				highlight_color
			)
			draw_polyline(PackedVector2Array([p_top, p_right, p_left, p_top]), outline_color, 2.5, true)
		_:
			# 圆形：底部深色环 + 主色盘 + 顶部高光弧
			draw_circle(Vector2(0, 2.5), screw_radius * 1.02, mid_color.darkened(0.34))
			draw_circle(Vector2.ZERO, screw_radius, base)
			draw_circle(Vector2(screw_radius * 0.30, screw_radius * 0.34), screw_radius * 0.72, mid_color)
			draw_arc(Vector2.ZERO, screw_radius * 0.72, 0.0, TAU, 26, highlight_color, screw_radius * 0.26)
			draw_arc(Vector2.ZERO, screw_radius, 0.0, TAU, 28, outline_color, 2.5)

	var slot_color := base.darkened(0.60)
	# 被上层板压住时，在本体外围补一圈浅色轮廓：
	# modulate 会把描边一起压暗，没有这圈轮廓，被压住的螺丝会整个融进木板，
	# 玩家就看不出「那里还有一颗螺丝」——可解性提示会丢失。
	if is_occluded and is_pinned:
		_draw_fog_outline(norm_shape, screw_radius)
	# 十字槽：一深一浅做出凹槽感
	draw_line(Vector2(-screw_radius * 0.46, 1.5), Vector2(screw_radius * 0.46, 1.5), slot_color.lightened(0.18), 3.0)
	draw_line(Vector2(1.5, -screw_radius * 0.46), Vector2(1.5, screw_radius * 0.46), slot_color.lightened(0.18), 3.0)
	draw_line(Vector2(-screw_radius * 0.46, 0), Vector2(screw_radius * 0.46, 0), slot_color, 3.0)
	draw_line(Vector2(0, -screw_radius * 0.46), Vector2(0, screw_radius * 0.46), slot_color, 3.0)

	# 绳索锚点标识：暖棕绳结外圈
	if has_active_rope() and is_pinned:
		draw_arc(Vector2.ZERO, screw_radius + 1.5, 0.0, TAU, 24, Color(0.86, 0.65, 0.32, 0.95), 2.5)

	# 钥匙螺丝：金色外环标识
	if is_key_screw and is_pinned:
		draw_arc(Vector2.ZERO, screw_radius + 3.0, 0.0, TAU, 24, Color(1.0, 0.85, 0.2, 0.95), 3.0)

	# 冰冻螺丝：冰蓝光环 + 剩余解冻次数（徽章挂在右上角，不遮挡螺丝本体）
	if is_frozen and is_pinned:
		draw_circle(Vector2.ZERO, screw_radius, Color(0.55, 0.88, 1.0, 0.45))
		draw_arc(Vector2.ZERO, screw_radius + 2.0, 0.0, TAU, 24, Color(0.75, 0.96, 1.0, 0.95), 2.5)
		_draw_badge_at(Vector2(screw_radius * 0.82, -screw_radius * 0.82), str(thaw_left), Color(0.95, 1.0, 1.0, 1.0))

	# 炸弹螺丝：暗红警示环 + 剩余步数（徽章挂在右上角）
	if is_bomb and is_pinned:
		draw_arc(Vector2.ZERO, screw_radius + 2.5, 0.0, TAU, 24, Color(1.0, 0.2, 0.15, 0.95), 3.0)
		_draw_badge_at(Vector2(screw_radius * 0.82, -screw_radius * 0.82), str(maxi(0, _bomb_remaining)), Color(1.0, 0.95, 0.2, 1.0))

	# 百叶窗螺丝：开启时显示亮金属框，关闭时绘制深灰百叶遮罩
	if is_shutter and is_pinned:
		if _shutter_open:
			draw_arc(Vector2.ZERO, screw_radius + 2.5, -0.6, 0.6, 10, Color(0.85, 0.95, 1.0, 0.95), 3.0)
			draw_arc(Vector2.ZERO, screw_radius + 2.5, PI - 0.6, PI + 0.6, 10, Color(0.85, 0.95, 1.0, 0.95), 3.0)
		else:
			draw_circle(Vector2.ZERO, screw_radius, Color(0.16, 0.18, 0.22, 0.82))
			var slat_color := Color(0.55, 0.60, 0.68, 0.95)
			for offset_y in [-9.0, -3.0, 3.0, 9.0]:
				var half_w := sqrt(maxf(0.0, screw_radius * screw_radius - offset_y * offset_y)) * 0.88
				draw_line(Vector2(-half_w, offset_y), Vector2(half_w, offset_y), slat_color, 2.5)
			draw_arc(Vector2.ZERO, screw_radius + 2.0, 0.0, TAU, 24, Color(0.45, 0.50, 0.58, 0.95), 2.5)

func _draw_shadow() -> void:
	# 螺丝落在木板上的软投影（椭圆），让螺丝有厚度
	var c := Vector2(2.0, 4.0)
	if norm_shape_is_square():
		draw_rect(Rect2(c - Vector2(screw_radius * 0.86, screw_radius * 0.72), Vector2(screw_radius * 1.72, screw_radius * 1.44)), Color(0, 0, 0, 0.18), true)
	elif norm_shape_is_triangle():
		draw_colored_polygon(PackedVector2Array([
			c + Vector2(0, -screw_radius * 0.85),
			c + Vector2(screw_radius * 0.86, screw_radius * 0.66),
			c + Vector2(-screw_radius * 0.86, screw_radius * 0.66),
		]), Color(0, 0, 0, 0.16))
	else:
		draw_circle(c, screw_radius * 0.96, Color(0, 0, 0, 0.18))

func norm_shape_is_square() -> bool:
	return GameConfig.normalize_shape(shape) == "square"

func norm_shape_is_triangle() -> bool:
	return GameConfig.normalize_shape(shape) == "triangle"

func _draw_badge_number(text: String, text_color: Color) -> void:
	_draw_badge_at(Vector2.ZERO, text, text_color)

## 被上层板压住时，在螺丝外围补一圈浅色轮廓。
## 让「雾里的螺丝」依然认得出来，同时暗示它埋在下面、暂时点不到。
func _draw_fog_outline(norm_shape: String, r: float) -> void:
	var fog := Color(1.0, 1.0, 1.0, 0.55)
	match norm_shape:
		"square":
			var half := r * 0.90
			draw_rect(Rect2(-half, -half, half * 2.0, half * 2.0), fog, false, 3.0)
		"triangle":
			var p_top := Vector2(0.0, -r * 1.10)
			var p_right := Vector2(r * 1.00, r * 0.84)
			var p_left := Vector2(-r * 1.00, r * 0.84)
			draw_polyline(PackedVector2Array([p_top, p_right, p_left, p_top]), fog, 3.0, true)
		_:
			draw_arc(Vector2.ZERO, r, 0.0, TAU, 28, fog, 3.0)


## 在指定位置画一个带底的小数字徽章（深色圆底 + 白描边，任何颜色上都清晰）
func _draw_badge_at(center: Vector2, text: String, text_color: Color) -> void:
	var font := ThemeDB.fallback_font
	if font == null:
		return
	var font_size := 16
	var badge_r := screw_radius * 0.46
	draw_circle(center, badge_r + 2.0, Color(0.08, 0.10, 0.14, 0.88))
	draw_arc(center, badge_r + 2.0, 0.0, TAU, 24, Color(1, 1, 1, 0.78), 2.0)
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var pos := center + Vector2(-text_size.x * 0.5, font_size * 0.36)
	draw_string(font, pos + Vector2(1, 1), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(0, 0, 0, 0.9))
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_color)

func set_color(key: String) -> void:
	screw_color = key
	queue_redraw()

func set_shape(s) -> void:
	shape = GameConfig.normalize_shape(s)
	queue_redraw()

func set_occluded(v: bool) -> void:
	if is_occluded == v:
		return
	is_occluded = v
	_update_visual_state()

func refresh_occlusion() -> void:
	if not is_pinned or in_temp_slot or not is_inside_tree():
		return
	set_occluded(is_blocked_by_upper_plank())

func set_frozen(frozen: bool, thaw_count: int = 2) -> void:
	is_frozen = frozen
	thaw_left = maxi(1, thaw_count) if frozen else 0
	_update_visual_state()
	queue_redraw()

func decrement_thaw() -> void:
	if not is_frozen or not is_pinned:
		return
	thaw_left = maxi(0, thaw_left - 1)
	if thaw_left <= 0:
		is_frozen = false
		AudioManager.play("thaw")
	_update_visual_state()
	queue_redraw()

func set_key_screw(v: bool) -> void:
	is_key_screw = v
	queue_redraw()

func set_bomb(bomb: bool, fuse: int = 5, current_removals: int = 0) -> void:
	is_bomb = bomb
	bomb_fuse = maxi(3, fuse)
	spawn_removal_count = current_removals
	_bomb_remaining = bomb_fuse
	_pulse_time = 0.0
	_update_visual_state()
	queue_redraw()

## 更新炸弹倒计时，返回 true 表示倒计时归零触发爆炸
func update_bomb_countdown(current_removals: int) -> bool:
	if not is_bomb or not is_pinned:
		return false
	var elapsed := current_removals - spawn_removal_count
	_bomb_remaining = bomb_fuse - elapsed
	queue_redraw()
	return elapsed >= bomb_fuse

func set_rope_partner(partner: Screw, partner_idx: int, rope_parent: Node2D = null) -> void:
	rope_partner = partner
	rope_partner_index = partner_idx
	_clear_rope_line()
	# 每对绳索只由索引较小的一端创建 Line2D，避免重复绘制
	if partner != null and screw_index >= 0 and screw_index < partner_idx and rope_parent != null:
		_rope_line = Line2D.new()
		_rope_line.width = 5.0
		_rope_line.default_color = Color(0.86, 0.65, 0.32, 0.92)
		_rope_line.begin_cap_mode = Line2D.LINE_CAP_ROUND
		_rope_line.end_cap_mode = Line2D.LINE_CAP_ROUND
		_rope_line.z_index = 480
		rope_parent.add_child(_rope_line)
		_update_rope_line()
	queue_redraw()

func has_active_rope() -> bool:
	return rope_partner != null and is_instance_valid(rope_partner) and rope_partner.is_pinned and not rope_partner.in_temp_slot

func _update_rope_line() -> void:
	if _rope_line == null or not is_instance_valid(_rope_line):
		return
	if not is_pinned or in_temp_slot or not has_active_rope():
		_clear_rope_line()
		return
	var parent_node := _rope_line.get_parent() as Node2D
	if parent_node == null:
		return
	_rope_line.points = PackedVector2Array([
		parent_node.to_local(global_position),
		parent_node.to_local(rope_partner.global_position),
	])

func _clear_rope_line() -> void:
	if _rope_line != null and is_instance_valid(_rope_line):
		_rope_line.queue_free()
	_rope_line = null

func set_shutter(enabled: bool, phase: int = 0, current_removals: int = 0) -> void:
	is_shutter = enabled
	shutter_phase = phase & 1
	_shutter_open = is_shutter_open(current_removals)
	_update_visual_state()
	queue_redraw()

func is_shutter_open(current_removals: int) -> bool:
	if not is_shutter:
		return true
	return ((current_removals + shutter_phase) % 2) == 0

func update_shutter_state(current_removals: int) -> void:
	if not is_shutter or not is_pinned or in_temp_slot:
		return
	var now_open := is_shutter_open(current_removals)
	if now_open != _shutter_open:
		_shutter_open = now_open
		_update_visual_state()
		queue_redraw()

func is_plank_locked() -> bool:
	return bound_plank != null and is_instance_valid(bound_plank) and bound_plank.is_locked

func _update_visual_state() -> void:
	if not is_pinned or in_temp_slot:
		modulate = Color(1.0, 1.0, 1.0, 1.0)
		return
	if is_shutter and not _shutter_open:
		modulate = Color(0.58, 0.62, 0.68, 0.92)
		return
	if is_occluded:
		# 被上层板压住的螺丝要"沉下去"：压暗 + 去饱和，
		# 但不能压到接近木板色，否则玩家会以为那里根本没有螺丝，
		# 也就不知道该去拆哪块板——这是可解性提示，不能丢。
		# 保留 0.78 以上的亮度和轮廓线，足够认出"这是一颗螺丝"。
		if is_frozen:
			modulate = Color(0.60, 0.70, 0.82, 0.86)
		else:
			modulate = Color(0.72, 0.72, 0.76, 0.88)
	elif is_frozen:
		modulate = Color(0.75, 0.92, 1.0, 1.0)
	else:
		modulate = Color(1.0, 1.0, 1.0, 1.0)

func _on_input_event(_viewport: Node, event: InputEvent, _shape_idx: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		clicked.emit(self)
		get_viewport().set_input_as_handled()

## 显式绑定：由关卡数据直接指定螺丝穿过哪块木板，绕开物理查询的时序问题。
## 这是主路径，稳定可靠。
func bind_to_plank_explicit(plank: Plank, static_board: StaticBody2D, world_root: Node2D) -> void:
	clear_joints()
	_base_x = position.x
	bound_plank = plank
	if plank == null:
		return
	max_bound_layer = plank.layer_index
	active_joints.append(_create_joint(static_board, plank, world_root))
	plank.register_screw()
	_registered_planks.append(plank)
	z_index = _layer_z(max_bound_layer)

## 点查询兜底：当关卡数据没有 plank_index 时用。
func bind_to_planks(static_board: StaticBody2D, world_root: Node2D) -> void:
	if active_joints.size() > 0:
		return  # 已显式绑定，不再重复
	clear_joints()
	_base_x = position.x
	max_bound_layer = 0
	bound_plank = null

	var space_state := get_world_2d().direct_space_state
	var query := PhysicsPointQueryParameters2D.new()
	query.position = global_position
	query.collide_with_bodies = true
	query.collide_with_areas = false
	# 木板在 Layer 2~6（bit 1~5）
	query.collision_mask = (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 5)

	var results := space_state.intersect_point(query, 32)
	for hit in results:
		var body = hit["collider"]
		if body is Plank:
			if body.layer_index >= max_bound_layer:
				bound_plank = body
			max_bound_layer = maxi(max_bound_layer, body.layer_index)
			active_joints.append(_create_joint(static_board, body, world_root))
			body.register_screw()
			_registered_planks.append(body)
	if active_joints.size() > 0:
		z_index = _layer_z(max_bound_layer)

## 同一层上的多颗螺丝需要互相区分前后顺序，否则会互相穿插。
## 用 screw_index 做微调：层号 * 100 + 索引，保证「越靠上层越靠前，
## 同层内靠后生成的螺丝画在上面」，视觉上不会糊成一团。
func _layer_z(layer: int) -> int:
	return layer * 100 + clampi(screw_index, 0, 60)

func _create_joint(static_board: StaticBody2D, plank: Plank, world_root: Node2D) -> PinJoint2D:
	var joint := PinJoint2D.new()
	# 先设置锚点局部坐标与关节属性，再加入场景树并最后绑定 node_a/node_b，避免 (0,0) 锚点偏移炸飞
	joint.position = world_root.to_local(global_position)
	joint.softness = 0.0
	joint.disable_collision = true
	world_root.add_child(joint)
	joint.node_a = static_board.get_path()
	joint.node_b = plank.get_path()
	return joint

## 更高层木板是否压在螺丝上（防呆：看着能点却点不动的元凶）
func is_blocked_by_upper_plank() -> bool:
	var space_state := get_world_2d().direct_space_state
	var query := PhysicsPointQueryParameters2D.new()
	query.position = global_position
	query.collide_with_bodies = true
	query.collide_with_areas = false
	query.collision_mask = (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 5)

	for hit in space_state.intersect_point(query, 32):
		var body = hit["collider"]
		if body is Plank and body.layer_index > max_bound_layer:
			return true
	return false

func clear_joints() -> void:
	for joint in active_joints:
		if is_instance_valid(joint):
			joint.queue_free()
	active_joints.clear()
	for plank in _registered_planks:
		if is_instance_valid(plank):
			plank.unregister_screw()
	_registered_planks.clear()
	_clear_rope_line()

## 拧下后飞向工具箱或临时孔位
func fly_to_position(target_global_pos: Vector2) -> void:
	if _shake_tween != null and _shake_tween.is_valid():
		_shake_tween.kill()
		_shake_tween = null
	_clear_rope_line()
	is_occluded = false
	is_frozen = false
	is_bomb = false
	is_shutter = false
	modulate = Color(1.0, 1.0, 1.0, 1.0)
	queue_redraw()
	z_index = 100
	monitoring = false

	# 棋盘整体带缩放（BoardContainer.scale），飞行前先脱离缩放父级，
	# 否则螺丝会带着缩放系数飞到工具箱/托盘，尺寸和旋转中心都会不对。
	var flight_root: Node = get_tree().current_scene
	if flight_root == null:
		flight_root = get_parent()
	if flight_root != null and get_parent() != flight_root:
		var keep_pos := global_position
		remove_child(self)
		flight_root.add_child(self)
		global_position = keep_pos
		scale = Vector2.ONE

	var tween := create_tween().set_parallel(true)
	tween.tween_property(self, "global_position", target_global_pos, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(self, "rotation_degrees", rotation_degrees + 360.0, 0.22)
	tween.tween_property(self, "scale", Vector2(0.85, 0.85), 0.22)
	await tween.finished

func play_blocked_shake() -> void:
	if _shake_tween != null and _shake_tween.is_valid():
		_shake_tween.kill()
	position.x = _base_x
	_shake_tween = create_tween()
	_shake_tween.tween_property(self, "position:x", _base_x - 6.0, 0.04)
	_shake_tween.tween_property(self, "position:x", _base_x + 6.0, 0.04)
	_shake_tween.tween_property(self, "position:x", _base_x, 0.04)

## 冰冻被拒时的短促震颤 + 冰蓝闪烁反馈
func play_frozen_shake() -> void:
	play_blocked_shake()
	var flash := create_tween()
	flash.tween_property(self, "modulate", Color(0.5, 0.95, 1.0, 1.0), 0.05)
	flash.tween_callback(_update_visual_state)
