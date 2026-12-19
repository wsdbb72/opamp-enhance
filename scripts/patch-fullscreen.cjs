#!/usr/bin/env node
'use strict';

/**
 * 新版全屏播放面板补丁。
 *
 * 在 build/localized 阶段产物上追加：
 *   1. 开关状态存储（localStorage 持久化，跨组件订阅）
 *   2. 全屏面板 JSX 改造为「上：封面 + 歌曲信息/进度/控制；下：独立歌词区」
 *   3. 外观设置面板中的开关行
 *   4. 底部播放栏右键菜单中的「全屏展示」入口
 *   5. 取自封面的全局「液态玻璃」背景层（挂载在 document.body 最底层）
 *   6. 配套样式（追加到 start-*.css 末尾）
 *
 * 开关关闭时渲染原版全屏面板，因此可随时一键切回。
 */

const fs = require('fs');
const path = require('path');
const cp = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const buildDir = process.argv[2] || path.join(ROOT, 'build');
const localizedDir = path.join(buildDir, 'localized');
const checkDir = path.join(buildDir, 'syntax-check');

// 入口打包文件名带内容哈希，随版本变化，因此从资源清单里按前缀识别，
// 而不是写死某个版本的哈希。
const manifest = JSON.parse(
  fs.readFileSync(path.join(buildDir, 'asset-rows.json'), 'utf8')
);
function findAsset(prefix, ext) {
  const row = manifest.find((r) => r.name.startsWith(`/assets/${prefix}-`) && r.name.endsWith(ext));
  if (!row) throw new Error(`资源清单中找不到 ${prefix}-*${ext}`);
  return path.basename(row.name);
}
const JS_NAME = findAsset('start', '.js');
const CSS_NAME = findAsset('start', '.css');

// 压缩后的符号名每个版本都不同；这里按版本给出映射，注入代码只引用这些键。
// 判定依据：0.4.8 起全屏面板组件改名为 TEe，且不再有 fze。
const SYMBOLS_047 = {
  panelFn: 'fze',
  panelCss: 'lG',
  clsx: 'B',
  icon: 'R',
  rating: 'bB',
  titleText: 'yW',
  artImage: 'NI',
  thumbUrl: 'Gb',
  lyrics: 'hW',
  credits: 'cG',
  queueActive: 'iG',
  upNext: 'ne',
  progress: 'jRe',
  badge: 'UB',
  formatInfo: 'df',
  panelStore: 'QB',
  playerStore: 'X',
  settingsSection: 'xt',
  settingRow: 'z',
  switchControl: 'm9',
  tooltipCss: 'DB',
  lyricsCss: 'eW',
  // 面板组件内部的局部变量
  artistNames: 'ee',
  artistNode: 'P',
  settingsAnchor: 'se&&(0,U.jsx)(nZe,{})',
  menuAnchor: 'onClick:T},...uV(_e,ve)]',
  lyricsLinesAnchor: 'ref:d,className:eW.lines,children:[',
};
const SYMBOLS_048 = {
  panelFn: 'TEe',
  panelCss: 'jR',
  clsx: 'V',
  icon: 'z',
  rating: 'HN',
  titleText: 'VL',
  artImage: 'fA',
  thumbUrl: 'Rh',
  lyrics: 'LL',
  credits: 'AR',
  queueActive: 'ER',
  upNext: 'te',
  progress: 'WTe',
  badge: 'fP',
  formatInfo: 'hl',
  panelStore: 'xP',
  playerStore: 'Y',
  settingsSection: 'Bt',
  settingRow: 'B',
  switchControl: 'n4',
  tooltipCss: 'YN',
  lyricsCss: 'SL',
  artistNames: 'I',
  artistNode: 'F',
  settingsAnchor: 'De&&(0,U.jsx)(qIe,{})',
  menuAnchor: 'onClick:T},...NP(_e,ve)]',
  lyricsLinesAnchor: 'ref:d,className:SL.lines,children:[',
};

const CSS_MARK = '/* opamp-enhance: fullscreen panel v2 */';
const JS_MARK = '/*opamp-enhance:fullscreen-v2*/';

const jsPath = path.join(localizedDir, JS_NAME);
const cssPath = path.join(localizedDir, CSS_NAME);
for (const file of [jsPath, cssPath]) {
  if (!fs.existsSync(file)) {
    throw new Error(`Missing localized asset: ${file}（请先运行 extract-assets.cjs 与 build-localized.cjs）`);
  }
}

const rawJs = fs.readFileSync(jsPath, 'utf8');
const S = rawJs.includes(`function ${SYMBOLS_048.panelFn}(){`) ? SYMBOLS_048 : SYMBOLS_047;
if (!rawJs.includes(`function ${S.panelFn}(){`)) {
  throw new Error(`未找到全屏面板组件（尝试过 ${SYMBOLS_047.panelFn} / ${SYMBOLS_048.panelFn}），该版本需要重新适配`);
}
console.log(`  识别到 OpAmp 构建符号表：${S === SYMBOLS_048 ? '0.4.8+' : '0.4.7'}（面板组件 ${S.panelFn}）`);

/** 从 openIndex 处的 `[` 开始扫描，返回配对 `]` 之后的下标。 */
function matchBracket(source, openIndex) {
  if (source[openIndex] !== '[') throw new Error('matchBracket: 起始字符不是 [');
  let depth = 0;
  for (let i = openIndex; i < source.length; i++) {
    const ch = source[i];
    if (ch === '`') {
      i++;
      while (i < source.length && source[i] !== '`') {
        if (source[i] === '\\') i++;
        i++;
      }
      continue;
    }
    if (ch === '"' || ch === "'") {
      const quote = ch;
      i++;
      while (i < source.length && source[i] !== quote) {
        if (source[i] === '\\') i++;
        i++;
      }
      continue;
    }
    if (ch === '[') depth++;
    else if (ch === ']') {
      depth--;
      if (depth === 0) return i + 1;
    }
  }
  throw new Error('matchBracket: 未找到配对的 ]');
}

function replaceOnce(source, needle, replacement, label) {
  const index = source.indexOf(needle);
  if (index < 0) throw new Error(`未找到锚点（${label}）：${needle}`);
  if (source.indexOf(needle, index + needle.length) >= 0) {
    throw new Error(`锚点不唯一（${label}）：${needle}`);
  }
  return source.slice(0, index) + replacement + source.slice(index + needle.length);
}

// ---------------------------------------------------------------------------
// JS 补丁
// ---------------------------------------------------------------------------

const STORE = `${JS_MARK}
var __opampFsKey=\`opamp-enhance-fullscreen\`;
function __opampFsGet(){try{return localStorage.getItem(__opampFsKey)!==\`0\`}catch{return!0}}
var __opampFsSubs=new Set;
function __opampFsSub(f){__opampFsSubs.add(f);return()=>{__opampFsSubs.delete(f)}}
function __opampFsSet(v){try{localStorage.setItem(__opampFsKey,v?\`1\`:\`0\`)}catch{}__opampFsSubs.forEach(f=>{try{f()}catch{}})}
function __opampFsFmt(f){if(!f)return null;try{let p=${S.formatInfo}(f,!1);return[p.name,p.detail].filter(Boolean).join(\` \`)}catch{return f}}
function __opampFsOpen(){try{__opampFsSet(!0);let e=${S.panelStore}.getState();e.open(),e.setFullscreen(!0)}catch(t){console.warn(\`[opamp-enhance] 无法进入全屏展示\`,t)}}
function __opampFsRow(){let[e,t]=(0,H.useState)(__opampFsGet);return(0,H.useEffect)(()=>__opampFsSub(()=>t(__opampFsGet())),[]),(0,U.jsx)(${S.settingsSection},{title:\`OpAmp 增强\`,children:(0,U.jsx)(${S.settingRow},{label:\`新版全屏播放界面\`,description:\`上半部分左侧为专辑封面，右侧为歌曲信息、进度条与播放控制；下半部分为独立歌词区。关闭后恢复原版全屏面板。\`,children:(0,U.jsx)(${S.switchControl},{checked:e,onChange:e=>__opampFsSet(e)})})})}
`;

// 全局「液态玻璃」背景层：取自当前播放曲目的封面，挂在 document.body 最底层，
// 通过双图层交叉淡入淡出实现换曲时的平滑过渡。
const GLASS = `
var __opampGlass={root:null,imgs:null,cur:0,src:void 0};
function __opampGlassUrl(e){if(!e)return null;try{return!e.serverId||!e.albumThumb?e.thumbUrl||null:${S.thumbUrl}(e.serverId,e.albumThumb,800,800)||e.thumbUrl||null}catch{return e.thumbUrl||null}}
function __opampGlassSync(e){let t=__opampGlass;if(!t.root)return;let n=__opampGlassUrl(e);if(n===t.src)return;t.src=n;let r=t.imgs[t.cur^1],i=t.imgs[t.cur];t.cur^=1;if(!n){r.removeAttribute(\`src\`),r.classList.remove(\`on\`),i.classList.remove(\`on\`);return}r.onload=()=>{r.classList.add(\`on\`),i.classList.remove(\`on\`)},r.onerror=()=>{r.classList.remove(\`on\`)},r.src=n}
function __opampGlassInit(){if(__opampGlass.root||typeof document==\`undefined\`||!document.body)return;let e=document.createElement(\`div\`);e.className=\`opamp-glass-root\`,e.setAttribute(\`aria-hidden\`,\`true\`);let t=document.createElement(\`img\`),n=document.createElement(\`img\`);t.className=n.className=\`opamp-glass-img\`,t.alt=n.alt=\`\`;let r=document.createElement(\`div\`);r.className=\`opamp-glass-tint\`,e.append(t,n,r),document.body.appendChild(e),__opampGlass.root=e,__opampGlass.imgs=[t,n];try{${S.playerStore}.subscribe((e,t)=>{let n=e.currentTrack,r=t.currentTrack;((n?.id??null)!==(r?.id??null)||(n?.albumThumb??null)!==(r?.albumThumb??null))&&__opampGlassSync(n)})}catch(t){console.warn(\`[opamp-enhance] 玻璃背景订阅失败\`,t)}try{__opampGlassSync(${S.playerStore}.getState().currentTrack)}catch{}}
typeof document<\`u\`&&(document.body?__opampGlassInit():document.addEventListener(\`DOMContentLoaded\`,__opampGlassInit));
`;

const HOOK = `let[__fsNew,__setFsNew]=(0,H.useState)(__opampFsGet);(0,H.useEffect)(()=>__opampFsSub(()=>__setFsNew(__opampFsGet())),[]);let[__fsCover,__setFsCover]=(0,H.useState)(!1),__fsPull=(0,H.useRef)(0),__fsOnWheel=e=>{if(__fsCover){if(e.deltaY>0){__fsPull.current+=e.deltaY;if(__fsPull.current>140){__fsPull.current=0,__setFsCover(!1)}}else __fsPull.current=0;return}let t=e.target,n=null;for(;t&&t!==e.currentTarget;t=t.parentElement){if(t.scrollHeight>t.clientHeight+1){n=t;break}}if(n&&n.scrollTop>0){__fsPull.current=0;return}if(e.deltaY<0){__fsPull.current-=e.deltaY;if(__fsPull.current>140){__fsPull.current=0,__setFsCover(!0)}}else __fsPull.current=0};`;

// 标题行右侧的喜欢/评分按钮，与原版实现保持一致。
const LIKE = `o&&!o.live&&d&&(u===\`like\`?(0,U.jsx)(\`button\`,{onClick:()=>{p||g.current?.play(\`bounce\`),m()},className:${S.clsx}(${S.panelCss}.likeButton,p&&${S.panelCss}.likeButtonActive),"aria-pressed":p,title:p?\`Unlike ( ⌘L )\`:\`Like ( ⌘L )\`,children:(0,U.jsx)(${S.icon},{ref:g,name:\`heart\`,size:20,axes:{fill:+!!p}})}):(0,U.jsx)(${S.rating},{rating:f,onRate:h,size:18,showEmpty:!0}))`;

const NOTES = `(0,U.jsxs)(\`div\`,{className:\`opamp-fs-notes\`,children:[(0,U.jsx)(${S.credits},{variant:\`fullscreen\`}),!o?.live&&(0,U.jsx)(${S.queueActive},{active:e,variant:\`fullscreen\`}),${S.upNext}]})`;

const LYRICS_AREA = `(0,U.jsx)(\`div\`,{className:\`opamp-fs-lyrics\`,children:y||v?(0,U.jsx)(${S.lyrics},{lyrics:_,variant:\`fullscreen\`,expanded:!0,footer:${NOTES}}):(0,U.jsxs)(\`div\`,{className:\`opamp-fs-empty\`,children:[(0,U.jsx)(\`span\`,{className:\`opamp-fs-emptyLabel\`,children:\`纯音乐\`}),${NOTES}]})})`;

const META = `(0,U.jsxs)(\`div\`,{className:\`opamp-fs-meta\`,children:[(0,U.jsxs)(\`div\`,{className:\`opamp-fs-titleRow\`,children:[(0,U.jsx)(${S.titleText},{className:\`opamp-fs-title\`,title:o?.title,children:o?.title},\`fs-title-\${o?.id}\`),${LIKE}]}),(0,U.jsx)(\`span\`,{className:\`opamp-fs-badge\`,children:(0,U.jsx)(${S.badge},{format:o?.format,popover:\`hover\`,placement:\`bottom\`,fallback:__opampFsFmt(o?.format)?(0,U.jsx)(\`span\`,{className:\`opamp-fs-fallback\`,children:__opampFsFmt(o?.format)}):null})}),(0,U.jsx)(\`span\`,{className:\`opamp-fs-artist\`,title:${S.artistNames},children:${S.artistNode}}),(0,U.jsx)(\`span\`,{className:\`opamp-fs-album\`,title:o?.album,children:o?.album})]})`;

const TOP_AREA = `(0,U.jsxs)(\`div\`,{className:\`opamp-fs-top\`,children:[N,(0,U.jsxs)(\`div\`,{className:\`opamp-fs-side\`,children:[${META},(0,U.jsx)(${S.progress},{})]})]})`;

// 在歌词区顶部继续向上滚动时切换到的「全屏封面」布局。
const COVER_AREA = `(0,U.jsxs)(\`div\`,{className:\`opamp-fs-cover\`,children:[N,(0,U.jsxs)(\`div\`,{className:\`opamp-fs-coverSide\`,children:[${META},(0,U.jsx)(${S.progress},{})]})]})`;

const NEW_CHILDREN = `__fsCover?${COVER_AREA}:(0,U.jsxs)(U.Fragment,{children:[${TOP_AREA},${LYRICS_AREA}]})`;

let js = rawJs;
if (js.includes(JS_MARK)) {
  console.log('  start JS 已包含全屏面板补丁，跳过');
} else {
  // 1) 注入状态存储与设置行组件（放在全屏面板组件之前）
  js = replaceOnce(js, `function ${S.panelFn}(){`, `${STORE}${GLASS}function ${S.panelFn}(){${HOOK}`, '全屏面板组件');

  // 2) 面板根节点追加新布局标记类
  js = replaceOnce(
    js,
    `${S.clsx}(${S.panelCss}.panel,${S.panelCss}.fullscreen)`,
    `${S.clsx}(${S.panelCss}.panel,${S.panelCss}.fullscreen,__fsNew?\`opamp-fs-panel\`:\`\`)`,
    '全屏面板根节点'
  );

  // 3) 用条件表达式包裹原有的两栏布局
  const anchor = `className:${S.panelCss}.fullscreenLayout,children:[`;
  const anchorIndex = js.indexOf(anchor);
  if (anchorIndex < 0) throw new Error(`未找到锚点（全屏布局）：${anchor}`);
  if (js.indexOf(anchor, anchorIndex + anchor.length) >= 0) {
    throw new Error(`锚点不唯一（全屏布局）：${anchor}`);
  }
  const openIndex = anchorIndex + anchor.length - 1;
  const closeIndex = matchBracket(js, openIndex);
  const originalChildren = js.slice(openIndex + 1, closeIndex - 1);
  const replacement =
    `className:${S.clsx}(${S.panelCss}.fullscreenLayout,__fsNew?\`opamp-fs\`:\`\`),` +
    'onWheel:__fsNew?__fsOnWheel:void 0,' +
    `children:__fsNew?[${NEW_CHILDREN}]:[${originalChildren}]`;
  js = js.slice(0, anchorIndex) + replacement + js.slice(closeIndex);

  // 4) 在外观设置面板末尾加入开关行
  js = replaceOnce(
    js,
    S.settingsAnchor,
    `(0,U.jsx)(__opampFsRow,{}),${S.settingsAnchor}`,
    '外观设置面板'
  );

  // 5) 让音质徽标的音频链路悬浮窗支持向下展开（默认行为保持向上）
  js = replaceOnce(
    js,
    `function ${S.badge}({format:e,popover:t,compact:n=!1,className:r})`,
    `function ${S.badge}({format:e,popover:t,compact:n=!1,className:r,placement:__fsPlace=\`top\`,fallback:__fsFallback})`,
    '音质徽标组件签名'
  );
  js = replaceOnce(
    js,
    '},[t,d]),!i)return null;',
    '},[t,d]),!i)return __fsFallback??null;',
    '音质徽标空值分支'
  );
  js = replaceOnce(
    js,
    'y=e=>({x:e.left+e.width/2,y:e.top})',
    'y=e=>({x:e.left+e.width/2,y:__fsPlace===`bottom`?e.bottom:e.top,placement:__fsPlace})',
    '音质徽标锚点'
  );
  for (const [name, variable] of [['投射链路悬浮窗', 's'], ['输出链路悬浮窗', 'o']]) {
    js = replaceOnce(
      js,
      `${variable}={left:e.x,top:e.y-8,transform:\`translateX(-50%) translateY(-100%)\`}`,
      `${variable}=e.placement===\`bottom\`?{left:e.x,top:e.y+10,transform:\`translateX(-50%)\`}:{left:e.x,top:e.y-8,transform:\`translateX(-50%) translateY(-100%)\`}`,
      name
    );
    js = replaceOnce(
      js,
      `className:${S.tooltipCss}.tooltip,style:${variable},`,
      `className:${S.clsx}(${S.tooltipCss}.tooltip,e.placement===\`bottom\`?\`opamp-fs-tip-down\`:\`\`),style:${variable},`,
      `${name} 根节点`
    );
  }

  // 6) 歌词组件支持在歌词末尾追加信息区（滚动到底部即可看到艺人/厂牌/专辑等信息）
  js = replaceOnce(
    js,
    `function ${S.lyrics}({lyrics:e,variant:t,expanded:n,className:r})`,
    `function ${S.lyrics}({lyrics:e,variant:t,expanded:n,className:r,footer:__fsFooter})`,
    '歌词组件签名'
  );
  {
    const linesAnchor = S.lyricsLinesAnchor;
    const linesIndex = js.indexOf(linesAnchor);
    if (linesIndex < 0) throw new Error(`未找到锚点（歌词行容器）：${linesAnchor}`);
    if (js.indexOf(linesAnchor, linesIndex + linesAnchor.length) >= 0) {
      throw new Error(`锚点不唯一（歌词行容器）：${linesAnchor}`);
    }
    const linesOpen = linesIndex + linesAnchor.length - 1;
    const linesClose = matchBracket(js, linesOpen);
    js = js.slice(0, linesClose - 1) + ',__fsFooter' + js.slice(linesClose - 1);
  }

  // 7) 底部播放栏右键菜单新增「全屏展示」入口（位于「正在播放」之后）
  js = replaceOnce(
    js,
    S.menuAnchor,
    `onClick:T},{id:\`fullscreen-display\`,label:"全屏展示",icon:(0,U.jsx)(${S.icon},{name:\`fullScreen\`,size:16}),onClick:__opampFsOpen},${S.menuAnchor.slice('onClick:T},'.length)}`,
    '播放栏右键菜单'
  );

  fs.writeFileSync(jsPath, js);
  fs.mkdirSync(checkDir, { recursive: true });
  const checkPath = path.join(checkDir, `${JS_NAME}.fullscreen.mjs`);
  fs.writeFileSync(checkPath, js);
  cp.execFileSync(process.execPath, ['--check', checkPath], { stdio: 'inherit' });
  console.log(`  ${JS_NAME}: 注入新版全屏面板 + 设置开关（语法检查通过）`);
}

// ---------------------------------------------------------------------------
// 主题补丁：强制使用深色外观
// ---------------------------------------------------------------------------

const THEMES_NAME = findAsset('themes', '.js');
const THEMES_MARK = '/*opamp-enhance:force-dark*/';
const themesPath = path.join(localizedDir, THEMES_NAME);
if (fs.existsSync(themesPath)) {
  let themes = fs.readFileSync(themesPath, 'utf8');
  if (themes.includes(THEMES_MARK)) {
    console.log(`  ${THEMES_NAME} 已包含深色外观补丁，跳过`);
  } else {
    // 主题变量统一由 light-dark(浅色值, 深色值) 生成；固定取深色分支，
    // 这样无论系统外观如何，液态玻璃背景下的文字与控件都保持深色配色。
    themes = replaceOnce(
      themes,
      'function G(e,t){let[n,r]=[W(e),W(t)];return n===r?n:`light-dark(${n}, ${r})`}',
      `${THEMES_MARK}function G(e,t){let[n,r]=[W(e),W(t)];return n===r?n:r}`,
      '主题颜色函数'
    );
    fs.writeFileSync(themesPath, themes);
    const checkPath = path.join(checkDir, `${THEMES_NAME}.dark.mjs`);
    fs.mkdirSync(checkDir, { recursive: true });
    fs.writeFileSync(checkPath, themes);
    cp.execFileSync(process.execPath, ['--check', checkPath], { stdio: 'inherit' });
    console.log(`  ${THEMES_NAME}: 强制深色外观（语法检查通过）`);
  }
}

// ---------------------------------------------------------------------------
// CSS 补丁
// ---------------------------------------------------------------------------

const CSS = `
${CSS_MARK}
/* ---------- 全局液态玻璃背景（取自当前封面） ---------- */
.opamp-glass-root{position:fixed;inset:0;z-index:-1;overflow:hidden;pointer-events:none;background:#0b0b0f}
.opamp-glass-img{position:absolute;inset:-14%;width:128%;height:128%;object-fit:cover;opacity:0;transform:scale(1.42);filter:blur(76px) saturate(1.85) brightness(.82);transition:opacity 1.25s cubic-bezier(.4,0,.2,1);will-change:opacity,transform}
.opamp-glass-img.on{opacity:1;animation:opamp-glass-drift 42s ease-in-out infinite}
.opamp-glass-tint{position:absolute;inset:0;background:
radial-gradient(120% 80% at 50% -10%,rgba(255,255,255,.13),rgba(255,255,255,0) 62%),
radial-gradient(110% 90% at 50% 110%,rgba(0,0,0,.62),rgba(0,0,0,.12) 58%),
linear-gradient(180deg,rgba(9,9,13,.34),rgba(9,9,13,.56))}
@keyframes opamp-glass-drift{0%{transform:scale(1.42) translate3d(0,0,0)}33%{transform:scale(1.52) translate3d(-1.6%,1.2%,0)}66%{transform:scale(1.46) translate3d(1.4%,-1.4%,0)}100%{transform:scale(1.42) translate3d(0,0,0)}}
/* 让整个 App 的容器变为半透明玻璃片，透出底层背景；并强制使用深色外观 */
html,body{background:transparent!important}
:root{
color-scheme:dark!important;
--lightningcss-light: !important;
--lightningcss-dark:initial !important;
--color-background:rgba(8,8,12,.20)!important;
--color-background-raised:rgba(255,255,255,.055)!important;
--color-chrome:rgba(14,14,19,.24)!important;
}
/* ---------- 新版全屏面板 ---------- */
.opamp-fs-panel{box-sizing:border-box;position:fixed;inset:0;width:100vw;height:100vh;max-width:100vw;max-height:100vh;overflow:hidden;background:linear-gradient(180deg,rgba(9,9,13,.30),rgba(9,9,13,.52));border:1px solid rgba(255,255,255,.08)}
.opamp-fs-panel .opamp-fs{display:flex;flex-direction:column;gap:0;min-height:0;padding:0 clamp(28px,5vw,64px) clamp(18px,3vh,34px);position:relative;z-index:1}
.opamp-fs-panel .opamp-fs-top{display:flex;align-items:flex-start;gap:clamp(28px,3.8vw,52px);padding:clamp(6px,1.2vh,14px) 0 clamp(20px,3vh,32px);border-bottom:1px solid rgba(255,255,255,.08);flex:0 0 auto;animation:opamp-fs-sink .52s cubic-bezier(.22,1,.36,1) both}
.opamp-fs-panel .opamp-fs-top ._artContainer_1yr34_192{width:clamp(170px,27vh,310px);flex:0 0 auto;padding:0;filter:drop-shadow(0 18px 34px rgba(0,0,0,.45))}
.opamp-fs-panel .opamp-fs-top ._art_1yr34_192{border-radius:14px;display:block;width:100%;height:auto;aspect-ratio:1}
.opamp-fs-panel .opamp-fs-side{flex:1 1 auto;min-width:0;display:flex;flex-direction:column;gap:clamp(22px,3vh,34px);padding-top:clamp(20px,3.4vh,38px)}
.opamp-fs-panel .opamp-fs-meta{display:flex;flex-direction:column;gap:7px;min-width:0}
.opamp-fs-panel .opamp-fs-titleRow{display:flex;align-items:center;gap:12px;min-width:0}
.opamp-fs-panel .opamp-fs-title{font-size:clamp(22px,3.2vh,30px);font-weight:650;line-height:1.25;color:#fff;letter-spacing:-.01em}
.opamp-fs-panel .opamp-fs-badge{display:flex;flex:0 0 auto;align-items:center;min-height:24px;margin:1px 0 3px}
.opamp-fs-panel .opamp-fs-badge>*{transform:scale(1.2);transform-origin:left center}
.opamp-fs-panel .opamp-fs-fallback{display:inline-flex;align-items:center;height:20px;padding:0 9px;border:1px solid rgba(255,255,255,.2);border-radius:999px;font-size:11px;font-weight:500;letter-spacing:.02em;color:#9b9ba3;white-space:nowrap}
.opamp-fs-panel .opamp-fs-artist{font-size:clamp(14px,2vh,17px);line-height:1.35;color:#9b9ba3}
.opamp-fs-panel .opamp-fs-album{font-size:clamp(14px,2vh,17px);line-height:1.35;color:#7c7c85}
.opamp-fs-panel .opamp-fs ._likeButton_1yr34_442{color:#8d8d96}
.opamp-fs-panel .opamp-fs ._container_po7fe_1{margin-top:0;gap:clamp(18px,2.4vh,26px)}
.opamp-fs-panel .opamp-fs ._progressBar_po7fe_43{height:3px;background:rgba(255,255,255,.16);transition:height .22s cubic-bezier(.22,1,.36,1),background .22s ease}
.opamp-fs-panel .opamp-fs ._progressBar_po7fe_43:hover{height:5px;background:rgba(255,255,255,.24)}
.opamp-fs-panel .opamp-fs ._progressFill_po7fe_60{background:#fff}
.opamp-fs-panel .opamp-fs ._progressFill_po7fe_60::after{content:"";position:absolute;right:-5px;top:50%;width:10px;height:10px;border-radius:50%;background:#fff;transform:translateY(-50%)}
.opamp-fs-panel .opamp-fs ._progressCenter_po7fe_37{display:none}
.opamp-fs-panel .opamp-fs ._progressTimeEnd_po7fe_32{grid-column:3}
.opamp-fs-panel .opamp-fs ._progressTime_po7fe_16{font-size:12px;color:#7c7c85}
.opamp-fs-panel .opamp-fs ._controlButtons_po7fe_75{justify-content:center;gap:clamp(18px,2.2vw,30px);margin:0}
.opamp-fs-panel .opamp-fs ._controlButton_po7fe_75{color:#e9e9ee;padding:6px;transition:transform .2s cubic-bezier(.22,1,.36,1),color .2s ease}
.opamp-fs-panel .opamp-fs ._controlButton_po7fe_75:hover{transform:scale(1.08);color:#fff}
.opamp-fs-panel .opamp-fs ._controlButton_po7fe_75:active{transform:scale(.94)}
.opamp-fs-panel .opamp-fs ._controlButtonMuted_po7fe_104{color:#8d8d96;--icon-fade:.7}
.opamp-fs-panel .opamp-fs-lyrics{flex:1 1 auto;min-height:0;display:flex;padding-top:clamp(12px,2vh,22px);animation:opamp-fs-sink .6s cubic-bezier(.22,1,.36,1) both}
.opamp-fs-panel .opamp-fs-lyrics ._lyrics_1nbjz_4{flex:1 1 auto;min-height:0;width:100%}
.opamp-fs-panel .opamp-fs-lyrics ._header_1nbjz_10{display:none}
.opamp-fs-panel .opamp-fs-lyrics ._container_1nbjz_30{flex:1 1 auto;min-height:0;overflow-y:auto;padding-right:8px;-webkit-mask-image:linear-gradient(#0000 0,#000 28px calc(100% - 28px),#0000 100%);mask-image:linear-gradient(#0000 0,#000 28px calc(100% - 28px),#0000 100%)}
.opamp-fs-panel .opamp-fs-lyrics ._lines_1nbjz_43{gap:6px;padding:6px 0 clamp(24px,6vh,64px)}
.opamp-fs-panel .opamp-fs-lyrics ._line_1nbjz_43{font-size:clamp(16px,2.3vh,20px);font-weight:600;line-height:1.45;min-height:1.45em;color:#8a8a93;transition:color .42s cubic-bezier(.4,0,.2,1),opacity .42s ease}
.opamp-fs-panel .opamp-fs-lyrics ._line_1nbjz_43._active_1nbjz_65{color:#fff}
.opamp-fs-panel .opamp-fs-lyrics ._line_1nbjz_43._past_1nbjz_71{color:#6e6e77}
.opamp-fs-panel .opamp-fs-lyrics ._empty_1nbjz_102{color:#7c7c85}
.opamp-fs-panel .opamp-fs-empty{flex:1 1 auto;min-height:0;display:flex;flex-direction:column;gap:clamp(18px,2.8vh,30px);padding-top:clamp(18px,3vh,32px)}
.opamp-fs-panel .opamp-fs-emptyLabel{flex:0 0 auto;align-self:center;font-size:clamp(17px,2.4vh,21px);font-weight:600;letter-spacing:.14em;color:#8a8a93;padding:clamp(16px,2.6vh,28px) 0}
.opamp-fs-panel .opamp-fs-notes{display:flex;flex-direction:column;gap:clamp(18px,2.8vh,30px);padding-right:8px}
.opamp-fs-panel .opamp-fs-notes ._upNextSection_1yr34_257{margin-top:0}
.opamp-fs-panel .opamp-fs-lyrics .opamp-fs-notes{order:99;margin-top:clamp(28px,4.5vh,52px)}
.opamp-fs-panel .opamp-fs-empty .opamp-fs-notes{flex:1 1 auto;min-height:0;overflow-y:auto;scrollbar-width:none;-ms-overflow-style:none}
.opamp-fs-panel .opamp-fs-empty .opamp-fs-notes::-webkit-scrollbar{display:none}
/* ---------- 全屏封面模式 ---------- */
.opamp-fs-panel .opamp-fs-cover{flex:1 1 auto;min-height:0;display:flex;flex-direction:column;align-items:center;justify-content:flex-start;gap:clamp(14px,2.2vh,26px);padding:clamp(40px,8.4vh,200px) 0 clamp(40px,4.5vh,90px);animation:opamp-fs-rise .58s cubic-bezier(.22,1,.36,1) both}
.opamp-fs-panel .opamp-fs-cover ._artContainer_1yr34_192{width:min(91vw,calc(100vh - 780px));flex:0 0 auto;padding:0;filter:drop-shadow(0 34px 72px rgba(0,0,0,.6));animation:opamp-fs-art .78s cubic-bezier(.22,1,.36,1) both}
.opamp-fs-panel .opamp-fs-cover ._art_1yr34_192{border-radius:18px;display:block;width:100%;height:auto;aspect-ratio:1}
.opamp-fs-panel .opamp-fs-coverSide{flex:1 1 auto;min-height:0;width:min(100%,640px);display:flex;flex-direction:column;gap:clamp(40px,3.2vh,64px);animation:opamp-fs-rise .7s cubic-bezier(.22,1,.36,1) .06s both}
.opamp-fs-panel .opamp-fs .opamp-fs-cover ._container_po7fe_1{margin-top:0;gap:clamp(60px,4.9vh,100px)}
.opamp-fs-panel .opamp-fs-cover .opamp-fs-meta{margin-top:auto;align-items:center;text-align:center;gap:4px}
.opamp-fs-panel .opamp-fs-cover .opamp-fs-titleRow{justify-content:center}
.opamp-fs-panel .opamp-fs-cover .opamp-fs-title{font-size:clamp(22px,3.2vh,32px)}
.opamp-fs-panel .opamp-fs-cover .opamp-fs-badge{justify-content:center;min-height:20px;margin:1px 0 0}
.opamp-fs-panel .opamp-fs-cover .opamp-fs-badge>*{transform:scale(.9);transform-origin:center center}
@keyframes opamp-fs-rise{0%{opacity:0;transform:translate3d(0,30px,0) scale(.985)}100%{opacity:1;transform:none}}
@keyframes opamp-fs-sink{0%{opacity:0;transform:translate3d(0,-30px,0) scale(1.012)}100%{opacity:1;transform:none}}
@keyframes opamp-fs-art{0%{opacity:0;transform:scale(.9) translate3d(0,18px,0)}100%{opacity:1;transform:none}}
@media (prefers-reduced-motion:reduce){.opamp-glass-img.on,.opamp-fs-top,.opamp-fs-lyrics,.opamp-fs-cover,.opamp-fs-cover ._artContainer_1yr34_192,.opamp-fs-coverSide{animation:none}}
.opamp-fs-tip-down::before{content:"";position:absolute;top:-7px;left:50%;transform:translateX(-50%);border:7px solid transparent;border-top:0;border-bottom-color:var(--material-thick-bg)}
`;

let css = fs.readFileSync(cssPath, 'utf8');
if (css.includes(CSS_MARK)) {
  console.log('  start CSS 已包含全屏面板补丁，跳过');
} else {
  fs.writeFileSync(cssPath, css.replace(/\s*$/, '') + '\n' + CSS);
  console.log(`  ${CSS_NAME}: 追加新版全屏面板样式`);
}

console.log('新版全屏播放面板补丁完成');
