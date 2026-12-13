# core/ui_widgets.gd
extends RefCounted
## 通用 UI 组件工厂（纯代码构建，不依赖 .tscn 手改）。
## 所有方法返回已挂好样式的节点，调用方只需 add_child + 定位。

const UITheme := preload("res://core/ui_theme.gd")
const UIIcons := preload("res://core/ui_icons.gd")


## 胶囊卡片：圆角背景 + 可选描边，返回 PanelContainer 内部可再放 HBoxContainer
static func pill_panel(fill: Color, height: float = 52.0, radius: int = 26, border: int = 0, border_color: Color = Color.TRANSPARENT) -> Panel:
	var p := Panel.new()
	var sb := UITheme.box(fill, radius, border, border_color)
	sb.content_margin_left = 14.0
	sb.content_margin_right = 14.0
	sb.content_margin_top = 4.0
	sb.content_margin_bottom = 4.0
	p.add_theme_stylebox_override("panel", sb)
	p.custom_minimum_size = Vector2(0, height)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


## 卡片面板（弹窗/工具箱），带阴影
static func card_panel(fill: Color = UITheme.CARD, radius: int = 28, border: int = 3, border_color: Color = UITheme.CARD_EDGE) -> Panel:
	var p := Panel.new()
	p.add_theme_stylebox_override("panel", UITheme.card(fill, radius, border, border_color))
	return p


## 图标 + 文本 的水平胶囊（金币条 / 生命条）
static func icon_stat(icon_kind: String, text: String, icon_size: float = 30.0, font_size: int = 26, text_color: Color = UITheme.INK) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var glyph := UIIcons.Glyph.new()
	glyph.kind = icon_kind
	glyph.size = icon_size
	glyph.custom_minimum_size = Vector2(icon_size, icon_size)
	# Node2D 不能直接进 HBoxContainer，用 Control 包裹
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(icon_size, icon_size)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(glyph)
	glyph.position = Vector2(icon_size * 0.5, icon_size * 0.5)
	row.add_child(holder)

	var label := Label.new()
	label.text = text
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	UITheme.style_label(label, font_size, text_color)
	row.add_child(label)
	return row


## 带图标的主按钮：返回 Button，图标用 Node2D 叠在左侧
static func icon_button(text: String, icon_kind: String, base: Color, size: Vector2 = Vector2(200, 64), font_size: int = 24) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = size
	UITheme.style_button(btn, base, int(size.y * 0.42), 5)
	btn.add_theme_font_size_override("font_size", font_size)
	if icon_kind != "":
		var glyph := UIIcons.Glyph.new()
		glyph.kind = icon_kind
		glyph.size = size.y * 0.46
		glyph.position = Vector2(size.y * 0.55, size.y * 0.5)
		btn.add_child(glyph)
		btn.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		btn.add_theme_constant_override("h_separation", int(size.y * 0.6))
	return btn


## 半透明遮罩：弹窗背后压暗，同时吃掉点击（防止穿透误触）
static func scrim() -> ColorRect:
	var c := ColorRect.new()
	c.color = UITheme.SCRIM
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.visible = false
	return c


## 木板质感矩形（程序化：底色 + 木纹 + 高光边），用于底座托盘
static func draw_wood_tray(ci: CanvasItem, rect: Rect2, base: Color) -> void:
	ci.draw_rect(rect, base.darkened(0.18), true)
	var inner := rect.grow(-4.0)
	ci.draw_rect(inner, base, true)
	# 木纹：几条随机的浅色横线
	var lines := 5
	for i in range(lines):
		var y := inner.position.y + inner.size.y * (float(i) + 0.5) / float(lines)
		var shade := 0.10 if i % 2 == 0 else 0.05
		ci.draw_line(
			Vector2(inner.position.x + 6.0, y),
			Vector2(inner.position.x + inner.size.x - 6.0, y),
			base.lightened(shade), 1.5
		)
	# 顶部高光 + 底部暗边，做出厚度
	ci.draw_line(
		Vector2(inner.position.x, inner.position.y + 1.0),
		Vector2(inner.position.x + inner.size.x, inner.position.y + 1.0),
		base.lightened(0.35), 2.0
	)
	ci.draw_line(
		Vector2(inner.position.x, inner.position.y + inner.size.y - 1.0),
		Vector2(inner.position.x + inner.size.x, inner.position.y + inner.size.y - 1.0),
		base.darkened(0.35), 2.0
	)
