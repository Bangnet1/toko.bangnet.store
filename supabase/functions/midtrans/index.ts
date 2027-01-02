import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "https://toko.bangnet.store",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { ...cors, "Content-Type": "application/json" } });

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const secretKeysRaw = Deno.env.get("SUPABASE_SECRET_KEYS");
const serviceKey = secretKeysRaw
  ? (JSON.parse(secretKeysRaw) as Record<string, string>).default
  : Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
const serverKey = Deno.env.get("MIDTRANS_SERVER_KEY") || "";
const production = Deno.env.get("MIDTRANS_IS_PRODUCTION") === "true";
const midtransBase = production ? "https://app.midtrans.com" : "https://app.sandbox.midtrans.com";
const db = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false } });

const versApiKey = Deno.env.get("VERS_API_KEY") || "";
const versMerchantId = Deno.env.get("VERS_MERCHANT_ID") || "";
const versWebhookSecret = Deno.env.get("VERS_WEBHOOK_SECRET") || "";

async function hmacSha256Hex(secret: string, value: string) {
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(value));
  return [...new Uint8Array(signature)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function createVersPayment(customerName: string, customerPhone: string, items: unknown[], customerUserId: string, voucherCode: string | null) {
  if (!versApiKey || !versMerchantId) {
    return reply({ error: "Vers Payment belum dikonfigurasi. Silakan hubungi admin atau gunakan QRIS Manual." }, 503);
  }
  const { data: order, error: orderError } = await db.rpc("store_create_order", {
    p_customer_name: customerName, p_customer_phone: customerPhone, p_items: items,
    p_customer_user_id: customerUserId, p_voucher_code: voucherCode,
  });
  if (orderError || !order) {
    console.error("Vers order creation failed", orderError);
    return reply({ error: "Produk tidak tersedia, voucher tidak valid, atau stok tidak mencukupi." }, 409);
  }
  try {
    const response = await fetch("https://pay.verscan.net/api/payments", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Api-Key": versApiKey,
        "X-Merchant-Id": versMerchantId,
      },
      body: JSON.stringify({
        amount: Number(order.total_amount),
        external_id: order.order_code,
        description: "Pembayaran pesanan " + order.order_code + " — Bangnet Store",
        customer: { name: customerName, phone: customerPhone },
        metadata: { order_code: order.order_code, customer_user_id: customerUserId },
      }),
    });
    const payment = await response.json().catch(() => ({}));
    if (!response.ok || !payment.id || !payment.checkout_url || !payment.qr_image_url) {
      const reason = String(payment.message || payment.error || payment.detail || "Respons gateway tidak lengkap").slice(0, 500);
      console.error("Vers Payment create failed", response.status, reason);
      await db.rpc("store_release_order_stock", { p_order_id: order.id });
      await db.from("store_orders").update({ status: "failed", payment_status: "create_failed", updated_at: new Date().toISOString() }).eq("id", order.id);
      return reply({ error: "Vers Payment gagal membuat QRIS: " + reason }, 502);
    }
    const { error: saveError } = await db.from("store_orders").update({
      payment_provider: "vers_payment",
      payment_type: "QRIS Mandiri Otomatis",
      payment_status: "pending",
      midtrans_order_id: String(payment.id),
      payment_url: String(payment.checkout_url),
      updated_at: new Date().toISOString(),
    }).eq("id", order.id);
    if (saveError) {
      console.error("Unable to save Vers Payment metadata", saveError);
      return reply({ error: "Transaksi dibuat, tetapi data pembayaran gagal disimpan. Hubungi admin dengan kode " + order.order_code }, 500);
    }
    return reply({
      order_code: order.order_code,
      total_amount: Number(order.total_amount),
      payment_method: "vers_qris",
      redirect_url: String(payment.checkout_url),
      qr_image_url: String(payment.qr_image_url),
      gateway_payment_id: String(payment.id),
    });
  } catch (error) {
    console.error("Vers Payment request failed", error);
    await db.rpc("store_release_order_stock", { p_order_id: order.id });
    await db.from("store_orders").update({ status: "failed", payment_status: "create_failed", updated_at: new Date().toISOString() }).eq("id", order.id);
    return reply({ error: "Koneksi ke Vers Payment bermasalah. Silakan coba lagi atau pilih QRIS Manual." }, 502);
  }
}

async function versNotification(req: Request) {
  if (!versWebhookSecret) return reply({ error: "Vers webhook is not configured." }, 503);
  const rawBody = await req.text();
  const signature = req.headers.get("x-gateway-signature") || "";
  const expected = await hmacSha256Hex(versWebhookSecret, rawBody);
  if (!signature || !safeEqual(expected, signature.toLowerCase())) return reply({ error: "Invalid webhook signature." }, 401);
  let body: Record<string, unknown>;
  try { body = JSON.parse(rawBody); } catch { return reply({ error: "Invalid JSON." }, 400); }
  const orderCode = String(body.external_id || "").trim().toUpperCase();
  const status = String(body.status || "").trim().toLowerCase();
  if (!orderCode) return reply({ error: "Missing external_id." }, 400);
  if (!["paid", "expired", "failed", "cancelled", "canceled"].includes(status)) {
    return reply({ error: "Unsupported payment status." }, 400);
  }
  const rawAmount = body.amount ?? body.payable_amount;
  if (rawAmount === undefined || rawAmount === null || rawAmount === "") {
    return reply({ error: "Missing payment amount." }, 400);
  }
  const amount = Number(rawAmount);
  if (!Number.isFinite(amount)) return reply({ error: "Invalid payment amount." }, 400);

  const { data: order, error } = await db.from("store_orders")
    .select("id,status,total_amount,stock_released")
    .eq("order_code", orderCode)
    .eq("payment_provider", "vers_payment")
    .maybeSingle();
  if (error || !order) return reply({ error: "Order not found." }, 404);
  if (amount !== Number(order.total_amount)) return reply({ error: "Amount mismatch." }, 400);
  if (order.status === "paid" || order.status === "cancelled" || order.stock_released) {
    return reply({ received: true, unchanged: true });
  }

  const now = new Date().toISOString();
  if (status === "paid") {
    const { data: updated, error: updateError } = await db.from("store_orders").update({
      status: "paid", payment_status: "paid", payment_status_code: "paid",
      paid_at: String(body.paid_at || now), fulfillment_status: "pending", updated_at: now,
    }).eq("id", order.id).eq("status", "pending").eq("stock_released", false)
      .select("id").maybeSingle();
    if (updateError) return reply({ error: "Unable to update order." }, 500);
    if (!updated) return reply({ received: true, unchanged: true });
  } else {
    const nextStatus = status === "expired" ? "expired" : "failed";
    const { data: updated, error: updateError } = await db.from("store_orders").update({
      status: nextStatus, payment_status: status, updated_at: now,
    }).eq("id", order.id).eq("status", "pending").eq("stock_released", false)
      .select("id").maybeSingle();
    if (updateError) return reply({ error: "Unable to update order." }, 500);
    if (!updated) return reply({ received: true, unchanged: true });
    const { error: releaseError } = await db.rpc("store_release_order_stock", { p_order_id: order.id });
    if (releaseError) {
      console.error("Unable to release stock after Vers notification", orderCode, releaseError);
      return reply({ error: "Payment status saved, but stock release needs admin review." }, 500);
    }
  }
  return reply({ received: true });
}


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

async function createManualQrisOrder(customerName: string, customerPhone: string, items: unknown[], customerUserId: string, voucherCode?: string | null, fallbackReason?: string) {
  const { data: order, error } = await db.rpc("store_create_order", {
    p_customer_name: customerName, p_customer_phone: customerPhone, p_items: items,
    p_customer_user_id: customerUserId, p_voucher_code: voucherCode || null,
  });
  if (error || !order) {
    console.error("Manual QRIS order creation failed", error);
    return reply({ error: "Pesanan QRIS manual tidak dapat dibuat karena stok berubah atau tidak mencukupi." }, 409);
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
  if (!serviceKey) return reply({ error: "Konfigurasi backend belum lengkap." }, 503);

  // The function gateway allows webhook requests without a Supabase JWT.
  // Customer checkout itself still requires a valid signed-in Supabase user.
  const authorization = req.headers.get("authorization") || "";
  if (!authorization.toLowerCase().startsWith("bearer ")) {
    return reply({ error: "Silakan login sebelum melakukan checkout." }, 401);
  }
  const accessToken = authorization.slice(7).trim();
  const { data: authData, error: authError } = await db.auth.getUser(accessToken);
  if (authError || !authData.user) {
    return reply({ error: "Sesi login tidak valid. Silakan masuk kembali sebelum checkout." }, 401);
  }

  const body = await req.json();
  if (body.action === "cancel_pending_order") {
    const orderCode = String(body.order_code || "").trim().toUpperCase();
    if (!/^BN-[A-F0-9]{10}$/.test(orderCode)) return reply({ error: "Kode pesanan tidak valid." }, 400);
    const { data: existing, error: existingError } = await db.from("store_orders")
      .select("id,status,customer_user_id,payment_provider")
      .eq("order_code", orderCode).maybeSingle();
    if (existingError || !existing || existing.customer_user_id !== authData.user.id) return reply({ error: "Pesanan tidak ditemukan." }, 404);
    if (existing.status !== "pending") return reply({ error: "Hanya pesanan yang belum dibayar yang dapat dibatalkan." }, 409);
    const now = new Date().toISOString();
    const { data: cancelled, error: cancelError } = await db.from("store_orders")
      .update({ status: "cancelled", payment_status: "cancelled", payment_status_code: "cancelled", updated_at: now })
      .eq("id", existing.id).eq("status", "pending").eq("stock_released", false).select("id").maybeSingle();
    if (cancelError) return reply({ error: "Pesanan gagal dibatalkan. Silakan coba lagi." }, 500);
    if (!cancelled) return reply({ error: "Status pesanan sudah berubah. Muat ulang riwayat pesanan." }, 409);
    const { error: stockError } = await db.rpc("store_release_order_stock", { p_order_id: existing.id });
    if (stockError) {
      console.error("Unable to release stock for cancelled order", existing.order_code, stockError);
      return reply({ error: "Pesanan dibatalkan, tetapi pengembalian stok perlu diperiksa admin." }, 500);
    }
    return reply({ success: true, order_code: orderCode });
  }

  if (body.action === "resume_payment") {
    const orderCode = String(body.order_code || "").trim().toUpperCase();
    if (!/^BN-[A-F0-9]{10}$/.test(orderCode)) return reply({ error: "Kode pesanan tidak valid." }, 400);
    const { data: existing, error: existingError } = await db.from("store_orders")
      .select("id,order_code,total_amount,items,status,customer_user_id,payment_provider,payment_url,midtrans_order_id")
      .eq("order_code", orderCode).maybeSingle();
    if (existingError || !existing || existing.customer_user_id !== authData.user.id) return reply({ error: "Pesanan tidak ditemukan." }, 404);
    if (existing.status !== "pending") return reply({ error: "Pesanan ini tidak lagi menunggu pembayaran." }, 409);
    if (existing.payment_provider === "vers_payment") {
      // Resume an existing Vers Payment QRIS invoice instead of incorrectly sending it to Midtrans.
      const storedUrl = String(existing.payment_url || "");
      const paymentId = String(existing.midtrans_order_id || storedUrl.match(/\/api\/payments\/([^/]+)\/qr\.png(?:\?.*)?$/)?.[1] || "");
      if (!paymentId) return reply({ error: "ID pembayaran gateway tidak ditemukan. Hubungi admin dengan kode pesanan " + existing.order_code }, 409);
      return reply({ order_code: existing.order_code, redirect_url: "https://pay.verscan.net/pay/" + encodeURIComponent(paymentId) });
    }
    if (existing.payment_provider && existing.payment_provider !== "midtrans") return reply({ error: "Pesanan ini tidak menggunakan pembayaran otomatis." }, 409);
    if (!serverKey) return reply({ error: "Midtrans belum dikonfigurasi." }, 503);
    const orderItems = Array.isArray(existing.items) ? existing.items : [];
    const payload = {
      transaction_details: { order_id: existing.order_code, gross_amount: Number(existing.total_amount) },
      item_details: [{
        id: "bangnet-order",
        price: Number(existing.total_amount),
        quantity: 1,
        name: "Pembelian Bangnet Store (total setelah diskon)",
      }],
      enabled_payments: ["qris", "gopay", "shopeepay"],
      callbacks: { finish: Deno.env.get("STORE_FINISH_URL") || "https://toko.bangnet.store/?payment=finish" },
    };
    const response = await fetch(midtransBase + "/snap/v1/transactions", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Accept": "application/json",
        "Authorization": "Basic " + btoa(serverKey + ":"),
        "X-Append-Notification": "https://wectusglyacjqtapyvpr.supabase.co/functions/v1/midtrans/notification",
        "X-Append-Notification": "https://wectusglyacjqtapyvpr.supabase.co/functions/v1/midtrans/notification",
      },
      body: JSON.stringify(payload),
    });
    const payment = await response.json().catch(() => ({}));
    if (!response.ok || !payment.token || !payment.redirect_url) {
      console.error("Midtrans resume transaction failed", response.status, payment.error_messages || payment);
      return reply({ error: "Midtrans belum menyediakan kanal pembayaran untuk pesanan ini. Periksa aktivasi QRIS Sandbox di dashboard Midtrans." }, 502);
    }
    const { error: saveError } = await db.from("store_orders").update({
      midtrans_order_id: existing.order_code,
      midtrans_token: payment.token,
      payment_url: payment.redirect_url,
      payment_provider: "midtrans",
      payment_status: "pending",
      updated_at: new Date().toISOString(),
    }).eq("id", existing.id);
    if (saveError) return reply({ error: "Tautan pembayaran gagal disimpan." }, 500);
    return reply({ order_code: existing.order_code, redirect_url: payment.redirect_url, token: payment.token });
  }
  const customerName = String(body.customer_name || "").trim().slice(0, 100);
  const customerPhone = String(body.customer_phone || "").replace(/[^0-9+]/g, "").slice(0, 20);
  const items = Array.isArray(body.items) ? body.items : [];
  const voucherCode = String(body.voucher_code || "").trim().toUpperCase() || null;
  if (body.payment_method === "qris") {
    return await createManualQrisOrder(customerName, customerPhone, items, authData.user.id, voucherCode);
  }
  if (customerName.length < 2 || customerPhone.replace(/\D/g, "").length < 8 || items.length < 1 || items.length > 20) {
    return reply({ error: "Data checkout tidak valid." }, 400);
  }
  return await createVersPayment(customerName, customerPhone, items, authData.user.id, voucherCode);
}

async function notification(req: Request) {
  if (!serverKey) return reply({ error: "Payment server not configured." }, 503);
  const body = await req.json();
  const orderId = String(body.order_id || "");
  const statusCode = String(body.status_code || "");
  const grossAmount = String(body.gross_amount || "");
  const signature = String(body.signature_key || "");
  console.info("Midtrans notification received", {
    order_id: orderId,
    transaction_status: String(body.transaction_status || ""),
    status_code: statusCode,
    gross_amount: grossAmount,
    payment_type: String(body.payment_type || ""),
  });
  if (!orderId || !statusCode || !grossAmount || !signature) {
    return reply({ error: "Invalid notification." }, 400);
  }

  const expected = await sha512(orderId + statusCode + grossAmount + serverKey);
  if (!safeEqual(expected, signature.toLowerCase())) {
    return reply({ error: "Invalid signature." }, 401);
  }

  const { data: order, error } = await db.from("store_orders")
    .select("id,total_amount,status,stock_released")
    .eq("midtrans_order_id", orderId)
    .maybeSingle();
  if (error || !order) return reply({ error: "Order not found." }, 404);
  if (Number(grossAmount) !== Number(order.total_amount)) {
    return reply({ error: "Amount mismatch." }, 400);
  }

  const trx = String(body.transaction_status || "");
  const fraud = String(body.fraud_status || "");
  const now = new Date().toISOString();

  // A Snap order can receive several failed attempts before the customer succeeds
  // with another payment attempt. Do not finalize an order on "deny".
  if (order.status === "paid" && trx !== "refund") {
    return reply({ received: true, unchanged: true });
  }

  let nextStatus: string | null = null;
  if (statusCode === "200" && ((trx === "settlement" && (!fraud || fraud === "accept")) || (trx === "capture" && fraud === "accept"))) nextStatus = "paid";
  else if (trx === "expire") nextStatus = "expired";
  else if (trx === "refund") nextStatus = "refunded";
  else if (trx === "pending" || trx === "deny" || trx === "cancel") nextStatus = "pending";

  if (nextStatus) {
    const update: Record<string, unknown> = {
      status: nextStatus,
      payment_type: body.payment_type || null,
      payment_status: trx,
      payment_status_code: statusCode,
      updated_at: now,
    };
    if (nextStatus === "paid") {
      update.paid_at = now;
      update.fulfillment_status = "pending";
    }
    const { error: updateError } = await db.from("store_orders").update(update).eq("id", order.id);
    if (updateError) {
      console.error("Unable to update order from Midtrans notification", updateError);
      return reply({ error: "Unable to update order." }, 500);
    }
    if (nextStatus === "expired") {
      await db.rpc("store_release_order_stock", { p_order_id: order.id });
    }
  }
  return reply({ received: true });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const path = new URL(req.url).pathname;
  if (req.method === "GET" && path.endsWith("/notification")) {
    return reply({ ok: true, service: "midtrans-notification", environment: production ? "production" : "sandbox" });
  }
  // Match the more specific Vers webhook path before the generic Midtrans path.
  if (req.method === "POST" && path.endsWith("/vers/notification")) {
    try { return await versNotification(req); }
    catch (error) { console.error("Vers webhook error", error); return reply({ error: "Vers notification processing failed." }, 500); }
  }
  if (req.method === "GET" && path.endsWith("/vers/notification")) {
    return reply({ ok: true, service: "vers-payment-notification" });
  }
  if (req.method === "POST" && path.endsWith("/notification")) {
    try {
      return await notification(req);
    } catch (error) {
      console.error("Midtrans notification error", error);
      return reply({ error: "Notification processing failed." }, 500);
    }
  }
  if (req.method !== "POST") return reply({ error: "Method not allowed." }, 405);
  try {
    return await createPayment(req);
  } catch (error) {
    console.error("Midtrans function error", error);
    return reply({ error: "Terjadi kesalahan saat memproses pembayaran." }, 500);
  }
});
