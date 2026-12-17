#!/usr/bin/env node
'use strict';

const fs = require('fs');

const executable = process.argv[2];
const dylibPath = process.argv[3] || '@executable_path/../Frameworks/libOpAmpEnhance.dylib';
if (!executable) {
  console.error('Usage: node scripts/inject-dylib.cjs <OpAmp executable> [dylib install path]');
  process.exit(2);
}

const image = fs.readFileSync(executable);
if (image.readUInt32LE(0) !== 0xfeedfacf) throw new Error('Expected a 64-bit Mach-O executable');
const commandCount = image.readUInt32LE(16);
const commandBytes = image.readUInt32LE(20);
const commandEnd = 32 + commandBytes;

// Make injection idempotent: rebuilding from an already-enhanced app must not add a second copy.
for (let cursor = 32, index = 0; index < commandCount; cursor += image.readUInt32LE(cursor + 4), index++) {
  const cmd = image.readUInt32LE(cursor);
  const cmdSize = image.readUInt32LE(cursor + 4);
  if (cmd === 0xc) {
    const nameOffset = image.readUInt32LE(cursor + 8);
    const end = image.indexOf(0, cursor + nameOffset);
    if (end > cursor + nameOffset) {
      const existing = image.toString('utf8', cursor + nameOffset, end);
      if (existing === dylibPath) {
        console.log(`LC_LOAD_DYLIB already contains ${dylibPath}; skipping injection`);
        process.exit(0);
      }
    }
  }
  if (cmdSize < 8 || cursor + cmdSize > commandEnd) throw new Error('Invalid Mach-O load command table');
}

const library = Buffer.from(dylibPath + '\0');
const size = Math.ceil((24 + library.length) / 8) * 8;
if (size < 24 || size > 512) throw new Error(`Unexpected LC_LOAD_DYLIB size ${size}`);
if (!image.subarray(commandEnd, commandEnd + size).every(byte => byte === 0)) {
  throw new Error('No spare zeroed space for an LC_LOAD_DYLIB command');
}

const command = Buffer.alloc(size);
command.writeUInt32LE(0xc, 0); // LC_LOAD_DYLIB
command.writeUInt32LE(size, 4);
command.writeUInt32LE(24, 8);
command.writeUInt32LE(0, 12);
command.writeUInt32LE(0x10000, 16);
command.writeUInt32LE(0x10000, 20);
library.copy(command, 24);
command.copy(image, commandEnd);
image.writeUInt32LE(commandCount + 1, 16);
image.writeUInt32LE(commandBytes + size, 20);
fs.writeFileSync(executable, image);
console.log(`Injected ${dylibPath} (${size} bytes) at load command ${commandCount + 1}`);
