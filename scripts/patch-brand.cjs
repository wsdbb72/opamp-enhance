#!/usr/bin/env node
'use strict';

// 宇宙音乐品牌化：把前端资源里用户可见的 "OpAmp" 替换为品牌名。
//
// 刻意保留（协议/工程标识，替换会破坏功能或远端识别）：
//   - 资源导入路径 ./OpAmpAnimation-*.js / "assets/OpAmp*（跟着 "-" 的都是文件名）
//   - User-Agent `OpAmp/${version} ( https://opamp.app )`
//   - 产品名 "OpAmp Server" / "OpAmp Player" / "OpAmp Headless"（远端识别用）
//   - console 前缀 [OpAmp]
//   - 机器名（deviceName）：pf 回退对象里的 `deviceName:"OpAmp"`。运行时它由后端
//     get_device_info 返回主机名，这里只保护前端兜底值，不让品牌名污染设备名
//   - 局域网发现/播放器描述里声明的 product 常量 `var zh="OpAmp"`：对端用
//     [zh, "OpAmp Player"] 白名单识别播放器，改了会与官方/其他设备互相认不出
//
// 一并品牌化的只有「客户端名」：pf 回退对象的 appName、第二处 X-Plex-Product 字面量。
// 后端 get_device_info 的 appName 与 x-plex-product 头由 scripts/patch-identity.cjs
// 同步改为品牌名，前后端上报的客户端名保持一致；机器名（deviceName / X-Plex-Device-Name）
// 保持系统主机名不变。
//
// 用法: node scripts/patch-brand.cjs <build dir> [品牌名]

const fs = require('fs');
const path = require('path');

const buildDir = process.argv[2] || path.resolve(__dirname, '..', 'build');
const BRAND = process.argv[3] || '宇宙音乐';
const TOKEN = 'OpAmp';

const localizedDir = path.join(buildDir, 'localized');
if (!fs.existsSync(localizedDir)) {
  console.error(`Missing ${localizedDir}; run build-localized first`);
  process.exit(2);
}

const files = fs.readdirSync(localizedDir).filter(f => /\.(js|html|css)$/.test(f));
let totalReplaced = 0;
const kept = [];

for (const file of files) {
  const p = path.join(localizedDir, file);
  const src = fs.readFileSync(p, 'utf8');
  if (!src.includes(TOKEN)) continue;

  let out = '';
  let last = 0;
  let replacedInFile = 0;
  const re = /OpAmp/g;
  let m;
  while ((m = re.exec(src)) !== null) {
    const prev = src.slice(Math.max(0, m.index - 60), m.index);
    const rest = src.slice(m.index);
    const next = rest.slice(0, 40);

    const after = rest.slice(TOKEN.length); // token 之后的内容
    let protect = null;
    if (/[-/]$/.test(next.slice(0, 1))) protect = 'asset-path/UA';            // OpAmp-xxx / OpAmp/${v}
    // 资源文件名（如 OpAmpAnimation-xxxx.js）：后缀跟 -hash.(js|css|html) 的都是文件名
    if (/^Animation|^Widget|^[A-Za-z0-9_-]+-[A-Za-z0-9_-]{8}\.(?:js|css|html)\b/.test(after))
      protect = protect || 'asset-filename';
    if (prev.endsWith('[') && next.startsWith(']')) protect = protect || 'console-tag';
    if (prev.endsWith('=') && next.startsWith('`')) protect = protect || 'assignment';
    if (/^ (Server|Player|Headless)/.test(after)) protect = protect || 'product-name';
    if (prev.endsWith('deviceName:`')) protect = protect || 'device-name'; // pf.deviceName 回退值
    if (prev.endsWith('zh=`')) protect = protect || 'player-product'; // var zh=`OpAmp` 发现协议常量

    if (protect) {
      kept.push(`${file}: …${prev.slice(-28)}[OpAmp]${next.slice(0, 12)}…  (${protect})`);
      continue;
    }
    out += src.slice(last, m.index) + BRAND;
    last = m.index + TOKEN.length;
    replacedInFile++;
  }
  out += src.slice(last);
  if (replacedInFile > 0) {
    fs.writeFileSync(p, out);
    totalReplaced += replacedInFile;
    console.log(`  ${file}: ${replacedInFile} replaced`);
  }
}

console.log(`Brand "${BRAND}": replaced ${totalReplaced} visible occurrences`);
if (kept.length) {
  console.log(`Kept ${kept.length} protected occurrences:`);
  for (const line of kept) console.log('  ' + line);
}
