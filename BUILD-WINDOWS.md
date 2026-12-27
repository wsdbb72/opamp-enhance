# 在 Linux 云机（instabox）上构建 Windows 版

宇宙音乐（opamp-enhance）的 Windows 便携 zip 可在任意 Linux x86_64 机器上构建，无需 Windows 真机，也不需要 wine。本文以 instabox Debian 13 云机为例，全部命令已实测通过（2026-12-21，产出 v0.4.8-4，包内 `宇宙音乐.exe` 与 macOS 构建逐字节一致）。

> 与 smanga-macos 的 `BUILD-WINDOWS.md` 的区别：本项目是 Tauri 应用，产物只有便携 zip，流水线是「解 NSIS 官方安装包 → 改内嵌资源 → 回写 PE → 重新打包」，不涉及 electron-builder 与 wine。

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

`win/` 在 `.gitignore` 中（官方安装包 37MB、node 工具链、图标 PNG 不入库），需从本机上传。在 **macOS 本机**的仓库根目录执行：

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

`win/tools` 内含 `png-to-ico` 与 `resedit-cli`（纯 JS，跨平台）；`win/ico` 是 macOS 上由 iconset 生成的 16/32/48/64/128/256 六档 PNG，Linux 上直接复用。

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
SEVENZ=/data/home/7z/7zz bash scripts/build-win.sh
```

成功时最后一行：`Built: /data/home/opamp-win/dist/宇宙音乐-0.4.8-windows-x64.zip`。

脚本步骤：

1. `7zz x` 解开官方 NSIS 安装包到 `win/extracted/`
2. `extract-assets-pe.cjs` 从 `opamp.exe` 的 PE 资源表提取 Brotli 压缩的前端资源到 `win/build/`
3. `build-localized.cjs` 应用简体中文翻译（依赖 `src/`、`translations/`、`vendor/`）
4. `patch-fullscreen.cjs` 应用新版全屏播放面板
5. `patch-brand.cjs` 替换前端可见的 OpAmp 文案为「宇宙音乐」（`OPAMP_BRAND=0` 可关闭）
6. `patch-assets.cjs` 以 Brotli quality 11 重新压缩并原位回写 PE 资源
7. `patch-identity.cjs` 以纯字节补丁把后端上报身份（设备信息 `appName`/`deviceName`、`x-plex-product` 头）改为「宇宙音乐」（只改 `.text`，resedit 之后保持不变）
8. `png-to-ico` 生成 `win/宇宙音乐.ico`，`resedit` 改写图标组、产品名、文件/产品版本 0.4.8.0
9. 7zz 打包 `win/dist/宇宙音乐/` 为 `dist/宇宙音乐-0.4.8-windows-x64.zip`

> 脚本同时支持 macOS 本地运行（用 `sips` 生成图标 PNG、`ditto` 打包；7zz 放在 `/tmp/7zdir/7zz` 或用 `SEVENZ` 指定）。

## 3. 验证

```bash
cd /data/home/opamp-win
unzip -p dist/宇宙音乐-0.4.8-windows-x64.zip "宇宙音乐/宇宙音乐.exe" | sha256sum
# → 178c871769b32b2bc69e62680453b482a0652363e79c867e437b05341296173e
```

该哈希与 macOS 本机构建、以及 Release `v0.4.8-5` 附件中的 `宇宙音乐.exe` 一致。云机 Linux 构建因图标 PNG 来源不同（复用云机已有的 `win/ico`，而 macOS 本机构建用 `sips` 从 iconset 重新生成）会得到 `e7e9cae9cbfbedf2e98aebdf0f9d2cf5bd68cb86a3094080d4b220a4700f5bf0`；两者均已静态核验 7 个调用点、空洞包装函数、`x-plex-product` 头指针与长度的补丁字节。

- ZIP 容器本身的哈希每次可能不同（条目时间戳），比对包内文件即可。
- 7-Zip 生成的 ZIP 条目带 UTF-8 标志位（`flag_bits=0x0800`），Windows 资源管理器解压中文目录名不乱码（macOS `ditto` 生成的旧包缺该标志位）。
- 本机只验证到二进制一致；Windows 上的实际运行仍需在 Windows 机器确认。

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

在 **本机** 执行：

```bash
scp -P 2222 <token>@<真实IP>:/data/home/opamp-win/dist/宇宙音乐-0.4.8-windows-x64.zip ./dist/
```

## 6. 发布到 GitHub Release

`gh` CLI 上传中文文件名会把文件名吞成 `-0.4.8-…`，所以先改成 ASCII 名再上传：

```bash
cp dist/宇宙音乐-0.4.8-windows-x64.zip /tmp/CosmosMusic-0.4.8-windows-x64.zip
gh release upload v0.4.8-4 /tmp/CosmosMusic-0.4.8-windows-x64.zip --repo wsdbb72/opamp-enhance --clobber
```

同时更新 Release 说明里的 SHA-256（对 zip 取 `shasum -a 256`）。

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
| `缺少 win/ico/icon_48.png` | Linux 无 `sips`，依赖预置 PNG | 从本机上传 `win/ico`（第 1.2 节已包含） |
| `resedit: not found` / `Cannot find module 'png-to-ico'` | `win/tools` 未上传或未安装依赖 | 上传 `win/tools`（含 `node_modules`）；或在 `win/tools` 下 `npm install` |
| `unzip -l` 中文乱码 | 终端解码显示问题 | 用 `python3 -c "import zipfile;print(zipfile.ZipFile('x.zip').namelist())"` 查看，条目实际为 UTF-8 |
| `ENOSPC` | 同一容器里跑过其它 Electron 构建 | `df -h /data`，清掉无关目录；本项目仅需 ~1.5G |
