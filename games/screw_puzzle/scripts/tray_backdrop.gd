# games/screw_puzzle/scripts/tray_backdrop.gd
extends Node2D
## 底部暂存区底座：深色圆角托盘 + 6 个凹槽 + 解锁提示。
## 凹槽本身仍由 hole.gd 画圆环，这里只负责「有厚度的托盘」底。

const UITheme := preload("res://core/ui_theme.gd")
const UIWidgets := preload("res://core/ui_widgets.gd")

@export var tray_rect: Rect2 = Rect2(20.0, 1030.0, 680.0, 128.0)
@export var slot_centers: PackedVector2Array = PackedVector2Array()

func _draw() -> void:
	# 托盘投影
	var shadow := Rect2(tray_rect.position + Vector2(0, 8), tray_rect.size)
	draw_colored_polygon(_round_rect(shadow, 30.0), Color(0.18, 0.11, 0.05, 0.28))
	# 托盘主体（木色，比桌面深一档，形成层次）
	UIWidgets.draw_wood_tray(self, tray_rect, Color("#8E6236"))
	# 内凹的深色凹槽带
	var inner := tray_rect.grow(-14.0)
	draw_colored_polygon(_round_rect(inner, 20.0), Color(0.22, 0.14, 0.07, 0.55))
	# 每个孔位下方的凹坑
	for c in slot_centers:
		draw_circle(c + Vector2(0, 2), 24.0, Color(0.12, 0.08, 0.04, 0.55))
		draw_circle(c, 22.0, Color(0.30, 0.20, 0.11, 0.85))
		draw_arc(c, 22.0, PI, TAU, 18, Color(1, 1, 1, 0.10), 2.0)
	# 顶部高光边
	draw_line(
		Vector2(tray_rect.position.x + 12.0, tray_rect.position.y + 3.0),
		Vector2(tray_rect.end.x - 12.0, tray_rect.position.y + 3.0),
		Color(1, 1, 1, 0.18), 3.0
	)

func _round_rect(rect: Rect2, radius: float) -> PackedVector2Array:
	var r := minf(radius, minf(rect.size.x, rect.size.y) * 0.5)
	var pts := PackedVector2Array()
	var seg := 8
	var corners := [
		[rect.position + Vector2(rect.size.x - r, r), -PI * 0.5, 0.0],
		[rect.position + Vector2(rect.size.x - r, rect.size.y - r), 0.0, PI * 0.5],
		[rect.position + Vector2(r, rect.size.y - r), PI * 0.5, PI],
		[rect.position + Vector2(r, r), PI, PI * 1.5],
	]
	for c in corners:
		var center: Vector2 = c[0]
		var a0: float = c[1]
		var a1: float = c[2]
		for i in range(seg + 1):
			var ang := lerpf(a0, a1, float(i) / float(seg))
			pts.append(center + Vector2(cos(ang), sin(ang)) * r)
	return pts
