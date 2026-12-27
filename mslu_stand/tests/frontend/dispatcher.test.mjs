// Диспетчерская стенда: правка шаблона «с этой даты» и разовая отмена доходят до студента
// через Sync worker. Работает с запущенным стендом (MSLU_URL), стенд сбрасывается.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import puppeteer from 'puppeteer-core';
import { setStudyDay, realTime } from './studyday.mjs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const BASE = process.env.MSLU_URL || 'http://127.0.0.1:8000';
const CHROME = process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const ANNA = 'anna.ivanova@example.test';
let browser, page;

const get = async path => (await fetch(BASE + path)).json();
const post = (path, body) => fetch(BASE + path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });

async function waitNote(title, since) {
  for (let i = 0; i < 60; i++) {
    const n = await get(`/api/v1/notifications?as=${ANNA}`);
    const hit = n.items.find(x => x.title === title && x.created_at > since);
    if (hit) return hit;
    await new Promise(r => setTimeout(r, 500));
  }
  return null;
}
const serverNow = async () => (await get('/stand/overview')).clock.now;

before(async () => {
  await post('/stand/reset', {});
  await setStudyDay(BASE);
  browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--no-first-run'] });
  page = await browser.newPage();
  await page.setViewport({ width: 1440, height: 900 });
  await page.goto(BASE + '/');
  await page.waitForSelector('#srcList .src, #srcList .empty-note');
});

after(async () => {
  await realTime(BASE);
  await post('/stand/reset', {});
  await browser?.close();
});

test('день показывает чётность недели', async () => {
  await page.waitForFunction(() => /неделя|Вне учебного/.test(document.querySelector('#dayInfo').textContent));
});

test('«С этой даты (шаблон)»: одно уведомление «Расписание по предмету изменено»', async () => {
  await page.click('#daySeg [data-d="7"]');
  await page.waitForFunction(() => document.querySelector('#daySeg [data-d="7"]').getAttribute('aria-pressed') === 'true');
  await page.click('#scopeSeg [data-s="template"]');
  const sel = 'select[data-room][data-tpl*="-all-"]';
  await page.waitForSelector(sel);
  const value = await page.$eval(sel, s => s.options[1].value);
  const since = await serverNow();
  await page.select(sel, value);
  const note = await waitNote('Расписание по предмету изменено', since);
  assert.ok(note, 'уведомление дошло через Sync worker');
  assert.match(note.body, new RegExp(value.split('|')[1]));
  await page.screenshot({ path: process.env.SHOT || join(tmpdir(), 'mslu-dispatcher.png') });   // для глаз, не в репозиторий
});

test('«Только эта дата»: отмена пары завтра — уведомление «Пара отменена»', async () => {
  await page.click('#scopeSeg [data-s="date"]');
  for (const d of ['1', '0']) {
    await page.click(`#daySeg [data-d="${d}"]`);
    await new Promise(r => setTimeout(r, 1500));
    const btn = await page.$('button[data-cancel="1"][data-tpl*="-all-"]');
    if (!btn) continue;
    const since = await serverNow();
    await btn.click();
    assert.ok(await waitNote('Пара отменена', since));
    await page.waitForSelector('button[data-cancel="0"]');   // кнопка стала «Вернуть»
    return;
  }
  assert.fail('ни сегодня, ни завтра нет пар для всей группы');
});
