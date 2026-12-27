# opamp-enhance

面向 **OpAmp 0.4.7 / 0.4.8（macOS）** 的简体中文本地化、封面黑图修复 + Dock 悬停正在播放面板项目。

它在 OpAmp 的应用包中完成三件事：

1. **简体中文本地化**：翻译界面字符串、设置说明与 macOS 原生菜单。
2. **封面显示修复**：避免专辑封面、艺人头像、播放器封面和菜单预览在 WKWebView 软件合成路径上偶发变黑。
3. **原生增强库**：鼠标悬停 Dock 上的 OpAmp 图标时，在 OpAmp 图标正上方显示正在播放面板。

> 这是针对 OpAmp 0.4.7 / 0.4.8 的个人修改项目，不是 OpAmp 官方项目。修改后需要对应用重新签名（ad-hoc），因此原厂签名会失效；OpAmp 后续更新也会覆盖本项目的修改。

- **项目仓库：** <https://github.com/wsdbb72/opamp-enhance>
- **预打包下载：** <https://github.com/wsdbb72/opamp-enhance/releases/latest>

---

## 功能

### Dock 悬停正在播放面板

- 鼠标停在 Dock 的 OpAmp 图标上约 0.3 秒后显示。
- 冷启动期间前端尚未就绪时，原生层会缓存传输控制请求并在媒体监听器注册、播放状态恢复后重放，避免第一次点击被丢弃。
- 没有辅助功能授权时也会覆盖 Dock 放大后的图标占位区，指针从图标底部移向放大封面时不会意外脱离命中区。
- **始终位于 OpAmp 图标正上方**，按其在 Dock 中的槽位居中对齐。
- OpAmp 图标因 Dock 中应用增删、最小化窗口出现/消失或图标重排而移动时，面板会平滑跟随到新的位置。
- **不跟随鼠标移动**：鼠标在图标内部移动时，Dock 的焦点放大效果会变化，但面板位置保持不动；鼠标进入面板后同样固定，方便点击按钮和拖动进度条。
- 自动适应 1080p / 4K / 5K 以及 HiDPI 缩放（按逻辑坐标计算；已在本机 2560×1440 实测，其他分辨率未逐一切换实机验证）。
- 鼠标离开图标、面板或中间过渡区域约 0.12 秒后自动隐藏。
- 显示动画：0.24 秒淡入 + 10px 位移动画；隐藏动画：0.16 秒淡出 + 6px 位移动画。
- 内容：
  - 封面、歌名、艺人
  - 上一首 / 播放暂停 / 下一首
  - 播放进度条、已播时间、总时长
- **进度条可点击、拖动**：
  - 悬停/拖动时显示滑块和加大的命中区域。
  - 拖动时实时预览时间和进度。
  - 松开鼠标后通过 OpAmp 的 `playerPosition` KVC 接口精确跳转；失败时回退到 `NSAppleScript`。
- 没有歌曲或没有时长时自动隐藏进度条并禁用控制。

### 简体中文本地化

- 主界面、设置项、设置说明、弹窗与提示文本。
- 动态数量与复数文案（专辑、艺人、曲目、厂牌、收藏集、播放次数等）以及设置页中的动态说明。
- macOS 顶部菜单栏与原生菜单项（通过 `NSMenuItem -setTitle:` 方法交换实现）。
- 嵌入在 OpAmp 可执行文件内的 Brotli 压缩 JS/HTML 资源会被原地替换，保持原有文件布局不变。
- 翻译文件采用 TSV 格式，方便继续补充或修改。

### 封面显示修复

- 在 `WKWebView` 初始化前后关闭 accelerated drawing、display-list drawing、大图/动图异步解码和遮挡进程抑制，并关闭隐藏页 CSS 动画挂起与 DOM 定时器节流。
- 前端绕过隐藏预加载器，将封面图片改为 `loading=eager` / `decoding=sync`，对瞬时加载错误自动重试，并在图片挂载、滚动进入视口、路由切换和菜单重新打开后执行不显眼的合成重绘。
- 覆盖专辑网格、艺人头像、专辑详情页、播放历史、直播电台、右侧“正在播放”面板、下一首封面、底栏封面和弹出菜单中的封面。
- 修复位于原生增强库中，不需要修改用户的音乐库、封面缓存或 Plex 数据。

### 新版全屏播放界面

- 上半部分左侧为专辑封面，右侧为歌名、音质徽标、艺人、专辑、进度条与播放控制；下半部分为独立歌词区，当前行高亮。细边框、低饱和灰字。
- 音质徽标及其声音链路悬浮窗保留在歌名下方，悬浮窗改为向下展开并带指向箭头（窗口上方没有空间）。
- 无歌词的曲目渲染“纯音乐”信息块；有歌词的曲目滚动到底部（或歌词不足以铺满屏幕时）在歌词末尾显示同一信息块。
- 在歌词区顶部继续向上滚动会切换到「全屏封面」布局：封面居上，下面依次是歌名、音质徽标、艺人、专辑、进度条与控制键；向下滚动即返回歌词布局。
- 底部播放栏右键菜单新增「全屏展示」，一键直接进入新版全屏面板。
- 「设置 → 外观」新增「OpAmp 增强 → 新版全屏播放界面」开关，可一键切回原版全屏面板（状态持久化在 `localStorage`）。

### 液态玻璃背景

- 整个 App 的底层铺一层取自当前封面的大幅模糊背景（双图层交叉淡入淡出，换曲时平滑过渡，并带缓慢漂移动画）。
- App 容器改为半透明玻璃片，透出底层背景；主题固定使用深色外观，保证背景上的文字与控件可读。
- 原生层在启动时把主窗口铺满它所在的屏幕（优先竖屏），并在窗口越出屏幕时自动纠正，避免内容跑到屏幕外。

---

## 已验证环境

- OpAmp **0.4.7 / 0.4.8**，`x86_64`
- macOS **26.7.3**
- 屏幕逻辑分辨率 **2560×1440**，Dock 位于底部，开启放大效果
- 已实测：
  - 应用启动、中文界面与菜单
  - 冷启动媒体控制监听就绪、原生命令排队与恢复路径
  - 无辅助功能授权时 Dock 放大占位区命中与面板显示/自动隐藏
  - WebKit 解码、绘制、遮挡抑制和隐藏页节流开关均实际读回为关闭；封面守卫已纳入全部现有图片并持续完成重绘
  - 歌名、艺人、封面、时长读取
  - 上一首 / 播放暂停 / 下一首
  - 进度条拖动：自动从 15% 拖到 65%，OpAmp 实际位置由 `37.988s` 跳到 `165.316s`，与预期 `165.32s` 一致
  - 图标正上方对齐、不随鼠标漂移、Dock 位置变化跟随、移出自动隐藏
  - `install.command` 环境检查（dry-run）与预编译动态库构建路径
  - 从原版 OpAmp 0.4.7 / 0.4.8 从零构建时，生成的 `opamp` 主程序与当前已验证安装版字节一致

代码层面也兼容 Dock 位于左侧/右侧、多屏、系统缩放变化；这些场景尚未逐一实机验证。

---

## 目录结构

```text
opamp-enhance/
├── install.command                    # 双击安装入口（ASCII 文件名）
├── 安装 OpAmp 增强.command             # 双击安装入口（中文文件名）
├── Makefile
├── README.md
├── config/
│   └── opamp-entitlements.plist       # 重新签名使用的权限文件
├── prebuilt/
│   └── libOpAmpEnhance.dylib          # 通用预编译增强库（x86_64 + arm64）
├── scripts/
│   ├── extract-assets.cjs             # 从 OpAmp 可执行文件扫描嵌入式资源表
│   ├── build-localized.cjs            # AST 翻译 JS / HTML
│   ├── patch-fullscreen.cjs           # 新版全屏面板、播放栏菜单项、液态玻璃背景与深色外观
│   ├── patch-assets.cjs               # Brotli 重压缩并原地写回
│   ├── patch-brand.cjs                # 前端可见文案品牌化为“宇宙音乐”
│   ├── patch-identity.cjs             # 后端上报的客户端名（appName / x-plex-product 头）改为品牌名，机器名保留主机名
│   ├── inject-dylib.cjs               # 注入 LC_LOAD_DYLIB（幂等）
│   ├── build-dylib.sh                 # 编译原生增强库（当前架构）
│   ├── build-prebuilt.sh              # 重新生成通用预编译增强库
│   ├── build-app.sh                   # 生成 build/OpAmp-enhance.app
│   ├── build-win.sh                   # Windows 版构建（解官方安装包 → 汉化/品牌/身份 → 回写 PE → zip）
│   ├── build-win-installer.sh         # 用 makensis 编译 Windows 安装程序（.exe）
│   ├── win-installer.nsi              # Windows 安装程序（NSIS）模板
│   ├── make-dmg.sh                    # 生成可拖拽安装的 macOS DMG
│   ├── install.sh                     # 备份、关闭、替换、签名并启动
│   └── rollback.sh                    # 恢复官方原版备份
├── src/
│   ├── native-enhance.m               # 原生菜单汉化 + Dock 悬停面板 + 控制/拖动
│   └── expand-v4.cjs                  # Acorn AST 字符串翻译器
├── translations/
│   ├── zh.tsv                         # 基础界面词条
│   ├── settings-zh.tsv                # 设置项与说明
│   ├── zh-extra-0.4.7.tsv             # 0.4.7 新增词条与补充词条
│   ├── settings-extra-0.4.7.tsv       # 0.4.7 模板与动态文案
│   ├── zh-complete-0.4.7.tsv          # 完整逐页审计补充词条
│   ├── zh-gaps.tsv                    # 覆盖审计补齐：两版共有的历史遗漏文案
│   └── zh-0.4.8-new.tsv               # 覆盖审计补齐：0.4.8 新增文案
└── vendor/
    └── acorn.cjs                      # Acorn 8.16.0（MIT，用于解析内嵌 JS）
```

运行过程中会生成：

- `build/`：临时构建目录
- `backups/`：原版 OpAmp 备份与回滚来源
- `logs/`：双击 `.command` 安装时的完整日志

这些目录默认被 `.gitignore` 忽略。

---

## 依赖

**双击 `.command` 安装：**

- `/Applications/OpAmp.app`：**OpAmp 0.4.7 或 0.4.8 x86_64**
- **Node.js 18+**：用来解析并汉化 OpAmp 的内嵌 JS（已在本机 Node.js 22.24.0 验证）
- Xcode Command Line Tools：**可选**。检测到时会从源码编译增强库；未检测到时自动改用项目自带的通用预编译库 `prebuilt/libOpAmpEnhance.dylib`（x86_64 + arm64）
- 除首次安装 Node.js 外无需联网

**手动从源码构建：**

- 需要 Node.js 18+
- 需要 Xcode Command Line Tools（`clang`、`xcrun`、`codesign`、`lipo` 等）；若没有，可设置 `OPAMP_USE_PREBUILT_DYLIB=1` 复用预编译增强库

---

## 一键安装（推荐，双击 `.command`）

1. 先安装 **OpAmp 0.4.7 或 0.4.8** 到 `/Applications/OpAmp.app`，并至少打开一次。
2. 解压 `opamp-enhance.zip`。
3. 双击 **`安装 OpAmp 增强.command`**（或 `install.command`）。macOS 会打开“终端”并自动执行安装。
4. 如果电脑还没有 Node.js 18+，脚本会自动打开 Node.js 官方下载页；安装完成后回到终端按回车即可继续。
5. 脚本会自动完成资源汉化、增强库准备、备份原版、关闭 OpAmp、替换、重新签名并启动 OpAmp。
6. 看到“安装完成”后按任意键关闭窗口即可。之后直接把鼠标悬停在 Dock 的 OpAmp 图标上就能用。

说明：

- `.command` 未经过 Apple 公证；如果第一次双击提示“无法打开”或“来自身份不明的开发者”，请**右键该文件 → 打开 → 仍要打开**。也可以在终端执行一次：
  ```bash
  xattr -dr com.apple.quarantine /path/to/opamp-enhance
  ```
- 安装日志会保存在项目目录的 `logs/install-*.log`。
- 安装过程会短暂关闭并重新打开 OpAmp。
- 本项目只适配 **OpAmp 0.4.7 与 0.4.8**；版本不符时脚本会直接停止，不会修改应用。

---

## 手动构建与终端安装

### 1. 只构建测试版（不替换当前应用）

```bash
make build
# 产物：build/OpAmp-enhance.app
```

默认以 `/Applications/OpAmp.app` 为输入。也可指定其他原版副本：

```bash
./scripts/build-app.sh /path/to/OpAmp.app
```

建议始终用**未修改的 OpAmp 0.4.7 / 0.4.8 原版**作为输入。脚本支持对已增强版本再次构建（不会重复注入动态库），但如果以后补译后体积变化，可能会受原始压缩槽位限制。

### 2. 安装到 `/Applications`

```bash
./scripts/install.sh
# 或
make install
```

安装脚本会：

1. 若 `backups/OpAmp-<版本>-original.app` 已存在，就用这份干净原版作为输入重新构建 `build/OpAmp-enhance.app`；否则先以当前安装版构建。可用 `OPAMP_SKIP_BUILD=1` 跳过构建。
2. 将当前 `/Applications/OpAmp.app` 备份到 `backups/OpAmp-<版本>-original.app`（已存在则不覆盖）。
3. 正常退出 OpAmp；如未退出则发送 `TERM`，仍不退出才强制结束。
4. 原子替换应用包；新的应用无法通过签名验证或无法保持运行时自动恢复旧版本。
5. 启动 OpAmp。

如果 `/Applications` 需要管理员权限，可使用 `sudo ./scripts/install.sh`。重新签名后，macOS 可能再次弹出「OpAmp 想访问音乐文件夹 / 其他 App 数据」等提示，按需允许即可。

### 3. 回滚原版

```bash
./scripts/rollback.sh
# 或
make rollback
# 指定备份：
./scripts/rollback.sh /path/to/OpAmp-original.app
```

### 4. Windows 便携版与安装程序

Windows 版由 `scripts/build-win.sh` 构建，macOS 与 Linux x86_64 均可运行，产物有两个：

- `dist/宇宙音乐-0.4.8-windows-x64.zip`：便携版（解压即用，7-Zip 打包，UTF-8 文件名标记）。
- `dist/宇宙音乐-0.4.8-windows-x64-setup.exe`：NSIS 安装程序。安装到 `%LOCALAPPDATA%\Programs\宇宙音乐`，创建开始菜单与桌面快捷方式，并注册卸载项（设置 → 应用 中可卸载）；覆盖安装或卸载前会自动结束正在运行的 `宇宙音乐.exe`，卸载不删除 `%APPDATA%\com.itsnwa.opamp` 中的用户数据；启动前检测 WebView2 运行时，缺失时提示但允许继续安装。

安装程序需要 `makensis`（Debian/Ubuntu: `apt-get install nsis`；macOS: `brew install makensis`）。`build-win.sh` 检测到 `makensis` 时会自动调用 `scripts/build-win-installer.sh` 一并生成 `setup.exe`；也可在 `build-win.sh` 之后单独运行 `bash scripts/build-win-installer.sh`（`MAKENSIS=/path/to/makensis` 可指定路径），设置 `OPAMP_SKIP_INSTALLER=1` 可跳过安装程序。

在 Linux 云机（instabox）上的完整步骤、验证哈希与常见问题见 [BUILD-WINDOWS.md](BUILD-WINDOWS.md)。

---

## 可调参数

主要视觉/时序参数位于 `src/native-enhance.m`：

| 参数 | 当前值 | 位置 |
|---|---:|---|
| 面板尺寸 | 360×96 pt | `panelRectForGeometry:anchorPoint:` |
| 面板与放大图标的间隙 | 6 px | `const CGFloat gap = 6.0;` |
| 放大框透明边距补偿 | 24 px | `geometry.magnificationLift - 24.0` |
| 显示悬停延迟 | 0.30 s | `tick` 中 `now - _hoverBegan >= 0.30` |
| 悬停抖动退出迟滞 | 0.14 s | `tick` 中 `... >= 0.14` |
| 移出后隐藏延迟 | 0.12 s | `tick` 中 `... >= 0.12` |
| 显示动画 | 0.24 s | `showPanelIfStillHovering` |
| 隐藏动画 | 0.16 s | `hidePanelIfVisible` |
| Dock 布局重新对齐动画 | 0.18 s | `refreshGeometryAllowingAccessibility:` |
| Dock 轮询（远离 / 靠近 / 已悬停 / 面板打开） | 0.55 s / 0.14 s / 0.12 s / 0.20 s | `tick` |

修改翻译时，直接编辑 `translations/*.tsv` 中对应行（英文与中文之间用 **Tab** 分隔），然后：

```bash
# 推荐：install.sh 会自动从干净的原始备份重新应用全部翻译并安装
./scripts/install.sh

# 只构建测试版时，请使用原始备份作为输入
./scripts/build-app.sh backups/OpAmp-0.4.8-original.app
```

> 如果直接对已经汉化过的应用再次运行 `build-app.sh`，脚本会保持幂等（不重复注入、不改坏已有汉化），但新增翻译不会再次套用；补译或改译文时务必使用原版作为输入。

---

## 工作原理

### 1. 资源汉化

- OpAmp 将网页前端（JS/HTML）以 Brotli 压缩资源存放在可执行文件尾部。
- `scripts/extract-assets.cjs` 扫描嵌入式资源表，定位并解压 JS/HTML。
- `scripts/build-localized.cjs` 使用 Acorn 解析 AST，只在 UI 属性/文案上下文替换字符串，避免误改逻辑常量。
- `scripts/patch-assets.cjs` 重新压缩并写回原槽位，同时校验解压回读数据。
- `index.html` 的 `lang="en"` 改为 `lang="zh-Hans"`。
- `scripts/patch-brand.cjs` 把前端可见的 OpAmp 文案替换为品牌名“宇宙音乐”。
- `scripts/patch-identity.cjs` 对主程序做纯字节补丁（不改文件大小、不新增节）：在可执行段空洞里放置包装函数并重定向设备信息构造函数的全部调用点，只把 `get_device_info` 返回的 `appName`（客户端名）改为品牌名，`deviceName`（机器名，来自系统主机名）保持原值；同时改写 `x-plex-product` 请求头的字面量指针与长度。由此 Plex 客户端列表、播放会话上报与登录链接里的客户端名为“宇宙音乐”，而局域网播放器 `/resources` 的 `title`、`X-Plex-Device-Name` 头与配对请求里的 `deviceName` 仍是电脑主机名（实测 `/resources` 为 `title="julao的iMac" product="宇宙音乐"`）。前端兜底对象的 `deviceName` 与局域网发现协议常量 `OpAmp` 同样保持原样。User-Agent、`OpAmp Server/Player/Headless` 等产品识别串保持不变。

### 2. 原生增强库

- `src/native-enhance.m` 编译为 `libOpAmpEnhance.dylib`，通过 `LC_LOAD_DYLIB` 加载进 OpAmp。
- 原生菜单汉化通过交换 `NSMenuItem -setTitle:` 并监听应用激活/完成启动通知完成。
- Dock 面板为无边框非激活 `NSPanel` + `NSVisualEffectView`，不会抢占当前应用焦点。
- Dock 位置从 SkyLight 私有符号 `SLSGetDockRectWithOrientation` 动态 `dlsym` 获取（运行时解析，不硬链接私有框架）；若不可用，回退到 `com.apple.dock` 偏好设置与屏幕几何计算。
- 当应用获得辅助功能权限时，可额外用 `AXUIElement` 读取 Dock 项精确位置；没有该权限也能通过 Dock 矩形 + 持久化应用索引定位。进入静止图标区域后会启用覆盖 Dock 放大态图标的持有区，并带短暂退出迟滞与几何读取容错。
- 歌曲元数据优先通过 OpAmp 已交换的 KVC 属性读取（`currentTrackName`、`currentTrackArtist`、`currentTrackDuration`、`playerPosition`、`playerState`、`currentTrackArtworkUrl`），回退到 `MPNowPlayingInfoCenter`。
- 播放/暂停优先通过前端控制桥直接调用 OpAmp 播放器 store 的 `togglePlayPause()`，避免冷启动时 Tauri 自定义命令事件丢失；桥不可用时才回退到 `OpAmpPlayPauseCommand` / `NSAppleScript`。上一首与下一首仍调用 OpAmp 注册的 `OpAmpPreviousTrackCommand`、`OpAmpNextTrackCommand`。所有控制请求串行执行，前端未就绪时进入原生队列，待 `NativeMediaControls` 监听器和控制桥都就绪后再派发。
- 进度拖动使用 `[NSApp setValue:@(seconds) forKey:@"playerPosition"]`，异常时回退到 `NSAppleScript`。
- 可选诊断：执行 `touch /tmp/opamp-enhance-debug` 后日志写入 `/tmp/opamp-enhance.log`，删除该文件即可关闭日志。

---

## 注意事项与限制

- 本项目不包含 OpAmp 本体或任何受版权保护的音乐文件；`install.sh` 从本机已安装的 OpAmp 生成备份，请保留原版备份。
- 修改并重新签名后，官方签名/公证状态不再保留；Gatekeeper 或系统权限提示可能需要你手动确认。
- 翻译资源、OpAmp 的 KVC 键、`NSScriptCommand` 类名与 SkyLight 私有符号均可能随 OpAmp 或 macOS 更新变化；OpAmp 更新后需要重新构建并按需调整。
- 当前按 **OpAmp 0.4.7 与 0.4.8** 的资源和脚本接口适配（补丁脚本会自动识别版本并选择对应的压缩符号表）。构建脚本默认会拒绝其他版本，除非显式设置 `OPAMP_ALLOW_OTHER_VERSION=1`。
- 声音输出、曲库、账户、网络请求等行为仍由 OpAmp 本体负责；本增强库不收集或上传任何数据。
- 面板宽度固定为 360pt，在 1080p 逻辑分辨率下占屏宽约 18.75%，在 2560×1440 下约 14.1%；在高分屏上由 AppKit 自动按 2x 渲染。

---

## 第三方组件

- [Acorn](https://github.com/acornjs/acorn) 8.16.0 — MIT License，已内嵌于 `vendor/acorn.cjs`，用于解析 OpAmp 内嵌 JavaScript。
