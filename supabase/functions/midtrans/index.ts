import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { ...cors, "Content-Type": "application/json" } });

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const serverKey = Deno.env.get("MIDTRANS_SERVER_KEY") || "";
const production = Deno.env.get("MIDTRANS_IS_PRODUCTION") === "true";
const midtransBase = production ? "https://app.midtrans.com" : "https://app.sandbox.midtrans.com";
const db = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false } });

function safeEqual(a: string, b: string) {
  const left = new TextEncoder().encode(a);
  const right = new TextEncoder().encode(b);
  if (left.length !== right.length) return false;
  let mismatch = 0;
  for (let i = 0; i < left.length; i++) mismatch |= left[i] ^ right[i];
  return mismatch === 0;
}
async function sha512(value: string) {
  const hash = await crypto.subtle.digest("SHA-512", new TextEncoder().encode(value));
  return [...new Uint8Array(hash)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function createManualQrisOrder(customerName: string, customerPhone: string, items: unknown[], customerUserId: string | null, voucherCode?: string | null, fallbackReason?: string) {
  const { data: order, error } = await db.rpc("store_create_order", {
    p_customer_name: customerName, p_customer_phone: customerPhone, p_items: items,
    p_customer_user_id: customerUserId, p_voucher_code: voucherCode || null,
  });
  if (error || !order) {
    return reply({ error: "Pembayaran otomatis gagal dan pesanan QRIS manual tidak dapat dibuat karena stok berubah atau tidak mencukupi." }, 409);
  }
  const { error: updateError } = await db.from("store_orders").update({
    payment_provider: "qris_manual",
    payment_type: "QRIS Manual",
    payment_status: "awaiting_manual_payment",
    updated_at: new Date().toISOString(),
  }).eq("id", order.id);
  if (updateError) {
    await db.rpc("store_release_order_stock", { p_order_id: order.id });
    await db.from("store_orders").update({
      status: "failed", payment_status: "manual_setup_failed", updated_at: new Date().toISOString(),
    }).eq("id", order.id);
    return reply({ error: "Pesanan QRIS manual gagal disiapkan. Silakan coba kembali." }, 500);
  }
  return reply({
    order_code: order.order_code,
    total_amount: order.total_amount,
    payment_method: "qris",
    fallback_to_qris: Boolean(fallbackReason),
    fallback_reason: fallbackReason || null,
  });
}

async function createPayment(req: Request) {
  // Resolve the signed-in customer from Supabase Auth; never trust a user ID from the request body.
  let customerUserId: string | null = null;
  const authorization = req.headers.get("authorization") || "";
  if (authorization.toLowerCase().startsWith("bearer ")) {
    const accessToken = authorization.slice(7).trim();
    const { data: authData, error: authError } = await db.auth.getUser(accessToken);
    if (authError || !authData.user) {
      return reply({ error: "Sesi login tidak valid. Silakan masuk kembali sebelum checkout." }, 401);
    }
    customerUserId = authData.user.id;
  }
  const body = await req.json();
  const customerName = String(body.customer_name || "").trim().slice(0, 100);
  const customerPhone = String(body.customer_phone || "").replace(/[^0-9+]/g, "").slice(0, 20);
  const items = Array.isArray(body.items) ? body.items : [];
  const voucherCode = String(body.voucher_code || "").trim().toUpperCase();
  const voucherCode = String(body.voucher_code || "").trim().toUpperCase() || null;
  if (customerName.length < 2 || customerPhone.replace(/\\D/g, "").length < 8 || items.length < 1 || items.length > 20) {
    return reply({ error: "Data checkout tidak valid." }, 400);
  }

  if (body.payment_method === "qris") {
    return await createManualQrisOrder(customerName, customerPhone, items, customerUserId, voucherCode);
  }
  if (!serverKey) {
    return await createManualQrisOrder(customerName, customerPhone, items, customerUserId, voucherCode, "Midtrans belum dikonfigurasi.");
  }

  const { data: order, error: orderError } = await db.rpc("store_create_order", {
    p_customer_name: customerName, p_customer_phone: customerPhone, p_items: items,
    p_customer_user_id: customerUserId, p_voucher_code: voucherCode,
  });
  if (orderError || !order) return reply({ error: "Produk tidak tersedia atau stok tidak mencukupi." }, 400);

  const payload = {
    transaction_details: { order_id: order.order_code, gross_amount: order.total_amount },
    item_details: order.items.map((item: Record<string, unknown>) => ({
      id: String(item.product_id), price: item.unit_price, quantity: item.quantity,
      name: String(item.name).slice(0, 50),
    })),
    customer_details: { first_name: customerName, phone: customerPhone },
    callbacks: { finish: Deno.env.get("STORE_FINISH_URL") || "https://toko.bangnet.store/?payment=finish" },
  };

  let failureReason = "";
  try {
    const response = await fetch(midtransBase + "/snap/v1/transactions", {
      method: "POST",
      headers: {
        "Content-Type": "application/json", "Accept": "application/json",
        "Authorization": "Basic " + btoa(serverKey + ":"),
      },
      body: JSON.stringify(payload),
    });
    const payment = await response.json().catch(() => ({}));
    if (response.ok && payment.token && payment.redirect_url) {
      await db.from("store_orders").update({
        midtrans_token: payment.token, payment_url: payment.redirect_url,
        payment_status: "pending", updated_at: new Date().toISOString(),
      }).eq("id", order.id);
      return reply({ order_code: order.order_code, total_amount: order.total_amount, token: payment.token, redirect_url: payment.redirect_url });
    }
    failureReason = payment.error_messages?.join(", ") || "Midtrans gagal membuat pembayaran.";
  } catch (error) {
    console.error("Midtrans request failed; switching to manual QRIS", error);
    failureReason = "Koneksi ke Midtrans sedang bermasalah.";
  }

  await db.rpc("store_release_order_stock", { p_order_id: order.id });
  await db.from("store_orders").update({
    status: "failed", payment_status: "create_failed", updated_at: new Date().toISOString(),
  }).eq("id", order.id);

  return await createManualQrisOrder(customerName, customerPhone, items, customerUserId, voucherCode, failureReason);
}

async function notification(req: Request) {
  if (!serverKey) return reply({ error: "Payment server not configured." }, 503);
  const body = await req.json();
  const orderId = String(body.order_id || "");
  const statusCode = String(body.status_code || "");
  const grossAmount = String(body.gross_amount || "");
  const signature = String(body.signature_key || "");
  if (!orderId || !statusCode || !grossAmount || !signature) return reply({ error: "Invalid notification." }, 400);

  const expected = await sha512(orderId + statusCode + grossAmount + serverKey);
  if (!safeEqual(expected, signature.toLowerCase())) return reply({ error: "Invalid signature." }, 401);

  const { data: order, error } = await db.from("store_orders")
    .select("id,total_amount,status,stock_released")
    .eq("midtrans_order_id", orderId).maybeSingle();
  if (error || !order) return reply({ error: "Order not found." }, 404);
  if (Number(grossAmount) !== Number(order.total_amount)) return reply({ error: "Amount mismatch." }, 400);
  // Final states are immutable here: late/replayed callbacks cannot reopen or downgrade orders.
  if (["paid", "expired", "failed", "cancelled", "refunded"].includes(order.status)) {
    return reply({ received: true, unchanged: true });
  }

  const trx = String(body.transaction_status || "");
  const fraud = String(body.fraud_status || "");
  let nextStatus: string | null = null;
  if (trx === "settlement" || (trx === "capture" && fraud === "accept")) nextStatus = "paid";
  else if (trx === "expire") nextStatus = "expired";
  else if (trx === "cancel" || trx === "deny") nextStatus = "failed";
  else if (trx === "refund" || trx === "partial_refund") nextStatus = "refunded";
  else if (trx === "pending") nextStatus = "pending";

  if (nextStatus) {
    const update: Record<string, unknown> = {
      status: nextStatus, payment_type: body.payment_type || null,
      payment_status: trx, payment_status_code: statusCode, updated_at: new Date().toISOString(),
    };
    if (nextStatus === "paid") { update.paid_at = new Date().toISOString(); update.fulfillment_status = "pending"; }
    await db.from("store_orders").update(update).eq("id", order.id);
    if (nextStatus === "failed" || nextStatus === "expired") {
      await db.rpc("store_release_order_stock", { p_order_id: order.id });
    }
  }
  return reply({ received: true });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Method not allowed." }, 405);
  try {
    const path = new URL(req.url).pathname;
    if (path.endsWith("/notification")) return await notification(req);
    return await createPayment(req);
  } catch (error) {
    console.error("midtrans function error", error);
    return reply({ error: "Terjadi kesalahan saat memproses pembayaran." }, 500);
  }
});
