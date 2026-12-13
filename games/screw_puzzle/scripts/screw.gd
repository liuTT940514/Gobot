extends Area2D
class_name Screw
## 螺丝：点击拧出、遮挡防呆、PinJoint2D 绑定、飞行动画。
## 颜色从 GameConfig 读取（Autoload），避免与 ScrewJamManager 形成 class_name 循环引用。

signal clicked(screw: Screw)

@export var screw_color: String = "red"
@export var screw_radius: float = 18.0

var is_pinned: bool = true
var max_bound_layer: int = 0
var active_joints: Array[PinJoint2D] = []
var in_temp_slot: bool = false

var _base_x: float = 0.0
var _shake_tween: Tween = null

func _ready() -> void:
	input_event.connect(_on_input_event)
	# 螺丝 Area2D 放在 Layer 7，只检测点击，不与木板碰撞
	collision_layer = 1 << 6
	collision_mask = 1 << 6
	monitoring = true
	monitorable = true
	input_pickable = true
	_base_x = position.x
	z_index = 60
	queue_redraw()

func _draw() -> void:
	# 程序化绘制螺丝帽：底盘 + 高光 + 十字槽，零外部贴图
	var base := GameConfig.color_for(screw_color)
	draw_circle(Vector2.ZERO, screw_radius, base)
	draw_circle(Vector2(-4, -4), screw_radius * 0.42, base.lightened(0.35))
	draw_arc(Vector2.ZERO, screw_radius, 0.0, TAU, 24, base.darkened(0.35), 2.0)
	var slot_color := base.darkened(0.55)
	draw_line(Vector2(-screw_radius * 0.45, 0), Vector2(screw_radius * 0.45, 0), slot_color, 3.0)
	draw_line(Vector2(0, -screw_radius * 0.45), Vector2(0, screw_radius * 0.45), slot_color, 3.0)

func set_color(key: String) -> void:
	screw_color = key
	queue_redraw()

func _on_input_event(_viewport: Node, event: InputEvent, _shape_idx: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		clicked.emit(self)
		get_viewport().set_input_as_handled()

## 显式绑定：由关卡数据直接指定螺丝穿过哪块木板，绕开物理查询的时序问题。
## 这是主路径，稳定可靠。
func bind_to_plank_explicit(plank: Plank, static_board: StaticBody2D, world_root: Node2D) -> void:
	clear_joints()
	_base_x = position.x
	if plank == null:
		return
	max_bound_layer = plank.layer_index
	active_joints.append(_create_joint(static_board, plank, world_root))
	z_index = max_bound_layer * 10 + 5

## 点查询兜底：当关卡数据没有 plank_index 时用。
func bind_to_planks(static_board: StaticBody2D, world_root: Node2D) -> void:
	if active_joints.size() > 0:
		return  # 已显式绑定，不再重复
	clear_joints()
	_base_x = position.x
	max_bound_layer = 0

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
			max_bound_layer = maxi(max_bound_layer, body.layer_index)
			active_joints.append(_create_joint(static_board, body, world_root))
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

## 拧下后飞向工具箱或临时孔位
func fly_to_position(target_global_pos: Vector2) -> void:
	if _shake_tween != null and _shake_tween.is_valid():
		_shake_tween.kill()
		_shake_tween = null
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
