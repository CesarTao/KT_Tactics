# 地图与几何

## 坐标与数据边界

- [地图 JSON 示例](../kt-game/data/maps/volkus_25_04.json) 的 `visuals` 选择实际 OBJ、材质、旋转和缩放，[KTModels3D](../kt-game/src/board/kt_models_3d.gd) 构建可见网格。`terrains` 的 `rect`、`kind`、`elevation`、`parent` 才是几何判定输入。看得见的墙、门洞和碰撞边缘可能不同。
- 规则坐标是以英寸计的 `Vector2`，棋盘宽高来自当前地图。沃库斯为 30×22 英寸，墓穴世界 01–06 号图为 27.68×23.86 英寸。视图以棋盘中心为原点，把平面映射到 Godot 的 XZ 轴，Y 是高度。棋子位置存平面坐标，`elevation_at()` 返回覆盖该点的最高平台高度，缺省地面。相机拾取先遍历平台平面，再求地面交点，返回结果没有独立楼层标识。
- [build_volkus_map.py](../kt-game/tools/build_volkus_map.py) 根据 TTS 布局和网格顶点按高度分带，用 0.5″ 网格拟合轴对齐矩形。部分几何用替代框。图 1–3 和图 4–6 的场景坐标转换符号不同，渲染朝向和规则矩形要一起核对。本机没有脚本所需的 `kt-game/external-assets/`，已有地图 JSON 可直接运行。

## 改动入口

| 改什么 | 代码和容易遗漏的关联 |
| --- | --- |
| 移动 | [KTGeometry.validate_move_path()](../kt-game/src/core/kt_geometry.gd#L155) 验折线，每段采样间距不超过约 0.25″，用底座圆对地形矩形判碰撞和控制区，独立检查终点。水平逐段向上取整，高差主要由各段首尾估算。重地形的路径阻挡与终点底座重叠主要按平面判断。玩家预览、提交、AI 用同一校验器。 |
| 可见性 | [has_visibility()](../kt-game/src/core/kt_geometry.gd#L342) 检查最多 9 条固定眼高到目标顶高的采样线，用矩形交点和顶部高度判遮断。它也用于控制范围，改变它会影响争点及接战。 |
| 掩护和遮挡 | [evaluate_shot()](../kt-game/src/core/kt_geometry.gd#L498) 用中线加目标底座两条切线查相交地形。掩护结合底座到矩形距离；遮挡还检查重地形与双方距离、高度及 `parent` 对应的平台关系。斜线命中地形而中线未命中时，遮挡高度分支会回退到双方较低的底座高度。 |
| 射击确认 | [KillzoneView](../kt-game/src/board/killzone_view.gd) 开始瞄准时缓存每个目标的 `shot_eval`。[MainGame](../kt-game/src/ui/main_game.gd) 点击时复核行动权限和武器后使用该结果。若新功能允许瞄准期间移动、变换地形或施加状态，需要处理缓存失效或提交时重算。 |

## 墓穴世界通行规则

- 墓穴世界所有地图中，舱门打开或墙体破拆后，特工底座中心能穿过净开口、且移动终点合法，即可通过。穿越时允许底座边缘越过开口两侧。终点沿用 `KTGeometry.is_valid_stand_pos()`，检查边界、地形和其他底座。开口范围内，终点底座不得跨越门的中心线，允许相切。中间途经点仍能经过门心。tests/tomb_world_26.gd 逐一验证六图共 59 个开口。
- 底盘边缘距地形 1″ 内可执行地形动作。「操作舱门」自动选择最近的舱门，在开启与关闭之间切换，每次 1 AP。门洞被底盘占用时拒绝关闭。「破拆」耗费 2 AP，当前自动选取范围内最近的完整破拆墙。对局中无法修复，Z 撤回可把墙体和 2 AP 一起恢复。
- 参考官中修订版 v12.1 第 58、60–61 页。保留普通 2 AP 破拆，另设 `breach_fast`。穿刺 2／关键穿刺 2（排除爆炸、洪流）或已启用的死亡守望监察伺服机仆允许 1 AP 快速破拆，与同次激活或反应的射击、戒备、冲锋互斥。主动启用机仆会消耗本 TP 次数。
- 参考 TTS Workshop 3573927734 的门体脚本，1″、2″ 轮廓从开口矩形外缘量起。门斗按开口中心点判定，移动时按住 Alt 吸附两侧接触位，仍校验正常路径。打开的舱门与破拆口均可用，未被锁定时可隐匿向另一侧底盘间距 2″ 内的敌人发起 1 AP 舱门争斗。共用近战入口和次数，双向控制只在结算时成立。专项见 `tests/tomb_world_passages.gd`。
- 戒备和免费再次戒备都要求交战命令。静默只允许隐蔽射击。宣告戒备忽略重型移动限制。反应不能戒备，开始反应会放弃未触发的戒备，已用戒备打断则该 TP 不能反应。验证见 `tests/guard_action.gd`、`tests/deathwatch_rules.gd` 和 `tests/deathwatch_ai_combat.gd`。
- 携带破拆炸药的一方可以在任务行动栏额外选择「破拆炸药」。它自动选同一范围内的最近完整墙体，花费 1 AP，仍计作一次破拆。装备每场限用一次，普通破拆保留该次数，Z 撤回恢复墙体、消耗的 1 AP 和装备使用权。
- 所有类型的移动每次穿过舱门或破拆开口时额外消耗 1″。共用校验器按开口中线统计穿越，折线路点落在中线时仍只计一次。该消耗计入移动上限和预览。「与掩体移动」会计入额外距离，同时按独立的垂直与障碍规则检查是否发生翻越。
- [训练图「双廊交汇」](../kt-game/data/maps/tomb_world_01.json) 的 `west_hatch` 和 `east_breach` 用 `passage` 指定类型、相邻墙 ID 和通行轴。`KTData.load_map()` 转成运行时 `map.passage_features`。`KTEngine.execute_terrain_action()` 成功后更新实体阻挡和 `map.open_passages`，递增 `terrain_revision` 以同步视图和清空瞄准。`open_passages` 只包含已打开的舱门和已破拆的墙体，其 `rect` 是净开口，`wall_ids` 指向仍存在的 `heavy_wall` 地形。
- [灰盒集成测试](../kt-game/tests/tomb_world_graybox.gd)验证选图、四角拾取、部署和目标流程。[地形动作测试](../kt-game/tests/tomb_world_passages.gd)验证开关、破拆、加费、射击缓存和撤回。
- `teleport_pads` 用 `id`、`pair`、`pos` 和 `radius` 定义一对圆形盘面。特工底盘中心在入口盘面内、对应移动可用时，普通行动按钮后显示「转移（传送）」「冲锋（传送）」「后撤（传送）」中符合条件的按钮。点击后镜头聚焦配对盘面，由玩家选择落点。出口要求中心在盘面内、可合法落脚，并满足原移动的控制范围规则。普通移动始终按普通路径结算。
- 每座传送台只允许一名在场特工的底盘中心停留。普通落位由 `is_valid_stand_pos` 拦截，出口被占用时不提供传送。TP1 和反应期间禁止传送，界面、引擎、AI 路径搜索共用 `KTGeometry.teleport_destination`，路线缓存须区分传送资格。验证见 `tests/ai_routes.gd`、`tests/tomb_world_teleport.gd`。传送沿用对应行动的 AP、使用次数和撤回记录，距离消耗为 0，传送本身不禁用冲刺。`execute_move(..., use_teleport)` 与 `validate_move_path()` 传递是否走传送分支，引擎结算出口落点与地雷。[传送集成测试](../kt-game/tests/tomb_world_teleport.gd)覆盖选点、行动限制与撤回。
- 「双廊交汇」通过 `module_visuals` 启用[模块试装](../kt-game/src/board/kt_tomb_modules_3d.gd)。普通墙用墙板与端柱组合，活动开口在关闭时附加门扇或墙芯，在开启时保留地面门槛。做法参考 TTS 的 `ChildObjects` 与 `States` 结构，模型外包络取自现有规则矩形。[模块集成测试](../kt-game/tests/tomb_world_modules.gd)覆盖 90° 旋转、开口净空与撤回。
- 2026 墓穴世界使用 `KTData.TOMB_WORLD_26_IDS`。项目根目录运行 `python kt-game/tools/build_tomb_world_26.py`，按官中修订版 v12.1 第 61 页网格重组旧图 01 的 TTS 组件和碰撞框。散件、目标和传送平台坐标按照片估算。运行 [六图专项](../kt-game/tests/tomb_world_26.gd) 核验部署、59 个开口、传送和内置模型。赛季切换与 Q/E 见 `title_menu.gd`，装备边缘到 `passage_features` 开口矩形的最短距离见 `run_all.gd`。
- 2025 墓穴世界 01–06 号图由 [build_tomb_world_01.py](../kt-game/tools/build_tomb_world_01.py) 根据 TTS Workshop `3573927734` 导入。源路径为 `Hidden bag Close Quarters Killzones → Killzone Tomb World → Tomb World → Tomb World 0N`，按 `Name == "Bag"` 选中同名地图袋。01–03 的 TTS `-Z` 对应游戏东、`-X` 对应南。04–06 的 `+X` 对应东、`-Z` 对应南。项目根目录运行 `python kt-game/tools/build_tomb_world_01.py --map-number 6` 可再次生成 06 号图，省略参数生成 01 号图。
- 两季 12 张墓穴世界共用 [本地素材清单](../kt-game/assets/terrain/tomb_world/manifest.json)。[转换工具](../kt-game/tools/bake_tomb_world.gd) 从本机缓存按 parts、opened 提取 32 个网格、29 张贴图，保留楼板顶面筛选与坐标翻转。只有新增或更换外观资源才需重建。运行时不访问缓存。离线验证见 [tomb_world_assets.gd](../kt-game/tests/tomb_world_assets.gd)，覆盖全闭、全开两种状态。
- 每张图都把规则 JSON 与 `tomb_world_0N_scene.json` 分开。[KTTTSMapVisuals](../kt-game/src/board/kt_tts_map_visuals.gd) 读取项目内 ArrayMesh 与导入贴图，舱门及破拆墙切换至对应状态，缺少组件时保留简化外观回退。02 号图含 55 个有贴图的组件、6 扇舱门、4 面破拆墙、3 个目标和一对高 0.34″ 的传送平台。规则书《杀戮小队 三版 官中修订版 v11.3》第 72 页上半的 02 号图用于核对位置，东西部署区按约 4.30″ 纵深配置。
- [03 号图](../kt-game/data/maps/tomb_world_03_tts.json)按同一规则书第 73 页上半的布局核对，东西部署区纵深约 4.30″，含 63 个有贴图的组件、6 扇舱门、4 面破拆墙、3 个目标和一对传送台。源存档中破拆墙 `efcd9e` 的开启状态沿 TTS X 轴偏移约 3.83″，导入时对齐到关闭状态的 X，保留原始模型和贴图。生成器检查开口在原门框内，避免把错位变成负尺寸规则矩形。
- 04–06 号图对应规则书第 71–73 页各页下半，南北部署区纵深约 4.30″。三图分别有 64／56／56 个贴图组件，各有 6 扇舱门、4 面破拆墙、3 个目标和 2 座传送台。TTS 存档中的目标无编号，脚本按规则图的浅色、黑色、橙色标记对应编号 1–3。04 号图舱门 `b2c3cc` 的开启状态在 TTS Z 轴偏移约 15.28″，导入时对齐到原门框。05、06 的部分墙体带有 TTS 手雷标记子物件，生成地形时跳过这些标记。
- 2025 AI 和热座选图用 `KTData.TOMB_WORLD_MAP_IDS` 登记地图。用 [01 号图测试](../kt-game/tests/tomb_world_01.gd) 和 [02–06 号图测试](../kt-game/tests/tomb_world_02.gd) 核对部署、通行和传送。后者默认测试 02，添加 `-- --map-number=6` 核验 06 和内置模型。连续测试撤回和地形动作时，每次撤回后要像对战 UI 一样刷新棋盘，避免视图跳过重复的 `terrain_revision`。

## 有证据的回归样例

当前 [棋盘信标](../kt-game/src/board/killzone_view.gd#L425) 画在地面，[任务点争夺](../kt-game/src/core/kt_engine.gd#L480) 按 `elevation_at()` 取高度。以下 7 点按 3″ 计算，地面棋子无法争夺。

- 图 1 的 2、3 号；图 3 的 1 号；图 4 的 2 号；图 5 的 2 号；图 6 的 2、3 号。

修复目标点时先依据地图来源确定点位楼层，再让数据、显示、争夺和 AI 使用同一个高度来源。若后续还要支持同坐标上下层同时站人，再检查拾取、落点、占位、路径成本、控制区、射线和快照。
