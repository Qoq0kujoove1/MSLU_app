// Т5. Медленный, потом упавший МГЛУ на фоне Т1: источник отвечает DELAY_MS, через DOWN_AFTER недоступен.
// Успех: API не замедлился (p95 < 100 мс); группы становятся stale; после восстановления — без лишних push.
import { Gauge } from 'k6/metrics';
import http from 'k6/http';
import { sleep } from 'k6';
import { appRequest, apiThresholds, auth, BASE, env, pick, stand, stats, summaryTrendStats } from './lib.js';

const DURATION = env('DURATION', '30m');
const staleShare = new Gauge('stale_share_at_end');

export const options = {
  scenarios: {
    app: { executor: 'constant-arrival-rate', exec: 'app', rate: +env('RATE', 200), timeUnit: '1s', duration: DURATION,
      preAllocatedVUs: 100, maxVUs: 1000 },
    control: { executor: 'shared-iterations', exec: 'control', vus: 1, iterations: 1, maxDuration: DURATION },
  },
  thresholds: Object.assign({ http_req_duration: ['p(95)<100'] }, apiThresholds),
  summaryTrendStats,
};

export function setup() { stand('/stand/mode', { mode: 'ok', delay_ms: +env('DELAY_MS', 10000), error_rate: 0 }); }

export function app() { appRequest(pick()); }

export function control() {
  sleep(+env('DOWN_AFTER', 600));
  stand('/stand/mode', { mode: 'down' });
  sleep(+env('MEASURE_AFTER_DOWN', 300));
  let stale = 0;
  const n = 50;
  for (let i = 0; i < n; i++) {
    const r = http.get(`${BASE}/api/v1/schedule`, auth(pick(), 'schedule'));
    if (r.status === 200 && r.json('sync.status') === 'stale') stale++;
  }
  staleShare.add(stale / n);
  console.log(`stale у ${stale} из ${n} студентов; ${JSON.stringify(stats(60).groups)}`);
}

export function teardown() { stand('/stand/mode', { mode: 'ok', delay_ms: 0, error_rate: 0 }); }
