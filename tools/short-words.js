'use strict';
// Перевірка коротких слів (1-3 літери) за готовою моделлю, без корпусу.
// Для кожної пари «мова слова / розкладка, в якій його набрали» рахує, яку частку вживань (за частотою)
// розпізнавач виправить. Набране у своїй розкладці і виправлене = хибне спрацювання.
// Запуск: node short-words.js [--list] [key=value ...]
const path = require('path');
const fs = require('fs');
const lib = require('./lib');

const root = path.join(__dirname, '..');
const { model, params } = lib.loadModel(path.join(root, 'model'));
model.protected = new Set(fs.readFileSync(path.join(root, 'model', 'protected.txt'), 'utf8').split('\n').filter(Boolean));
let list = false, corpusDir = null;
for (const a of process.argv.slice(2)) {
  if (a === '--list') list = true;
  else if (a.startsWith('--corpus=')) corpusDir = a.slice(9);
  else { const [k, v] = a.split('='); params[k] = parseFloat(v); }
}
const det = new lib.Detector(model, params);

for (const lang of ['uk', 'en']) {
  const other = lang === 'uk' ? 'en' : 'uk';
  for (const len of [1, 2, 3]) {
    const words = [...model[lang].short].filter(([w]) => w.length === len && !w.includes("'")).sort((a, b) => b[1] - a[1]);
    const total = words.reduce((s, [, c]) => s + c, 0);
    for (const ctx of [false, true]) {
      let tp = 0, fp = 0;
      const missed = [], wrong = [];
      for (const [w, ppm] of words) {
        const us = lang === 'en' ? w : det.toUs(w);
        const vWrong = det.verdict(us, other, true, ctx);   // набрано не в тій розкладці
        const vOwn = det.verdict(us, lang, true, ctx);      // набрано у своїй
        if (vWrong === 'switch') tp += ppm; else if (missed.length < 40) missed.push(`${w}(${us}:${vWrong})`);
        if (vOwn === 'switch') { fp += ppm; wrong.push(`${w}→${lang === 'en' ? det.toUk(us) : us} ${ppm}`); }
      }
      console.log(`${lang} len=${len} ctx=${ctx ? 1 : 0}: виправить ${(100 * tp / total).toFixed(1)}% вживань, хибно зіпсує ${(100 * fp / total).toFixed(3)}% (${wrong.length} слів)`);
      if (list) {
        console.log('   не виправить: ' + missed.join(' '));
        console.log('   хибно: ' + wrong.slice(0, 40).join(', '));
      }
    }
  }
}

// З корпусом (--corpus=<тека>): хибні виправлення на всьому частотному списку, разом із рідкісними
// скороченнями й абревіатурами, яких у моделі немає («vsc», «ltd»). Міра: скільки слів на мільйон слів тексту.
if (corpusDir) {
  for (const lang of ['uk', 'en']) {
    const { words, total } = lib.loadLanguage(corpusDir, lang, lang === 'en' ? { rawLimit: 600000 } : {});
    for (const ctx of [false, true]) {
      let fp = 0;
      const ex = [];
      for (const [w, c] of words) {
        if (w.length > 3) continue;
        const us = lang === 'en' ? w : det.toUs(w);
        if (det.verdict(us, lang, true, ctx) === 'switch') { fp += c; ex.push([w, c]); }
      }
      console.log(`${lang} корпус ctx=${ctx ? 1 : 0}: хибно виправить ${(1e6 * fp / total).toFixed(0)} слів на мільйон (${ex.length} різних)`);
      if (list) console.log('   ' + ex.sort((a, b) => b[1] - a[1]).slice(0, 40).map(([w, c]) => `${w}→${lang === 'en' ? det.toUk(w) : det.toUs(w)} ${(1e6 * c / total).toFixed(1)}`).join(', '));
    }
  }
}
