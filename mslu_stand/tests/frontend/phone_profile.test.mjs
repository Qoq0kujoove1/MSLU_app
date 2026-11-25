// Профиль телефона стенда (этап 6): смены пароля в приложении нет — кнопка ведёт на сайт МГЛУ;
// справка — только заказ (вид, куда, количество), без статуса и PDF.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import puppeteer from 'puppeteer-core';

const BASE = process.env.MSLU_URL || 'http://127.0.0.1:8000';
const CHROME = process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
let browser, page;

before(async () => {
  browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--no-first-run'] });
  page = await browser.newPage();
  await page.setViewport({ width: 390, height: 844 });
  await page.goto(BASE + '/phone?as=elena.smirnova@example.test');   // демо стенда без входа
  await page.waitForSelector('#nav [data-t="me"]', { timeout: 15000 });
  await new Promise((r) => setTimeout(r, 2500));   // первая загрузка данных
  await page.click('#nav [data-t="me"]');
  await page.waitForSelector('[data-pwd]', { timeout: 10000 });
});

after(async () => { await browser?.close(); });

test('«Сменить пароль» открывает страницу МГЛУ, формы смены пароля нет', async () => {
  const label = await page.$eval('[data-pwd]', (b) => b.textContent);
  assert.match(label, /на сайте МГЛУ/);
  assert.equal(await page.$('[data-sec]'), null);
  // Открывает вкладку браузер; проверяем, что приложение просит открыть именно страницу вуза.
  await page.evaluate(() => { window.__opened = []; window.open = (u) => { window.__opened.push(u); return null; }; });
  await page.$eval('[data-pwd]', (b) => b.scrollIntoView({ block: 'center' }));   // строка внизу, под панелью навигации
  await page.click('[data-pwd]');
  const opened = await page.evaluate(() => window.__opened);
  assert.deepEqual(opened, [await page.evaluate(() => MSLU_PASSWORD_URL)]);
  assert.equal(await page.$('#p0'), null, 'полей «текущий/новый пароль» нет');
});

test('справка: заказ с количеством и «куда», без статуса и PDF', async () => {
  await page.click('[data-cert]');
  await page.waitForSelector('#cOrder');
  await new Promise((r) => setTimeout(r, 500));   // панель въезжает справа: нажимать после конца анимации
  await page.click('#cbody [data-n="2"]');
  await page.type('#cTo', 'Деканат, проверка k6');
  await page.click('#cOrder');
  await page.waitForFunction(() => document.querySelector('#cbody').textContent.includes('Деканат, проверка k6'),
    { timeout: 10000 });
  const text = await page.$eval('#cbody', (b) => b.textContent);
  assert.match(text, /2 экз\./);
  assert.doesNotMatch(text, /PDF|Готовится|Готова|Отказ/, 'статуса и PDF нет');
  const r = await fetch(`${BASE}/api/v1/documents?as=elena.smirnova@example.test`);
  const items = (await r.json()).items;
  assert.equal(items[0].destination, 'Деканат, проверка k6');
  assert.equal(items[0].copies, 2);
});
