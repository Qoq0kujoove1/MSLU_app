// Т2. Предел: поднимаем нагрузку, пока не начнутся ошибки или p95 не уйдёт за 1 с.
// Тест останавливается сам (abortOnFail); последняя скорость в отчёте k6 — потолок.
import { appRequest, env, pick, summaryTrendStats } from './lib.js';

export const options = {
  scenarios: {
    limit: {
      executor: 'ramping-arrival-rate', startRate: 50, timeUnit: '1s', preAllocatedVUs: 200, maxVUs: 3000,
      stages: [{ target: +env('MAX', 2000), duration: env('RAMP', '10m') }],
    },
  },
  thresholds: {
    http_req_failed: [{ threshold: 'rate<0.01', abortOnFail: true, delayAbortEval: '20s' }],
    http_req_duration: [{ threshold: 'p(95)<1000', abortOnFail: true, delayAbortEval: '20s' }],
  },
  summaryTrendStats,
};

export default function () { appRequest(pick()); }
