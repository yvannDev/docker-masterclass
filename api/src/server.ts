import os from "node:os";
import { createApp } from "./app.js";

const port = Number(process.env.PORT ?? 3000);
const host = process.env.HOST ?? "0.0.0.0";
const server = createApp();

// Timeouts explicites : on ne laisse jamais une connexion lente monopoliser une instance (anti-slowloris).
server.headersTimeout = 10_000;
server.requestTimeout = 15_000;
server.keepAliveTimeout = 5_000;

server.listen(port, host, () => {
  console.log(JSON.stringify({ msg: "api_started", instance: os.hostname(), port }));
});

// Arrêt propre : `docker stop` envoie SIGTERM, on finit les requêtes en cours puis on sort.
// (Possible parce que node est PID 1 grâce à la forme "exec" du CMD, voir le Dockerfile.)
function shutdown(signal: string): void {
  console.log(JSON.stringify({ msg: "shutdown", signal, instance: os.hostname() }));
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(1), 8_000).unref();
}
process.on("SIGTERM", () => shutdown("SIGTERM"));
process.on("SIGINT", () => shutdown("SIGINT"));
