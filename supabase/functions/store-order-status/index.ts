import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { canDiscloseDeliveryData } from "../_shared/order-status-access.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (data: unknown, status = 200) => new Response(JSON.stringify(data), {
  status,
  headers: { ...cors, "Content-Type": "application/json" },
});
const digits = (value: string) => value.replace(/\D/g, "");

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Method not allowed." }, 405);

  try {
    const body = await req.json();
    const orderCode = String(body.order_code || "").trim().toUpperCase();
    const phone = digits(String(body.customer_phone || ""));
    if (!/^BN-[A-F0-9]{10}$/.test(orderCode) || phone.length < 8 || phone.length > 16) {
      return reply({ error: "Kode pesanan atau nomor WhatsApp tidak valid." }, 400);
    }

    const url = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !serviceKey) return reply({ error: "Layanan pelacakan belum dikonfigurasi." }, 503);
    const db = createClient(url, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const authorization = req.headers.get("authorization") || "";
    let authenticatedUserId: string | null = null;
    if (authorization.toLowerCase().startsWith("bearer ")) {
      const token = authorization.slice(7).trim();
      if (token) {
        const { data: authData, error: authError } = await db.auth.getUser(token);
        if (!authError && authData.user) {
          authenticatedUserId = authData.user.id;
        } else {
          // Supabase clients may send the public anon key as a bearer token
          // when no customer session exists. Do not silently downgrade any
          // other invalid/expired bearer token to anonymous access.
          const anonKey = Deno.env.get("SUPABASE_ANON_KEY") || "";
          if (!anonKey || token !== anonKey) {
            return reply({ error: "Sesi login tidak valid. Silakan masuk kembali." }, 401);
          }
        }
      }
    }

    const ip = req.headers.get("cf-connecting-ip") ||
      req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() || "unknown";
    const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(ip));
    const ipHash = Array.from(new Uint8Array(hash))
      .map((x) => x.toString(16).padStart(2, "0")).join("");

    const { data: order, error } = await db.from("store_orders")
      .select("id,order_code,customer_name,customer_phone,customer_user_id,items,subtotal,total_amount,status,fulfillment_status,payment_type,payment_status,created_at,updated_at,paid_at,payment_url")
      .eq("order_code", orderCode).maybeSingle();
    if (error) {
      console.error("order lookup failed", error);
      return reply({ error: "Tidak dapat memeriksa pesanan saat ini." }, 500);
    }
    if (!order || digits(String(order.customer_phone || "")) !== phone) {
      const { data: allowed, error: rateError } = await db.rpc(
        "store_check_tracking_rate_limit",
        { p_ip_hash: ipHash },
      );
      if (rateError) {
        console.error("rate limit check failed", rateError);
        return reply({ error: "Layanan pelacakan sedang tidak tersedia." }, 503);
      }
      if (!allowed) return reply({ error: "Terlalu banyak percobaan. Silakan coba lagi dalam 15 menit." }, 429);
      return reply({ error: "Pesanan tidak ditemukan. Periksa kembali kode pesanan dan nomor WhatsApp." }, 404);
    }

    if (order.customer_user_id && order.customer_user_id !== authenticatedUserId) {
      const { data: allowed, error: rateError } = await db.rpc(
        "store_check_tracking_rate_limit",
        { p_ip_hash: ipHash },
      );
      if (rateError) {
        console.error("rate limit check failed", rateError);
        return reply({ error: "Layanan pelacakan sedang tidak tersedia." }, 503);
      }
      if (!allowed) return reply({ error: "Terlalu banyak percobaan. Silakan coba lagi dalam 15 menit." }, 429);
      return reply({ error: "Pesanan ini hanya dapat dilihat melalui akun pelanggan yang membuatnya." }, 403);
    }

    const revealDeliveryData = canDiscloseDeliveryData(order, authenticatedUserId);
    const { data: fulfillments, error: fulfillmentError } = await db.from("store_fulfillments")
      .select("item_index,product_name,quantity,duration_days,delivery_type,delivery_data,notes,start_at,expires_at,delivered_at")
      .eq("order_id", order.id).order("delivered_at", { ascending: false });
    if (fulfillmentError) {
      console.error("fulfillment lookup failed", fulfillmentError);
      return reply({ error: "Data pengiriman belum dapat dimuat." }, 500);
    }

    const safeFulfillments = (fulfillments || []).map((fulfillment) => ({
      ...fulfillment,
      // Never expose codes, account credentials, or operator notes for
      // legacy orders that are not linked to the verified customer account.
      delivery_data: revealDeliveryData ? fulfillment.delivery_data : null,
      notes: revealDeliveryData ? fulfillment.notes : null,
    }));

    return reply({
      order: {
        order_code: order.order_code,
        customer_name: order.customer_name,
        items: Array.isArray(order.items) ? order.items : [],
        subtotal: order.subtotal,
        total_amount: order.total_amount,
        status: order.status,
        fulfillment_status: order.fulfillment_status,
        payment_type: order.payment_type,
        payment_status: order.payment_status,
        created_at: order.created_at,
        updated_at: order.updated_at,
        paid_at: order.paid_at,
        payment_url: order.status === "pending" ? order.payment_url : null,
        fulfillments: safeFulfillments,
      },
    });
  } catch (error) {
    console.error("order status error", error);
    return reply({ error: "Permintaan tidak dapat diproses." }, 400);
  }
});
