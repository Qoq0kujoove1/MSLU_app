// Т4. Долгая работа: 20 запросов/с и правка расписания раз в минуту, 8 часов.
// Успех: нет ошибок; память и число соединений не растут (смотреть docker stats и pg_stat_activity, README).
import { appRequest, apiThresholds, env, pick, stand, summaryTrendStats } from './lib.js';

const DURATION = env('DURATION', '8h');

export const options = {
  scenarios: {
    app: { executor: 'constant-arrival-rate', exec: 'app', rate: +env('RATE', 20), timeUnit: '1s', duration: DURATION,
      preAllocatedVUs: 20, maxVUs: 200 },
    changes: { executor: 'constant-arrival-rate', exec: 'changes', rate: 1, timeUnit: '1m', duration: DURATION,
      preAllocatedVUs: 1, maxVUs: 2 },
  },
  thresholds: Object.assign({ http_req_failed: ['rate<0.001'] }, apiThresholds),
  summaryTrendStats,
};

export function app() { appRequest(pick()); }
export function changes() { stand('/stand/load/change', { groups: 1, mode: 'override' }); }
