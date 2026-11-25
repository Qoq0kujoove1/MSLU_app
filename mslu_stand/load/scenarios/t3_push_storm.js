// Т3. Шторм push: правка шаблона у GROUPS групп (15 групп ≈ 300 студентов, 500 групп = 10 тыс.),
// студенты реагируют за 30–60 с, параллельно идёт фон Т1. Успех: push p95 < 5 с, API держит Т1.
// Задержка push — от строки очереди до отметки «отправлено» (FakeSender, без сети провайдера).
import { Gauge } from 'k6/metrics';
import http from 'k6/http';
import { appRequest, apiThresholds, auth, BASE, env, pick, stand, stats, summaryTrendStats, users } from './lib.js';

const GROUPS = +env('GROUPS', 15);
const pushP50 = new Gauge('push_p50_seconds');
const pushP95 = new Gauge('push_p95_seconds');
const pushP99 = new Gauge('push_p99_seconds');
const e2eP95 = new Gauge('change_to_push_p95_seconds');
const pushed = new Gauge('push_sent');

export const options = {
  scenarios: {
    background: { executor: 'constant-arrival-rate', exec: 'background', rate: +env('RATE', 200), timeUnit: '1s',
      duration: '150s', preAllocatedVUs: 100, maxVUs: 1000 },
    change: { executor: 'shared-iterations', exec: 'change', vus: 1, iterations: 1, startTime: '10s' },
    react: { executor: 'ramping-arrival-rate', exec: 'react', startTime: '15s', startRate: 1, timeUnit: '1s',
      preAllocatedVUs: 100, maxVUs: 1000,
      stages: [{ target: +env('REACT_RATE', 10), duration: '30s' }, { target: +env('REACT_RATE', 10), duration: '30s' },
        { target: 0, duration: '10s' }] },
    collect: { executor: 'shared-iterations', exec: 'collect', vus: 1, iterations: 1, startTime: '140s' },
  },
  thresholds: Object.assign({ push_p95_seconds: ['value<5'], push_sent: ['value>0'] }, apiThresholds),
  summaryTrendStats,
};

export function background() { appRequest(pick()); }

export function change() {
  const r = stand('/stand/load/change', { groups: GROUPS, mode: 'template' });
  console.log(`изменено шаблонов: ${r.json('changed')}`);
}

export function react() {
  const u = pick();
  http.get(`${BASE}/api/v1/notifications`, auth(u, 'notifications'));
  http.get(`${BASE}/api/v1/schedule`, auth(u, 'schedule'));
}

export function collect() {
  const s = stats(200);
  const p = s.push_p || [0, 0, 0];
  pushP50.add(p[0]); pushP95.add(p[1]); pushP99.add(p[2]);
  e2eP95.add((s.e2e_p || [0, 0])[1]);
  pushed.add((s.outbox || {}).sent || 0);
  console.log(`очередь: ${JSON.stringify(s.outbox)}; push p50/p95/p99 ${JSON.stringify(s.push_p)}; ` +
              `правка→отправка p50/p95/p99 ${JSON.stringify(s.e2e_p)}; студентов в выборке ${users.length}`);
}
