// Т1. Утренний пик: плавно до RATE запросов/с (me, schedule со since_version, notifications).
// Успех: p95 < 100 мс, ошибок < 0,5 %. По умолчанию как в разделе 10: 200/с, 5 + 10 минут.
import { appRequest, apiThresholds, env, pick, summaryTrendStats } from './lib.js';

const RATE = +env('RATE', 200);

export const options = {
  scenarios: {
    morning: {
      executor: 'ramping-arrival-rate', startRate: 5, timeUnit: '1s', preAllocatedVUs: 100, maxVUs: 1000,
      stages: [{ target: RATE, duration: env('RAMP', '5m') }, { target: RATE, duration: env('HOLD', '10m') }],
    },
  },
  thresholds: Object.assign({ http_req_duration: ['p(95)<100'] }, apiThresholds),
  summaryTrendStats,
};

export default function () { appRequest(pick()); }
