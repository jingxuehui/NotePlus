# NotePlus+

原生 macOS 轻量文本/代码编辑器工程骨架，依据《NotePlus+ 技术方案文档 v1.5》实现。

## 当前状态

已实现：

- SwiftPM 工程，Xcode 可直接打开 `Package.swift`。
- 中文界面 AppKit 主窗口、多标签、Cmd 快捷键。
- Notepad++ 风格布局：内容区顶部三行独立 chrome —— 自绘文字菜单栏（文件/编辑/搜索/视图/编码/语言/设置/帮助，点击弹出原生下拉菜单）、紧凑图标工具栏、圆角胶囊标签栏，外加行号栏与底部状态栏；窗口固定浅色外观以统一 Windows 风格配色。
- 标签栏（`NPTabStrip`）为圆角胶囊样式：选中标签淡紫底（#EFE8FF）+ 紫色描边（#A78BFA）、未选中浅灰底并带 hover 反馈；每个标签含文件类型图标、标题、**置顶图钉**与关闭按钮。点击图钉切换置顶，置顶标签始终排在标签栏最左侧（置顶组按原顺序），取消置顶回到普通组开头；置顶状态写入会话，重启后仍保留且顺序稳定。预览见 `Docs/标签栏图标预览.png`、`Docs/标签置顶预览.png`。
- 底部状态栏（`NPStatusBar`）仿 Notepad++：左侧为当前文件名，右侧从右往左排列「行 N，列 M」「N 行」「N 字符」「LF / CRLF」「UTF-8」「纯文本」，浅灰底 + 顶部分隔线；行数与字符数在文本变化时单次扫描统计并缓存，移动光标不会重复扫描大文件。预览见 `Docs/状态栏预览.png`。
- 行号栏（`LineNumberRuler`）显示每行行号并随滚动重绘：引擎在文本变化时维护行起始偏移缓存，行号栏二分定位可见行，只绘制可见范围；行号位置取自 `NSLayoutManager` 的行片段矩形（`lineFragmentRect`），因此折行文本按逻辑行编号、末尾空行（文档以换行结尾）单独占一行不会与上一行重叠；空文档也显示第 1 行，书签行在行号左侧显示橙色圆点。预览见 `Docs/行号预览.png`。
- 标签页按文件类型显示不同图标：`NPTabIcon` 全部采用 16pt 矢量绘制。**新建（未保存）文档与 `.txt` / `.text` 纯文本**使用参考图风格的「折角白纸 + 左下角深色圆内白色加号」线性图标；其他类型按扩展名生成圆角字母徽章（Swift→SW 橙、Python→PY、Markdown→MD 紫、JSON→{} 绿、HTML→<>、CSS/XML/YAML/Shell 等），未知扩展名取前 3 字母，无扩展名文件按当前语言，均为低饱和配色而非彩绘图标。打开文件、另存为改变扩展名、切换语法时图标自动刷新。预览见 `Docs/标签栏图标预览.png`、`Docs/新建文件图标预览.png` 与 `Docs/文件类型图标总览.png`。
- 菜单栏 / 工具栏 / 标签栏（`NPMenuBarView` / `NPToolBarView` / `NPTabStrip`）使用 **layer 背景 + 显式 `relayout()`** 而非依赖 `draw(_:)`：AppKit 在窗口布局阶段可能传入父视图坐标系的异常 `dirtyRect`，导致自绘背景不可见；layer 由窗口服务器直接合成更可靠。验收截图请用按窗口 ID 的方式（`screencapture -l <wid>`），固定屏幕区域截图容易被其他窗口遮挡造成误判。
- 打开/保存/另存为、原子保存、编码探测（UTF-8 / UTF-16 / GB18030 等）、换行符识别与转换。
- 查找/替换（支持大小写、全字、正则）、书签、文档地图、浅色/暗色主题、字体缩放。
- 全局文件搜索（`Cmd+Shift+F`）：右侧「搜索结果」面板按资源管理器文件夹跨文件搜索，支持
  Aa / 全字 / 正则，结果按文件分组并带行号与预览，点击跳转到命中行（`FileSearch`）。
- 分屏编辑（`Cmd+\`）：左右两栏各显示一个标签，右栏标题条可换文档、可关闭；点哪一栏，
  状态栏 / 查找 / 宏就作用在哪一栏。
- 宏录制与回放（`Cmd+Shift+M` 录制、`Cmd+Shift+P` 回放）：记录输入/删除/粘贴并在当前光标处
  整体重放，宏持久化到应用支持目录。
- 查找栏（`FindBarView`）是**右上角贴边的紧凑浮层卡片**（约 440pt 宽，不铺满窗口）：第一行「展开替换 + 查找输入框（内嵌 Aa / W / .* 开关）+ 匹配计数 + 全部选中/上一个/下一个/关闭」，第二行「替换输入框 + 替换 + 全部替换」，替换按钮与卡片右边缘对齐；卡片宽度随窗口收窄自动收缩。它是纯浮层——**编辑器内容不为它预留空间**，第一行文本仍从顶部开始排版，长行右端可能被卡片临时盖住，滚动即可。预览见 `Docs/查找栏预览.png`。
- 查找结果高亮：全部匹配浅黄底（暗色主题为暗琥珀），当前匹配更深的琥珀色；用 `NSLayoutManager` 临时属性绘制（`EditorEngine.setSearchHighlights`），不污染语法高亮的 textStorage 属性、也不进撤销栈，关闭查找栏或改动文本即清除。
- 查找时不动编辑器选区、不抢焦点：跳转匹配只调用 `EditorEngine.scrollToRange`（仅滚动到可见），因此光标始终留在查找输入框、编辑器里不会冒出插入点，状态栏的行列也不会被跳转改动。
- 会话恢复（打开的文件、光标位置、书签、主题）。
- 更新中心：标题栏更新按钮打开覆盖层，拉取 Gitee / GitHub Release，显示说明与历史版本；
  可忽略指定版本。点「下载并更新」会下载 dmg 后自动替换当前 .app 并重启（`NPAppInstaller`
  后台脚本完成挂载与替换，失败自动回滚），首次用 dmg 安装后无需再手动处理镜像。
- 应用图标：紫色渐变超椭圆底 + 「折角白纸 + 左下角深色圆形加号」，与标签栏的新建文件图标同源；`Scripts/make-appicon.swift` 用 Core Graphics 矢量绘制并输出 16–1024px 全尺寸 iconset，`iconutil` 打包为 `Sources/NotePlusPlus/Resources/AppIcon.icns`。小尺寸（16/32px）自动放大内部图案并加粗加号，保证 Dock / 列表视图可辨。预览见 `Docs/应用图标预览.png`、`Docs/AppIcon-1024.png`。
- 引擎抽象 `EditorEngine`；默认使用可运行的 AppKit 原生引擎。
- Objective-C++ 桥接目标 `CScintillaBridge` 与 Scintilla 接入点。

尚未实现（按方案留给后续里程碑）：

- Scintilla / Lexilla 真实内核编译接入。
- 外部修改检测的更多提示策略（当前为弹窗询问重新加载 / 保留）。
- 插件系统、命令面板、AI 辅助、云同步、UDL 等 V2/V3 功能。

## 编译与运行

要求 macOS 11+ 与 Swift 5.9+（Xcode 或 Command Line Tools 均可）。

```bash
cd NotePlusPlus
swift build
swift run NotePlusPlus
```

当前环境的 SwiftPM/XCBuild 存在 `Unknown error parsing property list` 故障（最小包也无法构建），因此额外提供直接编译脚本：

```bash
Scripts/build-local.sh
.build-local/NotePlusPlus          # 裸可执行文件
open ".build-local/NotePlus+.app"  # 带 Info.plist 与图标的 app 包
```

该脚本已验证可编译并启动程序。Xcode 中可直接打开 `Package.swift`，选择 `NotePlusPlus` scheme 运行。

应用图标改动后重新生成（会同时刷新 `Docs/` 下的预览图）：

```bash
swift Scripts/make-appicon.swift .build-local
iconutil -c icns .build-local/AppIcon.iconset -o Sources/NotePlusPlus/Resources/AppIcon.icns
Scripts/build-local.sh
```

### 打包 DMG

```bash
Scripts/make-dmg.sh
# 产物：dist/NotePlusPlus-1.0.dmg
```

安装镜像为 660×420 的拖拽窗口：左侧 `NotePlus+.app`、右侧「应用程序」替身、带标题与箭头的背景图，见 `Docs/安装镜像预览.png`。

实现要点：

- 窗口排版（窗口尺寸、图标坐标、背景图）由 `Scripts/make-dmg.py` 调用 `dmgbuild` 直接写 `.DS_Store`，**不用 Finder 的 AppleScript** —— 本机终端没有自动化授权（TCC -10004），osascript 方案会静默失败。首次运行会自动把 `dmgbuild` 装到 `.build-local/pylibs`。
- 背景图由 `Scripts/make-dmg-background.swift` 生成，只出 1x（660×420px）。实测 Finder 不认背景 TIFF 的分辨率标签，`tiffutil` 合成的 1x+2x 双页 TIFF 会被按像素尺寸绘制（窗口里只剩左上角），因此固定单张 1x。
- `Scripts/build-local.sh` 在打包 `.app` 后用 `codesign --force --deep --sign -` 做临时签名，否则 `codesign --verify` 会报 “code has no resources”。
- 镜像内的 app 已校验签名通过；但未做 Developer ID 签名与公证，从网络下载后首次打开需右键「打开」，或执行 `xattr -dr com.apple.quarantine /Applications/NotePlus+.app`。

## 目录结构

```
NotePlusPlus/
├── Package.swift
├── Docs/开发依据.md
├── dist/                        打包产物（NotePlusPlus-1.0.dmg）
├── Scripts/
│   ├── build-local.sh           编译 + 打包 .app（含临时签名）
│   ├── make-appicon.swift       生成 AppIcon.iconset 与图标预览
│   ├── make-dmg.sh / make-dmg.py / make-dmg-background.swift   DMG 打包
│   └── fetch-scintilla.sh
├── Sources/
│   ├── NotePlusCore/            文档层、编码、语法、引擎协议
│   ├── CScintillaBridge/        Objective-C++ 桥接层（当前为 stub）
│   └── NotePlusPlus/            AppKit 外壳层与入口
└── Tests/NotePlusPlusTests/
```

## 接入 Scintilla

1. 准备 `scintilla` 与 `lexilla` 源码，放到 `Vendor/` 下（可用 `Scripts/fetch-scintilla.sh`）。
2. 在 Xcode 中建立静态库 target，或将源码接入 SwiftPM 的 C++ target。
3. 在 `Package.swift` 中移除 `NP_SCINTILLA_DISABLED` 定义，改为 `NP_SCINTILLA_ENABLED`。
4. 在 `ScintillaBridge.mm` 的对应分支中调用 `ScintillaView` 的 `SCI_*` 消息。
5. 让 `MainWindowController` 使用 `ScintillaEngine` 替代 `NativeTextEditorEngine`。

桥接层对外只有 `NPBridgeSendCommand` / `NPBridgeQueryCommand` 两个通用入口，Swift 侧外壳层无需修改。

## 许可与商标

- 产品名固定为 NotePlus+
- Scintilla / Lexilla 采用 HPND 类宽松许可，允许闭源商用；本项目自身代码按自有许可处理。
