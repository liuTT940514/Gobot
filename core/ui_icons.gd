# core/ui_icons.gd
extends RefCounted
## 程序化矢量图标库。零外部贴图，全部用 _draw 指令画出来，
## 保证 Web 导出体积不变、任意分辨率不糊。
## 用法：作为子节点挂到任意 Node2D / Control 上，设置 kind 与 size 即可。


class Glyph:
	extends Node2D
	## 单个矢量图标。kind 决定形状，size 是目标直径（像素）。

	var kind: String = "coin"
	var size: float = 36.0
	var tint: Color = Color.WHITE

	func _ready() -> void:
		queue_redraw()

	func set_kind(k: String, t: Color = Color.WHITE) -> void:
		kind = k
		tint = t
		queue_redraw()

	func _draw() -> void:
		var r := size * 0.5
		match kind:
			"coin":
				_draw_coin(r)
			"heart":
				_draw_heart(r)
			"hammer":
				_draw_hammer(r)
			"plus":
				_draw_plus(r)
			"play":
				_draw_play(r)
			"star":
				_draw_star(r)
			"lock":
				_draw_lock(r)
			"grid":
				_draw_grid(r)
			"flag":
				_draw_flag(r)
			_:
				draw_circle(Vector2.ZERO, r * 0.8, tint)

	func _draw_coin(r: float) -> void:
		var rim := Color("#E09B18")
		draw_circle(Vector2(0, r * 0.08), r, Color(0, 0, 0, 0.16))
		draw_circle(Vector2.ZERO, r, rim)
		draw_circle(Vector2.ZERO, r * 0.80, Color("#FFC53D"))
		draw_circle(Vector2(-r * 0.18, -r * 0.20), r * 0.30, Color(1, 1, 1, 0.55))
		# 币面上的小凹槽，避免看起来像纯色圆
		draw_arc(Vector2.ZERO, r * 0.55, 0.0, TAU, 20, Color("#E09B18"), r * 0.14)

	func _draw_heart(r: float) -> void:
		var pts := PackedVector2Array()
		var steps := 40
		for i in range(steps):
			var t := TAU * float(i) / float(steps)
			var x := 16.0 * pow(sin(t), 3.0)
			var y := -(13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t))
			pts.append(Vector2(x, y) * (r / 17.0))
		draw_colored_polygon(pts, Color("#FF6B5B"))
		# 内侧高光
		var inner := PackedVector2Array()
		for p in pts:
			inner.append(p * 0.55 + Vector2(-r * 0.10, -r * 0.12))
		draw_colored_polygon(inner, Color(1, 1, 1, 0.22))

	func _draw_hammer(r: float) -> void:
		var head := Color("#5C6B7A")
		var wood := Color("#B07B3E")
		# 锤柄
		draw_line(Vector2(-r * 0.45, r * 0.75), Vector2(r * 0.28, -r * 0.10), wood, r * 0.34)
		# 锤头
		var rect := Rect2(r * 0.02, -r * 0.80, r * 0.98, r * 0.46)
		draw_rect(rect, head, true)
		draw_rect(Rect2(rect.position + Vector2(0, -r * 0.04), Vector2(rect.size.x, r * 0.12)), Color(1, 1, 1, 0.28), true)
		draw_rect(rect, head.darkened(0.35), false, maxf(1.5, r * 0.06))

	func _draw_plus(r: float) -> void:
		var w := r * 0.34
		draw_rect(Rect2(-w * 0.5, -r * 0.78, w, r * 1.56), tint, true)
		draw_rect(Rect2(-r * 0.78, -w * 0.5, r * 1.56, w), tint, true)

	func _draw_play(r: float) -> void:
		var tri := PackedVector2Array([
			Vector2(-r * 0.52, -r * 0.72),
			Vector2(r * 0.78, 0),
			Vector2(-r * 0.52, r * 0.72),
		])
		draw_colored_polygon(tri, tint)

	func _draw_star(r: float) -> void:
		var pts := PackedVector2Array()
		for i in range(10):
			var ang := -PI * 0.5 + TAU * float(i) / 10.0
			var rad := r if i % 2 == 0 else r * 0.45
			pts.append(Vector2(cos(ang), sin(ang)) * rad)
		draw_colored_polygon(pts, tint)

	func _draw_lock(r: float) -> void:
		var body := Rect2(-r * 0.62, -r * 0.10, r * 1.24, r * 0.92)
		draw_rect(body, tint, true)
		draw_arc(Vector2(0, -r * 0.10), r * 0.40, PI, TAU, 16, tint, r * 0.18)

	func _draw_grid(r: float) -> void:
		var cell := r * 0.42
		for gx in [-1, 1]:
			for gy in [-1, 1]:
				draw_rect(Rect2(gx * cell * 0.55 - cell * 0.5, gy * cell * 0.55 - cell * 0.5, cell, cell), tint, true)

	func _draw_flag(r: float) -> void:
		# 小旗子：深色细杆 + 金色三角旗面，用来标记关卡数
		var pole := Color("#6B6157")
		draw_line(Vector2(-r * 0.42, -r * 0.82), Vector2(-r * 0.42, r * 0.84), pole, maxf(2.0, r * 0.18))
		var flag := PackedVector2Array([
			Vector2(-r * 0.34, -r * 0.78),
			Vector2(r * 0.76, -r * 0.42),
			Vector2(-r * 0.34, -r * 0.02),
		])
		draw_colored_polygon(flag, Color("#FFC53D"))
		# 旗面下缘暗一点，做出折角
		var fold := PackedVector2Array([
			Vector2(-r * 0.34, -r * 0.02),
			Vector2(r * 0.76, -r * 0.42),
			Vector2(r * 0.40, -r * 0.20),
		])
		draw_colored_polygon(fold, Color("#E09B18"))
