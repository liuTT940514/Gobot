extends Marker2D
class_name Hole
## 临时孔位标记。仅提供坐标与占位可视化， ScrewJamManager 负责逻辑。

@export var slot_index: int = 0
@export var is_locked: bool = false

func _ready() -> void:
	queue_redraw()

func _draw() -> void:
	var c := Color("#FFFFFF") if not is_locked else Color("#888888")
	draw_arc(Vector2.ZERO, 20.0, 0.0, TAU, 24, c, 3.0)
	draw_arc(Vector2.ZERO, 12.0, 0.0, TAU, 24, Color(1, 1, 1, 0.4), 2.0)

func set_locked(locked: bool) -> void:
	is_locked = locked
	modulate.a = 0.35 if locked else 1.0
	queue_redraw()
