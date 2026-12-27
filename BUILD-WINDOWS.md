# 在 Linux 云机（instabox）上构建 Windows 版

宇宙音乐（opamp-enhance）的 Windows 版（便携 zip 与 NSIS 安装程序 `setup.exe`）可在任意 Linux x86_64 机器上构建，无需 Windows 真机，也不需要 wine。本文以 instabox Debian 13 云机为例，全部命令已实测通过（2026-12-27，产出 v0.4.8-5，包内 `宇宙音乐.exe` 与 macOS 构建逐字节一致）。

> 与 smanga-macos 的 `BUILD-WINDOWS.md` 的区别：本项目是 Tauri 应用，流水线是「解 NSIS 官方安装包 → 改内嵌资源 → 回写 PE → 重新打包 zip → 用 NSIS 重新编译安装程序」，不涉及 electron-builder 与 wine。

## 0. 连接机器

instabox 实例：`ssh -p 2222 <token>@ssh.instabox.sh`

**注意**：国内网络下域名可能被代理接管（fake-ip，解析成 `198.18.x.x`），2222 端口不通。此时用真实 IP 直连：

```bash
dig +short ssh.instabox.sh @223.5.5.5   # 拿真实 IP（AWS）
ssh -p 2222 <token>@<真实IP>
```

环境要求：

| 项目 | 要求 | instabox 实测 |
| --- | --- | --- |
| 系统 | Linux x86_64 | Debian 13 (trixie) |
| Node.js | ≥ 18 | v22.23.5 |
| 7-Zip | `7zz` 26.x，需自行下载（见 1.3） | 26.04 Linux x64 |
| makensis（NSIS） | 生成 `setup.exe` 安装程序需要；`apt-get install nsis` | 3.11-1（`/usr/bin/makensis`） |
| 其他 | bash、tar、curl、git | 已预装 |
| 磁盘 | ≥ 1.5G 可用 | 16G 可用 |
| wine | **不需要** | — |

## 1. 准备源码与输入

### 1.1 克隆仓库

```bash
git clone --depth 1 https://github.com/wsdbb72/opamp-enhance.git /data/home/opamp-win
```

仓库是公开的，容器内可直接访问 GitHub。

### 1.2 上传 `win/` 资产

`win/` 在 `.gitignore` 中（官方安装包 37MB、node 工具链不入库），需从本机上传；图标 PNG（`win/ico/icon_{16,32,48,64,128,256}.png`）已用 `git add -f` 纳入版本库，`git clone` 即可得到，**不要用 `sips` 重新生成覆盖**（macOS 与 Linux 上生成的 48/64 档 PNG 字节不同，会导致两机构建的 exe 哈希不一致）。在 **macOS 本机**的仓库根目录执行：

```bash
tar -czf /tmp/opamp-win-assets.tgz win/OpAmp_0.4.8_x64-setup.exe win/tools win/ico "win/宇宙音乐.ico"
scp -P 2222 /tmp/opamp-win-assets.tgz <token>@<真实IP>:/data/home/opamp-win-assets.tgz
```

在 **云机**上解包到仓库根：

```bash
tar -xzf /data/home/opamp-win-assets.tgz -C /data/home/opamp-win
rm -f /data/home/opamp-win-assets.tgz
ls /data/home/opamp-win/win   # ico  OpAmp_0.4.8_x64-setup.exe  tools  宇宙音乐.ico
```

`win/tools` 内含 `png-to-ico` 与 `resedit-cli`（纯 JS，跨平台）；`win/ico` 下 6 档 PNG 以仓库内版本为准（`git status` 应显示无改动），`build-win.sh` 仅在文件缺失时才会补生成。

### 1.3 下载 Linux 版 7-Zip

```bash
mkdir -p /data/home/7z && cd /data/home/7z
curl -fL -o 7z.tar.xz https://www.7-zip.org/a/7z2604-linux-x64.tar.xz
tar -xJf 7z.tar.xz && ./7zz i | head -1
# 7-Zip (z) 26.04 (x64) : Copyright (c) 1999-2026 Igor Pavlov : 2026-10-05
```

版本号以 <https://www.7-zip.org/download.html> 的 “Linux 64-bit x64” 链接为准；若该文件名 404，在下载页找 `a/7zNNNN-linux-x64.tar.xz` 替换版本号即可。

## 2. 构建

```bash
cd /data/home/opamp-win
sudo apt-get install -y nsis      # 仅首次，提供 /usr/bin/makensis
SEVENZ=/data/home/7z/7zz bash scripts/build-win.sh
```

成功时最后几行：

```text
Built: /data/home/opamp-win/dist/宇宙音乐-0.4.8-windows-x64.zip
==> Compiling NSIS installer with /usr/bin/makensis (v3.11)
Built: /data/home/opamp-win/dist/宇宙音乐-0.4.8-windows-x64-setup.exe
```

脚本步骤：

1. `7zz x` 解开官方 NSIS 安装包到 `win/extracted/`
2. `extract-assets-pe.cjs` 从 `opamp.exe` 的 PE 资源表提取 Brotli 压缩的前端资源到 `win/build/`
3. `build-localized.cjs` 应用简体中文翻译（依赖 `src/`、`translations/`、`vendor/`）
4. `patch-fullscreen.cjs` 应用新版全屏播放面板
5. `patch-brand.cjs` 替换前端可见的 OpAmp 文案为「宇宙音乐」（`OPAMP_BRAND=0` 可关闭）
6. `patch-assets.cjs` 以 Brotli quality 11 重新压缩并原位回写 PE 资源
7. `patch-identity.cjs` 以纯字节补丁把后端上报身份（设备信息 `appName`/`deviceName`、`x-plex-product` 头）改为「宇宙音乐」（只改 `.text`，resedit 之后保持不变）
8. `png-to-ico` 用 `win/ico/icon_{16,32,48,64,128,256}.png` 生成 `win/宇宙音乐.ico`，`resedit` 改写图标组、产品名、文件/产品版本 0.4.8.0
9. `7zz a -tzip -mx=9` 打包 `win/dist/宇宙音乐/` 为 `dist/宇宙音乐-0.4.8-windows-x64.zip`
10. 若存在 `makensis`（且未设 `OPAMP_SKIP_INSTALLER=1`），调用 `scripts/build-win-installer.sh`：把 `scripts/win-installer.nsi` 与 `win/宇宙音乐.ico` 复制到临时目录，`makensis -V2 -NOCD -DSTAGE=... -DICON=... -DOUTFILE=... -DVERSION=0.4.8 -DVERSION4=0.4.8.0` 编译，产出 `dist/宇宙音乐-0.4.8-windows-x64-setup.exe`

> 脚本同时支持 macOS 本地运行（7zz 放在 `/tmp/7zdir/7zz` 或用 `SEVENZ` 指定；图标 PNG 直接复用仓库内 `win/ico`）。macOS 上若装有 `makensis`（`brew install makensis`）同样会自动编译安装程序；本机因 `/usr/local/share/man/man8` 不可写未能安装，实际由云机编译。
>
> 安装程序也可在 `build-win.sh` 之后单独重编：`bash scripts/build-win-installer.sh`（`MAKENSIS=/path/to/makensis` 可指定编译器）。临时输出名固定为 `cosmos-installer-build.exe`，避免 NSIS 对 `setup.exe` 文件名发出 `9000: Insecure filename` 警告。

### 2.1 NSIS 安装程序模板（`scripts/win-installer.nsi`）

- Unicode 安装程序，`SetCompressor /SOLID lzma`（与官方安装包一致的固实 LZMA 压缩，约 39.2MB），`ManifestDPIAware true`，`RequestExecutionLevel user`（无需管理员权限）。
- 语言：简体中文 + English；界面与卸载程序图标取 `win/宇宙音乐.ico`。
- 安装目录 `$LOCALAPPDATA\Programs\宇宙音乐`，注册表卸载键 `HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\宇宙音乐`（含 `DisplayName`/`DisplayVersion`/`Publisher`/`DisplayIcon`/`InstallLocation`/`UninstallString`/`QuietUninstallString`/`EstimatedSize`）。
- 页面：欢迎 → 选择目录 → 安装 → 完成（可直接运行）；另含卸载确认页。
- 安装前 `nsExec::ExecToLog 'taskkill /F /IM "宇宙音乐.exe" /T'` 结束旧进程，清理旧 `models` 后写入 `宇宙音乐.exe`（由 `win/stage/opamp.exe` 改名）、`OpAmp Library.exe` 与 3 个 `models/*` 文件；创建开始菜单与桌面快捷方式。
- `.onInit` 检测 WebView2 运行时（`HKLM\SOFTWARE\WOW6432Node`、`HKCU\Software`、`HKLM\SOFTWARE` 下 `Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}` 的 `pv`），缺失时弹窗提示但不阻止安装。
- 卸载：结束进程、删除快捷方式与 `$INSTDIR`、删除卸载注册表键；**不删除** `%APPDATA%\com.itsnwa.opamp` 用户数据。
- 版本资源：`VIProductVersion 0.4.8.0`，`ProductName`/`FileDescription` 为「宇宙音乐」，`CompanyName` 为 `Cosmos Music`。

## 3. 验证

```bash
cd /data/home/opamp-win
unzip -p dist/宇宙音乐-0.4.8-windows-x64.zip "宇宙音乐/宇宙音乐.exe" | sha256sum
# → e7e9cae9cbfbedf2e98aebdf0f9d2cf5bd68cb86a3094080d4b220a4700f5bf0
shasum -a 256 dist/宇宙音乐-0.4.8-windows-x64.zip dist/宇宙音乐-0.4.8-windows-x64-setup.exe
# → b684514b011b042671fd3c8d895e311de8ae0acc72d09fcb2bf095023670fe1c  dist/宇宙音乐-0.4.8-windows-x64.zip
# → 6cbaec509467b4d5c74cd49e8dcd59d6fc5b13df7904339692cb92a1a5978a62  dist/宇宙音乐-0.4.8-windows-x64-setup.exe
```

包内 `宇宙音乐.exe` 的哈希与 macOS 本机构建、以及 Release `v0.4.8-5` 附件中的 `宇宙音乐.exe` 完全一致（`e7e9cae9…`）。2026-12-27 之前本机与云机曾因 `icon_48.png` 来源不同分别得到 `178c8717…` 与 `e7e9cae9…`，现已统一图标输入并入库，不再有差异。7zz 以固定顺序与时间戳打包时 zip 容器哈希也稳定（`b684514b…`）；若条目时间戳变化导致 zip 哈希不同，比对包内文件即可。

- 7-Zip 生成的 ZIP 条目带 UTF-8 标志位（`flag_bits=0x0800`），Windows 资源管理器解压中文目录名不乱码（macOS `ditto` 生成的旧包缺该标志位）。
- 安装程序核验（云机，用 7zz 解出 NSIS 安装包内的文件后比对）：
  ```bash
  rm -rf /tmp/inst-x && /data/home/7z/7zz x -y -o/tmp/inst-x dist/宇宙音乐-0.4.8-windows-x64-setup.exe >/dev/null
  find /tmp/inst-x -name '*.exe' -exec sha256sum {} +
  ```
  实测安装程序内嵌的 `宇宙音乐.exe` 哈希同为 `e7e9cae9…`，`OpAmp Library.exe` 与 `models/` 齐全。
- 本机只验证到二进制一致；Windows 上的实际运行（含安装/卸载流程）仍需在 Windows 机器确认。

## 4. 磁盘占用

全流程峰值约 500MB，无需像 Electron 项目那样清理缓存：

| 目录 | 大小 |
| --- | --- |
| `win/extracted`（解包官方安装包） | 111M |
| `win/stage`（回写资源后的 exe 与模型） | 169M |
| `win/build`（提取出的前端资源） | 18M |
| `win/dist` + `dist/*.zip` | 111M + 47M |
| `win/tools` + `7z` | 11M + 7M |

## 5. 取回产物

在 **本机** 执行（本机 ↔ 云机 ssh/scp 实测仅 ~5KB/s，48MB 的 zip 需要十几分钟）：

```bash
scp -P 2222 <token>@<真实IP>:/data/home/opamp-win/dist/宇宙音乐-0.4.8-windows-x64.zip ./dist/
scp -P 2222 <token>@<真实IP>:/data/home/opamp-win/dist/宇宙音乐-0.4.8-windows-x64-setup.exe ./dist/
```

若云机已把附件直传到 GitHub Release，则改为在本机从 Release 下载（同样慢，建议后台执行）：

```bash
gh release download v0.4.8-5 -p 'CosmosMusic-0.4.8-windows-x64*' -D /tmp/rel-out --clobber
```

## 6. 发布到 GitHub Release

`gh` CLI 上传中文文件名会把文件名吞成 `-0.4.8-…`，所以先改成 ASCII 名再上传：

```bash
cp dist/宇宙音乐-0.4.8-windows-x64.zip /tmp/CosmosMusic-0.4.8-windows-x64.zip
cp dist/宇宙音乐-0.4.8-windows-x64-setup.exe /tmp/CosmosMusic-0.4.8-windows-x64-setup.exe
gh release upload v0.4.8-5 /tmp/CosmosMusic-0.4.8-windows-x64.zip /tmp/CosmosMusic-0.4.8-windows-x64-setup.exe --repo wsdbb72/opamp-enhance --clobber
```

替换已存在的附件时，若 `gh` 上传因本机网络过慢不可用，可在云机直接用 GitHub API（token 由 `gh auth token` 提供）：

```bash
REL_ID=$(curl -s -H "Authorization: Bearer $TOKEN" https://api.github.com/repos/wsdbb72/opamp-enhance/releases/tags/v0.4.8-5 | jq .id)
# 删除旧附件：DELETE https://api.github.com/repos/wsdbb72/opamp-enhance/releases/assets/<asset_id>  → 204
# 上传新附件：POST https://uploads.github.com/repos/wsdbb72/opamp-enhance/releases/$REL_ID/assets?name=CosmosMusic-0.4.8-windows-x64-setup.exe
#            -H "Content-Type: application/octet-stream" --data-binary @dist/宇宙音乐-0.4.8-windows-x64-setup.exe → 201（返回 digest: sha256:...）
```

同时更新 Release 说明里的下载表与 SHA-256（`gh release edit v0.4.8-5 --notes-file <file>`）。

## 7. 收尾清理（instabox 是共享/临时盘）

```bash
rm -rf /data/home/opamp-win /data/home/7z
```

## 附：常见问题

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| `ssh: connect to host ... port 2222: Operation timed out` | 域名被 fake-ip 代理接管，非标准端口不通 | 用真实 IP 直连（第 0 节） |
| `export: '7ZZ=...': not a valid identifier` | bash 变量名不能以数字开头 | 环境变量名用 `SEVENZ`（`SEVENZ=/data/home/7z/7zz bash scripts/build-win.sh`） |
| `找不到 7zz（设 SEVENZ 环境变量或安装 7-Zip）` | 未下载 7zz 或未传 `SEVENZ` | 第 1.3 节；或把 `7zz` 放到 `win/tools/7zz` |
| `Cannot find module '.../src/expand-v4.cjs'` | 只上传了部分目录而非 git clone | 用 `git clone` 拉全仓库（`src/`、`vendor/`、`translations/`、`config/`、`brand/` 都需要） |
| `缺少 win/ico/icon_48.png` | Linux 无 `sips`，依赖预置 PNG | 从本机上传 `win/ico`（第 1.2 节已包含）；仓库已跟踪这 6 个 PNG，`git clone` 即得 |
| `找不到 makensis` 或 `brew install nsis` 报 `/usr/local/share/man/man8` 不可写 | 未装 NSIS，或本机 Homebrew 目录权限不足 | 云机 `sudo apt-get install -y nsis` 编译安装程序；本机只打 zip 可设 `OPAMP_SKIP_INSTALLER=1` |
| `9000: Insecure filename "setup.exe"` | NSIS 对名为 `setup.exe` 的旧版兼容垫片警告 | 临时输出名用 `cosmos-installer-build.exe`，编译后再 `mv` 为 `…-setup.exe`（脚本已处理） |
| 安装程序体积 50MB+（Deflate） | 未启用固实 LZMA | `win-installer.nsi` 中 `SetCompressor /SOLID lzma`，体积约 39.2MB |
| `resedit: not found` / `Cannot find module 'png-to-ico'` | `win/tools` 未上传或未安装依赖 | 上传 `win/tools`（含 `node_modules`）；或在 `win/tools` 下 `npm install` |
| `unzip -l` 中文乱码 | 终端解码显示问题 | 用 `python3 -c "import zipfile;print(zipfile.ZipFile('x.zip').namelist())"` 查看，条目实际为 UTF-8 |
| `ENOSPC` | 同一容器里跑过其它 Electron 构建 | `df -h /data`，清掉无关目录；本项目仅需 ~1.5G |
