// Выгружает из прототипа (design/index.html) иконки интерфейса и варианты иконки приложения в SVG
// для Flutter (flutter_svg). Запуск из корня проекта: node design/tools/export-assets.js
// Иконки интерфейса — контур, цвет currentColor: во Flutter красить через ColorFilter / SvgPicture(colorFilter).
const fs = require('fs'), path = require('path');
const root = path.join(__dirname, '..');
const src = fs.readFileSync(path.join(root, 'index.html'), 'utf8');

const between = (a, b) => { const i = src.indexOf(a), j = src.indexOf(b, i); if (i < 0 || j < 0) throw new Error('не нашёл ' + a); return src.slice(i, j); };
const I = eval('(' + between('const I={', '\n};').slice('const I='.length) + '\n})');
const iconsSrc = between('let LOGO=', '/* ===== Оформление') + between('const BUBBLE=', '/* Иконка для экрана');
const { ICONS } = new Function(iconsSrc.replace('let LOGO=', 'var LOGO=') + ';return {ICONS};')();

const out = path.join(root, 'flutter', 'icons'), app = path.join(root, 'flutter', 'app-icons');
fs.mkdirSync(out, { recursive: true }); fs.mkdirSync(app, { recursive: true });
for (const [k, body] of Object.entries(I))
  fs.writeFileSync(path.join(out, k + '.svg'),
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${body}</svg>\n`);
for (const [k, v] of Object.entries(ICONS))
  fs.writeFileSync(path.join(app, k + '.svg'), v.svg.replace(' aria-hidden="true" class="logo-svg"', ' xmlns="http://www.w3.org/2000/svg" width="1024" height="1024"') + '\n');
console.log(`иконок интерфейса: ${Object.keys(I).length}, иконок приложения: ${Object.keys(ICONS).length}`);
