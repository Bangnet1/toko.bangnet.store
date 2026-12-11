# Midtrans — belum digunakan

Bangnet Store saat ini menggunakan **pembayaran QRIS manual** sebagai satu-satunya metode checkout aktif. Jangan menambahkan atau mengisi secret Midtrans untuk mengaktifkan pembayaran otomatis tanpa keputusan dan pengujian terpisah.

- Checkout membuat pesanan melalui alur QRIS manual yang sudah ada.
- Pelanggan wajib login sebelum checkout.
- Pelanggan mengunggah bukti pembayaran setelah memindai QRIS.
- Admin memverifikasi bukti pembayaran sebelum pesanan diproses.
- Endpoint dan konfigurasi Midtrans lama dipertahankan sementara untuk kompatibilitas/arsip, tetapi tidak dipanggil oleh checkout baru.

Untuk mengaktifkan Midtrans di masa mendatang, lakukan pekerjaan terpisah: konfigurasi merchant, staging/sandbox, callback signature validation, idempotensi status pembayaran, rekonsiliasi stok, dan pengujian refund. Jangan mengubah metode checkout produksi hanya dengan menambahkan secret.
