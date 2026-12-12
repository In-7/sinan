---
name: sinan-conventions
description: "sinan 桌面笔记应用的开发约定与代码地图。当在本仓库新增或修改功能、挑选或引入依赖、触及窗口与材质、落盘与数据层、编辑器（vendored appflowy/quill）、画布内核、系统能力与跨平台接入（Windows/macOS 双平台、剪贴板/对话框/通知等原生能力），或打算自研一个官方可能已有的能力时使用。"
description_zh: sinan 仓库开发约定：官方优先的取源顺序、代码地图、双平台分层、已踩过的坑
description_en: sinan repo conventions: official-first sourcing, code map, cross-platform layering, verified pitfalls
version: 1.1.0
allowed-tools: Read,Write,Bash
---

# sinan 仓库开发约定

目标是让改动**走官方正路**、不重犯已修复过的错，并保持本仓库的注释与验证风格。

## 1. 取源顺序（先查，再动手）

1. **Flutter 引擎 / 框架自带**——桌面能力尤其如此：窗口关闭与生命周期、文本输入、系统菜单、剪贴板等，引擎几乎都有官方入口。
2. **官方 SDK 与官方文档**——`docs.flutter.dev` / `dart.dev` / 官方 API 参考。查包用 pub.dev 搜索（本机已接 Dart MCP：`pub_dev_search`、analyzer 诊断、跑测试、`dart format`）。
3. **官方推荐或 pub.dev 上成熟插件**——引入前先搜，并说明"官方路径为什么不够"。
4. **最后**才是自研，或绕过官方机制的三方旁路。

> 要引入依赖或自研前，先在回答里写一句「官方路径是什么、为什么不够」。这条纪律的由来见 `references/pitfalls.md` 案例 1。
>
> ⚠️ 引擎/框架源码就在本机 SDK 里，可以直接查证而不是凭记忆：`<flutter sdk>/engine/src/flutter/shell/platform/windows/**`、`<flutter sdk>/packages/flutter/lib/src/**`。

## 2. 代码地图（改前先定位"这块的性质"）

| 区域 | 性质 | 规矩 |
|---|---|---|
| `lib/src/canvas/**` | **自研**画布内核（文档 / 命令 / 绘制 / 导出 / 栅格化） | 内核**不读 `Theme`**、不依赖 UI 层；笔迹颜色经 `kThemeInk` + `resolveInk` 解析，主题墨色由宿主注入 |
| `lib/src/editor/**`、`lib/src/notes/**` | 自研 UI，构建在 vendored 编辑器之上 | 框架级回调（如 `didRequestAppExit`）统一在 `lib/main.dart` 接线 |
| `third_party/appflowy_editor`、`third_party/flutter_quill` | **vendored 第三方 + 本地补丁** | 改动必须走对应 `PATCHES.md` 的补丁流程；**不要**当上游 API 用，也不要直接升级。`appflowy_editor` 曾是**独立仓库**、2026-09-17 已并入主仓库（原 gitlink 导致克隆后构建不了），其"上游基线 → 补丁"历史在备份 bundle 里，**还原方式见 `PATCHES.md` 文首** |
| `lib/src/data/**` | SQLite 的**唯一出口** | 业务层不拼 SQL；视图不直写库（唯一写入者是 `NotesNotifier`） |
| `lib/src/app/save_debounce.dart`、`lib/src/app/pending_saves.dart` | 落盘调度 / 退出前落盘 | 见 §4 |
| `lib/src/window/**`、`lib/main.dart` | 窗口、材质、退出 | 见 §3 |
| `lib/src/clipboard/**` | **跨平台系统能力**：逻辑层 + 平台层分离 | 新增平台能力照此分层，见 §7 |
| `tools/backup.ps1` | 离线备份（bundle 全量历史 + 工作区镜像 + vendored 历史） | 必须保持**纯 ASCII**：PS 5.1 读无 BOM 的 UTF-8 会按 GBK 解码，中文会让脚本解析失败（实测踩过）。`-Target` 应指向**第二块物理盘**——git 防不了盘坏 |

### 2.1 层与边界（总纲 `docs/architecture.md`，边界由 `test/architecture/` 锁住）

三条硬边界（越界即红，跑 `flutter test test/architecture/` 就能查）：

1. **`lib/src/canvas/kernel/**` 不依赖任何外层**——只许可 `dart:*`、`package:flutter/{widgets,gestures,services}`、以及**同目录**文件（内核是纯模型与算法，所以可单测、可复用；`perfect_freehand` 随 2026-12-03 笔迹清理一并移除）；
2. **只有 `lib/src/data/` 能 import `package:sqlite3`**；
3. **引用 `data/` 只许 `lib/main.dart` 与 `lib/src/app/providers.dart`**（装配根 + 唯一 DI 点）。另有 **2 处在账上的债**（`canvas_note_view.dart`、`domain/settings.dart`）——清完必须**同步删掉测试里的 `_debt` 白名单**，否则红。

**三条刻意豁免，别"纠正"**：① 画布模型可变（命令持快照；改不可变会每帧造对象、更慢）② 不用 `go_router`（桌面单窗口自绘导航）③ 不引 `freezed`（构建时间）。理由见文档 §4。

## 3. 窗口与材质：三个已验证事实

- **退出**：用官方的**可取消退出请求**（`WidgetsBindingObserver.didRequestAppExit` → `pending_saves.dart` 的 `flushThenExit`）。**不要**用 `window_manager.setPreventClose()`——它会先吞掉 `WM_CLOSE`，引擎的官方流程收不到。
- **材质（Mica）**：`acrylic.Window.initialize()` 内部是模块级 `Completer`，**一个进程只能成功调一次**（第二次抛 `Future already completed`）；`hideWindowControls()` 必须在 `setEffect()` **之前**、且只做一次（重设窗口样式会清掉 DWM backdrop）。
- **关闭按钮 / 菜单"退出"**：`WindowService.close()` 最终也汇入同一条 `WM_CLOSE` → 退出请求路径；不需要（也不要）另写一套拦截。

## 4. 落盘：三条路径，别混用

| 路径 | 触发者 | 能否等 |
|---|---|---|
| 防抖 `SaveDebounce`（窗口 500 / 600 ms + **硬上限 2 s**） | 每次编辑 | —（到点即写） |
| **退出前落盘** `PendingSaves` + `flushThenExit` | 关窗口 | ✅ 能**等到写完**（上限 2 s，永远答 `exit`） |
| `dispose` 兜底 | 切笔记 / 卸载 | ❌ fire-and-forget |

- 新视图要支持"关窗口不丢最后一次编辑"：`initState` 里 `ref.read(pendingSavesProvider).register(...)`，`dispose` 里注销（不注销就会对已销毁的视图落盘）。
- 判据统一用 `SaveDebounce.pending`（**没有未落盘变更就不写**）——避免"打开看一眼就关"重写正文。
- 画布**载入失败必须冻结保存**并显示提示条：把空内容写回去等于删用户数据。

## 5. 验证纪律

- 改完必须跑全量：`flutter test` 与 `flutter analyze --fatal-infos --fatal-warnings`（与 CI 同参数）。
- 行为改动要配**能变红**的回归测试：写完先自问"把修复改回去，这个断言会不会照样通过"。
- 视觉色值、时序（悬停延迟）、**真实窗口关闭**这类无法单测的，明确说出来，并给用户"手点 2 分钟"的验收清单，不要含糊过去。

## 5.1 AI 写 Flutter 时的坑与性能（2026-12-03 补）

> 这一节专记**AI 容易犯、单测又能全绿**的错。人写也会中招，但 AI 尤其倾向"照注释/照模式猜"。

### 5.1.1 先核对代码事实，别信注释、文档、记忆

- **注释比代码慢**：本轮实测 `canvas_controller.dart` 的滚轮注释还写"直接滚轮=平移"，实现早已是"滚轮缩放"（2026-11-22 定稿）；`canvas_store.dart` 开头还写"校验/切读未实现"，实际第 1–4 步全做完。照注释改 = 把对的改成错的。
- **调研结论要标"事实 / 判断"**：官方 API 形态是事实；"某产品大概这么做"是判断。本轮把 IDE 的 `family.autoDispose` 推荐给单窗口画布应用就是套错了模型——画布类是"一个窗口一副画布"假设（Figma `currentPage` / tldraw context 注入 / Obsidian `getActiveViewOfType`），做法比 IDE 简单。
- **先 grep 调用点，再改签名**：`moveBlockToCanvas` 只有定义和测试、零生产调用，这种"看起来该有功能其实没入口"必须先查证。

### 5.1.2 坐标：全局 ≠ 局部

- `TapDownDetails.globalPosition` / `details.globalPosition` 是**窗口坐标**（含侧栏、标题栏偏移）；`PointerEvent.localPosition` / `details.localPosition` 是**命中 widget 的局部坐标**。
- 相机换算 `camera.screenToWorld` 只吃局部坐标。混用会错位，且偏移被 `/scale` 放大 ⇒ 不同缩放下"位置不固定"。本轮实测：右键建块落在偏 (280,60) 的位置，缩放一变偏得更多。
- 正解：`showMenu` 的定位用 global，建块的落点用 local，两条路分开。闸门：`canvas_context_menu_test.dart` 把 widget 塞进有偏移的 `Stack` 才测得出。

### 5.1.3 Riverpod：生命周期里写 provider 会炸

- `initState` / `dispose` / `build` 里 `ref.read(p.notifier).state = x` ⇒ `Tried to modify a provider while the widget tree was building`（flutter_riverpod 的 debug 全局护栏，release 不抛但 UI 会不一致）。
- 正解照抄已验证范式：帧末 `addPostFrameCallback` + `mounted` 守卫（见 `canvas_note_view.dart:149-161` 与 `test/canvas/canvas_open_backfill_test.dart`）。
- **Riverpod 3 没有 `StateProvider`**（移进 legacy），用显式 `NotifierProvider`。
- 但"当前活跃 controller"别硬塞 provider：`CanvasNoteView` 在 initState/dispose 登记，本轮实测 12 个 widget 测试直接崩。画布类是单窗口单一活文档假设，用 `registerCurrentCanvasController` + `identical` 守卫的现取模式就够（对标 tldraw/Obsidian）。

### 5.1.3b 中文字体特性：palt/halt 别同时开（2026-12-09 实测）

- Source Han Sans SC VF 的 GPOS 有 `palt` + `halt`，**没有 `chws`**（直接解析 OTF FeatureList 验证）。CSS/Blink 首选的 `chws`（按上下文智能半宽）在本项目字体上不可用。
- 引擎把 `fontFeatures` 当通用 4 字符 tag 透传 SkParagraph（`paragraph_builder_skia.cc:147-188`），`palt`/`halt` 走同一路径。
- **探针实测（字号 100）**：`palt` 单独 = `halt` 单独（`。` 100→50、`里。国` 300→250、汉字不变）；**`palt+halt` 同时开 ⇒ 标点宽度变 0**（`。`=0、`里。国` 300→200）。所以全应用统一用 `palt`，**永远不要再加 `halt`**。
- 中文标点排版的边界要分开看：**字→标点**不折叠（GB/T 15834 规定标点占 1em、居左下；`text-spacing-trim` 也只折叠标点→标点）；**标点→标点**才挤压，且相同标点连排不叠加 letterSpacing（否则 `-0.1em` 线性累积挤成点线，见补丁 21 修正）。
- `applyCjkTextSpacing` 是 **TextSpan 专用**，画布 `ui.ParagraphBuilder` / 普通 `Text` / `TextField` 都调不到；别指望它自动覆盖全应用。
- **全项目底层 = `AppTheme.cjkPalt`**（2026-12-09 定）：编辑器正文/标题（`EditorTypography.body()`）、笔记标题输入框、灵感卡正文 + 捕获框、日历月份标题/结果标题/日期数字都引用这一个常量。新入口要 palt 就引它，**不要散写 `FontFeature.enable('palt')`，更不要加 `halt`**。
- **画布是第二个定义点**：kernel 不许 import 外层 theme（架构测试锁住），所以 `lib/src/canvas/kernel/canvas_typography.dart` 用 `ui.FontFeature` 复刻了 `kCanvasPalt`（同值）。CardItem / Group label / MindMap 节点 / 编辑浮层都用它。**改 palt 策略时两处必须同步**。`ui.Paragraph` 走 C++ 排版（`pushStyle` 增量叠加 ⇒ base 的 fontFeatures 会继承到粗体/斜体片段），TextSpan 版 `applyCjkTextSpacing` 在这里调不到。
- **排版改动零迁移**：`blocks.props_json` 只存文本、不存渲染样式；`BlockHeights._measured` 是内存 Map、进程重启即清。所以改 palt/间距后已有笔记打开即生效，不需要 DB 迁移或重写块。
- **块高仍逐像素对齐**：`note_editor_view_appflowy.dart:1331-1349` 给预测器传同一个 typography，`block_height_predictor.dart:532` 调同一个 `applyCjkTextSpacing` ⇒ 预测与渲染结构上同源。`block_height_predictor_spike_test.dart` 实测「粗体+palt+中西文间距」「连续标点互挤」两用例预测=实测=0.0px（整篇最差 -0.5px 与标点无关）。

### 5.1.3c 画布静态层 Picture 缓存（2026-12-09）

- `ItemPainter` 把非活动 item 录成 `ui.Picture` 复用（`CanvasItemLayerCache` 挂 controller 上跨 painter 实例存活），选中/编辑项每帧现画且在最上层；连线端点现算、stale 标记每帧画，**都不进缓存**。导出/AI 栅格化不传 cache ⇒ 全保真不变。
- **Key 绝不能用 `repaintStamp`**：它每次 notify +1、拖动时每帧变 ⇒ 缓存永远失效。改用 `document.revision` + 静态项 id/rect/angle + 主题色 + LOD 判据。活动项从静态集排除后其 rect 变化不影响 key。
- **图片未加载：把 loaded 纳入 key，绝不在录制回调里 invalidate**：解码完成只 `requestRepaint`（revision 不变），所以 key 必须含 `ImageItem.loaded` 才能下一帧失配重录。若图省事在 `_paintItemList` 里 `cache.invalidate()`，而该分支正好在 `staticPicture` 的 build 回调内执行 ⇒ 同一张 Picture 被二次 dispose，实机 `flutter run` 立即崩（已踩，2026-12-09）。`staticPicture` 换 key 时也要先 `_picture = null` 再 dispose，防御二次释放。
- 真实路径实测（非理论对照）：100 项 1.0×、500 项 1.8×、1000/2000 项 2.1×。小画布（<300 项）缓存无收益。
- **测试坑**：`picture.toImage` 在 flutter test 里做两次会挂死（曾挂 10 分钟）。缓存正确性用 `cache.debugPicture` 身份 + key 结构断言，**不要栅格化对比**。

### 5.1.3d 适应内容 / 缩放焦点口径（2026-12-10 对标定稿）

- **缩放焦点两条路**：滚轮以鼠标为中心（`onPointerSignal` → `camera.zoomAt(event.localPosition, …)`）；右下角 −/+ 按钮以**视口中心**为焦点（`zoomBy` 不传 focal → `_viewport.center` 回退）。用户确认此行为定稿，**别改成"最后指针位置"**——按钮区域的 hitTest 不含画布 Listener（实测 Stack 上层按钮命中后下层 opaque Listener 不参与）。倍数徽标 `resetZoom` 也以视口中心为基准。
- **fitToContent 三条口径**（对标 tldraw 官方 Camera 文档 + Miro）：① 只缩不放（`camera.fit(..., maxScale: camera.scale)` = tldraw `targetZoom: 1`）；② inset = `min(128, 视口宽×0.28)`（tldraw 官方，取代写死 24px）；③ bounds 排除 `CanvasGroupItem`（group 是容器不是内容，别让大空框缩成蚂蚁）。注意 `document.bounds` getter 不动（AI mask 等其他调用方要完整 bounds），在 controller 里单独算。
- **"迷路定位"不靠 fit**：标杆都用结构导航（Miro Frames 面板、Obsidian `Jump to group`、Heptabase Section、tldraw `z`+Shift 视口刷子）；Figma 的 fit 在内容分散时也被吐槽不可读。本项目已有 `focusItem()`（搜索"带我去看"），将来加"跳转到"入口复用它，别试图让 fit 承担定位职责。

### 5.1.3f 组件能力声明（2026-12-10，标杆校准定稿）

- `CanvasItem` 四项能力，沿用已有 `colorSlot` 的**基类默认 + 支持的子类覆写**范式：`linkTargetId`（库身份，只 CardItem = blockId）、`canBind`（默认 true）、`canResize`（默认 true）、`textEdit`（enum none/card/mindNode，整卡文本与导图节点级编辑形态不同，不能合成 bool）。UI/连线/编辑层按能力判断，别写新的 `is CardItem || is MindMapItem`。
- **刻意不做 canGroup**：`groupId` 是基类数据属性（所有 item 都有）；标杆的组是几何归属（tldraw/Obsidian 按包围盒）不是能力位。
- 连线库身份统一走 `linkTargetId`——已从 controller/document 的 6 处 `is CardItem ? blockId : ''` 收敛；新代码要取"库对象 id"一律用它，别再散写类型判断。
- 标杆依据：Heptabase Card Library（白板不拥有卡片）、tldraw `canBind`/`canResize` per-shape、FigJam 逐类型 resize 表、Obsidian `file` 节点有库身份而 `text` 没有。

### 5.1.3e 浮层菜单一律用 AppPopover（2026-12-10 定）

- 项目现成 `AppPopover`（anchorBuilder/builder/panelWidth，已有锚定 + 点外关闭 + Esc + 焦点环 + `isSelected` 开合态）覆盖所有"锚点旁浮出面板"场景，全仓 8 处在用。**别再造 `PopupMenuButton` / `showMenu` 手算位置**——右下角「更多」踩过两轮：`position:over` 盖按钮 → showMenu 贴屏幕底 → 手算高度把 divider 当 item 多算 40px 留大缝。
- 靠近屏幕底/右的锚点传 `above: true`（2026-12-10 新增）：`Positioned(bottom: overlay.height - anchor.top + space)`，面板底边精确贴锚点顶边，间距 `Tokens.spaceXs`(4px)。默认 false 仍是向下，其它调用方零影响。
- 面板内文字走 `TextTheme.bodyMedium`（13），别裸写 `fontSize: 13`——`token_leak_audit_test` 会红。

### 5.1.4 Widget 测试：搭台要像真机

- 测坐标/菜单必须有**父布局偏移**（侧栏 280 + 标题栏 60），否则 global/local 混用测不出来。
- `HardwareKeyboard.instance` 需要 binding：`TestWidgetsFlutterBinding.ensureInitialized()`；纯逻辑测试里给 controller 注入 `shiftPressedForTesting`，别让内核依赖全局单例。
- `pumpAndSettle()` 不推进假时钟的 200ms 定时收起 ⇒ 要 `pump(250ms)`。
- 视觉/时序/真实窗口关闭无法单测 ⇒ 给用户"手点 2 分钟"验收清单，别拿全绿当已验证。

### 5.1.5 性能：别在热路径里制造对象 / 别重算可缓存的东西

- `onPointerMove` 每帧调用：里面新建 `Set`、`Iterable.toList()`、`Rect.fromPoints` 都算成本；能提到手势起点算一次就别每帧算。
- `notifyListeners()` 每次都让 `ListenableBuilder` 整棵子树 rebuild（本项目 `CanvasView` 没传 `child`）；拖动期间 `itemsIn` + `edgesIn` 每帧重跑，若再加 `SnapEngine.snapMove` 的 9×N 比较，容易成热点。**先 profile 再优化**——docs 已实测 3000 item 扫描仅 93μs，item 空间索引/瓦片在当前规模是负收益。
- 画布模型**刻意可变**（命令持快照）；改成不可变会每帧造对象、更慢——这是已记录的豁免，别"顺手现代化"。
- `TextPainter` 干跑块高是首帧热点，但 300 块≈7ms、占冷启动 <2%，所以懒预测延后到"几千块且实测慢"才启用（见全局记忆的 editor_lazy_height_plan）。别为假想的大文档提前重构。
- 音频/FFI/剪贴板等系统资源：独占锁重试、释放必检、`Isolate.run` 放后台（见 §7.2），别在 UI isolate 里等。

### 5.1.6 改动方式：先小步跑通，别一次删几百行

- 用字符串 find 删 Dart test 块会被内部 `});` 截断 ⇒ 误删后续几百行。用括号深度计数，或直接按已知连续行号删，**删完立刻 analyze**。
- 每阶段跑全量 `flutter test` + `flutter analyze --fatal-infos --fatal-warnings`；本轮 1408→1410→1414→1415 每次都是全量绿才提交。
- 新入口/新命令要先看元测试闸门（如 `command_meta_test.dart` 的 id 唯一、键位不冲突、汉字拼音表覆盖），否则"功能对但测试红"。

## 6. 注释与文档风格

- 注释写**为什么**、**原来的错法**、**证据**（带日期，如 `2026-09-17 实测`）；不写"做了什么"的流水账。
- 长期设计结论进 `docs/`（层与边界看 `docs/architecture.md`；落盘时机看 `docs/data_layer.md` §7.1；画布看 `docs/canvas_architecture.md`），代码里只留指针与理由。

## 7. 平台接入：Windows + macOS 双平台（2026-11-22 起）

> **目标已改**：早期结论「只做 Windows 桌面、mac 不维护」**作废**。现在
> **Windows 与 macOS 双平台**都要能用；`macos/` 骨架已就位（`flutter create
> --platforms=macos` 生成），后续新能力默认按双平台设计。

### 7.1 铁律：逻辑层 / 平台层分离

任何"系统能力"（剪贴板、文件对话框、通知、托盘、快捷键拦截…）都必须拆成两层：

| 层 | 位置 | 规矩 |
|---|---|---|
| **逻辑层** | 纯 Dart，例如 `clipboard_codec.dart` | 协议、序列化、决策。**不许** import `dart:ffi` / `win32` / `MethodChannel`；单测直接覆盖 |
| **平台层** | `*_win32.dart` / `*_macos.dart` | 各平台一套实现，实现同一个 interface；按 `Platform.isX` 选择 |

- 现成模板照抄 `lib/src/clipboard/`（codec + transport 接口 + 两套实现）。
- **必须有回退**：平台不支持 / 调用失败 ⇒ 降级到纯 Dart 实现或明确 no-op，**不许崩、不许静默丢数据**。
- 平台实现要**可注入**（`static ... transport`），测试注入假实现——**测试绝不碰真实系统剪贴板/窗口**。

### 7.2 Windows 侧

- win32 调用一律 `Platform.isWindows` 守卫；文件顶层 import `dart:ffi`/`win32` 无妨（能跨平台编译，只是不能在别的平台调）。
- 系统资源（剪贴板、句柄）三件套，已被 `note_media_service.dart` 验证过：
  1. **独占锁要重试**（`OpenClipboard` 10×20ms）；
  2. **释放必检**（`CloseClipboard` 失败 = 本进程永久锁死系统资源，重试 3 次并大声告警）；
  3. **FFI 全程放后台 isolate**（`Isolate.run`），不阻塞 UI，也避开与 Flutter engine 平台通道的跨线程竞争。
- 字符串指针用 `toNativeUtf16()` 自管分配/释放，别依赖 win32 的扩展方法（本项目已踩过 `toPcwstr` 歧义）。

### 7.3 macOS 侧

- 新增 Swift 代码**内联进 `macos/Runner/MainFlutterWindow.swift`**，不要新建 `.swift` 文件——新增文件要改
  `Runner.xcodeproj/project.pbxproj`，手改极易碎工程。确实要拆文件时，必须在 Xcode 里 Add Files。
- 平台通道命名统一 `com.sinan/<feature>`；`FlutterMethodChannel` 在 `awakeFromNib` 里 `register`。
- 系统剪贴板用 `NSPasteboard`，自定义类型用反向域名 UTI（如 `com.sinan.blocks`），与 Windows 侧的
  自定义格式名**保持同一个字符串**（协议一致，剪贴板内容本身两端不通用是系统限制）。
- 写多格式时 `clearContents()` + `declareTypes([...])` 一次声明齐全，再逐项 set。

### 7.4 无法在本机验证的平台，必须说清楚

Windows 开发机上**编译不了 macOS 侧**。交付时：

- 明确标注"macOS 侧未编译验证"，并给出 Mac 上的验收清单（`pod install`、Swift 编译、通道是否返回、真实粘贴）；
- 不要把"analyze 通过"当成 macOS 已验证——`flutter analyze` 扫不到 Swift。

### 7.5 生成平台骨架的副作用要清掉

`flutter create --platforms=macos .` 除了生成 `macos/`，还会**顺手改** `analysis_options.yaml`、
`pubspec.lock`、`.metadata`，并塞一个模板 `test/widget_test.dart`。做完立刻检查 `git status`，
只保留 `macos/`，其余回退（模板 test 要删——它 import `flutter/material.dart`，本项目用 `material_ui`）。

---

已有坑的完整案例（症状 / 根因 / 正解 / 证据位置）见 [references/pitfalls.md](references/pitfalls.md)。
