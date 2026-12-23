# AI 对手

适用当前 Godot 工作树，核对于 2026-12-14。阵营打法集中在[死亡守望战术手册](../kt-game/docs/deathwatch-ai-playbook.md)，历史架构讨论见[设计记录](../kt-game/docs/deathwatch-ai-design.md)。

## 待验证方案：用烟花算法细化移动落点

尚未实现。先只在 [战术规划器](../kt-game/src/core/kt_ai_tactical_planner.gd) 的 `_routes` 给己方单次移动补充候选。保留原方案和不同战术方向的代表点，沿用现有区域关系、AP 行动链、`kt_ai_routes.gd` 寻路和 `KTGeometry.validate_move_path` 合法性检查。烟花只搜索连续平面上的终点，不直接生成穿墙路径。

- 第一轮围绕高分点密集小范围采样，给其他方向留少量大范围探索。起测可用优质点 0.3–0.8 寸、8–12 个火花，次优点 0.8–1.5 寸、5–8 个，探索点 1.5–3 寸、3–5 个。半径受剩余移动限制。这些数值尚未调优。
- 部分样本沿掩体边缘、射线开合、目标控制圈、门口、雷区和冲锋距离边界定向偏移。先去重、筛合法性和路径成本，再看剩余 AP 能否攻击、战后自救及下一 TP 支援。只对少数入围点算完整敌方回应、交换和得分。有预算才围绕新优胜点再细化一轮。
- 独立固定随机种子，不消耗对局骰子。限制采样数、昂贵评估次数和耗时，复用同状态结果，超预算保留已验证方案。敌方回应不递归放烟花。
- 同局面、同预算对照原搜索、均匀加密、普通烟花、规则引导烟花。检查漏掉的可行攻击、安全落位、预期伤亡、VP 和 P50/P95 耗时。单步有稳定收益后再试移动、射击、冲刺的多落点联合优化。

## 调用链与边界

| 层 | 职责 |
| --- | --- |
| [MainGame](../kt-game/src/ui/main_game.gd) / [KTAIDecisionAgent](../kt-game/src/core/kt_ai_decision_agent.gd) | `_run_ai_step()` 驱动阶段和激活。开局、TP 和正常激活按当前局面生成候选，模型从候选 ID 中选择。正常激活中，唯一候选、同一特工同目标同姿态且收益和风险相近的常规走位、明显领先的低风险得分方案由本地决定。阈值见 `_local_activation_reason()`，战报标明来源。反应、骰池和逐步执行有本地分支。过期响应按局面修订号丢弃，模型链路失败回退本地候选。 |
| [KTAIInterface](../kt-game/src/core/kt_ai_interface.gd) | 提供可见局面、合法命令和移动试算，过滤对方未公开任务。落点、路径和行动合法性由引擎检查，提交前复核。 |
| [对局方案](../kt-game/src/core/kt_ai_match_plan.gd) | 死亡守望根据比分、敌方任务上限和己方可兑现得分生成取胜路线，按局面更新。特工可以承担主辅职责，目标仍多用单点锚定。 |
| [战术规划器](../kt-game/src/core/kt_ai_tactical_planner.gd) / [路径](../kt-game/src/core/kt_ai_routes.gd) | 为可激活特工生成合法行动链，在 AP 内组合转移、冲刺、冲锋、射击、近战、戒备、开门、破拆等。移动搜索考虑门墙状态与通行代价，覆盖范围受离散采样和剪枝限制。用目标推进、净 VP、死亡风险、补刀和激活紧迫性比较整条链。落点初筛的 `_shelter()` 按实体地形 `light` 与 `KTGeometry.HEAVY_TERRAIN_KINDS` 估算邻近掩体，排除 exposed。开门移除阻挡体，门框仍可计入。实际掩护由射线判定。回归见 [ai_routes.gd](../kt-game/tests/ai_routes.gd)。 |
| [战斗预测](../kt-game/src/core/kt_ai_combat_forecast.gd) / [敌方回应](../kt-game/src/core/kt_ai_enemy_response.gd) | 使用团策、状态修正后的武器和防御配置，对高威胁复评合法攻击链。近战按结果重估终态风险，有剩余 AP 时可估条件后续。风险以有限候选估算，阵营主动能力和多敌人先后响应仍有覆盖缺口。 |
| [任务预测](../kt-game/src/core/kt_ai_objective_forecast.gd) / [先手](../kt-game/src/core/kt_ai_initiative.gd) | 估算能兑现的《主宰》标识与破坏敌方任务价值，考虑下 TP 先手概率和接续威胁。比较先后手实际收益、保留先手卡的价值和败方 CP，再决定是否出卡。 |

## 战术约定与当前边界

- 烟雾精评比较同一落点有烟与无烟的射击压力。压力降幅须大于 4，携带主宰标记或半血及以下须大于 2。若压力下降且阵亡率下降超过 10 个百分点也可入选。阈值为启发值，见 _worth_smoke。隐匿下能合法完成整条计划时默认隐匿。死亡守望手册规定每点最多一名留守者，TP3、TP4 战略结束时力争剩余不超过 3 CP，TP2 可保留更多。
- 地图通过 `KTData.load_map()` 统一补足 `close_quarters`，两赛季墓穴世界及训练图均为真。AI 主动关门需 `operate_hatch` 携带 `close=true`，原开门请求不能反向执行。规划比较双方通行收益和队友射线损益，实际目标、AP 和门洞占用仍由引擎裁定。
- TP2–4 对入围的非条件方案比较最多两条攻击及两条争点回应，随后至多推演三次激活。按射击击倒与存活、近战采样终态分别取已采样最不利回应，再按战斗结果概率加权。临时得分和后续得失统一每净 VP 6 分，取消原先 TP2–3 的失分折扣和封顶。候选 `vp` 已含后续修正，战报和模型的 `follow_up.net_vp` 是这部分增量，不要再相加。多种战斗结果下只展示代表分支，不锁定后续队友行动。
- [交换评价](../kt-game/src/core/kt_ai_exchange.gd)按不同目标的击倒组合、反击损失和击杀等级表计算双方收益，TP4 计领先奖励。己方计主要行动加分，对方只用公开任务。已揭示《主宰》时估算回应额外送出的标记，受单轮和总分上限约束。剩余战力按可用激活、APL、耐伤和武器配置估算，独立于 VP。战斗结果和连续回应概率仍为近似。
- 同一 TP 内保留选定分支的后续争点任务，最多两名队友。每次激活重新生成合法行动链，只有仍能改善指定目标且净得分为正的方案获得协同加分。战报显示回应、接续顺序和预计分数。
- 当前只给死亡守望做了专属开局、战略、交战取舍与手册。卡舍津、执政官之手、洁天使隐伏者可由电脑控制，主要走通用规划和确定性抉择。被动规则生效与主动能力被 AI 合理使用应分别检查。

## 2025、2026 墓穴世界地图分析

- `map.id` 是稳定规则标识。换边、部署装备地形、移动掩体和操作门墙统一增加 `terrain_revision` 触发棋盘刷新。不要再给 ID 拼接后缀，否则地图分析和 F8 都会失效。[地图专项](../kt-game/tests/ai_map_analysis.gd)用 06 号图正常部署四件地形后验证候选携带地图分析，并另测换边。

- `KTData.has_tomb_analysis()` 统一判断两个赛季的 12 张地图是否启用分析与 F8。区域中心、半径和关联目标在 [生成脚本](../kt-game/tools/build_ai_map_analysis.py) 的 `AREAS` 和 `AREAS_26`。改动规则几何或标注后，从项目根运行 `python kt-game/tools/build_ai_map_analysis.py`，重建 `kt-game/data/ai/maps/`。只更新新版时追加 `--season 2026`。集结、门侧、争点和观察线是候选，不固定阵营、路线或操作顺序。
- [关系图](../kt-game/src/core/kt_ai_region_graph.gd)按当前门状态、设备、传送与通行附加距离估算路径，1 AP 按一次转移折算。用于双方关键行动预估及激活搜索。实际路径由 Routes 和引擎验证。[落位评价](../kt-game/src/core/kt_ai_map_analysis.gd)复用固定位置回应，另估移后射线、冲锋、支援和各点投入 APL 差。机动射线每敌只采样一处观察位。TP4 关闭未来布局加分。战报的地图分已包含在走位项里，预计 APL 差不含当前特工。
- 对局中 F8 依次查看区域与观察线、路网与 AI 激活初始路线、所选特工的威胁采样，再按关闭。悬停采样点看分项。黄线不追踪临场改案。图层默认关闭。
- [地图专项](../kt-game/tests/ai_map_analysis.gd)覆盖两季 12 图双侧、门状态、传送、威胁时序、控制投入和图层切换。脚本后追加 `-- --bench` 在 2025 赛季 06 图固定 TP1 局面对比启用与禁用分析的整队候选，不调用模型。

## 模型和战报

- 设置可直接选 DeepSeek，或使用 Claude 主路。使用 Claude 时每个新决策都先尝试主路，失败或超时后可切 DeepSeek，服务和模型为 `https://api.deepseek.com/chat/completions`、`deepseek-v4-pro`。[AI 对手设置](../kt-game/src/ui/kt_llm_settings.gd)按服务隔离临时密钥。Windows 可选 PasswordVault，异步读取期间使用本地策略，地址变化不能继承旧密钥。连接探测与对局请求独立。验证见 `tests/llm_settings.gd` 及 `tests/ai_primary_agent.gd -- --loopback`。仅在隔离的用户目录下为前者传入 `-- --isolated-config` 测试写入。环境变量为 `WHKT_LLM_API_KEY` 与 `WHKT_DEEPSEEK_API_KEY`。排查从[传输层](../kt-game/src/ui/kt_llm_chat_transport.gd)及决策代理读超时、重试、解析与回退。
- [战报](../kt-game/src/ui/kt_ai_battle_report.gd)在项目内运行时写入 `kt-game/build/ai-reports/`。先找有「对局结束」的报告，再看玩家与 AI 时间线、候选、分项评分、模型提供的简短理由和链路汇总。
- 待做局面回放，区分方案未生成、被剪枝、引擎拒绝或评分落后。实际节约的模型等待时间与整局得分变化需结合新战报判断。
- 专项入口见 `kt-game/tests/` 的 `ai_activation_planner.gd`、`ai_enemy_response.gd`、`ai_match_plan.gd`、`ai_primary_agent.gd`、`ai_command_boundary.gd` 和 `ai_battle_timeline.gd`。按改动选择运行。排查链路可先用模拟响应做可控复现。
- 地图识别和模型调用分工见 [ai_primary_agent.gd](../kt-game/tests/ai_primary_agent.gd)，关门、TP4 控制权、不同回应和队友接续见 [ai_activation_planner.gd](../kt-game/tests/ai_activation_planner.gd)。

## 2026-12-14 死亡守望规划

- [特工画像](../kt-game/src/core/kt_dw_profiles.gd)按公开队伍规模和对方特工目录中的甲保分布评价全部合法五人组合。11 名死亡守望的相对评分包含近战（含近战抗性）、轻甲 5+/6+、中甲 4+、重甲 3+/2+ 火力和防御（血量、甲保及射击防护）。部署按揭示后的阵容加权，战中按目标甲保取火力。取消群体压制维度和按敌方人数叠加的火力奖励，实际武器规则仍由战斗系统结算。现有数据共 266 套，先取最高分，再按成员重复度选出四套备选。相对权重不代表实测胜率。标准编制 ≤6 人视作精英队。军士、庇护者、剑术大师加射击和自由位是软偏好，神射手不重复占位。对精英提高粉碎者权重，沃库斯对非精英提高夺首者权重并允许替代剑术大师。验证见 tests/deathwatch_ai_opening.gd。
- 主任务预测分为赛前可达性估算和激活时引擎副本推演。先手拼骰后 AI 比较两种开局和额外 CP 的价值，序列代码按连续长度与对手已有数字估值。2025 申索主张和重启按公开控点局面估值，重启未揭示的选点不进入 AI 观察。死亡守望反应中禁用手环与伺服颅骨，包括借助颅骨的破拆。
- [对局规划](../kt-game/src/core/kt_ai_match_plan.gd)区分争胜目标、当前预期、所选方案与估算上限。跨激活可达性只影响未来窗口和任务分派，开门、破拆、占领仍走现有引擎。决策代理沿用上一份职责，按交换损失、携标风险和实况伤势调整补位。战报中的延续和补位是规划意图，执行时会重新检查合法性。
- [战术规划](../kt-game/src/core/kt_ai_tactical_planner.gd)对未出手的入围方案探测后续射击、相邻观察位机动射击、直线冲锋和近战。机会加分不计入 VP。近战后条件攻击只在对应采样终态下参与交换与得分估算。追加攻击击倒估算门槛 35%，补位损失门槛 45%，均为待战报校准的启发值。
- 复查入口为 tests/ai_match_plan.gd 的墓穴世界 06、跨 TP 和补位场景，tests/ai_activation_planner.gd 的隔墙冲锋、近战后戒备与续射对照，tests/deathwatch_ai_opening.gd 的编成和秘密隔离。

## 生存、激活顺序和地图支援

- 开门协同和已开舱门的 3 AP 射击预测共用穿门折线采样，在副本逐段验证转移、冲刺与攻击。仍为有限搜索。复现 2026 墓穴世界 02 的 hatch_17 热熔威胁见 `tests/ai_enemy_response.gd` 的 `_test_melta_lane`，含开门者已行动与射手只有 2 AP 的对照。
- 生存方案保留任务推进分，落点风险与激活紧迫性分别评价，取消按远离敌人和规避伤害额外累计的走位奖励。失分、远离目标或损失进攻机会的撤退降低紧迫性，半血及以下、携带主宰标记或阵亡概率下降至少 30 个百分点时保留原紧迫性。验证见 `tests/ai_activation_planner.gd` 的 `_test_timing`、`_test_sword`、`_test_escape` 和 `_test_smoke_protects`。

- 部署沿用 defend、center、attack 标识，枚举未部署人员的分配。采用基础方向权重和成员画像。人数和前后站位均无硬性约束，单独进攻会比较近战和抗压能力。已部署人员不重新摆放。
- 战术搜索在耐伤不超过一半、携标、职责提示风险或反应激活时检查等待损失。死亡守望可在反应首动作前用《占卜仪追踪》切换隐匿，费用与军士免费机会交由引擎检查。跨轮比较本人的新增暴露和优先级最高的另一名队友，共用一次首激活机会。
- 墓穴世界有区域图的地图按己方目标与中场的路径识别侧向舱门，结合门两侧友军与附近敌人评价开关。2026 双方以当前部署区判断本方点与中线点，02 图中线为 obj_3。新版支援路线允许跨多扇门，不沿用旧图 24 寸等效成本上限。仅给 8 寸内的关闭舱门补充接近位置，破拆口和传送不计作支援舱门。战报搜索“生存规划”“争用首激活”“侧向支援”。
- 验证入口为 tests/deathwatch_ai_opening.gd 的兵力压力对照，tests/ai_activation_planner.gd 的携标伤员与 2/3 AP 追击对照，tests/ai_map_analysis.gd 的 04 图双侧舱门。

## 开局与协同风险

- 已取消三次赛前地图分析，暂停 TP1 理想落位。[开局](../kt-game/src/core/kt_deathwatch_setup_ai.gd)按对手队伍规模评价编成，装备沿用揭示后的阵容偏好，正常部署仍检查地形、目标距离和合法性。没有 dw_tp1_stage 预约和追踪奖励。对局中的现有地图数据及 F8 保留。
- [回应预测](../kt-game/src/core/kt_ai_enemy_response.gd)对原本受遮挡的射击检查卡舍津侦察兵扫描，并采样烟雾边界内的射击位置。射击分布见下方共享伤害分布，交换评价合并不同射手的伤害，后续行动按干预机会折算。不能当成完整骰池或全激活序列的精确概率。
- 未明确产生行动收益的侧向通道加分上限 0.3。争点职责可以请求接应，已占领且无邻近敌方 APL 压力的守员也可参与。攻击时限制偏离路线的扣分，实际控点损失仍参与结算推演。
- 对照入口为 tests/deathwatch_ai_opening.gd、ai_enemy_response.gd、ai_exchange.gd、ai_activation_planner.gd、ai_map_analysis.gd 和 ai_match_plan.gd，分别覆盖取消赛前落位、解除遮挡、连续伤害、反应改标、开门奖励与守员接应。

## 全队激活顺序与后续争点

- 战术规划对每名可激活特工计算等待威胁，保留各人的候选进入精评。base_score 与 urgency_score 相加得到 score，紧迫性达到 2.0 时，在截取模型候选前与同一特工最高分非紧急方案比较总分，平分通过。有通过者时只开放通过复核的方案，否则全队按总分竞争，同分时零紧迫性推迟。战报“激活规划”记录阈值、同人复核与推迟的最高分方案。验证见 `ai_activation_planner.gd` 的 `_test_timing`、`ai_battle_timeline.gd` 和 `ai_primary_agent.gd`。已验证能降低延后冲锋风险的队友行动，其时机收益计入紧迫性一次。
- 关闭的舱门按两名不同敌人的开门及射击能力估算额外风险，单独记录在 gate_risk，避免当成一次立即攻击。已开舱门的出口参与 3 AP 连续移动采样。开门后会试算让位、门框两侧突进或转移射击。已有开放通道时，粗搜冲锋没有接触指定目标会补做精搜。只采样部分路线和最强通道，未穷举所有敌方激活排列。2026 墓穴世界 06 的重武器突进和破拆口冲锋见 `tests/ai_enemy_response.gd` 的 `_test_tomb_six`。
- 后续争点按执行者等待损失、同一人同一目标的占领方案评分和潜在开门火力折算正向收益。行动改变门墙或烟雾后重算队友威胁。验证入口为 tests/ai_enemy_response.gd 的 _test_shared_lane、tests/ai_activation_planner.gd 的 _test_sword 和 _test_timing。05 图专项是局部重建，非战报整局回放。


## 敌方回应复用与验证

- [缓存](../kt-game/src/core/kt_ai_response_cache.gd)由每局引擎和推演副本共享，独立于规则状态、撤回记录和对局随机数。完整回应按局面、目标、戒备、深度和搜索预算区分。单人回应可跨搜索预算复用，重放搜索计数。具体攻击仍校验 AP、控制范围、武器和伤害。
- 路线集按移动参数、几何、底盘和有序采样目标区分，路径验证只依赖附近相关底盘和地形。跨 TP 只沿用条件仍相同的结果。改动规则时同步核对 kt_ai_routes.gd 的 sampled、_validate 和 kt_ai_enemy_response.gd 的 _sight_scope。开启新局更换整份缓存。
- 玩家回合界面稳定 0.35 秒后，低优先级线程只接收公开几何副本及移动参数，按距离预计算移动路线。每批约 500 ms，路线之间检查取消，不提交动作。战报“缓存命中”按层显示命中次数与查询总数，未命中耗时含嵌套调用，不能相加。
- Godot headless 入口 tests/ai_response_cache.gd 验证局面变化、后台预计算与隔离，tests/ai_response_equivalence.gd 对照本地完整有序候选及中间激活。启动前设置环境变量 WHKT_AI_NO_REUSE=1 可关闭新增缓存和后台预计算，原有单次规划缓存与骰池缓存保留。

## 威胁与剩余 AP

- “对手正在思考中”覆盖本地激活搜索线程及模型等待。战报仍分开统计“本地搜索”和“模型等待”。界面验证见 tests/ai_primary_agent.gd。
- 规划器同时评估普通占点和监察伺服机仆免费占点，后者可接投烟或其他行动，执行时按独立指令校验。相同分数优先完成占点，再比较剩余 AP。纯冲刺、转移链返回起点 0.05 寸以内且未触发随机结算或戒备中断时丢弃，未来攻击准备只奖励较起点增加的价值。验证见 tests/ai_activation_planner.gd 的 _test_smoke_protects、_test_future_zone。

- [共享伤害分布](../kt-game/src/core/kt_ai_damage.gd)供射击、敌方回应、交换、携标生存、等待损失和跨 TP 伤害叠加使用。[射击](../kt-game/src/core/kt_ai_shot_pool.gd)按武器修正、既定重掷和豁免策略求各伤害档概率。[近战](../kt-game/src/core/kt_ai_duel.gd)快评和精评共用固定种子的 64 次引擎采样，统计造成和承受的伤害。战略远期兵力和射击机会评分是启发值，不能当作当前击倒率。
- [近战决策](../kt-game/src/core/kt_combat.gd)在实战和预测中共用。先手比较全出击、全格挡各自面对后手应对后的结果，击杀优先，其次保血。后手能杀就杀，否则能靠格挡存活就格挡，必死则出击。全格挡在没有有效格挡时用余骰出击。验证见 [ai_damage_distribution.gd](../kt-game/tests/ai_damage_distribution.gd) 的射击穷举对照、近战策略和状态隔离，以及 deathwatch_ai_combat.gd 的特殊能力用例。
- 公开视图区分 effective_apl、marker_apl 和 potential_apl。深搜用副本试发卡舍津通讯，逐人验证增强路线，最多按剩余通讯次数和 AP 选两人。vox_risk 为额外风险，不能作为即时攻击回放。后续权重和路线采样均为近似。见 tests/ai_activation_planner.gd 的 _test_sword、tests/ai_exchange.gd。
- 射击按目标保留备选，搜索保留移动后开火、射后撤离和单独占领。行动链用尽且有 AP 时复核，交战后按实际状态比较续攻、自救和留守，死亡守望有可用手环时检查免费恢复。测试见 _test_finish_target、_test_remaining 及 deathwatch_ai_tactics.gd 的 _test_dominate_carrier。战报查“行动链生成”“潜在通讯”“战后复核”，验证见 ai_battle_timeline.gd 和 ai_primary_agent.gd。

## 占领与戒备预测

- 占领归属 `secured_by` 仅由占领行动改变，跨 TP 保留。APL 控制用于判断能否行动。TP2–4 末按占领数量结算，有占领得 1 VP，数量领先再得 1 VP。引擎和 AI 共用 `KTEngine.secure_points`、`secure_gains`。验证见 `deathwatch_ai_tactics.gd` 和 `ai_activation_planner.gd`。
- 敌方回应对移动后不能直接开火的重型武器采样移动、戒备和下一行动窗口。优先射击戒备者按击杀、受创、其余结果混合伤害分布。已触发戒备与放弃戒备改为反应互斥。详见 `ai_enemy_response.gd`。
- 当前行动者的《主宰》保标与交换评价使用同一批回应及击杀分支。TP2 还要计算 TP3 结算前风险。验证见 `ai_activation_planner.gd` 的 `_test_dominate_moving_threat`。
