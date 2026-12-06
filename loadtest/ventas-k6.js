// Trabajo final: prueba de carga de POST /predict con un número FIJO de usuarios.
// La corre loadtest/ventas-matriz.sh dentro del cluster (Job ventas-k6), una vez por
// cada combinación de réplicas (1, 3, 5) y usuarios simultáneos (1, 2, 5, 10).
//
//   k6 run -e API_URL=http://localhost:8000 -e VUS=5 -e DURATION=60s loadtest/ventas-k6.js
//
// Cada usuario manda una compra tras otra, sin pausa: mide la capacidad de la API.
// Las compras son combinaciones típicas de productos base (no son facturas reales).
import http from "k6/http";
import { check } from "k6";

const API_URL = __ENV.API_URL || "http://localhost:8000";
const VUS = Number(__ENV.VUS || 1);
const DURATION = __ENV.DURATION || "60s";

export const options = {
  scenarios: {
    fijo: { executor: "constant-vus", vus: VUS, duration: DURATION },
  },
  summaryTrendStats: ["avg", "min", "med", "p(90)", "p(95)", "p(99)", "max"],
  thresholds: { http_req_failed: ["rate<0.05"] },
};

const COMPRAS = [
  ["Placa STD 12,5", "Montante 34", "Solera 35"],
  ["Placa STD 12,5", "Montante 69", "Solera 70", "T2 aguja"],
  ["Placa STD 12,5", "Montante 34", "Solera 35", "T2 aguja", "Masilla LPU"],
  ["Placa STD 9,5", "Perfil larguero", "Perfil perimetral", "Travesaño 0,61"],
  ["Placa verde 12,5", "Montante 34", "Solera 35", "T1 aguja"],
  ["Placa roja 12,5", "Montante 69", "Solera 70", "Cinta de papel"],
  ["Superboard 8 mm", "PGC 100", "PGU 100", "T3 aguja"],
  ["OSB 11,1 mm", "PGC 70", "PGU 70", "Siding 8 mm"],
  ["Placa STD 12,5", "Omega", "Ángulo de ajuste", "Alambre galvanizado"],
  ["Multiplaca 6 mm", "Montante 34", "Solera 35"],
  ["Masilla LPU", "Cinta de papel"],
  ["Placa STD 12,5"],
];

export default function () {
  const productos = COMPRAS[Math.floor(Math.random() * COMPRAS.length)];
  const body = JSON.stringify({ cliente: 1000 + __VU, mes: "2026-09", productos });
  const res = http.post(`${API_URL}/predict`, body, {
    headers: { "Content-Type": "application/json" },
    tags: { endpoint: "predict" },
  });
  check(res, { "predict 200": (r) => r.status === 200 });
}

// Al final, una línea JSON con lo que va a la tabla del informe.
export function handleSummary(data) {
  const m = data.metrics;
  const fila = {
    vus: VUS,
    pedidos: m.http_reqs.values.count,
    pedidos_por_segundo: +m.http_reqs.values.rate.toFixed(2),
    p50_ms: +m.http_req_duration.values.med.toFixed(1),
    p95_ms: +m.http_req_duration.values["p(95)"].toFixed(1),
    p99_ms: +m.http_req_duration.values["p(99)"].toFixed(1),
    errores_pct: +(100 * m.http_req_failed.values.rate).toFixed(2),
  };
  return { stdout: `RESULTADO ${JSON.stringify(fila)}\n` };
}
