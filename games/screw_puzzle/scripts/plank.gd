extends RigidBody2D
class_name Plank
## 分层木板刚体。保留真实物理钟摆效果（仅剩一颗螺丝时绕 PinJoint 自然垂摆，
## 拆掉最后一颗螺丝后自然掉落）；禁用同层木板互碰，避免掉落板卡在同层未拆板上。
## C-route 升级：半透明亚克力质感（alpha ~0.70 + 程序化高光边框 Line2D）、锁定木板金色边框、
## 以及木板摆动/掉落退树时通过 "screws" 组轻量刷新下层螺丝遮挡状态。

@export var layer_index: int = 1
@export var plank_color: Color = Color("#E6A23C")

var is_locked: bool = false
var key_screw_index: int = -1

@onready var _visual: Polygon2D = $Visual
var _rim_line: Line2D = null
var _occlusion_refresh_timer: float = 0.0

func _ready() -> void:
	add_to_group("planks")
	apply_layer_physics(layer_index)
	_ensure_rim_line()
	_apply_visual()

func apply_layer_physics(idx: int) -> void:
	layer_index = clampi(idx, 1, 5)
	z_index = layer_index * 10

	collision_layer = 0
	collision_mask = 0
	# 木板占据 Layer 2~6（idx+1），只与 Layer 1 边界碰撞，避免同层掉落板卡住
	set_collision_layer_value(layer_index + 1, true)
	set_collision_mask_value(1, true)

	gravity_scale = 1.0
	linear_damp = 0.6
	angular_damp = 1.2

func register_screw() -> void:
	# 保留为空实现以兼容 screw.gd 调用；不冻结刚体，保持单螺丝钟摆物理效果
	pass

func unregister_screw() -> void:
	# 保留为空实现以兼容 screw.gd 调用；不冻结刚体，保持单螺丝钟摆物理效果
	pass

func set_plank_color(c: Color) -> void:
	plank_color = c
	_apply_visual()

func set_locked(locked: bool) -> void:
	is_locked = locked
	_apply_visual()

func _ensure_rim_line() -> void:
	if _rim_line != null or not is_instance_valid(_visual):
		return
	var poly := _visual.polygon
	if poly.size() < 3:
		return
	_rim_line = Line2D.new()
	_rim_line.name = "AcrylicRim"
	_rim_line.closed = true
	_rim_line.antialiased = true
	_rim_line.joint_mode = Line2D.LINE_JOINT_ROUND
	_rim_line.points = poly
	add_child(_rim_line)

func _apply_visual() -> void:
	if is_instance_valid(_visual):
		# 半透明亚克力质感：保留色相，alpha 0.70 透出下层轮廓
		_visual.color = Color(plank_color.r, plank_color.g, plank_color.b, 0.70)
	_ensure_rim_line()
	if is_instance_valid(_rim_line):
		if is_locked:
			# 锁定状态：金色醒目边框
			_rim_line.width = 4.5
			_rim_line.default_color = Color(1.0, 0.84, 0.2, 0.95)
		else:
			# 普通亚克力高光描边
			_rim_line.width = 2.8
			var rim := plank_color.lightened(0.55)
			_rim_line.default_color = Color(rim.r, rim.g, rim.b, 0.85)

func _integrate_forces(_state: PhysicsDirectBodyState2D) -> void:
	pass

func _process(delta: float) -> void:
	# 木板滑落/摆动过程中节流刷新遮挡，让下层露出的螺丝及时恢复高亮
	if linear_velocity.length_squared() > 900.0 or absf(angular_velocity) > 0.35:
		_occlusion_refresh_timer += delta
		if _occlusion_refresh_timer >= 0.15:
			_occlusion_refresh_timer = 0.0
			_request_occlusion_refresh()
	# 掉出竖屏底部后释放
	if global_position.y > 1400.0:
		queue_free()

func _exit_tree() -> void:
	# 遮挡刷新策略：所有螺丝加入 "screws" 组；木板移出场景树时延迟通知组内螺丝重算遮挡。
	# 使用 GROUP_CALL_DEFERRED 自动规避切关 teardown 期间访问已释放节点的问题。
	_request_occlusion_refresh()

func _request_occlusion_refresh() -> void:
	var tree := get_tree()
	if tree != null:
		tree.call_group_flags(SceneTree.GROUP_CALL_DEFERRED, "screws", "refresh_occlusion")
