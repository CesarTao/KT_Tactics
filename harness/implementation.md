# 实现与验证

## 正常入口

| 改动 | 入口与边界 |
| --- | --- |
| 阶段与规则 | [KTEngine](../kt-game/src/core/kt_engine.gd) 持有阶段、双方资源、特工和地图。顺序为 `DROPZONE → SELECT → ROSTER_REVEAL → EQUIP → EQUIPMENT_REVEAL → TACOP → EQDEPLOY（可跳过）→ DEPLOY → INITIATIVE → STRATEGY → FIREFIGHT`，后三阶段循环到 TP4。合法动作优先用现有查询，提交集中在引擎。 |
| 菜单与棋盘 | [Main.tscn](../kt-game/scenes/Main.tscn) 挂载 [MainGame](../kt-game/src/ui/main_game.gd)，脚本装配 UI 和棋盘。[选队平板](../kt-game/src/ui/kt_title_team_tablet.gd) 持有菜单草稿，确认才创建对局。棋盘 [KillzoneView](../kt-game/src/board/killzone_view.gd) 发选点与选目标信号，提交后由 `_refresh_all_ui()` 同步。玩家和 AI 的调度不同，提交共用引擎和几何。 |
| 编成、装备与任务 | 双方选队读 `KTData.PLAYABLE_TEAM_IDS`，编成由 `validate_roster()`、`confirm_roster()` 约束。队伍装备的 `selectable` 和 `implemented` 分别表示可选与局内效果已接入。次要任务与主要行动选卡由 `choose_tac_op()`、`choose_primary_op()` 提交，主要行动原卡取 v11.3 第 98 页。次要任务按赛季取卡，见下文。保持热座秘密交接与临时查看地图时的草稿。 |
| 战斗会话 | [KTCombat](../kt-game/src/core/kt_combat.gd) 管骰池、规则事件及效果。[DiceCombatModal](../kt-game/src/ui/dice_combat_modal.gd) 管交互和 AI 接管，查看地图时保留会话并锁住对局推进。射击先锁攻击骰再开放防御，爆炸／洪流逐目标结算，过热等动作级状态跨目标保存。修改时兼顾交互与 `resolve_all_shooting_targets_auto()`。 |
| 规则判定 | [规则骰](../kt-game/src/core/kt_rule_dice.gd) 随动作一次结算，正式开局和续局绑定[骰盘队列](../kt-game/src/ui/kt_rule_dice_modal.gd)。无交互修正的判定复用棋盘实体 KTDice3D，临时切换特写镜头，结束或中断时恢复原镜头和骰池。D3 由 D6 折算，演出不重取随机数。纯 AI 单方判定跳过展示。战前选区和机仆拼骰由 opposed 标识，始终展示，按小队名显示。人机仅摇玩家一侧，热座依次确认左右两侧后一起投出。射击、近战和可用先手卡的 TP 拼骰维持原结算。回归用 [rule_dice.gd](../kt-game/tests/rule_dice.gd)。 |
| 骰盘与近战 | [双栏结算](../kt-game/src/ui/kt_combat_sheet.gd) 按骰面显示，重投保留原骰索引。射击预估及 3D 骰盘摇晃不消耗对局 RNG，动画读取引擎骰点。近战在重投与交锋间处理指间武器，交锋只显示剩余成功骰。指挥重投可连续付费，同一骰只允许重投一次，计分板不列该项。 |
| HUD | 行动分组从 `_action_groups` 取，遍历用 `get_hotbar_slots()`，快捷键走 `_active_hotbar_slots`。`KTData.operative_headshot()` 共用肖像裁切。[特工详情](../kt-game/src/ui/kt_operative_details.gd) 读当前配装、实际状态及能力文本。[计分板](../kt-game/src/ui/kt_battle_scoreboard.gd) 读引擎的 `vp_by_tp`、击杀等级、计谋和任务可见性。 |
| AI | 使用 [AI 对手](ai.md) 的接口、战术规划与逐步执行入口。新增动作同时检查能否生成候选、引擎能否提交及界面如何接手。 |

- `uid` 指对局实例，`op_id` 指模板，同模板可能有多名特工。未部署特工位置可为 `(-99, -99)`，筛选优先用 `_on_board()`。
- `push_undo()` 快照只序列化 `engine.state`。撤回用新字典替换旧状态，按 UID 重取引用。RNG、会话、相机、计时器在快照之外。「继续战局」复用当前进程的引擎。

- 同队同名特工的字母按出战顺序分配，由 KTEngine.roster_letters 同时供公开名单和实例化使用。对局显示名含后缀，规则、模型和引用仍用 op_id 与 uid。验证见 tests/kasrkin_setup.gd。
- 对手的首次揭示提示仅读取 public_tac_op_of，避开正在处理的掷骰和其他弹窗。战前重投卡、设置键位页及首次揭示见 tests/rule_dice.gd。

## 数据与资源

- [KTData](../kt-game/src/core/kt_data.gd) 将地图 JSON 数组转为 `Vector2`／`Rect2`。地图开局深拷贝，队伍模板来自缓存，实战修改先复制。任务与通用装备 JSON 负责目录和描述，实际计分和行动仍在引擎。[关键行动](../kt-game/src/core/kt_crit_ops.gd)按赛季读卡。2025 对照 v11.3 第 99 页、101 页勘误和第 14 页拾取与放置规则，卡面在 kt-game/assets/crit_ops/2025/。2026 继续采用 v12.1 第 114、116–118 页，卡面在上一级目录。前 3 张规则共用。
- 次要任务按对局 season 隔离。2025 沿用 v11.3 第 100–101 页、tac_ops.json 和原有 ID。2026 用 v12.1 第 119–121 页、tac_ops_2026.json 和独立的 26_ 前缀。卡面的追击歼灭对应队伍数据的搜索与摧毁。两季各 4 类 × 3 张，仍按队伍原型过滤。第 122–123 页旧卡勘误不加入新版卡池。
- [2026 战术行动](../kt-game/src/core/kt_tac_2026.gd) 接战略计划、伤亡、任务行动与 TP 末计分。提名后对手复选不消耗其战略行动。追踪者由本 TP 已揭示任务的 chosen 列表派生，以特工状态和 icon_secure 标识，避免另画覆盖血条的标签。正式对局开启 tac_interactive，由 [战术选择面板](../kt-game/src/ui/kt_tac_decision.gd) 处理战利品落点、染血和扫描兑换。扫描按 TP 末控制权筛选双方放置的标记，分值取放置时的快照，未选或未控制的标记保留。AI 推演不等待交互。破坏按重型地形组件及近距离地图墙体与门洞围成的连通区判断房间。
- [新版专项](../kt-game/tests/tac_2026.gd) 覆盖十二张卡、两季拒选、六张新版地图双方落位和交互。旧版选卡用 tests/tac_op_picker.gd，新版在脚本后加 -- --2026。
- 界面传入 season 和 mission_number（1–9）。旧调用省略赛季时按 2026 解释。内部 mission 1–9 保留原义，10–15 对应 2025 的 4–9 号。共用 secure 指令，destination 可指示移动法球、编译或传输数据、解锁目的地。2025 申索主张、重启与 2026 序列代码共用先手弹窗中的 assign_code。重启从 TP1 秘密选择，申索主张从 TP2 先手先选。使用 choose_initiative 区分拼骰胜者与实际先手，TP1–3 的 ± 卡归拼骰败方，后手额外 CP 从 TP2 起算。战前让出选区权则获重投卡。
- 地形行动的 targets 列出全部合法目标，显式选择必须重新验距和检查堵门。验证入口为 tests/crit_ops.gd、title_menu.gd、battle_scoreboard.gd 和 tomb_world_passages.gd，覆盖实战选门射线与先后手弹窗。
- 电脑端仓库直接维护游戏资源和队伍清单。新增队伍后请核对 data/teams/manifest.json。
- [棋子清单](../kt-game/assets/minis/manifest.json) 按 `op_id` 登记本地 OBJ、贴图、TTS 来源和朝向。死亡守望的源模组为 `3336372255`、棋子袋为 `ac4197`，人物网格是父件，底盘是子件。其他阵营核对具体对象层级再导入。Godot 复用游戏底盘和材质加载。

## 核验

在项目根目录运行，专项测试将 `run_all.gd` 替换为对应脚本。桌面运行和依赖见[本地部署说明](../README.md)。

```powershell
$whktGodot = 'godot'
& $whktGodot --headless --path kt-game -s res://tests/run_all.gd
```

- 咒缚军团 `IMP-LD` 依据本地《咒缚军团 官中修订版 v1.0》及末页勘误。[阵营脚本](../kt-game/src/core/kt_legion.gd) 管理具现与业火。标识须完整放在具现区，特工底座进入标识控制范围即可跨出区域边界。阵亡计分按八人，开局只部署军士和另一人。预备队保留在 `operatives`，场上查询须检查 `deployed`，不能仅看 `ready`。通用 AI 能放具现标识和激活预备队，未实现专属战术决策。TTS 本机模组 `3837669956` 的 Models 缓存使用 `scene_<URL 的 SHA-256>.scene`，这批文件内容是 OBJ。两种军士共用同一模型。军士与旗手须保留清单的子模型缩放 child_scale，不改变底座。回归用 [legion.gd](../kt-game/tests/legion.gd)，需先导入模型和卡面。
- 战斗用 `combat_resolution.gd`、`guard_action.gd` 及阵营专项，界面用 `action_panel.gd`、`battle_scoreboard.gd`、`title_menu.gd` 或对应选卡脚本。地图与 AI 的专项入口见各自专题。
- 资源或新脚本类未识别时先用 `--headless --editor --path kt-game --import`。从 `Dictionary`、`Array` 取出的 Variant 按需显式标注类型，避免 `:=` 推断错误。
- 以必要专项和核心回归为主。完整流程故障可以使用 `scenario_playtest.gd` 或界面驱动定位，例行整局试玩由玩家完成。
