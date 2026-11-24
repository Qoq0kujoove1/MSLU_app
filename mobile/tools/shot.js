// Скриншоты веб-сборки в headless Chrome (393×852, как iPhone). Нужен puppeteer-core:
//   NODE_PATH=<любая папка с node_modules/puppeteer-core> node mobile/tools/shot.js <папка> шаги...
// Шаги: wait:мс | click:x,y | type:текст | key:Enter | wheel:dy | drag:x1,y1,x2,y2,шагов | shot:имя
// Переменные: URL (по умолчанию стенд 8013 — укажите http://127.0.0.1:8000/app/), THEME=light|dark,
// CHROME_ARGS='--host-resolver-rules=MAP mslu.test 127.0.0.1' + URL=http://mslu.test:8000/app/ —
// «небезопасный» http-адрес, как у телефона (так нашли вечную загрузку 2026-11-24).
// Вход: click:196,262 type:anna.ivanova click:180,347 type:mslu2026 click:196,411 wait:4500
// usage: node shot.js outdir step...   step: wait:ms | click:x,y | type:text | shot:name | key:Enter | drag:x1,y1,x2,y2,steps
const puppeteer = require('puppeteer-core');
(async () => {
  const [out, ...steps] = process.argv.slice(2);
  const b = await puppeteer.launch({ executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: 'new', args: ['--force-device-scale-factor=2', ...(process.env.CHROME_ARGS ? [process.env.CHROME_ARGS] : [])] });
  const p = await b.newPage();
  await p.setViewport({ width: 393, height: 852, deviceScaleFactor: 2, isMobile: true, hasTouch: false });
  p.on('console', m => { if (m.type() === 'error' || m.type() === 'warn') console.log('console:', m.text().slice(0, 300)); });
  p.on('pageerror', e => console.log('pageerror:', String(e).slice(0, 300)));
  if (process.env.THEME) await p.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: process.env.THEME }]);
  await p.goto(process.env.URL || 'http://127.0.0.1:8013/app/', { waitUntil: 'networkidle0', timeout: 60000 });
  for (const s of steps) {
    const [k, v] = [s.slice(0, s.indexOf(':')), s.slice(s.indexOf(':') + 1)];
    if (k === 'wait') await new Promise(r => setTimeout(r, +v));
    if (k === 'click') { const [x, y] = v.split(',').map(Number); await p.mouse.click(x, y); }
    if (k === 'type') await p.keyboard.type(v, { delay: 20 });
    if (k === 'key') await p.keyboard.press(v);
    if (k === 'wheel') { await p.mouse.move(196, 500); await p.mouse.wheel({ deltaY: +v }); }
    if (k === 'shot') await p.screenshot({ path: `${out}/${v}.png` });
    if (k === 'drag') { const [x1, y1, x2, y2, n] = v.split(',').map(Number); await p.mouse.move(x1, y1); await p.mouse.down();
      for (let i = 1; i <= n; i++) { await p.mouse.move(x1 + (x2 - x1) * i / n, y1 + (y2 - y1) * i / n); await new Promise(r => setTimeout(r, 25)); } await p.mouse.up(); }
  }
  await b.close();
})().catch(e => { console.error(e); process.exit(1); });
