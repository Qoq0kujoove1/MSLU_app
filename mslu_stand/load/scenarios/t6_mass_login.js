// Т6. Массовый вход: RATE входов/с (по умолчанию 5), AD отвечает за 300 мс (MSLU_FAKE_AD_DELAY).
// Успех: вход быстрее 1 с у 95 %. На каждый вход — 2 обращения к AD (bind и чтение статуса).
import http from 'k6/http';
import { BASE, env, pick, summaryTrendStats } from './lib.js';

export const options = {
  scenarios: {
    login: { executor: 'constant-arrival-rate', rate: +env('RATE', 5), timeUnit: '1s', duration: env('DURATION', '15m'),
      preAllocatedVUs: 20, maxVUs: 200 },
  },
  thresholds: { http_req_failed: ['rate<0.005'], 'http_req_duration{name:login}': ['p(95)<1000'] },
  summaryTrendStats,
};

export default function () {
  const u = pick();
  http.post(`${BASE}/api/v1/auth/login`,
    JSON.stringify({ login: u.l, password: 'mslu2026', device_id: `k6-${__VU}-${__ITER}` }),
    { headers: { 'Content-Type': 'application/json' }, tags: { name: 'login' } });
}
