# 模块化拆分与 SQLite 生产切换演进方案

本文档为工地掌柜的中长期架构演进提供可落地的工程方案，与 [工程结构与接入规范](source-organization.md) 及 [数据库迁移方案](database-migration.md) 互补。

## 1. iOS 本地 Swift Package 进展

[SitekeeperCore](../../Sources/Shared/Core/Package.swift) 是一个 Swift 6 本地包。[project.yml](../../project.yml) 通过本地路径引入它，并从应用直接编译的源码范围中排除 `Shared/Core`。主应用继续使用 Swift 5 语言模式和 `SWIFT_STRICT_CONCURRENCY: complete`。

| 产品 | 当前范围 | 使用方 |
| --- | --- | --- |
| [SitekeeperCalc](../../Sources/Shared/Core/Sources/SitekeeperCalc) | `EngineeringCalculations` 和施工计算扩展、`CalculationValidator`、`SlopeHeightCalculation` | 主应用及计算测试 |
| [SitekeeperModel](../../Sources/Shared/Core/Sources/SitekeeperModel) | `WidgetSharedModels.swift`、`WidgetRuntime.swift` | 主应用、Widget 扩展及共享契约测试 |

根目录 [Package.swift](../../Package.swift) 负责宿主验证，通过产品依赖复用以上模块。单位换算测试与备份导入流程各用独立目录，无需 `otherEntries` 逐项排除同级文件，具体路径见[工程结构与接入规范](source-organization.md)。

其余业务模型仍在 [Shared/Models](../../Sources/Shared/Models)。后续可以分别评估日期和十进制字段、`SitekeeperBackup`（归档、快照与 ZIP 契约）、`SitekeeperCAD`（渲染与原生桥接）的依赖边界。拆分前应先覆盖旧值解码、备份互通或图纸渲染等对应行为。

## 2. GRDB SQLite 试用副本

正式主库仍为 `sitekeeper.json`。试用副本冻结新增范围，现有数据的兼容、安全修复和单独导出继续保留。只有明确生产需求、量化基线、回退方案和验收范围并完成评审后，才恢复对应开发。生产切换还需要单独验收，具体条件见[数据库迁移方案](database-migration.md)。

### 2.1 当前检索与汇总

[SQLiteRepositorySchema](../../Sources/Shared/Services/Repository/SQLiteRepositorySchema.swift) 已注册至候选 v13。v11 引入 [FTS5 索引和汇总表](../../Sources/Shared/Services/Repository/SQLiteRepositorySearchIndex.swift)，v12 增加行号映射。候选库版本与正式备份版本分开维护。

- `fullTextSearch` 使用 `search_index_fts`，包含中文双字词元。分页列表的子串筛选仍使用 `instr(search_text, ?)`。
- 财务和人工写事务会更新对应项目的 `project_finance_rollups` 和 `project_labor_rollups`。筛选页面仍可能流式累加 `Decimal`，库存另行分组计算。是否能降低正式页面开销仍需实测。

### 2.2 未来生产切换的验收条件

1. 补齐待办、进度、图纸、资料和随手记等读写路径，核验附件引用、删除撤销及跨进程草稿。
2. 核对各集合的 ID、数值、关系与原件，验证 Widget 快照、旧备份导入、本机及云端备份恢复。
3. 在目标设备上完成 10 万条合成记录的冷启动、首屏时延、写入量、峰值内存与中断恢复验收。
4. 通过版本化存储清单选择唯一主库。首次正式写入 SQLite 前可安全回退，此后异常进入恢复模式并保留新写入。禁止长期 JSON/SQLite 双写。

## 3. 原生 CAD 桥接库瘦身与跨端复用

### 3.1 将 54MB 预编译静态库迁出 Git 主历史

`Vendor/AcadRustBridge/CAcadRustBridge.xcframework` 当前占 54MB 并被直接跟踪在 Git 中。后续可采用以下分发方式：

1. CI 在 `Native/AcadRustBridge/**` 变更时通过 [build_acadrust_xcframework.sh](../../scripts/cad/build_acadrust_xcframework.sh) 构建并打包 `CAcadRustBridge-<sha256>.xcframework.zip`，上传至 GitHub Release / 内部制品库。
2. 仓库内仅保留 Rust 源码、`Vendor/AcadRustBridge/build-hashes.json` 以及一个本地 `Packages/AcadRustBridgeBinary/Package.swift`（声明 `.binaryTarget(name: "CAcadRustBridge", url: ..., checksum: ...)`）。
3. 离线开发仍可直接运行 `scripts/cad/build_acadrust_xcframework.sh` 本地构建并切换为本地路径。

### 3.2 Android 端复用 `Native/AcadRustBridge`

目前 `Native/AcadRustBridge/src/tessellate/` 已按模块拆分为 `mod.rs`、`curves_and_fills.rs`、`annotations_and_blocks.rs`、`geometry.rs`、`layout_build.rs`、`tests.rs`。后续在 Android P2 阶段引入完整 DWG/DXF 渲染时：

1. 将解析、细分与空间索引抽为纯 Rust `acadrust_core` crate，与 iOS C-ABI 壳解耦。
2. 为 Android 新增薄 JNI 桥接层（编译 `arm64-v8a` / `armeabi-v7a` / `x86_64` `.so`），直接输出与 iOS 相同步长的顶点/线段/文字平坦缓冲区给 Android Compose Canvas / OpenGL ES / Vulkan 渲染。
