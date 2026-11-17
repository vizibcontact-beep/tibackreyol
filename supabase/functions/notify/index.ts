// Ti Bac Kréyol — envoi des notifications sur le téléphone (Web Push)
//  kind = "daily"  : rappel de 18 h (appelé toutes les heures par la tâche planifiée, clé secrète obligatoire).
//                   N'écrit qu'aux téléphones où il est 18 h (fuseau enregistré avec l'abonnement),
//                   avec ou sans compte. Les inscrits qui ont déjà joué le défi du jour et celui
//                   de la semaine ne reçoivent rien.
//  kind = "invite" : invitation à une partie (appelé par le créateur de la partie)
//  kind = "friend" : demande d'ami (appelé par l'auteur de la demande)
//  kind = "joined" : un adversaire au hasard a rejoint la partie (appelé par celui qui la rejoint)
//  kind = "test"   : notification d'essai sur ses propres téléphones
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const FRESH_MS = 10 * 60 * 1000; // une invitation ne se notifie que dans les 10 minutes qui suivent

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "méthode" }, 405);

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  const { data: sec, error: secErr } = await sb.from("app_secrets").select("k,v");
  if (secErr || !sec) return json({ error: "configuration" }, 500);
  const S: Record<string, string> = Object.fromEntries(sec.map((r) => [r.k, r.v]));
  webpush.setVapidDetails(S.vapid_subject || "mailto:vizib.contact@gmail.com", S.vapid_public, S.vapid_private);

  const body = await req.json().catch(() => ({}));
  const kind = String(body.kind || "");
  let subs: any[] = [];
  let payload: Record<string, string>;

  if (kind === "daily") {
    if (!S.cron_secret || req.headers.get("x-cron-secret") !== S.cron_secret) return json({ error: "interdit" }, 403);
    const hour = Number.isInteger(body.hour) ? body.hour : 18;
    const now = new Date();
    const localHour = (tz: string) => {
      try {
        return Number(new Intl.DateTimeFormat("en-GB", { timeZone: tz || "America/Martinique", hour: "2-digit", hourCycle: "h23" }).format(now));
      } catch { return -1; }
    };
    const { data } = await sb.from("push_subs").select("*").eq("daily", true);
    const due = (data || []).filter((s) => localHour(s.tz) === hour);
    if (!due.length) return json({ sent: 0, removed: 0, targets: 0 });
    // Jour et semaine du défi : heure des Antilles, comme dans le jeu
    const ant = new Date(now.getTime() - 4 * 3600e3);
    const today = ant.toISOString().slice(0, 10);
    const monday = new Date(ant);
    monday.setUTCDate(monday.getUTCDate() - ((monday.getUTCDay() + 6) % 7));
    const week = monday.toISOString().slice(0, 10);
    const ids = [...new Set(due.map((s) => s.user_id).filter(Boolean))];
    let playedDay = new Set<string>(), playedWeek = new Set<string>();
    if (ids.length) {
      const { data: d } = await sb.from("dailyscores").select("user_id").eq("last", today).in("user_id", ids);
      const { data: w } = await sb.from("weeklyscores").select("user_id").eq("week", week).in("user_id", ids);
      playedDay = new Set((d || []).map((x) => x.user_id));
      playedWeek = new Set((w || []).map((x) => x.user_id));
    }
    const T = "Ti Bac Kréyol 🌴";
    for (const s of due) {
      if (!s.user_id) {
        s._p = { title: T, body: "C'est l'heure du Ti Bac ! Le défi de la semaine t'attend : 90 secondes pour tester ta culture créole.", url: "tibac.html#semaine", tag: "rappel" };
      } else if (!playedDay.has(s.user_id)) {
        s._p = { title: T, body: "Ton défi du jour t'attend ! Un nouveau thème, 60 secondes.", url: "tibac.html#defi", tag: "rappel" };
      } else if (!playedWeek.has(s.user_id)) {
        s._p = { title: T, body: "Tu n'as pas encore joué le défi de la semaine. Viens battre le score de tes amis !", url: "tibac.html#semaine", tag: "rappel" };
      } else continue;
      subs.push(s);
    }
    payload = { title: T, body: "", url: "tibac.html", tag: "rappel" };
  } else {
    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    const { data: u } = await sb.auth.getUser(token);
    const uid = u?.user?.id;
    if (!uid) return json({ error: "connexion" }, 401);
    const { data: me } = await sb.from("profiles").select("pseudo").eq("id", uid).maybeSingle();
    const pseudo = me?.pseudo || "Un joueur";

    if (kind === "invite") {
      const code = String(body.code || "").toUpperCase();
      const { data: m } = await sb.from("matches").select("host,invites,players,created_at").eq("code", code).maybeSingle();
      if (!m || m.host !== uid) return json({ error: "interdit" }, 403);
      if (Date.now() - new Date(m.created_at).getTime() > FRESH_MS) return json({ sent: 0 });
      const ids = (m.invites || []).filter((x: string) => !(m.players || []).includes(x));
      if (!ids.length) return json({ sent: 0 });
      const { data } = await sb.from("push_subs").select("*").in("user_id", ids).eq("invites", true);
      subs = data || [];
      payload = { title: `${pseudo} t'invite à jouer`, body: "Une partie de Ti Bac Kréyol t'attend. Touche pour la rejoindre.", url: `./#${code}`, tag: `inv-${code}` };
    } else if (kind === "friend") {
      const to = String(body.to || "");
      const id = [uid, to].sort().join("__");
      const { data: f } = await sb.from("friendships").select("from_id,to_id,status,created_at").eq("id", id).maybeSingle();
      if (!f || f.from_id !== uid || f.status !== "pending") return json({ error: "interdit" }, 403);
      if (Date.now() - new Date(f.created_at).getTime() > FRESH_MS) return json({ sent: 0 });
      const { data } = await sb.from("push_subs").select("*").eq("user_id", to).eq("invites", true);
      subs = data || [];
      payload = { title: `${pseudo} veut être ton ami`, body: "Accepte sa demande dans l'onglet Amis.", url: "./#amis", tag: `ami-${uid}` };
    } else if (kind === "joined") {
      const code = String(body.code || "").toUpperCase();
      const { data: m } = await sb.from("matches").select("host,players,random,started").eq("code", code).maybeSingle();
      if (!m || !m.random || !m.started || m.host === uid || !(m.players || []).includes(uid)) return json({ error: "interdit" }, 403);
      const { data } = await sb.from("push_subs").select("*").eq("user_id", m.host).eq("invites", true);
      subs = data || [];
      payload = { title: `${pseudo} a relevé ton défi`, body: "Un adversaire de ton niveau joue ta partie. Touche pour suivre le score.", url: `./#${code}`, tag: `joined-${code}` };
    } else if (kind === "test") {
      const { data } = await sb.from("push_subs").select("*").eq("user_id", uid);
      subs = data || [];
      payload = { title: "Ti Bac Kréyol 🌴", body: "Les notifications fonctionnent sur ce téléphone !", url: "./", tag: "test" };
    } else {
      return json({ error: "type inconnu" }, 400);
    }
  }

  let sent = 0, removed = 0;
  await Promise.all(subs.map(async (s) => {
    try {
      await webpush.sendNotification(
        { endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } },
        JSON.stringify(s._p || payload),
        { TTL: (kind === "daily" ? 2 : 6) * 3600, urgency: "normal" },
      );
      sent++;
    } catch (e: any) {
      // abonnement expiré ou retiré par le téléphone : on l'efface
      if (e?.statusCode === 404 || e?.statusCode === 410) {
        await sb.from("push_subs").delete().eq("endpoint", s.endpoint);
        removed++;
      }
    }
  }));
  return json({ sent, removed, targets: subs.length });
});
