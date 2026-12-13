# games/screw_puzzle/scripts/hud_backdrop.gd
extends Node2D
## 背景层：竖向柔和渐变 + 工作台木纹桌面 + 顶部/底部柔光，
## 让原本纯色的舞台有纵深，不至于像一张白纸。

const UITheme := preload("res://core/ui_theme.gd")

const SCREEN: Vector2 = Vector2(720.0, 1280.0)
const DESK_TOP_Y: float = 940.0

func _draw() -> void:
	# 1) 竖向渐变：用若干细横条近似，成本低且兼容 GL Compatibility
	var bands := 40
	for i in range(bands):
		var t := float(i) / float(bands - 1)
		var col := UITheme.BG_TOP.lerp(UITheme.BG_BOTTOM, t)
		draw_rect(
			Rect2(0.0, SCREEN.y * float(i) / float(bands), SCREEN.x, SCREEN.y / float(bands) + 1.0),
			col, true
		)

	# 2) 顶部柔光：模拟灯光从上方打下来
	for i in range(12):
		var t := float(i) / 11.0
		var a := 0.05 * (1.0 - t)
		draw_rect(Rect2(0, 0, SCREEN.x, 300.0 * (1.0 - t) + 40.0), Color(1, 1, 1, a), true)

	# 3) 工作台：木板桌面
	var desk := Rect2(0.0, DESK_TOP_Y, SCREEN.x, SCREEN.y - DESK_TOP_Y)
	draw_rect(desk, Color("#C99A63"), true)
	draw_rect(Rect2(desk.position, Vector2(SCREEN.x, 6.0)), Color("#A9793F"), true)
	draw_rect(Rect2(desk.position + Vector2(0, 6), Vector2(SCREEN.x, 3.0)), Color(1, 1, 1, 0.28), true)
	# 木纹：深浅相间的横向条纹
	for i in range(9):
		var y := DESK_TOP_Y + 26.0 + float(i) * 36.0
		var shade := Color("#B98A52") if i % 2 == 0 else Color("#D6A971")
		draw_line(Vector2(0, y), Vector2(SCREEN.x, y), shade, 3.0)
	# 桌面顶部阴影，压住渐变与木板的接缝
	for i in range(6):
		var a := 0.05 * (1.0 - float(i) / 6.0)
		draw_rect(Rect2(0, DESK_TOP_Y + float(i) * 4.0, SCREEN.x, 4.0), Color(0, 0, 0, a), true)
