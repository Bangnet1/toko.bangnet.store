# Midtrans QRIS Otomatis — Bangnet Store

## Environment dan secrets

Gunakan Sandbox lebih dahulu. Di Supabase Dashboard → Project Settings → Edge Functions → Secrets, isi:

- `MIDTRANS_SERVER_KEY`: Server Key dari Midtrans Sandbox (jangan gunakan Client Key).
- `MIDTRANS_IS_PRODUCTION`: `false` untuk Sandbox.
- `STORE_FINISH_URL`: `https://toko.bangnet.store/?payment=finish`.

Jangan pernah menaruh Server Key di React, variabel `VITE_*`, atau GitHub.

Setelah pengujian Sandbox berhasil, ganti `MIDTRANS_SERVER_KEY` dengan Server Key Production dan ubah `MIDTRANS_IS_PRODUCTION` menjadi `true`. Satu deployment menggunakan satu environment pada satu waktu.

## Aktifkan QRIS

Di Midtrans Dashboard untuk environment yang sedang diuji, buka Settings → Snap Preferences → Payment Channels dan pastikan QRIS aktif. Integrasi Snap mengirim `enabled_payments: ["qris"]`, sehingga checkout Midtrans diarahkan khusus ke metode QRIS. QRIS Manual tetap tersedia sebagai pilihan cadangan di checkout. Pembeli dapat memindai QRIS dengan DANA atau aplikasi pembayaran lain yang mendukung QRIS.

## Deploy Edge Function

Deploy fungsi `midtrans` dari `supabase/functions/midtrans/index.ts` dengan **Verify JWT = OFF**. Ini diperlukan agar Midtrans dapat mengirim webhook tanpa token Supabase. Keamanan checkout tetap dijaga di dalam fungsi: endpoint pembuatan transaksi memvalidasi access token Supabase dan hanya menerima pengguna yang login; endpoint webhook memvalidasi signature SHA-512.

## URL notifikasi Midtrans

Pada Midtrans Dashboard → Settings → Configuration, atur Payment Notification URL menjadi:

`https://wectusglyacjqtapyvpr.supabase.co/functions/v1/midtrans/notification`

Gunakan URL yang sama untuk Sandbox dan Production karena environment dipilih melalui secret Supabase.

## Pengujian Sandbox

1. Pastikan QRIS aktif di Sandbox.
2. Login ke Bangnet Store, pilih produk, dan lanjutkan checkout.
3. Pastikan halaman Midtrans menampilkan QRIS dan nominal sama dengan total pesanan.
4. Selesaikan simulasi pembayaran Sandbox.
5. Pastikan webhook diterima dan status pesanan berubah menjadi `paid`.
6. Uji juga pending, expire, dan percobaan pembayaran gagal.

Status pesanan hanya berubah menjadi lunas setelah webhook dengan signature valid diterima. Redirect pelanggan ke website bukan bukti pembayaran.

## Catatan

- Tabel `store_orders` dan RPC `store_create_order` yang sudah ada tetap digunakan.
- Harga dan total transaksi dihitung di database, bukan dipercaya dari browser.
- QRIS Manual tetap tersedia sebagai metode cadangan yang dapat dipilih pelanggan.
- Jika pelanggan memilih QRIS Manual, pesanan dibuat melalui alur manual dan tetap menunggu verifikasi admin.
- Jika pelanggan memilih Midtrans tetapi pembuatan transaksi gagal atau Midtrans belum dikonfigurasi, sistem membuat pesanan QRIS Manual baru sebagai fallback. Pelanggan tetap harus mengunggah bukti pembayaran untuk diverifikasi admin.
- Simpan Server Key hanya di Supabase Edge Function Secrets.
