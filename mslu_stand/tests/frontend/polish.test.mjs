// Мелкие недочёты телефона: верх экрана, задние разделы при нажатиях, медленный и случайный свайп, разделы главной.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import puppeteer from 'puppeteer-core';
import { setStudyDay, realTime } from './studyday.mjs';

const BASE = process.env.MSLU_URL || 'http://127.0.0.1:8000';
const CHROME = process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
let browser, page;

// Ведёт мышь медленно: steps шагов по 40 мс.
async function slowDrag(selector, dx, dy, steps = 30, y = 380) {
  const box = await (await page.$(selector)).boundingBox();
  const x = box.x + box.width / 2 + (dx < 0 ? 80 : -80), y0 = box.y + Math.min(y, box.height / 2);
  await page.mouse.move(x, y0);
  await page.mouse.down();
  for (let i = 1; i <= steps; i++) { await page.mouse.move(x + (dx * i) / steps, y0 + (dy * i) / steps); await wait(40); }
  await page.mouse.up();
  await wait(600);
}
async function goTab(t) { await page.click(`#nav [data-t="${t}"]`); await wait(800); }
const selDay = () => page.$eval('.week [aria-selected="true"]', (b) => b.dataset.dd);
// открыть очную пару (не зависит от того, есть ли сейчас на главной карточка «Сейчас»)
const openAny = () => page.evaluate(() => { const l = LV.lessons.find((x) => !x.remote && !x.off); openLesson(l.id, null); });
const viewVisible = () => page.$eval('#view', (v) => getComputedStyle(v).visibility === 'visible');

before(async () => {
  await setStudyDay(BASE);
  browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--no-first-run'] });
  page = await browser.newPage();
  await page.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true });
  await page.goto(BASE + '/phone?as=anna.ivanova@example.test');
  await page.evaluate(() => { localStorage.setItem('mslu-swipe-hint', '1'); localStorage.setItem('mslu-theme', 'light'); localStorage.setItem('mslu-icon', 'classic'); });
  await page.reload();
  await page.waitForSelector('#nav [data-t="home"]');
  await wait(2500);
});

after(async () => { await realTime(BASE); await browser?.close(); });

test('верх экрана в цвет фона: под строкой состояния, цвет следует за темой приложения', async () => {
  const s = await page.evaluate(() => {
    const paper = getComputedStyle(document.documentElement).getPropertyValue('--paper').trim();
    return { real: document.documentElement.classList.contains('real-phone'), paper, body: getComputedStyle(document.body).backgroundColor,
      tc: document.querySelector('#themeColor').content, vp: document.querySelector('meta[name=viewport]').content };
  });
  assert.ok(s.real, 'режим настоящего телефона');
  assert.match(s.vp, /viewport-fit=cover/, 'экран заходит под строку состояния');
  assert.equal(s.tc.toUpperCase(), s.paper.toUpperCase(), 'строка состояния цвета фона');
  assert.equal(s.body, 'rgb(243, 246, 251)', 'фон страницы — фон экрана, а не «стол» стенда');
  await page.evaluate(() => { prefs.set('theme', 'dark'); applyTheme(); });
  assert.equal(await page.$eval('#themeColor', (m) => m.content.toUpperCase()), '#0A1224', 'тёмная тема — тёмная строка');
  await page.evaluate(() => { prefs.set('theme', 'light'); applyTheme(); });
});

test('главная: сводка дня одной строкой и разделы с заголовками; строка раздела ведёт в него', async () => {
  const sec = await page.$$eval('#view .sec h3', (h) => h.map((x) => x.firstChild.textContent.trim()));
  assert.ok(sec.includes('Задания и экзамены'), `разделы: ${sec}`);
  assert.ok(await page.$('#view .dsum'), 'сводка дня');
  assert.ok(!(await page.$('#view .tiles')), 'плиток без подписей больше нет');
  const rows = await page.$$eval('#view .hrow', (r) => r.map((x) => x.textContent));
  assert.ok(rows.some((r) => /Экзамен|Экзамены не назначены/.test(r)), 'экзамен строкой');
  await page.$eval('#view .hrow[data-go="hw"]', (b) => b.scrollIntoView({ block: 'center' }));
  await wait(200);
  await page.click('#view .hrow[data-go="hw"]');
  await wait(700);
  assert.equal(await page.evaluate(() => tab), 'hw');
});

test('нажатия не показывают задние разделы: панель накрывает сразу, раздел сменяется без наложения', async () => {
  await goTab('home');
  await openAny();
  await wait(40);
  assert.equal(await viewVisible(), false, 'под открывающейся панелью главной не видно');
  await wait(500);
  await page.click('#back');
  await wait(100);
  assert.equal(await viewVisible(), true, 'после закрытия главная на месте');
  await wait(500);
  await page.click('#nav [data-t="grades"]');
  await wait(30);
  assert.equal(await page.$$eval('.view-ghost', (g) => g.length), 0, 'снимка старого раздела нет');
  await wait(600);
  await page.click('#bell');
  await wait(40);
  assert.equal(await viewVisible(), false, 'под шторкой экран не виден');
  await page.click('[data-close-sheet]');
  await wait(200);
  assert.equal(await page.$eval('#phone', (p) => p.classList.contains('open')), false, 'шторка закрывается кнопкой');
});

test('свайп по дням: медленный срабатывает, с подсказкой дня; короткий и диагональный — нет', async () => {
  await goTab('cal');
  const d0 = await selDay();
  await slowDrag('#view', 40, 0, 10);
  assert.equal(await selDay(), d0, 'короткое движение не листает');
  await slowDrag('#view', 90, 70, 20);
  assert.equal(await selDay(), d0, 'диагональ при прокрутке не листает');
  const box = await (await page.$('#view')).boundingBox();
  const x = box.x + 60, y = box.y + 400;
  await page.mouse.move(x, y); await page.mouse.down();
  for (let i = 1; i <= 30; i++) { await page.mouse.move(x + 5 * i, y); await wait(40); }   // 150 px за 1,2 с
  const hint = await page.$eval('.pagehint', (h) => ({ text: h.textContent, armed: h.classList.contains('armed') }));
  await page.mouse.up(); await wait(700);
  assert.ok(hint.armed, 'у порога подсказка стала цветной');
  assert.match(hint.text, /\d/, `в подсказке день: ${hint.text}`);
  const d1 = await selDay();
  assert.ok(d1 < d0, `медленный свайп вправо — предыдущий день: ${d0} → ${d1}`);
  await slowDrag('#view', -160, 0);
  assert.equal(await selDay(), d1, 'влево не листает');
});

test('панель закрывается медленным свайпом и не закрывается недотянутым', async () => {
  await goTab('home');
  await openAny();
  await wait(600);
  await slowDrag('#detail .dbody', 100, 0, 25, 300);
  assert.equal(await page.$eval('#detail', (d) => d.classList.contains('on')), true, 'не дотянули — осталась');
  await slowDrag('#detail .dbody', -200, 0, 40, 300);
  assert.equal(await page.$eval('#detail', (d) => d.classList.contains('on')), true, 'влево не закрывается');
  await slowDrag('#detail .dbody', 180, 0, 40, 300);
  assert.equal(await page.$eval('#detail', (d) => d.classList.contains('on')), false, 'медленно дотянули — закрылась');
});

test('как в приложении: текст не копируется, экран не масштабируется, меню на месте, без прямоугольника нажатия', async () => {
  await goTab('home');
  const s = await page.evaluate(() => {
    const cs = (sel) => getComputedStyle(document.querySelector(sel));
    return { vp: document.querySelector('meta[name=viewport]').content, sel: cs('#view .top .hello').userSelect,
      tap: cs('#view .hrow').webkitTapHighlightColor, touch: cs('body').touchAction, navBottom: cs('#nav').bottom };
  });
  assert.match(s.vp, /maximum-scale=1/); assert.match(s.vp, /user-scalable=no/);
  assert.equal(s.sel, 'none', 'текст карточки не выделяется');
  assert.equal(s.tap, 'rgba(0, 0, 0, 0)', 'нет серого прямоугольника по границам кнопки');
  assert.equal(s.touch, 'pan-x pan-y', 'щипок и двойное касание не увеличивают');
  assert.equal(s.navBottom, '8px', 'нижнее меню у самого низа (на iPhone — над полоской «домой»)');
  const copied = await page.evaluate(() => { const e = new Event('copy', { cancelable: true, bubbles: true }); document.querySelector('#view .top .hello').dispatchEvent(e); return !e.defaultPrevented; });
  assert.equal(copied, false, 'копирование отменяется');
  await goTab('hw');
  await page.click('#addHw');
  await page.waitForSelector('#detail textarea, #detail input');
  assert.equal(await page.$eval('#detail textarea, #detail input', (i) => getComputedStyle(i).userSelect), 'text', 'в полях ввода текст выделяется');
  assert.ok(await page.$eval('#detail textarea, #detail input', (i) => parseFloat(getComputedStyle(i).fontSize) >= 16), 'шрифт полей не меньше 16 px — iPhone не приближает');
  await page.click('#back');
  await wait(400);
});

test('карточка пары: «Маршрут до корпуса» — выбор навигатора, адрес корпуса, выбор запоминается', async () => {
  await page.evaluate(() => localStorage.removeItem('mslu-maps'));
  await goTab('home');
  // очная пара (у дистанционной маршрута нет — проверяем отдельно)
  const open = (remote) => page.evaluate((r) => { const l = LV.lessons.find((x) => !!x.remote === r && !x.off && (r || INFO[x.b])); if (l) openLesson(l.id, null); return !!l; }, remote);
  assert.ok(await open(false));
  await wait(600);
  const btn = await page.$eval('#detail .route .btn', (b) => b.textContent.trim());
  assert.match(btn, /Маршрут до корпуса/);
  assert.equal(await page.$eval('#detail .route-apps', (a) => a.hidden), true, 'навигаторы спрятаны до нажатия');
  await page.click('#detail .route .btn');
  const apps = await page.$$eval('#detail .route-apps a', (a) => a.map((x) => [x.textContent, decodeURIComponent(x.href), x.target]));
  assert.deepEqual(apps.map((a) => a[0]), ['Яндекс Карты', 'Google Карты', 'Apple Карты']);
  assert.ok(apps.every((a) => /55\.7\d+,37\.5\d+/.test(a[1]) && a[2] === '_blank'), 'координаты корпуса: ' + JSON.stringify(apps));
  assert.match(apps[0][1], /^https:\/\/yandex\.ru\/maps\//); assert.match(apps[0][1], /rtt=pd/, 'Яндекс: пешком');
  assert.match(apps[0][1], /rtext=~55\.7\d+,37\.5\d+/, 'Яндекс: от моего места до координат (текст адреса приложение не понимает)');
  assert.match(apps[1][1], /travelmode=walking/);
  // выбор Google: переход отменяем (вкладка не нужна), отметка о выборе остаётся
  await page.evaluate(() => { const a = document.querySelector('#detail [data-maps="google"]'); a.addEventListener('click', (e) => e.preventDefault(), { once: true }); a.click(); });
  await page.click('#back');
  await wait(500);
  await open(false);
  await wait(600);
  assert.match(await page.$eval('#detail .route .btn', (b) => b.textContent), /Маршрут в Google Картах/, 'дальше сразу в выбранный навигатор');
  assert.ok(await page.$('#detail [data-route-more]'), 'можно выбрать другой');
  await page.click('#back');
  await wait(500);
  if (await open(true)) { await wait(600); assert.equal(await page.$('#detail .route'), null, 'у дистанционной пары маршрута нет'); await page.click('#back'); }
  await wait(400);
});
