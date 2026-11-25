// Нижнее меню у края, быстрые действия (два нажатия), фото «Как найти», иконки без строки про магазины, аватар.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import puppeteer from 'puppeteer-core';

const BASE = process.env.MSLU_URL || 'http://127.0.0.1:8000';
const CHROME = process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
let browser, page;

const isOpen = () => page.$eval('#detail', (d) => d.classList.contains('on'));
const title = () => page.$eval('#detail .dh span', (s) => s.textContent);
async function goTab(t) { await page.click(`#nav [data-t="${t}"]`); await wait(800); }
async function tap(sel) { await page.$eval(sel, (b) => b.scrollIntoView({ block: 'center', inline: 'center' })); await wait(200); await page.click(sel); await wait(600); }
async function back() { await page.click('#back'); await wait(500); }

before(async () => {
  browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--no-first-run'] });
  page = await browser.newPage();
  await page.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true });
  await page.goto(BASE + '/phone?as=anna.ivanova@example.test');
  await page.evaluate(() => { localStorage.clear(); localStorage.setItem('mslu-swipe-hint', '1'); localStorage.setItem('mslu-theme', 'light'); });
  await page.reload();
  await page.waitForSelector('#nav [data-t="home"]');
  await wait(2500);
});

after(async () => { await browser?.close(); });

test('нижнее меню — стеклянная капсула у самого низа; под ней экран, а не полоса', async () => {
  const r = await page.evaluate(() => {
    const n = document.querySelector('#nav'), b = n.getBoundingClientRect(), cs = getComputedStyle(n);
    const under = document.elementFromPoint(innerWidth / 2, innerHeight - 3);
    const ph = document.querySelector('#phone'), pr = ph.getBoundingClientRect();
    return { phonePos: getComputedStyle(ph).position, phoneBottom: pr.bottom, vh: innerHeight,
      gap: innerHeight - b.bottom, left: b.left, radius: parseFloat(cs.borderRadius),
      blur: cs.backdropFilter || cs.webkitBackdropFilter, under: under?.id || under?.className || '' };
  });
  assert.equal(r.phonePos, 'fixed', 'экран приложения — на весь дисплей, не 100dvh (иначе на iPhone внизу полоса)');
  assert.equal(r.phoneBottom, r.vh, 'экран доходит до самого низа');
  for (const th of ['dark', 'light']) {   // фон страницы под экраном — цвет экрана в обеих темах
    const c = await page.evaluate((t) => { prefs.set('theme', t); applyTheme();
      return [getComputedStyle(document.body).backgroundColor, getComputedStyle(document.querySelector('#phone')).backgroundColor]; }, th);
    assert.equal(c[0], c[1], `${th}: фон страницы = фон экрана`);
  }
  assert.ok(r.gap <= 10, `отступ снизу ${r.gap}px`);
  assert.equal(r.left, 10); assert.ok(r.radius >= 30, 'капсула');
  assert.match(r.blur, /blur/, 'стекло: размытие того, что под меню');
  assert.doesNotMatch(String(r.under), /nav/, 'под меню — экран приложения');
});

test('капля раздела: перетекает с анимацией; меню можно вести пальцем — откроется раздел под ним', async () => {
  await page.click('#nav [data-t="hw"]');
  await wait(60);
  assert.ok(await page.$eval('#nav .navpill', (p) => p.getAnimations().length > 0), 'капля перетекает');
  await wait(800);
  const box = await (await page.$('#nav')).boundingBox();
  const y = box.y + box.height / 2;
  const from = await (await page.$('#nav [data-t="hw"]')).boundingBox(), to = await (await page.$('#nav [data-t="cal"]')).boundingBox();
  await page.mouse.move(from.x + from.width / 2, y); await page.mouse.down();
  for (let i = 1; i <= 15; i++) { await page.mouse.move(from.x + from.width / 2 + (to.x - from.x) * i / 15, y); await wait(20); }
  assert.ok(await page.$eval('#nav', (n) => n.classList.contains('lens')), 'пока ведём — линза');
  assert.equal(await page.$eval('#nav [data-hover]', (b) => b.dataset.t), 'cal', 'подсвечен раздел под пальцем');
  await page.mouse.up(); await wait(900);
  assert.equal(await page.evaluate(() => tab), 'cal', 'отпустили — открылся');
  assert.equal(await page.$eval('#nav', (n) => n.classList.contains('lens')), false);
  await page.click('#nav [data-t="home"]'); await wait(800);
});

test('главная: быстрые действия — карта на корпусе пары, справка, новое ДЗ, завтра', async () => {
  await goTab('home');
  const q = await page.$$eval('#view .quick button', (b) => b.map((x) => x.textContent.trim()));
  assert.equal(q.length, 4, q.join(' | '));
  const heroB = await page.evaluate(() => { const { cur, nx } = curNext(); const h = cur || nx; return h && !h.remote ? h.b : null; });
  await tap('#view .quick [data-map]');
  assert.equal(await title(), 'Карта корпусов');
  if (heroB) assert.equal(await page.evaluate(() => mapB), heroB, 'карта сразу на корпусе пары');
  await back();
  await tap('#view .quick [data-cert]');
  assert.equal(await title(), 'Справка об обучении');
  await back();
  await tap('#view .quick [data-addhw]');
  assert.ok(await page.$('#detail textarea, #detail input'), 'форма нового ДЗ');
  await back();
  const want = await page.evaluate(() => lvTomorrow());
  await tap('#view .quick [data-tomorrow]');
  await wait(400);
  assert.equal(await page.evaluate(() => tab), 'cal');
  assert.equal(await page.$eval('.week [aria-selected="true"]', (b) => b.dataset.dd), want, 'открыт завтрашний день');
});

test('карта корпусов: фото «Как найти» листаются, свайп по ним не закрывает панель', async () => {
  await page.evaluate(() => { mapB = 'o36'; openMap(null); });
  await wait(700);
  const ph = '#detail .photos';
  await page.$eval(ph, (p) => p.scrollIntoView({ block: 'center' }));
  await wait(300);
  const s = await page.$eval(ph, (p) => ({ ta: getComputedStyle(p).touchAction, nos: p.hasAttribute('data-noswipe'), wide: p.scrollWidth > p.clientWidth }));
  assert.equal(s.ta, 'pan-x pan-y', 'браузер даёт листать ленту по горизонтали');
  assert.ok(s.nos && s.wide, 'жест «назад» ленту не трогает, и её есть куда листать');
  const box = await (await page.$(ph)).boundingBox();
  await page.mouse.move(box.x + 300, box.y + 60); await page.mouse.down();
  for (let i = 1; i <= 20; i++) { await page.mouse.move(box.x + 300 - 12 * i, box.y + 60); await wait(20); }
  await page.mouse.up(); await wait(500);
  assert.equal(await isOpen(), true, 'панель на месте');
  await back();
});

test('иконки приложения: без строки про App Store и Google Play', async () => {
  await goTab('me');
  await tap('[data-icons]');
  const text = await page.$eval('#detail .dbody', (d) => d.textContent);
  assert.doesNotMatch(text, /App Store|Google Play/);
  await back();
});

test('аватар: своё фото — на главной и в профиле, остаётся после перезагрузки; можно убрать и выбрать цвет', async () => {
  await tap('[data-avatar]');
  assert.equal(await title(), 'Фото профиля');
  // «выбрать фото»: картинка 300×200 через поле выбора файла
  await page.evaluate(async () => {
    const c = document.createElement('canvas'); c.width = 300; c.height = 200;
    const g = c.getContext('2d'); g.fillStyle = '#E8553C'; g.fillRect(0, 0, 300, 200);
    const blob = await new Promise((r) => c.toBlob(r, 'image/png'));
    const dt = new DataTransfer(); dt.items.add(new File([blob], 'me.png', { type: 'image/png' }));
    const inp = document.querySelector('#avFile'); inp.files = dt.files; inp.dispatchEvent(new Event('change'));
  });
  await page.waitForSelector('#detail .avbig img', { timeout: 5000 });
  const size = await page.$eval('#detail .avbig img', (i) => new Promise((r) => { const im = new Image(); im.onload = () => r([im.width, im.height]); im.src = i.src; }));
  assert.deepEqual(size, [256, 256], 'обрезано в квадрат');
  const server = () => page.evaluate(() => fetch('/api/v1/me/avatar?as=anna.ivanova@example.test', { cache: 'no-store' }).then((r) => r.status));
  assert.equal(await server(), 200, 'фото на сервере');
  await back();
  assert.ok(await page.$('#view .prof .avatar img'), 'в профиле — фото');
  // «другое устройство»: локальной копии нет — фото приходит с сервера
  await page.evaluate(() => { for (const k of Object.keys(localStorage)) if (k.startsWith('mslu-avatar')) localStorage.removeItem(k); });
  await page.reload(); await wait(3000);
  assert.ok(await page.$('#view .top .avatar img'), 'на главной после перезагрузки — фото с сервера');
  await goTab('me');
  await tap('[data-avatar]');
  await page.click('#avDel'); await wait(500);
  assert.equal(await page.$('#detail .avbig img'), null, 'фото убрано');
  assert.equal(await server(), 404, 'и с сервера');
  await page.click('[data-avc="#0E8F8A"]'); await wait(300);
  await back();
  assert.equal(await page.$eval('#view .prof .avatar', (a) => getComputedStyle(a).backgroundColor), 'rgb(14, 143, 138)', 'буква на выбранном цвете');
  await page.evaluate(() => { localStorage.removeItem('mslu-' + avatarKey() + '-c'); });
});
