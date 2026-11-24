'use strict';
// Перевіряє, що розпізнавач у LayoutFixer.ahk дає ті самі відповіді, що еталон у lib.js.
// Запуск: node parity.js <corpusDir> <tmpDir>
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');
const lib = require('./lib');
const { prepare } = require('./prepare');

const corpusDir = process.argv[2];
const tmpDir = process.argv[3];
const root = path.join(__dirname, '..');
const { model, params } = lib.loadModel(path.join(root, 'model'));
model.protected = new Set(fs.readFileSync(path.join(root, 'model', 'protected.txt'), 'utf8').split('\n').filter(Boolean));
const det = new lib.Detector(model, params);

const prep = prepare(corpusDir, { enTop: 60000, ukMin: 3 });
let seed = 777;
const rnd = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
const pick = (list, n) => { const out = []; for (let i = 0; i < n; i++) out.push(list[Math.floor(rnd() * list.length)][0]); return out; };

const cases = [];
const add = (us, cur, final, ctx) => { if (us && !/[\t\n\r]/.test(us)) cases.push([us, cur, final ? 1 : 0, ctx ? 1 : 0]); };
const wordsEn = [...pick(prep.en.known.slice(0, 3000), 500), ...pick(prep.en.known, 700), ...pick(prep.en.all.slice(60000, 120000), 300), ...prep.tech];
const wordsUk = [...pick(prep.uk.known.slice(0, 3000), 500), ...pick(prep.uk.known, 700), ...pick(prep.uk.all.filter(([, c]) => c < 3), 300)];
const decorate = (us) => {
  const r = rnd();
  if (r < 0.1) return us[0].toUpperCase() + us.slice(1);
  if (r < 0.15) return us.toUpperCase();
  if (r < 0.25) return us + ',';
  if (r < 0.32) return us + '.';
  if (r < 0.36) return '(' + us;
  if (r < 0.40) return us + '/';
  if (r < 0.43) return '"' + us + '"';
  if (r < 0.46) return us + '?';
  if (r < 0.48) return us + '1';
  if (r < 0.50) return us.slice(0, 2) + us.slice(2, 3).toUpperCase() + us.slice(3);
  return us;
};
for (const [list, lang] of [[wordsEn, 'en'], [wordsUk, 'uk']]) {
  for (const w of list) {
    const us = decorate(lang === 'en' ? w : det.toUs(w));
    for (const cur of ['en', 'uk']) {
      for (let k = 1; k <= us.length; k++) add(us.slice(0, k), cur, false, false);
      add(us, cur, true, false);
      add(us, cur, true, true);
    }
  }
}
for (let i = 0; i < 1500; i++) {
  const len = 1 + Math.floor(rnd() * 9);
  let s = '';
  const abc = "abcdefghijklmnopqrstuvwxyz;',.[]`/";
  for (let j = 0; j < len; j++) s += abc[Math.floor(rnd() * abc.length)];
  add(s, rnd() < 0.5 ? 'en' : 'uk', rnd() < 0.5, rnd() < 0.3);
}

const inFile = path.join(tmpDir, 'parity-in.tsv');
const outFile = path.join(tmpDir, 'parity-out.txt');
fs.mkdirSync(tmpDir, { recursive: true });
fs.writeFileSync(inFile, cases.map((c) => c.join('\t')).join('\n') + '\n', 'utf8');
if (fs.existsSync(outFile)) fs.unlinkSync(outFile);

const t0 = Date.now();
execFileSync('C:\\Program Files\\AutoHotkey\\v2\\AutoHotkey64.exe', ['/ErrorStdOut', path.join(root, 'LayoutFixer.ahk'), '/selftest', inFile, outFile], { stdio: 'inherit' });
const ms = Date.now() - t0;
const got = fs.readFileSync(outFile, 'utf8').split('\n').filter(Boolean);
let diff = 0;
const counts = {};
cases.forEach((c, i) => {
  const want = det.verdict(c[0], c[1], !!c[2], !!c[3]);
  counts[want] = (counts[want] || 0) + 1;
  if (got[i] !== want) { diff++; if (diff <= 25) console.log(`DIFF ${JSON.stringify(c)} js=${want} ahk=${got[i]}`); }
});
console.log(`cases ${cases.length}, ahk answers ${got.length}, differences ${diff}, ahk time ${ms} ms (${(ms / cases.length).toFixed(3)} ms per verdict incl. startup)`);
console.log('verdicts:', JSON.stringify(counts));
process.exit(diff || got.length !== cases.length ? 1 : 0);
