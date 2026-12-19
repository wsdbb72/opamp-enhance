#!/usr/bin/env node
'use strict';

const fs = require('fs');
const path = require('path');
const cp = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const buildDir = process.argv[2] || path.join(ROOT, 'build');
const translationsDir = path.join(ROOT, 'translations');

function readTsv(file) {
  const rows = [];
  if (!fs.existsSync(file)) return rows;
  for (const line of fs.readFileSync(file, 'utf8').split('\n')) {
    if (!line) continue;
    const tab = line.indexOf('\t');
    if (tab < 0) throw new Error(`Missing tab in ${file}: ${line.slice(0, 80)}`);
    rows.push([line.slice(0, tab), line.slice(tab + 1)]);
  }
  return rows;
}

const dictionary = new Map();
const settingsDictionary = new Map();
const primaryFiles = [
  'zh.tsv',
  'settings-zh.tsv',
  'zh-extra-0.4.7.tsv',
  'settings-extra-0.4.7.tsv',
  'zh-complete-0.4.7.tsv',
  // 覆盖审计补齐：zh-gaps.tsv 为两版共有的历史遗漏，zh-0.4.8-new.tsv 为 0.4.8 新增文案。
  'zh-gaps.tsv',
  'zh-0.4.8-new.tsv',
];
const settingsFiles = new Set([
  'settings-zh.tsv',
  'settings-extra-0.4.7.tsv',
]);

for (const file of primaryFiles) {
  for (const [key, value] of readTsv(path.join(translationsDir, file))) {
    dictionary.set(key, value);
    if (settingsFiles.has(file) || key.includes('%%')) settingsDictionary.set(key, value);
  }
}

const translate = require(path.join(ROOT, 'src', 'expand-v4.cjs'));
const manifestPath = path.join(buildDir, 'asset-rows.json');
const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
const localizedDir = path.join(buildDir, 'localized');
const checkDir = path.join(buildDir, 'syntax-check');
fs.rmSync(localizedDir, { recursive: true, force: true });
fs.rmSync(checkDir, { recursive: true, force: true });
fs.mkdirSync(localizedDir, { recursive: true });
fs.mkdirSync(checkDir, { recursive: true });

const used = new Set();
let totalEdits = 0;
const report = [];

for (const row of manifest) {
  const base = path.basename(row.name);
  const originalPath = path.join(buildDir, 'orig', base);
  if (!fs.existsSync(originalPath)) throw new Error(`Missing original asset: ${originalPath}`);
  const original = fs.readFileSync(originalPath, 'utf8');
  let localized = original;
  let count = 0;

  if (row.name.endsWith('.js')) {
    const result = translate(original, dictionary, used, settingsDictionary, row.name);
    localized = result.localized;
    count = result.count;
    totalEdits += count;
    if (localized !== original) {
      const checkPath = path.join(checkDir, `${base}.mjs`);
      fs.writeFileSync(checkPath, localized);
      cp.execFileSync(process.execPath, ['--check', checkPath], { stdio: 'inherit' });
    }
  } else if (row.name === '/index.html') {
    localized = original.replace('lang="en"', 'lang="zh-Hans"');
  }

  fs.writeFileSync(path.join(localizedDir, base), localized);
  report.push({
    asset: row.name,
    edits: count,
    originalChars: original.length,
    localizedChars: localized.length,
    changed: localized !== original,
  });
}

console.table(report);
console.log(`Dictionary entries: ${dictionary.size}`);
console.log(`Unique translated labels: ${used.size}`);
console.log(`AST string edits in this run: ${totalEdits}`);

const extraKeys = [
  ...readTsv(path.join(translationsDir, 'zh-extra-0.4.7.tsv')),
  ...readTsv(path.join(translationsDir, 'settings-extra-0.4.7.tsv')),
].map(([key]) => key);
const unused = extraKeys.filter(key => !used.has(key));
if (unused.length) {
  console.log(`Extra entries unused for this binary (${unused.length}):`);
  for (const key of unused) console.log(`  - ${JSON.stringify(key)}`);
}
