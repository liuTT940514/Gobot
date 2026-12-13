extends Marker2D
class_name Hole
## 临时孔位标记。视觉主体由底座托盘（tray_backdrop.gd）承担，
## 这里只画孔位的内圈高光与锁定态提示，避免和托盘重复。

@export var slot_index: int = 0
@export var is_locked: bool = false

func _ready() -> void:
	queue_redraw()

func _draw() -> void:
	if is_locked:
		# 锁定孔位：暗灰环，几乎隐入托盘
		draw_arc(Vector2.ZERO, 20.0, 0.0, TAU, 24, Color(0.85, 0.82, 0.76, 0.45), 2.5)
		draw_arc(Vector2.ZERO, 12.0, 0.0, TAU, 20, Color(0.85, 0.82, 0.76, 0.22), 1.8)
		return
	# 可用孔位：底部暗坑 + 亮金属内环 + 上缘反光
	draw_circle(Vector2(0, 2.0), 22.0, Color(0.08, 0.05, 0.03, 0.40))
	draw_arc(Vector2.ZERO, 21.0, 0.0, TAU, 28, Color(1, 1, 1, 0.28), 2.5)
	draw_arc(Vector2.ZERO, 21.0, PI * 0.18, PI * 0.82, 16, Color(1, 1, 1, 0.60), 3.0)
	draw_arc(Vector2.ZERO, 13.0, 0.0, TAU, 22, Color(0, 0, 0, 0.16), 2.0)

func set_locked(locked: bool) -> void:
	is_locked = locked
	modulate.a = 0.45 if locked else 1.0
	queue_redraw()
