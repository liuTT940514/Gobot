extends Node
## 通用动效工具（Autoload: JuiceFX）：震屏、弹出缩放、飞入金币等。

## 对任意 CanvasItem 做一次弹性弹出
func pop(node: CanvasItem, from_scale: float = 0.7, duration: float = 0.22) -> void:
	if not is_instance_valid(node):
		return
	node.scale = Vector2(from_scale, from_scale)
	var tween := node.create_tween()
	tween.tween_property(node, "scale", Vector2.ONE, duration).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

## 震屏：震动 Camera2D 的 offset，无相机时静默跳过
func shake(duration: float = 0.2, strength: float = 8.0) -> void:
	var cam := get_viewport().get_camera_2d()
	if cam == null:
		return
	var original := cam.offset
	var tween := create_tween()
	var steps := 6
	for i in range(steps):
		var dir := Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)).normalized()
		tween.tween_property(cam, "offset", original + dir * strength, duration / float(steps))
	tween.tween_property(cam, "offset", original, 0.05)

## 让节点从 from 飞到 to 并淡出
func fly_and_fade(node: CanvasItem, from: Vector2, to: Vector2, duration: float = 0.35) -> void:
	if not is_instance_valid(node):
		return
	node.global_position = from
	node.modulate.a = 1.0
	var tween := node.create_tween().set_parallel(true)
	tween.tween_property(node, "global_position", to, duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tween.tween_property(node, "modulate:a", 0.0, duration)
	tween.chain().tween_callback(node.queue_free)
