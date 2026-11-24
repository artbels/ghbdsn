// Завантажує частотні списки слів (OpenSubtitles 2018, проєкт hermitdave/FrequencyWords, CC-BY-SA-4.0)
// у теку, передану першим аргументом. Потрібні лише для перебудови моделі.
const fs = require('fs');
const path = require('path');

const outDir = process.argv[2];
if (!outDir) { console.error('usage: node fetch-corpus.js <outDir>'); process.exit(1); }
fs.mkdirSync(outDir, { recursive: true });

const base = 'https://raw.githubusercontent.com/hermitdave/FrequencyWords/master/content/2018';
const files = [
  ['uk', 'uk_full.txt'],
  ['en', 'en_full.txt'],
  ['ru', 'ru_50k.txt'], // лише щоб вичистити російські слова з українського списку
];

(async () => {
  for (const [lang, name] of files) {
    const target = path.join(outDir, name);
    if (fs.existsSync(target)) { console.log(`${name}: already there`); continue; }
    const url = `${base}/${lang}/${name}`;
    const res = await fetch(url);
    if (!res.ok) { console.error(`FAIL ${res.status} ${url}`); process.exitCode = 1; continue; }
    const text = await res.text();
    fs.writeFileSync(target, text, 'utf8');
    const lines = text.split('\n').length;
    console.log(`${name}: ${(text.length / 1e6).toFixed(1)} MB, ${lines} lines`);
  }
})();
