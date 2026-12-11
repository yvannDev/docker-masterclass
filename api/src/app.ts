import http from "node:http";
import os from "node:os";

export interface WhoAmI {
  /** Identifiant de l'instance = hostname du conteneur (= début de l'ID Docker). */
  instance: string;
  pid: number;
  startedAt: string;
  uptimeSeconds: number;
  /** Nombre de requêtes servies PAR CETTE INSTANCE depuis son démarrage. */
  requestsServed: number;
}

const MAX_WORK_MS = 2_000;

/** Log structuré (JSON, une ligne) : facile à collecter avec `docker logs`. */
function log(fields: Record<string, unknown>): void {
  console.log(JSON.stringify({ ts: new Date().toISOString(), instance: os.hostname(), ...fields }));
}

function sendJson(res: http.ServerResponse, status: number, body: unknown): void {
  const payload = JSON.stringify(body);
  res.writeHead(status, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": Buffer.byteLength(payload),
    // Les réponses dynamiques ne doivent jamais être mises en cache par un intermédiaire.
    "Cache-Control": "no-store",
  });
  res.end(payload);
}

export function createApp(): http.Server {
  const startedAt = new Date();
  let requestsServed = 0;

  return http.createServer((req, res) => {
    const url = new URL(req.url ?? "/", "http://localhost");
    const began = process.hrtime.bigint();

    res.on("finish", () => {
      const ms = Number(process.hrtime.bigint() - began) / 1e6;
      if (url.pathname !== "/health") {
        log({ method: req.method, path: url.pathname, status: res.statusCode, ms: Math.round(ms) });
      }
    });

    if (req.method !== "GET" && req.method !== "HEAD") {
      return sendJson(res, 405, { error: "method_not_allowed" });
    }

    switch (url.pathname) {
      case "/health":
        return sendJson(res, 200, { status: "ok" });

      case "/api/whoami": {
        requestsServed += 1;
        const body: WhoAmI = {
          instance: os.hostname(),
          pid: process.pid,
          startedAt: startedAt.toISOString(),
          uptimeSeconds: Math.round((Date.now() - startedAt.getTime()) / 1000),
          requestsServed,
        };
        return sendJson(res, 200, body);
      }

      case "/api/work": {
        // Simule un traitement lent (borné pour éviter qu'on s'en serve pour saturer le service).
        const asked = Number(url.searchParams.get("ms") ?? "100");
        const ms = Number.isFinite(asked) ? Math.min(Math.max(asked, 0), MAX_WORK_MS) : 100;
        requestsServed += 1;
        return void setTimeout(() => sendJson(res, 200, { instance: os.hostname(), workedMs: ms }), ms);
      }

      default:
        return sendJson(res, 404, { error: "not_found" });
    }
  });
}
