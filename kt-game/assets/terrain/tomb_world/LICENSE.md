# 墓穴世界外观素材的来源与分发

模型和贴图源于 Tabletop Simulator 创意工坊物品 [3573927734](https://steamcommunity.com/sharedfiles/filedetails/?id=3573927734) 的本地缓存。2025 地图从场景清单引用这些组件，2026 地图按新布局复用组件。每个对象的 GUID、位置、变换及开闭组合见 [场景清单](../../../data/maps/)。

[manifest.json](manifest.json) 记录原缓存文件名、源文件 SHA-256 和运行时相对路径。模型条目的 `#top` 表示仅提取楼板顶面，`#obj-x` 表示保留 OBJ 的 X 轴并调整三角形绕序。贴图保留原始 JPG 或 PNG 字节。转换入口见 [bake_tomb_world.gd](../../../tools/bake_tomb_world.gd)。

本文件仅记录来源。未确认这些第三方素材的再分发授权。仓库代码许可证不授予模型、贴图或商标使用权。公开分发仓库或游戏包前，应核实相应授权，或替换为可分发素材。
