// Оформление и жесты телефона стенда: тёмная тема в профиле, иконка приложения, свайп «назад».
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import puppeteer from 'puppeteer-core';

const BASE = process.env.MSLU_URL || 'http://127.0.0.1:8000';
const CHROME = process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
let browser, page;

async function openProfile() {
  await page.waitForSelector('#nav [data-t="me"]', { timeout: 15000 });
  await wait(2000);
  await page.click('#nav [data-t="me"]');
  await page.waitForSelector('[data-theme-opt]', { timeout: 10000 });
}
const theme = () => page.evaluate(() => document.documentElement.dataset.theme);
// Кнопки профиля ниже края экрана, под панелью навигации: сначала прокрутить, как сделал бы человек.
async function tap(selector) {
  await page.$eval(selector, (b) => b.scrollIntoView({ block: 'center' }));
  await wait(150);
  await page.click(selector);
}
const isOpen = () => page.$eval('#detail', (d) => d.classList.contains('on'));

async function drag(selector, dx, dy, steps = 12) {
  const box = await (await page.$(selector)).boundingBox();
  const x = box.x + box.width / 2, y = box.y + Math.min(120, box.height / 2);
  await page.mouse.move(x, y);
  await page.mouse.down();
  for (let i = 1; i <= steps; i++) await page.mouse.move(x + (dx * i) / steps, y + (dy * i) / steps);
  await page.mouse.up();
  await wait(450);
}

before(async () => {
  browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--no-first-run'] });
  page = await browser.newPage();
  await page.setViewport({ width: 390, height: 844 });
  await page.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: 'light' }]);
  await page.goto(BASE + '/phone?as=anna.ivanova@example.test');
  await page.evaluate(() => { for (const k of ['theme', 'icon', 'swipe-hint']) localStorage.removeItem('mslu-' + k); });
  await page.reload();
  await openProfile();
});

after(async () => { await browser?.close(); });

test('тема в профиле: тёмная, светлая, «как в системе»; выбор запоминается', async () => {
  assert.equal(await theme(), 'light');
  await tap('[data-theme-opt="dark"]');
  assert.equal(await theme(), 'dark');
  await page.reload();
  await openProfile();
  assert.equal(await theme(), 'dark', 'после перезагрузки тема та же');
  assert.equal(await page.$eval('[data-theme-opt="dark"]', (b) => b.getAttribute('aria-pressed')), 'true');
  await tap('[data-theme-opt="system"]');
  assert.equal(await theme(), 'light', 'система светлая');
  await page.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: 'dark' }]);
  await wait(200);
  assert.equal(await theme(), 'dark', '«как в системе» следует за телефоном');
  await page.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: 'light' }]);
  await tap('[data-theme-opt="light"]');
  assert.equal(await theme(), 'light');
});

test('иконка приложения: шесть стилей, «Китайская печать» меняет знак и иконку вкладки', async () => {
  await page.$eval('[data-icons]', (b) => b.scrollIntoView({ block: 'center' }));
  await page.click('[data-icons]');
  await page.waitForSelector('.icopt');
  const names = await page.$$eval('.icopt', (bs) => bs.map((b) => b.textContent.trim()));
  assert.deepEqual(names, ['Классика', 'Китайская печать', 'Гжель', 'Ночь', 'Неон', 'Минимал']);
  await page.click('[data-icon="china"]');
  assert.equal(await page.$eval('[data-icon="china"]', (b) => b.getAttribute('aria-pressed')), 'true');
  const favicon = await page.$eval('link[rel="icon"]', (l) => decodeURIComponent(l.href));
  assert.match(favicon, /#B8321F/, 'иконка вкладки сменилась');
  // ярлык для экрана «Домой»: PNG выбранной иконки, угол залит цветом плитки (iPhone скругляет сам)
  await wait(300);   // PNG рисуется асинхронно
  const corner = await page.evaluate(async () => {
    const img = new Image(); img.src = document.querySelector('link[rel="apple-touch-icon"]').href;
    await img.decode(); const c = document.createElement('canvas'); c.width = c.height = 180;
    const g = c.getContext('2d'); g.drawImage(img, 0, 0, 180, 180); return [...g.getImageData(1, 1, 1, 1).data];
  });
  assert.deepEqual(corner, [184, 50, 31, 255], 'ярлык «Домой» — красная печать без прозрачного угла');
  await page.reload();
  await openProfile();
  assert.match(await page.$eval('[data-icons]', (b) => b.textContent), /Китайская печать/, 'выбор запомнился');
  assert.match(await page.evaluate(() => LOGO), /#B8321F/, 'знак на входе и заставке — новый');
});

test('акцентный цвет темы следует за иконкой, в светлой и тёмной теме свой', async () => {
  const accent = () => page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--blue').trim().toUpperCase());
  assert.equal(await accent(), '#B8321F', '«Китайская печать» (выбрана в прошлом тесте) — красный акцент, и после перезагрузки');
  await tap('[data-theme-opt="dark"]');
  assert.equal(await accent(), '#E8553C', 'в тёмной теме — светлее, чтобы читался на тёмном фоне');
  await tap('[data-theme-opt="light"]');
  await page.$eval('[data-icons]', (b) => b.scrollIntoView({ block: 'center' }));
  await page.click('[data-icons]');
  await page.waitForSelector('.icopt');
  await page.click('[data-icon="neon"]');
  assert.equal(await accent(), '#C0266D', 'Неон — розовый');
  await page.click('[data-icon="classic"]');
  assert.equal(await accent(), '#1F4FD8', 'Классика — фирменный синий');
  assert.equal(await page.evaluate(() => document.documentElement.dataset.accent), undefined);
  await page.click('#back');
  await wait(500);
});

test('панель закрывается свайпом вправо, влево и коротким рывком — нет', async () => {
  const openMap = async () => {
    await page.$eval('[data-map]', (b) => b.scrollIntoView({ block: 'center' }));
    await page.click('[data-map]');
    await page.waitForFunction(() => document.querySelector('#detail').classList.contains('on'));
    await wait(400);
  };
  await openMap();
  await drag('#detail .dbody', 30, 0);
  assert.equal(await isOpen(), true, 'короткий рывок — пружиной назад');
  await drag('#detail .dbody', 260, 0);
  assert.equal(await isOpen(), false, 'свайп вправо закрыл');
  await openMap();
  await drag('#detail .dbody', -260, 0);
  assert.equal(await isOpen(), true, 'свайп влево не закрывает');
  await drag('#detail .dbody', 0, 260);
  assert.equal(await isOpen(), true, 'вертикальное движение — прокрутка, а не «назад»');
  await page.click('#back');
});

test('шторка уведомлений закрывается свайпом вниз', async () => {
  await page.click('#nav [data-t="home"]');
  await wait(1200);   // главный экран въезжает после смены вкладки
  await page.click('#bell');
  await page.waitForFunction(() => document.querySelector('#phone').classList.contains('open'));
  await wait(400);
  await drag('#sheet .grab', 0, 300);
  assert.equal(await page.$eval('#phone', (p) => p.classList.contains('open')), false);
});
