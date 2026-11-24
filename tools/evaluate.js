'use strict';
// Оцінка розпізнавача: кожне десяте слово відкладається (модель його не бачить) і перевіряється окремо.
// Запуск: node evaluate.js <corpusDir> [key=value ...] [--grid] [--explain=слово:розкладка,...]
const lib = require('./lib');
const { prepare, buildModel } = require('./prepare');

const corpusDir = process.argv[2];
const overrides = {};
let grid = false, explain = null, full = false;
for (const a of process.argv.slice(3)) {
  if (a === '--grid') grid = true;
  else if (a === '--full') full = true;
  else if (a.startsWith('--explain=')) explain = a.slice(10).split(',');
  else { const [k, v] = a.split('='); overrides[k] = parseFloat(v); }
}
const prepOpts = { enTop: overrides.enTop, ukMin: overrides.ukMin };
delete overrides.enTop; delete overrides.ukMin;

const prep = prepare(corpusDir, prepOpts);
const split = (list) => { const train = [], test = []; list.forEach((x, i) => (i % 10 === 7 ? test : train).push(x)); return { train, test }; };
const enS = full ? { train: prep.en.known, test: [] } : split(prep.en.known);
const ukS = full ? { train: prep.uk.known, test: [] } : split(prep.uk.known);
const model = buildModel(prep, enS.train, ukS.train);
console.log(`EN known ${prep.en.known.length}, UK known ${prep.uk.known.length}; cleaned: uk ${prep.info.droppedUkN} [${prep.info.droppedUk.slice(0, 15).join(' ')}], en ${prep.info.droppedEnN} [${prep.info.droppedEn.slice(0, 15).join(' ')}]`);
console.log(`trigrams: en ${model.en.tri.size}, uk ${model.uk.tri.size}; words>=4: en ${model.en.words.length}, uk ${model.uk.words.length}; short: en ${model.en.short.size}, uk ${model.uk.short.size}`);

let seed = 12345;
const rnd = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
const randList = [];
for (let i = 0; i < 20000; i++) {
  const len = 5 + Math.floor(rnd() * 8);
  let s = '';
  for (let j = 0; j < len; j++) s += 'abcdefghijklmnopqrstuvwxyz'[Math.floor(rnd() * 26)];
  randList.push([s, 1]);
}

const sets = {
  fpEnKnown: [enS.train.slice(0, 20000), 'en', 'en'],
  fpUkKnown: [ukS.train.slice(0, 20000), 'uk', 'uk'],
  fpEnUnseen: [enS.test, 'en', 'en'],
  fpUkUnseen: [ukS.test, 'uk', 'uk'],
  fpEnRare: [prep.en.all.slice(prep.en.known.length, prep.en.known.length + 30000), 'en', 'en'],
  fpUkRare: [prep.uk.all.filter(([, c]) => c < 2).slice(0, 30000), 'uk', 'uk'],
  fpTech: [prep.tech.map((w) => [w, 1]), 'en', 'en'],
  fpRandom: [randList, 'en', 'en'],
  tpUkKnown: [ukS.train.slice(0, 20000).filter(([w]) => w.length >= 4), 'uk', 'en'],
  tpEnKnown: [enS.train.slice(0, 20000).filter(([w]) => w.length >= 4), 'en', 'uk'],
  tpUkUnseen: [ukS.test.filter(([w]) => w.length >= 4), 'uk', 'en'],
  tpEnUnseen: [enS.test.filter(([w]) => w.length >= 4), 'en', 'uk'],
  tpUkShort: [ukS.train.filter(([w]) => w.length <= 3 && w.length >= 2).slice(0, 300), 'uk', 'en'],
  tpEnShort: [enS.train.filter(([w]) => w.length <= 3 && w.length >= 2).slice(0, 300), 'en', 'uk'],
};

function evaluate(det, verbose) {
  const typeWord = (w, lang, cur) => {
    const us = lang === 'en' ? w : det.toUs(w);
    for (let k = 1; k <= us.length; k++) if (det.verdict(us.slice(0, k), cur, false) === 'switch') return k;
    return det.verdict(us, cur, true) === 'switch' ? us.length + 1 : 0;
  };
  const res = {};
  for (const [name, [list, lang, cur]] of Object.entries(sets)) {
    let n = 0, hit = 0, wn = 0, whit = 0, posSum = 0;
    const ex = [];
    const isFp = name.startsWith('fp');
    for (const [w, c] of list) {
      const pos = typeWord(w, lang, cur);
      n++; wn += c;
      if (pos) { hit++; whit += c; posSum += pos; }
      if (verbose && ex.length < 30 && (isFp ? pos : !pos)) ex.push(isFp ? `${w}→${lang === 'en' ? det.toUk(w) : det.toUs(w)}@${pos}` : w);
    }
    res[name] = { n, pct: n ? 100 * hit / n : 0, wpct: wn ? 100 * whit / wn : 0, pos: hit ? posSum / hit : 0, ex };
  }
  return res;
}

function line(label, r) {
  const f = (x) => x.pct.toFixed(2);
  return `${label.padEnd(34)} FP en: known ${f(r.fpEnKnown)} unseen ${f(r.fpEnUnseen)} rare ${f(r.fpEnRare)} tech ${f(r.fpTech)} rand ${f(r.fpRandom)} | FP uk: known ${f(r.fpUkKnown)} unseen ${f(r.fpUkUnseen)} rare ${f(r.fpUkRare)} || TP uk→en: known ${f(r.tpUkKnown)} (pos ${r.tpUkKnown.pos.toFixed(2)}) unseen ${f(r.tpUkUnseen)} short ${r.tpUkShort.wpct.toFixed(1)}w | TP en→uk: known ${f(r.tpEnKnown)} unseen ${f(r.tpEnUnseen)} short ${r.tpEnShort.wpct.toFixed(1)}w`;
}

if (explain) {
  const det = new lib.Detector(model, overrides);
  for (const item of explain) {
    const [w, cur] = item.split(':');
    const us = /[а-яіїєґ]/i.test(w) ? det.toUs(w) : w;
    console.log(`\n"${w}" typed as "${us}" in ${cur} layout:`);
    for (let k = 1; k <= us.length + 1; k++) {
      const final = k > us.length;
      const why = {};
      const v = det.verdict(us.slice(0, Math.min(k, us.length)), cur, final, false, why);
      console.log(`  ${final ? 'final' : 'k=' + k}: ${v} ${JSON.stringify(why)}`);
    }
  }
} else if (grid) {
  const variants = [
    ['base', {}],
    ['dKnown4=50', { dKnown4: 50 }],
    ['dKnown4=0', { dKnown4: 0 }],
    ['dKnown4=-100', { dKnown4: -100 }],
    ['dKnown=-150', { dKnown: -150 }],
    ['dKnownFinal=-150', { dKnownFinal: -150 }],
    ['dKnown=100', { dKnown: 100 }],
    ['minLenMid=5', { minLenMid: 5 }],
    ['ngram final off', { minLenNgramFinal: 99 }],
    ['ngram off', { minLenNgramFinal: 99, minLenNgram: 99 }],
    ['dNgram=350', { dNgram: 350 }],
    ['dNgram=600', { dNgram: 600 }],
    ['minLenNgram=4', { minLenNgram: 4 }],
    ['minLenNgram=6', { minLenNgram: 6 }],
    ['aMin=-350', { aMinNgram: -350 }],
  ];
  for (const [label, ov] of variants) console.log(line(label, evaluate(new lib.Detector(model, Object.assign({}, overrides, ov)), false)));
} else {
  const det = new lib.Detector(model, overrides);
  console.log('params:', JSON.stringify(det.p));
  const r = evaluate(det, true);
  console.log(line('result', r));
  for (const [name, x] of Object.entries(r)) console.log(`\n${name}: n=${x.n} ${x.pct.toFixed(2)}% (by frequency ${x.wpct.toFixed(2)}%) pos ${x.pos.toFixed(2)}\n   ${x.ex.join('  ')}`);
}
