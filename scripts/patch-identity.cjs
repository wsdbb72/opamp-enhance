#!/usr/bin/env node
'use strict';

// 宇宙音乐：把后端上报给 Plex 的客户端身份改成品牌名。
//
// 改动两处后端逻辑（前端拿到的设备信息与后端自己发出的 Plex 请求头）：
//   1. 设备信息构造函数（get_device_info 的实现）返回的 Result<DeviceInfo, _>：
//      appName 与 deviceName 两个字段。前端据此发送 X-Plex-Product /
//      X-Plex-Device-Name，后端据此构造 x-plex-device-name 等请求头。
//   2. Plex 请求头构造函数里内联的 x-plex-product 值 "OpAmp"（只改这一处
//      字面量引用；User-Agent、产品识别串 "OpAmp Server/Player/Headless"、
//      资源文件名等一律不动）。
//
// 做法（纯字节补丁，不改文件大小、不新增节）：
//   - 在可执行段已有的零填充/0xCC 对齐空洞里放一段“包装函数”：先调用原构造
//     函数，若结果为 Ok（首字段 cap != -1），就把 appName / deviceName 两个
//     Rust String 改成 (cap=0, ptr=静态品牌串, len=品牌字节数)。cap=0 使 Drop
//     不会去 free 静态数据（原堆上的 "OpAmp" 只是泄漏 5 字节）。
//   - 把设备信息构造函数的全部调用点（get_device_info 处理器、Plex 客户端信息
//     构建器、LAN 播放器 /resources 等，三平台各 7 处）的 call/bl 目标改成包装函数。
//   - 把 x-plex-product 头字面量的取址指令（rip-relative lea / adrp+add）指向
//     静态品牌串，并把紧随其后的长度立即数 5 改成品牌字节数。
//
// 仅支持 OpAmp 0.4.8 的官方二进制（macOS x86_64 / arm64、Windows x86_64）。
// 每个锚点写入前都会校验原始字节，不匹配直接报错退出，不会写坏文件。
//
// 用法: node scripts/patch-identity.cjs <opamp 可执行文件> [品牌名]

const fs = require('fs');

const binPath = process.argv[2];
const BRAND = process.argv[3] || '宇宙音乐';
if (!binPath) {
  console.error('用法: node scripts/patch-identity.cjs <opamp 可执行文件> [品牌名]');
  process.exit(2);
}
const brandBytes = Buffer.from(BRAND, 'utf8');
const BRAND_LEN = brandBytes.length;
if (BRAND_LEN !== 12) {
  console.error(`品牌名 "${BRAND}" 的 UTF-8 长度为 ${BRAND_LEN}，本补丁写死 12（宇宙音乐）`);
  process.exit(2);
}

function fail(msg) {
  console.error(`patch-identity: ${msg}`);
  process.exit(1);
}

// ---------------------------------------------------------------------------
// 各平台锚点（均为 OpAmp 0.4.8 官方二进制的虚拟地址）
// ---------------------------------------------------------------------------
const PROFILES = {
  'macho-x86_64': {
    cputype: 0x01000007,
    ctor: 0x100565069, // get_device_info 实现
    // 构造函数的全部 7 个调用点：get_device_info 命令处理器、Plex 客户端信息构建器、
    // LAN 播放器身份（/resources）、播放器注册等；全部改走包装函数，任何路径构造出的
    // 设备信息都带品牌名。
    callSites: [0x1005569d5, 0x10055ed2c, 0x1005c15b8, 0x100d5c33e, 0x101292b0f, 0x1013cf308, 0x101490922],
    header: { kind: 'x64-lea', ptrVA: 0x10158f579, lenVA: 0x10158f587, modrm: 0x35 },
    cave: 0x1023f145c, // __gcc_except_tab 与 __const 之间的零填充（__TEXT, r-x）
    caveLen: 0xba4,
    str: 0x1023f14a0,
    fill: 0x00,
  },
  'macho-arm64': {
    cputype: 0x0100000c,
    ctor: 0x100483024,
    callSites: [0x100476ef8, 0x10047e7cc, 0x1004d3438, 0x100b428b8, 0x100f8c754, 0x1010a4008, 0x101146008],
    header: { kind: 'arm64-adrp-add', adrpVA: 0x10121c7a0, addVA: 0x10121c7a4, lenVA: 0x10121c7ac },
    cave: 0x101da53e4, // __gcc_except_tab 与 __const 之间的零填充（__TEXT, r-x）
    caveLen: 0xc1c,
    str: 0x101da5440,
    fill: 0x00,
  },
  'pe-x86_64': {
    ctor: 0x140639ace,
    callSites: [0x14062776b, 0x140631df7, 0x1406b3a4d, 0x141187ff1, 0x14173af2a, 0x141935d94, 0x141a1590e],
    header: { kind: 'x64-lea', ptrVA: 0x141b431fd, lenVA: 0x141b4320b, modrm: 0x15 },
    cave: 0x1427175c1, // .text 函数间 0xCC 对齐空洞（63 字节，全部用满）
    caveLen: 63,
    str: 0x1425eb260, // 另一处 0xCC 对齐空洞，仅存放 12 字节品牌串
    fill: 0xcc,
  },
};

// ---------------------------------------------------------------------------
// 容器解析：VA <-> 文件偏移
// ---------------------------------------------------------------------------
function parseMachO(buf) {
  if (buf.readUInt32LE(0) !== 0xfeedfacf) return null;
  const cputype = buf.readUInt32LE(4);
  const ncmds = buf.readUInt32LE(16);
  let off = 32;
  const segs = [];
  for (let i = 0; i < ncmds; i++) {
    const cmd = buf.readUInt32LE(off);
    const cmdsize = buf.readUInt32LE(off + 4);
    if (cmdsize < 8) return null;
    if (cmd === 0x19 /* LC_SEGMENT_64 */) {
      segs.push({
        vmaddr: Number(buf.readBigUInt64LE(off + 24)),
        vmsize: Number(buf.readBigUInt64LE(off + 32)),
        fileoff: Number(buf.readBigUInt64LE(off + 40)),
        filesize: Number(buf.readBigUInt64LE(off + 48)),
      });
    }
    off += cmdsize;
  }
  return {
    kind: cputype === 0x01000007 ? 'macho-x86_64' : cputype === 0x0100000c ? 'macho-arm64' : null,
    va2off(va) {
      for (const s of segs) {
        if (va >= s.vmaddr && va < s.vmaddr + s.filesize) return s.fileoff + (va - s.vmaddr);
      }
      return -1;
    },
  };
}

function parsePE(buf) {
  if (buf.length < 0x40 || buf.readUInt16LE(0) !== 0x5a4d) return null;
  const peOff = buf.readUInt32LE(0x3c);
  if (buf.readUInt32LE(peOff) !== 0x00004550) return null;
  const numSec = buf.readUInt16LE(peOff + 6);
  const optSize = buf.readUInt16LE(peOff + 20);
  const optOff = peOff + 24;
  if (buf.readUInt16LE(optOff) !== 0x20b) return null; // PE32+
  const imageBase = Number(buf.readBigUInt64LE(optOff + 24));
  const secOff = optOff + optSize;
  const secs = [];
  for (let i = 0; i < numSec; i++) {
    const o = secOff + i * 40;
    secs.push({
      name: buf.slice(o, o + 8).toString('ascii').replace(/\0+$/, ''),
      vsize: buf.readUInt32LE(o + 8),
      va: imageBase + buf.readUInt32LE(o + 12),
      rawsize: buf.readUInt32LE(o + 16),
      rawoff: buf.readUInt32LE(o + 20),
    });
  }
  return {
    kind: 'pe-x86_64',
    va2off(va) {
      for (const s of secs) {
        if (va >= s.va && va < s.va + Math.max(s.vsize, s.rawsize)) return s.rawoff + (va - s.va);
      }
      return -1;
    },
  };
}

// ---------------------------------------------------------------------------
// 包装函数机器码
// ---------------------------------------------------------------------------
function le32(v) {
  const b = Buffer.alloc(4);
  b.writeInt32LE(v, 0);
  return [...b];
}
function u32le(v) {
  const b = Buffer.alloc(4);
  b.writeUInt32LE(v >>> 0, 0);
  return [...b];
}

// macOS x86_64 (SysV)：入参 rdi = Result 输出缓冲
function buildMachOX64(cave, str, ctor) {
  const b = [];
  const emit = (...xs) => b.push(...xs);
  emit(0x57); // push rdi（同时对齐栈：call 入口 rsp%16==8 → push 后 0）
  emit(0xe8, ...le32(ctor - (cave + b.length + 5))); // call ctor
  emit(0x5f); // pop rdi
  emit(0x48, 0x83, 0x3f, 0xff); // cmp qword ptr [rdi], -1
  const jePos = b.length;
  emit(0x74, 0x00); // je done
  emit(0x48, 0x8d, 0x05, ...le32(str - (cave + b.length + 7))); // lea rax, [rip+str]
  emit(0x48, 0x89, 0x47, 0x08); // mov [rdi+0x08], rax   appName.ptr
  emit(0x48, 0xc7, 0x47, 0x10, 0x0c, 0, 0, 0); // mov qword [rdi+0x10], 12  appName.len
  emit(0x48, 0xc7, 0x07, 0, 0, 0, 0); // mov qword [rdi], 0   appName.cap
  emit(0x48, 0x89, 0x47, 0x38); // mov [rdi+0x38], rax   deviceName.ptr
  emit(0x48, 0xc7, 0x47, 0x40, 0x0c, 0, 0, 0); // mov qword [rdi+0x40], 12  deviceName.len
  emit(0x48, 0xc7, 0x47, 0x30, 0, 0, 0, 0); // mov qword [rdi+0x30], 0   deviceName.cap
  const retPos = b.length;
  emit(0xc3); // done: ret
  b[jePos + 1] = retPos - (jePos + 2);
  return Buffer.from(b);
}

// Windows x86_64：入参 rcx = Result 输出缓冲
function buildPEX64(cave, str, ctor) {
  const b = [];
  const emit = (...xs) => b.push(...xs);
  emit(0x51); // push rcx
  emit(0x48, 0x83, 0xec, 0x20); // sub rsp, 0x20（影子空间 + 对齐）
  emit(0xe8, ...le32(ctor - (cave + b.length + 5))); // call ctor
  emit(0x48, 0x83, 0xc4, 0x20); // add rsp, 0x20
  emit(0x59); // pop rcx
  emit(0x48, 0x83, 0x39, 0xff); // cmp qword ptr [rcx], -1
  const jePos = b.length;
  emit(0x74, 0x00); // je done
  emit(0x48, 0x8d, 0x05, ...le32(str - (cave + b.length + 7))); // lea rax, [rip+str]
  emit(0x48, 0x89, 0x41, 0x08); // mov [rcx+0x08], rax
  emit(0x48, 0xc7, 0x41, 0x10, 0x0c, 0, 0, 0); // mov qword [rcx+0x10], 12
  emit(0x31, 0xd2); // xor edx, edx
  emit(0x48, 0x89, 0x11); // mov [rcx], rdx
  emit(0x48, 0x89, 0x41, 0x38); // mov [rcx+0x38], rax
  emit(0x48, 0xc7, 0x41, 0x40, 0x0c, 0, 0, 0); // mov qword [rcx+0x40], 12
  emit(0x48, 0x89, 0x51, 0x30); // mov [rcx+0x30], rdx
  const retPos = b.length;
  emit(0xc3); // done: ret
  b[jePos + 1] = retPos - (jePos + 2);
  return Buffer.from(b);
}

// macOS arm64：入参 x0 = Result 输出缓冲
function buildMachOArm64(cave, str, ctor) {
  const ins = [];
  const emit = (w) => ins.push(w >>> 0);
  const pcAt = (idx) => cave + idx * 4;
  emit(0xa9be7bfd); // stp x29, x30, [sp, #-0x20]!
  emit(0x910003fd); // mov x29, sp
  emit(0xf9000be0); // str x0, [sp, #0x10]
  emit(0x94000000 | (((ctor - pcAt(ins.length)) >> 2) & 0x03ffffff)); // bl ctor
  emit(0xf9400be0); // ldr x0, [sp, #0x10]
  emit(0xf9400008); // ldr x8, [x0]
  emit(0xb100051f); // cmn x8, #1   (cap == usize::MAX → Err)
  const bEqIdx = ins.length;
  emit(0x54000000); // b.eq done（稍后回填）
  const adrpPc = pcAt(ins.length);
  const imm = (Math.floor(str / 4096) - Math.floor(adrpPc / 4096));
  emit(0x90000000 | ((imm & 3) << 29) | (((imm >> 2) & 0x7ffff) << 5) | 9); // adrp x9, page(str)
  emit(0x91000000 | ((str % 4096) << 10) | (9 << 5) | 9); // add x9, x9, #lo12(str)
  emit(0xd2800000 | (BRAND_LEN << 5) | 10); // mov x10, #12
  emit(0xf9000409); // str x9,  [x0, #0x08]  appName.ptr
  emit(0xf900080a); // str x10, [x0, #0x10]  appName.len
  emit(0xf900001f); // str xzr, [x0, #0x00]  appName.cap
  emit(0xf9001c09); // str x9,  [x0, #0x38]  deviceName.ptr
  emit(0xf900200a); // str x10, [x0, #0x40]  deviceName.len
  emit(0xf900181f); // str xzr, [x0, #0x30]  deviceName.cap
  emit(0xa8c27bfd); // ldp x29, x30, [sp], #0x20
  const retIdx = ins.length;
  emit(0xd65f03c0); // done: ret
  const off = (pcAt(retIdx) - pcAt(bEqIdx)) >> 2;
  ins[bEqIdx] = 0x54000000 | ((off & 0x7ffff) << 5) | 0x0; // cond EQ
  const out = Buffer.alloc(ins.length * 4);
  ins.forEach((w, i) => out.writeUInt32LE(w, i * 4));
  return out;
}

// ---------------------------------------------------------------------------
function main() {
  const buf = fs.readFileSync(binPath);
  const img = parseMachO(buf) || parsePE(buf);
  if (!img || !img.kind) fail(`${binPath}: 不支持的二进制格式`);
  const P = PROFILES[img.kind];
  const off = (va) => {
    const o = img.va2off(va);
    if (o < 0) fail(`${binPath}: VA 0x${va.toString(16)} 不在任何段/节内`);
    return o;
  };
  const rd = (va, n) => buf.slice(off(va), off(va) + n);
  const patch = [];

  // --- 1. 包装函数 + 品牌串 ---
  const wrapper =
    img.kind === 'macho-x86_64'
      ? buildMachOX64(P.cave, P.str, P.ctor)
      : img.kind === 'macho-arm64'
        ? buildMachOArm64(P.cave, P.str, P.ctor)
        : buildPEX64(P.cave, P.str, P.ctor);
  if (wrapper.length > P.caveLen) {
    fail(`包装函数 ${wrapper.length} 字节放不进空洞（${P.caveLen}）`);
  }
  const isFill = (b) => b.every((x) => x === P.fill);
  // 幂等：若空洞里已经是本补丁的内容则跳过写入
  const caveAlready = rd(P.cave, wrapper.length).equals(wrapper);
  const strAlready = rd(P.str, BRAND_LEN).equals(brandBytes);
  if (!(caveAlready && strAlready)) {
    if (!isFill(rd(P.cave, P.caveLen))) {
      fail(`空洞 0x${P.cave.toString(16)} 不是纯 0x${P.fill.toString(16)} 填充，拒绝写入`);
    }
    if (!isFill(rd(P.str, BRAND_LEN))) {
      fail(`品牌串位置 0x${P.str.toString(16)} 不是纯 0x${P.fill.toString(16)} 填充，拒绝写入`);
    }
    if (P.str >= P.cave && P.str < P.cave + P.caveLen) {
      // 品牌串落在空洞内：包装函数不能覆盖它
      if (P.str - P.cave < wrapper.length) fail('包装函数与品牌串重叠');
    }
    patch.push({ va: P.cave, data: wrapper });
    patch.push({ va: P.str, data: brandBytes });
  }

  // --- 2. 调用点重定向 ---
  for (const site of P.callSites) {
    const cur = rd(site, 5);
    if (img.kind === 'macho-arm64') {
      const word = cur.readUInt32LE(0);
      if ((word >>> 26) !== 0x25) fail(`调用点 0x${site.toString(16)} 不是 bl 指令`);
      const imm = word & 0x03ffffff;
      const target = site + (imm & 0x02000000 ? imm - 0x04000000 : imm) * 4;
      if (target === P.cave) continue; // 已打过
      if (target !== P.ctor) fail(`调用点 0x${site.toString(16)} 指向 0x${target.toString(16)}，不是构造函数`);
      const rel = (P.cave - site) >> 2;
      patch.push({ va: site, data: Buffer.from(u32le(0x94000000 | (rel & 0x03ffffff))) });
    } else {
      if (cur[0] !== 0xe8) fail(`调用点 0x${site.toString(16)} 不是 call 指令`);
      const target = site + 5 + cur.readInt32LE(1);
      if (target === P.cave) continue;
      if (target !== P.ctor) fail(`调用点 0x${site.toString(16)} 指向 0x${target.toString(16)}，不是构造函数`);
      patch.push({ va: site, data: Buffer.from([0xe8, ...le32(P.cave - (site + 5))]) });
    }
  }

  // --- 3. x-plex-product 字面量指针与长度 ---
  const H = P.header;
  if (H.kind === 'x64-lea') {
    const cur = rd(H.ptrVA, 7);
    if (cur[0] !== 0x48 || cur[1] !== 0x8d || cur[2] !== H.modrm) {
      fail(`头字面量取址指令 0x${H.ptrVA.toString(16)} 字节不符: ${cur.toString('hex')}`);
    }
    const target = H.ptrVA + 7 + cur.readInt32LE(3);
    const lit = rd(target, 5);
    if (!(lit.equals(Buffer.from('OpAmp')) || target === P.str)) {
      fail(`头字面量 0x${target.toString(16)} 不是 "OpAmp": ${lit.toString('hex')}`);
    }
    const len = rd(H.lenVA, 6);
    if (len[0] !== 0xba && !(len[0] === 0x41 && len[1] === 0xb8)) {
      fail(`头长度指令 0x${H.lenVA.toString(16)} 字节不符: ${len.toString('hex')}`);
    }
    const lenImmOff = len[0] === 0xba ? 1 : 2;
    const curLen = len.readUInt32LE(lenImmOff);
    if (curLen !== 5 && curLen !== BRAND_LEN) fail(`头长度立即数异常: ${curLen}`);
    patch.push({ va: H.ptrVA + 3, data: Buffer.from(le32(P.str - (H.ptrVA + 7))) });
    patch.push({ va: H.lenVA + lenImmOff, data: Buffer.from(u32le(BRAND_LEN)) });
  } else {
    // arm64: adrp x1, page + add x1, x1, #lo12
    const adrp = rd(H.adrpVA, 4).readUInt32LE(0);
    const add = rd(H.addVA, 4).readUInt32LE(0);
    const mov = rd(H.lenVA, 4).readUInt32LE(0);
    if (((adrp & 0x9f00001f) >>> 0) !== 0x90000001) fail(`adrp 指令不符: 0x${adrp.toString(16)}`);
    if (((add & 0xffc003ff) >>> 0) !== 0x91000021) fail(`add 指令不符: 0x${add.toString(16)}`);
    if (((mov & 0xffe0001f) >>> 0) !== 0x52800002) fail(`mov 长度指令不符: 0x${mov.toString(16)}`);
    const imm21 = (((adrp >>> 5) & 0x7ffff) << 2) | ((adrp >>> 29) & 3);
    const signed = imm21 & 0x100000 ? imm21 - 0x200000 : imm21;
    const target = Math.floor(H.adrpVA / 4096) * 4096 + signed * 4096 + ((add >>> 10) & 0xfff);
    const lit = rd(target, 5);
    if (!(lit.equals(Buffer.from('OpAmp')) || target === P.str)) {
      fail(`头字面量 0x${target.toString(16)} 不是 "OpAmp": ${lit.toString('hex')}`);
    }
    const curLen = (mov >>> 5) & 0xffff;
    if (curLen !== 5 && curLen !== BRAND_LEN) fail(`头长度立即数异常: ${curLen}`);
    const imm = Math.floor(P.str / 4096) - Math.floor(H.adrpVA / 4096);
    const newAdrp = (0x90000001 | ((imm & 3) << 29) | (((imm >> 2) & 0x7ffff) << 5)) >>> 0;
    const newAdd = (0x91000000 | ((P.str % 4096) << 10) | (1 << 5) | 1) >>> 0;
    const newMov = (0x52800002 | (BRAND_LEN << 5)) >>> 0;
    patch.push({ va: H.adrpVA, data: Buffer.from(u32le(newAdrp)) });
    patch.push({ va: H.addVA, data: Buffer.from(u32le(newAdd)) });
    patch.push({ va: H.lenVA, data: Buffer.from(u32le(newMov)) });
  }

  // --- 写回 ---
  for (const p of patch) {
    const o = off(p.va);
    p.data.copy(buf, o);
  }
  fs.writeFileSync(binPath, buf);
  console.log(
    `identity[${img.kind}]: "${BRAND}" → ${P.callSites.length} 个调用点, 头字面量, 空洞 0x${P.cave.toString(16)} (${wrapper.length}B), 写入 ${patch.length} 处`
  );
}

main();
