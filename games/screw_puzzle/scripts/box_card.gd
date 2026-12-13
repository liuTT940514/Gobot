# games/screw_puzzle/scripts/box_card.gd
extends Node2D
## 顶部工具箱卡片：圆角卡片 + 颜色/形状徽章 + 3 格进度点。
## 由 ScrewJamManager 通过 set_data() 刷新，主控不再直接摸 ColorRect。

const UITheme := preload("res://core/ui_theme.gd")
const UIIcons := preload("res://core/ui_icons.gd")

const CARD_SIZE: Vector2 = Vector2(160.0, 104.0)

var color_key: String = "none"
var shape_key: String = "circle"
var count: int = 0
var capacity: int = 3

var _pop_tween: Tween = null
var _last_count: int = -1

func set_data(c_key: String, s_key: String, c_count: int, c_capacity: int) -> void:
	var grew := c_count > _last_count and _last_count >= 0
	color_key = c_key
	shape_key = s_key
	count = c_count
	capacity = maxi(1, c_capacity)
	_last_count = c_count
	queue_redraw()
	if grew:
		_bump()

func _bump() -> void:
	if _pop_tween != null and _pop_tween.is_valid():
		_pop_tween.kill()
	_pop_tween = create_tween()
	_pop_tween.tween_property(self, "scale", Vector2(1.10, 1.10), 0.07).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_pop_tween.tween_property(self, "scale", Vector2.ONE, 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

func _draw() -> void:
	var rect := Rect2(-CARD_SIZE.x * 0.5, -CARD_SIZE.y * 0.5, CARD_SIZE.x, CARD_SIZE.y)
	var empty := color_key == "none"
	var accent := Color("#CFC6B6") if empty else GameConfig.color_for(color_key)

	# 卡片阴影（跟卡片同形，否则直角阴影会露在圆角外面，看着很脏）
	draw_colored_polygon(
		_rounded_rect(Rect2(rect.position + Vector2(0, 6), rect.size), 20.0),
		Color(0.16, 0.12, 0.08, 0.16)
	)
	# 卡片主体
	var body := _rounded_rect(rect, 20.0)
	draw_colored_polygon(body, UITheme.CARD)
	# 顶部色带：让箱子归属一眼可辨
	var band := _rounded_rect_top(Rect2(rect.position, Vector2(rect.size.x, 34.0)), 20.0)
	draw_colored_polygon(band, accent if not empty else Color("#E4DDD0"))
	# 外描边
	_draw_rounded_outline(rect, 20.0, accent.darkened(0.25) if not empty else UITheme.CARD_EDGE, 2.5)

	# 形状徽章（左上）：圆形底 + 形状符号
	var badge_center := Vector2(rect.position.x + 34.0, rect.position.y + 34.0)
	draw_circle(badge_center, 19.0, Color(1, 1, 1, 0.92))
	_draw_shape(badge_center, 11.0, shape_key, accent.darkened(0.15))

	# 计数文本：用 fallback font 直接画，避免再挂 Label
	var font := ThemeDB.fallback_font
	if font != null:
		var txt := "%d/%d" % [count, capacity]
		var fsize := 26
		var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
		var pos := Vector2(rect.end.x - 16.0 - tw, rect.position.y + 52.0)
		draw_string(font, pos + Vector2(1.5, 1.5), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0, 0, 0, 0.22))
		draw_string(font, pos, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, UITheme.INK if not empty else UITheme.INK_SOFT)

	# 底部进度点：装满几颗亮几颗
	var slot_w := 22.0
	var gap := 8.0
	var total := slot_w * float(capacity) + gap * float(maxi(0, capacity - 1))
	var start_x := rect.get_center().x - total * 0.5
	var y := rect.end.y - 26.0
	for i in range(capacity):
		var cx := start_x + slot_w * 0.5 + float(i) * (slot_w + gap)
		var center := Vector2(cx, y)
		if i < count:
			draw_circle(center, slot_w * 0.5, accent)
			draw_circle(center + Vector2(-2.5, -3.0), slot_w * 0.18, Color(1, 1, 1, 0.55))
		else:
			draw_circle(center, slot_w * 0.5, Color("#EDE7DB"))
			draw_arc(center, slot_w * 0.5, 0.0, TAU, 20, Color("#D5CCBC"), 2.0)

func _draw_shape(center: Vector2, r: float, shape: String, col: Color) -> void:
	match GameConfig.normalize_shape(shape):
		"square":
			draw_rect(Rect2(center - Vector2(r, r), Vector2(r * 2.0, r * 2.0)), col, true)
		"triangle":
			var tri := PackedVector2Array([
				center + Vector2(0, -r * 1.15),
				center + Vector2(r * 1.05, r * 0.78),
				center + Vector2(-r * 1.05, r * 0.78),
			])
			draw_colored_polygon(tri, col)
		_:
			draw_circle(center, r, col)

func _rounded_rect(rect: Rect2, radius: float) -> PackedVector2Array:
	var r := minf(radius, minf(rect.size.x, rect.size.y) * 0.5)
	var pts := PackedVector2Array()
	var seg := 6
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

func _rounded_rect_top(rect: Rect2, radius: float) -> PackedVector2Array:
	var r := minf(radius, rect.size.x * 0.5)
	var pts := PackedVector2Array()
	var seg := 6
	# 左上圆角
	for i in range(seg + 1):
		var ang := lerpf(PI, PI * 1.5, float(i) / float(seg))
		pts.append(Vector2(rect.position.x + r, rect.position.y + r) + Vector2(cos(ang), sin(ang)) * r)
	# 右上圆角
	for i in range(seg + 1):
		var ang := lerpf(PI * 1.5, TAU, float(i) / float(seg))
		pts.append(Vector2(rect.end.x - r, rect.position.y + r) + Vector2(cos(ang), sin(ang)) * r)
	# 右下、左下直角
	pts.append(Vector2(rect.end.x, rect.end.y))
	pts.append(Vector2(rect.position.x, rect.end.y))
	return pts

func _draw_rounded_outline(rect: Rect2, radius: float, col: Color, width: float) -> void:
	var pts := _rounded_rect(rect, radius)
	pts.append(pts[0])
	draw_polyline(pts, col, width, true)
