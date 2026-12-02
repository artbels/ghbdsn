'use strict';
// Спільна логіка: розкладки, читання корпусу, навчання моделі та сам розпізнавач.
// Розпізнавач тут є еталоном: LayoutFixer.ahk повторює його крок у крок (див. tools/parity.js).
// Файл працює і в Node (збирання моделі, перевірки), і в браузері (демо-сторінка index.html):
// там доступні лише розпізнавач і розбір уже готової моделі (parseLayout, parseModel).
const fs = typeof require === 'function' ? require('fs') : null;
const path = typeof require === 'function' ? require('path') : null;

const RE = {
  en: /^[a-z]$/,
  uk: /^[а-щьюяіїєґ]$/,
};
const WORD_RE = {
  en: /^[a-z]+('[a-z]+)*$/,
  uk: /^[а-щьюяіїєґ]+('[а-щьюяіїєґ]+)*$/,
};

// Порогові значення. Одиниця оцінок: сотні біта (centibits), середнє на одну трійку літер.
const DEFAULT_PARAMS = {
  minLenMid: 4,        // з якої довжини слова вирішуємо, не чекаючи пробілу
  dKnown4: 150,        // потрібна перевага іншої розкладки на 4-й літері, якщо там початок відомого слова
  dKnown: 0,           // те саме з 5-ї літери
  dKnownFinal: -100,      // те саме для завершеного слова, яке є у словнику іншої мови
  minLenNgram: 5,      // мінімальна довжина для рішення лише за трійками літер (посеред слова)
  minLenNgramFinal: 4, // те саме для завершеного слова
  aMinNgram: -420,     // наскільки правдоподібним має бути слово в іншій розкладці
  mMinNgram: -900,     // найгірша трійка в іншій розкладці не гірша за це
  dNgram: 450,         // перевага іншої розкладки для рішення лише за трійками
  keepAvg: -450,       // слово вважаємо «своїм» у поточній розкладці, якщо оцінка не нижча
  invalidScore: -2000, // оцінка, якщо в слові стоять розділові знаки посередині
  shortMinPpm: 40,     // коротке слово (до 3 літер) мусить бути вживаним у мові
  shortMinPpm1: 150,   // для слова з однієї літери поріг вищий: окремі літери трапляються і як позначки, і як уламки слів
  shortRatio: 40,      // і в стільки разів частішим, ніж його прочитання в поточній розкладці
  shortFloorPpm: 1,    // рідше за це прочитання в поточній розкладці вважаємо таким самим рідкісним
  shortMinPpmCtx: 300, // те саме, якщо попереднє слово впевнено належить поточній розкладці
  shortRatioCtx: 100,
  pendingMinPpm: 30,   // коротке слово чекає на наступне, якщо в іншій розкладці воно хоч трохи вживане
};

// Розділові знаки, які в англійському тексті природно стоять упритул до слова.
// Усе інше на краю слова (наприклад, кома на початку: «,elm» = «будь») означає, що це не англійська.
const EN_LEAD = '([{<"\'';
const EN_TRAIL = '.,;:!?)]}>"\'';

// ---------- розкладка ----------
function loadLayout(file) { return parseLayout(fs.readFileSync(file, 'utf8')); }

function parseLayout(text) {
  const us2uk = new Map();
  const uk2us = new Map();
  const rows = { '0409': new Map(), '0422': new Map() };
  for (const line of text.split('\n')) {
    if (!line.trim()) continue;
    const [lang, sc, plain, shifted] = line.split('\t');
    if (!rows[lang]) continue;
    rows[lang].set(sc, [cp(plain), cp(shifted)]);
  }
  for (const [sc, [enP, enS]] of rows['0409']) {
    const uk = rows['0422'].get(sc);
    if (!uk) continue;
    us2uk.set(enP, uk[0]); us2uk.set(enS, uk[1]);
    uk2us.set(uk[0], enP); uk2us.set(uk[1], enS);
  }
  return { us2uk, uk2us, rows };
  function cp(s) { return String.fromCodePoint(...s.trim().split(',').map((h) => parseInt(h, 16))); }
}

// ---------- корпус ----------
function readFreq(file, limit = Infinity) {
  const out = [];
  const text = fs.readFileSync(file, 'utf8');
  let pos = 0;
  while (pos < text.length && out.length < limit) {
    let nl = text.indexOf('\n', pos);
    if (nl < 0) nl = text.length;
    const line = text.slice(pos, nl);
    pos = nl + 1;
    const sp = line.lastIndexOf(' ');
    if (sp <= 0) continue;
    out.push([line.slice(0, sp), parseInt(line.slice(sp + 1), 10) || 0]);
  }
  return out;
}

// Повертає { words: [[word, count]...] (за спаданням частоти), total } лише з «чистих» слів мови.
function loadLanguage(corpusDir, lang, opts = {}) {
  const raw = readFreq(path.join(corpusDir, `${lang}_full.txt`), opts.rawLimit || Infinity);
  let list = raw.filter(([w]) => WORD_RE[lang].test(w));
  if (lang === 'uk') list = dropRussian(list, corpusDir);
  const total = list.reduce((s, [, c]) => s + c, 0);
  return { words: list, total };
}

// Український список субтитрів помітно засмічений російськими. Оцінюємо обсяг російської
// домішки за словами, яких в українській немає, і прибираємо слова, частоту яких ця домішка пояснює.
function dropRussian(list, corpusDir) {
  const ruFile = path.join(corpusDir, 'ru_50k.txt');
  if (!fs.existsSync(ruFile)) return list;
  const ru = readFreq(ruFile);
  const ruTotal = ru.reduce((s, [, c]) => s + c, 0);
  const pRu = new Map(ru.map(([w, c]) => [w, c / ruTotal]));
  const uk = new Map(list);
  const probes = ['что', 'как', 'он', 'мне', 'нет', 'если', 'только', 'когда', 'сейчас', 'тебя', 'меня', 'тебе'];
  const est = probes.filter((w) => uk.has(w) && pRu.has(w)).map((w) => uk.get(w) / pRu.get(w)).sort((a, b) => a - b);
  if (!est.length) return list;
  const ruTokens = est[Math.floor(est.length / 2)];
  const dropped = [];
  const kept = list.filter(([w, c]) => {
    const p = pRu.get(w);
    if (p === undefined) return true;
    const isRu = c <= 1.6 * p * ruTokens;
    if (isRu) dropped.push(w);
    return !isRu;
  });
  dropRussian.last = { ruTokens: Math.round(ruTokens), dropped: dropped.length, sample: dropped.slice(0, 25) };
  return kept;
}

// ---------- навчання ----------
function trainTrigrams(words, lang, alpha = 0.1) {
  // words: [[word, count]]
  const tri = new Map();
  const ctx = new Map();
  const alphabet = new Set(['$']);
  for (const [w, c] of words) {
    const weight = Math.log2(1 + c);
    const seq = '^^' + w + '$';
    for (const ch of w) alphabet.add(ch);
    for (let i = 0; i + 3 <= seq.length; i++) {
      const t = seq.slice(i, i + 3);
      const k = t.slice(0, 2);
      tri.set(t, (tri.get(t) || 0) + weight);
      ctx.set(k, (ctx.get(k) || 0) + weight);
    }
  }
  const V = alphabet.size;
  const triLp = new Map();
  const ctxLp = new Map();
  for (const [t, n] of tri) {
    const k = t.slice(0, 2);
    triLp.set(t, Math.round(100 * Math.log2((n + alpha) / (ctx.get(k) + alpha * V))));
  }
  for (const [k, n] of ctx) ctxLp.set(k, Math.round(100 * Math.log2(alpha / (n + alpha * V))));
  const def = Math.round(100 * Math.log2(1 / V));
  return { tri: triLp, ctx: ctxLp, def };
}

// ---------- розпізнавач ----------
class Detector {
  constructor(model, params = {}) {
    this.m = model;           // { layout, en:{tri,ctx,def,words(sorted),short(Map)}, uk:{...}, protected:Set }
    this.p = Object.assign({}, DEFAULT_PARAMS, params);
    this.protected = model.protected || new Set(); // вбудовані винятки (технічні скорочення)
    this.learned = [];                             // винятки, яких навчив користувач
  }

  toUk(us) { let r = ''; for (const ch of us) r += this.m.layout.us2uk.get(ch) ?? ch; return r; }
  toUs(uk) { let r = ''; for (const ch of uk) r += this.m.layout.uk2us.get(ch) ?? ch; return r; }

  // Ядро слова: без розділових знаків по краях. valid=false, якщо всередині лишилося щось, крім літер
  // і апострофа, або якщо на краях англійського слова стоять неприродні для англійської знаки.
  core(s, lang) {
    const re = RE[lang];
    let a = 0, b = s.length;
    while (a < b && !re.test(s[a])) a++;
    while (b > a && !re.test(s[b - 1])) b--;
    const c = s.slice(a, b);
    let valid = true;
    for (const ch of c) if (!re.test(ch) && ch !== "'") { valid = false; break; }
    if (valid && lang === 'en') {
      for (let i = 0; i < a; i++) if (!EN_LEAD.includes(s[i])) { valid = false; break; }
      for (let i = b; valid && i < s.length; i++) if (!EN_TRAIL.includes(s[i])) { valid = false; break; }
    }
    return { s: c, valid };
  }

  lowerBound(arr, key) {
    let lo = 0, hi = arr.length;
    while (lo < hi) { const mid = (lo + hi) >> 1; if (arr[mid] < key) lo = mid + 1; else hi = mid; }
    return lo;
  }
  isKnown(lang, w) { const a = this.m[lang].words; const i = this.lowerBound(a, w); return i < a.length && a[i] === w; }
  hasPrefix(lang, w) { const a = this.m[lang].words; const i = this.lowerBound(a, w); return i < a.length && a[i].startsWith(w); }
  shortPpm(lang, w) { return this.m[lang].short.get(w) || 0; }
  // Виняток: слово зі списку, або довше слово, що починається з винятку, або (поки слово ще набирається) початок винятку.
  isException(w, final) {
    if (this.protected.has(w)) return true;
    for (const e of this.learned) if (w === e || (e.length >= 4 && w.startsWith(e)) || (!final && e.startsWith(w))) return true;
    return false;
  }

  score(lang, w, final) {
    const L = this.m[lang];
    const seq = '^^' + w + (final ? '$' : '');
    let sum = 0, n = 0, min = 0;
    for (let i = 0; i + 3 <= seq.length; i++) {
      const t = seq.slice(i, i + 3);
      let lp = L.tri.get(t);
      if (lp === undefined) { lp = L.ctx.get(t.slice(0, 2)); if (lp === undefined) lp = L.def; }
      sum += lp; n++;
      if (lp < min) min = lp;
    }
    return { avg: n ? sum / n : 0, min };
  }

  // us: слово в «американському» записі клавіш; cur: поточна розкладка ('en'|'uk');
  // final: слово завершене пробілом; ctxConfident: попереднє слово впевнено належить поточній розкладці.
  // Результат: 'switch' | 'keep' | 'pending' | 'unsure' | 'skip'
  verdict(us, cur, final, ctxConfident = false, why = null) {
    const p = this.p;
    if (/[0-9]/.test(us)) return 'skip';
    const letters = us.replace(/[^a-zA-Z]/g, '');
    const allCaps = letters.length >= 2 && letters === letters.toUpperCase();
    if (!allCaps && /[a-z]/.test(letters) && /[A-Z]/.test(letters.slice(1))) return 'skip'; // camelCase
    const alt = cur === 'en' ? 'uk' : 'en';
    const uk = this.toUk(us);
    const sCur = (cur === 'en' ? us : uk).toLowerCase();
    const sAlt = (cur === 'en' ? uk : us).toLowerCase();
    const cCur = this.core(sCur, cur);
    const cAlt = this.core(sAlt, alt);
    const curLen = cCur.valid ? cCur.s.length : 0;
    if (why) Object.assign(why, { cur: cCur, alt: cAlt });
    if (!cAlt.valid || cAlt.s.length === 0) {
      if (!final) return 'unsure';
      return curLen > 0 && (this.isKnown(cur, cCur.s) || this.shortPpm(cur, cCur.s) >= p.shortMinPpm) ? 'keep' : 'skip';
    }
    const L = cAlt.s.length;
    if (allCaps && L < 5) return 'skip';
    const exc = curLen > 0 && this.isException(cCur.s, final);

    if (L <= 3) {
      if (!final) return 'unsure';
      const fa = this.shortPpm(alt, cAlt.s);
      const fc = curLen > 0 ? this.shortPpm(cur, cCur.s) : 0;
      if (why) Object.assign(why, { fa, fc });
      // Після слова, яке впевнено належить поточній розкладці, вимоги суворіші, але виправлення не вимкнене:
      // людина могла перейти на іншу мову посеред тексту й не перемкнути розкладку.
      const minPpm = ctxConfident ? p.shortMinPpmCtx : (L === 1 ? p.shortMinPpm1 : p.shortMinPpm);
      const ratio = ctxConfident ? p.shortRatioCtx : p.shortRatio;
      const strongAlt = fa >= minPpm && fa >= ratio * Math.max(fc, p.shortFloorPpm);
      if (strongAlt && !exc) return 'switch';
      if (fc >= p.shortMinPpm && fc >= p.shortRatio * Math.max(fa, p.shortFloorPpm)) return 'keep';
      // 'pending': саме слово нічого не доводить, але в іншій розкладці воно існує.
      // Якщо наступне слово виявиться набраним не в тій розкладці, виправимо й це.
      return fa >= p.pendingMinPpm ? 'pending' : 'unsure';
    }
    if (exc) return final ? 'keep' : 'unsure';

    if (curLen >= 4) {
      if (final ? this.isKnown(cur, cCur.s) : this.hasPrefix(cur, cCur.s)) return final ? 'keep' : 'unsure';
    } else if (curLen >= 1 && this.shortPpm(cur, cCur.s) >= p.shortMinPpm) {
      return final ? 'keep' : 'unsure'; // часте коротке слово з розділовим знаком: «her,»
    }
    if (!final && L < p.minLenMid) return 'unsure';
    const altOk = final ? this.isKnown(alt, cAlt.s) : this.hasPrefix(alt, cAlt.s);
    const sa = this.score(alt, cAlt.s, final);
    const sc = curLen > 0 ? this.score(cur, cCur.s, final) : { avg: p.invalidScore, min: p.invalidScore };
    const d = sa.avg - sc.avg;
    if (why) Object.assign(why, { altOk, sa, sc, d });
    if (altOk) {
      if (d >= (final ? p.dKnownFinal : (L === 4 ? p.dKnown4 : p.dKnown))) return 'switch';
    } else if (L >= (final ? p.minLenNgramFinal : p.minLenNgram) && sa.avg >= p.aMinNgram && sa.min >= p.mMinNgram && d >= p.dNgram) {
      return 'switch';
    }
    if (!final) return 'unsure';
    return sc.avg >= p.keepAvg ? 'keep' : 'unsure';
  }
}

// ---------- модель на диску ----------
function saveModel(dir, model, params) {
  fs.mkdirSync(dir, { recursive: true });
  for (const lang of ['en', 'uk']) {
    const L = model[lang];
    const tri = [...L.tri].sort((a, b) => (a[0] < b[0] ? -1 : 1)).map(([k, v]) => `${k}\t${v}`).join('\n');
    const ctx = [...L.ctx].sort((a, b) => (a[0] < b[0] ? -1 : 1)).map(([k, v]) => `${k}\t${v}`).join('\n');
    fs.writeFileSync(path.join(dir, `tri-${lang}.tsv`), `*\t${L.def}\n${tri}\n`, 'utf8');
    fs.writeFileSync(path.join(dir, `ctx-${lang}.tsv`), ctx + '\n', 'utf8');
    fs.writeFileSync(path.join(dir, `words-${lang}.txt`), L.words.join('\n') + '\n', 'utf8');
    const short = [...L.short].sort((a, b) => (a[0] < b[0] ? -1 : 1)).map(([k, v]) => `${k}\t${v}`).join('\n');
    fs.writeFileSync(path.join(dir, `short-${lang}.tsv`), short + '\n', 'utf8');
  }
  const pr = Object.entries(Object.assign({}, DEFAULT_PARAMS, params)).map(([k, v]) => `${k}\t${v}`).join('\n');
  fs.writeFileSync(path.join(dir, 'params.tsv'), pr + '\n', 'utf8');
}

const MODEL_FILES = ['layout.tsv', 'params.tsv', 'tri-en.tsv', 'tri-uk.tsv', 'ctx-en.tsv', 'ctx-uk.tsv', 'words-en.txt', 'words-uk.txt', 'short-en.tsv', 'short-uk.tsv'];

function loadModel(dir, layoutFile) {
  const files = {};
  for (const name of MODEL_FILES) files[name] = fs.readFileSync(path.join(dir, name), 'utf8');
  if (layoutFile) files['layout.tsv'] = fs.readFileSync(layoutFile, 'utf8');
  return parseModel(files);
}

// files: { 'layout.tsv': текст, 'tri-en.tsv': текст, ... } (перелік у MODEL_FILES)
function parseModel(files) {
  const lines = (name) => files[name].split('\n').map((l) => l.replace(/\r$/, ''));
  const model = { layout: parseLayout(files['layout.tsv']) };
  for (const lang of ['en', 'uk']) {
    const tri = new Map(); let def = -500;
    for (const line of lines(`tri-${lang}.tsv`)) {
      if (!line) continue;
      const i = line.lastIndexOf('\t');
      const k = line.slice(0, i), v = parseInt(line.slice(i + 1), 10);
      if (k === '*') def = v; else tri.set(k, v);
    }
    const ctx = new Map();
    for (const line of lines(`ctx-${lang}.tsv`)) {
      if (!line) continue;
      const i = line.lastIndexOf('\t');
      ctx.set(line.slice(0, i), parseInt(line.slice(i + 1), 10));
    }
    const words = lines(`words-${lang}.txt`).filter(Boolean);
    const short = new Map();
    for (const line of lines(`short-${lang}.tsv`)) {
      if (!line) continue;
      const [k, v] = line.split('\t');
      short.set(k, parseFloat(v));
    }
    model[lang] = { tri, ctx, def, words, short };
  }
  const params = {};
  for (const line of lines('params.tsv')) {
    if (!line) continue;
    const [k, v] = line.split('\t');
    params[k] = parseFloat(v);
  }
  return { model, params };
}

// Збирає модель мови з частотного списку. known: [[word,count]] для словника й трійок.
// extra: слова, які додаємо, якщо їх немає; floor: слова, яким піднімаємо частоту до заданої (імена).
function buildLanguage(lang, known, total, extra = [], floor = []) {
  const map = new Map(known);
  for (const [w, c] of extra) if (!map.has(w)) map.set(w, c);
  for (const [w, c] of floor) map.set(w, Math.max(map.get(w) || 0, c));
  const list = [...map];
  const t = trainTrigrams(list, lang);
  const words = list.map(([w]) => w).filter((w) => w.length >= 4).sort();
  const short = new Map();
  for (const [w, c] of list) {
    if (w.length > 3) continue;
    const ppm = Math.round((c / total) * 1e7) / 10;
    if (ppm >= 0.5) short.set(w, ppm);
  }
  return { tri: t.tri, ctx: t.ctx, def: t.def, words, short };
}

const api = { DEFAULT_PARAMS, RE, WORD_RE, MODEL_FILES, loadLayout, parseLayout, readFreq, loadLanguage, dropRussian, trainTrigrams, Detector, saveModel, loadModel, parseModel, buildLanguage };
if (typeof module !== 'undefined' && module.exports) module.exports = api;
else globalThis.LayoutLib = api;
