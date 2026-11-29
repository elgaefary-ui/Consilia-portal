// invite-member — admins add a teammate by email with a role.
// Creates (or updates) the member card, then emails a Supabase invite
// so the person sets their password and lands in Workroom with that role.
//
// POST { email, name?, role?, title?, team?, spaces?: string[], memberId? }
// Authorization: Bearer <signed-in admin's access token>

import { createClient } from "jsr:@supabase/supabase-js@2";
import { corsHeaders, json } from "../_shared/cors.ts";

const ROLES = ["admin", "manager", "member", "client"];
const COLORS = ["#2F6FEB", "#8E4FCB", "#23935F", "#D17A1E", "#C2410C", "#0E7490", "#BE185D"];
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const siteUrl = Deno.env.get("SITE_URL") ?? req.headers.get("origin") ?? undefined;

  // 1. Who is calling? Use their token so RLS + wr_role() see them.
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ error: "not_signed_in" }, 401);
  const asCaller = createClient(url, anonKey, { global: { headers: { Authorization: auth } } });
  const { data: role, error: roleErr } = await asCaller.rpc("wr_role");
  if (roleErr) return json({ error: "not_signed_in" }, 401);
  if (role !== "admin") return json({ error: "admins_only" }, 403);

  // 2. Validate input.
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "bad_json" }, 400); }
  const email = String(body.email ?? "").trim().toLowerCase();
  if (!EMAIL_RE.test(email) || email.length > 120) return json({ error: "bad_email" }, 400);
  const memberRole = ROLES.includes(String(body.role)) ? String(body.role) : "member";
  const name = String(body.name ?? "").trim().slice(0, 60) || email.split("@")[0];
  const spaces = Array.isArray(body.spaces) ? body.spaces.map(String).slice(0, 100) : [];

  const admin = createClient(url, serviceKey, { auth: { persistSession: false } });

  // 3. Upsert the member card (matched by id, else by email).
  let memberId = typeof body.memberId === "string" && body.memberId ? body.memberId : null;
  if (!memberId) {
    const { data: existing } = await admin.from("members").select("id").eq("email", email).limit(1);
    memberId = existing?.[0]?.id ?? "mb-" + crypto.randomUUID().replace(/-/g, "").slice(0, 16);
  }
  const { data: cur } = await admin.from("members").select("data").eq("id", memberId).maybeSingle();
  const base = (cur?.data ?? {}) as Record<string, unknown>;
  const data = {
    color: COLORS[Math.floor(Math.random() * COLORS.length)],
    createdAt: Date.now(),
    ...base,
    name,
    email,
    role: memberRole,
    title: String(body.title ?? base.title ?? "").slice(0, 80),
    team: String(body.team ?? base.team ?? "").slice(0, 60),
    spaces,
  };
  const { error: upErr } = await admin.from("members").upsert({ id: memberId, data });
  if (upErr) return json({ error: "save_failed", detail: upErr.message }, 500);

  // 4. Send the invite (skipped if the person already has an account —
  //    the database trigger links them to this card right away).
  const { data: after } = await admin.from("members").select("uid").eq("id", memberId).maybeSingle();
  if (after?.uid) return json({ ok: true, memberId, invited: false, linked: true });

  const { error: invErr } = await admin.auth.admin.inviteUserByEmail(email, {
    data: { name },
    redirectTo: siteUrl,
  });
  if (invErr) return json({ ok: true, memberId, invited: false, error: "invite_failed", detail: invErr.message }, 207);
  return json({ ok: true, memberId, invited: true });
});
