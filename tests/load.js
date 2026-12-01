// Teste de carga para demonstrar o HPA escalando o app web (3 -> 9 réplicas).
//   k6 run tests/load.js
//   k6 run -e BASE_URL=https://kubeadm.eulerazevedo.eng.br tests/load.js
// Em outro terminal: kubectl -n demo get hpa web -w
import http from 'k6/http';
import { check } from 'k6';

const BASE_URL = __ENV.BASE_URL || 'https://kubeadm.eulerazevedo.eng.br';

export const options = {
  scenarios: {
    rampa: {
      executor: 'ramping-arrival-rate',
      startRate: 20,
      timeUnit: '1s',
      preAllocatedVUs: 50,
      maxVUs: 300,
      stages: [
        { target: 150, duration: '1m' }, // sobe a carga
        { target: 300, duration: '3m' }, // sustenta: o HPA reage aqui
        { target: 0, duration: '1m' },   // desce: o HPA reduz depois da janela de estabilização
      ],
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],   // menos de 1% de erros
    http_req_duration: ['p(95)<800'], // p95 abaixo de 800 ms
  },
};

export default function () {
  const res = http.get(`${BASE_URL}/api/whoami`);
  check(res, {
    'status 200': (r) => r.status === 200,
    'respondeu um pod': (r) => r.json('app.pod') !== '',
  });
}
