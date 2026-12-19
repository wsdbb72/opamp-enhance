#!/usr/bin/env node
'use strict';

// PE (Windows) port of extract-assets.cjs.
// Scans a Windows x64 executable for Rust embedded-assets table rows
// [namePtr, nameLen, dataPtr, dataLen] stored in .rdata, maps RVA->file
// offset through the section table, verifies Brotli, and writes the same
// asset-rows.json manifest (in FILE offsets) that patch-assets.cjs expects.

const fs = require('fs');
const path = require('path');
const zlib = require('zlib');

const binaryPath = process.argv[2];
const buildDir = process.argv[3] || path.resolve(__dirname, '..', 'win', 'build');
if (!binaryPath) {
  console.error('Usage: node scripts/extract-assets-pe.cjs <opamp.exe> [build dir]');
  process.exit(2);
}

const binary = fs.readFileSync(binaryPath);
if (binary.length < 0x200 || binary.readUInt16LE(0) !== 0x5a4d) {
  throw new Error(`Not a PE executable: ${binaryPath}`);
}

// --- PE header walk ---
const e_lfanew = binary.readUInt32LE(0x3c);
if (binary.readUInt32LE(e_lfanew) !== 0x00004550) { // "PE\0\0"
  throw new Error('Missing PE signature');
}
const coff = e_lfanew + 4;
const numberOfSections = binary.readUInt16LE(coff + 2);
const sizeOfOptionalHeader = binary.readUInt16LE(coff + 16);
const opt = coff + 20;
const optMagic = binary.readUInt16LE(opt);
if (optMagic !== 0x20b) {
  throw new Error(`Expected PE32+ (0x20b), found 0x${optMagic.toString(16)}`);
}
const imageBase = binary.readBigUInt64LE(opt + 24);
const imageSize = binary.readUInt32LE(opt + 56);

const sections = [];
for (let i = 0; i < numberOfSections; i++) {
  const sh = opt + sizeOfOptionalHeader + i * 40;
  const name = binary.toString('ascii', sh, sh + 8).replace(/\0+$/, '');
  const virtualSize = binary.readUInt32LE(sh + 8);
  const virtualAddress = binary.readUInt32LE(sh + 12);
  const sizeOfRawData = binary.readUInt32LE(sh + 16);
  const pointerToRawData = binary.readUInt32LE(sh + 20);
  sections.push({ name, virtualSize, virtualAddress, sizeOfRawData, pointerToRawData });
}

function rvaToOffset(rva) {
  for (const s of sections) {
    const span = Math.max(s.virtualSize, s.sizeOfRawData);
    if (rva >= s.virtualAddress && rva < s.virtualAddress + span) {
      const off = rva - s.virtualAddress + s.pointerToRawData;
      if (off < binary.length) return off;
    }
  }
  return null;
}

function ptrToOffset(val) {
  if (val >= imageBase && val < imageBase + BigInt(imageSize || 0x10000000)) {
    return rvaToOffset(Number(val - imageBase));
  }
  // Some linkers store plain RVAs for local statics.
  if (val < 0x100000000n && Number(val) < (imageSize || 0x10000000)) {
    return rvaToOffset(Number(val));
  }
  return null;
}

const assetNamePattern = /^\/(?:assets\/[^/]+\.(?:js|html|css)|(?:index|about|acknowledgements)\.html)$/;
const assetRows = new Map();

for (let row = 0; row + 32 <= binary.length; row += 8) {
  const nameField = binary.readBigUInt64LE(row);
  const nameLengthBig = binary.readBigUInt64LE(row + 8);
  const dataField = binary.readBigUInt64LE(row + 16);
  const dataLengthBig = binary.readBigUInt64LE(row + 24);

  if (nameLengthBig < 2n || nameLengthBig > 300n) continue;
  if (dataLengthBig < 1n || dataLengthBig > 5_000_000n) continue;

  const nameOffset = ptrToOffset(nameField);
  if (nameOffset === null) continue;
  const dataOffset = ptrToOffset(dataField);
  if (dataOffset === null) continue;

  const nameLength = Number(nameLengthBig);
  const dataLength = Number(dataLengthBig);
  if (nameOffset + nameLength > binary.length || dataOffset + dataLength > binary.length) continue;
  if (dataOffset !== nameOffset + nameLength) continue;

  const name = binary.toString('utf8', nameOffset, nameOffset + nameLength);
  if (!assetNamePattern.test(name) || assetRows.has(name)) continue;

  let raw;
  try {
    raw = zlib.brotliDecompressSync(binary.subarray(dataOffset, dataOffset + dataLength));
  } catch {
    continue;
  }
  if (!raw.length) continue;
  assetRows.set(name, {
    row,
    name,
    nameOffset,
    nameLength,
    dataOffset,
    dataLength,
    dataEndLimit: dataEndLimitFor(dataOffset),
    rawLength: raw.length,
    raw,
  });
}

// Patching may grow a stream into adjacent zero padding, but must never cross
// the end of the section that holds the data blob.
function dataEndLimitFor(dataOffset) {
  for (const s of sections) {
    if (dataOffset >= s.pointerToRawData &&
        dataOffset < s.pointerToRawData + s.sizeOfRawData) {
      return s.pointerToRawData + s.sizeOfRawData;
    }
  }
  return binary.length;
}

if (assetRows.size === 0) {
  throw new Error('No embedded Brotli assets were found in the PE executable');
}

const rows = [...assetRows.values()].sort((a, b) => a.row - b.row);
const origDir = path.join(buildDir, 'orig');
fs.mkdirSync(origDir, { recursive: true });
for (const row of rows) {
  fs.writeFileSync(path.join(origDir, path.basename(row.name)), row.raw);
}

const manifest = rows.map(({ raw, ...rest }) => rest);
fs.writeFileSync(path.join(buildDir, 'asset-rows.json'), JSON.stringify(manifest, null, 2) + '\n');
console.log(`Extracted ${rows.length} JS/HTML/CSS assets from ${binaryPath}`);
console.log(`PE: imageBase=0x${imageBase.toString(16)} sections=` +
  sections.map(s => `${s.name}@${s.virtualAddress.toString(16)}->${s.pointerToRawData.toString(16)}(${s.sizeOfRawData})`).join(' '));
for (const row of rows) {
  console.log(`  ${row.name}  raw=${row.rawLength}  packed=${row.dataLength}`);
}
