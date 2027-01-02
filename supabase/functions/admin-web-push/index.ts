import { createClient } from "@supabase/supabase-js";
import webpush from "web-push";

const MAX_BODY_BYTES = 16 * 1024;
const MAX_TITLE_LENGTH = 120;
const MAX_MESSAGE_LENGTH = 500;
const SEND_CONCURRENCY = 5;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-admin-push-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

async function readBoundedBody(req: Request): Promise<string | null> {
  const declaredLength = Number(req.headers.get("content-length") || "0");
  if (declaredLength > MAX_BODY_BYTES) return null;
  if (!req.body) return "";

  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > MAX_BODY_BYTES) {
        await reader.cancel();
        return null;
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }

  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder().decode(bytes);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL");
  let keys: Record<string, string> = {};
  try {
    keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}");
  } catch {
    return json({ error: "Supabase service credentials unavailable" }, 500);
  }
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || keys.default;
  if (!url || !serviceKey) {
    return json({ error: "Supabase service credentials unavailable" }, 500);
  }

  const supabase = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // Authenticate the webhook before reading or parsing its payload.
  const { data: expectedSecret, error: secretError } = await supabase.rpc(
    "admin_push_get_webhook_secret",
  );
  if (
    secretError || !expectedSecret ||
    req.headers.get("x-admin-push-secret") !== expectedSecret
  ) {
    return json({ error: "Unauthorized" }, 401);
  }

  const rawBody = await readBoundedBody(req);
  if (rawBody === null) return json({ error: "Request body too large" }, 413);

  let event: Record<string, unknown>;
  try {
    const parsed: unknown = JSON.parse(rawBody);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return json({ error: "Invalid event payload" }, 400);
    }
    event = parsed as Record<string, unknown>;
  } catch {
    return json({ error: "Invalid JSON" }, 400);
  }

  if (
    event.table !== "store_orders" ||
    (event.type !== "INSERT" && event.type !== "UPDATE")
  ) {
    return json({ ignored: true });
  }

  const { data: config, error: configError } = await supabase.rpc(
    "admin_push_get_vapid_config",
  );
  if (
    configError || !config?.publicKey || !config?.privateKey
  ) {
    return json({ error: "VAPID configuration unavailable" }, 500);
  }

  const publicKey = config.publicKey as string;
  const privateKey = config.privateKey as string;
  const subject = config.subject || "mailto:admin@bangnet.store";
  const defaultTitle = event.type === "INSERT"
    ? "Pesanan baru masuk"
    : "Bukti pembayaran masuk";
  const title = typeof event.title === "string"
    ? event.title.slice(0, MAX_TITLE_LENGTH)
    : defaultTitle;
  const body = typeof event.body === "string"
    ? event.body.slice(0, MAX_MESSAGE_LENGTH)
    : "Ada aktivitas baru pada pesanan.";

  webpush.setVapidDetails(subject, publicKey, privateKey);

  const { data: subs, error: subsError } = await supabase
    .from("admin_push_subscriptions")
    .select("id,endpoint,p256dh,auth");
  if (subsError) return json({ error: "Could not load subscriptions" }, 500);

  const payload = JSON.stringify({
    title,
    body,
    url: "/index.html#orders",
    tag: "bangnet-" + (event.type === "INSERT" ? "new-order" : "payment-proof"),
  });

  let sent = 0;
  let removed = 0;
  let failed = 0;
  let nextIndex = 0;
  const subscriptions = subs || [];

  async function sendWorker() {
    while (true) {
      const index = nextIndex++;
      if (index >= subscriptions.length) return;
      const sub = subscriptions[index];
      try {
        await webpush.sendNotification(
          {
            endpoint: sub.endpoint,
            keys: { p256dh: sub.p256dh, auth: sub.auth },
          },
          payload,
        );
        sent++;
      } catch (error) {
        const statusCode = (error as { statusCode?: number })?.statusCode;
        if (statusCode === 404 || statusCode === 410) {
          // A cleanup network exception must not reject the worker and abort all sends.
          try {
            const { error: deleteError } = await supabase
              .from("admin_push_subscriptions")
              .delete()
              .eq("id", sub.id);
            if (deleteError) failed++;
            else removed++;
          } catch (cleanupError) {
            console.error("stale subscription cleanup failed", cleanupError);
            failed++;
          }
        } else {
          failed++;
        }
      }
    }
  }

  await Promise.all(
    Array.from(
      { length: Math.min(SEND_CONCURRENCY, subscriptions.length) },
      () => sendWorker(),
    ),
  );

  return json({ sent, removed, failed });
});
