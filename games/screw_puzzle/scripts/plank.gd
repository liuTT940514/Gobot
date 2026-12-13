extends RigidBody2D
class_name Plank
## 分层木板刚体。
## 物理策略（2026-12-13 修正）：
##   旧实现里木板之间会互相碰撞挤压，关卡一开局整堆板就塌成一团，
##   玩家根本看不清有几层板。现在改为「板与板互不碰撞」，
##   每块板只和左侧/右侧/顶部边界（StaticBoard 的墙）碰撞，
##   靠 PinJoint 挂在静态点上，因此：
##     · 多层板保持生成时的错落排布，不再互相推挤塌陷
##     · 只剩最后一颗螺丝时仍可绕 PinJoint 自然垂摆
##     · 最后一颗螺丝拧掉后整块板自然掉落出屏
## 视觉：半透明亚克力 + 高光描边 + 投影；锁定态用金色边框。

@export var layer_index: int = 1
@export var plank_color: Color = Color("#E6A23C")

var is_locked: bool = false
var key_screw_index: int = -1

@onready var _visual: Polygon2D = $Visual
var _rim_line: Line2D = null
var _shadow_poly: Polygon2D = null
var _occlusion_refresh_timer: float = 0.0
var _screw_count: int = 0

func _ready() -> void:
	add_to_group("planks")
	apply_layer_physics(layer_index)
	_ensure_shadow()
	_ensure_rim_line()
	_apply_visual()

func _ensure_shadow() -> void:
	if _shadow_poly != null or not is_instance_valid(_visual):
		return
	var poly := _visual.polygon
	if poly.size() < 3:
		return
	# 阴影板：形状相同，略向右下偏移，绘制在本体之下
	_shadow_poly = Polygon2D.new()
	_shadow_poly.name = "PlankShadow"
	_shadow_poly.polygon = poly
	_shadow_poly.color = Color(0.10, 0.07, 0.04, 0.26)
	_shadow_poly.position = Vector2(6.0, 9.0)
	_shadow_poly.z_index = -1
	add_child(_shadow_poly)

func apply_layer_physics(idx: int) -> void:
	layer_index = clampi(idx, 1, 5)
	# 层级间距放大到 100，给同层螺丝的 z 微调留出空间
	z_index = layer_index * 100

	collision_layer = 0
	collision_mask = 0
	# 木板占据 Layer 2~6（idx+1），只与 Layer 1 边界碰撞。
	# 不与其它木板碰撞，避免开局互相挤压塌成一团。
	set_collision_layer_value(layer_index + 1, true)
	set_collision_mask_value(1, true)

	gravity_scale = 1.0
	linear_damp = 0.6
	angular_damp = 1.2

func register_screw() -> void:
	_screw_count += 1

func unregister_screw() -> void:
	_screw_count = maxi(0, _screw_count - 1)
	# 最后一颗螺丝被拧掉：解除钉定，整块板自然垂摆 / 掉落出屏
	if _screw_count <= 0:
		release_pin()

## 把木板钉在当前姿态（不依赖刚体物理）。
## 关卡加载完成后调用一次，让所有板保持在关卡设计的错落排布上；
## 等最后一颗螺丝被拧掉、板该掉落时，再由 unregister_screw 解除。
func pin_current_pose() -> void:
	freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	freeze = true
	linear_velocity = Vector2.ZERO
	angular_velocity = 0.0

## 解除钉定，恢复自由刚体（重力 + 关节带动）。
func release_pin() -> void:
	freeze = false
	freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	linear_velocity = Vector2.ZERO
	angular_velocity = 0.0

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
		# 半透明亚克力质感。
		# alpha 不能太高：多层板叠加后会混出脏色（红板压黄板变成浑浊橙）。
		# 0.55 既有"透出下层"的层次感，又不会把颜色搅浑。
		_visual.color = Color(plank_color.r, plank_color.g, plank_color.b, 0.55)
	_ensure_shadow()
	if is_instance_valid(_shadow_poly):
		_shadow_poly.color = Color(0.10, 0.07, 0.04, 0.22 if is_locked else 0.26)
	_ensure_rim_line()
	if is_instance_valid(_rim_line):
		if is_locked:
			# 锁定状态：金色醒目边框
			_rim_line.width = 4.5
			_rim_line.default_color = Color(1.0, 0.84, 0.2, 0.95)
		else:
			# 普通亚克力高光描边
			_rim_line.width = 3.2
			var rim := plank_color.lightened(0.62)
			_rim_line.default_color = Color(rim.r, rim.g, rim.b, 0.90)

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
