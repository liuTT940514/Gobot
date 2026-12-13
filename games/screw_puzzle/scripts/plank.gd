extends RigidBody2D
class_name Plank
## 分层木板刚体。不同层互不碰撞，同层碰撞，避免多层叠压时的物理爆炸。

@export var layer_index: int = 1
@export var plank_color: Color = Color("#E6A23C")

@onready var _visual: Polygon2D = $Visual

func _ready() -> void:
	apply_layer_physics(layer_index)
	_apply_visual()

func apply_layer_physics(idx: int) -> void:
	layer_index = clampi(idx, 1, 5)
	z_index = layer_index * 10

	collision_layer = 0
	collision_mask = 0
	# 木板占据 Layer 2~6（idx+1），只与同层和 Layer 1 边界碰撞
	set_collision_layer_value(layer_index + 1, true)
	set_collision_mask_value(1, true)
	set_collision_mask_value(layer_index + 1, true)

	gravity_scale = 1.0
	linear_damp = 0.6
	angular_damp = 1.2
	# 初始锁定，由螺丝 joint 接管；无 joint 时也能稳定悬停直到被拧开
	# sleep 会在 joint 销毁后被物理引擎自动唤醒

func set_plank_color(c: Color) -> void:
	plank_color = c
	_apply_visual()

func _apply_visual() -> void:
	if is_instance_valid(_visual):
		_visual.color = plank_color

func _integrate_forces(_state: PhysicsDirectBodyState2D) -> void:
	pass

func _process(_delta: float) -> void:
	# 掉出竖屏底部后释放
	if global_position.y > 1400.0:
		queue_free()
