import http from "k6/http";
import { check, sleep } from "k6";

const BASE_URL = (__ENV.BASE_URL || "http://localhost:8000").replace(/\/+$/, "");

export const options = {
  stages: [
    { duration: "30s", target: 20 },
    { duration: "2m30s", target: 50 },
    { duration: "30s", target: 0 },
  ],
  thresholds: {
    http_req_failed: ["rate<0.05"],
    http_req_duration: ["p(95)<3000"],
  },
};

export default function () {
  const productsRes = http.get(`${BASE_URL}/api/products`);
  check(productsRes, {
    "GET /api/products status 200": (r) => r.status === 200,
  });

  const stressRes = http.get(`${BASE_URL}/api/stress?ms=300`);
  check(stressRes, {
    "GET /api/stress status 200": (r) => r.status === 200,
  });

  sleep(0.2);
}
