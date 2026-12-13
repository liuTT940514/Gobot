extends Area2D
class_name Screw
## 螺丝：点击拧出、遮挡防呆、PinJoint2D 绑定、飞行动画，以及冰冻/钥匙/炸弹障碍表现。
## 颜色从 GameConfig 读取（Autoload），避免与 ScrewJamManager 形成 class_name 循环引用。

signal clicked(screw: Screw)

@export var screw_color: String = "red"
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

var _base_x: float = 0.0
var _shake_tween: Tween = null

func _ready() -> void:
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

func _process(delta: float) -> void:
	if is_bomb and is_pinned and not in_temp_slot:
		_pulse_time += delta
		var wave := 0.5 + 0.5 * sin(_pulse_time * 7.0)
		var pulse_color := Color(1.0, 0.35 + 0.45 * wave, 0.35 + 0.45 * wave, 1.0)
		if is_occluded:
			modulate = Color(pulse_color.r * 0.55, pulse_color.g * 0.55, pulse_color.b * 0.55, 0.75)
		else:
			modulate = pulse_color

func _draw() -> void:
	# 程序化绘制螺丝帽：底盘 + 高光 + 十字槽，零外部贴图
	var base := GameConfig.color_for(screw_color)
	draw_circle(Vector2.ZERO, screw_radius, base)
	draw_circle(Vector2(-4, -4), screw_radius * 0.42, base.lightened(0.35))
	draw_arc(Vector2.ZERO, screw_radius, 0.0, TAU, 24, base.darkened(0.35), 2.0)
	var slot_color := base.darkened(0.55)
	draw_line(Vector2(-screw_radius * 0.45, 0), Vector2(screw_radius * 0.45, 0), slot_color, 3.0)
	draw_line(Vector2(0, -screw_radius * 0.45), Vector2(0, screw_radius * 0.45), slot_color, 3.0)

	# 钥匙螺丝：金色外环标识
	if is_key_screw and is_pinned:
		draw_arc(Vector2.ZERO, screw_radius + 3.0, 0.0, TAU, 24, Color(1.0, 0.85, 0.2, 0.95), 3.0)

	# 冰冻螺丝：冰蓝光环 + 剩余解冻次数
	if is_frozen and is_pinned:
		draw_circle(Vector2.ZERO, screw_radius, Color(0.55, 0.88, 1.0, 0.45))
		draw_arc(Vector2.ZERO, screw_radius + 2.0, 0.0, TAU, 24, Color(0.75, 0.96, 1.0, 0.95), 2.5)
		_draw_badge_number(str(thaw_left), Color(0.95, 1.0, 1.0, 1.0))

	# 炸弹螺丝：暗红警示环 + 剩余步数
	if is_bomb and is_pinned:
		draw_arc(Vector2.ZERO, screw_radius + 2.5, 0.0, TAU, 24, Color(1.0, 0.2, 0.15, 0.95), 3.0)
		_draw_badge_number(str(maxi(0, _bomb_remaining)), Color(1.0, 0.95, 0.2, 1.0))

func _draw_badge_number(text: String, text_color: Color) -> void:
	var font := ThemeDB.fallback_font
	if font == null:
		return
	var font_size := 15
	var pos := Vector2(-4.5 * text.length(), 5.5)
	draw_string(font, pos + Vector2(1, 1), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(0, 0, 0, 0.85))
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_color)

func set_color(key: String) -> void:
	screw_color = key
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

func is_plank_locked() -> bool:
	return bound_plank != null and is_instance_valid(bound_plank) and bound_plank.is_locked

func _update_visual_state() -> void:
	if not is_pinned or in_temp_slot:
		modulate = Color(1.0, 1.0, 1.0, 1.0)
		return
	if is_occluded:
		if is_frozen:
			modulate = Color(0.45, 0.65, 0.78, 0.75)
		else:
			modulate = Color(0.5, 0.5, 0.5, 0.75)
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
	z_index = max_bound_layer * 10 + 5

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
		z_index = max_bound_layer * 10 + 5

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

## 拧下后飞向工具箱或临时孔位
func fly_to_position(target_global_pos: Vector2) -> void:
	if _shake_tween != null and _shake_tween.is_valid():
		_shake_tween.kill()
		_shake_tween = null
	is_occluded = false
	is_frozen = false
	is_bomb = false
	modulate = Color(1.0, 1.0, 1.0, 1.0)
	queue_redraw()
	z_index = 100
	monitoring = false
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
