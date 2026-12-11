import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { matchesPaymentProofSignature } from "../_shared/file-signature.ts";
import { readBoundedRequestBody } from "../_shared/bounded-body.ts";
import { isPaymentProofOrderOwner } from "../_shared/payment-proof-access.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const db = createClient(supabaseUrl, serviceKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const normalizePhone = (value: string) =>
  value.replace(/\D/g, "").replace(/^62/, "0");

const MAX_UPLOAD_BYTES = 5 * 1024 * 1024;
const MAX_MULTIPART_BYTES = MAX_UPLOAD_BYTES + 256 * 1024;


Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Method not allowed." }, 405);

  try {
    const authorization = req.headers.get("authorization") || "";
    if (!authorization.toLowerCase().startsWith("bearer ")) {
      return reply({ error: "Silakan login untuk mengunggah bukti pembayaran." }, 401);
    }
    const accessToken = authorization.slice(7).trim();
    if (!accessToken) return reply({ error: "Sesi login tidak valid." }, 401);

    const { data: authData, error: authError } = await db.auth.getUser(accessToken);
    if (authError || !authData.user) {
      return reply({ error: "Sesi login tidak valid. Silakan masuk kembali." }, 401);
    }

    const contentType = req.headers.get("content-type") || "";
    if (!/^multipart\\/form-data\\s*;/i.test(contentType)) {
      return reply({ error: "Format permintaan unggah tidak valid." }, 400);
    }

    // Reuse the existing server-side IP limiter before accepting file bytes.
    const ip = req.headers.get("cf-connecting-ip") ||
      req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() || "unknown";
    const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("payment-proof:" + ip));
    const ipHash = Array.from(new Uint8Array(hash))
      .map((x) => x.toString(16).padStart(2, "0")).join("");
    const { data: rateLimitAllowed, error: rateError } = await db.rpc(
      "store_check_tracking_rate_limit",
      { p_ip_hash: ipHash },
    );
    if (rateError) {
      console.error("payment proof rate limit check failed", rateError);
      return reply({ error: "Layanan unggah bukti sedang tidak tersedia." }, 503);
    }
    if (!rateLimitAllowed) {
      return reply({ error: "Terlalu banyak percobaan. Silakan coba kembali dalam 15 menit." }, 429);
    }

    const bodyBytes = await readBoundedRequestBody(req, MAX_MULTIPART_BYTES);
    if (!bodyBytes) {
      return reply({ error: "Ukuran request terlalu besar. Maksimal file bukti 5 MB." }, 413);
    }
    // Convert the bounded bytes to a standalone ArrayBuffer for the Request body.
    const bodyBuffer = bodyBytes.buffer.slice(
      bodyBytes.byteOffset,
      bodyBytes.byteOffset + bodyBytes.byteLength,
    ) as ArrayBuffer;
    const boundedRequest = new Request(req.url, {
      method: "POST",
      headers: req.headers,
      body: bodyBuffer,
    });
    let form: FormData;
    try {
      form = await boundedRequest.formData();
    } catch {
      return reply({ error: "Form unggah tidak valid atau rusak." }, 400);
    }
    const orderCode = String(form.get("order_code") || "").trim().toUpperCase();
    const phone = String(form.get("customer_phone") || "");
    const fileEntries = form.getAll("file");
    const file = fileEntries.length === 1 ? fileEntries[0] : null;

    if (!/^BN-[A-F0-9]{10}$/.test(orderCode) ||
        normalizePhone(phone).length < 8 ||
        normalizePhone(phone).length > 16 ||
        !(file instanceof File)) {
      return reply({ error: "Lengkapi kode pesanan, nomor WhatsApp, dan bukti pembayaran." }, 400);
    }

    const allowedMimeTypes = ["image/jpeg", "image/png", "image/webp", "application/pdf"];
    if (!allowedMimeTypes.includes(file.type) || file.size < 1 || file.size > MAX_UPLOAD_BYTES) {
      return reply({ error: "File harus JPG, PNG, WEBP, atau PDF dengan ukuran maksimal 5 MB." }, 400);
    }

    // Do not trust the browser-supplied MIME type alone: verify the file's
    // leading bytes before storing it in the private payment-proof bucket.
    const fileBytes = new Uint8Array(await file.arrayBuffer());
    if (!matchesPaymentProofSignature(file.type, fileBytes)) {
      return reply({ error: "Isi file tidak sesuai dengan format yang dipilih. Unggah ulang bukti pembayaran yang valid." }, 400);
    }

    const { data: order, error: orderError } = await db
      .from("store_orders")
      .select("id, customer_phone, customer_user_id, payment_provider, status, payment_proof_path")
      .eq("order_code", orderCode)
      .maybeSingle();

    if (orderError) {
      console.error("payment proof order lookup failed", orderError);
      return reply({ error: "Pesanan belum dapat diperiksa. Silakan coba kembali." }, 500);
    }
    if (!order || normalizePhone(String(order.customer_phone || "")) !== normalizePhone(phone)) {
      return reply({ error: "Pesanan tidak ditemukan. Periksa kode dan nomor WhatsApp." }, 404);
    }

    // Proof uploads require strict account ownership. Phone + order code alone
    // are not sufficient, and unlinked legacy orders must be handled by admin.
    if (!isPaymentProofOrderOwner(order, authData.user.id, phone)) {
      return reply({ error: "Pesanan tidak terhubung dengan akun ini atau bukan milik akun yang sedang masuk. Hubungi admin untuk bantuan." }, 403);
    }
    if (order.payment_provider !== "qris_manual") {
      return reply({ error: "Unggah bukti hanya tersedia untuk pesanan pembayaran manual." }, 409);
    }
    if (order.status !== "pending") {
      return reply({ error: "Bukti hanya dapat diunggah untuk pesanan yang masih menunggu pembayaran." }, 409);
    }
    if (order.payment_proof_path) {
      return reply({ error: "Bukti pembayaran sudah pernah diunggah untuk pesanan ini." }, 409);
    }

    // Bucket configuration is an infrastructure concern. Never create or
    // change storage buckets from a customer-facing upload endpoint.
    const bucket = "payment-proofs";
    const { data: bucketInfo, error: bucketError } = await db.storage.getBucket(bucket);
    if (bucketError || !bucketInfo || bucketInfo.public !== false) {
      console.error("payment proof bucket unavailable", bucketError);
      return reply({ error: "Penyimpanan bukti pembayaran belum tersedia. Hubungi admin." }, 503);
    }

    const extension = file.type === "application/pdf" ? "pdf"
      : file.type === "image/png" ? "png"
      : file.type === "image/webp" ? "webp" : "jpg";
    const path = orderCode + "/" + crypto.randomUUID() + "." + extension;
    const { error: uploadError } = await db.storage.from(bucket).upload(path, file, {
      contentType: file.type,
      upsert: false,
    });
    if (uploadError) {
      console.error("payment proof upload failed", uploadError);
      return reply({ error: "File gagal diunggah. Periksa format dan ukuran file." }, 400);
    }

    const { data: updatedOrder, error: updateError } = await db
      .from("store_orders")
      .update({
        payment_proof_path: path,
        payment_proof_uploaded_at: new Date().toISOString(),
        payment_status: "manual_proof_submitted",
        updated_at: new Date().toISOString(),
      })
      .eq("id", order.id)
      .eq("customer_user_id", authData.user.id)
      .eq("payment_provider", "qris_manual")
      .eq("status", "pending")
      .is("payment_proof_path", null)
      .select("id")
      .maybeSingle();

    if (updateError || !updatedOrder) {
      await db.storage.from(bucket).remove([path]);
      if (updateError) console.error("payment proof order update failed", updateError);
      return reply({ error: "Status pesanan berubah atau bukti belum dapat disimpan. Muat ulang pesanan lalu coba kembali." }, 409);
    }

    return reply({
      success: true,
      message: "Bukti pembayaran berhasil diunggah dan menunggu verifikasi admin.",
    });
  } catch (error) {
    console.error("manual payment proof upload error", error);
    return reply({ error: "Gagal mengunggah bukti pembayaran. Silakan coba kembali." }, 500);
  }
});
