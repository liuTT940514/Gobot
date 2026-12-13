# Screw Jam — Godot 4.8 出海小游戏原型

基于《拧螺丝 / Screw Jam》玩法落地的 Godot 4.8 竖屏工程（720×1280，Compatibility 渲染）。
零外部图片/音频资源，全程序化绘制与合成音效，包体极小。

## 0. 快速开始

100 个关卡 JSON 已随仓库提供，克隆后可直接运行。用 **Godot 4.8 标准版（非 .NET）** 打开 `project.godot`，F5 运行主场景 `res://games/screw_puzzle/scenes/main_game.tscn`。

关卡是生成器的产物，如需重新生成并**自动验证**（可解性 + 反贪心），运行：

```bash
python tools/generate_levels.py          # 重新生成 100 关并逐关验证
python tools/validate_levels.py          # 独立复核现有 100 关
```

> 生成器每关要连过两道关：DFS 记忆化搜索证明存在不靠道具的通关路径；反贪心过滤确保"乱点过不去"。不过就重摇箱序，最多试 200 次。

## 一、玩法与商业化结构

**核心循环**：点击彩色螺丝 → 匹配顶部工具箱（每箱 3 颗同色）直接装箱，不匹配进底部 5 格暂存孔 → 换箱时自动归集暂存孔里的同色螺丝 → 全部装完过关，5 孔满且无处可去则失败。

**策略来源**：箱序刻意与可解锁顺序解耦，当前箱子要的颜色常被压在下层，玩家必须规划先拆哪块板，否则暂存孔会被撑爆。最优解暂存峰值 3~5 格，中后期纯乱点胜率接近 0%。

**分层与障碍**（递进解锁，不是数量堆叠）：
- 半透明亚克力板（alpha 0.70 + 高光描边），底层螺丝调暗，遮挡随木板掉落动态刷新
- 冰封螺丝（第 10 关起）：同板拧掉 2 颗才解冻
- 绳索一拖二（第 20 关起）：两颗螺丝由绳相连，拧一颗另一颗自动跟随，一步占两个槽位
- 百叶窗螺丝（第 30 关起）：每步开/关交替，只在开启时可点
- 锁定木板（第 20 关起）：拧掉指定 key 螺丝才解锁
- 炸弹螺丝（第 35 关起）：步数耗尽未拧掉则失败
- 第 35 关后五类机制按关卡波浪式增减（高压关后跟回落关），不再锁死数量
- 形状螺丝（第 50 关起）：匹配从一维颜色升级为**颜色 × 形状**二维，箱子固定 `(颜色,形状)` 组合（圆/方/三角），颜色对但形状错进不了箱——硬约束机制。L1~49 保持全圆形，完全兼容旧关卡。

**求解器同步**：`validate_levels.py` 与运行时对五类机制（含绳索联动、百叶窗奇偶判定）采用完全一致的规则，任何关卡改动后跑 `python tools/validate_levels.py` 即可验证可解性与反贪心。

**变现与经济**：金币 + 生命（5 上限），过关发金币；道具 `Extra Box`（加第 3/4 个工具箱）、`Hammer`（砸碎任一板并结算其螺丝）；失败先弹 EGO 挽回页（看广告继续 / 扣 1 命重试 / 补满生命），而不是直接 Game Over。Web 端走 GameSnacks，Android 端走 AdMob，编辑器内模拟广告。

**难度曲线**：9→42 螺丝、2→6 木板、2→5 色，每 5 关一个高压关接一个回落关（锯齿波）。

## 二、目录结构

```
res://
├── project.godot                       # 720x1280 / Compatibility / 5 个 Autoload
├── export_presets.cfg                  # Web(GameSnacks) + Android 预设（已排除 tools/*, *.py, *.bat, *.md）
├── core/
│   ├── game_config.gd                  # 颜色表、箱子/生命/金币常量（Autoload: GameConfig）
│   ├── ad_manager.gd                   # AdMob / GameSnacks / 编辑器模拟（Autoload: AdManager）
│   ├── save_manager.gd                 # 关卡/金币/生命存档（Autoload: SaveManager）
│   ├── audio_manager.gd                # 程序化合成音效池（Autoload: AudioManager）
│   └── juice_fx.gd                     # 震屏/弹出/飞入动效（Autoload: JuiceFX）
├── games/screw_puzzle/
│   ├── scenes/
│   │   ├── main_game.tscn              # 主场景 + 完整 HUD（道具/经济/EGO 弹窗）
│   │   └── plank.tscn / screw.tscn / hole.tscn   # hole.tscn 是 6 个暂存孔位的实例来源
│   ├── scripts/
│   │   ├── main_game.gd                # 关卡调度、HUD、道具按钮、胜负/挽回弹窗
│   │   ├── level_loader.gd             # JSON 动态加载、关节绑定、障碍注入
│   │   ├── screw_jam_manager.gd        # 箱子队列/暂存槽/并发锁/障碍联动/道具经济
│   │   ├── screw.gd                    # 点击、遮挡几何判定、冰封/炸弹状态
│   │   ├── plank.gd                    # 分层物理木板、半透明亚克力渲染、锁定态
│   │   └── hole.gd                     # 暂存孔位
│   └── levels/level_001..100.json      # 100 关（全部经双验证器校验）
└── tools/
    ├── generate_levels.py              # 关卡生成器（含节奏曲线与障碍注入）
    └── validate_levels.py              # DFS 求解器 + 反贪心过滤器（可独立运行）
```

## 三、验证状态（2026-12-13）

| 项目 | 结果 |
|---|---|
| Godot 4.8 headless 编译 | 0 错误 |
| 正常启动主场景 | 0 业务运行错误 |
| 100 关可解性 | 100/100 PASS（独立验证器复核） |
| 反贪心过滤 | 全部通过；前 2 关宽松教学，第 3 关起胜率下降，中后期大量 0% |
| 真实引擎加载 | L1=9 螺丝/2 板、L10=21/5、L35=30/5，关节绑定与遮挡几何均正常 |
| Web 导出 | 成功（`D:/build/web/index.html`）；包体 ~32MB（官方模板含完整 3D 引擎，需自定义构建才能压到 8MB） |

## 四、关卡改动守则

任何关卡改动后务必跑验证：

```bash
python tools/validate_levels.py
```

- `solvable=YES`：存在不靠道具的通关路径
- `SolPeak`：最优解暂存峰值（3~5 为佳，0 表示水关）
- `GWin%`：纯乱点胜率（中后期应显著低于 100%）
- `PASS`：可解 + 反贪心过滤通过

## 五、导出

- **Web / GameSnacks**：Export 面板选 `Web (GameSnacks)`，导出到 `build/web/index.html`。SDK `head_include` 已注入；首帧由 `AdManager.notify_first_frame_ready()` 调用 `firstFrameReady()` + `ready()`。`threads=false`、`extensions_support=false` 已规避跨域限制。
- **Android**：选 `Android` 预设，包名 `com.kingbot.screwjam`。上架前需装 Godot AdMob 插件并填真实单元 ID；Google Play 要求 `.aab` + Gradle 构建。

## 六、后续可扩展

- 接真实 AdMob 单元 ID / GameSnacks 广告位，跑通 eCPM 数据
- Web 包体裁剪：自定义引擎构建关闭 3D 模块，压到 8MB 以内
- 按实测数据调 `validate_levels.py` 的贪心过滤阈值，平衡难度
- 4399 等渠道：准备封面/宣传图，`ad_manager.gd` 补渠道 `h5api` 分支
- 多语言：UI 文本集中在 `main_game.gd` 与 `.tscn`，可替换为图标
