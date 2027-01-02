# Vers Payment — QRIS Mandiri Otomatis

## Mode pembayaran
Bangnet Store menggunakan **Qris Mandiri (Otomatis)** pada Vers Payment. Request mengirim `amount` tanpa `unique_code`. Gateway mengalokasikan kode unik internal dan menghasilkan QRIS dinamis. QRIS Manual Bangnet tetap tersedia sebagai metode cadangan.

## Supabase Edge Function Secrets
Tambahkan secrets berikut pada Supabase → Edge Functions → Secrets:
- `VERS_API_KEY`: API Key live dari menu Integrasi API Vers Payment.
- `VERS_MERCHANT_ID`: Merchant ID toko dari menu Toko & Webhook.
- `VERS_WEBHOOK_SECRET`: Secret webhook yang ditampilkan pada pengaturan toko Vers Payment.

Jangan menaruh ketiga nilai tersebut di React, variabel `VITE_*`, atau repository GitHub. Jangan mengirimkannya melalui chat.

## Webhook Vers Payment
Atur URL Webhook Toko menjadi:

`https://wectusglyacjqtapyvpr.supabase.co/functions/v1/midtrans/vers/notification`

Backend memverifikasi HMAC-SHA256 dari raw request body menggunakan `VERS_WEBHOOK_SECRET` dan header `X-Gateway-Signature`. Pastikan konfigurasi gateway menggunakan secret yang sama. Webhook harus menerima respons HTTP 2xx setelah status pesanan berhasil diproses.

## Alur checkout
1. Pelanggan login dan checkout di Bangnet Store.
2. Edge Function membuat order menggunakan RPC `store_create_order`, lalu mengirim nominal final ke `POST https://pay.verscan.net/api/payments`.
3. Pelanggan diarahkan ke `checkout_url` Vers Payment untuk scan QRIS.
4. Vers Payment mengirim webhook `payment.paid`. Backend memverifikasi signature dan memperbarui status pesanan menjadi `paid`.
5. Jika pelanggan memilih QRIS Manual, alur upload bukti dan verifikasi admin tetap berjalan seperti sebelumnya.

## Pengujian sebelum produksi
- Pastikan API Key, Merchant ID, dan Webhook Secret sesuai dengan akun Vers Payment.
- Pastikan provider ShopeePay/CakCell aktif dan mode toko disetel ke Qris Mandiri (Otomatis).
- Atur webhook URL di menu Toko & Webhook.
- Lakukan satu transaksi bernilai kecil menggunakan aplikasi pembayaran QRIS asli.
- Pastikan status di Vers Payment menjadi `paid` dan status order Bangnet Store berubah menjadi `paid`.
- Uji transaksi kedaluwarsa dan pastikan stok dilepas.
- Jangan mengaktifkan notifikasi WhatsApp/email sampai uji webhook dan pembaruan status berhasil.

## Catatan keamanan
Server-side only: API Key dan webhook secret tidak boleh dikirim ke browser. Redirect ke halaman pembayaran bukan bukti lunas; status hanya dinyatakan lunas setelah webhook dengan signature valid diterima.
