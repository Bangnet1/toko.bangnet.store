import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "https://toko.bangnet.store",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const url = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
const auth = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });

function normalizePhone(value: string) {
  let digits = value.replace(/\D/g, "");
  if (digits.startsWith("0")) digits = "62" + digits.slice(1);
  else if (!digits.startsWith("62")) digits = "62" + digits;
  return digits.length >= 10 && digits.length <= 15 ? "+" + digits : "";
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Metode tidak diizinkan." }, 405);

  try {
    const body = await req.json();
    const identifier = String(body?.identifier || "").trim();
    const password = String(body?.password || "");
    if (!identifier || !password || password.length > 1024) {
      return reply({ error: "Email/nomor HP dan password wajib diisi." }, 400);
    }

    const looksLikePhone = /^\+?[0-9\s().-]+$/.test(identifier);
    let email = identifier.toLowerCase();
    if (looksLikePhone) {
      const phone = normalizePhone(identifier);
      if (!phone) return reply({ error: "Login gagal. Periksa nomor HP dan password." }, 401);
      const { data: alias, error: lookupError } = await admin
        .from("store_customer_login_aliases")
        .select("email")
        .eq("phone_e164", phone)
        .maybeSingle();
      if (lookupError || !alias?.email) {
        return reply({ error: "Login gagal. Periksa nomor HP dan password." }, 401);
      }
      email = alias.email;
    } else if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return reply({ error: "Masukkan email atau nomor HP yang valid." }, 400);
    }

    // Password is checked by Supabase Auth. The service-role client is used only
    // to resolve the private phone alias and never performs password verification.
    const { data, error } = await auth.auth.signInWithPassword({ email, password });
    if (error || !data.session || !data.user) {
      return reply({ error: "Login gagal. Periksa email/nomor HP dan password." }, 401);
    }
    return reply({ session: data.session, user: data.user });
  } catch (error) {
    console.error("customer-login failed", error instanceof Error ? error.message : "unknown");
    return reply({ error: "Terjadi kendala saat login. Silakan coba kembali." }, 500);
  }
});
