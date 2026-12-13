extends Node
## 音效池（Autoload: AudioManager）
## 用程序化生成的短音代替外部音频资源，保证工程开箱即用、导出包体极小。
## 波形用整数常量 WAVE_*，避免依赖 AudioStreamGenerator.WaveType（Godot 4 无此枚举）。

const POOL_SIZE: int = 12
const WAVE_SINE: int = 0
const WAVE_SAW: int = 1
const WAVE_SQUARE: int = 2
const WAVE_TRIANGLE: int = 3

var _players: Array[AudioStreamPlayer] = []
var _next_idx: int = 0
var _tone_cache: Dictionary = {}

func _ready() -> void:
	for _i in range(POOL_SIZE):
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		add_child(p)
		_players.append(p)

## kind: unscrew / screw_in / box_full / blocked / win / fail / ad
##      thaw(破冰) / bomb_tick(炸弹预警) / smash(砸板) / extra_box(开箱) / life_lost(掉命)
func play(kind: String) -> void:
	var stream: AudioStream = _get_tone(kind)
	if stream == null or _players.is_empty():
		return
	var p: AudioStreamPlayer = _players[_next_idx]
	_next_idx = (_next_idx + 1) % _players.size()
	p.stream = stream
	p.play()

func _get_tone(kind: String) -> AudioStream:
	if _tone_cache.has(kind):
		return _tone_cache[kind]
	var cfg: Dictionary = _tone_config(kind)
	var stream: AudioStream = _make_tone(
		float(cfg["freq"]), float(cfg["dur"]), int(cfg["wave"]), float(cfg["vol"])
	)
	_tone_cache[kind] = stream
	return stream

func _tone_config(kind: String) -> Dictionary:
	match kind:
		"unscrew":
			return {"freq": 620.0, "dur": 0.09, "wave": WAVE_SAW, "vol": 0.16}
		"screw_in":
			return {"freq": 880.0, "dur": 0.07, "wave": WAVE_SINE, "vol": 0.14}
		"box_full":
			return {"freq": 1046.0, "dur": 0.18, "wave": WAVE_SINE, "vol": 0.18}
		"blocked":
			return {"freq": 150.0, "dur": 0.10, "wave": WAVE_SQUARE, "vol": 0.10}
		"win":
			return {"freq": 784.0, "dur": 0.35, "wave": WAVE_TRIANGLE, "vol": 0.18}
		"fail":
			return {"freq": 220.0, "dur": 0.30, "wave": WAVE_TRIANGLE, "vol": 0.16}
		"ad":
			return {"freq": 523.0, "dur": 0.20, "wave": WAVE_SINE, "vol": 0.14}
		"thaw":
			# 破冰：高频短促的清脆碎裂感（方波 + 快速衰减）
			return {"freq": 1568.0, "dur": 0.12, "wave": WAVE_SQUARE, "vol": 0.12}
		"bomb_tick":
			# 炸弹预警：低沉急促的方波哔声
			return {"freq": 180.0, "dur": 0.14, "wave": WAVE_SQUARE, "vol": 0.15}
		"smash":
			# 砸板：低频锯齿 + 稍长的破裂尾音
			return {"freq": 110.0, "dur": 0.26, "wave": WAVE_SAW, "vol": 0.20}
		"extra_box":
			# 开新箱：上行的明亮双音感（三角波）
			return {"freq": 1174.0, "dur": 0.24, "wave": WAVE_TRIANGLE, "vol": 0.16}
		"life_lost":
			# 掉命：下行的低沉音
			return {"freq": 196.0, "dur": 0.22, "wave": WAVE_SAW, "vol": 0.14}
		_:
			return {"freq": 440.0, "dur": 0.08, "wave": WAVE_SINE, "vol": 0.12}

func _make_tone(freq: float, dur: float, wave: int, vol: float) -> AudioStreamWAV:
	var sample_rate: int = 22050
	var frame_count: int = int(sample_rate * dur)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = sample_rate
	wav.stereo = false
	var data := PackedByteArray()
	data.resize(frame_count * 2)
	for i in range(frame_count):
		var t: float = float(i) / float(sample_rate)
		var envelope: float = 1.0 - (float(i) / float(frame_count))
		var sample: float = 0.0
		match wave:
			WAVE_SINE:
				sample = sin(TAU * freq * t)
			WAVE_SAW:
				sample = 2.0 * fmod(freq * t, 1.0) - 1.0
			WAVE_SQUARE:
				sample = 1.0 if fmod(freq * t, 1.0) < 0.5 else -1.0
			WAVE_TRIANGLE:
				sample = 2.0 * abs(2.0 * fmod(freq * t, 1.0) - 1.0) - 1.0
			_:
				sample = sin(TAU * freq * t)
		var value: int = int(clamp(sample * envelope * vol, -1.0, 1.0) * 32767)
		data.encode_s16(i * 2, value)
	wav.data = data
	return wav
