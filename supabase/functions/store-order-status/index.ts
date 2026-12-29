import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { canAccessOrder } from "./access.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const reply = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

const digits = (value: string) => value.replace(/\\D/g, "");

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: cors });
  }
  if (req.method !== "POST") {
    return reply({ error: "Method not allowed." }, 405);
  }

  try {
    const body = await req.json();
    const orderCode = String(body.order_code || "").trim().toUpperCase();
    const phone = digits(String(body.customer_phone || ""));

    if (
      !/^BN-[A-F0-9]{10}$/.test(orderCode) || phone.length < 8 ||
      phone.length > 16
    ) {
      return reply({
        error: "Kode pesanan atau nomor WhatsApp tidak valid.",
      }, 400);
    }

    const url = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !serviceKey) {
      return reply({ error: "Layanan pelacakan belum dikonfigurasi." }, 503);
    }

    const db = createClient(url, serviceKey, {
      auth: { persistSession: false },
    });

    // Authenticated users are verified by Supabase; anonymous requests
    // remain protected by the IP-based rate limit.
    const authorization = req.headers.get("authorization") || "";
    let authenticatedCustomer = false;
    let authenticatedUserId: string | null = null;

    if (authorization.toLowerCase().startsWith("bearer ")) {
      const { data: authData, error: authError } = await db.auth.getUser(
        authorization.slice(7).trim(),
      );
      authenticatedCustomer = !authError && Boolean(authData.user);
      authenticatedUserId = authenticatedCustomer ? authData.user.id : null;
    }

    if (!authenticatedCustomer) {
      const ip = req.headers.get("cf-connecting-ip") ||
        req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ||
        "unknown";
      const hash = await crypto.subtle.digest(
        "SHA-256",
        new TextEncoder().encode(ip),
      );
      const ipHash = Array.from(new Uint8Array(hash))
        .map((x) => x.toString(16).padStart(2, "0"))
        .join("");

      const { data: allowed, error: rateError } = await db.rpc(
        "store_check_tracking_rate_limit",
        { p_ip_hash: ipHash },
      );
      if (rateError) {
        console.error("rate limit check failed", rateError);
        return reply({
          error: "Layanan pelacakan sedang tidak tersedia.",
        }, 503);
      }
      if (!allowed) {
        return reply({
          error: "Terlalu banyak percobaan. Silakan coba lagi dalam 15 menit.",
        }, 429);
      }
    }

    const { data: order, error } = await db
      .from("store_orders")
      .select(
        "id,order_code,customer_user_id,customer_name,customer_phone,items,subtotal,total_amount,status,fulfillment_status,payment_type,payment_status,payment_proof_path,payment_proof_uploaded_at,created_at,updated_at,paid_at,payment_url",
      )
      .eq("order_code", orderCode)
      .maybeSingle();

    if (error) {
      console.error("order lookup failed", error);
      return reply({
        error: "Tidak dapat memeriksa pesanan saat ini.",
      }, 500);
    }
    if (!order || digits(String(order.customer_phone || "")) !== phone) {
      return reply({
        error:
          "Pesanan tidak ditemukan. Periksa kembali kode pesanan dan nomor WhatsApp.",
      }, 404);
    }

    // A valid session is not sufficient: authenticated callers must own it.
    if (!canAccessOrder(authenticatedUserId, order.customer_user_id)) {
      return reply({
        error:
          "Pesanan tidak ditemukan. Periksa kembali akun dan data pesanan.",
      }, 404);
    }

    const { data: fulfillments, error: fulfillmentError } = await db
      .from("store_fulfillments")
      .select(
        "item_index,product_name,quantity,duration_days,delivery_type,delivery_data,notes,start_at,expires_at,delivered_at",
      )
      .eq("order_id", order.id)
      .order("delivered_at", { ascending: false });

    if (fulfillmentError) {
      console.error("fulfillment lookup failed", fulfillmentError);
      return reply({ error: "Data pengiriman belum dapat dimuat." }, 500);
    }

    return reply({
      order: {
        order_code: order.order_code,
        customer_name: order.customer_name,
        customer_phone: order.customer_phone,
        items: Array.isArray(order.items) ? order.items : [],
        subtotal: order.subtotal,
        total_amount: order.total_amount,
        status: order.status,
        fulfillment_status: order.fulfillment_status,
        payment_type: order.payment_type,
        payment_status: order.payment_status,
        payment_proof_path: order.payment_proof_path,
        payment_proof_uploaded_at: order.payment_proof_uploaded_at,
        created_at: order.created_at,
        updated_at: order.updated_at,
        paid_at: order.paid_at,
        payment_url: order.status === "pending" ? order.payment_url : null,
        fulfillments: fulfillments || [],
      },
    });
  } catch (error) {
    console.error("order status error", error);
    return reply({ error: "Permintaan tidak dapat diproses." }, 400);
  }
});
