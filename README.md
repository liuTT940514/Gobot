# Screw Jam — Godot 4.8 出海小游戏原型

基于《拧螺丝 / Screw Jam》技术方案落地的 Godot 4.8 工程。
竖屏 720×1280，Compatibility 渲染，含 100 个防死局关卡、物理下垂手感、顶部彩色工具箱、临时孔位与激励广告钩子。

## 0. 快速开始

100 个关卡 JSON 已随仓库提供，克隆后可直接运行。用 **Godot 4.8 标准版（非 .NET）** 打开 `project.godot`，F5 运行主场景 `res://games/screw_puzzle/scenes/main_game.tscn`。

如需重新生成关卡（固定种子，可复现），运行：

```bash
python tools/generate_levels.py
```

## 一、本机安装记录（作者环境，仅供参照）

- 编辑器：`D:/Godot/editor/Godot_v4.8-stable_win64.exe`（版本 `4.8.stable.official.6b1d9928d`）
- 导出模板：已安装到 `%APPDATA%/Godot/export_templates/4.8.stable/`（2.0GB，Web + Android 齐全）
- 通用启动器：`D:/Godot/启动Godot.bat`
- 一键打开本工程：双击本目录的 `运行游戏.bat`

打开主场景 `res://games/screw_puzzle/scenes/main_game.tscn`，按 F6（或 F5）运行。
电脑端鼠标左键点击螺丝即可拧出；手机端触摸点击。

> 编辑器里 `AdManager` 会把激励视频模拟成 0.35 秒后自动发放奖励，方便测试道具逻辑。

### 已完成的实机验证（2026-12-12）

| 项目 | 结果 |
|---|---|
| Godot 4.8 headless 导入工程 | 0 编译错误 |
| 正常启动主场景 | 0 业务运行时错误 |
| 第 1 关实际加载 | 2 木板 / 6 螺丝 / 6 PinJoint / 箱序 blue+red / total=6 |
| Web 导出 | 成功，`D:/build/web/index.html`，无错误 |
| Web 包体 | 32MB（wasm 31MB）——官方预编译模板含完整 3D 引擎；要压到 8MB 需按方案自定义构建裁剪 3D 模块 |

### 安装后额外修掉的 4 个真机错误（静态检查发现不了）

1. `AudioStreamWav` → 4.x 正确类名是 `AudioStreamWAV`；`AudioStreamGenerator.WaveType` 枚举不存在，改用整数波形常量。
2. `RigidBody2D.linear_damping/angular_damping` → 4.8 实际属性名是 `linear_damp/angular_damp`（已用 ClassDB 探测确认）。
3. `intersect_point()` 返回的 `hit["collider"]` 是 Variant，不能用 `:=` 推断类型。
4. `.tscn` 里 export 的 Node 引用在 headless/重导入后可能为空 → 全部加了固定节点路径兜底。

## 二、目录结构

```
res://
├── project.godot                      # 工程配置：720x1280 / Compatibility / 5 个 Autoload
├── icon.svg
├── export_presets.cfg                 # Web(GameSnacks) + Android 导出预设
├── core/                              # 通用出海底座（可复用到下一款游戏）
│   ├── game_config.gd                 # 颜色表与常量（Autoload: GameConfig）
│   ├── ad_manager.gd                  # AdMob / GameSnacks / 编辑器模拟（Autoload: AdManager）
│   ├── save_manager.gd                # 存档（Autoload: SaveManager）
│   ├── audio_manager.gd               # 程序化音效池（Autoload: AudioManager）
│   └── juice_fx.gd                    # 震屏/弹出/飞入动效（Autoload: JuiceFX）
├── games/screw_puzzle/
│   ├── scenes/
│   │   ├── main_game.tscn             # 主场景（含完整 UI 节点树）
│   │   ├── plank.tscn / screw.tscn / hole.tscn
│   ├── scripts/
│   │   ├── main_game.gd               # 关卡调度与 HUD
│   │   ├── level_loader.gd            # JSON 动态加载
│   │   ├── screw_jam_manager.gd       # 装箱/临时孔/自动归集/胜负/广告钩子
│   │   ├── screw.gd                   # 点击、遮挡防呆、PinJoint2D
│   │   ├── plank.gd                   # 分层物理木板
│   │   └── hole.gd                    # 临时孔位
│   └── levels/level_001..100.json     # 100 关
└── tools/generate_levels.py           # 批量关卡生成器
```

## 三、核心玩法验证清单

- [ ] 拧出一颗螺丝后，只剩一颗螺丝的木板会**绕剩余螺丝下垂摇摆**。
- [ ] 被上层木板压住的螺丝点击时**左右抖动拒绝**，不飞出。
- [ ] 同色 3 颗装满顶部箱子 → 箱子缩放飞走并补入下一色。
- [ ] 换箱后，临时孔位里同色螺丝**自动飞入装箱**。
- [ ] 6 个临时孔位中默认只解锁 5 个，第 6 个半透明。
- [ ] 临时孔位满 → 失败弹窗；点 `+1 SLOT (AD)` 或 `CLEAR SLOTS (AD)` 可复活。
- [ ] 全部螺丝装箱 → `LEVEL CLEAR`，`NEXT` 进入下一关。

## 四、相对原方案做的关键修正（务必了解）

| # | 原方案问题 | 本工程处理 |
|---|---|---|
| 1 | `screw.gd` ↔ `screw_jam_manager.gd` 用 `class_name` 互引 → Godot 报 **Cyclic dependency** 拒绝导入 | 颜色表抽到 Autoload `GameConfig`，断开环 |
| 2 | `get_overlapping_bodies()` 在刚 `add_child` 那一帧常返回空 → 木板钉不住 | 改用 `PhysicsPointQueryParameters2D` 主动点查询，并在木板入树后等 2 个物理帧 |
| 3 | 生成器跨层随机交换箱序 → 底层颜色被提前 → 必死局 | 打乱仅限同一 layer 内部；箱序按可解锁顺序（顶层→底层）生成 |
| 4 | 螺丝坐标未随木板 `rot` 旋转 → 落在旋转后木板外，PinJoint 建立失败 | 生成器按 `rot` 做旋转变换；自检确认 0 颗螺丝在板外 |
| 5 | 木板 y 偏移 ±40 超出碰撞体半高 30 | 收紧到 ±20 |
| 6 | `PinJoint2D` 设置顺序：先设 `global_position` 后入树 | 先 `add_child` 再设 `node_a/node_b/global_position`，保证 NodePath 可解析 |
| 7 | `_auto_collect_from_temp_slots` 递归换箱 → 栈增长 + 字典引用错乱 | 改为带 guard 的迭代式收集 |
| 8 | 只有脚本没有 `.tscn` 和 Autoload 注册，无法运行 | 补齐全部场景、UI、导出预设 |

## 五、关卡再生成

```bash
python tools/generate_levels.py
```

固定随机种子 `20261212`，100 关可复现。生成器内置断言：每色数量为 3 的倍数、箱序数 = 螺丝数/3。

## 六、导出

- **Web / GameSnacks**：Export 面板选 `Web (GameSnacks)` 预设 → Export Project 到 `build/web/index.html`。
  `head_include` 已注入 GameSnacks SDK；游戏首帧会调用 `GameSnacks.game.firstFrameReady()`。
  建议勾选裁剪 3D 模块的自定义构建（本工程纯 2D，未引用任何 3D 节点）。
- **Android**：选 `Android` 预设，包名 `com.kingbot.screwjam`；需在导出前安装 Godot AdMob 插件并填入 AdMob 单元 ID。

## 七、当前状态与后续

工程已完成静态自检：资源引用 0 缺失、GDScript 括号/缩进 0 错误、节点路径 0 错配、100 关全部通过约束校验。

**本机未安装 Godot，因此尚未做实机运行验证。** 首次在 Godot 里打开时请重点看输出面板有无红色报错；若有，把报错贴回即可修。

后续可扩展：
- `tools/` 下加关卡难度曲线调优脚本（当前层数 2→5、颜色 2→5 递增）。
- `core/ad_manager.gd` 接真实 AdMob 单元 ID 与 GameSnacks 正式广告位。
- 加入多语言：所有 UI 文本已集中在 `main_game.gd` 与 `.tscn`，可直接替换为图标。
