import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../canvas/kernel/canvas_controller.dart';
import '../app/search_palette.dart';
import '../app/settings_panel.dart';
import '../app/stream_capture.dart';
import '../domain/note.dart';
import 'command.dart';
import 'palette.dart';
import 'registry.dart';

/// 命令层的**装配**：上下文、作用域判据、注册表（`docs/ui_rewrite_plan.md` §3.2）。
///
/// ## 为什么这些 provider 不在 `app/providers.dart` 里
/// 依赖要保持**单向**：命令层 → `app/providers.dart`（唯一 DI 出口），反向不成立。
/// 若把注册表塞进 `providers.dart`，那个文件就得 import 命令层——循环导入，而且
/// `providers.dart` 会从"数据装配"膨胀成"什么都装"。数据层的规则没被绕过：
/// 命令层取数据一律经 `providers.dart`，从不直接 import `data/`（架构测试守着）。

/// 当前**命令上下文**：一切"能不能点"的依据（`docs/ui_rewrite_plan.md` §3.1）。
///
/// 只填**可观测**的部分。三个字段目前如实报默认值，原因是它们住在别人的私有状态里：
/// - `hasSelection` / `blockId`：编辑器选区在 vendored appflowy 的 `EditorState` 内，
///   应用侧没有订阅它的出口（要做需先给编辑器加一层可见的选区通知）；
/// - `hasCanvasSelection`：画布选中集在 `canvas_note_view` 的 controller 内，同理。
///
/// ⚠️ 不猜、不假装：填错会让依赖它们的命令**错误地可用**（比不可用更糟）。
/// 需要这些字段的命令，得先把对应状态的出口做出来——那是各自的活，不是这里的。
final commandContextProvider = Provider<CommandContext>((Ref ref) {
  final String? noteId = ref.watch(selectedNoteIdProvider);
  final List<Note> notes = ref.watch(notesProvider).value ?? const <Note>[];
  Note? current;
  for (final Note n in notes) {
    if (n.id == noteId) {
      current = n;
      break;
    }
  }
  return CommandContext(
    noteId: noteId,
    isCanvas: current?.kind == NoteKind.canvas,
  );
});

/// 当前活跃的**作用域**集合（[CommandRegistry.resolve] 的入参）。
///
/// 只放"能证明它活跃"的作用域：
/// - `global`：恒活跃；
/// - `note`：选了笔记才活跃（列表空态下"收藏"这类命令本就无从谈起）；
/// - `canvas`：当前笔记是画布笔记时活跃。
///
/// **刻意不含 `editor` / `overlay`**：二者都需要"焦点在哪"这个事实，而应用侧目前
/// 没有全局焦点跟踪。宁可少放一个作用域（表现为"该命令的快捷键暂时不生效"），
/// 也不能凭猜放行——那会让"编辑器内 Ctrl+B 是加粗"这类同键不同义的约定失效。
/// 将来加编辑器级命令时，先把焦点/模式出口做出来再往这里加。
final activeCommandScopesProvider = Provider<Set<CommandScope>>((Ref ref) {
  final CommandContext context = ref.watch(commandContextProvider);
  return <CommandScope>{
    CommandScope.global,
    if (context.hasNote) CommandScope.note,
    if (context.isCanvas) CommandScope.canvas,
  };
});

/// 命令注册表：**一处定义，四处消费**（快捷键 / 面板 / 右键菜单 / 工具条）。
final commandRegistryProvider = Provider<CommandRegistry>(
  (Ref ref) => CommandRegistry(buildCommands(ref)),
);

/// 按 id 执行一条命令。
///
/// UI 按钮与快捷键**共用这一条路**：命令层是权威面（§3.2），按钮若各自留一份实现，
/// 迟早与命令漂移（"按钮能新建、快捷键不能"或者反之）。
Future<void> runCommandById(WidgetRef ref, String id) async {
  final Command? command = ref.read(commandRegistryProvider).byId(id);
  if (command == null) return;
  final CommandContext context = ref.read(commandContextProvider);
  if (!command.isEnabled(context)) return;
  await command.run(context);
}

/// 注册表内容。键位全部落在 §3.4 划出的**空闲区**——有元测试钉住
/// （`test/command/command_meta_test.dart`），因为重复占用编辑器的键是静默故障。
List<Command> buildCommands(Ref ref) => <Command>[
  // ── 文件 ──────────────────────────────────────────────────────────────
  Command(
    id: 'note.new',
    title: '新建笔记',
    group: CommandGroup.file,
    scope: CommandScope.global,
    keys: <KeyBinding>[
      const KeyBinding(key: LogicalKeyboardKey.keyN, control: true),
    ],
    run: (CommandContext _) => runCreateNote(ref, NoteKind.spark),
  ),
  Command(
    id: 'canvas.new',
    title: '新建画布',
    group: CommandGroup.file,
    scope: CommandScope.global,
    keys: <KeyBinding>[
      const KeyBinding(
        key: LogicalKeyboardKey.keyN,
        control: true,
        shift: true,
      ),
    ],
    run: (CommandContext _) => runCreateNote(ref, NoteKind.canvas),
  ),

  // ── 画布插入（2026-12-03）：命令面板第二入口，落点=视口中心。
  // 不绑键位——单键易与编辑器/搜索框冲突，且右键菜单已是主入口。
  // 命令层只经 providers.dart 取 controller，不直接 import canvas 内核。
  ..._canvasInsertCommands(ref),
  // 灵感（2026-10-17）：任意界面唤起小窗，Enter 存入即关，不打断当前工作。
  // 与主页灵感输入条写的是同一张表（`stream_items`），不进笔记 / 画布。
  Command(
    id: 'stream.capture',
    title: '记一条灵感',
    group: CommandGroup.file,
    scope: CommandScope.global,
    hint: '唤起灵感小窗：Enter 记下，Esc 关闭（不离开当前页面）',
    keys: <KeyBinding>[
      const KeyBinding(
        key: LogicalKeyboardKey.keyM,
        control: true,
        shift: true,
      ),
    ],
    run: (CommandContext _) => showStreamCapture(),
  ),
  // ── 导航（2026-10-06 决策 D）：Alt+←/→ 是「上一步 / 下一步」的键盘路，
  // 与顶条按钮**同一条路**（都走 navHistoryProvider）。栈空时 goBack /
  // goForward 自身就是 no-op ⇒ 不用 enabled 置灰。
  Command(
    id: 'nav.back',
    title: '上一步',
    group: CommandGroup.navigate,
    scope: CommandScope.global,
    keys: <KeyBinding>[
      const KeyBinding(key: LogicalKeyboardKey.arrowLeft, alt: true),
    ],
    run: (CommandContext _) async =>
        ref.read(navHistoryProvider.notifier).goBack(),
  ),
  Command(
    id: 'nav.forward',
    title: '下一步',
    group: CommandGroup.navigate,
    scope: CommandScope.global,
    keys: <KeyBinding>[
      const KeyBinding(key: LogicalKeyboardKey.arrowRight, alt: true),
    ],
    run: (CommandContext _) async =>
        ref.read(navHistoryProvider.notifier).goForward(),
  ),
  Command(
    id: 'note.promote',
    title: '收藏 / 取消收藏',
    // 兼作**置灰原因**（§3.1 要求说明"为什么不可用"）：模型里不为它多加字段，
    // 因为这句话在可用时也是有意义的说明。
    hint: '先在列表里选一篇笔记',
    group: CommandGroup.file,
    // 作用域取默认的 `note`（这条命令的语义就是"对当前笔记做点什么"，判据见
    // activeCommandScopesProvider）。
    // 无键位：面板行会显示"无快捷键"，这正是键位的**发现入口**（§3.5）。
    enabled: (CommandContext c) => c.hasNote,
    run: (CommandContext c) async {
      final String? id = c.noteId;
      if (id == null) return;
      final List<Note> notes = ref.read(notesProvider).value ?? const <Note>[];
      for (final Note n in notes) {
        if (n.id == id) {
          await ref.read(notesProvider.notifier).togglePromoted(n);
          return;
        }
      }
    },
  ),

  // ── 应用 ──────────────────────────────────────────────────────────────
  Command(
    id: 'search.open',
    title: '快速跳转',
    hint: '跨笔记与画布全局搜索',
    group: CommandGroup.navigate,
    scope: CommandScope.global,
    keys: <KeyBinding>[
      // ⌘K 范式（Raycast / Linear / Notion）。Ctrl+K 原是编辑器的"插入链接"，
      // 2026-09-30 用户定全局让位：官方 showLinkMenuCommand 已从编辑器命令表
      // 摘除（链接改走工具栏「链接」钮，见 link_toolbar_item.dart），占用图与
      // 空闲区表已同步——它现在是合法的全局空闲键。
      const KeyBinding(key: LogicalKeyboardKey.keyK, control: true),
    ],
    run: (CommandContext _) => showSearchPalette(),
  ),
  Command(
    id: 'palette.open',
    title: '命令面板',
    hint: '搜索并执行命令',
    group: CommandGroup.app,
    scope: CommandScope.global,
    keys: <KeyBinding>[
      const KeyBinding(
        key: LogicalKeyboardKey.keyP,
        control: true,
        shift: true,
      ),
    ],
    run: (CommandContext _) => showCommandPalette(),
  ),
  Command(
    id: 'app.settings',
    title: '设置',
    group: CommandGroup.app,
    scope: CommandScope.global,
    keys: <KeyBinding>[
      const KeyBinding(key: LogicalKeyboardKey.comma, control: true),
    ],
    run: (CommandContext _) => showSettingsPanel(),
  ),

  // ── AI ────────────────────────────────────────────────────────────────
  Command(
    id: 'ai.ask',
    title: '问笔记',
    hint: '右侧常驻问答轨',
    group: CommandGroup.ai,
    scope: CommandScope.global,
    keys: <KeyBinding>[
      const KeyBinding(key: LogicalKeyboardKey.keyJ, control: true),
    ],
    // 恒可用（不在此处读 settings：注册表要在裸容器的元测试里构建，
    // settings 依赖真实 store；未配置的报错由面板内 LlmUnavailableException
    // 给出，与移动端入口同口径）。命令只管翻转单一布尔——**呈现形态**
    // 由 HomeScreen 外壳按窗口宽度决定：宽窗画右侧常驻栏；窄窗入口置灰、
    // 开关立刻复位（2026-11-14 撤掉居中浮层）。命令层不判宽度。
    run: (CommandContext _) async {
      ref.read(aiPanelOpenProvider.notifier).toggle();
    },
  ),
];

/// 画布插入命令（2026-12-03）：命令面板里搜"插入卡片"等即可在视口中心落块。
///
/// 刻意不绑键位：右键菜单是主入口；单键会和编辑器/搜索框冲突（见
/// `CanvasSurface._onKeyEvent` 的 isEditing 守卫）。命令层不 import canvas 内核，
/// 经 `currentCanvasController` 取当前画布——离开画布页即为空。
List<Command> _canvasInsertCommands(Ref ref) {
  final List<(String, String, CanvasInsertKind)> specs = <(String, String, CanvasInsertKind)>[
    ('canvas.insert.card', '插入卡片', CanvasInsertKind.card),
    ('canvas.insert.image', '插入图片', CanvasInsertKind.image),
    ('canvas.insert.shape', '插入形状', CanvasInsertKind.shape),
    ('canvas.insert.mindMap', '插入思维导图', CanvasInsertKind.mindMap),
    ('canvas.insert.group', '插入分组框', CanvasInsertKind.group),
  ];
  return <Command>[
    for (final (String id, String title, CanvasInsertKind kind) in specs)
      Command(
        id: id,
        title: title,
        group: CommandGroup.insert,
        scope: CommandScope.canvas,
        enabled: (CommandContext context) =>
            context.isCanvas &&
            currentCanvasController != null,
        run: (CommandContext _) async {
          final CanvasController? controller =
              currentCanvasController;
          controller?.insertBlock(kind);
        },
      ),
  ];
}

/// 新建笔记并选中它（`note.new` / `canvas.new` 共用）。
///
/// 选中新笔记这一步不能省：不选中的话，用户按了 Ctrl+N 只看到列表多一条，
/// 光标还在原处——"新建"的心理预期是**立刻开始写**。
///
/// 2026-10-09：捕获条 OmniBar 撤除前还另有一个 `runCaptureNote`（带标题）
/// 共用这条写路径；捕获框没了之后入口只剩命令，标题参数一并删除。
Future<void> runCreateNote(Ref ref, NoteKind kind) async {
  final Note note = await ref
      .read(notesProvider.notifier)
      .createNote(kind: kind);
  // 经 `locateProvider` 而不是直接写选中态（§4：换笔记就是跳转，只此一条路）。
  // `focus: true`：新建之后就该能直接打字——这正是"新建"的心理预期。
  ref.read(locateProvider.notifier).locate(noteId: note.id, focus: true);
}
