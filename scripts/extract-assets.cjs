#!/usr/bin/env node
'use strict';

const fs = require('fs');
const path = require('path');
const zlib = require('zlib');

const binaryPath = process.argv[2];
const buildDir = process.argv[3] || path.resolve(__dirname, '..', 'build');
if (!binaryPath) {
  console.error('Usage: node scripts/extract-assets.cjs <OpAmp executable> [build dir]');
  process.exit(2);
}

const binary = fs.readFileSync(binaryPath);
if (binary.length < 40 || binary.readUInt32LE(0) !== 0xfeedfacf) {
  throw new Error(`Not a 64-bit little-endian Mach-O executable: ${binaryPath}`);
}

const SCAN_BYTES = 6_000_000;
const scanStart = Math.max(0, Math.floor((binary.length - SCAN_BYTES) / 8) * 8);
const assetNamePattern = /^\/(?:assets\/[^/]+\.(?:js|html|css)|(?:index|about|acknowledgements)\.html)$/;
const assetRows = new Map();

for (let row = scanStart; row + 32 <= binary.length; row += 8) {
  const nameField = binary.readBigUInt64LE(row);
  const nameLengthBig = binary.readBigUInt64LE(row + 8);
  const dataField = binary.readBigUInt64LE(row + 16);
  const dataLengthBig = binary.readBigUInt64LE(row + 24);

  // The Rust embedded-assets table stores chained-fixup pointers as 0x1_0000_0000 + file offset.
  if (nameField < 0x100000000n || nameField > 0x1ffffffffn) continue;
  if (dataField < 0x100000000n || dataField > 0x1ffffffffn) continue;
  if (nameLengthBig < 2n || nameLengthBig > 300n) continue;
  if (dataLengthBig < 1n || dataLengthBig > 5_000_000n) continue;

  const nameOffset = Number(nameField - 0x100000000n);
  const nameLength = Number(nameLengthBig);
  const dataOffset = Number(dataField - 0x100000000n);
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
    rawLength: raw.length,
    raw,
  });
}

if (assetRows.size === 0) {
  throw new Error('No embedded Brotli assets were found in the last 6 MB of the executable');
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
for (const row of rows) {
  console.log(`  ${row.name}  raw=${row.rawLength}  packed=${row.dataLength}`);
}
