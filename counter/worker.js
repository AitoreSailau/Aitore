// A Cloudflare Worker with a D1 database bound as DB. Counts how many people use Aitore now
// and how many ever have. Kept: the random number of an installation, the day it was first seen and the time
// it was last seen. Not kept: addresses, names or anything else.

const ID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const MINUTE = 60 * 1000, DAY = 24 * 60 * MINUTE;

// Counting reads every row, so the answer is kept for two minutes
let kept = null, keptAt = 0;

export default {
  async fetch(request, env) {
    const t = Date.now();
    if (request.method === "POST") {
      let id;
      try { id = (await request.json()).id; } catch { /* below */ }
      if (typeof id !== "string" || !ID.test(id)) return answer({ error: "bad id" }, 400);
      await env.DB.prepare("INSERT INTO seen (id, first, last) VALUES (?1, ?2, ?3) ON CONFLICT (id) DO UPDATE SET last = ?3")
        .bind(id, t - (t % DAY), t).run();
    } else if (request.method !== "GET") return answer({ error: "method" }, 405);
    if (kept && t - keptAt < 2 * MINUTE) return answer(kept);
    kept = await env.DB.prepare(
      "SELECT COUNT(*) AS \"all\", COALESCE(SUM(last > ?1), 0) AS now, COALESCE(SUM(last > ?2), 0) AS day, COALESCE(SUM(last > ?3), 0) AS month FROM seen"
    ).bind(t - 15 * MINUTE, t - DAY, t - 30 * DAY).first();
    keptAt = t;
    return answer(kept);
  },
};

function answer(body, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });
}
