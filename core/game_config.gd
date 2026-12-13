# core/game_config.gd
extends Node
## 全局配置常量：把颜色表放在 Autoload 里，避免 screw.gd <-> screw_jam_manager.gd
## 互相 class_name 引用造成的 Cyclic dependency（Godot 4 会直接拒绝导入）。

const COLOR_MAP: Dictionary = {
	"red": Color("#FF4D4F"),
	"blue": Color("#1890FF"),
	"green": Color("#52C41A"),
	"yellow": Color("#FAAD14"),
	"purple": Color("#722ED1"),
}

const COLOR_KEYS: Array[String] = ["red", "blue", "green", "yellow", "purple"]
const SHAPES: Array[String] = ["circle", "square", "triangle"]

const BOX_CAPACITY: int = 3
const DEFAULT_TEMP_SLOTS: int = 5
const MAX_TEMP_SLOTS: int = 6

const COIN_PER_LEVEL: int = 10
const COIN_PER_BOX: int = 2
const MAX_LIVES: int = 5
const COST_EXTRA_BOX: int = 30
const COST_HAMMER: int = 20

const PLANK_PALETTE: Array[Color] = [
	Color("#E6A23C"),
	Color("#67C23A"),
	Color("#409EFF"),
	Color("#F56C6C"),
	Color("#909399"),
]

static func color_for(key: String) -> Color:
	if COLOR_MAP.has(key):
		return COLOR_MAP[key]
	return Color("#FFFFFF")

static func normalize_shape(s) -> String:
	if s == null:
		return "circle"
	var text := str(s).strip_edges().to_lower()
	if text in SHAPES:
		return text
	return "circle"

static func shape_symbol(s) -> String:
	match normalize_shape(s):
		"square":
			return "[]"
		"triangle":
			return "/\\"
		_:
			return "O"

static func color_shape_key(color: String, shape) -> String:
	return color + "|" + normalize_shape(shape)
