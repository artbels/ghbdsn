'use strict';
// Готує словники з корпусу: чистить сміття й повертає списки слів для навчання.
const fs = require('fs');
const path = require('path');
const lib = require('./lib');

const EN_JUNK = new Set(['lt', 'gt', 'amp', 'nbsp', 'quot', 'apos', 'br', 'www', 'http', 'https']);
const UK_VOWEL = /[аеиіоуяюєї]/;

function prepare(corpusDir, opts = {}) {
  const enTop = opts.enTop || 80000;
  const ukMin = opts.ukMin || 2;
  const layout = lib.loadLayout(path.join(__dirname, 'layout-dump.tsv'));
  const toUk = (s) => { let r = ''; for (const ch of s) r += layout.us2uk.get(ch) ?? ch; return r; };
  const toUs = (s) => { let r = ''; for (const ch of s) r += layout.uk2us.get(ch) ?? ch; return r; };

  const en = lib.loadLanguage(corpusDir, 'en', { rawLimit: 600000 });
  const uk = lib.loadLanguage(corpusDir, 'uk');
  const readList = (f) => fs.readFileSync(path.join(__dirname, f), 'utf8').split(/\s+/).filter(Boolean);
  const tech = readList('tech-words.txt');
  // Імена (з кличними формами). У субтитрах вони рідкісні, а в листуванні з них часто починають повідомлення.
  const names = { en: readList('names-en.txt').filter((w) => lib.WORD_RE.en.test(w)), uk: readList('names-uk.txt').filter((w) => lib.WORD_RE.uk.test(w)) };

  let enList = en.words.filter(([w]) => !EN_JUNK.has(w));
  let ukList = uk.words.filter(([w]) => w.length > 3 || w.length === 1 || UK_VOWEL.test(w));

  // У субтитрах трапляються слова, набрані не в тій розкладці («руддщ»). Якщо рідкісне «слово»
  // однієї мови збігається з дуже частим словом іншої, це сміття.
  const enTopSet = new Set(enList.slice(0, 3000).map(([w]) => w));
  const ukTopSet = new Set(ukList.slice(0, 3000).map(([w]) => w));
  const ukMinKeep = Math.round(40e-6 * uk.total);
  const enMinKeep = Math.round(1e-6 * en.total);
  const droppedUk = [], droppedEn = [];
  ukList = ukList.filter(([w, c]) => { const junk = c < ukMinKeep && enTopSet.has(toUs(w)); if (junk) droppedUk.push(w); return !junk; });
  enList = enList.filter(([w, c]) => { const junk = c < enMinKeep && ukTopSet.has(toUk(w)); if (junk) droppedEn.push(w); return !junk; });

  const enKnown = enList.slice(0, enTop);
  const ukKnown = ukList.filter(([, c]) => c >= ukMin);
  const techCount = Math.round(30e-6 * en.total);
  const NAME_PPM = 60; // імені даємо частоту не нижчу за цю, щоб коротке ім'я проходило поріг shortMinPpm
  const nameFloor = { en: names.en.map((w) => [w, Math.round(NAME_PPM * 1e-6 * en.total)]), uk: names.uk.map((w) => [w, Math.round(NAME_PPM * 1e-6 * uk.total)]) };
  return {
    layout, tech, techCount, names, nameFloor,
    en: { all: enList, known: enKnown, total: en.total },
    uk: { all: ukList, known: ukKnown, total: uk.total },
    info: { ru: lib.dropRussian.last, droppedUk: droppedUk.slice(0, 40), droppedUkN: droppedUk.length, droppedEn: droppedEn.slice(0, 40), droppedEnN: droppedEn.length },
  };
}

function buildModel(prep, enTrain, ukTrain) {
  return {
    layout: prep.layout,
    protected: new Set(prep.tech),
    en: lib.buildLanguage('en', enTrain, prep.en.total, prep.tech.map((w) => [w, prep.techCount]), prep.nameFloor.en),
    uk: lib.buildLanguage('uk', ukTrain, prep.uk.total, [], prep.nameFloor.uk),
  };
}

module.exports = { prepare, buildModel };
