// 从 lib/services/engine_js.dart 抽取取数脚本到 .bridge_scripts.json。
// 修改 engine_js.dart 后运行：node bridge/extract_scripts.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const src = fs.readFileSync(path.join(ROOT, 'lib/services/engine_js.dart'), 'utf8');

const out = {};
const re = /const\s+String\s+(\w+)\s*=\s*r'''([\s\S]*?)''';/g;
let m;
while ((m = re.exec(src)) !== null) {
  out[m[1]] = m[2];
}

const keys = [
  'kSearchSnapshotJs',
  'kDetailStateJs',
  'kAuthStateJs',
  'kNextPageJs',
  'kFetchNearbyJs',
  'kFetchTrackJs',
];
for (const k of keys) {
  if (!out[k]) throw new Error(`未抽取到 ${k}`);
}

fs.writeFileSync(path.join(ROOT, '.bridge_scripts.json'), JSON.stringify(out));
console.log('抽取完成：' + keys.map((k) => `${k}(${out[k].length})`).join(' '));
