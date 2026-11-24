'use strict';
// Збирає модель для LayoutFixer.ahk у теку model поруч зі скриптом.
// Запуск: node build-model.js <corpusDir>
const fs = require('fs');
const path = require('path');
const lib = require('./lib');
const { prepare, buildModel } = require('./prepare');

const corpusDir = process.argv[2];
if (!corpusDir) { console.error('usage: node build-model.js <corpusDir>'); process.exit(1); }
const outDir = path.join(__dirname, '..', 'model');

const prep = prepare(corpusDir, { enTop: 60000, ukMin: 3 });
const model = buildModel(prep, prep.en.known, prep.uk.known);
lib.saveModel(outDir, model, {});
fs.copyFileSync(path.join(__dirname, 'layout-dump.tsv'), path.join(outDir, 'layout.tsv'));
fs.writeFileSync(path.join(outDir, 'protected.txt'), [...model.protected].sort().join('\n') + '\n', 'utf8');

let bytes = 0;
for (const f of fs.readdirSync(outDir)) bytes += fs.statSync(path.join(outDir, f)).size;
console.log(`model saved to ${outDir}: ${fs.readdirSync(outDir).length} files, ${(bytes / 1e6).toFixed(2)} MB`);
console.log(`words: en ${model.en.words.length}, uk ${model.uk.words.length}; trigrams: en ${model.en.tri.size}, uk ${model.uk.tri.size}; short: en ${model.en.short.size}, uk ${model.uk.short.size}`);
