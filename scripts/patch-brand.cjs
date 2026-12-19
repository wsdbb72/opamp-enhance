#!/usr/bin/env node
'use strict';

// 宇宙音乐品牌化：把前端资源里用户可见的 "OpAmp" 替换为品牌名。
//
// 刻意保留（协议/工程标识，替换会破坏功能或远端识别）：
//   - 资源导入路径 ./OpAmpAnimation-*.js / "assets/OpAmp*（跟着 "-" 的都是文件名）
//   - User-Agent `OpAmp/${version} ( https://opamp.app )`
//   - Plex 协议身份：X-Plex-Product、appName: / deviceName:（注册到 plex.tv 的名字）
//   - 产品名 "OpAmp Server" / "OpAmp Player" / "OpAmp Headless"（远端识别用）
//   - console 前缀 [OpAmp]
//   - 赋值/三元表达式中的 `OpAmp`（zh=`OpAmp`、e?.app?`OpAmp`:…，用于匹配远端播放器）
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
    if (prev.endsWith('?') && next.startsWith('`')) protect = protect || 'ternary';
    if (/(appName|deviceName):`$/.test(prev) && next.startsWith('`')) protect = protect || 'plex-identity';
    if (/X-Plex-Product":`$/.test(prev) && next.startsWith('`')) protect = protect || 'plex-product';
    if (/^ (Server|Player|Headless)/.test(after)) protect = protect || 'product-name';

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
