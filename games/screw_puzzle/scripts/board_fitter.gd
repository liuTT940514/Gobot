# games/screw_puzzle/scripts/board_fitter.gd
extends RefCounted
## 棋盘自适应布局。
##
## 问题：关卡 JSON 里的木板坐标是围绕 (360, 570) 生成的，棋盘实际占位
## 只有 ~290x190 像素，在 720x1280 竖屏里只占 3% 面积，上下全是空白，
## 看起来"空、散、不像个游戏"。
##
## 方案：不改关卡数据（100 关都过了求解器与反贪心校验，动坐标会让校验失效），
## 而是在运行时按实际内容做「测量 -> 缩放 -> 居中」：
##   1. 扫描所有木板与螺丝，算出棋盘真实包围盒
##   2. 按可用区域（避开顶栏/工具箱和底部托盘）算出缩放比
##   3. 把 BoardContainer 整体缩放并平移，让棋盘落在视觉中心
##
## 缩放通过 BoardContainer 的 scale/position 实现，物理仍跑在原坐标空间，
## 因此碰撞、关节、点击判定都不受影响（Godot 的输入会跟随父节点变换）。

const PLANK_SIZE: Vector2 = Vector2(220.0, 60.0)
const SCREEN: Vector2 = Vector2(720.0, 1280.0)

## 棋盘可用区域（避开顶部工具箱 ~300 与底部托盘 ~1010）
const SAFE_AREA: Rect2 = Rect2(40.0, 300.0, 640.0, 700.0)

const MIN_SCALE: float = 1.0
const MAX_SCALE: float = 2.6


## 测量棋盘包围盒（含木板旋转后的实际投影）
static func measure(plank_data: Array, screw_data: Array) -> Rect2:
	if plank_data.is_empty():
		return Rect2(Vector2(240.0, 480.0), Vector2(240.0, 180.0))
	var min_x := INF
	var min_y := INF
	var max_x := -INF
	var max_y := -INF
	for p in plank_data:
		var cx := float(p.get("x", 360))
		var cy := float(p.get("y", 570))
		var rot := deg_to_rad(float(p.get("rot", 0.0)))
		# 旋转矩形的投影半宽/半高
		var hw := absf(PLANK_SIZE.x * 0.5 * cos(rot)) + absf(PLANK_SIZE.y * 0.5 * sin(rot))
		var hh := absf(PLANK_SIZE.x * 0.5 * sin(rot)) + absf(PLANK_SIZE.y * 0.5 * cos(rot))
		min_x = minf(min_x, cx - hw)
		max_x = maxf(max_x, cx + hw)
		min_y = minf(min_y, cy - hh)
		max_y = maxf(max_y, cy + hh)
	for s in screw_data:
		var sx := float(s.get("x", 360))
		var sy := float(s.get("y", 570))
		min_x = minf(min_x, sx - 26.0)
		max_x = maxf(max_x, sx + 26.0)
		min_y = minf(min_y, sy - 26.0)
		max_y = maxf(max_y, sy + 26.0)
	return Rect2(Vector2(min_x, min_y), Vector2(max_x - min_x, max_y - min_y))


## 计算把棋盘放进安全区所需的 (缩放, 偏移)
static func compute_transform(board_rect: Rect2) -> Dictionary:
	var content := board_rect.grow(28.0)
	if content.size.x <= 1.0 or content.size.y <= 1.0:
		return {"scale": 1.0, "offset": Vector2.ZERO}
	var s_x := SAFE_AREA.size.x / content.size.x
	var s_y := SAFE_AREA.size.y / content.size.y
	var scale := clampf(minf(s_x, s_y), MIN_SCALE, MAX_SCALE)
	# 缩放后的棋盘中心 -> 目标区域中心
	var scaled_center := board_rect.get_center() * scale
	var target_center := SAFE_AREA.get_center()
	var offset := target_center - scaled_center
	return {"scale": scale, "offset": offset}
