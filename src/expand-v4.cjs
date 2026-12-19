const fs = require('fs');
const acorn = require('../vendor/acorn.cjs');

const baseUiProperties = new Set([
  'children', 'title', 'label', 'placeholder', 'description', 'subtitle', 'text',
  'tooltip', 'aria-label', 'aria-description', 'manageServers', 'kindLine',
  'headline', 'emptyTitle', 'emptyMessage', 'confirmLabel', 'cancelLabel',
  'message', 'buttonLabel', 'heading', 'helperText', 'detail', 'note', 'below',
  'details', 'caption', 'hint',
]);

const expandedUiProperties = new Set([
  'children', 'title', 'label', 'placeholder', 'description', 'subtitle', 'text',
  'tooltip', 'aria-label', 'aria-description', 'manageServers', 'kindLine',
  'headline', 'emptyTitle', 'emptyMessage', 'confirmLabel', 'cancelLabel',
  'message', 'buttonLabel', 'heading', 'helperText', 'detail', 'note', 'below',
  'details', 'caption', 'hint', 'name', 'sectionHeader', 'sectionTitle',
  'searchInput', 'searchDisabled', 'searchIcon', 'sectionFooter', 'paneFooter',
  'paneFooterLink', 'summary', 'place', 'action', 'signOutOf', 'discNumber',
  'releaseDate', 'genres', 'moods', 'styles', 'artistName', 'albumType', 'artist',
  'upsampled', 'split', 'fine', 'currentDeviceName', 'albumTitle', 'lyricist',
  'depthSetBy', 'short', 'main', 'collections', 'somethingNew', 'concerts',
  'discover', 'stations', 'liveRadio', 'finishLabel', 'deleteLabel', 'typeLabel',
  'device', 'presetName', 'backTo', 'button', 'enter', 'summary', 'messageTitle',
  'dialogTitle', 'confirmText', 'cancelText', 'reason', 'failure', 'albumMeta',
  'unanalyzed', 'damaged', 'lossy', 'padded', 'checksum', 'kept', 'bpm', 'key',
  'energy', 'danceability', 'labelText', 'headerText', 'emptyText', 'loadingText',
  'errorText', 'statusText', 'playLabel', 'pauseLabel', 'skipLabel', 'ariaLabel',
]);

const anywhere = new Set([
  'Manage Servers', 'Manage Library', 'Profile Card…', 'Profile Card...',
  'Check for Updates', 'Latest Releases', 'Just now', 'Recently Added',
  'Played Lately', 'Heavy Rotation', 'Recently Played', 'Released today',
  'Continue Listening', 'Plex Account', 'Update Available', 'Your Top Tracks',
  'New Music Radio', 'Jump Back In', '1 minute ago', '1 hour ago', 'Yesterday', 'Mixes For You', 'Not Playing', 'On This Day',
]);

// Labels stored in small UI lookup tables (artist sections, release groups and
// rating modes) rather than directly as JSX children or display properties.
for (const label of [
  'Top Songs', 'Releases', 'Music Videos', 'Concerts',
  'Collaborations & Appearances', 'Similar Artists', 'About', 'Albums',
  'EPs', 'Singles', 'Soundtracks', 'Compilations', 'Live Albums', 'Remixes',
  'Demos', 'DJ-Mixes', 'Mixtapes', 'Other Releases', 'Show on Covers',
  'Mine', 'Critics', 'Output devices', 'Toggle sidebar ( ⌘S )',
  'Go back ( ⌘[ )', 'Go forward ( ⌘] )', 'Search ( ⌘F )',
  'Collaborations', 'Featured On', 'Appears On', 'Credits from Discogs',
  'With credits from Discogs', 'All songs',
]) anywhere.add(label);


const semanticProperties = new Set([
  'type', 'kind', 'id', 'key', 'value', 'role', 'event', 'command', 'method',
  'path', 'field', 'operator', 'code', 'status', 'icon', 'className', 'href',
  'src', 'queryKey', 'endpoint', 'protocol', 'encoding', 'mime', 'lang',
]);

// Human-readable strings can also live in lookup tables and helper functions
// rather than directly in a React prop. Translate these only in value-producing
// positions; comparisons, switch tests and internal option values stay intact.
function isHumanValue(node, parents) {
  let value = node;
  for (let i = parents.length - 1; i >= 0; i--) {
    const parent = parents[i];
    const carriesValue = parent.type === 'ConditionalExpression' || parent.type === 'ArrayExpression';
    if (parent.type === 'LogicalExpression' && ['||', '&&', '??'].includes(parent.operator)) {
      value = parent;
      continue;
    }
    if (carriesValue) {
      if (parent.type === 'ConditionalExpression' && parent.test === value) return false;
      value = parent;
      continue;
    }
    if (parent.type === 'BinaryExpression') return false;
    if (parent.type === 'MemberExpression') return parent.object === value;
    if (parent.type === 'SwitchCase') return parent.test !== value;
    if (parent.type === 'Property') {
      if (!parent.computed && parent.key === value) return false;
      const key = parent.key?.name ?? parent.key?.value;
      return !semanticProperties.has(key);
    }
    if (parent.type === 'NewExpression') {
      const callee = parent.callee?.name;
      return /Error$/.test(callee ?? '');
    }
    if (parent.type === 'CallExpression') {
      if (parent.callee?.type === 'Identifier' && parent.callee.name === 'x') return false;
      if (parent.callee?.type === 'MemberExpression') {
        const method = parent.callee.property?.name;
        if (new Set(['set', 'add', 'has', 'get', 'includes', 'indexOf', 'fromCharCode']).has(method)) return false;
      }
      return true;
    }
    if (['ReturnStatement', 'ArrowFunctionExpression', 'VariableDeclarator', 'AssignmentExpression', 'TemplateLiteral'].includes(parent.type)) return true;
    if (['BlockStatement', 'ExpressionStatement', 'Program', 'SequenceExpression', 'SpreadElement'].includes(parent.type)) {
      value = parent;
      continue;
    }
    return false;
  }
  return false;
}

function isDisplay(node, parents, uiProperties) {
  let value = node;
  for (let i = parents.length - 1; i >= 0; i--) {
    const parent = parents[i];
    if (parent.type === 'Property' && parent.value === value && !parent.computed) {
      return uiProperties.has(parent.key.name ?? parent.key.value);
    }
    if (parent.type === 'AssignmentPattern' && parent.right === value &&
        parent.left.type === 'Identifier' && uiProperties.has(parent.left.name)) {
      return true;
    }
    if (
      (parent.type === 'ConditionalExpression' && parent.test !== value) ||
      (parent.type === 'LogicalExpression' && parent.right === value) ||
      parent.type === 'ArrayExpression'
    ) {
      value = parent;
      continue;
    }
    break;
  }
  return false;
}


// Localize the dynamic MusicBrainz/Discogs credit roles used by the right-hand
// credits panel and artist discography captions. These labels are generated at
// runtime from role identifiers, so the AST string pass cannot see them.
const CREDIT_HELPERS = true;
function localizeCreditHelpers(source) {
  const patches = [
    ["function mz(e){return e.replace(/(^|[\\s/-])(\\p{L})/gu,(e,t,n)=>t+n.toUpperCase())}", "function mz(e){let t={\"adapter\":\"改编\",\"arranger\":\"编曲\",\"art direction\":\"艺术指导\",\"artists and repertoire\":\"A&R\",\"artwork\":\"美术设计\",\"audio\":\"音频工程师\",\"audio director\":\"音频总监\",\"balance\":\"平衡工程师\",\"booking\":\"演出预订\",\"booklet editor\":\"手册编辑\",\"chorus master\":\"合唱指挥\",\"compiler\":\"汇编\",\"composer\":\"作曲\",\"concertmaster\":\"首席小提琴\",\"conductor\":\"指挥\",\"copyright\":\"版权\",\"creative direction\":\"创意指导\",\"dedicated to\":\"献给\",\"dedication\":\"献辞\",\"design\":\"设计\",\"design/illustration\":\"设计／插画\",\"editor\":\"编辑\",\"engineer\":\"工程师\",\"executive producer\":\"执行制作人\",\"field recordist\":\"现场录音师\",\"graphic design\":\"平面设计\",\"illustration\":\"插画\",\"instrument arranger\":\"器乐编曲\",\"instrument technician\":\"乐器技师\",\"lacquer cut\":\"刻片\",\"legal representation\":\"法律代理\",\"librettist\":\"剧本作者\",\"licensor\":\"授权方\",\"liner notes\":\"内页说明\",\"lyricist\":\"作词\",\"mastering\":\"母带处理\",\"misc\":\"其他\",\"mix-dj\":\"DJ 混音\",\"mixer\":\"混音工程师\",\"named after artist\":\"以艺人命名\",\"named after release group\":\"以发行组命名\",\"orchestrator\":\"管弦乐编配\",\"performer\":\"演奏\",\"performing orchestra\":\"演奏乐团\",\"phonographic copyright\":\"录音版权\",\"photography\":\"摄影\",\"premiere\":\"首演\",\"previous attribution\":\"原署名\",\"producer\":\"制作人\",\"production coordinator\":\"制作协调\",\"programming\":\"编程\",\"publishing\":\"出版\",\"reconstructed by\":\"重建者\",\"recording\":\"录音工程师\",\"remixer\":\"混音师\",\"revised by\":\"修订者\",\"samples from artist\":\"采样自艺人\",\"sound\":\"音响工程师\",\"sound effects\":\"音效\",\"translator\":\"翻译\",\"tribute\":\"致敬\",\"video appearance\":\"视频出演\",\"video director\":\"视频导演\",\"vocal arranger\":\"声乐编曲\",\"writer\":\"词曲作者\",\"additional\":\"额外\",\"assistant\":\"助理\",\"associate\":\"联合\",\"co\":\"联合\",\"performer on\":\"演奏\",\"performance\":\"演奏\",\"mix\":\"混音\",\"mixing\":\"混音\",\"recording engineer\":\"录音工程师\",\"mastering engineer\":\"母带工程师\",\"sound engineer\":\"音响工程师\",\"audio engineer\":\"音频工程师\",\"balance engineer\":\"平衡工程师\",\"programmer\":\"程序员\",\"produced\":\"制作人\",\"executive produced\":\"执行制作人\",\"mixed\":\"混音师\",\"engineered\":\"工程师\",\"recorded\":\"录音师\",\"mastered\":\"母带工程师\",\"composed\":\"作曲\",\"lyrics\":\"作词\",\"written\":\"词曲作者\",\"performed on\":\"演奏\",\"conducted\":\"指挥\",\"arranged\":\"编曲\",\"remixed\":\"混音师\",\"programmed\":\"编程\"}[String(e).toLowerCase()];return t??String(e).replace(/(^|[\\s/-])(\\p{L})/gu,(e,t,n)=>t+n.toUpperCase())}"],
    ["var oNe={recording:`Recording Engineer`,mastering:`Mastering Engineer`,sound:`Sound Engineer`,audio:`Audio Engineer`,balance:`Balance Engineer`,programming:`Programmer`,\"vocal arranger\":`Vocal Arranger`,\"instrument arranger\":`Instrument Arranger`}", "var oNe={\"recording\":\"录音工程师\",\"mastering\":\"母带处理\",\"sound\":\"音响工程师\",\"audio\":\"音频工程师\",\"balance\":\"平衡工程师\",\"programming\":\"编程\",\"vocal arranger\":\"声乐编曲\",\"instrument arranger\":\"器乐编曲\"}"],
    ["sNe=[[`additional`,`Additional`],[`assistant`,`Assistant`],[`associate`,`Associate`],[`co`,`Co-`]]", "sNe=[[\"additional\",\"额外\"],[\"assistant\",\"助理\"],[\"associate\",\"联合\"],[\"co\",\"联合\"]]"],
    ["var cNe={producer:`Produced`,\"executive producer\":`Executive Produced`,mixer:`Mixed`,engineer:`Engineered`,recording:`Recorded`,mastering:`Mastered`,composer:`Composed`,lyricist:`Lyrics`,writer:`Written`,performer:`Performed On`,conductor:`Conducted`,arranger:`Arranged`,remixer:`Remixed`,programming:`Programmed`}", "var cNe={\"producer\":\"制作人\",\"executive producer\":\"执行制作人\",\"mixer\":\"混音师\",\"engineer\":\"工程师\",\"recording\":\"录音师\",\"mastering\":\"母带工程师\",\"composer\":\"作曲\",\"lyricist\":\"作词\",\"writer\":\"词曲作者\",\"performer\":\"演奏\",\"conductor\":\"指挥\",\"arranger\":\"编曲\",\"remixer\":\"混音师\",\"programming\":\"编程\"}"],
    ["function hz(e,t=[],n=[]){if(e===`performer`&&n.length>0)return n.map(mz).join(`, `);let r=oNe[e]??mz(e);for(let[e,n]of sNe)if(t.includes(e))return n.endsWith(`-`)?`${n}${r}`:`${n} ${r}`;return r}", "function hz(e,t=[],n=[]){if(e===`performer`&&n.length>0)return n.map(mz).join(`、`);let r=oNe[e]??mz(e);for(let[e,n]of sNe)if(t.includes(e))return `${n}${r}`;return r}"],
    ["function mNe(e){let t=e.filter(_z).length;return t===0?null:t===e.length?`Credits from Discogs`:`With credits from Discogs`}", "function mNe(e){let t=e.filter(_z).length;return t===0?null:t===e.length?`制作人员信息来自 Discogs`:`部分制作人员信息来自 Discogs`}"],
    ["function hNe(e){let t=Math.max(e.trackKeys.length,1);return e.all?`All songs`:`${t} ${t===1?`song`:`songs`}`}", "function hNe(e){let t=Math.max(e.trackKeys.length,1);return e.all?`全部歌曲`:`${t} 首歌曲`}"],
    ["function ZY(e,t){return`${e} ${e===1?t:`${t}s`}`}", "function ZY(e,t){let n={album:`张专辑`,song:`首歌曲`,release:`张发行作品`,track:`首曲目`}[t]??t;return `${e} ${n}`}"],
    ["function sJe(e){if(e.length!==0)return e.length<=2?e.join(`, `):`${e[0]} and ${e.length-1} more`}", "function sJe(e){if(e.length!==0)return e.length<=2?e.join(`、`):`${e[0]} 等 ${e.length-1} 首`}"],
  ];
  let out = source;
  for (const [from, to] of patches) out = out.replace(from, to);
  out = out.replace(
    'function hNe(e){let t=Math.max(e.trackKeys.length,1);return e.all?"全部歌曲":`${t} ${t===1?`song`:`songs`}`}',
    'function hNe(e){let t=Math.max(e.trackKeys.length,1);return e.all?"全部歌曲":`${t} 首歌曲`}'
  );
  out = out
    .replace('typeLabel:`Playlist`', 'typeLabel:`播放列表`')
    .replace('subtitle:`${o} ${o===1?`track`:`tracks`}`', 'subtitle:`${o} 首曲目`')
    .replace('children:[o,` `,o===1?`track`:`tracks`,i,', 'children:[o,` 首曲目`,i,')
    .replace('w?`${w} ${w===1?`track`:`tracks`}`:null', 'w?`${w} 首曲目`:null')
    .replace('`${T} ${T===1?`album`:`albums`}`', '`${T} 张专辑`')
    .replace('var uze={main:`Artist`,featured:`Featuring`,with:`With`},dze={main:`Artist`,featured:`Featured`,with:`With`}',
      'var uze={main:`主艺人`,featured:`合作艺人`,with:`共同演出`},dze={main:`主艺人`,featured:`合作艺人`,with:`共同演出`}')
    .replace('[`No background available for `,M]', '[`无法获取背景信息：`,M]')
    .replace('var uze={main:"艺人",featured:`Featuring`,with:`With`},dze={main:"艺人",featured:`Featured`,with:`With`}', 'var uze={main:"艺人",featured:`合作艺人`,with:`共同演出`},dze={main:"艺人",featured:`合作艺人`,with:`共同演出`}')
;
  return out;
}


function localizeThemeUi(source) {
  return source.replace(
    'Y=`opamp`,X=e=>e.charAt(0).toUpperCase()+e.slice(1);',
    'Y=`opamp`,X=e=>({aqua:`水蓝`,blue:`蓝色`,cyan:`青色`,foam:`泡沫绿`,frost:`冰霜蓝`,gold:`金色`,green:`绿色`,iris:`鸢尾紫`,lavender:`薰衣草紫`,love:`爱心粉`,magenta:`洋红`,mauve:`藕荷色`,orange:`橙色`,peach:`蜜桃色`,pine:`松绿色`,pink:`粉色`,purple:`紫色`,red:`红色`,rose:`玫瑰红`,sapphire:`宝石蓝`,teal:`鸭绿色`,violet:`紫罗兰`,yellow:`黄色`}[e]??e);'
  );
}

function localizeSettingRowUi(source) {
  let out = source
    .replace('let r=new Intl.DateTimeFormat(Ec,e);return kc.set(t,r),r', 'let r=new Intl.DateTimeFormat(`zh-CN`,e);return kc.set(t,r),r')
    .replace('function zc(e){let t=Math.max(1,Math.round(e/6e4)),n=Math.floor(t/60),r=t%60,i=(e,t)=>`${e} ${t}${e===1?``:`s`}`;return n===0?i(r,`minute`):r>0?`${i(n,`hour`)} ${i(r,`minute`)}`:i(n,`hour`)}',
      'function zc(e){let t=Math.max(1,Math.round(e/6e4)),n=Math.floor(t/60),r=t%60;return n===0?`${r} 分钟`:r>0?`${n} 小时 ${r} 分钟`:`${n} 小时`}');

  const labels = [
    ['Playing on it', '正在其上播放'],
    ['Laptop', '笔记本电脑'],
    ['Roll', '滚动'],
    ['In order', '按顺序'],
    ['Level', '音量'],
    ['Muted', '静音'],
    ['Loved', '已喜欢'],
    ['Rated', '星级'],
    ['Half', '半星'],
    ['Refreshing', '刷新中'],
    ['Music Video', '音乐视频'],
    ['Turn', '旋转'],
    ['Not answering', '未响应'],
    ['16 Bits in 24-Bit Files', '24 位文件仅含 16 位'],
    ["Doesn't Match Its Checksum", '校验和不匹配'],
    ['Popular', '热门'],
    ['Burning', '燃烧中'],
    ['Own order', '按自身顺序'],
    ['Lock', '锁定'],
    ['In step', '同步前进'],
    ['On the beat (120 BPM)', '踩在节拍上（120 BPM）'],
    ['Twinkle', '闪烁'],
    ['Turn back', '返回'],
    ['Live', '直播中'],
    ['On air', '正在直播'],
    ['Turning', '旋转中'],
    ['Large', '大图标'],
    ['Window', '窗口'],
    ['Bubbly', '圆润'],
    ['A light line that grows with the icon, fully smoothed corners, round ends', '线条轻盈，会随图标放大，转角完全平滑，端点圆润'],
    ['A heavier line, very round corners and a tinted body', '线条较粗，转角非常圆润，主体略带着色'],
    ['Tighter corners, longer arrowheads, a line kept heavier when small', '转角更紧凑，箭头更长，图标缩小时线条仍保持较粗'],
  ];
  for (const [from, to] of labels) {
    out = out.replaceAll(`label:\`${from}\``, `label:\`${to}\``)
      .replaceAll(`label:"${from}"`, `label:"${to}"`)
      .replaceAll(`summary:\`${from}\``, `summary:\`${to}\``)
      .replaceAll(`summary:"${from}"`, `summary:"${to}"`);
  }

  const ends = [
    ['Listed', 'Playing', '已列出', '播放中'],
    ['Play', 'Pause', '播放', '暂停'],
    ['Shuffled', 'In order', '随机播放', '按顺序'],
    ['All', 'One', '全部', '单曲'],
    ['Silent', 'Full', '静音', '最大'],
    ['Sound', 'Muted', '有声', '静音'],
    ['Not loved', 'Loved', '未喜欢', '已喜欢'],
    ['Empty', 'Full', '空白', '满星'],
    ['Empty', 'Half', '空白', '半星'],
    ['Off', 'Running', '关闭', '运行中'],
    ['Off', 'Connected', '未连接', '已连接'],
    ['Pin', 'Unpin', '置顶', '取消置顶'],
    ['Shown', 'Hidden', '显示', '隐藏'],
    ['Set', 'Adjusting', '已设置', '调整中'],
    ['Search', 'Close', '搜索', '关闭'],
    ['Line', 'Filled', '线框', '填充'],
    ['Add', 'Added', '添加', '已添加'],
    ['Closed', 'Open', '关闭', '打开'],
    ['Download', 'Done', '下载', '完成'],
    ['Answering', 'Not answering', '响应中', '未响应'],
    ['Off', 'On', '关闭', '开启'],
    ['None', 'Done', '未开始', '完成'],
    ['Off', 'On', '关闭', '开启'],
    ['All', 'Some', '全部', '部分'],
    ['Ascending', 'Descending', '升序', '降序'],
    ['Sorted', 'Own order', '已排序', '按自身顺序'],
    ['Linked', 'Unlinked', '已关联', '未关联'],
    ['Locked', 'Unlocked', '已锁定', '已解锁'],
    ['Apart', 'In step', '分离', '同步前进'],
    ['Apart', 'Blended', '分离', '融合'],
    ['Gaps', 'Gapless', '有间隔', '无缝'],
    ['Line', 'Filled', '线框', '填充'],
    ['Line', 'Filled', '线框', '填充'],
    ['Closed', 'Open', '关闭', '打开'],
    ['Online', 'Offline', '在线', '离线'],
    ['Closed', 'Open', '关闭', '打开'],
    ['Expand', 'Collapse', '展开', '收起'],
    ['Enter', 'Exit', '进入', '退出'],
  ];
  for (const [a, b, x, y] of ends) {
    out = out.replaceAll(`ends:[\`${a}\`,\`${b}\`]`, `ends:[\`${x}\`,\`${y}\`]`);
  }
  return out;
}

function localizeWorldGlobeUi(source) {
  return source
    .replaceAll('"aria-label":`Zoom Out`,title:`Zoom Out`', '"aria-label":`缩小`,title:`缩小`')
    .replaceAll('"aria-label":`Zoom In`,title:`Zoom In`', '"aria-label":`放大`,title:`放大`');
}


function localizeHealthUi(source) {
  const patches = [
    [
      'TAe={damaged:`Damaged`,lossy:"由有损文件制成",upsampled:"已升频",padded:`16 Bits in 24-Bit Files`,checksum:`Doesn\'t Match Its Checksum`,kept:"存在多个副本",split:"拆分为多个部分",unanalyzed:`Couldn\'t Be Analyzed`};',
      'TAe={damaged:`已损坏`,lossy:"由有损文件制成",upsampled:"已升频",padded:`24 位文件仅含 16 位`,checksum:`校验和不匹配`,kept:"存在多个副本",split:"拆分为多个部分",unanalyzed:`无法分析`};',
    ],
    [
      'var EAe={damaged:`Skip or stop early`,lossy:`Sound like the MP3 or AAC they were made from`,upsampled:`Hi-res files made from CD-quality audio`,padded:`The last 8 bits are empty`,checksum:`Play to their end, but changed since they were saved`,kept:`Show once and play their best copy; the others take room`,split:`One album held as several; each shows as one`,unanalyzed:`No tempo, key or beat grid for Beat Match`};',
      'var EAe={damaged:`提前跳过或停止`,lossy:`听感与制作它的 MP3 或 AAC 一致`,upsampled:`由 CD 音质音频升频而成的高解析文件`,padded:`最后 8 位为空`,checksum:`可一直播放到结尾，但保存后内容已发生变化`,kept:`只显示一次并播放最佳副本；其余副本仍占用空间`,split:`一张专辑被拆成多份；每份都显示为同一张专辑`,unanalyzed:`Beat Match 无速度、调性或节拍网格`};',
    ],
    [
      "var OAe={damaged:`Tracks whose frames can't be read. OpAmp plays silence in their place, so you hear a skip, or the track ends early. A copy from the source or a new download fixes them.`,lossy:`Lossless files whose sound stops where an MP3 or AAC encoder cut it, around 15–20 kHz. A CD reaches 22 kHz. Old recordings, lo-fi records and some masters stop early on purpose: mark those as fine. A wall at 20.0–20.6 kHz is where a 320 kbit/s MP3 stops, and where some CD masters' filters stop too: those say Possibly, and come last.`,upsampled:`Hi-res files whose sound stops where their 44.1 or 48 kHz source did. They take more room than the CD-quality audio they hold, and sound the same.`,padded:`24-bit files holding a 16-bit recording. They play the same, but the badge says more than they have.`,checksum:`FLAC files whose audio doesn't match the checksum saved in them. Every frame reads, so it's often a tool that rewrote them, not damage.`,kept:`The same album on two servers, or twice in your libraries. OpAmp shows it once and plays its best copy, or the one you pick on its page; the others only take room.`,split:`Albums a server holds as several, each with some of the tracks, like files added later. Each shows as one album with all of them.`,unanalyzed:`Tracks the analysis couldn't read, so they have no tempo, key or beat grid and Beat Match passes over them. Most are silent on purpose, such as a gap before a hidden track.`};",
      "var OAe={damaged:`无法读取音频帧的曲目。OpAmp 会以静音替代，因此听起来会跳帧，或在曲目结束前提前停止。从源重新复制或重新下载可修复。`,lossy:`无损文件的声音在 MP3 或 AAC 编码器截断处（约 15–20 kHz）停止。CD 可达到 22 kHz。老录音、低保真唱片和部分母带会故意提前截止：可将这些标记为正常。20.0–20.6 kHz 处的断崖是 320 kbit/s MP3 的截止频率，部分 CD 母带滤波也会在此截止：这类会显示「可能」，并排在最后。`,upsampled:`高解析文件的声音在原 44.1 或 48 kHz 源文件截止处停止。它们比所包含的 CD 音质音频占用更多空间，听感相同。`,padded:`24 位文件包含 16 位录音。播放效果相同，但标识显示的规格高于实际内容。`,checksum:`音频与文件内保存的校验和不匹配的 FLAC 文件。所有帧都可正常读取，因此通常是某个工具重写过文件，而非损坏。`,kept:`同一张专辑出现在两台服务器上，或在音乐库中有两份。OpAmp 只显示一次，并播放最佳副本或你在专辑页选择的副本；其余副本仅占用空间。`,split:`服务器将一张专辑拆成多份，每份只包含部分曲目，例如后来添加的文件。OpAmp 会将它们显示为一张包含全部曲目的专辑。`,unanalyzed:`分析无法读取这些曲目，因此没有速度、调性或节拍网格，Beat Match 会跳过它们。多数为有意保持静音的曲目，例如隐藏曲目前的空白。`};",
    ],
    [
      'var AAe={most:`Most Tracks`,some:`Some Tracks`,fine:"精细",listed:`Listed`};',
      'var AAe={most:`多数曲目`,some:`部分曲目`,fine:`正常`,listed:`列出`};',
    ],
    [
      'var MAe={worst:`Worst First`,tracks:`Most Tracks`,artist:"艺人",added:"最近添加"};',
      'var MAe={worst:`最严重优先`,tracks:`曲目最多`,artist:`艺人`,added:`最近添加`};',
    ],
    [
      'function YF(e,t,n){return`${S6(e)} ${e===1?t:n}`}',
      'function YF(e,t,n){let r={copy:`份副本`,track:`首曲目`,album:`张专辑`}[t]??t;return`${S6(e)} ${r}`}',
    ],
    [
      'function XF(e,t){return e>=t?t===1?`1 track`:`All ${S6(t)} tracks`:`${S6(e)} of ${S6(t)} tracks`}',
      'function XF(e,t){return e>=t?t===1?`1 首曲目`:`全部 ${S6(t)} 首曲目`:`${S6(e)} / ${S6(t)} 首曲目`}',
    ],
    [
      'function $F(e){if(e.unit===`bits`)return`${e.low===e.high?`${e.low}`:`${e.low}–${e.high}`} of ${e.max} bits`;let[t,n]=[ZF(e.low),ZF(e.high)];return`${t===n?n:`${t}–${n}`} of ${QF(e.max)} kHz`}function eI(e){return e.unit===`bits`?`${e.high} bits`:`${ZF(e.high)} kHz`}',
      'function $F(e){if(e.unit===`bits`)return`${e.low===e.high?`${e.low}`:`${e.low}–${e.high}`} / ${e.max} 位`;let[t,n]=[ZF(e.low),ZF(e.high)];return`${t===n?n:`${t}–${n}`} / ${QF(e.max)} kHz`}function eI(e){return e.unit===`bits`?`${e.high} 位`:`${ZF(e.high)} kHz`}',
    ],
    [
      'function tI(e){return e===1?`Skips once`:e===2?`Skips twice`:`Skips in ${S6(e)} places`}',
      'function tI(e){return e===1?`跳过 1 次`:e===2?`跳过 2 次`:`在 ${S6(e)} 处跳过`}',
    ],
    [
      'function nI(e,t){let n;return n=e===`unanalyzed`?t.silent?`Silent throughout`:t.error||`Couldn\'t be read`:e===`damaged`?tI(t.decodeErrors):e===`checksum`?`Plays cleanly to its end`:t.meter?eI(t.meter):``,t.possibly?`${n} · Possibly`:n}function rI(e,t,n=!1){switch(e){case`damaged`:return t.errors>0?tI(t.errors):null;case`checksum`:return t.affected===1?`Plays cleanly to its end`:`Play cleanly to their end`;case`unanalyzed`:return n?`Silent throughout`:null;case`kept`:case`split`:return null;default:return t.meter?$F(t.meter):null}}',
      'function nI(e,t){let n;return n=e===`unanalyzed`?t.silent?`全程静音`:t.error||`无法读取`:e===`damaged`?tI(t.decodeErrors):e===`checksum`?`可完整正常播放`:t.meter?eI(t.meter):``,t.possibly?`${n} · 可能`:n}function rI(e,t,n=!1){switch(e){case`damaged`:return t.errors>0?tI(t.errors):null;case`checksum`:return t.affected===1?`可完整正常播放`:`均可完整正常播放`;case`unanalyzed`:return n?`全程静音`:null;case`kept`:case`split`:return null;default:return t.meter?$F(t.meter):null}}',
    ],
    [
      'function iI(e,t){if(e===`kept`||e===`split`)return YF(t.copies.length,`copy`,`copies`);if(e===`unanalyzed`)return YF(t.affected,`track`,`tracks`);let n=XF(t.affected,t.tracks);return t.possibly?`${n} · Possibly`:n}function aI(e,t){return e===`kept`||e===`split`?iI(e,t):[e===`unanalyzed`?YF(t.affected,`track`,`tracks`):XF(t.affected,t.tracks),rI(e,t),t.possibly&&`Possibly`].filter(Boolean).join(` · `)}',
      'function iI(e,t){if(e===`kept`||e===`split`)return YF(t.copies.length,`copy`,`copies`);if(e===`unanalyzed`)return YF(t.affected,`track`,`tracks`);let n=XF(t.affected,t.tracks);return t.possibly?`${n} · 可能`:n}function aI(e,t){return e===`kept`||e===`split`?iI(e,t):[e===`unanalyzed`?YF(t.affected,`track`,`tracks`):XF(t.affected,t.tracks),rI(e,t),t.possibly&&`可能`].filter(Boolean).join(` · `)}',
    ],
    [
      "function oI(e,t){let n=e=>t.possibly?`Possibly ${e.charAt(0).toLowerCase()}${e.slice(1)}`:e,r=t.meter;switch(e){case`damaged`:return`“${t.title}” ${tI(t.decodeErrors).toLowerCase()}.`;case`lossy`:{if(!r)return n(`Made from a lossy file.`);let e=Math.abs(r.max-22.05)<.01?`where a CD reaches 22 kHz`:`where this file could reach ${QF(r.max)} kHz`;return n(`Made from a lossy file: its sound stops at ${ZF(r.high)} kHz, ${e}.`)}case`upsampled`:return n(r?`Upsampled: its sound stops at ${ZF(r.high)} kHz, in a file that could reach ${QF(r.max)} kHz.`:`Upsampled from CD-quality audio.`);case`padded`:return r?`${r.high} bits in a ${r.max}-bit file: the last ${r.max-r.high} bits are empty.`:`16 bits in a 24-bit file.`;case`checksum`:return`Doesn't match its checksum: it plays to its end, but changed since it was saved.`;case`unanalyzed`:return t.silent?`Silent throughout.`:`Couldn't be analyzed${t.error?`: ${t.error}`:`.`}`;default:return qF(e)}}",
      "function oI(e,t){let n=e=>t.possibly?`可能：${e}`:e,r=t.meter;switch(e){case`damaged`:return`“${t.title}”${tI(t.decodeErrors)}。`;case`lossy`:{if(!r)return n(`由有损文件制成。`);let e=Math.abs(r.max-22.05)<.01?`CD 的上限为 22 kHz`:`此文件的上限为 ${QF(r.max)} kHz`;return n(`由有损文件制成：声音在 ${ZF(r.high)} kHz 处截止，${e}。`)}case`upsampled`:return n(r?`已升频：声音在 ${ZF(r.high)} kHz 处截止，而文件最高可达 ${QF(r.max)} kHz。`:`由 CD 音质音频升频而成。`);case`padded`:return r?`${r.high} 位内容存于 ${r.max} 位文件：最后 ${r.max-r.high} 位为空。`:`16 位内容存于 24 位文件。`;case`checksum`:return`校验和不匹配：可以播放到结尾，但保存后内容已发生变化。`;case`unanalyzed`:return t.silent?`全程静音。`:`无法分析${t.error?`: ${t.error}`:`.`}`;default:return qF(e)}}",
    ],
    [
      'function sI(e){let t=e.meter?.unit===`bits`?e.meter:{high:16,max:24};return`${t.high} bits in ${e.tracks>1?`${t.max}-bit files`:`a ${t.max}-bit file`}`}function PAe(e){switch(e.kind){case`damaged`:return e.errors>0?tI(e.errors):`Damaged`;case`lossy`:return e.tracks>1?`Made from lossy files`:`Made from a lossy file`;case`upsampled`:return`Upsampled from CD-quality audio`;case`padded`:{let t=sI(e);return`${t.charAt(0).toUpperCase()}${t.slice(1)}`}default:return qF(e.kind)}}function FAe(e){switch(e.kind){case`damaged`:return e.errors>0?tI(e.errors).toLowerCase():`is damaged`;case`lossy`:return e.tracks>1?`is made from lossy files`:`is made from a lossy file`;case`upsampled`:return`is upsampled from CD-quality audio`;case`padded`:return`holds ${sI(e)}`;default:return`has a finding: ${qF(e.kind)}`}}function IAe(e,t){return e===`unanalyzed`?t&&t.tracks>0?YF(t.tracks,`track`,`tracks`):"无":t&&t.albums>0?YF(t.albums,`album`,`albums`):"无"}',
      'function sI(e){let t=e.meter?.unit===`bits`?e.meter:{high:16,max:24};return`${t.high} 位内容存于 ${e.tracks>1?`${t.max} 位文件`:`单个 ${t.max} 位文件`}`}function PAe(e){switch(e.kind){case`damaged`:return e.errors>0?tI(e.errors):`已损坏`;case`lossy`:return`由有损文件制成`;case`upsampled`:return`由 CD 音质音频升频而成`;case`padded`:return sI(e);default:return qF(e.kind)}}function FAe(e){switch(e.kind){case`damaged`:return e.errors>0?`提前跳过或停止`:`已损坏`;case`lossy`:return`由有损文件制成`;case`upsampled`:return`由 CD 音质音频升频而成`;case`padded`:return`最后 8 位为空`;default:return`发现异常：${qF(e.kind)}`}}function IAe(e,t){return e===`unanalyzed`?t&&t.tracks>0?YF(t.tracks,`track`,`tracks`):"无":t&&t.albums>0?YF(t.albums,`album`,`albums`):"无"}',
    ],
    [
      "function LAe(e){let t=e.reduce((e,t)=>e+t.tracks,0);if(t===0)return null;let n=Math.min(t,e.reduce((e,t)=>e+dI(t),0));return n>=t?`Checked all ${S6(t)} tracks`:`Checked ${S6(n)} of ${S6(t)} tracks`}function dI(e){return e.byServer?Math.min(e.current,e.checked):e.checked}var RAe=`Checks are paused.`,zAe=`Checks read a 30-second stretch of each file once you start them. That finds lossy, upsampled and padded files.`,BAe=`Checks read a 30-second stretch of each file. That finds lossy, upsampled and padded files, but damage only where it happens to fall.`;function VAe(e,t,n){let r=`on your local network, at the analysis's pace${n?``:` while your ${t} is plugged in`}`,i=e.filter(e=>e.bytes>0).map(e=>`${mT(e.bytes)} from ${e.label}`),a=`Reads every file once to find damage anywhere and checksum mismatches`;return i.length>0?`${a}: about ${rt(i)}, ${r}.`:`${a}, ${r}.`}function HAe(e,t,n=Date.now()){let{tracks:r,whole:i}=e;return r>0&&i>=r?`Checked all ${S6(r)} files whole`:[r>0?`${S6(i)} of ${S6(r)} checked whole`:null,UAe(e,t,n)].filter(Boolean).join(` · `)||null}function UAe(e,t,n){let{wait:r,resumesAt:i,checking:a}=e;switch(r){case`notStarted`:return`Starts once you start the checks`;case`paused`:return`Paused`;case`waitingForWindow`:return i===null?`Waiting for its hours`:`Waiting until ${Es(i,n)}`;case`power`:return`Waiting until your ${t} is plugged in`}return a?.coverage===`whole`?a.perMinute?`${S6(a.perMinute)} a minute`:\"正在检查…\":e.analyzing?`Starts once Analyze Library has gone through every track`:a?.coverage===`window`?`Starts once every file's stretch is checked`:e.away.length>0?`Waiting until your ${t} is on the same network as ${rt(e.away)}`:r===`server`?`A server isn't responding, trying again in a few minutes`:null}",
      "function LAe(e){let t=e.reduce((e,t)=>e+t.tracks,0);if(t===0)return null;let n=Math.min(t,e.reduce((e,t)=>e+dI(t),0));return n>=t?`已检查全部 ${S6(t)} 首曲目`:`已检查 ${S6(n)} / ${S6(t)} 首曲目`}function dI(e){return e.byServer?Math.min(e.current,e.checked):e.checked}var RAe=`检查已暂停。`,zAe=`开始检查后，会读取每个文件 30 秒的片段，以发现由有损文件制成、已升频和填充的文件。`,BAe=`检查会读取每个文件的 30 秒片段，可发现由有损文件制成、已升频和填充的文件，但只能发现恰好落在该片段中的损坏。`;function VAe(e,t,n){let r=`在本地网络上，按分析速度进行${n?``:`，并等待你的 ${t} 接通电源`}`,i=e.filter(e=>e.bytes>0).map(e=>`来自 ${e.label} 的 ${mT(e.bytes)}`),a=`读取每个文件一次，以查找任意位置的损坏和校验和不匹配`;return i.length>0?`${a}：约 ${rt(i)}，${r}。`:`${a}，${r}。`}function HAe(e,t,n=Date.now()){let{tracks:r,whole:i}=e;return r>0&&i>=r?`已完整检查全部 ${S6(r)} 个文件`:[r>0?`${S6(i)} / ${S6(r)} 已完整检查`:null,UAe(e,t,n)].filter(Boolean).join(` · `)||null}function UAe(e,t,n){let{wait:r,resumesAt:i,checking:a}=e;switch(r){case`notStarted`:return`开始检查后启动`;case`paused`:return`已暂停`;case`waitingForWindow`:return i===null?`等待允许的时段`:`等待至 ${Es(i,n)}`;case`power`:return`等待你的 ${t} 接通电源`}return a?.coverage===`whole`?a.perMinute?`每分钟处理 ${S6(a.perMinute)} 个`:\"正在检查…\":e.analyzing?`「分析音乐库」处理完所有曲目后启动`:a?.coverage===`window`?`检查完每个文件的片段后启动`:e.away.length>0?`等待你的 ${t} 与 ${rt(e.away)} 连接到同一网络`:r===`server`?`有服务器未响应，几分钟后重试`:null}",
    ],
  ];
  let out = source;
  for (const [from, to] of patches) out = out.replace(from, to);
  out = out
    .replace('function HPe(e){return`+${e} more`}', 'function HPe(e){return`另有 ${e} 首`}')
    .replace('t&&r!==`None`?t.covers.slice(0,3):[]', 't&&r!==`无`?t.covers.slice(0,3):[]');
  return out;
}


// Text produced by runtime helpers and count/plural formatters is not visible
// to the first AST pass. Keep these structural replacements separated from the
// translation table so placeholders and internal enum values continue to work.
function localizeStartUi(source) {
  let out = source;
  const patch = (from, to) => { out = out.replace(from, to); };
  const patchAll = (from, to) => { out = out.replaceAll(from, to); };

  // Accounts, PIN prompts, household roles and sign-in explanations.
  patch('"aria-label":e.protected?`${e.title}, takes a PIN`:e.title',
    '"aria-label":e.protected?`${e.title}，需要 PIN 码`:e.title');
  patch('function KD(e){return e.replace(/^this\\b/,"这")}',
    'function KD(e){return({"this Mac":`这台 Mac`,"this PC":`这台 PC`,"this computer":`这台电脑`,"this iPad":`这台 iPad`,"this iPhone":`这台 iPhone`}[e]??e.replace(/^this\\b/,"这"))}');
  patch('In ${e.name}\'s Plex Home', '在 ${e.name} 的 Plex Home 中');
  patch('In a Plex Home', '在 Plex Home 中');
  patch('Your Plex library and settings stay on ${Vl()} for the next sign-in.',
    '你的 Plex 音乐库和设置会保留在 ${Vl()} 上，供下次登录使用。');
  patch('var GD={owner:`Owner`,member:`Member`,guest:`Guest`};',
    'var GD={owner:`所有者`,member:`成员`,guest:`访客`};');
  patch('var q9e={owner:`Owner`,member:`Member`,guest:`Guest`};',
    'var q9e={owner:`所有者`,member:`成员`,guest:`访客`};');
  patch('d=u?`your library`:`${a}\'s household`,f=[c&&GD[c]?`${GD[c]} of ${d}`:`In ${d}`,i?`${l} paired ${CSe(i.pairedAt,n)}`:null]',
    'd=u?`你的音乐库`:`${a} 的家庭`,f=[c&&GD[c]?`${GD[c]} · ${d}`:`位于 ${d}`,i?`${l} · 配对日期 ${CSe(i.pairedAt,n)}`:null]');
  patch('where:u?`Your library · on ${l}`:`${a} · OpAmp Server`',
    'where:u?`你的音乐库 · 位于 ${l}`:`${a} · OpAmp Server`');
  patch('kept:u?`Your library and your settings stay on ${l} for the next sign-in.`:`${a}\'s library and your settings stay on ${l} for the next sign-in.`',
    'kept:u?`你的音乐库和设置会保留在 ${l} 上，供下次登录使用。`:`${a} 的音乐库和你的设置会保留在 ${l} 上，供下次登录使用。`');
  patch('label:`Remove ${KD(l)} from ${a}`,description:`${a} forgets ${l}. To sign in again, you\'ll pair with the code from ${a}\'s log, or its owner\'s approval.`',
    'label:`从 ${a} 中移除 ${KD(l)}`,description:`${a} 将忘记 ${l}。如需再次登录，请使用 ${a} 日志中的代码配对，或由所有者批准。`');
  patch('function uoe(e){let t=Math.max(1,Math.ceil(e/60));return`${t} ${t===1?`minute`:`minutes`}`}',
    'function uoe(e){let t=Math.max(1,Math.ceil(e/60));return`${t} 分钟`}');
  patchAll('Too many wrong PINs. Try again in ${uoe(t)}.', 'PIN 码错误次数过多，请在 ${uoe(t)}后重试。');
  patchAll('Too many wrong PINs. Try again later.', 'PIN 码错误次数过多，请稍后重试。');
  patchAll('That isn\'t the PIN. ${t} ${t===1?`try`:`tries`} left.',
    'PIN 码不正确，还剩 ${t} 次机会。');
  patchAll('Enter the PIN.', '请输入 PIN 码。');
  patchAll('super(`Wrong PIN`)', 'super(`PIN 码错误`)');
  patchAll('Error(`Couldn\'t switch to ${t.title}: ${e}`)',
    'Error(`无法切换到 ${t.title}：${e}`)');
  patchAll('`That isn\'t your current PIN`', '`当前 PIN 码不正确`');
  patchAll('That isn\'t your current PIN.', '当前 PIN 码不正确。');
  patchAll('Asked for before switching to ${e.title}', '切换到 ${e.title} 前要求输入');
  patchAll('`Asked for before another profile listens as you on ${t}`',
    '`另一位用户档案在 ${t} 上以你的身份收听前需要输入`');
  patchAll('`Asked for before a profile listens as ${d.trim()||`them`} on ${t}`',
    '`某个用户档案在 ${t} 上以 ${d.trim()||`他人`} 的身份收听前需要输入`');
  patchAll('This device isn\'t signed in to ${e.name} any more.',
    '此设备已不再登录 ${e.name}。');
  patchAll('From ${n}', '来自 ${n}');
  patchAll('all libraries', '全部音乐库');
  patchAll('Has ${rt(i.has)}', '拥有 ${rt(i.has)}');
  patchAll('Not the ${V5(i.namesake)} you share with: another Plex account',
    '不是你向其分享的 ${V5(i.namesake)}：对方是另一个 Plex 账户');
  patchAll('They asked on your profile card\'s page. Share shows what they\'d get of your music on ${rt(h)} before it invites them.',
    '对方通过你的个人资料卡页面提出申请。「共享」会在发出邀请前显示对方将获得你在 ${rt(h)} 上的哪些音乐。');
  patchAll('`its owner`', '`所有者`');
  patchAll('confirmLabel:t?"移除":`Leave Server`', 'confirmLabel:t?"移除":`离开服务器`');

  // Dates, region names, numbers and storage/collection counts.
  patch('function S6(e){return new Intl.NumberFormat(Mt()).format(e)}',
    'function S6(e){return new Intl.NumberFormat(`zh-CN`).format(e)}');
  patch('function to(e){try{return new Intl.DisplayNames([Mt()??navigator.language],{type:`region`}).of(e)??e}catch{return e}}',
    'function to(e){try{return new Intl.DisplayNames([`zh-CN`],{type:`region`}).of(e)??e}catch{return e}}');
  patchAll('Intl.DisplayNames([`en-US`],{type:`language`}', 'Intl.DisplayNames([`zh-CN`],{type:`language`}');
  patchAll('Intl.DisplayNames([`en-US`],{type:`region`}', 'Intl.DisplayNames([`zh-CN`],{type:`region`}');
  patch('$W={XW:`Worldwide`,XE:`Europe`,XU:null,XC:`Czechoslovakia`,XG:`East Germany`,DD:`East Germany`,SU:`Soviet Union`,YU:`Yugoslavia`,CS:`Serbia and Montenegro`}',
    '$W={XW:`全球`,XE:`欧洲`,XU:null,XC:`捷克斯洛伐克`,XG:`东德`,DD:`东德`,SU:`苏联`,YU:`南斯拉夫`,CS:`塞尔维亚和黑山`}');
  patch('children:[(E??P.length).toLocaleString(),` `,(E??P.length)===1?`album`:`albums`]',
    'children:[(E??P.length).toLocaleString()," 张专辑"]');
  patch('children:[(g??w.length).toLocaleString(),` `,(g??w.length)===1?`artist`:`artists`]',
    'children:[(g??w.length).toLocaleString()," 位艺人"]');
  patch('children:[(u??y.length).toLocaleString(),` `,(u??y.length)===1?`track`:`tracks`]',
    'children:[(u??y.length).toLocaleString()," 首曲目"]');
  patch('children:[t.length.toLocaleString(),` `,t.length===1?`label`:`labels`]',
    'children:[t.length.toLocaleString()," 个厂牌"]');
  patch('children:[n.length.toLocaleString(),` `,n.length===1?`audiobook`:`audiobooks`]',
    'children:[n.length.toLocaleString()," 本有声书"]');
  patch('children:[r.length.toLocaleString(),` `,r.length===1?`author`:`authors`]',
    'children:[r.length.toLocaleString()," 位作者"]');
  patch('e.leafCount,` `,e.leafCount===1?`chapter`:`chapters`',
    'e.leafCount," 章"');
  patch('e.length,` `,e.length===1?`chapter`:`chapters`', 'e.length," 章"');
  patch('c.length>0&&` \\u2022 ${c.length} ${c.length===1?`chapter`:`chapters`}`',
    'c.length>0&&` \\u2022 ${c.length} 章`');
  patch('typeLabel:`Author`', 'typeLabel:`作者`');
  patch('children:[u,` `,u===1?`audiobook`:`audiobooks`]',
    'children:[u," 本有声书"]');
  patch('subtitle:`${e.albumCount} ${e.albumCount===1?`album`:`albums`}`',
    'subtitle:`${e.albumCount} 张专辑`');
  patch('k=[`${O} ${O===1?`album`:`albums`}`,D>0&&`${D} ${D===1?`track`:`tracks`}`]',
    'k=[`${O} 张专辑`,D>0&&`${D} 首曲目`]');
  patch('meta:`Record Label · ${k}`', 'meta:`唱片公司 · ${k}`');
  patch('function cp(e,t,n){return[Cle(e),`${e.trackCount} ${e.trackCount===1?`track`:`tracks`}`,sp(e,t,n)].filter(Boolean).join(` · `)}',
    'function cp(e,t,n){return[Cle(e),`${e.trackCount} 首曲目`,sp(e,t,n)].filter(Boolean).join(` · `)}');
  patch('var Vre={album:[`album`,`albums`],artist:[`artist`,`artists`],track:[`track`,`tracks`]};function fo(e){let[t,n]=Vre[e.kind];return`${e.itemCount.toLocaleString()} ${e.itemCount===1?t:n}`}',
    'var Vre={album:`张专辑`,artist:`位艺人`,track:`首曲目`};function fo(e){let t=Vre[e.kind]??`首曲目`;return`${e.itemCount.toLocaleString()} ${t}`}');
  patchAll('`Track Collection`', '`曲目收藏集`');
  patchAll('if(e.smart)return`Smart · ${fo(e)}`', 'if(e.smart)return`智能 · ${fo(e)}`');
  patch('u&&u.trackCount>0&&`${u.trackCount.toLocaleString()} ${u.trackCount===1?`track`:`tracks`}`',
    'u&&u.trackCount>0&&`${u.trackCount.toLocaleString()} 首曲目`');
  patch('var _J={week:`This week`,month:`This month`,all:`All`};',
    'var _J={week:`本周`,month:`本月`,all:`全部`};');
  patch('let r=[`${t.plays} ${t.plays===1?`play`:`plays`}`,`${t.artists} ${t.artists===1?`artist`:`artists`}`,t.topArtist?`mostly ${t.topArtist}`:null]',
    'let r=[`${t.plays} 次播放`,`${t.artists} 位艺人`,t.topArtist?`主要是 ${t.topArtist}`:null]');
  patch('ge=e=>`${e.toLocaleString()} ${e===1?`play`:`plays`}`,_e=e=>`${e} ${e===1?`artist`:`artists`}`',
    'ge=e=>`${e.toLocaleString()} 次播放`,_e=e=>`${e} 位艺人`');
  patchAll('e?`Nothing played ${_J[o].toLowerCase()}`:"暂无播放历史"',
    'e?`${_J[o]}没有播放记录`:"暂无播放历史"');
  patch('Tt=[["流派",wt(ee?.Genre?.slice(0,3))],[`Style`,wt(ee?.Style?.slice(0,4))],["从",nG(ee?.Country?.map(e=>e.tag)??[]).join(`, `)]]',
    'Tt=[["流派",wt(ee?.Genre?.slice(0,3))],[`风格`,wt(ee?.Style?.slice(0,4))],["来自",nG(ee?.Country?.map(e=>e.tag)??[]).join(`, `)]]');
  patchAll('Tt.push([`In Your Library`,xt])', 'Tt.push([`音乐库内有`,xt])');
  patchAll('l?`${u} 年最常听的曲目`:`From ${u}`', 'l?`${u} 年最常听的曲目`:`来自 ${u}`');
  patch('n(p,`Favorite`),n(m,"最近播放"),n(f.data??[],`Popular`)',
    'n(p,`收藏夹`),n(m,"最近播放"),n(f.data??[],`热门`)');
  patch('kme={genre:"流派",style:`Style`,mood:`Mood`,country:"国家或地区",collection:"收藏集",similar:`Similar`}',
    'kme={genre:"流派",style:`风格`,mood:`情绪`,country:"国家或地区",collection:"收藏集",similar:`相似`}');
  patch('children:`Mono`', 'children:`单声道`');
  patch('children:`Run a Command on ${c?`It`:s} Instead`',
    'children:`改为在 ${c?`它`:s} 上运行命令`');
  patch('children:`Don’t have one? Get OpAmp Server for Mac`',
    'children:`还没有？下载 Mac 版 OpAmp Server`');

  // Settings: analysis, storage, AI, external services and editable metadata.
  patchAll('A server isn\'t responding, trying again in a few minutes',
    '有服务器未响应，几分钟后重试');
  patchAll('function R6e(e,t){if(!e||e.albumsInScope<=0)return null;let n=e.albumsInScope===1?`album`:`albums`;if(e.lookedUp>=e.albumsInScope)return`Looked up ${S6(e.albumsInScope)} ${n}`;let r=`Looked up ${S6(e.lookedUp)} of ${S6(e.albumsInScope)} ${n}`;return t?r:`${r}, as you open and play them`}',
    'function R6e(e,t){if(!e||e.albumsInScope<=0)return null;if(e.lookedUp>=e.albumsInScope)return`已查找 ${S6(e.albumsInScope)} 张专辑`;let n=`已查找 ${S6(e.lookedUp)} / ${S6(e.albumsInScope)} 张专辑`;return t?n:`${n}，打开或播放时会继续查找`}');
  patchAll('${t.name} is ${t.onlyScheme} only', '${t.name} 仅提供${t.onlyScheme==="light"?"浅色":"深色"}外观');
  patch('var rZe=re?`Wikipedia, Wikimedia Commons, fanart.tv and Discogs`:`Wikipedia, Wikimedia Commons and Discogs`;',
    'var rZe=re?`Wikipedia、Wikimedia Commons、fanart.tv 和 Discogs`:`Wikipedia、Wikimedia Commons 和 Discogs`;');
  patch('u===1?"1 张专辑将不再推荐":`${u} albums won\'t be suggested again`',
    'u===1?"1 张专辑将不再推荐":`${u} 张专辑将不再推荐`');
  patchAll('`${r}, from your Mac\\\'s location`', '`${r}，来自你 Mac 的位置`');
  patchAll('e.trackCount,` `,e.trackCount===1?`track`:`tracks`',
    'e.trackCount.toLocaleString()," 首曲目"');
  patchAll('VZ(i.imageCount),` `,i.imageCount===1?`cover`:`covers`',
    'VZ(i.imageCount)," 张封面"');
  patchAll('`Used ${t-e<Ytt?n.toLowerCase():n}`', '`上次使用：${t-e<Ytt?n.toLowerCase():n}`');
  patchAll('function Ztt(e){return rt(e.map(e=>e.name))}', 'function Ztt(e){return e.map(e=>e.name).join(` 和 `)}');
  patchAll('`Quit and reopen ${Ztt(e.found.filter(e=>e.id===`chatgptApp`||e.id===`codex`))} to use OpAmp.`',
    '`退出并重新打开 ${Ztt(e.found.filter(e=>e.id===`chatgptApp`||e.id===`codex`))} 即可使用 OpAmp。`');
  patchAll('`On ${r.profile.name}\'s profile`', '`在 ${r.profile.name} 的用户档案中`');
  patchAll('`OpAmp was taken out of ${t.length>0?rt(t):e.name}\'s settings. Switch it off and on to put it back.`',
    '`OpAmp 已从 ${t.length>0?rt(t):e.name} 的设置中移除。关闭后重新开启即可恢复。`');
  patchAll('`In the ChatGPT app, ask in a Codex thread. Its chats run in OpenAI\'s cloud and can\'t reach OpAmp.`',
    '`请在 ChatGPT 应用中的 Codex 会话里提出请求。ChatGPT 会话在 OpenAI 云端运行，无法访问 OpAmp。`');
  patchAll('`Quit and reopen Claude to use OpAmp there; Claude Code has it in new sessions.`',
    '`退出并重新打开 Claude，即可在那里使用 OpAmp；Claude Code 的新会话已可使用。`');
  patchAll('`${t} withdrew it`', '`${t} 已撤回`');
  patchAll('`Failed: ${e.note}`', '`失败：${e.note}`');
  patchAll('`${n} answers with your API key.`', '`${n} 会使用你的 API 密钥回答。`');
  patchAll('`${n} answers through ${KZ[e].cli} on this computer, on your ${n} plan.`',
    '`${n} 会在本机通过 ${KZ[e].cli} 使用你的 ${n} 方案回答。`');
  patchAll('`${n} answers on this computer: nothing leaves it.`',
    '`${n} 在本机回答，数据不会离开此电脑。`');
  patchAll('`${n} needs an API key${KZ[e]&&re?` or ${KZ[e].cli} on this computer`:``}.`',
    '`${n} 需要 API 密钥${KZ[e]&&re?`，或在本机使用 ${KZ[e].cli}`:``}。`');
  patchAll('aria-label:`允许${e.name}使用 OpAmp`', 'aria-label:`允许 ${e.name} 使用 OpAmp`');
  patchAll('`${t.name}, from your Mac\'s location`'.replace('t.name','i.name'),
    '`${i.name}，来自你 Mac 的位置`');
  patch('aria-label:`ListenBrainz user token for ${e.label}`', 'aria-label:`用于 ${e.label} 的 ListenBrainz 用户令牌`');

  // Context menu and inline file actions.
  patch('lN=ie?`Show in File Explorer`:`Show in Finder`',
    'lN=ie?`在文件资源管理器中显示`:`在访达中显示`');
  patchAll('Remove %% Tracks from Collection', '从收藏集移除 %% 首曲目');
  patchAll('Remove %% Tracks from Offline', '将 %% 首曲目从离线内容移除');
  patchAll('Make %% Tracks Available Offline', '将 %% 首曲目设为可离线播放');
  patchAll('Play "%%" from %%', '从 %% 播放“%%”');
  patchAll('Open %%, which has "%%"', '打开包含“%%”的 %%');
  patchAll('Have Lidarr download the album "%%" by %% is on',
    '让 Lidarr 下载包含“%%”的专辑，艺人为 %%');
  patchAll('Half: there are two beats for every one in the music (%% BPM)',
    '半拍：音乐每有一拍，实际包含两拍（%% BPM）');
  patchAll('Double: the music has a beat between each pair (%% BPM)',
    '双拍：音乐每两拍之间还有一拍（%% BPM）');
  patchAll('Other covers (${Ke.length})', '其他封面（${Ke.length}）');
  patchAll('\"%%\" has been deleted', '已删除“%%”');
  patchAll('\"%%\" added to \"%%\"', '已将“%%”添加到“%%”');
  patchAll('%% has been turned off', '%% 已关闭');
  patchAll('%% is now managing your queue', '现在由 %% 管理你的队列');
  patchAll('Track transitions: %%', '曲目衔接：%%');
  patchAll('Download to %%', '下载到 %%');

  // Connection and playback errors that surface as notices.
  patchAll('`No internet connection`', '`无互联网连接`');
  patchAll('`Reconnecting to ${i.length>0?rt(i):`server`}…`',
    '`正在重新连接 ${i.length>0?rt(i):`服务器`}…`');
  patchAll('%% isn\'t connected to %% right now. If it\'s restarting, it\'s back in a moment',
    '%% 目前未连接到 %%。如果正在重启，稍后就会恢复');
  patchAll('%% isn\'t answering on this network right now. If it\'s restarting, it\'s back in a moment',
    '%% 目前在此网络上无响应。如果正在重启，稍后就会恢复');
  patchAll('`Connected to %%, but OpAmp couldn\'t find the files there.`',
    '`已连接到 %%，但 OpAmp 在那里找不到文件。`');
  patchAll('`Stream unavailable`', '`无法播放流媒体`');
  patchAll('`${e} is not available.`', '`${e} 当前不可用。`');
  patchAll('`Could not connect to ${t}. Playing locally instead.`',
    '`无法连接到 ${t}，改为在本机播放。`');
  patchAll('`Could not play on ${t}. Playing locally instead.`',
    '`无法在 ${t} 上播放，改为在本机播放。`');

  return out;
}


function localizeRuntimeUi(source, assetName) {
  const isStart = /\/assets\/start-[^/]+\.js$/.test(assetName);
  const isSettingRow = /\/assets\/SettingRow-[^/]+\.js$/.test(assetName);
  const isThemes = /\/assets\/themes-[^/]+\.js$/.test(assetName);
  const isWorldGlobe = /\/assets\/WorldGlobe-[^/]+\.js$/.test(assetName);
  let out = source;
  if (isThemes) out = localizeThemeUi(out);
  if (isSettingRow) out = localizeSettingRowUi(out);
  if (isWorldGlobe) out = localizeWorldGlobeUi(out);
  if (isStart) {
    out = localizeHealthUi(out);
    out = localizeStartUi(out);
  }
  return out;
}


function replaceRequired(source, from, to, label) {
  if (!source.includes(from)) {
    throw new Error(`[opamp-enhance] ${label} pattern not found; refusing to build a half-patched app`);
  }
  // Use a replacer function: a string replacement would interpret `$$`, `$&`,
  // `` $` ``, `$'` and `$n` inside `to`. Minified 0.4.8 code legitimately
  // contains `$$` identifiers, and silently collapsing them breaks the app.
  return source.replace(from, () => to);
}

// Detect which OpAmp build a start bundle came from. 0.4.8 removed the
// frontend NativeMediaControls class (media keys / Dock events now live in the
// native layer) and renamed every minified symbol.
function isOpAmp048(source) {
  return source.includes('function fhe(){let e=!0,t=(t,n)=>p(t,({payload:t})=>{e&&n(t)}),n=[t(`applescript-command`');
}

const CONTROL_BRIDGE_047 = 'globalThis.__opampControlBridge={command(a,v){try{const s=X.getState(),b=s.status,t=s.currentTrack?.id??null;if(a===`play`)s.play();else if(a===`pause`)s.pause();else if(a===`toggle`)s.togglePlayPause();else if(a===`next`)s.next();else if(a===`previous`)s.previous();else if(a===`seek`)s.seek(v);else return JSON.stringify({ok:!1,action:a,error:`unknown_action`});const n=X.getState();return JSON.stringify({ok:!0,action:a,statusBefore:b,statusAfter:n.status,trackBefore:t,trackAfter:n.currentTrack?.id??null,startsPaused:n.startsPaused??null})}catch(e){return JSON.stringify({ok:!1,action:a,error:String(e?.message??e)})}}}';
const CONTROL_BRIDGE_048 = CONTROL_BRIDGE_047.replaceAll('X.getState()', 'Y.getState()');

// Make the native media-control bridge await listener registration before the
// app reports startup complete. Cold-start Dock clicks can otherwise arrive
// before Tauri has attached its applescript-command listener and be dropped.
function fixNativeMediaControls(source) {
  let out = source;
  if (isOpAmp048(out)) {
    // 0.4.8 dropped the frontend media-control class, so there is no listener
    // readiness to gate. The Dock hover panel still needs a way to drive the
    // player, so expose the store through the same global bridge contract.
    return replaceRequired(out,
      'function fhe(){let e=!0,t=(t,n)=>p(t,({payload:t})=>{e&&n(t)}),n=[t(`applescript-command`',
      `${CONTROL_BRIDGE_048};function fhe(){let e=!0,t=(t,n)=>p(t,({payload:t})=>{e&&n(t)}),n=[t(\`applescript-command\``,
      'frontend control bridge');
  }
  out = replaceRequired(out,
    "return Promise.all(n).then(()=>console.log(`[NativeMediaControls] Initialized and listening for events`)).catch(e=>console.error(`[NativeMediaControls] Failed to initialize:`,e)),()=>{",
    "return this.ready=Promise.all(n).then(()=>console.log(`[NativeMediaControls] Initialized and listening for events`)).catch(e=>console.error(`[NativeMediaControls] Failed to initialize:`,e)),()=>{",
    'NativeMediaControls readiness');
  // Tauri's cold-start play/pause event can be accepted by the native command
  // without reaching an initialized media listener. Expose the player store
  // directly so the Dock panel can invoke the same action as the in-app button.
  out = replaceRequired(out,
    'function v6e(){U4.setCallbacks({onPlay:',
    `function v6e(){${CONTROL_BRIDGE_047},U4.setCallbacks({onPlay:`,
    'frontend control bridge');
  out = replaceRequired(out,
    "xS=us.init().catch(e=>console.error(`[AppServices] Couldn't listen to the engine:`,e));let e=[vie(wce),v6e(),Y2e(),T6e(),M6e(),N6e(),eye()];",
    "xS=us.init().catch(e=>console.error(`[AppServices] Couldn't listen to the engine:`,e));let e=[vie(wce),v6e(),Y2e(),T6e(),M6e(),N6e(),eye()];xS=Promise.all([xS,Promise.race([U4.ready??Promise.resolve(),new Promise(r=>setTimeout(r,5000))])]).then(()=>{}).catch(r=>console.error(`[Main] Native media controls readiness failed:`,r));",
    'AppServices listener startup');
  return out;
}

// OpAmp's hidden-Image preloader can leave a stale failure or mount a second
// request after its timeout. Let the visible <img> load directly, wait for the
// native artwork servers to be registered, decode eagerly, and retry transient
// errors without touching the cached files.
function fixImagePipeline(source) {
  const is048 = isOpAmp048(source);
  // Only the minified helper names differ between the two builds.
  const oldHook = is048
    ? 'i;i=!e||!j6e(e)?`ready`:n?.url===e?n.ok?`ready`:`failed`:M6e(e)?`ready`:`waiting`'
    : 'i;i=!e||!S_e(e)?`ready`:n?.url===e?n.ok?`ready`:`failed`:C_e(e)?`ready`:`waiting`';
  const directHook = oldHook.replace('i;i=!e||', 'i;i=!0||!e||');
  if (!source.includes(oldHook)) {
    throw new Error('[opamp-enhance] artwork preload hook pattern not found');
  }
  let out = source
    .replace(oldHook, directHook)
    .replaceAll('loading:`lazy`', 'loading:`eager`');
  const startup = is048
    ? 'Promise.all([qoe(),mf(),ct(),Se?rJe():void 0,_Je()]).then(async()=>{let t;if($$(t),'
    : 'Promise.all([Soe(),_l(),Ue(),re?udt():void 0,Edt()]).then(async()=>{let t;if(Idt(t),';
  // 0.4.8 has no frontend media-control readiness promise to await.
  const readyStartup = is048
    ? startup.replace('let t;if(', 'let t;globalThis.__opampNativeControlsReady=!0;if(')
    : startup.replace('let t;if(', 'let t;globalThis.__opampNativeControlsReady=!0;await Promise.race([E_e(),new Promise(r=>setTimeout(r,5000))]);if(');
  out = replaceRequired(out, startup, readyStartup, 'main startup readiness');
  const failure = is048
    ? '}).catch(t=>{console.error(`[Main] App initialization failed:`,t),$$(),Se&&setTimeout(()=>{e().show()},50)});'
    : '}).catch(t=>{console.error(`[Main] App initialization failed:`,t),Idt(),re&&setTimeout(()=>{e().show()},50)});';
  const failureReady = is048
    ? '}).catch(t=>{console.error(`[Main] App initialization failed:`,t),$$(),globalThis.__opampNativeControlsReady=!0,Se&&setTimeout(()=>{e().show()},50)});'
    : '}).catch(t=>{console.error(`[Main] App initialization failed:`,t),Idt(),globalThis.__opampNativeControlsReady=!0,re&&setTimeout(()=>{e().show()},50)});';
  out = replaceRequired(out, failure, failureReady, 'main startup error readiness');
  out += `
;(function installArtworkRetry(){
  if(globalThis.__opampArtworkRetryInstalled)return;
  globalThis.__opampArtworkRetryInstalled=true;
  const attempts=new WeakMap();
  function retry(image,event){
    guard.stats.errors++;
    const original=image.getAttribute('src')||'';
    if(!/^(?:artwork:|https?:)/i.test(original))return;
    const count=attempts.get(image)||0;
    if(count>=2)return;
    attempts.set(image,count+1);
    guard.stats.retries++;
    event.stopImmediatePropagation();
    event.preventDefault();
    let target=original;
    try{const url=new URL(original);url.searchParams.set('_opamp_retry',String(count+1));target=url.href}catch{}
    setTimeout(()=>{
      if(!image.isConnected)return;
      image.removeAttribute('src');
      requestAnimationFrame(()=>{if(image.isConnected)image.src=target});
    },count===0?350:900);
  }
  window.addEventListener('error',event=>{
    const image=event.target;
    if(image instanceof HTMLImageElement)retry(image,event);
  },true);

  // On Intel Macs WKWebView can keep a decoded image in a stale compositor
  // tile: naturalWidth/decode() are valid, yet the visible tile remains black
  // until that element is repainted. Nudge each visible image through a
  // visually imperceptible opacity change for a short settle window. Newly
  // mounted images (including context-menu previews and player art) and images
  // scrolled into view automatically get a fresh settle window.
  const originalInlineOpacity=new WeakMap();
  const guardOwnedOpacity=new WeakSet();
  const guardedListeners=new WeakSet();
  const guard={tick:0,visibleImages:new Set(),remaining:new WeakMap(),observers:new Set(),stats:{errors:0,retries:0,enrollments:0,repaints:0}};
  globalThis.__opampArtworkGuard=guard;
  function eligible(image){
    if(!(image instanceof HTMLImageElement)||!image.isConnected)return false;
    if(!image.complete||image.naturalWidth<=0||image.naturalHeight<=0)return false;
    const inline=image.style.opacity;
    if(inline&&inline!=='0.999'&&Number(inline)<0.99)return false;
    const rect=image.getBoundingClientRect();
    if(rect.width<=0||rect.height<=0||rect.right<=0||rect.bottom<=0||rect.left>=innerWidth||rect.top>=innerHeight)return false;
    const computed=getComputedStyle(image);
    return computed.display!=='none'&&computed.visibility!=='hidden'&&Number(computed.opacity)>=0.99;
  }
  function restoreOpacity(image){
    if(!guardOwnedOpacity.has(image))return;
    if(image.style.opacity==='0.999'){
      const original=originalInlineOpacity.get(image);
      if(original)image.style.opacity=original;
      else image.style.removeProperty('opacity');
    }
    guardOwnedOpacity.delete(image);originalInlineOpacity.delete(image);
  }
  function nudge(image,dim){
    if(dim){
      if(!guardOwnedOpacity.has(image)){
        originalInlineOpacity.set(image,image.style.opacity);
        guardOwnedOpacity.add(image);
      }
      image.style.opacity='0.999';
      image.getBoundingClientRect();
      guard.stats.repaints++;
    }else if(guardOwnedOpacity.has(image)){
      restoreOpacity(image);
      guard.stats.repaints++;
    }
  }
  function enroll(image,cycles=40){
    if(!(image instanceof HTMLImageElement))return;
    if(!image.hasAttribute('decoding'))image.setAttribute('decoding','sync');
    if(image.loading==='lazy')image.loading='eager';
    const current=guard.remaining.get(image)||0;
    if(cycles>current)guard.stats.enrollments++;
    guard.remaining.set(image,Math.max(current,cycles));
    guard.visibleImages.add(image);
  }
  function observeImage(image){
    if(!(image instanceof HTMLImageElement)||!image.isConnected)return;
    if(!image.hasAttribute('decoding'))image.setAttribute('decoding','sync');
    if(image.loading==='lazy')image.loading='eager';
    watchIntersection(image);
    if(!guardedListeners.has(image)){
      guardedListeners.add(image);
      image.addEventListener('load',()=>{
        enroll(image);
        if(typeof image.decode==='function')image.decode().then(()=>enroll(image,40),()=>{});
      },{passive:true});
      image.addEventListener('error',()=>enroll(image,4),{passive:true});
    }
    if(image.complete&&image.naturalWidth>0)enroll(image);
  }
  function scan(node){
    if(node instanceof HTMLImageElement)observeImage(node);
    else if(node instanceof Element)for(const image of node.querySelectorAll('img'))observeImage(image);
  }
  function rearmNearest(node,cycles=16){
    let current=node;
    for(let depth=0;current&&current!==document.documentElement&&depth<4;depth++,current=current.parentElement){
      if(current instanceof HTMLImageElement){enroll(current,cycles);return;}
      const images=current.querySelectorAll?.('img');
      if(images&&images.length>0&&images.length<=8){for(const image of images)enroll(image,cycles);return;}
    }
  }
  const mutationObserver=new MutationObserver(records=>{
    for(const record of records){
      if(record.type==='attributes'){
        if(record.target instanceof HTMLImageElement){observeImage(record.target);enroll(record.target);}
      }else{
        for(const node of record.addedNodes)scan(node);
      }
    }
  });
  mutationObserver.observe(document.documentElement,{childList:true,subtree:true,attributes:true,attributeFilter:['src','srcset','loading']});

  const intersectionObserver=new IntersectionObserver(entries=>{
    for(const entry of entries){
      const image=entry.target;
      if(entry.isIntersecting&&image.complete&&image.naturalWidth>0)enroll(image);
    }
  });
  const intersectionSeen=new WeakSet();
  function watchIntersection(image){
    if(intersectionSeen.has(image))return;
    intersectionSeen.add(image);intersectionObserver.observe(image);
  }
  // Observe every image (including future ones) without relying only on rect
  // checks: scrolling and route transitions re-arm the settle window.
  scan(document.documentElement);

  setInterval(()=>{
    guard.tick++;
    for(const image of [...guard.visibleImages]){
      if(!image.isConnected){restoreOpacity(image);guard.visibleImages.delete(image);guard.remaining.delete(image);continue;}
      if(!eligible(image)){if((guard.tick&1)===0)nudge(image,false);continue;}
      if((guard.tick&1)===0)nudge(image,true);else nudge(image,false);
      const left=(guard.remaining.get(image)||0)-1;
      if(left<=0){restoreOpacity(image);guard.remaining.delete(image);guard.visibleImages.delete(image);}
      else guard.remaining.set(image,left);
    }
  },250);
  for(const eventName of ['focus','pageshow','visibilitychange','resize'])window.addEventListener(eventName,()=>{
    if(document.hidden)return;
    for(const image of document.images){observeImage(image);enroll(image,24);}
  },{passive:true});
  for(const eventName of ['transitionend','animationend'])window.addEventListener(eventName,event=>rearmNearest(event.target,20),true);
  window.addEventListener('contextmenu',event=>rearmNearest(event.target,24),true);
  window.addEventListener('pointerover',event=>rearmNearest(event.target,16),{passive:true,capture:true});
})();
`;
  return out;
}

module.exports = function translate(source, dictionary, used, settingsDictionary, assetName = '') {
  const isMain = /\/assets\/start-[^/]+\.js$/.test(assetName);
  const isSettings = /\/assets\/SettingRow-[^/]+\.js$/.test(assetName);
  const uiProperties = isMain || isSettings ? expandedUiProperties : baseUiProperties;
  const edits = [];
  const tree = acorn.parse(source, {ecmaVersion: 'latest', sourceType: 'module'});
  const parents = [];
  const settingsStart = source.indexOf('When the Track Changes');
  const settingsEnd = source.indexOf('Back to ${m.backTo');
  const standalone = new Set([
    'Auto follows the system', 'Analyzing', 'Turned off', 'Running', 'Not running',
    'Testing…', 'Connected as ', 'Last synced: ', 'Track Gain', 'Album Gain',
    'Like', 'Unlike', 'Beat Match', 'Per Track', 'Per Album',
  ]);
  function isSettingsText(node, text) {
    return settingsStart >= 0 && node.start >= settingsStart - 15000 &&
      node.end <= settingsEnd + 3500 && settingsDictionary.has(text) &&
      (text.length >= 20 || standalone.has(text));
  }
  function quoteTemplatePart(part) {
    return JSON.stringify(part).slice(1, -1)
      .replaceAll('`', '\\`').replaceAll('${', '\\${');
  }
  function walk(node) {
    if (node.type === 'TemplateLiteral' && node.expressions.length > 0) {
      const signature = node.quasis.map(part => part.value.cooked).join('%%');
      const translated = settingsDictionary.get(signature);
      const parts = translated?.split('%%');
      if (parts?.length === node.quasis.length &&
          (isDisplay(node, parents, uiProperties) || isSettingsText(node, signature) ||
           (isMain && isHumanValue(node, parents)))) {
        node.quasis.forEach((part, index) => {
          edits.push([part.start, part.end, quoteTemplatePart(parts[index])]);
        });
        used.add(signature);
      }
    }
    if (node.type === 'Literal' || (node.type === 'TemplateLiteral' && node.expressions.length === 0)) {
      const original = node.type === 'Literal' ? node.value : node.quasis[0].value.cooked;
      const translation = dictionary.get(original);
      const parent = parents.at(-1);
      if (translation && (isDisplay(node, parents, uiProperties) || isSettingsText(node, original) || (isMain && isHumanValue(node, parents)) ||
          (anywhere.has(original) && !(parent?.type === 'Property' && parent.key === node)))) {
        edits.push([node.start, node.end, JSON.stringify(translation)]);
        used.add(original);
        if (!(isDisplay(node, parents, uiProperties) || isSettingsText(node, original) || anywhere.has(original))) {
          globalThis.__humanValuePositions?.push({start: node.start, original});
        }
      } else if (!translation && globalThis.__opampMissing && typeof original === 'string' &&
          (isDisplay(node, parents, uiProperties) || (isMain && isHumanValue(node, parents)))) {
        // Coverage audit only: the translator considered this a visible label
        // but the dictionary has no entry for it. Never affects the build.
        globalThis.__opampMissing.add(original);
      }
    }
    parents.push(node);
    for (const value of Object.values(node)) {
      if (Array.isArray(value)) {
        for (const element of value) {
          if (element?.type) walk(element);
        }
      } else if (value?.type) walk(value);
    }
    parents.pop();
  }
  walk(tree);
  let cursor = 0;
  const result = [];
  for (const [start, end, translation] of edits.sort((a, b) => a[0] - b[0])) {
    result.push(source.slice(cursor, start), translation);
    cursor = end;
  }
  result.push(source.slice(cursor));
  const dynamic = new Map([
    ['${n} minutes ago', '${n} 分钟前'],
    ['${r} hours ago', '${r} 小时前'],
    ['${i} days ago', '${i} 天前'],
    ['Sign Out of ${e.signOutOf}', '退出 ${e.signOutOf}'],
    ['Your top from ${u}', '${u} 年最常听的曲目'],
    ['${p} year${p===1?``:`s`} ago today', '${p} 年前的今天'],
    ['${Math.floor(t/6e4)} minutes ago', '${Math.floor(t/6e4)} 分钟前'],
    ['${Math.floor(t/36e5)} hours ago', '${Math.floor(t/36e5)} 小时前'],
    ['${Math.floor(t/864e5)} days ago', '${Math.floor(t/864e5)} 天前'],
  ]);
  let localized = result.join('');
  for (const [original, translation] of dynamic) {
    const target = '`' + original + '`';
    if (localized.includes(target)) {
      used.add(original);
      localized = localized.replaceAll(target, '`' + translation + '`');
    }
  }
  localized = localized.replace(/new Intl\.RelativeTimeFormat\((?:void 0|undefined|\x60en(?:-US)?\x60|"en(?:-US)?")/g, 'new Intl.RelativeTimeFormat("zh-CN"');
  localized = localizeCreditHelpers(localized);
  localized = localizeRuntimeUi(localized, assetName);
  if (/\/assets\/start-[^/]+\.js$/.test(assetName)) {
    localized = fixNativeMediaControls(localized);
    localized = fixImagePipeline(localized);
  }
  return {localized, count: edits.length};
};
