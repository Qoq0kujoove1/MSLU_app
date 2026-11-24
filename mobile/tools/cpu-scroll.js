// Сколько процессорного времени стоит прокрутка Главной (профиль V8, всё кроме idle) и 2 с покоя.
// Сравнивать сборки «до/после» по 3 прогона; для карточки «Идёт сейчас» сдвинуть часы стенда:
//   curl -X POST -H 'Content-Type: application/json' -d '{"time":"13:30","date":"ГГГГ-ММ-ДД"}' http://127.0.0.1:8000/stand/clock
//   вернуть: -d '{"real":true}'
// Время самого Flutter на кадр (метки Frame/BUILD/PAINT/COMPOSITING из профилировочной сборки):
// 2 с без касаний (сколько кадров рисуется зря) и прокрутка колесом. usage: node ftrace.js label
const puppeteer = require('puppeteer-core'), fs = require('fs');
(async () => {
  const label = process.argv[2];
  const b = await puppeteer.launch({ executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: 'new' });
  const p = await b.newPage();
  await p.setViewport({ width: 393, height: 852, deviceScaleFactor: 3, isMobile: true });
  await p.goto('http://127.0.0.1:8000/app/', { waitUntil: 'networkidle0', timeout: 60000 });
  const w = ms => new Promise(r => setTimeout(r, ms));
  await w(3500); await p.mouse.click(196, 262); await p.keyboard.type('anna.ivanova'); await p.mouse.click(180, 347); await p.keyboard.type('mslu2026'); await p.mouse.click(196, 411); await w(5000);
  await p.mouse.move(196, 500);
  const run = async (name, act) => {
    await p.tracing.start({ path: name, categories: ['disabled-by-default-v8.cpu_profiler', 'v8.execute'] }); await act(); await p.tracing.stop();
    const ev = JSON.parse(fs.readFileSync(name)).traceEvents, nodes = new Map(); let smp = [], dt = [];
    for (const e of ev) if (e.name === 'ProfileChunk') { const c = e.args.data.cpuProfile || {}; for (const n of c.nodes || []) nodes.set(n.id, n); smp.push(...(c.samples || [])); dt.push(...(e.args.data.timeDeltas || [])); }
    let busy = 0, all = 0; smp.forEach((id, i) => { const n = nodes.get(id), d = dt[i] || 0; all += d; if (n && n.callFrame.functionName !== '(idle)') busy += d; });
    return { busy: (busy / 1000).toFixed(0), all: (all / 1000).toFixed(0) };
  };
  const idle = await run('idle.json', () => w(2000));
  const scroll = await run('scroll.json', async () => { for (let i = 0; i < 50; i++) { await p.mouse.wheel({ deltaY: i < 25 ? 60 : -60 }); await w(50); } await w(300); });
  console.log(`${label.padEnd(6)} процессор занят: в покое ${idle.busy} мс из ${idle.all} | при прокрутке ${scroll.busy} мс из ${scroll.all}`);
  await b.close();
})().catch(e => { console.error(e); process.exit(1); });
