import assert from "node:assert/strict";
import type { AddressInfo } from "node:net";
import { after, before, describe, it } from "node:test";
import { createApp, type WhoAmI } from "./app.js";

describe("API", () => {
  const server = createApp();
  let base = "";

  before(async () => {
    await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
    base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  });
  after(() => server.close());

  it("GET /health répond 200", async () => {
    const res = await fetch(`${base}/health`);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { status: "ok" });
  });

  it("GET /api/whoami identifie l'instance et compte les requêtes", async () => {
    const first = (await (await fetch(`${base}/api/whoami`)).json()) as WhoAmI;
    const second = (await (await fetch(`${base}/api/whoami`)).json()) as WhoAmI;
    assert.ok(first.instance.length > 0);
    assert.equal(second.requestsServed, first.requestsServed + 1);
  });

  it("GET /api/work borne la durée demandée", async () => {
    const res = await fetch(`${base}/api/work?ms=999999`);
    const body = (await res.json()) as { workedMs: number };
    assert.equal(body.workedMs, 2000);
  });

  it("refuse les méthodes autres que GET/HEAD", async () => {
    const res = await fetch(`${base}/api/whoami`, { method: "DELETE" });
    assert.equal(res.status, 405);
  });

  it("renvoie 404 sur une route inconnue", async () => {
    const res = await fetch(`${base}/nope`);
    assert.equal(res.status, 404);
  });
});
