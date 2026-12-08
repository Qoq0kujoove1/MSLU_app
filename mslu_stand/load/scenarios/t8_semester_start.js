// Т8. Начало семестра: все нагрузочные группы без данных и в очереди (never). Ждём, пока worker загрузит все.
// Успех: все группы ok без ошибок, ни одного push (первая загрузка не шлёт уведомлений).
import { Gauge } from 'k6/metrics';
import { sleep } from 'k6';
import { env, stand, stats } from './lib.js';

const loadTime = new Gauge('cold_start_seconds');
const newNotifications = new Gauge('notifications_created');
const failedGroups = new Gauge('groups_not_ok');

export const options = {
  scenarios: { wait: { executor: 'shared-iterations', vus: 1, iterations: 1, maxDuration: env('MAX', '2h') } },
  thresholds: { notifications_created: ['value==0'], groups_not_ok: ['value==0'] },
};

export default function () {
  const before = stats(60).notifications_total;
  if (env('RESET', '1') === '1') console.log(`групп в очереди: ${stand('/stand/load/cold-start', {}).json('groups')}`);
  const t0 = Date.now();
  let s;
  for (;;) {
    sleep(5);
    s = stats(60);
    const g = s.groups || {};
    console.log(`${Math.round((Date.now() - t0) / 1000)} с: ${JSON.stringify(g)}`);
    if (!g.never) break;
  }
  loadTime.add((Date.now() - t0) / 1000);
  const g = s.groups || {};
  failedGroups.add(Object.keys(g).filter((k) => k !== 'ok').reduce((a, k) => a + g[k], 0));
  newNotifications.add(s.notifications_total - before);
}
