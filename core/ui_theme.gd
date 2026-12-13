# core/ui_theme.gd
extends Node
## 全局 UI 主题（Autoload: UITheme）
## 目标：把「程序化色块 + 默认控件」的工程原型脸，升级成统一视觉语言的手游 UI。
## 这里只放配色、圆角样式盒、阴影、按钮/胶囊样式工厂，具体排版交给各场景。

# ── 调色板 ────────────────────────────────────────────────
const BG_TOP: Color = Color("#F3EDE2")
const BG_BOTTOM: Color = Color("#E3D9C8")
const INK: Color = Color("#2B2622")
const INK_SOFT: Color = Color("#6B6157")
const CARD: Color = Color("#FFFDF8")
const CARD_EDGE: Color = Color("#E2D6C2")

const GOLD: Color = Color("#FFC53D")
const GOLD_DEEP: Color = Color("#E09B18")
const GOLD_EDGE: Color = Color("#B8770A")

const TEAL: Color = Color("#1FA97A")
const TEAL_DEEP: Color = Color("#14805B")
const CORAL: Color = Color("#FF6B5B")
const CORAL_DEEP: Color = Color("#D63F31")
const INDIGO: Color = Color("#3E5CFF")
const INDIGO_DEEP: Color = Color("#2940C4")
const SLATE: Color = Color("#5C6B7A")
const SLATE_DEEP: Color = Color("#3E4A57")

const SHADOW: Color = Color(0.16, 0.12, 0.08, 0.18)
const SCRIM: Color = Color(0.12, 0.10, 0.08, 0.62)

## 中文字体（已按游戏实际用到的 171 个字符做子集裁剪，8.6MB -> 70KB）
const FONT_MAIN: String = "res://assets/fonts/ScrewJamCJK-Bold.otf"

# ── 圆角样式盒工厂 ──────────────────────────────────────────
static func box(color: Color, radius: int = 18, border_width: int = 0, border: Color = Color.TRANSPARENT) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	if border_width > 0:
		sb.border_color = border
		sb.set_border_width_all(border_width)
	sb.anti_aliasing = true
	return sb

## 带内阴影/描边的卡片：用于弹窗与工具箱卡片
static func card(color: Color = CARD, radius: int = 26, border_width: int = 3, border: Color = CARD_EDGE) -> StyleBoxFlat:
	var sb := box(color, radius, border_width, border)
	sb.shadow_color = SHADOW
	sb.shadow_size = 12
	sb.shadow_offset = Vector2(0, 6)
	return sb

## 胶囊背景（大圆角）
static func pill(color: Color, height: int = 48) -> StyleBoxFlat:
	return box(color, int(height * 0.5))


## 顶栏胶囊：白底 + 墨色细描边 + 柔和投影。
## 三个胶囊（金币 / 关卡 / 生命）必须同族，
## 否则中间那个换个深色底就会像"拼上去的"，显得割裂。
static func top_pill(height: int = 48) -> StyleBoxFlat:
	var sb := box(CARD, int(height * 0.5), 2, CARD_EDGE)
	sb.shadow_color = SHADOW
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0, 3)
	return sb

# ── 按钮样式：立体感 = 顶部亮色 + 底部深色描边 + 下沉位移 ──────────
static func button_styles(base: Color, radius: int = 22, depth: int = 5) -> Dictionary:
	var deep := base.darkened(0.30)
	var normal := box(base, radius, 0, Color.TRANSPARENT)
	normal.border_color = deep
	normal.border_width_bottom = depth
	normal.content_margin_left = 18.0
	normal.content_margin_right = 18.0
	normal.content_margin_top = 10.0
	normal.content_margin_bottom = 10.0

	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = base.lightened(0.08)

	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = base.darkened(0.12)
	pressed.border_width_bottom = maxi(1, depth - 4)
	pressed.content_margin_top = 10.0 + float(depth - 4)

	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = base.lerp(Color("#B9B3A9"), 0.72)
	disabled.border_color = base.darkened(0.45).lerp(Color("#8C867C"), 0.7)
	disabled.border_width_bottom = maxi(1, depth - 3)

	return {
		"normal": normal,
		"hover": hover,
		"pressed": pressed,
		"disabled": disabled,
		"focus": StyleBoxEmpty.new(),
	}

## 一次性把 Button 刷成某种配色（不改动其它属性）
static func style_button(btn: Button, base: Color, radius: int = 22, depth: int = 5) -> void:
	if btn == null:
		return
	var styles := button_styles(base, radius, depth)
	btn.add_theme_stylebox_override("normal", styles["normal"])
	btn.add_theme_stylebox_override("hover", styles["hover"])
	btn.add_theme_stylebox_override("pressed", styles["pressed"])
	btn.add_theme_stylebox_override("disabled", styles["disabled"])
	btn.add_theme_stylebox_override("focus", styles["focus"])
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color(1, 1, 1, 0.88))
	btn.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.62))
	btn.add_theme_color_override("font_outline_color", base.darkened(0.45))
	btn.add_theme_constant_override("outline_size", 3)
	if ResourceLoader.exists(FONT_MAIN):
		btn.add_theme_font_override("font", load(FONT_MAIN))

## 文字标签统一字体与颜色
static func style_label(label: Label, size: int, color: Color = INK, outline: int = 0, outline_color: Color = Color.WHITE) -> void:
	if label == null:
		return
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	if outline > 0:
		label.add_theme_color_override("font_outline_color", outline_color)
		label.add_theme_constant_override("outline_size", outline)
	if ResourceLoader.exists(FONT_MAIN):
		label.add_theme_font_override("font", load(FONT_MAIN))
