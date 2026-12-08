// Т7. Объём синка: 500 групп, CHANGES изменений в минуту (разовые замены аудитории на ближайшую неделю).
// Лаг = обнаружено нашим синком − изменено «в вузе» (schedule_changes). В этот момент изменение уже
// видно в API. Успех: p95 лага < LAG_LIMIT с (в бою 600, на стенде 60); воркеру хватает одного.
import { Trend, Gauge } from 'k6/metrics';
import { appRequest, env, pick, stand, stats, summaryTrendStats } from './lib.js';

const DURATION = env('DURATION', '1h');
const seconds = (d) => (d.endsWith('h') ? +d.slice(0, -1) * 3600 : d.endsWith('m') ? +d.slice(0, -1) * 60 : +d.slice(0, -1));
const syncLag = new Trend('sync_lag_seconds');
const detected = new Gauge('changes_detected');

export const options = {
  scenarios: {
    changes: { executor: 'constant-arrival-rate', exec: 'change', rate: +env('CHANGES', 50), timeUnit: '1m',
      duration: DURATION, preAllocatedVUs: 5, maxVUs: 20 },
    app: { executor: 'constant-arrival-rate', exec: 'app', rate: +env('RATE', 20), timeUnit: '1s', duration: DURATION,
      preAllocatedVUs: 20, maxVUs: 200 },
    collect: { executor: 'shared-iterations', exec: 'collect', vus: 1, iterations: 1,
      startTime: `${seconds(DURATION) + +env('SETTLE', 120)}s` },
  },
  thresholds: { sync_lag_seconds: [`p(95)<${env('LAG_LIMIT', 60)}`], changes_detected: ['value>0'],
    http_req_failed: ['rate<0.005'] },
  summaryTrendStats,
};

export function change() { stand('/stand/load/change', { groups: 1, mode: 'override' }); }
export function app() { appRequest(pick()); }

export function collect() {
  const s = stats(seconds(DURATION) + +env('SETTLE', 120) + 60);
  (s.lags || []).forEach((x) => syncLag.add(+x));
  detected.add(s.changes);
  console.log(`изменений обнаружено ${s.changes}; лаг p50/p95/p99 ${JSON.stringify(s.lag_p)}, макс ${s.lag_max}; ` +
              `push p50/p95/p99 ${JSON.stringify(s.push_p)}; группы ${JSON.stringify(s.groups)}`);
}
