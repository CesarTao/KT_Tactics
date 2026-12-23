# KT-Tactical

KT-Tactical 是基于 Godot 4 和 GDScript 的杀戮小队中文桌面模拟器。支持本地热座、AI 对战、小队资料浏览和 Markdown 战报。规则引擎负责判定和结算，3D 棋盘负责交互与呈现。本地战术 AI 可以离线运行，也可以让大语言模型参与选择行动方案。

当前包含 7 支小队。2025 赛季有沃库斯和墓穴世界，2026 赛季有六张墓穴世界地图。每季分别提供 9 个主任务和 12 个次要战术任务。各阵营的自动化程度和已知限制见[实现进度](harness/progress.md)。

## 项目来源

本项目基于 [digitalghost/WHKT-dice](https://github.com/digitalghost/WHKT-dice)的 Godot 电脑端进行二次开发。

特别感谢原项目作者 digitalghost 的开源工作，以及群友和战锤爱好者们已有的努力与成果。原项目构建的游戏框架、规则引擎与三维战场系统，为本项目的开发奠定了重要基础。

在此基础上，本项目进一步扩展了杀戮小队、赛季地图、任务系统、
规则自动化、战术 AI、LLM 辅助决策及对局战报等功能。

原项目采用 Apache License 2.0 开源协议，本项目保留其原有许可声明。规则、卡面、模型、贴图、音效、字体和商标涉及各自的权利人。





[启动](#启动) · [项目结构](#项目结构) · [AI 设计](#ai-设计) · [模型配置](#模型配置) · [地图素材](#地图素材) · [测试与排查](#测试与排查)

## 启动

开发和回归使用 [Godot 4.7.2 Standard](https://godotengine.org/download/archive/4.7.2-stable/)。从仓库根目录打开 `kt-game/project.godot`，等待首次导入完成，按 **F5**。启动游戏无需 Python、Tabletop Simulator、创意工坊订阅或模型密钥。

**Windows** 可以双击 [Start-WHKT.cmd](Start-WHKT.cmd)。脚本优先使用环境变量 `GODOT_BIN` 指定的可执行文件，未设置时尝试仓库下的 `.local/Godot-4.7.2/Godot_v4.7.2-stable_win64.exe`，最后查找 PATH 中的 `godot.exe`。引擎本体不随源码分发。

以下命令均在仓库根目录执行，假设 `godot` 已在 PATH 中。首次检出、切换引擎或更新资源后先导入。Windows 下查看测试输出建议用控制台版引擎。

```powershell
godot --headless --path kt-game --import
godot --path kt-game
```

## 项目结构

| 路径 | 职责与建议阅读入口 |
| --- | --- |
| [kt-game/scenes](kt-game/scenes) | [Main.tscn](kt-game/scenes/Main.tscn) 是启动场景，[MainGame](kt-game/src/ui/main_game.gd) 组装菜单、棋盘、结算界面和 AI 调度。 |
| [kt-game/src/core](kt-game/src/core) | [KTEngine](kt-game/src/core/kt_engine.gd) 持有对局状态并执行动作。[KTGeometry](kt-game/src/core/kt_geometry.gd) 处理路径、视线和控制范围，[KTCombat](kt-game/src/core/kt_combat.gd) 处理攻防骰池与规则事件。AI 逻辑也在本目录。 |
| [kt-game/src/board](kt-game/src/board) | [KillzoneView](kt-game/src/board/killzone_view.gd) 管理 3D 棋盘、镜头、选点与移动预览。棋子、桌面骰盘和地形分别构建。 |
| [kt-game/src/ui](kt-game/src/ui) | [战斗结算](kt-game/src/ui/dice_combat_modal.gd)、[规则骰盘](kt-game/src/ui/kt_rule_dice_modal.gd)、[计分板](kt-game/src/ui/kt_battle_scoreboard.gd)、模型传输与战报。 |
| [kt-game/data](kt-game/data) | [teams](kt-game/data/teams) 存放小队和武器，[core](kt-game/data/core) 存放通用规则、装备和任务，[maps](kt-game/data/maps) 存放地图，[ai/maps](kt-game/data/ai/maps) 存放预先标注的区域和通路。 |
| [kt-game/assets](kt-game/assets) | 模型、贴图、卡面、字体和音频。保留资源旁的 `.import` 与脚本的 `.gd.uid`，本地导入缓存 `.godot/` 由引擎生成。 |
| [kt-game/tools](kt-game/tools) | 维护地图、词条、AI 地图分析与地形资源的生成工具。部分需要原始素材，运行前先确认输出位置。 |
| [kt-game/tests](kt-game/tests) | 可独立执行的 Godot 测试脚本。 |
| [harness](harness/README.md) | 开发记录、专题设计、测试入口及待验证问题。 |

### 一局游戏如何推进

```text
DROPZONE → SELECT → ROSTER_REVEAL → EQUIP → EQUIPMENT_REVEAL
         → TACOP → EQDEPLOY（可跳过）→ DEPLOY
         → INITIATIVE → STRATEGY → FIREFIGHT（共四个转折点）→ GAME_OVER
```

一次玩家移动可以从 [MainGame](kt-game/src/ui/main_game.gd) 与 [KillzoneView](kt-game/src/board/killzone_view.gd) 的选点交互追到 `KTGeometry.validate_move_path()` 和 `KTEngine.execute_move()`。规则通过后，界面从引擎重新读取位置、剩余行动点和可用动作。撤回会替换状态字典，跨撤回保存引用时要记住特工 UID，再用 `get_op(uid)` 重取。

增加新规则时，先核对引擎的动作查询和执行入口，再补玩家交互、AI 候选及专项测试。修改射击或近战时，同时检查交互式结算和自动结算。规则骰由引擎产生，动画复用已经确定的结果。具体入口见[实现与验证](harness/implementation.md)。

## AI 设计

 `MainGame._run_ai_step()` 按当前阶段选择调度入口。以下是交战阶段一次普通激活的调用路径，箭头表示数据或控制流。

```mermaid
flowchart TD
    Host["MainGame · 调度"] --> View["AIInterface.observe · 可见局面和修订号"]
    View --> Agent["DecisionAgent · 战略意图与激活选择"]
    Agent --> Search["TacticalPlanner · 在引擎副本上生成行动链"]
    Search --> Eval["路径、伤害、敌方回应、交换和得分预测"]
    Eval --> Rank["精评、紧迫性复核和排序"]
    Rank --> Local["本地选择"]
    Rank --> Model["可选的模型选择"]
    Model --> Check["校验候选 ID 和局面修订号"]
    Check -->|失效或失败| Local
    Check -->|有效| Step["next_activation_action · 按实况复核下一步"]
    Local --> Step
    Step --> Submit["AIInterface.submit · 引擎校验与执行"]
    Submit --> Host
```

### 1. 观察与决策边界

[AIInterface](kt-game/src/core/kt_ai_interface.gd) 用 `observe()` 提供可见字段、当前决策窗口及合法命令，过滤尚未公开的敌方任务。移动试算使用 `estimate_movement()`。在交战阶段，宿主用 `command()` 构造带修订号的请求，经 `submit()` 交给引擎。开局编成、装备、战略行动和骰池另有各自的调度入口。

[DecisionAgent](kt-game/src/core/kt_ai_decision_agent.gd) 持有当前计划、候选、模型请求和已选行动链。后台搜索使用 `copy_for_ai_estimate()` 得到的引擎副本。等待时宿主稍后再次轮询，局面变化后重新评估。模型只收到构造好的决策输入，不能直接修改棋盘或提交任意坐标。

### 2. 从全局目标到特工职责

| 层次 | 主要实现 | 输出 |
| --- | --- | --- |
| 开局 | [死亡守望开局](kt-game/src/core/kt_deathwatch_setup_ai.gd)、[特工画像](kt-game/src/core/kt_dw_profiles.gd) | 按公开对手信息评价合法阵容。当前 11 名特工可组成 266 套合法五人队，比较分甲保火力、综合近战、防御及角色搭配。 |
| 对局与转折点 | [对局规划](kt-game/src/core/kt_ai_match_plan.gd)、[战略意图](kt-game/src/core/kt_deathwatch_intent_ai.gd)、[先手评估](kt-game/src/core/kt_ai_initiative.gd) | 估算关键、击杀和战术行动的得分空间，记录路线缺口、争夺目标与支援职责，随对局更新。 |
| 地图与路径 | [地图分析](kt-game/src/core/kt_ai_map_analysis.gd)、[区域图](kt-game/src/core/kt_ai_region_graph.gd)、[路径搜索](kt-game/src/core/kt_ai_routes.gd) | 将静态区域、门墙状态与在场威胁结合，生成可验证的路径和落位。两季墓穴世界均有区域数据，可按 F8 查看调试层。 |

死亡守望有专用的开局、整局规划和战术策略。其他小队复用通用决策及各自已接入的规则分支。排查其他阵营时先看 [KTAI](kt-game/src/core/kt_ai.gd) 与宿主的阵营判断。

### 3. 搜索、评分和复核

[战术规划器](kt-game/src/core/kt_ai_tactical_planner.gd) 的 `activation_options()` 从可激活特工出发，在 AP 预算内组合移动、开门、冲锋、攻击、任务等动作。`_shortlist()` 保留各特工和不同动作类型的候选，再对入围方案做高成本评估。路径和敌方回应都有采样上限，低风险估计仍可能漏掉路线。

- [战斗预测](kt-game/src/core/kt_ai_combat_forecast.gd)和[伤害模型](kt-game/src/core/kt_ai_damage.gd)估算攻击结果、击杀和自身损失。
- [敌方回应](kt-game/src/core/kt_ai_enemy_response.gd)分别评估戒备打断、下一次激活和较晚的威胁。队友先开门再射击、通讯兵先增援 AP 等条件分支单独计算。
- [交换评价](kt-game/src/core/kt_ai_exchange.gd)与[任务预测](kt-game/src/core/kt_ai_objective_forecast.gd)将伤亡、后续行动机会和预计得分纳入行动链评价。

总分包含基础分和紧迫性。紧迫性达到 **2.0** 的方案先与同一特工最高分的非紧急方案比较总分，平分通过。只要有通过者，就在通过者中选择。否则全队按总分竞争，同分时推迟零紧迫性方案。复核发生在截取模型候选之前，入口为 `_order_activations()`。

### 4. 模型选择与逐步执行

正常激活最多向模型提供 12 个候选。唯一候选、相近的常规走位和明显领先的低风险得分方案可由 `_local_activation_reason()` 直接决定。模型可返回候选 ID，并在提供得分路线时选择允许的计划调整。请求失败、回复过期或候选无效时会走校验、重试或本地回退分支。反应和骰池有本地处理逻辑。

选定方案后，`next_activation_action()` 调用 `TacticalPlanner.next_action()`，每次只取下一步。实际伤害、门墙变化或戒备中断可能使原路径失效，因此余下动作需要按当前状态复核。更多细节见 [AI 专题](harness/ai.md)。

## 模型配置

默认使用本地战术 AI。要启用模型，在 **设置 → AI 对手** 开启辅助，选择服务并填写自己的密钥，点击“测试连接”，然后保存。关闭辅助并保存即可恢复本地模式。

| 服务 | 地址与模型 | 可选环境变量 |
| --- | --- | --- |
| DeepSeek | 预设 `https://api.deepseek.com/chat/completions` 和 `deepseek-v4-pro` | `WHKT_DEEPSEEK_API_KEY` |
| Claude | 填写兼容 Chat Completions 的完整地址及模型 ID。远程地址要求 HTTPS，本机回环允许 HTTP。 | `WHKT_LLM_API_KEY` |

[配置页](kt-game/src/ui/kt_llm_settings.gd)按服务隔离密钥，默认只在当前进程使用。Windows 可选凭据保管箱，可能随账户同步。清除游戏密钥不会清除系统环境变量。不要把个人密钥写进项目、战报或示例配置。

连接测试只发送一条简短提示。启用后的模型请求会发送局面摘要和候选，可能产生费用。Claude 主路失败时，如果已配置 DeepSeek，可能向备用服务发送同一决策。请求与响应解析见[传输层](kt-game/src/ui/kt_llm_chat_transport.gd)。

## 地图素材

| 层 | 文件与用途 |
| --- | --- |
| 规则 | [地图 JSON](kt-game/data/maps) 中的边界、地形、部署区、目标、通道和传送台，由 `KTData.load_map()` 读取。移动和射线以规则几何为准。 |
| 外观 | 地图的 `tts_scene` 引用 `*_scene.json`。每个组件有变换、来源 GUID 和 `parts`，可开闭组件另有 `opened`。运行时[场景装配器](kt-game/src/board/kt_tts_map_visuals.gd)通过[资源清单](kt-game/assets/terrain/tomb_world/manifest.json)加载项目内网格与贴图。 |
| 战术 | [AI 地图数据](kt-game/data/ai/maps)按地图 ID 匹配。改动通路或目标后，检查区域关系和战术标注是否仍成立。 |

两季共 12 张墓穴世界地图复用 32 个 Godot 网格和 29 张贴图。源缓存文件名只作为查询键。打开舱门或破拆墙时，渲染器按规则状态切换组件。缺少资源时保留简化外观，专项测试会报告缺失项。

**只有维护者更换或新增外观素材时才需重新生成。** [转换工具](kt-game/tools/bake_tomb_world.gd) 读取本地 TTS 缓存，按场景清单提取网格、楼板顶面和贴图，写入 `kt-game/assets/terrain/tomb_world/`。运行前保存已有改动，更新后检查清单及资源差异。普通运行和首次导入跳过此步骤。

```powershell
$mods = Join-Path $env:USERPROFILE "Documents/My Games/Tabletop Simulator/Mods"
godot --headless --path kt-game -s res://tools/bake_tomb_world.gd -- "$mods"
godot --headless --path kt-game --import
godot --headless --path kt-game -s res://tests/tomb_world_assets.gd
```

位置、通行代价和门框规则见[地图与几何](harness/geometry.md)。制作独立发行包时须包含运行时读取的 JSON 和动态引用的网格、贴图，并在导出的程序中单独验证。

## 测试与排查

导入成功后用 `-s` 运行 [tests](kt-game/tests) 下的脚本。例如：

```powershell
godot --headless --path kt-game -s res://tests/run_all.gd
godot --headless --path kt-game -s res://tests/ai_activation_planner.gd
godot --headless --path kt-game -s res://tests/ai_primary_agent.gd -- --loopback
```

| 改动范围 | 推荐专项脚本 |
| --- | --- |
| 启动、菜单与规则 | `title_menu.gd`、`run_all.gd`、`crit_ops.gd`、`tac_2026.gd` |
| 地图外观与通路 | `tomb_world_assets.gd` 全图开闭检查，`tomb_world_01.gd`、`tomb_world_02.gd`（可追加 `-- --map-number=3` 至 `6`）、`tomb_world_26.gd`、`tomb_world_passages.gd`、`tomb_world_teleport.gd` |
| AI 开局与得分 | `deathwatch_ai_opening.gd`、`ai_match_plan.gd`、`ai_map_analysis.gd` |
| 寻路、风险与激活顺序 | `ai_routes.gd`、`ai_enemy_response.gd`、`ai_activation_planner.gd` |
| 缓存与性能 | `ai_response_cache.gd`、`ai_response_equivalence.gd` |
| 模型和战报 | `llm_settings.gd`、`ai_primary_agent.gd`、`ai_battle_timeline.gd`。上面的 `--loopback` 使用本机模拟服务。 |

排查一次不合理的激活时，先打开 `kt-game/build/ai-reports/` 下对应的 Markdown 战报。该目录默认不提交。

1. 看“行动链生成”和候选详情，确认期望动作有没有进入精评。没有出现时先查合法动作、路径采样与候选裁剪。
2. 看基础分、紧迫性、同人复核和敌方回应，区分评分偏差与激活顺序问题。
3. 对照本地首选、实际采用和执行记录，确认是否发生模型改选、局面变化或战后重规划。
4. 排查耗时时区分本地搜索与模型等待。[回应缓存](kt-game/src/core/kt_ai_response_cache.gd)分别复用回应、单人预测、射线、路线和路径校验。可在启动前设置 `WHKT_AI_NO_REUSE=1` 做对照，测试结束后清除该变量。
