extends Node
## 轻量存档（Autoload: SaveManager）
## Godot 的 user:// 在 Web 导出下自动映射到 IndexedDB，无需额外适配。

const SAVE_PATH := "user://save_data.json"

var data: Dictionary = {
	"level": 1,
	"coins": 0,
	"lives": 5,
	"unlocked_skins": ["default"],
	"best_level": 1,
}

func _ready() -> void:
	load_game()

func save_game() -> void:
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("SaveManager: 无法写入存档")
		return
	file.store_string(JSON.stringify(data, "", false))

func load_game() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var file := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed = JSON.parse_string(file.get_as_text())
	if parsed is Dictionary:
		data.merge(parsed, true)

func get_level() -> int:
	return int(data.get("level", 1))

func set_level(value: int) -> void:
	data["level"] = max(1, value)
	data["best_level"] = max(int(data.get("best_level", 1)), int(data["level"]))
	save_game()

func get_coins() -> int:
	return int(data.get("coins", 0))

func add_coins(value: int) -> void:
	data["coins"] = maxi(0, get_coins() + value)
	save_game()

func spend_coins(n: int) -> bool:
	if n <= 0:
		return true
	var current := get_coins()
	if current < n:
		return false
	data["coins"] = current - n
	save_game()
	return true

func get_lives() -> int:
	return int(data.get("lives", GameConfig.MAX_LIVES))

func set_lives(v: int) -> void:
	data["lives"] = clampi(v, 0, GameConfig.MAX_LIVES)
	save_game()

func spend_lives(n: int) -> bool:
	if n <= 0:
		return true
	var current := get_lives()
	if current < n:
		return false
	data["lives"] = current - n
	save_game()
	return true

func add_lives(n: int) -> void:
	if n <= 0:
		return
	set_lives(get_lives() + n)
