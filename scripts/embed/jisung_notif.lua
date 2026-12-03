-- notifikasi PS4 untuk Jisung Script (dimuat tepat setelah jisung_script.lua)
-- Glyph tombol memakai karakter Private Use milik font sistem PlayStation.
-- Kalau di layar tombolnya tampil kotak kosong / salah, ubah kode di tabel ini saja.
BTN = BTN or {
    CIRCLE   = "\u{F880}",
    CROSS    = "\u{F881}",
    SQUARE   = "\u{F882}",
    TRIANGLE = "\u{F883}",
    L1       = "\u{F888}",
    R1       = "\u{F88B}",
}

if native and native.notify then
    native.notify("Jisung Script Aktif\nBuka menu tekan " .. BTN.R1 .. " + " .. BTN.CROSS)
end
