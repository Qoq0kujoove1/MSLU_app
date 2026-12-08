// Телефон стенда: вход паролем через имитацию AD, токены вместо ?as=, тихое продление,
// закрытие сессии при блокировке учётки, выход. Работает с запущенным стендом (MSLU_URL).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import puppeteer from 'puppeteer-core';

const BASE = process.env.MSLU_URL || 'http://127.0.0.1:8000';
const CHROME = process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const PASSWORD = 'mslu2026';
let browser, page;
const requests = [];

async function post(path, body) {
  const r = await fetch(BASE + path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
  return r.json();
}
const sql = async q => (await post('/stand/db/sql', { sql: q })).rows;
const openSessions = async () => (await sql('SELECT count(*) AS n FROM sessions WHERE revoked_at IS NULL'))[0].n;
const setLocked = locked => post('/stand/db/row', { table: 'mslu_fake.ad_accounts', pk: { sam_account_name: 'anna.ivanova' }, set: { locked } });
const storage = () => page.evaluate(() => JSON.stringify(localStorage));
const auth = () => page.evaluate(() => JSON.parse(localStorage.getItem('mslu-auth') || 'null'));

async function loginWith(password) {
  await page.waitForSelector('#login.on #lgo');
  await page.$eval('#ll', el => { el.value = 'anna.ivanova'; });
  await page.$eval('#lp', (el, p) => { el.value = p; }, password);
  await page.click('#lgo');
}

before(async () => {
  await setLocked(false);
  browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--no-first-run'] });
  page = await browser.newPage();
  await page.setViewport({ width: 390, height: 844 });
  page.on('request', r => { if (r.url().includes('/api/v1/')) requests.push({ url: r.url(), auth: r.headers().authorization || null }); });
  await page.goto(BASE + '/phone');
  await page.evaluate(() => { localStorage.clear(); localStorage.setItem('mslu-user', '-'); });
  await page.reload();
});

after(async () => {
  await setLocked(false);
  await browser?.close();
});

test('неверный пароль — ошибка, верный — вход с токенами, без ?as= и без пароля в хранилище', async () => {
  await loginWith('wrong-password');
  await page.waitForFunction(() => document.querySelector('#lerr').textContent.includes('Неверный'));
  assert.equal(await auth(), null);

  await loginWith(PASSWORD);
  await page.waitForFunction(() => !document.querySelector('#login').classList.contains('on'));
  assert.ok((await auth())?.refresh_token, 'refresh сохранён');
  requests.length = 0;
  await new Promise(r => setTimeout(r, 4500));   // пара циклов опроса (раз в 2 с)
  const api = requests.filter(r => !r.url.includes('/api/v1/auth/'));
  assert.ok(api.length >= 3, 'приложение работает');
  assert.ok(api.every(r => r.auth?.startsWith('Bearer ') && !r.url.includes('as=')), 'каждый запрос с токеном, без ?as=');
  assert.ok(!(await storage()).includes(PASSWORD), 'пароль не сохранён');
  assert.equal(await openSessions(), 1);
});

test('после перезагрузки токен молча продлевается, refresh меняется', async () => {
  const before = (await auth()).refresh_token;
  const refreshed = page.waitForResponse(r => r.url().endsWith('/api/v1/auth/refresh'));
  await page.reload();
  assert.equal((await refreshed).status(), 200);
  await page.waitForFunction(() => !document.querySelector('#login').classList.contains('on'));
  assert.notEqual((await auth()).refresh_token, before);
});

test('учётку заблокировали в AD — при продлении экран входа с причиной', async () => {
  await setLocked(true);
  await page.reload();
  await page.waitForSelector('#login.on');
  await page.waitForFunction(() => document.querySelector('#lerr').textContent.includes('отключён'));
  assert.equal(await auth(), null);
  assert.equal(await openSessions(), 0, 'сессия закрыта на сервере');
  await setLocked(false);
});

test('«Выйти» удаляет сессию на сервере', async () => {
  await loginWith(PASSWORD);
  await page.waitForFunction(() => !document.querySelector('#login').classList.contains('on'));
  assert.equal(await openSessions(), 1);
  await page.evaluate(() => lvLogout());   // то же, что кнопка «Выйти на этом устройстве» в профиле
  await page.waitForSelector('#login.on');
  for (let i = 0; i < 20 && await openSessions() > 0; i++) await new Promise(r => setTimeout(r, 100));
  assert.equal(await openSessions(), 0);
  assert.equal(await auth(), null);
});
