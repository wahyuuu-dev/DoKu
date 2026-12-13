MyWallet — Refinement 5: Visual Consistency

Isi paket:
- lib/main.dart: sistem tipografi dan gaya komponen yang diselaraskan.
- pubspec.yaml: menggunakan google_fonts 6.3.2.

Perubahan utama:
- Judul halaman Transaksi dan Rekap diselaraskan dengan Manrope pada Dashboard.
- Judul bagian dan nominal penting memakai gaya tipografi yang konsisten.
- Navigasi bawah, tombol, segmented button, dan chip dirapikan dalam palet Sky Blue.
- Form input memakai border netral dan highlight biru saat aktif; angka input tetap hitam.
- Kartu, radius, dan garis tepi mengikuti token visual yang sama.

Tidak ada perubahan yang disengaja pada model transaksi, perhitungan, penyimpanan, atau alur navigasi.

Cara menerapkan:
1. Cadangkan project terlebih dahulu.
2. Ganti lib/main.dart dengan file dari paket ini.
3. Pastikan pubspec.yaml memiliki dependency google_fonts: 6.3.2.
4. Jalankan flutter pub get, lalu flutter run.

Catatan: proyek ini belum dapat diuji dengan flutter analyze atau dijalankan pada emulator di lingkungan penyusunan file ini karena Flutter SDK tidak tersedia.
