// Движение телефона стенда: потянуть-обновить, свайп по дням, конфетти за ДЗ, скелетон и плавная подмена данных.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import puppeteer from 'puppeteer-core';
import { setStudyDay, realTime } from './studyday.mjs';

const BASE = process.env.MSLU_URL || 'http://127.0.0.1:8000';
const CHROME = process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
let browser, page;
const requests = [];

async function drag(selector, dx, dy, steps = 14) {
  const box = await (await page.$(selector)).boundingBox();
  const x = box.x + box.width / 2, y = box.y + 60;
  await page.mouse.move(x, y);
  await page.mouse.down();
  for (let i = 1; i <= steps; i++) { await page.mouse.move(x + (dx * i) / steps, y + (dy * i) / steps); await wait(16); }
  await page.mouse.up();
}
async function goTab(t) {
  await page.click(`#nav [data-t="${t}"]`);
  await wait(900);   // раздел въезжает
}

before(async () => {
  await setStudyDay(BASE);
  browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--no-first-run'] });
  page = await browser.newPage();
  await page.setViewport({ width: 390, height: 844 });
  page.on('request', (r) => requests.push(r.url()));
  await page.goto(BASE + '/phone?as=anna.ivanova@example.test');
  await page.evaluate(() => localStorage.setItem('mslu-swipe-hint', '1'));
  await page.waitForSelector('#nav [data-t="home"]');
  await wait(2500);
});

after(async () => { await realTime(BASE); await browser?.close(); });

test('потянуть вниз — обновить: индикатор, запрос к API, «Обновлено в …»', async () => {
  await goTab('home');
  const n = requests.filter((u) => u.includes('/api/v1/schedule')).length;
  await drag('#view', 0, 260);
  await page.waitForFunction(() => document.querySelector('.ptr')?.classList.contains('spin') ||
    document.querySelector('#toast').textContent.includes('Обновлено'), { timeout: 5000 });
  await page.waitForFunction(() => document.querySelector('#toast').textContent.includes('Обновлено'), { timeout: 8000 });
  assert.ok(requests.filter((u) => u.includes('/api/v1/schedule')).length > n, 'обновление ходит в API');
  await wait(500);
  assert.equal(await page.$eval('#view', (v) => v.style.transform), '', 'экран вернулся на место');
});

test('свайп по расписанию: вправо — предыдущий день; влево и вертикально — ничего', async () => {
  await goTab('cal');
  const sel = () => page.$eval('.week [aria-selected="true"]', (b) => b.dataset.dd);
  const d0 = await sel();
  await drag('#view', 220, 0);
  await wait(700);
  const d1 = await sel().catch(() => null);
  assert.ok(d1 && d1 < d0, `предыдущий день: ${d0} → ${d1}`);
  await drag('#view', -220, 0);
  await wait(700);
  assert.equal(await sel(), d1, 'свайп влево не листает');
  await drag('#view', 10, 160);
  await wait(500);
  assert.equal(await sel(), d1, 'вертикальное движение день не меняет');
});

test('конфетти за выполненное ДЗ, при снятии отметки — нет', async () => {
  await goTab('hw');
  // список перерисовывается фоновым обновлением: элемент ищем заново прямо перед нажатием
  const id = await page.$eval('[data-hw][aria-checked="false"]', (b) => b.dataset.hw);
  const sel = `[data-hw="${id}"]`;
  const tap = async () => {
    await page.$eval(sel, (b) => b.scrollIntoView({ block: 'center' }));
    await wait(200);
    await page.click(sel);
  };
  await tap();
  const flying = await page.$$eval('.confetti', (c) => c.length);
  assert.ok(flying >= 20, `конфетти разлетелись: ${flying}`);
  await wait(1800);
  assert.equal(await page.$$eval('.confetti', (c) => c.length), 0, 'и убрались');
  // выполненное ушло под «Выполненные · N» — раскрыть и снять отметку
  assert.equal(await page.$(sel), null, 'выполненное спрятано');
  await page.$eval('#view .donebar', (b) => b.scrollIntoView({ block: 'center' })); await wait(200);
  await page.click('#view .donebar'); await wait(500);
  await tap();   // вернуть как было
  assert.equal(await page.$$eval('.confetti', (c) => c.length), 0, 'снятие отметки без конфетти');
  await page.evaluate(() => { prefs.set('hw-done', ''); render(); });
  await wait(600);
});

test('медленная загрузка: скелетон с переливом, потом плавная подмена без следов', async () => {
  const p2 = await browser.newPage();
  await p2.setViewport({ width: 390, height: 844 });
  await p2.setRequestInterception(true);
  p2.on('request', (r) => (r.url().includes('/api/v1/me') ? setTimeout(() => r.continue(), 1500) : r.continue()));
  await p2.goto(BASE + '/phone?as=anna.ivanova@example.test');
  await p2.waitForSelector('.sk', { timeout: 5000 });
  const anim = await p2.$eval('.sk', (e) => getComputedStyle(e).animationName);
  assert.equal(anim, 'shimmer', 'скелетон переливается');
  await p2.waitForFunction(() => !document.querySelector('#view .sk'), { timeout: 10000 });
  await wait(900);
  assert.equal(await p2.$$eval('.view[aria-hidden="true"]', (g) => g.length), 0, 'призрак скелетона убран');
  assert.ok(await p2.$eval('#view', (v) => v.children.length > 0), 'данные на экране');
  await p2.close();
});
