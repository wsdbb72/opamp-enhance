#!/usr/bin/env node
'use strict';

const fs = require('fs');
const path = require('path');
const zlib = require('zlib');

const executable = process.argv[2];
const buildDir = process.argv[3] || path.resolve(__dirname, '..', 'build');
if (!executable) {
  console.error('Usage: node scripts/patch-assets.cjs <OpAmp executable> [build dir]');
  process.exit(2);
}

const binary = fs.readFileSync(executable);
const manifest = JSON.parse(fs.readFileSync(path.join(buildDir, 'asset-rows.json'), 'utf8'));
let patched = 0;

for (const row of manifest) {
  const base = path.basename(row.name);
  const localizedPath = path.join(buildDir, 'localized', base);
  if (!fs.existsSync(localizedPath)) throw new Error(`Missing localized asset: ${localizedPath}`);
  const localized = fs.readFileSync(localizedPath);
  const currentPacked = binary.subarray(row.dataOffset, row.dataOffset + row.dataLength);
  const current = zlib.brotliDecompressSync(currentPacked);
  if (current.equals(localized)) continue;

  // Try Brotli's text, generic and font modes at maximum quality and keep the
  // smallest stream. Mixed CJK/JavaScript payloads can shrink by tens of
  // bytes in font mode, which avoids overflowing a fixed-size embedded slot.
  const packed = [zlib.constants.BROTLI_MODE_TEXT,
                  zlib.constants.BROTLI_MODE_GENERIC,
                  zlib.constants.BROTLI_MODE_FONT]
    .map(mode => zlib.brotliCompressSync(localized, {
      params: {
        [zlib.constants.BROTLI_PARAM_MODE]: mode,
        [zlib.constants.BROTLI_PARAM_QUALITY]: 11,
        [zlib.constants.BROTLI_PARAM_SIZE_HINT]: localized.length,
      },
    }))
    .sort((a, b) => a.length - b.length)[0];
  // Embedded asset data is followed by zero-filled slack before the next
  // non-asset payload (for example, the app icon). Localized CJK text can
  // legitimately exceed the original English Brotli size by a few kilobytes,
  // so allow the stream to grow into that verified zero padding.
  let capacity = row.dataLength;
  const limit = row.dataEndLimit ?? binary.length;
  while (row.dataOffset + capacity < limit &&
         binary[row.dataOffset + capacity] === 0) {
    capacity++;
  }
  if (packed.length > capacity) {
    throw new Error(
      `${row.name}: localized Brotli stream is ${packed.length} bytes, ` +
      `exceeding its ${capacity}-byte slot (${row.dataLength} original + zero padding). ` +
      `Build from a clean OpAmp 0.4.7 app.`
    );
  }
  if (!zlib.brotliDecompressSync(packed).equals(localized)) {
    throw new Error(`Brotli round-trip verification failed for ${row.name}`);
  }

  packed.copy(binary, row.dataOffset);
  binary.fill(0, row.dataOffset + packed.length, row.dataOffset + Math.max(row.dataLength, packed.length));
  binary.writeBigUInt64LE(BigInt(packed.length), row.row + 24);
  console.log(`  ${row.name}: ${row.dataLength} -> ${packed.length} bytes / ${capacity} capacity (${localized.length} raw)`);
  patched++;
}

if (patched > 0) fs.writeFileSync(executable, binary);
console.log(patched > 0 ? `Patched ${patched} embedded assets` : 'Embedded assets are already localized; nothing to patch');
