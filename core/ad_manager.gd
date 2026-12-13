extends Node
## 全平台广告统一封装（Autoload: AdManager）
## Android -> AdMob 插件单例；Web -> GameSnacks；编辑器/PC -> 模拟播放。
## 业务侧只调用 show_rewarded() / show_interstitial()，不感知平台。

signal ad_started
signal ad_finished(rewarded: bool)

const INTERSTITIAL_COOLDOWN_MSEC: int = 60000

var _last_interstitial_msec: int = 0
var _admob_plugin: Object = null
var _admob_reward_callback: Callable = Callable()

func _ready() -> void:
	if OS.get_name() == "Android" and Engine.has_singleton("PoingGodotAdMob"):
		_admob_plugin = Engine.get_singleton("PoingGodotAdMob")
		_connect_admob_signals()
	elif OS.get_name() == "Web":
		_init_gamesnacks_hooks()

func _connect_admob_signals() -> void:
	# 不同 AdMob 插件的信号名略有差异，用 has_signal 做兼容探测
	for sig_name in ["on_user_earned_reward", "rewarded", "on_rewarded"]:
		if _admob_plugin.has_signal(sig_name):
			_admob_plugin.connect(sig_name, Callable(self, "_on_admob_reward"))
			break

func _on_admob_reward(_amount: int = 1, _label: String = "") -> void:
	if _admob_reward_callback.is_valid():
		var cb := _admob_reward_callback
		_admob_reward_callback = Callable()
		_set_game_paused(false)
		ad_finished.emit(true)
		cb.call()

func _init_gamesnacks_hooks() -> void:
	var js := """
	if (typeof GameSnacks !== 'undefined' && GameSnacks.audio) {
		GameSnacks.audio.subscribe(function(enabled) {
			window._gd_audio_enabled = enabled ? 1 : 0;
		});
	}
	"""
	JavaScriptBridge.eval(js, true)

## 激励视频：业务侧传入奖励回调
func show_rewarded(on_reward_callback: Callable) -> void:
	if get_tree().paused:
		return
	ad_started.emit()
	_set_game_paused(true)
	_admob_reward_callback = on_reward_callback

	var platform := OS.get_name()
	if platform == "Web":
		_show_web_rewarded(on_reward_callback)
	elif platform == "Android" and _admob_plugin != null:
		_show_android_rewarded()
	else:
		_simulate_ad_play(on_reward_callback)

func show_interstitial() -> void:
	var now := Time.get_ticks_msec()
	if now - _last_interstitial_msec < INTERSTITIAL_COOLDOWN_MSEC:
		return
	_last_interstitial_msec = now
	ad_started.emit()
	_set_game_paused(true)

	if OS.get_name() == "Web":
		JavaScriptBridge.eval("if(typeof GameSnacks!=='undefined'&&GameSnacks.ad){GameSnacks.ad.break({type:'next'});}", true)

	await get_tree().create_timer(0.3).timeout
	_set_game_paused(false)
	ad_finished.emit(false)

func _show_android_rewarded() -> void:
	# 插件方法名兼容探测
	for method in ["show_rewarded_ad", "showRewardedAd", "show_reward_video"]:
		if _admob_plugin.has_method(method):
			_admob_plugin.call(method)
			return
	# 没有可调用方法则退回模拟，避免真机卡死
	_simulate_ad_play(_admob_reward_callback)

func _show_web_rewarded(on_reward_callback: Callable) -> void:
	var js := """
	window._gd_ad_done = 0; window._gd_ad_result = 0;
	if (typeof GameSnacks !== 'undefined' && GameSnacks.ad) {
		GameSnacks.ad.break({
			type: 'reward',
			beforeReward: function(showAdFn) { showAdFn(); },
			adDismissed: function() { window._gd_ad_result = 0; window._gd_ad_done = 1; },
			adViewed: function() { window._gd_ad_result = 1; window._gd_ad_done = 1; },
			adBreakDone: function() { window._gd_ad_done = 1; }
		});
	} else {
		window._gd_ad_result = 1;
		window._gd_ad_done = 1;
	}
	"""
	JavaScriptBridge.eval(js, true)

	# 轮询等待 JS 回调；最多等 60 秒防止永久卡死
	var waited := 0.0
	while int(JavaScriptBridge.eval("window._gd_ad_done", true)) != 1 and waited < 60.0:
		await get_tree().create_timer(0.2).timeout
		waited += 0.2

	var success := int(JavaScriptBridge.eval("window._gd_ad_result", true)) == 1
	_admob_reward_callback = Callable()
	_set_game_paused(false)
	ad_finished.emit(success)
	if success and on_reward_callback.is_valid():
		on_reward_callback.call()

func _simulate_ad_play(on_reward_callback: Callable) -> void:
	await get_tree().create_timer(0.35).timeout
	_admob_reward_callback = Callable()
	_set_game_paused(false)
	ad_finished.emit(true)
	if on_reward_callback.is_valid():
		on_reward_callback.call()

func _set_game_paused(paused: bool) -> void:
	get_tree().paused = paused
	AudioServer.set_bus_mute(0, paused)

func notify_first_frame_ready() -> void:
	if OS.get_name() == "Web":
		JavaScriptBridge.eval("if(typeof GameSnacks!=='undefined'&&GameSnacks.game){GameSnacks.game.firstFrameReady();}", true)
