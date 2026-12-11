import "./style.css";

/** Réponse de GET /api/whoami (voir api/src/app.ts). */
interface WhoAmI {
  instance: string;
  pid: number;
  startedAt: string;
  uptimeSeconds: number;
  requestsServed: number;
}

/** Résultat d'UNE requête, vu depuis le navigateur. */
type Outcome =
  | { kind: "ok"; instance: string }
  | { kind: "throttled" } // 429 : refusée par la limite de débit de nginx
  | { kind: "error"; detail: string };

// Classes complètes écrites en toutes lettres : Tailwind ne génère que celles qu'il voit dans le code.
const SWATCHES = ["bg-i1", "bg-i2", "bg-i3", "bg-i4", "bg-i5", "bg-i6"] as const;
const MAX_TAPE = 240;

const outcomes: Outcome[] = [];
const seenInstances: string[] = []; // ordre d'apparition → couleur stable pour chaque instance

function swatchOf(instance: string): string {
  let index = seenInstances.indexOf(instance);
  if (index === -1) {
    seenInstances.push(instance);
    index = seenInstances.length - 1;
  }
  return SWATCHES[index % SWATCHES.length] ?? "bg-i1";
}

// ── Petits utilitaires DOM ───────────────────────────────────────────────────
function $<T extends HTMLElement>(id: string): T {
  const node = document.getElementById(id);
  if (!node) throw new Error(`Élément #${id} introuvable`);
  return node as T;
}

function el<K extends keyof HTMLElementTagNameMap>(tag: K, className: string, text?: string): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

// ── Appel réseau ─────────────────────────────────────────────────────────────
async function sendOne(): Promise<Outcome> {
  try {
    const res = await fetch("/api/whoami", { cache: "no-store" });
    if (res.status === 429) return { kind: "throttled" };
    if (!res.ok) return { kind: "error", detail: `HTTP ${res.status}` };
    const data = (await res.json()) as WhoAmI;
    return { kind: "ok", instance: data.instance };
  } catch {
    return { kind: "error", detail: "réseau injoignable" };
  }
}

// ── Rendu ────────────────────────────────────────────────────────────────────
let renderQueued = false;
function scheduleRender(): void {
  if (renderQueued) return;
  renderQueued = true;
  requestAnimationFrame(() => {
    renderQueued = false;
    render();
  });
}

function render(): void {
  const ok = outcomes.filter((o): o is Extract<Outcome, { kind: "ok" }> => o.kind === "ok");
  const throttled = outcomes.filter((o) => o.kind === "throttled").length;

  $("stat-total").textContent = String(outcomes.length);
  $("stat-instances").textContent = String(new Set(ok.map((o) => o.instance)).size);
  $("stat-throttled").textContent = String(throttled);

  // La bande : un carré par requête (les 240 dernières).
  const tape = $("tape");
  tape.replaceChildren();
  for (const [i, o] of outcomes.slice(-MAX_TAPE).entries()) {
    const base = "size-5 rounded-[3px] ";
    let square: HTMLElement;
    if (o.kind === "ok") {
      square = el("div", base + swatchOf(o.instance));
      square.title = `Instance ${o.instance}`;
    } else if (o.kind === "throttled") {
      square = el("div", base + "border-2 border-dashed border-alert");
      square.title = "429 – refusée par le proxy (limite de débit)";
    } else {
      square = el("div", base + "bg-alert");
      square.title = `Erreur : ${o.detail}`;
    }
    square.setAttribute("role", "listitem");
    square.setAttribute("aria-label", square.title || `Requête ${i + 1}`);
    tape.append(square);
  }

  // Les couloirs : une ligne par instance avec sa part du trafic.
  const lanes = $("lanes");
  lanes.replaceChildren();
  if (ok.length === 0) {
    lanes.append(el("p", "text-muted", "Aucune requête pour l'instant. Envoyez-en une pour voir quelle instance répond."));
    return;
  }
  const counts = new Map<string, number>();
  for (const o of ok) counts.set(o.instance, (counts.get(o.instance) ?? 0) + 1);

  for (const instance of seenInstances) {
    const count = counts.get(instance) ?? 0;
    const share = Math.round((count / ok.length) * 100);

    const row = el("div", "grid grid-cols-[auto_1fr] items-center gap-x-3 gap-y-1 sm:grid-cols-[11rem_1fr_7rem]");
    const label = el("div", "flex items-center gap-2");
    label.append(el("span", `inline-block size-3.5 rounded-[3px] ${swatchOf(instance)}`), el("span", "font-mono text-sm", instance));

    const track = el("div", "h-3 overflow-hidden rounded-full bg-line sm:col-auto col-span-2");
    const fill = el("div", `h-full rounded-full motion-safe:transition-[width] motion-safe:duration-300 ${swatchOf(instance)}`);
    fill.style.width = `${share}%`; // via CSSOM : autorisé par la CSP "style-src 'self'" (contrairement à style="...")
    track.append(fill);

    const figures = el("div", "text-right text-sm tabular-nums text-muted col-span-2 sm:col-auto", `${count} réponses · ${share} %`);
    row.append(label, track, figures);
    lanes.append(row);
  }
}

// ── Actions ──────────────────────────────────────────────────────────────────
const buttons = ["btn-one", "btn-thirty", "btn-burst", "btn-reset"].map((id) => $<HTMLButtonElement>(id));
let busy = false;

function setStatus(message: string): void {
  $("status").textContent = message;
}

async function run(label: string, task: () => Promise<void>): Promise<void> {
  if (busy) return;
  busy = true;
  buttons.forEach((b) => (b.disabled = true));
  const before = outcomes.length;
  setStatus(`${label}…`);
  try {
    await task();
  } finally {
    const batch = outcomes.slice(before);
    const throttled = batch.filter((o) => o.kind === "throttled").length;
    const errors = batch.filter((o) => o.kind === "error");
    const served = batch.length - throttled - errors.length;
    let message = `${served} servie${served > 1 ? "s" : ""}`;
    if (throttled > 0) message += `, ${throttled} refusée${throttled > 1 ? "s" : ""} par la limite de débit (429)`;
    if (errors.length > 0) {
      const first = errors[0];
      const detail = first?.kind === "error" ? first.detail : "inconnue";
      message += `, ${errors.length} en erreur (${detail}). Vérifiez l'état des conteneurs avec « docker compose ps ».`;
    }
    setStatus(message + ".");
    buttons.forEach((b) => (b.disabled = false));
    busy = false;
    scheduleRender();
  }
}

function record(outcome: Outcome): void {
  outcomes.push(outcome);
  scheduleRender();
}

$("btn-one").addEventListener("click", () => run("Envoi d'une requête", async () => record(await sendOne())));

$("btn-thirty").addEventListener("click", () =>
  run("Envoi de 30 requêtes", async () => {
    // ~10 requêtes/seconde : sous la limite de débit de nginx, donc aucune n'est refusée.
    for (let i = 0; i < 30; i++) {
      record(await sendOne());
      await sleep(100);
    }
  }),
);

$("btn-burst").addEventListener("click", () =>
  run("Rafale de 100 requêtes", async () => {
    // En parallèle et sans pause : on dépasse la limite de débit, nginx répond 429 à l'excédent.
    await Promise.all(Array.from({ length: 100 }, async () => record(await sendOne())));
  }),
);

$("btn-reset").addEventListener("click", () => {
  outcomes.length = 0;
  seenInstances.length = 0;
  setStatus("");
  render();
});

render();
