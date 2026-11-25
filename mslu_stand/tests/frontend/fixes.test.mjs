// Выполненные ДЗ под счётчиком, все оценки при смене семестра, «Объявления» выключаются,
// видимое нажатие кнопок, экран приложения на всю высоту дисплея.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import puppeteer from 'puppeteer-core';

const BASE = process.env.MSLU_URL || 'http://127.0.0.1:8000';
const CHROME = process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
let browser, page;
let slowSettings = false;

async function goTab(t) { await page.click(`#nav [data-t="${t}"]`); await wait(800); }

before(async () => {
  browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--no-first-run'] });
  page = await browser.newPage();
  await page.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true });
  await page.setRequestInterception(true);
  page.on('request', (r) => (slowSettings && r.method() === 'POST' && r.url().includes('/settings/notifications')
    ? setTimeout(() => r.continue(), 1500) : r.continue()));
  await page.goto(BASE + '/phone?as=anna.ivanova@example.test');
  await page.evaluate(() => { localStorage.clear(); localStorage.setItem('mslu-swipe-hint', '1'); localStorage.setItem('mslu-theme', 'light'); });
  await page.reload();
  await page.waitForSelector('#nav [data-t="home"]');
  await wait(2500);
});

after(async () => { await browser?.close(); });

test('ДЗ: выполненные спрятаны, видно только их число; раскрываются и снова прячутся', async () => {
  await goTab('hw');
  const counts = await page.evaluate(() => ({ done: LV.hwItems.filter((h) => h.done).length, active: LV.hwItems.filter((h) => !h.done).length }));
  assert.ok(counts.done > 0, 'в демо есть выполненные');
  assert.equal(await page.$$eval('#view .hw.done', (x) => x.length), 0, 'выполненных не видно');
  assert.equal(await page.$$eval('#view .hw:not(.done)', (x) => x.length), counts.active);
  assert.match(await page.$eval('#view .donebar', (b) => b.textContent), new RegExp(`Выполненные${counts.done}`));
  await page.$eval('#view .donebar', (b) => b.scrollIntoView({ block: 'center' })); await wait(200);
  await page.click('#view .donebar'); await wait(500);
  assert.equal(await page.$$eval('#view .hw.done', (x) => x.length), counts.done, 'раскрылись');
  await page.click('#view .donebar'); await wait(500);
  assert.equal(await page.$$eval('#view .hw.done', (x) => x.length), 0, 'спрятались');
});

test('оценки: при смене семестра появляются все оценки, одинаково; экзамены сверху не дёргаются', async () => {
  await goTab('grades');
  const segs = await page.$$('#view [data-sess]');
  assert.ok(segs.length >= 2, 'есть несколько семестров');
  const other = await page.$eval('#view [data-sess][aria-pressed="false"]', (b) => b.dataset.sess);
  await page.click(`#view [data-sess="${other}"]`);
  await wait(30);
  const r = await page.evaluate(() => ({
    res: [...view.querySelectorAll('.res')].map((e) => e.getAnimations().length > 0),
    ex: [...view.querySelectorAll('.ex')].map((e) => e.getAnimations().length > 0),
  }));
  assert.ok(r.res.length > 1 && r.res.every(Boolean), `все оценки въезжают: ${r.res}`);
  assert.ok(r.ex.every((x) => !x), 'экзамены не анимируются — они не поменялись');
});

test('«Объявления»: выключаются и не отскакивают, даже если ответ сервера медленный, а экран перерисовался', async () => {
  await goTab('me');
  const sw = '[data-sw="announcements"]';
  const state = () => page.$eval(sw, (b) => b.getAttribute('aria-checked'));
  const server = () => page.evaluate(() => fetch('/api/v1/settings/notifications?as=anna.ivanova@example.test').then((r) => r.json()).then((j) => j.announcements));
  const was = await state();
  await page.$eval(sw, (b) => b.scrollIntoView({ block: 'center' })); await wait(200);
  slowSettings = true;
  await page.click(sw);
  await wait(200);
  await page.evaluate(() => { LV.dirty = true; lvRefreshView(true); });   // фоновая перерисовка, пока ответа нет
  await page.evaluate(() => lvLoadSlow());                                 // и фоновая загрузка со старым значением
  assert.equal(await state(), String(was !== 'true'), 'переключатель не отскочил');
  await wait(1800);
  slowSettings = false;
  assert.equal(String(await server()), String(was !== 'true'), 'на сервере тоже');
  await page.evaluate(() => lvRefreshView(true));
  assert.equal(await state(), String(was !== 'true'), 'и после перерисовки');
  await page.click(sw); await wait(800);   // вернуть как было
});

test('кнопки видно продавливаются: «Назад», иконки, меню — держится даже при коротком нажатии', async () => {
  await page.evaluate(() => { mapB = 'o36'; openMap(null); });
  await wait(600);
  const b = await (await page.$('#back')).boundingBox();
  await page.mouse.move(b.x + b.width / 2, b.y + b.height / 2);
  await page.mouse.down();
  const pressed = await page.$eval('#back', (x) => ({ cls: x.classList.contains('pressed'), t: getComputedStyle(x).transform }));
  await page.mouse.up();
  const still = await page.$eval('#back', (x) => x.classList.contains('pressed')).catch(() => false);
  assert.ok(pressed.cls, '«Назад» продавлен');
  assert.ok(still, 'короткое нажатие видно ещё ~140 мс после отпускания');
  await wait(600);
  for (const sel of ['#bell', '#nav [data-t="grades"]', '#view .quick button']) {
    if (!(await page.$(sel))) continue;
    const box = await (await page.$(sel)).boundingBox();
    await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2); await page.mouse.down();
    assert.ok(await page.$eval(sel, (x) => x.classList.contains('pressed')), sel);
    await page.mouse.move(box.x + box.width / 2 + 40, box.y + box.height / 2 - 40);   // повёл — это жест, нажатие снимается
    await page.mouse.up(); await wait(300);
    assert.equal(await page.$eval(sel, (x) => x.classList.contains('pressed')), false, sel);
  }
});

test('приложение с экрана «Домой»: обычная строка состояния (с прозрачной iOS даёт окно короче экрана — полоса снизу)', async () => {
  const r = await page.evaluate(() => ({ style: document.querySelector('meta[name="apple-mobile-web-app-status-bar-style"]').content,
    tc: document.querySelector('#themeColor').content.toUpperCase(), paper: getComputedStyle(document.documentElement).getPropertyValue('--paper').trim().toUpperCase(),
    bottom: document.querySelector('#phone').getBoundingClientRect().bottom, vh: innerHeight }));
  assert.equal(r.style, 'default');
  assert.equal(r.tc, r.paper, 'строка состояния — цвета фона экрана');
  assert.equal(r.bottom, r.vh, 'экран приложения не выходит за окно — меню не обрезается');
});

test('карточка пары: «Вход в корпус» — кнопка на карту этого здания; «Назад» возвращает в карточку', async () => {
  const id = await page.evaluate(() => { const l = LV.lessons.find((x) => !x.remote && !x.off && x.b === 'o36') || LV.lessons.find((x) => !x.remote && !x.off); openLesson(l.id, null); return l.b; });
  await wait(600);
  assert.equal(await page.$('#detail .drow:not(.dlink) .dk') && await page.$$eval('#detail .dk', (k) => k.some((x) => x.textContent === 'Как войти')), false, 'текста «Как войти» нет');
  await page.$eval('#detail [data-entry]', (b) => b.scrollIntoView({ block: 'center' })); await wait(200);
  await page.click('#detail [data-entry]'); await wait(600);
  assert.equal(await page.$eval('#detail .dh span', (s) => s.textContent), 'Карта корпусов');
  assert.equal(await page.evaluate(() => mapB), id, 'карта на корпусе пары');
  await page.click('#back'); await wait(600);
  assert.equal(await page.$eval('#detail .dh span', (s) => s.textContent), 'Пара', '«Назад» — снова карточка пары');
  await page.click('#back'); await wait(500);
});

test('свайп вправо: без стрелки, панель гаснет и плавно уезжает, экран под ней виден', async () => {
  await page.evaluate(() => { mapB = 'o36'; openMap(null); });
  await wait(600);
  assert.equal(await page.$('.swipe-back'), null, 'стрелки нет');
  const box = await (await page.$('#detail .dbody')).boundingBox();
  const x = box.x + 60, y = box.y + 200;
  await page.mouse.move(x, y); await page.mouse.down();
  for (let i = 1; i <= 20; i++) { await page.mouse.move(x + 9 * i, y); await wait(25); }
  const mid = await page.evaluate(() => ({ op: +getComputedStyle(document.querySelector('#detail')).opacity,
    under: getComputedStyle(view).visibility, tf: view.style.transform }));
  assert.equal(mid.op, 1, 'пока тянут — плотная, текст не накладывается');
  assert.equal(mid.under, 'visible', 'экран под панелью виден');
  assert.match(mid.tf, /translateX\(-\d/, 'и выезжает из сдвига');
  await page.mouse.up();
  await wait(170);
  assert.equal(await page.$eval('#detail', (d) => d.classList.contains('on')), true, 'ещё уезжает, а не исчезла сразу');
  const op = await page.$eval('#detail', (d) => +getComputedStyle(d).opacity);
  assert.ok(op < 0.75, `уходя, гаснет: ${op}`);
  assert.equal(await page.evaluate(() => getComputedStyle(view).visibility), 'visible', 'экран под ней не мигает');
  await wait(400);
  assert.equal(await page.$eval('#detail', (d) => d.classList.contains('on')), false, 'закрылась');
  assert.equal(await page.evaluate(() => view.style.transform + view.style.filter), '', 'следов жеста не осталось');
});
