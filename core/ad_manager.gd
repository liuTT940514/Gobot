extends Node
## 全平台广告统一封装（Autoload: AdManager）
## Android -> AdMob 插件单例；Web -> GameSnacks；编辑器/PC -> 模拟播放。
## 业务侧只调用 show_rewarded() / show_interstitial()，不感知平台。
## 注意（Android 发布）：构建 .aab 上传 Google Play 前，必须在 export_presets.cfg 或 CI
## 环境变量中配置 keystore/release、keystore/release_user、keystore/release_password。

signal ad_started
signal ad_finished(rewarded: bool)

const INTERSTITIAL_COOLDOWN_MSEC: int = 60000

var _last_interstitial_msec: int = 0
var _admob_plugin: Object = null
var _admob_reward_callback: Callable = Callable()
var _admob_interstitial_done: bool = false
var _js_callbacks: Array[JavaScriptObject] = []
var _gs_audio_enabled: bool = true
var _gs_interstitial_done: bool = false
var _first_frame_notified: bool = false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if OS.get_name() == "Android" and Engine.has_singleton("PoingGodotAdMob"):
		_admob_plugin = Engine.get_singleton("PoingGodotAdMob")
		_init_admob()
	elif OS.get_name() == "Web":
		_init_gamesnacks_hooks()

func _init_admob() -> void:
	_connect_admob_signals()
	for method in ["initialize", "init"]:
		if _admob_plugin.has_method(method):
			_admob_plugin.call(method)
			break
	_preload_android_ads()

func _preload_android_ads() -> void:
	if _admob_plugin == null:
		return
	for method in ["load_rewarded_ad", "loadRewardedAd", "load_reward_video"]:
		if _admob_plugin.has_method(method):
			_admob_plugin.call(method)
			break
	for method in ["load_interstitial_ad", "loadInterstitialAd", "load_interstitial"]:
		if _admob_plugin.has_method(method):
			_admob_plugin.call(method)
			break

func _connect_admob_signals() -> void:
	# 不同 AdMob 插件的信号名略有差异，用 has_signal 做兼容探测
	for sig_name in ["on_user_earned_reward", "rewarded", "on_rewarded"]:
		if _admob_plugin.has_signal(sig_name):
			_admob_plugin.connect(sig_name, Callable(self, "_on_admob_reward"))
			break

	for sig_name in [
		"on_ad_dismissed_full_screen_content",
		"on_ad_failed_to_show",
		"on_ad_failed_to_show_full_screen_content",
		"on_ad_closed",
		"rewarded_ad_closed",
		"rewarded_ad_failed_to_show",
		"interstitial_closed",
		"interstitial_failed_to_show"
	]:
		if _admob_plugin.has_signal(sig_name):
			_admob_plugin.connect(sig_name, Callable(self, "_on_admob_dismissed_or_failed"))

func _on_admob_reward(_amount: int = 1, _label: String = "") -> void:
	if _admob_reward_callback.is_valid():
		var cb := _admob_reward_callback
		_admob_reward_callback = Callable()
		_set_game_paused(false)
		ad_finished.emit(true)
		cb.call()
		_preload_android_ads()

func _on_admob_dismissed_or_failed(_arg1: Variant = null, _arg2: Variant = null) -> void:
	_admob_interstitial_done = true
	if _admob_reward_callback.is_valid():
		_admob_reward_callback = Callable()
		_set_game_paused(false)
		ad_finished.emit(false)
	_preload_android_ads()

func _init_gamesnacks_hooks() -> void:
	var window := JavaScriptBridge.get_interface("window")
	if window == null:
		return

	var audio_cb := JavaScriptBridge.create_callback(_on_gs_audio_changed)
	var pause_cb := JavaScriptBridge.create_callback(_on_gs_pause)
	var resume_cb := JavaScriptBridge.create_callback(_on_gs_resume)
	var interstitial_done_cb := JavaScriptBridge.create_callback(_on_gs_interstitial_done)
	_js_callbacks.append_array([audio_cb, pause_cb, resume_cb, interstitial_done_cb])

	window._gdAudioCallback = audio_cb
	window._gdPauseCallback = pause_cb
	window._gdResumeCallback = resume_cb
	window._gdInterstitialDoneCallback = interstitial_done_cb

	var js := """
	if (typeof GameSnacks !== 'undefined') {
		if (GameSnacks.audio) {
			if (GameSnacks.audio.isEnabled) {
				var initEnabled = !!GameSnacks.audio.isEnabled();
				window._gd_audio_enabled = initEnabled ? 1 : 0;
				if (window._gdAudioCallback) {
					window._gdAudioCallback(initEnabled);
				}
			}
			if (GameSnacks.audio.subscribe) {
				GameSnacks.audio.subscribe(function(enabled) {
					window._gd_audio_enabled = enabled ? 1 : 0;
					if (window._gdAudioCallback) {
						window._gdAudioCallback(enabled);
					}
				});
			}
		}
		if (GameSnacks.game) {
			if (GameSnacks.game.onPause) {
				GameSnacks.game.onPause(function() {
					if (window._gdPauseCallback) {
						window._gdPauseCallback();
					}
				});
			}
			if (GameSnacks.game.onResume) {
				GameSnacks.game.onResume(function() {
					if (window._gdResumeCallback) {
						window._gdResumeCallback();
					}
				});
			}
		}
	}
	"""
	JavaScriptBridge.eval(js, true)

func _on_gs_audio_changed(args: Array) -> void:
	var enabled := true
	if args.size() > 0:
		enabled = bool(args[0])
	_gs_audio_enabled = enabled
	if not get_tree().paused:
		AudioServer.set_bus_mute(0, not _gs_audio_enabled)

func _on_gs_pause(_args: Array = []) -> void:
	_set_game_paused(true)

func _on_gs_resume(_args: Array = []) -> void:
	_set_game_paused(false)

func _on_gs_interstitial_done(_args: Array = []) -> void:
	_gs_interstitial_done = true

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
	if get_tree().paused:
		return
	var now := Time.get_ticks_msec()
	if now - _last_interstitial_msec < INTERSTITIAL_COOLDOWN_MSEC:
		return
	_last_interstitial_msec = now
	ad_started.emit()
	_set_game_paused(true)

	var platform := OS.get_name()
	if platform == "Web":
		_gs_interstitial_done = false
		var js := """
		if (typeof GameSnacks !== 'undefined' && GameSnacks.ad) {
			GameSnacks.ad.break({
				type: 'next',
				adBreakDone: function() {
					if (window._gdInterstitialDoneCallback) {
						window._gdInterstitialDoneCallback();
					}
				}
			});
		} else if (window._gdInterstitialDoneCallback) {
			window._gdInterstitialDoneCallback();
		}
		"""
		JavaScriptBridge.eval(js, true)
		var waited := 0.0
		while not _gs_interstitial_done and waited < 30.0:
			await get_tree().create_timer(0.2).timeout
			waited += 0.2
	elif platform == "Android" and _admob_plugin != null:
		await _show_android_interstitial()
	else:
		await get_tree().create_timer(0.3).timeout

	_set_game_paused(false)
	ad_finished.emit(false)

func _show_android_interstitial() -> void:
	_admob_interstitial_done = false
	var invoked := false
	for method in ["show_interstitial_ad", "showInterstitialAd", "show_interstitial"]:
		if _admob_plugin.has_method(method):
			_admob_plugin.call(method)
			invoked = true
			break
	if not invoked:
		await get_tree().create_timer(0.3).timeout
		return
	var waited := 0.0
	while not _admob_interstitial_done and waited < 30.0:
		await get_tree().create_timer(0.2).timeout
		waited += 0.2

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
	if paused:
		AudioServer.set_bus_mute(0, true)
	else:
		AudioServer.set_bus_mute(0, not _gs_audio_enabled)

func notify_first_frame_ready() -> void:
	if _first_frame_notified:
		return
	_first_frame_notified = true
	if OS.get_name() == "Web":
		JavaScriptBridge.eval("if(typeof GameSnacks!=='undefined'&&GameSnacks.game){GameSnacks.game.firstFrameReady();GameSnacks.game.ready();}", true)
