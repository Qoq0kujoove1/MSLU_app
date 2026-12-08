// Рисует иконку приложения (знак «М», вариант «Классика») во всех размерах для Flutter:
// веб (вкладка, «На экран Домой», манифест, maskable), Android (mipmap), iOS (AppIcon).
// Запуск из корня проекта: node design/tools/export-app-icons.js   (нужны puppeteer-core и Chrome)
const fs = require('fs'), path = require('path');
const puppeteer = require('puppeteer-core');
const root = path.join(__dirname, '..', '..'), mobile = path.join(root, 'mobile');
const svg = fs.readFileSync(path.join(mobile, 'assets', 'app-icons', 'classic.svg'), 'utf8')
  .replace(/ width="\d+" height="\d+"/, '');
const BLUE = '#1F4FD8';
// скругление: rounded — как в приложении (rx 16 из 64); square — без углов (iOS и магазины скругляют сами)
const tile = rx => svg.replace(/<rect width="64" height="64" rx="[\d.]+"/, `<rect width="64" height="64" rx="${rx}"`);
// maskable: система обрезает до круга/капли — знак внутри безопасной зоны 80 %, фон на всю площадь
const maskable = `<svg viewBox="0 0 64 64" xmlns="http://www.w3.org/2000/svg"><rect width="64" height="64" fill="${BLUE}"/><g transform="translate(6.4 6.4) scale(.8)">${tile(0).replace(/^<svg[^>]*>|<\/svg>\s*$/g, '')}</g></svg>`;

const jobs = [
  ['web/favicon.png', 32, tile(16)],
  ['web/icons/Icon-192.png', 192, tile(16)],
  ['web/icons/Icon-512.png', 512, tile(16)],
  ['web/icons/Icon-maskable-192.png', 192, maskable],
  ['web/icons/Icon-maskable-512.png', 512, maskable],
  ['web/icons/apple-touch-icon.png', 180, tile(0)],
  ...[['mdpi', 48], ['hdpi', 72], ['xhdpi', 96], ['xxhdpi', 144], ['xxxhdpi', 192]]
    .map(([d, s]) => [`android/app/src/main/res/mipmap-${d}/ic_launcher.png`, s, tile(16)]),
];
const ios = path.join(mobile, 'ios/Runner/Assets.xcassets/AppIcon.appiconset');
for (const im of JSON.parse(fs.readFileSync(path.join(ios, 'Contents.json'), 'utf8')).images) {
  const px = Math.round(parseFloat(im.size) * parseFloat(im.scale));
  jobs.push([`ios/Runner/Assets.xcassets/AppIcon.appiconset/${im.filename}`, px, tile(0)]);
}

(async () => {
  const b = await puppeteer.launch({ executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: 'new' });
  const p = await b.newPage();
  for (const [file, size, s] of jobs) {
    await p.setViewport({ width: size, height: size, deviceScaleFactor: 1 });
    await p.setContent(`<html><body style="margin:0;background:transparent">${s.replace('<svg ', `<svg width="${size}" height="${size}" `)}</body></html>`);
    // iOS-иконка не должна быть прозрачной
    await p.screenshot({ path: path.join(mobile, file), omitBackground: !file.startsWith('ios/'), clip: { x: 0, y: 0, width: size, height: size } });
  }
  await b.close();
  console.log('иконок:', jobs.length);
})().catch(e => { console.error(e); process.exit(1); });
