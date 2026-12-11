--[[
╔══════════════════════════════════════════════════════════════════╗
║                    VELORA SCRIPT HUB (GABUNGAN)                  ║
╚══════════════════════════════════════════════════════════════════╝
  Menggabungkan 12 script jadi 1 file:
    1. Sistem BBM      (fuel_system.lua)
    2. Bilyar 9-Ball   (billiards.lua)
    3. Drag Race 201m  (drag_race_201m.lua)
    4. Memancing       (fishing.lua)
    5. Lift System     (lift_system.lua)
    6. Mie Gacoan     (gacoan_shop.lua)
    7. Polisi Job     (polisi_job.lua)
    8. Ojek Job       (ojek_job.lua)
    9. Sholat Jamaah  (sholat_jamaah.lua)
    10. Joget Sadbor   (joget_sadbor.lua)
    11. Mode Sinematik (cinema.lua)
    12. Main Layangan  (kite.lua)
  CARA PAKAI
    - Toggle ON file ini di Velora. Awalnya SEMUA script MATI.
    - TAHAN R1 lalu tekan X  ->  muncul menu pilihan script.
    - Menu:  D-pad Atas/Bawah = pilih   |   X = aktifkan / matikan
             Bulat (Circle)   = tutup menu
    - Script yang diaktifkan langsung jalan seperti script aslinya.
      Script yang dimatikan otomatis dibereskan (nozzle/joran/kamera
      bilyar/balapan dilepas atau disembunyikan, TIDAK ada DELETE_*).
  CATATAN TEKNIS
    - Tiap script dibungkus fungsi sendiri (local terpisah), jadi
      variabel/nama fungsi antar script tidak bentrok.
    - Semua script memakai onFrame() sendiri-sendiri; hub yang
      memanggilnya hanya kalau script itu AKTIF.
    - Selama menu terbuka (+ sekitar 250 ms setelah ditutup), input
      controller dipalsukan jadi "tidak ditekan" untuk semua script,
      supaya tombol X / Bulat / D-pad di menu tidak "bocor" ke
      bilyar, memancing, dsb.
    - Semua pengaturan tombol ada di tabel HUB (dekat bagian bawah).
--]]
local RawNative = _G.Native -- tabel native asli dari natives.lua (bisa nil)
----------------------------------------------------------------------
-- HELPER DASAR HUB (dipakai hub sendiri -- TIDAK lewat proxy input)
----------------------------------------------------------------------
local hnCache = {}   -- JISUNG OPT: fungsi native yang sudah ditemukan disimpan (yang belum ada TIDAK di-cache)
local function hn(name, ...)
    local f = hnCache[name]
    if f == nil then
        f = RawNative and RawNative[name]
        if f == nil then f = _G[name] end
        if f == nil then return nil end
        hnCache[name] = f
    end
    return f(...)
end
local function truthy(v)
    if v == true then return true end
    if type(v) == "number" then return v ~= 0 end
    return false
end
local function notify(msg)
    if Velora and Velora.Print then Velora.Print(msg) end
end
-- State menu. `blocked` di-cache tiap frame supaya proxy input murah.
local Menu = { open = false, index = 1, blocked = false, gateUntil = 0 }
----------------------------------------------------------------------
-- PROXY NATIVE UNTUK SCRIPT-SCRIPT DI DALAM HUB
-- Semua native dilewatkan apa adanya, KECUALI native pembaca input
-- controller -- itu mengembalikan false/0.0 selagi menu hub terbuka.
----------------------------------------------------------------------
local GATED_BOOL = {
    IS_CONTROL_PRESSED = true,           IS_CONTROL_RELEASED = true,
    IS_CONTROL_JUST_PRESSED = true,      IS_CONTROL_JUST_RELEASED = true,
    IS_DISABLED_CONTROL_PRESSED = true,  IS_DISABLED_CONTROL_RELEASED = true,
    IS_DISABLED_CONTROL_JUST_PRESSED = true, IS_DISABLED_CONTROL_JUST_RELEASED = true,
}
local GATED_NUM = {
    GET_CONTROL_NORMAL = true, GET_DISABLED_CONTROL_NORMAL = true,
    GET_CONTROL_VALUE = true,  GET_CONTROL_UNBOUND_NORMAL = true,
}
-- allowGlobalFallback = true  -> meniru `N` di billiards/drag race/fishing
--                                (Native dulu, lalu fallback ke _G[nama]).
-- allowGlobalFallback = false -> meniru fuel_system/lift_system yang
--                                HANYA memakai tabel Native.
local function makeNative(allowGlobalFallback)
    local proxy = {}
    setmetatable(proxy, {
        __index = function(t, key)
            local v = RawNative and RawNative[key]
            if v == nil and allowGlobalFallback then v = _G[key] end
            if v == nil then return nil end
            if type(v) == "function" and (GATED_BOOL[key] or GATED_NUM[key]) then
                local orig = v
                -- JANGAN pakai `cond and false or 0.0`: di Lua hasilnya selalu 0.0 (truthy!).
                local blockedValue
                if GATED_BOOL[key] then blockedValue = false else blockedValue = 0.0 end
                v = function(...)
                    if Menu.blocked then return blockedValue end
                    return orig(...)
                end
            end
            rawset(t, key, v)
            return v
        end,
    })
    return proxy
end
local HubNative       = makeNative(true)
local HubNativeStrict = makeNative(false)
----------------------------------------------------------------------
-- 1) SISTEM BBM  (fuel_system.lua)
----------------------------------------------------------------------
local function createFuel()
    local Native = HubNativeStrict -- shadow global Native: input dipalsukan saat menu hub terbuka
    -- ╔══════════════════════════════════════════════════════════════╗
    --                        SISTEM PENGISIAN BBM
    --                     Built for Velora Lua Loader
    -- ╚══════════════════════════════════════════════════════════════╝
    --
    -- Perilaku:
    --  1. Player keluar dari mobil & berada dekat pompa -> muncul notif
    --     teks "➡ Tekan panah kanan untuk ambil nozzle BBM".
    --  2. Tekan panah kanan (1x) -> prop nozzle (prop_cs_fuel_nozle) muncul
    --     nempel di tangan player. BELUM mulai isi BBM.
    --  3. Tekan panah kanan lagi (sambil masih pegang nozzle & dekat mobil)
    --     -> nozzle otomatis pindah nempel ke tangki mobil, proses isi BBM
    --     mulai jalan (level BBM naik bertahap sampai 100%, TANPA animasi
    --     pose tuang bensin -- dihilangkan karena jadi pemicu crash saat
    --     progress mencapai 100%).
    --  4. Begitu tangki penuh (100%) ATAU player membatalkan (menjauh /
    --     masuk mobil / keluar area pompa), nozzle otomatis lepas & hilang
    --     (dihapus), balik ke kondisi awal.
    --  5. Level BBM disimpan per-kendaraan di tabel Lua (in-memory),
    --     BUKAN pakai native DECOR (native itu bikin crash di build ini).
    --
    -- PENTING: semua logika ditulis NON-BLOCKING di dalam onFrame(),
    -- sesuai cara kerja Velora (dipanggil otomatis tiap frame). Tidak
    -- ada while-loop tanpa akhir / native WAIT di sini.
    ----------------------------------------------------------------------
    -- SAFE HELPERS
    ----------------------------------------------------------------------
    local function ncall(name, ...)
        if Native and Native[name] then return Native[name](...) end
        return nil
    end
    local function notify(msg)
        if Velora and Velora.Print then Velora.Print(msg) end
    end
    local function ped()
        return ncall("PLAYER_PED_ID")
    end
    local function currentVehicle()
        local p = ped()
        if ncall("IS_PED_IN_ANY_VEHICLE", p, false) then
            return ncall("GET_VEHICLE_PED_IS_IN", p, false)
        end
        return 0
    end
    ----------------------------------------------------------------------
    -- CONFIG
    ----------------------------------------------------------------------
    local Config = {
        debug = false, -- true: tampilkan notif debug sebelum native berisiko (create/attach/delete object).
                      -- Kalau masih crash, lihat pesan debug TERAKHIR yang sempat muncul sebelum
                      -- game/loader crash -- itu petunjuk baris native mana penyebabnya.
                      -- Set false lagi kalau sudah tidak dibutuhkan (biar HUD tidak berisik).
        interactControl = 51,        -- INPUT_CONTEXT (tombol E)
        maxDistance     = 3.0,       -- jarak buat mulai isi BBM
        promptRadius    = 3.0,       -- jarak maksimal notif masih muncul
        fuelPerTick     = 1.0,       -- % BBM naik per tick
        tickIntervalMs  = 150,       -- jeda antar tick (ms, pakai GET_GAME_TIMER)
        nozzleModel      = "prop_cs_fuel_nozle", -- prop nozzle pompa bensin
        nozzleHandBoneId = 0x49D9,               -- bone tag tangan kanan (SKEL_R_Hand)
        nozzleRemoveDelayMs = 120, -- jeda (ms) antara DETACH_ENTITY dan DELETE_ENTITY.
                                    -- Dugaan kuat crash lama terjadi karena entity yang
                                    -- baru saja di-detach langsung di-DELETE_ENTITY di
                                    -- frame yang sama -- state attach-nya di game belum
                                    -- sempat "settle". Delay kecil ini memberi 1-2 frame
                                    -- jeda sebelum entity benar-benar dihapus.
        ------------------------------------------------------------------
        -- PILIHAN JENIS BBM
        -- Muncul SEBELUM nozzle diambil (begitu tombol interact dipencet
        -- dekat pompa). Player navigasi pilihan pakai panah kiri/kanan
        -- (fuelSelectLeftControl/fuelSelectRightControl), lalu konfirmasi
        -- pakai tombol interact yang sama dipakai buat trigger lain
        -- (Config.interactControl) -- baru setelah itu nozzle benar-benar
        -- diambil & proses isi BBM jalan seperti biasa.
        ------------------------------------------------------------------
        fuelTypes = {
            { key = "pertalite", label = "Pertalite", color = { 40, 170, 80 }  }, -- hijau, sesuai branding Pertalite
            { key = "pertamax",  label = "Pertamax",  color = { 30, 110, 210 } }, -- biru, sesuai branding Pertamax
            { key = "solar",     label = "Solar",     color = { 230, 160, 20 } }, -- oranye/kuning, sesuai branding Solar
        },
        -- Daftar model kendaraan yang HANYA boleh isi Solar (setara kendaraan
        -- dengan vfxVehicleInfo VFXVEHICLEINFO_BUS_GENERIC / VFXVEHICLEINFO_TRUCK_RIG
        -- di vehicles.meta). Kendaraan yang TIDAK ada di daftar ini otomatis dapat
        -- pilihan Pertalite/Pertamax saja (Solar tidak ditawarkan).
        -- CATATAN: ini daftar MANUAL (nama model), bukan baca tag VFX asli dari
        -- game -- silakan tambah/kurangi nama model sesuai kendaraan yang benar-benar
        -- dipakai di server (termasuk kendaraan addon/custom yang mungkin belum
        -- tercantum di daftar default di bawah ini).
        solarOnlyModels = {
            -- kira-kira setara VFXVEHICLEINFO_BUS_GENERIC (bus/coach)
            "bus", "coach",
            -- kira-kira setara VFXVEHICLEINFO_TRUCK_RIG (truck-rig / kepala trailer besar)
            "phantom", "phantom2", "phantom3", "packer", "hauler", "hauler2",
            "mule", "mule2", "mule3", "mule4", "pounder", "pounder2",
            "benson", "biff", "biff2", "terbyte", "cavalcade", "cavalcade2", "baller", "baller2",
        },
        fuelSelectLeftControl    = 174, -- INPUT_FRONTEND_LEFT    -- geser pilihan BBM ke kiri
        fuelSelectRightControl   = 175, -- INPUT_FRONTEND_RIGHT   -- geser pilihan BBM ke kanan
        fuelSelectConfirmControl = 201, -- INPUT_FRONTEND_ACCEPT  -- tombol X/Cross -- KONFIRMASI pilihan BBM
        fuelSelectCancelControl  = 202, -- INPUT_FRONTEND_CANCEL  -- tombol bulat/Circle (B di Xbox) -- BATALKAN pilihan
                                        -- Sesuaikan ketiga ID control di atas kalau ternyata beda
                                        -- di skema keybind Velora -- native-nya cuma dipanggil lewat
                                        -- ncall(), jadi kalau ID salah efeknya cuma tombolnya tidak
                                        -- merespon (tidak crash).
        -- Hanya boleh isi BBM kalau ada salah satu prop pompa bensin ini
        -- dalam radius pumpSearchRadius dari player
        pumpModels = {
            "prop_gas_pump_1a",
            "prop_gas_pump_1b",
            "prop_gas_pump_1c",
            "prop_gas_pump_1d",
            "prop_gas_pump_old2",
            "prop_gas_pump_old3",
        },
        pumpSearchRadius  = 1.0, -- radius pencarian prop pompa (meter)
        pumpCheckInterval = 250,  -- ms, jeda antar pengecekan prop (biar ga berat tiap frame)
        pumpLossGrace     = 2,    -- berapa kali cek berturut-turut harus GAGAL sebelum dianggap
                                  -- benar-benar keluar jangkauan pompa. Mencegah create/delete
                                  -- nozzle beruntun kalau deteksi pompa sempat flicker 1x doang.
        forceFaceDuringRefuel = true, -- (sudah dites: BUKAN penyebab crash, aman dibiarkan true)
                                       -- true: paksa heading player ke arah mobil TIAP FRAME selama
                                       -- isi BBM jalan (biar nempel netap).
        pumpCheckEnabled = true, -- MASTER SWITCH: true = validasi jarak ke prop pompa asli AKTIF
                                   -- (GET_CLOSEST_OBJECT_OF_TYPE dipanggil throttled, lihat
                                   -- isNearAllowedPumpThrottled). Diuji sebelumnya sebagai kandidat
                                   -- penyebab crash dengan di-set false, tapi terbukti aman -- native
                                   -- ini BUKAN penyebabnya, jadi dikembalikan ke true (perilaku benar:
                                   -- hanya bisa isi BBM kalau benar-benar dekat prop pompa di pumpModels).
        drawPromptDuringFueling = true, -- true: tampilkan teks "Mengisi BBM... X%" tiap frame selama
                                         -- proses isi jalan. Set FALSE untuk uji coba kalau dicurigai
                                         -- native teks (BEGIN/END_TEXT_COMMAND_DISPLAY_TEXT) yang
                                         -- dipanggil terus-menerus ini penyebab crash.
        hudTextEnabled = true, -- MASTER SWITCH: false = semua drawPrompt() (teks "Tekan panah
                                -- kanan...", "Mengambil nozzle...", dst di SEMUA tahap) tidak
                                -- pernah dipanggil sama sekali. Uji coba definitif untuk native
                                -- teks (BEGIN/END_TEXT_COMMAND_DISPLAY_TEXT dkk).
        spawnNozzleObject = true, -- MASTER SWITCH uji coba TERAKHIR: false = prop nozzle SAMA
                                    -- SEKALI TIDAK PERNAH di-CREATE_OBJECT/ATTACH_ENTITY_TO_ENTITY/
                                    -- DELETE_ENTITY. Alur tahap (ambil -> pegang -> pasang -> isi)
                                    -- tetap jalan penuh, cuma tanpa wujud fisik nozzle-nya.
                                    -- Kalau dengan ini crash-nya hilang total, berarti sumbernya
                                    -- memang di objek nozzle-nya sendiri (create/attach/collision-nya),
                                    -- bukan di logic script.
        -- Toggle granular untuk proses HAPUS nozzle (dipakai isolasi native
        -- mana yang crash). Semua tetap ada urutan: HIDE (instan) -> FREEZE
        -- (opsional) -> DETACH (frame lain) -> COLLISION (opsional) -> DELETE
        -- (frame lain lagi). Set salah satu ke false untuk uji coba kalau
        -- masih crash -- kalau dengan itu di-false-kan crash-nya hilang,
        -- berarti native itu penyebabnya.
        nozzleTeardownFreeze    = false, -- SUSPECT UTAMA saat ini: FREEZE_ENTITY_POSITION dipanggil
                                          -- SAAT ENTITY MASIH TER-ATTACH (belum di-DETACH) diduga
                                          -- bikin state fisik entity konflik -> crash. Makanya
                                          -- sekarang default OFF & dipindah setelah detach saja.
        nozzleTeardownCollision = true,  -- SET_ENTITY_COLLISION(false) -- dipanggil setelah detach.
        nozzleTeardownDetach    = true,  -- Sudah TERBUKTI BUKAN penyebab crash (di-set false, nozzle
                                          -- jadi tetap ter-attach ke mobil terus, tapi crash TETAP
                                          -- terjadi) -> dikembalikan ke true (perilaku benar: detach
                                          -- dulu sebelum delete). Kandidat crash yang sebenarnya:
                                          -- SET_VEHICLE_ENGINE_HEALTH yang dipanggil di frame yang
                                          -- SAMA dengan proses nozzle padahal nozzle waktu itu masih
                                          -- ter-attach ke mobil tsb -- sudah dipisah, lihat
                                          -- pendingEngineHealthReset di bagian STATE/MAIN LOOP.
        nozzleSkipTeardownEntirely = false, -- MASTER SWITCH: false = proses hapus nozzle jalan normal
                                            -- (hide -> detach -> freeze/collision -> delete, dipisah
                                            -- antar frame lewat scheduleTeardown/processPendingNozzleDelete).
                                            -- Sebelumnya di-set true untuk uji coba isolasi crash --
                                            -- terbukti crash TETAP terjadi walau teardown dilewati total,
                                            -- jadi proses hapus ini BUKAN penyebabnya dan aman diaktifkan
                                            -- lagi. Kalau dibiarkan true, nozzle akan selalu nyangkut
                                            -- ter-attach ke kendaraan selamanya.
        -- Konsumsi BBM saat nyetir
        fuelConsumptionRate   = 0.00005, -- % BBM berkurang per ms saat kendaraan bergerak (>1 m/s)
                                         -- 0.0005 = 1 tangki penuh (100%) habis dlm ~200 detik (~3.3 menit)
                                         -- makin kecil angkanya -> makin lambat abisnya
        lowFuelThreshold      = 20.0,   -- di bawah % ini mulai gejala "sakit" (asap, tenaga ngedrop)
        criticalFuelThreshold = 8.0,    -- di bawah % ini mulai macet-macet / nyendat acak
        stallCheckIntervalMs  = 500,    -- jeda antar cek kemungkinan nyendat
    }
    local function dbg(msg)
        if Config.debug then notify("~y~[FuelSystem][debug] " .. msg) end
    end
    ----------------------------------------------------------------------
    -- FUEL STORAGE (tabel Lua di memori, per-vehicle handle)
    -- Catatan: sebelumnya pakai native DECOR_*, tapi ternyata bikin
    -- crash di build Velora ini. Tabel Lua biasa jauh lebih aman karena
    -- tidak menyentuh native apa pun untuk baca/tulis datanya.
    ----------------------------------------------------------------------
    local vehicleFuelLevels = {}
    local function getFuelLevel(veh)
        if vehicleFuelLevels[veh] == nil then
            vehicleFuelLevels[veh] = 35.0
        end
        return vehicleFuelLevels[veh]
    end
    local function setFuelLevel(veh, value)
        if value > 100.0 then value = 100.0 end
        if value < 0.0 then value = 0.0 end
        vehicleFuelLevels[veh] = value
        return value
    end
    ----------------------------------------------------------------------
    -- JENIS BBM PER KENDARAAN (tabel Lua di memori, sama seperti vehicleFuelLevels)
    ----------------------------------------------------------------------
    local vehicleFuelType      = {}
    local solarOnlyModelHashes = nil
    local function getSolarOnlyModelHashes()
        if solarOnlyModelHashes == nil then
            solarOnlyModelHashes = {}
            for _, name in ipairs(Config.solarOnlyModels) do
                local hash = ncall("GET_HASH_KEY", name)
                if hash then solarOnlyModelHashes[hash] = true end
            end
        end
        return solarOnlyModelHashes
    end
    -- true kalau model kendaraan ini ada di daftar solar-only (Config.solarOnlyModels)
    local function isSolarOnlyVehicle(veh)
        local hash = ncall("GET_ENTITY_MODEL", veh)
        if not hash then return false end
        return getSolarOnlyModelHashes()[hash] == true
    end
    -- Daftar entry Config.fuelTypes yang BOLEH dipilih untuk kendaraan ini.
    -- Solar-only vehicle (bus/truck-rig) -> cuma "solar". Selain itu -> semua
    -- SELAIN "solar" (saat ini berarti pertalite & pertamax).
    local function getAllowedFuelTypes(veh)
        local solarOnly = isSolarOnlyVehicle(veh)
        local allowed = {}
        for _, ft in ipairs(Config.fuelTypes) do
            if solarOnly then
                if ft.key == "solar" then allowed[#allowed + 1] = ft end
            else
                if ft.key ~= "solar" then allowed[#allowed + 1] = ft end
            end
        end
        return allowed
    end
    local function getFuelType(veh)
        return vehicleFuelType[veh]
    end
    local function setFuelType(veh, key)
        vehicleFuelType[veh] = key
    end
    local function fuelTypeLabel(key)
        for _, ft in ipairs(Config.fuelTypes) do
            if ft.key == key then return ft.label end
        end
        return "BBM"
    end
    ----------------------------------------------------------------------
    -- HUD: notif teks + ikon panah kanan
    ----------------------------------------------------------------------
    local function drawPrompt(text)
        if not Config.hudTextEnabled then return end
        if JISUNG_ICONS and JISUNG_ICONS.line("➡  " .. text, 0.5, 0.83, 0.38, 255, 255, 255, 220, 0, "center") then return end
        ncall("SET_TEXT_FONT", 0)
        ncall("SET_TEXT_SCALE", 0.38, 0.38)
        ncall("SET_TEXT_COLOUR", 255, 255, 255, 220)
        ncall("SET_TEXT_OUTLINE")
        ncall("SET_TEXT_CENTRE", true)
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", "➡  " .. text)
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", 0.5, 0.83)
    end
    ----------------------------------------------------------------------
    -- HUD: indikator level BBM ala gauge bensin beneran (E...F + jarum warna)
    ----------------------------------------------------------------------
    local function drawFuelHUD(veh)
        local fuel = getFuelLevel(veh)
        local pct  = math.max(0.0, math.min(1.0, fuel / 100.0))
        -- posisi & ukuran gauge -- digeser sedikit ke atas dari versi lama (y: 0.885 -> 0.845)
        local x, y = 0.10, 0.780
        local w, h = 0.100, 0.01
        local left   = x - w / 2
        local right  = x + w / 2
        local top    = y - h / 2
        local bottom = y + h / 2
        local innerW = w - 0.01
        -- === CASING LUAR (kayak bingkai gauge fisik di dashboard) ===
        ncall("DRAW_RECT", x, y, w + 0.006, h + 0.012, 5, 5, 5, 230)   -- outline gelap
        ncall("DRAW_RECT", x, y, w, h, 20, 22, 26, 235)                 -- panel dalam
        -- === BAR ISI (gradasi merah -> kuning -> hijau sesuai level BBM) ===
        local barW = innerW * pct
        local r, g
        if pct < 0.5 then
            r = 255
            g = math.floor(255 * (pct / 0.5))
        else
            r = math.floor(255 * (1.0 - (pct - 0.5) / 0.5))
            g = 255
        end
        if barW > 0 then
            ncall("DRAW_RECT", left + 0.005 + barW / 2, y, barW, h - 0.014, r, g, 35, 235)
        end
        -- === TICK MARK tiap 25% (garis tipis, kayak skala di gauge asli) ===
        for i = 1, 3 do
            local tickX = left + 0.005 + innerW * (i * 0.25)
            ncall("DRAW_RECT", tickX, y, 0.0012, h - 0.014, 0, 0, 0, 160)
        end
        -- === LABEL "E" dan "F" di ujung kiri-kanan ===
        ncall("SET_TEXT_FONT", 4)
        ncall("SET_TEXT_SCALE", 0.28, 0.28)
        ncall("SET_TEXT_COLOUR", 210, 210, 210, 255)
        ncall("SET_TEXT_CENTRE", true)
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", "E")
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", left - 0.006, top - 0.006)
        -- properti teks di-reset tiap habis END_TEXT_COMMAND_DISPLAY_TEXT,
        -- jadi harus di-set ulang sebelum gambar "F" juga, kalau nggak balik gede
        ncall("SET_TEXT_FONT", 4)
        ncall("SET_TEXT_SCALE", 0.28, 0.28)
        ncall("SET_TEXT_COLOUR", 210, 210, 210, 255)
        ncall("SET_TEXT_CENTRE", true)
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", "F")
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", right + 0.006, top - 0.006)
        -- === IKON POM BENSIN + PERSEN, di atas gauge ===
        ncall("SET_TEXT_FONT", 0)
        ncall("SET_TEXT_SCALE", 0.32, 0.32)
        ncall("SET_TEXT_COLOUR", 255, 255, 255, 255)
        ncall("SET_TEXT_CENTRE", true)
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", string.format("BBM %d%%", math.floor(fuel)))
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", x, top - 0.034)
        -- === PERINGATAN KRITIS (teks merah di bawah gauge) ===
        if fuel <= Config.criticalFuelThreshold then
            ncall("SET_TEXT_SCALE", 0.28, 0.28)
            ncall("SET_TEXT_COLOUR", 255, 60, 60, 255)
            ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
            ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", "BBM KRITIS!")
            ncall("END_TEXT_COMMAND_DISPLAY_TEXT", x, bottom + 0.006)
        end
    end
    ----------------------------------------------------------------------
    -- HUD: panel pemilihan jenis BBM (tahap "selecting", sebelum nozzle diambil)
    -- Kotak-kotak dijejer di tengah layar, kotak yang sedang dipilih disorot
    -- pakai warna khas jenis BBM-nya (lihat Config.fuelTypes[].color), kotak
    -- lain digelapkan. Jumlah kotak menyesuaikan jumlah opsi yang valid buat
    -- kendaraan tsb (1 kotak kalau solar-only, 2 kalau pertalite/pertamax).
    ----------------------------------------------------------------------
    local function drawFuelSelectUI(options, selectedIndex)
        if not Config.hudTextEnabled then return end
        local n = options and #options or 0
        if n == 0 then return end
        local boxW, boxH = 0.075, 0.052
        local gap        = 0.014
        local totalW     = n * boxW + (n - 1) * gap
        local centerX    = 0.5
        local y          = 0.72
        local startX     = centerX - totalW / 2 + boxW / 2
        -- === PANEL BELAKANG (biar kebaca jelas di atas dunia game) ===
        local panelH = boxH + 0.115
        ncall("DRAW_RECT", centerX, y - 0.006, totalW + 0.05, panelH, 5, 5, 5, 215)
        -- === JUDUL ===
        ncall("SET_TEXT_FONT", 4)
        ncall("SET_TEXT_SCALE", 0.33, 0.33)
        ncall("SET_TEXT_COLOUR", 255, 255, 255, 255)
        ncall("SET_TEXT_CENTRE", true)
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", "PILIH JENIS BBM")
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", centerX, y - boxH / 2 - 0.058)
        -- === KOTAK PILIHAN ===
        for i, ft in ipairs(options) do
            local bx  = startX + (i - 1) * (boxW + gap)
            local sel = (i == selectedIndex)
            local col = ft.color or { 150, 150, 150 }
            if sel then
                -- outline putih tipis di belakang biar kotak terpilih "menyala"
                ncall("DRAW_RECT", bx, y, boxW + 0.008, boxH + 0.008, 255, 255, 255, 160)
                ncall("DRAW_RECT", bx, y, boxW, boxH, col[1], col[2], col[3], 240)
            else
                ncall("DRAW_RECT", bx, y, boxW, boxH, 30, 30, 34, 210)
            end
            ncall("SET_TEXT_FONT", 4)
            ncall("SET_TEXT_SCALE", 0.30, 0.30)
            if sel then
                ncall("SET_TEXT_COLOUR", 255, 255, 255, 255)
            else
                ncall("SET_TEXT_COLOUR", 170, 170, 170, 220)
            end
            ncall("SET_TEXT_CENTRE", true)
            ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
            ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", ft.label)
            ncall("END_TEXT_COMMAND_DISPLAY_TEXT", bx, y - 0.012)
        end
        -- === PANAH KIRI/KANAN (cuma kalau lebih dari 1 opsi buat digeser) ===
        if n > 1 then
            local leftX  = startX - boxW / 2 - 0.022
            local rightX = startX + (n - 1) * (boxW + gap) + boxW / 2 + 0.022
            ncall("SET_TEXT_FONT", 4)
            ncall("SET_TEXT_SCALE", 0.36, 0.36)
            ncall("SET_TEXT_COLOUR", 255, 255, 255, 210)
            ncall("SET_TEXT_CENTRE", true)
            ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
            ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", "<")
            ncall("END_TEXT_COMMAND_DISPLAY_TEXT", leftX, y - 0.014)
            ncall("SET_TEXT_FONT", 4)
            ncall("SET_TEXT_SCALE", 0.36, 0.36)
            ncall("SET_TEXT_COLOUR", 255, 255, 255, 210)
            ncall("SET_TEXT_CENTRE", true)
            ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
            ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", ">")
            ncall("END_TEXT_COMMAND_DISPLAY_TEXT", rightX, y - 0.014)
        end
        -- === BARIS INSTRUKSI DI BAWAH ===
        ncall("SET_TEXT_FONT", 0)
        ncall("SET_TEXT_SCALE", 0.255, 0.255)
        ncall("SET_TEXT_COLOUR", 210, 210, 210, 220)
        ncall("SET_TEXT_CENTRE", true)
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        local instr
        if n > 1 then
            instr = "<-  ->  Ganti pilihan      X  Konfirmasi      (O)  Batal"
        else
            instr = "X  Konfirmasi      (O)  Batal"
        end
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", instr)
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", centerX, y + boxH / 2 + 0.016)
    end
    ----------------------------------------------------------------------
    -- (Animasi tuang bensin dihilangkan -- pemicu crash saat progress
    -- mencapai 100%. TASK_PLAY_ANIM/STOP_ENTITY_ANIM/CLEAR_PED_TASKS
    -- sudah tidak dipanggil sama sekali di script ini.)
    ----------------------------------------------------------------------
    -- NOZZLE (prop yang dipegang player, lalu dipindah nempel ke tangki mobil)
    -- Semua non-blocking: load model dicek ulang tiap frame, tidak ada WAIT.
    ----------------------------------------------------------------------
    local nozzleObj       = nil
    local nozzleStage     = "none" -- "none" | "selecting" | "loading" | "hand" | "vehicle"
    local nozzleModelHash = nil
    -- State buat UI pemilihan jenis BBM (tahap "selecting", sebelum nozzle diambil)
    local fuelSelectOptions = nil -- daftar entry Config.fuelTypes yang valid buat kendaraan ini
    local fuelSelectIndex   = 1
    -- Antrian hapus nozzle 3 TAHAP, dipisah antar frame supaya tidak ada
    -- 2 native "berat" (attach/detach/delete) yang dipanggil di frame yang
    -- sama seperti native lain (misal SET_VEHICLE_ENGINE_HEALTH saat tangki
    -- penuh). Urutannya:
    --   1) HIDE   -- SET_ENTITY_VISIBLE(false) + FREEZE, terjadi LANGSUNG di
    --               removeNozzle(). Ini native ringan/aman, jadi nozzle
    --               sudah hilang dari pandangan SAAT ITU JUGA walau proses
    --               detach/delete sebenarnya masih menyusul di frame lain.
    --   2) DETACH   -- Config.nozzleTeardownDetach. Baru dipanggil di tick
    --                  berikutnya (bukan frame yang sama dengan trigger
    --                  penghapusan).
    --   3) FREEZE + COLLISION -- Config.nozzleTeardownFreeze /
    --                  nozzleTeardownCollision. Di frame LAIN LAGI setelah
    --                  detach (bukan frame yang sama dengan DETACH), karena
    --                  entity sudah tidak ter-attach lagi di titik ini.
    --   4) DELETE   -- dipanggil lagi Config.nozzleRemoveDelayMs ms setelah
    --                  tahap 3.
    -- Tiap tahap MINIMAL berjarak 1 frame dari tahap sebelumnya -- tidak
    -- pernah 2 native "berat" dipanggil di frame yang sama.
    local pendingTeardown = nil -- { obj=<handle>, phase="detach"|"freeze"|"delete", nextAt=<ms> }
    local function scheduleTeardown(obj)
        -- kalau masih ada teardown lama untuk objek LAIN yang belum kelar (jarang
        -- terjadi karena sekarang cuma ada 1 objek nozzle yang dipakai ulang),
        -- beresin paksa -- TANPA DELETE_ENTITY (lihat catatan di removeNozzle()).
        if pendingTeardown and pendingTeardown.obj ~= obj and ncall("DOES_ENTITY_EXIST", pendingTeardown.obj) then
            pcall(ncall, "DETACH_ENTITY", pendingTeardown.obj, true, true)
            pcall(ncall, "SET_ENTITY_VISIBLE", pendingTeardown.obj, false, false)
        end
        local now = ncall("GET_GAME_TIMER") or 0
        pendingTeardown = {
            obj    = obj,
            phase  = "detach", -- detach -> freeze (tidak ada fase delete lagi)
            nextAt = now, -- fase pertama dieksekusi di tick berikutnya, BUKAN frame ini
        }
    end
    local function requestNozzleModel()
        if not Config.spawnNozzleObject then return nil end
        if not nozzleModelHash then
            nozzleModelHash = ncall("GET_HASH_KEY", Config.nozzleModel)
        end
        ncall("REQUEST_MODEL", nozzleModelHash)
        return nozzleModelHash
    end
    local function nozzleModelReady()
        if not Config.spawnNozzleObject then return true end
        if nozzleObj and nozzleObj ~= "virtual" and ncall("DOES_ENTITY_EXIST", nozzleObj) then
            return true -- objek sudah ada (dipakai ulang), tidak perlu tunggu model ke-load lagi
        end
        return nozzleModelHash ~= nil and ncall("HAS_MODEL_LOADED", nozzleModelHash) == true
    end
    -- Buat prop nozzle & tempelkan ke tangan player.
    local function attachNozzleToHand(p)
        if not Config.spawnNozzleObject then
            -- uji coba: mode "virtual" -- tidak ada objek fisik sama sekali,
            -- cuma dipakai sentinel supaya nozzleStillExists() tetap true dan
            -- alur tahap (hand/vehicle) tetap jalan normal
            nozzleObj = "virtual"
            return
        end
        -- REUSE: kalau sudah ada objek nozzle dari sesi isi BBM sebelumnya (disembunyikan,
        -- bukan dihapus -- lihat removeNozzle), pakai lagi objek yang SAMA daripada
        -- CREATE_OBJECT baru. Ini penting: DELETE_ENTITY terbukti (bukan cuma dugaan)
        -- memicu crash di build/loader ini, jadi sekarang nozzle TIDAK PERNAH dihapus --
        -- hanya disembunyikan lalu dipakai ulang. Paling banyak cuma ADA 1 objek nozzle
        -- yang hidup sepanjang sesi, jadi tidak "bocor" menumpuk walau tidak pernah di-delete.
        if nozzleObj and nozzleObj ~= "virtual" and ncall("DOES_ENTITY_EXIST", nozzleObj) then
            dbg("attachNozzleToHand: pakai ulang objek nozzle lama (tidak CREATE_OBJECT baru)")
            -- batalkan teardown yang mungkin masih berjalan untuk objek ini (mis. baru
            -- sempat detach tapi belum freeze) -- objek mau dipakai aktif lagi sekarang
            if pendingTeardown and pendingTeardown.obj == nozzleObj then
                pendingTeardown = nil
            end
            local boneIndex = ncall("GET_PED_BONE_INDEX", p, Config.nozzleHandBoneId)
            if not boneIndex or boneIndex < 0 then boneIndex = 0 end
            pcall(ncall, "SET_ENTITY_VISIBLE", nozzleObj, true, false)
            pcall(ncall, "SET_ENTITY_COLLISION", nozzleObj, false, false)
            pcall(ncall, "FREEZE_ENTITY_POSITION", nozzleObj, false)
            dbg("attachNozzleToHand: sebelum ATTACH_ENTITY_TO_ENTITY (reuse, ke tangan)")
            pcall(ncall, "ATTACH_ENTITY_TO_ENTITY", nozzleObj, p, boneIndex,
                0.11, 0.02, 0.02, -80.0, -90.0, 15.0, true, true, false, true, 1, true)
            return
        end
        local boneIndex = ncall("GET_PED_BONE_INDEX", p, Config.nozzleHandBoneId)
        if not boneIndex or boneIndex < 0 then boneIndex = 0 end
        -- PENTING: spawn di posisi player, BUKAN di (0,0,0). Objek yang dibuat
        -- jauh dari area ter-load gampang dianggap "belum ter-sync"/di luar
        -- jangkauan streaming, lalu dibersihkan paksa oleh game setelah
        -- beberapa detik -> handle jadi tidak valid -> crash saat dipakai lagi.
        local px, py, pz = ncall("GET_ENTITY_COORDS", p, true)
        px = px or 0.0
        py = py or 0.0
        pz = pz or 0.0
        -- isNetwork = false: environment ini tidak jalan dalam sesi multiplayer
        -- aktif, jadi objek "network entity" yang tidak pernah ter-sync bisa
        -- ikut kena bersihkan paksa oleh sistem network object timeout.
        dbg("attachNozzleToHand: sebelum CREATE_OBJECT")
        local ok, obj = pcall(ncall, "CREATE_OBJECT", nozzleModelHash, px, py, pz + 0.2, false, true, false)
        if not ok or not obj or obj == 0 then
            pcall(ncall, "SET_MODEL_AS_NO_LONGER_NEEDED", nozzleModelHash)
            return
        end
        nozzleObj = obj
        -- PENTING: jadikan mission entity dulu SEBELUM di-attach/dipakai lebih
        -- lanjut. Tanpa ini, object bisa "diklaim ulang"/dibersihkan otomatis
        -- oleh game di tengah proses attach/detach -> handle jadi basi ->
        -- native berikutnya yang pakai handle ini berisiko crash. (DELETE_ENTITY
        -- sendiri sudah tidak pernah dipanggil lagi sama sekali di script ini --
        -- lihat removeNozzle -- tapi mission-entity flag ini tetap dipertahankan
        -- karena melindungi ATTACH/DETACH juga, bukan cuma delete.)
        pcall(ncall, "SET_ENTITY_AS_MISSION_ENTITY", nozzleObj, true, true)
        -- Matikan collision fisik dari awal. Nozzle ini murni kosmetik (nempel
        -- ke tangan/tangki), jadi tidak perlu collision sama sekali -- ini
        -- juga menghindari nozzle "kesangkut"/didorong physics engine saat
        -- player atau mobil bergerak, yang jadi salah satu skenario crash lama.
        pcall(ncall, "SET_ENTITY_COLLISION", nozzleObj, false, false)
        pcall(ncall, "FREEZE_ENTITY_POSITION", nozzleObj, false)
        if not pcall(ncall, "DOES_ENTITY_EXIST", nozzleObj) or not ncall("DOES_ENTITY_EXIST", nozzleObj) then
            -- sempat hilang lagi sebelum sempat di-attach -> batalkan dengan aman
            nozzleObj = nil
            pcall(ncall, "SET_MODEL_AS_NO_LONGER_NEEDED", nozzleModelHash)
            return
        end
        dbg("attachNozzleToHand: sebelum ATTACH_ENTITY_TO_ENTITY (ke tangan)")
        pcall(ncall, "ATTACH_ENTITY_TO_ENTITY", nozzleObj, p, boneIndex,
            0.11, 0.02, 0.02, -80.0, -90.0, 15.0, true, true, false, true, 1, true)
        pcall(ncall, "SET_MODEL_AS_NO_LONGER_NEEDED", nozzleModelHash)
    end
    -- Cari bone tangki BBM di kendaraan. Coba beberapa nama bone umum,
    -- fallback ke bone 0 (root) kalau tidak ketemu satupun biar tidak crash.
    local function findTankAttachInfo(veh)
        local vehClass = ncall("GET_VEHICLE_CLASS", veh) or -1
        local isBike   = (vehClass == 8)
        local offset   = { x = 0.0, y = 0.0, z = 0.0 }
        local bone
        local boneName = nil
        local function tryBone(name)
            if bone and bone >= 0 then return end -- sudah ketemu, tidak usah cek lagi
            local idx = ncall("GET_ENTITY_BONE_INDEX_BY_NAME", veh, name)
            if idx and idx >= 0 then
                bone     = idx
                boneName = name
            end
        end
        if isBike then
            tryBone("petrolcap")
            tryBone("petroltank")
            tryBone("engine")
        else
            -- "petroltank" dicoba duluan (sebelum "petrolcap") -- di beberapa
            -- model kendaraan custom/addon, "petrolcap" ada di skeleton tapi
            -- transform-nya nggak valid/nyasar, sedangkan "petroltank" lebih
            -- konsisten posisinya buat titik isi BBM.
            tryBone("petroltank")
            tryBone("petrolcap")
            tryBone("petroltank_l")
            tryBone("hub_lr")
            if not bone or bone < 0 then
                tryBone("handle_dside_r")
                if bone and bone >= 0 then
                    offset = { x = 0.1, y = -0.5, z = -0.6 }
                end
            end
        end
        if not bone or bone < 0 then
            bone     = 0 -- fallback root bone, biar posisi kurang pas daripada crash
            boneName = "(root/fallback)"
        end
        dbg("findTankAttachInfo: bone terpilih = " .. tostring(boneName) .. " (index=" .. tostring(bone) .. ")")
        return bone, isBike, offset
    end
    -- Pindahkan nozzle dari tangan ke tangki kendaraan.
    local function attachNozzleToVehicle(veh)
        if not Config.spawnNozzleObject then return end
        if not nozzleObj or not ncall("DOES_ENTITY_EXIST", nozzleObj) then return end
        if not veh or veh == 0 or not ncall("DOES_ENTITY_EXIST", veh) then return end
        local bone, isBike, offset = findTankAttachInfo(veh)
        dbg("attachNozzleToVehicle: sebelum ATTACH_ENTITY_TO_ENTITY (ke tangki), bone=" .. tostring(bone))
        if isBike then
            pcall(ncall, "ATTACH_ENTITY_TO_ENTITY", nozzleObj, veh, bone,
                0.0 + offset.x, -0.2 + offset.y, 0.2 + offset.z,
                -80.0, 0.0, 0.0, true, true, false, false, 1, true)
        else
            pcall(ncall, "ATTACH_ENTITY_TO_ENTITY", nozzleObj, veh, bone,
                -0.18 + offset.x, 0.0 + offset.y, 0.75 + offset.z,
                -125.0, -90.0, -90.0, true, true, false, false, 1, true)
        end
    end
    -- True kalau nozzle masih ada beneran di dunia (bukan handle basi).
    local function nozzleStillExists()
        if not Config.spawnNozzleObject then return nozzleObj == "virtual" end
        return nozzleObj ~= nil and ncall("DOES_ENTITY_EXIST", nozzleObj) == true
    end
    -- "Hapus" nozzle dari pandangan (dipanggil kalau tangki penuh atau dibatalkan).
    -- PENTING (terbukti di lapangan, bukan cuma dugaan): DELETE_ENTITY pada
    -- objek nozzle ini yang memicu crash di build/loader ini -- BUKAN proses
    -- detach/freeze/collision-nya. Makanya sekarang objek nozzle TIDAK PERNAH
    -- di-DELETE_ENTITY sama sekali di seluruh script ini. Nozzle cukup
    -- disembunyikan (SET_ENTITY_VISIBLE false) + dilepas dari attachment-nya,
    -- lalu handle-nya (nozzleObj) SENGAJA TETAP DISIMPAN (tidak di-nil-kan) supaya
    -- bisa dipakai ULANG di sesi isi BBM berikutnya (lihat attachNozzleToHand).
    -- Konsekuensinya: paling banyak cuma ada 1 objek nozzle yang hidup sepanjang
    -- sesi script (tersembunyi saat tidak dipakai) -- tidak menumpuk walau tak
    -- pernah dihapus.
    local function removeNozzle()
        if not Config.spawnNozzleObject then
            nozzleObj   = nil
            nozzleStage = "none"
            return
        end
        if Config.nozzleSkipTeardownEntirely then
            -- Fallback darurat: bahkan hide/detach pun dilewati, nozzle dibiarkan
            -- persis apa adanya (tetap terlihat & ter-attach). Biasanya tidak perlu --
            -- jalur normal di bawah ini sudah aman (tidak pernah delete).
            nozzleStage = "none"
            return
        end
        if nozzleObj and nozzleObj ~= "virtual" and ncall("DOES_ENTITY_EXIST", nozzleObj) then
            -- TAHAP 1 (langsung): sembunyikan dari pandangan SAAT ITU JUGA supaya
            -- terasa instan buat player, terlepas dari kapan detach sebenarnya
            -- baru kelar diproses di frame lain.
            dbg("removeNozzle: sembunyikan nozzle (SET_ENTITY_VISIBLE false)")
            pcall(ncall, "SET_ENTITY_VISIBLE", nozzleObj, false, false)
            -- TAHAP 2 & 3 (DETACH -> FREEZE/COLLISION) dijadwalkan lewat
            -- scheduleTeardown() dan dieksekusi oleh processPendingNozzleTeardown()
            -- di tick-tick berikutnya (frame terpisah). TIDAK ADA tahap DELETE lagi.
            scheduleTeardown(nozzleObj)
        end
        -- nozzleObj SENGAJA TIDAK di-nil-kan di sini (beda dari versi lama) --
        -- handle-nya tetap disimpan untuk dipakai ulang.
        nozzleStage = "none"
    end
    -- Dipanggil tiap tick (non-blocking): jalankan SATU fase teardown per
    -- pemanggilan kalau waktunya sudah tiba, lalu majukan ke fase berikutnya
    -- untuk dieksekusi di tick SETELAHNYA (bukan tick yang sama). Kalau
    -- entity sudah tidak ada di tengah proses (misal kena cleanup duluan
    -- oleh game), teardown langsung dianggap selesai dengan aman.
    -- Hanya ADA 2 fase sekarang: detach -> freeze/collision. TIDAK ADA fase
    -- delete -- DELETE_ENTITY tidak pernah dipanggil lagi di script ini sama
    -- sekali (lihat catatan panjang di removeNozzle()).
    local function processPendingNozzleTeardown(now)
        local pt = pendingTeardown
        if not pt then return end
        if not ncall("DOES_ENTITY_EXIST", pt.obj) then
            pendingTeardown = nil
            return
        end
        if now < pt.nextAt then return end
        if pt.phase == "detach" then
            if Config.nozzleTeardownDetach then
                dbg("teardown: sebelum DETACH_ENTITY")
                pcall(ncall, "DETACH_ENTITY", pt.obj, true, true)
            end
            pt.phase  = "freeze"
            pt.nextAt = now -- fase berikutnya baru dieksekusi tick SETELAH ini
            return
        elseif pt.phase == "freeze" then
            -- Di titik ini entity sudah (seharusnya) tidak ter-attach lagi,
            -- jadi FREEZE_ENTITY_POSITION / SET_ENTITY_COLLISION di sini
            -- lebih aman dibanding dipanggil sebelum detach.
            if Config.nozzleTeardownFreeze then
                dbg("teardown: sebelum FREEZE_ENTITY_POSITION")
                pcall(ncall, "FREEZE_ENTITY_POSITION", pt.obj, true)
            end
            if Config.nozzleTeardownCollision then
                dbg("teardown: sebelum SET_ENTITY_COLLISION(false)")
                pcall(ncall, "SET_ENTITY_COLLISION", pt.obj, false, false)
            end
            -- Selesai di sini. Objek dibiarkan hidup (tersembunyi, lepas attach,
            -- freeze, no collision) untuk dipakai ulang -- bukan dihapus.
            pendingTeardown = nil
        end
    end
    ----------------------------------------------------------------------
    -- CEK DEKAT POMPA BENSIN (hanya prop di Config.pumpModels yang valid)
    ----------------------------------------------------------------------
    local pumpModelHashes = nil
    local function getPumpModelHashes()
        if pumpModelHashes == nil then
            pumpModelHashes = {}
            for _, name in ipairs(Config.pumpModels) do
                pumpModelHashes[#pumpModelHashes + 1] = ncall("GET_HASH_KEY", name)
            end
        end
        return pumpModelHashes
    end
    -- Cari prop pompa terdekat dari sebuah koordinat. Return true kalau
    -- ada salah satu model di Config.pumpModels dalam pumpSearchRadius.
    local function isNearAllowedPump(x, y, z)
        if not x then return false end
        local hashes = getPumpModelHashes()
        for _, hash in ipairs(hashes) do
            local obj = ncall("GET_CLOSEST_OBJECT_OF_TYPE", x, y, z, Config.pumpSearchRadius, hash, false, false, false)
            if obj and obj ~= 0 then
                return true
            end
        end
        return false
    end
    -- Versi throttled: native GET_CLOSEST_OBJECT_OF_TYPE dipanggil per model,
    -- jadi jangan tiap frame -- cukup tiap pumpCheckInterval ms, hasilnya di-cache.
    -- Ditambah hysteresis: baru dianggap "hilang dari jangkauan pompa" kalau
    -- gagal terdeteksi Config.pumpLossGrace kali BERTURUT-TURUT, biar tidak
    -- kena flicker (misal player goyang dikit) yang memicu create/delete
    -- nozzle berulang kali dalam waktu singkat.
    local nearPumpCached   = false
    local nextPumpCheckAt  = 0
    local pumpMissStreak   = 0
    local function isNearAllowedPumpThrottled(p, now)
        if not Config.pumpCheckEnabled then
            -- uji coba definitif: GET_CLOSEST_OBJECT_OF_TYPE sama sekali tidak
            -- pernah dipanggil, di tahap manapun. Kalau ini bikin crash hilang
            -- total, native ini yang jadi sumber crash.
            return true
        end
        if now >= nextPumpCheckAt then
            nextPumpCheckAt = now + Config.pumpCheckInterval
            local x, y, z = ncall("GET_ENTITY_COORDS", p, true)
            local foundNow = isNearAllowedPump(x, y, z)
            if foundNow then
                pumpMissStreak = 0
                nearPumpCached = true
            else
                pumpMissStreak = pumpMissStreak + 1
                if pumpMissStreak >= Config.pumpLossGrace then
                    nearPumpCached = false
                end
                -- kalau belum sampai grace count, nearPumpCached TETAP hasil
                -- pengecekan sebelumnya (tidak langsung di-set false)
            end
        end
        return nearPumpCached
    end
    ----------------------------------------------------------------------
    -- UTIL JARAK
    ----------------------------------------------------------------------
    local function distanceBetween(e1, e2)
        -- GET_ENTITY_COORDS mengembalikan 3 nilai terpisah (x, y, z), bukan tabel
        local x1, y1, z1 = ncall("GET_ENTITY_COORDS", e1, true)
        local x2, y2, z2 = ncall("GET_ENTITY_COORDS", e2, true)
        if not x1 or not x2 then return 999.0 end
        return ncall("VDIST", x1, y1, z1, x2, y2, z2)
    end
    -- Set heading player langsung (instan) supaya menghadap ke entity target.
    -- Sengaja pakai SET_ENTITY_HEADING (bukan TASK_TURN_PED_TO_FACE_ENTITY),
    -- soalnya task "turn" itu suka ke-cancel/ketimpa sama TASK_PLAY_ANIM yang
    -- dipanggil di frame yang sama/berikutnya. Dipanggil tiap tick selama
    -- ngisi BBM biar heading-nya nempel walau player sedikit gerak.
    local function faceEntity(p, target)
        local px, py = ncall("GET_ENTITY_COORDS", p, true)
        local tx, ty = ncall("GET_ENTITY_COORDS", target, true)
        if not px or not tx then return end
        local heading = ncall("GET_HEADING_FROM_VECTOR_2D", tx - px, ty - py)
        if heading then
            ncall("SET_ENTITY_HEADING", p, heading)
        end
    end
    ----------------------------------------------------------------------
    -- KONSUMSI BBM SAAT NYETIR + EFEK "MACET-MACET" KETIKA KRITIS
    ----------------------------------------------------------------------
    local engineStalledUntil = 0
    local nextStallCheckAt   = 0
    local function updateFuelConsumption(veh, frameDiffMs)
        local speed = ncall("GET_ENTITY_SPEED", veh) or 0.0
        if speed > 1.0 then
            local fuel = getFuelLevel(veh)
            setFuelLevel(veh, fuel - (Config.fuelConsumptionRate * frameDiffMs))
        end
    end
    local function updateLowFuelBehavior(veh, now)
        local fuel = getFuelLevel(veh)
        if fuel <= 0.0 then
            -- BBM benar-benar habis: mesin mati total sampai diisi ulang
            ncall("SET_VEHICLE_ENGINE_ON", veh, false, true, true)
            engineStalledUntil = 0
            return
        end
        if fuel <= Config.lowFuelThreshold then
            -- makin sedikit BBM, makin "sakit" mesinnya (asap, tenaga ngedrop)
            -- lewat native engine health bawaan GTA
            local severity  = 1.0 - (fuel / Config.lowFuelThreshold) -- 0 (baru mulai low) -> 1 (hampir habis)
            local healthCap = 1000.0 - (severity * 700.0)            -- turun sampai ~300 saat parah
            local curHealth = ncall("GET_VEHICLE_ENGINE_HEALTH", veh) or 1000.0
            if curHealth > healthCap then
                ncall("SET_VEHICLE_ENGINE_HEALTH", veh, healthCap)
            end
        end
        if fuel <= Config.criticalFuelThreshold then
            if engineStalledUntil > 0 then
                -- lagi dalam kondisi nyendat (mesin mati sesaat)
                ncall("SET_VEHICLE_ENGINE_ON", veh, false, true, false)
                if now >= engineStalledUntil then
                    engineStalledUntil = 0
                    ncall("SET_VEHICLE_ENGINE_ON", veh, true, true, false)
                end
            elseif now >= nextStallCheckAt then
                nextStallCheckAt = now + Config.stallCheckIntervalMs
                -- makin kritis BBM-nya, makin sering nyendat
                local stallChance = 0.35 + (1.0 - (fuel / Config.criticalFuelThreshold)) * 0.4
                if math.random() < stallChance then
                    engineStalledUntil = now + math.random(250, 700)
                end
            end
        end
    end
    ----------------------------------------------------------------------
    -- STATE
    ----------------------------------------------------------------------
    local wasInVehicle = false
    local lastVehicle  = 0
    local isRefueling  = false
    local nextTickAt   = 0
    local lastFrameTime = 0
    local nextHeartbeatAt = 0
    -- SET_VEHICLE_ENGINE_HEALTH ditunda ke sini (bukan dipanggil langsung saat
    -- tangki penuh) supaya tidak numpuk di frame yang sama dengan proses
    -- nozzle. Baru dieksekusi setelah nozzle-nya benar-benar tuntas (tidak
    -- ada lagi pendingTeardown yang aktif).
    local pendingEngineHealthReset = nil -- vehicle handle, atau nil kalau tidak ada yang menunggu
    local function processPendingEngineHealthReset(now)
        if not pendingEngineHealthReset then return end
        if pendingTeardown then return end -- tunggu nozzle 100% selesai dihapus dulu
        local veh = pendingEngineHealthReset
        pendingEngineHealthReset = nil
        if ncall("DOES_ENTITY_EXIST", veh) then
            dbg("processPendingEngineHealthReset: sebelum SET_VEHICLE_ENGINE_HEALTH")
            pcall(ncall, "SET_VEHICLE_ENGINE_HEALTH", veh, 1000.0)
        end
    end
    ----------------------------------------------------------------------
    -- MAIN LOOP — dipanggil otomatis oleh Velora tiap frame
    ----------------------------------------------------------------------
    local function tick()
        local now = ncall("GET_GAME_TIMER") or 0
        if lastFrameTime == 0 then lastFrameTime = now end
        local frameDiffMs = now - lastFrameTime
        lastFrameTime = now
        processPendingNozzleTeardown(now)
        processPendingEngineHealthReset(now)
        local p = ped()
        local inVehicle = ncall("IS_PED_IN_ANY_VEHICLE", p, false)
        if inVehicle then
            lastVehicle = ncall("GET_VEHICLE_PED_IS_IN", p, false)
            drawFuelHUD(lastVehicle)
            updateFuelConsumption(lastVehicle, frameDiffMs)
            updateLowFuelBehavior(lastVehicle, now)
        end
        local canConsiderVehicle = (not inVehicle) and lastVehicle ~= 0
            and ncall("DOES_ENTITY_EXIST", lastVehicle)
        if canConsiderVehicle then
            local dist     = distanceBetween(p, lastVehicle)
            local nearPump = isNearAllowedPumpThrottled(p, now)
            if nozzleStage == "loading" then
                -- Lagi nunggu model nozzle kelar di-load. Dicek ulang tiap
                -- frame (non-blocking), bukan pakai while-loop/WAIT.
                requestNozzleModel()
                drawPrompt("Mengambil nozzle...")
                if nozzleModelReady() then
                    attachNozzleToHand(p)
                    nozzleStage = "hand"
                end
            elseif nozzleStage == "hand" then
                if now >= nextHeartbeatAt then
                    nextHeartbeatAt = now + 1000
                    dbg(string.format("tick hand-stage OK, dist=%.2f, nearPump=%s", dist, tostring(nearPump)))
                end
                if not nozzleStillExists() then
                    -- nozzle sudah tidak ada di dunia (kena cleanup dsb) -> reset
                    -- state dengan aman daripada lanjut pakai handle basi
                    nozzleObj   = nil
                    nozzleStage = "none"
                elseif dist > Config.maxDistance + 1.5 or inVehicle or not nearPump then
                    -- player menjauh / masuk mobil / keluar area pompa sambil
                    -- pegang nozzle -> batalkan, nozzle hilang
                    removeNozzle()
                elseif dist <= Config.maxDistance then
                    drawPrompt("Tekan ~INPUT_FRONTEND_RIGHT~ untuk pasang nozzle ke tangki")
                    if ncall("IS_CONTROL_JUST_PRESSED", 0, Config.interactControl) then
                        attachNozzleToVehicle(lastVehicle)
                        nozzleStage = "vehicle"
                        isRefueling = true
                        nextTickAt  = ncall("GET_GAME_TIMER") or 0
                        faceEntity(p, lastVehicle)
                    end
                end
            elseif nozzleStage == "vehicle" then
                if not nozzleStillExists() then
                    isRefueling = false
                    nozzleObj   = nil
                    nozzleStage = "none"
                elseif dist > Config.maxDistance + 1.5 or inVehicle or not nearPump then
                    -- keluar dari jangkauan mobil ATAU keluar dari jangkauan pompa
                    -- yang valid -> hentikan proses isi BBM, nozzle ikut hilang
                    isRefueling = false
                    removeNozzle()
                else
                    local fuel = getFuelLevel(lastVehicle)
                    if now >= nextHeartbeatAt then
                        nextHeartbeatAt = now + 1000
                        dbg(string.format("tick vehicle-stage OK, fuel=%d%%, dist=%.2f", math.floor(fuel), dist))
                    end
                    if fuel >= 100.0 then
                        isRefueling = false
                        removeNozzle() -- tangki penuh -> nozzle otomatis lepas & hilang
                        engineStalledUntil = 0
                        -- SET_VEHICLE_ENGINE_HEALTH SENGAJA TIDAK dipanggil di sini lagi.
                        -- Diduga kuat: memanggilnya di frame yang SAMA dengan proses
                        -- nozzle (yang saat itu masih ter-attach ke mobil ini) adalah
                        -- kombinasi yang crash. Sekarang dijadwalkan lewat
                        -- pendingEngineHealthReset, baru benar-benar dieksekusi
                        -- setelah nozzle-nya 100% tuntas dihapus (lihat
                        -- processPendingEngineHealthReset()).
                        pendingEngineHealthReset = lastVehicle
                        -- sengaja TIDAK menyalakan mesin otomatis di sini;
                        -- player yang harus nyalakan sendiri (misal tekan kontak/starter)
                        drawPrompt(string.format("Tangki %s penuh!", fuelTypeLabel(getFuelType(lastVehicle))))
                    else
                        if Config.forceFaceDuringRefuel then
                            faceEntity(p, lastVehicle)
                        end
                        local now2 = ncall("GET_GAME_TIMER") or 0
                        if now2 >= nextTickAt then
                            fuel = setFuelLevel(lastVehicle, fuel + Config.fuelPerTick)
                            nextTickAt = now2 + Config.tickIntervalMs
                        end
                        if Config.drawPromptDuringFueling then
                            drawPrompt(string.format("Mengisi %s... %d%%", fuelTypeLabel(getFuelType(lastVehicle)), math.floor(fuel)))
                        end
                    end
                end
            elseif nozzleStage == "selecting" then
                -- Tahap pilih jenis BBM, SEBELUM nozzle diambil. Dibatalkan kalau
                -- player menjauh / masuk mobil / keluar jangkauan pompa, sama
                -- seperti tahap-tahap lain.
                if dist > Config.maxDistance or inVehicle or not nearPump then
                    nozzleStage      = "none"
                    fuelSelectOptions = nil
                elseif not fuelSelectOptions or #fuelSelectOptions == 0 then
                    -- jaga-jaga: tidak ada jenis BBM yang valid buat kendaraan ini
                    -- (harusnya tidak pernah terjadi selama Config.fuelTypes tidak kosong)
                    drawPrompt("Tidak ada jenis BBM yang cocok untuk kendaraan ini")
                    if ncall("IS_CONTROL_JUST_PRESSED", 0, Config.fuelSelectCancelControl) then
                        nozzleStage      = "none"
                        fuelSelectOptions = nil
                    end
                else
                    if #fuelSelectOptions > 1 then
                        if ncall("IS_CONTROL_JUST_PRESSED", 0, Config.fuelSelectLeftControl) then
                            fuelSelectIndex = fuelSelectIndex - 1
                            if fuelSelectIndex < 1 then fuelSelectIndex = #fuelSelectOptions end
                        elseif ncall("IS_CONTROL_JUST_PRESSED", 0, Config.fuelSelectRightControl) then
                            fuelSelectIndex = fuelSelectIndex + 1
                            if fuelSelectIndex > #fuelSelectOptions then fuelSelectIndex = 1 end
                        end
                    end
                    local current = fuelSelectOptions[fuelSelectIndex]
                    drawFuelSelectUI(fuelSelectOptions, fuelSelectIndex)
                    if ncall("IS_CONTROL_JUST_PRESSED", 0, Config.fuelSelectConfirmControl) then
                        setFuelType(lastVehicle, current.key)
                        fuelSelectOptions = nil
                        requestNozzleModel()
                        nozzleStage = "loading"
                    elseif ncall("IS_CONTROL_JUST_PRESSED", 0, Config.fuelSelectCancelControl) then
                        nozzleStage      = "none"
                        fuelSelectOptions = nil
                    end
                end
            elseif nearPump and dist <= Config.promptRadius then
                if dist <= Config.maxDistance then
                    drawPrompt("Tekan ~INPUT_FRONTEND_RIGHT~ untuk pilih jenis BBM")
                    if ncall("IS_CONTROL_JUST_PRESSED", 0, Config.interactControl) then
                        fuelSelectOptions = getAllowedFuelTypes(lastVehicle)
                        -- default pilihan: lanjutkan pilihan terakhir kendaraan ini kalau
                        -- masih valid buat kendaraan ini, kalau tidak mulai dari opsi pertama
                        fuelSelectIndex = 1
                        local remembered = getFuelType(lastVehicle)
                        if remembered then
                            for i, ft in ipairs(fuelSelectOptions) do
                                if ft.key == remembered then
                                    fuelSelectIndex = i
                                    break
                                end
                            end
                        end
                        nozzleStage = "selecting"
                    end
                end
            end
        else
            if nozzleStage ~= "none" then
                isRefueling = false
                removeNozzle()
            end
        end
        wasInVehicle = inVehicle
    end
    local function onFrame()
        -- pcall di sini penting: kalau ada 1 native yang error (misal karena
        -- entity/handle sudah tidak valid), script tidak mati total, cuma
        -- skip 1 frame dan lanjut lagi di frame berikutnya.
        local ok, err = pcall(tick)
        if not ok then
            notify("~r~[FuelSystem] error: " .. tostring(err))
        end
    end
    local function onShutdown()
        removeNozzle()
        -- Tidak akan ada tick lagi setelah shutdown, jadi tahap-tahap teardown
        -- yang biasanya dipisah antar-frame tidak akan sempat jalan normal.
        -- Beresin langsung di sini saja (tetap dengan cek + pcall demi aman).
        -- TIDAK ADA DELETE_ENTITY di sini juga -- konsisten dengan seluruh
        -- script: nozzle cukup dilepas attach-nya & disembunyikan, tidak
        -- pernah dihapus (lihat catatan panjang di removeNozzle()).
        if pendingTeardown and ncall("DOES_ENTITY_EXIST", pendingTeardown.obj) then
            pcall(ncall, "DETACH_ENTITY", pendingTeardown.obj, true, true)
            pcall(ncall, "SET_ENTITY_VISIBLE", pendingTeardown.obj, false, false)
        end
        pendingTeardown = nil
    end
    -- Dipanggil hub tiap script ini diaktifkan: reset penghitung frame supaya
    -- BBM tidak berkurang "loncat" gara-gara jeda selama script mati.
    local function onActivate()
        lastFrameTime = 0
    end
    return { onFrame = onFrame, onShutdown = onShutdown, onActivate = onActivate }
end
----------------------------------------------------------------------
-- 2) BILYAR 9-BALL  (billiards.lua)
----------------------------------------------------------------------
local function createBilliards()
    --[[
        billiards.lua
        Minigame bilyar 9-ball menggunakan native bindings dari natives.lua (Velora.invoke).
        VISUAL (REVISI): rack sekarang beneran 9 bola bernomor 1-9 tersusun rapi
        dalam pola berlian (diamond) standar 9-ball -- bola 1 di apex, bola 9 di
        tengah rack. Bola & bola cue (putih) pakai model ASLI GTA V
        (prop_poolball_1..9, prop_poolball_cue), bukan placeholder yang tidak ada
        di game. Stik cue juga sekarang objek 3D beneran (prop_pool_cue) yang
        ikut arah bidikan, mundur saat meter power diisi, dan menyodok maju saat
        tembakan dieksekusi -- bukan cuma garis putus-putus lagi.
        VERSI KONTROL CONSOLE / FIRST-PERSON:
        - Dekat meja -> muncul prompt "Tekan E atau panah kanan untuk main bilyar".
        - Tekan E (INPUT_CONTEXT) ATAU panah kanan (INPUT_FRONTEND_RIGHT) dekat meja
          -> mulai rack baru di meja itu, kamera berubah jadi first-person (scripted
          cam di belakang bola cue, menghadap arah bidikan).
        - Selagi main:
            - Panah kiri / panah kanan (INPUT_FRONTEND_LEFT / INPUT_FRONTEND_RIGHT)
              ditahan -> memutar arah bidikan (aim) ke kiri/kanan.
            - Tombol X (INPUT_FRONTEND_ACCEPT, biasanya X di PS / A di Xbox / Enter
              di keyboard) ditekan sekali -> memunculkan meter ayunan (bar power
              yang naik-turun otomatis).
            - Tombol X ditekan LAGI selagi meter tampil -> mengunci power sesuai
              posisi meter saat itu lalu langsung mengayun/memukul bola cue.
            - Tombol Bulat/Circle (INPUT_FRONTEND_CANCEL, biasanya O di PS / B di
              Xbox / Backspace di keyboard) -> kembali / keluar dari minigame.
            - ESC (INPUT_FRONTEND_PAUSE, control 202) tetap jadi fallback keluar.
            - Kalau player jalan terlalu jauh dari meja, game otomatis berhenti.
        CATATAN IMPLEMENTASI:
        - Kamera first-person di sini adalah SCRIPTED CAM (CREATE_CAM +
          POINT_CAM_AT_COORD), bukan toggle kamera FPS bawaan game -- ini supaya
          posisinya bisa kita kontrol penuh mengikuti arah bidikan tiap frame,
          persis seperti kamera bidik di game bilyar pada umumnya.
        - Semua native kamera (CREATE_CAM, SET_CAM_ACTIVE, RENDER_SCRIPT_CAMS,
          POINT_CAM_AT_COORD, DESTROY_CAM, DOES_CAM_EXIST) dipanggil lewat ncall()
          supaya kalau salah satu tidak ada di natives.lua kamu, script tidak
          crash -- cuma kamera tidak akan aktif (tetap fallback ke kamera biasa).
        - state.aimAngle tetap dipakai sebagai sudut LOKAL terhadap meja (sama
          seperti versi lama), jadi drawAimLine() dan fisika tembakan tidak perlu
          diubah -- hanya SUMBER perubahan sudutnya yang sekarang dari input
          panah kiri/kanan, bukan dari yaw kamera bebas.
    --]]
    -- CATATAN PENTING (revisi): kode contoh yang dikasih user pakai native FiveM
    -- APA ADANYA sebagai fungsi global langsung (PlayerPedId(), IsControlJustPressed(),
    -- CreateThread(), dst -- tanpa wrapper/tabel custom sama sekali). Itu bukti kuat
    -- runtime-nya memang FiveM/CFX asli, BUKAN engine custom "Velora" yang dikira
    -- versi awal file ini. Kalau _G.Native (atau require("natives")) ternyata cuma
    -- tabel custom yang TIDAK LENGKAP / beda nama dari native aslinya, semua
    -- pemanggilan N.DISABLE_CONTROL_ACTION dkk bisa diam-diam tidak melakukan
    -- apa-apa (atau melempar error yang ditangkap pcall di onFrame dan cuma
    -- keliatan sebagai HP tetap kebuka tanpa notif error yang jelas).
    --
    -- Supaya PASTI selalu jatuh ke native FiveM asli, N sekarang dibungkus
    -- metatable: kalau _G.Native (kalau ada) tidak punya key yang dicari, otomatis
    -- coba ke _G[key] -- di FiveM asli, native APAPUN (mis. GET_HASH_KEY,
    -- DISABLE_CONTROL_ACTION, PLAYER_PED_ID) sudah otomatis tersedia sebagai
    -- fungsi GLOBAL persis dengan nama itu, tidak perlu require/wrapper apapun.
    local N = HubNative -- proxy native hub (input dipalsukan saat menu hub terbuka)
    Billiards = Billiards or {}
    ----------------------------------------------------------------
    -- SAFE HELPERS
    ----------------------------------------------------------------
    local function ncall(name, ...)
        if N and N[name] then return N[name](...) end
        return nil
    end
    local function notify(msg)
        if Velora and Velora.Print then Velora.Print(msg) end
    end
    local function ped()
        return ncall("PLAYER_PED_ID")
    end
    ----------------------------------------------------------------
    -- KONFIGURASI
    ----------------------------------------------------------------
    local CFG = {
        -- Hanya boleh main bilyar kalau salah satu prop meja ini ada
        -- dalam jangkauan tableSearchRadius dari player.
        -- PENTING: disimpan sebagai STRING biasa, bukan literal hash backtick
        -- (`nama`) -- backtick-string itu fitur compiler khusus CitizenFX/FiveM,
        -- BUKAN Lua standar, dan tidak dipakai sama sekali di fuel_system.lua
        -- (lihat Config.nozzleModel di sana). Kalau Velora bukan runtime CFX,
        -- backtick bikin file ini gagal parse/load total -- itulah kenapa
        -- toggle sama sekali tidak jalan sebelumnya. Hash dihitung manual di
        -- bawah lewat GET_HASH_KEY, sama seperti nozzleModelHash di fuel_system.
        tableModels = {
            "prop_pooltable_02",
            "prop_pooltable_3b",
        },
        -- BARU: daftar meja dengan koordinat & heading PERSIS (gaya
        -- Config.PoolTables di kode contoh yang dikasih user), bukan hasil
        -- tebakan "prop terdekat" via GET_CLOSEST_OBJECT_OF_TYPE. Kalau diisi,
        -- ini yang dipakai duluan -- hasilnya lebih presisi karena kita sudah
        -- tahu PASTI itu meja yang mana & heading aslinya berapa (nggak
        -- tergantung radius pencarian/model prop). Kalau dibiarkan kosong,
        -- script otomatis fallback ke pencarian prop dinamis seperti sebelumnya.
        --
        -- Cara isi: teleport ke depan tiap meja di server kamu, lalu catat
        -- GetEntityCoords(PlayerPedId()) & GetEntityHeading(PlayerPedId()) buat
        -- tiap meja, contoh:
        -- tables = {
        --     { coords = { x = 123.45, y = 678.90, z = 12.34 }, heading = 160.0 },
        --     { coords = { x = -50.10, y = 300.20, z = 15.00 }, heading = 70.0 },
        -- },
        tables = {},
        tableSearchRadius  = 2.0,   -- jarak buat mulai main (meter)
        tablePromptRadius  = 2.5,   -- jarak maksimal notif "Tekan E" masih muncul
        tableCheckInterval = 250,   -- ms, jeda antar pengecekan prop meja (throttled)
        exitDistance       = 4.0,   -- kalau player menjauh lebih dari ini selagi main -> auto stop
        -- TATA LETAK TEKS HUD (DIRAPIKAN) -- semua koordinat teks di layar
        -- dipusatkan di sini biar gampang dituning tanpa nyari-nyari di
        -- tengah kode. "statusY" = baris giliran/menang/kalah di ATAS,
        -- "meterBarY" = posisi bar meter ayunan, "hintY" = baris instruksi
        -- tombol di BAWAH bar (sengaja diberi jarak dari meterBarY biar
        -- tidak numpuk/ketimpa).
        hud = {
            statusX     = 0.5,  statusY = 0.06, statusScale = 0.38, -- baris status (giliran/menang/foul)
            meterBarX   = 0.5,  meterBarY = 0.85, meterBarW = 0.25, meterBarH = 0.02,
            hintX       = 0.5,  hintY   = 0.93, hintScale   = 0.35, -- baris hint kontrol (di bawah bar meter)
        },
        interactControl = 51,  -- INPUT_CONTEXT (tombol E) -- toggle on/off (alternatif dari panah kanan)
        -- Model ASLI bawaan GTA V (base game, sudah pasti ada, tidak perlu asset
        -- tambahan/stream). Sebelumnya CFG.ballModel cuma placeholder "prop_cs_ball"
        -- yang TIDAK ADA di GTA V -- itu kenapa CREATE_OBJECT gagal diam2 lewat
        -- pcall dan bola tidak pernah kelihatan. Nama-nama ini dikonfirmasi lewat
        -- data objek game (angka 1-15 + "cue" utk bola putih):
        --   prop_poolball_1 .. prop_poolball_15, prop_poolball_cue
        ballModelPrefix = "prop_poolball_", -- + nomor (1-15) buat bola bernomor
        ballModelCue    = "prop_poolball_cue", -- bola putih (cue ball)
        ballRadius   = 0.06,
        -- SATU sumber tinggi permukaan meja (di atas tableCoords.z), dipakai buat
        -- SEMUA bola (termasuk bola putih) & garis bidik, supaya gampang di-tuning
        -- satu tempat kalau ternyata bola masih kelihatan kebenam/di bawah dasar
        -- meja. Sebelumnya angka ini ("0.85") ditulis literal terpisah-pisah di
        -- beberapa tempat (spawnBall & updatePhysics) jadi gampang ketinggalan
        -- kalau mau disesuaikan. NAIKKAN nilai ini kalau bola masih kelihatan di
        -- bawah/tenggelam ke dasar meja; TURUNKAN kalau bola melayang di atas
        -- permukaan meja.
        tableSurfaceZ = 0.94,
        -- Stik bilyar (prop asli GTA V, dipakai jg oleh minigame bilyar vanilla).
        cueModel      = "prop_pool_cue",
        cueRestDist   = 0.75, -- jarak ujung stik ke bola cue saat idle (unit lokal meja)
        cueMaxPullBack= 0.55, -- tambahan mundur maksimum saat meter power penuh
        cueThrustDist = 0.20, -- seberapa jauh stik "menyodok" maju melewati titik idle saat mengayun
        cueSwingSpeed = 6.0,  -- kecepatan animasi sodokan (semakin besar = semakin cepat)
        cueHeight     = 0.97, -- tinggi stik relatif tableCoords.z (kira2 sejajar permukaan meja)
        -- Rotasi TAMBAHAN (offset) biar stik REBAH/TIDUR mendatar sejajar meja,
        -- bukan berdiri tegak seperti tongkat. SET_ENTITY_HEADING SAJA (versi
        -- lama) cuma memutar sumbu Z (yaw) -- itu kenapa stik kelihatan berdiri:
        -- rotasi pitch/roll bawaan objek (0,0) dibiarkan apa adanya, dan pivot
        -- prop_pool_cue defaultnya memang tegak (dirancang buat dipegang ped
        -- berdiri di tangan, bukan diletakkan bebas di dunia). cuePitchOffset
        -- di sini merebahkan stik (rotasi sekitar sumbu X lokal); yaw (arah
        -- bidik) tetap dikontrol terpisah lewat state.heading + state.aimAngle.
        -- Kalau di game masih kelihatan berdiri/miring salah, coba ganti jadi
        -- -90.0, atau kalau berdiri tapi ke arah samping, isi cueRollOffset
        -- dengan 90.0/-90.0 sebagai gantinya.
        cuePitchOffset = 85.0,
        cueRollOffset  = 0.0,
        tableW       = 0.8191,   -- setengah lebar area main (X), relatif ke meja yg ditemukan
        tableL       = 1.4089,   -- setengah panjang area main (Y)
        friction     = 2.2,    -- redaman kecepatan per detik
        minSpeed     = 0.02,   -- di bawah ini dianggap berhenti
        maxPower     = 10.0,   -- kecepatan maksimum saat full charge
        restitution  = 1.00,   -- pantulan bola-ke-bola / bola-ke-bantalan
        -- SUARA (REVISI KE-2): Velora ternyata trainer/mod-menu single-player
        -- (bukan resource FiveM beneran) -- TIDAK punya CEF/NUI, jadi
        -- SendNuiMessage+sound.html (revisi sebelumnya) tidak akan pernah
        -- bunyi di sini. Diganti total ke native GTA PLAY_SOUND_FROM_COORD --
        -- ini native game biasa (sama level dengan CREATE_OBJECT dkk yang
        -- sudah dipakai di seluruh file ini lewat N/ncall), jadi PASTI bisa
        -- dipanggil di lingkungan apapun yang bisa manggil native GTA sama
        -- sekali, tanpa butuh browser/resource/manifest apapun.
        --
        -- CATATAN PENTING: native ini TIDAK punya kontrol volume manual (beda
        -- dari NUI/Howler) -- volume & pitch sudah baku di dalam asset suara
        -- GTA itu sendiri, cuma ada "range" (jarak sebelum suara hilang total,
        -- lihat soundRange di bawah). Makanya logat "makin keras tumbukan
        -- makin nyaring" versi NUI dulu DIHAPUS -- diganti jadi cuma ambang
        -- ON/OFF (di bawah minSpeed = senggolan halus = tidak usah bunyi).
        --
        -- PLACEHOLDER (WAJIB DITES & DIGANTI): GTA V tidak punya sound bawaan
        -- "klik bola bilyar" beneran -- 4 nama di bawah cuma sound UI/mini-game
        -- generik yang paling deket, sekadar biar ada notifikasi audio dulu.
        -- Coba pakai tool gratis "GTA V Native Sound Tester" (cari di forum.
        -- cfx.re) buat dengerin & cari nama name/set lain yang lebih pas,
        -- lalu tinggal ganti value-nya di sini -- tidak perlu ubah kode lain.
        soundEnabled = true,
        soundDebug   = false, -- true = tampilkan status suara/bank di layar (buat debug)
        soundDebugMax = 12,
        soundRange   = 20.0, -- jarak (unit dunia) suara masih kedengaran sebelum hilang total
        -- SUARA ASLI BILYAR GTA V: bank script "SCRIPT\\BILLIARD" (billiard.awc).
        -- Nama sound di bawah = wrapper "*_MASTER" dari sounds_dat54.rel (tiap
        -- MASTER memilih acak antar variasi wave-nya: IMPACT_01..05, CUE_01..03,
        -- POCKET_DROP_01..03, BUMPER). audioRef/soundset = 0 karena sound ini
        -- ada langsung di bank script, bukan di soundset UI.
        -- Nama bank yang dicoba berurutan sampai salah satu berhasil dimuat.
        audioBankNames = { "BILLIARD", "SCRIPT/BILLIARD", "SCRIPT\\BILLIARD" },
        sounds = {
            hit     = { name = "BILLIARD_BALL_IMPACT_MASTER", set = 0,
                        fallback = { name = "NAV_LEFT_RIGHT", set = "HUD_FRONTEND_DEFAULT_SOUNDSET" } }, -- bola ke bola
            cushion = { name = "BILLIARD_BUMPER_MASTER",      set = 0,
                        fallback = { name = "Hover", set = "HUD_FRONTEND_DEFAULT_SOUNDSET" } },          -- bola kena bantalan
            cue     = { name = "BILLIARD_BALL_CUE_MASTER",    set = 0,
                        fallback = { name = "WAYPOINT_SET", set = "HUD_FRONTEND_DEFAULT_SOUNDSET" } },   -- stik nyodok bola putih
            pocket  = { name = "BILLIARD_POCKET_DROP_MASTER", set = 0,
                        fallback = { name = "CHECKPOINT_NORMAL", set = "HUD_MINI_GAME_SOUNDSET" } },     -- bola masuk lubang
            -- Tersedia juga di bank (belum dipakai di fisika):
            --   BILLIARD_BALL_BREAK_MASTER (break shot), BILLIARD_BALL_ROLL_MASTER (bola menggelinding)
        },
        -- Ambang kecepatan MINIMUM biar bunyi (di bawah ini = senggolan halus,
        -- sengaja tetap senyap) + cooldown per-kategori (cegah numpuk kalau
        -- banyak tumbukan kejadian sekaligus di 1 frame fisika).
        hitSoundMinSpeed     = 0.35,
        hitSoundCooldown     = 30,
        cushionSoundMinSpeed = 0.25,
        cushionSoundCooldown = 30,
        pocketRadius = 0.12,
        -- Sub-stepping fisika: di kecepatan penuh (maxPower) & delta terburuk
        -- (di-clamp 0.1s di dt()), bola bisa bergerak sampai ~1 unit dalam SATU
        -- frame -- lebih lebar dari setengah meja. Kalau langsung dipindah
        -- sejauh itu lalu baru di-clamp, titik & arah pantulnya jadi tidak akurat
        -- (bisa "lewat" sudut/ujung meja atau lubang tanpa sempat kedeteksi).
        -- Makanya tiap frame dipecah jadi beberapa langkah kecil, masing-masing
        -- jaraknya dibatasi maksimal physicsSubStepDist, supaya titik tabrakan
        -- dgn bantalan/bola lain/lubang jauh lebih presisi.
        physicsSubStepDist = 0.05, -- jarak tempuh maksimum per sub-step (unit lokal meja)
        physicsMaxSubSteps = 16,   -- batas atas jumlah sub-step per frame (jaga performa)
        -- Bidik pakai panah kiri/kanan
        aimTurnRate  = 55.0,   -- derajat per detik selagi panah ditahan
    placeCamTurnRate = 110.0, -- derajat per detik (stik penuh) buat orbit kamera analog kanan selagi freeball/place
        -- FREE BALL / "ball in hand": kalau bola putih masuk lubang, bola TIDAK
        -- hilang permanen -- dia dihidupkan lagi dalam mode "taruh bola", dan
        -- pemain bisa menggesernya bebas di atas meja sebelum lanjut bidik.
        -- Ini kecepatan geser bola (unit lokal meja per detik) selagi mode itu.
        ballPlaceMoveSpeed = 1.1,
        -- Meter ayunan (dipicu tombol X)
        meterCyclesPerSecond = 1.1, -- kecepatan naik-turun bar power (0 -> 1 -> 0 per siklus)
        -- LAWAN AI (BARU): giliran gantian pas ada FOUL (bukan pas meleset
        -- biasa) -- player foul -> AI main, AI foul -> player main lagi.
        -- AI membidik bola bernomor state.currentTarget lewat aimAngle yang
        -- sama & mengunci power lewat meter ayunan yang sama persis dipakai
        -- player (lihat updateAiTurn), jadi visualnya (stik, kamera, meter)
        -- konsisten -- cuma sumber inputnya yang beda (logic, bukan tombol).
        aiThinkDelay   = 1.6,  -- detik jeda "mikir" sebelum AI mulai membidik (dinaikkan dari 0.5 -> AI kelihatan santai, tidak buru-buru mulai bidik)
        aiAimJitterDeg = 1.8,  -- +/- deviasi acak sudut bidik AI (derajat) dari target sempurna (biar AI juga bisa meleset/foul, bukan robot sempurna)
        aiAimTurnRate  = 130.0,-- kecepatan putar visual arah bidik AI (derajat/detik) selagi ancang-ancang (diturunkan dari 420 -> stik kelihatan pelan-pelan muter ke target, bukan snap instan)
        aiLockMin      = 0.7,  -- detik minimum AI nunggu sebelum mengunci meter power (dinaikkan dari 0.15 -> AI mikir lebih lama sebelum menembak)
        aiLockMax      = 1.6,  -- detik maksimum (dinaikkan dari 0.55)
        -- Kamera first-person (scripted cam di belakang bola cue) -- PAKAI INI
        -- KHUSUS selagi giliran PLAYER.
        camHeight    = 1.3,   -- tinggi mata kamera di atas tableCoords.z
        camBackDist  = 0.9,   -- jarak kamera di belakang bola cue (unit lokal meja)
        camAheadDist = 3.0,   -- titik pandang kamera di depan arah bidikan (unit lokal meja)
        -- Kamera KHUSUS giliran AI (BARU, sesuai diminta): sengaja DIBEDAKAN
        -- dari kamera first-person player di atas -- bukan nempel persis di
        -- belakang bola cue, tapi lebih tinggi & lebih mundur (semacam sudut
        -- overview/pengamat), supaya waktu AI yang jalan kelihatan JELAS beda
        -- angle-nya dari waktu player yang jalan, bukan disamain.
        camAiHeight    = 2.2,  -- tinggi mata kamera di atas tableCoords.z selagi giliran AI (lebih tinggi dari camHeight)
        camAiBackDist  = 2.4,  -- jarak kamera di belakang bola cue selagi giliran AI (lebih mundur dari camBackDist)
        camAiAheadDist = 1.0,  -- titik pandang kamera (unit lokal meja) selagi giliran AI -- ngarah ke sekitar bola cue, bukan jauh ke depan garis bidik
        -- RESTART OTOMATIS (BARU, sesuai diminta): begitu ada yang menang (bola
        -- 9 masuk sah), tunggu sebentar (biar notif "MENANG/KALAH" sempat
        -- kebaca), lalu rack baru otomatis dipasang lagi dari awal -- baik
        -- player menang ATAUPUN AI yang menang (kalah), permainan sama2 mulai
        -- dari awal lagi, bukan berhenti total.
        rackRestartDelay = 3500, -- ms jeda sebelum rack baru otomatis dipasang sesudah game selesai
        -- TANDA BOLA TARGET (BARU, sesuai diminta): marker melayang di atas
        -- bola yang WAJIB dimasukkan berikutnya (state.currentTarget), biar
        -- kelihatan jelas bola mana yang harus disodok masuk tiap giliran.
        targetMarkerHeight = 0.35, -- jarak marker di atas permukaan bola (unit dunia/meter)
        targetMarkerScale  = 0.12, -- ukuran marker
        targetMarkerColor  = { r = 255, g = 210, b = 0 }, -- warna marker (kuning emas)
    }
    local CTRL_ATTACK    = 24  -- INPUT_ATTACK (didisable saja biar ga nembak senjata, tidak dipakai lagi utk swing)
    local CTRL_EXIT      = 202 -- INPUT_FRONTEND_PAUSE / ESC (fallback keluar)
    local CTRL_AIM_LEFT  = 174 -- INPUT_FRONTEND_LEFT  (panah kiri)  -> bidik kiri
    local CTRL_AIM_RIGHT = 175 -- INPUT_FRONTEND_RIGHT (panah kanan) -> mulai main (dekat meja) / bidik kanan (selagi main)
    -- BARU (sesuai diminta): sebelumnya panah kanan cuma didisable lewat
    -- CTRL_AIM_RIGHT (175 / INPUT_FRONTEND_RIGHT), tapi tombol yang sama di
    -- game bisa dobel-fungsi jadi INPUT_CONTEXT_SECONDARY (52) -- ini native
    -- yang biasanya dipakai buat aksi "sapa/ngobrol" ke ped/objek terdekat,
    -- makanya ped kadang keceplos "ngomong" pas panah kanan ditekan selagi
    -- main. Didisable bareng CTRL_AIM_RIGHT di semua tempat yang sama (lihat
    -- disableGameplayControlsThisFrame() & prompt dekat meja di bawah).
    -- CATATAN: kalau ternyata "ngomong"-nya masih muncul juga, kemungkinan
    -- itu bukan native GTA biasa tapi hotkey internal trainer Velora sendiri
    -- (di luar jangkauan DISABLE_CONTROL_ACTION script ini) -- coba dicek/
    -- diganti dari menu keybind Velora-nya langsung.
    local CTRL_TALK      = 52  -- INPUT_CONTEXT_SECONDARY
    local CTRL_SWING     = 201 -- INPUT_FRONTEND_ACCEPT (tombol X di PS / A di Xbox / Enter di keyboard)
    local CTRL_BACK      = 200 -- INPUT_FRONTEND_CANCEL (tombol Bulat/Circle di PS / B di Xbox / Backspace di keyboard)
    -- CATATAN PENTING soal blokir HP:
    -- Kontrol 172 itu INPUT_CELLPHONE_UP (navigasi di DALAM HP yang SUDAH
    -- terbuka), BUKAN tombol yang MEMBUKA HP -- jadi men-disable 172 saja tidak
    -- mencegah HP kebuka sama sekali. Tombol yang benar-benar memicu HP terbuka
    -- adalah kontrol 27 (INPUT_PHONE, default Panah Atas / tombol scroll-klik).
    -- Sumber: docs.fivem.net/docs/game-references/controls/
    local CTRL_PHONE     = 27  -- INPUT_PHONE -- ini yg wajib didisable biar HP ga kebuka
    local CTRL_PHONE_NAV = 172 -- INPUT_CELLPHONE_UP -- navigasi di dalam HP, didisable juga buat jaga-jaga
    -- BARU: dipakai KHUSUS selagi mode "taruh bola putih" (free ball / ball in
    -- hand) sesudah bola putih masuk lubang -- panah atas/bawah menggeser bola
    -- maju/mundur di meja (panah kiri/kanan yang sudah ada dipakai ulang buat
    -- geser kiri/kanan). CTRL_PLACE_UP nilainya SAMA dengan CTRL_PHONE_NAV (172)
    -- -- itu bukan bug, kontrol GTA memang dipakai ulang antar konteks (frontend
    -- up vs cellphone up), dan aman di sini karena selalu dibaca lewat versi
    -- "DISABLED" (IS_DISABLED_CONTROL_*) sesudah di-DISABLE_CONTROL_ACTION tiap
    -- frame, persis seperti CTRL_AIM_LEFT/RIGHT dipakai ulang dari kontrol
    -- bawaan lain.
    local CTRL_PLACE_UP   = 172 -- INPUT_FRONTEND_UP   -> geser bola putih MAJU  (menjauh dari kamera/rack)
    local CTRL_PLACE_DOWN = 173 -- INPUT_FRONTEND_DOWN -> geser bola putih MUNDUR (mendekat ke kamera)
    -- BARU: analog kanan (stik kanan controller / mouse-look di keyboard) dipakai
    -- KHUSUS selagi phase == "place" (freeball / ball-in-hand) buat memutar
    -- kamera bebas melihat-lihat sekitar meja -- tumpuan/pivot orbitnya TETAP
    -- di posisi bola cue (sama seperti kamera bidik biasa), karena sumbernya
    -- sama-sama state.aimAngle yang dipakai updateAimCam() memutar posisi
    -- kamera mengelilingi cue.x/cue.y. INPUT_LOOK_LR (control 1) sudah
    -- didisable tiap frame di disableGameplayControlsThisFrame() di bawah,
    -- tapi nilainya tetap bisa dibaca analog lewat GET_DISABLED_CONTROL_NORMAL.
    local CTRL_LOOK_LR = 1 -- INPUT_LOOK_LR (analog kanan / mouse horizontal)
    -- BARU: dipakai KHUSUS buat MATIKAN roda ganti karakter (Michael/Franklin/
    -- Trevor) yang biasanya kepicu kalau tombol/arah bawah DITAHAN -- ini bukan
    -- kontrol yang kita PAKAI buat apapun di minigame ini, cuma di-disable
    -- terus tiap frame selagi main supaya nggak nyelonong ke game.
    local CTRL_CHAR_WHEEL = 19 -- INPUT_CHARACTER_WHEEL
    ----------------------------------------------------------------
    -- STATE
    ----------------------------------------------------------------
    local state = {
        running     = false,
        tableEntity = nil,   -- entity meja YANG SUDAH ADA di dunia (bukan kita spawn)
        tableCoords = { x = 0.0, y = 0.0, z = 0.0 },
        heading     = 0.0,
        balls       = {},   -- { obj=, x=, y=, vx=, vy=, active=, id= }
        ballPool    = {},   -- { [id]=obj } -- DAUR ULANG (BARU): objek bola per id (0=cue,1..9)
                             -- disimpan permanen di sini supaya bisa dipakai ulang lewat
                             -- spawnBall() alih-alih di-DELETE_ENTITY+CREATE_OBJECT ulang
                             -- tiap rack baru / tiap Start()-Stop() (lihat catatan di
                             -- spawnBall, setupRack, dan Billiards.Stop()).
        pockets     = {},   -- { x=, y= } relatif ke tableCoords
        cueBallIdx  = 1,
        aimAngle    = 0.0,
        charging    = false,
        power       = 0.0,
        -- ATURAN URUTAN BOLA 9-BALL (BARU):
        -- currentTarget = nomor bola TERKECIL yang masih di meja / wajib
        -- disentuh & dimasukkan berikutnya (mulai dari 1, naik ke 2,3,...,9).
        -- shotInProgress = true selagi bola-bola masih bergerak sejak stik
        -- disodokkan (executeSwing) sampai semua berhenti lagi.
        -- firstContactId = nomor bola PERTAMA yang disentuh bola putih pada
        -- tembakan berjalan (nil kalau belum ada kontak sama sekali).
        -- shotFoul = true kalau tembakan berjalan ini sudah dipastikan
        -- melanggar aturan urutan (kontak pertama salah / bola salah masuk).
        currentTarget  = 1,
        shotInProgress = false,
        firstContactId = nil,
        shotFoul       = false,
        shotPocketedLegal = false, -- true kalau tembakan berjalan berhasil masukin bola SAH (sesuai urutan) -- dipakai bareng lastShotWasFoul buat mutusin giliran (lihat onShotSettled)
        -- ATURAN BAN/POKET (BARU, sesuai diminta): true kalau SUDAH ADA bola
        -- apapun (cue atau nomor) yang kena bantalan (rail) selama tembakan
        -- berjalan ini -- diset di clampToTable() tiap kali beneran mantul.
        -- true kalau SUDAH ADA bola nomor apapun yang masuk lubang selama
        -- tembakan berjalan ini (legal MAUPUN ilegal, beda dari
        -- shotPocketedLegal yang cuma legal) -- diset di handleObjectBallPocketed().
        -- Dipakai bareng buat aturan resmi 9-ball: sesudah kontak pertama YANG
        -- BENAR, minimal harus ADA bola masuk lubang ATAU ada bola (bola
        -- manapun) yang menyentuh bantalan -- kalau dua-duanya nggak kejadian,
        -- FOUL (lihat noRailFoul di updatePhysics/onShotSettled).
        railContactThisShot     = false,
        anyBallPocketedThisShot = false,
        gameWon        = false,
        -- GILIRAN PLAYER vs AI (BARU):
        -- turn = "player" atau "ai" -- giliran yg lagi jalan sekarang. Aturan
        -- (giliran TERUS jalan di pemain yang sama HANYA kalau tembakan barusan
        -- LEGAL *dan* berhasil masukin bola sesuai urutan -- persis "shoot
        -- again" standar 9-ball/8-ball). Giliran PINDAH ke lawan kalau salah
        -- satu dari dua hal ini terjadi:
        --   1) tembakan barusan FOUL (kontak pertama salah / bola salah masuk /
        --      bola putih tidak menyentuh apapun / scratch), ATAU
        --   2) tembakan barusan LEGAL tapi TIDAK ADA bola yang masuk (meleset).
        -- lastShotWasFoul & shotPocketedLegal sama2 dihitung SEKALI tiap
        -- tembakan selesai (di updatePhysics, SEBELUM shotFoul/shotPocketedLegal
        -- direset buat tembakan berikutnya) -- sebelumnya shotFoul selalu
        -- di-reset ke false tanpa sempat dibaca dulu jadi tidak ada cara buat
        -- tahu tembakan barusan foul/masuk apa nggak.
        turn            = "player",
        lastShotWasFoul = false,
        winner          = nil, -- "player" / "ai", diisi begitu bola 9 masuk sah
        gameWonAt       = nil, -- game-timer (ms) waktu gameWon jadi true -- dipakai buat jeda RESTART OTOMATIS rack baru (lihat CFG.rackRestartDelay & tick())
        -- FREEBALL / BALL-IN-HAND (BARU): true begitu onShotSettled() mendeteksi
        -- giliran pindah gara2 FOUL (bukan cuma meleset legal) -- diproses
        -- sekali di tick() (sesudah updatePhysics, giliran & posisi cue ball
        -- sudah pasti final) buat masukin pemain/AI yang baru dapat giliran ke
        -- phase "place" supaya bisa naruh bola putih di mana saja sebelum
        -- nembak. Kalau ternyata foulnya scratch (cue ball sendiri nonaktif),
        -- flag ini no-op karena enterCuePlacement() (dipanggil terpisah begitu
        -- cue ball nonaktif) sudah otomatis kasih freeball juga.
        pendingFreeBall = false,
        -- Sub-state-machine giliran AI, dipakai HANYA selagi turn == "ai":
        --   "wait"   -> jeda "mikir" (aiThinkDelay) sebelum mulai membidik
        --   "aim"    -> muter state.aimAngle pelan2 ke arah bola target (+jitter)
        --   "meter"  -> meter power jalan (fungsi sama kayak player), lalu
        --               dikunci (executeSwing) di waktu acak
        --   "settle" -> nunggu semua bola berhenti lagi; giliran berikutnya
        --               ditentukan otomatis di updatePhysics seperti biasa
        ai = {
            phase       = "wait",
            timer       = 0.0,
            targetAngle = 0.0,
        },
        -- state machine bidik/ayun: "aim" (bidik) atau "meter" (meter ayunan tampil)
        phase          = "aim",
        meterValue     = 0.0,
        meterStartTime = 0,
        cam           = nil,  -- handle scripted cam first-person
        pedWasHidden  = false,
        cueObj        = nil,  -- entity object stik bilyar (visual, prop_pool_cue)
        swingAnimT    = nil,  -- 0..1 selagi animasi "menyodok" berjalan, nil kalau idle
        lastTime    = 0,
        -- deteksi meja terdekat, throttled (mirip isNearAllowedPumpThrottled di fuel_system)
        nearTable        = false,
        nearTableObj     = nil,
        nearTableIsConfig = false, -- true kalau nearTableObj berasal dari CFG.tables (bukan entity prop)
        nextTableCheckAt = 0,
    }
    ----------------------------------------------------------------
    -- UTIL
    ----------------------------------------------------------------
    local function now()
        return ncall("GET_GAME_TIMER") or 0
    end
    local function dt()
        local t = now()
        local d = (t - state.lastTime) / 1000.0
        state.lastTime = t
        if d > 0.1 then d = 0.1 end -- clamp biar ga lompat kalau ada lag/frame drop
        return d
    end
    -- atan2 manual (BUKAN math.atan(y,x) 2-argumen) supaya tetap jalan di Lua
    -- 5.1 (yang cuma punya math.atan(x) 1-argumen) maupun Lua 5.3/5.4 -- dipakai
    -- AI buat menghitung sudut bidik ke arah bola target (lihat updateAiTurn).
    local function atan2(y, x)
        if x > 0 then
            return math.atan(y / x)
        elseif x < 0 and y >= 0 then
            return math.atan(y / x) + math.pi
        elseif x < 0 and y < 0 then
            return math.atan(y / x) - math.pi
        elseif x == 0 and y > 0 then
            return math.pi / 2
        elseif x == 0 and y < 0 then
            return -math.pi / 2
        end
        return 0
    end
    local function localToWorld(lx, ly)
        -- CATATAN: pakai math.sin/math.cos bawaan Lua (butuh RADIAN), bukan native
        -- SIN/COS/SQRT -- fuel_system.lua juga tidak pernah pakai native semacam itu
        -- (dia pakai VDIST utk jarak, math.floor/math.random utk sisanya). Kalau
        -- natives.lua kamu tidak punya SQRT/SIN/COS, versi lama langsung error
        -- "attempt to call a nil value" begitu game mulai.
        local rad = math.rad(state.heading)
        local cos_h = math.cos(rad)
        local sin_h = math.sin(rad)
        local wx = state.tableCoords.x + (lx * cos_h - ly * sin_h)
        local wy = state.tableCoords.y + (lx * sin_h + ly * cos_h)
        return wx, wy
    end
    -- LAYOUT TEKS DI LAYAR (DIRAPIKAN):
    -- Sebelumnya SEMUA teks (status giliran/menang, hint kontrol "Tekan X",
    -- prompt freeball, dst) numpuk di satu titik yang sama (0.5, 0.90) --
    -- parahnya pas phase == "meter", drawSwingMeter() gambar hint "Tekan X
    -- untuk mengayun!" TEPAT di titik yang sama dengan status giliran, jadi
    -- dua baris teks itu tabrakan/ketimpa satu sama lain di layar.
    --
    -- Sekarang dipisah jadi 2 slot tetap yang tidak akan pernah tabrakan:
    --   drawStatusText() -> baris ATAS (giliran/menang/kalah/foul-ish info)
    --   drawHintText()   -> baris BAWAH (instruksi tombol/kontrol)
    -- Bar meter ayunan digambar di Y = CFG.hud.meterBarY, dan baris hint
    -- kontrol sengaja ditaruh DI BAWAH bar itu (bukan numpuk di atasnya)
    -- supaya ada jarak yang jelas antara bar dan teksnya.
    local function drawTextAt(msg, x, y, scale, r, g, b, a)
        if JISUNG_ICONS and JISUNG_ICONS.line(tostring(msg), x, y, scale, r, g, b, a, 0, "center") then return end
        if N.BEGIN_TEXT_COMMAND_DISPLAY_TEXT and N.END_TEXT_COMMAND_DISPLAY_TEXT then
            ncall("SET_TEXT_SCALE", scale, scale)
            ncall("SET_TEXT_COLOUR", r, g, b, a)
            ncall("SET_TEXT_OUTLINE")
            ncall("SET_TEXT_CENTRE", true)
            ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
            ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", msg)
            ncall("END_TEXT_COMMAND_DISPLAY_TEXT", x, y)
        else
            notify(msg)
        end
    end
    -- Baris status (giliran / menang-kalah / foul) -- selalu di ATAS layar,
    -- terpisah dari bar meter & hint kontrol supaya tidak pernah ketimpa.
    local function drawStatusText(msg)
        drawTextAt(msg, CFG.hud.statusX, CFG.hud.statusY, CFG.hud.statusScale, 255, 255, 255, 225)
    end
    -- Baris hint kontrol (instruksi tombol) -- selalu di BAWAH layar, di
    -- bawah posisi bar meter ayunan supaya tidak numpuk sama bar-nya.
    local function drawHintText(msg)
        drawTextAt(msg, CFG.hud.hintX, CFG.hud.hintY, CFG.hud.hintScale, 255, 255, 255, 215)
    end
    -- Nama lama dipertahankan (dipanggil dari banyak tempat di file ini)
    -- supaya tidak perlu ganti setiap satu pemanggil satu-satu -- diarahkan
    -- ke slot hint (baris bawah), sesuai perannya selama ini.
    local function drawPrompt(msg)
        drawHintText(msg)
    end
    ----------------------------------------------------------------
    -- HASH MODEL (dihitung sekali & di-cache, sama seperti fuel_system.lua)
    ----------------------------------------------------------------
    local tableModelHashes = nil
    local ballModelHashes  = {} -- keyed by nama model ("cue", "1".."15") -> hash, di-cache
    local cueStickHash     = nil
    local function getTableModelHashes()
        if tableModelHashes == nil then
            tableModelHashes = {}
            for _, name in ipairs(CFG.tableModels) do
                tableModelHashes[#tableModelHashes + 1] = ncall("GET_HASH_KEY", name)
            end
        end
        return tableModelHashes
    end
    -- id == 0 -> bola putih (prop_poolball_cue), id 1..15 -> bola bernomor
    -- (prop_poolball_<id>). Di-cache per nama model biar GET_HASH_KEY tidak
    -- dipanggil ulang tiap kali rack disusun.
    local function getBallModelName(id)
        if id == 0 then
            return CFG.ballModelCue
        end
        return CFG.ballModelPrefix .. tostring(id)
    end
    local function getBallModelHash(id)
        local name = getBallModelName(id)
        if not ballModelHashes[name] then
            ballModelHashes[name] = ncall("GET_HASH_KEY", name)
        end
        return ballModelHashes[name]
    end
    local function getCueStickHash()
        if not cueStickHash then
            cueStickHash = ncall("GET_HASH_KEY", CFG.cueModel)
        end
        return cueStickHash
    end
    ----------------------------------------------------------------
    -- DETEKSI PROP MEJA (throttled, cuma prop meja asli yang boleh)
    ----------------------------------------------------------------
    local function findNearbyTable(px, py, pz)
        for _, hash in ipairs(getTableModelHashes()) do
            local obj = ncall("GET_CLOSEST_OBJECT_OF_TYPE", px, py, pz, CFG.tableSearchRadius, hash, false, false, false)
            if obj and obj ~= 0 and ncall("DOES_ENTITY_EXIST", obj) then
                return obj
            end
        end
        return nil
    end
    -- BARU: cari meja dari CFG.tables (koordinat presisi), dipakai DULUAN kalau
    -- daftarnya diisi -- lihat catatan panjang di CFG.tables di atas.
    local function findConfiguredTable(px, py, pz)
        for _, tableData in ipairs(CFG.tables) do
            local dx = px - tableData.coords.x
            local dy = py - tableData.coords.y
            local dz = pz - tableData.coords.z
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            if dist < CFG.tableSearchRadius then
                return tableData
            end
        end
        return nil
    end
    local function updateNearTable()
        local t = now()
        if t < state.nextTableCheckAt then return end
        state.nextTableCheckAt = t + CFG.tableCheckInterval
        local p = ped()
        local px, py, pz = ncall("GET_ENTITY_COORDS", p, true)
        if px == nil then
            state.nearTable, state.nearTableObj, state.nearTableIsConfig = false, nil, false
            return
        end
        if #CFG.tables > 0 then
            -- Pakai daftar meja presisi kalau sudah diisi -- tidak perlu lagi
            -- nebak-nebak prop terdekat.
            local tableData = findConfiguredTable(px, py, pz)
            state.nearTable = tableData ~= nil
            state.nearTableObj = tableData
            state.nearTableIsConfig = true
            return
        end
        local obj = findNearbyTable(px, py, pz)
        state.nearTable = obj ~= nil
        state.nearTableObj = obj
        state.nearTableIsConfig = false
    end
    ----------------------------------------------------------------
    -- SETUP BOLA DI ATAS MEJA YANG DITEMUKAN
    ----------------------------------------------------------------
    local function spawnBall(id, lx, ly)
        local wx, wy = localToWorld(lx, ly)
        local wz = state.tableCoords.z + CFG.tableSurfaceZ -- tinggi permukaan meja (lihat CFG.tableSurfaceZ)
        -- DAUR ULANG (BARU): sebelumnya tiap rack baru / tiap Start() lagi
        -- SELALU CREATE_OBJECT dari nol, dan tempat lain (setupRack/Stop) SELALU
        -- DELETE_ENTITY sebelumnya -- pola delete+create beruntun kayak gini yang
        -- diduga jadi penyebab crash pas keluar/rack baru (native delete/create
        -- objek terlalu sering dalam waktu singkat bikin entity pool tidak
        -- stabil). Sekarang objek bola disimpan PERMANEN per id (0=cue,
        -- 1..9=nomor) di state.ballPool -- kalau objeknya sudah pernah dibuat &
        -- masih valid, cukup DIPINDAH POSISINYA & DIMUNCULKAN lagi (recycle),
        -- BUKAN dibikin ulang. Objek baru cuma dibuat sekali seumur hidup script
        -- per id bola.
        local obj = state.ballPool[id]
        if obj and N.DOES_ENTITY_EXIST(obj) then
            N.SET_ENTITY_COORDS(obj, wx, wy, wz, false, false, false, false)
            N.SET_ENTITY_VISIBLE(obj, true, false)
            N.SET_ENTITY_COLLISION(obj, false, false)
            N.FREEZE_ENTITY_POSITION(obj, true)
        else
            local hash = getBallModelHash(id)
            N.REQUEST_MODEL(hash)
            local tries = 0
            while not N.HAS_MODEL_LOADED(hash) and tries < 200 do
                N.WAIT(10)
                tries = tries + 1
            end
            obj = N.CREATE_OBJECT(hash, wx, wy, wz, true, true, false)
            N.SET_ENTITY_COLLISION(obj, false, false) -- collision kita handle manual
            N.FREEZE_ENTITY_POSITION(obj, true)
            N.SET_ENTITY_INVINCIBLE(obj, true)
            N.SET_MODEL_AS_NO_LONGER_NEEDED(hash)
            state.ballPool[id] = obj
        end
        table.insert(state.balls, {
            id = id,
            obj = obj,
            x = lx, y = ly,
            vx = 0.0, vy = 0.0,
            active = true,
        })
    end
    -- Rack 9-ball ASLI: bentuknya BERLIAN (diamond), bukan segitiga -- pola baris
    -- 1-2-3-2-1 (total 9 bola). Bola 1 WAJIB di apex (ujung depan, paling dekat
    -- bola cue), bola 9 WAJIB di TENGAH-TENGAH rack (posisi tengah baris ke-3,
    -- yaitu baris paling lebar), sisanya (2,3,4,5,6,7,8) boleh diacak posisinya
    -- di sisa slot -- ini persis aturan rack 9-ball resmi.
    --
    -- FIX (BARU): sebelumnya bola 1 ditaruh di row==0, tapi row==0 itu
    -- rowY = startY (paling BESAR / paling positif), sedangkan bola cue ada di
    -- y = -1.4 (sisi negatif). Artinya row==0 justru baris yang PALING JAUH
    -- dari bola cue -- kebalikan dari komentar "apex paling dekat bola cue" di
    -- atas. Baris yang BENERAN paling dekat bola cue adalah baris TERAKHIR
    -- (row == #rowCounts-1), karena rowY makin kecil / makin mendekati -1.4
    -- tiap row bertambah. Makanya sekarang bola 1 dipindah ke row terakhir itu,
    -- supaya beneran jadi ujung rack yang "paling depan" (paling dekat/duluan
    -- kena todongan bola cue), sesuai aturan resmi 9-ball.
    local function setupRack()
        -- DAUR ULANG (BARU): setupRack() dipanggil ULANG tiap rack baru (baik
        -- pas Start() lewat attachToExistingTable, MAUPUN otomatis tiap kali
        -- ada yang menang -- lihat RESTART OTOMATIS di tick()), jadi bisa
        -- dipanggil PULUHAN kali dalam satu sesi main. Sebelumnya di sini semua
        -- entity bola rack lama di-DELETE_ENTITY dulu lalu spawnBall() bikin
        -- CREATE_OBJECT baru lagi -- pola delete+create beruntun seperti itu
        -- yang diduga bikin game crash (entity handle jadi tidak stabil kalau
        -- dipanggil terlalu sering/cepat). Sekarang objeknya CUKUP
        -- disembunyikan (SET_ENTITY_VISIBLE false) di sini -- spawnBall() di
        -- bawah akan menemukan objek yang SAMA lewat state.ballPool (per id)
        -- dan memindah + memunculkannya lagi, bukan bikin objek baru.
        for _, ball in ipairs(state.balls) do
            if N.DOES_ENTITY_EXIST(ball.obj) then
                N.SET_ENTITY_VISIBLE(ball.obj, false, false)
                N.SET_ENTITY_COLLISION(ball.obj, false, false)
            end
        end
        state.balls = {}
        -- Rack baru -> reset aturan urutan 9-ball dari awal (bola 1 lagi yang
        -- wajib disentuh/masuk duluan), plus giliran selalu balik ke player
        -- (player yang break tiap rack baru).
        state.currentTarget  = 1
        state.shotInProgress = false
        state.firstContactId = nil
        state.shotFoul        = false
        state.shotPocketedLegal = false
        state.railContactThisShot     = false
        state.anyBallPocketedThisShot = false
        state.lastShotWasFoul = false
        state.gameWon        = false
        state.turn            = "player"
        state.winner          = nil
        state.gameWonAt        = nil
        state.pendingFreeBall = false
        state.ai.phase        = "wait"
        state.ai.timer        = 0.0
        -- bola cue (putih) di ujung "bawah"
        spawnBall(0, 0.0, -0.7)
        local rowCounts = { 1, 2, 3, 2, 1 } -- diamond: baris ke-3 (index 2) = tengah rack
        -- RAPAT (BARU): sebelumnya 2.05 (renggang) -- diturunkan ke 2.015, cuma
        -- SEDIKIT di atas 2.0 (diameter bola persis/nempel), supaya bola
        -- kelihatan rapat tanpa benar2 saling tembus/overlap sempurna (yang bisa
        -- bikin fisika tabrakan "ballsCollide" nge-jitter pas rack baru
        -- dipasang). Baris (rowY di bawah) juga diganti dari spacing*0.9 ke
        -- spacing*ROW_PACK -- sqrt(3)/2 adalah jarak antar-baris yang BENAR
        -- utk rack segitiga/berlian rapat (dulu 0.9 sedikit lebih renggang dari
        -- seharusnya, jadi rack juga kelihatan sedikit "kotak" bukan berlian
        -- rapat asli).
        local spacing   = CFG.ballRadius * 1.5
        local ROW_PACK  = 0.866 -- sqrt(3)/2
        local startY    = 1.0
        local apexRow   = #rowCounts - 1 -- baris paling dekat bola cue (lihat catatan FIX di atas)
        -- Acak urutan nomor 2..8 buat mengisi slot selain apex(1) & tengah(9)
        -- (Fisher-Yates shuffle).
        local remaining = { 2, 3, 4, 5, 6, 7, 8 }
        for i = #remaining, 2, -1 do
            local j = math.random(1, i)
            remaining[i], remaining[j] = remaining[j], remaining[i]
        end
        local remIdx = 1
        for row = 0, #rowCounts - 1 do
            local count = rowCounts[row + 1]
            local rowY = startY - row * spacing * ROW_PACK
            for i = 0, count - 1 do
                local rowX = (i - (count - 1) / 2.0) * spacing
                local ballId
                if row == apexRow then
                    ballId = 1 -- apex, baris paling depan/paling dekat bola cue
                elseif row == 2 and i == 1 then
                    ballId = 9 -- tengah-tengah rack (baris tengah, slot tengah)
                else
                    ballId = remaining[remIdx]
                    remIdx = remIdx + 1
                end
                spawnBall(ballId, rowX, rowY)
            end
        end
    end
    ----------------------------------------------------------------
    -- VISUAL STIK CUE (prop_pool_cue) -- sebelumnya cuma DRAW_LINE, sekarang
    -- ada objek 3D beneran yang mengikuti arah bidikan & mundur/menyodok
    -- sesuai meter power.
    ----------------------------------------------------------------
    local function spawnCueStick()
        if state.cueObj and N.DOES_ENTITY_EXIST(state.cueObj) then return end
        local hash = getCueStickHash()
        N.REQUEST_MODEL(hash)
        local tries = 0
        while not N.HAS_MODEL_LOADED(hash) and tries < 200 do
            N.WAIT(10)
            tries = tries + 1
        end
        local obj = N.CREATE_OBJECT(hash, state.tableCoords.x, state.tableCoords.y, state.tableCoords.z, true, true, false)
        N.SET_ENTITY_COLLISION(obj, false, false)
        N.SET_ENTITY_INVINCIBLE(obj, true)
        N.SET_MODEL_AS_NO_LONGER_NEEDED(hash)
        state.cueObj = obj
    end
    local function destroyCueStick()
        -- DAUR ULANG (BARU): sama seperti bola -- stik TIDAK di-DELETE_ENTITY
        -- lagi di sini, cukup disembunyikan. state.cueObj SENGAJA tidak di-nil-
        -- kan supaya spawnCueStick() lain kali (lihat pengecekan
        -- "if state.cueObj and DOES_ENTITY_EXIST(...) then return end" di sana)
        -- otomatis memakai ulang objek yang sama, bukan CREATE_OBJECT baru.
        if state.cueObj and N.DOES_ENTITY_EXIST(state.cueObj) then
            N.SET_ENTITY_VISIBLE(state.cueObj, false, false)
            N.SET_ENTITY_COLLISION(state.cueObj, false, false)
        end
        state.swingAnimT = nil
    end
    local function setupPockets()
        -- 6 lubang: 4 sudut + 2 tengah sisi panjang
        state.pockets = {
            { x = -CFG.tableW, y = -CFG.tableL },
            { x =  CFG.tableW, y = -CFG.tableL },
            { x = -CFG.tableW, y =  CFG.tableL },
            { x =  CFG.tableW, y =  CFG.tableL },
            { x = -CFG.tableW, y = 0.0 },
            { x =  CFG.tableW, y = 0.0 },
        }
    end
    -- Dipanggil saat toggle ON. "target" bisa berupa:
    --   1) entity prop meja yang sudah ada di dunia (jalur lama, dari
    --      findNearbyTable/GET_CLOSEST_OBJECT_OF_TYPE), ATAU
    --   2) satu entri dari CFG.tables ({coords=, heading=}), kalau
    --      state.nearTableIsConfig true -- ini yang lebih presisi (lihat
    --      catatan di CFG.tables).
    local function attachToExistingTable(target)
        if state.nearTableIsConfig then
            state.tableEntity = nil
            state.tableCoords = { x = target.coords.x, y = target.coords.y, z = target.coords.z }
            state.heading = target.heading or 0.0
        else
            state.tableEntity = target
            local x, y, z = ncall("GET_ENTITY_COORDS", target, true)
            state.tableCoords = { x = x, y = y, z = z }
            state.heading = ncall("GET_ENTITY_HEADING", target) or 0.0
        end
        setupPockets()
        setupRack()
        spawnCueStick()
    end
    ----------------------------------------------------------------
    -- SUARA (REVISI KE-2): native GTA PLAY_SOUND_FROM_COORD -- lihat catatan
    -- panjang di CFG.sounds soal kenapa NUI/Howler dibuang & nama sound di
    -- CFG.sounds masih placeholder yang wajib kamu tes/ganti.
    ----------------------------------------------------------------
    -- Waktu terakhir tiap KATEGORI suara diputar (cooldown per-kategori,
    -- BUKAN 1 cooldown global) -- supaya misalnya cushion_hit tidak ikut
    -- ke-tahan cuma gara2 ada hit yang baru saja bunyi duluan.
    local lastHitSoundAt     = 0
    local lastCushionSoundAt = 0
    -- Pemutar inti -- panggil native PLAY_SOUND_FROM_COORD dengan salah satu
    -- entri di CFG.sounds (category = "hit"/"cushion"/"cue"/"pocket").
    -- Dibungkus pcall supaya kalau nama sound/set-nya ternyata salah/tidak
    -- ada (native GTA biasanya diam saja kalau nama salah, tapi jaga-jaga),
    -- minigame tetap jalan normal alih-alih error/crash.
    -- Bank audio bilyar: REQUEST_SCRIPT_AUDIO_BANK itu async (return true kalau
    -- sudah siap), jadi dipanggil lagi tiap ada event sampai berhasil. Selama
    -- belum siap, dipakai suara cadangan (fallback) di CFG.sounds.
    local bankLoaded = false
    -- DIAGNOSTIK SUARA: Velora.Print cuma nulis ke log (tidak tampil di layar),
    -- jadi status suara ditampilkan lewat native.notify (layar PS4) kalau ada.
    -- Dibatasi sndDbgMax pesan supaya layar tidak penuh. Matikan: soundDebug=false.
    local sndDbgCount = 0
    local function sndDbg(msg)
        if not CFG.soundDebug or sndDbgCount >= (CFG.soundDebugMax or 12) then return end
        sndDbgCount = sndDbgCount + 1
        if native and native.notify then pcall(native.notify, "[SND] " .. msg)
        else notify("[SND] " .. msg) end
    end
    local bankTries = 0
    local function ensureBank()
        if bankLoaded then return true end
        bankTries = bankTries + 1
        for i, nm in ipairs(CFG.audioBankNames or {}) do
            local ok, res = pcall(function() return N.REQUEST_SCRIPT_AUDIO_BANK(nm, false, -1) end)
            if ok and not res then
                -- jalur cadangan: sebagian bank "SCRIPT\\..." bisa lewat jalur ambient
                local ok2, res2 = pcall(function() return N.REQUEST_AMBIENT_AUDIO_BANK(nm, false, -1) end)
                if ok2 and res2 then ok, res = true, true end
            end
            if not ok then
                sndDbg("REQUEST bank '" .. nm .. "' ERROR: " .. tostring(res))
            elseif res then
                bankLoaded = true
                sndDbg("bank OK: " .. nm .. " (percobaan " .. bankTries .. ")")
                return true
            end
        end
        if bankTries == 1 or bankTries == 120 then
            sndDbg("bank belum siap (percobaan " .. bankTries .. ")")
        end
        return false
    end
    local function releaseBank()
        bankTries = 0
        if not bankLoaded then return end
        bankLoaded = false
        pcall(function() N.RELEASE_SCRIPT_AUDIO_BANK() end)
    end
    local function playNativeSound(category, wx, wy, wz)
        if not CFG.soundEnabled then return end
        local s = CFG.sounds[category]
        if not s then return end
        local confirmed = ensureBank()
        -- Sound asli SELALU dicoba (kalau bank sebenarnya sudah resident walau
        -- return REQUEST belum true, tetap bunyi). Suara cadangan UI hanya
        -- ditambah kalau bank belum terkonfirmasi.
        local ok, err = pcall(function()
            N.PLAY_SOUND_FROM_COORD(-1, s.name, wx, wy, wz, s.set or 0, false, math.floor(CFG.soundRange), false)
        end)
        if not ok then sndDbg(category .. " PLAY ERROR: " .. tostring(err)) end
        if not confirmed and s.fallback then
            pcall(function()
                N.PLAY_SOUND_FROM_COORD(-1, s.fallback.name, wx, wy, wz, s.fallback.set or 0, false, math.floor(CFG.soundRange), false)
            end)
        end
        sndDbg(category .. " -> " .. s.name .. (confirmed and "" or " (bank belum terkonfirmasi)"))
    end
    -- Dipanggil dari ballsCollide() tiap ada tumbukan bola-ke-bola. impactSpeed
    -- = kecepatan relatif sepanjang garis normal tumbukan -- dipakai CUMA buat
    -- ambang ON/OFF (native ini tidak punya kontrol volume manual, lihat
    -- catatan di CFG.sounds), bukan buat scaling volume lagi seperti versi NUI.
    local function onBallHitSound(impactSpeed, wx, wy)
        if impactSpeed < CFG.hitSoundMinSpeed then return end
        local t = now()
        if t - lastHitSoundAt < CFG.hitSoundCooldown then return end
        lastHitSoundAt = t
        local wz = state.tableCoords.z + CFG.tableSurfaceZ
        playNativeSound("hit", wx, wy, wz)
    end
    -- Dipanggil dari clampToTable() tiap bola mantul kena bantalan/pinggir meja.
    local function onCushionHitSound(impactSpeed, lx, ly)
        if impactSpeed < CFG.cushionSoundMinSpeed then return end
        local t = now()
        if t - lastCushionSoundAt < CFG.cushionSoundCooldown then return end
        lastCushionSoundAt = t
        local wx, wy = localToWorld(lx, ly)
        local wz = state.tableCoords.z + CFG.tableSurfaceZ
        playNativeSound("cushion", wx, wy, wz)
    end
    -- Dipanggil dari executeSwing() pas stik menyodok bola cue. meterValue
    -- (0..1) DIBIARKAN sebagai parameter (dipakai pemanggil buat kirim seberapa
    -- keras pukulannya) walau saat ini tidak dipakai buat scaling volume --
    -- native ini tidak punya kontrol volume, tapi parameternya dipertahankan
    -- kalau nanti kamu ganti ke sound API lain yang PUNYA kontrol volume.
    local function onCueHitSound(meterValue, lx, ly)
        local wx, wy = localToWorld(lx, ly)
        local wz = state.tableCoords.z + CFG.tableSurfaceZ
        playNativeSound("cue", wx, wy, wz)
    end
    -- Dipanggil dari checkPockets() pas sebuah bola terdeteksi masuk lubang
    -- (SEBELUM bola-nya disembunyikan/dinonaktifkan, lx/ly masih posisi
    -- terakhirnya yang valid).
    local function onPocketSound(lx, ly)
        local wx, wy = localToWorld(lx, ly)
        local wz = state.tableCoords.z + CFG.tableSurfaceZ
        playNativeSound("pocket", wx, wy, wz)
    end
    ----------------------------------------------------------------
    -- FISIKA BOLA (2D lokal terhadap meja) -- tidak berubah dari versi lama
    ----------------------------------------------------------------
    local function ballsCollide(a, b)
    -- BARU (sesuai diminta): waktu freeball/ball-in-hand (state.phase ==
    -- "place"), bola putih lagi digeser-geser manual sama player buat
    -- nyari posisi -- kalau kebetulan lewat/numpuk bola lain di tengah
    -- proses geser itu BUKAN tabrakan sungguhan, jadi jangan didorong/
    -- dipantulkan. Bola putih dibikin "nembus" (tidak ada collision
    -- response sama sekali) selama placement, supaya bola lain TIDAK ikut
    -- kegeser. Validasi "tidak boleh numpuk" tetap ada lewat
    -- isCuePlacementValid() sebelum konfirmasi -- ini cuma soal jangan
    -- mendorong bola lain SELAGI menggeser.
        if state.phase == "place" and (a.id == 0 or b.id == 0) then return end
        local dx = b.x - a.x
        local dy = b.y - a.y
        local dist2 = dx * dx + dy * dy
        local minDist = CFG.ballRadius * 2
        if dist2 <= 0.000001 or dist2 > minDist * minDist then return end
        -- ATURAN URUTAN 9-BALL: kontak PERTAMA bola putih pada tembakan yang
        -- sedang berjalan wajib ke bola bernomor state.currentTarget (bola
        -- terkecil yang masih di meja). Dicatat sekali per tembakan saja
        -- (firstContactId masih nil) -- kalau bola yang tersentuh duluan
        -- ternyata bukan target, seluruh tembakan ini langsung ditandai foul
        -- (shotFoul) walaupun nanti ada bola lain yang masuk lubang.
        if state.running and state.shotInProgress and state.firstContactId == nil then
            local otherId = nil
            if a.id == 0 and b.id ~= 0 then
                otherId = b.id
            elseif b.id == 0 and a.id ~= 0 then
                otherId = a.id
            end
            if otherId ~= nil then
                state.firstContactId = otherId
                if otherId ~= state.currentTarget then
                    state.shotFoul = true
                    notify(("~r~[Billiards] FOUL! Sentuhan pertama harus bola nomor %d (yang tersentuh: bola %d)."):format(state.currentTarget, otherId))
                end
            end
        end
        local dist = math.sqrt(dist2)
        local nx, ny = dx / dist, dy / dist
        local overlap = (minDist - dist) * 0.5
        a.x = a.x - nx * overlap
        a.y = a.y - ny * overlap
        b.x = b.x + nx * overlap
        b.y = b.y + ny * overlap
        local avn = a.vx * nx + a.vy * ny
        local bvn = b.vx * nx + b.vy * ny
        local diff = (bvn - avn) * CFG.restitution
        -- SUARA TUMBUKAN (BARU): dipicu di sini karena avn/bvn = kecepatan
        -- relatif SEBELUM restitution di-apply -- ukuran paling murni buat
        -- "seberapa keras tumbukannya", tidak ikut kena skala CFG.restitution.
        -- Titik suara dipasang di TENGAH-TENGAH kedua bola (rata-rata posisi
        -- lokal SEBELUM overlap-push di atas, cukup dekat buat titik tumbukan).
        do
            local midLx = (a.x + b.x) * 0.5
            local midLy = (a.y + b.y) * 0.5
            local midWx, midWy = localToWorld(midLx, midLy)
            onBallHitSound(math.abs(bvn - avn), midWx, midWy)
        end
        a.vx = a.vx + diff * nx
        a.vy = a.vy + diff * ny
        b.vx = b.vx - diff * nx
        b.vy = b.vy - diff * ny
    end
    -- Posisi apex rack (slot bola 1 pas rack baru dipasang -- "lokasi rack
    -- pertama") -- dihitung pakai rumus geometri PERSIS yang sama dengan
    -- setupRack() di bawah (rowCounts/spacing/startY/apexRow), supaya kalau
    -- CFG.ballRadius dkk diubah, lokasinya tetap konsisten otomatis tanpa perlu
    -- disinkronkan manual di dua tempat. Dipakai KHUSUS buat nge-spot ulang
    -- bola 9 kalau masuk duluan/di luar urutan (BARU, sesuai diminta -- lihat
    -- handleObjectBallPocketed).
    local function getRackHeadPos()
        local rowCounts = { 1, 2, 3, 2, 1 }
        -- RAPAT (BARU): samakan dengan setupRack() -- spacing 2.015 (bukan
        -- 2.05) & jarak antar-baris pakai sqrt(3)/2, supaya posisi "kepala
        -- rack" yang dihitung di sini (dipakai buat respot bola 9 dkk) tetap
        -- konsisten sama rack yang beneran dipasang di setupRack().
        local spacing   = CFG.ballRadius * 1.5
        local ROW_PACK  = 0.866 -- sqrt(3)/2
        local startY    = 1.0
        local apexRow   = #rowCounts - 1
        return 0.0, startY - apexRow * spacing * ROW_PACK
    end
    -- Taruh bola kembali ke meja di posisi lokal (lx, ly) yang dikasih (default
    -- ke area terbuka jauh dari lubang kalau tidak dikasih). Kalau kebetulan
    -- menumpuk bola lain, fisika tabrakan (ballsCollide) yang jalan tiap step
    -- otomatis mendorongnya berpisah di frame-frame berikutnya.
    local function respotBall(ball, lx, ly)
        ball.x, ball.y = lx or 0.0, ly or 0.6
        ball.vx, ball.vy = 0.0, 0.0
        ball.active = true
        if N.DOES_ENTITY_EXIST(ball.obj) then
            N.SET_ENTITY_VISIBLE(ball.obj, true, false)
            N.SET_ENTITY_COLLISION(ball.obj, false, false)
        end
        local wx, wy = localToWorld(ball.x, ball.y)
        local wz = state.tableCoords.z + CFG.tableSurfaceZ
        N.SET_ENTITY_COORDS(ball.obj, wx, wy, wz, false, false, false, false)
    end
    -- ATURAN URUTAN 9-BALL: hanya bola == state.currentTarget yang boleh masuk
    -- lubang (dan cuma kalau tembakan ini belum ke-flag foul dari kontak
    -- pertama yang salah -- lihat ballsCollide). Kalau bola yang benar (sesuai
    -- urutan) masuk, giliran maju ke nomor berikutnya -- dan kalau itu bola 9,
    -- berarti menang.
    --
    -- PERUBAHAN (sesuai diminta): bola SELAIN 9 yang masuk lubang di luar
    -- urutan/kena foul TIDAK dikembalikan lagi ke meja -- dibiarkan tetap masuk
    -- lubang (sudah dinonaktifkan & disembunyikan lewat checkPockets sebelum
    -- fungsi ini dipanggil). PENGECUALIAN: kalau yang masuk itu bola 9 dan
    -- statusnya ilegal (masuk duluan sebelum gilirannya, atau kena foul), bola
    -- 9-nya TETAP di-spot ulang ke meja -- tapi sekarang taruhnya PERSIS di
    -- lokasi rack pertama (slot apex/bola 1 -- lihat getRackHeadPos()), bukan
    -- di titik "area terbuka" generik seperti sebelumnya. Baik masuk sah maupun
    -- ilegal, giliran tetap TIDAK maju kalau ilegal.
    -- BARU (sesuai diminta): kalau bola bernomor state.currentTarget ternyata
    -- SUDAH TIDAK ADA lagi di meja (sudah kepocket duluan -- entah masuk sah,
    -- ke luar urutan/foul, dst -- KECUALI bola 9 yang di-respot ulang jadi
    -- aktif lagi), maju terus ke nomor berikutnya yang masih aktif di meja.
    -- Ini mencegah target "macet" nunjuk ke bola yang sudah hilang permanen --
    -- contoh: harusnya giliran masukin bola 6, tapi bola 6 sudah kesundul
    -- masuk duluan secara tidak sengaja/foul -- otomatis dilewati ke bola 7
    -- (atau lebih jauh lagi kalau 7 dst ternyata juga sudah tidak ada).
    local function advanceTargetPastPocketed()
        while state.currentTarget < 9 do
            local stillOnTable = false
            for _, b in ipairs(state.balls) do
                if b.id == state.currentTarget and b.active then
                    stillOnTable = true
                    break
                end
            end
            if stillOnTable then break end
            state.currentTarget = state.currentTarget + 1
        end
    end
    local function handleObjectBallPocketed(ball)
        -- ATURAN BAN/POKET (BARU): dicatat SEBELUM cek legal/ilegal di bawah --
        -- bola nomor manapun yang masuk lubang (sah ATAU di luar urutan) tetap
        -- menggugurkan syarat "harus ada bola masuk / kena bantalan" di aturan
        -- resmi 9-ball (lihat noRailFoul di updatePhysics).
        state.anyBallPocketedThisShot = true
        -- ATURAN DIPERBAIKI (sesuai diminta): sebelumnya bola yang masuk TAPI
        -- bukan state.currentTarget otomatis dianggap ILLEGAL/FOUL walaupun
        -- kontak pertama bola putih tadi sudah BENAR ke bola urutan yang
        -- semestinya (mis. combo/carom: nyodok bola urutan duluan, lalu bola
        -- lain yang kesundul & masuk). Padahal di aturan 9-ball resmi itu SAH
        -- (bukan foul) selama kontak pertamanya benar -- yang menentukan foul
        -- cuma kontak pertama salah (shotFoul sudah di-set true di
        -- ballsCollide()) atau scratch, BUKAN nomor bola yang kebetulan masuk.
        -- Makanya syarat "illegal" sekarang cuma lihat shotFoul saja.
        local illegal = state.shotFoul
        if illegal then
            state.shotFoul = true
            if ball.id == 9 then
                notify("~r~[Billiards] Bola 9 masuk di luar urutan/foul -- di-spot ulang ke lokasi rack pertama.")
                local hx, hy = getRackHeadPos()
                respotBall(ball, hx, hy)
            else
                notify(("~r~[Billiards] Bola %d masuk di luar urutan (giliran: bola %d) -- bola tetap di lubang."):format(ball.id, state.currentTarget))
                -- BARU: bola non-9 yang barusan masuk itu HILANG PERMANEN dari
                -- meja (sudah di-nonaktifkan di checkPockets) walau ilegal/foul
                -- -- jadi kalau kebetulan itu bola state.currentTarget sendiri
                -- (atau bola bernomor lebih kecil yang sebelumnya sempat lolos
                -- kepocket), lewati ke bola berikutnya yang masih ada di meja
                -- supaya giliran tidak macet nungguin bola yang sudah tidak ada.
                advanceTargetPastPocketed()
            end
            return
        end
        -- Bola sah masuk. PENTING: ini sekarang bukan cuma buat ball.id ==
        -- state.currentTarget lagi -- bola urutan LAIN yang ikut masuk lewat
        -- kontak pertama yang benar (combo/carom) TETAP sah, sesuai aturan
        -- 9-ball resmi -- catat buat onShotSettled, dipakai bareng
        -- lastShotWasFoul buat mutusin giliran lanjut/pindah (lihat catatan
        -- di deklarasi state.shotPocketedLegal).
        state.shotPocketedLegal = true
        if ball.id == 9 then
            -- Bola 9 masuk lewat tembakan yang sah (kontak pertama benar) itu
            -- SELALU menang -- termasuk kalau masuknya lewat combo/carom, bukan
            -- cuma pas dia persis state.currentTarget -- sama seperti aturan
            -- 9-ball resmi (tidak wajib "in order" asal kontak pertama benar).
            state.gameWon  = true
            state.winner   = state.turn -- catat siapa yang lagi jalan pas bola 9 masuk sah
            state.gameWonAt = now() -- BARU: dipakai buat jeda RESTART OTOMATIS (lihat CFG.rackRestartDelay & tick())
            if state.turn == "ai" then
                notify("~r~[Billiards] Bola 9 masuk sesuai urutan -- AI MENANG!")
            else
                notify("~g~[Billiards] Bola 9 masuk sesuai urutan -- KAMU MENANG!")
            end
        else
            -- DIUBAH: sebelumnya di sini selalu "state.currentTarget = ball.id
            -- + 1", yang cuma benar kalau ball.id == state.currentTarget. Kalau
            -- yang masuk itu bola urutan LEBIH BESAR dari currentTarget (combo
            -- sah), currentTarget (bola bernomor lebih kecil) masih ada di
            -- meja dan harus TETAP jadi target -- bukan malah dilompati.
            -- advanceTargetPastPocketed() sendiri sudah cukup pintar: dia cuma
            -- maju kalau bola currentTarget SAAT INI memang sudah tidak ada
            -- lagi di meja (termasuk kalau ternyata bola yang barusan masuk itu
            -- ya currentTarget itu sendiri), jadi tidak perlu di-set manual.
            advanceTargetPastPocketed()
            notify(("~g~[Billiards] Bola %d masuk! Giliran selanjutnya: bola %d."):format(ball.id, state.currentTarget))
        end
    end
    local function checkPockets(ball)
        -- Selagi mode "taruh bola putih" (place), jangan biarkan bola putih
        -- ke-sedot lubang otomatis cuma karena posisinya sempat lewat dekat
        -- lubang waktu digeser -- validasi jarak-ke-lubang buat konfirmasi
        -- penempatan sudah ditangani terpisah lewat isCuePlacementValid().
        if ball.id == 0 and state.phase == "place" then
            return false
        end
        for _, p in ipairs(state.pockets) do
            local dx = ball.x - p.x
            local dy = ball.y - p.y
            if (dx * dx + dy * dy) < (CFG.pocketRadius * CFG.pocketRadius) then
                -- SUARA BOLA MASUK LUBANG (BARU): dipicu di sini SEBELUM
                -- ball.active dimatikan di bawah, supaya ball.x/ball.y yang
                -- dipakai buat posisi suara masih posisi terakhirnya yang sah
                -- (pas di mulut lubang), bukan posisi yang sudah "hilang".
                onPocketSound(ball.x, ball.y)
                ball.active = false
                N.SET_ENTITY_VISIBLE(ball.obj, false, false)
                N.SET_ENTITY_COLLISION(ball.obj, false, false)
                if ball.id ~= 0 then
                    handleObjectBallPocketed(ball)
                else
                    -- Scratch: bola putih sendiri masuk lubang -- di aturan
                    -- baku 9-ball ini SELALU foul (jadi giliran pindah ke
                    -- lawan), terlepas dari kontak pertama tadi benar atau
                    -- salah. Bola putihnya sendiri nanti dapat "ball in hand"
                    -- lewat enterCuePlacement() seperti biasa.
                    state.shotFoul = true
                    notify("~r~[Billiards] Scratch! Bola putih masuk lubang -- FOUL.")
                end
                return true
            end
        end
        return false
    end
    -- Pantulan bantalan meja (cushion). Dipisah jadi fungsi sendiri supaya bisa
    -- dipanggil DUA KALI per frame: sekali setelah bola bergerak (delta), dan
    -- sekali lagi setelah resolusi tabrakan antar-bola. Soalnya dorongan akibat
    -- tabrakan bola-ke-bola (overlap-push di ballsCollide) bisa mendorong bola
    -- SEDIKIT melewati batas meja, terutama kalau tabrakannya terjadi dekat
    -- bantalan/ujung meja. Kalau batas cuma dicek sekali di awal (sebelum
    -- tabrakan), bola yang terdorong keluar itu sempat digambar melebihi meja
    -- dulu, baru dikoreksi 1 frame kemudian -- itu penyebab "bola jalan melebihi
    -- meja & mantulnya kurang pas di ujung meja".
    --
    -- Kecepatan HANYA dibalik kalau bola memang masih bergerak KE ARAH LUAR
    -- meja saat kena clamp (mis. vx < 0 waktu nempel di sisi kiri). Kalau tidak
    -- dicek arahnya, bola yang sudah bergerak balik ke dalam (misal abis mantul
    -- dari tabrakan lain) akan dibalik LAGI kecepatannya tiap kali posisinya
    -- masih pas di garis batas -- ini yang bikin pantulan di ujung meja terasa
    -- kurang presisi / bergetar (jitter).
    local function clampToTable(ball)
        if ball.x < -CFG.tableW + CFG.ballRadius then
            ball.x = -CFG.tableW + CFG.ballRadius
            if ball.vx < 0 then
                onCushionHitSound(math.abs(ball.vx), ball.x, ball.y)
                ball.vx = -ball.vx * CFG.restitution
                state.railContactThisShot = true
            end
        elseif ball.x > CFG.tableW - CFG.ballRadius then
            ball.x = CFG.tableW - CFG.ballRadius
            if ball.vx > 0 then
                onCushionHitSound(math.abs(ball.vx), ball.x, ball.y)
                ball.vx = -ball.vx * CFG.restitution
                state.railContactThisShot = true
            end
        end
        if ball.y < -CFG.tableL + CFG.ballRadius then
            ball.y = -CFG.tableL + CFG.ballRadius
            if ball.vy < 0 then
                onCushionHitSound(math.abs(ball.vy), ball.x, ball.y)
                ball.vy = -ball.vy * CFG.restitution
                state.railContactThisShot = true
            end
        elseif ball.y > CFG.tableL - CFG.ballRadius then
            ball.y = CFG.tableL - CFG.ballRadius
            if ball.vy > 0 then
                onCushionHitSound(math.abs(ball.vy), ball.x, ball.y)
                ball.vy = -ball.vy * CFG.restitution
                state.railContactThisShot = true
            end
        end
    end
    -- Satu langkah fisika kecil (dipanggil berkali-kali per frame lewat
    -- updatePhysics di bawah). Isinya sama seperti versi sebelumnya: gerak +
    -- gesekan + clamp bantalan, lalu tabrakan bola-ke-bola, lalu clamp bantalan
    -- ULANG, lalu cek lubang -- hanya saja sekarang "delta" di sini adalah
    -- SUB-delta yang sudah dipecah kecil, bukan delta 1 frame penuh.
    local function stepPhysics(subDelta)
        for _, ball in ipairs(state.balls) do
            if ball.active then
                ball.x = ball.x + ball.vx * subDelta
                ball.y = ball.y + ball.vy * subDelta
                local speed = math.sqrt(ball.vx * ball.vx + ball.vy * ball.vy)
                if speed > 0 then
                    local decel = CFG.friction * subDelta
                    local newSpeed = speed - decel
                    if newSpeed < CFG.minSpeed then
                        ball.vx, ball.vy = 0.0, 0.0
                    else
                        local scale = newSpeed / speed
                        ball.vx = ball.vx * scale
                        ball.vy = ball.vy * scale
                    end
                end
                clampToTable(ball)
            end
        end
        for i = 1, #state.balls do
            local a = state.balls[i]
            if a.active then
                for j = i + 1, #state.balls do
                    local b = state.balls[j]
                    if b.active then
                        ballsCollide(a, b)
                    end
                end
            end
        end
        -- Clamp ULANG setelah tabrakan bola-ke-bola (lihat catatan di
        -- clampToTable di atas) -- ini kunci perbaikan "bola melebihi meja".
        for _, ball in ipairs(state.balls) do
            if ball.active then
                clampToTable(ball)
            end
        end
        -- Cek lubang di tiap sub-step (bukan cuma di akhir frame) supaya bola
        -- yang melintas cepat di dekat lubang tidak "kelewat" tanpa kedeteksi.
        -- Posisi world (SET_ENTITY_COORDS) baru disinkronkan sekali di akhir
        -- updatePhysics, bukan di sini, supaya native itu tidak dipanggil
        -- berulang-ulang sia-sia tiap sub-step.
        for _, ball in ipairs(state.balls) do
            if ball.active then
                checkPockets(ball)
            end
        end
    end
    -- Dipanggil SEKALI tiap satu tembakan (baik punya player maupun AI) baru
    -- saja selesai (semua bola berhenti). Giliran PINDAH ke lawan kalau
    -- tembakan barusan FOUL, ATAU kalau tembakan barusan legal tapi TIDAK ADA
    -- bola yang masuk (meleset) -- giliran cuma TETAP di pemain yang sama kalau
    -- tembakan legal DAN berhasil masukin bola sesuai urutan ("shoot again").
    local function onShotSettled()
        local shouldSwitchTurn = state.lastShotWasFoul or (not state.shotPocketedLegal)
        if not shouldSwitchTurn then
            return -- legal & ada bola masuk sah -> giliran tetap sama, lanjut nembak
        end
        if state.turn == "player" then
            state.turn = "ai"
            if state.lastShotWasFoul then
                notify("~y~[Billiards] FOUL! Giliran AI yang bermain.")
            else
                notify("~y~[Billiards] Meleset -- giliran AI yang bermain.")
            end
        else
            state.turn = "player"
            if state.lastShotWasFoul then
                notify("~y~[Billiards] AI FOUL! Giliran kamu lagi.")
            else
                notify("~y~[Billiards] AI meleset -- giliran kamu lagi.")
            end
        end
        -- Reset sub-state-machine AI supaya kalau sekarang giliran AI, dia mulai
        -- dari fase "mikir" lagi dari nol.
        state.ai.phase = "wait"
        state.ai.timer = CFG.aiThinkDelay
        -- FREEBALL / BALL-IN-HAND (BARU, sesuai diminta): kalau alasan giliran
        -- pindah itu FOUL (kontak pertama salah / bola ilegal masuk / bola
        -- putih tidak menyentuh apa2 / scratch), pemain/AI yang BARU dapat
        -- giliran berhak naruh bola putih di mana saja sebelum nembak.
        -- PERKECUALIAN (sesuai diminta): kalau tembakan barusan cuma legal-tapi-
        -- meleset (bukan foul), TIDAK ada freeball -- lanjut nembak dari posisi
        -- bola putih apa adanya sekarang.
        if state.lastShotWasFoul then
            state.pendingFreeBall = true
        end
    end
    local function updatePhysics(delta)
        -- Cari kecepatan tertinggi di antara bola yang aktif, buat menentukan
        -- berapa banyak sub-step yang dibutuhkan frame ini. Kalau semua bola
        -- lambat/diam, cukup 1 step (murah). Kalau ada yang melesat kencang abis
        -- disodok, jaraknya per step dibatasi ~physicsSubStepDist supaya
        -- pantulannya presisi.
        local maxSpeed = 0.0
        for _, ball in ipairs(state.balls) do
            if ball.active then
                local speed = math.sqrt(ball.vx * ball.vx + ball.vy * ball.vy)
                if speed > maxSpeed then maxSpeed = speed end
            end
        end
        -- Semua bola sudah berhenti -> tembakan ini SELESAI. Kalau bola putih
        -- ternyata tidak menyentuh bola manapun sepanjang tembakan tadi, itu
        -- juga pelanggaran urutan 9-ball (wajib coba sentuh bola target).
        if maxSpeed <= 0.0 and state.shotInProgress then
            state.shotInProgress = false
            local noContactFoul = (not state.gameWon) and (state.firstContactId == nil)
            if noContactFoul then
                notify(("~r~[Billiards] Foul! Bola putih tidak menyentuh bola manapun (harus bola %d)."):format(state.currentTarget))
            end
            -- ATURAN BAN/POKET (BARU, sesuai diminta): kontak pertamanya sudah
            -- BENAR (bukan noContactFoul, bukan shotFoul dari kontak salah),
            -- TAPI sepanjang tembakan ini TIDAK ADA bola nomor apapun yang
            -- masuk lubang DAN TIDAK ADA bola (bola putih ataupun bola nomor)
            -- yang menyentuh bantalan sama sekali -- itu FOUL menurut aturan
            -- resmi 9-ball ("harus ada bola masuk ATAU bola nempel ban sesudah
            -- kontak"). Kalau kontak pertama sudah salah/tidak ada, foulnya
            -- sudah ditangani shotFoul/noContactFoul di atas -- tidak perlu
            -- dobel dicek di sini.
            local hadLegalContact = (state.firstContactId ~= nil) and (not state.shotFoul)
            local noRailFoul = (not state.gameWon) and hadLegalContact
                and (not state.anyBallPocketedThisShot)
                and (not state.railContactThisShot)
            if noRailFoul then
                notify("~r~[Billiards] Foul! Tidak ada bola yang masuk lubang atau menyentuh bantalan sesudah kontak.")
            end
            -- PENTING (fix): sebelumnya state.shotFoul langsung di-reset ke
            -- false di baris berikutnya TANPA pernah dibaca dulu -- jadi tidak
            -- ada cara buat tahu tembakan barusan itu foul apa nggak begitu
            -- tembakan selesai. Sekarang statusnya disimpan dulu ke
            -- lastShotWasFoul (dipakai onShotSettled buat mutusin giliran)
            -- SEBELUM shotFoul/firstContactId direset buat tembakan berikutnya.
            state.lastShotWasFoul = state.shotFoul or noContactFoul or noRailFoul
            state.firstContactId  = nil
            state.shotFoul        = false
            if not state.gameWon then
                onShotSettled()
            end
            -- Direset SESUDAH onShotSettled (yang masih butuh baca nilainya)
            -- supaya siap dipakai lagi buat tembakan berikutnya.
            state.shotPocketedLegal = false
            state.railContactThisShot     = false
            state.anyBallPocketedThisShot = false
        end
        local steps = 1
        if maxSpeed > 0 then
            local maxDist = maxSpeed * delta
            steps = math.ceil(maxDist / CFG.physicsSubStepDist)
            if steps < 1 then steps = 1 end
            if steps > CFG.physicsMaxSubSteps then steps = CFG.physicsMaxSubSteps end
        end
        local subDelta = delta / steps
        for _ = 1, steps do
            stepPhysics(subDelta)
        end
        -- Sinkronkan posisi world sekali di akhir (bola yang masuk lubang di
        -- tengah-tengah sub-step sudah di-nonaktifkan & disembunyikan oleh
        -- checkPockets di dalam stepPhysics, jadi di sini otomatis dilewati).
        for _, ball in ipairs(state.balls) do
            if ball.active then
                local wx, wy = localToWorld(ball.x, ball.y)
                local wz = state.tableCoords.z + CFG.tableSurfaceZ
                N.SET_ENTITY_COORDS(ball.obj, wx, wy, wz, false, false, false, false)
            end
        end
    end
    ----------------------------------------------------------------
    -- INPUT: BIDIK (panah kiri/kanan) & METER AYUNAN (tombol X)
    ----------------------------------------------------------------
    local function disableGameplayControlsThisFrame()
        -- FIX (R2 masih bisa nembak): sebelumnya CUMA lewat N.DISABLE_CONTROL_ACTION.
        -- Kalau _G.Native.DISABLE_CONTROL_ACTION versi Velora ternyata stub/tidak
        -- lengkap, panggilan itu diam-diam TIDAK memblokir apa-apa (lihat catatan
        -- besar di awal file ini) -- makanya tombol R2/RT/attack masih bisa
        -- nembak senjata selagi main bilyar walau baris di bawah sudah ada.
        -- Sekarang dipanggil DUA LAPIS SEBAGAI JARING PENGAMAN TAMBAHAN:
        --   1) native GLOBAL asli FiveM secara LANGSUNG (bypass wrapper N
        --      sepenuhnya) -- tetap kepanggil walau Native custom-nya rusak.
        --   2) DISABLE_PLAYER_FIRING -- native yang secara paksa mencegah ped
        --      menembak APAPUN, terlepas dari status DISABLE_CONTROL_ACTION.
        if _G.DISABLE_CONTROL_ACTION then
            _G.DISABLE_CONTROL_ACTION(0, CTRL_ATTACK, true)
        end
        if _G.DISABLE_PLAYER_FIRING and _G.PlayerId then
            _G.DISABLE_PLAYER_FIRING(_G.PlayerId(), true)
        end
        N.DISABLE_CONTROL_ACTION(0, CTRL_ATTACK, true) -- attack (tidak dipakai lagi utk swing, cuma dimatikan)
        N.DISABLE_CONTROL_ACTION(0, 25, true)  -- aim (klik kanan native) -- kamera sekarang manual lewat panah
        N.DISABLE_CONTROL_ACTION(0, 140, true) -- melee
        N.DISABLE_CONTROL_ACTION(0, 142, true) -- melee alt
        N.DISABLE_CONTROL_ACTION(0, 1, true)   -- LookLeftRight (mouse-look) -- matikan biar ga bentrok sama cam manual
        N.DISABLE_CONTROL_ACTION(0, 2, true)   -- LookUpDown
        -- MATIKAN WEAPON WHEEL (L1/LB) SELAGI MAIN BILYAR: control 37 adalah
        -- INPUT_SELECT_WEAPON -- ditahan sedikit lama bikin wheel senjata
        -- muncul. Sama seperti fix R2 di atas, dipanggil dua lapis: native
        -- global asli (bypass wrapper N kalau Native custom-nya stub) plus
        -- baris N.* biasa sebagai tambahan, bukan pengganti.
        if _G.DISABLE_CONTROL_ACTION then
            _G.DISABLE_CONTROL_ACTION(0, 37, true)
        end
        N.DISABLE_CONTROL_ACTION(0, 37, true)  -- SELECT_WEAPON (buka weapon wheel L1/LB)
        N.DISABLE_CONTROL_ACTION(0, CFG.interactControl, true) -- E/context -- cegah minigame
                                                                -- bilyar BAWAAN GTA Online
                                                                -- (di prop meja yg sama) ikut
                                                                -- ke-trigger tombol yang sama
        N.DISABLE_CONTROL_ACTION(0, CTRL_AIM_LEFT, true)  -- panah kiri  -> dipakai kita utk bidik
        N.DISABLE_CONTROL_ACTION(0, CTRL_AIM_RIGHT, true) -- panah kanan -> dipakai kita utk bidik
        N.DISABLE_CONTROL_ACTION(0, CTRL_TALK, true) -- INPUT_CONTEXT_SECONDARY -- cegah ped "ngomong"/sapa pas panah kanan ditekan
        N.DISABLE_CONTROL_ACTION(0, CTRL_SWING, true)     -- X -> dipakai kita utk meter ayunan
        N.DISABLE_CONTROL_ACTION(0, CTRL_BACK, true)      -- bulat/circle -> dipakai kita utk kembali
        N.DISABLE_CONTROL_ACTION(0, CTRL_PHONE, true)     -- INPUT_PHONE (27) -> ini yg beneran matikan tombol buka HP
        N.DISABLE_CONTROL_ACTION(0, CTRL_PHONE_NAV, true) -- INPUT_CELLPHONE_UP (172) -> jaga-jaga kalau HP kepaksa kebuka dari resource lain, juga dipakai ulang sbg CTRL_PLACE_UP
        N.DISABLE_CONTROL_ACTION(0, CTRL_PLACE_DOWN, true) -- INPUT_FRONTEND_DOWN (173) -> dipakai geser bola mundur di mode taruh bola
        N.DISABLE_CONTROL_ACTION(0, CTRL_CHAR_WHEEL, true) -- INPUT_CHARACTER_WHEEL (19) -> tekan+tahan arah bawah biasanya buka roda ganti karakter (Michael/Franklin/Trevor) -- dimatikan (BARU, sesuai diminta) biar ga nyelonong ke game selagi minigame jalan
    end
    local function getCueBall()
        return state.balls[state.cueBallIdx]
    end
    ----------------------------------------------------------------
    -- FREE BALL / "BALL IN HAND": bola putih masuk lubang -> jangan hilang
    -- permanen, tapi masuk mode "place" supaya pemain bisa menaruhnya lagi di
    -- mana saja di atas meja sebelum lanjut bidik.
    ----------------------------------------------------------------
    -- Dipanggil sekali begitu terdeteksi bola putih baru saja masuk lubang
    -- (lihat pengecekan di tick(), sesudah updatePhysics). Menghidupkan lagi
    -- bola putih (yang sebelumnya di-nonaktifkan & disembunyikan oleh
    -- checkPockets) di posisi awal yang aman (bukan di dalam/tepat di lubang),
    -- lalu mengalihkan state machine ke phase "place".
    local function enterCuePlacement()
        local cue = getCueBall()
        if not cue then return end
        cue.active = true
        cue.vx, cue.vy = 0.0, 0.0
        cue.x, cue.y = 0.0, -1.4 -- posisi awal bola putih waktu rack (aman, jauh dari semua lubang)
        if N.DOES_ENTITY_EXIST(cue.obj) then
            N.SET_ENTITY_VISIBLE(cue.obj, true, false)
            N.SET_ENTITY_COLLISION(cue.obj, false, false)
        end
        state.phase = "place"
        state.charging = false
        state.power = 0.0
        state.meterValue = 0.0
        notify("~y~[Billiards] Bola putih masuk lubang! Taruh bola putih di posisi baru: panah kiri/kanan/atas/bawah geser, X buat konfirmasi.")
    end
    -- Valid kalau tidak menumpuk bola lain & tidak tepat di atas sebuah lubang.
    local function isCuePlacementValid()
        local cue = getCueBall()
        if not cue then return false end
        local minBallDist = CFG.ballRadius * 2.0
        for _, ball in ipairs(state.balls) do
            if ball ~= cue and ball.active then
                local dx, dy = ball.x - cue.x, ball.y - cue.y
                if (dx * dx + dy * dy) < (minBallDist * minBallDist) then
                    return false
                end
            end
        end
        local minPocketDist = CFG.pocketRadius * 1.5
        for _, p in ipairs(state.pockets) do
            local dx, dy = p.x - cue.x, p.y - cue.y
            if (dx * dx + dy * dy) < (minPocketDist * minPocketDist) then
                return false
            end
        end
        return true
    end
    -- Update tiap frame selagi phase == "place": baca input geser & clamp ke
    -- batas meja (tanpa fisika/kecepatan, murni posisi statis), lalu tunggu X
    -- buat mengonfirmasi & kembali ke phase "aim".
    local function updateCuePlacement(delta)
        local cue = getCueBall()
        if not cue then
            state.phase = "aim"
            return
        end
        if N.IS_DISABLED_CONTROL_PRESSED(0, CTRL_AIM_LEFT) then
            cue.x = cue.x - CFG.ballPlaceMoveSpeed * delta
        end
        if N.IS_DISABLED_CONTROL_PRESSED(0, CTRL_AIM_RIGHT) then
            cue.x = cue.x + CFG.ballPlaceMoveSpeed * delta
        end
        if N.IS_DISABLED_CONTROL_PRESSED(0, CTRL_PLACE_UP) then
            cue.y = cue.y + CFG.ballPlaceMoveSpeed * delta
        end
        if N.IS_DISABLED_CONTROL_PRESSED(0, CTRL_PLACE_DOWN) then
            cue.y = cue.y - CFG.ballPlaceMoveSpeed * delta
        end
        if cue.x < -CFG.tableW + CFG.ballRadius then cue.x = -CFG.tableW + CFG.ballRadius end
        if cue.x >  CFG.tableW - CFG.ballRadius then cue.x =  CFG.tableW - CFG.ballRadius end
        if cue.y < -CFG.tableL + CFG.ballRadius then cue.y = -CFG.tableL + CFG.ballRadius end
        if cue.y >  CFG.tableL - CFG.ballRadius then cue.y =  CFG.tableL - CFG.ballRadius end
        -- BARU: analog kanan buat muter kamera bebas selagi taruh bola putih --
        -- pivotnya TETAP di bola cue karena yang diputar adalah state.aimAngle,
        -- persis sumber sudut yang sama dipakai updateAimCam() buat menempatkan
        -- kamera relatif terhadap cue.x/cue.y (lihat updateAimCam di bawah).
        -- Ini TIDAK menggeser posisi bola (cue.x/cue.y di atas), cuma sudut lihat.
        local lookX = N.GET_DISABLED_CONTROL_NORMAL(0, CTRL_LOOK_LR)
        if lookX and math.abs(lookX) > 0.02 then
            state.aimAngle = state.aimAngle - lookX * CFG.placeCamTurnRate * delta
        end
        if N.IS_DISABLED_CONTROL_JUST_PRESSED(0, CTRL_SWING) then
            if isCuePlacementValid() then
                state.phase = "aim"
                notify("~g~[Billiards] Bola putih ditempatkan. Silakan bidik lagi.")
            else
                notify("~r~[Billiards] Posisi terlalu dekat bola lain / lubang, coba geser lagi.")
            end
        end
    end
    -- Marker penanda posisi bola selagi mode "place" (hijau = valid, merah =
    -- tidak valid), plus teks instruksi.
    local function drawPlacementMarker()
        local cue = getCueBall()
        if not cue then return end
        local wx, wy = localToWorld(cue.x, cue.y)
        local wz = state.tableCoords.z + CFG.tableSurfaceZ
        local valid = isCuePlacementValid()
        local r, g, b = 60, 220, 60
        if not valid then r, g, b = 220, 60, 60 end
        N.DRAW_MARKER(
            28,
            wx, wy, wz,
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            CFG.ballRadius * 2.4, CFG.ballRadius * 2.4, 0.03,
            r, g, b, 160,
            false, false, 2, false, nil, nil, false
        )
        if state.turn == "ai" then
            drawPrompt("~y~AI menempatkan ulang bola putih (freeball)...")
        else
            drawPrompt("Freeball -- ~INPUT_FRONTEND_UP~~INPUT_FRONTEND_DOWN~: geser bola putih -- ~INPUT_FRONTEND_RS~: putar kamera -- ~INPUT_FRONTEND_ACCEPT~: taruh di sini")
        end
    end
    -- Bidik manual pakai panah kiri/kanan (ditahan = terus berputar).
    -- state.aimAngle tetap sudut LOKAL thd meja, sama seperti versi lama,
    -- jadi drawAimLine() & fisika tembakan di bawah tidak perlu diubah.
    local function updateAimingManual(delta)
        if N.IS_DISABLED_CONTROL_PRESSED(0, CTRL_AIM_LEFT) then
            state.aimAngle = state.aimAngle + CFG.aimTurnRate * delta
        end
        if N.IS_DISABLED_CONTROL_PRESSED(0, CTRL_AIM_RIGHT) then
            state.aimAngle = state.aimAngle - CFG.aimTurnRate * delta
        end
        state.aimAngle = state.aimAngle % 360.0
    end
    local function drawAimLine()
        local cue = getCueBall()
        if not cue or not cue.active then return end
        local aimRad = math.rad(state.aimAngle)
        local dirX = -math.sin(aimRad)
        local dirY =  math.cos(aimRad)
        local length = 1.0 + state.power * 0.15
        local endLx = cue.x + dirX * length
        local endLy = cue.y + dirY * length
        local sx, sy = localToWorld(cue.x, cue.y)
        local sz     = state.tableCoords.z + CFG.tableSurfaceZ + 0.05
        local ex, ey = localToWorld(endLx, endLy)
        local ez     = sz
        local r, g, b = 255, 255, 255
        if state.charging then r, g, b = 255, 60, 60 end
        N.DRAW_LINE(sx, sy, sz, ex, ey, ez, r, g, b, 220)
        N.DRAW_MARKER(
            28,
            ex, ey, ez,
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            0.06, 0.06, 0.06,
            r, g, b, 200,
            false, false, 2, false, nil, nil, false
        )
    end
    -- TANDA BOLA TARGET (BARU, sesuai diminta): marker melayang & memantul di
    -- atas bola bernomor state.currentTarget (bola yang WAJIB disentuh/masuk
    -- berikutnya), biar player (maupun yang nonton AI main) langsung kelihatan
    -- bola mana yang jadi target tanpa perlu baca angka di teks prompt.
    local function drawTargetBallMarker()
        if state.gameWon then return end
        local target = nil
        for _, b in ipairs(state.balls) do
            if b.active and b.id == state.currentTarget then
                target = b
                break
            end
        end
        if not target then return end
        local wx, wy = localToWorld(target.x, target.y)
        local wz = state.tableCoords.z + CFG.tableSurfaceZ + CFG.targetMarkerHeight
        local col = CFG.targetMarkerColor
        N.DRAW_MARKER(
            2, -- ThickChevronUp -- diputar 180 derajat (rotX) di bawah supaya menghadap ke BAWAH, ke arah bolanya
            wx, wy, wz,
            0.0, 0.0, 0.0,
            180.0, 0.0, 0.0,
            CFG.targetMarkerScale, CFG.targetMarkerScale, CFG.targetMarkerScale,
            col.r, col.g, col.b, 220,
            true, false, 2, false, nil, nil, false
        )
    end
    -- Meter ayunan: dari saat X pertama ditekan, power berosilasi 0 -> 1 -> 0
    -- terus-menerus (gelombang segitiga) sampai X ditekan lagi utk mengunci.
    local function updateSwingMeter()
        local elapsed = (now() - state.meterStartTime) / 1000.0
        local cyc = elapsed * CFG.meterCyclesPerSecond
        local frac = cyc - math.floor(cyc)
        if frac < 0.5 then
            state.meterValue = frac * 2.0
        else
            state.meterValue = (1.0 - frac) * 2.0
        end
        state.power = state.meterValue * CFG.maxPower
        state.charging = true
    end
    local function drawSwingMeter()
        -- Koordinat diambil dari CFG.hud biar konsisten sama slot status/hint
        -- di atas & bawahnya (lihat catatan tata letak di CFG.hud).
        local barX, barY = CFG.hud.meterBarX, CFG.hud.meterBarY
        local barW, barH = CFG.hud.meterBarW, CFG.hud.meterBarH
        -- latar bar
        ncall("DRAW_RECT", barX, barY, barW, barH, 20, 20, 20, 180)
        -- indikator posisi power saat ini
        local indicatorX = barX - barW / 2 + state.meterValue * barW
        ncall("DRAW_RECT", indicatorX, barY, 0.004, barH + 0.012, 255, 60, 60, 230)
        -- Hint kontrol "Tekan ~INPUT_FRONTEND_ACCEPT~ untuk mengayun!" TIDAK lagi digambar di sini --
        -- dipindah ke dispatcher HUD utama (blok "if state.phase == 'meter'")
        -- supaya cuma dipanggil SEKALI per frame dan tidak numpuk sama baris
        -- status giliran seperti versi lama.
    end
    -- Mengunci power sesuai posisi meter saat X ditekan kedua kali, lalu memukul
    -- bola cue dan kembali ke phase bidik.
    local function executeSwing()
        local cue = getCueBall()
        if cue and cue.active then
            local power = state.meterValue * CFG.maxPower
            local shotRad = math.rad(state.aimAngle)
            local dirX = -math.sin(shotRad)
            local dirY =  math.cos(shotRad)
            cue.vx = dirX * power
            cue.vy = dirY * power
            -- SUARA STIK NYODOK BOLA (BARU): dipicu di sini (BUKAN di dalam
            -- animasi visual stik) supaya waktunya PAS sama saat kecepatan bola
            -- cue beneran di-set, bukan cuma pas animasinya doang.
            onCueHitSound(state.meterValue, cue.x, cue.y)
            -- Tembakan baru dimulai -> reset pencatatan kontak-pertama/foul
            -- buat aturan urutan 9-ball (lihat ballsCollide & checkPockets).
            state.shotInProgress = true
            state.firstContactId = nil
            state.shotFoul       = false
            state.shotPocketedLegal = false
            state.railContactThisShot     = false
            state.anyBallPocketedThisShot = false
        end
        state.phase = "aim"
        state.meterValue = 0.0
        state.power = 0.0
        state.charging = false
        state.swingAnimT = 0.0 -- mulai animasi sodokan stik cue
    end
    ----------------------------------------------------------------
    -- GILIRAN AI (BARU): dipanggil dari tick() tiap frame selagi state.turn ==
    -- "ai", gantiin blok bidik/meter manual berbasis input yang biasanya dibaca
    -- dari tombol player. AI "menekan" tombol yang sama secara logic: dia ubah
    -- state.aimAngle / state.meterValue lewat kode, lalu manggil fungsi
    -- updateSwingMeter()/executeSwing() PERSIS yang sama dipakai player -- jadi
    -- visualnya (stik, kamera, garis bidik, bar power) ikut sama, cuma sumber
    -- keputusannya beda.
    ----------------------------------------------------------------
    -- BARU (sesuai diminta): AI sekarang BEBAS menentukan sendiri di mana taruh
    -- bola putih waktu freeball/ball-in-hand -- bukan cuma "benerin" posisi
    -- kalau kebetulan nabrak bola lain/lubang seperti versi lama (yang cuma
    -- mencoba beberapa titik tetap dulu baru fallback acak), tapi SELALU aktif
    -- SAMPLING ACAK di mana saja di atas meja (bebas, tidak dibatasi ke
    -- beberapa titik tetap), persis kayak player yang bebas geser bola ke mana
    -- saja sebelum konfirmasi lewat updateCuePlacement().
    local function aiChooseFreeballPlacement()
        local cue = getCueBall()
        if not cue then return end
        for _ = 1, 40 do
            cue.x = (math.random() * 2.0 - 1.0) * (CFG.tableW - CFG.ballRadius)
            cue.y = (math.random() * 2.0 - 1.0) * (CFG.tableL - CFG.ballRadius)
            if isCuePlacementValid() then return end
        end
        -- Fallback terakhir (harusnya nyaris tidak pernah kepakai kalau meja
        -- tidak penuh sesak): posisi awal rack yang selalu aman.
        cue.x, cue.y = 0.0, -1.4
    end
    -- Satu "frame" giliran AI. Lihat catatan state.ai di atas utk deskripsi tiap
    -- fase (wait/aim/meter/settle).
    local function updateAiTurn(delta)
        -- Kalau giliran AI lagi ada di phase "place" -- entah gara2 AI barusan
        -- scratch ATAUPUN dapat freeball/ball-in-hand dari foul lawan -- AI
        -- BEBAS milih sendiri titik taruh bola putihnya (lihat
        -- aiChooseFreeballPlacement() di atas), bukan cuma dibiarkan di posisi
        -- terakhirnya kalau kebetulan sudah valid.
        if state.phase == "place" then
            aiChooseFreeballPlacement()
            state.phase    = "aim"
            state.ai.phase = "wait"
            state.ai.timer = CFG.aiThinkDelay
            return
        end
        local ai = state.ai
        if ai.phase == "wait" then
            ai.timer = ai.timer - delta
            if ai.timer <= 0.0 then
                local cue = getCueBall()
                local target = nil
                for _, b in ipairs(state.balls) do
                    if b.active and b.id == state.currentTarget then
                        target = b
                        break
                    end
                end
                if cue and target then
                    local dx, dy = target.x - cue.x, target.y - cue.y
                    local baseAngle = math.deg(atan2(-dx, dy))
                    local jitter = (math.random() * 2.0 - 1.0) * CFG.aiAimJitterDeg
                    ai.targetAngle = (baseAngle + jitter) % 360.0
                else
                    -- Target tidak ketemu (harusnya nyaris tidak pernah terjadi)
                    -- -- asal jangan sampai crash, diam di sudut sekarang.
                    ai.targetAngle = state.aimAngle
                end
                ai.phase = "aim"
            end
            return
        end
        if ai.phase == "aim" then
            -- Selisih sudut TERPENDEK (-180..180) supaya AI muter ke arah yang
            -- benar (bukan selalu muter searah jarum jam sampai kebalik).
            local diff = ((ai.targetAngle - state.aimAngle + 540.0) % 360.0) - 180.0
            local step = CFG.aiAimTurnRate * delta
            if math.abs(diff) <= step then
                state.aimAngle = ai.targetAngle % 360.0
                state.phase = "meter"
                state.meterStartTime = now()
                ai.timer  = CFG.aiLockMin + math.random() * (CFG.aiLockMax - CFG.aiLockMin)
                ai.phase  = "meter"
            else
                local dirStep = (diff > 0) and step or -step
                state.aimAngle = (state.aimAngle + dirStep) % 360.0
            end
            return
        end
        if ai.phase == "meter" then
            -- Meter power jalan sendiri (fungsi sama kayak player) sampai
            -- waktu acak (ai.timer) habis, baru dikunci -- posisi meter saat
            -- dikunci otomatis jadi power tembakan AI, jadi bervariasi tiap
            -- tembakan tanpa perlu logic power terpisah.
            updateSwingMeter()
            ai.timer = ai.timer - delta
            if ai.timer <= 0.0 then
                executeSwing()
                ai.phase = "settle"
            end
            return
        end
        if ai.phase == "settle" then
            -- Nunggu semua bola berhenti lagi (updatePhysics yang urus lewat
            -- onShotSettled). Kalau giliran ternyata MASIH AI sesudahnya
            -- (tembakan tadi legal DAN berhasil masukin bola sesuai urutan),
            -- lanjut nembak lagi dari fase
            -- "wait". Kalau giliran sudah pindah ke player (foul) atau game
            -- sudah menang, tidak perlu ngapa-ngapain lagi di sini.
            if not state.shotInProgress then
                if state.turn == "ai" and not state.gameWon then
                    ai.phase = "wait"
                    ai.timer = CFG.aiThinkDelay
                end
            end
            return
        end
    end
    ----------------------------------------------------------------
    -- KAMERA FIRST-PERSON (scripted cam, ngikutin arah bidikan)
    ----------------------------------------------------------------
    local function createAimCam()
        if state.cam then return end
        state.cam = ncall("CREATE_CAM", "DEFAULT_SCRIPTED_CAMERA", true)
        if state.cam then
            ncall("SET_CAM_ACTIVE", state.cam, true)
            ncall("RENDER_SCRIPT_CAMS", true, false, 0, true, false, 0)
        end
        -- sembunyikan model ped biar ga menghalangi pandangan first-person
        local p = ped()
        if p then
            ncall("SET_ENTITY_VISIBLE", p, false, false)
            state.pedWasHidden = true
        end
    end
    local function destroyAimCam()
        if state.cam then
            ncall("RENDER_SCRIPT_CAMS", false, false, 0, true, false, 0)
            if ncall("DOES_CAM_EXIST", state.cam) then
                ncall("DESTROY_CAM", state.cam, false)
            end
            state.cam = nil
        end
        if state.pedWasHidden then
            local p = ped()
            if p then
                ncall("SET_ENTITY_VISIBLE", p, true, false)
            end
            state.pedWasHidden = false
        end
    end
    -- PERUBAHAN (sesuai diminta): kamera SEKARANG dibedakan tergantung siapa
    -- yang lagi jalan. Selagi giliran PLAYER, tetap pakai kamera first-person
    -- ketat di belakang bola cue seperti sebelumnya (CFG.camHeight/camBackDist/
    -- camAheadDist). Selagi giliran AI, dipakai set angle terpisah (CFG.camAi*)
    -- yang lebih tinggi & lebih mundur -- jadi keliatan JELAS beda, bukan
    -- disamain kayak sebelumnya (yang selalu pakai satu angle yang sama utk
    -- keduanya).
    local function updateAimCam()
        if not state.cam then return end
        local cue = getCueBall()
        if not cue then return end
        local aimRad = math.rad(state.aimAngle)
        local dirX = -math.sin(aimRad)
        local dirY =  math.cos(aimRad)
        if state.turn == "ai" then
            -- titik pandang: dekat bola cue saja (bukan jauh ke depan garis
            -- bidik seperti kamera player), biar kesannya "mengamati" AI main,
            -- bukan ikut membidik persis kayak player.
            local aheadLx = cue.x + dirX * CFG.camAiAheadDist
            local aheadLy = cue.y + dirY * CFG.camAiAheadDist
            local tx, ty = localToWorld(aheadLx, aheadLy)
            local tz = state.tableCoords.z + CFG.camAiHeight
            -- posisi kamera: lebih tinggi & lebih mundur dari bola cue -- sudut
            -- overview, bukan first-person ketat.
            local backLx = cue.x - dirX * CFG.camAiBackDist
            local backLy = cue.y - dirY * CFG.camAiBackDist
            local cx, cy = localToWorld(backLx, backLy)
            local cz = state.tableCoords.z + CFG.camAiHeight
            ncall("SET_CAM_COORD", state.cam, cx, cy, cz)
            ncall("POINT_CAM_AT_COORD", state.cam, tx, ty, tz)
            return
        end
        -- titik pandang: di depan bola cue, searah bidikan
        local aheadLx = cue.x + dirX * CFG.camAheadDist
        local aheadLy = cue.y + dirY * CFG.camAheadDist
        local tx, ty = localToWorld(aheadLx, aheadLy)
        local tz = state.tableCoords.z + CFG.camHeight
        -- posisi kamera: sedikit di belakang bola cue (berlawanan arah bidikan)
        local backLx = cue.x - dirX * CFG.camBackDist
        local backLy = cue.y - dirY * CFG.camBackDist
        local cx, cy = localToWorld(backLx, backLy)
        local cz = state.tableCoords.z + CFG.camHeight
        ncall("SET_CAM_COORD", state.cam, cx, cy, cz)
        ncall("POINT_CAM_AT_COORD", state.cam, tx, ty, tz)
    end
    ----------------------------------------------------------------
    -- UPDATE POSISI STIK CUE (dipanggil tiap frame selagi main)
    ----------------------------------------------------------------
    -- Posisi ujung stik ditempatkan di BELAKANG bola cue sepanjang garis bidik
    -- (arah kebalikan dari arah tembakan). Jarak mundurnya bertambah mengikuti
    -- state.meterValue selagi meter power tampil (efek "menarik stik ke
    -- belakang"), lalu pas executeSwing() dipanggil, animasi singkat
    -- state.swingAnimT membuat stik menyodok maju melewati titik idle sebelum
    -- balik lagi -- meniru gerakan mengayun stik beneran.
    --
    -- CATATAN: prop_pool_cue adalah model bawaan GTA V (dipakai juga oleh
    -- minigame bilyar vanilla), tapi titik pivotnya tidak didokumentasikan di
    -- sini -- kalau di game ternyata stik kelihatan "kebalik" atau offsetnya
    -- kurang pas, tinggal sesuaikan CFG.cueRestDist / CFG.cueHeight, atau
    -- tambahkan offset rotasi tetap (mis. +90 derajat) di SET_ENTITY_HEADING
    -- di bawah sesuai orientasi pivot model aslinya.
    local function updateCueStick(delta)
        if not state.cueObj or not N.DOES_ENTITY_EXIST(state.cueObj) then return end
        local cue = getCueBall()
        if not cue or not cue.active or state.phase == "place" then
        N.SET_ENTITY_VISIBLE(state.cueObj, false, false)
        return
    end
    -- Saat bola sedang berjalan setelah pukulan,
    -- stik jangan mengikuti bola putih.
    if state.shotInProgress then
        N.SET_ENTITY_VISIBLE(state.cueObj, false, false)
        return
    end
        N.SET_ENTITY_VISIBLE(state.cueObj, true, false)
        local aimRad = math.rad(state.aimAngle)
        local dirX = -math.sin(aimRad)
        local dirY =  math.cos(aimRad)
        local pullBack = CFG.cueRestDist
        if state.phase == "meter" then
            pullBack = CFG.cueRestDist + state.meterValue * CFG.cueMaxPullBack
        elseif state.swingAnimT then
            -- animasi sodokan: 0 -> maju melewati titik idle -> balik ke idle
            state.swingAnimT = state.swingAnimT + delta * CFG.cueSwingSpeed
            if state.swingAnimT >= 1.0 then
                state.swingAnimT = nil
            else
                -- kurva segitiga: puncak sodokan di tengah animasi (t=0.5)
                local t = state.swingAnimT
                local thrust = (t < 0.5) and (t * 2.0) or ((1.0 - t) * 2.0)
                pullBack = CFG.cueRestDist - thrust * CFG.cueThrustDist
            end
        end
        local tipLx = cue.x - dirX * pullBack
        local tipLy = cue.y - dirY * pullBack
        local wx, wy = localToWorld(tipLx, tipLy)
        local wz = state.tableCoords.z + CFG.cueHeight
        N.SET_ENTITY_COORDS(state.cueObj, wx, wy, wz, false, false, false, false)
        -- PENTING: dulu cuma SET_ENTITY_HEADING (cuma muter sumbu Z/yaw), jadi
        -- pitch & roll objek dibiarkan 0 -- itu sebabnya stik kelihatan BERDIRI
        -- tegak, bukan REBAH mendatar di atas meja. SET_ENTITY_ROTATION dipakai
        -- di sini supaya pitch (CFG.cuePitchOffset) ikut merebahkan stik,
        -- sementara yaw (sumbu Z) tetap yang menentukan arah bidik seperti versi
        -- lama. Kalau ternyata Native SET_ENTITY_ROTATION tidak ada di
        -- lingkunganmu, ncall("SET_ENTITY_HEADING", ...) tetap dipanggil sebagai
        -- fallback supaya arah bidik minimal masih ikut berputar.
        if N and N.SET_ENTITY_ROTATION then
            N.SET_ENTITY_ROTATION(
                state.cueObj,
                CFG.cuePitchOffset,
                CFG.cueRollOffset,
                state.heading + state.aimAngle,
                2,
                true
            )
        else
            ncall("SET_ENTITY_HEADING", state.cueObj, state.heading + state.aimAngle)
        end
    end
    ----------------------------------------------------------------
    -- TOGGLE ON/OFF
    ----------------------------------------------------------------
    function Billiards.Start()
        if state.running then return end
        if not state.nearTableObj then
            notify("~r~[Billiards] Tidak ada meja bilyar dalam jangkauan.")
            return
        end
        -- Jaring pengaman: batalkan task/animasi bawaan game (mis. minigame bilyar
        -- vanilla Rockstar di prop yang sama) kalau sempat kepicu duluan sebelum
        -- DISABLE_CONTROL_ACTION kita sempat jalan.
        local p = ped()
        ncall("CLEAR_PED_TASKS_IMMEDIATELY", p)
        state.running = true
        ensureBank() -- mulai muat bank suara bilyar (async)
        state.lastTime = now()
        state.phase = "aim"
        state.meterValue = 0.0
        state.power = 0.0
        state.charging = false
        state.swingAnimT = nil
        attachToExistingTable(state.nearTableObj)
        createAimCam()
        notify("~g~[Billiards] Game dimulai. ~INPUT_FRONTEND_LEFT~~INPUT_FRONTEND_RIGHT~ bidik, ~INPUT_FRONTEND_ACCEPT~ meter ayunan, ~INPUT_FRONTEND_CANCEL~ kembali.")
    end
    function Billiards.Stop()
        if not state.running then return end
        state.running = false
        releaseBank()
        destroyAimCam()
        destroyCueStick()
        -- DAUR ULANG (BARU): sebelumnya di sini SEMUA entity bola langsung
        -- di-DELETE_ENTITY tiap kali player keluar dari minigame (tombol Bulat/
        -- ESC/menjauh dari meja) -- ini diduga jadi PENYEBAB UTAMA game crash
        -- pas keluar, karena kalau player buka-tutup minigame berkali-kali
        -- (delete lalu nanti CREATE_OBJECT lagi pas Start() berikutnya),
        -- delete+create entity beruntun dalam waktu singkat itu bisa bikin
        -- entity handle jadi tidak valid/crash. Sekarang objeknya CUKUP
        -- disembunyikan & dibekukan -- objeknya sendiri TETAP HIDUP tersimpan
        -- di state.ballPool (lihat spawnBall) supaya Start() berikutnya tinggal
        -- memakai ulang (recycle), bukan bikin baru dari nol.
        for _, ball in ipairs(state.balls) do
            if N.DOES_ENTITY_EXIST(ball.obj) then
                N.SET_ENTITY_VISIBLE(ball.obj, false, false)
                N.SET_ENTITY_COLLISION(ball.obj, false, false)
                N.FREEZE_ENTITY_POSITION(ball.obj, true)
            end
        end
        state.balls = {}
        -- CATATAN: state.tableEntity adalah prop meja yang SUDAH ADA di dunia
        -- (ditemukan lewat GET_CLOSEST_OBJECT_OF_TYPE), bukan yang kita spawn --
        -- jadi TIDAK di-DELETE_ENTITY di sini, cukup dilepas referensinya.
        state.tableEntity = nil
        state.charging = false
        state.power = 0.0
        state.phase = "aim"
        state.meterValue = 0.0
        notify("~b~[Billiards] Game dihentikan.")
    end
    function Billiards.Toggle()
        if state.running then
            Billiards.Stop()
        else
            Billiards.Start()
        end
    end
    -- DAUR ULANG (BARU): Billiards.Stop() di atas SEKARANG cuma menyembunyikan
    -- entity (bukan menghapus) supaya aman dipanggil berkali-kali tiap keluar-
    -- masuk minigame. Tapi kalau resource-nya sendiri BENERAN berhenti/di-
    -- restart (onShutdown di bawah), objek yang "disembunyikan" itu tetap ada
    -- selamanya di dunia game kalau tidak pernah benar-benar dihapus -- jadi
    -- HANYA di titik itu kita panggil DELETE_ENTITY beneran, sekali, buat
    -- semua objek yang ada di state.ballPool & state.cueObj.
    function Billiards.Cleanup()
        for _, obj in pairs(state.ballPool) do
            if obj and N.DOES_ENTITY_EXIST(obj) then
                N.DELETE_ENTITY(obj)
            end
        end
        state.ballPool = {}
        if state.cueObj and N.DOES_ENTITY_EXIST(state.cueObj) then
            N.DELETE_ENTITY(state.cueObj)
        end
        state.cueObj = nil
    end
    ----------------------------------------------------------------
    -- MAIN TICK (dipanggil dari onFrame, NON-BLOCKING)
    ----------------------------------------------------------------
    local function tick()
        if state.running then
            -- Keluar: tombol Bulat/Circle (utama) atau ESC (fallback)
            if N.IS_DISABLED_CONTROL_JUST_PRESSED(0, CTRL_BACK)
                or N.IS_DISABLED_CONTROL_PRESSED(0, CTRL_EXIT) then
                Billiards.Stop()
                return
            end
            disableGameplayControlsThisFrame()
            -- auto-stop kalau player jalan terlalu jauh dari meja
            local p = ped()
            local px, py = ncall("GET_ENTITY_COORDS", p, true)
            if px then
                local dx = px - state.tableCoords.x
                local dy = py - state.tableCoords.y
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist > CFG.exitDistance then
                    Billiards.Stop()
                    return
                end
            end
            local delta = dt()
            updateAimCam()
            updateCueStick(delta)
            -- GILIRAN AI (BARU): selagi state.turn == "ai", AI yang mengendalikan
            -- aim/meter/place lewat updateAiTurn() -- input tombol player sama
            -- sekali tidak dibaca di fase ini (tetap didisable di atas lewat
            -- disableGameplayControlsThisFrame supaya ga nyelonong ke game juga).
            --
            -- PERUBAHAN (sesuai diminta): begitu game sudah menang/kalah
            -- (state.gameWon == true), seluruh proses giliran/tembakan (baik
            -- punya player maupun AI) DIHENTIKAN sepenuhnya -- tidak ada
            -- tembakan tambahan yang bisa nyelonong selagi nunggu jeda RESTART
            -- OTOMATIS (lihat blok di bawah, sesudah updatePhysics).
            if not state.gameWon then
                if state.turn == "ai" then
                    updateAiTurn(delta)
                elseif state.phase == "aim" then
                    state.charging = false
                    state.power = 0.0
                    updateAimingManual(delta)
                    if N.IS_DISABLED_CONTROL_JUST_PRESSED(0, CTRL_SWING)
                    and not state.shotInProgress then
                        state.phase = "meter"
                       state.meterStartTime = now()
                    end
                elseif state.phase == "meter" then
                    updateSwingMeter()
                    if N.IS_DISABLED_CONTROL_JUST_PRESSED(0, CTRL_SWING) then
                        executeSwing()
                    end
                elseif state.phase == "place" then
                    updateCuePlacement(delta)
                end
            end
            if not bankLoaded then ensureBank() end
            updatePhysics(delta)
            -- Bola putih baru saja masuk lubang barusan (checkPockets sudah
            -- menonaktifkan & menyembunyikannya di dalam updatePhysics) -- ganti
            -- jadi mode "taruh bola" alih-alih dibiarkan hilang permanen. Cukup
            -- dicek waktu phase BUKAN "place", supaya enterCuePlacement() tidak
            -- terus-menerus dipanggil ulang selagi memang sedang di mode itu.
            if state.phase ~= "place" then
                local cue = getCueBall()
                if cue and not cue.active then
                    enterCuePlacement()
                end
            end
            -- FREEBALL / BALL-IN-HAND (BARU): kalau onShotSettled (dipanggil di
            -- dalam updatePhysics barusan) menandai giliran pindah gara2 FOUL,
            -- masukin pemain/AI yang baru dapat giliran ke phase "place" supaya
            -- bisa naruh bola putih di mana saja sebelum nembak -- KECUALI kalau
            -- foulnya itu scratch (cue ball nonaktif), yang placement-nya sudah
            -- otomatis ditangani lewat enterCuePlacement() di blok tepat di atas
            -- (sudah sama2 "taruh di mana saja", jadi tidak perlu dobel).
            if state.pendingFreeBall then
                state.pendingFreeBall = false
                if state.phase ~= "place" then
                    local cue = getCueBall()
                    if cue and cue.active then
                        state.phase = "place"
                        state.charging = false
                        state.power = 0.0
                        state.meterValue = 0.0
                        if state.turn == "ai" then
                            notify("~y~[Billiards] Freeball! AI menaruh ulang bola putih.")
                        else
                            notify("~y~[Billiards] Freeball! Taruh bola putih di mana saja sebelum nembak.")
                        end
                    end
                end
            end
            -- RESTART OTOMATIS (BARU, sesuai diminta): kalau permainan barusan
            -- selesai (bola 9 masuk sah -- entah player MENANG atau AI yang
            -- menang/player KALAH), tunggu CFG.rackRestartDelay ms (biar notif
            -- menang/kalah di atas sempat kebaca), lalu rack baru otomatis
            -- dipasang lagi lewat setupRack() -- yang sekalian me-reset urutan
            -- bola (balik ke target bola 1), giliran (balik ke player), dst.
            -- Jadi baik menang maupun kalah, permainan SAMA-SAMA mulai dari
            -- awal lagi -- bukan berhenti total nunggu di layar menang.
            if state.gameWon and state.gameWonAt
                and (now() - state.gameWonAt) >= CFG.rackRestartDelay then
                setupRack()
            end
            if state.phase == "place" then
                drawPlacementMarker()
            else
                drawAimLine()
                -- Baris STATUS (giliran / menang-kalah) -- selalu di ATAS,
                -- dipisah dari bar meter & hint kontrol di bawah.
                if state.gameWon then
                    local winLabel = (state.winner == "ai") and "~r~AI MENANG!" or "~g~KAMU MENANG!"
                    drawStatusText(winLabel .. " ~w~Rack baru sebentar lagi...")
                else
                    local whoLabel = (state.turn == "ai") and "AI" or "Kamu"
                    drawStatusText(("Giliran %s -- bola nomor %d"):format(whoLabel, state.currentTarget))
                end
                -- Baris HINT kontrol -- selalu di BAWAH bar meter, cuma satu
                -- kali dipanggil di sini (bukan lagi dari dalam drawSwingMeter)
                -- supaya tidak pernah dobel/tabrakan sama teks lain.
                if state.phase == "meter" then
                    drawSwingMeter()
                    drawHintText("Tekan ~INPUT_FRONTEND_ACCEPT~ untuk mengayun!")
                end
            end
            -- TANDA BOLA TARGET (BARU, sesuai diminta): ditampilkan terpisah
            -- dari blok di atas supaya tetap kelihatan di fase "place" juga,
            -- bukan cuma pas "aim"/"meter" -- fungsinya sendiri sudah otomatis
            -- disembunyikan begitu game menang/kalah (lihat drawTargetBallMarker()).
            drawTargetBallMarker()
        else
            updateNearTable()
            if state.nearTable then
                -- disable control SEBELUM sempat dibaca minigame bawaan game,
                -- supaya prompt di sini yang menang, bukan minigame vanilla-nya.
                N.DISABLE_CONTROL_ACTION(0, CFG.interactControl, true)
                N.DISABLE_CONTROL_ACTION(0, CTRL_AIM_RIGHT, true)
                N.DISABLE_CONTROL_ACTION(0, CTRL_TALK, true) -- cegah ped "ngomong"/sapa pas panah kanan ditekan, sama kayak selagi main
                drawPrompt("Tekan ~INPUT_FRONTEND_RIGHT~ untuk main bilyar")
                if N.IS_DISABLED_CONTROL_JUST_PRESSED(0, CFG.interactControl)
                    or N.IS_DISABLED_CONTROL_JUST_PRESSED(0, CTRL_AIM_RIGHT) then
                    Billiards.Start()
                end
            end
        end
    end
    local function onFrame()
        -- pcall penting: kalau 1 native error (entity/handle sudah tidak valid),
        -- script tidak mati total, cuma skip 1 frame lalu lanjut lagi.
        local ok, err = pcall(tick)
        if not ok then
            notify("~r~[Billiards] error: " .. tostring(err))
        end
    end
    -- FIX CRASH SAAT TOGGLE OFF (REVISI FINAL): berdasarkan fuel_system.lua
    -- (contoh script yang TERBUKTI aman di-toggle di Velora), ketauan 2 hal:
    --   1) Velora MEMANGGIL onFrame() SENDIRI tiap frame secara otomatis --
    --      TIDAK PERLU (dan sebaiknya TIDAK) bikin CreateThread/while-loop
    --      manual sendiri kayak sebelumnya. Loop manual itu kemungkinan besar
    --      menyebabkan onFrame()/tick() kepanggil DOBEL tiap frame (sekali
    --      dari Velora, sekali dari loop manual) -- dobelnya delete/create
    --      entity yang memang sudah dicurigai jadi sumber crash.
    --   2) onShutdown() ADALAH hook resmi yang dipanggil Velora otomatis saat
    --      toggle off (TIDAK butuh AddEventHandler/onResourceStop -- itu bukan
    --      konsep yang dipakai Velora, jadi dihapus). TAPI di dalamnya TIDAK
    --      BOLEH ada DELETE_ENTITY -- persis seperti fuel_system.lua yang
    --      secara eksplisit menghindari DELETE_ENTITY di onShutdown karena
    --      terbukti jadi penyebab crash. Cukup detach/hide/freeze saja, sama
    --      seperti Billiards.Stop() yang sudah aman dipanggil berkali-kali.
    --
    -- Billiards.Cleanup() (versi lama yang manggil DELETE_ENTITY) SENGAJA
    -- TIDAK dipanggil lagi dari mana pun sekarang -- dibiarkan tetap ada di
    -- atas cuma buat jaga-jaga kalau suatu saat ADA bukti kuat/dokumentasi
    -- resmi dari Velora bahwa DELETE_ENTITY memang aman dipanggil di titik
    -- tertentu -- BUKAN untuk dipakai sekarang.
    local function onShutdown()
        local ok, err = pcall(Billiards.Stop)
        if not ok then
            notify("~r~[Billiards] error saat shutdown: " .. tostring(err))
        end
    end
    return { onFrame = onFrame, onShutdown = onShutdown }
end
----------------------------------------------------------------------
-- 3) DRAG RACE 201m  (drag_race_201m.lua)
----------------------------------------------------------------------
local function createDragRace()
    --[[
        ============================================================
         DRAG RACE 201 METER  (versi aman -- pola sama seperti billiards.lua)
        ============================================================
        Cara pakai:
        1. Datangi titik start (posisi & arah player saat menu dibuka
           jadi garis start; finish = 201 m searah hadap player).
        2. Dekat titik start -> tekan PANAH KANAN untuk membuka menu.
        3. Panah ATAS/BAWAH pilih kendaraan PLAYER, tombol X konfirmasi.
        4. Ulangi untuk kendaraan MUSUH.
        5. Hitung mundur 3-2-1 -> GO! -> balapan.
        6. Bulat/Circle (Backspace) atau ESC = batalkan / keluar.
        POLA AMAN (sama seperti billiards.lua):
        - TIDAK ada while-loop / N.WAIT di top-level. Velora memanggil
          onFrame() sendiri tiap frame; semua logika ada di tick() (state machine).
        - TIDAK ADA DELETE_ENTITY / DELETE_VEHICLE / DELETE_PED sama sekali.
          Kendaraan & ped musuh dibuat SEKALI lalu DISEMBUNYIKAN
          (SET_ENTITY_VISIBLE false + collision off + freeze) dan dipakai ulang
          di balapan berikutnya lewat pool.
        - Semua native dipanggil lewat ncall() -> kalau ada yang tidak ada di
          natives.lua, tidak crash.
        - onShutdown() hanya menyembunyikan/melepas, tidak menghapus.
    --]]
    local N = HubNative -- proxy native hub (input dipalsukan saat menu hub terbuka)
    DragRace = DragRace or {}
    ----------------------------------------------------------------
    -- SAFE HELPERS
    ----------------------------------------------------------------
    local function ncall(name, ...)
        if N and N[name] then return N[name](...) end
        return nil
    end
    local function notify(msg)
        if Velora and Velora.Print then Velora.Print(msg) end
    end
    local function ped()
        return ncall("PLAYER_PED_ID")
    end
    ----------------------------------------------------------------
    -- KONFIGURASI
    ----------------------------------------------------------------
    local CFG = {
        raceDistance  = 201.0,   -- meter (dipakai HANYA kalau finishPos = nil di bawah)
        useCurrentPos = false,   -- true = start di posisi player saat menu dibuka
        startPos      = { x = -2186.37549, y = -606.904541, z = 14.10511 }, -- dipakai jika useCurrentPos = false
        finishPos     = { x = -2328.40015, y = -748.825867, z = 14.10511 }, -- titik finish; kalau diisi, arah spawn & jarak balapan dihitung otomatis mengarah kesini (startHeading & raceDistance di atas diabaikan)
        -- Start & finish MUSUH (jalur sendiri, terpisah dari player). Dipakai kalau
        -- useCurrentPos = false. Isi nil (keduanya) untuk kembali ke jalur sejajar
        -- yang digeser sideOffset dari jalur player.
        enemyStartPos  = { x = -2183.27759, y = -610.002441, z = 14.10511 },
        enemyFinishPos = { x = -2325.09058, y = -752.1353,   z = 14.10511 },
        startHeading  = 0.0,     -- fallback kalau finishPos = nil (arah lintasan; 0 = hadap Utara, sesuaikan kalau perlu)
        triggerRadius = 5.0,     -- jarak maks dari titik start untuk memunculkan prompt
        startTextRadius = 30.0,  -- tulisan di titik start ("DRAG RACE / Panah Kanan...") baru muncul kalau player sudah sedekat ini (meter)
        cancelRadius  = 15.0,    -- kalau player menjauh segini selagi di menu -> batal
        sideOffset    = 4.0,     -- fallback: jarak jalur musuh di kiri player (dipakai kalau useCurrentPos = true / enemyStartPos & enemyFinishPos = nil)
        -- Gaya nyetir AI musuh: 33554432 = ForceStraightLine (lurus ke target, tanpa ikut node jalan)
        -- dan TANPA flag berhenti/menghindar (mobil, ped, objek, lampu merah), jadi musuh
        -- tidak belok-belok dan tetap gas walau player berhenti / ada halangan.
        enemyDriveStyle = 33554432,
        -- true = tiap frame arah musuh dikunci ke jalurnya (lurus, tidak belok-belok).
        -- Matikan (false) kalau motor musuh terasa aneh/goyang.
        enemyKeepStraight = false, -- (dimatikan: SET_ENTITY_HEADING tiap frame bikin motor goyang/melompat)
        -- true = musuh TIDAK PERNAH berhenti sebelum finish: kalau AI-nya berhenti/terganggu
        -- (kecepatan di bawah enemyStallSpeed), perintah nyetir diberi ulang. Kecepatan musuh
        -- SEPENUHNYA mengikuti handling kendaraannya (kecepatan maks estimasi model + percepatan
        -- mesin bawaan); TIDAK ada lagi dorongan kecepatan paksa.
        enemyNeverStop    = true,
        enemyStallSpeed   = 2.0,   -- m/s; di bawah ini (setelah 1,5 detik balapan) dianggap berhenti -> beri task ulang
        enemyKickAfterMs  = 1000,  -- macet selama ini walau task sudah diberi ulang -> dorongan kecil dari diam
        -- FIX macet dekat finish:
        -- enemyTargetExtra : target AI ditaruh sejauh ini MELEWATI finish. Dulu cuma 150 m, jadi AI mulai
        --                    "mengerem karena mau sampai tujuan" tepat di dekat garis finish -> kelihatan macet.
        -- enemyFinishZone  : dalam jarak segini sebelum finish, TIDAK ada notif/re-task macet lagi (re-task di sini
        --                    malah bikin motor berhenti sebentar). Kalau tetap melambat, cukup didorong pelan ke depan.
        enemyTargetExtra  = 1500.0,
        enemyFinishZone   = 45.0,
        -- true = cegah kendaraan musuh terbang/terlontar: kalau melayang lebih tinggi dari
        -- enemyMaxAirHeight (meter di atas tanah), laju naiknya dinolkan & ditarik turun.
        enemyNoFly        = true,
        enemyMaxAirHeight = 1.2,
        -- Siapa pun yang finish duluan -> balapan langsung selesai & pemenang ditampilkan.
        raceTimeoutMs = 60000,   -- balapan dibatalkan kalau lebih lama dari ini
        countdownMs   = 3000,
        modelLoadTimeoutMs = 10000, -- batas tunggu load model kendaraan/ped
        resultShowMs  = 8000,
        -- false = entity lokal (paling aman untuk trainer/executor)
        isNetwork = false,
        -- true = kirim log langkah-langkah ke Velora.Print (matikan kalau sudah stabil)
        debug = true,
        enemyPedModel = "a_m_y_skater_01",
        -- Semua kendaraan roda dua (kelas "Motorcycles") yang ada di GTA V / GTA
        -- Online, dikelompokkan per kategori supaya menu pemilihan lebih rapi
        -- (navigasi: ATAS/BAWAH pilih motor, KIRI/KANAN ganti kategori).
        vehicleCategories = {
            {
                name = "Sport Bike",
                vehicles = {
                    { label = "Akuma",              model = "akuma"      },
                    { label = "Bati 801RR",         model = "bati"       },
                    { label = "Bati 801",           model = "bati2"      },
                    { label = "Chimera",            model = "chimera"    },
                    { label = "Defiler",            model = "defiler"    },
                    { label = "FCR 1000",           model = "fcr"        },
                    { label = "FCR 1000 Custom",    model = "fcr2"       },
                    { label = "Innovation",         model = "innovation" },
                    { label = "Oppressor",          model = "oppressor"  },
                    { label = "Oppressor Mk II",    model = "oppressor2" },
                    { label = "PCJ-600",            model = "pcj"        },
                    { label = "Ruffian",            model = "ruffian"    },
                    { label = "Shotaro",            model = "shotaro"    },
                    { label = "Thrust",             model = "thrust"     },
                    { label = "Vader",              model = "vader"      },
                    { label = "Vindicator",         model = "vindicator" },
                    { label = "Vortex",             model = "vortex"     },
                },
            },
            {
                name = "Superbike",
                vehicles = {
                    { label = "Double-T",       model = "double"    },
                    { label = "Hakuchou",       model = "hakuchou"  },
                    { label = "Hakuchou Drag",  model = "hakuchou2" },
                },
            },
            {
                name = "Dirt Bike",
                vehicles = {
                    { label = "BF400",          model = "bf400"    },
                    { label = "Enduro",         model = "enduro"   },
                    { label = "Lectro",         model = "lectro"   },
                    { label = "Manchez",        model = "manchez"  },
                    { label = "Manchez Scout",  model = "manchez2" },
                    { label = "Sanchez",        model = "sanchez"  },
                    { label = "Sanchez Livery", model = "sanchez2" },
                    { label = "Stryder",        model = "stryder"  },
                },
            },
            {
                name = "Chopper",
                vehicles = {
                    { label = "Avarus",         model = "avarus"     },
                    { label = "Bagger",         model = "bagger"     },
                    { label = "Cliffhanger",    model = "cliffhanger" },
                    { label = "Daemon",         model = "daemon"     },
                    { label = "Daemon Custom",  model = "daemon2"    },
                    { label = "Diablous",       model = "diablous"   },
                    { label = "Diablous Custom", model = "diablous2" },
                    { label = "Gargoyle",       model = "gargoyle"   },
                    { label = "Nemesis",        model = "nemesis"    },
                    { label = "Nightblade",     model = "nightblade" },
                    { label = "Ratbike",        model = "ratbike"    },
                    { label = "Reever",         model = "reever"     },
                    { label = "Sanctus",        model = "sanctus"    },
                    { label = "Sovereign",      model = "sovereign"  },
                    { label = "Wolfsbane",      model = "wolfsbane"  },
                    { label = "Zombie Bobber",  model = "zombiea"    },
                    { label = "Zombie Chopper", model = "zombieb"    },
                },
            },
            {
                name = "Deathbike (Arena)",
                vehicles = {
                    { label = "Deathbike (Arena War)",    model = "deathbike"  },
                    { label = "Deathbike (Future Shock)", model = "deathbike2" },
                    { label = "Deathbike (Nightmare)",    model = "deathbike3" },
                },
            },
            {
                name = "Standard",
                vehicles = {
                    { label = "Carbon RS",   model = "carbonrs" },
                    { label = "Esskey",      model = "esskey"   },
                    { label = "Hexer",       model = "hexer"    },
                    { label = "Police Bike", model = "policeb"  },
                },
            },
            {
                name = "Moped",
                vehicles = {
                    { label = "Faggio Sport", model = "faggio2" },
                    { label = "Faggio Mod",   model = "faggio3" },
                },
            },
        },
        hud = {
            statusX = 0.5, statusY = 0.06, statusScale = 0.6,
            hintX   = 0.5, hintY   = 0.93, hintScale   = 0.38,
        },
    }
    -- Kontrol (nilai sama seperti billiards.lua yang sudah terbukti jalan)
    local CTRL_UP         = 172
    local CTRL_DOWN       = 173
    local CTRL_LEFT       = 174
    local CTRL_RIGHT      = 175 -- buka menu (dekat titik start)
    local CTRL_CONFIRM    = 201 -- X (PS) / A (Xbox) / Enter -> konfirmasi pilihan kendaraan
    local CTRL_TALK       = 52  -- cegah ped "ngomong" saat panah kanan ditekan
    local CTRL_PHONE      = 27  -- cegah HP kebuka (172 dipakai navigasi)
    local CTRL_CHAR_WHEEL = 19
    local CTRL_BACK       = 200 -- Circle / Backspace
    local CTRL_EXIT       = 202 -- ESC (fallback)
    -- Kontrol radio kendaraan (dimatikan selama pemilihan kendaraan)
    local CTRL_RADIO_NEXT       = 81
    local CTRL_RADIO_PREV       = 82
    local CTRL_RADIO_TRACK_NEXT = 83
    local CTRL_RADIO_TRACK_PREV = 84
    local CTRL_RADIO_WHEEL      = 85 -- tahan panah kiri (gamepad) / Q -> buka radio wheel
    local CTRL_HEADLIGHT        = 74 -- panah kanan (gamepad) / H -> nyalakan lampu kendaraan
    ----------------------------------------------------------------
    -- STATE
    ----------------------------------------------------------------
    local state = {
        phase = "idle", -- idle | menuPlayer | menuEnemy | countdown | racing | finished
        startReady = false,
        start   = { x = 0.0, y = 0.0, z = 0.0 },
        heading = 0.0,
        fwdX = 0.0, fwdY = 1.0,
        raceDistance = 201.0, -- diisi ulang di setupStartFinish(); pakai ini, BUKAN CFG.raceDistance, buat cek finish
        driveTarget = { x = 0.0, y = 0.0, z = 0.0 },
        enemyDriveTarget = { x = 0.0, y = 0.0, z = 0.0 }, -- target AI musuh (diisi di setupStartFinish)
        enemyStart = { x = 0.0, y = 0.0, z = 0.0 },       -- posisi start musuh (diisi di setupStartFinish)
        enemyHeading = 0.0,
        enemyFwdX = 0.0, enemyFwdY = 1.0,
        enemyRaceDistance = 201.0,
        menuCategory = 1,
        menuIndex    = 1,
        playerChoice = nil,
        enemyChoice  = nil,
        playerUsesOwnVeh   = false, -- true kalau player datang sambil naik motor -> skip menu pemilihan player
        playerOwnVehHandle = nil,
        lockEnt     = nil,   -- entity yang dibekukan selama pemilihan kendaraan (ped / motor yang dinaiki)
        radioLocked = false, -- true = kontrol radio user sedang dimatikan
        playerVeh = nil,
        enemyVeh  = nil,
        enemyPed  = nil,
        countdownStart = 0,
        raceStart      = 0,
        playerDone     = false,
        enemyDone      = false,
        playerTime     = nil,
        enemyTime      = nil,
        resultUntil    = 0,
        errorCount = 0,
        lastErr    = nil,
        lastErrAt  = 0,
    }
    -- POOL: objek dibuat SEKALI lalu dipakai ulang, TIDAK PERNAH dihapus.
    local pool = {
        vehicles = {},   -- ["player:bati2"] = handle
        enemyPed = nil,
    }
    ----------------------------------------------------------------
    -- UTIL
    ----------------------------------------------------------------
    local function now()
        return ncall("GET_GAME_TIMER") or 0
    end
    local function dbg(msg)
        if CFG.debug then notify("~b~[DragRace] " .. tostring(msg)) end
    end
    -- Native bisa mengembalikan true/false ATAU 1/0 -- samakan.
    local function truthy(v)
        if v == true then return true end
        if type(v) == "number" then return v ~= 0 end
        return false
    end
    local function exists(ent)
        if not ent or ent == 0 then return false end
        local r = ncall("DOES_ENTITY_EXIST", ent)
        if r == nil then return true end -- native tidak tersedia -> anggap handle valid
        return truthy(r)
    end
    -- GET_ENTITY_COORDS bisa 3 angka / tabel / vector -- semua ditangani,
    -- dan mengembalikan nil (bukan error) kalau tidak tersedia.
    local function getCoords(entity)
        if not entity then return nil end
        local a, b, c = ncall("GET_ENTITY_COORDS", entity, true)
        if type(a) == "number" and type(b) == "number" and type(c) == "number" then
            return a, b, c
        end
        if type(a) == "table" then
            local x, y, z = a.x or a[1], a.y or a[2], a.z or a[3]
            if type(x) == "number" and type(y) == "number" and type(z) == "number" then
                return x, y, z
            end
        end
        return nil
    end
    local function dist3(x1, y1, z1, x2, y2, z2)
        local dx, dy, dz = x1 - x2, y1 - y2, z1 - z2
        return math.sqrt(dx * dx + dy * dy + dz * dz)
    end
    -- Heading GTA: 0 = utara (+Y), bertambah berlawanan arah jarum jam.
    -- Pakai math.* (radian), BUKAN native SIN/COS (native itu pakai derajat).
    local function forwardOffset(x, y, heading, distance)
        local rad = math.rad(heading)
        return x - math.sin(rad) * distance, y + math.cos(rad) * distance
    end
    -- atan2 yang aman lintas versi Lua (5.1 tidak punya math.atan2 -> tergantung
    -- native env; 5.3+ math.atan menerima 2 argumen). Dipakai buat hitung
    -- heading arah start -> finish.
    local function atan2(y, x)
        if math.atan2 then return math.atan2(y, x) end
        local ok, r = pcall(math.atan, y, x)
        if ok and type(r) == "number" then return r end
        if x > 0 then return math.atan(y / x)
        elseif x < 0 and y >= 0 then return math.atan(y / x) + math.pi
        elseif x < 0 and y < 0 then return math.atan(y / x) - math.pi
        elseif x == 0 and y > 0 then return math.pi / 2
        elseif x == 0 and y < 0 then return -math.pi / 2
        else return 0.0 end
    end
    -- Jarak yang sudah ditempuh dari garis start, searah balapan.
    local function raceProgress(x, y)
        return (x - state.start.x) * state.fwdX + (y - state.start.y) * state.fwdY
    end
    ----------------------------------------------------------------
    -- TEKS
    ----------------------------------------------------------------
    local function drawTextAt(msg, x, y, scale, r, g, b, a)
        if msg == nil then return end
        if JISUNG_ICONS and JISUNG_ICONS.line(tostring(msg), x, y, scale, r or 255, g or 255, b or 255, a or 255, 0, "center") then return end
        if not (N.BEGIN_TEXT_COMMAND_DISPLAY_TEXT and N.END_TEXT_COMMAND_DISPLAY_TEXT) then return end
        ncall("SET_TEXT_FONT", 0)
        ncall("SET_TEXT_SCALE", scale, scale)
        ncall("SET_TEXT_COLOUR", r or 255, g or 255, b or 255, a or 255)
        ncall("SET_TEXT_OUTLINE")
        ncall("SET_TEXT_CENTRE", true)
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", tostring(msg))
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", x, y)
    end
    local function drawStatus(msg, r, g, b)
        drawTextAt(msg, CFG.hud.statusX, CFG.hud.statusY, CFG.hud.statusScale, r, g, b, 255)
    end
    local function drawHint(msg)
        drawTextAt(msg, CFG.hud.hintX, CFG.hud.hintY, CFG.hud.hintScale, 255, 255, 255, 220)
    end
    -- Marker 3D di dunia (dipakai buat nandain titik start). type 2 = "thick
    -- chevron up" (bentuk panah). Aman lewat ncall -- kalau native tidak ada,
    -- cukup tidak menggambar apa-apa.
    local function drawMarkerAt(x, y, z, mtype, r, g, b, a, sx, sy, sz)
        if not N.DRAW_MARKER then return end
        ncall(
            "DRAW_MARKER", mtype,
            x, y, z,
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            sx, sy, sz,
            r, g, b, a,
            false, false, 2, false, nil, nil, false
        )
    end
    -- Teks yang "nempel" di titik dunia tertentu (bukan di layar) lewat
    -- SET_DRAW_ORIGIN, supaya kelihatan dari jauh sebelum masuk triggerRadius.
    local function drawWorldText(x, y, z, msg, scale, r, g, b, a)
        if not (N.SET_DRAW_ORIGIN and N.CLEAR_DRAW_ORIGIN) then return end
        ncall("SET_DRAW_ORIGIN", x, y, z, 0)
        drawTextAt(msg, 0.0, 0.0, scale, r, g, b, a)
        ncall("CLEAR_DRAW_ORIGIN")
    end
    -- Jarak yang sudah ditempuh musuh dari start musuh, searah jalur musuh.
    local function enemyProgress(x, y)
        return (x - state.enemyStart.x) * state.enemyFwdX + (y - state.enemyStart.y) * state.enemyFwdY
    end
    -- Marker + teks panah kanan di titik start, dipanggil tiap frame selagi
    -- idle supaya kelihatan dari jauh (bukan cuma pas sudah dekat).
    local function drawStartMarker()
        local s = state.start
        drawMarkerAt(s.x, s.y, s.z - 0.9, 2, 60, 200, 255, 200, 1.0, 1.0, 1.0)
        -- Tulisan hanya digambar kalau player sudah dekat (marker tetap kelihatan dari jauh).
        local px, py, pz = getCoords(ped())
        if px then
            local dx, dy, dz = px - s.x, py - s.y, pz - s.z
            local r = CFG.startTextRadius or 30.0
            if dx * dx + dy * dy + dz * dz <= r * r then
                drawWorldText(s.x, s.y, s.z + 1.1, "~b~DRAG RACE~w~\n~y~~INPUT_FRONTEND_RIGHT~~w~ untuk mulai", 0.35, 255, 255, 255, 255)
            end
        end
    end
    -- Marker garis finish (bendera kotak-kotak) di CFG.finishPos, dipanggil
    -- selagi balapan berlangsung supaya kelihatan dari jauh titik akhirnya.
    local function drawFinishMarker()
        local f = CFG.finishPos
        if not f then return end
        drawMarkerAt(f.x, f.y, f.z - 0.9, 4, 255, 210, 0, 200, 2.0, 2.0, 1.0)
        if not CFG.useCurrentPos and CFG.enemyFinishPos then
            local ef = CFG.enemyFinishPos
            drawMarkerAt(ef.x, ef.y, ef.z - 0.9, 4, 255, 210, 0, 200, 2.0, 2.0, 1.0)
        end
        drawWorldText(f.x, f.y, f.z + 1.1, "~y~FINISH", 0.5, 255, 255, 255, 255)
    end
    ----------------------------------------------------------------
    -- KONTROL
    ----------------------------------------------------------------
    local function disableControls(list)
        for _, c in ipairs(list) do
            ncall("DISABLE_CONTROL_ACTION", 0, c, true)
        end
    end
    local MENU_CONTROLS = {
        CTRL_UP, CTRL_DOWN, CTRL_LEFT, CTRL_RIGHT, CTRL_CONFIRM, CTRL_TALK,
        CTRL_PHONE, CTRL_CHAR_WHEEL, CTRL_BACK, 24, 25, 37, 140, 142,
        -- radio kendaraan
        CTRL_RADIO_NEXT, CTRL_RADIO_PREV, CTRL_RADIO_TRACK_NEXT, CTRL_RADIO_TRACK_PREV, CTRL_RADIO_WHEEL,
        -- lampu kendaraan (panah kanan)
        CTRL_HEADLIGHT,
        -- gerak player (jalan/lari/loncat/naik-turun kendaraan/gas/rem/setir)
        30, 31, 32, 33, 34, 35, 21, 22, 23, 75, 71, 72, 76, 63, 64,
    }
    local RACE_CONTROLS = { CTRL_PHONE, CTRL_BACK }
    local IDLE_CONTROLS = { CTRL_RIGHT, CTRL_TALK, CTRL_HEADLIGHT }
    local function pressed(control)
        return truthy(ncall("IS_DISABLED_CONTROL_JUST_PRESSED", 0, control))
    end
    ----------------------------------------------------------------
    -- SHOW / HIDE (pengganti DELETE)
    ----------------------------------------------------------------
    local function hideEntity(ent)
        if exists(ent) then
            ncall("SET_ENTITY_VISIBLE", ent, false, false)
            ncall("SET_ENTITY_COLLISION", ent, false, false)
            ncall("FREEZE_ENTITY_POSITION", ent, true)
        end
    end
    local function showEntity(ent)
        if exists(ent) then
            ncall("SET_ENTITY_VISIBLE", ent, true, false)
            ncall("SET_ENTITY_COLLISION", ent, true, true)
        end
    end
    ----------------------------------------------------------------
    -- KUNCI PLAYER SAAT PEMILIHAN KENDARAAN
    ----------------------------------------------------------------
    -- Selama menu pemilihan (player/musuh) & loading model: player DIAM di tempat
    -- (ped dibekukan; kalau lagi naik motor, motornya yang dibekukan) dan radio
    -- kendaraan dimatikan (panah kiri / tahan panah kiri tidak membuka radio).
    -- Dilepas otomatis begitu fase itu selesai (lihat tick()).
    local function setPlayerLock(on)
        if on then
            local p = ped()
            if not p then return end
            local veh = ncall("GET_VEHICLE_PED_IS_IN", p, false)
            local target = exists(veh) and veh or p
            if state.lockEnt ~= target then
                if state.lockEnt and exists(state.lockEnt) then
                    ncall("FREEZE_ENTITY_POSITION", state.lockEnt, false)
                end
                ncall("SET_ENTITY_VELOCITY", target, 0.0, 0.0, 0.0)
                state.lockEnt = target
            end
            ncall("FREEZE_ENTITY_POSITION", target, true)
            if not state.radioLocked then
                ncall("SET_USER_RADIO_CONTROL_ENABLED", false)
                state.radioLocked = true
            end
            ncall("HIDE_HUD_COMPONENT_THIS_FRAME", 16) -- sembunyikan radio wheel
            return
        end
        if state.lockEnt then
            if exists(state.lockEnt) then
                ncall("FREEZE_ENTITY_POSITION", state.lockEnt, false)
            end
            state.lockEnt = nil
        end
        if state.radioLocked then
            ncall("SET_USER_RADIO_CONTROL_ENABLED", true)
            state.radioLocked = false
        end
    end
    ----------------------------------------------------------------
    -- BERHENTI OTOMATIS DI FINISH
    ----------------------------------------------------------------
    -- Dipanggil pas kendaraan (player atau musuh) baru saja melewati garis
    -- finish: lepas task AI (kalau ada), matikan laju, lalu freeze biar
    -- benar-benar berhenti di tempat (bukan ngelewat terus ke driveTarget).
    local function stopVehicleAtFinish(vehHandle, pedHandle)
        if not exists(vehHandle) then return end
        if pedHandle and exists(pedHandle) then
            ncall("CLEAR_PED_TASKS_IMMEDIATELY", pedHandle)
        end
        ncall("SET_VEHICLE_FORWARD_SPEED", vehHandle, 0.0)
        ncall("SET_ENTITY_VELOCITY", vehHandle, 0.0, 0.0, 0.0)
        ncall("FREEZE_ENTITY_POSITION", vehHandle, true)
    end
    ----------------------------------------------------------------
    -- HELM (otomatis dipakai saat naik motor balapan)
    ----------------------------------------------------------------
    -- true  = ped diizinkan pakai helm (native ini yang bikin ped otomatis
    --         pasang helm saat naik motor, sama seperti kelakuan default GTA V)
    -- flag 36 (PedConfigFlag) = jangan lepas helm otomatis (misal kena senggol)
    local function setHelmet(pedHandle, on)
        if not exists(pedHandle) then return end
        ncall("SET_PED_HELMET", pedHandle, on)
        ncall("SET_PED_CONFIG_FLAG", pedHandle, 36, on)
    end
    ----------------------------------------------------------------
    -- MODEL / POOL
    ----------------------------------------------------------------
    local function requestModel(hash)
        if hash then ncall("REQUEST_MODEL", hash) end
    end
    local function modelReady(hash)
        return hash ~= nil and truthy(ncall("HAS_MODEL_LOADED", hash))
    end
    -- Cari entry {label, model} di CFG.vehicleCategories yang hash model-nya
    -- sama dengan hash yang dikasih (dipakai buat kenali motor yang lagi
    -- dipakai player). Return nil kalau tidak ketemu (motor di luar daftar).
    local function findVehicleChoiceByHash(hash)
        if not hash then return nil end
        for _, cat in ipairs(CFG.vehicleCategories) do
            for _, v in ipairs(cat.vehicles) do
                if ncall("GET_HASH_KEY", v.model) == hash then
                    return v
                end
            end
        end
        return nil
    end
    -- Beberapa kombinasi argumen dicoba (beda versi natives.lua / mode network).
    local function createVehicleTry(hash, x, y, z, heading)
        local net = CFG.isNetwork
        local attempts = {
            { net,     false, false },
            { not net, false, false },
            { true,    true,  false },
        }
        for i, a in ipairs(attempts) do
            local veh = ncall("CREATE_VEHICLE", hash, x, y, z, heading, a[1], a[2], a[3])
            dbg("CREATE_VEHICLE percobaan " .. i .. " -> " .. tostring(veh))
            if exists(veh) then return veh end
        end
        return nil
    end
    local function createPedTry(hash, x, y, z, heading)
        local net = CFG.isNetwork
        local attempts = {
            { net,     false },
            { not net, false },
            { true,    true  },
        }
        for i, a in ipairs(attempts) do
            local pd = ncall("CREATE_PED", 26, hash, x, y, z, heading, a[1], a[2])
            dbg("CREATE_PED percobaan " .. i .. " -> " .. tostring(pd))
            if exists(pd) then return pd end
        end
        return nil
    end
    -- Ambil kendaraan dari pool (buat baru hanya kalau belum pernah ada).
    -- Kendaraan dibiarkan FREEZE sampai "GO!". Return: handle, atau nil + alasan.
    local function getVehicle(slot, modelName, x, y, z, heading)
        local key = slot .. ":" .. modelName
        local veh = pool.vehicles[key]
        if exists(veh) and not truthy(ncall("IS_ENTITY_DEAD", veh)) then
            dbg("pakai ulang " .. key)
            ncall("FREEZE_ENTITY_POSITION", veh, true)
            ncall("SET_ENTITY_COORDS", veh, x, y, z, false, false, false, false)
            ncall("SET_ENTITY_HEADING", veh, heading)
            ncall("SET_ENTITY_VELOCITY", veh, 0.0, 0.0, 0.0)
            ncall("SET_VEHICLE_FIXED", veh)
            ncall("SET_VEHICLE_ON_GROUND_PROPERLY", veh, 5.0)
            ncall("SET_VEHICLE_ENGINE_ON", veh, true, true, false)
            showEntity(veh)
            return veh
        end
        local hash = ncall("GET_HASH_KEY", modelName)
        dbg("buat baru " .. key .. " (hash " .. tostring(hash) .. ")")
        if not modelReady(hash) then
            return nil, "model '" .. modelName .. "' belum ter-load"
        end
        veh = createVehicleTry(hash, x, y, z, heading)
        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hash)
        if not veh then
            return nil, "CREATE_VEHICLE '" .. modelName .. "' tidak menghasilkan entity"
        end
        ncall("SET_VEHICLE_ON_GROUND_PROPERLY", veh, 5.0)
        ncall("SET_VEHICLE_ENGINE_ON", veh, true, true, false)
        pool.vehicles[key] = veh
        return veh
    end
    local function getEnemyPed(x, y, z)
        local pd = pool.enemyPed
        if exists(pd) then
            ncall("FREEZE_ENTITY_POSITION", pd, false)
            ncall("SET_ENTITY_COLLISION", pd, true, true)
            ncall("SET_ENTITY_VISIBLE", pd, true, false)
            ncall("SET_ENTITY_COORDS", pd, x, y, z + 1.0, false, false, false, false)
            return pd
        end
        local hash = ncall("GET_HASH_KEY", CFG.enemyPedModel)
        if not modelReady(hash) then
            return nil, "model ped '" .. CFG.enemyPedModel .. "' belum ter-load"
        end
        pd = createPedTry(hash, x, y, z + 1.0, state.heading)
        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hash)
        if not pd then
            return nil, "CREATE_PED tidak menghasilkan entity"
        end
        ncall("SET_ENTITY_INVINCIBLE", pd, true)
        ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", pd, true)
        ncall("SET_PED_CAN_BE_KNOCKED_OFF_VEHICLE", pd, 1) -- 1 = tidak pernah jatuh dari motor
        pool.enemyPed = pd
        return pd
    end
    ----------------------------------------------------------------
    -- SETUP START / FINISH
    ----------------------------------------------------------------
    local function setupStartFinish()
        if CFG.useCurrentPos then
            local x, y, z = getCoords(ped())
            if not x then return false end
            state.start.x, state.start.y, state.start.z = x, y, z
            local h = ncall("GET_ENTITY_HEADING", ped())
            state.heading = (type(h) == "number") and h or 0.0
        else
            state.start.x, state.start.y, state.start.z = CFG.startPos.x, CFG.startPos.y, CFG.startPos.z
            state.heading = CFG.startHeading
        end
        if not CFG.useCurrentPos and CFG.finishPos then
            -- Ada finishPos tetap -> hitung arah spawn & jarak balapan langsung
            -- mengarah dari start ke finish (menimpa startHeading & raceDistance).
            local dx = CFG.finishPos.x - state.start.x
            local dy = CFG.finishPos.y - state.start.y
            state.raceDistance = math.sqrt(dx * dx + dy * dy)
            state.heading = math.deg(atan2(-dx, dy))
        else
            state.raceDistance = CFG.raceDistance
        end
        local rad = math.rad(state.heading)
        state.fwdX, state.fwdY = -math.sin(rad), math.cos(rad)
        -- Target AI sengaja 150 m melewati finish supaya tidak mengerem sebelum garis.
        local far = state.raceDistance + (CFG.enemyTargetExtra or 1500.0)
        state.driveTarget.x = state.start.x + state.fwdX * far
        state.driveTarget.y = state.start.y + state.fwdY * far
        state.driveTarget.z = state.start.z
        -- Start, arah & jarak MUSUH. Kalau enemyStartPos & enemyFinishPos diisi, musuh
        -- punya jalur sendiri (start -> finish musuh). Kalau tidak, jalur sejajar player
        -- yang digeser CFG.sideOffset ke kiri.
        local es = state.enemyStart
        if not CFG.useCurrentPos and CFG.enemyStartPos and CFG.enemyFinishPos then
            es.x, es.y, es.z = CFG.enemyStartPos.x, CFG.enemyStartPos.y, CFG.enemyStartPos.z
            local edx = CFG.enemyFinishPos.x - es.x
            local edy = CFG.enemyFinishPos.y - es.y
            state.enemyRaceDistance = math.sqrt(edx * edx + edy * edy)
            state.enemyHeading = math.deg(atan2(-edx, edy))
        else
            es.x, es.y = forwardOffset(state.start.x, state.start.y, state.heading + 90.0, CFG.sideOffset)
            es.z = state.start.z
            state.enemyRaceDistance = state.raceDistance
            state.enemyHeading = state.heading
        end
        local erad = math.rad(state.enemyHeading)
        state.enemyFwdX, state.enemyFwdY = -math.sin(erad), math.cos(erad)
        -- Target AI musuh: lurus dari start musuh lewat finish musuh, +150 m supaya tidak mengerem.
        local efar = state.enemyRaceDistance + (CFG.enemyTargetExtra or 1500.0)
        state.enemyDriveTarget.x = es.x + state.enemyFwdX * efar
        state.enemyDriveTarget.y = es.y + state.enemyFwdY * efar
        state.enemyDriveTarget.z = es.z
        state.startReady = true
        return true
    end
    ----------------------------------------------------------------
    -- AKHIRI / BATALKAN BALAPAN (hide saja, TIDAK delete)
    ----------------------------------------------------------------
    local function endRace()
        setPlayerLock(false)
        local p = ped()
        if state.playerUsesOwnVeh then
            -- Motor sendiri -- JANGAN hide/freeze permanen & jangan paksa
            -- player turun, cukup lepas freeze balapan biar normal lagi.
            if exists(state.playerVeh) then
                ncall("FREEZE_ENTITY_POSITION", state.playerVeh, false)
                showEntity(state.playerVeh)
            end
        else
            -- Keluarkan player dari kendaraan pool lalu kembalikan ke titik start.
            if exists(state.playerVeh) and truthy(ncall("IS_PED_IN_VEHICLE", p, state.playerVeh, false)) then
                ncall("CLEAR_PED_TASKS_IMMEDIATELY", p)
                ncall("SET_ENTITY_COORDS", p, state.start.x, state.start.y, state.start.z, false, false, false, false)
            end
            hideEntity(state.playerVeh)
        end
        -- Lepas helm & kembalikan ke kelakuan normal (tidak dipaksa lagi).
        setHelmet(p, false)
        if exists(state.enemyPed) then
            ncall("CLEAR_PED_TASKS_IMMEDIATELY", state.enemyPed)
            hideEntity(state.enemyPed)
        end
        hideEntity(state.enemyVeh)
        state.playerVeh, state.enemyVeh, state.enemyPed = nil, nil, nil
        state.playerUsesOwnVeh, state.playerOwnVehHandle = false, nil
        state.playerDone, state.enemyDone = false, false
        state.playerTime, state.enemyTime = nil, nil
        state.phase = "idle"
    end
    function DragRace.Stop()
        if state.phase == "idle" then return end
        endRace()
        notify("~b~[DragRace] Dihentikan.")
    end
    ----------------------------------------------------------------
    -- SIAPKAN BALAPAN
    ----------------------------------------------------------------
    local function prepareRace()
        local p = ped()
        local s = state.start
        dbg("siapkan kendaraan player")
        local pv, why
        if state.playerUsesOwnVeh and exists(state.playerOwnVehHandle) then
            -- Pakai motor yang sudah ditumpangi player -- cukup posisikan
            -- ulang ke garis start & arah finish, tidak perlu spawn baru.
            pv = state.playerOwnVehHandle
            ncall("SET_ENTITY_COORDS", pv, s.x, s.y, s.z + 0.3, false, false, false, false)
            ncall("SET_ENTITY_HEADING", pv, state.heading)
            ncall("SET_ENTITY_VELOCITY", pv, 0.0, 0.0, 0.0)
            ncall("SET_VEHICLE_FIXED", pv)
            ncall("SET_VEHICLE_ON_GROUND_PROPERLY", pv, 5.0)
            ncall("SET_VEHICLE_ENGINE_ON", pv, true, true, false)
            showEntity(pv)
        else
            pv, why = getVehicle("player", state.playerChoice.model, s.x, s.y, s.z + 0.3, state.heading)
            if not pv then return false, "kendaraan player: " .. tostring(why) end
        end
        local es = state.enemyStart
        local ex, ey = es.x, es.y
        dbg("siapkan kendaraan musuh")
        local ev, why2 = getVehicle("enemy", state.enemyChoice.model, ex, ey, es.z + 0.3, state.enemyHeading)
        if not ev then
            if not state.playerUsesOwnVeh then hideEntity(pv) end
            return false, "kendaraan musuh: " .. tostring(why2)
        end
        dbg("siapkan ped musuh")
        local ep, why3 = getEnemyPed(ex, ey, es.z)
        if not ep then
            if not state.playerUsesOwnVeh then hideEntity(pv) end
            hideEntity(ev)
            return false, "ped musuh: " .. tostring(why3)
        end
        state.playerVeh, state.enemyVeh, state.enemyPed = pv, ev, ep
        -- PENTING: flag helm harus dipasang SEBELUM ped dimasukkan ke motor.
        -- Kalau dipasang SESUDAH naik, game tidak selalu memunculkan helm-nya
        -- (soalnya SET_PED_INTO_VEHICLE itu "teleport" instan, bukan animasi
        -- naik motor biasa yang biasanya memicu pemasangan helm otomatis).
        setHelmet(p, true)
        setHelmet(ep, true)
        ncall("CLEAR_PED_TASKS_IMMEDIATELY", ep)
        ncall("SET_PED_INTO_VEHICLE", ep, ev, -1)
        ncall("SET_PED_INTO_VEHICLE", p, pv, -1)
        -- Dipasang ulang sesudah naik juga, buat jaga-jaga.
        setHelmet(p, true)
        setHelmet(ep, true)
        ncall("FREEZE_ENTITY_POSITION", pv, true)
        ncall("FREEZE_ENTITY_POSITION", ev, true)
        state.countdownStart = now()
        state.phase = "countdown"
        dbg("countdown mulai")
        return true
    end
    -- Load model NON-BLOCKING: REQUEST_MODEL diulang tiap frame sampai siap
    -- (tidak bergantung pada WAIT()), lalu baru kendaraan dibuat.
    local function startLoading()
        -- Kalau player pakai motor sendiri, modelnya sudah ada/ter-load --
        -- tidak perlu di-request lagi (hashPlayer = nil -> requestModel/modelReady
        -- otomatis melewatinya, lihat requestModel() & updateLoading()).
        state.hashPlayer = (not state.playerUsesOwnVeh) and ncall("GET_HASH_KEY", state.playerChoice.model) or nil
        state.hashEnemy  = ncall("GET_HASH_KEY", state.enemyChoice.model)
        state.hashPed    = ncall("GET_HASH_KEY", CFG.enemyPedModel)
        state.loadStart  = now()
        state.phase = "loading"
        dbg("memuat model...")
    end
    local function releaseModels()
        if state.hashPlayer then ncall("SET_MODEL_AS_NO_LONGER_NEEDED", state.hashPlayer) end
        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", state.hashEnemy)
        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", state.hashPed)
    end
    local function updateLoading()
        disableControls(MENU_CONTROLS)
        if pressed(CTRL_BACK) or pressed(CTRL_EXIT) then
            state.phase = "idle"
            return
        end
        requestModel(state.hashPlayer)
        requestModel(state.hashEnemy)
        requestModel(state.hashPed)
        drawStatus("Memuat model kendaraan...", 255, 255, 255)
        local okP = state.playerUsesOwnVeh or modelReady(state.hashPlayer)
        local okE, okD = modelReady(state.hashEnemy), modelReady(state.hashPed)
        if okP and okE and okD then
            setPlayerLock(false) -- lepas kunci dulu; prepareRace() yang freeze kendaraan buat countdown
            local ok, why = prepareRace()
            releaseModels()
            if not ok then
                notify("~r~[DragRace] Gagal menyiapkan balapan -- " .. tostring(why))
                endRace()
            end
            return
        end
        if now() - state.loadStart > CFG.modelLoadTimeoutMs then
            local bad = {}
            if not okP then bad[#bad + 1] = state.playerChoice.model end
            if not okE then bad[#bad + 1] = state.enemyChoice.model end
            if not okD then bad[#bad + 1] = CFG.enemyPedModel end
            notify("~r~[DragRace] Model tidak ter-load (timeout): " .. table.concat(bad, ", "))
            releaseModels()
            state.phase = "idle"
        end
    end
    -- Beri (atau beri ulang) perintah nyetir ke musuh: lurus ke target di jalurnya.
    local function giveEnemyDriveTask()
        if not (exists(state.enemyVeh) and exists(state.enemyPed)) then return end
        local hash = ncall("GET_ENTITY_MODEL", state.enemyVeh)
        local maxSpeed = ncall("GET_VEHICLE_MODEL_ESTIMATED_MAX_SPEED", hash)
        if type(maxSpeed) ~= "number" or maxSpeed <= 0 then maxSpeed = 60.0 end
        state.enemyTopSpeed = maxSpeed
        ncall("SET_DRIVER_ABILITY", state.enemyPed, 1.0)
        ncall("SET_DRIVER_AGGRESSIVENESS", state.enemyPed, 1.0)
        ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", state.enemyPed, true)
        local style = CFG.enemyDriveStyle or 33554432
        local tg = state.enemyDriveTarget
        if N.TASK_VEHICLE_DRIVE_TO_COORD then
            ncall("TASK_VEHICLE_DRIVE_TO_COORD",
                state.enemyPed, state.enemyVeh,
                tg.x, tg.y, tg.z,
                maxSpeed, 1.0, hash, style, 5.0, 1.0)
        else
            ncall("TASK_VEHICLE_DRIVE_TO_COORD_LONGRANGE",
                state.enemyPed, state.enemyVeh,
                tg.x, tg.y, tg.z,
                maxSpeed, style, 5.0)
        end
        -- Jangan sampai task dibuang gara-gara event sementara (mis. player lewat dekat).
        ncall("SET_PED_KEEP_TASK", state.enemyPed, true)
        state.enemyRetaskAt = now()
    end
    local function beginRace()
        dbg("GO!")
        ncall("FREEZE_ENTITY_POSITION", state.playerVeh, false)
        ncall("FREEZE_ENTITY_POSITION", state.enemyVeh, false)
        if exists(state.enemyVeh) and exists(state.enemyPed) then
            giveEnemyDriveTask()
        end
        state.raceStart  = now()
        state.enemyStallSince = nil
        state.playerDone, state.enemyDone = false, false
        state.playerTime, state.enemyTime = nil, nil
        state.phase = "racing"
    end
    ----------------------------------------------------------------
    -- UPDATE PER PHASE
    ----------------------------------------------------------------
    local function formatTime(ms)
        return string.format("%.2f detik", (ms or 0) / 1000.0)
    end
    local function updateIdle()
        if not state.startReady then
            if not setupStartFinish() then return end
        end
        drawStartMarker()
        local x, y, z = getCoords(ped())
        if not x then return end
        local d = dist3(x, y, z, state.start.x, state.start.y, state.start.z)
        if d > CFG.triggerRadius then return end
        disableControls(IDLE_CONTROLS)
        drawHint("Tekan ~INPUT_FRONTEND_RIGHT~ untuk mulai Drag Race " .. math.floor(state.raceDistance) .. "m")
        if pressed(CTRL_RIGHT) then
            setupStartFinish() -- titik start = posisi & arah player sekarang
            state.menuCategory = 1
            state.menuIndex = 1
            local p = ped()
            local currentVeh = ncall("GET_VEHICLE_PED_IS_IN", p, false)
            if exists(currentVeh) then
                -- Player datang sambil naik motor -> pakai motor itu, skip
                -- menu pemilihan player, langsung ke pemilihan musuh.
                local hash = ncall("GET_ENTITY_MODEL", currentVeh)
                state.playerChoice = findVehicleChoiceByHash(hash) or { label = "Motor Kamu", model = nil }
                state.playerUsesOwnVeh   = true
                state.playerOwnVehHandle = currentVeh
                state.enemyChoice = nil
                state.phase = "menuEnemy"
            else
                state.playerUsesOwnVeh   = false
                state.playerOwnVehHandle = nil
                state.phase = "menuPlayer"
            end
        end
    end
    -- Menu 2 tingkat: KIRI/KANAN pindah kategori (tab), ATAS/BAWAH pilih motor
    -- di dalam kategori itu. Lebih rapi daripada satu daftar panjang 54 motor.
    local MENU_VISIBLE_ROWS = 12
    local function drawMenu(title)
        local cats = CFG.vehicleCategories
        local cat  = cats[state.menuCategory]
        local list = cat.vehicles
        drawTextAt(title, 0.5, 0.09, 0.55, 255, 255, 255, 255)
        -- Tab kategori: "<  Chopper (4/7)  >"
        local tabLabel = "<  " .. cat.name .. "  (" .. state.menuCategory .. "/" .. #cats .. ")  >"
        drawTextAt(tabLabel, 0.5, 0.145, 0.42, 120, 200, 255, 255)
        local count = #list
        local rows  = math.min(MENU_VISIBLE_ROWS, count)
        local firstIdx = state.menuIndex - math.floor(rows / 2)
        if firstIdx < 1 then firstIdx = 1 end
        if firstIdx + rows - 1 > count then firstIdx = count - rows + 1 end
        if firstIdx < 1 then firstIdx = 1 end
        if firstIdx > 1 then
            drawTextAt("^ ^ ^", 0.5, 0.205, 0.32, 180, 180, 180, 200)
        end
        for row = 0, rows - 1 do
            local i = firstIdx + row
            local v = list[i]
            if not v then break end
            local yPos = 0.235 + row * 0.032
            if i == state.menuIndex then
                drawTextAt("> " .. v.label .. " <", 0.5, yPos, 0.42, 255, 220, 0, 255)
            else
                drawTextAt(v.label, 0.5, yPos, 0.37, 200, 200, 200, 200)
            end
        end
        if firstIdx + rows - 1 < count then
            local yPos = 0.235 + rows * 0.032
            drawTextAt("v v v", 0.5, yPos, 0.32, 180, 180, 180, 200)
        end
        drawTextAt(state.menuIndex .. " / " .. count, 0.5, 0.205, 0.3, 200, 200, 200, 180)
        drawHint("~INPUT_FRONTEND_LEFT~~INPUT_FRONTEND_RIGHT~ Kategori  |  ~INPUT_FRONTEND_UP~~INPUT_FRONTEND_DOWN~ Pilih  |  ~INPUT_FRONTEND_ACCEPT~ Konfirmasi  |  ~INPUT_FRONTEND_CANCEL~ Batal")
    end
    local function updateMenu()
        disableControls(MENU_CONTROLS)
        if pressed(CTRL_BACK) or pressed(CTRL_EXIT) then
            state.phase = "idle"
            return
        end
        -- Batal kalau player menjauh dari titik start
        local x, y, z = getCoords(ped())
        if x and dist3(x, y, z, state.start.x, state.start.y, state.start.z) > CFG.cancelRadius then
            state.phase = "idle"
            return
        end
        if state.phase == "menuPlayer" then
            drawMenu("PILIH MOTOR / MOBIL KAMU (PLAYER)")
        else
            drawMenu("PILIH MOTOR / MOBIL MUSUH")
        end
        local cats     = CFG.vehicleCategories
        local catCount = #cats
        local list     = cats[state.menuCategory].vehicles
        local count    = #list
        if pressed(CTRL_LEFT) then
            state.menuCategory = state.menuCategory - 1
            if state.menuCategory < 1 then state.menuCategory = catCount end
            state.menuIndex = 1
        elseif pressed(CTRL_RIGHT) then
            state.menuCategory = state.menuCategory + 1
            if state.menuCategory > catCount then state.menuCategory = 1 end
            state.menuIndex = 1
        elseif pressed(CTRL_UP) then
            state.menuIndex = state.menuIndex - 1
            if state.menuIndex < 1 then state.menuIndex = count end
        elseif pressed(CTRL_DOWN) then
            state.menuIndex = state.menuIndex + 1
            if state.menuIndex > count then state.menuIndex = 1 end
        elseif pressed(CTRL_CONFIRM) then
            local choice = list[state.menuIndex]
            if state.phase == "menuPlayer" then
                state.playerChoice = choice
                state.menuCategory = 1
                state.menuIndex = 1
                state.phase = "menuEnemy"
            else
                state.enemyChoice = choice
                startLoading()
            end
        end
    end
    -- Sejak sini ("sudah mau mulai" / sudah naik motor) tombol Bulat/ESC TIDAK
    -- lagi bisa membatalkan balapan. Satu-satunya cara gagal adalah benar-benar
    -- turun dari motor (atau kendaraan hilang / musuh gagal disiapkan).
    local function updateCountdown()
        disableControls(RACE_CONTROLS)
        drawFinishMarker()
        local p = ped()
        local playerInVeh = exists(state.playerVeh)
            and truthy(ncall("IS_PED_IN_VEHICLE", p, state.playerVeh, false))
        if not exists(state.playerVeh) or not exists(state.enemyVeh) or not playerInVeh then
            if exists(state.playerVeh) and not playerInVeh then
                notify("~r~[DragRace] Gagal -- kamu turun dari motor.")
            end
            DragRace.Stop()
            return
        end
        local elapsed = now() - state.countdownStart
        if elapsed < CFG.countdownMs then
            -- Jaring pengaman: pasang ulang flag helm tiap frame selama
            -- countdown, kalau-kalau belum "nempel" pas awal masuk motor.
            setHelmet(p, true)
            if exists(state.enemyPed) then setHelmet(state.enemyPed, true) end
            local n = math.ceil((CFG.countdownMs - elapsed) / 1000)
            drawTextAt(tostring(n), 0.5, 0.35, 2.0, 255, 60, 60, 255)
        else
            beginRace()
        end
    end
    -- Jaga motor musuh tetap LURUS di jalurnya: arah dikunci ke enemyHeading, dengan
    -- koreksi kecil (maks 3 derajat) kalau sudah bergeser dari garis jalurnya.
    local function keepEnemyStraight()
        if not CFG.enemyKeepStraight then return end
        if state.enemyDone or not exists(state.enemyVeh) then return end
        local x, y = getCoords(state.enemyVeh)
        if not x then return end
        local es = state.enemyStart
        -- lat > 0 = musuh bergeser ke kiri dari garis jalurnya
        local lat = (x - es.x) * (-state.enemyFwdY) + (y - es.y) * state.enemyFwdX
        local corr = lat * 1.5
        if corr > 3.0 then corr = 3.0 elseif corr < -3.0 then corr = -3.0 end
        local target = (state.enemyHeading - corr) % 360.0
        local h = ncall("GET_ENTITY_HEADING", state.enemyVeh)
        local diff = (type(h) == "number") and math.abs(((h - target + 180.0) % 360.0) - 180.0) or 999.0
        if diff > 0.3 then
            ncall("SET_ENTITY_HEADING", state.enemyVeh, target)
        end
    end
    -- GET_ENTITY_VELOCITY bisa 3 angka / tabel / vector -- semua ditangani.
    local function getVelocity(entity)
        local a, b, c = ncall("GET_ENTITY_VELOCITY", entity)
        if type(a) == "number" and type(b) == "number" and type(c) == "number" then
            return a, b, c
        end
        if type(a) == "table" then
            local x, y, z = a.x or a[1], a.y or a[2], a.z or a[3]
            if type(x) == "number" and type(y) == "number" and type(z) == "number" then
                return x, y, z
            end
        end
        return nil
    end
    -- Musuh dijalankan murni oleh AI sesuai handling kendaraannya: kecepatan maks =
    -- GET_VEHICLE_MODEL_ESTIMATED_MAX_SPEED, percepatan = bawaan mesin. TIDAK ada dorongan
    -- kecepatan paksa di kecepatan tinggi. Yang dijaga cuma agar musuh TIDAK BERHENTI/MACET
    -- sebelum finish:
    --   1) ped musuh terlepas dari kendaraan -> dimasukkan lagi
    --   2) kecepatan < enemyStallSpeed -> mesin dinyalakan lagi + perintah nyetir diberi ulang
    --   3) masih macet setelah enemyKickAfterMs -> dorongan kecil dari diam (<= 8 m/s)
    local function keepEnemyGoing(elapsed)
        if not CFG.enemyNeverStop then return end
        if state.enemyDone or not exists(state.enemyVeh) then return end
        if elapsed < 1500 then return end
        local veh, pd = state.enemyVeh, state.enemyPed
        if exists(pd) and not truthy(ncall("IS_PED_IN_VEHICLE", pd, veh, false)) then
            ncall("SET_PED_INTO_VEHICLE", pd, veh, -1)
            giveEnemyDriveTask()
            dbg("musuh terlepas dari kendaraan -> dimasukkan lagi")
            return
        end
        local speed = ncall("GET_ENTITY_SPEED", veh)
        if type(speed) ~= "number" then return end
        if speed >= (CFG.enemyStallSpeed or 2.0) then
            state.enemyStallSince = nil
            return
        end
        local t = now()
        state.enemyStallSince = state.enemyStallSince or t
        -- Zona dekat finish: jangan re-task & jangan notif "macet". Kalau melambat/berhenti,
        -- cukup dorong pelan ke depan supaya tetap melewati garis finish.
        local ex, ey = getCoords(veh)
        if ex and enemyProgress(ex, ey) >= (state.enemyRaceDistance - (CFG.enemyFinishZone or 45.0)) then
            if t - state.enemyStallSince > 400 and not truthy(ncall("IS_ENTITY_IN_AIR", veh)) then
                local top = state.enemyTopSpeed or 30.0
                ncall("SET_VEHICLE_ENGINE_ON", veh, true, true, false)
                ncall("SET_VEHICLE_FORWARD_SPEED", veh, math.min(12.0, top * 0.4))
                state.enemyStallSince = t
            end
            return
        end
        if t - (state.enemyRetaskAt or 0) > 500 then
            ncall("SET_VEHICLE_ENGINE_ON", veh, true, true, false)
            giveEnemyDriveTask()
            dbg("musuh macet (" .. string.format("%.1f", speed) .. " m/s) -> task diberi ulang")
        end
        if t - state.enemyStallSince > (CFG.enemyKickAfterMs or 1000) and not truthy(ncall("IS_ENTITY_IN_AIR", veh)) then
            local top = state.enemyTopSpeed or 30.0
            ncall("SET_VEHICLE_FORWARD_SPEED", veh, math.min(8.0, top * 0.3))
            state.enemyStallSince = t
        end
    end
    -- Pengaman anti-terbang: kalau kendaraan musuh melayang di atas enemyMaxAirHeight dan
    -- masih naik, laju naiknya dinolkan; kalau sudah tinggi sekali, ditarik turun.
    local function keepEnemyGrounded()
        if not CFG.enemyNoFly then return end
        if state.enemyDone or not exists(state.enemyVeh) then return end
        local veh = state.enemyVeh
        if not truthy(ncall("IS_ENTITY_IN_AIR", veh)) then return end
        local h = ncall("GET_ENTITY_HEIGHT_ABOVE_GROUND", veh)
        if type(h) ~= "number" or h < (CFG.enemyMaxAirHeight or 1.2) then return end
        local vx, vy, vz = getVelocity(veh)
        if not vx then return end
        local nz = vz
        if nz > 0.0 then nz = 0.0 end
        if h > 3.0 and nz > -4.0 then nz = -4.0 end
        if nz ~= vz then
            ncall("SET_ENTITY_VELOCITY", veh, vx, vy, nz)
        end
    end
    local function updateRacing()
        disableControls(RACE_CONTROLS)
        drawFinishMarker()
        local elapsed = now() - state.raceStart
        local p = ped()
        local playerInVeh = exists(state.playerVeh)
            and truthy(ncall("IS_PED_IN_VEHICLE", p, state.playerVeh, false))
        -- Gagal cuma kalau: kendaraan hilang/rusak, timeout, atau player turun
        -- dari motor sebelum sampai finish. Tombol Bulat/ESC tidak lagi dipakai
        -- untuk membatalkan di sini.
        if not exists(state.playerVeh)
            or truthy(ncall("IS_ENTITY_DEAD", state.playerVeh))
            or elapsed > CFG.raceTimeoutMs
            or (not state.playerDone and not playerInVeh) then
            if exists(state.playerVeh) and not playerInVeh and not state.playerDone then
                notify("~r~[DragRace] Gagal -- kamu turun dari motor.")
            else
                notify("~y~[DragRace] Balapan dibatalkan.")
            end
            DragRace.Stop()
            return
        end
        -- Begitu player sudah finish, waktu yang ditampilkan dibekukan di
        -- playerTime -- tidak lagi ikut jalan terus sampai musuh menyusul.
        local displayTime = state.playerDone and state.playerTime or elapsed
        drawStatus("WAKTU: " .. formatTime(displayTime), 255, 255, 255)
        keepEnemyStraight()
        keepEnemyGoing(elapsed)
        keepEnemyGrounded()
        if elapsed < 700 then
            drawTextAt("GO!", 0.5, 0.35, 2.0, 60, 255, 60, 255)
            -- Jaring pengaman lagi di detik-detik awal balapan.
            setHelmet(p, true)
            if exists(state.enemyPed) then setHelmet(state.enemyPed, true) end
        end
        if not state.playerDone then
            local x, y = getCoords(state.playerVeh)
            if x and raceProgress(x, y) >= state.raceDistance then
                state.playerDone = true
                state.playerTime = elapsed
                stopVehicleAtFinish(state.playerVeh)
            end
        end
        local enemyPresent = exists(state.enemyVeh)
        if enemyPresent and not state.enemyDone then
            local x, y = getCoords(state.enemyVeh)
            if x and enemyProgress(x, y) >= state.enemyRaceDistance then
                state.enemyDone = true
                state.enemyTime = elapsed
                stopVehicleAtFinish(state.enemyVeh, state.enemyPed)
            end
        end
        -- Siapa pun yang sampai finish DULUAN -> balapan LANGSUNG selesai dan pemenangnya
        -- ditampilkan (lihat updateFinished). Kendaraan yang belum finish dihentikan di tempat.
        if state.playerDone or (enemyPresent and state.enemyDone) then
            if not state.playerDone then
                stopVehicleAtFinish(state.playerVeh)
            end
            if enemyPresent and not state.enemyDone then
                stopVehicleAtFinish(state.enemyVeh, state.enemyPed)
            end
            state.resultUntil = now() + CFG.resultShowMs
            state.phase = "finished"
            dbg("finish")
        end
    end
    local function updateFinished()
        disableControls(RACE_CONTROLS)
        local enemyPresent = exists(state.enemyVeh)
        local title, r, g, b = "FINISH!", 255, 220, 0
        if state.playerTime and state.enemyTime then
            if state.playerTime < state.enemyTime then
                title, r, g, b = "KAMU MENANG!", 60, 255, 60
            elseif state.playerTime > state.enemyTime then
                title, r, g, b = "KAMU KALAH!", 255, 60, 60
            else
                title = "SERI!"
            end
        elseif state.playerTime then
            -- Player nyampe duluan -- balapan langsung selesai, musuh belum finish.
            title, r, g, b = "KAMU MENANG!", 60, 255, 60
        elseif state.enemyTime then
            -- Musuh nyampe duluan -- balapan langsung selesai, player belum finish.
            title, r, g, b = "KAMU KALAH!", 255, 60, 60
        end
        drawTextAt(title, 0.5, 0.28, 1.0, r, g, b, 255)
        drawTextAt("Waktu Kamu: " .. (state.playerTime and formatTime(state.playerTime) or "belum finish"), 0.5, 0.38, 0.6, 255, 255, 255, 255)
        if enemyPresent then
            drawTextAt("Waktu Musuh: " .. (state.enemyTime and formatTime(state.enemyTime) or "belum finish"), 0.5, 0.44, 0.6, 255, 255, 255, 255)
        end
        drawHint("Datangi titik start lagi untuk balapan ulang")
        if pressed(CTRL_BACK) or now() > state.resultUntil then
            endRace()
        end
    end
    ----------------------------------------------------------------
    -- MAIN TICK (dipanggil dari onFrame, NON-BLOCKING)
    ----------------------------------------------------------------
    local function tick()
        local phase = state.phase
        if phase == "idle" then
            updateIdle()
        elseif phase == "menuPlayer" or phase == "menuEnemy" then
            updateMenu()
        elseif phase == "loading" then
            updateLoading()
        elseif phase == "countdown" then
            updateCountdown()
        elseif phase == "racing" then
            updateRacing()
        elseif phase == "finished" then
            updateFinished()
        end
        -- Player diam + radio mati selama pemilihan kendaraan (menu player/musuh & loading).
        local ph = state.phase
        setPlayerLock(ph == "menuPlayer" or ph == "menuEnemy" or ph == "loading")
    end
    -- Velora memanggil onFrame() sendiri tiap frame -- JANGAN bikin loop manual.
    local function onFrame()
        local ok, err = pcall(tick)
        if ok then
            state.errorCount = 0
            return
        end
        -- Throttle notif error (biar tidak spam tiap frame)
        local t = now()
        local msg = tostring(err)
        if msg ~= state.lastErr or (t - state.lastErrAt) > 2000 then
            notify("~r~[DragRace] error: " .. msg)
            state.lastErr, state.lastErrAt = msg, t
        end
        -- Kalau error terus-menerus, batalkan balapan supaya tidak macet di state rusak.
        state.errorCount = state.errorCount + 1
        if state.errorCount >= 30 then
            state.errorCount = 0
            pcall(DragRace.Stop)
            pcall(setPlayerLock, false)
            state.phase = "idle"
        end
    end
    -- Hook resmi saat toggle off: HANYA hide/lepas, TIDAK ada DELETE_*.
    local function onShutdown()
        local ok, err = pcall(DragRace.Stop)
        pcall(setPlayerLock, false)
        if not ok then
            notify("~r~[DragRace] error saat shutdown: " .. tostring(err))
        end
    end
    return { onFrame = onFrame, onShutdown = onShutdown }
end
----------------------------------------------------------------------
-- 4) MEMANCING  (fishing.lua)
----------------------------------------------------------------------
local function createFishing()
    -- FISHING MOD - Velora PS4
    -- Versi perbaikan: rod dibuat di 0,0,0 lalu langsung di-attach ke player.
    -- Tidak memakai GET_ENTITY_COORDS untuk membuat rod.
    local Fishing = {}
    local N = HubNative -- proxy native hub (input dipalsukan saat menu hub terbuka)
    local state = {
        fishing = false,
        rod = 0,
        model = 0,
        animLoaded = false,
        modelLoaded = false,
        lastPress = 0,
        -- Minigame memancing.
        waitingBite = false,   -- lagi nunggu ikan menyambar
        biteAt = 0,            -- game timer target saat ikan menyambar
        -- Power meter: indikator bolak-balik, harus ditekan X saat masuk
        -- zona target. Zona makin kecil tiap berhasil, harus berhasil
        -- POWER_ROUNDS_NEEDED kali berturut-turut, sekali meleset ikan lepas.
        checking = false,       -- lagi di sesi power meter
        round = 0,              -- sudah berhasil berapa kali (0..POWER_ROUNDS_NEEDED)
        powerValue = 0,         -- posisi indikator, 0-100
        powerDir = 1,           -- arah gerak indikator (1 = naik, -1 = turun)
        powerSpeed = 0,         -- kecepatan gerak indikator saat ini
        targetWidth = 0,        -- lebar zona target saat ini (0-100)
        targetCenter = 50,      -- posisi tengah zona target saat ini (0-100), diacak tiap round
        checkDeadline = 0,      -- game timer batas waktu minigame sebelum ikan lepas
        fishCaught = 0,
        -- FIX CRASH "keluar-masuk air": DETACH_ENTITY yang langsung diikuti
        -- operasi lain di frame yang sama (freeze/hide/attach ulang) belum
        -- sempat "settle" -- ini pola sama yang sudah terbukti bikin crash
        -- di sistem BBM (lihat nozzleRemoveDelayMs). rodPendingHide/
        -- rodSettleUntil dipakai buat menunda hide+freeze rod sampai 1-2
        -- frame setelah detach beneran selesai. lastStopAt dipakai buat
        -- cegah Start() nge-attach ulang entity yang sama sebelum settle.
        rodPendingHide = false,
        rodSettleUntil = 0,
        lastStopAt = 0,
    }
    local ROD_MODEL = "prop_fishing_rod_01"
    local ANIM_DICT = "amb@world_human_stand_fishing@idle_a"
    local ANIM_NAME = "idle_c"
    local CONTROL_RIGHT = 175
    -- Tombol buat "ngait"/menekan zona pas power meter jalan = X (INPUT_JUMP, id 22).
    local CONTROL_HOOK = 201
    -- Rentang waktu sebelum ikan menyambar (ms).
    local BITE_DELAY_MIN = 4000
    local BITE_DELAY_MAX = 12000
    -- Berapa kali harus berhasil menekan X di dalam zona sebelum ikan kena.
    local POWER_ROUNDS_NEEDED = 3
    -- Lebar zona target (skala 0-100) di percobaan pertama.
    local POWER_TARGET_WIDTH_START = 34
    -- Zona mengecil sebanyak ini (skala 0-100) tiap kali berhasil.
    local POWER_TARGET_SHRINK = 9
    -- Batas minimum lebar zona, biar di round terakhir tetap mungkin kena.
    local POWER_TARGET_MIN_WIDTH = 8
    -- Kecepatan gerak indikator (per tick, skala 0-100) di percobaan pertama.
    local POWER_SPEED_START = 1.6
    -- Indikator makin cepat tiap kali berhasil, biar makin susah.
    local POWER_SPEED_STEP = 0.35
    -- Batas waktu total sesi power meter sebelum ikan lepas (ms).
    local POWER_TIME_LIMIT_MS = 12000
    -- Radius (meter) di sekitar player yang masih dianggap "dekat air",
    -- biar bisa mancing walau cuma berdiri di tepi/dermaga, nggak harus
    -- benar-benar nyemplung. Ini dicek di beberapa arah sekitar player,
    -- jadi berlaku di semua area air di map (bukan cuma lokasi tertentu).
    -- (Catatan: WATER_PROXIMITY_RADIUS dkk. sudah dihapus -- lihat komentar
    -- di isNearWater() soal kenapa deteksi "dekat air" disederhanakan jadi
    -- IS_ENTITY_IN_WATER saja demi stabilitas.)
    -- Jeda (ms) setelah DETACH_ENTITY sebelum entity rod boleh disentuh
    -- lagi (hide/freeze/attach ulang). Sama pola dengan nozzleRemoveDelayMs
    -- di sistem BBM -- mencegah crash saat keluar-masuk air cepat-cepat.
    local ROD_SETTLE_MS = 200
    -- Posisi/rotasi joran relatif terhadap SKEL_R_Hand (57005).
    -- Bisa dituning jika model joran berbeda.
    local ROD_BONE_TAG = 57005 -- SKEL_R_Hand: ini BONE TAG, bukan bone index
    local ROD_POS_X = 0.10
    local ROD_POS_Y = 0.02
    local ROD_POS_Z = -0.02
    local ROD_ROT_X = 10.0
    local ROD_ROT_Y = 55.0
    local ROD_ROT_Z = 0.0
    local DEBUG_FISHING = true -- set false kalau debug notif sudah tidak diperlukan
    local function attachRodToHand(ped, object)
        if ped == 0 or object == 0 then
            return false, "ped/object == 0"
        end
        -- ATTACH_ENTITY_TO_ENTITY butuh BONE INDEX, bukan bone TAG.
        -- 57005 (SKEL_R_Hand) itu tag, jadi harus dikonversi dulu lewat
        -- GET_PED_BONE_INDEX. Kalau langsung dipakai sebagai index, native
        -- attach tetap "berhasil" (attached = true) tapi ke bone yang salah
        -- (biasanya kebulat ke root/bone 0), jadi joran keliatan nggak
        -- nempel di tangan walau status attach-nya true.
        local boneIndex = ROD_BONE_TAG
        pcall(function()
            local resolved = N.GET_PED_BONE_INDEX(ped, ROD_BONE_TAG)
            if type(resolved) == "number" and resolved >= 0 then
                boneIndex = resolved
            end
        end)
        if DEBUG_FISHING then
            pcall(function()
                N.BEGIN_TEXT_COMMAND_PRINT("STRING")
                N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(
                    "~b~[Debug] boneTag=" .. tostring(ROD_BONE_TAG) .. " resolvedIndex=" .. tostring(boneIndex)
                )
                N.END_TEXT_COMMAND_PRINT(3000, true)
            end)
        end
        local ok, err = pcall(function()
            -- Re-attach menggunakan bone tangan setiap kali sesi dimulai.
            -- Karena parent-nya bone, posisi joran otomatis ikut gerakan tangan.
            -- fixedRot = true & useSoftPinning = true dipakai lagi karena
            -- fixedRot = false bikin frame rotasi ikut sumbu lokal bone (bukan
            -- sumbu ped), jadi ROD_ROT_* yang sudah dituning kelihatan aneh/
            -- terbalik. Posisi tetap ikut animasi tangan walau rotasi dikunci.
            N.ATTACH_ENTITY_TO_ENTITY(
                object,
                ped,
                boneIndex,
                ROD_POS_X, ROD_POS_Y, ROD_POS_Z,
                ROD_ROT_X, ROD_ROT_Y, ROD_ROT_Z,
                true,   -- p9
                true,   -- useSoftPinning
                false,  -- collision
                true,   -- isPed
                1,      -- vertexIndex
                true    -- fixedRot
            )
            N.SET_ENTITY_COLLISION(object, false, false)
            N.SET_ENTITY_VISIBLE(object, true)
        end)
        if DEBUG_FISHING then
            pcall(function()
                N.BEGIN_TEXT_COMMAND_PRINT("STRING")
                N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(
                    "~b~[Debug] ATTACH pcall ok=" .. tostring(ok) .. " err=" .. tostring(err)
                )
                N.END_TEXT_COMMAND_PRINT(3000, true)
            end)
            local attachedNow = false
            pcall(function()
                attachedNow = N.IS_ENTITY_ATTACHED_TO_ENTITY(object, ped)
            end)
            pcall(function()
                N.BEGIN_TEXT_COMMAND_PRINT("STRING")
                N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(
                    "~b~[Debug] IS_ENTITY_ATTACHED_TO_ENTITY = " .. tostring(attachedNow)
                )
                N.END_TEXT_COMMAND_PRINT(3000, true)
            end)
        end
        return ok, err
    end
    local function isRodAttached(ped, object)
        if ped == 0 or object == 0 then
            return false
        end
        local attached = false
        pcall(function()
            attached = N.IS_ENTITY_ATTACHED_TO_ENTITY(object, ped)
        end)
        return attached == true
    end
    local function notify(msg)
        pcall(function()
            N.BEGIN_TEXT_COMMAND_PRINT("STRING")
            N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(msg)
            N.END_TEXT_COMMAND_PRINT(2000, true)
        end)
    end
    -- Teks di layar yang digambar ulang tiap frame (bukan notifikasi yang
    -- hilang sendiri). Dipakai buat prompt "Tekan ~INPUT_FRONTEND_RIGHT~ untuk mancing"
    -- selagi player berdiri di air dan belum mulai memancing.
    local function drawScreenText(msg, x, y, scale)
        if JISUNG_ICONS and JISUNG_ICONS.line(msg, x or 0.5, y or 0.90, scale or 0.35, 255, 255, 255, 215, 0, "center") then return end
        pcall(function()
            N.SET_TEXT_FONT(0)
            N.SET_TEXT_SCALE(scale or 0.35, scale or 0.35)
            N.SET_TEXT_COLOUR(255, 255, 255, 215)
            N.SET_TEXT_OUTLINE(true)
            N.SET_TEXT_CENTRE(true)
            N.BEGIN_TEXT_COMMAND_DISPLAY_TEXT("STRING")
            N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(msg)
            N.END_TEXT_COMMAND_DISPLAY_TEXT(x or 0.5, y or 0.90)
        end)
    end
    -- Gambar satu progress bar di layar (native DRAW_RECT, koordinat 0.0-1.0).
    -- centerX/y = titik tengah bar, frac = 0.0-1.0 seberapa penuh, r/g/b/a = warna isi.
    local function drawBar(centerX, y, width, height, frac, r, g, b, a)
        frac = math.max(0, math.min(1, frac or 0))
        pcall(function()
            -- Latar belakang bar (selalu penuh, warna gelap transparan).
            N.DRAW_RECT(centerX, y, width, height, 0, 0, 0, 180)
            -- Isi bar. DRAW_RECT itu titik tengah, jadi supaya keliatan
            -- "mengisi dari kiri" posisi x-nya digeser sesuai lebar isi.
            local fgWidth = width * frac
            if fgWidth > 0.001 then
                local fgX = (centerX - width / 2) + (fgWidth / 2)
                N.DRAW_RECT(fgX, y, fgWidth, height, r, g, b, a)
            end
        end)
    end
    -- Gambar power meter: bar dasar + zona target (tanda) di tengah + indikator
    -- yang bolak-balik. targetCenterPct/targetWidthPct/valuePct semuanya skala 0-100.
    local function drawPowerMeter(centerX, y, width, height, targetCenterPct, targetWidthPct, valuePct)
        valuePct = math.max(0, math.min(100, valuePct or 0))
        targetWidthPct = math.max(0, math.min(100, targetWidthPct or 0))
        pcall(function()
            -- Latar belakang bar (penuh, gelap transparan).
            N.DRAW_RECT(centerX, y, width, height, 0, 0, 0, 180)
            -- Zona target (tanda) di tengah bar. Ini yang harus "dikenai"
            -- dengan menekan X; makin kecil tiap round makin susah.
            local zoneWidth = width * (targetWidthPct / 100)
            if zoneWidth > 0.001 then
                local zoneX = (centerX - width / 2) + (width * (targetCenterPct / 100))
                N.DRAW_RECT(zoneX, y, zoneWidth, height, 255, 220, 0, 210)
            end
            -- Indikator yang bergerak bolak-balik di sepanjang bar.
            local markerWidth = 0.006
            local markerX = (centerX - width / 2) + (width * (valuePct / 100))
            N.DRAW_RECT(markerX, y, markerWidth, height * 1.8, 255, 255, 255, 255)
        end)
    end
    -- UI minigame memancing: nunggu sambaran -> power meter (tekan X di zona x3).
    -- Dipanggil tiap tick selagi state.fishing == true.
    local UI_CENTER_X = 0.5
    local UI_BAR_WIDTH = 0.22
    local UI_BAR_HEIGHT = 0.018
    local function drawMinigameUI(timer)
        if state.waitingBite then
            drawScreenText("~b~Menunggu ikan menyambar...", UI_CENTER_X, 0.85, 0.3)
        elseif state.checking then
            drawScreenText(
                "~o~ADA TARIKAN! TEKAN X DI DALAM ZONA! (" .. tostring(state.round) .. "/" .. tostring(POWER_ROUNDS_NEEDED) .. ")",
                UI_CENTER_X, 0.79, 0.34
            )
            drawPowerMeter(UI_CENTER_X, 0.85, UI_BAR_WIDTH, UI_BAR_HEIGHT, state.targetCenter, state.targetWidth, state.powerValue)
        end
    end
    local function getPed()
        local ok, ped = pcall(function()
            return N.GET_PLAYER_PED(-1)
        end)
        if ok and type(ped) == "number" and ped ~= 0 then
            return ped
        end
        return 0
    end
    local function requestModel(hash)
        local ok = pcall(function()
            N.REQUEST_MODEL(hash)
        end)
        if not ok then
            return false
        end
        for i = 1, 60 do
            local loaded = false
            pcall(function()
                loaded = N.HAS_MODEL_LOADED(hash)
            end)
            if loaded then
                return true
            end
            -- Jangan pakai Wait/while thread; cukup cek beberapa frame.
            -- Model akan dicek lagi pada tick berikutnya.
            break
        end
        return false
    end
    local function createRod()
        local ped = getPed()
        if ped == 0 then
            notify("~r~[Fishing] Player ped tidak ditemukan.")
            return false
        end
        -- Rod dari sesi sebelumnya dibuat invisible, frozen dan detached
        -- oleh Fishing.Stop(). Aktifkan kembali dan attach ke tangan player.
        if state.rod ~= 0 then
            local exists = false
            pcall(function()
                exists = N.DOES_ENTITY_EXIST(state.rod)
            end)
            if exists then
                pcall(function()
                    N.SET_ENTITY_VISIBLE(state.rod, true)
                    N.FREEZE_ENTITY_POSITION(state.rod, false)
                    attachRodToHand(ped, state.rod)
                end)
                return true
            else
                state.rod = 0
            end
        end
        local hash = 0
        local okHash, resultHash = pcall(function()
            return N.GET_HASH_KEY(ROD_MODEL)
        end)
        if not okHash or type(resultHash) ~= "number" or resultHash == 0 then
            notify("~r~[Fishing] Hash rod gagal.")
            return false
        end
        hash = resultHash
        state.model = hash
        -- Request model.
        pcall(function()
            N.REQUEST_MODEL(hash)
        end)
        local loaded = false
        pcall(function()
            loaded = N.HAS_MODEL_LOADED(hash)
        end)
        if not loaded then
            notify("~y~[Fishing] Model rod belum loaded, coba lagi...")
            return false
        end
        -- PENTING:
        -- Rod dibuat di 0,0,0 supaya tidak bergantung pada GET_ENTITY_COORDS.
        local object = 0
        local okCreate, resultObject = pcall(function()
            return N.CREATE_OBJECT(
                hash,
                0.0, 0.0, 0.0,
                false,
                false,
                true
            )
        end)
        if not okCreate or type(resultObject) ~= "number" or resultObject == 0 then
            notify("~r~[Fishing] CREATE_OBJECT gagal. Hash: " .. tostring(hash))
            return false
        end
        object = resultObject
        state.rod = object
        if DEBUG_FISHING then
            pcall(function()
                N.BEGIN_TEXT_COMMAND_PRINT("STRING")
                N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(
                    "~b~[Debug] ped=" .. tostring(ped) .. " object=" .. tostring(object) .. " hash=" .. tostring(hash)
                )
                N.END_TEXT_COMMAND_PRINT(3000, true)
            end)
        end
        -- Attach rod ke tangan kanan player.
        -- Bone 57005 = SKEL_R_Hand.
        local okAttach = attachRodToHand(ped, object)
        if not okAttach then
            pcall(function() N.SET_ENTITY_VISIBLE(object, false) end)
            state.rod = 0
            notify("~r~[Fishing] Attach rod gagal.")
            return false
        end
        pcall(function()
            N.SET_MODEL_AS_NO_LONGER_NEEDED(hash)
        end)
        notify("~g~[Fishing] Joran berhasil dibuat.")
        return true
    end
    local function loadAnimation()
        if state.animLoaded then
            return true
        end
        local ok = pcall(function()
            N.REQUEST_ANIM_DICT(ANIM_DICT)
        end)
        if not ok then
            return false
        end
        local loaded = false
        pcall(function()
            loaded = N.HAS_ANIM_DICT_LOADED(ANIM_DICT)
        end)
        if loaded then
            state.animLoaded = true
            return true
        end
        return false
    end
    local function getGameTimer()
        local timer = 0
        pcall(function()
            timer = N.GET_GAME_TIMER()
        end)
        return timer or 0
    end
    -- Reset semua flag minigame (dipanggil saat Stop atau ikan lepas/kena).
    local function resetMinigame()
        state.waitingBite = false
        state.checking = false
        state.round = 0
        state.powerValue = 0
        state.powerDir = 1
        state.powerSpeed = 0
        state.targetWidth = 0
        state.targetCenter = 50
    end
    -- Acak posisi tengah zona target (0-100) sesuai lebar zona saat ini,
    -- supaya zona selalu muat penuh di dalam bar (nggak kepotong di ujung).
    local function randomizeTargetCenter()
        local half = state.targetWidth / 2
        local minC = half
        local maxC = 100 - half
        if maxC <= minC then
            state.targetCenter = 50
        else
            state.targetCenter = minC + math.random() * (maxC - minC)
        end
    end
    -- Jadwalkan sambaran ikan berikutnya, dipanggil begitu mulai memancing
    -- dan setiap kali satu ronde minigame selesai (kena/lepas/putus).
    local function scheduleNextBite()
        resetMinigame()
        local delay = math.random(BITE_DELAY_MIN, BITE_DELAY_MAX)
        state.waitingBite = true
        state.biteAt = getGameTimer() + delay
    end
    -- Ambil koordinat player dengan aman. GET_ENTITY_COORDS di berbagai
    -- wrapper GTA bisa balikin bentuk yang beda-beda: vector3 yang bisa
    -- diakses lewat field (.x/.y/.z), lewat index ([1]/[2]/[3]), atau 3
    -- return value terpisah (x, y, z). Semua kemungkinan itu dicoba di sini.
    local function getPedCoords()
        local ped = getPed()
        if ped == 0 then
            return nil
        end
        local ok, a, b, c = pcall(function()
            return N.GET_ENTITY_COORDS(ped, true)
        end)
        if not ok then
            return nil
        end
        -- Coba akses sebagai vector/table dulu (a.x/a.y/a.z atau a[1]/a[2]/a[3]).
        local okField, ex, ey, ez = pcall(function()
            return a.x or a[1], a.y or a[2], a.z or a[3]
        end)
        if okField and type(ex) == "number" and type(ey) == "number" and type(ez) == "number" then
            return ex, ey, ez
        end
        -- Kalau bukan vector/table, mungkin native-nya balikin 3 nilai terpisah.
        if type(a) == "number" and type(b) == "number" and type(c) == "number" then
            return a, b, c
        end
        return nil
    end
    -- FIX CRASH "di atas air laut" (LANJUTAN): GET_WATER_HEIGHT dan versi
    -- NO_WAVES-nya TERBUKTI tetap bikin crash di laut lepas walau sudah
    -- dikasih throttle + guard ketinggian -- artinya native ini sendiri
    -- yang tidak stabil di environment ini, bukan soal frekuensi/wave-calc.
    -- Native itu DIHAPUS TOTAL dari deteksi air. Sekarang cuma pakai
    -- IS_ENTITY_IN_WATER (cek flag sederhana di ped, BUKAN query spasial
    -- ke world air), yang jauh lebih stabil dan tidak pernah terbukti
    -- bikin crash di script lain dalam hub ini.
    -- KONSEKUENSI: mancing dari tepi dermaga/darat yang cuma "dekat" air
    -- (tidak menyentuh air) TIDAK bisa lagi -- harus benar-benar nyemplung/
    -- berenang dulu. Ini trade-off yang diambil demi stabilitas.
    -- ======================================================================
    -- JISUNG PATCH: BATASAN LOKASI MANCING
    -- Mancing HANYA bisa jika:
    --   (1) player berada di dalam area persegi yang dibentuk 4 sudut di bawah
    --       (koordinat dunia, + sedikit toleransi), DAN
    --   (2) objek "galatama_jisung" ada di sekitar player.
    -- Semua pemanggil lama (Start / prompt / auto-stop) tetap memakai nama
    -- isNearWater(), jadi tidak ada logika lain yang perlu diubah.
    -- ======================================================================
    local GALATAMA_MODEL = "galatama_jisung"
    local FISH_ZONE_CORNERS = {
        { 1212.50439, 578.47827, 99.65083 },
        { 1199.23279, 559.62830, 99.65083 },
        { 1175.11560, 576.36182, 99.65080 },
        { 1188.32983, 595.13055, 99.65078 },
    }
    local FISH_ZONE_MARGIN = 1.0   -- toleransi (meter) di luar garis sisi kotak (JISUNG PATCH: area kotak miring, 4 sudut)
    local FISH_ZONE_Z_TOL  = 6.0   -- toleransi tinggi (meter) dari Z sudut
    local REQUIRE_OBJECT   = false -- JISUNG PATCH: false = cukup berada di area kotak (prop tidak dicek)
    local OBJECT_SEARCH_RADIUS   = 60.0 -- radius cari objek (meter) dari posisi player
    local OBJECT_CHECK_INTERVAL_MS = 500 -- objek dicek tiap 500 ms saja, hasil di-cache
    local REQUIRE_WATER    = false -- true: selain di area, player juga harus menyentuh air
    local ZONE_MIN_X, ZONE_MAX_X, ZONE_MIN_Y, ZONE_MAX_Y, ZONE_Z = 1e9, -1e9, 1e9, -1e9, 0
    do
        for _, c in ipairs(FISH_ZONE_CORNERS) do
            if c[1] < ZONE_MIN_X then ZONE_MIN_X = c[1] end
            if c[1] > ZONE_MAX_X then ZONE_MAX_X = c[1] end
            if c[2] < ZONE_MIN_Y then ZONE_MIN_Y = c[2] end
            if c[2] > ZONE_MAX_Y then ZONE_MAX_Y = c[2] end
            ZONE_Z = ZONE_Z + c[3] / #FISH_ZONE_CORNERS
        end
        ZONE_MIN_X = ZONE_MIN_X - FISH_ZONE_MARGIN
        ZONE_MAX_X = ZONE_MAX_X + FISH_ZONE_MARGIN
        ZONE_MIN_Y = ZONE_MIN_Y - FISH_ZONE_MARGIN
        ZONE_MAX_Y = ZONE_MAX_Y + FISH_ZONE_MARGIN
    end
    local galatamaHash = nil
    local objCache = false
    local objNextCheckAt = 0
    -- Cek objek galatama_jisung. Dipanggil HANYA kalau player sudah di dalam
    -- area (cek area itu murni matematika), throttled + di-cache biar aman.
    local function isGalatamaObjectNear(x, y, z)
        if not REQUIRE_OBJECT then
            return true
        end
        local now = getGameTimer()
        if now < objNextCheckAt then
            return objCache
        end
        objNextCheckAt = now + OBJECT_CHECK_INTERVAL_MS
        local found = false
        pcall(function()
            if galatamaHash == nil then
                galatamaHash = N.GET_HASH_KEY(GALATAMA_MODEL) or 0
            end
            if galatamaHash ~= 0 then
                local obj = N.GET_CLOSEST_OBJECT_OF_TYPE(x, y, z, OBJECT_SEARCH_RADIUS, galatamaHash, false, false, false)
                found = (type(obj) == "number" and obj ~= 0)
            end
        end)
        -- JISUNG PATCH: prop "galatama_jisung" sering berupa objek statis peta yang TIDAK terdeteksi
        -- GET_CLOSEST_OBJECT_OF_TYPE (hanya melihat objek dinamis). Area sudah dicek ketat di isNearWater()
        -- (4 sudut + tinggi), jadi kalau objek tidak terdeteksi, tetap dianggap valid selama pemain di dalam area.
        if not found then found = true end
        objCache = found
        return found
    end
    -- JISUNG PATCH: cek titik di dalam kotak 4 sudut (kotak boleh MIRING, bukan sekadar min/max X-Y).
    -- Titik dianggap di dalam kalau jaraknya ke tiap sisi tidak lebih dari FISH_ZONE_MARGIN di luar garis.
    function Fishing.inZone(x, y)
        local c = FISH_ZONE_CORNERS
        local n = #c
        local area = 0.0
        for i = 1, n do
            local p, q = c[i], c[(i % n) + 1]
            area = area + (p[1] * q[2] - q[1] * p[2])
        end
        local orient = (area >= 0) and 1.0 or -1.0
        for i = 1, n do
            local p, q = c[i], c[(i % n) + 1]
            local ex, ey = q[1] - p[1], q[2] - p[2]
            local len = math.sqrt(ex * ex + ey * ey)
            if len > 0 then
                local d = orient * (ex * (y - p[2]) - ey * (x - p[1])) / len   -- jarak bertanda ke sisi (+ = dalam)
                if d < -FISH_ZONE_MARGIN then return false end
            end
        end
        return true
    end
    local function isNearWater()
        local ped = getPed()
        if ped == 0 then
            return false
        end
        local x, y, z = getPedCoords()
        if not x then
            return false
        end
        -- Cek area (persegi dari 4 sudut) -- murni matematika, tanpa native berat.
        if not Fishing.inZone(x, y) then
            return false
        end
        if math.abs(z - ZONE_Z) > FISH_ZONE_Z_TOL then
            return false
        end
        if REQUIRE_WATER then
            local inWater = false
            pcall(function()
                inWater = N.IS_ENTITY_IN_WATER(ped)
            end)
            if inWater ~= true then
                return false
            end
        end
        return isGalatamaObjectNear(x, y, z)
    end
    -- JISUNG PATCH: saat mulai mancing (Arrow Kanan), player otomatis menghadap ke area kotak kolam.
    -- Arah dihitung dari posisi player ke titik tengah 4 sudut FISH_ZONE_CORNERS.
    -- Kalau player sudah hampir tepat di tengah kotak (< 1.5 m), arah hadap dibiarkan apa adanya.
    local function faceFishingZone()
        local ped = getPed()
        if ped == 0 then return end
        local px, py = getPedCoords()
        if not px then return end
        local cx, cy = 0.0, 0.0
        for _, c in ipairs(FISH_ZONE_CORNERS) do
            cx = cx + c[1]
            cy = cy + c[2]
        end
        cx = cx / #FISH_ZONE_CORNERS
        cy = cy / #FISH_ZONE_CORNERS
        local dx, dy = cx - px, cy - py
        if (dx * dx + dy * dy) < (1.5 * 1.5) then return end
        local atan2 = math.atan2 or math.atan
        local heading = math.deg(atan2(-dx, dy)) % 360.0
        pcall(function()
            N.SET_ENTITY_HEADING(ped, heading + 0.0)
        end)
    end
    function Fishing.Start()
        if state.fishing then
            return
        end
        -- Cegah re-attach ke rod yang baru saja di-detach sebelum settle
        -- selesai -- inilah yang bikin crash kalau keluar-masuk air cepat.
        if getGameTimer() < (state.lastStopAt or 0) + ROD_SETTLE_MS then
            notify("~y~[Fishing] Tunggu sebentar...")
            return
        end
        if not isNearWater() then
            notify("~y~[Fishing] Mancing cuma bisa di area galatama_jisung.")
            return
        end
        -- Animation harus berhasil load.
        loadAnimation()
        -- Buat rod. Kalau belum loaded, tick berikutnya akan mencoba lagi.
        if not createRod() then
            return
        end
        local ped = getPed()
        if ped == 0 then
            return
        end
        faceFishingZone() -- JISUNG PATCH: hadap ke area kotak kolam
        if state.animLoaded then
            pcall(function()
                N.TASK_PLAY_ANIM(
                    ped,
                    ANIM_DICT,
                    ANIM_NAME,
                    8.0,
                    -8.0,
                    -1,
                    1,
                    0.0,
                    false,
                    false,
                    false
                )
            end)
        end
        state.fishing = true
        scheduleNextBite()
        notify("~b~[Fishing] Sedang memancing...")
    end
    function Fishing.Stop()
        local ped = getPed()
        if ped ~= 0 then
            pcall(function()
                N.STOP_ANIM_TASK(ped, ANIM_DICT, ANIM_NAME, 1.0)
            end)
        end
        if state.rod ~= 0 then
            -- Jangan DELETE_ENTITY saat shutdown Velora.
            pcall(function()
                N.DETACH_ENTITY(state.rod, true, true)
            end)
            -- JANGAN langsung SET_ENTITY_VISIBLE/FREEZE_ENTITY_POSITION di
            -- frame yang sama dengan DETACH_ENTITY -- state attach-nya di
            -- game belum sempat "settle" (pola crash yang sama seperti di
            -- sistem BBM). Tunda hide+freeze lewat rodPendingHide, dieksekusi
            -- oleh tick() setelah ROD_SETTLE_MS berlalu.
            state.rodPendingHide = true
            state.rodSettleUntil = getGameTimer() + ROD_SETTLE_MS
        end
        state.lastStopAt = getGameTimer()
        resetMinigame()
        state.fishing = false
    end
    function Fishing.Toggle()
        if state.fishing then
            Fishing.Stop()
            notify("~r~[Fishing] Berhenti.")
        else
            Fishing.Start()
        end
    end
    local function tick()
        local ped = getPed()
        if ped == 0 then
            return
        end
        -- Arrow Right.
        local pressed = false
        pcall(function()
            pressed = N.IS_DISABLED_CONTROL_JUST_PRESSED(0, CONTROL_RIGHT)
        end)
        if pressed then
            Fishing.Toggle()
        end
        -- Eksekusi hide+freeze yang ditunda dari Stop() setelah settle
        -- selesai. Ini HARUS jalan tiap frame (bukan cuma saat state.fishing),
        -- makanya diletakkan sebelum early-return di bawah.
        if state.rodPendingHide and state.rod ~= 0 and getGameTimer() >= state.rodSettleUntil then
            pcall(function()
                N.SET_ENTITY_VISIBLE(state.rod, false)
            end)
            pcall(function()
                N.FREEZE_ENTITY_POSITION(state.rod, true)
            end)
            state.rodPendingHide = false
        end
        if not state.fishing then
            -- Kalau model belum sempat loaded, Start bisa dicoba lagi dengan tombol.
            -- Selagi belum mancing, tampilkan prompt di layar kalau lagi
            -- berdiri di/tepi air, biar pemain tahu harus pencet Arrow Kanan.
            -- JISUNG PATCH: HUD debug area mancing (matikan dengan Fishing.DEBUG_HUD = false).
            -- Tampil kalau kamu dalam radius 150 m dari area galatama: koordinatmu + status tiap syarat.
            if Fishing.DEBUG_HUD == true then -- JISUNG PATCH: default MATI (set Fishing.DEBUG_HUD = true kalau mau nyalakan lagi)
                local hx, hy, hz = getPedCoords()
                if hx then
                    local cx, cy = (ZONE_MIN_X + ZONE_MAX_X) / 2, (ZONE_MIN_Y + ZONE_MAX_Y) / 2
                    if math.abs(hx - cx) < 150.0 and math.abs(hy - cy) < 150.0 then
                        local okXY = Fishing.inZone(hx, hy)
                        local okZ = math.abs(hz - ZONE_Z) <= FISH_ZONE_Z_TOL
                        drawScreenText(string.format("POS  x=%.2f  y=%.2f  z=%.2f", hx, hy, hz), 0.5, 0.78, 0.38)
                        drawScreenText(string.format("AREA KOTAK: %s   (z: %s, selisih %.1f, maks %.1f)",
                            okXY and "OK" or "GAGAL (di luar kotak)", okZ and "OK" or "GAGAL", math.abs(hz - ZONE_Z), FISH_ZONE_Z_TOL), 0.5, 0.81, 0.34)
                    end
                end
            end
            if isNearWater() then
                drawScreenText("Tekan ~INPUT_FRONTEND_RIGHT~ untuk mancing")
            end
            return
        end
        -- Kalau rod tiba-tiba hilang, buat lagi.
        if state.rod == 0 then
            createRod()
        elseif not state.rodPendingHide then
            pcall(function()
                if not N.DOES_ENTITY_EXIST(state.rod) then
                    state.rod = 0
                    return
                end
                N.SET_ENTITY_VISIBLE(state.rod, true)
                N.FREEZE_ENTITY_POSITION(state.rod, false)
                -- Cuma re-attach kalau memang lepas. Kalau dipaksa attach tiap
                -- tick, transform-nya kereset terus dan gerakannya jadi patah-
                -- patah, jadi joran nggak keliatan ikut gerakan tangan.
                if not isRodAttached(ped, state.rod) then
                    attachRodToHand(ped, state.rod)
                end
            end)
        end
        -- Jika keluar dari air, otomatis berhenti.
        if not isNearWater() then
            Fishing.Stop()
            notify("~y~[Fishing] Keluar dari area galatama_jisung.")
            return
        end
        -- =====================================================
        -- Minigame: nunggu sambaran -> power meter (tekan X di zona x3).
        -- =====================================================
        local timer = getGameTimer()
        -- Gambar UI minigame (bar sambaran / power meter) tiap frame.
        drawMinigameUI(timer)
        if state.waitingBite then
            if timer >= state.biteAt then
                -- Ikan menyambar: langsung mulai sesi power meter.
                state.waitingBite = false
                state.checking = true
                state.round = 0
                state.powerValue = math.random(0, 100)
                state.powerDir = (math.random(0, 1) == 0) and 1 or -1
                state.powerSpeed = POWER_SPEED_START
                state.targetWidth = POWER_TARGET_WIDTH_START
                randomizeTargetCenter()
                state.checkDeadline = timer + POWER_TIME_LIMIT_MS
                notify("~o~[Fishing] Ada tarikan! Tekan X saat indikator masuk zona!")
            end
        elseif state.checking then
            -- Gerakkan indikator bolak-balik di sepanjang bar (0-100).
            state.powerValue = state.powerValue + state.powerDir * state.powerSpeed
            if state.powerValue >= 100 then
                state.powerValue = 100
                state.powerDir = -1
            elseif state.powerValue <= 0 then
                state.powerValue = 0
                state.powerDir = 1
            end
            local pressed = false
            pcall(function()
                pressed = N.IS_DISABLED_CONTROL_JUST_PRESSED(0, CONTROL_HOOK)
            end)
            if pressed then
                -- Zona target posisinya diacak (state.targetCenter), lebarnya state.targetWidth.
                local zoneMin = state.targetCenter - state.targetWidth / 2
                local zoneMax = state.targetCenter + state.targetWidth / 2
                if state.powerValue >= zoneMin and state.powerValue <= zoneMax then
                    state.round = state.round + 1
                    if state.round >= POWER_ROUNDS_NEEDED then
                        state.fishCaught = state.fishCaught + 1
                        notify("~g~[Fishing] Dapat ikan! Total tangkapan: " .. tostring(state.fishCaught))
                        scheduleNextBite()
                    else
                        -- Berhasil, tapi belum selesai: zona makin kecil & indikator makin cepat.
                        state.targetWidth = math.max(POWER_TARGET_MIN_WIDTH, state.targetWidth - POWER_TARGET_SHRINK)
                        randomizeTargetCenter()
                        state.powerSpeed = state.powerSpeed + POWER_SPEED_STEP
                        notify("~g~[Fishing] Kena (" .. tostring(state.round) .. "/" .. tostring(POWER_ROUNDS_NEEDED) .. ")! Zona makin kecil, hati-hati.")
                    end
                else
                    -- Meleset sekali langsung gagal, ikan lepas.
                    notify("~r~[Fishing] Meleset! Ikan lepas.")
                    scheduleNextBite()
                end
            elseif timer >= state.checkDeadline then
                notify("~y~[Fishing] Waktu habis, ikan lepas.")
                scheduleNextBite()
            end
        end
    end
    local function onFrame()
        local ok, err = pcall(tick)
        if not ok then
            notify("~r~[Fishing] Error: " .. tostring(err))
        end
    end
    local function onShutdown()
        pcall(Fishing.Stop)
    end
    pcall(function()
        math.randomseed(getGameTimer())
    end)
    return { onFrame = onFrame, onShutdown = onShutdown }
end
----------------------------------------------------------------------
-- 5) LIFT SYSTEM  (lift_system.lua)
----------------------------------------------------------------------
local function createLift()
    -- ============================================================
    -- Teleport / Lift Script for GTA V (Velora native wrapper)
    -- ============================================================
    -- Requires: natives.lua loaded beforehand (defines global `Native`)
    -- Usage:
    --   Native.TELEPORT_TO(x, y, z)          -- teleport to exact coords
    --   Native.LIFT_PLAYER(height)           -- lift player straight up by `height` (default 20.0)
    --   Native.TELEPORT_FORWARD(distance)    -- teleport forward along current heading
    -- ============================================================
    local N = HubNativeStrict -- proxy native hub (input dipalsukan saat menu hub terbuka)
    -- Small helper: get player ped handle
    local function getPlayerPed()
        -- PLAYER_ID() returns the local player index, PLAYER_PED_ID() the ped handle
        return N.PLAYER_PED_ID()
    end
    -- Teleport the player to an exact world coordinate.
    -- clearArea = true drops nearby physics/vehicles so the teleport doesn't get stuck
    function N.TELEPORT_TO(x, y, z)
        local ped = getPlayerPed()
        -- Freeze the ped briefly so physics doesn't fight the teleport
        N.FREEZE_ENTITY_POSITION(ped, true)
        -- SET_ENTITY_COORDS(entity, x, y, z, xAxis, yAxis, zAxis, clearArea)
        N.SET_ENTITY_COORDS(ped, x, y, z, false, false, false, true)
        N.FREEZE_ENTITY_POSITION(ped, false)
    end
    -- Lift the player straight up (or down with a negative value) by `height` units.
    -- Default height is 20.0 game units if not specified.
    function N.LIFT_PLAYER(height)
        height = height or 20.0
        local ped = getPlayerPed()
        -- GET_ENTITY_COORDS(entity, alive) returns a vector3
        local pos = N.GET_ENTITY_COORDS(ped, true)
        N.SET_ENTITY_COORDS(ped, pos.x, pos.y, pos.z + height, false, false, false, true)
    end
    -- Teleport the player forward (relative to current heading) by `distance` units.
    function N.TELEPORT_FORWARD(distance)
        distance = distance or 10.0
        local ped = getPlayerPed()
        local pos = N.GET_ENTITY_COORDS(ped, true)
        local heading = N.GET_ENTITY_HEADING(ped)
        -- Convert heading (degrees) to a forward offset
        local rad = heading * (math.pi / 180.0)
        local offsetX = -math.sin(rad) * distance
        local offsetY = math.cos(rad) * distance
        N.SET_ENTITY_COORDS(ped, pos.x + offsetX, pos.y + offsetY, pos.z, false, false, false, true)
    end
    -- ============================================================
    -- Named location points (floors)
    -- ============================================================
    local LOCATIONS = {
        ["lantai_1"] = { x = -411.830139, y = 1151.86475, z = 327.561432 },
        ["lantai_2"] = { x = -415.2888, y = 1152.7915, z = 331.5178 },
        ["lantai_3"] = { x = -417.560669,  y = 1153.40027,   z = 365.248932 },
    }
    -- Teleport to a named location from the LOCATIONS table above.
    -- Usage: Native.TELEPORT_TO_POINT("lantai_1")
    function N.TELEPORT_TO_POINT(name)
        local point = LOCATIONS[name]
        if not point then
            print("[teleport.lua] Unknown location: " .. tostring(name))
            return false
        end
        N.TELEPORT_TO(point.x, point.y, point.z)
        return true
    end
    -- ============================================================
    -- LIFT PROMPT (notif "Tekan panah kanan untuk naik/turun lift")
    -- Pola non-blocking sama seperti fuel_system.lua: semua logika
    -- jalan di dalam onFrame(), tidak ada while-loop / native WAIT.
    -- ============================================================
    local function ncall(name, ...)
        if N and N[name] then return N[name](...) end
        return nil
    end
    local function notify(msg)
        if Velora and Velora.Print then Velora.Print(msg) end
    end
    local LiftConfig = {
        controlRight = 190,   -- INPUT_MOVE_RIGHT_ONLY (panah kanan / D) -> naik
        controlLeft  = 189,   -- INPUT_MOVE_LEFT_ONLY  (panah kiri / A)  -> turun
        promptRadius = 2.5,   -- jarak (meter) supaya notif mulai muncul
    }
    local TELEPORT_COOLDOWN_MS = 800  -- jeda setelah pakai lift, biar tombol yg masih
                                        -- ditahan gak langsung trigger lift berikutnya
    local nextAllowedTeleportAt = 0
    -- Daftar pilihan lift per lantai. Satu lantai boleh punya lebih dari
    -- satu pilihan (contoh: lantai_2 bisa naik ke lantai_3 ATAU turun ke
    -- lantai_1), masing-masing dengan tombol dan tujuan sendiri.
    local LiftPoints = {
        { at = "lantai_1", goTo = "lantai_2", control = LiftConfig.controlRight, label = "Tekan ~INPUT_FRONTEND_RIGHT~ untuk naik lift" },
        { at = "lantai_2", goTo = "lantai_1", control = LiftConfig.controlLeft,  label = "Tekan ~INPUT_FRONTEND_LEFT~ untuk turun lift" },
        { at = "lantai_2", goTo = "lantai_3", control = LiftConfig.controlRight, label = "Tekan ~INPUT_FRONTEND_RIGHT~ untuk naik lift" },
        { at = "lantai_3", goTo = "lantai_2", control = LiftConfig.controlLeft,  label = "Tekan ~INPUT_FRONTEND_LEFT~ untuk turun lift" },
    }
    local function drawPrompt(text, lineIndex)
        lineIndex = lineIndex or 0
        if JISUNG_ICONS and JISUNG_ICONS.line("➡  " .. text, 0.5, 0.83 - (lineIndex * 0.03), 0.38, 255, 255, 255, 220, 0, "center") then return end
        ncall("SET_TEXT_FONT", 0)
        ncall("SET_TEXT_SCALE", 0.38, 0.38)
        ncall("SET_TEXT_COLOUR", 255, 255, 255, 220)
        ncall("SET_TEXT_OUTLINE")
        ncall("SET_TEXT_CENTRE", true)
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", "➡  " .. text)
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", 0.5, 0.83 - (lineIndex * 0.03))
    end
    local function distanceToPoint(p, point)
        local px, py, pz = ncall("GET_ENTITY_COORDS", p, true)
        if not px then return 999.0 end
        return ncall("VDIST", px, py, pz, point.x, point.y, point.z)
    end
    -- Dipanggil otomatis tiap frame oleh Velora. Kalau file ini sudah
    -- punya onFrame lain di project kamu, gabungkan isi fungsi di bawah
    -- ini ke dalam onFrame yang sudah ada, jangan definisikan dua kali.
    local function onFrame()
        local p = getPlayerPed()
        local now = ncall("GET_GAME_TIMER") or 0
        local shownCount = 0
        for _, lift in ipairs(LiftPoints) do
            local point = LOCATIONS[lift.at]
            if point and distanceToPoint(p, point) <= LiftConfig.promptRadius then
                drawPrompt(lift.label, shownCount)
                shownCount = shownCount + 1
                if now >= nextAllowedTeleportAt and ncall("IS_CONTROL_JUST_PRESSED", 0, lift.control) then
                    -- DEBUG SEMENTARA: konfirmasi tujuan yang benar-benar dieksekusi.
                    -- Hapus baris print ini kalau sudah yakin arahnya benar.
                    print(string.format("[LIFT DEBUG] dari '%s' -> tujuan '%s' (%.4f, %.4f, %.4f)",
                        lift.at, lift.goTo, LOCATIONS[lift.goTo].x, LOCATIONS[lift.goTo].y, LOCATIONS[lift.goTo].z))
                    N.TELEPORT_TO_POINT(lift.goTo)
                    nextAllowedTeleportAt = now + TELEPORT_COOLDOWN_MS
                end
            end
        end
    end
    -- ============================================================
    -- Example usage (uncomment / wire up to your own menu or keybinds)
    -- ============================================================
    -- N.TELEPORT_TO(215.0, -810.0, 30.0)  -- teleport to a fixed location
    -- N.LIFT_PLAYER(50.0)                 -- lift 50 units into the air
    -- N.TELEPORT_FORWARD(15.0)            -- teleport 15 units in front of you
    -- N.TELEPORT_TO_POINT("lantai_1")     -- teleport to floor 1
    -- N.TELEPORT_TO_POINT("lantai_2")     -- teleport to floor 2
    -- Script aslinya menambahkan helper ke tabel Native global
    -- (Native.TELEPORT_TO dst). Dipertahankan supaya pemanggil lain tetap jalan.
    if RawNative then
        RawNative.TELEPORT_TO       = N.TELEPORT_TO
        RawNative.LIFT_PLAYER       = N.LIFT_PLAYER
        RawNative.TELEPORT_FORWARD  = N.TELEPORT_FORWARD
        RawNative.TELEPORT_TO_POINT = N.TELEPORT_TO_POINT
    end
    return { onFrame = onFrame, LOCATIONS = LOCATIONS }
end
----------------------------------------------------------------------
-- 6) MIE GACOAN  (gacoan_shop.lua)
----------------------------------------------------------------------
local function createGacoan()
    --[[
        ============================================================
         GACOAN NOODLE SHOP  (versi aman -- pola sama seperti drag_race_201m.lua)
        ============================================================
        Kenapa versi sebelumnya tidak bisa di-toggle:
        - Versi lama pakai `while true do ... N.WAIT(0) end` di top-level.
          Itu BLOCKING dan tidak cocok dengan loader Velora, yang justru
          memanggil onFrame() SENDIRI tiap frame. Loop manual seperti itu
          bikin toggle on/off tidak pernah "nyambung" ke sistem Velora.
        POLA AMAN (sama seperti drag_race_201m.lua):
        - TIDAK ada while-loop / N.WAIT di top-level. Semua logika ada di
          tick() (state machine), dipanggil dari onFrame() yang Velora
          panggil sendiri tiap frame.
        - Semua native dipanggil lewat ncall() -> kalau ada yang tidak ada
          di natives.lua, tidak crash.
        - onShutdown() cuma mereset state & melepas kontrol -- tidak ada
          entity yang dibuat di script ini jadi tidak ada yang perlu dihapus.
        - Script return module table di baris terakhir (return Gacoan),
          sama seperti drag_race_201m.lua (return DragRace).
        Cara pakai:
        1. Ganti SHOP_LOCATION & PICKUP_LOCATION di bawah sesuai koordinatmu.
        2. Toggle ON script ini lewat menu Velora kamu.
        3. Dekati SHOP_LOCATION -> panah muncul -> makin dekat -> prompt "Tekan E" ->
           tekan E -> menu muncul.
        4. Di menu: UP/DOWN pilih baris (item makanan/minuman, ATAU baris
           "PESAN" paling bawah), LEFT/RIGHT ganti tab MAKANAN/MINUMAN.
           X: kalau nyorot item -> tambah ke keranjang (kotak centang di
           kanan tiap item nyala + nunjuk qty); kalau nyorot baris "PESAN" ->
           lanjut ke konfirmasi & bayar. Tombol KOTAK/Square gamepad
           (Xbox: X) kurangi qty item yang lagi disorot. BACKSPACE batal &
           tutup. Selagi menu ini terbuka, panah atas (buka HP), tahan
           panah bawah (roda ganti karakter), R2, dan bulat (pukulan)
           otomatis dimatikan supaya tidak sengaja kepencet di belakang menu.
        5. Di layar konfirmasi: cek total harga, ENTER bayar, BACKSPACE kembali
           ubah pesanan.
        6. Setelah bayar, tunggu 1 menit (boleh pergi dulu). Setelah matang,
           muncul notif + blip/rute ke PICKUP_LOCATION.
        7. Datangi PICKUP_LOCATION -> tekan E untuk ambil pesanan (nampan
           otomatis nempel & dibawa).
        8. Bawa nampan ke salah satu titik duduk yang disediakan (SEAT_LOCATIONS
           -- bisa lebih dari satu kursi/meja). Skrip otomatis pakai kursi
           TERDEKAT dari posisi pemain. Selama masih di luar SEAT_RADIUS dari
           kursi terdekat itu, panah kanan tidak berfungsi. Begitu masuk
           SEAT_RADIUS, muncul prompt "tekan PANAH KANAN" -> tekan panah
           kanan: pemain otomatis duduk PERSIS di kursi itu (posisi + heading
           kursi), dan nampan dipindah dari tangan ke meja tepat di depan
           pemain (dihitung dari kursi itu +
           TABLE_FORWARD_OFFSET/TABLE_RIGHT_OFFSET/TABLE_HEIGHT_OFFSET).
        9. Selagi makan, kamera otomatis ganti jadi sudut sinematik close-up
           (+ garis hitam letterbox atas/bawah) sampai berdiri -- tuning di
           EAT_CAM_FORWARD_OFFSET/EAT_CAM_RIGHT_OFFSET/EAT_CAM_HEIGHT_OFFSET/
           EAT_CAM_FOV kalau sudutnya belum pas di kursi aslimu. Tekan E
           kapan saja buat berdiri lebih awal (kamera balik normal), atau
           tunggu EAT_DURATION_MS habis -> otomatis berdiri & nampan hilang.
    --]]
    local N = HubNative -- proxy native hub (input dipalsukan saat menu hub terbuka)
    local unpack = table.unpack or unpack -- kompatibilitas Lua 5.1/5.2+
    -- Sama seperti pola tiap native call dibungkus pcall sendiri-sendiri di
    -- fishing.lua: kalau native-nya ADA tapi lempar error pas dipanggil
    -- (argumen salah, handle sudah tidak valid, dsb), itu ditangkap di sini
    -- dan cukup balikin nil -- tidak boleh ikut menjalar sampai bikin macet.
    local function _pret(ok, ...) if ok then return ... end return nil end
    local function ncall(name, ...)
        if not (N and N[name]) then return nil end
        return _pret(pcall(N[name], ...))
    end
    local function notify(msg)
        if Velora and Velora.Print then Velora.Print(msg) end
    end
    local function ped()
        return ncall("PLAYER_PED_ID")
    end
    local function now()
        return ncall("GET_GAME_TIMER") or 0
    end
    -- Native bisa mengembalikan true/false ATAU 1/0 -- samakan.
    local function truthy(v)
        if v == true then return true end
        if type(v) == "number" then return v ~= 0 end
        return false
    end
    -- GET_ENTITY_COORDS bisa 3 angka / tabel / vector -- semua ditangani.
    local function getCoords(entity)
        if not entity then return nil end
        local a, b, c = ncall("GET_ENTITY_COORDS", entity, true)
        if type(a) == "number" and type(b) == "number" and type(c) == "number" then
            return a, b, c
        end
        if type(a) == "table" then
            local x, y, z = a.x or a[1], a.y or a[2], a.z or a[3]
            if type(x) == "number" and type(y) == "number" and type(z) == "number" then
                return x, y, z
            end
        end
        return nil
    end
    local function dist3(x1, y1, z1, x2, y2, z2)
        local dx, dy, dz = x1 - x2, y1 - y2, z1 - z2
        return math.sqrt(dx * dx + dy * dy + dz * dz)
    end
    ----------------------------------------------------------------
    -- KONFIGURASI
    ----------------------------------------------------------------
    local SHOP_LOCATION   = { x = -2836.92456, y = 13.7067413, z = 15.1291056 } -- << GANTI koordinat toko
    local PICKUP_LOCATION = { x = -2840.57031, y = 6.54570436, z = 16.0931854 } -- titik ambil makanan setelah matang
    -- Kursi tunggu -- MUNCUL/AKTIF cuma selagi fase "preparing" (masak),
    -- supaya pemain bisa duduk sambil nunggu pesanan matang alih-alih cuma
    -- berdiri. `heading` = arah hadap pemain pas duduk (derajat, sama aturan
    -- seperti heading di SEAT_LOCATIONS) -- GANTI kalau arah hadapnya belum
    -- pas dengan kursi aslinya di game.
    local WAIT_SEAT_LOCATION = { x = -2838.13232, y = 4.951698, z = 15.31, heading = 78.6 } -- << GANTI heading kalau arah hadap belum pas
    -- Titik-titik duduk resmi -- BISA LEBIH DARI SATU. Tiap kali pemain lagi
    -- bawa nampan (fase "carrying"), skrip otomatis nyari kursi TERDEKAT dari
    -- daftar di bawah ini (lihat findNearestSeat()) -- jadi kalau mau nambah
    -- meja/kursi lain lagi nanti, tinggal tambah entry baru di sini, tidak
    -- perlu ubah logika di tempat lain. `heading` = arah hadap pemain pas
    -- duduk (derajat, 0 = hadap utara/+Y, 90 = hadap timur/+X, dst -- sama
    -- seperti SET_ENTITY_HEADING). GANTI heading tiap kursi sesuai arah
    -- kursi aslinya: berdiri di titik itu di game, panggil GET_ENTITY_HEADING
    -- ke ped kamu (mis. lewat command/menu debug), lalu isi angkanya di sini.
    -- Field opsional `tableX/tableY/tableZ` di sebuah kursi = posisi ABSOLUT
    -- taruh nampan buat kursi itu (dipakai APA ADANYA, tidak dihitung dari
    -- heading/offset lagi). `camX/camY/camZ` = posisi ABSOLUT kamera sinematik
    -- selagi makan di kursi itu (juga dipakai apa adanya). Kalau field-field
    -- ini tidak diisi di sebuah kursi, posisi meja/kamera tetap dihitung
    -- relatif dari heading + offset seperti biasa (lihat computeTablePosition()
    -- dan computeEatCamPosition()).
    local SEAT_LOCATIONS = {
        { x = -2836.11621, y = 1.34486377,  z = 15.31,      heading = 338.3 },
        {
            x = -2821.10474, y = -15.2754364, z = 14.7448034, heading = 78.6, -- << GANTI heading kursi ini kalau arah hadapnya belum pas
            tableX = -2821.813, tableY = -15.0817757, tableZ = 15.13531, -- posisi nampan absolut khusus kursi ini
            camX = -2821.23486, camY = -13.4929018, camZ = 15.51843, -- posisi kamera sinematik absolut khusus kursi ini
        },
    }
    local OUTER_RADIUS    = 15.0 -- jarak mulai muncul panah/marker 3D
    local INTERACT_RADIUS = 2.5  -- jarak munculnya prompt "Tekan E"
    local CANCEL_RADIUS   = 6.0  -- kalau player menjauh segini selagi menu terbuka -> tutup otomatis
    local SEAT_RADIUS     = 1.5  -- jarak dari kursi terdekat supaya panah kanan aktif buat duduk & makan
    local WAIT_SEAT_RADIUS = 1.5 -- jarak dari WAIT_SEAT_LOCATION supaya panah kanan aktif buat duduk nunggu
    -- Cari entry di SEAT_LOCATIONS yang paling dekat dari posisi (px,py,pz)
    -- yang diberikan. Dipanggil tiap tick selagi fase "carrying" supaya
    -- pemain bisa duduk di kursi manapun yang paling deket, bukan cuma
    -- kursi pertama di daftar.
    local function findNearestSeat(px, py, pz)
        local nearest, nearestDist = nil, math.huge
        for _, seat in ipairs(SEAT_LOCATIONS) do
            local d = dist3(px, py, pz, seat.x, seat.y, seat.z)
            if d < nearestDist then
                nearest, nearestDist = seat, d
            end
        end
        return nearest, nearestDist
    end
    -- Skenario bawaan game buat animasi duduk -- tidak butuh REQUEST_ANIM_DICT
    -- manual (langsung jalan begitu dipanggil, tidak kayak CARRY_ANIM_DICT
    -- yang perlu nunggu loading). Ganti nama skenario ini kalau environment
    -- kamu punya skenario duduk lain yang lebih pas/tersedia.
    -- Skenario bawaan game buat pose duduk di kursi (lower-body) -- tidak
    -- butuh REQUEST_ANIM_DICT manual (langsung jalan begitu dipanggil,
    -- tidak kayak CARRY_ANIM_DICT yang perlu nunggu loading). Ganti nama
    -- skenario ini kalau environment kamu punya skenario duduk lain yang
    -- lebih pas/tersedia.
    local SEAT_SCENARIO = "PROP_HUMAN_SEAT_CHAIR"
    -- Animasi MAKAN, dimainkan SEBAGAI OVERLAY di atas pose duduk dari
    -- SEAT_SCENARIO di atas -- flag 49 = REPEAT + UPPERBODY + ENABLE_PLAYER
    -- _CONTROL (sama seperti CARRY_ANIM_DICT), jadi cuma badan atas yang
    -- ikut animasi makan sementara pose duduk dari skenario tetap jalan.
    -- Default di bawah ("mp_player_inteat@burger") adalah anim makan
    -- bawaan GTA Online (dipakai pas makan Snack) -- INI KEMUNGKINAN PERLU
    -- DIGANTI kalau environment/anim pack kamu beda; tinggal ganti nama
    -- dict & clip-nya di sini.
    local EAT_ANIM_DICT = "mp_player_inteat@burger"
    local EAT_ANIM_NAME = "mp_player_int_eat_burger"
    -- Posisi meja dihitung relatif dari SEAT_LOCATION + heading di atas,
    -- BUKAN koordinat absolut -- supaya otomatis ikut kalau SEAT_LOCATION
    -- kamu ganti. forward = jarak meja di depan pemain (searah heading),
    -- right = geser kiri(-)/kanan(+) dari arah hadap, height = naik/turun
    -- sedikit dari Z kursi biar nampan rata di permukaan meja.
    -- INI KEMUNGKINAN BESAR PERLU DITUNING sesuai model meja aslinya.
    local TABLE_FORWARD_OFFSET = 0.6
    local TABLE_RIGHT_OFFSET   = 0.1
    local TABLE_HEIGHT_OFFSET  = 0.42
    -- Kamera sinematik selagi makan -- aktif otomatis begitu pemain duduk
    -- (sitDownToEat()), dan dilepas lagi begitu berdiri (standUpFromEating())
    -- atau kalau script di-toggle off pas masih di fase "eating".
    local EAT_CAM_ENABLED = true
    -- Posisi kamera dihitung RELATIF dari SEAT_LOCATION + heading, sama pola
    -- seperti TABLE_FORWARD_OFFSET/TABLE_RIGHT_OFFSET di atas -- forward =
    -- maju(+)/mundur(-) dari kursi, right = geser kiri(-)/kanan(+) dari arah
    -- hadap pemain, height = tinggi kamera dari Z kursi. INI KEMUNGKINAN
    -- PERLU DITUNING dikit biar sudut "close-up dari samping" pas di kursi
    -- aslimu.
    local EAT_CAM_FORWARD_OFFSET = 1.2
    local EAT_CAM_RIGHT_OFFSET   = 0.7
    local EAT_CAM_HEIGHT_OFFSET  = 0.85
    -- Titik yang disorot kamera, relatif dari SEAT_LOCATION (kira-kira
    -- setinggi kepala pemain waktu duduk). Field of view lebih sempit dari
    -- default (~50) biar kerasa "close-up" ala sinematik, bukan kayak
    -- kamera gameplay biasa.
    local EAT_CAM_LOOKAT_HEIGHT_OFFSET = 0.55
    local EAT_CAM_FOV                  = 35.0
    -- Lama transisi (ms) waktu kamera masuk/keluar -- easing halus, bukan
    -- potong langsung.
    local EAT_CAM_TRANSITION_MS = 1200
    -- Tinggi garis hitam letterbox atas & bawah layar (pecahan tinggi layar,
    -- 0 = mati) -- ini aksen "sinematik ala film" selagi makan.
    local EAT_CAM_LETTERBOX_HEIGHT = 0.06
    local EAT_DURATION_MS = 30 * 1000 -- lama makan sebelum otomatis berdiri (bisa disingkat E lebih awal)
    local PREPARE_DURATION_MS = 1 * 60 * 1000 -- 1 menit waktu masak
    -- Model object (prop) makanan yang muncul secara fisik di titik ambil
    -- setelah pesanan matang. Kalau nama model ini tidak ada di environment
    -- kamu, GET_HASH_KEY otomatis balikin 0 dan prop cuma tidak muncul (tidak
    -- crash) -- tinggal ganti ke nama model lain yang tersedia.
    local PICKUP_PROP_MODEL = "prop_food_tray_02"
    -- Animasi + attach point buat "bawa makanan" pas E ditekan di titik
    -- ambil. Bone attach & pola loading-nya disalin dari fishing.lua
    -- (SKEL_R_Hand + konversi tag->index lewat GET_PED_BONE_INDEX).
    local CARRY_ANIM_DICT   = "anim@heists@box_carry@"
    local CARRY_ANIM_NAME   = "idle"
    -- TIDAK ada durasi/auto-selesai lagi -- nampan tetap dipegang terus
    -- selagi fase "carrying", baru dilepas begitu pemain sendiri menekan E
    -- lagi (tanda "duduk & makan").
    -- SKEL_Spine3 (bukan tangan) -- karena anim "box_carry" itu gerakan dua
    -- tangan ke depan dada, jadi nampan lebih pas nempel di dada/spine
    -- daripada di satu tangan seperti joran di fishing.lua.
    local CARRY_BONE_TAG = 24818 -- SKEL_Spine3 (bone TAG, dikonversi ke index lewat GET_PED_BONE_INDEX)
    -- Titik awal buat nampan dipegang dua tangan di depan dada, rata datar.
    -- INI KEMUNGKINAN BESAR MASIH PERLU DITUNING SEDIKIT di game kamu --
    -- geser CARRY_POS_Y (maju/mundur dari dada) & CARRY_POS_Z (naik/turun)
    -- dulu sampai pas, baru puter CARRY_ROT_X kalau nampannya masih miring
    -- (bukan rata horizontal).
    local CARRY_POS_X, CARRY_POS_Y, CARRY_POS_Z = -0.25, 0.50, -0.0
    local CARRY_ROT_X, CARRY_ROT_Y, CARRY_ROT_Z = 0.0, 90.0, 0.0
    -- Set true buat lihat notif debug (hash model, sukses/gagal CREATE_OBJECT,
    -- dll) selagi nyari tahu kenapa prop belum muncul. Matikan kalau sudah beres.
    local DEBUG_GACOAN = false
    local CTRL_INTERACT = 51  -- E
    local CTRL_UP       = 172
    local CTRL_DOWN     = 173
    local CTRL_LEFT     = 174
    local CTRL_RIGHT    = 175
    local CTRL_CONFIRM  = 176 -- Enter / A -> dipakai untuk BAYAR di layar konfirmasi
    local CTRL_BACK     = 177 -- Backspace / Esc
    local CTRL_ADD      = 137 -- X (INPUT_SPECIAL_ABILITY) -> tambah item terpilih ke keranjang
    local CTRL_REMOVE   = 178 -- Kotak/Square (PS) atau "X" (Xbox) -- INPUT_FRONTEND_X -> kurangi 1 qty item yang lagi disorot
    -- Kontrol dunia (bukan navigasi UI) yang perlu dimatikan SELAGI menu
    -- Gacoan terbuka, supaya panah atas/bawah & tombol pukulan yang
    -- kepencet gak sengaja tidak memicu aksi di belakang menu. Buat
    -- pukulan sengaja dimatikan LEBIH DARI SATU control ID sekaligus
    -- (24/25 generic attack-aim, 140-143 melee spesifik) karena R2/Bulat
    -- di gamepad bisa kebaca sebagai salah satu dari beberapa control ID
    -- ini tergantung situasi in-game -- kalau cuma matiin satu ID kadang
    -- masih ada ID lain yang tetap nembus.
    local CTRL_PHONE            = 27  -- Panah Atas (dunia, beda dari CTRL_UP=172 yang cuma buat navigasi UI) -> buka HP
    local CTRL_CHARACTER_WHEEL  = 19  -- Tahan Panah Bawah -> roda ganti karakter (Michael/Franklin/Trevor)
    local CTRL_ATTACK           = 24  -- R2/RT/klik-kiri -> serangan umum (termasuk pukulan tangan kosong)
    local CTRL_AIM              = 25  -- L2/LT/klik-kanan -> aim (sering jadi syarat sebelum pukulan/takedown kebaca)
    local CTRL_MELEE_LIGHT       = 140 -- pukulan ringan (varian melee-spesifik)
    local CTRL_MELEE_HEAVY       = 141 -- Bulat/B -> pukulan berat (varian melee-spesifik)
    local CTRL_MELEE_ALTERNATE   = 142 -- pukulan alternatif
    local CTRL_MELEE_BLOCK       = 143 -- block/tahan pukulan
    local MENU_COMBAT_CONTROLS = {
        CTRL_ATTACK, CTRL_AIM,
        CTRL_MELEE_LIGHT, CTRL_MELEE_HEAVY, CTRL_MELEE_ALTERNATE, CTRL_MELEE_BLOCK,
    }
    ----------------------------------------------------------------
    -- TEMA WARNA "GACOAN" (papan tulis navy-hitam + judul pink + aksen cyan)
    ----------------------------------------------------------------
    -- Meniru papan menu toko asli: latar papan tulis biru gelap/hitam,
    -- judul kategori (NOODLE/DIMSUM/BEVERAGE) pink cerah, dan nama item +
    -- harga warna cyan/toska. Kalau mau ganti nuansa, cukup ubah angka RGB
    -- di bawah ini -- semua elemen UI menu ambil warna dari tabel ini.
    local THEME = {
        bgPanel   = { 24, 28, 38, 235 },    -- panel utama, papan tulis navy gelap hampir hitam
        header    = { 236, 72, 153, 255 },  -- pink cerah buat header/tab aktif (judul kategori)
        headerTxt = { 24, 28, 38 },         -- teks di atas header pink -> navy gelap biar kebaca
        tabOff    = { 40, 46, 60, 230 },    -- tab tidak aktif -> navy sedikit lebih terang dari panel
        rowSel    = { 236, 72, 153, 235 },  -- baris item terpilih -> pink terang (senada header)
        rowOff    = { 32, 37, 49, 220 },    -- baris item tidak terpilih -> navy gelap
        gold      = { 86, 214, 214 },       -- aksen cyan/toska (harga, garis bantu, catatan) -- pengganti emas
        textLight = { 235, 245, 248 },      -- teks utama (nama item) -> putih kebiruan
        textDark  = { 20, 24, 32 },         -- teks di atas latar terang (pink) -> navy gelap
        marker    = { 236, 72, 153, 210 },  -- warna marker 3D di dunia game -> pink senada tema
    }
    -- Nama texture dictionary yang berisi foto-foto menu.
    -- Siapkan file .ytd (atau format yang didukung Velora kamu) berisi
    -- texture dengan nama-nama persis seperti field `icon` di tiap item
    -- di bawah (mis. texture "es_teh" untuk item Es Teh). Kalau texture
    -- belum ada / gagal load, UI otomatis fallback ke kotak inisial huruf
    -- supaya menu tetap jalan tanpa foto.
    local ICON_TXD = "gacoan_menu_icons"
    local MENU_FOOD = {
        { name = "Mie Gacoan",     price = 10500, icon = "mie_gacoan" },
        { name = "Mie Suit",       price = 9500,  icon = "mie_suit" },
        { name = "Mie Hompimpa",   price = 10500, icon = "mie_hompimpa" },
        { name = "Udang Keju",     price = 8500,  icon = "udang_keju" },
        { name = "Udang Rambutan", price = 8500,  icon = "udang_rambutan" },
        { name = "Siomay Ayam",    price = 8500,  icon = "siomay_ayam" },
        { name = "Lumpia Udang",   price = 8500,  icon = "lumpia_udang" },
        { name = "Pangsit Goreng", price = 9500,  icon = "pangsit_goreng" },
    }
    local MENU_DRINK = {
        { name = "Es Teh",         price = 4000, icon = "es_teh" },
        { name = "Es Jeruk",       price = 5000, icon = "es_jeruk" },
        { name = "Air Mineral",    price = 4000, icon = "air_mineral" },
        { name = "Es Lemon Tea",   price = 6000, icon = "es_lemon_tea" },
        { name = "Es Gobak Sodor", price = 8500, icon = "es_gobak_sodor" },
    }
    -- Jumlah baris ITEM (di luar baris "PESAN") yang ditampilkan sekaligus
    -- di dalam panel. Kalau daftar menu (mis. MAKANAN yang isinya 8 item)
    -- lebih panjang dari ini, sisanya tidak digambar sekaligus -- daftar
    -- otomatis "scroll" mengikuti baris yang lagi disorot lewat UP/DOWN,
    -- dan panah kecil di atas/bawah daftar nunjukin masih ada item lain.
    local MENU_ITEMS_VISIBLE = 5
    ----------------------------------------------------------------
    -- STATE
    ----------------------------------------------------------------
    local state = {
        phase = "idle", -- idle | menu | confirm | preparing | ready | carrying | eating
        currentTab    = "food", -- food | drink
        selectedIndex = 1,
        scrollOffset  = 1, -- index item PALING ATAS yang lagi kelihatan di daftar (buat scroll)
        cart = {}, -- array of { item = <menu item ref>, qty = number }
        orderStartedAt = 0,  -- GET_GAME_TIMER waktu mulai masak
        pickupBlip     = nil,
        pickupProp          = 0,     -- handle object prop makanan di titik ambil
        pickupPropModel     = 0,     -- hash model yang sudah di-request
        pickupPropRequested = false,
        carryAnimRequested = false,
        carryAnimLoaded    = false,
        carryAnimPlaying   = false,
        eatAnimRequested = false,
        eatAnimLoaded    = false,
        eatAnimPlaying   = false,
        eatingStartedAt = 0, -- GET_GAME_TIMER waktu pemain mulai duduk & makan
        waitingSeated   = false, -- lagi duduk di WAIT_SEAT_LOCATION selagi fase "preparing" atau tidak
        activeSeat      = SEAT_LOCATIONS[1], -- kursi terdekat yang lagi/terakhir dipakai (dipilih di updateCarrying)
        eatCam       = 0,     -- handle kamera sinematik selagi makan (dibuat sekali, dipakai ulang)
        eatCamActive = false, -- lagi dirender atau tidak
        playerCash = 100000, -- uang dummy; sambungkan ke sistem uangmu sendiri kalau punya
        errorCount = 0,
        lastErr    = nil,
        lastErrAt  = 0,
        iconsRequested = false,
        iconsReady     = false,
    }
    ----------------------------------------------------------------
    -- KERANJANG (CART)
    ----------------------------------------------------------------
    -- PENTING: fungsi-fungsi ini harus dideklarasikan SETELAH `local state`
    -- di atas. Kalau ditaruh sebelum `local state` ada, Lua akan menganggap
    -- `state` di dalamnya sebagai variabel GLOBAL (nil) -> error
    -- "attempt to index a nil value (global 'state')".
    local function findCartIndex(name)
        for i, entry in ipairs(state.cart) do
            if entry.item.name == name then return i end
        end
        return nil
    end
    local function cartQtyOf(name)
        local idx = findCartIndex(name)
        return idx and state.cart[idx].qty or 0
    end
    local function addToCart(item)
        if not item then return end
        local idx = findCartIndex(item.name)
        if idx then
            state.cart[idx].qty = state.cart[idx].qty + 1
        else
            table.insert(state.cart, { item = item, qty = 1 })
        end
    end
    local function removeFromCart(item)
        if not item then return end
        local idx = findCartIndex(item.name)
        if not idx then return end
        state.cart[idx].qty = state.cart[idx].qty - 1
        if state.cart[idx].qty <= 0 then
            table.remove(state.cart, idx)
        end
    end
    local function cartIsEmpty()
        return #state.cart == 0
    end
    local function cartTotal()
        local total = 0
        for _, entry in ipairs(state.cart) do
            total = total + (entry.item.price * entry.qty)
        end
        return total
    end
    local function clearCart()
        state.cart = {}
    end
    ----------------------------------------------------------------
    -- BLIP & PROP TITIK AMBIL MAKANAN
    ----------------------------------------------------------------
    -- PENTING -- ini penyebab paling mungkin dari crash pas ambil makanan:
    -- REMOVE_BLIP (menghapus blip) dipanggil tepat saat pemain menekan E.
    -- Sama seperti komentar "Jangan DELETE_ENTITY saat shutdown Velora" di
    -- fishing.lua, di Velora rupanya native yang MENGHAPUS sesuatu di
    -- tengah jalan (blip atau entity) itu yang rawan crash, bukan native
    -- yang MEMBUAT/menyembunyikannya. Jadi pola di bawah ini SENGAJA tidak
    -- pernah memanggil REMOVE_BLIP atau DELETE_ENTITY sama sekali -- blip
    -- & prop dibuat sekali lalu cuma disembunyikan (alpha 0 / invisible)
    -- waktu tidak dipakai, dan dipakai ulang di order berikutnya.
    local function showPickupBlip()
        if not state.pickupBlip then return end
        if N.SET_BLIP_ALPHA then ncall("SET_BLIP_ALPHA", state.pickupBlip, 255) end
        if N.SET_BLIP_ROUTE then ncall("SET_BLIP_ROUTE", state.pickupBlip, true) end
    end
    local function hidePickupBlip()
        if not state.pickupBlip then return end
        if N.SET_BLIP_ALPHA then ncall("SET_BLIP_ALPHA", state.pickupBlip, 0) end
        if N.SET_BLIP_ROUTE then ncall("SET_BLIP_ROUTE", state.pickupBlip, false) end
    end
    local function createPickupBlip()
        if state.pickupBlip then
            local stillValid = true
            if N.DOES_BLIP_EXIST then
                stillValid = truthy(ncall("DOES_BLIP_EXIST", state.pickupBlip))
            end
            if stillValid then
                showPickupBlip()
                return
            end
            state.pickupBlip = nil -- sudah tidak valid; TIDAK di-REMOVE_BLIP, cukup dilupakan
        end
        if not N.ADD_BLIP_FOR_COORD then return end
        local blip = ncall("ADD_BLIP_FOR_COORD", PICKUP_LOCATION.x, PICKUP_LOCATION.y, PICKUP_LOCATION.z)
        if not blip then return end
        ncall("SET_BLIP_SPRITE", blip, 1)      -- ikon standar
        ncall("SET_BLIP_COLOUR", blip, 5)      -- kuning
        ncall("SET_BLIP_ROUTE", blip, true)    -- garis rute ke lokasi
        state.pickupBlip = blip
    end
    -- Prop fisik (mis. kantong makanan) yang muncul di titik ambil selagi
    -- pesanan siap. Polanya disalin persis dari createRod() di fishing.lua,
    -- karena pola itu terbukti tidak crash: REQUEST_MODEL -> cek
    -- HAS_MODEL_LOADED ulang tiap tick (bukan while/Wait yang blocking) ->
    -- baru CREATE_OBJECT sekali modelnya siap.
    local function requestPickupPropModel()
        if state.pickupPropModel ~= 0 then return state.pickupPropModel end
        if not N.GET_HASH_KEY then
            if DEBUG_GACOAN and not state.dbgNoHashKey then
                notify("~r~[Gacoan][debug] Native GET_HASH_KEY tidak tersedia -> prop tidak bisa dibuat")
                state.dbgNoHashKey = true
            end
            return 0
        end
        local hash = ncall("GET_HASH_KEY", PICKUP_PROP_MODEL)
        if type(hash) ~= "number" or hash == 0 then
            if DEBUG_GACOAN and not state.dbgBadHash then
                notify("~r~[Gacoan][debug] GET_HASH_KEY('" .. PICKUP_PROP_MODEL .. "') gagal/0 -> model ini mungkin tidak ada di game kamu")
                state.dbgBadHash = true
            end
            return 0
        end
        if DEBUG_GACOAN and not state.dbgHashOk then
            notify("~b~[Gacoan][debug] hash model prop = " .. tostring(hash))
            state.dbgHashOk = true
        end
        state.pickupPropModel = hash
        return hash
    end
    -- Panggil ini tiap tick selagi fase "ready"/"carrying" -- ringan (cuma cek
    -- flag) kalau prop sudah ada, dan otomatis nyoba lagi kalau modelnya
    -- belum selesai loaded pada tick sebelumnya.
    local function ensurePickupProp()
        if state.pickupProp ~= 0 then
            if N.DOES_ENTITY_EXIST and not truthy(ncall("DOES_ENTITY_EXIST", state.pickupProp)) then
                state.pickupProp = 0 -- hilang entah kenapa; biarkan dibuat ulang di bawah
            else
                return true
            end
        end
        if not (N.CREATE_OBJECT and N.REQUEST_MODEL and N.HAS_MODEL_LOADED) then
            if DEBUG_GACOAN and not state.dbgNoObjectNatives then
                notify("~r~[Gacoan][debug] Native CREATE_OBJECT/REQUEST_MODEL/HAS_MODEL_LOADED tidak tersedia di environment ini")
                state.dbgNoObjectNatives = true
            end
            return false -- native tidak tersedia di environment ini -> tidak crash, cuma tidak ada prop
        end
        local hash = requestPickupPropModel()
        if hash == 0 then return false end
        if not state.pickupPropRequested then
            ncall("REQUEST_MODEL", hash)
            state.pickupPropRequested = true
        end
        if not truthy(ncall("HAS_MODEL_LOADED", hash)) then
            if DEBUG_GACOAN and not state.dbgWaitingModel then
                notify("~y~[Gacoan][debug] Model prop belum loaded, masih nunggu streaming...")
                state.dbgWaitingModel = true
            end
            return false -- belum loaded, dicoba lagi tick berikutnya
        end
        local object = ncall(
            "CREATE_OBJECT", hash,
            PICKUP_LOCATION.x, PICKUP_LOCATION.y, PICKUP_LOCATION.z,
            false, false, true
        )
        if type(object) ~= "number" or object == 0 then
            if DEBUG_GACOAN and not state.dbgCreateFailed then
                notify("~r~[Gacoan][debug] CREATE_OBJECT gagal walau model sudah loaded. hash=" .. tostring(hash))
                state.dbgCreateFailed = true
            end
            return false
        end
        state.pickupProp = object
        ncall("FREEZE_ENTITY_POSITION", object, true)
        ncall("SET_ENTITY_COLLISION", object, false, false)
        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hash)
        if DEBUG_GACOAN then
            notify("~g~[Gacoan][debug] Prop makanan berhasil dibuat. object=" .. tostring(object))
        end
        return true
    end
    local function showPickupProp()
        if state.pickupProp == 0 then return end
        ncall("SET_ENTITY_VISIBLE", state.pickupProp, true)
    end
    -- Sama seperti Fishing.Stop(): TIDAK DELETE_ENTITY, cukup di-invisible-kan.
    -- Handle-nya tetap disimpan supaya order berikutnya tinggal
    -- di-visible-kan lagi tanpa perlu CREATE_OBJECT dari nol.
    local function hidePickupProp()
        if state.pickupProp == 0 then return end
        ncall("SET_ENTITY_VISIBLE", state.pickupProp, false)
    end
    ----------------------------------------------------------------
    -- ANIMASI "BAWA MAKANAN" (dipicu pas E ditekan di titik ambil)
    ----------------------------------------------------------------
    -- Pola loading & attach di bawah ini disalin persis dari
    -- loadAnimation()/attachRodToHand() di fishing.lua.
    local function requestCarryAnim()
        if state.carryAnimLoaded then return true end
        if not (N.REQUEST_ANIM_DICT and N.HAS_ANIM_DICT_LOADED) then
            if DEBUG_GACOAN and not state.dbgNoAnimNatives then
                notify("~r~[Gacoan][debug] Native REQUEST_ANIM_DICT/HAS_ANIM_DICT_LOADED tidak tersedia -> animasi bawa makanan dilewati")
                state.dbgNoAnimNatives = true
            end
            return false
        end
        if not state.carryAnimRequested then
            ncall("REQUEST_ANIM_DICT", CARRY_ANIM_DICT)
            state.carryAnimRequested = true
        end
        if truthy(ncall("HAS_ANIM_DICT_LOADED", CARRY_ANIM_DICT)) then
            state.carryAnimLoaded = true
            return true
        end
        return false
    end
    -- Sama seperti requestCarryAnim() di atas, tapi buat EAT_ANIM_DICT --
    -- dipanggil tiap tick selagi fase "eating" sampai dict-nya loaded.
    local function requestEatAnim()
        if state.eatAnimLoaded then return true end
        if not (N.REQUEST_ANIM_DICT and N.HAS_ANIM_DICT_LOADED) then
            if DEBUG_GACOAN and not state.dbgNoEatAnimNatives then
                notify("~r~[Gacoan][debug] Native REQUEST_ANIM_DICT/HAS_ANIM_DICT_LOADED tidak tersedia -> animasi makan dilewati")
                state.dbgNoEatAnimNatives = true
            end
            return false
        end
        if not state.eatAnimRequested then
            ncall("REQUEST_ANIM_DICT", EAT_ANIM_DICT)
            state.eatAnimRequested = true
        end
        if truthy(ncall("HAS_ANIM_DICT_LOADED", EAT_ANIM_DICT)) then
            state.eatAnimLoaded = true
            return true
        end
        return false
    end
    -- ATTACH_ENTITY_TO_ENTITY butuh BONE INDEX, bukan bone TAG -- makanya
    -- CARRY_BONE_TAG dikonversi dulu lewat GET_PED_BONE_INDEX (persis
    -- seperti catatan di attachRodToHand fishing.lua).
    local function attachFoodToHand(pedEntity, object)
        if not pedEntity or pedEntity == 0 or not object or object == 0 then
            return false
        end
        local boneIndex = CARRY_BONE_TAG
        local resolved = ncall("GET_PED_BONE_INDEX", pedEntity, CARRY_BONE_TAG)
        if type(resolved) == "number" and resolved >= 0 then
            boneIndex = resolved
        end
        ncall(
            "ATTACH_ENTITY_TO_ENTITY",
            object, pedEntity, boneIndex,
            CARRY_POS_X, CARRY_POS_Y, CARRY_POS_Z,
            CARRY_ROT_X, CARRY_ROT_Y, CARRY_ROT_Z,
            true, true, false, true, 1, true
        )
        ncall("SET_ENTITY_COLLISION", object, false, false)
        ncall("SET_ENTITY_VISIBLE", object, true)
        return true
    end
    ----------------------------------------------------------------
    -- POSISI MEJA (relatif dari SEAT_LOCATION + heading)
    ----------------------------------------------------------------
    -- Vektor "depan" dari sebuah heading GTA (0 = utara/+Y, searah jarum
    -- jam). "Kanan" tinggal vektor depan diputar 90 derajat.
    local function headingVectors(headingDeg)
        local rad = math.rad(headingDeg)
        local fwdX, fwdY = math.sin(rad), math.cos(rad)
        local rightX, rightY = fwdY, -fwdX
        return fwdX, fwdY, rightX, rightY
    end
    -- Posisi taruh nampan di meja. Kalau kursi yang lagi dipakai
    -- (state.activeSeat) punya tableX/tableY/tableZ (lihat SEAT_LOCATIONS),
    -- posisi itu dipakai langsung apa adanya. Kalau tidak, dihitung relatif
    -- dari heading + TABLE_FORWARD_OFFSET/TABLE_RIGHT_OFFSET/TABLE_HEIGHT_OFFSET
    -- di atas seperti biasa.
    local function computeTablePosition()
        local seat = state.activeSeat
        if seat.tableX and seat.tableY and seat.tableZ then
            return seat.tableX, seat.tableY, seat.tableZ
        end
        local fwdX, fwdY, rightX, rightY = headingVectors(seat.heading)
        local tx = seat.x + fwdX * TABLE_FORWARD_OFFSET + rightX * TABLE_RIGHT_OFFSET
        local ty = seat.y + fwdY * TABLE_FORWARD_OFFSET + rightY * TABLE_RIGHT_OFFSET
        local tz = seat.z + TABLE_HEIGHT_OFFSET
        return tx, ty, tz
    end
    ----------------------------------------------------------------
    -- KAMERA SINEMATIK SELAGI MAKAN
    ----------------------------------------------------------------
    -- Sama pola relatif-dari-kursi seperti computeTablePosition() di atas --
    -- posisi kamera otomatis ikut kursi mana pun yang lagi dipakai
    -- (state.activeSeat).
    local function computeEatCamPosition()
        local seat = state.activeSeat
        if seat.camX and seat.camY and seat.camZ then
            return seat.camX, seat.camY, seat.camZ
        end
        local fwdX, fwdY, rightX, rightY = headingVectors(seat.heading)
        local cx = seat.x + fwdX * EAT_CAM_FORWARD_OFFSET + rightX * EAT_CAM_RIGHT_OFFSET
        local cy = seat.y + fwdY * EAT_CAM_FORWARD_OFFSET + rightY * EAT_CAM_RIGHT_OFFSET
        local cz = seat.z + EAT_CAM_HEIGHT_OFFSET
        return cx, cy, cz
    end
    -- Dipanggil sekali begitu pemain mulai duduk (sitDownToEat()). Kamera
    -- dibuat sekali lalu DIPAKAI ULANG di order berikutnya (TIDAK pernah
    -- DESTROY_CAM) -- sama alasan seperti blip/prop di atas: native yang
    -- MENGHAPUS sesuatu di tengah jalan itu yang paling rawan crash di
    -- Velora, bukan yang membuat/menyembunyikan.
    local function startEatCam(pedEntity)
        if not EAT_CAM_ENABLED then return end
        if not (N.CREATE_CAM and N.SET_CAM_COORD and N.RENDER_SCRIPT_CAMS) then return end
        if not (pedEntity and pedEntity ~= 0) then return end
        if state.eatCam == 0 or (N.DOES_CAM_EXIST and not truthy(ncall("DOES_CAM_EXIST", state.eatCam))) then
            state.eatCam = ncall("CREATE_CAM", "DEFAULT_SCRIPTED_CAMERA", true) or 0
        end
        if state.eatCam == 0 then return end
        local cx, cy, cz = computeEatCamPosition()
        ncall("SET_CAM_COORD", state.eatCam, cx, cy, cz)
        if N.POINT_CAM_AT_ENTITY then
            ncall(
                "POINT_CAM_AT_ENTITY", state.eatCam, pedEntity,
                0.0, 0.0, EAT_CAM_LOOKAT_HEIGHT_OFFSET, true
            )
        end
        if N.SET_CAM_FOV then
            ncall("SET_CAM_FOV", state.eatCam, EAT_CAM_FOV)
        end
        ncall("SET_CAM_ACTIVE", state.eatCam, true)
        ncall("RENDER_SCRIPT_CAMS", true, true, EAT_CAM_TRANSITION_MS, true, false)
        state.eatCamActive = true
    end
    -- Dipanggil tiap tick selagi fase "eating" -- ringan (cuma cek flag),
    -- dan otomatis pasang ulang kalau kamera entah kenapa hilang/nonaktif
    -- (mis. sistem lain sempat ambil alih), sama pola "coba lagi tiap tick"
    -- seperti ensurePickupProp() di atas.
    local function maintainEatCam(pedEntity)
        if not state.eatCamActive then return end
        if state.eatCam == 0 or (N.DOES_CAM_EXIST and not truthy(ncall("DOES_CAM_EXIST", state.eatCam))) then
            state.eatCam = 0
            startEatCam(pedEntity)
            return
        end
        if N.IS_CAM_ACTIVE and not truthy(ncall("IS_CAM_ACTIVE", state.eatCam)) then
            ncall("SET_CAM_ACTIVE", state.eatCam, true)
            ncall("RENDER_SCRIPT_CAMS", true, false, 0, true, false)
        end
    end
    -- Balik ke kamera gameplay biasa -- kamera TIDAK di-DESTROY_CAM, cuma
    -- dimatikan renderingnya, supaya bisa dipakai ulang lagi tanpa CREATE_CAM
    -- baru waktu makan berikutnya.
    local function stopEatCam()
        if not state.eatCamActive and state.eatCam == 0 then return end
        ncall("RENDER_SCRIPT_CAMS", false, true, EAT_CAM_TRANSITION_MS, true, false)
        if state.eatCam ~= 0 and N.SET_CAM_ACTIVE then
            ncall("SET_CAM_ACTIVE", state.eatCam, false)
        end
        state.eatCamActive = false
    end
    ----------------------------------------------------------------
    -- TEKS & GAMBAR
    ----------------------------------------------------------------
    local function drawTextAt(msg, x, y, scale, r, g, b, a, centre)
        if msg == nil then return end
        if JISUNG_ICONS and JISUNG_ICONS.line(tostring(msg), x, y, scale, r or 255, g or 255, b or 255, a or 255, 0, centre ~= false and "center" or nil) then return end
        if not (N.BEGIN_TEXT_COMMAND_DISPLAY_TEXT and N.END_TEXT_COMMAND_DISPLAY_TEXT) then return end
        ncall("SET_TEXT_FONT", 0)
        ncall("SET_TEXT_SCALE", scale, scale)
        ncall("SET_TEXT_COLOUR", r or 255, g or 255, b or 255, a or 255)
        ncall("SET_TEXT_OUTLINE")
        if centre ~= false then ncall("SET_TEXT_CENTRE", true) end
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", tostring(msg))
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", x, y)
    end
    local function drawRect(x, y, w, h, r, g, b, a)
        if not N.DRAW_RECT then return end
        ncall("DRAW_RECT", x, y, w, h, r, g, b, a)
    end
    ----------------------------------------------------------------
    -- FOTO MENU (texture dictionary), dengan fallback aman
    ----------------------------------------------------------------
    -- Minta texture dict dimuat sekali. Dipanggil tiap frame selagi belum
    -- ready -- ringan karena natifnya sendiri cuma flag request/streaming.
    local function ensureIconsLoaded()
        if state.iconsReady then return true end
        if not (N.REQUEST_STREAMED_TEXTURE_DICT and N.HAS_STREAMED_TEXTURE_DICT_LOADED) then
            return false -- native tidak tersedia di environment ini -> selalu fallback
        end
        if not state.iconsRequested then
            ncall("REQUEST_STREAMED_TEXTURE_DICT", ICON_TXD, true)
            state.iconsRequested = true
        end
        if truthy(ncall("HAS_STREAMED_TEXTURE_DICT_LOADED", ICON_TXD)) then
            state.iconsReady = true
            return true
        end
        return false
    end
    -- Kotak fallback berisi huruf inisial nama item, dipakai kalau foto
    -- belum tersedia/gagal dimuat supaya UI tidak pernah kosong.
    local function drawIconFallback(x, y, w, h, name)
        drawRect(x, y, w, h, 40, 46, 60, 255)
        local initial = (name or "?"):sub(1, 1):upper()
        drawTextAt(initial, x, y - (h * 0.12), 0.35, THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
    end
    -- Gambar foto menu di posisi (x, y) tengah, ukuran (w, h) dalam skala layar 0..1.
    -- Kalau texture dict/nativenya tidak ada, otomatis pakai kotak inisial.
    local function drawItemIcon(item, x, y, w, h)
        if not item or not item.icon then
            drawIconFallback(x, y, w, h, item and item.name)
            return
        end
        local ready = ensureIconsLoaded()
        if not ready or not N.DRAW_SPRITE then
            drawIconFallback(x, y, w, h, item.name)
            return
        end
        -- DRAW_SPRITE(txd, texture, x, y, w, h, rotation, r, g, b, a)
        ncall("DRAW_SPRITE", ICON_TXD, item.icon, x, y, w, h, 0.0, 255, 255, 255, 255)
    end
    -- Marker 3D melayang di atas toko. type 2 = panah bulat, cukup umum
    -- dipakai buat penanda vendor/shop.
    local function drawShopMarker()
        if not N.DRAW_MARKER then return end
        ncall(
            "DRAW_MARKER", 2,
            SHOP_LOCATION.x, SHOP_LOCATION.y, SHOP_LOCATION.z + 1.0,
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            0.5, 0.5, 0.5,
            THEME.marker[1], THEME.marker[2], THEME.marker[3], THEME.marker[4],
            true, false, 2, false, nil, nil, false
        )
    end
    local function drawInteractPrompt()
        drawRect(0.5, 0.93, 0.35, 0.05, 0, 0, 0, 180)
        drawTextAt("Tekan ~INPUT_FRONTEND_RIGHT~ Untuk Buka Menu Mie Gacoan", 0.5, 0.91, 0.4,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
    end
    ----------------------------------------------------------------
    -- KONTROL
    ----------------------------------------------------------------
    local function disableControls(list)
        for _, c in ipairs(list) do
            ncall("DISABLE_CONTROL_ACTION", 0, c, true)
        end
    end
    local IDLE_CONTROLS = { CTRL_INTERACT }
    local MENU_CONTROLS = {
        CTRL_UP, CTRL_DOWN, CTRL_LEFT, CTRL_RIGHT, CTRL_ADD, CTRL_BACK, CTRL_REMOVE,
        -- Kontrol dunia tambahan -- dimatikan cuma selagi menu Gacoan terbuka:
        CTRL_PHONE, CTRL_CHARACTER_WHEEL,
        unpack(MENU_COMBAT_CONTROLS),
    }
    local CONFIRM_CONTROLS = { CTRL_CONFIRM, CTRL_BACK }
    local CARRY_CONTROLS = { CTRL_RIGHT } -- cuma aktif pas pemain sudah ada di SEAT_LOCATION
    local EATING_CONTROLS = { CTRL_INTERACT } -- E buat berdiri lebih awal selagi makan
    local WAIT_SIT_CONTROLS = { CTRL_RIGHT } -- panah kanan buat duduk nunggu selagi fase "preparing"
    local WAIT_SEATED_CONTROLS = { CTRL_INTERACT } -- E buat berdiri lebih awal selagi duduk nunggu
    local function pressed(control)
        return truthy(ncall("IS_DISABLED_CONTROL_JUST_PRESSED", 0, control))
    end
    ----------------------------------------------------------------
    -- MENU
    ----------------------------------------------------------------
    local function currentList()
        return state.currentTab == "food" and MENU_FOOD or MENU_DRINK
    end
    -- Jaga state.scrollOffset supaya baris yang lagi disorot (state.selectedIndex)
    -- selalu kelihatan di dalam jendela MENU_ITEMS_VISIBLE baris. Baris
    -- "PESAN" (selectedIndex > listCount) tidak ikut menggeser scroll --
    -- daftar item tetap diam di posisi scroll terakhir waktu itu disorot.
    local function clampScroll(listCount)
        if state.selectedIndex <= listCount then
            if state.selectedIndex < state.scrollOffset then
                state.scrollOffset = state.selectedIndex
            elseif state.selectedIndex > state.scrollOffset + MENU_ITEMS_VISIBLE - 1 then
                state.scrollOffset = state.selectedIndex - MENU_ITEMS_VISIBLE + 1
            end
        end
        local maxOffset = math.max(1, listCount - MENU_ITEMS_VISIBLE + 1)
        if state.scrollOffset > maxOffset then state.scrollOffset = maxOffset end
        if state.scrollOffset < 1 then state.scrollOffset = 1 end
    end
    -- "Kotak" centang di tiap baris menu: kotak emas + angka qty kalau item
    -- itu sudah ada di keranjang, kotak polos/kosong kalau belum dipilih.
    -- Kalau baris ini sedang di-highlight (dipilih pakai UP/DOWN), kotaknya
    -- dikasih bingkai putih tipis -- itu nunjukin kotak yang bakal dikurangi
    -- kalau tombol KOTAK/Square (gamepad) ditekan.
    local function drawCartCheckbox(x, y, size, qty, isActive)
        if isActive then
            drawRect(x, y, size + 0.008, size + 0.012, 255, 255, 255, 255) -- bingkai penanda "kotak aktif"
        end
        local checked = qty > 0
        if checked then
            drawRect(x, y, size, size, THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
            drawTextAt(tostring(qty), x, y - (size * 0.32), 0.28,
                THEME.textDark[1], THEME.textDark[2], THEME.textDark[3], 255)
        else
            drawRect(x, y, size, size, 40, 46, 60, 255)          -- kotak kosong
            drawRect(x, y, size * 0.7, size * 0.7, 24, 28, 38, 255) -- lubang tengah biar keliatan kotak, bukan blok penuh
        end
    end
    -- Baris "PESAN" di paling bawah daftar menu -- dinavigasi & dipilih sama
    -- persis seperti item biasa (UP/DOWN lalu X), bukan tombol/tombol pisah lagi.
    local function drawOrderRow(y, rowHeight, selected)
        local empty = cartIsEmpty()
        local rowColor
        if empty then
            rowColor = THEME.tabOff
        elseif selected then
            rowColor = THEME.rowSel
        else
            rowColor = THEME.header
        end
        drawRect(0.5, y, 0.40, rowHeight - 0.006, rowColor[1], rowColor[2], rowColor[3], rowColor[4] or 255)
        local label = empty and "PESAN (pilih menu dulu)" or ("PESAN SEKARANG - Rp " .. cartTotal())
        local tr, tg, tb
        if empty then
            tr, tg, tb = 150, 140, 140
        elseif selected then
            tr, tg, tb = THEME.textLight[1], THEME.textLight[2], THEME.textLight[3]
        else
            tr, tg, tb = THEME.gold[1], THEME.gold[2], THEME.gold[3]
        end
        drawTextAt(label, 0.5, y - 0.015, 0.34, tr, tg, tb, 255)
    end
    local function drawGacoanMenu()
        local list = currentList()
        -- Panel utama (hitam kemerahan, khas tema Gacoan)
        drawRect(0.5, 0.5, 0.42, 0.62, THEME.bgPanel[1], THEME.bgPanel[2], THEME.bgPanel[3], THEME.bgPanel[4])
        -- Header merah dengan judul emas
        drawRect(0.5, 0.225, 0.42, 0.07, THEME.header[1], THEME.header[2], THEME.header[3], THEME.header[4])
        drawTextAt("MIE GACOAN - PEDESNYA NAGIH!", 0.5, 0.20, 0.5,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
        local foodOn  = state.currentTab == "food"
        local drinkOn = state.currentTab == "drink"
        local function tabColor(on)
            return on and THEME.header or THEME.tabOff
        end
        local fc = tabColor(foodOn)
        drawRect(0.40, 0.27, 0.20, 0.045, fc[1], fc[2], fc[3], fc[4])
        drawTextAt("MAKANAN", 0.40, 0.258, 0.35,
            THEME.textLight[1], THEME.textLight[2], THEME.textLight[3], 255)
        local dc = tabColor(drinkOn)
        drawRect(0.60, 0.27, 0.20, 0.045, dc[1], dc[2], dc[3], dc[4])
        drawTextAt("MINUMAN", 0.60, 0.258, 0.35,
            THEME.textLight[1], THEME.textLight[2], THEME.textLight[3], 255)
        -- Daftar item: foto/ikon di kiri, nama + harga di kanan.
        -- Cuma MENU_ITEMS_VISIBLE baris yang digambar sekaligus (jendela
        -- scroll) -- kalau daftarnya lebih panjang (mis. MAKANAN 8 item),
        -- sisanya di-scroll ngikutin state.scrollOffset yang dijaga oleh
        -- clampScroll() tiap kali UP/DOWN ditekan. Ini yang bikin posisi
        -- baris "PESAN" & footer di bawah selalu tetap muat di panel,
        -- berapa pun panjang daftarnya.
        local startY, rowHeight = 0.34, 0.075
        local iconW, iconH = 0.045, 0.06
        local listCount = #list
        clampScroll(listCount)
        local firstVisible = state.scrollOffset
        local lastVisible = math.min(firstVisible + MENU_ITEMS_VISIBLE - 1, listCount)
        for i = firstVisible, lastVisible do
            local item = list[i]
            local rowPos = i - firstVisible + 1
            local y = startY + (rowPos - 1) * rowHeight
            local sel = (i == state.selectedIndex)
            local rowColor = sel and THEME.rowSel or THEME.rowOff
            drawRect(0.5, y, 0.40, rowHeight - 0.006, rowColor[1], rowColor[2], rowColor[3], rowColor[4])
            -- foto menu (fallback otomatis ke kotak inisial kalau belum ada texture)
            drawItemIcon(item, 0.335, y, iconW, iconH)
            -- Teks nama & harga item TETAP putih (THEME.textLight) baik lagi
            -- disorot maupun tidak -- tidak lagi berubah jadi gelap waktu
            -- baris itu terpilih (rowSel).
            drawTextAt(item.name, 0.44, y - 0.015, 0.34,
                THEME.textLight[1], THEME.textLight[2], THEME.textLight[3], 255, false)
            drawTextAt("Rp " .. item.price, 0.635, y - 0.015, 0.34,
                THEME.textLight[1], THEME.textLight[2], THEME.textLight[3], 255, false)
            -- kotak centang keranjang (isi = angka qty item ini di keranjang);
            -- dikasih bingkai kalau ini baris yang lagi dipilih (target tombol KOTAK)
            drawCartCheckbox(0.695, y, 0.025, cartQtyOf(item.name), sel)
        end
        -- Indikator kecil "masih ada item di atas/bawah" -- cuma muncul
        -- kalau daftarnya memang lebih panjang dari jendela yang kelihatan.
        if firstVisible > 1 then
            drawTextAt("^ lebih banyak di atas", 0.5, startY - 0.035, 0.24,
                THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
        end
        if lastVisible < listCount then
            local moreY = startY + (MENU_ITEMS_VISIBLE - 1) * rowHeight + (rowHeight * 0.5)
            drawTextAt("v lebih banyak di bawah", 0.5, moreY, 0.24,
                THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
        end
        -- Baris terakhir: "PESAN" -- posisinya TETAP di startY + jumlah slot
        -- jendela (bukan startY + jumlah item asli), supaya tidak ikut turun
        -- kepanjangan waktu daftarnya lebih dari MENU_ITEMS_VISIBLE item.
        local orderRowIndex = listCount + 1
        local orderRowY = startY + (MENU_ITEMS_VISIBLE * rowHeight)
        drawOrderRow(orderRowY, rowHeight, state.selectedIndex == orderRowIndex)
        -- Footer: sisa uang + total keranjang + kontrol
        local footerY = orderRowY + rowHeight + 0.02
        drawRect(0.5, footerY, 0.42, 0.06, 24, 28, 38, 235)
        drawTextAt("Uang: Rp " .. state.playerCash .. "   |   Keranjang: Rp " .. cartTotal(),
            0.5, footerY - 0.018, 0.32, THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
        drawTextAt("~INPUT_FRONTEND_UP~~INPUT_FRONTEND_DOWN~ Pilih | ~INPUT_FRONTEND_ACCEPT~ Pilih/Pesan | ~INPUT_FRONTEND_Y~ Kurangi | ~INPUT_FRONTEND_CANCEL~ Batal",
            0.5, footerY + 0.012, 0.26, 200, 190, 190, 255)
    end
    local function handleMenuInput()
        disableControls(MENU_CONTROLS)
        local list = currentList()
        local totalRows = #list + 1 -- +1 untuk baris "PESAN" di paling bawah
        if pressed(CTRL_UP) then
            state.selectedIndex = state.selectedIndex - 1
            if state.selectedIndex < 1 then state.selectedIndex = totalRows end
        end
        if pressed(CTRL_DOWN) then
            state.selectedIndex = state.selectedIndex + 1
            if state.selectedIndex > totalRows then state.selectedIndex = 1 end
        end
        if pressed(CTRL_LEFT) or pressed(CTRL_RIGHT) then
            state.currentTab = (state.currentTab == "food") and "drink" or "food"
            state.selectedIndex = 1
            state.scrollOffset = 1
        end
        local isOrderRow = state.selectedIndex == totalRows
        local item = (not isOrderRow) and list[state.selectedIndex] or nil
        -- X: kalau lagi nyorot item -> tambah ke keranjang.
        --    kalau lagi nyorot baris "PESAN" -> lanjut ke konfirmasi & bayar.
        if pressed(CTRL_ADD) then
            if item then
                addToCart(item)
                notify("~g~[Gacoan] " .. item.name .. " ditambahkan ke keranjang (x" .. cartQtyOf(item.name) .. ")")
            elseif isOrderRow then
                if cartIsEmpty() then
                    notify("~r~[Gacoan] Keranjang masih kosong")
                else
                    state.phase = "confirm"
                end
            end
        end
        if pressed(CTRL_REMOVE) and item then
            if cartQtyOf(item.name) > 0 then
                removeFromCart(item)
                notify("~y~[Gacoan] " .. item.name .. " dikurangi dari keranjang")
            end
        end
        if pressed(CTRL_BACK) then
            clearCart()
            state.phase = "idle"
            ncall("FREEZE_ENTITY_POSITION", ped(), false)
        end
    end
    ----------------------------------------------------------------
    -- KONFIRMASI & PEMBAYARAN
    ----------------------------------------------------------------
    local function drawConfirmUI()
        drawRect(0.5, 0.5, 0.42, 0.5, THEME.bgPanel[1], THEME.bgPanel[2], THEME.bgPanel[3], THEME.bgPanel[4])
        drawRect(0.5, 0.28, 0.42, 0.07, THEME.header[1], THEME.header[2], THEME.header[3], THEME.header[4])
        drawTextAt("KONFIRMASI PESANAN", 0.5, 0.255, 0.5, THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
        local startY, rowHeight = 0.36, 0.05
        for i, entry in ipairs(state.cart) do
            local y = startY + (i - 1) * rowHeight
            local subtotal = entry.item.price * entry.qty
            drawTextAt(entry.item.name .. " x" .. entry.qty, 0.34, y, 0.32,
                THEME.textLight[1], THEME.textLight[2], THEME.textLight[3], 255, false)
            drawTextAt("Rp " .. subtotal, 0.66, y, 0.32,
                THEME.gold[1], THEME.gold[2], THEME.gold[3], 255, false)
        end
        local totalY = startY + (#state.cart * rowHeight) + 0.02
        drawRect(0.5, totalY, 0.4, 0.05, THEME.header[1], THEME.header[2], THEME.header[3], 255)
        drawTextAt("TOTAL: Rp " .. cartTotal(), 0.5, totalY - 0.015, 0.4,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
        drawTextAt("Uang kamu: Rp " .. state.playerCash, 0.5, totalY + 0.035, 0.3,
            THEME.textLight[1], THEME.textLight[2], THEME.textLight[3], 255)
        drawTextAt("~INPUT_FRONTEND_ACCEPT~ Bayar sekarang | ~INPUT_FRONTEND_CANCEL~ Kembali ubah pesanan",
            0.5, totalY + 0.065, 0.26, 200, 190, 190, 255)
    end
    local function handleConfirmInput()
        disableControls(CONFIRM_CONTROLS)
        if pressed(CTRL_CONFIRM) then
            local total = cartTotal()
            if state.playerCash >= total then
                state.playerCash = state.playerCash - total
                state.orderStartedAt = now()
                state.phase = "preparing"
                ncall("FREEZE_ENTITY_POSITION", ped(), false)
                notify("~g~[Gacoan] Pembayaran Rp " .. total .. " berhasil! Pesanan sedang disiapkan...")
            else
                notify("~r~[Gacoan] Uang tidak cukup untuk bayar Rp " .. total)
            end
        end
        if pressed(CTRL_BACK) then
            state.phase = "menu"
        end
    end
    ----------------------------------------------------------------
    -- MASAK (PREPARING) & AMBIL (READY)
    ----------------------------------------------------------------
    local function formatMMSS(ms)
        local totalSec = math.max(0, math.ceil(ms / 1000))
        local m = math.floor(totalSec / 60)
        local s = totalSec % 60
        return string.format("%02d:%02d", m, s)
    end
    local function drawPreparingUI(remainingMs)
        drawRect(0.5, 0.5, 0.4, 0.22, THEME.bgPanel[1], THEME.bgPanel[2], THEME.bgPanel[3], THEME.bgPanel[4])
        drawRect(0.5, 0.42, 0.4, 0.06, THEME.header[1], THEME.header[2], THEME.header[3], 255)
        drawTextAt("PESANAN SEDANG DISIAPKAN", 0.5, 0.395, 0.4, THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
        drawTextAt(formatMMSS(remainingMs), 0.5, 0.47, 0.9,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
        drawTextAt("Silakan tunggu, mie kamu sedang dimasak...", 0.5, 0.575, 0.3,
            THEME.textLight[1], THEME.textLight[2], THEME.textLight[3], 255)
    end
    ----------------------------------------------------------------
    -- KURSI TUNGGU (selagi fase "preparing")
    ----------------------------------------------------------------
    -- Marker 3D di WAIT_SEAT_LOCATION -- cuma digambar selagi fase
    -- "preparing" dan pemain belum duduk, sama pola seperti drawSeatMarker().
    local function drawWaitSeatMarker()
        if not N.DRAW_MARKER then return end
        ncall(
            "DRAW_MARKER", 2,
            WAIT_SEAT_LOCATION.x, WAIT_SEAT_LOCATION.y, WAIT_SEAT_LOCATION.z + 1.0,
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            0.5, 0.5, 0.5,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 210,
            true, false, 2, false, nil, nil, false
        )
    end
    local function drawWaitSitPrompt()
        drawRect(0.5, 0.93, 0.45, 0.05, 0, 0, 0, 180)
        drawTextAt("Tekan ~INPUT_FRONTEND_RIGHT~ buat duduk sambil nunggu", 0.5, 0.91, 0.33,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
    end
    local function drawWaitSeatedPrompt()
        drawRect(0.5, 0.93, 0.4, 0.05, 0, 0, 0, 180)
        drawTextAt("Tekan ~INPUT_FRONTEND_RIGHT~ Berdiri", 0.5, 0.91, 0.4,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
    end
    -- Dipanggil pas panah kanan ditekan di dalam WAIT_SEAT_RADIUS selagi
    -- fase "preparing": pemain di-teleport persis ke WAIT_SEAT_LOCATION &
    -- duduk pakai skenario yang sama seperti sitDownToEat(), TAPI tanpa
    -- kamera sinematik/animasi makan -- cuma duduk santai nunggu pesanan.
    local function sitDownToWait()
        if state.phase ~= "preparing" or state.waitingSeated then return end
        local pedEntity = ped()
        if not pedEntity or pedEntity == 0 then return end
        local seat = WAIT_SEAT_LOCATION
        ncall("SET_ENTITY_COORDS", pedEntity, seat.x, seat.y, seat.z, false, false, false, true)
        ncall("SET_ENTITY_HEADING", pedEntity, seat.heading)
        if N.TASK_START_SCENARIO_AT_POSITION then
            ncall(
                "TASK_START_SCENARIO_AT_POSITION", pedEntity, SEAT_SCENARIO,
                seat.x, seat.y, seat.z, seat.heading,
                0, true, false
            )
        end
        ncall("FREEZE_ENTITY_POSITION", pedEntity, true)
        state.waitingSeated = true
    end
    -- Berdiri dari kursi tunggu -- dipanggil kalau pemain tekan E lebih awal,
    -- ATAU otomatis begitu masakan sudah matang (lihat updatePreparing()).
    local function standUpFromWaiting()
        if not state.waitingSeated then return end
        local pedEntity = ped()
        if pedEntity and pedEntity ~= 0 then
            ncall("FREEZE_ENTITY_POSITION", pedEntity, false)
            if N.CLEAR_PED_TASKS then
                ncall("CLEAR_PED_TASKS", pedEntity)
            end
        end
        state.waitingSeated = false
    end
    local function drawPickupMarker()
        if not N.DRAW_MARKER then return end
        ncall(
            "DRAW_MARKER", 2,
            PICKUP_LOCATION.x, PICKUP_LOCATION.y, PICKUP_LOCATION.z + 1.0,
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            0.5, 0.5, 0.5,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 210,
            true, false, 2, false, nil, nil, false
        )
    end
    local function drawPickupPrompt()
        drawRect(0.5, 0.93, 0.4, 0.05, 0, 0, 0, 180)
        drawTextAt("Tekan ~INPUT_FRONTEND_RIGHT~ Ambil pesanan Mie Gacoan kamu", 0.5, 0.91, 0.4,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
    end
    -- Prompt selagi fase "carrying" TAPI pemain masih belum sampai di
    -- SEAT_LOCATION -- cuma nyuruh jalan ke titik duduk, panah kanan belum
    -- aktif di sini.
    local function drawEatPrompt()
        drawRect(0.5, 0.93, 0.45, 0.05, 0, 0, 0, 180)
        drawTextAt("Bawa nampan ini ke tempat duduk yang disediakan", 0.5, 0.91, 0.36,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
    end
    -- Marker 3D di kursi terdekat yang lagi dituju -- muncul selagi fase
    -- "carrying" dan pemain masih dalam OUTER_RADIUS dari titik itu, jadi
    -- kelihatan dari jauh kemana harus jalan.
    local function drawSeatMarker(seat)
        if not N.DRAW_MARKER then return end
        ncall(
            "DRAW_MARKER", 2,
            seat.x, seat.y, seat.z + 1.0,
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            0.5, 0.5, 0.5,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 210,
            true, false, 2, false, nil, nil, false
        )
    end
    -- Prompt yang cuma muncul pas pemain SUDAH di dalam SEAT_RADIUS dari
    -- SEAT_LOCATION -- ini satu-satunya kondisi di mana panah kanan
    -- benar-benar dibaca sebagai "duduk & makan".
    local function drawSeatPrompt()
        drawRect(0.5, 0.93, 0.45, 0.05, 0, 0, 0, 180)
        drawTextAt("Sudah di tempat duduk -- tekan ~INPUT_FRONTEND_RIGHT~ buat duduk & makan", 0.5, 0.91, 0.33,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
    end
    -- Dipanggil pas E ditekan di titik ambil: pindah ke fase "carrying" --
    -- prop dilekatkan ke dada/tangan & animasi bawa mulai diputar. Nampannya
    -- tetap dipegang terus selama fase ini; baru dilepas kalau pemain sendiri
    -- menekan E lagi (lihat updateCarrying/finishCarryingFood di bawah).
    local function startCarryingFood()
        -- Guard: kalau fungsi ini entah bagaimana terpanggil lagi padahal
        -- sudah tidak di fase "ready" (mis. E kepencet dobel di frame yang
        -- sama), jangan proses ulang.
        if state.phase ~= "ready" then return end
        local pedEntity = ped()
        if not pedEntity or pedEntity == 0 then return end
        clearCart()
        hidePickupBlip()
        -- Pastikan prop-nya ada & langsung dilekatkan sebelum mulai "bawa jalan".
        ensurePickupProp()
        if state.pickupProp ~= 0 then
            showPickupProp()
            attachFoodToHand(pedEntity, state.pickupProp)
        end
        state.carryAnimPlaying = false
        state.phase = "carrying"
        notify("~g~[Gacoan] Pesanan diambil! Cari tempat duduk, lalu tekan ~INPUT_FRONTEND_RIGHT~ buat duduk & makan.")
    end
    -- Fase "carrying": mainkan animasi bawa makanan sambil nampan tetap
    -- nempel terus, sampai pemain sendiri menekan PANAH KANAN buat duduk
    -- (sitDownToEat) -- dan itu CUMA bisa dilakukan selagi pemain berdiri
    -- di dalam SEAT_RADIUS dari SEAT_LOCATION.
    -- (sitDownToEat di-forward-declare karena dipakai di sini tapi baru
    -- didefinisikan di bawah.)
    local sitDownToEat
    local function updateCarrying()
        local pedEntity = ped()
        if not pedEntity or pedEntity == 0 then pedEntity = 0 end
        -- Animasi dicoba tiap tick sampai berhasil diputar (bukan blocking) --
        -- sama pola seperti createRod() dicoba ulang tiap tick di fishing.lua.
        if not state.carryAnimPlaying and pedEntity ~= 0 then
            if requestCarryAnim() then
                ncall(
                    "TASK_PLAY_ANIM", pedEntity,
                    CARRY_ANIM_DICT, CARRY_ANIM_NAME,
                    8.0, -8.0, -1, 49, 0.0, false, false, false
                )
                state.carryAnimPlaying = true
            end
        end
        -- Kalau prop entah kenapa lepas, coba lekatkan lagi -- ini yang bikin
        -- nampannya TIDAK PERNAH hilang selagi fase "carrying" masih jalan,
        -- mau player jalan kemana pun/berapa lama pun.
        if state.pickupProp ~= 0 and pedEntity ~= 0 then
            local attached = truthy(ncall("IS_ENTITY_ATTACHED_TO_ENTITY", state.pickupProp, pedEntity))
            if not attached then
                attachFoodToHand(pedEntity, state.pickupProp)
            end
        end
        -- Cari kursi TERDEKAT dari SEAT_LOCATIONS setiap tick, lalu simpan ke
        -- state.activeSeat supaya sitDownToEat()/computeTablePosition()/
        -- kamera makan semua ngikutin kursi yang sama ini. Panah kanan cuma
        -- dianggap valid kalau pemain sudah di dalam SEAT_RADIUS dari kursi
        -- terdekat itu -- di luar radius, panah kanan diabaikan sama sekali
        -- (tidak di-disable, tidak dibaca pressed()).
        local px, py, pz = getCoords(pedEntity)
        local nearSeat = false
        if px then
            local seat, dSeat = findNearestSeat(px, py, pz)
            if seat then
                state.activeSeat = seat
                nearSeat = dSeat <= SEAT_RADIUS
                if not nearSeat and dSeat <= OUTER_RADIUS then
                    drawSeatMarker(seat)
                end
            end
        end
        if nearSeat then
            drawSeatPrompt()
            disableControls(CARRY_CONTROLS)
            if pressed(CTRL_RIGHT) then
                sitDownToEat()
            end
        else
            drawEatPrompt()
        end
    end
    -- Dipanggil pas panah kanan ditekan di dalam SEAT_RADIUS: pemain
    -- di-teleport PERSIS ke SEAT_LOCATION (posisi + heading kursi), nampan
    -- dilepas dari tangan lalu dipindah ke meja di depan pemain (lihat
    -- computeTablePosition di atas), dan fase pindah ke "eating".
    sitDownToEat = function()
        if state.phase ~= "carrying" then return end
        local pedEntity = ped()
        if not pedEntity or pedEntity == 0 then return end
        -- Lepas animasi & prop dari tangan dulu supaya tidak "rebutan" sama
        -- animasi duduk.
        if N.STOP_ANIM_TASK then
            ncall("STOP_ANIM_TASK", pedEntity, CARRY_ANIM_DICT, CARRY_ANIM_NAME, 1.0)
        end
        if state.pickupProp ~= 0 and N.DETACH_ENTITY then
            ncall("DETACH_ENTITY", state.pickupProp, true, true)
        end
        state.carryAnimPlaying = false
        -- Pindahkan pemain persis ke titik duduk (kursi terdekat yang
        -- terdeteksi di updateCarrying, state.activeSeat) & hadapkan sesuai
        -- heading kursi itu (GANTI heading di SEAT_LOCATIONS kalau arah
        -- hadapnya masih belum pas).
        local seat = state.activeSeat
        ncall("SET_ENTITY_COORDS", pedEntity, seat.x, seat.y, seat.z, false, false, false, true)
        ncall("SET_ENTITY_HEADING", pedEntity, seat.heading)
        -- Skenario duduk bawaan game -- langsung jalan, tidak perlu
        -- REQUEST_ANIM_DICT/menunggu loading kayak CARRY_ANIM_DICT.
        if N.TASK_START_SCENARIO_AT_POSITION then
            ncall(
                "TASK_START_SCENARIO_AT_POSITION", pedEntity, SEAT_SCENARIO,
                seat.x, seat.y, seat.z, seat.heading,
                0, true, false
            )
        end
        -- Taruh nampan makanan di meja tepat di depan pemain.
        if state.pickupProp ~= 0 then
            local tx, ty, tz = computeTablePosition()
            ncall("SET_ENTITY_COORDS", state.pickupProp, tx, ty, tz, false, false, false, true)
            ncall("SET_ENTITY_HEADING", state.pickupProp, seat.heading)
            ncall("FREEZE_ENTITY_POSITION", state.pickupProp, true)
            ncall("SET_ENTITY_VISIBLE", state.pickupProp, true)
        end
        -- Kunci posisi pemain selagi duduk supaya tidak "meleset" dari
        -- kursi/skenario (bukan freeze kamera -- cuma posisi badan).
        ncall("FREEZE_ENTITY_POSITION", pedEntity, true)
        state.eatAnimPlaying = false
        state.eatingStartedAt = now()
        state.phase = "eating"
        startEatCam(pedEntity)
        notify("~g~[Gacoan] Selamat menikmati mie Gacoan kamu!")
    end
    -- Berdiri: lepas freeze, hentikan skenario duduk, sembunyikan lagi
    -- nampan (TIDAK DELETE_ENTITY, sama seperti Fishing.Stop()).
    local function standUpFromEating()
        stopEatCam()
        -- Pulihkan darah 25% dari maksimal setelah selesai makan Gacoan
        local healPed = ped()
        if healPed and healPed ~= 0 then
            local maxHp = ncall("GET_ENTITY_MAX_HEALTH", healPed) or 200
            local curHp = ncall("GET_ENTITY_HEALTH", healPed) or 0
            ncall("SET_ENTITY_HEALTH", healPed, math.min(curHp + maxHp * 0.25, maxHp))
        end
        local pedEntity = ped()
        if pedEntity and pedEntity ~= 0 then
            ncall("FREEZE_ENTITY_POSITION", pedEntity, false)
            if N.STOP_ANIM_TASK then
                ncall("STOP_ANIM_TASK", pedEntity, EAT_ANIM_DICT, EAT_ANIM_NAME, 1.0)
            end
            if N.CLEAR_PED_TASKS then
                ncall("CLEAR_PED_TASKS", pedEntity)
            end
        end
        if state.pickupProp ~= 0 then
            ncall("FREEZE_ENTITY_POSITION", state.pickupProp, true)
        end
        hidePickupProp()
        state.eatAnimPlaying = false
        state.phase = "idle"
    end
    -- Dua garis hitam atas & bawah layar -- aksen "sinematik ala film"
    -- selagi makan. Dipanggil tiap tick bareng drawEatingUI(). (Ditaruh di
    -- sini, bukan di dekat fungsi kamera lain di atas, karena butuh drawRect()
    -- yang baru dideklarasikan di bagian "TEKS & GAMBAR".)
    local function drawLetterbox()
        if EAT_CAM_LETTERBOX_HEIGHT <= 0 then return end
        drawRect(0.5, EAT_CAM_LETTERBOX_HEIGHT / 2, 1.0, EAT_CAM_LETTERBOX_HEIGHT, 0, 0, 0, 255)
        drawRect(0.5, 1.0 - (EAT_CAM_LETTERBOX_HEIGHT / 2), 1.0, EAT_CAM_LETTERBOX_HEIGHT, 0, 0, 0, 255)
    end
    local function drawEatingUI(remainingMs)
        drawLetterbox()
        drawRect(0.5, 0.93, 0.42, 0.05, 0, 0, 0, 180)
        drawTextAt("Sedang makan... Tekan ~INPUT_FRONTEND_RIGHT~ buat berdiri (" .. formatMMSS(remainingMs) .. ")", 0.5, 0.91, 0.32,
            THEME.gold[1], THEME.gold[2], THEME.gold[3], 255)
    end
    local function updateEating()
        local pedEntity = ped()
        maintainEatCam(pedEntity)
        -- Animasi makan dicoba tiap tick sampai berhasil diputar (bukan
        -- blocking) -- sama pola seperti requestCarryAnim() di fase
        -- "carrying". Dimainkan SETELAH TASK_START_SCENARIO_AT_POSITION di
        -- sitDownToEat() supaya overlay-nya nempel di atas pose duduk yang
        -- sudah jalan.
        if pedEntity and pedEntity ~= 0 and not state.eatAnimPlaying then
            if requestEatAnim() then
                ncall(
                    "TASK_PLAY_ANIM", pedEntity,
                    EAT_ANIM_DICT, EAT_ANIM_NAME,
                    8.0, -8.0, -1, 49, 0.0, false, false, false
                )
                state.eatAnimPlaying = true
            end
        end
        local elapsed = now() - state.eatingStartedAt
        local remaining = EAT_DURATION_MS - elapsed
        if remaining <= 0 then
            standUpFromEating()
            return
        end
        drawEatingUI(remaining)
        disableControls(EATING_CONTROLS)
        if pressed(CTRL_INTERACT) then
            standUpFromEating()
        end
    end
    ----------------------------------------------------------------
    -- STATE MACHINE
    ----------------------------------------------------------------
    local function updateIdle()
        local px, py, pz = getCoords(ped())
        if not px then return end
        local d = dist3(px, py, pz, SHOP_LOCATION.x, SHOP_LOCATION.y, SHOP_LOCATION.z)
        if d > OUTER_RADIUS then return end
        drawShopMarker()
        if d <= INTERACT_RADIUS then
            drawInteractPrompt()
            disableControls(IDLE_CONTROLS)
            if pressed(CTRL_INTERACT) then
                state.phase = "menu"
                state.currentTab = "food"
                state.selectedIndex = 1
                state.scrollOffset = 1
                ncall("FREEZE_ENTITY_POSITION", ped(), true) -- diam di tempat selagi menu terbuka
            end
        end
    end
    local function updateMenu()
        local px, py, pz = getCoords(ped())
        if px then
            local d = dist3(px, py, pz, SHOP_LOCATION.x, SHOP_LOCATION.y, SHOP_LOCATION.z)
            if d > INTERACT_RADIUS + CANCEL_RADIUS then
                clearCart()
                state.phase = "idle"
                ncall("FREEZE_ENTITY_POSITION", ped(), false)
                return
            end
        end
        drawGacoanMenu()
        handleMenuInput()
    end
    local function updateConfirm()
        local px, py, pz = getCoords(ped())
        if px then
            local d = dist3(px, py, pz, SHOP_LOCATION.x, SHOP_LOCATION.y, SHOP_LOCATION.z)
            if d > INTERACT_RADIUS + CANCEL_RADIUS then
                clearCart()
                state.phase = "idle"
                ncall("FREEZE_ENTITY_POSITION", ped(), false)
                return
            end
        end
        drawConfirmUI()
        handleConfirmInput()
    end
    -- Fase masak: TIDAK bergantung jarak ke toko, karena player dipersilakan
    -- pergi dulu sambil nunggu 3 menit lalu balik ke titik ambil.
    local function updatePreparing()
        local elapsed = now() - state.orderStartedAt
        local remaining = PREPARE_DURATION_MS - elapsed
        if remaining <= 0 then
            standUpFromWaiting() -- kalau masih duduk nunggu pas masakan matang, berdirikan dulu
            state.phase = "ready"
            notify("~g~[Gacoan] Pesanan kamu sudah siap! Ambil di titik pengambilan.")
            createPickupBlip()
            return
        end
        drawPreparingUI(remaining)
        -- Kursi tunggu: cuma aktif selagi fase ini. Kalau pemain sudah duduk,
        -- tampilkan prompt berdiri (E) & jangan proses cek jarak/marker lagi.
        if state.waitingSeated then
            drawWaitSeatedPrompt()
            disableControls(WAIT_SEATED_CONTROLS)
            if pressed(CTRL_INTERACT) then
                standUpFromWaiting()
            end
            return
        end
        local px, py, pz = getCoords(ped())
        if not px then return end
        local d = dist3(px, py, pz, WAIT_SEAT_LOCATION.x, WAIT_SEAT_LOCATION.y, WAIT_SEAT_LOCATION.z)
        if d <= WAIT_SEAT_RADIUS then
            drawWaitSitPrompt()
            disableControls(WAIT_SIT_CONTROLS)
            if pressed(CTRL_RIGHT) then
                sitDownToWait()
            end
        elseif d <= OUTER_RADIUS then
            drawWaitSeatMarker()
        end
    end
    local function updateReady()
        -- Kalau prop belum berhasil dibuat (mis. model belum selesai loaded),
        -- coba lagi tiap tick -- ringan & tidak blocking, sama seperti pola
        -- "kalau rod hilang, buat lagi" di fishing.lua.
        if ensurePickupProp() then
            showPickupProp()
        end
        local px, py, pz = getCoords(ped())
        if not px then return end
        local d = dist3(px, py, pz, PICKUP_LOCATION.x, PICKUP_LOCATION.y, PICKUP_LOCATION.z)
        if d <= OUTER_RADIUS then
            drawPickupMarker()
        end
        if d <= INTERACT_RADIUS then
            drawPickupPrompt()
            disableControls(IDLE_CONTROLS)
            if pressed(CTRL_INTERACT) then
                startCarryingFood()
            end
        end
    end
    local function tick()
        if state.phase == "idle" then
            updateIdle()
        elseif state.phase == "menu" then
            updateMenu()
        elseif state.phase == "confirm" then
            updateConfirm()
        elseif state.phase == "preparing" then
            updatePreparing()
        elseif state.phase == "ready" then
            updateReady()
        elseif state.phase == "carrying" then
            updateCarrying()
        elseif state.phase == "eating" then
            updateEating()
        end
    end
    ----------------------------------------------------------------
    -- HOOK YANG DIPANGGIL VELORA
    ----------------------------------------------------------------
    -- Velora memanggil onFrame() sendiri tiap frame -- JANGAN bikin loop manual.
    local function onFrame()
        local ok, err = pcall(tick)
        if ok then
            state.errorCount = 0
            return
        end
        -- Throttle notif error (biar tidak spam tiap frame)
        local t = now()
        local msg = tostring(err)
        if msg ~= state.lastErr or (t - state.lastErrAt) > 2000 then
            notify("~r~[Gacoan] error: " .. msg)
            state.lastErr, state.lastErrAt = msg, t
        end
        state.errorCount = state.errorCount + 1
        if state.errorCount >= 30 then
            state.errorCount = 0
            state.phase = "idle"
        end
    end
    -- Hook resmi saat toggle off. PENTING: TIDAK memanggil REMOVE_BLIP atau
    -- DELETE_ENTITY di sini -- itu justru paling rawan crash pas toggle/
    -- shutdown di Velora (persis alasan fishing.lua juga tidak DELETE_ENTITY
    -- di onShutdown-nya). Cukup disembunyikan; kalau script di-toggle ON
    -- lagi nanti, blip & prop baru akan dibuat ulang dari nol seperti biasa.
    local function onShutdown()
        if state.phase == "menu" or state.phase == "confirm" then
            ncall("FREEZE_ENTITY_POSITION", ped(), false)
        elseif state.phase == "preparing" then
            standUpFromWaiting() -- lepas freeze & skenario duduk kalau masih duduk nunggu
        elseif state.phase == "carrying" then
            local pedEntity = ped()
            if pedEntity and pedEntity ~= 0 and N.STOP_ANIM_TASK then
                ncall("STOP_ANIM_TASK", pedEntity, CARRY_ANIM_DICT, CARRY_ANIM_NAME, 1.0)
            end
            if state.pickupProp ~= 0 and N.DETACH_ENTITY then
                ncall("DETACH_ENTITY", state.pickupProp, true, true)
            end
        elseif state.phase == "eating" then
            stopEatCam()
            local pedEntity = ped()
            if pedEntity and pedEntity ~= 0 then
                ncall("FREEZE_ENTITY_POSITION", pedEntity, false)
                if N.STOP_ANIM_TASK then
                    ncall("STOP_ANIM_TASK", pedEntity, EAT_ANIM_DICT, EAT_ANIM_NAME, 1.0)
                end
                if N.CLEAR_PED_TASKS then
                    ncall("CLEAR_PED_TASKS", pedEntity)
                end
            end
            if state.pickupProp ~= 0 then
                ncall("FREEZE_ENTITY_POSITION", state.pickupProp, true)
            end
        end
        hidePickupBlip()
        hidePickupProp()
        clearCart()
        state.phase = "idle"
    end
    return { onFrame = onFrame, onShutdown = onShutdown }
end
----------------------------------------------------------------------
-- 7) POLISI JOB  (polisi_job.lua)
----------------------------------------------------------------------
local function createPolisi()
    --[[
        POLISI JOB SCRIPT (versi aman -- pola sama seperti ojek_job.lua)
        - Marker on-duty / off-duty di Mission Row PD
        - OFF DUTY: di marker hanya muncul petunjuk [>] ON DUTY.
          Tekan PANAH KANAN -> muncul MENU PILIHAN di pojok KANAN ATAS:
            Panah atas/bawah       = geser pilihan
            ENTER                  = pilih -> karakter berubah & otomatis ON DUTY
            Panah kiri / Backspace = tutup menu (juga tertutup kalau menjauh dari marker)
            1. s_m_y_hwaycop_01  (Polantas)
            2. s_m_y_cop_01      (Polisi PDH)
            3. s_m_y_sheriff_01  (Polisi PDL)
        - ON DUTY: di marker hanya muncul [E] OFF DUTY, tanpa menu.
          OFF DUTY otomatis mengembalikan karakter asli.
        - ON DUTY : ganti model ke pilihan, armor + senjata polisi, polisi NPC tidak mengejar
        - OFF DUTY: senjata script dicopot, model asli dikembalikan
        - Blip kantor polisi di peta (biru = OFF DUTY, merah = ON DUTY)
        FITUR POLANTAS (hanya kalau ON DUTY sebagai Polantas) -- tekan F6:
          * Tilang    : hentikan kendaraan di depan, periksa SIM/STNK/kelengkapan,
                        pilih pelanggaran + denda (acuan UU LLAJ), terbitkan slip biru / merah
          * Razia     : pasang pos razia (cone + blip), kendaraan lewat terjaring & antre diperiksa
          * Laka Lantas: laporan dispatch / simulasi, lalu amankan TKP -> periksa korban ->
                        ambulans -> keterangan -> olah TKP -> derek -> Laporan Polisi
          * Speed Gun : radar kecepatan, hentikan target -> tilang dengan kecepatan terukur
          * Tes Alkohol / TNKB : di menu tilang & pemeriksaan surat
          * Gatur     : mengatur lalu lintas di persimpangan
        GARASI     : marker kuning di garasi kantor polisi -> [>] pilih kendaraan dinas sesuai divisi
        FITUR PDH: Cek Identitas Warga (KTP/DPO) dan Cek Plat Nomor (ERI)
        FITUR PDL: Razia Geledah Warga (miras / senjata tajam / narkotika)
        (detail di blok "FITUR REALISTIS TAMBAHAN PER DIVISI", state di P.ext)
        Ganti model dibuat NON-BLOCKING:
        REQUEST_MODEL -> cek HAS_MODEL_LOADED tiap frame -> baru SET_PLAYER_MODEL.
        Tidak ada while / WAIT (Velora memanggil onFrame() sendiri tiap frame).
    --]]
    local N = HubNative -- proxy native hub: input dipalsukan saat menu hub terbuka
    Polisi = Polisi or {}
    ----------------------------------------------------------------
    -- SAFE HELPERS
    ----------------------------------------------------------------
    local unpack = table.unpack or unpack
    local function _pret(ok, ...) if ok then return ... end return nil end
    local function ncall(name, ...)
        if not (N and N[name]) then return nil end
        return _pret(pcall(N[name], ...))
    end
    local function notify(msg)
        if not (Velora and Velora.Print) then return end
        msg = tostring(msg)
        local prefix = msg:match("^(~%a~)") or ""
        local body   = msg:sub(#prefix + 1)
        local limit  = 90 - #prefix
        if #body <= limit then
            Velora.Print(msg)
            return
        end
        local line = ""
        for word in body:gmatch("%S+") do
            if #line > 0 and #line + 1 + #word > limit then
                Velora.Print(prefix .. line)
                line = word
            else
                line = (#line > 0) and (line .. " " .. word) or word
            end
        end
        if #line > 0 then Velora.Print(prefix .. line) end
    end
    local function ped()
        return ncall("PLAYER_PED_ID")
    end
    local function truthy(v)
        if v == true then return true end
        if type(v) == "number" then return v ~= 0 end
        return false
    end
    local function getCoords(entity)
        if not entity then return nil end
        local a, b, c = ncall("GET_ENTITY_COORDS", entity, true)
        if type(a) == "number" and type(b) == "number" and type(c) == "number" then
            return a, b, c
        end
        if type(a) == "table" then
            local x, y, z = a.x or a[1], a.y or a[2], a.z or a[3]
            if type(x) == "number" and type(y) == "number" and type(z) == "number" then
                return x, y, z
            end
        end
        return nil
    end
    local function dist3(x1, y1, z1, x2, y2, z2)
        local dx, dy, dz = x1 - x2, y1 - y2, z1 - z2
        return math.sqrt(dx * dx + dy * dy + dz * dz)
    end
    local function now()
        return ncall("GET_GAME_TIMER") or 0
    end
    ----------------------------------------------------------------
    -- KONFIGURASI
    ----------------------------------------------------------------
    local DUTY_LOCATION = { x = 444.51321, y = -975.13727, z = 30.68965 }
    -- Blip kantor polisi. Sprite 60 = ikon polisi. Warna: 3 = biru, 1 = merah.
    local DUTY_BLIP_SPRITE     = 60
    local MARKER_TYPE   = 1      -- 1 = cylinder
    local INTERACT_DIST = 1.5     -- jarak buat bisa tekan tombol
    local DRAW_DIST     = 20.0    -- jarak marker mulai kegambar
    local CTRL_INTERACT = 51      -- E
    local CTRL_NEXT     = 175     -- panah kanan
    local CTRL_PREV     = 174     -- panah kiri
    local CTRL_UP       = 172     -- panah atas
    local CTRL_DOWN     = 173     -- panah bawah
    local CTRL_CONFIRM  = 191     -- ENTER
    local CTRL_CONFIRM2 = 201     -- ENTER (frontend accept)
    local CTRL_BACK     = 177     -- Backspace
    -- true  = karakter langsung berubah begitu pilihan digeser (tanpa ENTER)
    -- false = karakter berubah setelah menekan ENTER
    -- Posisi & ukuran menu (koordinat layar 0.0 - 1.0), pojok kanan atas
    local UI = { cx = 0.885, w = 0.19, top = 0.03, headerH = 0.045, rowH = 0.042, footerH = 0.032 }
    -- Pilihan karakter (urutan = urutan saat tekan panah kanan)
    local POLICE_MODELS = {
        { name = "s_m_y_hwaycop_01", label = "Polantas", polantas = true },
        { name = "s_m_y_cop_01",     label = "Polisi PDH", pdh = true },
        { name = "s_m_y_sheriff_01", label = "Polisi PDL", pdl = true },
    }
    -- Perlengkapan ON DUTY
    local DUTY_WEAPONS = {
        { "WEAPON_NIGHTSTICK",  1   },
        { "WEAPON_FLASHLIGHT",  1   },
        { "WEAPON_STUNGUN",     100 },
        { "WEAPON_PISTOL",      150 },
        { "WEAPON_PUMPSHOTGUN", 60  },
    }
    -- Polisi NPC tidak mengejar pemain selama ON DUTY
    ----------------------------------------------------------------
    -- STATE
    ----------------------------------------------------------------
    local state = {
        onDuty         = false,
        modelIndex     = 1,       -- pilihan model yang aktif
        menuOpen       = false,   -- menu terbuka? (dibuka dengan panah kanan)
        menuCursor     = 1,       -- baris yang disorot di menu
        appliedIndex   = nil,     -- model yang sedang dipakai saat ON DUTY
        originalModel  = nil,     -- hash model asli sebelum ON DUTY
        swap           = nil,     -- { hash, name, purpose, reqAt } kalau lagi ganti model
        savedArmour    = nil,
        givenWeapons   = nil,     -- hash senjata yang diberikan script
        dutyBlipColour = -1,
        dutyBlipTryAt  = 0,
        errorCount     = 0,
        lastErr        = nil,
        lastErrAt      = 0,
    }
    -- Diisi di bagian FITUR POLANTAS (dideklarasikan di sini supaya bisa dipanggil dari atas)
    local polantasReset, polantasTick
    ----------------------------------------------------------------
    -- PERLENGKAPAN
    ----------------------------------------------------------------
    local function giveGear(pedEntity)
        -- Simpan armor lama sekali saja supaya bisa dikembalikan
        if state.savedArmour == nil then
            local a = ncall("GET_PED_ARMOUR", pedEntity)
            state.savedArmour = (type(a) == "number") and a or 0
        end
        ncall("SET_PED_ARMOUR", pedEntity, 100)
        -- Hanya senjata milik script yang dicatat -> hanya itu yang dicopot nanti
        state.givenWeapons = {}
        for _, w in ipairs(DUTY_WEAPONS) do
            local hash = ncall("GET_HASH_KEY", w[1])
            if type(hash) == "number" and hash ~= 0 then
                ncall("GIVE_WEAPON_TO_PED", pedEntity, hash, w[2], false, false)
                state.givenWeapons[#state.givenWeapons + 1] = hash
            end
        end
    end
    local function removeGear(pedEntity)
        if state.givenWeapons then
            for _, hash in ipairs(state.givenWeapons) do
                ncall("REMOVE_WEAPON_FROM_PED", pedEntity, hash)
            end
            state.givenWeapons = nil
        end
        if state.savedArmour ~= nil then
            ncall("SET_PED_ARMOUR", pedEntity, state.savedArmour)
            state.savedArmour = nil
        end
    end
    local function setPoliceIgnore(toggle)
        if not true then return end
        local player = ncall("PLAYER_ID")
        if player == nil then return end
        if toggle then
            ncall("SET_PLAYER_WANTED_LEVEL", player, 0, false)
            ncall("SET_PLAYER_WANTED_LEVEL_NOW", player, false)
        end
        ncall("SET_POLICE_IGNORE_PLAYER", player, toggle)
    end
    ----------------------------------------------------------------
    -- GANTI MODEL (NON-BLOCKING)
    ----------------------------------------------------------------
    -- purpose: "on"     = masuk ON DUTY (setelah model jadi -> duty aktif + gear)
    --          "switch" = ganti pilihan saat sudah ON DUTY (gear diberikan ulang)
    --          "off"    = kembali ke model asli
    local function startSwap(hash, name, purpose, idx)
        if state.swap then return false end
        state.swap = { hash = hash, name = name, purpose = purpose, idx = idx, reqAt = 0 }
        return true
    end
    local function failSwap(reason)
        local s = state.swap
        state.swap = nil
        if not s then return end
        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", s.hash)
        notify("~r~[Polisi] " .. reason)
        if s.purpose == "on" then
            -- gagal masuk duty: batalkan, tidak ada yang berubah
            state.onDuty        = false
            state.originalModel = nil
        end
    end
    ----------------------------------------------------------------
    -- SERAGAM ACAK: tiap ON DUTY / ganti karakter, atasan (component 11) & topi (prop 0) dipilih acak.
    -- Disimpan di tabel Polisi.of (bukan local) karena batas Lua 200 local tingkat atas sudah penuh.
    ----------------------------------------------------------------
    Polisi.of = {
        enabled = true,   -- false = matikan seragam acak
        -- Bagian pakaian yang diacak (component id). Hapus baris untuk membiarkan bagian itu default.
        parts = {
            { comp = 3,  label = "torso / lengan" },
            { comp = 4,  label = "celana" },
            { comp = 6,  label = "sepatu" },
            { comp = 8,  label = "kaos dalam" },
            { comp = 10, label = "decal / emblem" },
            { comp = 11, label = "atasan / jaket" },
        },
        -- Aksesori (prop id) + peluang dipakai (0.0 - 1.0)
        props = {
            { prop = 0, chance = 0.7, label = "topi" },
            { prop = 1, chance = 0.3, label = "kacamata" },
        },
    }
    -- Native di executor kadang mengembalikan tipe tak terduga; paksa jadi integer.
    function Polisi.of.num(v, default)
        if type(v) == "number" and v == v and v > -1e9 and v < 1e9 then
            return math.floor(v)
        end
        return default
    end
    function Polisi.of.randomize(pedEntity)
        local of = Polisi.of
        if not of.enabled or not pedEntity then return end
        -- pakaian: drawable + warna (texture) acak per bagian
        for _, part in ipairs(of.parts) do
            local n = of.num(ncall("GET_NUMBER_OF_PED_DRAWABLE_VARIATIONS", pedEntity, part.comp), 0)
            if n > 0 then
                local d  = math.random(0, n - 1)
                local tn = of.num(ncall("GET_NUMBER_OF_PED_TEXTURE_VARIATIONS", pedEntity, part.comp, d), 1)
                if tn < 1 then tn = 1 end
                ncall("SET_PED_COMPONENT_VARIATION", pedEntity, part.comp, d, math.random(0, tn - 1), 0)
            end
        end
        -- aksesori: dipakai sesuai peluang, kalau tidak dilepas
        for _, pr in ipairs(of.props) do
            local n = of.num(ncall("GET_NUMBER_OF_PED_PROP_DRAWABLE_VARIATIONS", pedEntity, pr.prop), 0)
            if n > 0 and math.random() < pr.chance then
                local d  = math.random(0, n - 1)
                local tn = of.num(ncall("GET_NUMBER_OF_PED_PROP_TEXTURE_VARIATIONS", pedEntity, pr.prop, d), 1)
                if tn < 1 then tn = 1 end
                ncall("SET_PED_PROP_INDEX", pedEntity, pr.prop, d, math.random(0, tn - 1), true)
            else
                ncall("CLEAR_PED_PROP", pedEntity, pr.prop)
            end
        end
    end
    local function finishSwap(pedEntity)
        local s = state.swap
        local player = ncall("PLAYER_ID")
        if player == nil then
            failSwap("PLAYER_ID gagal dibaca")
            return
        end
        -- Simpan health sebelum ganti model (ganti model bisa mereset)
        local hp = ncall("GET_ENTITY_HEALTH", pedEntity)
        ncall("SET_PLAYER_MODEL", player, s.hash)
        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", s.hash)
        state.swap = nil
        local newPed = ped()
        if not newPed then return end
        ncall("SET_PED_DEFAULT_COMPONENT_VARIATION", newPed)
        if type(hp) == "number" and hp > 0 then
            ncall("SET_ENTITY_HEALTH", newPed, hp, 0)
        end
        if s.purpose == "on" then
            state.onDuty = true
            state.appliedIndex = s.idx
            pcall(Polisi.of.randomize, newPed)   -- seragam acak
            giveGear(newPed)
            setPoliceIgnore(true)
            notify("~g~[Polisi] ON DUTY sebagai " .. POLICE_MODELS[s.idx].label)
        elseif s.purpose == "switch" then
            state.appliedIndex = s.idx
            pcall(Polisi.of.randomize, newPed)   -- seragam acak
            if polantasReset then polantasReset() end   -- state Polantas / PDH dibersihkan tiap ganti karakter
            giveGear(newPed) -- ganti model menghapus senjata, beri ulang
            notify("~g~[Polisi] Karakter: " .. POLICE_MODELS[s.idx].label)
        elseif s.purpose == "off" then
            state.originalModel = nil
            state.appliedIndex  = nil
            notify("~y~[Polisi] Karakter asli dikembalikan")
        end
    end
    local function updateSwap(pedEntity)
        local s = state.swap
        if not s then return end
        if s.reqAt == 0 then
            -- Validasi model dulu (nil = native gagal dipanggil -> jangan dianggap invalid)
            local inImg = ncall("IS_MODEL_IN_CDIMAGE", s.hash)
            local valid = ncall("IS_MODEL_VALID", s.hash)
            if (inImg ~= nil and not truthy(inImg)) or (valid ~= nil and not truthy(valid)) then
                failSwap("Model " .. tostring(s.name) .. " tidak ada di game")
                return
            end
            ncall("REQUEST_MODEL", s.hash)
            s.reqAt = now()
        end
        if not truthy(ncall("HAS_MODEL_LOADED", s.hash)) then
            if now() - s.reqAt > 5000 then
                failSwap("Model " .. tostring(s.name) .. " gagal loaded")
            end
            return -- coba lagi frame berikutnya
        end
        finishSwap(pedEntity)
    end
    local function selectedModel()
        return POLICE_MODELS[state.modelIndex]
    end
    local function modelHash(m)
        local h = ncall("GET_HASH_KEY", m.name)
        if type(h) == "number" and h ~= 0 then return h end
        return nil
    end
    local function toggleDuty(pedEntity)
        if not state.onDuty then
            -- ON DUTY: simpan model asli, minta model polisi (duty aktif setelah model jadi)
            local m = selectedModel()
            local hash = modelHash(m)
            if not hash then
                notify("~r~[Polisi] Hash model gagal: " .. m.name)
                return
            end
            if not state.originalModel then
                local cur = ncall("GET_ENTITY_MODEL", pedEntity)
                if type(cur) == "number" and cur ~= 0 then state.originalModel = cur end
            end
            if not startSwap(hash, m.name, "on", state.modelIndex) then return end
            notify("~b~[Polisi] Mengganti karakter...")
        else
            -- OFF DUTY: copot gear sekarang, lalu kembalikan model asli
            state.onDuty = false
            state.appliedIndex = nil
            removeGear(pedEntity)
            setPoliceIgnore(false)
            notify("~y~[Polisi] Kamu sekarang OFF DUTY")
            if polantasReset then polantasReset() end
            if state.originalModel then
                startSwap(state.originalModel, "model asli", "off")
            end
        end
    end
    -- Pilih karakter ke-idx: kalau OFF DUTY -> otomatis ON DUTY dengan karakter itu,
    -- kalau sudah ON DUTY -> karakter langsung diganti.
    local function chooseModel(idx, pedEntity)
        if state.swap then return end
        state.modelIndex = idx
        local m = POLICE_MODELS[idx]
        if state.onDuty then
            if state.appliedIndex == idx then
                notify("~y~[Polisi] Karakter ini sedang dipakai")
                return
            end
            local hash = modelHash(m)
            if not hash then
                notify("~r~[Polisi] Hash model gagal: " .. m.name)
                return
            end
            startSwap(hash, m.name, "switch", idx)
        else
            toggleDuty(pedEntity)
        end
    end
    local function moveCursor(step)
        local n = #POLICE_MODELS
        state.menuCursor = ((state.menuCursor - 1 + step) % n) + 1
        if false then
            chooseModel(state.menuCursor, ped())
        end
    end
    local function confirmCursor(pedEntity)
        chooseModel(state.menuCursor, pedEntity)
    end
    ----------------------------------------------------------------
    -- DRAW
    ----------------------------------------------------------------
    local function drawDutyMarker()
        if not N.DRAW_MARKER then return end
        local r, g, b = 0, 180, 255       -- biru = off duty
        if state.onDuty then
            r, g, b = 255, 60, 60         -- merah = on duty
        end
        ncall(
            "DRAW_MARKER", MARKER_TYPE,
            DUTY_LOCATION.x, DUTY_LOCATION.y, DUTY_LOCATION.z - 1.0,
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            1.2, 1.2, 1.0,
            r, g, b, 150,
            false, false, 2, false, nil, nil, false
        )
    end
    local function drawHelpText(text)
        if not (N.BEGIN_TEXT_COMMAND_DISPLAY_HELP and N.END_TEXT_COMMAND_DISPLAY_HELP) then return end
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_HELP", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", text)
        ncall("END_TEXT_COMMAND_DISPLAY_HELP", 0, false, true, -1)
    end
    ----------------------------------------------------------------
    -- MENU UI (pojok kanan atas)
    ----------------------------------------------------------------
    local function drawRect(x, y, w, h, r, g, b, a)
        ncall("DRAW_RECT", x, y, w, h, r, g, b, a)
    end
    local function drawText(text, x, y, scale, r, g, b, a)
        ncall("SET_TEXT_FONT", 4)
        ncall("SET_TEXT_SCALE", 0.0, scale)
        ncall("SET_TEXT_COLOUR", r, g, b, a)
        ncall("SET_TEXT_OUTLINE")
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", text)
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", x, y, 0)
    end
    local function drawMenu()
        if not N.DRAW_RECT then return end
        local n     = #POLICE_MODELS
        local left  = UI.cx - UI.w / 2
        local padX  = left + 0.008
        local y     = UI.top
        -- header
        drawRect(UI.cx, y + UI.headerH / 2, UI.w, UI.headerH, 0, 120, 255, 230)
        drawText("PILIHAN KARAKTER", padX, y + UI.headerH / 2 - 0.016, 0.42, 255, 255, 255, 255)
        y = y + UI.headerH
        -- baris pilihan
        for i = 1, n do
            local cy       = y + UI.rowH / 2
            local selected = (i == state.menuCursor)
            if selected then
                drawRect(UI.cx, cy, UI.w, UI.rowH, 255, 255, 255, 235)
            else
                drawRect(UI.cx, cy, UI.w, UI.rowH, 0, 0, 0, 170)
            end
            local tc = selected and 0 or 255
            drawText(POLICE_MODELS[i].label, padX, cy - 0.014, 0.36, tc, tc, tc, 255)
            if state.onDuty and state.appliedIndex == i then
                drawText("AKTIF", left + UI.w - 0.05, cy - 0.014, 0.32, 0, 170, 60, 255)
            end
            y = y + UI.rowH
        end
        -- footer
        drawRect(UI.cx, y + UI.footerH / 2, UI.w, UI.footerH, 20, 20, 20, 220)
        local hint = state.swap and "Mengganti karakter..." or "Atas/Bawah  ENTER: ok  Kiri: tutup"
        drawText(hint, padX, y + UI.footerH / 2 - 0.012, 0.28, 200, 200, 200, 255)
    end
    ----------------------------------------------------------------
    -- BLIP KANTOR POLISI
    ----------------------------------------------------------------
    -- Pola aman: blip dibuat sekali & dipakai ulang, TIDAK pernah REMOVE_BLIP.
    -- Handle disimpan di tabel global Polisi supaya kalau script di-load ulang,
    -- blip lama dipakai lagi (tidak dobel di peta).
    local function dutyBlipAlive()
        local b = Polisi.dutyBlip
        if not b then return false end
        if N.DOES_BLIP_EXIST and not truthy(ncall("DOES_BLIP_EXIST", b)) then
            Polisi.dutyBlip = nil
            return false
        end
        return true
    end
    local function ensureDutyBlip()
        if not true then return end
        if not N.ADD_BLIP_FOR_COORD then return end
        if not dutyBlipAlive() then
            -- Kalau gagal, coba lagi tiap 3 detik saja (jangan tiap frame).
            local t = now()
            if t < state.dutyBlipTryAt then return end
            state.dutyBlipTryAt = t + 3000
            local b = ncall("ADD_BLIP_FOR_COORD", DUTY_LOCATION.x, DUTY_LOCATION.y, DUTY_LOCATION.z)
            if type(b) ~= "number" or b == 0 then return end
            ncall("SET_BLIP_SPRITE", b, DUTY_BLIP_SPRITE)
            ncall("SET_BLIP_SCALE", b, 0.9)
            ncall("SET_BLIP_AS_SHORT_RANGE", b, false)
            ncall("BEGIN_TEXT_COMMAND_SET_BLIP_NAME", "STRING")
            ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", "Kantor Polisi")
            ncall("END_TEXT_COMMAND_SET_BLIP_NAME", b)
            Polisi.dutyBlip      = b
            state.dutyBlipColour = -1
        end
        local b = Polisi.dutyBlip
        local colour = state.onDuty and 1 or 3
        if state.dutyBlipColour ~= colour then
            ncall("SET_BLIP_COLOUR", b, colour)
            ncall("SET_BLIP_ALPHA", b, 255)
            state.dutyBlipColour = colour
        end
    end
    -- Saat script dimatikan: sembunyikan (alpha 0), bukan dihapus.
    local function hideDutyBlip()
        if dutyBlipAlive() then
            ncall("SET_BLIP_ALPHA", Polisi.dutyBlip, 0)
        end
        state.dutyBlipColour = -1
    end
    ----------------------------------------------------------------
    -- FITUR POLANTAS (hanya aktif kalau ON DUTY sebagai Polantas)
    --   F6 = Menu Polantas: Tilang, Razia, Laka Lantas
    ----------------------------------------------------------------
    local POLANTAS_MENU_KEY  = 167      -- F6
    local SPEED_LIMIT_KMH    = 60       -- di atas ini = pelanggaran kecepatan
    local FRONT_SEARCH_R     = 12.0
    local INSPECT_DIST       = 15.0     -- harus sedekat ini ke kendaraan buat periksa/tilang
    -- Peluang acak hasil pemeriksaan surat (0.0 - 1.0)
    local CHANCE_NO_SIM      = 0.10     -- tidak punya SIM sama sekali
    local MAX_HOLDS          = 6
    local TOW_DRIVE_MODE     = 2883621  -- ikut jalur jalan, menyalip lalu lintas, MENEROBOS lampu merah (tanpa flag berhenti di lampu)
    -- Ambulans Laka Lantas
    local AMB_DRIVE_MODE     = 2883621  -- ikut jalur jalan, menyalip lalu lintas, MENEROBOS lampu merah (tanpa flag berhenti di lampu)
    local AMB_SPEED          = 30.0     -- kecepatan menuju TKP (m/s, ~108 km/j)
    local MAX_SEIZED         = 5        -- maks. mobil sitaan sekaligus (yang tertua otomatis diderek)
    local RAZIA_CATCH_DIST   = 30.0     -- radius pos razia menjaring kendaraan
    local RAZIA_MAX_QUEUE    = 4        -- maks. kendaraan menunggu diperiksa
    local LAKA_WORK_DIST     = 40.0     -- harus di dalam radius ini buat kerja di TKP
    local LAKA_MODEL_TIMEOUT = 6000
    local LAKA_BLIP_COLOUR   = 1        -- merah
    local LAKA_BLIP_SPRITE   = 1        -- 1 = lingkaran standar; berkedip merah di peta
    -- Suara dispatch: nada notifikasi + laporan radio polisi (dipilih acak)
    local LAKA_DISPATCH_BEEP    = { "Text_Arrive_Tone", "Phone_SoundSet_Default" }
    local LAKA_DISPATCH_REPORTS = {
        "SCRIPTED_SCANNER_REPORT_AH_3B_01",
        "SCRIPTED_SCANNER_REPORT_CAR_STEAL_1_01",
        "SCRIPTED_SCANNER_REPORT_PS_1_01",
    }
    -- false = TIDAK memanggil DELETE_ENTITY (native pointer, rawan crash di Velora).
    -- Entitas yang "dihapus" disembunyikan & dipindah ke bawah peta, cone dipakai ulang.
    -- Set true hanya kalau kamu yakin DELETE_ENTITY aman di Velora.
    local USE_DELETE_ENTITY  = false
    -- Pelanggaran & denda (acuan: UU No. 22/2009 tentang LLAJ, nilai = denda maksimal)
    local PELANGGARAN = {
        { key = "helm",      label = "Tidak pakai helm",           denda = 250000,  pasal = "Ps.291" },
        { key = "sabuk",     label = "Tidak pakai sabuk pengaman", denda = 250000,  pasal = "Ps.289" },
        { key = "sim0",      label = "Tidak punya SIM",            denda = 1000000, pasal = "Ps.281" },
        { key = "sim",       label = "Tidak bawa SIM",             denda = 250000,  pasal = "Ps.288(2)" },
        { key = "stnk",      label = "Tidak bawa STNK",            denda = 500000,  pasal = "Ps.288(1)" },
        { key = "rambu",     label = "Langgar rambu / marka",      denda = 500000,  pasal = "Ps.287(1)" },
        { key = "lampu",     label = "Terobos lampu merah",        denda = 500000,  pasal = "Ps.287(2)" },
        { key = "arus",      label = "Melawan arus",               denda = 500000,  pasal = "Ps.287(1)" },
        { key = "speed",     label = "Melebihi batas kecepatan",   denda = 500000,  pasal = "Ps.287(5)" },
        { key = "boncengan", label = "Berboncengan lebih dari 2",  denda = 250000,  pasal = "Ps.292" },
        { key = "knalpot",   label = "Knalpot tidak standar",      denda = 250000,  pasal = "Ps.285" },
        { key = "tnkb",      label = "Plat nomor (TNKB) tidak sesuai", denda = 500000, pasal = "Ps.280" },
        { key = "mabuk",     label = "Mengemudi dalam pengaruh alkohol", denda = 750000, pasal = "Ps.283" },
        { key = "kabur",     label = "Kabur dari petugas (dikejar)", denda = 500000, pasal = "Ps.282" },
    }
    local LAKA_SCENARIOS = {
        { name = "Mobil vs Motor",  a = { "blista",   "Mobil" }, b = { "faggio2", "Motor" } },
        { name = "Mobil vs Mobil",  a = { "asea",     "Mobil" }, b = { "emperor", "Mobil" } },
        { name = "Motor vs Motor",  a = { "faggio2",  "Motor" }, b = { "faggio",  "Motor" } },
    }
    local LAKA_CAUSES = {
        { clue = "Bekas rem dan pecahan lampu menunjukkan kendaraan %s masuk persimpangan saat lampu merah." },
        { clue = "Panjang bekas rem menunjukkan kendaraan %s melaju di atas batas kecepatan." },
        { clue = "Kerusakan bagian belakang menunjukkan kendaraan %s tidak menjaga jarak aman." },
        { clue = "Goresan di sisi kendaraan menunjukkan kendaraan %s pindah lajur tanpa memberi sein." },
    }
        local LAKA_PED_MODELS = { "a_m_y_business_01", "a_f_y_business_01" }
    -- JISUNG PATCH: animasi korban laka (korban B). Dipilih acak dari daftar sesuai kondisinya.
    -- Format tiap entri: { dict, nama_anim }. Kalau dict gagal dimuat dalam LAKA_ANIM_TIMEOUT ms,
    -- otomatis fallback ke perilaku lama (pingsan = ragdoll, meninggal = health 0).
    local LAKA_VICTIM_ANIMS = {
        pingsan = {
            { "random@dealgonewrong", "idle_a" },
            { "amb@world_human_bum_slumped@male@laying_on_left_side@base", "base" },
        },
        meninggal = {
            { "dead", "dead_a" },
            { "dead", "dead_b" },
            { "dead", "dead_c" },
            { "dead", "dead_d" },
        },
    }
    local LAKA_ANIM_TIMEOUT = 6000
    ----------------------------------------------------------------
    -- STATE POLANTAS
    ----------------------------------------------------------------
    local P = {
        ui          = { open = false, screen = "main", cursor = 1, hideTilang = false, lakaDirect = false },
        stats       = { tilang = 0, denda = 0, diperiksa = 0, laka = 0 },
        holds       = {},      -- kendaraan yang sedang ditahan (tilang & razia)
        hold        = nil,     -- kendaraan yang sedang ditangani di menu
        seen        = {},      -- [veh]=true, sudah pernah dijaring razia
        holdCheckAt = 0,
        nearVeh     = nil,     -- kendaraan di samping pemain (buat petunjuk [>] TILANG)
        nearAt      = 0,
        razia       = nil,     -- { x, y, z, scanAt }
        props       = { razia = {}, tkp = {} },
        propJobs    = {},
        conePool    = {},      -- cone yang disembunyikan, dipakai ulang
        task        = nil,     -- progress bar { label, startAt, endAt, onDone, scenario }
        laka        = nil,
        spawnJob    = nil,
        lakaNextAt  = 0,
        autoDisabled = false,
        autoFails    = 0,
        clipOn      = false,   -- animasi clipboard sedang aktif (saat menilang)
        seized      = {},      -- mobil sitaan (slip merah) menunggu derek
        seizeCheckAt = 0,
        killQ       = {},      -- antrian entitas yang mau disembunyikan (dikerjakan bertahap)
        killSet     = {},
        clipCheckAt = 0,
        cfg = {
            clip         = "WORLD_HUMAN_CLIPBOARD",  -- animasi pegang clipboard
            radioAnim    = { "random@arrests", "generic_radio_chatter", 49 },  -- JISUNG PATCH: animasi bicara di radio { dict, anim, flag }
            killPerFrame = 1,      -- maks. entitas dibersihkan per frame (hindari lonjakan native)
            towStagger   = 4000,   -- jeda antar derek kalau memanggil lebih dari satu
            towSpeed     = 24.0,   -- kecepatan derek menuju lokasi (m/s, ~86 km/j)
            emgRetaskMs  = 3000,   -- beri ulang tugas nyetir ambulans/derek tiap sekian ms
            emgStuckSpeed = 1.5,   -- di bawah kecepatan ini (m/s) dianggap macet
            emgStuckMs   = 2000,   -- macet selama ini -> klakson + tugas nyetir diulang
            lakaHoldRadius   = 85.0,  -- kendaraan lalu lintas dalam radius ini dari TKP ditahan diam
            lakaHoldMax      = 16,    -- maks. kendaraan yang ditahan sekaligus (sisanya antre di belakang)
            lakaHoldFreezeMs = 5000,  -- kalau belum berhenti setelah ini, posisi dikunci paksa
            trace        = false,  -- true = tampilkan langkah spawn/cleanup di layar (buat cari sumber crash)
            -- false = TIDAK memanggil GET_CLOSEST_VEHICLE_NODE_WITH_HEADING (native dengan pointer/out-param,
            -- rawan crash di Velora tepat saat dispatch kecelakaan / keributan). Lokasi dispatch dipilih
            -- dari P.dispatchSpots + lalu lintas sekitar. Set true hanya kalau kamu yakin aman.
            useRoadNode  = false,
            -- false = tanpa suara dispatch (PLAY_SOUND_FRONTEND / PLAY_POLICE_REPORT). Nyalakan kalau
            -- dispatch sudah stabil dan kamu mau ada nada notifikasi.
            dispatchSound = false,
        },
    }
    pcall(function()
        math.randomseed((ncall("GET_GAME_TIMER") or 0) + ((os and os.time and os.time()) or 0))
    end)
    -- Titik lokasi dispatch (kecelakaan, keributan, kendaraan hilang) di dekat jalan raya.
    -- KOORDINAT INI PERKIRAAN -- cek di game & ganti sesuai peta servermu.
    P.dispatchSpots = {
        { x =  195.0, y =  -934.0, z = 30.0, name = "Legion Square" },
        { x =  -75.0, y =  -820.0, z = 31.0, name = "Pillbox Hill" },
        { x =  156.0, y = -1590.0, z = 29.5, name = "Flyover Strawberry" },
        { x =  361.0, y = -1584.0, z = 29.0, name = "Davis" },
        { x =  440.0, y = -1770.0, z = 28.8, name = "Rancho" },
        { x =  110.0, y = -1945.0, z = 21.0, name = "Grove Street" },
        { x = -365.0, y =  -130.0, z = 38.0, name = "Burton" },
        { x = -1108.0, y = -845.0, z = 19.0, name = "La Puerta" },
        { x = -1850.0, y = -1240.0, z = 13.0, name = "Del Perro Pier" },
        { x = -1037.0, y = -2737.0, z = 20.0, name = "Bandara LSIA" },
        { x =  638.0, y =     1.0, z = 82.0, name = "Vinewood" },
        { x =  590.0, y =  2740.0, z = 42.0, name = "Harmony" },
        { x = 1854.0, y =  3686.0, z = 34.0, name = "Sandy Shores" },
        { x = 1700.0, y =  4920.0, z = 42.0, name = "Grapeseed" },
        { x = -448.0, y =  6012.0, z = 31.0, name = "Paleto Bay" },
    }
    -- Nada dispatch (hanya kalau P.cfg.dispatchSound = true)
    function P.dispatchBeep()
        if not P.cfg.dispatchSound then return end
        ncall("PLAY_SOUND_FRONTEND", -1, LAKA_DISPATCH_BEEP[1], LAKA_DISPATCH_BEEP[2], true)
    end
    ----------------------------------------------------------------
    -- HELPER UMUM
    ----------------------------------------------------------------
    local function exists(e)
        return type(e) == "number" and e ~= 0 and truthy(ncall("DOES_ENTITY_EXIST", e))
    end
    local function unvec(a, b, c)
        if type(a) == "number" and type(b) == "number" and type(c) == "number" then
            return a, b, c
        end
        if type(a) == "table" then
            local x, y, z = a.x or a[1], a.y or a[2], a.z or a[3]
            if type(x) == "number" and type(y) == "number" and type(z) == "number" then
                return x, y, z
            end
        end
        return nil
    end
    local function offsetXY(x, y, heading, ox, oy)
        local rad = math.rad(heading or 0.0)
        local fx, fy = -math.sin(rad), math.cos(rad)
        local rx, ry = math.cos(rad), math.sin(rad)
        return x + rx * ox + fx * oy, y + ry * ox + fy * oy
    end
    local function fmtRp(n)
        local s = tostring(math.floor(n))
        local out = s:reverse():gsub("(%d%d%d)", "%1."):reverse()
        if out:sub(1, 1) == "." then out = out:sub(2) end
        return "Rp" .. out
    end
    local function distToEntity(pedEntity, e)
        local px, py, pz = getCoords(pedEntity)
        local ex, ey, ez = getCoords(e)
        if not (px and ex) then return 9999.0 end
        return dist3(px, py, pz, ex, ey, ez)
    end
    function P.trace(msg)
        if P.cfg.trace then notify("~c~[dbg] " .. msg) end
    end
    -- Hentikan AI & keluarkan penghuni SEBELUM entitas disembunyikan.
    -- Kendaraan yang masih punya tugas nyetir lalu dibuang ke bawah peta = rawan crash.
    function P.quiesce(e)
        if truthy(ncall("IS_ENTITY_A_VEHICLE", e)) then
            if truthy(ncall("IS_ENTITY_ATTACHED", e)) then
                ncall("DETACH_ENTITY", e, true, true)
            end
            local d = ncall("GET_PED_IN_VEHICLE_SEAT", e, -1)
            if type(d) == "number" and d ~= 0 and truthy(ncall("DOES_ENTITY_EXIST", d)) then
                ncall("CLEAR_PED_TASKS_IMMEDIATELY", d)
            end
            ncall("SET_VEHICLE_SIREN", e, false)
            ncall("SET_VEHICLE_ENGINE_ON", e, false, true, true)
            ncall("SET_VEHICLE_FORWARD_SPEED", e, 0.0)
        elseif truthy(ncall("IS_ENTITY_A_PED", e)) then
            ncall("CLEAR_PED_TASKS_IMMEDIATELY", e)
        end
    end
    function P.hideNow(e)
        if not exists(e) then return end
        ncall("SET_ENTITY_AS_MISSION_ENTITY", e, true, true)
        P.quiesce(e)
        if USE_DELETE_ENTITY then
            ncall("DELETE_ENTITY", e)
        end
        if exists(e) then
            -- sembunyikan & buang ke bawah peta
            ncall("FREEZE_ENTITY_POSITION", e, true)
            ncall("SET_ENTITY_VISIBLE", e, false, false)
            ncall("SET_ENTITY_COLLISION", e, false, false)
            ncall("SET_ENTITY_COORDS_NO_OFFSET", e, 0.0, 0.0, -100.0, false, false, false)
        end
    end
    -- Entitas langsung dibuat tak terlihat, sisa pembersihan diantre & dikerjakan
    -- bertahap (P.cfg.killPerFrame per frame) supaya tidak ada lonjakan native dalam satu frame.
    local function killEntity(e, immediate)
        if not exists(e) then return end
        if immediate then
            P.hideNow(e)
            return
        end
        if P.killSet[e] then return end
        P.killSet[e] = true
        P.killQ[#P.killQ + 1] = e
        ncall("SET_ENTITY_VISIBLE", e, false, false)
    end
    function P.processKills(all)
        local n, max = 0, all and 100000 or P.cfg.killPerFrame
        while #P.killQ > 0 and n < max do
            local e = table.remove(P.killQ, 1)
            P.killSet[e] = nil
            P.hideNow(e)
            n = n + 1
        end
    end
    -- Blip dibuat sekali & dipakai ulang (tanpa REMOVE_BLIP, sama seperti blip kantor)
    local function ensureBlip(key, x, y, z, sprite, colour, name)
        if not N.ADD_BLIP_FOR_COORD then return nil end
        local b = Polisi[key]
        if b and N.DOES_BLIP_EXIST and not truthy(ncall("DOES_BLIP_EXIST", b)) then
            b = nil
            Polisi[key] = nil
        end
        if not b then
            b = ncall("ADD_BLIP_FOR_COORD", x, y, z)
            if type(b) ~= "number" or b == 0 then return nil end
            ncall("SET_BLIP_SPRITE", b, sprite)
            ncall("SET_BLIP_SCALE", b, 0.9)
            ncall("SET_BLIP_AS_SHORT_RANGE", b, false)
            ncall("BEGIN_TEXT_COMMAND_SET_BLIP_NAME", "STRING")
            ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", name)
            ncall("END_TEXT_COMMAND_SET_BLIP_NAME", b)
            Polisi[key] = b
        end
        ncall("SET_BLIP_COORDS", b, x, y, z)
        ncall("SET_BLIP_COLOUR", b, colour)
        ncall("SET_BLIP_ALPHA", b, 255)
        return b
    end
    -- Blip area (lingkaran) untuk lokasi kecelakaan; dipakai ulang, tanpa REMOVE_BLIP
    local function ensureAreaBlip(key, x, y, z, radius, colour)
        if not N.ADD_BLIP_FOR_RADIUS then return nil end
        local b = Polisi[key]
        if b and N.DOES_BLIP_EXIST and not truthy(ncall("DOES_BLIP_EXIST", b)) then
            b = nil
            Polisi[key] = nil
        end
        if not b then
            b = ncall("ADD_BLIP_FOR_RADIUS", x, y, z, radius)
            if type(b) ~= "number" or b == 0 then return nil end
            Polisi[key] = b
        end
        ncall("SET_BLIP_COORDS", b, x, y, z)
        ncall("SET_BLIP_COLOUR", b, colour)
        ncall("SET_BLIP_ALPHA", b, 110)
        return b
    end
    local function hideBlip(key)
        local b = Polisi[key]
        if b then
            ncall("SET_BLIP_ROUTE", b, false)
            ncall("SET_BLIP_ALPHA", b, 0)
        end
    end
    ----------------------------------------------------------------
    -- UI: DAFTAR MENU, PROGRESS BAR
    ----------------------------------------------------------------
    local LUI = { cx = 0.868, w = 0.25, top = 0.03, headerH = 0.045, rowH = 0.036, footerH = 0.03 }
    local function drawTextRight(text, xRight, y, scale, r, g, b, a)
        ncall("SET_TEXT_FONT", 4)
        ncall("SET_TEXT_SCALE", 0.0, scale)
        ncall("SET_TEXT_COLOUR", r, g, b, a)
        ncall("SET_TEXT_OUTLINE")
        ncall("SET_TEXT_JUSTIFICATION", 2)
        ncall("SET_TEXT_WRAP", 0.0, xRight)
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", text)
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", xRight, y, 0)
    end
    local function drawList(title, rows, cursor, hint)
        if not N.DRAW_RECT then return end
        local left = LUI.cx - LUI.w / 2
        local padX = left + 0.008
        local y    = LUI.top
        drawRect(LUI.cx, y + LUI.headerH / 2, LUI.w, LUI.headerH, 0, 120, 255, 230)
        drawText(title, padX, y + LUI.headerH / 2 - 0.016, 0.42, 255, 255, 255, 255)
        y = y + LUI.headerH
        for i, row in ipairs(rows) do
            local cy  = y + LUI.rowH / 2
            local sel = (i == cursor)
            if sel then
                drawRect(LUI.cx, cy, LUI.w, LUI.rowH, 255, 255, 255, 235)
            else
                drawRect(LUI.cx, cy, LUI.w, LUI.rowH, 0, 0, 0, 170)
            end
            local tc = sel and 0 or 255
            if row.disabled then tc = sel and 90 or 150 end
            drawText(row.label, padX, cy - 0.013, 0.34, tc, tc, tc, 255)
            if row.right then
                if row.rightGood then
                    drawTextRight(row.right, left + LUI.w - 0.008, cy - 0.013, 0.30, 0, 170, 60, 255)
                else
                    drawTextRight(row.right, left + LUI.w - 0.008, cy - 0.013, 0.30, tc, tc, tc, 255)
                end
            end
            y = y + LUI.rowH
        end
        drawRect(LUI.cx, y + LUI.footerH / 2, LUI.w, LUI.footerH, 20, 20, 20, 220)
        drawText(hint or "Atas/Bawah  ENTER: pilih  Kiri: kembali  F6: tutup",
            padX, y + LUI.footerH / 2 - 0.012, 0.27, 200, 200, 200, 255)
    end
    local function drawProgress(label, frac)
        local cx, cy, w, h = 0.5, 0.90, 0.22, 0.018
        drawRect(cx, cy, w + 0.006, h + 0.008, 0, 0, 0, 190)
        drawRect(cx - w / 2 + (w * frac) / 2, cy, w * frac, h, 0, 120, 255, 230)
        drawText(label, cx - w / 2, cy - 0.045, 0.36, 255, 255, 255, 255)
    end
    local function gotoScreen(screen)
        P.ui.screen = screen
        P.ui.cursor = 1
    end
    ----------------------------------------------------------------
    -- PROGRESS TASK (periksa, olah TKP, dll.)
    ----------------------------------------------------------------
    local function startTask(label, ms, onDone, scenario, anim)
        if P.task then return end
        local pedEntity = ped()
        P.task = { label = label, startAt = now(), endAt = now() + ms, onDone = onDone, scenario = false }
        P.ui.open = false
        if scenario and pedEntity and not truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false)) then
            ncall("TASK_START_SCENARIO_IN_PLACE", pedEntity, scenario, 0, true)
            P.task.scenario = true
        end
        -- animasi (non-blocking): dict diminta sekarang, animasi diputar begitu dict siap (lihat updateTask)
        if anim and pedEntity and not truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false)) then
            P.task.anim = anim
            ncall("REQUEST_ANIM_DICT", anim[1])
        end
    end
    local function updateTask(pedEntity)
        local T = P.task
        ncall("DISABLE_CONTROL_ACTION", 0, CTRL_BACK, true)
        if T.anim and not T.animOn then
            if truthy(ncall("HAS_ANIM_DICT_LOADED", T.anim[1])) then
                ncall("TASK_PLAY_ANIM", pedEntity, T.anim[1], T.anim[2], 8.0, -8.0, -1, T.anim[3] or 1, 0.0, false, false, false)
                T.animOn = true
            else
                ncall("REQUEST_ANIM_DICT", T.anim[1])
            end
        end
        local t    = now()
        local span = math.max(1, T.endAt - T.startAt)
        local frac = math.min(1.0, (t - T.startAt) / span)
        drawProgress(T.label, frac)
        drawTextRight("Backspace: batal", 0.99, 0.955, 0.34, 255, 255, 255, 220)
        if truthy(ncall("IS_DISABLED_CONTROL_JUST_PRESSED", 0, CTRL_BACK)) then
            if T.scenario or T.animOn then ncall("CLEAR_PED_TASKS", pedEntity) end
            P.task = nil
            notify("~y~[Polantas] Dibatalkan")
            return
        end
        if t >= T.endAt then
            if T.scenario or T.animOn then ncall("CLEAR_PED_TASKS", pedEntity) end
            P.task = nil
            T.onDone()
        end
    end
    ----------------------------------------------------------------
    -- PROP (CONE) -- dibuat non-blocking lewat antrian
    ----------------------------------------------------------------
    local function queueProp(tag, x, y, z)
        P.propJobs[#P.propJobs + 1] = { tag = tag, x = x, y = y, z = z }
    end
    local function updatePropJobs()
        local job = P.propJobs[1]
        if not job then return end
        local hash = ncall("GET_HASH_KEY", "prop_roadcone02a")
        if type(hash) ~= "number" or hash == 0 then
            table.remove(P.propJobs, 1)
            return
        end
        -- pakai ulang cone yang disembunyikan (tanpa membuat objek baru)
        while #P.conePool > 0 do
            local obj = table.remove(P.conePool)
            if exists(obj) then
                ncall("FREEZE_ENTITY_POSITION", obj, false)
                ncall("SET_ENTITY_COORDS_NO_OFFSET", obj, job.x, job.y, job.z + 0.5, false, false, false)
                ncall("SET_ENTITY_VISIBLE", obj, true, false)
                ncall("SET_ENTITY_COLLISION", obj, true, true)
                ncall("PLACE_OBJECT_ON_GROUND_PROPERLY", obj)
                ncall("FREEZE_ENTITY_POSITION", obj, true)
                local list = P.props[job.tag]
                list[#list + 1] = obj
                table.remove(P.propJobs, 1)
                return
            end
        end
        if not job.reqAt then
            ncall("REQUEST_MODEL", hash)
            job.reqAt = now()
        end
        if not truthy(ncall("HAS_MODEL_LOADED", hash)) then
            if now() - job.reqAt > 4000 then table.remove(P.propJobs, 1) end
            return
        end
        local obj = ncall("CREATE_OBJECT", hash, job.x, job.y, job.z + 0.5, false, false, false)
        if type(obj) == "number" and obj ~= 0 then
            ncall("PLACE_OBJECT_ON_GROUND_PROPERLY", obj)
            ncall("FREEZE_ENTITY_POSITION", obj, true)
            local list = P.props[job.tag]
            list[#list + 1] = obj
        end
        table.remove(P.propJobs, 1)
    end
    local function clearProps(tag)
        for i = #P.propJobs, 1, -1 do
            if P.propJobs[i].tag == tag then table.remove(P.propJobs, i) end
        end
        for _, obj in ipairs(P.props[tag]) do
            if USE_DELETE_ENTITY then
                killEntity(obj)
            elseif exists(obj) then
                ncall("FREEZE_ENTITY_POSITION", obj, true)
                ncall("SET_ENTITY_VISIBLE", obj, false, false)
                ncall("SET_ENTITY_COLLISION", obj, false, false)
                ncall("SET_ENTITY_COORDS_NO_OFFSET", obj, 0.0, 0.0, -100.0, false, false, false)
                P.conePool[#P.conePool + 1] = obj
            end
        end
        P.props[tag] = {}
    end
    ----------------------------------------------------------------
    -- KENDARAAN YANG DITAHAN (TILANG & RAZIA)
    ----------------------------------------------------------------
    local function isTrafficClass(cls)
        return type(cls) == "number" and (cls <= 12 or cls == 17 or cls == 20)
    end
    local function vehKind(veh)
        local cls = ncall("GET_VEHICLE_CLASS", veh)
        if cls == 8 then return "Motor", true end
        return "Mobil", false
    end
    local function driverOf(veh)
        local d = ncall("GET_PED_IN_VEHICLE_SEAT", veh, -1)
        if type(d) == "number" and d ~= 0 and exists(d) then return d end
        return nil
    end
    local function newRec(veh, drv, fromRazia)
        local kind, bike = vehKind(veh)
        local sp = ncall("GET_ENTITY_SPEED", veh)
        local plate = ncall("GET_VEHICLE_NUMBER_PLATE_TEXT", veh)
        return {
            veh = veh, drv = drv, at = now(), brakeAt = 0,
            kind = kind, bike = bike,
            speed = ((type(sp) == "number") and sp or 0.0) * 3.6,
            plate = (type(plate) == "string" and plate ~= "") and plate or "-",
            checked = false, picked = {}, findings = {},
            razia = fromRazia and true or false,
            released = false,
        }
    end
    local function recLabel(rec)
        return rec.kind .. " " .. rec.plate
    end
    local function holdApply(rec)
        ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", rec.drv, true)
        ncall("TASK_VEHICLE_TEMP_ACTION", rec.drv, rec.veh, 27, 10000)
        ncall("BRING_VEHICLE_TO_HALT", rec.veh, 5.0, 10, false)
        ncall("SET_VEHICLE_BRAKE_LIGHTS", rec.veh, true)
        rec.brakeAt = now()
    end
    local function releaseRec(rec)
        if rec.released then return end
        rec.released = true
        if exists(rec.veh) then
            ncall("FREEZE_ENTITY_POSITION", rec.veh, false)
            ncall("SET_VEHICLE_ENGINE_ON", rec.veh, true, true, false)
            ncall("SET_VEHICLE_BRAKE_LIGHTS", rec.veh, false)
            ncall("SET_VEHICLE_HANDBRAKE", rec.veh, false)
        end
        if rec.drv and exists(rec.drv) then
            ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", rec.drv, false)
            ncall("CLEAR_PED_TASKS", rec.drv)
            if exists(rec.veh) then
                ncall("TASK_VEHICLE_DRIVE_WANDER", rec.drv, rec.veh, 12.0, 786603)
            end
            ncall("SET_PED_KEEP_TASK", rec.drv, true)
        end
    end
    local function updateHolds()
        local t = now()
        if t < P.holdCheckAt then return end
        P.holdCheckAt = t + 400
        for i = #P.holds, 1, -1 do
            local rec  = P.holds[i]
            local drop = rec.released
            if not drop then
                if not exists(rec.veh) or not exists(rec.drv)
                    or truthy(ncall("IS_PED_DEAD_OR_DYING", rec.drv, true)) then
                    drop = true
                elseif t - rec.at > 120000 and rec ~= P.hold then
                    releaseRec(rec)
                    drop = true
                else
                    if t - rec.brakeAt > 8000 then holdApply(rec) end
                    local sp = ncall("GET_ENTITY_SPEED", rec.veh)
                    if type(sp) == "number" and sp < 0.5 then
                        -- sudah diam: kunci supaya NPC tidak jalan lagi selama ditilang
                        ncall("SET_VEHICLE_HANDBRAKE", rec.veh, true)
                        ncall("SET_VEHICLE_ENGINE_ON", rec.veh, false, true, true)
                        ncall("SET_VEHICLE_BRAKE_LIGHTS", rec.veh, true)
                    elseif type(sp) == "number" and t - rec.at < 8000 then
                        -- AI kadang tidak mau berhenti: rem paksa bertahap sampai benar-benar diam
                        ncall("SET_VEHICLE_FORWARD_SPEED", rec.veh, math.max(0.0, sp - 3.0))
                    elseif type(sp) == "number" then
                        -- masih bandel setelah waktu rem paksa habis: bekukan posisi (dilepas saat kendaraan dilepas)
                        ncall("FREEZE_ENTITY_POSITION", rec.veh, true)
                    end
                end
            end
            if drop then
                if rec == P.hold then
                    P.hold = nil
                    if P.ui.screen == "stop" or P.ui.screen == "pelanggaran" then gotoScreen("main") end
                end
                table.remove(P.holds, i)
            end
        end
    end
    local function findFrontVehicle(pedEntity)
        local px, py, pz = getCoords(pedEntity)
        if not px then return nil end
        local h   = ncall("GET_ENTITY_HEADING", pedEntity) or 0.0
        local own = ncall("GET_VEHICLE_PED_IS_IN", pedEntity, false)
        local fx, fy = offsetXY(px, py, h, 0.0, 14.0)
        local tries = {
            { fx, fy, pz, FRONT_SEARCH_R },
            { px, py, pz, FRONT_SEARCH_R + 6.0 },
        }
        for _, t in ipairs(tries) do
            local veh = ncall("GET_CLOSEST_VEHICLE", t[1], t[2], t[3], t[4], 0, 70)
            if type(veh) == "number" and veh ~= 0 and veh ~= own
                and isTrafficClass(ncall("GET_VEHICLE_CLASS", veh)) then
                local drv = driverOf(veh)
                if drv and drv ~= pedEntity and not truthy(ncall("IS_PED_DEAD_OR_DYING", drv, true)) then
                    return veh, drv
                end
            end
        end
        return nil
    end
    local function actStopVehicle(veh, drv)
        local rec
        for _, r in ipairs(P.holds) do
            if r.veh == veh and not r.released then rec = r end
        end
        if not rec then
            if #P.holds >= MAX_HOLDS then
                notify("~y~[Polantas] Terlalu banyak kendaraan ditahan. Lepas dulu sebagian.")
                return
            end
            rec = newRec(veh, drv, false)
            holdApply(rec)
            ncall("SET_VEHICLE_INDICATOR_LIGHTS", veh, 1, true)   -- sein kiri: menepi
            ncall("SET_VEHICLE_BRAKE_LIGHTS", veh, true)
            P.holds[#P.holds + 1] = rec
            notify("~y~[Polantas] Kendaraan diberhentikan: " .. recLabel(rec) .. ". Dekati pengemudi.")
        end
        P.hold = rec
        P.ui.open = true
        P.ui.hideTilang = false
        P.ui.lakaDirect = false
        gotoScreen("stop")
    end
    local function actStopFront(pedEntity)
        local veh, drv = findFrontVehicle(pedEntity)
        if not veh then
            notify("~r~[Polantas] Tidak ada kendaraan di depanmu. Hadapkan diri ke arah lalu lintas.")
            return
        end
        actStopVehicle(veh, drv)
    end
    -- Kendaraan tepat di samping pemain (jalan kaki) -> dipakai buat petunjuk [>] TILANG
    local function findNearbyVehicle(pedEntity)
        if truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false)) then return nil end
        local px, py, pz = getCoords(pedEntity)
        if not px then return nil end
        local veh = ncall("GET_CLOSEST_VEHICLE", px, py, pz, 5.0, 0, 70)
        if type(veh) ~= "number" or veh == 0 then return nil end
        if not isTrafficClass(ncall("GET_VEHICLE_CLASS", veh)) then return nil end
        local drv = driverOf(veh)
        if not drv or drv == pedEntity or truthy(ncall("IS_PED_DEAD_OR_DYING", drv, true)) then return nil end
        return veh, drv
    end
    -- Pemeriksaan surat & kelengkapan: sebagian nyata (helm, kecepatan), sebagian acak
    local function inspectRec(rec)
        if rec.checked then return end
        rec.checked = true
        P.stats.diperiksa = P.stats.diperiksa + 1
        local found = {}
        local function add(key)
            found[#found + 1] = key
            rec.picked[key] = true
        end
        if rec.speed > SPEED_LIMIT_KMH then add("speed") end
        if rec.bike then
            if not truthy(ncall("IS_PED_WEARING_HELMET", rec.drv)) then add("helm") end
            if math.random() < 0.08 then add("knalpot") end
        else
            if math.random() < 0.12 then add("sabuk") end
        end
        -- Hasil SIM & STNK: acak, dan selalu diumumkan (ada / tidak ada)
        local r = math.random()
        local simMsg
        if r < CHANCE_NO_SIM then
            add("sim0")
            simMsg = "~r~[SIM] Pengemudi TIDAK punya SIM."
        elseif r < CHANCE_NO_SIM + 0.20 then
            add("sim")
            simMsg = "~r~[SIM] Pengemudi punya SIM tapi TIDAK dibawa."
        else
            simMsg = "~g~[SIM] Pengemudi PUNYA SIM dan bisa menunjukkannya."
        end
        local stnkMsg
        if math.random() < 0.30 then
            add("stnk")
            stnkMsg = "~r~[STNK] STNK TIDAK ada / tidak bisa ditunjukkan."
        else
            stnkMsg = "~g~[STNK] STNK ADA dan masih berlaku."
        end
        if math.random() < 0.06 then add("tnkb") end   -- plat nomor tidak sesuai STNK
        rec.findings = found
        notify(simMsg)
        notify(stnkMsg)
        -- Temuan lain (helm, sabuk, knalpot, kecepatan)
        local others = {}
        for _, v in ipairs(PELANGGARAN) do
            if rec.picked[v.key] and v.key ~= "sim0" and v.key ~= "sim" and v.key ~= "stnk" then
                others[#others + 1] = v.label
            end
        end
        if #others > 0 then
            notify("~y~[Periksa] Temuan lain: " .. table.concat(others, ", "))
        elseif #found == 0 then
            notify("~g~[Periksa] Kelengkapan kendaraan juga lengkap.")
        end
    end
    ----------------------------------------------------------------
    -- JISUNG PATCH: NPC LEBIH HIDUP -- pengemudi bisa ngeyel / kabur, kejar-kejaran,
    -- dan unit bantuan (backup) yang datang pakai sirene. Dipakai Polantas, PDH, dan PDL.
    -- (disimpan di P.live, BUKAN local: batas Lua 200 variabel local level atas)
    ----------------------------------------------------------------
    P.live = {
        cfg = {
            kabur = 0.15, ngeyel = 0.25,     -- peluang sifat pengemudi; sisanya koperatif
            bikeBonus = 0.10,                -- pengendara motor lebih sering kabur
            speedBonus = 0.08,               -- ngebut jauh di atas batas -> lebih sering kabur
            fleeNearDist = 11.0,             -- pemain (jalan kaki) sedekat ini -> pengemudi gugup
            fleeDelayMin = 1200, fleeDelayMax = 3500,
            patienceMin = 30000, patienceMax = 50000,   -- ngeyel kelamaan -> bisa kabur
            ngeyelFleeChance = 0.45,
            chaseSpeed = 38.0, chaseStyle = 786468,
            catchDist = 12.0, catchHoldMs = 3500,       -- dipepet sedekat ini selama ini -> menyerah
            loseDist = 260.0, chaseMaxMs = 150000,      -- terlalu jauh / terlalu lama -> lolos
            blipMs = 400,
            sceneBackup = true,                         -- false = tanpa unit bantuan di keributan/tawuran
            backupCooldownMs = 45000, backupMax = 2,
            backupBehind = 70.0,                        -- jarak muncul di belakang
            backupStayMs = 40000, backupLeaveMs = 45000, backupModelTimeout = 6000,
            backupModels = { "police2", "police", "police3", "sheriff" },
            backupCop = "s_m_y_cop_01",
        },
        lines = {
            "Pak, saya buru-buru, masa begini aja ditilang?",
            "Tadi banyak yang lewat juga, kok saya yang disetop?",
            "Bisa ditegur aja nggak, Pak? Saya lagi ada urusan penting.",
            "Surat-suratnya ketinggalan di rumah, Pak, sumpah.",
            "Rambunya kurang jelas, Pak, bukan salah saya.",
        },
        chase = nil, backups = {}, nextScan = 0, lastBackupAt = -1000000,
    }
    function P.live.assign(rec)
        local c = P.live.cfg
        local pk = c.kabur
        if rec.bike then pk = pk + c.bikeBonus end
        if (rec.speed or 0) > SPEED_LIMIT_KMH * 1.5 then pk = pk + c.speedBonus end
        local r = math.random()
        if r < pk then rec.temper = "kabur"
        elseif r < pk + c.ngeyel then rec.temper = "ngeyel"
        else rec.temper = "koperatif" end
        rec.fleeDelay = math.random(c.fleeDelayMin, c.fleeDelayMax)
        rec.patience  = math.random(c.patienceMin, c.patienceMax)
        rec.protestAt = now() + 6000 + math.random(0, 4000)
    end
    function P.live.startFlee(rec, pedEntity)
        local L, c = P.live, P.live.cfg
        if L.chase or rec.fled then return end
        if not (exists(rec.veh) and exists(rec.drv)) then return end
        rec.fled, rec.released = true, true
        ncall("FREEZE_ENTITY_POSITION", rec.veh, false)
        ncall("SET_VEHICLE_HANDBRAKE", rec.veh, false)
        ncall("SET_VEHICLE_ENGINE_ON", rec.veh, true, true, false)
        ncall("SET_VEHICLE_BRAKE_LIGHTS", rec.veh, false)
        ncall("SET_VEHICLE_INDICATOR_LIGHTS", rec.veh, 1, false)
        ncall("CLEAR_PED_TASKS", rec.drv)
        ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", rec.drv, true)
        ncall("SET_DRIVER_ABILITY", rec.drv, 0.9)
        ncall("SET_DRIVER_AGGRESSIVENESS", rec.drv, 1.0)
        ncall("TASK_VEHICLE_MISSION_PED_TARGET", rec.drv, rec.veh, pedEntity, 8,
            c.chaseSpeed, c.chaseStyle, -1.0, 0.0, false)   -- mode 8 = kabur dari pemain
        ncall("SET_PED_KEEP_TASK", rec.drv, true)
        local x, y, z = getCoords(rec.veh)
        L.chase = { rec = rec, veh = rec.veh, drv = rec.drv, startAt = now(), blipAt = 0 }
        P.stats.kabur = (P.stats.kabur or 0) + 1
        notify("~r~[Polantas] " .. recLabel(rec) .. " TANCAP GAS KABUR! Kejar atau tunggu unit bantuan.")
        L.requestBackup("kejar", x, y, z, pedEntity)
    end
    function P.live.endChase(caught)
        local L = P.live
        local C = L.chase
        if not C then return end
        L.chase = nil
        hideBlip("chaseBlip")
        if caught then return end
        -- lolos / hilang: pengemudi tenang lagi & jalan biasa
        if exists(C.drv) and exists(C.veh) then
            ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", C.drv, false)
            ncall("CLEAR_PED_TASKS", C.drv)
            ncall("TASK_VEHICLE_DRIVE_WANDER", C.drv, C.veh, 14.0, 786603)
            ncall("SET_PED_KEEP_TASK", C.drv, true)
        end
    end
    function P.live.catch()
        local L = P.live
        local C = L.chase
        if not C then return end
        local rec = C.rec
        L.endChase(true)
        if not (exists(rec.veh) and exists(rec.drv)) then return end
        rec.released, rec.at, rec.brakeAt, rec.checked = false, now(), 0, false
        rec.temper = "koperatif"
        rec.picked = rec.picked or {}
        rec.picked.kabur = true
        ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", rec.drv, true)
        holdApply(rec)
        local have = false
        for _, r in ipairs(P.holds) do if r == rec then have = true end end
        if not have then P.holds[#P.holds + 1] = rec end
        P.stats.tertangkap = (P.stats.tertangkap or 0) + 1
        notify("~g~[Kejar] Pelaku berhasil dihentikan! Dekati pengemudi, tekan [>] buat menilang (pasal kabur sudah dicentang).")
    end
    function P.live.chaseStep(t, pedEntity)
        local L, c = P.live, P.live.cfg
        local C = L.chase
        if not C then return end
        if not exists(C.veh) or not exists(C.drv) or truthy(ncall("IS_PED_DEAD_OR_DYING", C.drv, true)) then
            L.endChase(false)
            notify("~y~[Kejar] Pelaku hilang dari pantauan.")
            return
        end
        local cx, cy, cz = getCoords(C.veh)
        local px, py, pz = getCoords(pedEntity)
        if not (cx and px) then return end
        if t >= C.blipAt then
            C.blipAt = t + c.blipMs
            ensureBlip("chaseBlip", cx, cy, cz, 225, 1, "Pelaku kabur")
        end
        local d = dist3(px, py, pz, cx, cy, cz)
        if d > c.loseDist or t - C.startAt > c.chaseMaxMs then
            L.endChase(false)
            notify("~r~[Kejar] Pelaku LOLOS. Catat platnya dan laporkan ke dispatch.")
            L.dismissBackups()
            return
        end
        -- siapa yang memepet? pemain (di kendaraan) atau unit bantuan
        local need, close = nil, false
        if d <= c.catchDist and truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false)) then
            need, close = c.catchHoldMs, true
        else
            for _, b in ipairs(L.backups) do
                if b.phase == "go" and exists(b.veh) then
                    local bx, by, bz = getCoords(b.veh)
                    if bx and dist3(bx, by, bz, cx, cy, cz) <= c.catchDist then
                        need, close = c.catchHoldMs * 1.6, true
                    end
                end
            end
        end
        -- mogok / terjebak lama dan ada yang di dekatnya -> dianggap tertangkap
        local sp = tonumber(ncall("GET_ENTITY_SPEED", C.veh)) or 0.0
        if sp < 2.0 and t - C.startAt > 8000 and d <= 60.0 then
            C.stuckSince = C.stuckSince or t
            if t - C.stuckSince >= 4500 then L.catch() return end
        else
            C.stuckSince = nil
        end
        if close then
            C.closeSince = C.closeSince or t
            if t - C.closeSince >= need then L.catch() end
        else
            C.closeSince = nil
        end
    end
    -- Unit bantuan: dibuat bertahap (model -> mobil -> sopir -> atur -> jalan), tanpa blocking
    function P.live.requestBackup(mode, x, y, z, pedEntity)
        local L, c = P.live, P.live.cfg
        if mode == "scene" and not c.sceneBackup then return false end
        local t = now()
        if t - L.lastBackupAt < c.backupCooldownMs or #L.backups >= c.backupMax then return false end
        local px, py, pz = getCoords(pedEntity)
        if not px then return false end
        local hV
        for _, name in ipairs(c.backupModels) do
            local h = ncall("GET_HASH_KEY", name)
            if type(h) == "number" and h ~= 0 and truthy(ncall("IS_MODEL_IN_CDIMAGE", h)) then hV = h break end
        end
        local hD = ncall("GET_HASH_KEY", c.backupCop)
        if not hV or type(hD) ~= "number" or hD == 0 then return false end
        -- muncul di belakang kendaraan pelaku (searah jalan) / di belakang pemain
        local ax, ay, az, ah = px, py, pz, ncall("GET_ENTITY_HEADING", pedEntity) or 0.0
        if mode == "kejar" and L.chase and exists(L.chase.veh) then
            local vx, vy, vz = getCoords(L.chase.veh)
            if vx then ax, ay, az = vx, vy, vz end
            ah = ncall("GET_ENTITY_HEADING", L.chase.veh) or ah
        end
        local sx, sy = offsetXY(ax, ay, ah, 0.0, -c.backupBehind)
        L.lastBackupAt = t
        L.backups[#L.backups + 1] = {
            mode = mode, phase = "load", at = t, phaseAt = t,
            sx = sx, sy = sy, sz = az, sh = ah,
            tx = x or px, ty = y or py, tz = z or pz, hV = hV, hD = hD,
        }
        notify("~b~[Radio] 10-" .. (mode == "kejar" and "80" or "15") .. ": minta bantuan unit terdekat, ETA singkat.")
        return true
    end
    function P.live.dropBackup(b)
        if b.drv and exists(b.drv) then killEntity(b.drv) end
        if b.veh and exists(b.veh) then killEntity(b.veh) end
        b.phase = "gone"
    end
    function P.live.dismissBackups()
        for _, b in ipairs(P.live.backups) do
            if b.phase == "go" then b.phase, b.stayUntil = "stay", now() + 8000 end
        end
    end
    function P.live.backupStep(b, t, pedEntity)
        local L, c = P.live, P.live.cfg
        if b.phase == "load" then
            ncall("REQUEST_MODEL", b.hV)
            ncall("REQUEST_MODEL", b.hD)
            if not (truthy(ncall("HAS_MODEL_LOADED", b.hV)) and truthy(ncall("HAS_MODEL_LOADED", b.hD))) then
                if t - b.phaseAt > c.backupModelTimeout then b.phase = "gone" end
                return
            end
            local v = ncall("CREATE_VEHICLE", b.hV, b.sx, b.sy, b.sz + 1.0, b.sh, false, false, false)
            if type(v) ~= "number" or v == 0 then b.phase = "gone" return end
            b.veh, b.phase = v, "driver"
        elseif b.phase == "driver" then
            if not exists(b.veh) then b.phase = "gone" return end
            ncall("SET_VEHICLE_ON_GROUND_PROPERLY", b.veh)
            ncall("SET_ENTITY_AS_MISSION_ENTITY", b.veh, true, true)
            local d = ncall("CREATE_PED_INSIDE_VEHICLE", b.veh, 6, b.hD, -1, false, false)
            if type(d) ~= "number" or d == 0 then L.dropBackup(b) return end
            b.drv, b.phase = d, "cfg"
        elseif b.phase == "cfg" then
            if not (exists(b.veh) and exists(b.drv)) then L.dropBackup(b) return end
            ncall("SET_ENTITY_AS_MISSION_ENTITY", b.drv, true, true)
            ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", b.drv, true)
            ncall("SET_DRIVER_ABILITY", b.drv, 1.0)
            ncall("SET_DRIVER_AGGRESSIVENESS", b.drv, 1.0)
            ncall("SET_VEHICLE_ENGINE_ON", b.veh, true, true, false)
            ncall("SET_VEHICLE_SIREN", b.veh, true)
            ncall("SET_MODEL_AS_NO_LONGER_NEEDED", b.hV)
            ncall("SET_MODEL_AS_NO_LONGER_NEEDED", b.hD)
            b.phase, b.goAt, b.taskAt = "go", t, 0
            notify("~b~[Radio] Unit bantuan sudah berangkat.")
        elseif b.phase == "go" then
            if not (exists(b.veh) and exists(b.drv)) then L.dropBackup(b) return end
            if b.mode == "kejar" then
                local C = L.chase
                if C and exists(C.drv) then
                    if t >= b.taskAt then
                        b.taskAt = t + 4000
                        ncall("TASK_VEHICLE_MISSION_PED_TARGET", b.drv, b.veh, C.drv, 6,
                            45.0, c.chaseStyle, 0.0, 0.0, false)   -- mode 6 = kejar / pepet
                    end
                else
                    b.phase, b.stayUntil = "stay", t + c.backupStayMs
                    ncall("BRING_VEHICLE_TO_HALT", b.veh, 6.0, 10, false)
                end
            else
                if t >= b.taskAt then
                    b.taskAt = t + 5000
                    ncall("TASK_VEHICLE_DRIVE_TO_COORD_LONGRANGE", b.drv, b.veh, b.tx, b.ty, b.tz,
                        24.0, 786603, 14.0)
                end
                local vx, vy, vz = getCoords(b.veh)
                if vx and dist3(vx, vy, vz, b.tx, b.ty, b.tz) <= 22.0 then
                    b.phase, b.stayUntil = "stay", t + c.backupStayMs
                    ncall("BRING_VEHICLE_TO_HALT", b.veh, 6.0, 10, false)
                    notify("~b~[Radio] Unit bantuan tiba di lokasi.")
                end
            end
        elseif b.phase == "stay" then
            if not (exists(b.veh) and exists(b.drv)) then L.dropBackup(b) return end
            if t >= (b.stayUntil or 0) then
                ncall("SET_VEHICLE_SIREN", b.veh, false)
                ncall("CLEAR_PED_TASKS", b.drv)
                ncall("TASK_VEHICLE_DRIVE_WANDER", b.drv, b.veh, 14.0, 786603)
                ncall("SET_PED_KEEP_TASK", b.drv, true)
                b.phase, b.leaveAt = "leave", t
            end
        elseif b.phase == "leave" then
            local vx, vy, vz = getCoords(b.veh)
            local px, py, pz = getCoords(pedEntity)
            if not exists(b.veh) or (vx and px and dist3(vx, vy, vz, px, py, pz) > 160.0)
                or t - (b.leaveAt or t) > c.backupLeaveMs then
                L.dropBackup(b)
            end
        end
    end
    function P.live.scanHolds(t, pedEntity)
        local L, c = P.live, P.live.cfg
        local onFoot = not truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false))
        local px, py, pz = getCoords(pedEntity)
        for _, rec in ipairs(P.holds) do
            if not rec.temper then L.assign(rec) end
            if not rec.released and not rec.fled and exists(rec.veh) and exists(rec.drv) then
                local vx, vy, vz = getCoords(rec.veh)
                local near = px and vx and onFoot and dist3(px, py, pz, vx, vy, vz) <= c.fleeNearDist
                if rec.temper == "kabur" then
                    if near then
                        rec.nearSince = rec.nearSince or t
                        if t - rec.nearSince >= rec.fleeDelay then L.startFlee(rec, pedEntity) end
                    else
                        rec.nearSince = nil
                    end
                elseif rec.temper == "ngeyel" and not P.task then
                    if t >= (rec.protestAt or 0) and (rec.protests or 0) < 3 then
                        rec.protests = (rec.protests or 0) + 1
                        rec.protestAt = t + 9000 + math.random(0, 6000)
                        if near or P.hold == rec then
                            notify("~o~[" .. recLabel(rec) .. "] \"" .. L.lines[math.random(#L.lines)] .. "\"")
                        end
                    end
                    if t - rec.at >= rec.patience and not rec.patienceDone then
                        rec.patienceDone = true
                        if math.random() < c.ngeyelFleeChance then
                            L.startFlee(rec, pedEntity)
                        else
                            notify("~y~[" .. recLabel(rec) .. "] Pengemudi mulai emosi, selesaikan cepat.")
                        end
                    end
                end
            end
        end
    end
    function P.live.tick(pedEntity, polantas)
        local L = P.live
        local t = now()
        if L.chase then L.chaseStep(t, pedEntity) end
        for i = #L.backups, 1, -1 do
            local b = L.backups[i]
            if b.phase == "gone" then
                table.remove(L.backups, i)
            else
                L.backupStep(b, t, pedEntity)
            end
        end
        if polantas and t >= L.nextScan then
            L.nextScan = t + 300
            L.scanHolds(t, pedEntity)
        end
    end
    function P.live.reset()
        local L = P.live
        if L.chase then L.endChase(false) end
        for _, b in ipairs(L.backups) do
            if b.phase ~= "gone" then L.dropBackup(b) end
        end
        L.backups = {}
        hideBlip("chaseBlip")
    end
    ----------------------------------------------------------------
    -- MOBIL SITAAN (SLIP MERAH): pengemudi turun & pergi, mobil ditinggal,
    -- tekan PANAH KANAN di dekat mobil buat memanggil derek.
    ----------------------------------------------------------------
    -- Hilangkan mobil sitaan langsung (cadangan kalau derek gagal dibuat)
    local function towSeized(sz)
        if exists(sz.veh) then
            ncall("FREEZE_ENTITY_POSITION", sz.veh, false)
            killEntity(sz.veh)
        end
    end
    local function cleanupTow(sz)
        P.trace("derek: cleanup")
        -- urutan: sopir dulu, lalu mobil derek, lalu mobil yang diangkut (detach ditangani P.quiesce)
        if sz.tdrv and exists(sz.tdrv) then killEntity(sz.tdrv) end
        if sz.truck and exists(sz.truck) then killEntity(sz.truck) end
        if exists(sz.veh) then killEntity(sz.veh) end
    end
    local function seizeRec(rec)
        if rec.released then return end
        rec.released = true   -- keluar dari daftar tahanan; mobil TIDAK dijalankan lagi
        local veh, drv = rec.veh, rec.drv
        if exists(veh) then
            ncall("SET_VEHICLE_HANDBRAKE", veh, true)
            ncall("SET_VEHICLE_ENGINE_ON", veh, false, true, true)
            ncall("SET_VEHICLE_BRAKE_LIGHTS", veh, false)
            ncall("SET_VEHICLE_INDICATOR_LIGHTS", veh, 0, true)   -- hazard
            ncall("SET_VEHICLE_INDICATOR_LIGHTS", veh, 1, true)
        end
        if drv and exists(drv) and exists(veh) then
            ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", drv, false)
            ncall("CLEAR_PED_TASKS", drv)
            ncall("TASK_LEAVE_VEHICLE", drv, veh, 0)
        end
        -- kalau terlalu banyak mobil sitaan, yang tertua diderek otomatis
        if #P.seized >= MAX_SEIZED then
            towSeized(table.remove(P.seized, 1))
        end
        P.seized[#P.seized + 1] = { veh = veh, drv = drv, at = now(), fled = false, forced = false, phase = nil }
    end
    local function startTow(sz)
        if sz.phase then return end
        sz.phase   = "load"
        sz.phaseAt = now()
        sz.hT = ncall("GET_HASH_KEY", "flatbed")
        sz.hD = ncall("GET_HASH_KEY", "s_m_y_construct_01")
    end
    local function towNotify(sz, msg)
        if not sz.quiet then notify(msg) end
    end
    local function towFallback(sz, reason)
        if reason then notify("~y~[Derek] " .. reason) end
        cleanupTow(sz)
        sz.done = true
        towNotify(sz, "~g~[Derek] " .. (sz.what or "Mobil sitaan") .. " sudah diangkut.")
    end
    -- Kendaraan darurat (ambulans / derek): sirene + klakson, tidak berhenti di lampu merah,
    -- dan kalau macet tugas nyetir diulang supaya cepat jalan lagi. Dipanggil tiap tick fase "approach".
    function P.emergencyKeepMoving(drv, veh, rec, t, redrive)
        if not (drv and veh) then return end
        local spd = ncall("GET_ENTITY_SPEED", veh) or 0.0
        if type(spd) ~= "number" then spd = 0.0 end
        if spd < P.cfg.emgStuckSpeed then
            rec.stuckAt = rec.stuckAt or t
            if t - rec.stuckAt >= P.cfg.emgStuckMs then
                ncall("START_VEHICLE_HORN", veh, 1500, ncall("GET_HASH_KEY", "HELDDOWN"), false)
                ncall("SET_VEHICLE_ENGINE_ON", veh, true, true, false)
                redrive()
                rec.stuckAt = nil
            end
        else
            rec.stuckAt = nil
        end
    end
    local function driveTruckToCar(sz)
        local cx, cy, cz = getCoords(sz.veh)
        if not cx then return end
        ncall("TASK_VEHICLE_DRIVE_TO_COORD_LONGRANGE", sz.tdrv, sz.truck, cx, cy, cz, P.cfg.towSpeed, TOW_DRIVE_MODE, 6.0)
        sz.taskAt = now()
    end
    -- Satu langkah proses derek (non-blocking): load model -> spawn -> datang -> angkut -> pergi
    local function towStep(sz, t)
        local ph = sz.phase
        if ph == "load" then
            -- jeda antar derek (kalau memanggil lebih dari satu) supaya tidak spawn bersamaan
            if sz.startAt and t < sz.startAt then
                sz.phaseAt = t
                return
            end
            -- Spawn dibagi beberapa frame: (1) mobil, (2) sopir, (3) pengaturan, (4) mulai jalan.
            if not sz.sub then
                if type(sz.hT) ~= "number" or sz.hT == 0 or type(sz.hD) ~= "number" or sz.hD == 0 then
                    towFallback(sz, "Model derek tidak ditemukan.")
                    return
                end
                ncall("REQUEST_MODEL", sz.hT)
                ncall("REQUEST_MODEL", sz.hD)
                if not (truthy(ncall("HAS_MODEL_LOADED", sz.hT)) and truthy(ncall("HAS_MODEL_LOADED", sz.hD))) then
                    if t - sz.phaseAt > 6000 then
                        towFallback(sz, "Model derek gagal dimuat.")
                    end
                    return
                end
                -- Derek muncul di belakang mobil sitaan, searah jalan (TANPA native road node,
                -- karena native itu memakai pointer dan rawan crash di Velora).
                local cx, cy, cz = getCoords(sz.veh)
                if not cx then towFallback(sz) return end
                local ch = ncall("GET_ENTITY_HEADING", sz.veh) or 0.0
                local nx, ny = offsetXY(cx, cy, ch, 0.0, -(45.0 + (sz.spawnExtra or 0.0)))
                P.trace("derek: buat mobil")
                local truck = ncall("CREATE_VEHICLE", sz.hT, nx, ny, cz + 1.0, ch, false, false, false)
                if type(truck) ~= "number" or truck == 0 then towFallback(sz, "Gagal membuat mobil derek.") return end
                sz.truck = truck
                sz.sub = 1
                return
            end
            if not exists(sz.truck) then towFallback(sz, "Mobil derek hilang.") return end
            if sz.sub == 1 then
                P.trace("derek: buat sopir")
                ncall("SET_VEHICLE_ON_GROUND_PROPERLY", sz.truck)
                ncall("SET_ENTITY_AS_MISSION_ENTITY", sz.truck, true, true)
                local drv = ncall("CREATE_PED_INSIDE_VEHICLE", sz.truck, 4, sz.hD, -1, false, false)
                if type(drv) ~= "number" or drv == 0 then towFallback(sz, "Gagal membuat sopir derek.") return end
                sz.tdrv = drv
                sz.sub = 2
                return
            end
            if not exists(sz.tdrv) then towFallback(sz, "Sopir derek hilang.") return end
            if sz.sub == 2 then
                P.trace("derek: atur sopir & mobil")
                ncall("SET_ENTITY_AS_MISSION_ENTITY", sz.tdrv, true, true)
                ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", sz.tdrv, true)
                ncall("SET_DRIVER_ABILITY", sz.tdrv, 1.0)
                ncall("SET_DRIVER_AGGRESSIVENESS", sz.tdrv, 1.0)
                ncall("SET_VEHICLE_ENGINE_ON", sz.truck, true, true, false)
                ncall("SET_VEHICLE_INDICATOR_LIGHTS", sz.truck, 0, true)   -- hazard
                ncall("SET_VEHICLE_INDICATOR_LIGHTS", sz.truck, 1, true)
                ncall("SET_VEHICLE_SIREN", sz.truck, true)                 -- lampu rotator, lalu lintas memberi jalan
                ncall("SET_MODEL_AS_NO_LONGER_NEEDED", sz.hT)
                ncall("SET_MODEL_AS_NO_LONGER_NEEDED", sz.hD)
                sz.sub = 3
                return
            end
            P.trace("derek: mulai jalan")
            driveTruckToCar(sz)
            sz.phase, sz.phaseAt = "approach", t
            towNotify(sz, "~b~[Derek] Mobil derek sedang menuju lokasi.")
            return
        end
        -- setelah spawn: pastikan entitas masih ada
        if not (exists(sz.truck) and exists(sz.tdrv)) then
            towFallback(sz, "Mobil derek hilang.")
            return
        end
        if ph == "approach" then
            if t - (sz.taskAt or 0) > P.cfg.emgRetaskMs then driveTruckToCar(sz) end   -- AI kadang berhenti, kasih tugas lagi
            P.emergencyKeepMoving(sz.tdrv, sz.truck, sz, t, function() driveTruckToCar(sz) end)
            local d = distToEntity(sz.truck, sz.veh)
            if d <= 12.0 or t - sz.phaseAt > 60000 then
                ncall("TASK_VEHICLE_TEMP_ACTION", sz.tdrv, sz.truck, 27, 6000)
                ncall("SET_VEHICLE_HANDBRAKE", sz.truck, true)
                sz.phase, sz.phaseAt = "loading", t
                towNotify(sz, "~b~[Derek] Derek tiba, menaikkan mobil...")
            end
            return
        end
        if ph == "loading" then
            if t - sz.phaseAt < 3000 then return end
            ncall("FREEZE_ENTITY_POSITION", sz.veh, false)
            ncall("SET_VEHICLE_ENGINE_ON", sz.veh, false, true, true)
            ncall("SET_VEHICLE_INDICATOR_LIGHTS", sz.veh, 0, false)
            ncall("SET_VEHICLE_INDICATOR_LIGHTS", sz.veh, 1, false)
            -- penghuni dikeluarkan dulu (kendaraan berpenumpang jangan di-attach ke derek)
            local occ = driverOf(sz.veh)
            if occ then ncall("CLEAR_PED_TASKS_IMMEDIATELY", occ) end
            local bone = ncall("GET_ENTITY_BONE_INDEX_BY_NAME", sz.truck, "bodyshell")
            if type(bone) ~= "number" or bone < 0 then bone = 0 end
            -- naikkan mobil ke bak derek (flatbed)
            ncall("ATTACH_ENTITY_TO_ENTITY", sz.veh, sz.truck, bone, 0.0, -2.0, 1.0, 0.0, 0.0, 0.0,
                false, false, false, false, 2, true)
            ncall("SET_VEHICLE_HANDBRAKE", sz.truck, false)
            ncall("TASK_VEHICLE_DRIVE_WANDER", sz.tdrv, sz.truck, P.cfg.towSpeed, TOW_DRIVE_MODE)
            ncall("SET_PED_KEEP_TASK", sz.tdrv, true)
            sz.phase, sz.phaseAt = "leaving", t
            towNotify(sz, "~g~[Derek] Mobil sudah dinaikkan, derek berangkat.")
            return
        end
        if ph == "leaving" then
            -- dihilangkan kalau sudah jauh dari pemain (bukan karena terlihat/tidak,
            -- karena derek sering terhalang pengendara lain)
            local elapsed = t - sz.phaseAt
            local me = ped()
            local far = me and distToEntity(me, sz.truck) > 120.0
            if (elapsed > 3000 and far) or elapsed > 120000 then
                cleanupTow(sz)
                sz.done = true
            end
        end
    end
    local function seizedTick()
        if #P.seized == 0 then return end
        local t = now()
        if t < P.seizeCheckAt then return end
        P.seizeCheckAt = t + 500
        for i = #P.seized, 1, -1 do
            local sz = P.seized[i]
            if not exists(sz.veh) then
                if sz.truck and exists(sz.truck) then killEntity(sz.truck) end
                if sz.tdrv and exists(sz.tdrv) then killEntity(sz.tdrv) end
                table.remove(P.seized, i)
            else
                if not sz.fled then
                    if not (sz.drv and exists(sz.drv)) or truthy(ncall("IS_PED_DEAD_OR_DYING", sz.drv, true)) then
                        sz.fled = true
                    elseif not truthy(ncall("IS_PED_IN_VEHICLE", sz.drv, sz.veh, false)) then
                        -- sudah turun: pengemudi berjalan pergi, mobil ditinggal
                        ncall("TASK_WANDER_STANDARD", sz.drv, 10.0, 10)
                        ncall("SET_PED_KEEP_TASK", sz.drv, true)
                        sz.fled = true
                    elseif not sz.forced and t - sz.at > 6000 then
                        ncall("TASK_LEAVE_VEHICLE", sz.drv, sz.veh, 16)   -- keluarkan paksa
                        sz.forced = true
                    end
                end
                if sz.phase then towStep(sz, t) end
                if sz.done then table.remove(P.seized, i) end
            end
        end
    end
    local function findNearSeized(pedEntity)
        if #P.seized == 0 then return nil end
        if truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false)) then return nil end
        for _, sz in ipairs(P.seized) do
            if sz.phase ~= "leaving" and exists(sz.veh) and distToEntity(pedEntity, sz.veh) <= 5.0 then
                return sz
            end
        end
        return nil
    end
    local function pickedTotal(rec)
        local total, n = 0, 0
        for _, v in ipairs(PELANGGARAN) do
            if rec.picked[v.key] then
                total = total + v.denda
                n = n + 1
            end
        end
        return total, n
    end
    local function issueSlip(rec, kind)
        local total, n = pickedTotal(rec)
        if n == 0 then
            notify("~r~[Tilang] Belum ada pelanggaran yang dipilih.")
            return
        end
        P.stats.tilang = P.stats.tilang + 1
        P.stats.denda  = P.stats.denda + total
        if kind == "biru" then
            notify("~b~[Tilang] Slip BIRU " .. recLabel(rec) .. " | " .. n .. " pelanggaran | "
                .. fmtRp(total) .. " | pelanggar bayar denda lewat bank, tanpa sidang.")
        else
            notify("~r~[Tilang] Slip MERAH " .. recLabel(rec) .. " | " .. n .. " pelanggaran | maks. "
                .. fmtRp(total) .. " | pelanggar wajib hadir sidang di pengadilan.")
            notify("~r~[Tilang] Kendaraan DISITA. Dekati mobil dan tekan [>] untuk memanggil derek.")
        end
        if kind == "merah" then
            seizeRec(rec)
        else
            releaseRec(rec)
        end
        P.hold = nil
        gotoScreen("main")
    end
    ----------------------------------------------------------------
    -- RAZIA
    ----------------------------------------------------------------
    local function queueCount()
        local n = 0
        for _, rec in ipairs(P.holds) do
            if rec.razia and not rec.released then n = n + 1 end
        end
        return n
    end
    local function startRazia(pedEntity)
        if P.razia then return end
        local px, py, pz = getCoords(pedEntity)
        if not px then return end
        local h = ncall("GET_ENTITY_HEADING", pedEntity) or 0.0
        P.razia = { x = px, y = py, z = pz, scanAt = now() + 1500 }
        P.seen  = {}
        -- barisan cone 9 m di depan pemain
        for _, ox in ipairs({ -4.0, -2.0, 0.0, 2.0, 4.0 }) do
            local cx, cy = offsetXY(px, py, h, ox, 9.0)
            queueProp("razia", cx, cy, pz - 1.0)
        end
        ensureBlip("raziaBlip", px, py, pz, DUTY_BLIP_SPRITE, 5, "Pos Razia")
        notify("~y~[Razia] Pos razia dipasang. Kendaraan di atas "
            .. SPEED_LIMIT_KMH .. " km/j akan dijaring (maks. "
            .. RAZIA_MAX_QUEUE .. "). Buka F6 > Kendaraan Terjaring.")
    end
    local function stopRazia()
        for _, rec in ipairs(P.holds) do
            if rec.razia then releaseRec(rec) end
        end
        P.razia = nil
        P.seen  = {}
        clearProps("razia")
        hideBlip("raziaBlip")
        notify("~y~[Razia] Pos razia dibubarkan.")
    end
    local function raziaTick(pedEntity)
        local R = P.razia
        if not R then return end
        local t = now()
        if t < R.scanAt then return end
        R.scanAt = t + 800
        if queueCount() >= RAZIA_MAX_QUEUE or #P.holds >= MAX_HOLDS then return end
        -- Cari kendaraan di sekitar pos (beberapa titik, supaya kendaraan lambat
        -- yang paling dekat tidak menghalangi kendaraan ngebut di belakangnya).
        local ownVeh = ncall("GET_VEHICLE_PED_IS_IN", pedEntity, false)
        local probes = {
            { 0.0, 0.0 }, { 15.0, 0.0 }, { -15.0, 0.0 }, { 0.0, 15.0 }, { 0.0, -15.0 },
        }
        local veh, drv
        for _, pr in ipairs(probes) do
            local c = ncall("GET_CLOSEST_VEHICLE", R.x + pr[1], R.y + pr[2], R.z, RAZIA_CATCH_DIST / 2 + 5.0, 0, 70)
            if type(c) == "number" and c ~= 0 and c ~= ownVeh and not P.seen[c]
                and isTrafficClass(ncall("GET_VEHICLE_CLASS", c)) then
                -- HANYA kendaraan yang melaju di atas batas kecepatan yang dijaring
                local sp = ncall("GET_ENTITY_SPEED", c)
                local d  = driverOf(c)
                if type(sp) == "number" and sp * 3.6 > SPEED_LIMIT_KMH
                    and d and not truthy(ncall("IS_PED_DEAD_OR_DYING", d, true)) then
                    local cx, cy, cz = getCoords(c)
                    if cx and dist3(cx, cy, cz, R.x, R.y, R.z) <= RAZIA_CATCH_DIST then
                        veh, drv = c, d
                        break
                    end
                end
            end
        end
        if not veh then return end
        P.seen[veh] = true
        local rec = newRec(veh, drv, true)
        holdApply(rec)
        P.holds[#P.holds + 1] = rec
        notify("~y~[Razia] Kendaraan terjaring: " .. recLabel(rec))
    end
    ----------------------------------------------------------------
    -- LAKA LANTAS (tindak lanjut kecelakaan)
    ----------------------------------------------------------------
    local function getRoadNode(x, y, z)
        if not P.cfg.useRoadNode then return nil end   -- native pointer: dimatikan (lihat P.cfg.useRoadNode)
        local a, b, c, d, e = ncall("GET_CLOSEST_VEHICLE_NODE_WITH_HEADING", x, y, z, 1, 3.0, 0)
        if a == nil or not truthy(a) then return nil end
        if type(b) == "table" then
            local nx, ny, nz = unvec(b)
            if nx then return nx, ny, nz, (type(c) == "number") and c or 0.0 end
        elseif type(b) == "number" and type(c) == "number" and type(d) == "number" then
            return b, c, d, (type(e) == "number") and e or 0.0
        end
        return nil
    end
    local function cleanupAmb(L)
        local A = L.amb
        if not A then return end
        if L.victim and exists(L.victim) then killEntity(L.victim) end
        if A.veh and exists(A.veh) then killEntity(A.veh) end
        if A.drv and exists(A.drv) then killEntity(A.drv) end
    end
    local function startAmbulance(L)
        if L.amb then return end
        L.amb = {
            phase = "load", phaseAt = now(),
            hV = ncall("GET_HASH_KEY", "ambulance"),
            hD = ncall("GET_HASH_KEY", "s_m_m_paramedic_01"),
        }
    end
    local function ambFallback(L, reason)
        if reason then notify("~y~[Laka] " .. reason) end
        cleanupAmb(L)
        if L.amb then L.amb.done = true end
        L.done.ambulance = true
        notify("~g~[Laka] Ambulans membawa korban ke rumah sakit.")
    end
    local function ambTarget(L)
        if L.victim and exists(L.victim) then
            local vx, vy, vz = getCoords(L.victim)
            if vx then return vx, vy, vz end
        end
        return L.x, L.y, L.z
    end
    local function ambDrive(L)
        local A = L.amb
        local tx, ty, tz = ambTarget(L)
        ncall("TASK_VEHICLE_DRIVE_TO_COORD_LONGRANGE", A.drv, A.veh, tx, ty, tz, AMB_SPEED, AMB_DRIVE_MODE, 8.0)
        A.taskAt = now()
    end
    local function ambStep(L, t)
        local A = L.amb
        if not A or A.done then return end
        if A.phase == "load" then
            -- Spawn dibagi beberapa frame: (1) ambulans, (2) sopir, (3) pengaturan, (4) mulai jalan.
            if not A.sub then
                if type(A.hV) ~= "number" or A.hV == 0 or type(A.hD) ~= "number" or A.hD == 0 then
                    ambFallback(L, "Model ambulans tidak ditemukan.")
                    return
                end
                ncall("REQUEST_MODEL", A.hV)
                ncall("REQUEST_MODEL", A.hD)
                if not (truthy(ncall("HAS_MODEL_LOADED", A.hV)) and truthy(ncall("HAS_MODEL_LOADED", A.hD))) then
                    if t - A.phaseAt > LAKA_MODEL_TIMEOUT then ambFallback(L, "Model ambulans gagal dimuat.") end
                    return
                end
                -- muncul di depan TKP, menghadap ke arah TKP (tanpa native road node)
                local sx, sy = offsetXY(L.x, L.y, L.h, 0.0, 45.0)
                P.trace("ambulans: buat mobil")
                local veh = ncall("CREATE_VEHICLE", A.hV, sx, sy, L.z + 1.0, (L.h + 180.0) % 360.0, false, false, false)
                if type(veh) ~= "number" or veh == 0 then ambFallback(L, "Gagal membuat ambulans.") return end
                A.veh = veh
                A.sub = 1
                return
            end
            if not exists(A.veh) then ambFallback(L, "Ambulans hilang.") return end
            if A.sub == 1 then
                P.trace("ambulans: buat sopir")
                ncall("SET_VEHICLE_ON_GROUND_PROPERLY", A.veh)
                ncall("SET_ENTITY_AS_MISSION_ENTITY", A.veh, true, true)
                local drv = ncall("CREATE_PED_INSIDE_VEHICLE", A.veh, 4, A.hD, -1, false, false)
                if type(drv) ~= "number" or drv == 0 then ambFallback(L, "Gagal membuat sopir ambulans.") return end
                A.drv = drv
                A.sub = 2
                return
            end
            if not exists(A.drv) then ambFallback(L, "Sopir ambulans hilang.") return end
            if A.sub == 2 then
                P.trace("ambulans: atur sopir & mobil")
                ncall("SET_ENTITY_AS_MISSION_ENTITY", A.drv, true, true)
                ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", A.drv, true)
                ncall("SET_VEHICLE_ENGINE_ON", A.veh, true, true, false)
                ncall("SET_VEHICLE_SIREN", A.veh, true)
                ncall("SET_DRIVER_ABILITY", A.drv, 1.0)
                ncall("SET_DRIVER_AGGRESSIVENESS", A.drv, 1.0)
                ncall("SET_MODEL_AS_NO_LONGER_NEEDED", A.hV)
                ncall("SET_MODEL_AS_NO_LONGER_NEEDED", A.hD)
                A.sub = 3
                return
            end
            P.trace("ambulans: mulai jalan")
            ambDrive(L)
            A.phase, A.phaseAt = "approach", t
            notify("~b~[Laka] Ambulans sedang menuju TKP.")
            return
        end
        if not (exists(A.veh) and exists(A.drv)) then
            ambFallback(L, "Ambulans hilang.")
            return
        end
        if A.phase == "approach" then
            if t - (A.taskAt or 0) > P.cfg.emgRetaskMs then ambDrive(L) end
            P.emergencyKeepMoving(A.drv, A.veh, A, t, function() ambDrive(L) end)
            local tx, ty, tz = ambTarget(L)
            local ax, ay, az = getCoords(A.veh)
            local d = ax and dist3(ax, ay, az, tx, ty, tz) or 9999.0
            if d <= 15.0 or t - A.phaseAt > 60000 then
                ncall("TASK_VEHICLE_TEMP_ACTION", A.drv, A.veh, 27, 8000)
                ncall("SET_VEHICLE_HANDBRAKE", A.veh, true)
                ncall("SET_VEHICLE_DOOR_OPEN", A.veh, 2, false, false)   -- pintu belakang
                ncall("SET_VEHICLE_DOOR_OPEN", A.veh, 3, false, false)
                A.phase, A.phaseAt = "loading", t
                local what = (L.bState == "meninggal") and "Jenazah korban" or "Korban"
                notify("~b~[Laka] Ambulans tiba. " .. what .. " diangkat ke dalam ambulans...")
            end
            return
        end
        if A.phase == "loading" then
            if t - A.phaseAt < 4000 then return end
            -- Korban pingsan (ragdoll) / meninggal langsung disembunyikan saja: memasukkan ped yang
            -- sedang ragdoll/mati ke kursi (SET_PED_INTO_VEHICLE) rawan crash & kursi bisa penuh.
            if L.victim and exists(L.victim) then
                P.trace("ambulans: angkat korban")
                killEntity(L.victim)
            end
            L.victimLoaded = true
            ncall("SET_VEHICLE_DOOR_SHUT", A.veh, 2, false)
            ncall("SET_VEHICLE_DOOR_SHUT", A.veh, 3, false)
            ncall("SET_VEHICLE_HANDBRAKE", A.veh, false)
            ncall("TASK_VEHICLE_DRIVE_WANDER", A.drv, A.veh, AMB_SPEED, AMB_DRIVE_MODE)
            ncall("SET_PED_KEEP_TASK", A.drv, true)
            L.done.ambulance = true
            A.phase, A.phaseAt = "leaving", t
            notify("~g~[Laka] Ambulans membawa korban ke rumah sakit.")
            return
        end
        if A.phase == "leaving" then
            -- dihilangkan kalau sudah jauh dari pemain (bukan karena terlihat/tidak,
            -- karena ambulans sering terhalang pengendara lain)
            local elapsed = t - A.phaseAt
            local me = ped()
            local far = me and distToEntity(me, A.veh) > 120.0
            if (elapsed > 3000 and far) or elapsed > 120000 then
                cleanupAmb(L)
                A.done = true
            end
        end
    end
    local function startLakaTow(L)
        if L.tow then return end
        L.tow = { jobs = {} }
        local idx = 0
        for _, v in ipairs(L.veh) do
            if exists(v) then
                local job = { veh = v, what = "Kendaraan kecelakaan", quiet = true }
                startTow(job)
                -- derek ke-2 dst. muncul belakangan & lebih jauh (tidak numpuk di titik yang sama)
                job.startAt    = now() + idx * P.cfg.towStagger
                job.spawnExtra = idx * 14.0
                idx = idx + 1
                L.tow.jobs[#L.tow.jobs + 1] = job
            end
        end
        if #L.tow.jobs == 0 then L.done.derek = true end
    end
    -- LALU LINTAS DI SEKITAR TKP: kendaraan dalam radius P.cfg.lakaHoldRadius direm lalu dikunci
    -- diam selama penanganan (supaya tidak menabrak cone / kendaraan TKP). Baru boleh jalan lagi
    -- setelah penanganan selesai / dibatalkan (P.lakaTrafficRelease dipanggil dari cleanupLaka).
    -- (disimpan di P, BUKAN local: batas 200 variabel local level atas sudah penuh)
    P.lakaHeld = {}
    P.LAKA_HOLD_PROBES = (function()
        local pts = { { 0.0, 0.0 } }
        for _, ring in ipairs({ { 25.0, 6 }, { 50.0, 12 }, { 75.0, 18 } }) do
            for i = 0, ring[2] - 1 do
                local a = (i / ring[2]) * 2 * math.pi
                pts[#pts + 1] = { math.cos(a) * ring[1], math.sin(a) * ring[1] }
            end
        end
        return pts
    end)()
    function P.lakaHoldExcluded(L, veh, own)
        if veh == own then return true end
        for _, v in ipairs(L.veh or {}) do if v == veh then return true end end
        if L.amb and L.amb.veh == veh then return true end
        if L.tow then
            for _, j in ipairs(L.tow.jobs) do
                if j.truck == veh or j.veh == veh then return true end
            end
        end
        for _, r in ipairs(P.holds) do if r.veh == veh then return true end end
        for _, sz in ipairs(P.seized) do
            if sz.veh == veh or sz.truck == veh then return true end
        end
        for _, h in ipairs(P.lakaHeld) do if h.veh == veh then return true end end
        return false
    end
    function P.lakaTrafficTick(L, t, pedEntity)
        local held = P.lakaHeld
        -- kendaraan yang sudah ditahan: kunci posisi begitu berhenti (atau kalau terlalu lama mengerem)
        for i = #held, 1, -1 do
            local h = held[i]
            if not exists(h.veh) then
                table.remove(held, i)
            elseif not h.frozen then
                local spd = ncall("GET_ENTITY_SPEED", h.veh)
                if type(spd) ~= "number" then spd = 0.0 end
                if spd < 0.8 or t - h.at > P.cfg.lakaHoldFreezeMs then
                    ncall("SET_VEHICLE_HANDBRAKE", h.veh, true)
                    ncall("FREEZE_ENTITY_POSITION", h.veh, true)
                    h.frozen = true
                end
            end
        end
        if #held >= P.cfg.lakaHoldMax then return end
        -- cari kendaraan baru di sekitar TKP (GET_CLOSEST_VEHICLE hanya balikin 1, jadi banyak titik)
        local own = ncall("GET_VEHICLE_PED_IS_IN", pedEntity, false)
        for _, pr in ipairs(P.LAKA_HOLD_PROBES) do
            local c = ncall("GET_CLOSEST_VEHICLE", L.x + pr[1], L.y + pr[2], L.z, 20.0, 0, 70)
            if type(c) == "number" and c ~= 0 and not P.lakaHoldExcluded(L, c, own)
                and isTrafficClass(ncall("GET_VEHICLE_CLASS", c)) then
                local drv = driverOf(c)
                local cx, cy, cz = getCoords(c)
                if drv and drv ~= pedEntity and cx
                    and dist3(cx, cy, cz, L.x, L.y, L.z) <= P.cfg.lakaHoldRadius
                    and not truthy(ncall("IS_PED_DEAD_OR_DYING", drv, true)) then
                    ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", drv, true)
                    ncall("TASK_VEHICLE_TEMP_ACTION", drv, c, 27, 8000)
                    ncall("BRING_VEHICLE_TO_HALT", c, 5.0, 10, false)
                    ncall("SET_VEHICLE_BRAKE_LIGHTS", c, true)
                    held[#held + 1] = { veh = c, drv = drv, at = t, frozen = false }
                    if #held >= P.cfg.lakaHoldMax then break end
                end
            end
        end
    end
    -- Penanganan selesai / dibatalkan / OFF DUTY: semua kendaraan yang ditahan boleh jalan lagi
    function P.lakaTrafficRelease()
        local held = P.lakaHeld
        P.lakaHeld = {}
        for _, h in ipairs(held) do
            if exists(h.veh) then
                ncall("FREEZE_ENTITY_POSITION", h.veh, false)
                ncall("SET_VEHICLE_HANDBRAKE", h.veh, false)
                ncall("SET_VEHICLE_BRAKE_LIGHTS", h.veh, false)
                ncall("SET_VEHICLE_ENGINE_ON", h.veh, true, true, false)
            end
            if h.drv and exists(h.drv) then
                ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", h.drv, false)
                ncall("CLEAR_PED_TASKS", h.drv)
                if exists(h.veh) then
                    ncall("TASK_VEHICLE_DRIVE_WANDER", h.drv, h.veh, 12.0, 786603)
                end
                ncall("SET_PED_KEEP_TASK", h.drv, true)
            end
        end
    end
    local function cleanupLaka()
        local L = P.laka
        P.trace("laka: cleanup")
        if L and L.amb then cleanupAmb(L) end
        if L and L.tow then
            for _, job in ipairs(L.tow.jobs) do
                if job.truck then cleanupTow(job) end
            end
        end
        if L then
            for _, v in ipairs(L.veh or {}) do killEntity(v) end
            for _, p in ipairs(L.peds or {}) do killEntity(p) end
        end
        clearProps("tkp")
        P.lakaTrafficRelease()   -- cone sudah diangkat: lalu lintas sekitar boleh jalan lagi
        hideBlip("lakaBlip")
        hideBlip("lakaArea")
        P.spawnJob = nil
        P.laka = nil
    end
    local function beginLakaSpawn()
        local L = P.laka
        if not L then return end
        local hashes = {}
        local function h(name)
            local v = ncall("GET_HASH_KEY", name)
            if type(v) == "number" and v ~= 0 then
                hashes[#hashes + 1] = v
                return v
            end
            return nil
        end
        L.hA  = h(L.sc.a[1])
        L.hB  = h(L.sc.b[1])
        L.hP1 = h(LAKA_PED_MODELS[1])
        L.hP2 = h(LAKA_PED_MODELS[2])
        L.phase = "spawning"
        P.spawnJob = { hashes = hashes, reqAt = now() }
    end
    local function playDispatchSound()
        if not P.cfg.dispatchSound then return end
        ncall("PLAY_SOUND_FRONTEND", -1, LAKA_DISPATCH_BEEP[1], LAKA_DISPATCH_BEEP[2], true)
        if #LAKA_DISPATCH_REPORTS > 0 then
            ncall("PLAY_POLICE_REPORT", LAKA_DISPATCH_REPORTS[math.random(#LAKA_DISPATCH_REPORTS)], 0.0)
        end
    end
    local function fmtDist(m)
        if m >= 1000 then return string.format("%.1f km", m / 1000) end
        return string.format("%d m", math.floor(m / 10) * 10)
    end
    local function startLaka(x, y, z, heading, immediate)
        if P.laka then return false end
        local sc = LAKA_SCENARIOS[math.random(#LAKA_SCENARIOS)]
        P.laka = {
            x = x, y = y, z = z, h = heading or 0.0,
            sc = sc,
            cause = LAKA_CAUSES[math.random(#LAKA_CAUSES)],
            atFault = math.random(2),
            phase = "dispatch",
            veh = {}, peds = {},
            done = { secured = false, victims = false, ambulance = false,
                     statements = false, tkp = false, derek = false },
            mistakes = 0,
        }
        -- blip lokasi kecelakaan: berkedip merah + rute GPS
        P.trace("laka: blip")
        local b = ensureBlip("lakaBlip", x, y, z, LAKA_BLIP_SPRITE, LAKA_BLIP_COLOUR, "TKP Kecelakaan")
        if b then
            ncall("SET_BLIP_SPRITE", b, LAKA_BLIP_SPRITE)
            ncall("SET_BLIP_SCALE", b, 1.0)
            ncall("SET_BLIP_FLASHES", b, true)
            ncall("SET_BLIP_ROUTE", b, true)
        end
        local area = ensureAreaBlip("lakaArea", x, y, z, 120.0, LAKA_BLIP_COLOUR)
        if area then ncall("SET_BLIP_FLASHES", area, true) end
        if immediate then
            beginLakaSpawn()
            notify("~r~[Laka] Kecelakaan (" .. sc.name .. ") di depanmu. Buka F6 > Laka Lantas.")
        else
            P.trace("laka: suara")
            playDispatchSound()
            P.trace("laka: notif")
            local px, py, pz = getCoords(ped())
            local where = ""
            if px then where = " sekitar " .. fmtDist(dist3(px, py, pz, x, y, z)) .. " dari posisimu" end
            notify("~r~[Dispatch] Laporan kecelakaan lalu lintas (" .. sc.name .. ")" .. where
                .. ". Area kecelakaan ditandai di peta, GPS aktif.")
        end
        return true
    end
    -- Cek titik ada di jalan raya (native tanpa pointer, aman).
    -- true = jalan raya, false = bukan jalan, nil = native tidak tersedia (tidak bisa dicek)
    function P.isOnRoad(x, y, z)
        local r = ncall("IS_POINT_ON_ROAD", x, y, z, 0)
        if r == nil then return nil end
        return truthy(r)
    end
    -- Cadangan kalau native road node tidak tersedia: pakai posisi kendaraan lalu lintas
    -- di sekitar pemain (pasti berada di jalan).
    local function findTrafficSpot(px, py, pz, own)
        local base = math.random() * 2 * math.pi
        for i = 0, 7 do
            local ang = base + i * math.pi / 4
            local v = ncall("GET_CLOSEST_VEHICLE", px + math.cos(ang) * 110.0, py + math.sin(ang) * 110.0, pz, 60.0, 0, 70)
            if type(v) == "number" and v ~= 0 and v ~= own and isTrafficClass(ncall("GET_VEHICLE_CLASS", v)) then
                local vx, vy, vz = getCoords(v)
                if vx and dist3(px, py, pz, vx, vy, vz) > 60.0 then
                    local h = ncall("GET_ENTITY_HEADING", v) or 0.0
                    local x, y = offsetXY(vx, vy, h, 0.0, 25.0)
                    return x, y, vz - 0.8, h
                end
            end
        end
        return nil
    end
    -- Pilih lokasi dispatch TANPA native pointer. Urutan:
    --   1) road node (hanya kalau P.cfg.useRoadNode = true)
    --   2) titik di P.dispatchSpots yang jaraknya pas (dmin - dmax dari pemain)
    --   3) jalan tempat kendaraan lalu lintas di dekat pemain
    --   4) titik di P.dispatchSpots terdekat yang lebih jauh dari dmin
    -- Mengembalikan x, y, z, heading (atau nil).
    function P.pickDispatchSpot(pedEntity, px, py, pz, dmin, dmax)
        P.trace("dispatch: pilih lokasi")
        if P.cfg.useRoadNode then
            for _ = 1, 6 do
                local ang  = math.random() * 2 * math.pi
                local dist = dmin + math.random() * (dmax - dmin)
                local nx, ny, nz, nh = getRoadNode(px + math.cos(ang) * dist, py + math.sin(ang) * dist, pz)
                if nx then return nx, ny, nz, nh end
            end
        end
        local inRange, beyond, beyondD = {}, nil, 1e9
        for _, sp in ipairs(P.dispatchSpots) do
            local d = math.sqrt((sp.x - px) ^ 2 + (sp.y - py) ^ 2)
            if d >= dmin and d <= dmax then
                inRange[#inRange + 1] = sp
            elseif d > dmax and d < beyondD then
                beyond, beyondD = sp, d
            end
        end
        if #inRange > 0 then
            local sp = inRange[math.random(#inRange)]
            if #inRange > 1 and sp == P.lastSpot then
                sp = inRange[math.random(#inRange)]   -- hindari lokasi yang sama berturut-turut
            end
            P.lastSpot = sp
            P.trace("dispatch: lokasi " .. sp.name)
            return sp.x, sp.y, sp.z, sp.h or 0.0
        end
        local own = ncall("GET_VEHICLE_PED_IS_IN", pedEntity, false)
        local x, y, z, h = findTrafficSpot(px, py, pz, own)
        if x then return x, y, z, h end
        if beyond then
            P.lastSpot = beyond
            return beyond.x, beyond.y, beyond.z, beyond.h or 0.0
        end
        return nil
    end
    -- JISUNG PATCH: LOKASI LAKA ACAK, HANYA DI JALAN RAYA.
    -- Cuma pakai IS_POINT_ON_ROAD (native tanpa pointer, aman di Velora). Titik kandidat dicari acak
    -- di sekitar area kota (P.dispatchSpots dipakai sebagai patokan area), digeser ke jalan terdekat,
    -- lalu dicek: jalannya harus lurus/menerus (bukan gang/parkiran) dan cukup lebar (min. 2 lajur).
    -- Arah kendaraan (heading) diambil dari arah jalannya. Kalau tidak ketemu, jatuh ke cara lama.
    P.roadProbes = 0
    function P.probeRoad(x, y, z)
        P.roadProbes = P.roadProbes + 1
        return P.isOnRoad(x, y, z) == true
    end
    -- cari tinggi (z) jalan di titik x,y: coba beberapa tinggi di sekitar z0
    function P.roadZ(x, y, z0)
        for _, dz in ipairs({ 0.0, 8.0, -8.0, 20.0, -20.0 }) do
            if P.probeRoad(x, y, z0 + dz) then return z0 + dz end
        end
        return nil
    end
    -- true-ish: z, heading kalau titik ada di jalan raya (menerus & lebar)
    function P.roadInfo(x, y, z0)
        local z = P.roadZ(x, y, z0)
        if not z then return nil end
        local bestSc, bestAng = -1, 0.0
        for k = 0, 11 do
            local a = k * math.pi / 12
            local dx, dy = math.cos(a), math.sin(a)
            local sc = 0
            for _, d in ipairs({ 12.0, -12.0, 24.0, -24.0 }) do
                if P.probeRoad(x + dx * d, y + dy * d, z) then sc = sc + 1 end
            end
            if sc > bestSc then bestSc, bestAng = sc, a end
        end
        if bestSc < 4 then return nil end   -- harus menerus 24 m ke dua arah
        local qx, qy = -math.sin(bestAng), math.cos(bestAng)
        -- lebar: titik 3.5 m ke kiri & kanan harus masih jalan (min. 2 lajur)
        if not (P.probeRoad(x + qx * 3.5, y + qy * 3.5, z) and P.probeRoad(x - qx * 3.5, y - qy * 3.5, z)) then
            return nil
        end
        -- heading GTA: maju = (-sin h, cos h); arah jalan (cos a, sin a)  ->  h = a - 90 derajat
        local h = math.deg(bestAng) - 90.0   -- (tanpa atan2, kompatibel semua versi Lua)
        return z, h % 360.0
    end
    -- geser titik ke jalan terdekat (lingkaran makin besar), lalu cek jalan raya
    function P.snapRoad(x, y, z0)
        for r = 0.0, 40.0, 8.0 do
            local n = (r == 0.0) and 1 or 8
            for k = 0, n - 1 do
                local a = k * (2 * math.pi / n) + math.random() * 0.4
                local qx, qy = x + math.cos(a) * r, y + math.sin(a) * r
                local z, h = P.roadInfo(qx, qy, z0)
                if z then return qx, qy, z, h end
                if P.roadProbes > 1400 then return nil end
            end
        end
        return nil
    end
    P.lakaSkipAnchor = { ["Del Perro Pier"] = true, ["Bandara LSIA"] = true }
    function P.randomRoadSpot(px, py, pz, dmin, dmax)
        P.roadProbes = 0
        local function far(x, y)
            local d = math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
            return d >= dmin and d <= dmax
        end
        -- tahap 1: acak di sekitar area kota / kota kecil (anchor), geser ke jalan
        for _ = 1, 14 do
            local sp = P.dispatchSpots[math.random(#P.dispatchSpots)]
            if not P.lakaSkipAnchor[sp.name or ""] then
                local ang, rad = math.random() * 2 * math.pi, 15.0 + math.random() * 220.0
                local x, y = sp.x + math.cos(ang) * rad, sp.y + math.sin(ang) * rad
                if far(x, y) then
                    local rx, ry, rz, rh = P.snapRoad(x, y, sp.z)
                    if rx and far(rx, ry) then return rx, ry, rz, rh end
                end
            end
            if P.roadProbes > 1400 then return nil end
        end
        -- tahap 2: acak langsung di sekitar pemain (tinggi diambil dari posisi pemain)
        for _ = 1, 10 do
            local ang = math.random() * 2 * math.pi
            local rad = dmin + math.random() * (dmax - dmin)
            local rx, ry, rz, rh = P.snapRoad(px + math.cos(ang) * rad, py + math.sin(ang) * rad, pz)
            if rx and far(rx, ry) then return rx, ry, rz, rh end
            if P.roadProbes > 1400 then return nil end
        end
        return nil
    end
    -- Lokasi kecelakaan dispatch: HANYA di jalan raya.
    --   1) titik P.dispatchSpots yang terkonfirmasi jalan (IS_POINT_ON_ROAD) & jaraknya pas
    --   2) jalan tempat kendaraan lalu lintas di dekat pemain (pasti jalan)
    -- Tidak ada cadangan ke titik non-jalan (plaza, pier, bandara, dll).
    function P.pickLakaSpot(pedEntity, px, py, pz, dmin, dmax)
        -- JISUNG PATCH: coba lokasi acak di jalan raya dulu; kalau gagal baru cara lama di bawah
        local rx, ry, rz, rh = P.randomRoadSpot(px, py, pz, dmin, dmax)
        if rx then
            P.lastSpot = nil
            return rx, ry, rz, rh
        end
        local ok = {}
        for _, sp in ipairs(P.dispatchSpots) do
            local d = math.sqrt((sp.x - px) ^ 2 + (sp.y - py) ^ 2)
            if d >= dmin and d <= dmax and P.isOnRoad(sp.x, sp.y, sp.z) == true then
                ok[#ok + 1] = sp
            end
        end
        if #ok > 0 then
            local sp = ok[math.random(#ok)]
            if #ok > 1 and sp == P.lastSpot then sp = ok[math.random(#ok)] end
            P.lastSpot = sp
            return sp.x, sp.y, sp.z, sp.h or 0.0
        end
        local own = ncall("GET_VEHICLE_PED_IS_IN", pedEntity, false)
        local x, y, z, h = findTrafficSpot(px, py, pz, own)
        if x and P.isOnRoad(x, y, z) ~= false then return x, y, z, h end
        return nil
    end
    local function startLakaDispatch(pedEntity, silent)
        if P.laka then return false end
        local px, py, pz = getCoords(pedEntity)
        if not px then return false end
        local x, y, z, h = P.pickLakaSpot(pedEntity, px, py, pz, 350.0, 900.0)
        if x then
            P.autoFails = 0
            return startLaka(x, y, z, h, false)
        end
        if not silent then
            notify("~r~[Laka] Lokasi kecelakaan belum ketemu, tunggu laporan dispatch berikutnya.")
        end
        return false
    end
    local function spawnLakaEntities()
        local L = P.laka
        if not L then return end
        local bx, by = offsetXY(L.x, L.y, L.h, 2.6, 3.2)
        local vA = ncall("CREATE_VEHICLE", L.hA, L.x, L.y, L.z + 0.5, L.h, false, false, false)
        local vB = ncall("CREATE_VEHICLE", L.hB, bx, by, L.z + 0.5, (L.h + 75.0) % 360.0, false, false, false)
        if not (type(vA) == "number" and vA ~= 0 and type(vB) == "number" and vB ~= 0) then
            killEntity(vA)
            killEntity(vB)
            notify("~r~[Laka] Gagal membuat kendaraan TKP, dibatalkan.")
            cleanupLaka()
            return
        end
        for _, v in ipairs({ vA, vB }) do
            ncall("SET_VEHICLE_ON_GROUND_PROPERLY", v)
            ncall("SET_ENTITY_AS_MISSION_ENTITY", v, true, true)
            ncall("SET_VEHICLE_DAMAGE", v, 0.0, 2.0, 0.3, 350.0, 200.0, true)
            ncall("SET_VEHICLE_DAMAGE", v, 1.0, 0.0, 0.3, 300.0, 200.0, true)
            ncall("SET_VEHICLE_ENGINE_HEALTH", v, 150.0)
            ncall("SET_VEHICLE_ENGINE_ON", v, false, true, true)
            ncall("SET_VEHICLE_INDICATOR_LIGHTS", v, 0, true)   -- lampu hazard
            ncall("SET_VEHICLE_INDICATOR_LIGHTS", v, 1, true)
            L.veh[#L.veh + 1] = v
        end
        -- Pengemudi A luka ringan (di dalam mobil). Korban B tergeletak di dekat mobilnya:
        -- PINGSAN (bisa diangkut ambulans) atau MENINGGAL (jenazah dievakuasi ambulans).
        local pA = ncall("CREATE_PED_INSIDE_VEHICLE", vA, 4, L.hP1, -1, false, false)
        local hB = (L.h + 75.0) % 360.0
        local vx, vy = offsetXY(bx, by, hB, -2.4, 0.0)
        local pB = ncall("CREATE_PED", 5, L.hP2, vx, vy, L.z + 1.0, hB, false, false)
        L.bState = (math.random() < 0.5) and "pingsan" or "meninggal"
        local hp = { 170, 200 }   -- korban B (pingsan/meninggal) dijaga hidup+kebal supaya bisa memainkan animasi berbaring
        for i, p in ipairs({ pA, pB }) do
            if type(p) == "number" and p ~= 0 then
                ncall("SET_ENTITY_AS_MISSION_ENTITY", p, true, true)
                ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", p, true)
                ncall("SET_ENTITY_HEALTH", p, hp[i], 0)
                L.peds[#L.peds + 1] = p
            end
        end
                if type(pB) == "number" and pB ~= 0 then
            L.victim = pB
            -- JISUNG PATCH: korban berbaring pakai animasi (bukan cuma ragdoll).
            -- Kebal + tidak bisa ragdoll supaya pose tidak rusak; dipulihkan kalau fallback.
            ncall("SET_ENTITY_INVINCIBLE", pB, true)
            ncall("SET_PED_CAN_RAGDOLL", pB, false)
            local list = LAKA_VICTIM_ANIMS[L.bState] or LAKA_VICTIM_ANIMS.pingsan
            local pick = list[math.random(#list)]
            L.vAnim = { dict = pick[1], name = pick[2], startAt = now(), playedAt = 0 }
            ncall("REQUEST_ANIM_DICT", pick[1])
        end
        L.phase = "onscene"
        local b = Polisi.lakaBlip
        if b then
            ncall("SET_BLIP_ROUTE", b, false)
            ncall("SET_BLIP_FLASHES", b, false)
        end
        if Polisi.lakaArea then ncall("SET_BLIP_FLASHES", Polisi.lakaArea, false) end
        notify("~r~[Laka] Tiba di TKP. Lalu lintas sekitar ditahan. Buka F6 > Laka Lantas untuk mulai menangani.")
    end
    local function updateSpawn()
        local job = P.spawnJob
        if not job then return end
        if not P.laka then
            P.spawnJob = nil
            return
        end
        local allLoaded = true
        for _, hsh in ipairs(job.hashes) do
            ncall("REQUEST_MODEL", hsh)
            if not truthy(ncall("HAS_MODEL_LOADED", hsh)) then allLoaded = false end
        end
        if not allLoaded then
            if now() - job.reqAt > LAKA_MODEL_TIMEOUT then
                notify("~r~[Laka] Model kendaraan/ped gagal dimuat, TKP dibatalkan.")
                cleanupLaka()
            end
            return
        end
        spawnLakaEntities()
        for _, hsh in ipairs(job.hashes) do ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hsh) end
        P.spawnJob = nil
    end
        -- JISUNG PATCH: jalankan & jaga animasi korban laka (non-blocking, dipanggil dari lakaTick).
    local function victimAnimStep(L, t)
        local A = L.vAnim
        local v = L.victim
        if not A or A.fallback or L.victimLoaded or not v or not exists(v) then return end
        ncall("REQUEST_ANIM_DICT", A.dict)
        if truthy(ncall("HAS_ANIM_DICT_LOADED", A.dict)) then
            local needPlay = (A.playedAt == 0)
            if not needPlay and t - A.playedAt > 1500 then
                -- animasi bisa terputus (tertabrak/dll): mainkan ulang kalau sudah tidak jalan
                local r = ncall("IS_ENTITY_PLAYING_ANIM", v, A.dict, A.name, 3)
                if r ~= nil and not truthy(r) then needPlay = true end
            end
            if needPlay then
                ncall("TASK_PLAY_ANIM", v, A.dict, A.name, 8.0, -8.0, -1, 1, 0.0, false, false, false)
                A.playedAt = t
            end
        elseif t - A.startAt > LAKA_ANIM_TIMEOUT then
            -- dict tidak ada/gagal dimuat: kembali ke perilaku lama
            A.fallback = true
            ncall("SET_PED_CAN_RAGDOLL", v, true)
            if L.bState == "meninggal" then
                ncall("SET_ENTITY_INVINCIBLE", v, false)
                ncall("SET_ENTITY_HEALTH", v, 0, 0)
            else
                ncall("SET_PED_TO_RAGDOLL", v, 90000, 90000, 0, false, false, false)
                L.ragdollAt = t + 60000
            end
        end
    end
    local function lakaTick(pedEntity)
        local L = P.laka
        if not L then return end
        if L.phase == "dispatch" then
            local px, py, pz = getCoords(pedEntity)
            if px and dist3(px, py, pz, L.x, L.y, L.z) <= 120.0 then
                beginLakaSpawn()
            end
            return
        end
        if L.phase ~= "onscene" then return end
        local t = now()
        if t < (L.stepAt or 0) then return end
        L.stepAt = t + 500
        -- lalu lintas sekitar TKP ditahan diam selama penanganan
        P.lakaTrafficTick(L, t, pedEntity)
        victimAnimStep(L, t)   -- JISUNG PATCH: animasi korban
        -- korban pingsan: ulangi ragdoll supaya tetap tergeletak
        if L.bState == "pingsan" and not L.victimLoaded and L.victim and exists(L.victim)
            and L.ragdollAt and t >= L.ragdollAt then
            ncall("SET_PED_TO_RAGDOLL", L.victim, 90000, 90000, 0, false, false, false)
            L.ragdollAt = t + 60000
        end
        -- ambulans asli: datang -> angkat korban -> pergi
        if L.amb and not L.amb.done then ambStep(L, t) end
        -- JISUNG PATCH: bagian derek dianggap selesai begitu SEMUA kendaraan sudah terangkut
        -- (sudah dinaikkan ke derek). Tidak perlu menunggu mobil derek pergi / hilang.
        if L.tow and not L.done.derek then
            local allLoaded = true
            for _, job in ipairs(L.tow.jobs) do
                if not (job.done or job.phase == "leaving") then allLoaded = false break end
            end
            if allLoaded then
                L.done.derek = true
                for _, p in ipairs(L.peds) do
                    if p ~= L.victim then killEntity(p) end
                end
                notify("~g~[Laka] Kendaraan sudah diangkut derek. Bagian derek selesai.")
            end
        end
        -- derek tetap dijalankan di latar belakang sampai berangkat & dihapus, walau langkah derek sudah selesai
        if L.tow and #L.tow.jobs > 0 then
            for i = #L.tow.jobs, 1, -1 do
                local job = L.tow.jobs[i]
                towStep(job, t)
                if job.done then table.remove(L.tow.jobs, i) end
            end
            if #L.tow.jobs == 0 then L.veh = {} end
        end
    end
    local function autoDispatchTick(pedEntity)
        if not true or P.autoDisabled or P.laka then return end
        local t = now()
        if P.lakaNextAt == 0 then
            P.lakaNextAt = t + 120000 + math.random() * (240000 - 120000)
            return
        end
        if t < P.lakaNextAt then return end
        P.lakaNextAt = 0
        if not startLakaDispatch(pedEntity, true) then
            -- gagal: coba lagi sebentar lagi, jangan langsung dimatikan permanen
            P.autoFails = P.autoFails + 1
            if P.autoFails >= 5 then
                P.autoDisabled = true
                notify("~r~[Laka] Dispatch otomatis dimatikan (lokasi tidak ditemukan).")
            else
                P.lakaNextAt = t + 30000
            end
        end
    end
    local function finishLaka()
        local L = P.laka
        if not L then return end
        P.stats.laka = P.stats.laka + 1
        local letter = (L.atFault == 1) and "A" or "B"
        notify("~g~[Laka] Laporan Polisi selesai: pengemudi " .. letter
            .. " lalai (Ps.310 UU LLAJ). Salah kesimpulan: " .. L.mistakes .. "x. TKP dibuka kembali, lalu lintas berjalan lagi.")
        cleanupLaka()
    end
    local function submitReport(choice)
        local L = P.laka
        if not L then return end
        if choice == L.atFault then
            finishLaka()
            P.ui.open = false
        else
            L.mistakes = L.mistakes + 1
            local letter = (L.atFault == 1) and "A" or "B"
            notify("~r~[Laka] Kesimpulan tidak sesuai bukti TKP. Petunjuk: "
                .. string.format(L.cause.clue, letter))
            gotoScreen("laka")
            P.ui.open = false   -- menu ditutup; buka lagi dengan [>] di dekat kendaraan
        end
    end
    ----------------------------------------------------------------
    -- SUSUNAN MENU
    ----------------------------------------------------------------
    local function stepRow(label, done, enabled, why, act)
        return {
            label = label,
            right = done and "SELESAI" or nil,
            rightGood = done,
            disabled = (not done) and (not enabled),
            act = function()
                if done then
                    notify("~y~[Laka] Langkah ini sudah selesai.")
                elseif not enabled then
                    notify("~y~[Laka] " .. why)
                else
                    act()
                end
            end,
        }
    end
    local function rowsMain(pedEntity)
        local rows = {}
        if not P.ui.hideTilang then
            rows[#rows + 1] = { label = "Hentikan Kendaraan (Tilang)", act = function() actStopFront(pedEntity) end }
        end
        if P.razia then
            rows[#rows + 1] = { label = "Kendaraan Terjaring Razia", right = queueCount() .. " unit",
                act = function() gotoScreen("queue") end }
            rows[#rows + 1] = { label = "Bubarkan Pos Razia", act = function() stopRazia() end }
        else
            rows[#rows + 1] = { label = "Pasang Pos Razia Di Sini", act = function()
                startRazia(pedEntity)
                P.ui.open = false
            end }
        end
        rows[#rows + 1] = { label = "Laka Lantas", right = P.laka and "AKTIF" or nil,
            act = function() gotoScreen("laka") end }
        rows[#rows + 1] = { label = "Speed Gun (Radar)", right = P.ext.radarOn and "ON" or "OFF",
            rightGood = P.ext.radarOn, act = function()
                P.ext.radarOn = not P.ext.radarOn
                P.ext.radarT = nil
                notify(P.ext.radarOn and "~g~[Radar] Speed gun AKTIF. Hadapkan ke lalu lintas, lalu pilih 'Hentikan Target Radar'."
                    or "~y~[Radar] Speed gun dimatikan.")
                P.ui.open = false
            end }
        if P.ext.radarOn then
            local T = P.ext.radarT
            rows[#rows + 1] = { label = "Hentikan Target Radar",
                right = (T and exists(T.veh)) and string.format("%.0f km/j", T.kmh) or nil,
                act = function() P.ext.radarStop(pedEntity) end }
        end
        rows[#rows + 1] = { label = "Atur Lalu Lintas (Gatur)", act = function() P.ext.gatur(pedEntity) end }
        rows[#rows + 1] = { label = "Statistik Tugas", act = function()
            notify("~b~[Statistik] Diperiksa: " .. P.stats.diperiksa .. " | Tilang: " .. P.stats.tilang
                .. " | Denda: " .. fmtRp(P.stats.denda) .. " | Laka ditangani: " .. P.stats.laka
                .. " | Kabur: " .. (P.stats.kabur or 0) .. " | Tertangkap: " .. (P.stats.tertangkap or 0)
                .. " | Radar: " .. (P.stats.radar or 0) .. " | Tes alkohol: " .. (P.stats.alkohol or 0)
                .. " | Gatur: " .. (P.stats.gatur or 0))
        end }
        rows[#rows + 1] = { label = "Tutup", act = function() P.ui.open = false end }
        return rows, "MENU POLANTAS"
    end
    local function rowsQueue(pedEntity)
        local rows, n = {}, 0
        for _, rec in ipairs(P.holds) do
            if rec.razia and not rec.released then
                n = n + 1
                local d = distToEntity(pedEntity, rec.veh)
                rows[#rows + 1] = {
                    label = n .. ". " .. recLabel(rec),
                    right = rec.checked and "DIPERIKSA" or string.format("%.0fm", d),
                    rightGood = rec.checked,
                    act = function()
                        if d > INSPECT_DIST then
                            notify("~y~[Razia] Dekati kendaraan dulu (< " .. INSPECT_DIST .. " m).")
                            return
                        end
                        P.hold = rec
                        gotoScreen("stop")
                    end,
                }
            end
        end
        if n == 0 then
            rows[1] = { label = "(belum ada kendaraan terjaring)", disabled = true, act = function() end }
        end
        return rows, "TERJARING RAZIA"
    end
    local function rowsStop(pedEntity)
        local rec = P.hold
        if not rec or rec.released then
            gotoScreen("main")
            return rowsMain(pedEntity)
        end
        local rows = {}
        rows[#rows + 1] = {
            label = "Periksa Surat & Kelengkapan",
            right = rec.checked and "SELESAI" or nil, rightGood = rec.checked,
            act = function()
                if rec.checked then
                    notify("~y~[Polantas] Kendaraan ini sudah diperiksa.")
                    return
                end
                if distToEntity(pedEntity, rec.veh) > INSPECT_DIST then
                    notify("~y~[Polantas] Dekati kendaraan dulu (< " .. INSPECT_DIST .. " m).")
                    return
                end
                startTask("Memeriksa SIM / STNK...", 4000, function()
                    inspectRec(rec)
                    P.ui.open = true
                    gotoScreen("stop")
                end, "WORLD_HUMAN_CLIPBOARD")
            end,
        }
        rows[#rows + 1] = { label = "Tes Alkohol (Breath Test)",
            right = rec.alkohol and (rec.alkohol == "pos" and "POSITIF" or "NEGATIF") or nil,
            rightGood = (rec.alkohol == "neg"),
            act = function() P.ext.alcoholTest(rec, pedEntity) end }
        local _, n = pickedTotal(rec)
        rows[#rows + 1] = { label = "Buat Tilang", right = (n > 0) and (n .. " pasal") or nil,
            act = function() gotoScreen("pelanggaran") end }
        rows[#rows + 1] = { label = "Lepas (Teguran Lisan)", act = function()
            releaseRec(rec)
            P.hold = nil
            notify("~y~[Polantas] Pengemudi diberi teguran lisan dan dipersilakan jalan.")
            gotoScreen("main")
            P.ui.open = false   -- menu langsung ditutup
        end }
        local info = string.format("%s | %.0f km/j", recLabel(rec), rec.speed)
        return rows, "TILANG  " .. info
    end
    local function rowsPelanggaran(pedEntity)
        local rec = P.hold
        if not rec or rec.released then
            gotoScreen("main")
            return rowsMain(pedEntity)
        end
        local rows = {}
        for _, v in ipairs(PELANGGARAN) do
            local on = rec.picked[v.key] and true or false
            rows[#rows + 1] = {
                label = (on and "[X] " or "[  ] ") .. v.label,
                right = fmtRp(v.denda),
                act = function() rec.picked[v.key] = (not on) or nil end,
            }
        end
        local total = pickedTotal(rec)
        local function writeSlip(kind)
            local _, n = pickedTotal(rec)
            if n == 0 then
                notify("~r~[Tilang] Belum ada pelanggaran yang dipilih.")
                return
            end
            startTask("Menulis slip tilang...", 2500, function()
                if rec.released or not exists(rec.veh) then
                    notify("~y~[Tilang] Kendaraan sudah tidak ada / dilepas.")
                else
                    issueSlip(rec, kind)
                end
                P.ui.open = true
                gotoScreen("main")
            end, P.cfg.clip)
        end
        rows[#rows + 1] = { label = "Terbitkan Slip BIRU", right = fmtRp(total),
            act = function() writeSlip("biru") end }
        rows[#rows + 1] = { label = "Terbitkan Slip MERAH (sidang)",
            act = function() writeSlip("merah") end }
        return rows, "PELANGGARAN  " .. recLabel(rec)
    end
    -- Keluar dari menu Laka: kalau dibuka lewat [>] di dekat kendaraan -> tutup, kalau lewat F6 -> ke menu utama
    function P.leaveLakaMenu()
        if P.ui.lakaDirect then
            P.ui.open = false
        else
            gotoScreen("main")
        end
    end
    local function rowsLaka(pedEntity)
        local L = P.laka
        local rows = {}
        if not L then
            rows[#rows + 1] = { label = "Menunggu laporan dispatch kecelakaan...", disabled = true, act = function() end }
            rows[#rows + 1] = { label = "Kembali", act = function() gotoScreen("main") end }
            return rows, "LAKA LANTAS"
        end
        if L.phase ~= "onscene" then
            rows[#rows + 1] = { label = "Menuju TKP (GPS aktif di peta)", disabled = true, act = function() end }
            rows[#rows + 1] = { label = "Batalkan Penanganan", act = function()
                cleanupLaka()
                notify("~y~[Laka] Penanganan dibatalkan.")
                P.leaveLakaMenu()
            end }
            return rows, "LAKA: " .. L.sc.name
        end
        local qx, qy, qz = getCoords(pedEntity)
        local d = qx and dist3(qx, qy, qz, L.x, L.y, L.z) or 9999.0
        local atSite = d <= LAKA_WORK_DIST
        local D = L.done
        local farMsg = "Kamu harus berada di TKP (radius " .. LAKA_WORK_DIST .. " m)."
        local letter = (L.atFault == 1) and "A" or "B"
        rows[#rows + 1] = stepRow("1. Amankan TKP (pasang cone)", D.secured, atSite, farMsg, function()
            startTask("Mengamankan TKP...", 4000, function()
                local offs = { { -0.2, -5.0 }, { 2.8, -2.0 }, { 1.3, -7.0 },
                               { 0.0, 8.0 }, { 2.8, 8.0 }, { 1.4, 10.0 } } -- JISUNG PATCH: cone lebih dekat ke kendaraan
                for _, o in ipairs(offs) do
                    local cx, cy = offsetXY(L.x, L.y, L.h, o[1], o[2])
                    queueProp("tkp", cx, cy, L.z - 0.5)
                end
                D.secured = true
                notify("~g~[Laka] TKP diamankan, lalu lintas dialihkan.")
                P.ui.open = true
                gotoScreen("laka")
            end, P.cfg.clip)
        end)
        rows[#rows + 1] = stepRow("2. Periksa korban", D.victims, atSite and D.secured,
            atSite and "Amankan TKP dulu." or farMsg, function()
            startTask("Memeriksa kondisi korban...", 5000, function()
                D.victims = true
                if L.bState == "meninggal" then
                    notify("~y~[Laka] Pengemudi A (" .. L.sc.a[2] .. ") luka ringan. Pengemudi B ("
                        .. L.sc.b[2] .. ") MENINGGAL di tempat, jenazah perlu dievakuasi ambulans.")
                else
                    notify("~y~[Laka] Pengemudi A (" .. L.sc.a[2] .. ") luka ringan. Pengemudi B ("
                        .. L.sc.b[2] .. ") PINGSAN tidak sadarkan diri, butuh ambulans.")
                end
                P.ui.open = true
                gotoScreen("laka")
            end, "CODE_HUMAN_MEDIC_KNEEL")
        end)
        local ambLabel = "3. Panggil ambulans"
        if L.amb and not D.ambulance then ambLabel = "3. Ambulans dalam perjalanan..." end
        rows[#rows + 1] = stepRow(ambLabel, D.ambulance, D.victims and not L.amb,
            L.amb and "Ambulans sudah dipanggil, tunggu." or "Periksa korban dulu.", function()
            -- JISUNG PATCH: memanggil ambulans = animasi bicara di radio
            startTask("Memanggil ambulans lewat radio...", 3500, function()
                if P.laka ~= L or L.amb then return end
                startAmbulance(L)
                notify("~b~[Laka] Ambulans dipanggil.")
                P.ui.open = true
                gotoScreen("laka")
            end, nil, P.cfg.radioAnim)
        end)
        rows[#rows + 1] = stepRow("4. Ambil keterangan pengemudi", D.statements, atSite and D.secured,
            atSite and "Amankan TKP dulu." or farMsg, function()
            startTask("Meminta keterangan pengemudi...", 6000, function()
                D.statements = true
                if L.bState == "meninggal" then
                    notify("~y~[Laka] Pengemudi B meninggal, hanya pengemudi A yang bisa dimintai keterangan.")
                    notify("~y~[Laka] Pengemudi A mengaku tidak ingat jelas kejadiannya dan tampak gugup.")
                else
                    notify("~y~[Laka] Pengemudi A dan B saling menyalahkan. Pengemudi " .. letter
                        .. " tampak gugup dan keterangannya berubah-ubah.")
                end
                P.ui.open = true
                gotoScreen("laka")
            end, "WORLD_HUMAN_CLIPBOARD")
        end)
        rows[#rows + 1] = stepRow("5. Olah TKP (ukur & foto)", D.tkp, atSite and D.secured,
            atSite and "Amankan TKP dulu." or farMsg, function()
            startTask("Mengolah TKP (ukur, foto)...", 8000, function()
                D.tkp = true
                notify("~y~[Laka] Temuan TKP: " .. string.format(L.cause.clue, letter))
                P.ui.open = true
                gotoScreen("laka")
            end, "WORLD_HUMAN_CLIPBOARD")
        end)
        local derekLabel = "6. Panggil derek (evakuasi)"
        if L.tow and not D.derek then derekLabel = "6. Derek dalam perjalanan..." end
        rows[#rows + 1] = stepRow(derekLabel, D.derek, D.tkp and not L.tow,
            L.tow and "Derek sudah dipanggil, tunggu." or "Olah TKP dulu sebelum kendaraan dievakuasi.", function()
            -- JISUNG PATCH: memanggil derek = animasi bicara di radio
            startTask("Memanggil derek lewat radio...", 3500, function()
                if P.laka ~= L or L.tow then return end
                startLakaTow(L)
                notify("~b~[Laka] Derek dipanggil.")
                P.ui.open = true
                gotoScreen("laka")
            end, nil, P.cfg.radioAnim)
        end)
        local ready = D.victims and D.ambulance and D.statements and D.tkp and D.derek
        rows[#rows + 1] = {
            label = "7. Buat Laporan Polisi",
            disabled = not ready,
            act = function()
                if not ready then
                    notify("~y~[Laka] Selesaikan langkah 1-6 dulu.")
                    return
                end
                gotoScreen("report")
            end,
        }
        rows[#rows + 1] = { label = "Batalkan Penanganan", act = function()
            cleanupLaka()
            notify("~y~[Laka] Penanganan dibatalkan.")
            P.leaveLakaMenu()
        end }
        return rows, "LAKA: " .. L.sc.name
    end
    local function rowsReport()
        local rows = {}
        rows[#rows + 1] = { label = "Pengemudi A lalai", act = function() submitReport(1) end }
        rows[#rows + 1] = { label = "Pengemudi B lalai", act = function() submitReport(2) end }
        rows[#rows + 1] = { label = "Kembali", act = function() gotoScreen("laka") end }
        return rows, "KESIMPULAN LAPORAN"
    end
    local function buildScreen(pedEntity)
        local s = P.ui.screen
        if s:sub(1, 4) == "pdh_" then return P.pdhRows(pedEntity, s) end
        if s == "queue" then return rowsQueue(pedEntity) end
        if s == "stop" then return rowsStop(pedEntity) end
        if s == "pelanggaran" then return rowsPelanggaran(pedEntity) end
        if s == "laka" then return rowsLaka(pedEntity) end
        if s == "report" then return rowsReport() end
        return rowsMain(pedEntity)
    end
    local BACK_OF = { queue = "main", stop = "main", pelanggaran = "stop", laka = "main", report = "laka" }
    ----------------------------------------------------------------
    -- RESET & TICK POLANTAS
    ----------------------------------------------------------------
    -- Pemain jalan kaki di sekitar kendaraan / TKP kecelakaan (siap buka menu Laka dengan [>])
    function P.findNearLaka(pedEntity)
        local LAKA_PROMPT_DIST = 10.0   -- jarak ke kendaraan/TKP buat muncul petunjuk [>] MENU LAKA
        local L = P.laka
        if not L or L.phase ~= "onscene" then return nil end
        if truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false)) then return nil end
        local px, py, pz = getCoords(pedEntity)
        if not px then return nil end
        if dist3(px, py, pz, L.x, L.y, L.z) <= LAKA_PROMPT_DIST then return L end
        for _, v in ipairs(L.veh) do
            if exists(v) and distToEntity(pedEntity, v) <= LAKA_PROMPT_DIST then return L end
        end
        return nil
    end
    -- Matikan HP (panah atas / INPUT_PHONE = 27) selama proses tilang
    local function blockPhone()
        ncall("DISABLE_CONTROL_ACTION", 0, CTRL_UP, true)
        ncall("DISABLE_CONTROL_ACTION", 0, 27, true)
    end
    -- Selama MENU apa pun terbuka (menu duty, Polantas, PDH): panah atas tidak membuka HP dan
    -- tombol pukul (bulat / B di controller, tombol serang di keyboard) dimatikan.
    --   172 = panah atas (HP), 27 = buka HP
    --   140/141/142 = serangan jarak dekat (pukul), 263/264 = melee attack 1/2, 24/257 = serang
    -- (disimpan di P, BUKAN local: batas Lua 200 variabel local level atas sudah penuh)
    P.MENU_BLOCK_CONTROLS = { 172, 27, 24, 257, 140, 141, 142, 263, 264 }
    function P.blockMenuKeys()
        for _, c in ipairs(P.MENU_BLOCK_CONTROLS) do
            ncall("DISABLE_CONTROL_ACTION", 0, c, true)
        end
    end
    -- Animasi pegang clipboard selama menu tilang (stop / pelanggaran) terbuka.
    -- Saat progress "Periksa SIM/STNK" jalan, animasinya diambil alih startTask,
    -- lalu dipasang lagi setelah menu tilang terbuka kembali.
    local function clipboardTick(pedEntity)
        if P.task then
            P.clipOn = false
            return
        end
        -- clipboard dipegang selama menu tilang (stop / pelanggaran) atau menu Laka (di TKP) terbuka
        local want = false
        -- JISUNG PATCH: selama proses tilang berjalan (kendaraan ditahan & belum diterbitkan/dilepas),
        -- animasi clipboard terus dipegang, walau menu tilang ditutup/disembunyikan.
        local hh = P.hold
        if hh ~= nil and not hh.released and exists(hh.veh)
            and not truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false))
            and distToEntity(pedEntity, hh.veh) <= 15.0 then
            want = true
        elseif P.ui.open and not truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false)) then
            local sc = P.ui.screen
            if sc == "stop" or sc == "pelanggaran" then
                local h = P.hold
                want = (h ~= nil) and not h.released
            -- menu "laka" / "report": TANPA animasi clipboard supaya pemain tetap bisa berjalan
            elseif sc == "pdh_spkt" then
                want = (P.pdh.spkt ~= nil) and P.pdh.spkt.phase == "present"
            elseif sc == "pdh_kasus" then
                want = (P.pdh.kas ~= nil) and P.pdh.kas.phase == "onscene" and P.pdh.kas.calm == true
            end
        end
        local t = now()
        if want then
            if not P.clipOn then
                P.clipOn = true
                P.clipCheckAt = t + 1500
                ncall("TASK_START_SCENARIO_IN_PLACE", pedEntity, P.cfg.clip, 0, true)
            elseif t >= P.clipCheckAt then
                -- animasi bisa putus kalau pemain bergerak: pasang lagi (hanya kalau native-nya ada)
                P.clipCheckAt = t + 1500
                if N.IS_PED_USING_ANY_SCENARIO and not truthy(ncall("IS_PED_USING_ANY_SCENARIO", pedEntity))
                    and (tonumber(ncall("GET_ENTITY_SPEED", pedEntity)) or 0.0) < 0.6 then   -- JISUNG PATCH: pasang lagi hanya kalau pemain diam
                    ncall("TASK_START_SCENARIO_IN_PLACE", pedEntity, P.cfg.clip, 0, true)
                end
            end
        elseif P.clipOn then
            P.clipOn = false
            ncall("CLEAR_PED_TASKS", pedEntity)
        end
    end
    ----------------------------------------------------------------
    -- FITUR POLISI PDH & PDL (bukan lalu lintas)
    --   PDH (s_m_y_cop_01, dinas harian):
    --     - Pelayanan SPKT          -> warga pelapor otomatis muncul di loket (koordinat tetap,
    --                                  P.pdh.cfg.spktPos); berdiri di marker SPKT (spktMenuPos), tekan [>].
    --                                  Hanya 2 laporan:
    --                                  1) KEHILANGAN KENDARAAN -> lacak blip di peta, kejar,
    --                                     borgol pelaku, amankan kendaraan (derek)
    --                                  2) PENJUALAN NARKOBA -> transaksi di area kumuh / gang:
    --                                     periksa, kejar, borgol, amankan barang bukti
    --   PDL (s_m_y_sheriff_01, dinas lapangan):
    --     - Patroli Dialogis/Sambang -> titik patroli, penyuluhan warga (Binmas)
    --     - Gangguan Kamtibmas       -> keributan warga (mediasi / amankan / teguran)
    -- Semua state ada di P.pdh (tidak menambah variabel local level atas).
    ----------------------------------------------------------------
    P.pdh = {
        stats   = { patroli = 0, spkt = 0, kamtibmas = 0, tawuran = 0, curanmor = 0, barang = 0, narkoba = 0 },
        patrol  = nil,     -- { pts = {...}, idx, visited }
        spkt    = nil,     -- layanan SPKT yang sedang berjalan
        kas     = nil,     -- kasus keributan yang sedang ditangani
        spawn   = nil,     -- antrian pembuatan ped (non-blocking)
        leave   = {},      -- ped yang berjalan pergi, dihilangkan kalau sudah jauh
        arrests = {},      -- pelaku diborgol yang menunggu / naik mobil polisi (jemputan Polsek)
        pending = false,   -- ada panggilan dispatch yang belum diterima
        theft   = nil,     -- tugas kendaraan hilang (curanmor) yang sedang berjalan
        spktNextAt = 0,    -- jadwal warga pelapor SPKT berikutnya
        find    = nil,     -- tugas lanjutan: cari barang hilang (dari laporan kehilangan)
        dealer  = nil,     -- tugas lanjutan: selidiki penjual narkoba (dari laporan warga)
        nextAt  = 0,
        leaveAt = 0,
        cfg = {
            autoDispatch = true,      -- panggilan keributan otomatis dari dispatch
            autoMinMs    = 150000,
            autoMaxMs    = 300000,
            patrolPoints = 3,         -- jumlah titik per patroli
            patrolMin    = 50.0,      -- jarak titik patroli dari posisimu (m)
            patrolMax    = 90.0,
            patrolStopMs = 1000,      -- berhenti selama ini di titik kuning -> sambang otomatis
            patrolReach  = 6.0,       -- harus sedekat ini ke titik buat sambang
            workDist     = 30.0,      -- harus di dalam radius ini buat kerja di lokasi keributan
            promptDist   = 10.0,      -- jarak muncul petunjuk [>] di lokasi kasus
            wargaDist    = 8.0,       -- jarak maks. ke warga pelapor
            spawnAhead   = 22.0,      -- keributan muncul sejauh ini di depanmu
            modelTimeout = 6000,
            idle         = "WORLD_HUMAN_STAND_IMPATIENT",
            fightAll     = true,      -- true = SEMUA jenis keributan berupa baku hantam; false = hanya yg fight=true
            fightCheckMs = 1500,      -- cek berkala: warga yang berhenti berkelahi disuruh berkelahi lagi
            blipRadius   = 60.0,      -- radius area keributan di peta
            -- Laporan keributan (dispatch): lokasi ditandai di peta, warga muncul saat kamu mendekat
            dispatchMin  = 150.0,     -- jarak lokasi laporan dari posisimu (m)
            dispatchMax  = 450.0,
            kasSpawnDist = 80.0,      -- warga muncul begitu kamu sedekat ini dari lokasi
            -- Patroli: tawuran acak di titik patroli
            tawuranChance    = 0.35,   -- peluang sebuah titik patroli sedang ada tawuran (0.0 - 1.0)
            tawuranPedsMin   = 8,      -- jumlah warga tawuran (acak antara min - max), dua kubu saling serang
            tawuranPedsMax   = 10,
            tawuranNeedSpot  = true,   -- true = tawuran HANYA di tawuranSpots (kalau tak ada yang dekat -> titik biasa)
            tawuranSpotMin   = 100.0,  -- lokasi tawuran dipilih yang jaraknya dari posisimu antara min - max (m)
            tawuranSpotMax   = 900.0,
            -- Lokasi sepi untuk tawuran. KOORDINAT INI PERKIRAAN -- cek di game & ganti sesuai peta servermu.
            tawuranSpots = {
                { x = -1113.0, y = -1182.0, z = 3.0,  name = "Kolong Jembatan Kanal" },
                { x =   156.0, y = -1590.0, z = 29.5, name = "Kolong Flyover Strawberry" },
                { x =   440.0, y = -1770.0, z = 28.8, name = "Kolong Tol Rancho" },
                { x =  1075.0, y = -2440.0, z = 28.5, name = "Kolong Jembatan Sungai" },
            },
            tawuranSpawnDist = 75.0,   -- tawuran muncul begitu kamu sedekat ini dari titik
            tawuranArea      = 40.0,   -- radius area merah di peta
            -- Amankan ke Polsek
            cuffCopAnim  = { "mp_arresting", "a_uncuff", 1 },  -- animasi polisi saat memborgol { dict, anim, flag }
            cuffDict     = "mp_arresting",   -- animasi pelaku: tangan di belakang (diborgol)
            cuffAnim     = "idle",
            carModel     = "police2",         -- mobil penjemput
            copModel     = "s_m_y_sheriff_01",   -- sopir mobil penjemput
            carSpawnDist = 50.0,             -- mobil muncul sejauh ini dari lokasi
            carArriveMs  = 60000,            -- batas waktu mobil menuju lokasi
            carDriveMode = 786468,           -- menyalip / menerobos lalu lintas
            carSpeed     = 20.0,             -- m/s
            carBoardMs   = 9000,             -- batas waktu pelaku naik mobil
            carLeaveMinMs = 3000,
            carLeaveMaxMs = 120000,
            carFarDist   = 120.0,            -- mobil dihilangkan kalau sudah sejauh ini dari pemain
            -- Kendaraan hilang (laporan warga di SPKT -> lacak blip -> kejar -> borgol -> amankan)
            theftDistMin   = 300.0,    -- titik terakhir kendaraan terlihat, jaraknya dari posisimu (m)
            theftDistMax   = 600.0,
            theftAreaR     = 100.0,    -- radius area pencarian di peta (sebelum kendaraan terlihat)
            theftSpawnDist = 220.0,    -- kendaraan muncul begitu kamu sedekat ini dari titik laporan
            theftPedModel  = "a_m_y_soucent_01",   -- model pelaku
            theftCruise    = 14.0,     -- kecepatan pelaku sebelum sadar dikejar (m/s)
            theftFlee      = 30.0,     -- kecepatan pelaku saat kabur (m/s)
            theftDriveMode = 786468,   -- menyalip / menerobos lalu lintas
            theftAlertDist = 90.0,     -- pelaku sadar dikejar kalau kamu sedekat ini
            theftCatchDist = 14.0,     -- jarak "menempel" ke kendaraan pelaku
            theftCatchMs   = 12000,    -- menempel selama ini -> pelaku terdesak & berhenti
            theftStuckMs   = 3000,     -- kendaraan pelaku macet/terjepit selama ini (kamu dekat) -> berhenti
            theftHuntMaxMs = 600000,   -- batas waktu pengejaran sejak kendaraan terlihat (10 menit)
            theftCuffDist  = 3.0,      -- jarak ke pelaku buat memborgol
            theftCarDist   = 6.0,      -- jarak ke kendaraan buat mengamankan
            theftBlipMs    = 500,      -- blip kendaraan diperbarui tiap ini
            handsUpDict    = "missminuteman_1ig_2",   -- animasi pelaku menyerah (tangan di atas)
            handsUpAnim    = "handsup_base",
            -- Tugas lanjutan setelah laporan warga selesai
            findDistMin      = 150.0,   -- lokasi barang hilang, jaraknya dari posisimu (m)
            findDistMax      = 400.0,
            findAreaR        = 60.0,    -- radius area pencarian di peta
            findNearDist     = 40.0,    -- sedekat ini -> mulai fase cari (marker biru muncul)
            findReach        = 3.0,     -- harus sedekat ini ke marker buat mencari
            findSearchMs     = 6000,
            findHandoverDist = 15.0,    -- serahkan barang: cukup kembali ke dekat Polsek
            dealDistMin      = 200.0,   -- lokasi laporan penjual narkoba, jaraknya dari posisimu (m)
            dealDistMax      = 500.0,
            dealAreaR        = 70.0,
            dealSpawnDist    = 90.0,    -- terlapor muncul begitu kamu sedekat ini
            dealPedModel     = "a_m_y_soucent_01",
            dealPromptDist   = 3.5,     -- jarak buat memeriksa terlapor
            dealFleeChance   = 0.6,     -- peluang terlapor kabur saat diperiksa (0.0 - 1.0)
            dealFleeMs       = 14000,   -- kabur selama ini lalu kehabisan tenaga & menyerah
            dealCatchDist    = 3.0,     -- tersusul sedekat ini -> langsung menyerah
            aimSurrender     = true,    -- TODONG: arahkan senjata ke NPC yang kabur -> NPC berhenti & angkat tangan
            aimDist          = 30.0,    -- jarak maksimal todong masih efektif (m)
            aimHoldMs        = 500,     -- senjata harus terus diarahkan selama ini (ms) sebelum NPC tunduk
            dealLostDist     = 150.0,   -- terlalu jauh -> terlapor lolos, tugas gagal
            dealCuffDist     = 3.0,
            dealBuyerFleeDist = 14.0,   -- pembeli kabur kalau kamu sedekat ini
            dealAnimDict     = "mp_common",       -- animasi transaksi (serah-terima)
            dealAnimA        = "givetake1_a",     -- penjual
            dealAnimB        = "givetake1_b",     -- pembeli
            -- Lokasi transaksi narkoba: area kumuh / gang / kolong. Dipilih yang jaraknya >= dealDistMin.
            -- KOORDINAT INI PERKIRAAN -- cek di game & ganti sesuai peta servermu. (h = arah hadap, opsional)
            dealSpots = {
                { x =  126.0, y = -1930.0, z = 21.4, name = "Gang Grove Street" },
                { x =  -1113.0, y = -1182.0, z = 3.0,  name = "Gang Kolong Jembatan Kanal" },
                { x =   156.0, y = -1590.0, z = 29.5, name = "Gang Kolong Flyover Strawberry" },
                { x =   440.0, y = -1770.0, z = 28.8, name = "Permukiman Kumuh Rancho" },
                { x =  1075.0, y = -2440.0, z = 28.5, name = "Kolong Jembatan Sungai" },
            },
            -- Laporan SPKT: marker menu SPKT di spktMenuPos, warga pelapor SELALU muncul di spktPos (otomatis)
            spktAuto         = true,
            spktMenuPos      = { x = 440.27701, y = -978.76434, z = 30.68965 },   -- berdiri di marker, tekan [>]
            spktMenuDist     = 1.5,      -- jarak ke marker buat bisa tekan [>]
            spktPos          = { x = 439.82269, y = -981.69403, z = 30.68965, h = 358.8 },   -- posisi & hadap pelapor
            spktAutoMinMs    = 30000,   -- jeda antar warga pelapor (acak min - max)
            spktAutoMaxMs    = 90000,
            spktSpawnDist    = 90.0,    -- warga muncul begitu kamu sedekat ini dari loket
        },
    }
    P.pdh.PEDS = { "a_m_y_business_01", "a_f_y_business_01", "a_m_y_hipster_01", "a_f_y_hipster_01" }
    P.pdh.SPOTS = {
        { "Pos Ronda Warga",  "Warga diimbau aktif ronda malam dan segera lapor bila ada orang mencurigakan." },
        { "Pasar / Pertokoan", "Pedagang diingatkan menjaga barang dan mewaspadai copet." },
        { "Permukiman",       "Warga diimbau waspada curanmor: kunci ganda dan jangan parkir sembarangan." },
        { "Sekolah",          "Siswa diberi penyuluhan tertib berlalu lintas dan anti tawuran." },
        { "Taman Kota",       "Pengunjung diingatkan menjaga barang bawaan dan tidak membawa barang berharga." },
    }
    -- Kendaraan curian (curanmor). model = model bawaan GTA V; label = jenis yang dilaporkan.
    P.pdh.THEFT_VEHS = {
        { model = "asea",    label = "Sedan Asea" },
        { model = "premier", label = "Sedan Premier" },
        { model = "sultan",  label = "Sedan Sultan" },
        { model = "blista",  label = "Hatchback Blista" },
        { model = "bison",   label = "Pick-up Bison" },
        { model = "faggio",  label = "Motor Matic Faggio" },
    }
    -- { nama warna di laporan, id warna GTA }
    P.pdh.THEFT_COLOURS = {
        { "hitam", 0 }, { "silver", 4 }, { "merah", 27 },
        { "biru", 64 }, { "putih", 111 }, { "kuning", 88 },
    }
    -- kode wilayah plat nomor (plat GTA maksimal 8 karakter)
    P.pdh.THEFT_AREAS = { "B", "D", "H", "F", "R", "AD", "AA" }
    -- kind = "kehilangan" -> Surat Tanda Terima Laporan Kehilangan (STTLK), bukan pidana
    -- kind = "pidana"     -> Laporan Polisi (LP), ada unsur pidana (pencurian / penipuan)
    P.pdh.REPORTS = {
        -- 1) kehilangan kendaraan -> STTLK, setelah selesai: tugas lacak & kejar pelaku
        { t = "Kendaraan hilang dari halaman parkir",              kind = "kehilangan", vehicle = true },
        -- 2) penjualan narkoba -> Laporan Polisi, setelah selesai: tugas selidiki & tangkap terlapor
        { t = "Warga melapor ada transaksi narkoba di gang / permukiman kumuh", kind = "pidana", task = "jual" },
    }
    P.pdh.KAS_TYPES = {
        { name = "Cekcok mulut soal parkir", right = "mediasi",
          cond = "Tidak ada korban luka. Kedua pihak hanya adu mulut.",
          stmt = "Keduanya salah paham soal parkir, tidak ada korban, dan mau berdamai." },
        { name = "Perkelahian warga", right = "amankan", fight = true,
          cond = "Salah satu pihak memar di wajah karena dipukul.",
          stmt = "Ada korban luka akibat pemukulan dan korban ingin memproses secara hukum (Ps.351 KUHP)." },
        { name = "Warga mabuk membuat gaduh", right = "teguran",
          cond = "Tidak ada korban luka. Satu orang tampak mabuk dan berteriak-teriak.",
          stmt = "Hanya membuat gaduh, tidak ada korban, dan tidak ada yang mau melapor." },
    }
    function P.pdhDocNo(prefix)
        local mm, yy = 9, 2026
        pcall(function()
            if os and os.date then
                mm = tonumber(os.date("%m")) or mm
                yy = tonumber(os.date("%Y")) or yy
            end
        end)
        local rom = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII" }
        return string.format("%s/%d/%s/%d/SPKT", prefix, math.random(100, 999), rom[mm] or "IX", yy)
    end
    -- "pdh" = SPKT (pelayanan), "pdl" = lapangan (patroli dialogis + gangguan kamtibmas)
    function P.pdhMode()
        local m = POLICE_MODELS[state.appliedIndex or 0]
        if m and m.pdl then return "pdl" end
        return "pdh"
    end
    function P.pdhBack()
        if P.ui.lakaDirect then
            P.ui.open = false
        else
            gotoScreen("pdh_main")
        end
    end
    ----------------------------------------------------------------
    -- PED: pembuatan non-blocking & pelepasan
    ----------------------------------------------------------------
    function P.pdhMakePed(hash, x, y, z, h, scenario)
        local p = ncall("CREATE_PED", 5, hash, x, y, z + 1.0, h, false, false)
        if type(p) ~= "number" or p == 0 then return nil end
        ncall("SET_ENTITY_AS_MISSION_ENTITY", p, true, true)
        ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", p, true)
        if scenario then ncall("TASK_START_SCENARIO_IN_PLACE", p, scenario, 0, true) end
        return p
    end
    function P.pdhBeginSpawn(kind, x, y, z, h)
        local job = { kind = kind, x = x, y = y, z = z, h = h, reqAt = now(), hashes = {} }
        local n = 1
        if kind == "kas" then
            n = 2
        elseif kind == "taw" then
            local c = P.pdh.cfg
            n = math.random(c.tawuranPedsMin, c.tawuranPedsMax)
        end
        job.pedHashes = {}
        local seen = {}
        for _ = 1, n do
            local hs = ncall("GET_HASH_KEY", P.pdh.PEDS[math.random(#P.pdh.PEDS)])
            if type(hs) == "number" and hs ~= 0 then
                job.pedHashes[#job.pedHashes + 1] = hs
                -- tawuran: model unik saja yang diminta (jumlah ped banyak)
                if kind ~= "taw" or not seen[hs] then
                    seen[hs] = true
                    job.hashes[#job.hashes + 1] = hs
                end
            end
        end
        if #job.pedHashes < n then return false end
        P.pdh.spawn = job
        return true
    end
    function P.pdhSpawnWarga(job)
        local S = P.pdh.spkt
        if not S then return end
        local p = P.pdhMakePed(job.hashes[1], job.x, job.y, job.z, job.h, P.pdh.cfg.idle)
        if not p then
            notify("~r~[SPKT] Gagal membuat warga pelapor, dibatalkan.")
            P.pdh.spkt = nil
            return
        end
        S.ped, S.phase = p, "present"
        notify("~b~[SPKT] Warga pelapor sudah di loket SPKT. Berdiri di marker SPKT, tekan [>] untuk melayani.")
    end
    function P.pdhSpawnKas(job)
        local K = P.pdh.kas
        if not K then return end
        local ax, ay = offsetXY(job.x, job.y, job.h, -0.7, 0.0)
        local bx, by = offsetXY(job.x, job.y, job.h,  0.7, 0.0)
        local fight = P.pdh.cfg.fightAll or K.ty.fight
        local idle  = (not fight) and P.pdh.cfg.idle or nil   -- yang berkelahi tidak diberi animasi diam
        local a = P.pdhMakePed(job.hashes[1], ax, ay, job.z, (job.h - 90.0) % 360.0, idle)
        local b = P.pdhMakePed(job.hashes[2], bx, by, job.z, (job.h + 90.0) % 360.0, idle)
        if not (a and b) then
            if a then killEntity(a) end
            if b then killEntity(b) end
            notify("~r~[Kamtibmas] Gagal membuat warga di lokasi, dibatalkan.")
            P.pdh.kas = nil
            return
        end
        K.peds, K.phase = { a, b }, "onscene"
        K.calm = not fight
        if fight then
            P.pdhFightStart(K)
            notify("~r~[Kamtibmas] Tiba di lokasi: " .. K.ty.name .. ". Warga sedang BERKELAHI!")
            notify("~r~[Kamtibmas] Dekati & buka F6 > Gangguan Kamtibmas untuk menghentikan.")
        else
            notify("~r~[Kamtibmas] Tiba di lokasi: " .. K.ty.name .. ". Buka F6 > Gangguan Kamtibmas.")
        end
    end
    -- Warga berkelahi: kebal (tidak bisa mati), tidak kabur, saling serang terus
    function P.pdhFightStart(K)
        local a, b = K.peds[1], K.peds[2]
        for _, p in ipairs(K.peds) do
            ncall("SET_ENTITY_INVINCIBLE", p, true)
            ncall("SET_PED_DIES_WHEN_INJURED", p, false)
            ncall("SET_PED_COMBAT_ATTRIBUTES", p, 46, true)   -- selalu melawan
            ncall("SET_PED_COMBAT_ATTRIBUTES", p, 5, true)    -- melawan walau lawan bersenjata
            ncall("SET_PED_FLEE_ATTRIBUTES", p, 0, false)     -- jangan kabur
        end
        ncall("TASK_COMBAT_PED", a, b, 0, 16)
        ncall("TASK_COMBAT_PED", b, a, 0, 16)
        pcall(P.live.requestBackup, "scene", nil, nil, nil, ped())   -- JISUNG PATCH: unit bantuan
        K.fightAt = now() + P.pdh.cfg.fightCheckMs
    end
    -- Polisi menghentikan keributan: warga berhenti berkelahi & berdiri tenang
    function P.pdhCalmKas(K)
        K.calm = true
        for _, p in ipairs(K.peds or {}) do
            if exists(p) then
                ncall("CLEAR_PED_TASKS", p)
                ncall("TASK_START_SCENARIO_IN_PLACE", p, P.pdh.cfg.idle, 0, true)
            end
        end
    end
    -- Jaga supaya warga terus berkelahi (bangun dari ragdoll -> lanjut berkelahi, HP tidak habis)
    function P.pdhKasFightTick()
        local K = P.pdh.kas
        if not K or K.phase ~= "onscene" or K.calm or not K.peds then return end
        local t = now()
        if t < (K.fightAt or 0) then return end
        K.fightAt = t + P.pdh.cfg.fightCheckMs
        local a, b = K.peds[1], K.peds[2]
        if not (exists(a) and exists(b)) then return end
        for i, p in ipairs({ a, b }) do
            local other = (i == 1) and b or a
            local hp = ncall("GET_ENTITY_HEALTH", p)
            if type(hp) == "number" and hp < 150 then
                ncall("SET_ENTITY_HEALTH", p, 200, 0)
            end
            if not truthy(ncall("IS_PED_RAGDOLL", p)) and not truthy(ncall("IS_PED_IN_COMBAT", p, other)) then
                ncall("TASK_COMBAT_PED", p, other, 0, 16)
            end
        end
    end
    -- Blip lokasi keributan di peta (berkedip merah + area), hilang saat kasus selesai/dibatalkan
    function P.pdhKasBlipTick()
        local D = P.pdh
        local K = D.kas
        if K then
            if D.kasBlipFor ~= K then
                local t = now()
                if t < (D.kasBlipAt or 0) then return end
                D.kasBlipAt = t + 1000
                local b = ensureBlip("pdhKasBlip", K.x, K.y, K.z, 1, 1, "Keributan Warga")
                if not b then return end
                ncall("SET_BLIP_SCALE", b, 1.0)
                ncall("SET_BLIP_FLASHES", b, true)
                if K.phase == "dispatch" then
                    ncall("SET_BLIP_ROUTE", b, true)
                    D.kasRoute = true
                end
                local a = ensureAreaBlip("pdhKasArea", K.x, K.y, K.z, D.cfg.blipRadius, 1)
                if a then ncall("SET_BLIP_FLASHES", a, true) end
                D.kasBlipFor = K
            end
            -- sudah tiba di lokasi: GPS dimatikan
            if D.kasRoute and K.phase ~= "dispatch" then
                D.kasRoute = false
                if Polisi.pdhKasBlip then ncall("SET_BLIP_ROUTE", Polisi.pdhKasBlip, false) end
            end
        elseif D.kasBlipFor then
            D.kasRoute = false
            D.kasBlipFor = nil
            hideBlip("pdhKasBlip")
            hideBlip("pdhKasArea")
        end
    end
    ----------------------------------------------------------------
    -- AMANKAN KE POLSEK: polisi memborgol -> pelaku diborgol -> tunggu mobil polisi -> dijemput
    ----------------------------------------------------------------
    function P.pdhArrestCleanup(J)
        for _, p in ipairs(J.peds) do
            if exists(p) then killEntity(p) end
        end
        if J.drv and exists(J.drv) then killEntity(J.drv) end
        if J.veh and exists(J.veh) then killEntity(J.veh) end
    end
    function P.pdhArrestFallback(J, reason)
        if reason then notify("~y~[Polsek] " .. reason) end
        P.pdhArrestCleanup(J)
        J.done = true
        notify("~g~[Polsek] Pelaku sudah dibawa ke Polsek.")
    end
    function P.pdhStartArrest(K)
        local c = P.pdh.cfg
        local J = {
            peds = {}, phase = "load", phaseAt = now(), at = now(),
            x = K.x, y = K.y, z = K.z, h = K.h or 0.0,
            hV = ncall("GET_HASH_KEY", c.carModel),
            hD = ncall("GET_HASH_KEY", c.copModel),
        }
        for _, p in ipairs(K.peds or {}) do
            if exists(p) then J.peds[#J.peds + 1] = p end
        end
        P.pdh.arrests[#P.pdh.arrests + 1] = J
    end
    -- tangan pelaku di belakang punggung (diborgol)
    function P.pdhApplyCuffs(J)
        local c = P.pdh.cfg
        for _, p in ipairs(J.peds) do
            if exists(p) then
                ncall("CLEAR_PED_TASKS", p)
                ncall("SET_ENABLE_HANDCUFFS", p, true)
                ncall("TASK_PLAY_ANIM", p, c.cuffDict, c.cuffAnim, 8.0, -8.0, -1, 49, 0.0, false, false, false)
            end
        end
        J.cuffed = true
    end
    function P.pdhArrestTarget(J)
        for _, p in ipairs(J.peds) do
            if exists(p) then
                local x, y, z = getCoords(p)
                if x then return x, y, z end
            end
        end
        return J.x, J.y, J.z
    end
    function P.pdhArrestDrive(J)
        local tx, ty, tz = P.pdhArrestTarget(J)
        ncall("TASK_VEHICLE_DRIVE_TO_COORD_LONGRANGE", J.drv, J.veh, tx, ty, tz,
            P.pdh.cfg.carSpeed, P.pdh.cfg.carDriveMode, 8.0)
        J.taskAt = now()
    end
    function P.pdhArrestStep(J, t)
        local c = P.pdh.cfg
        -- 1) borgol dipasang begitu animasi siap (kalau gagal dimuat, dilewati)
        if not J.cuffed then
            ncall("REQUEST_ANIM_DICT", c.cuffDict)
            if truthy(ncall("HAS_ANIM_DICT_LOADED", c.cuffDict)) then
                P.pdhApplyCuffs(J)
            elseif t - J.at > 4000 then
                J.cuffed = true
            end
        end
        -- semua pelaku hilang (mis. dihapus game) -> bersihkan
        if J.phase ~= "leaving" then
            local alive = 0
            for _, p in ipairs(J.peds) do
                if exists(p) then alive = alive + 1 end
            end
            if alive == 0 then
                P.pdhArrestCleanup(J)
                J.done = true
                return
            end
        end
        -- 2) mobil polisi dibuat bertahap (mobil -> sopir -> pengaturan -> jalan)
        if J.phase == "load" then
            if not J.sub then
                if type(J.hV) ~= "number" or J.hV == 0 or type(J.hD) ~= "number" or J.hD == 0 then
                    P.pdhArrestFallback(J, "Model mobil polisi tidak ditemukan.")
                    return
                end
                ncall("REQUEST_MODEL", J.hV)
                ncall("REQUEST_MODEL", J.hD)
                if not (truthy(ncall("HAS_MODEL_LOADED", J.hV)) and truthy(ncall("HAS_MODEL_LOADED", J.hD))) then
                    if t - J.phaseAt > c.modelTimeout then
                        P.pdhArrestFallback(J, "Model mobil polisi gagal dimuat.")
                    end
                    return
                end
                local sx, sy = offsetXY(J.x, J.y, J.h, 0.0, c.carSpawnDist)
                local veh = ncall("CREATE_VEHICLE", J.hV, sx, sy, J.z + 1.0, (J.h + 180.0) % 360.0, false, false, false)
                if type(veh) ~= "number" or veh == 0 then
                    P.pdhArrestFallback(J, "Gagal membuat mobil polisi.")
                    return
                end
                J.veh, J.sub = veh, 1
                return
            end
            if not exists(J.veh) then P.pdhArrestFallback(J, "Mobil polisi hilang.") return end
            if J.sub == 1 then
                ncall("SET_VEHICLE_ON_GROUND_PROPERLY", J.veh)
                ncall("SET_ENTITY_AS_MISSION_ENTITY", J.veh, true, true)
                local drv = ncall("CREATE_PED_INSIDE_VEHICLE", J.veh, 4, J.hD, -1, false, false)
                if type(drv) ~= "number" or drv == 0 then
                    P.pdhArrestFallback(J, "Gagal membuat sopir mobil polisi.")
                    return
                end
                J.drv, J.sub = drv, 2
                return
            end
            if not exists(J.drv) then P.pdhArrestFallback(J, "Sopir mobil polisi hilang.") return end
            if J.sub == 2 then
                ncall("SET_ENTITY_AS_MISSION_ENTITY", J.drv, true, true)
                ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", J.drv, true)
                ncall("SET_VEHICLE_ENGINE_ON", J.veh, true, true, false)
                ncall("SET_VEHICLE_SIREN", J.veh, true)
                ncall("SET_DRIVER_ABILITY", J.drv, 1.0)
                ncall("SET_DRIVER_AGGRESSIVENESS", J.drv, 1.0)
                ncall("SET_MODEL_AS_NO_LONGER_NEEDED", J.hV)
                ncall("SET_MODEL_AS_NO_LONGER_NEEDED", J.hD)
                J.sub = 3
                return
            end
            P.pdhArrestDrive(J)
            J.phase, J.phaseAt = "approach", t
            notify("~b~[Polsek] Mobil polisi sedang menuju lokasi untuk menjemput pelaku.")
            return
        end
        if not (exists(J.veh) and exists(J.drv)) then
            P.pdhArrestFallback(J, "Mobil polisi hilang.")
            return
        end
        -- 3) mobil menuju lokasi
        if J.phase == "approach" then
            if t - (J.taskAt or 0) > 10000 then P.pdhArrestDrive(J) end
            local tx, ty, tz = P.pdhArrestTarget(J)
            local vx, vy, vz = getCoords(J.veh)
            local d = vx and dist3(vx, vy, vz, tx, ty, tz) or 9999.0
            if d <= 15.0 or t - J.phaseAt > c.carArriveMs then
                ncall("TASK_VEHICLE_TEMP_ACTION", J.drv, J.veh, 27, 12000)
                ncall("SET_VEHICLE_HANDBRAKE", J.veh, true)
                ncall("SET_VEHICLE_DOOR_OPEN", J.veh, 2, false, false)   -- pintu belakang
                ncall("SET_VEHICLE_DOOR_OPEN", J.veh, 3, false, false)
                for i, p in ipairs(J.peds) do
                    if exists(p) then
                        ncall("CLEAR_PED_TASKS", p)
                        ncall("TASK_ENTER_VEHICLE", p, J.veh, 9000, i, 1.0, 1, 0)   -- kursi belakang 1 & 2
                    end
                end
                J.phase, J.phaseAt = "boarding", t
                notify("~b~[Polsek] Mobil polisi tiba. Pelaku dinaikkan ke mobil...")
            end
            return
        end
        -- 4) pelaku naik (kalau macet, dimasukkan paksa)
        if J.phase == "boarding" then
            local all = true
            for _, p in ipairs(J.peds) do
                if exists(p) and not truthy(ncall("IS_PED_IN_VEHICLE", p, J.veh, false)) then all = false end
            end
            if all or t - J.phaseAt > c.carBoardMs then
                for i, p in ipairs(J.peds) do
                    if exists(p) and not truthy(ncall("IS_PED_IN_VEHICLE", p, J.veh, false)) then
                        ncall("SET_PED_INTO_VEHICLE", p, J.veh, i)
                    end
                end
                ncall("SET_VEHICLE_DOOR_SHUT", J.veh, 2, false)
                ncall("SET_VEHICLE_DOOR_SHUT", J.veh, 3, false)
                ncall("SET_VEHICLE_HANDBRAKE", J.veh, false)
                ncall("TASK_VEHICLE_DRIVE_WANDER", J.drv, J.veh, c.carSpeed, c.carDriveMode)
                ncall("SET_PED_KEEP_TASK", J.drv, true)
                J.phase, J.phaseAt = "leaving", t
                notify("~g~[Polsek] Pelaku dibawa ke Polsek untuk dibuatkan BAP.")
            end
            return
        end
        -- 5) mobil pergi; dihilangkan kalau sudah jauh dari pemain
        if J.phase == "leaving" then
            local elapsed = t - J.phaseAt
            local me = ped()
            local far = me and distToEntity(me, J.veh) > c.carFarDist
            if (elapsed > c.carLeaveMinMs and far) or elapsed > c.carLeaveMaxMs then
                P.pdhArrestCleanup(J)
                J.done = true
            end
        end
    end
    function P.pdhArrestTick()
        local D = P.pdh
        if #D.arrests == 0 then return end
        local t = now()
        if t < (D.arrestAt or 0) then return end
        D.arrestAt = t + 500
        for i = #D.arrests, 1, -1 do
            local J = D.arrests[i]
            P.pdhArrestStep(J, t)
            if J.done then table.remove(D.arrests, i) end
        end
    end
    ----------------------------------------------------------------
    -- TAWURAN DI TITIK PATROLI (acak) -- harus dibubarkan
    ----------------------------------------------------------------
    function P.pdhPickTawSpot(px, py, used)
        local c = P.pdh.cfg
        local cands = {}
        for _, sp in ipairs(c.tawuranSpots or {}) do
            if not used[sp] then
                local d = math.sqrt((sp.x - px) ^ 2 + (sp.y - py) ^ 2)
                if d >= c.tawuranSpotMin and d <= c.tawuranSpotMax then cands[#cands + 1] = sp end
            end
        end
        if #cands == 0 then return nil end
        return cands[math.random(#cands)]
    end
    function P.pdhTawKill(pt)
        local T = pt and pt.taw
        if not T then return end
        for _, p in ipairs(T.peds or {}) do killEntity(p) end
        T.peds, T.phase = {}, "done"
        hideBlip("pdhTawArea")
    end
    -- Titik dilewati / patroli dibatalkan: warga berhenti berkelahi & berjalan pergi
    function P.pdhTawAbandon(pt)
        local T = pt and pt.taw
        if not T or T.phase ~= "onscene" then return end
        T.phase = "done"
        P.pdhRelease(T.peds)
        T.peds = {}
        hideBlip("pdhTawArea")
    end
    -- lawan tiap warga: kubu A (paruh pertama) vs kubu B (paruh kedua)
    function P.pdhTawOpp(T, i)
        local n = #T.peds
        local half = math.floor(n / 2)
        local o = T.peds[((i - 1 + half) % n) + 1]
        if o and o ~= T.peds[i] and exists(o) then return o end
        for _, q in ipairs(T.peds) do
            if q ~= T.peds[i] and exists(q) then return q end
        end
        return nil
    end
    function P.pdhTawFightStart(T)
        for _, p in ipairs(T.peds) do
            ncall("SET_ENTITY_INVINCIBLE", p, true)
            ncall("SET_PED_DIES_WHEN_INJURED", p, false)
            ncall("SET_PED_COMBAT_ATTRIBUTES", p, 46, true)
            ncall("SET_PED_COMBAT_ATTRIBUTES", p, 5, true)
            ncall("SET_PED_FLEE_ATTRIBUTES", p, 0, false)
        end
        for i, p in ipairs(T.peds) do
            local o = P.pdhTawOpp(T, i)
            if o then ncall("TASK_COMBAT_PED", p, o, 0, 16) end
        end
        pcall(P.live.requestBackup, "scene", nil, nil, nil, ped())   -- JISUNG PATCH: unit bantuan
        T.fightAt = now() + P.pdh.cfg.fightCheckMs
    end
    function P.pdhTawFightTick()
        local pat = P.pdh.patrol
        if not pat then return end
        local pt = pat.pts[pat.idx]
        local T = pt and pt.taw
        if not T or T.phase ~= "onscene" then return end
        local t = now()
        if t < (T.fightAt or 0) then return end
        T.fightAt = t + P.pdh.cfg.fightCheckMs
        for i, p in ipairs(T.peds) do
            if exists(p) then
                local hp = ncall("GET_ENTITY_HEALTH", p)
                if type(hp) == "number" and hp < 150 then ncall("SET_ENTITY_HEALTH", p, 200, 0) end
                local o = P.pdhTawOpp(T, i)
                if o and not truthy(ncall("IS_PED_RAGDOLL", p)) and not truthy(ncall("IS_PED_IN_COMBAT", p, o)) then
                    ncall("TASK_COMBAT_PED", p, o, 0, 16)
                end
            end
        end
    end
    -- Titik patroli yang bertanda tawuran: warga muncul begitu pemain mendekat
    function P.pdhTawuranTick(pedEntity)
        local D = P.pdh
        local pat = D.patrol
        if not pat then return end
        local pt = pat.pts[pat.idx]
        if not pt or not pt.tawuran then return end
        if pt.taw and pt.taw.phase == "spawn" then
            ncall("REQUEST_COLLISION_AT_COORD", pt.x, pt.y, pt.z)
        end
        if pt.taw or D.spawn then return end
        local px, py = getCoords(pedEntity)
        if not px then return end
        local dx, dy = px - pt.x, py - pt.y
        if math.sqrt(dx * dx + dy * dy) > D.cfg.tawuranSpawnDist then return end
        ncall("REQUEST_COLLISION_AT_COORD", pt.x, pt.y, pt.z)   -- supaya warga tidak jatuh menembus tanah
        pt.taw = { phase = "spawn", peds = {} }
        if not P.pdhBeginSpawn("taw", pt.x, pt.y, pt.z, math.random() * 360.0) then
            pt.taw, pt.tawuran = nil, false
            return
        end
        D.spawn.pt = pt
    end
    function P.pdhSpawnTaw(job)
        local pt = job.pt
        local T = pt and pt.taw
        if not T then return end
        local n = #job.pedHashes
        local half = math.floor(n / 2)
        local peds = {}
        for i = 1, n do
            local side = (i <= half) and -1 or 1
            local j    = (i <= half) and i or (i - half)
            local grp  = (side == -1) and half or (n - half)
            local ox   = side * (1.6 + math.random() * 0.8)
            local oy   = (j - (grp + 1) / 2) * 1.5 + (math.random() - 0.5) * 0.6
            local x, y = offsetXY(job.x, job.y, job.h, ox, oy)
            local p = P.pdhMakePed(job.pedHashes[i], x, y, job.z, (job.h + side * 90.0) % 360.0, nil)
            if p then peds[#peds + 1] = p end
        end
        if #peds < 2 then
            for _, p in ipairs(peds) do killEntity(p) end
            pt.taw, pt.tawuran = nil, false
            notify("~y~[Patroli] Titik ini tampak aman.")
            return
        end
        T.peds, T.phase = peds, "onscene"
        P.pdhTawFightStart(T)
        -- blip titik patroli jadi merah berkedip + area di peta
        local b = ensureBlip("pdhPatrolBlip", pt.x, pt.y, pt.z, 1, 1, "Titik Patroli")
        if b then
            ncall("SET_BLIP_FLASHES", b, true)
            ncall("SET_BLIP_ROUTE", b, true)
        end
        local a = ensureAreaBlip("pdhTawArea", pt.x, pt.y, pt.z, P.pdh.cfg.tawuranArea, 1)
        if a then ncall("SET_BLIP_FLASHES", a, true) end
        P.dispatchBeep()
        notify("~r~[Patroli] Terlihat kerumunan besar TAWURAN di " .. pt.name .. "! (" .. #peds .. " orang)")
        notify("~r~[Patroli] Dekati titik merah dan bubarkan.")
    end
    function P.pdhDoBubarkan(pt)
        startTask("Membubarkan tawuran...", 6000, function()
            local pat = P.pdh.patrol
            local T = pt.taw
            if not pat or pat.pts[pat.idx] ~= pt or not T or T.phase ~= "onscene" then return end
            local me = ped()
            for _, p in ipairs(T.peds) do
                if exists(p) then
                    ncall("CLEAR_PED_TASKS", p)
                    ncall("SET_ENTITY_INVINCIBLE", p, false)
                    ncall("SET_PED_COMBAT_ATTRIBUTES", p, 46, false)
                    ncall("SET_PED_FLEE_ATTRIBUTES", p, 0, true)
                    ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", p, false)
                    ncall("TASK_SMART_FLEE_PED", p, me, 150.0, -1, false, false)
                    ncall("SET_PED_KEEP_TASK", p, true)
                end
            end
            P.pdh.leave[#P.pdh.leave + 1] = { peds = T.peds, at = now() }
            T.peds, T.phase = {}, "done"
            hideBlip("pdhTawArea")
            P.pdh.stats.tawuran = P.pdh.stats.tawuran + 1
            notify("~g~[Patroli] Tawuran dibubarkan, massa berhamburan. Situasi kondusif.")
            P.pdhNextPoint(true)
        end)
    end
    function P.pdhUpdateSpawn()
        local job = P.pdh.spawn
        if not job then return end
        local owner
        if job.kind == "kas" then
            owner = P.pdh.kas
        elseif job.kind == "taw" then
            local pat = P.pdh.patrol
            owner = (job.pt and pat and pat.pts[pat.idx] == job.pt) and job.pt.taw or nil
        else
            owner = P.pdh.spkt
        end
        if not owner then
            for _, hs in ipairs(job.hashes) do ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hs) end
            P.pdh.spawn = nil
            return
        end
        local loaded = true
        for _, hs in ipairs(job.hashes) do
            ncall("REQUEST_MODEL", hs)
            if not truthy(ncall("HAS_MODEL_LOADED", hs)) then loaded = false end
        end
        if not loaded then
            if now() - job.reqAt > P.pdh.cfg.modelTimeout then
                notify("~r~[PDH] Model warga gagal dimuat, dibatalkan.")
                P.pdh.spawn = nil
                if job.kind == "kas" then
                    P.pdh.kas = nil
                elseif job.kind == "taw" then
                    if job.pt then job.pt.taw, job.pt.tawuran = nil, false end
                else
                    P.pdh.spkt = nil
                end
            end
            return
        end
        P.pdh.spawn = nil
        if job.kind == "kas" then
            P.pdhSpawnKas(job)
        elseif job.kind == "taw" then
            P.pdhSpawnTaw(job)
        else
            P.pdhSpawnWarga(job)
        end
        for _, hs in ipairs(job.hashes) do ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hs) end
    end
    -- Warga berjalan pergi, lalu dihilangkan kalau sudah jauh
    function P.pdhRelease(list)
        local peds = {}
        for _, p in ipairs(list or {}) do
            if p and exists(p) then
                ncall("CLEAR_PED_TASKS", p)
                ncall("SET_ENTITY_INVINCIBLE", p, false)
                ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", p, false)
                ncall("TASK_WANDER_STANDARD", p, 10.0, 10)
                ncall("SET_PED_KEEP_TASK", p, true)
                peds[#peds + 1] = p
            end
        end
        if #peds > 0 then P.pdh.leave[#P.pdh.leave + 1] = { peds = peds, at = now() } end
    end
    function P.pdhLeaveTick()
        local D = P.pdh
        if #D.leave == 0 then return end
        local t = now()
        if t < D.leaveAt then return end
        D.leaveAt = t + 500
        local me = ped()
        for i = #D.leave, 1, -1 do
            local j = D.leave[i]
            local el = t - j.at
            local alive, far = false, false
            for _, p in ipairs(j.peds) do
                if exists(p) then
                    alive = true
                    if el > 6000 and me and distToEntity(me, p) > 70.0 then far = true end
                end
            end
            if (not alive) or far or el > 45000 then
                for _, p in ipairs(j.peds) do killEntity(p) end
                table.remove(D.leave, i)
            end
        end
    end
    ----------------------------------------------------------------
    -- 1. PATROLI DIALOGIS
    ----------------------------------------------------------------
    function P.pdhPatrolBlip()
        local pat = P.pdh.patrol
        if not pat then return end
        local pt = pat.pts[pat.idx]
        if not pt then return end
        local b = ensureBlip("pdhPatrolBlip", pt.x, pt.y, pt.z, 1, 5, "Titik Patroli")
        if b then
            ncall("SET_BLIP_FLASHES", b, false)
            ncall("SET_BLIP_ROUTE", b, true)
        end
        hideBlip("pdhTawArea")
    end
    function P.pdhStartPatrol(pedEntity)
        if P.pdh.patrol then return end
        local px, py, pz = getCoords(pedEntity)
        if not px then return end
        local c = P.pdh.cfg
        local pts = {}
        local base = math.random() * 2 * math.pi
        local si = math.random(#P.pdh.SPOTS)
        for i = 1, c.patrolPoints do
            local ang  = base + (i - 1) * (2 * math.pi / c.patrolPoints) + (math.random() - 0.5) * 0.6
            local dist = c.patrolMin + math.random() * (c.patrolMax - c.patrolMin)
            local spot = P.pdh.SPOTS[((si + i - 2) % #P.pdh.SPOTS) + 1]
            pts[i] = { x = px + math.cos(ang) * dist, y = py + math.sin(ang) * dist, z = pz,
                       name = spot[1], msg = spot[2], tawuran = (math.random() < c.tawuranChance) }
        end
        -- titik bertanda tawuran dipindah ke lokasi sepi (kolong jembatan, dll.)
        local used = {}
        for _, pt in ipairs(pts) do
            if pt.tawuran then
                local sp = P.pdhPickTawSpot(px, py, used)
                if sp then
                    used[sp] = true
                    pt.x, pt.y, pt.z, pt.name = sp.x, sp.y, sp.z, sp.name
                elseif c.tawuranNeedSpot then
                    pt.tawuran = false
                end
            end
        end
        P.pdh.patrol = { pts = pts, idx = 1, visited = 0 }
        P.pdhPatrolBlip()
        notify("~b~[Patroli] Patroli dialogis dimulai: " .. #pts .. " titik. Ikuti tanda di peta.")
    end
    function P.pdhEndPatrol(cancelled)
        local pat = P.pdh.patrol
        if pat then
            for _, pt in ipairs(pat.pts) do P.pdhTawAbandon(pt) end
        end
        hideBlip("pdhPatrolBlip")
        hideBlip("pdhTawArea")
        P.pdh.patrol = nil
        if cancelled then notify("~y~[Patroli] Patroli dibatalkan.") end
    end
    function P.pdhNextPoint(visited)
        local pat = P.pdh.patrol
        if not pat then return end
        P.pdhTawAbandon(pat.pts[pat.idx])   -- titik dilewati: tawuran (kalau ada) ditinggalkan
        if visited then pat.visited = pat.visited + 1 end
        pat.idx = pat.idx + 1
        if pat.idx > #pat.pts then
            if pat.visited > 0 then
                P.pdh.stats.patroli = P.pdh.stats.patroli + 1
                notify("~g~[Patroli] Patroli selesai: " .. pat.visited .. " titik disambangi. Situasi aman dan kondusif.")
                P.pdhEndPatrol(false)
            else
                P.pdhEndPatrol(true)
            end
            return
        end
        P.pdhPatrolBlip()
        notify("~b~[Patroli] Lanjut ke titik berikutnya: " .. pat.pts[pat.idx].name .. ".")
    end
    function P.pdhDoSambang(pt)
        startTask("Sambang warga: " .. pt.name, 5500, function()
            local pat = P.pdh.patrol
            if not pat or pat.pts[pat.idx] ~= pt then return end
            local mx, my = getCoords(ped())
            if mx and math.sqrt((mx - pt.x) ^ 2 + (my - pt.y) ^ 2) > P.pdh.cfg.patrolReach * 2 then
                notify("~y~[Patroli] Kamu meninggalkan titik, sambang dibatalkan. Berhenti lagi di titik kuning.")
                return
            end
            notify("~b~[Binmas] " .. pt.msg)
            P.pdhNextPoint(true)
        end, P.cfg.clip)
    end
    ----------------------------------------------------------------
    -- 2. PELAYANAN SPKT
    ----------------------------------------------------------------
    function P.pdhRepBusy(rep)
        local D = P.pdh
        if rep.vehicle and D.theft then return true end
        if rep.task == "cari" and D.find then return true end
        if rep.task == "jual" and D.dealer then return true end
        return false
    end
    -- Warga pelapor muncul di koordinat & heading tetap (P.pdh.cfg.spktPos).
    function P.pdhCallWarga(pedEntity)
        if P.pdh.spkt or P.pdh.spawn then return false end
        local pos = P.pdh.cfg.spktPos
        local pool = {}
        for _, r in ipairs(P.pdh.REPORTS) do
            if not P.pdhRepBusy(r) then pool[#pool + 1] = r end
        end
        if #pool == 0 then return false end
        local rep = pool[math.random(#pool)]
        local h = pos.h or 0.0
        P.pdh.spkt = { phase = "spawn", rep = rep, done = {}, mistakes = 0,
                       vinfo = rep.vehicle and P.pdhTheftRoll() or nil }
        if not P.pdhBeginSpawn("spkt", pos.x, pos.y, pos.z, h) then
            P.pdh.spkt = nil
            notify("~r~[SPKT] Model warga tidak ditemukan.")
            return false
        end
        return true
    end
    -- Warga pelapor datang otomatis ke loket SPKT (tidak ada menu panggil warga)
    function P.pdhSpktAutoTick(pedEntity)
        local D = P.pdh
        local c = D.cfg
        if not c.spktAuto or P.pdhMode() ~= "pdh" then return end
        if D.spkt or D.spawn then return end
        local avail = false
        for _, r in ipairs(D.REPORTS) do
            if not P.pdhRepBusy(r) then avail = true break end
        end
        if not avail then return end
        local t = now()
        if (D.spktNextAt or 0) == 0 then
            D.spktNextAt = t + c.spktAutoMinMs + math.random() * (c.spktAutoMaxMs - c.spktAutoMinMs)
            return
        end
        if t < D.spktNextAt then return end
        local px, py, pz = getCoords(pedEntity)
        if not px then return end
        local pos = c.spktPos
        if dist3(px, py, pz, pos.x, pos.y, pos.z) > c.spktSpawnDist then
            if not D.spktWaiting then
                D.spktWaiting = true
                notify("~b~[SPKT] Ada warga pelapor menunggu di loket SPKT Polsek.")
            end
            if not D.spktBlipOn then
                D.spktBlipOn = true
                ensureBlip("pdhSpktBlip", pos.x, pos.y, pos.z, 1, 3, "Warga Pelapor SPKT")
            end
            return
        end
        D.spktWaiting = false
        if D.spktBlipOn then
            D.spktBlipOn = false
            hideBlip("pdhSpktBlip")
        end
        D.spktNextAt = 0
        P.pdhCallWarga(pedEntity)
    end
    function P.pdhCancelSpkt()
        local S = P.pdh.spkt
        if S and S.ped then P.pdhRelease({ S.ped }) end
        P.pdh.spkt = nil
        notify("~y~[SPKT] Layanan dibatalkan.")
    end
    function P.pdhDecideSpkt(kind)
        local S = P.pdh.spkt
        if not S then return end
        if kind ~= S.rep.kind then
            S.mistakes = S.mistakes + 1
            if S.rep.kind == "kehilangan" then
                notify("~r~[SPKT] Kehilangan barang/dokumen bukan tindak pidana: cukup STTLK, bukan Laporan Polisi.")
            else
                notify("~r~[SPKT] Ada unsur pidana (pencurian/penipuan/narkoba): wajib dibuatkan Laporan Polisi, bukan STTLK.")
            end
            return
        end
        startTask("Mencetak & menandatangani surat...", 3000, function()
            local cur = P.pdh.spkt
            if not cur then return end
            local no = P.pdhDocNo(kind == "kehilangan" and "STTLK" or "LP/B")
            P.pdh.stats.spkt = P.pdh.stats.spkt + 1
            notify("~g~[SPKT] " .. no .. " diterbitkan. Salah pilih jenis layanan: " .. cur.mistakes .. "x.")
            if cur.ped then P.pdhRelease({ cur.ped }) end
            P.pdh.spkt = nil
            -- laporan kendaraan hilang -> tugas lacak dimulai
            if cur.vinfo then
                if not P.pdhTheftStart(ped(), cur.vinfo) then
                    notify("~y~[SPKT] Lokasi kendaraan belum bisa dilacak, coba lagi nanti.")
                end
            end
            -- laporan kehilangan barang / penjual narkoba -> tugas lanjutan dimulai
            if cur.rep.task then
                if not P.pdhFollowStart(cur.rep, ped()) then
                    notify("~y~[SPKT] Lokasi tugas lanjutan belum bisa ditentukan, coba lagi nanti.")
                end
            end
        end, P.cfg.clip)
    end
    function P.pdhRowsSpkt(pedEntity)
        local D = P.pdh
        local S = D.spkt
        local rows = {}
        if not S then
            rows[#rows + 1] = { label = "(belum ada warga pelapor di loket)", disabled = true, act = function() end }
            rows[#rows + 1] = { label = "Kembali", act = function() P.pdhBack() end }
            return rows, "PELAYANAN SPKT"
        end
        if S.phase ~= "present" or not exists(S.ped) then
            rows[#rows + 1] = { label = "Warga sedang datang...", disabled = true, act = function() end }
            rows[#rows + 1] = { label = "Batalkan Layanan", act = function()
                P.pdhCancelSpkt()
                P.pdhBack()
            end }
            return rows, "PELAYANAN SPKT"
        end
        local near = distToEntity(pedEntity, S.ped) <= D.cfg.wargaDist
        local farMsg = "Dekati warga pelapor (< " .. D.cfg.wargaDist .. " m)."
        local Dn = S.done
        rows[#rows + 1] = stepRow("1. Terima & dengar laporan", Dn.listen, near, farMsg, function()
            startTask("Mendengarkan laporan warga...", 4000, function()
                Dn.listen = true
                notify("~y~[SPKT] Pelapor: " .. S.rep.t .. ".")
                if S.vinfo then
                    notify("~y~[SPKT] Jenis: " .. S.vinfo.vm.label .. ", warna " .. S.vinfo.col[1])
                    notify("~y~[SPKT] Plat nomor: " .. S.vinfo.shown)
                end
                if S.rep.task == "cari" then
                    notify("~y~[SPKT] Barang hilang: " .. S.rep.item .. ". Setelah laporan selesai, kamu ditugaskan mencarinya.")
                elseif S.rep.task == "jual" then
                    notify("~y~[SPKT] Setelah laporan selesai, kamu ditugaskan menyelidiki lokasi yang dilaporkan.")
                end
                P.ui.open = true
                gotoScreen("pdh_spkt")
            end, P.cfg.clip)
        end)
        rows[#rows + 1] = stepRow("2. Periksa identitas (KTP)", Dn.ident, near and Dn.listen,
            near and "Dengarkan laporan dulu." or farMsg, function()
            startTask("Memeriksa identitas pelapor...", 3000, function()
                Dn.ident = true
                notify("~y~[SPKT] Identitas pelapor sesuai KTP dan dicatat di buku register.")
                P.ui.open = true
                gotoScreen("pdh_spkt")
            end, P.cfg.clip)
        end)
        rows[#rows + 1] = stepRow("3. Catat kronologi kejadian", Dn.kron, near and Dn.ident,
            near and "Periksa identitas dulu." or farMsg, function()
            startTask("Mencatat kronologi kejadian...", 5000, function()
                Dn.kron = true
                notify("~y~[SPKT] Kronologi dicatat. Tentukan jenis layanan: surat kehilangan atau laporan polisi.")
                P.ui.open = true
                gotoScreen("pdh_spkt")
            end, P.cfg.clip)
        end)
        local ready = Dn.listen and Dn.ident and Dn.kron
        rows[#rows + 1] = { label = "4a. Surat Kehilangan (STTLK)", disabled = not ready, act = function()
            if not ready then notify("~y~[SPKT] Selesaikan langkah 1-3 dulu.") return end
            P.pdhDecideSpkt("kehilangan")
        end }
        rows[#rows + 1] = { label = "4b. Laporan Polisi (LP)", disabled = not ready, act = function()
            if not ready then notify("~y~[SPKT] Selesaikan langkah 1-3 dulu.") return end
            P.pdhDecideSpkt("pidana")
        end }
        rows[#rows + 1] = { label = "Batalkan Layanan", act = function()
            P.pdhCancelSpkt()
            P.pdhBack()
        end }
        return rows, "SPKT: LAPORAN WARGA"
    end
    ----------------------------------------------------------------
    -- 3. GANGGUAN KAMTIBMAS (keributan warga)
    ----------------------------------------------------------------
    -- Laporan keributan dari dispatch: lokasi dipilih di jalan (jauh dari pemain), langsung muncul
    -- di peta (blip merah berkedip + area + GPS). Warga baru dibuat saat pemain sudah dekat.
    function P.pdhStartKasDispatch(pedEntity)
        local D = P.pdh
        if D.kas then return false end
        local px, py, pz = getCoords(pedEntity)
        if not px then return false end
        local x, y, z, h = P.pickDispatchSpot(pedEntity, px, py, pz, D.cfg.dispatchMin, D.cfg.dispatchMax)
        if not x then
            -- cadangan terakhir: titik acak di sekitar pemain
            local ang = math.random() * 2 * math.pi
            x, y, z, h = px + math.cos(ang) * D.cfg.dispatchMin, py + math.sin(ang) * D.cfg.dispatchMin, pz,
                math.random() * 360.0
        end
        local ty = D.KAS_TYPES[math.random(#D.KAS_TYPES)]
        D.kas = { phase = "dispatch", x = x, y = y, z = z, h = h, ty = ty, done = {}, mistakes = 0 }
        D.pending = false
        P.trace("keributan: notif")
        P.dispatchBeep()
        notify("~r~[Dispatch] Laporan keributan warga sekitar " .. fmtDist(dist3(px, py, pz, x, y, z))
            .. " dari posisimu. Lokasi ditandai di peta, GPS aktif.")
        return true
    end
    -- Pemain sudah dekat lokasi laporan -> warga dibuat & mulai berkelahi
    function P.pdhKasDispatchTick(pedEntity)
        local D = P.pdh
        local K = D.kas
        if not K or K.phase ~= "dispatch" then return end
        local px, py = getCoords(pedEntity)
        if not px then return end
        if math.sqrt((px - K.x) ^ 2 + (py - K.y) ^ 2) > D.cfg.kasSpawnDist then return end
        ncall("REQUEST_COLLISION_AT_COORD", K.x, K.y, K.z)   -- supaya warga tidak jatuh menembus tanah
        if D.spawn then return end
        K.phase = "spawn"
        if not P.pdhBeginSpawn("kas", K.x, K.y, K.z, K.h) then
            D.kas = nil
            notify("~r~[Kamtibmas] Model warga tidak ditemukan.")
        end
    end
    function P.pdhCancelKas()
        local K = P.pdh.kas
        if K and K.peds then P.pdhRelease(K.peds) end
        P.pdh.kas = nil
        notify("~y~[Kamtibmas] Penanganan dibatalkan.")
    end
    function P.pdhDecideKas(key)
        local K = P.pdh.kas
        if not K then return end
        if key ~= K.ty.right then
            K.mistakes = K.mistakes + 1
            notify("~r~[Kamtibmas] Keputusan kurang tepat. Pertimbangkan: " .. K.ty.stmt)
            return
        end
        local label, ms = "Memediasi kedua pihak...", 4500
        if key == "amankan" then
            label, ms = "Memborgol pelaku...", 5000
            ncall("REQUEST_ANIM_DICT", P.pdh.cfg.cuffDict)
        elseif key == "teguran" then
            label, ms = "Memberi teguran & membubarkan...", 3000
        end
        startTask(label, ms, function()
            local cur = P.pdh.kas
            if not cur then return end
            if key == "amankan" then
                P.pdhStartArrest(cur)
                notify("~g~[Kamtibmas] Pelaku diborgol. Tunggu mobil polisi datang menjemput ke Polsek.")
            elseif key == "mediasi" then
                P.pdhRelease(cur.peds)
                notify("~g~[Kamtibmas] Kedua pihak berdamai, dibuat surat kesepakatan damai.")
            else
                P.pdhRelease(cur.peds)
                notify("~g~[Kamtibmas] Warga ditegur dan dibubarkan. Situasi kondusif.")
            end
            P.pdh.stats.kamtibmas = P.pdh.stats.kamtibmas + 1
            notify("~g~[Kamtibmas] Penanganan selesai. Keputusan salah: " .. cur.mistakes .. "x.")
            P.pdh.kas = nil
        end, (key ~= "amankan") and P.cfg.clip or nil, (key == "amankan") and P.pdh.cfg.cuffCopAnim or nil)
    end
    function P.pdhRowsKas(pedEntity)
        local D = P.pdh
        local K = D.kas
        local rows = {}
        if not K then
            -- tidak ada simulasi: keributan datang acak lewat laporan dispatch
            rows[#rows + 1] = { label = "(belum ada laporan keributan)", disabled = true, act = function() end }
            rows[#rows + 1] = { label = "Kembali", act = function() P.pdhBack() end }
            return rows, "GANGGUAN KAMTIBMAS"
        end
        if K.phase ~= "onscene" then
            rows[#rows + 1] = { label = "Menuju lokasi (GPS aktif di peta)", disabled = true, act = function() end }
            rows[#rows + 1] = { label = "Batalkan Penanganan", act = function()
                P.pdhCancelKas()
                P.pdhBack()
            end }
            return rows, "KAMTIBMAS"
        end
        local qx, qy, qz = getCoords(pedEntity)
        local d = qx and dist3(qx, qy, qz, K.x, K.y, K.z) or 9999.0
        local atSite = d <= D.cfg.workDist
        local farMsg = "Kamu harus berada di lokasi (radius " .. D.cfg.workDist .. " m)."
        local Dn = K.done
        rows[#rows + 1] = stepRow("1. Hentikan keributan", Dn.secure, atSite, farMsg, function()
            startTask("Menghentikan keributan...", 4000, function()
                Dn.secure = true
                if P.pdh.kas == K then P.pdhCalmKas(K) end
                notify("~g~[Kamtibmas] Keributan terhenti, kedua pihak mulai tenang.")
                P.ui.open = true
                gotoScreen("pdh_kasus")
            end)
        end)
        rows[#rows + 1] = stepRow("2. Periksa kondisi pihak", Dn.check, atSite and Dn.secure,
            atSite and "Hentikan keributan dulu." or farMsg, function()
            startTask("Memeriksa kondisi kedua pihak...", 4000, function()
                Dn.check = true
                notify("~y~[Kamtibmas] " .. K.ty.cond)
                P.ui.open = true
                gotoScreen("pdh_kasus")
            end, "CODE_HUMAN_MEDIC_KNEEL")
        end)
        rows[#rows + 1] = stepRow("3. Ambil keterangan pihak", Dn.stmt, atSite and Dn.secure,
            atSite and "Hentikan keributan dulu." or farMsg, function()
            startTask("Meminta keterangan kedua pihak...", 6000, function()
                Dn.stmt = true
                notify("~y~[Kamtibmas] " .. K.ty.stmt)
                P.ui.open = true
                gotoScreen("pdh_kasus")
            end, P.cfg.clip)
        end)
        local ready = Dn.secure and Dn.check and Dn.stmt
        local function decide(key)
            return function()
                if not ready then notify("~y~[Kamtibmas] Selesaikan langkah 1-3 dulu.") return end
                P.pdhDecideKas(key)
            end
        end
        rows[#rows + 1] = { label = "4a. Mediasi damai", disabled = not ready, act = decide("mediasi") }
        rows[#rows + 1] = { label = "4b. Amankan ke Polsek", disabled = not ready, act = decide("amankan") }
        rows[#rows + 1] = { label = "4c. Teguran & bubarkan", disabled = not ready, act = decide("teguran") }
        rows[#rows + 1] = { label = "Batalkan Penanganan", act = function()
            P.pdhCancelKas()
            P.pdhBack()
        end }
        return rows, "KAMTIBMAS"
    end
    ----------------------------------------------------------------
    -- KENDARAAN HILANG (CURANMOR)
    --   1. Warga melapor kehilangan kendaraan di SPKT (jenis, warna, plat nomor).
    --      Setelah surat kehilangan (STTLK) terbit, titik terakhir terlihat
    --      ditandai di peta (blip merah + area pencarian + GPS).
    --   2. Begitu kamu dekat, kendaraan muncul & blip MENGIKUTI kendaraan itu.
    --   3. Kejar & hentikan: tabrak / ban pecah / menempel terus / terjepit
    --      -> pelaku turun & menyerah.
    --   4. [>] BORGOL PELAKU -> [>] AMANKAN KENDARAAN (derek datang)
    --      -> pelaku dijemput mobil polisi ke Polsek.
    ----------------------------------------------------------------
    function P.pdhPickRoadPoint(px, py, pz, dmin, dmax)
        local x, y, z, h = P.pickDispatchSpot(ped(), px, py, pz, dmin, dmax)
        if x then return x, y, z, h end
        -- cadangan terakhir: titik acak di sekitar pemain
        local ang = math.random() * 2 * math.pi
        return px + math.cos(ang) * dmin, py + math.sin(ang) * dmin, pz, math.random() * 360.0
    end
    -- Plat nomor gaya Indonesia, maks. 8 karakter: kode wilayah + 4 angka + 2-3 huruf.
    -- Mengembalikan teks untuk kendaraan ("AD1234XY") & teks untuk laporan ("AD 1234 XY").
    function P.pdhMakePlate()
        local codes = P.pdh.THEFT_AREAS
        local code  = codes[math.random(#codes)]
        local nLet  = math.min(3, 8 - #code - 4)
        local letters = ""
        for _ = 1, nLet do
            letters = letters .. string.char(64 + math.random(1, 26))
        end
        local digits = string.format("%04d", math.random(1, 9999))
        return code .. digits .. letters, code .. " " .. digits .. " " .. letters
    end
    function P.pdhTheftClean(T)
        if T.ped and exists(T.ped) then killEntity(T.ped) end
        if T.veh and exists(T.veh) then killEntity(T.veh) end
    end
    function P.pdhTheftAbort(msg)
        local T = P.pdh.theft
        if T then P.pdhTheftClean(T) end
        P.pdh.theft = nil
        if msg then notify("~y~[Lacak] " .. msg) end
    end
    function P.pdhTheftCancel()
        if not P.pdh.theft then return end
        P.pdhTheftAbort("Pelacakan kendaraan dibatalkan.")
    end
    -- Data kendaraan yang dilaporkan hilang (jenis, warna, plat)
    function P.pdhTheftRoll()
        local D = P.pdh
        local plate, shown = P.pdhMakePlate()
        return {
            vm = D.THEFT_VEHS[math.random(#D.THEFT_VEHS)],
            col = D.THEFT_COLOURS[math.random(#D.THEFT_COLOURS)],
            plate = plate, shown = shown,
        }
    end
    -- info = data kendaraan dari laporan warga (P.pdhTheftRoll)
    function P.pdhTheftStart(pedEntity, info)
        local D = P.pdh
        if D.theft then return false end
        local px, py, pz = getCoords(pedEntity)
        if not px then return false end
        local c = D.cfg
        local x, y, z, h = P.pdhPickRoadPoint(px, py, pz, c.theftDistMin, c.theftDistMax)
        info = info or P.pdhTheftRoll()
        local vm, col, plate, shown = info.vm, info.col, info.plate, info.shown
        D.theft = {
            phase = "dispatch", x = x, y = y, z = z, h = h,
            vm = vm, col = col, plate = plate, shown = shown,
            closeMs = 0, stuckMs = 0, idleMs = 0,
        }
        P.dispatchBeep()
        notify("~r~[Dispatch] Tugas: lacak kendaraan hasil laporan warga.")
        notify("~r~Jenis kendaraan: " .. vm.label .. " warna " .. col[1])
        notify("~r~Plat nomor: " .. shown)
        notify("~y~Terakhir terlihat sekitar " .. fmtDist(dist3(px, py, pz, x, y, z))
            .. " dari posisimu. Lacak lewat peta, GPS aktif.")
        return true
    end
    -- Kendaraan berhenti: pelaku turun (lalu menyerah di tahap berikutnya)
    function P.pdhTheftStop(T, why)
        local c = P.pdh.cfg
        T.phase, T.phaseAt, T.forced = "exiting", now(), false
        if exists(T.veh) then
            ncall("SET_VEHICLE_ENGINE_ON", T.veh, false, true, true)
            ncall("SET_VEHICLE_HANDBRAKE", T.veh, true)
        end
        if exists(T.ped) then
            ncall("CLEAR_PED_TASKS", T.ped)
            if exists(T.veh) and truthy(ncall("IS_PED_IN_VEHICLE", T.ped, T.veh, false)) then
                ncall("TASK_LEAVE_VEHICLE", T.ped, T.veh, 0)
            end
        end
        ncall("REQUEST_ANIM_DICT", c.handsUpDict)
        notify("~y~[Kejar] Kendaraan target berhenti (" .. why .. "). Pelaku turun dari kendaraan.")
    end
    function P.pdhTheftDrive(T, speed)
        local c = P.pdh.cfg
        ncall("TASK_VEHICLE_DRIVE_WANDER", T.ped, T.veh, speed, c.theftDriveMode)
        ncall("SET_PED_KEEP_TASK", T.ped, true)
    end
    -- Satu langkah tugas (non-blocking, tiap 250 ms): muncul -> kejar -> berhenti -> menyerah
    function P.pdhTheftTick(pedEntity)
        local D = P.pdh
        local T = D.theft
        if not T then return end
        local t = now()
        if t < (T.stepAt or 0) then return end
        T.stepAt = t + 250
        local c  = D.cfg
        local ph = T.phase
        local px, py, pz = getCoords(pedEntity)
        if not px then return end
        -- 1) laporan diterima: kendaraan baru dibuat saat kamu sudah dekat titik laporan
        if ph == "dispatch" then
            if math.sqrt((px - T.x) ^ 2 + (py - T.y) ^ 2) > c.theftSpawnDist then return end
            ncall("REQUEST_COLLISION_AT_COORD", T.x, T.y, T.z)
            T.hV = ncall("GET_HASH_KEY", T.vm.model)
            T.hP = ncall("GET_HASH_KEY", c.theftPedModel)
            T.phase, T.phaseAt, T.sub = "load", t, nil
            return
        end
        -- 2) kendaraan & pelaku dibuat bertahap (kendaraan -> pelaku -> pengaturan -> jalan)
        if ph == "load" then
            if not T.sub then
                if type(T.hV) ~= "number" or T.hV == 0 or type(T.hP) ~= "number" or T.hP == 0 then
                    return P.pdhTheftAbort("Model kendaraan / pelaku tidak ditemukan, tugas dibatalkan.")
                end
                ncall("REQUEST_MODEL", T.hV)
                ncall("REQUEST_MODEL", T.hP)
                if not (truthy(ncall("HAS_MODEL_LOADED", T.hV)) and truthy(ncall("HAS_MODEL_LOADED", T.hP))) then
                    if t - T.phaseAt > c.modelTimeout then
                        return P.pdhTheftAbort("Model kendaraan gagal dimuat, tugas dibatalkan.")
                    end
                    return
                end
                ncall("REQUEST_COLLISION_AT_COORD", T.x, T.y, T.z)
                local veh = ncall("CREATE_VEHICLE", T.hV, T.x, T.y, T.z + 1.0, T.h or 0.0, false, false, false)
                if type(veh) ~= "number" or veh == 0 then
                    return P.pdhTheftAbort("Gagal membuat kendaraan target, tugas dibatalkan.")
                end
                T.veh, T.sub = veh, 1
                return
            end
            if not exists(T.veh) then return P.pdhTheftAbort("Kendaraan target hilang, tugas dibatalkan.") end
            if T.sub == 1 then
                ncall("SET_VEHICLE_ON_GROUND_PROPERLY", T.veh)
                ncall("SET_ENTITY_AS_MISSION_ENTITY", T.veh, true, true)
                ncall("SET_VEHICLE_NUMBER_PLATE_TEXT", T.veh, T.plate)
                ncall("SET_VEHICLE_COLOURS", T.veh, T.col[2], T.col[2])
                ncall("SET_ENTITY_LOAD_COLLISION_FLAG", T.veh, true)
                local p = ncall("CREATE_PED_INSIDE_VEHICLE", T.veh, 4, T.hP, -1, false, false)
                if type(p) ~= "number" or p == 0 then
                    return P.pdhTheftAbort("Gagal membuat pelaku, tugas dibatalkan.")
                end
                T.ped, T.sub = p, 2
                return
            end
            if not exists(T.ped) then return P.pdhTheftAbort("Pelaku hilang, tugas dibatalkan.") end
            -- sub 2: pengaturan & mulai kabur
            ncall("SET_ENTITY_AS_MISSION_ENTITY", T.ped, true, true)
            ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", T.ped, true)
            ncall("SET_ENTITY_INVINCIBLE", T.ped, true)
            ncall("SET_PED_DIES_WHEN_INJURED", T.ped, false)
            ncall("SET_VEHICLE_ENGINE_ON", T.veh, true, true, false)
            ncall("SET_DRIVER_ABILITY", T.ped, 0.9)
            ncall("SET_DRIVER_AGGRESSIVENESS", T.ped, 0.6)
            ncall("SET_MODEL_AS_NO_LONGER_NEEDED", T.hV)
            ncall("SET_MODEL_AS_NO_LONGER_NEEDED", T.hP)
            P.pdhTheftDrive(T, c.theftCruise)
            T.phase, T.phaseAt = "hunt", t
            notify("~r~[Kejar] Kendaraan target terlihat! Blip di peta mengikuti kendaraan. Kejar & hentikan!")
            return
        end
        -- fase setelah kendaraan muncul: kendaraan / pelaku hilang = batal
        if not exists(T.ped) then
            return P.pdhTheftAbort("Pelaku hilang dari lokasi, tugas dibatalkan.")
        end
        -- 3) pengejaran
        if ph == "hunt" then
            if not exists(T.veh) then
                return P.pdhTheftAbort("Kendaraan target hilang dari pantauan. Pelaku lolos.")
            end
            if t - T.phaseAt > c.theftHuntMaxMs then
                return P.pdhTheftAbort("Waktu pengejaran habis, pelaku berhasil lolos.")
            end
            local vx, vy, vz = getCoords(T.veh)
            if not vx then return end
            ncall("REQUEST_COLLISION_AT_COORD", vx, vy, vz)
            local d  = dist3(px, py, pz, vx, vy, vz)
            local sp = ncall("GET_ENTITY_SPEED", T.veh)
            if type(sp) ~= "number" then sp = 99.0 end
            -- pelaku sadar dikejar -> kabur lebih kencang
            if not T.alert and d <= c.theftAlertDist then
                T.alert = true
                ncall("SET_DRIVER_AGGRESSIVENESS", T.ped, 1.0)
                P.pdhTheftDrive(T, c.theftFlee)
                notify("~r~[Kejar] Pelaku sadar dikejar dan kabur! Hentikan kendaraannya.")
            end
            -- menempel terus di dekat kendaraan pelaku -> pelaku terdesak
            if d <= c.theftCatchDist then
                T.closeMs = T.closeMs + 250
            else
                T.closeMs = math.max(0, T.closeMs - 125)
            end
            -- kendaraan pelaku terjepit / berhenti saat kamu dekat
            if sp < 1.5 and d <= 35.0 then
                T.stuckMs = T.stuckMs + 250
            else
                T.stuckMs = 0
            end
            -- kendaraan macet di tempat jauh dari kamu -> beri perintah jalan lagi
            if sp < 1.0 and d > 35.0 then
                T.idleMs = T.idleMs + 250
                if T.idleMs >= 6000 then
                    T.idleMs = 0
                    P.pdhTheftDrive(T, T.alert and c.theftFlee or c.theftCruise)
                end
            else
                T.idleMs = 0
            end
            local why
            if not truthy(ncall("IS_PED_IN_VEHICLE", T.ped, T.veh, false)) then
                why = "pelaku terjatuh"
            else
                local burst = false
                for _, w in ipairs({ 0, 1, 4, 5 }) do
                    if truthy(ncall("IS_VEHICLE_TYRE_BURST", T.veh, w, false)) then
                        burst = true
                        break
                    end
                end
                local eh = ncall("GET_VEHICLE_ENGINE_HEALTH", T.veh)
                local bh = ncall("GET_ENTITY_HEALTH", T.veh)
                if burst then
                    why = "ban pecah"
                elseif (type(eh) == "number" and eh < 450.0) or (type(bh) == "number" and bh > 0 and bh < 550) then
                    why = "kendaraan rusak"
                elseif T.closeMs >= c.theftCatchMs then
                    why = "pelaku terdesak"
                elseif T.stuckMs >= c.theftStuckMs then
                    why = "pelaku terjepit"
                end
            end
            if why then P.pdhTheftStop(T, why) end
            return
        end
        -- 4) pelaku turun dari kendaraan lalu menyerah (tangan di atas)
        if ph == "exiting" then
            local el = t - T.phaseAt
            local inVeh = exists(T.veh) and truthy(ncall("IS_PED_IN_VEHICLE", T.ped, T.veh, false))
            if inVeh and el > 4000 and not T.forced then
                ncall("TASK_LEAVE_VEHICLE", T.ped, T.veh, 16)   -- keluarkan paksa
                T.forced = true
            end
            if el < 9000 then
                if inVeh then return end
                if truthy(ncall("IS_PED_RAGDOLL", T.ped)) then return end
            end
            ncall("REQUEST_ANIM_DICT", c.handsUpDict)
            if not truthy(ncall("HAS_ANIM_DICT_LOADED", c.handsUpDict)) and el < 12000 then return end
            ncall("CLEAR_PED_TASKS", T.ped)
            ncall("TASK_PLAY_ANIM", T.ped, c.handsUpDict, c.handsUpAnim, 8.0, -8.0, -1, 49, 0.0, false, false, false)
            ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", T.ped, true)
            T.phase, T.phaseAt = "surrender", t
            notify("~g~[Kejar] Pelaku menyerah! Turun dari kendaraan, dekati pelaku, tekan [>] untuk memborgol.")
            return
        end
    end
    -- Blip kendaraan: sebelum terlihat = titik + area pencarian (GPS), sesudahnya mengikuti kendaraan
    function P.pdhTheftBlipTick()
        local D = P.pdh
        local T = D.theft
        if not T then
            if D.theftBlipOn then
                D.theftBlipOn, D.theftRoute, D.theftArea = false, false, false
                hideBlip("pdhTheftBlip")
                hideBlip("pdhTheftArea")
            end
            return
        end
        local t = now()
        if t < (D.theftBlipAt or 0) then return end
        D.theftBlipAt = t + D.cfg.theftBlipMs
        local x, y, z
        if T.veh and exists(T.veh) then x, y, z = getCoords(T.veh) end
        if not x then x, y, z = T.x, T.y, T.z end
        local b = ensureBlip("pdhTheftBlip", x, y, z, 225, 1, "Kendaraan Curian")
        if not b then return end
        if not D.theftBlipOn then
            D.theftBlipOn = true
            ncall("SET_BLIP_SCALE", b, 1.0)
            ncall("SET_BLIP_FLASHES", b, true)
        end
        if T.phase == "dispatch" then
            if not D.theftRoute then
                D.theftRoute = true
                ncall("SET_BLIP_ROUTE", b, true)
            end
            local a = ensureAreaBlip("pdhTheftArea", x, y, z, D.cfg.theftAreaR, 1)
            if a then D.theftArea = true end
        else
            if D.theftRoute then
                D.theftRoute = false
                ncall("SET_BLIP_ROUTE", b, false)
            end
            if D.theftArea then
                D.theftArea = false
                hideBlip("pdhTheftArea")
            end
        end
    end
    -- Borgol pelaku (pelaku sudah menyerah)
    function P.pdhTheftCuff()
        local D = P.pdh
        local T = D.theft
        if not T or T.phase ~= "surrender" then return end
        ncall("REQUEST_ANIM_DICT", D.cfg.cuffDict)
        startTask("Memborgol pelaku...", 5000, function()
            if D.theft ~= T or not exists(T.ped) then return end
            P.pdhApplyCuffs({ peds = { T.ped } })
            T.phase, T.phaseAt = "cuffed", now()
            notify("~g~[Kejar] Pelaku diborgol. Sekarang amankan kendaraan: dekati kendaraan lalu tekan [>].")
        end, nil, D.cfg.cuffCopAnim)
    end
    -- Amankan kendaraan (derek datang) + pelaku dijemput mobil polisi ke Polsek
    function P.pdhTheftSecure()
        local D = P.pdh
        local T = D.theft
        if not T or T.phase ~= "cuffed" then return end
        startTask("Mengamankan kendaraan & membuat berita acara...", 5000, function()
            if D.theft ~= T then return end
            local hasVeh = exists(T.veh)
            local hd = 0.0
            if hasVeh then
                local h = ncall("GET_ENTITY_HEADING", T.veh)
                if type(h) == "number" then hd = h end
                ncall("SET_VEHICLE_HANDBRAKE", T.veh, true)
                ncall("SET_VEHICLE_ENGINE_ON", T.veh, false, true, true)
                ncall("SET_VEHICLE_INDICATOR_LIGHTS", T.veh, 0, true)   -- hazard
                ncall("SET_VEHICLE_INDICATOR_LIGHTS", T.veh, 1, true)
                -- masuk daftar mobil sitaan -> derek datang (proses derek dijalankan seizedTick)
                if #P.seized >= MAX_SEIZED then towSeized(table.remove(P.seized, 1)) end
                local sz = { veh = T.veh, drv = nil, at = now(), fled = true, forced = true,
                    phase = nil, what = "Kendaraan curian" }
                P.seized[#P.seized + 1] = sz
                startTow(sz)
            end
            if exists(T.ped) then
                local x, y, z = getCoords(T.ped)
                P.pdhStartArrest({ peds = { T.ped }, x = x or T.x, y = y or T.y, z = z or T.z, h = hd })
            end
            D.stats.curanmor = D.stats.curanmor + 1
            D.theft = nil
            if hasVeh then
                notify("~g~[Kejar] Kendaraan diamankan, derek dipanggil untuk dikembalikan ke pemilik.")
            end
            notify("~g~[Kejar] Pelaku diborgol, tunggu mobil polisi menjemput ke Polsek.")
            notify("~g~[Kejar] Kasus curanmor selesai. Total kendaraan diamankan: " .. D.stats.curanmor)
        end, P.cfg.clip)
    end
    -- Petunjuk [>] di dekat pelaku / kendaraan. Mengembalikan true kalau tombol [>] dipakai petunjuk itu.
    function P.pdhTheftPrompt(pedEntity, onFoot, pressed)
        local D = P.pdh
        local T = D.theft
        if not T then return false end
        local c = D.cfg
        if T.phase == "surrender" and exists(T.ped) then
            local d = distToEntity(pedEntity, T.ped)
            if d > 15.0 then return false end
            if not onFoot then
                drawHelpText("~y~Turun dari kendaraan untuk memborgol pelaku.")
                return false
            end
            if d > c.theftCuffDist then
                drawHelpText("~y~Dekati pelaku untuk memborgol.")
                return false
            end
            ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
            blockPhone()
            drawHelpText("~g~[>]~s~ BORGOL PELAKU")
            if pressed(CTRL_NEXT) then P.pdhTheftCuff() end
            return true
        end
        if T.phase == "cuffed" then
            local hasVeh = exists(T.veh)
            local target = hasVeh and T.veh or T.ped
            if not exists(target) then return false end
            local d = distToEntity(pedEntity, target)
            if d > 20.0 then return false end
            if not onFoot then
                drawHelpText("~y~Turun dari kendaraan untuk mengamankan kendaraan.")
                return false
            end
            if d > c.theftCarDist then
                drawHelpText(hasVeh and "~y~Dekati kendaraan curian untuk mengamankan."
                    or "~y~Dekati pelaku untuk menyerahkannya ke Polsek.")
                return false
            end
            ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
            blockPhone()
            drawHelpText(hasVeh and "~g~[>]~s~ AMANKAN KENDARAAN" or "~g~[>]~s~ SERAHKAN PELAKU KE POLSEK")
            if pressed(CTRL_NEXT) then P.pdhTheftSecure() end
            return true
        end
        return false
    end
    function P.pdhRowsTheft(pedEntity)
        local D = P.pdh
        local T = D.theft
        local rows = {}
        if not T then
            rows[#rows + 1] = { label = "(tidak ada tugas pelacakan)", disabled = true, act = function() end }
            rows[#rows + 1] = { label = "Kembali", act = function() P.pdhBack() end }
            return rows, "KENDARAAN HILANG"
        end
        local status = {
            dispatch  = "Menuju lokasi (GPS aktif)",
            load      = "Kendaraan terlihat",
            hunt      = "KEJAR & hentikan!",
            exiting   = "Pelaku turun",
            surrender = "Borgol pelaku ([>])",
            cuffed    = "Amankan kendaraan ([>])",
        }
        local function info(text)
            return { label = text, disabled = true, act = function() end }
        end
        rows[#rows + 1] = info("Jenis: " .. T.vm.label .. " " .. T.col[1])
        rows[#rows + 1] = info("Plat: " .. T.shown)
        rows[#rows + 1] = info("Status: " .. (status[T.phase] or "-"))
        rows[#rows + 1] = { label = "Batalkan Pelacakan", act = function()
            P.pdhTheftCancel()
            P.pdhBack()
        end }
        rows[#rows + 1] = { label = "Kembali", act = function() P.pdhBack() end }
        return rows, "KENDARAAN HILANG"
    end
    ----------------------------------------------------------------
    -- 4. TUGAS LANJUTAN SETELAH LAPORAN WARGA SELESAI
    --   Kehilangan barang  -> lokasi di peta -> cari di titik marker -> serahkan ke Polsek
    --   Penjual narkoba    -> lokasi di peta -> periksa terlapor -> (kabur/kejar) -> menyerah
    --                         -> borgol -> amankan barang bukti -> dijemput mobil polisi
    ----------------------------------------------------------------
    function P.pdhDist2(px, py, x, y)
        local dx, dy = px - x, py - y
        return math.sqrt(dx * dx + dy * dy)
    end
    -- Pilih lokasi transaksi (kumuh / gang / kolong): salah satu dari 3 terdekat yang jaraknya >= dealDistMin
    function P.pdhPickDealSpot(px, py)
        local D = P.pdh
        local c = D.cfg
        local all, far = {}, {}
        for _, sp in ipairs(c.dealSpots or {}) do
            local e = { sp = sp, d = math.sqrt((sp.x - px) ^ 2 + (sp.y - py) ^ 2) }
            if sp ~= D.lastDealSpot then all[#all + 1] = e end
        end
        if #all == 0 then
            for _, sp in ipairs(c.dealSpots or {}) do
                all[#all + 1] = { sp = sp, d = math.sqrt((sp.x - px) ^ 2 + (sp.y - py) ^ 2) }
            end
        end
        if #all == 0 then return nil end
        table.sort(all, function(a, b) return a.d < b.d end)
        for _, e in ipairs(all) do
            if e.d >= c.dealDistMin then far[#far + 1] = e end
        end
        local pool = (#far > 0) and far or all
        local e = pool[math.random(math.min(3, #pool))]
        D.lastDealSpot = e.sp
        return e.sp
    end
    function P.pdhFollowStart(rep, pedEntity)
        local D = P.pdh
        local c = D.cfg
        local px, py, pz = getCoords(pedEntity)
        if not px then return false end
        if rep.task == "cari" then
            if D.find then return false end
            local x, y, z, h = P.pdhPickRoadPoint(px, py, pz, c.findDistMin, c.findDistMax)
            D.find = { phase = "dispatch", x = x, y = y, z = z, h = h, item = rep.item or "barang" }
            notify("~b~[Dispatch] Tugas lanjutan: cari " .. D.find.item .. " milik pelapor.")
            notify("~y~Perkiraan lokasi " .. fmtDist(dist3(px, py, pz, x, y, z)) .. " dari posisimu. GPS aktif di peta.")
            return true
        elseif rep.task == "jual" then
            if D.dealer then return false end
            local sp = P.pdhPickDealSpot(px, py)
            if not sp then return false end
            D.dealer = { phase = "dispatch", x = sp.x, y = sp.y, z = sp.z, h = sp.h or math.random() * 360.0,
                         name = sp.name or "gang" }
            P.dispatchBeep()
            notify("~r~[Dispatch] Tugas lanjutan: transaksi narkoba dilaporkan di " .. D.dealer.name .. ".")
            notify("~y~Lokasi " .. fmtDist(dist3(px, py, pz, sp.x, sp.y, sp.z)) .. " dari posisimu. GPS aktif di peta.")
            return true
        end
        return false
    end
    function P.pdhFindCancel()
        if not P.pdh.find then return end
        P.pdh.find = nil
        notify("~y~[Cari] Pencarian barang dibatalkan.")
    end
    function P.pdhDealAbort(msg)
        local Z = P.pdh.dealer
        if Z and Z.ped and exists(Z.ped) then killEntity(Z.ped) end
        if Z and Z.buyer and not Z.buyerGone and exists(Z.buyer) then killEntity(Z.buyer) end
        P.pdh.dealer = nil
        if msg then notify("~y~[Selidik] " .. msg) end
    end
    function P.pdhDealSurrender(Z)
        local c = P.pdh.cfg
        ncall("CLEAR_PED_TASKS", Z.ped)
        ncall("TASK_PLAY_ANIM", Z.ped, c.handsUpDict, c.handsUpAnim, 8.0, -8.0, -1, 49, 0.0, false, false, false)
        ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", Z.ped, true)
        Z.phase, Z.phaseAt = "surrender", now()
        notify("~g~[Selidik] Terlapor menyerah! Dekati & tekan [>] untuk memborgol.")
    end
    function P.pdhFindTick(px, py, pz)
        local D = P.pdh
        local F = D.find
        if not F then return end
        if F.phase == "dispatch" then
            if P.pdhDist2(px, py, F.x, F.y) <= D.cfg.findNearDist then
                F.phase = "search"
                notify("~b~[Cari] Sudah dekat. Cari marker biru di sekitar, lalu tekan [>] di titiknya.")
            end
        elseif F.phase == "return" then
            if dist3(px, py, pz, DUTY_LOCATION.x, DUTY_LOCATION.y, DUTY_LOCATION.z) <= D.cfg.findHandoverDist then
                D.stats.barang = D.stats.barang + 1
                D.find = nil
                notify("~g~[Cari] " .. F.item .. " diserahkan ke SPKT untuk dikembalikan ke pemilik.")
                notify("~g~[Cari] Tugas selesai. Total barang ditemukan: " .. D.stats.barang)
            end
        end
    end
    -- TODONG: true kalau pemain memegang senjata api & mengarahkannya ke `target`
    -- cukup lama (aimHoldMs) dalam jarak aimDist dan ada garis pandang. `store` = tabel penyimpan timer.
    function P.pdhAimHold(store, target, px, py, pz)
        local c = P.pdh.cfg
        if not c.aimSurrender or not target or not exists(target) then
            if store then store.aimAt = nil end
            return false
        end
        local me = ped()
        local tx, ty, tz = getCoords(target)
        local aimed = false
        if tx and dist3(px, py, pz, tx, ty, tz) <= c.aimDist
            and truthy(ncall("IS_PED_ARMED", me, 4)) then
            local pid = ncall("PLAYER_ID")
            if truthy(ncall("IS_PLAYER_FREE_AIMING_AT_ENTITY", pid, target))
                or truthy(ncall("IS_PLAYER_TARGETTING_ENTITY", pid, target)) then
                -- kalau native LOS tidak tersedia (nil), anggap ada garis pandang
                local los = ncall("HAS_ENTITY_CLEAR_LOS_TO_ENTITY", me, target, 17)
                aimed = (los == nil) or truthy(los)
            end
        end
        if not aimed then
            store.aimAt = nil
            return false
        end
        local t = now()
        store.aimAt = store.aimAt or t
        return (t - store.aimAt) >= c.aimHoldMs
    end
    function P.pdhDealTick(px, py, pz)
        local D = P.pdh
        local Z = D.dealer
        if not Z then return end
        local c = D.cfg
        local t = now()
        local ph = Z.phase
        -- 1) menuju lokasi laporan
        if ph == "dispatch" then
            if P.pdhDist2(px, py, Z.x, Z.y) > c.dealSpawnDist then return end
            ncall("REQUEST_COLLISION_AT_COORD", Z.x, Z.y, Z.z)
            Z.hP = ncall("GET_HASH_KEY", c.dealPedModel)
            Z.hB = ncall("GET_HASH_KEY", D.PEDS[math.random(#D.PEDS)])
            Z.phase, Z.phaseAt = "load", t
            return
        end
        -- 2) terlapor dibuat saat kamu sudah dekat
        if ph == "load" then
            if type(Z.hP) ~= "number" or Z.hP == 0 then
                return P.pdhDealAbort("Model terlapor tidak ditemukan, tugas dibatalkan.")
            end
            local hB = (type(Z.hB) == "number" and Z.hB ~= 0) and Z.hB or Z.hP
            ncall("REQUEST_MODEL", Z.hP)
            ncall("REQUEST_MODEL", hB)
            if not (truthy(ncall("HAS_MODEL_LOADED", Z.hP)) and truthy(ncall("HAS_MODEL_LOADED", hB))) then
                if t - Z.phaseAt > c.modelTimeout then
                    return P.pdhDealAbort("Model terlapor gagal dimuat, tugas dibatalkan.")
                end
                return
            end
            ncall("REQUEST_COLLISION_AT_COORD", Z.x, Z.y, Z.z)
            ncall("REQUEST_ANIM_DICT", c.dealAnimDict)
            -- penjual & pembeli berhadapan (transaksi); animasi diputar begitu dict siap
            local p = P.pdhMakePed(Z.hP, Z.x, Z.y, Z.z, Z.h or 0.0, nil)
            local bx, by = offsetXY(Z.x, Z.y, Z.h or 0.0, 0.0, 1.2)
            local b = p and P.pdhMakePed(hB, bx, by, Z.z, ((Z.h or 0.0) + 180.0) % 360.0, nil) or nil
            ncall("SET_MODEL_AS_NO_LONGER_NEEDED", Z.hP)
            ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hB)
            if not p then return P.pdhDealAbort("Gagal membuat terlapor, tugas dibatalkan.") end
            Z.ped, Z.buyer, Z.phase, Z.phaseAt = p, b, "onscene", t
            notify("~r~[Selidik] Tampak dua orang sedang transaksi mencurigakan di " .. (Z.name or "lokasi")
                .. ". Dekati, tekan [>] untuk memeriksa.")
            return
        end
        if not exists(Z.ped) then
            return P.pdhDealAbort("Terlapor hilang, tugas dibatalkan.")
        end
        if truthy(ncall("IS_PED_DEAD_OR_DYING", Z.ped, true)) then
            return P.pdhDealAbort("Terlapor tidak bisa diproses, tugas dibatalkan.")
        end
        -- 2b) adegan transaksi: penjual & pembeli serah-terima; pembeli kabur kalau polisi mendekat
        if ph == "onscene" then
            if not Z.animOn then
                ncall("REQUEST_ANIM_DICT", c.dealAnimDict)
                if truthy(ncall("HAS_ANIM_DICT_LOADED", c.dealAnimDict)) then
                    ncall("TASK_PLAY_ANIM", Z.ped, c.dealAnimDict, c.dealAnimA, 8.0, -8.0, -1, 1, 0.0, false, false, false)
                    if Z.buyer and exists(Z.buyer) then
                        ncall("TASK_PLAY_ANIM", Z.buyer, c.dealAnimDict, c.dealAnimB, 8.0, -8.0, -1, 1, 0.0, false, false, false)
                    end
                    Z.animOn = true
                elseif t - Z.phaseAt > 8000 then
                    Z.animOn = true   -- dict gagal dimuat: penjual berdiri saja
                    ncall("TASK_START_SCENARIO_IN_PLACE", Z.ped, c.idle, 0, true)
                end
            end
            if Z.buyer and not Z.buyerGone and exists(Z.buyer) then
                local bx, by, bz = getCoords(Z.buyer)
                if bx and dist3(px, py, pz, bx, by, bz) <= c.dealBuyerFleeDist then
                    Z.buyerGone = true
                    ncall("CLEAR_PED_TASKS", Z.buyer)
                    ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", Z.buyer, false)
                    ncall("TASK_SMART_FLEE_PED", Z.buyer, ped(), 150.0, -1, false, false)
                    ncall("SET_PED_KEEP_TASK", Z.buyer, true)
                    D.leave[#D.leave + 1] = { peds = { Z.buyer }, at = t }
                    ncall("CLEAR_PED_TASKS", Z.ped)
                    ncall("TASK_START_SCENARIO_IN_PLACE", Z.ped, c.idle, 0, true)
                    notify("~y~[Selidik] Pembeli kabur melihat polisi. Penjual masih di lokasi, dekati & tekan [>].")
                end
            end
            return
        end
        -- 3) terlapor kabur: dikejar sampai tersusul / kehabisan tenaga -> menyerah
        if ph == "flee" then
            local x, y, z = getCoords(Z.ped)
            local d = x and dist3(px, py, pz, x, y, z) or 0.0
            local el = t - Z.phaseAt
            if d > c.dealLostDist then
                return P.pdhDealAbort("Terlapor lolos, tugas gagal.")
            end
            local aimed = P.pdhAimHold(Z, Z.ped, px, py, pz)
            if d <= c.dealCatchDist or el >= c.dealFleeMs or aimed then
                ncall("REQUEST_ANIM_DICT", c.handsUpDict)
                if not truthy(ncall("HAS_ANIM_DICT_LOADED", c.handsUpDict)) and el < c.dealFleeMs + 3000 then
                    return
                end
                P.pdhDealSurrender(Z)
                if aimed then
                    notify("~g~[Selidik] Terlapor ditodong dan langsung tunduk, tangan di atas!")
                end
            end
        end
    end
    function P.pdhFollowTick(pedEntity)
        local D = P.pdh
        if not (D.find or D.dealer) then return end
        local t = now()
        if t < (D.followAt or 0) then return end
        D.followAt = t + 250
        local px, py, pz = getCoords(pedEntity)
        if not px then return end
        P.pdhFindTick(px, py, pz)
        P.pdhDealTick(px, py, pz)
    end
    -- Blip tugas lanjutan: GPS + area saat menuju lokasi, blip mengikuti terlapor setelah muncul
    function P.pdhFollowBlipTick()
        local D = P.pdh
        local t = now()
        if t < (D.followBlipAt or 0) then return end
        D.followBlipAt = t + 500
        local c = D.cfg
        local F = D.find
        if not F then
            if D.findBlipOn then
                D.findBlipOn = false
                hideBlip("pdhFindBlip")
                hideBlip("pdhFindArea")
            end
        else
            local x, y, z = F.x, F.y, F.z
            if F.phase == "return" then x, y, z = DUTY_LOCATION.x, DUTY_LOCATION.y, DUTY_LOCATION.z end
            local b = ensureBlip("pdhFindBlip", x, y, z, 1, 3, "Barang Hilang")
            if b then
                if not D.findBlipOn then
                    D.findBlipOn = true
                    ncall("SET_BLIP_SCALE", b, 1.0)
                    ncall("SET_BLIP_FLASHES", b, true)
                end
                local route = (F.phase == "dispatch" or F.phase == "return")
                if route and F.routeFor ~= F.phase then
                    F.routeFor = F.phase
                    ncall("SET_BLIP_ROUTE", b, true)
                elseif (not route) and F.routeFor then
                    F.routeFor = nil
                    ncall("SET_BLIP_ROUTE", b, false)
                end
                if F.phase == "dispatch" then
                    ensureAreaBlip("pdhFindArea", x, y, z, c.findAreaR, 3)
                else
                    hideBlip("pdhFindArea")
                end
            end
        end
        local Z = D.dealer
        if not Z then
            if D.dealBlipOn then
                D.dealBlipOn = false
                hideBlip("pdhDealBlip")
                hideBlip("pdhDealArea")
            end
        else
            local x, y, z = Z.x, Z.y, Z.z
            if Z.ped and exists(Z.ped) then
                local ex, ey, ez = getCoords(Z.ped)
                if ex then x, y, z = ex, ey, ez end
            end
            local b = ensureBlip("pdhDealBlip", x, y, z, 1, 1, "Laporan Warga: Narkoba")
            if b then
                if not D.dealBlipOn then
                    D.dealBlipOn = true
                    ncall("SET_BLIP_SCALE", b, 1.0)
                    ncall("SET_BLIP_FLASHES", b, true)
                end
                local route = (Z.phase == "dispatch")
                if route and not Z.routeOn then
                    Z.routeOn = true
                    ncall("SET_BLIP_ROUTE", b, true)
                elseif (not route) and Z.routeOn then
                    Z.routeOn = false
                    ncall("SET_BLIP_ROUTE", b, false)
                end
                if Z.phase == "dispatch" or Z.phase == "load" then
                    ensureAreaBlip("pdhDealArea", Z.x, Z.y, Z.z, c.dealAreaR, 1)
                else
                    hideBlip("pdhDealArea")
                end
            end
        end
    end
    -- Petunjuk [>] tugas lanjutan. Mengembalikan true kalau tombol [>] dipakai petunjuk itu.
    function P.pdhFollowPrompt(pedEntity, onFoot, pressed)
        local D = P.pdh
        local c = D.cfg
        local px, py, pz = getCoords(pedEntity)
        if not px then return false end
        -- cari barang hilang
        local F = D.find
        if F and F.phase == "search" then
            local d2 = P.pdhDist2(px, py, F.x, F.y)
            if d2 <= 80.0 then
                local mz = (d2 <= 40.0) and (pz - 1.0) or (F.z - 1.0)
                ncall("DRAW_MARKER", MARKER_TYPE, F.x, F.y, mz,
                    0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.2, 1.2, 1.0,
                    0, 120, 255, 150, false, false, 2, false, nil, nil, false)
            end
            if d2 <= c.findReach + 6.0 then
                if not onFoot then
                    drawHelpText("~y~Turun dari kendaraan untuk mencari barang.")
                    return false
                end
                if d2 > c.findReach then
                    drawHelpText("~y~Dekati marker biru untuk mencari barang.")
                    return false
                end
                ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
                blockPhone()
                drawHelpText("~g~[>]~s~ CARI " .. string.upper(F.item))
                if pressed(CTRL_NEXT) then
                    startTask("Mencari " .. F.item .. " di sekitar lokasi...", c.findSearchMs, function()
                        if D.find ~= F then return end
                        F.phase = "return"
                        notify("~g~[Cari] " .. F.item .. " ditemukan! Bawa kembali ke Polsek (GPS aktif) untuk diserahkan.")
                    end)
                end
                return true
            end
            return false
        end
        -- penjual narkoba
        local Z = D.dealer
        if Z and Z.ped and exists(Z.ped) then
            local ph = Z.phase
            if ph == "onscene" or ph == "surrender" or ph == "cuffed" then
                local d = distToEntity(pedEntity, Z.ped)
                if d > 15.0 then return false end
                if not onFoot then
                    drawHelpText("~y~Turun dari kendaraan untuk menangani terlapor.")
                    return false
                end
                local need = (ph == "onscene") and c.dealPromptDist or c.dealCuffDist
                if ph == "cuffed" then need = c.dealPromptDist end
                if d > need then
                    drawHelpText("~y~Dekati terlapor.")
                    return false
                end
                ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
                blockPhone()
                if ph == "onscene" then
                    drawHelpText("~r~[>]~s~ PERIKSA TERLAPOR")
                    if pressed(CTRL_NEXT) then
                        ncall("REQUEST_ANIM_DICT", c.handsUpDict)
                        startTask("Memeriksa & menggeledah terlapor...", 5000, function()
                            if D.dealer ~= Z or not exists(Z.ped) then return end
                            Z.phase, Z.phaseAt = "flee", now()
                            if math.random() < c.dealFleeChance then
                                ncall("CLEAR_PED_TASKS", Z.ped)
                                ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", Z.ped, false)
                                ncall("TASK_SMART_FLEE_PED", Z.ped, ped(), 150.0, -1, false, false)
                                notify("~r~[Selidik] Ditemukan barang mencurigakan, terlapor KABUR! Kejar!")
                            else
                                Z.phaseAt = now() - c.dealFleeMs   -- langsung menyerah
                                notify("~y~[Selidik] Ditemukan barang mencurigakan, terlapor tidak melawan.")
                            end
                        end)
                    end
                elseif ph == "surrender" then
                    drawHelpText("~g~[>]~s~ BORGOL TERLAPOR")
                    if pressed(CTRL_NEXT) then
                        ncall("REQUEST_ANIM_DICT", c.cuffDict)
                        startTask("Memborgol terlapor...", 5000, function()
                            if D.dealer ~= Z or not exists(Z.ped) then return end
                            P.pdhApplyCuffs({ peds = { Z.ped } })
                            Z.phase, Z.phaseAt = "cuffed", now()
                            notify("~g~[Selidik] Terlapor diborgol. Amankan barang bukti: tekan [>] lagi di dekat terlapor.")
                        end, nil, c.cuffCopAnim)
                    end
                else
                    drawHelpText("~g~[>]~s~ AMANKAN BARANG BUKTI")
                    if pressed(CTRL_NEXT) then
                        startTask("Mengamankan barang bukti & membuat berita acara...", 5000, function()
                            if D.dealer ~= Z then return end
                            if exists(Z.ped) then
                                local x, y, z = getCoords(Z.ped)
                                P.pdhStartArrest({ peds = { Z.ped }, x = x or Z.x, y = y or Z.y, z = z or Z.z, h = Z.h or 0.0 })
                            end
                            D.stats.narkoba = D.stats.narkoba + 1
                            D.dealer = nil
                            notify("~g~[Selidik] Barang bukti diamankan, terlapor menunggu mobil polisi ke Polsek.")
                            notify("~g~[Selidik] Kasus selesai. Total penjual narkoba ditangkap: " .. D.stats.narkoba)
                        end, P.cfg.clip)
                    end
                end
                return true
            end
        end
        return false
    end
    function P.pdhRowsTugas(pedEntity)
        local D = P.pdh
        local rows = {}
        local function info(text)
            return { label = text, disabled = true, act = function() end }
        end
        if not (D.find or D.dealer) then
            rows[#rows + 1] = info("(tidak ada tugas lanjutan)")
            rows[#rows + 1] = { label = "Kembali", act = function() P.pdhBack() end }
            return rows, "TUGAS LAPORAN WARGA"
        end
        if D.find then
            local st = { dispatch = "Menuju lokasi (GPS aktif)", search = "Cari marker biru ([>])",
                         ["return"] = "Serahkan ke Polsek (GPS aktif)" }
            rows[#rows + 1] = info("Cari " .. D.find.item .. ": " .. (st[D.find.phase] or "-"))
            rows[#rows + 1] = { label = "Batalkan Pencarian Barang", act = function()
                P.pdhFindCancel()
                P.pdhBack()
            end }
        end
        if D.dealer then
            local st = { dispatch = "Menuju lokasi (GPS aktif)", load = "Mendekati lokasi",
                         onscene = "Periksa terlapor ([>])", flee = "KEJAR terlapor!",
                         surrender = "Borgol terlapor ([>])", cuffed = "Amankan barang bukti ([>])" }
            rows[#rows + 1] = info("Penjual narkoba: " .. (st[D.dealer.phase] or "-"))
            rows[#rows + 1] = { label = "Batalkan Penyelidikan", act = function()
                P.pdhDealAbort("Penyelidikan dibatalkan.")
                P.pdhBack()
            end }
        end
        rows[#rows + 1] = { label = "Kembali", act = function() P.pdhBack() end }
        return rows, "TUGAS LAPORAN WARGA"
    end
    ----------------------------------------------------------------
    -- MENU UTAMA PDH
    ----------------------------------------------------------------
    function P.pdhRows(pedEntity, screen)
        if screen == "pdh_spkt" then return P.pdhRowsSpkt(pedEntity) end
        if screen == "pdh_kasus" then return P.pdhRowsKas(pedEntity) end
        if screen == "pdh_curi" then return P.pdhRowsTheft(pedEntity) end
        if screen == "pdh_tugas" then return P.pdhRowsTugas(pedEntity) end
        local D = P.pdh
        local pdl = (P.pdhMode() == "pdl")
        local rows = {}
        if pdl then
            -- PDL (lapangan): patroli dialogis + gangguan kamtibmas
            local pat = D.patrol
            if pat then
                rows[#rows + 1] = { label = "Patroli Dialogis", right = pat.idx .. "/" .. #pat.pts, act = function()
                    notify("~y~[Patroli] Ikuti titik di peta, cukup berhenti di titik kuning untuk sambang warga.")
                    P.ui.open = false
                end }
                rows[#rows + 1] = { label = "Lewati Titik Ini", act = function() P.pdhNextPoint(false) end }
                rows[#rows + 1] = { label = "Batalkan Patroli", act = function() P.pdhEndPatrol(true) end }
            else
                rows[#rows + 1] = { label = "Mulai Patroli Dialogis", act = function()
                    P.pdhStartPatrol(pedEntity)
                    P.ui.open = false
                end }
            end
            rows[#rows + 1] = { label = "Gangguan Kamtibmas",
                right = D.kas and "AKTIF" or (D.pending and "PANGGILAN" or nil),
                act = function() gotoScreen("pdh_kasus") end }
        else
            -- PDH (dinas harian): pelayanan SPKT
            if D.theft then
                rows[#rows + 1] = { label = "Lacak Kendaraan Hilang", right = "AKTIF",
                    act = function() gotoScreen("pdh_curi") end }
            end
            if D.find or D.dealer then
                rows[#rows + 1] = { label = "Tugas Laporan Warga", right = "AKTIF",
                    act = function() gotoScreen("pdh_tugas") end }
            end
        end
        for _, r in ipairs(P.ext.rows(pedEntity, pdl)) do rows[#rows + 1] = r end
        rows[#rows + 1] = { label = "Statistik Tugas", act = function()
            if pdl then
                P.ext.statsNotify(true)
                notify("~b~[Statistik PDL] Patroli: " .. D.stats.patroli .. " | Kamtibmas: " .. D.stats.kamtibmas
                    .. " | Tawuran dibubarkan: " .. D.stats.tawuran)
            else
                P.ext.statsNotify(false)
                notify("~b~[Statistik PDH] Laporan SPKT dilayani: " .. D.stats.spkt
                    .. " | Kendaraan hilang ditemukan: " .. D.stats.curanmor
                    .. " | Barang ditemukan: " .. D.stats.barang
                    .. " | Penjual narkoba ditangkap: " .. D.stats.narkoba)
            end
        end }
        rows[#rows + 1] = { label = "Tutup", act = function() P.ui.open = false end }
        return rows, pdl and "MENU POLISI PDL" or "MENU POLISI PDH"
    end
    function P.pdhAutoTick()
        local D = P.pdh
        if P.pdhMode() ~= "pdl" then return end
        if not D.cfg.autoDispatch or D.kas or D.pending or D.theft then return end
        local t = now()
        if D.nextAt == 0 then
            D.nextAt = t + D.cfg.autoMinMs + math.random() * (D.cfg.autoMaxMs - D.cfg.autoMinMs)
            return
        end
        if t < D.nextAt then return end
        D.nextAt = 0
        if not P.pdhStartKasDispatch(ped()) then
            D.nextAt = t + 30000   -- lokasi belum ketemu, coba lagi sebentar lagi
        end
    end
    function P.pdhReset()
        local D = P.pdh
        D.spawn, D.pending, D.nextAt = nil, false, 0
        D.spktNextAt, D.spktWaiting, D.spktBlipOn = 0, false, false
        hideBlip("pdhSpktBlip")
        if D.spkt and D.spkt.ped then killEntity(D.spkt.ped) end
        D.spkt = nil
        if D.kas and D.kas.peds then
            for _, p in ipairs(D.kas.peds) do killEntity(p) end
        end
        D.kas = nil
        D.kasBlipFor = nil
        hideBlip("pdhKasBlip")
        hideBlip("pdhKasArea")
        if D.theft then P.pdhTheftClean(D.theft) end
        D.theft = nil
        D.theftBlipOn, D.theftRoute, D.theftArea = false, false, false
        hideBlip("pdhTheftBlip")
        hideBlip("pdhTheftArea")
        if D.dealer and D.dealer.ped then killEntity(D.dealer.ped) end
        if D.dealer and D.dealer.buyer then killEntity(D.dealer.buyer) end
        D.dealer, D.find = nil, nil
        D.findBlipOn, D.dealBlipOn = false, false
        hideBlip("pdhFindBlip")
        hideBlip("pdhFindArea")
        hideBlip("pdhDealBlip")
        hideBlip("pdhDealArea")
        for _, J in ipairs(D.arrests) do P.pdhArrestCleanup(J) end
        D.arrests = {}
        for _, j in ipairs(D.leave) do
            for _, p in ipairs(j.peds) do killEntity(p) end
        end
        D.leave = {}
        if D.patrol then
            for _, pt in ipairs(D.patrol.pts) do P.pdhTawKill(pt) end
        end
        D.patrol = nil
        hideBlip("pdhPatrolBlip")
        hideBlip("pdhTawArea")
    end
    function P.pdhTick(pedEntity)
        local D = P.pdh
        P.pdhUpdateSpawn()
        P.pdhLeaveTick()
        P.pdhAutoTick()
        P.pdhSpktAutoTick(pedEntity)
        P.pdhKasFightTick()
        P.pdhKasBlipTick()
        P.pdhArrestTick()
        P.pdhTawuranTick(pedEntity)
        P.pdhTawFightTick()
        P.pdhKasDispatchTick(pedEntity)
        pcall(P.ext.tick, pedEntity)   -- kejar / amankan tersangka (cek identitas, razia)
        P.pdhTheftTick(pedEntity)
        P.pdhTheftBlipTick()
        P.pdhFollowTick(pedEntity)
        P.pdhFollowBlipTick()
        -- dekat marker duty: menu duty yang dipakai, menu PDH ditutup
        local px, py, pz = getCoords(pedEntity)
        if px and dist3(px, py, pz, DUTY_LOCATION.x, DUTY_LOCATION.y, DUTY_LOCATION.z) <= INTERACT_DIST + 1.0 then
            P.ui.open = false
            return
        end
        if P.task then
            blockPhone()
            updateTask(pedEntity)
            return
        end
        ncall("DISABLE_CONTROL_ACTION", 0, POLANTAS_MENU_KEY, true)
        local function pressed(c)
            return truthy(ncall("IS_DISABLED_CONTROL_JUST_PRESSED", 0, c))
        end
        if not P.ui.open then
            local onFoot = not truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false))
            local promptShown = false
            -- marker menu SPKT (PDH): berdiri di marker, tekan [>] buka menu SPKT
            if px and P.pdhMode() == "pdh" then
                local m = D.cfg.spktMenuPos
                local dm = dist3(px, py, pz, m.x, m.y, m.z)
                if dm <= DRAW_DIST then
                    ncall("DRAW_MARKER", MARKER_TYPE, m.x, m.y, m.z - 1.0,
                        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.2, 1.2, 1.0,
                        60, 200, 120, 150, false, false, 2, false, nil, nil, false)
                    if onFoot and dm <= D.cfg.spktMenuDist then
                        promptShown = true
                        ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
                        blockPhone()
                        drawHelpText("~g~[>]~s~ MENU SPKT")
                        if pressed(CTRL_NEXT) then
                            P.ui.open = true
                            P.ui.lakaDirect = true
                            gotoScreen("pdh_spkt")
                            return
                        end
                    end
                end
            end
            -- titik patroli aktif: marker kuning, berhenti di titik = sambang otomatis
            local pat = D.patrol
            if pat and px then
                local pt = pat.pts[pat.idx]
                if pt then
                    ncall("DRAW_MARKER", MARKER_TYPE, pt.x, pt.y, pt.z - 1.0,
                        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2.0, 2.0, 1.0,
                        255, 200, 0, 150, false, false, 2, false, nil, nil, false)
                    local dx, dy = px - pt.x, py - pt.y
                    if math.sqrt(dx * dx + dy * dy) <= D.cfg.patrolReach then
                        promptShown = true
                        local taw = pt.taw
                        if taw and taw.phase == "onscene" then
                            -- ada tawuran: harus turun & bubarkan dengan [>]
                            D.stopAt = nil
                            if onFoot then
                                ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
                                blockPhone()
                                drawHelpText("~r~[>]~s~ BUBARKAN TAWURAN")
                                if pressed(CTRL_NEXT) then
                                    P.pdhDoBubarkan(pt)
                                    return
                                end
                            else
                                drawHelpText("~y~Turun dari kendaraan untuk membubarkan tawuran.")
                            end
                        elseif pt.tawuran then
                            D.stopAt = nil
                            drawHelpText("~y~Memeriksa situasi sekitar...")
                        else
                            -- situasi aman: cukup berhenti di titik kuning, sambang jalan otomatis
                            local ent = onFoot and pedEntity or ncall("GET_VEHICLE_PED_IS_IN", pedEntity, false)
                            local sp = ncall("GET_ENTITY_SPEED", ent)
                            if type(sp) == "number" and sp < 1.0 then
                                D.stopAt = D.stopAt or now()
                                if now() - D.stopAt >= D.cfg.patrolStopMs then
                                    D.stopAt = nil
                                    P.pdhDoSambang(pt)
                                    return
                                end
                                drawHelpText("~y~Menyambangi warga: " .. pt.name)
                            else
                                D.stopAt = nil
                                drawHelpText("~y~Berhenti di titik untuk sambang warga: " .. pt.name)
                            end
                        end
                    else
                        D.stopAt = nil
                    end
                end
            end
            -- kendaraan curian: [>] borgol pelaku / amankan kendaraan
            if (not promptShown) and px and D.theft then
                if P.pdhTheftPrompt(pedEntity, onFoot, pressed) then promptShown = true end
            end
            -- tugas lanjutan laporan warga: [>] cari barang / periksa, borgol, amankan barang bukti
            if (not promptShown) and px and (D.find or D.dealer) then
                if P.pdhFollowPrompt(pedEntity, onFoot, pressed) then promptShown = true end
            end
            -- di dekat lokasi keributan / warga pelapor: [>] buka menu kasusnya
            if (not promptShown) and onFoot and px then
                local target
                local K = D.kas
                local S = D.spkt
                if K and K.phase == "onscene" and dist3(px, py, pz, K.x, K.y, K.z) <= D.cfg.promptDist then
                    target = "pdh_kasus"
                elseif S and S.phase == "present" and exists(S.ped)
                    and distToEntity(pedEntity, S.ped) <= D.cfg.wargaDist then
                    target = "pdh_spkt"
                end
                if target then
                    promptShown = true
                    ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
                    blockPhone()
                    drawHelpText(target == "pdh_kasus" and "~g~[>]~s~ MENU KAMTIBMAS" or "~g~[>]~s~ MENU SPKT")
                    if pressed(CTRL_NEXT) then
                        P.ui.open = true
                        P.ui.lakaDirect = true
                        gotoScreen(target)
                        return
                    end
                end
            end
            -- jalan kaki tanpa petunjuk lain: [>] buka menu PDH
            if onFoot and not promptShown then
                ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
                if pressed(CTRL_NEXT) then
                    P.ui.open = true
                    P.ui.lakaDirect = false
                    gotoScreen("pdh_main")
                    return
                end
            end
            local tag = (P.pdhMode() == "pdl") and "PDL" or "PDH"
            local hint = onFoot and ("[>] / F6 : Menu " .. tag) or ("F6 : Menu " .. tag)
            if D.patrol then hint = hint .. "  [PATROLI]" end
            if D.kas then hint = hint .. "  [KAMTIBMAS]" end
            if D.pending then hint = hint .. "  [PANGGILAN]" end
            if D.theft then hint = hint .. "  [LACAK]" end
            if D.find or D.dealer then hint = hint .. "  [TUGAS]" end
            drawTextRight(hint, 0.99, 0.955, 0.34, 255, 255, 255, 220)
            if pressed(POLANTAS_MENU_KEY) then
                P.ui.open = true
                P.ui.lakaDirect = false
                gotoScreen("pdh_main")
            end
            return
        end
        for _, c in ipairs({ CTRL_UP, CTRL_DOWN, CTRL_PREV, CTRL_NEXT, CTRL_CONFIRM, CTRL_CONFIRM2, CTRL_BACK }) do
            ncall("DISABLE_CONTROL_ACTION", 0, c, true)
        end
        blockPhone()
        local sc = P.ui.screen
        local mode = P.pdhMode()
        local okScreen = (sc == "pdh_main") or ((sc == "pdh_spkt" or sc == "pdh_curi" or sc == "pdh_tugas") and mode == "pdh")
            or (sc == "pdh_kasus" and mode == "pdl")
        if not okScreen then
            gotoScreen("pdh_main")
            sc = "pdh_main"
        end
        local rows, title = P.pdhRows(pedEntity, sc)
        local n = #rows
        if n == 0 then return end
        if P.ui.cursor > n then P.ui.cursor = n end
        if P.ui.cursor < 1 then P.ui.cursor = 1 end
        drawList(title, rows, P.ui.cursor)
        if pressed(POLANTAS_MENU_KEY) then
            P.ui.open = false
        elseif pressed(CTRL_DOWN) then
            P.ui.cursor = (P.ui.cursor % n) + 1
        elseif pressed(CTRL_UP) then
            P.ui.cursor = ((P.ui.cursor - 2) % n) + 1
        elseif pressed(CTRL_CONFIRM) or pressed(CTRL_CONFIRM2) then
            local row = rows[P.ui.cursor]
            if row and row.act then row.act() end
        elseif pressed(CTRL_PREV) or pressed(CTRL_BACK) then
            if sc == "pdh_main" then
                P.ui.open = false
            else
                P.pdhBack()
            end
        end
    end
    ----------------------------------------------------------------
    -- FITUR REALISTIS TAMBAHAN PER DIVISI (Polantas / PDH / PDL)
    --   POLANTAS (Satlantas):
    --     * Speed Gun (Radar)  : HUD kecepatan kendaraan di depan; "Hentikan Target Radar" -> tilang
    --                            dengan kecepatan terukur tercatat (Ps.287(5) UU LLAJ)
    --     * Tes Alkohol        : di menu tilang; positif = pelanggaran Ps.283 (mengemudi tidak wajar/mabuk)
    --     * TNKB tidak sesuai  : ikut dicek saat periksa surat & kelengkapan (Ps.280)
    --     * Gatur Lalu Lintas  : mengatur arus di persimpangan (pos gatur pagi/sore)
    --   PDH (SPKT / Reskrim ringan):
    --     * Cek Identitas Warga: periksa KTP + konfirmasi DPO ke Piket SPKT lewat radio;
    --                            kalau cocok DPO: tersangka kabur (dikejar) atau menyerah -> borgol -> Polsek
    --     * Cek Plat Nomor ERI : pajak/STNK mati, TNKB tidak sesuai, terindikasi kendaraan hilang
    --   PDL (Sabhara / Samapta):
    --     * Razia Geledah Warga: pat-down warga mencurigakan (Operasi Cipta Kondisi):
    --                            miras (disita + dibina), senjata tajam (UU Darurat 12/1951),
    --                            narkotika (UU 35/2009) -> borgol -> mobil polisi ke Polsek
    -- Semua state ada di P.ext (tidak menambah variabel local level atas -> aman dari batas 200 local).
    ----------------------------------------------------------------
    P.ext = {
        radarOn = false, radarAt = 0, radarT = nil,
        suspect = nil,    -- { ped, kind, label } tersangka menyerah, menunggu diborgol
        chase   = nil,    -- { ped, kind, giveUpAt, untilAt } tersangka kabur
        buf     = nil,
        cfg = {
            civRadius     = 7.0,    -- jarak maks. warga yang bisa diperiksa (kalau tidak dibidik)
            maxDist       = 8.0,    -- jarak maks. warga yang dibidik
            useClosestPed = true,   -- false = TIDAK memakai GET_CLOSEST_PED (kalau game crash saat cek warga); warga hanya lewat bidikan
            stayDist      = 15.0,   -- warga yang kamu tinggalkan lebih jauh dari ini -> pemeriksaan batal
            -- Cek identitas (PDH)
            dpoChance     = 0.08,   -- peluang identitas cocok DPO
            dpoFleeChance = 0.45,   -- peluang tersangka DPO kabur (sisanya menyerah)
            noKtpChance   = 0.15,   -- peluang warga tidak bawa KTP
            -- Razia geledah (PDL)
            mirasChance    = 0.14,
            sajamChance    = 0.12,
            narkobaChance  = 0.07,
            -- ERI cek plat (PDH)
            pajakChance   = 0.10,
            tnkbChance    = 0.05,
            hilangChance  = 0.04,
            -- Kejar tersangka
            chaseGiveUpMs = 9000,   -- setelah ini tersangka kelelahan & menyerah kalau kamu masih dalam radius giveUpDist
            giveUpDist    = 30.0,
            chaseLostDist = 110.0,  -- lebih jauh dari ini = tersangka lolos
            chaseMaxMs    = 40000,
            catchDist     = 3.5,
            -- Polantas
            alkoholChance = 0.12,
            gaturMs       = 25000,
            radarRange    = { 18.0, 38.0, 62.0 },   -- titik pemindaian radar di depanmu (m)
        },
        CRIMES = { "pencurian dengan pemberatan (curat)", "penipuan", "penganiayaan", "penggelapan", "pencurian kendaraan bermotor (curanmor)" },
    }
    -- ---------- util umum ----------
    function P.ext.civOk(e, me)
        if type(e) ~= "number" or e == 0 or e == me or not exists(e) then return false end
        if not truthy(ncall("IS_ENTITY_A_PED", e)) then return false end
        if not truthy(ncall("IS_PED_HUMAN", e)) then return false end
        if truthy(ncall("IS_PED_A_PLAYER", e)) then return false end
        if truthy(ncall("IS_PED_DEAD_OR_DYING", e, true)) then return false end
        if truthy(ncall("IS_PED_IN_ANY_VEHICLE", e, false)) then return false end
        local ty = ncall("GET_PED_TYPE", e)
        if ty == 6 or ty == 27 or ty == 29 then return false end   -- polisi / SWAT / tentara
        -- hanya warga acak (ambient); ped misi script lain tidak disentuh
        local pt = ncall("GET_ENTITY_POPULATION_TYPE", e)
        if type(pt) == "number" and (pt < 1 or pt > 5) then return false end
        return true
    end
    -- Warga yang dibidik; kalau tidak ada -> warga terdekat dalam civRadius
    function P.ext.nearestCiv(me)
        local E = P.ext
        local px, py, pz = getCoords(me)
        if not px then return nil end
        if not (native and native.alloc and native.peek and native.poke) then return nil end
        E.buf = E.buf or native.alloc(8)
        local pid = ncall("PLAYER_ID")
        if pid ~= nil and truthy(ncall("IS_PLAYER_FREE_AIMING", pid)) then
            native.poke(E.buf, "i32", 0)
            if truthy(ncall("GET_ENTITY_PLAYER_IS_FREE_AIMING_AT", pid, E.buf)) then
                local h = native.peek(E.buf, "i32")
                if E.civOk(h, me) then
                    local tx, ty, tz = getCoords(h)
                    if tx and dist3(px, py, pz, tx, ty, tz) <= E.cfg.maxDist then return h end
                end
            end
        end
        if E.cfg.useClosestPed then
            native.poke(E.buf, "i32", 0)
            local ok = ncall("GET_CLOSEST_PED", px, py, pz, E.cfg.civRadius, true, true, E.buf, false, true, -1)
            if truthy(ok) then
                local h = native.peek(E.buf, "i32")
                if E.civOk(h, me) then return h end
            end
        end
        return nil
    end
    function P.ext.hold(tgt, me)
        ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", tgt, true)
        ncall("CLEAR_PED_TASKS", tgt)
        ncall("TASK_TURN_PED_TO_FACE_ENTITY", tgt, me, 2500)
    end
    function P.ext.release(tgt)
        if tgt and exists(tgt) then
            ncall("CLEAR_PED_TASKS", tgt)
            ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", tgt, false)
            if not truthy(ncall("IS_PED_DEAD_OR_DYING", tgt, true)) then
                ncall("TASK_WANDER_STANDARD", tgt, 10.0, 10)
            end
        end
    end
    function P.ext.stillThere(tgt, me)
        local E = P.ext
        if (not tgt) or (not exists(tgt)) or truthy(ncall("IS_PED_DEAD_OR_DYING", tgt, true)) then
            notify("~y~[Pemeriksaan] Warga sudah tidak ada.")
            return false
        end
        if distToEntity(me, tgt) > E.cfg.stayDist then
            notify("~y~[Pemeriksaan] Warga sudah terlalu jauh, pemeriksaan dibatalkan.")
            E.release(tgt)
            return false
        end
        return true
    end
    function P.ext.kindLabel(kind)
        if kind == "dpo" then return "DPO" end
        if kind == "sajam" then return "SAJAM" end
        if kind == "narkoba" then return "NARKOBA" end
        return "TERSANGKA"
    end
    -- tersangka menyerah (tangan di atas) -> tinggal diborgol lewat menu
    function P.ext.surrender(tgt, me, kind)
        local E = P.ext
        ncall("CLEAR_PED_TASKS", tgt)
        ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", tgt, true)
        ncall("TASK_HANDS_UP", tgt, -1, me, -1, false)
        E.suspect = { ped = tgt, kind = kind }
        E.chase = nil
        notify("~g~[" .. E.kindLabel(kind) .. "] Tersangka menyerah, tangan di atas. Dekati lalu buka menu: Borgol & Amankan ke Polsek.")
    end
    -- ---------- borgol & jemput Polsek (memakai sistem arrest PDH/PDL yang sudah ada) ----------
    function P.ext.arrest(me)
        local E, D = P.ext, P.pdh
        local S = E.suspect
        if not S or not exists(S.ped) then
            E.suspect = nil
            notify("~y~[Polsek] Tidak ada tersangka yang menunggu.")
            return
        end
        if distToEntity(me, S.ped) > 4.0 then
            notify("~y~[Polsek] Dekati tersangka dulu (< 4 m).")
            return
        end
        ncall("REQUEST_ANIM_DICT", D.cfg.cuffDict)
        startTask("Memborgol tersangka...", 5000, function()
            if E.suspect ~= S or not exists(S.ped) then return end
            local x, y, z = getCoords(S.ped)
            local h = ncall("GET_ENTITY_HEADING", S.ped) or 0.0
            P.pdhStartArrest({ peds = { S.ped }, x = x or 0.0, y = y or 0.0, z = z or 0.0, h = h })
            D.stats.diamankan = (D.stats.diamankan or 0) + 1
            if S.kind == "dpo" then D.stats.dpo = (D.stats.dpo or 0) + 1 end
            E.suspect = nil
            notify("~g~[Polsek] Tersangka (" .. E.kindLabel(S.kind) .. ") diborgol. Dibuat " .. P.pdhDocNo("BAP") .. " (Berita Acara Pemeriksaan).")
        end, nil, D.cfg.cuffCopAnim)
    end
    -- ---------- PDH: cek identitas (KTP) + DPO ----------
    function P.ext.dpoFound(tgt, me)
        local E = P.ext
        local crime = E.CRIMES[math.random(#E.CRIMES)]
        notify("~r~[DPO] Identitas COCOK dengan Daftar Pencarian Orang " .. P.pdhDocNo("DPO") .. " (" .. crime .. ").")
        if math.random() < E.cfg.dpoFleeChance then
            local t = now()
            ncall("CLEAR_PED_TASKS", tgt)
            ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", tgt, false)
            ncall("TASK_SMART_FLEE_PED", tgt, me, 300.0, -1, false, false)
            ncall("SET_PED_KEEP_TASK", tgt, true)
            E.chase = { ped = tgt, kind = "dpo", giveUpAt = t + E.cfg.chaseGiveUpMs, untilAt = t + E.cfg.chaseMaxMs }
            notify("~r~[DPO] Tersangka KABUR! Kejar sampai dekat (< " .. E.cfg.catchDist .. " m).")
        else
            E.surrender(tgt, me, "dpo")
        end
    end
    function P.ext.idCheck(me)
        local E, D = P.ext, P.pdh
        if E.suspect or E.chase then
            notify("~y~[Identitas] Selesaikan penanganan tersangka dulu.")
            return
        end
        local tgt = E.nearestCiv(me)
        if not tgt then
            notify("~y~[Identitas] Tidak ada warga di dekatmu. Dekati warga (< " .. E.cfg.civRadius .. " m) atau bidik dia.")
            return
        end
        E.hold(tgt, me)
        startTask("Memeriksa KTP warga...", 4500, function()
            if not E.stillThere(tgt, me) then return end
            startTask("Konfirmasi data DPO ke Piket SPKT (radio)...", 4000, function()
                if not E.stillThere(tgt, me) then return end
                D.stats.identitas = (D.stats.identitas or 0) + 1
                local r = math.random()
                if r < E.cfg.dpoChance then
                    E.dpoFound(tgt, me)
                elseif r < E.cfg.dpoChance + E.cfg.noKtpChance then
                    notify("~y~[Identitas] Warga TIDAK membawa KTP. Data dicek lewat NIK lisan, tidak ada catatan. Diberi teguran agar membawa identitas.")
                    E.release(tgt)
                else
                    notify("~g~[Identitas] KTP sesuai, tidak ada catatan DPO. Warga dipersilakan melanjutkan aktivitas.")
                    E.release(tgt)
                end
            end, nil, P.cfg.radioAnim)
        end, P.cfg.clip)
    end
    -- ---------- PDH: cek plat nomor lewat ERI (Electronic Registration & Identification) ----------
    function P.ext.eri(me)
        local E, D = P.ext, P.pdh
        local veh = findNearbyVehicle(me)
        if not veh then veh = findFrontVehicle(me) end
        if not veh then
            notify("~y~[ERI] Tidak ada kendaraan di dekat / di depanmu.")
            return
        end
        local plate = ncall("GET_VEHICLE_NUMBER_PLATE_TEXT", veh)
        plate = (type(plate) == "string" and plate ~= "") and plate or "-"
        startTask("Cek plat " .. plate .. " lewat ERI...", 4500, function()
            D.stats.plat = (D.stats.plat or 0) + 1
            local c, r = E.cfg, math.random()
            if r < c.pajakChance then
                notify("~r~[ERI] " .. plate .. ": pajak / STNK MATI. Pengemudi diarahkan ke Samsat; kalau tetap dipakai bisa ditilang Ps.288(1).")
            elseif r < c.pajakChance + c.tnkbChance then
                notify("~r~[ERI] " .. plate .. ": data TNKB TIDAK sesuai STNK terdaftar (dugaan plat palsu). Laporkan ke Reskrim.")
            elseif r < c.pajakChance + c.tnkbChance + c.hilangChance then
                notify("~r~[ERI] " .. plate .. ": terdaftar sebagai KENDARAAN HILANG (curanmor). Koordinasi dengan Piket SPKT, jangan lepas pengemudi.")
            else
                notify("~g~[ERI] " .. plate .. ": terdaftar sah, pajak hidup, tidak ada catatan.")
            end
        end, nil, P.cfg.radioAnim)
    end
    -- ---------- PDL: razia geledah warga (Operasi Cipta Kondisi) ----------
    function P.ext.search(me)
        local E, D = P.ext, P.pdh
        if E.suspect or E.chase then
            notify("~y~[Razia] Selesaikan penanganan tersangka dulu.")
            return
        end
        local tgt = E.nearestCiv(me)
        if not tgt then
            notify("~y~[Razia] Tidak ada warga di dekatmu. Dekati warga (< " .. E.cfg.civRadius .. " m) atau bidik dia.")
            return
        end
        E.hold(tgt, me)
        ncall("TASK_HANDS_UP", tgt, -1, me, -1, false)
        startTask("Menggeledah badan (pat-down)...", 5500, function()
            if not E.stillThere(tgt, me) then return end
            D.stats.geledah = (D.stats.geledah or 0) + 1
            local c, r = E.cfg, math.random()
            if r < c.mirasChance then
                D.stats.miras = (D.stats.miras or 0) + 1
                notify("~y~[Razia] Ditemukan MIRAS (botol) tanpa izin. Miras disita, warga dibina dan dicatat (tindak pidana ringan).")
                E.release(tgt)
            elseif r < c.mirasChance + c.sajamChance then
                D.stats.sajam = (D.stats.sajam or 0) + 1
                notify("~r~[Razia] Ditemukan SENJATA TAJAM tanpa izin (UU Darurat No. 12/1951 Ps.2(1)). Barang bukti disita.")
                E.surrender(tgt, me, "sajam")
            elseif r < c.mirasChance + c.sajamChance + c.narkobaChance then
                D.stats.narkoba_razia = (D.stats.narkoba_razia or 0) + 1
                notify("~r~[Razia] Ditemukan paket diduga NARKOTIKA (UU No. 35/2009). Barang bukti disita.")
                E.surrender(tgt, me, "narkoba")
            else
                notify("~g~[Razia] Hasil geledah BERSIH. Warga diberi imbauan dan dipersilakan pergi.")
                E.release(tgt)
            end
        end, nil, { "anim@gangops@facility@servers@bodysearch@", "player_search", 1 })
    end
    -- ---------- POLANTAS: speed gun / radar ----------
    function P.ext.radarTick(me)
        local E = P.ext
        if not E.radarOn then return end
        local t = now()
        if t >= E.radarAt then
            E.radarAt = t + 250
            E.radarT = nil
            local px, py, pz = getCoords(me)
            if px then
                local h   = ncall("GET_ENTITY_HEADING", me) or 0.0
                local own = ncall("GET_VEHICLE_PED_IS_IN", me, false)
                for _, ahead in ipairs(E.cfg.radarRange) do
                    local fx, fy = offsetXY(px, py, h, 0.0, ahead)
                    local veh = ncall("GET_CLOSEST_VEHICLE", fx, fy, pz, 9.0 + ahead * 0.1, 0, 70)
                    if type(veh) == "number" and veh ~= 0 and veh ~= own
                        and isTrafficClass(ncall("GET_VEHICLE_CLASS", veh)) then
                        local drv = driverOf(veh)
                        if drv and drv ~= me and not truthy(ncall("IS_PED_DEAD_OR_DYING", drv, true)) then
                            local sp = ncall("GET_ENTITY_SPEED", veh)
                            E.radarT = { veh = veh, drv = drv, kmh = ((type(sp) == "number") and sp or 0.0) * 3.6, dist = ahead }
                            break
                        end
                    end
                end
            end
        end
        local T = E.radarT
        if T and exists(T.veh) then
            if T.kmh > SPEED_LIMIT_KMH then
                drawTextRight(string.format("RADAR  %.0f km/j  (batas %d)  MELANGGAR", T.kmh, SPEED_LIMIT_KMH), 0.99, 0.915, 0.38, 255, 70, 70, 255)
            else
                drawTextRight(string.format("RADAR  %.0f km/j  (batas %d)", T.kmh, SPEED_LIMIT_KMH), 0.99, 0.915, 0.38, 120, 255, 120, 255)
            end
        else
            drawTextRight("RADAR  --  (arahkan ke lalu lintas)", 0.99, 0.915, 0.34, 220, 220, 220, 230)
        end
    end
    function P.ext.radarStop(me)
        local E = P.ext
        local T = E.radarT
        if not (T and exists(T.veh) and exists(T.drv)) then
            notify("~y~[Radar] Belum ada target. Hadapkan diri ke lalu lintas (radar menyala).")
            return
        end
        local kmh, veh = T.kmh, T.veh
        P.stats.radar = (P.stats.radar or 0) + 1
        actStopVehicle(veh, T.drv)
        local rec = P.hold
        if rec and rec.veh == veh then
            rec.speed = kmh   -- kecepatan terukur radar, bukan kecepatan saat sudah mengerem
            if kmh > SPEED_LIMIT_KMH then
                rec.picked.speed = true
                notify(string.format("~r~[Radar] Terukur %.0f km/j (batas %d km/j). Pelanggaran kecepatan tercatat.", kmh, SPEED_LIMIT_KMH))
            else
                notify(string.format("~g~[Radar] Terukur %.0f km/j, masih di bawah batas. Tidak ada pelanggaran kecepatan.", kmh))
            end
        end
    end
    -- ---------- POLANTAS: tes alkohol ----------
    function P.ext.alcoholTest(rec, me)
        local E = P.ext
        if rec.alkohol then
            notify("~y~[Alkohol] Pengemudi ini sudah dites.")
            return
        end
        if distToEntity(me, rec.veh) > INSPECT_DIST then
            notify("~y~[Polantas] Dekati kendaraan dulu (< " .. INSPECT_DIST .. " m).")
            return
        end
        startTask("Tes alkohol (alcohol breath test)...", 4500, function()
            if rec.released or not exists(rec.veh) then
                notify("~y~[Alkohol] Kendaraan sudah tidak ada / dilepas.")
                P.ui.open = true
                gotoScreen("main")
                return
            end
            P.stats.alkohol = (P.stats.alkohol or 0) + 1
            if math.random() < E.cfg.alkoholChance then
                rec.alkohol = "pos"
                rec.picked.mabuk = true
                rec.findings[#rec.findings + 1] = "mabuk"
                notify("~r~[Alkohol] POSITIF: kadar alkohol napas melebihi ambang. Pengemudi tidak boleh melanjutkan mengemudi.")
                notify("~y~[Alkohol] Disarankan Slip MERAH: kendaraan diamankan (Ps.283 UU LLAJ).")
            else
                rec.alkohol = "neg"
                notify("~g~[Alkohol] NEGATIF. Pengemudi tidak dalam pengaruh alkohol.")
            end
            P.ui.open = true
            gotoScreen("stop")
        end, P.cfg.clip)
    end
    -- ---------- POLANTAS: gatur lalu lintas ----------
    function P.ext.gatur(me)
        if truthy(ncall("IS_PED_IN_ANY_VEHICLE", me, false)) then
            notify("~y~[Gatur] Turun dari kendaraan dulu, lalu berdiri di tengah persimpangan.")
            return
        end
        startTask("Mengatur lalu lintas (gatur)...", P.ext.cfg.gaturMs, function()
            P.stats.gatur = (P.stats.gatur or 0) + 1
            notify("~g~[Gatur] Arus lalu lintas lancar dan terkendali. Pos gatur selesai.")
        end, "WORLD_HUMAN_CAR_PARK_ATTENDANT")
    end
    -- ---------- baris menu PDH / PDL ----------
    function P.ext.rows(me, pdl)
        local E = P.ext
        local rows = {}
        local S = E.suspect
        if S and exists(S.ped) then
            rows[#rows + 1] = { label = "Borgol & Amankan ke Polsek", right = E.kindLabel(S.kind),
                act = function() E.arrest(me) end }
        elseif E.chase then
            rows[#rows + 1] = { label = "Tersangka kabur: KEJAR!", right = "AKTIF", act = function()
                notify("~r~[Kejar] Kejar tersangka sampai dekat (< " .. E.cfg.catchDist .. " m).")
                P.ui.open = false
            end }
        end
        if pdl then
            rows[#rows + 1] = { label = "Razia: Geledah Warga (Sajam/Miras)", act = function() E.search(me) end }
        else
            rows[#rows + 1] = { label = "Cek Identitas Warga (KTP/DPO)", act = function() E.idCheck(me) end }
            rows[#rows + 1] = { label = "Cek Plat Nomor (ERI)", act = function() E.eri(me) end }
        end
        return rows
    end
    function P.ext.statsNotify(pdl)
        local D = P.pdh.stats
        if pdl then
            notify("~b~[Razia PDL] Digeledah: " .. (D.geledah or 0) .. " | Miras: " .. (D.miras or 0)
                .. " | Sajam: " .. (D.sajam or 0) .. " | Narkoba: " .. (D.narkoba_razia or 0)
                .. " | Diamankan ke Polsek: " .. (D.diamankan or 0))
        else
            notify("~b~[Reskrim PDH] Identitas dicek: " .. (D.identitas or 0) .. " | DPO ditangkap: " .. (D.dpo or 0)
                .. " | Plat dicek (ERI): " .. (D.plat or 0) .. " | Diamankan ke Polsek: " .. (D.diamankan or 0))
        end
    end
    -- ---------- tick PDH/PDL: kejar tersangka ----------
    function P.ext.tick(me)
        local E = P.ext
        local S = E.suspect
        if S and (not exists(S.ped) or truthy(ncall("IS_PED_DEAD_OR_DYING", S.ped, true))) then
            E.suspect = nil
        end
        local C = E.chase
        if not C then return end
        if not exists(C.ped) or truthy(ncall("IS_PED_DEAD_OR_DYING", C.ped, true)) then
            E.chase = nil
            return
        end
        local t, d = now(), distToEntity(me, C.ped)
        if d <= E.cfg.catchDist or (t >= C.giveUpAt and d <= E.cfg.giveUpDist) then
            E.surrender(C.ped, me, C.kind)
        elseif d > E.cfg.chaseLostDist or t >= C.untilAt then
            notify("~r~[Kejar] Tersangka LOLOS. Lapor via radio ke Polsek untuk pengejaran lanjutan.")
            E.chase = nil
        end
    end
    function P.ext.reset()
        local E = P.ext
        E.radarOn, E.radarT, E.radarAt = false, nil, 0
        if E.suspect then E.release(E.suspect.ped) end
        if E.chase then E.release(E.chase.ped) end
        E.suspect, E.chase = nil, nil
    end
    ----------------------------------------------------------------
    -- GARASI KANTOR POLISI: ambil / kembalikan kendaraan dinas (semua peran, hanya saat ON DUTY)
    --   Berdiri di marker kuning garasi -> [>] -> pilih kendaraan sesuai divisi:
    --     Polantas : motor polisi, Mazda Polisi, Triton Polisi
    --     PDH      : Mazda Polisi, DAPC Wolf, Triton Polisi
    --     PDL      : Triton Polisi, DAPC Wolf, Barracuda (Dalmas), Truk Polisi (angkut pasukan)
    --   Satu kendaraan dinas per petugas. Mengembalikan = bawa kendaraan ke area garasi, lalu menu
    --   "Kembalikan Kendaraan Dinas". Mengambil yang baru saat yang lama ada di garasi = yang lama dikembalikan.
    --   KOORDINAT GARASI INI PERKIRAAN -- cek di game & ganti sesuai peta servermu (cfg.pos & cfg.spawns).
    ----------------------------------------------------------------
    P.garage = {
        open = false, cursor = 1, veh = nil, curModel = nil, job = nil, blipAt = 0,
        cfg = {
            pos         = { x = 454.6, y = -1017.4, z = 28.4 },   -- marker garasi
            spawns      = {                                        -- titik kendaraan muncul (dicoba berurutan)
                { x = 438.4, y = -1018.3, z = 27.7, h = 90.0 },
                { x = 441.0, y = -1024.2, z = 28.3, h = 90.0 },
                { x = 453.5, y = -1022.2, z = 28.0, h = 90.0 },
                { x = 450.9, y = -1016.5, z = 28.1, h = 90.0 },
            },
            promptDist  = 2.0,    -- jarak ke marker buat muncul petunjuk [>]
            drawDist    = 30.0,
            returnDist  = 40.0,   -- kendaraan harus sedekat ini ke marker buat dikembalikan
            slotClear   = 3.5,    -- titik muncul dianggap terisi kalau ada kendaraan sedekat ini
            modelTimeout = 6000,
            warpIn      = true,   -- langsung duduk di kendaraan begitu muncul
            plate       = "POLRI",
            blipSprite  = 357,    -- ikon garasi
            blipColour  = 5,      -- kuning
        },
        LIST = {
            polantas = { { "Motor Polisi", "policeb" }, { "Mazda Polisi", "police3" }, { "Triton Polisi", "police2" } },
            pdh      = { { "Mazda Polisi", "police3" }, { "DAPC Wolf", "police" }, { "Triton Polisi", "police2" } },
            pdl      = { { "Triton Polisi", "police2" }, { "DAPC Wolf", "police" }, { "Barracuda (Dalmas)", "riot" }, { "Truk Polisi (Pasukan)", "barracks" } },
        },
    }
    function P.garage.roleKey()
        local m = POLICE_MODELS[state.appliedIndex or 0]
        if m and m.polantas then return "polantas" end
        if m and m.pdl then return "pdl" end
        return "pdh"
    end
    function P.garage.nearGarage(e, maxDist)
        local c = P.garage.cfg.pos
        local x, y, z = getCoords(e)
        return x ~= nil and dist3(x, y, z, c.x, c.y, c.z) <= maxDist
    end
    function P.garage.giveBack(me, silent)
        local G = P.garage
        if not (G.veh and exists(G.veh)) then
            G.veh, G.curModel = nil, nil
            return true
        end
        if truthy(ncall("IS_PED_IN_ANY_VEHICLE", me, false))
            and ncall("GET_VEHICLE_PED_IS_IN", me, false) == G.veh then
            if not silent then notify("~y~[Garasi] Turun dari kendaraan dinas dulu.") end
            return false
        end
        if not G.nearGarage(G.veh, G.cfg.returnDist) then
            if not silent then notify("~y~[Garasi] Bawa kendaraan dinas ke area garasi dulu untuk mengembalikannya.") end
            return false
        end
        killEntity(G.veh)
        G.veh, G.curModel = nil, nil
        if not silent then notify("~g~[Garasi] Kendaraan dinas dikembalikan ke garasi.") end
        return true
    end
    function P.garage.take(me, v)
        local G = P.garage
        if G.job then
            notify("~y~[Garasi] Kendaraan sebelumnya masih disiapkan...")
            return
        end
        if G.veh and exists(G.veh) then
            if truthy(ncall("IS_PED_IN_ANY_VEHICLE", me, false)) then
                notify("~y~[Garasi] Turun dari kendaraan dinas dulu.")
                return
            end
            if not G.giveBack(me, true) then
                -- kendaraan lama ditinggal di jalan (terlalu jauh dari garasi)
                notify("~y~[Garasi] Kendaraan dinas sebelumnya ditinggal di luar garasi.")
                G.veh, G.curModel = nil, nil
            end
        end
        local slot
        for _, s in ipairs(G.cfg.spawns) do
            local near = ncall("GET_CLOSEST_VEHICLE", s.x, s.y, s.z, G.cfg.slotClear, 0, 70)
            if not (type(near) == "number" and near ~= 0) then slot = s break end
        end
        if not slot then
            notify("~y~[Garasi] Semua tempat parkir penuh. Coba lagi sebentar.")
            return
        end
        local hash = ncall("GET_HASH_KEY", v[2])
        if type(hash) ~= "number" or hash == 0 then
            notify("~r~[Garasi] Model kendaraan tidak ditemukan: " .. v[2])
            return
        end
        ncall("REQUEST_MODEL", hash)
        G.job = { v = v, hash = hash, slot = slot, at = now() }
        G.open = false
        notify("~b~[Garasi] Menyiapkan " .. v[1] .. "...")
    end
    function P.garage.spawnStep(me)
        local G = P.garage
        local J = G.job
        if not J then return end
        ncall("REQUEST_MODEL", J.hash)
        if not truthy(ncall("HAS_MODEL_LOADED", J.hash)) then
            if now() - J.at > G.cfg.modelTimeout then
                G.job = nil
                notify("~r~[Garasi] Model kendaraan gagal dimuat: " .. J.v[2])
            end
            return
        end
        G.job = nil
        local s = J.slot
        local veh = ncall("CREATE_VEHICLE", J.hash, s.x, s.y, s.z + 0.5, s.h, false, false, false)
        if type(veh) ~= "number" or veh == 0 then
            notify("~r~[Garasi] Gagal membuat kendaraan dinas.")
            return
        end
        ncall("SET_VEHICLE_ON_GROUND_PROPERLY", veh)
        ncall("SET_ENTITY_AS_MISSION_ENTITY", veh, true, true)
        ncall("SET_VEHICLE_HAS_BEEN_OWNED_BY_PLAYER", veh, true)
        ncall("SET_VEHICLE_NUMBER_PLATE_TEXT", veh, G.cfg.plate .. " " .. math.random(10, 99))
        ncall("SET_VEHICLE_ENGINE_ON", veh, true, true, false)
        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", J.hash)
        G.veh, G.curModel = veh, J.v[2]
        if G.cfg.warpIn then ncall("SET_PED_INTO_VEHICLE", me, veh, -1) end
        notify("~g~[Garasi] " .. J.v[1] .. " siap dipakai.")
    end
    function P.garage.rows(me)
        local G = P.garage
        local rows = {}
        for _, v in ipairs(G.LIST[G.roleKey()]) do
            rows[#rows + 1] = {
                label = v[1],
                right = (G.veh and exists(G.veh) and G.curModel == v[2]) and "DIPAKAI" or nil,
                rightGood = true,
                act = function() G.take(me, v) end,
            }
        end
        if G.veh and exists(G.veh) then
            rows[#rows + 1] = { label = "Kembalikan Kendaraan Dinas", act = function()
                if G.giveBack(me) then G.open = false end
            end }
        end
        rows[#rows + 1] = { label = "Tutup", act = function() G.open = false end }
        return rows, "GARASI KANTOR POLISI"
    end
    -- true = frame ini dipakai garasi (menu terbuka / petunjuk [>] tampil), bagian lain tidak diproses
    function P.garage.tick(me)
        local G = P.garage
        G.spawnStep(me)
        local c = G.cfg.pos
        local px, py, pz = getCoords(me)
        if not px then return G.open end
        local d = dist3(px, py, pz, c.x, c.y, c.z)
        local t = now()
        if t >= G.blipAt then
            G.blipAt = t + 2000
            ensureBlip("garageBlip", c.x, c.y, c.z, G.cfg.blipSprite, G.cfg.blipColour, "Garasi Kantor Polisi")
        end
        if d > G.cfg.promptDist + 6.0 then G.open = false end
        if d <= G.cfg.drawDist then
            ncall("DRAW_MARKER", MARKER_TYPE, c.x, c.y, c.z - 1.0,
                0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.6, 1.6, 1.0,
                255, 190, 0, 150, false, false, 2, false, nil, nil, false)
        end
        local function pressed(k) return truthy(ncall("IS_DISABLED_CONTROL_JUST_PRESSED", 0, k)) end
        if G.open then
            for _, k in ipairs({ CTRL_UP, CTRL_DOWN, CTRL_PREV, CTRL_NEXT, CTRL_CONFIRM, CTRL_CONFIRM2, CTRL_BACK }) do
                ncall("DISABLE_CONTROL_ACTION", 0, k, true)
            end
            blockPhone()
            local rows, title = G.rows(me)
            local n = #rows
            if G.cursor > n then G.cursor = n end
            if G.cursor < 1 then G.cursor = 1 end
            drawList(title, rows, G.cursor, "Atas/Bawah  ENTER: pilih  Kiri: tutup")
            if pressed(CTRL_DOWN) then
                G.cursor = (G.cursor % n) + 1
            elseif pressed(CTRL_UP) then
                G.cursor = ((G.cursor - 2) % n) + 1
            elseif pressed(CTRL_CONFIRM) or pressed(CTRL_CONFIRM2) then
                local row = rows[G.cursor]
                if row and row.act then row.act() end
            elseif pressed(CTRL_PREV) or pressed(CTRL_BACK) or pressed(POLANTAS_MENU_KEY) then
                G.open = false
            end
            return true
        end
        if d <= G.cfg.promptDist and not P.task and not P.ui.open
            and not truthy(ncall("IS_PED_IN_ANY_VEHICLE", me, false)) then
            ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
            blockPhone()
            drawHelpText("~g~[>]~s~ AMBIL KENDARAAN DINAS")
            if pressed(CTRL_NEXT) then
                G.open, G.cursor = true, 1
            end
            return true
        end
        return false
    end
    function P.garage.reset()
        local G = P.garage
        G.open, G.job = false, nil
        local me = ped()
        if G.veh and exists(G.veh) then
            local inside = truthy(ncall("IS_PED_IN_ANY_VEHICLE", me, false))
                and ncall("GET_VEHICLE_PED_IS_IN", me, false) == G.veh
            if not inside then killEntity(G.veh) end   -- kalau masih dinaiki, dibiarkan di dunia
        end
        G.veh, G.curModel = nil, nil
        hideBlip("garageBlip")
    end
    polantasReset = function()
        if P.clipOn then ncall("CLEAR_PED_TASKS", ped()) end
        P.clipOn = false
        for _, sz in ipairs(P.seized) do
            -- tugas selesai/OFF DUTY: derek yang sedang jalan dibersihkan,
            -- mobil sitaan yang belum diderek dilepas jadi mobil parkir biasa
            if sz.truck then
                cleanupTow(sz)
            elseif exists(sz.veh) then
                ncall("FREEZE_ENTITY_POSITION", sz.veh, false)
                ncall("SET_VEHICLE_HANDBRAKE", sz.veh, false)
                ncall("SET_VEHICLE_INDICATOR_LIGHTS", sz.veh, 0, false)
                ncall("SET_VEHICLE_INDICATOR_LIGHTS", sz.veh, 1, false)
            end
        end
        P.seized = {}
        for _, rec in ipairs(P.holds) do releaseRec(rec) end
        P.holds, P.hold, P.seen = {}, nil, {}
        P.razia = nil
        hideBlip("raziaBlip")
        clearProps("razia")
        cleanupLaka()
        if P.task then
            if P.task.scenario or P.task.animOn then ncall("CLEAR_PED_TASKS", ped()) end
            P.task = nil
        end
        P.propJobs = {}
        P.ui.open, P.ui.screen, P.ui.cursor = false, "main", 1
        P.lakaNextAt = 0
        if P.live then pcall(P.live.reset) end
        if P.pdhReset then P.pdhReset() end
        if P.ext and P.ext.reset then pcall(P.ext.reset) end
        if P.garage and P.garage.reset then pcall(P.garage.reset) end
        P.processKills(true)   -- tuntaskan semua antrian pembersihan (dipakai saat OFF DUTY / script dimatikan)
    end
    local function isPolantasActive()
        if not state.onDuty or state.swap then return false end
        local m = POLICE_MODELS[state.appliedIndex or 0]
        return m ~= nil and (m.polantas == true or m.pdh == true or m.pdl == true)
    end
    polantasTick = function(pedEntity)
        if not isPolantasActive() then return end
        do  -- JISUNG PATCH: NPC kabur / kejar / unit bantuan (semua peran)
            local pm0 = POLICE_MODELS[state.appliedIndex or 0]
            local okL, errL = pcall(P.live.tick, pedEntity, not (pm0 and (pm0.pdh or pm0.pdl)))
            if not okL and errL ~= P.live.lastErr then
                P.live.lastErr = errL
                notify("~r~[Live] error: " .. tostring(errL))
            end
        end
        -- Garasi kantor polisi (ambil kendaraan dinas): menu terbuka / petunjuk [>] -> frame ini dipakai garasi
        do
            local okG, usedG = pcall(P.garage.tick, pedEntity)
            if okG and usedG then return end
        end
        -- Polisi PDH: fitur sendiri (patroli dialogis, SPKT, kamtibmas), tanpa tilang/razia/laka
        local pm = POLICE_MODELS[state.appliedIndex or 0]
        if pm and (pm.pdh or pm.pdl) then
            updatePropJobs()
            seizedTick()   -- proses derek (kendaraan curian yang diamankan)
            clipboardTick(pedEntity)
            P.pdhTick(pedEntity)
            return
        end
        updatePropJobs()
        updateHolds()
        seizedTick()
        raziaTick(pedEntity)
        lakaTick(pedEntity)
        updateSpawn()
        autoDispatchTick(pedEntity)
        clipboardTick(pedEntity)
        pcall(P.ext.radarTick, pedEntity)   -- HUD speed gun
        -- dekat marker duty: menu duty yang dipakai, menu Polantas ditutup
        local px, py, pz = getCoords(pedEntity)
        if px and dist3(px, py, pz, DUTY_LOCATION.x, DUTY_LOCATION.y, DUTY_LOCATION.z) <= INTERACT_DIST + 1.0 then
            P.ui.open = false
            return
        end
        if P.task then
            blockPhone()
            updateTask(pedEntity)
            return
        end
        ncall("DISABLE_CONTROL_ACTION", 0, POLANTAS_MENU_KEY, true)
        local function pressed(c)
            return truthy(ncall("IS_DISABLED_CONTROL_JUST_PRESSED", 0, c))
        end
        if not P.ui.open then
            -- Di samping kendaraan: tekan PANAH KANAN buat langsung menilang
            local t = now()
            if t >= P.nearAt then
                P.nearAt = t + 250
                P.nearVeh = nil
                local v, d = findNearbyVehicle(pedEntity)
                if v then P.nearVeh = { veh = v, drv = d } end
            end
            local nv = P.nearVeh
            local onFoot = not truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false))
            local promptShown = false
            -- Di dekat kendaraan kecelakaan (TKP): PANAH KANAN = menu Laka Lantas
            local lk = P.findNearLaka(pedEntity)
            if lk then
                promptShown = true
                nv = nil
                ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
                blockPhone()
                drawHelpText("~g~[>]~s~ MENU LAKA LANTAS")
                if pressed(CTRL_NEXT) then
                    P.ui.open = true
                    P.ui.hideTilang = false
                    P.ui.lakaDirect = true
                    gotoScreen("laka")
                    return
                end
            end
            -- Di dekat mobil sitaan: PANAH KANAN = panggil derek
            local sz = (not lk) and findNearSeized(pedEntity) or nil
            if sz then
                promptShown = true
                ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
                blockPhone()
                if sz.phase then
                    drawHelpText("~y~Derek dalam perjalanan...")
                else
                    drawHelpText("~g~[>]~s~ PANGGIL DEREK")
                    if pressed(CTRL_NEXT) then
                        startTask("Memanggil derek lewat radio...", 3500, function()
                            for _, s in ipairs(P.seized) do
                                if s == sz and not s.phase then
                                    startTow(s)
                                    notify("~b~[Derek] Derek dipanggil.")
                                    return
                                end
                            end
                        end, nil, P.cfg.radioAnim)
                        return
                    end
                end
                nv = nil
            end
            if nv and exists(nv.veh) and exists(nv.drv) then
                promptShown = true
                ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
                blockPhone()   -- panah atas tidak membuka HP saat ada kendaraan untuk ditilang
                drawHelpText("~g~[>]~s~ TILANG")
                if pressed(CTRL_NEXT) then
                    P.nearVeh = nil
                    actStopVehicle(nv.veh, nv.drv)
                    return
                end
            end
            -- Tidak di dekat kendaraan (jalan kaki): PANAH KANAN buka menu Polantas selain tilang
            if onFoot and not promptShown then
                ncall("DISABLE_CONTROL_ACTION", 0, CTRL_NEXT, true)
                if pressed(CTRL_NEXT) then
                    P.ui.open = true
                    P.ui.hideTilang = true
                    P.ui.lakaDirect = false
                    gotoScreen("main")
                    return
                end
            end
            local hint = onFoot and "[>] / F6 : Menu Polantas" or "F6 : Menu Polantas"
            if P.razia then hint = hint .. "  [RAZIA]" end
            if P.laka then hint = hint .. "  [LAKA]" end
            drawTextRight(hint, 0.99, 0.955, 0.34, 255, 255, 255, 220)
            if pressed(POLANTAS_MENU_KEY) then
                P.ui.open = true
                P.ui.hideTilang = false
                P.ui.lakaDirect = false
                gotoScreen("main")
            end
            return
        end
        for _, c in ipairs({ CTRL_UP, CTRL_DOWN, CTRL_PREV, CTRL_NEXT, CTRL_CONFIRM, CTRL_CONFIRM2, CTRL_BACK }) do
            ncall("DISABLE_CONTROL_ACTION", 0, c, true)
        end
        blockPhone()
        local rows, title = buildScreen(pedEntity)
        local n = #rows
        if n == 0 then return end
        if P.ui.cursor > n then P.ui.cursor = n end
        if P.ui.cursor < 1 then P.ui.cursor = 1 end
        drawList(title, rows, P.ui.cursor)
        if pressed(POLANTAS_MENU_KEY) then
            P.ui.open = false
        elseif pressed(CTRL_DOWN) then
            P.ui.cursor = (P.ui.cursor % n) + 1
        elseif pressed(CTRL_UP) then
            P.ui.cursor = ((P.ui.cursor - 2) % n) + 1
        elseif pressed(CTRL_CONFIRM) or pressed(CTRL_CONFIRM2) then
            local row = rows[P.ui.cursor]
            if row and row.act then row.act() end
        elseif pressed(CTRL_PREV) or pressed(CTRL_BACK) then
            local back = BACK_OF[P.ui.screen]
            if P.ui.screen == "laka" and P.ui.lakaDirect then back = nil end   -- tutup menu langsung
            if back then
                gotoScreen(back)
            else
                P.ui.open = false
            end
        end
    end
    ----------------------------------------------------------------
    -- TODONG REALISTIS (semua polisi ON DUTY: Polantas / PDH / PDL)
    ----------------------------------------------------------------
    -- Arahkan senjata api ke warga -> setelah sebentar warga bereaksi seperti di dunia nyata:
    --   * kebanyakan langsung menghadap pemain & ANGKAT TANGAN (TASK_HANDS_UP) sambil berteriak
    --   * sebagian jongkok ketakutan (cower)
    --   * sebagian lari ketakutan
    --   * pengemudi mobil yang ditodong menginjak rem & berhenti
    -- Selama masih ditodong tangan tetap di atas; kalau senjata diturunkan/bidikan lepas lebih dari
    -- graceMs, warga menurunkan tangan dan jalan lagi. Tidak ada DELETE/REMOVE, tidak ada thread.
    -- Hanya warga acak (ambient) yang kena: ped misi script lain (tersangka PDH, korban Laka, dll)
    -- tidak disentuh, begitu juga polisi/SWAT/militer, pemain lain, dan warga yang membawa senjata.
    local AIM = {
        holdMs   = 350,    -- bidikan harus tertahan segini lama sebelum warga bereaksi
        graceMs  = 3500,   -- bidikan lepas segini lama -> warga menurunkan tangan
        scanMs   = 120,    -- jeda cek bidikan
        maxDist  = 30.0,   -- jarak maksimal todong efektif (m)
        maxList  = 8,      -- jumlah warga maksimal yang ditahan sekaligus
        pHands   = 0.65,   -- peluang angkat tangan
        pCower   = 0.20,   -- peluang jongkok (sisanya kabur)
        list     = {},     -- { ped, mode, since, lastAim, expire }
        byPed    = {},
        pend     = nil,    -- target yang sedang dibidik tapi belum bereaksi
        nextScan = 0,
        buf      = nil,    -- buffer pointer native.alloc (dipakai ulang)
        lastMsgAt = 0,
        lastErrAt = 0,
    }
    P.aim = AIM
    local COP_TYPES = { [6] = true, [27] = true, [29] = true }   -- cop, swat, army
    local function aimTarget(me)
        local pid = ncall("PLAYER_ID")
        if pid == nil then return nil end
        if not truthy(ncall("IS_PLAYER_FREE_AIMING", pid)) then return nil end
        if not truthy(ncall("IS_PED_ARMED", me, 4)) then return nil end   -- 4 = senjata api
        if not (native and native.alloc) then return nil end
        AIM.buf = AIM.buf or native.alloc(8)
        native.poke(AIM.buf, "i32", 0)
        if not truthy(ncall("GET_ENTITY_PLAYER_IS_FREE_AIMING_AT", pid, AIM.buf)) then return nil end
        local h = native.peek(AIM.buf, "i32")
        if type(h) ~= "number" or h == 0 then return nil end
        return h
    end
    local function aimEligible(target, me)
        if not exists(target) or target == me then return false end
        if not truthy(ncall("IS_ENTITY_A_PED", target)) then return false end
        if not truthy(ncall("IS_PED_HUMAN", target)) then return false end
        if truthy(ncall("IS_PED_A_PLAYER", target)) then return false end
        if truthy(ncall("IS_PED_DEAD_OR_DYING", target, true)) then return false end
        if COP_TYPES[ncall("GET_PED_TYPE", target)] then return false end
        if truthy(ncall("IS_PED_ARMED", target, 7)) then return false end   -- bersenjata: tidak menyerah
        -- hanya warga acak (ambient); ped misi script lain jangan disentuh
        local pt = ncall("GET_ENTITY_POPULATION_TYPE", target)
        if type(pt) == "number" and (pt < 1 or pt > 5) then return false end
        local D = P.pdh
        if D then
            local Z = D.dealer
            if Z and (Z.ped == target or Z.buyer == target) then return false end
        end
        local px, py, pz = getCoords(me)
        local tx, ty, tz = getCoords(target)
        if not (px and tx) then return false end
        if dist3(px, py, pz, tx, ty, tz) > AIM.maxDist then return false end
        local los = ncall("HAS_ENTITY_CLEAR_LOS_TO_ENTITY", me, target, 17)
        if los ~= nil and not truthy(los) then return false end
        return true
    end
    local function aimRelease(e)
        AIM.byPed[e.ped] = nil
        if (e.mode == "hands" or e.mode == "cower") and exists(e.ped) then
            ncall("CLEAR_PED_TASKS", e.ped)
            ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", e.ped, false)
            if not truthy(ncall("IS_PED_DEAD_OR_DYING", e.ped, true)) then
                ncall("TASK_WANDER_STANDARD", e.ped, 10.0, 10)
            end
        end
    end
    local function aimReact(target, me, t)
        if #AIM.list >= AIM.maxList then
            local old = table.remove(AIM.list, 1)
            aimRelease(old)
        end
        local e = { ped = target, since = t, lastAim = t }
        local inVeh = truthy(ncall("IS_PED_IN_ANY_VEHICLE", target, false))
        if inVeh then
            -- pengemudi ditodong: injak rem & berhenti (penumpang dibiarkan)
            local veh = ncall("GET_VEHICLE_PED_IS_IN", target, false)
            if veh and veh ~= 0 and ncall("GET_PED_IN_VEHICLE_SEAT", veh, -1) == target then
                ncall("TASK_VEHICLE_TEMP_ACTION", target, veh, 27, 9000)
                e.mode, e.expire = "car", t + 12000
            else
                return
            end
        else
            local r = math.random()
            ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", target, true)
            if r < AIM.pHands then
                ncall("CLEAR_PED_TASKS_IMMEDIATELY", target)
                ncall("TASK_HANDS_UP", target, -1, me, -1, false)   -- hadap pemain, tangan di atas
                e.mode = "hands"
            elseif r < AIM.pHands + AIM.pCower then
                ncall("CLEAR_PED_TASKS_IMMEDIATELY", target)
                ncall("TASK_COWER", target, 20000)
                e.mode = "cower"
            else
                ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", target, false)
                ncall("TASK_SMART_FLEE_PED", target, me, 120.0, -1, false, false)
                ncall("SET_PED_KEEP_TASK", target, true)
                e.mode, e.expire = "flee", t + 15000
            end
            ncall("PLAY_PED_AMBIENT_SPEECH_NATIVE", target, "GENERIC_FRIGHTENED_HIGH", "SPEECH_PARAMS_FORCE_SHOUTED")
        end
        AIM.list[#AIM.list + 1] = e
        AIM.byPed[target] = e
        if t - AIM.lastMsgAt > 4000 then
            AIM.lastMsgAt = t
            if e.mode == "hands" then notify("~g~[Todong] Warga mengangkat tangan.")
            elseif e.mode == "cower" then notify("~y~[Todong] Warga jongkok ketakutan.")
            elseif e.mode == "car" then notify("~g~[Todong] Pengemudi menepi dan berhenti.")
            else notify("~o~[Todong] Warga kabur ketakutan.") end
        end
    end
    function AIM.releaseAll()
        for i = #AIM.list, 1, -1 do aimRelease(AIM.list[i]) end
        AIM.list, AIM.byPed, AIM.pend = {}, {}, nil
    end
    local function aimTick(me)
        local t = now()
        if t < AIM.nextScan then return end
        AIM.nextScan = t + AIM.scanMs
        local tgt = aimTarget(me)
        if tgt then
            local e = AIM.byPed[tgt]
            if e then
                e.lastAim = t
            elseif AIM.pend and AIM.pend.ped == tgt then
                if t - AIM.pend.since >= AIM.holdMs then
                    AIM.pend = nil
                    if aimEligible(tgt, me) then aimReact(tgt, me, t) end
                end
            else
                AIM.pend = { ped = tgt, since = t }
            end
        else
            AIM.pend = nil
        end
        for i = #AIM.list, 1, -1 do
            local e = AIM.list[i]
            local gone = not exists(e.ped) or truthy(ncall("IS_PED_DEAD_OR_DYING", e.ped, true))
            if gone or (e.expire and t >= e.expire)
                or (not e.expire and t - e.lastAim > AIM.graceMs) then
                table.remove(AIM.list, i)
                aimRelease(e)
            end
        end
    end
    ----------------------------------------------------------------
    -- LOGIKA PER FRAME (tanpa while / WAIT)
    ----------------------------------------------------------------
    local function tick()
        local pedEntity = ped()
        -- dipanggil paling awal tiap frame supaya tidak bocor lewat early return di bawah
        if P.ui.open or state.menuOpen or (P.garage and P.garage.open) then P.blockMenuKeys() end
        ensureDutyBlip()
        updateSwap(pedEntity)   -- lanjutkan proses ganti model walau pemain menjauh
        P.processKills()        -- bersihkan entitas antrian (bertahap)
        if polantasTick then polantasTick(pedEntity) end   -- fitur Polantas (tilang, razia, laka)
        -- todong realistis: pcall sendiri supaya error di sini tidak ikut mematikan ON DUTY
        if state.onDuty and not state.swap then
            local okA, errA = pcall(aimTick, pedEntity)
            if not okA and now() - AIM.lastErrAt > 3000 then
                AIM.lastErrAt = now()
                notify("~r~[Todong] error: " .. tostring(errA))
            end
        elseif #AIM.list > 0 then
            pcall(AIM.releaseAll)
        end
        local px, py, pz = getCoords(pedEntity)
        if not px then return end
        local d = dist3(px, py, pz, DUTY_LOCATION.x, DUTY_LOCATION.y, DUTY_LOCATION.z)
        if d > INTERACT_DIST then state.menuOpen = false end   -- menjauh -> menu tertutup
        if d > DRAW_DIST then return end
        drawDutyMarker()
        if d <= INTERACT_DIST then
            -- Matikan aksi asli dulu (termasuk panah atas = HP), lalu baca lewat IS_DISABLED_CONTROL_JUST_PRESSED.
            for _, c in ipairs({ CTRL_INTERACT, CTRL_NEXT, CTRL_PREV, CTRL_UP, CTRL_DOWN, CTRL_CONFIRM, CTRL_CONFIRM2, CTRL_BACK }) do
                ncall("DISABLE_CONTROL_ACTION", 0, c, true)
            end
            local function pressed(c)
                return truthy(ncall("IS_DISABLED_CONTROL_JUST_PRESSED", 0, c))
            end
            -- Lagi ganti model
            if state.swap then
                drawHelpText("Mengganti karakter...")
                return
            end
            -- ON DUTY: hanya tombol OFF DUTY (E), tanpa menu
            if state.onDuty then
                state.menuOpen = false
                drawHelpText("~r~[E]~s~ OFF DUTY")
                if pressed(CTRL_INTERACT) then
                    toggleDuty(pedEntity)
                end
                return
            end
            -- OFF DUTY, menu tertutup: hanya petunjuk panah kanan
            if not state.menuOpen then
                drawHelpText("~g~[>]~s~ ON DUTY")
                if pressed(CTRL_NEXT) then
                    state.menuOpen   = true
                    state.menuCursor = state.modelIndex
                end
                return
            end
            -- OFF DUTY, menu terbuka: pilih karakter -> otomatis ON DUTY
            drawMenu()
            if pressed(CTRL_DOWN) then
                moveCursor(1)
            elseif pressed(CTRL_UP) then
                moveCursor(-1)
            elseif pressed(CTRL_CONFIRM) or pressed(CTRL_CONFIRM2) then
                confirmCursor(pedEntity)
                state.menuOpen = false
            elseif pressed(CTRL_PREV) or pressed(CTRL_BACK) then
                state.menuOpen = false
            end
        end
    end
    ----------------------------------------------------------------
    -- HOOK YANG DIPANGGIL VELORA
    ----------------------------------------------------------------
    -- Velora memanggil onFrame() sendiri tiap frame -- JANGAN bikin loop manual.
    function P.hubOnFrame()
        local ok, err = pcall(tick)
        if ok then
            state.errorCount = 0
            return
        end
        local t = now()
        local msg = tostring(err)
        if msg ~= state.lastErr or (t - state.lastErrAt) > 2000 then
            notify("~r~[Polisi] error: " .. msg)
            state.lastErr, state.lastErrAt = msg, t
        end
        state.errorCount = state.errorCount + 1
        if state.errorCount >= 30 then
            state.errorCount = 0
            state.onDuty = false
            state.menuOpen = false
            state.appliedIndex = nil
            state.swap   = nil
            if polantasReset then pcall(polantasReset) end
        end
    end
    -- Dipanggil saat script di-toggle off.
    function P.hubOnShutdown()
        if state.swap then
            ncall("SET_MODEL_AS_NO_LONGER_NEEDED", state.swap.hash)
            state.swap = nil
        end
        if polantasReset then pcall(polantasReset) end
        pcall(AIM.releaseAll)
        if state.onDuty then
            local p = ped()
            removeGear(p)
            setPoliceIgnore(false)
            -- Kembalikan model asli sekali jalan (tanpa menunggu). Kalau model
            -- belum siap, dilewati saja daripada memblokir.
            local orig = state.originalModel
            if orig then
                ncall("REQUEST_MODEL", orig)
                if truthy(ncall("HAS_MODEL_LOADED", orig)) then
                    local player = ncall("PLAYER_ID")
                    if player ~= nil then
                        ncall("SET_PLAYER_MODEL", player, orig)
                        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", orig)
                        local np = ped()
                        if np then ncall("SET_PED_DEFAULT_COMPONENT_VARIATION", np) end
                    end
                end
            end
        end
        state.originalModel = nil
        state.appliedIndex  = nil
        state.menuOpen      = false
        hideDutyBlip()
        state.onDuty = false
    end
    return { onFrame = P.hubOnFrame, onShutdown = P.hubOnShutdown }
end
----------------------------------------------------------------------
-- 8) OJEK JOB  (ojek_job.lua)
----------------------------------------------------------------------
local function createOjek()
    --[[
        OJEK JOB SCRIPT (versi aman -- pola sama seperti gacoan_shop.lua)
        - Marker on-duty / off-duty di satu titik koordinat
        - Tekan E untuk toggle status duty
        - Blip pangkalan ojek selalu tampil di peta (biru = OFF DUTY, merah = ON DUTY)
        - Kalau motor hancur/rusak parah atau tenggelam di air, job langsung
          dihentikan (OFF DUTY paksa) -- harus ON DUTY lagi buat ambil motor baru
        - Ada 2 jenis order (acak): antar penumpang, dan antar makanan. Order
          makanan: ambil di restoran (kantong keresek muncul di tangan), lalu
          antar jalan kaki ke depan pintu rumah warga (FOOD_HOUSES)
        - Kalau karakter yang dipakai story mode dan statusnya ON DUTY,
          otomatis ganti komponen upper body:
            Michael  (player_zero) -> drawable 18
            Franklin (player_one)  -> drawable 9
            Trevor   (player_two)  -> drawable 12
        Kenapa versi lama tidak bisa di-toggle:
        - Pakai `while true do ... N.WAIT(0) end` di top-level -> BLOCKING.
          Velora memanggil onFrame() SENDIRI tiap frame, jadi jangan bikin loop.
        - `N` tidak didefinisikan, native dipanggil tanpa pcall.
        - Tidak ada onFrame / onShutdown / return module.
    --]]
    local N = HubNative -- proxy native hub: input dipalsukan saat menu hub terbuka
    Ojek = Ojek or {}
    ----------------------------------------------------------------
    -- SAFE HELPERS
    ----------------------------------------------------------------
    local unpack = table.unpack or unpack
    local function _pret(ok, ...) if ok then return ... end return nil end
    local function ncall(name, ...)
        if not (N and N[name]) then return nil end
        return _pret(pcall(N[name], ...))
    end
    local function notify(msg)
        if Velora and Velora.Print then Velora.Print(msg) end
    end
    local function ped()
        return ncall("PLAYER_PED_ID")
    end
    local function truthy(v)
        if v == true then return true end
        if type(v) == "number" then return v ~= 0 end
        return false
    end
    local function getCoords(entity)
        if not entity then return nil end
        local a, b, c = ncall("GET_ENTITY_COORDS", entity, true)
        if type(a) == "number" and type(b) == "number" and type(c) == "number" then
            return a, b, c
        end
        if type(a) == "table" then
            local x, y, z = a.x or a[1], a.y or a[2], a.z or a[3]
            if type(x) == "number" and type(y) == "number" and type(z) == "number" then
                return x, y, z
            end
        end
        return nil
    end
    local function dist3(x1, y1, z1, x2, y2, z2)
        local dx, dy, dz = x1 - x2, y1 - y2, z1 - z2
        return math.sqrt(dx * dx + dy * dy + dz * dz)
    end
    ----------------------------------------------------------------
    -- KONFIGURASI
    ----------------------------------------------------------------
    local DUTY_LOCATION = { x = -233.624664, y = -1471.15076, z = 30.98814 }
    -- Blip pangkalan ojek di peta (titik ON/OFF DUTY). Sprite 226 = ikon motor.
    -- Warna: 3 = biru (OFF DUTY), 1 = merah (ON DUTY) -- sama seperti warna marker.
    local DUTY_BLIP_ENABLED    = true
    local DUTY_BLIP_SPRITE     = 226
    local DUTY_BLIP_SCALE      = 0.9
    local DUTY_BLIP_NAME       = "Pangkalan Ojek"
    local DUTY_BLIP_COLOUR_OFF = 3
    local DUTY_BLIP_COLOUR_ON  = 1
    local MARKER_TYPE   = 1     -- 1 = cylinder
    local INTERACT_DIST = 1.5   -- jarak buat bisa tekan E
    local DRAW_DIST     = 12.0  -- jarak marker mulai kegambar
    local CTRL_INTERACT = 51    -- E (INPUT_CONTEXT) -- sama seperti Gacoan
    -- Ped story mode: 3 = uppr (torso/lengan), 11 = jbib (jaket/baju luar).
    -- Michael "uppr" = component 3. Kalau ternyata yang mau diganti jaketnya,
    -- ubah jadi 11.
    local UPPER_BODY_COMPONENT = 3
    local UPPER_BODY_TEXTURE   = 0
    -- Nomor drawable seragam ojek per karakter story mode:
    --   player_zero = Michael, player_one = Franklin, player_two = Trevor
    local OJEK_OUTFITS = {
        player_zero = 18,  -- Michael
        player_one  = 9,   -- Franklin
        player_two  = 12,  -- Trevor
    }
    -- true = tampilkan notif debug (hash model, hasil cek Michael) buat cari masalah
    local DEBUG_OJEK = false
    -- true = tampilkan heading & koordinat pemain di layar (pojok kiri atas)
    -- selagi script nyala. Berdiri/hadap sesuai arah motor yang diinginkan,
    -- lalu salin angka heading-nya ke BIKE_SPAWN.
    local DEBUG_HEADING = false
    -- Motor yang di-spawn random tiap ON DUTY
    local BIKE_MODELS = {
        "sanchez2", "faggio", "faggio2", "pcj",
        "enduro", "bati", "carbonrs", "bagger", "vindicator",
    }
    -- Titik spawn motor. nil = otomatis BIKE_FORWARD meter di depan pemain.
    -- Kalau mau titik tetap: { x = ..., y = ..., z = ..., heading = ... }
    local BIKE_SPAWN   = { x = -239.940811, y = -1475.26013, z = 30.79154, heading = 324.1 } -- << GANTI heading kalau arah hadap motor belum pas
    local BIKE_FORWARD = 3.0
    -- Kalau model gagal loaded lebih lama dari ini, spawn dibatalkan
    local BIKE_LOAD_TIMEOUT_MS = 5000
    -- true = pemain otomatis naik ke motor begitu muncul
    local BIKE_AUTO_MOUNT = true
    -- Job otomatis GAGAL/berhenti (harus ON DUTY lagi buat ambil motor baru) kalau
    -- motor hancur, rusak parah (tidak bisa dikendarai), hilang, atau tenggelam.
    local BIKE_FAIL_ON_DAMAGE = true
    local BIKE_FAIL_ON_WATER  = true
    local BIKE_SUBMERGE_LEVEL = 0.5     -- seberapa terendam (0.0 - 1.0) dianggap tenggelam
    local BIKE_WATER_GRACE_MS = 1500    -- harus terendam selama ini (ms) baru dianggap tenggelam
    ----------------------------------------------------------------
    -- KONFIGURASI ORDER PENUMPANG
    ----------------------------------------------------------------
    -- Daftar titik jemput/tujuan (pangkalan ojek TIDAK termasuk -- cuma buat
    -- ON/OFF DUTY). Tiap order memilih 2 titik ACAK & BERBEDA dari sini:
    -- satu jadi titik jemput, satu jadi tujuan. Koordinat di bawah PERKIRAAN --
    -- kalau ada yang meleset (penumpang melayang/di dalam tembok), berdiri di
    -- titik yang benar & baca X/Y/Z dari teks DEBUG_HEADING, lalu ganti di sini.
    -- Tambah titik baru = tambah satu baris.
    local LOCATIONS = {
        { name = "Forum Drive",            x = 10.66828,      y = -1457.87476,     z = 29.83040,     h = 0.0 },
        { name = "Grove Street",           x = 106.0,      y = -1942.0,     z = 20.8,     h = 0.0 },
        { name = "Legion Square",          x = 170.06249,     y = -869.25663,     z = 30.54348,    h = 0.0 },
        { name = "Mission Row Police",     x = 410.52438,      y = -1001.90314,      z = 29.26676,    h = 80.8 },
        { name = "Pillbox Medical Center", x = 291.14337,      y = -596.76862,      z = 42.56441,    h = 63.4 },
        { name = "Del Perro Pier",         x = -1850.1,    y = -1231.7,     z = 13.0,     h = 0.0 },
        { name = "LSIA",                   x = -1037.0,    y = -2737.0,     z = 20.17,    h = 0.0 },
        { name = "Vespucci Police",        x = -1125.65271,    y = -818.61249,      z = 15.88138,     h = 24.6 },
        { name = "Pacific Standard Bank",  x = 229.94098,      y = 199.60635,       z = 104.61871,    h = 0.0 },
    }
    -- Titik tambahan dari GojekMission.vb. Format: { nama, x, y, z, [heading], [false = hanya jemput] }
    local EXTRA_POINTS = (function() return {
        {"ULSA Campus",-1574.07,178.16,58.07,219},
        {"ULSA Campus",-1646.4,144.93,61.73,216},
        {"ULSA Annexe",-1211.2,-410.54,33.56,210},
        {"Epsilon HQ",-696.48,42.9,43.21,179},
        {"Hill Valley Church",-1686.56,-294.13,51.7,190},
        {"Rockford Hills Church",-762.66,-34.63,37.92,210},
        {"Little Seoul Church",-768.23,-670.81,29.34,1},
        {"St Brigid Baptist Church",-337.95,6157.8,31.35,85},
        {"Parsons Rehab Center",-1525.75,855.68,181.18,44},
        {"Dr. Friedlander's Office",-1897.06,-560.58,11.43,322},
        {"The Pagoda",-864.99,-846.36,19.02,285},
        {"Serenity Wellness",-511.27,22.72,43.99,171},
        {"Strawberry Mortuary",407.43,-1480.14,29.23,30},
        {"Rancho Church",511.43,-1731.38,29.32,109},
        {"Los Santos Country Club",-1376.45,47.66,53.47,92},
        {"Richman Hotel Tennis Courts",-1256.08,393.02,75.02,51},
        {"ULSA Training Center Tennis Courts",-1652.56,289.42,59.87,244},
        {"ULSA Stadium",-1679.29,278.85,61.2,346},
        {"Pump & Run Gym, Rockford Hills",-1264.14,-344.98,36.46,29},
        {"Decker Park",-868.06,-679.52,27.2,337},
        {"Korean Pavilion",-876.97,-838.48,18.89,113},
        {"Pacific Bluffs Country Club",-3019.68,83.71,11.37,317},
        {"Raton Canyon Trails",-1507.93,4970.7,62.32,75},
        {"South Del Perro Beach",-1458.99,-967.32,6.78,181},
        {"Central Del Perro Beach",-1727.5,-735.82,9.92,230},
        {"North Vespucci Beach",-1402.71,-1031.78,4.0,135},
        {"North Vespucci Beach",-1348.44,-1203.78,4.24,212},
        {"North Del Perro Beach",-1863.59,-619.92,10.83,130},
        {"North Broker Park",763.61,-172.46,74.14,348},
        {"East Broker Park",929.81,-274.47,67.18,300},
        {"Northwest Mirror Park",1042.91,-533.3,60.9,207},
        {"Northeast Mirror Park",1160.13,-522.83,64.5,315},
        {"East Mirror Park",1169.93,-644.39,62.0,297},
        {"Southeast Mirror Park",1173.7,-751.64,57.66,223},
        {"Koi Retreat & Spa",-1044.74,-1470.31,4.96,53},
        {"N Sheldon Ave Park",-806.76,830.18,202.82,359},
        {"GWC and Golfing Society",-1128.77,379.26,70.3,313},
        {"Innocence Blvd Park",385.79,-1548.75,28.95,146},
        {"B.J. Smith Rec Center & Park",-216.08,-1496.73,31.23,301},
        {"Muscle Gymnasium",126.2,345.59,111.8,29},
        {"Salvation Mountain",2479.16,3816.57,39.95,26},
        {"Lago Zancudo Wetlands Trail",-2210.42,2320.59,32.46,11},
        {"Cottage Park",-943.36,300.88,70.57,265},
        {"Whitewater Activity Center",-1503.44,1498.46,115.22,250},
        {"IAA Plaza",84.4,-680.86,43.84,65},
        {"Puerto Del Sol Tennis Courts",-935.88,-1232.65,5.27,27},
        {"Arthur's Pass Trails",-387.07,1232.49,325.66,270},
        {"Galileo Observatory Overlook",-349.9,1162.59,325.2,198},
        {"Fruity Dance Studio",-1249.04,-1179.35,7.09,28},
        {"Up-n-Atom, Del Perro Plaza",-1533.23,-443.77,35.61,229},
        {"Taco Libre",-1178.16,-1269.0,5.85,152},
        {"Up-n-Atom",72.07,261.51,108.81,198},
        {"Wigwam Burger",-853.69,-1147.88,5.97,234},
        {"Bean Machine",-827.4,-637.98,27.13,146},
        {"Bean Machine",-829.36,-356.12,37.41,301},
        {"Bean Machine, Arirang Plaza",-656.66,-817.54,24.39,228},
        {"Bean Machine, Quik House",-318.2,-834.76,31.48,93},
        {"Bean Machine, Morningwood Blvd",-1371.31,-210.67,44.13,125},
        {"S. Ho Korean Noodle House",-822.66,-640.51,27.17,100},
        {"Noodle Exchange",263.43,-968.84,28.86,42},
        {"Noodle Exchange",-1228.78,-289.79,37.39,201},
        {"Cool Beans",261.1,-973.72,28.9,86},
        {"Cool Beans",-1264.98,-889.61,11.36,209},
        {"Cool Beans",1192.25,-401.75,67.66,227},
        {"Horny's",1239.89,-373.17,68.77,176},
        {"Burger Shot",-1202.25,-880.56,13.19,33},
        {"Coconut Cafe",-1108.15,-1452.31,4.88,252},
        {"Icemaiden",-1172.72,-1431.76,4.22,28},
        {"Muscle Peach Cafe",-1187.09,-1532.08,4.27,5},
        {"Hearty Taco",1094.86,-367.01,66.85,172},
        {"Hearty Taco",438.29,-1461.19,28.84,75},
        {"Casey's Diner",784.03,-747.9,26.95,119},
        {"Bean Machine on Eclipse",-628.74,250.9,81.28,90},
        {"Ring of Fire Chili House",183.48,-1429.61,28.9,327},
        {"Lucky Plucker Chicken",122.35,-1457.23,28.94,46},
        {"La Vaca Loco Burgers",131.43,-1547.74,28.95,225},
        {"The Taco Farmer",0.57,-1602.66,29.0,286},
        {"Bishop's Chicken",162.89,-1621.32,28.9,32},
        {"San An Taqueria",986.57,-1408.16,31.04,206},
        {"Señor Buns",-523.77,-671.62,32.85,41},
        {"Dickie's Bagels",-1208.04,-1147.4,7.37,112},
        {"Cluckin' Bell, Rockford Plaza",-134.95,-259.12,43.12,296},
        {"Aguila Burrito, Chamberlain Mall",107.36,-1423.26,28.96,322},
        {"The Rockpool",-1130.66,-1343.94,4.8,23},
        {"Limey's Juice & Smoothies",-1235.42,-293.46,37.25,206},
        {"Bite",-1248.39,-299.99,37.0,213},
        {"Dickie's Bagels",-1323.26,-285.11,39.55,120},
        {"CherryPopper",-1348.08,-244.47,42.38,124},
        {"La Spada",-1043.26,-1397.63,5.19,84},
        {"Cafe Redemption, Portola Dr",-638.45,-305.83,34.54,131},
        {"Last Train In Los Santos",-365.11,254.96,84.1,186},
        {"Al Dente's",-1185.28,-1416.63,4.19,199},
        {"Prawn Vivant",-1224.03,-1096.47,7.9,107},
        {"Hedera",-1360.51,-797.59,19.42,135},
        {"Pescado Rojo",-1425.4,-720.85,23.39,191},
        {"Sumac Restaurant",-1463.6,-712.3,25.51,151},
        {"Chinese Restaurant",1889.93,3711.0,32.68,132},
        {"Park Jung Restaurant",-680.8,-885.63,24.43,258},
        {"Hit'n'Run Coffee",-556.7,-679.36,32.77,331},
        {"Lettuce Be Restaurant",-15.82,-113.48,56.7,171},
        {"Periscope Restaurant",-481.9,-12.46,44.75,350},
        {"Spitroasters Meathouse",-242.47,276.27,91.63,189},
        {"Las Cuadras Deli",-1452.4,-330.15,43.87,308},
        {"Ground & Pound Cafe",369.3,-1033.59,28.81,176},
        {"Ground & Pound Cafe",-1392.79,-226.25,44.14,321},
        {"Les Bianco",-717.96,253.59,79.62,207},
        {"Les Bianco, Rockford Plaza",-152.02,-100.61,54.55,343},
        {"Haute Restaurant",14.38,236.18,109.14,284},
        {"The Pink Sandwich",103.53,216.64,107.53,334},
        {"Cafe Vespucci",-1410.15,-151.1,47.57,195},
        {"Garden Restaurant",-652.4,-900.49,24.39,270},
        {"Viendemorte, Rockford Plaza",-242.21,-372.74,29.75,137},
        {"Viendemorte, Morningwood",-1343.25,-251.7,42.34,127},
        {"Vinewood Cafe, Rockford Plaza",-228.26,-74.85,49.52,358},
        {"Café Austère, Rockford Plaza",-129.0,-243.94,44.29,263},
        {"Giovanni's Italian Restaurant",-1337.5,-862.26,16.43,303},
        {"Jazz Desserts",497.01,105.89,96.17,164},
        {"Pot-Heads Seafood Restaurant",-1227.37,-1170.56,7.42,330},
        {"Hookies Seafood Diner",-2201.33,4268.8,47.88,134},
        {"Park View Diner",2691.73,4326.19,45.59,35},
        {"Rex's Diner",2557.48,2612.73,37.76,19},
        {"Chido Taqueria",-1502.91,-227.5,50.86,151},
        {"Big Puffa Seafood Restaurant",-1612.18,-1002.08,13.0,139},
        {"Surfries Diner",-1255.07,-1076.18,8.09,341},
        {"Split Kipper Fish Restaurant",-1244.45,-1105.22,7.87,281},
        {"Frenchie's Restaurant",100.74,-966.69,29.07,245},
        {"Pipeline Inn",-2185.8,-391.16,13.04,249},
        {"Eclipse Lounge",-83.63,243.08,100.02,2},
        {"Mojito Inn",-126.65,6395.38,31.11,82},
        {"The Hen House",-295.23,6252.0,31.04,174},
        {"Bayview Lodge",-699.5,5812.93,16.84,54},
        {"Sightings Bar & Restaurant",-869.11,-2542.08,13.52,240},
        {"Tequi-La-La",-566.28,271.12,82.7,194},
        {"Dungeon Crawler",-261.8,249.3,90.67,344},
        {"Cockatoos Nightclub",-424.13,-32.13,45.88,274},
        {"Penal Colony Nightclub",-533.27,-63.65,40.89,139},
        {"Rob's Liquor",-2977.67,389.86,14.39,292},
        {"Rob's Liquor",-1228.13,-899.59,11.7,229},
        {"Rob's Liquor",-1496.89,-392.05,38.98,330},
        {"Bahama Mama's West",-1391.7,-584.07,29.89,10},
        {"Chaps Nightclub",-474.49,-97.84,38.82,164},
        {"Singletons Bar",230.11,303.08,105.28,194},
        {"Clappers",406.99,135.16,101.68,161},
        {"Mirror Park Tavern",1213.38,-415.94,67.48,78},
        {"Rob's Liquor",1145.71,-980.13,45.89,25},
        {"Hi-Men Bar",496.67,-1543.21,29.09,257},
        {"Brewer's Drop Liquor Store",92.56,-1313.53,28.96,122},
        {"Brouge Liquor Store",223.19,-1743.19,28.7,33},
        {"Pitchers On Vinewood",227.71,343.89,105.27,343},
        {"Liquor Jr",577.89,2681.38,41.6,29},
        {"Scoops Liquor Barn",1166.12,2695.7,37.65,3},
        {"The Vault",243.72,-1065.7,28.74,346},
        {"Shenanigan's Bar",249.75,-1010.92,28.74,69},
        {"Strawberry Liquor Store",175.99,-1341.32,28.97,274},
        {"Yellow Jack Inn",1956.24,3844.3,31.84,303},
        {"Grapeseed Liquor Market",2460.63,4056.96,37.57,248},
        {"Grapeseed Liquor Store",2483.15,4099.72,37.94,239},
        {"Las Cuadras Bar",-1449.59,-335.33,44.32,154},
        {"Bob Mulet Hair & Beauty",-827.15,-189.39,36.9,36},
        {"Ponsonbys Portola Drive",-720.27,-159.9,36.5,280},
        {"SubUrban, Chumash Plaza",-3156.1,1059.69,20.31,341},
        {"Ammu-Nation, Chumash Plaza",-3155.68,1065.06,20.32,44},
        {"Ponsonbys Rockford Plaza",-151.49,-307.26,38.13,306},
        {"Rockford Plaza West Entrance",-251.71,-336.81,29.58,306},
        {"Jonny Tung, Portola Drive",-614.36,-314.03,34.26,86},
        {"Helga Kreppsohle",-644.51,-296.14,34.78,109},
        {"Winfrey Castiglione",-655.8,-276.71,35.27,95},
        {"Little Portola",-673.91,-218.09,36.53,53},
        {"Arirang Plaza",-689.09,-823.06,23.36,179},
        {"Simmet Alley",456.09,-816.71,27.11,89},
        {"Krapea",333.73,-774.78,28.93,69},
        {"24-7, Chumash Family Pier",-3238.32,1003.91,12.24,173},
        {"Hang Ten",-2973.61,433.59,14.61,94},
        {"Tidemarks",-2972.92,456.52,14.67,91},
        {"Ponsonbys",-1455.67,-228.62,48.65,321},
        {"Mexican Market",400.75,-380.15,46.21,217},
        {"Didier Sachs",-229.82,-961.18,28.86,260},
        {"Hawaiian Snow",280.06,-225.0,53.57,147},
        {"White Widow",209.34,-233.26,53.35,308},
        {"PillPharm",-383.83,-403.41,31.05,343},
        {"Ammu-Nation",240.82,-45.52,69.44,45},
        {"Fred's Store",336.45,128.82,103.04,310},
        {"Blazing Tattoo, Vinewood",317.25,168.68,103.34,221},
        {"Davis Mega Mall",67.01,-1710.9,28.81,46},
        {"Vespucci Beach Sidewalk Market",-1211.19,-1446.39,3.94,126},
        {"The Pit",-1161.81,-1418.14,4.52,319},
        {"Vespucci Mall",-806.17,-1094.11,10.5,256},
        {"24-7 Supermarket",544.28,2676.83,42.06,273},
        {"Gabriela's Market",1173.23,-283.32,68.64,329},
        {"Leopolds Rockford Hills",-694.78,-375.05,34.01,334},
        {"Echorock Shopping Plaza",96.11,-188.8,54.34,37},
        {"Luxury Autos",-806.6,-225.88,36.95,113},
        {"Covgari",-775.1,-287.2,36.77,90},
        {"24-7",25.62,-1353.63,29.01,96},
        {"Discount Jewels",134.75,-1764.59,28.86,320},
        {"Atomic Service Center",491.3,-1878.08,25.98,272},
        {"Ammu-Nation",813.24,-2136.47,29.0,171},
        {"Chamberlain Mall",93.21,-1381.47,28.89,100},
        {"Eclipse Pharmacy",1220.4,-389.93,68.32,54},
        {"Chico's Hypermarket",1088.53,-768.0,57.61,1},
        {"Leroy's Electricals",1127.08,-351.1,66.91,206},
        {"A&R Market",-1367.1,-968.65,8.84,133},
        {"Swallow",-1439.7,-608.31,30.59,58},
        {"Del Perro Plaza",-1405.88,-735.22,23.51,108},
        {"Dollar Pills",590.64,2733.99,41.78,186},
        {"Larry's RV Sales",1232.08,2717.41,37.69,204},
        {"Grapeseed Supermarket",1703.51,4798.24,41.62,87},
        {"Alamo Fruit Market",1798.12,4588.36,36.95,189},
        {"Don's Country Store",159.3,6623.63,31.52,132},
        {"Binco, Vespucci Mall",-814.88,-1080.21,10.95,193},
        {"AmmuNation",-662.54,-948.86,21.24,128},
        {"Save-A-Cent",-552.45,-850.47,27.93,6},
        {"Look-See Opticians",-543.79,-850.77,28.66,3},
        {"Korean Plaza",-591.66,-1105.37,22.0,277},
        {"Ginger Mall",-611.91,-1018.82,21.82,359},
        {"Tim Vapid",-549.64,-354.8,35.06,233},
        {"TSLC",-611.61,-350.25,34.68,109},
        {"Pendulus",-571.48,-320.02,34.89,28},
        {"Rockford Plaza Underground Entrance",-154.81,-163.76,43.49,78},
        {"Hair on Hawick",-32.43,-139.58,56.85,346},
        {"Kushy Farmacy",-87.16,-87.0,57.66,212},
        {"Thor's Toys",-127.04,-74.9,55.47,152},
        {"Guido Zenitalia",-638.77,-175.53,37.19,280},
        {"Vinewood Souvenir",175.05,186.79,105.43,341},
        {"Miss T",224.01,170.54,105.03,350},
        {"Vankhov Jewelry",-1378.95,-283.53,42.92,33},
        {"Ammu-Nation",-1319.63,-392.92,36.28,27},
        {"Long Pig Mini Market",-293.82,-1331.32,31.03,316},
        {"Yogarishima",-513.57,-858.93,29.69,347},
        {"Pops Pills",111.61,-10.84,67.35,189},
        {"Luxury Car Dealer",-71.59,59.1,71.51,141},
        {"Designer Slave",173.32,223.08,105.61,157},
        {"Judith Mantoyani",-746.47,-180.5,36.84,349},
        {"Percii",-761.39,-157.76,36.98,269},
        {"Croq-A-Hoop, Rockford Plaza",-129.12,-110.35,56.17,333},
        {"Tophes, Rockford Plaza",-159.5,-330.09,36.18,252},
        {"Le Chien, Rockford Plaza",-167.17,-348.51,34.11,241},
        {"Digital Den",390.66,-838.0,28.65,226},
        {"Gutter & Blood",299.05,-783.08,28.7,255},
        {"Gutter & Blood",-667.33,-132.24,37.51,306},
        {"Gutter & Blood",-1335.96,-263.1,41.95,118},
        {"Ranch Factory Outlet",415.4,-767.6,29.11,88},
        {"CentCarpet",461.79,-1669.25,28.94,53},
        {"Gloria's Fashion Boutique",204.55,-1267.82,28.96,266},
        {"New Do Barber Shop",191.29,-1312.4,29.01,245},
        {"Discount Clothes, Chamberlain Mall",84.91,-1392.59,28.96,90},
        {"Vespucci Sports",-945.1,-1198.61,4.8,169},
        {"Farmer Giles Organic Food Store",-1112.37,-1370.89,4.81,208},
        {"Beach Blonde",-1137.91,-1347.41,4.74,30},
        {"Heroin Chic",-1173.33,-1329.81,4.76,256},
        {"Fuque",-675.66,-116.38,37.72,288},
        {"Fuque, Morningwood",-1331.12,-271.61,41.23,123},
        {"Couture Criminalli",-673.63,-199.08,37.11,216},
        {"Ushero",-710.3,-172.35,36.66,114},
        {"Didier Sachs",-843.99,-159.54,37.48,70},
        {"24-7",1965.55,3737.67,31.98,125},
        {"O'Shea's Barber Shop",1936.63,3722.46,32.24,120},
        {"Ammu-Nation",1702.05,3746.14,33.57,95},
        {"Grapeseed Farmers Market",1675.0,4885.1,41.72,39},
        {"Grapeseed Feed Store",1703.9,4726.07,41.84,109},
        {"Fruit of the Vine",-1267.53,-309.72,36.66,241},
        {"Vitamins Pharmacy",-1296.77,-322.3,36.49,168},
        {"LS Office Supply Company",-1330.91,-342.88,36.32,209},
        {"Loyal Discount Carpets",-1360.0,-357.81,36.4,203},
        {"Woody's Autos",-1376.33,-367.26,36.29,167},
        {"Panache Cleaners",-1408.85,-388.5,36.29,263},
        {"Vinewood Beauty Salon",-1436.8,-405.9,35.72,207},
        {"Vinewood Pawn & Jewelry",-1459.5,-417.8,35.49,166},
        {"Grain of Truth",-1419.45,-322.18,44.13,85},
        {"Radge",-1339.47,-257.63,42.3,126},
        {"Foreign Attire, Morningwood Blvd",-1351.59,-239.41,42.46,124},
        {"Gussét, Morningwood Blvd",-1357.89,-230.2,43.09,117},
        {"Gussét, Portola Dr",-722.56,-221.16,36.75,291},
        {"XYZ Store, Morningwood Blvd",-1433.09,-173.61,47.17,271},
        {"Homme Gina, Perth St",-1377.06,-256.88,42.53,255},
        {"Homme Gina, Cougar Ave",-1471.36,-242.67,49.65,39},
        {"Homme Gina",-676.03,-240.46,36.31,62},
        {"Oldie but Goodie Antiquities",-1561.33,-203.8,55.12,0},
        {"Wup et Dux, Portola Dr",-735.71,-202.59,36.83,297},
        {"Sessanta Nove, Portola Dr",-713.43,-242.76,36.63,351},
        {"Maracas, Portola Dr",-772.43,-135.46,37.43,304},
        {"Farshtunken International",-754.92,-167.58,36.93,303},
        {"Quincy Biro, Rockford Dr",-602.04,-239.33,36.22,301},
        {"Pfister Design, Rockford Dr",-589.67,-261.06,35.6,299},
        {"Santo Capra, Rockford Dr",-583.08,-272.43,35.26,299},
        {"Perseus, Rockford Dr",-663.71,-325.96,34.76,295},
        {"Chebs Eaterie, Dorset Dr",-731.69,-327.28,35.36,187},
        {"Totally Wireless Internet Cafe",-765.7,-589.58,29.99,320},
        {"Vespucci Bookstore",-1247.74,-1094.34,7.95,284},
        {"Escapism Travel",133.3,-877.85,30.18,248},
        {"Zorse Leatherware",105.99,-951.22,29.24,247},
        {"Bourgeois Bicycles",-500.97,-11.8,44.56,35},
        {"Trinculo Clothing",-1229.42,-1079.03,8.11,119},
        {"Universal Uniform",-1170.83,-822.02,13.98,174},
        {"Del Perro Pier",-1627.86,-1009.39,12.58,346},
        {"Pala Springs Aerial Tramway",-768.03,5583.12,33.83,91},
        {"Los Santos Gun Club",17.49,-1122.41,29.39,173},
        {"Maze Bank Arena",-237.95,-1866.55,28.01,8},
        {"Split Sides West",-427.24,255.37,82.74,167},
        {"Chumash Family Pier",-3238.24,970.66,12.66,90},
        {"Kortz Center",-2295.22,373.02,173.88,3},
        {"Galileo Observatory",-413.05,1171.07,325.3,340},
        {"Betsy O'Neil Pavilion",-549.18,-645.24,32.7,183},
        {"S.A. Gallery of Modern Art",-424.25,16.59,45.93,178},
        {"Be Lucky Casino",922.65,46.56,87.41,59},
        {"Del Perro Pier, North Entrance",-1652.85,-953.98,7.44,321},
        {"Bishop's WTF",59.31,230.24,108.99,345},
        {"Rancho Towers",384.6,-2146.06,16.01,200},
        {"Davis Public Library",240.45,-1575.9,29.17,328},
        {"Vinewood Bowl",817.47,555.58,125.52,322},
        {"Del Perro Blvd Gallery",-454.67,-14.33,45.45,345},
        {"Hardcore Comic Store",-143.65,240.3,94.37,2},
        {"Los Santos Public Library",-580.57,-75.63,41.48,343},
        {"Oeuvre Gallery",207.95,-194.9,53.74,172},
        {"Well Hung Gallery",-1189.47,-1236.83,6.74,119},
        {"Blarney's World of Awesome",123.88,206.88,106.97,333},
        {"Los Santos Theater",348.03,-869.42,28.9,8},
        {"Ten Cent Theater",397.8,-710.94,29.0,254},
        {"Tivoli Theater",-1429.52,-197.3,46.57,359},
        {"Morningwood Theater",-1387.05,-187.98,46.31,84},
        {"Whirlygig Theater",305.0,142.06,103.5,337},
        {"Oriental Theater",292.32,179.5,103.85,195},
        {"Doppler Theater",332.24,164.29,102.98,344},
        {"Beacon Theatre",461.64,-1452.19,29.02,12},
        {"Sisyphus Theater",229.2,1173.2,225.3,285},
        {"Valdez Theater",-723.12,-670.86,29.97,5},
        {"Weasel Dorset Theater",-482.45,-391.48,33.99,344},
        {"Full Moon Theater",-576.26,272.8,82.48,170},
        {"Hornbill's",-382.38,227.08,83.67,6},
        {"Vanilla Unicorn",132.76,-1304.61,28.46,206},
        {"Tits n Bobs",313.21,-1291.59,30.77,155},
        {"Lombank",-688.09,-644.59,30.51,157},
        {"Lombank",-859.15,-186.39,37.33,297},
        {"International Online Unlimited Office",-830.64,-320.05,37.36,290},
        {"Augury Insurance",-291.09,-415.34,29.49,325},
        {"International Affairs Agency",108.57,-613.64,43.76,53},
        {"Federal Investigation Bureau",66.96,-728.7,43.81,103},
        {"Union Depository",-6.78,-738.13,43.97,184},
        {"Maze Bank Tower",-52.63,-787.56,43.83,334},
        {"Daily Globe International",-303.64,-618.24,33.1,250},
        {"Weazel News Studio",-618.46,-930.48,22.17,95},
        {"N.O.O.S.E. LSIA",-882.49,-2416.58,13.46,191},
        {"Bilgeco Shipping Services",-1008.85,-2115.9,11.64,307},
        {"Los Santos Customs",-1135.92,-1990.27,12.87,276},
        {"Burton Health Center",-426.54,-65.54,42.52,274},
        {"Fleeca Bank",-2970.89,482.8,15.1,99},
        {"Fleeca Bank",-344.41,-33.6,47.24,328},
        {"Fleeca Bank",-1218.44,-321.23,37.27,208},
        {"Fleeca Bank, Hawick Ave",317.44,-271.58,53.71,160},
        {"Del Perro City Hall",-1276.17,-562.29,29.81,307},
        {"Maze Bank Office",-1398.09,-512.88,31.37,179},
        {"Live Invader HQ",-1080.16,-264.46,37.3,238},
        {"Penris Tower",149.98,-580.07,43.34,122},
        {"Penris Tower",249.48,-568.65,42.59,297},
        {"Los Santos City Hall",255.86,-380.49,44.24,331},
        {"Lombank Tower",1.53,-944.64,28.86,120},
        {"Rockford Hills City Hall",-516.97,-261.78,35.15,228},
        {"Slaughter, Slaughter & Slaughter",-246.65,-707.57,33.7,272},
        {"Schlongberg Sachs",-229.66,-723.39,33.15,82},
        {"Arcadius Business Center",-110.43,-611.42,35.83,251},
        {"Galileo House",389.34,-79.12,67.75,164},
        {"Badger Building",462.23,-135.43,61.59,144},
        {"Pacific Standard Bank",227.71,203.56,105.15,308},
        {"Wenger Institute",-298.44,-279.42,30.87,265},
        {"Wenger Institute",-380.18,-238.3,35.39,61},
        {"707 Vespucci Blvd",-271.33,-835.06,31.28,129},
        {"707 Vespucci Blvd Offices",-236.65,-858.12,30.2,161},
        {"Rebel Radio Studio",738.1,2523.52,72.96,255},
        {"Weazel Plaza",-873.37,-398.49,38.27,229},
        {"Mors Mutual Insurance",-819.51,-257.71,36.95,296},
        {"LS County Coroner",233.77,-1388.78,31.06,146},
        {"Central LS Medical Center",312.41,-1379.89,31.51,67},
        {"Pillbox Hill Medical Center",353.31,-604.56,28.59,290},
        {"Davis Courts Building",256.88,-1638.61,29.11,153},
        {"Los Santos Meteor",-117.06,-1313.41,29.03,272},
        {"Vinewood P.D.",660.12,-14.18,82.98,244},
        {"Backlot City",-1060.53,-469.49,36.35,306},
        {"Celltowa Building",-1043.4,-751.08,19.2,79},
        {"Total Bankers",-589.63,-672.47,32.09,6},
        {"302 San Andreas Ave",-467.23,-671.98,32.24,354},
        {"Coffield Center for Spinal Research",-444.87,-362.62,33.72,178},
        {"Bullhead Legal",-238.29,155.6,72.05,256},
        {"Weazel Plaza Rotunda",-852.48,-438.62,36.19,244},
        {"CNT Headquarters",739.49,195.11,84.35,152},
        {"Vinewood Plaza",549.61,153.3,98.73,74},
        {"Wolfs International Realty",84.2,-1097.31,28.81,65},
        {"Society Building",-741.46,243.48,76.73,202},
        {"Schlongberg Sachs",-692.46,265.39,81.34,298},
        {"Betta Life",-639.86,284.5,81.35,178},
        {"Eclipse Medical Tower",-677.71,296.56,81.96,174},
        {"Vinewood India Building",381.0,113.41,102.4,337},
        {"Big Dan Vision Optometry",-708.92,-868.08,23.17,90},
        {"Davis Sheriff's Station",370.05,-1576.48,28.83,46},
        {"Davis City Hall",293.88,-1546.96,28.65,54},
        {"Post OP Couriers Building",-214.16,-917.47,29.13,339},
        {"GoPostal",-259.7,-849.81,30.91,114},
        {"LS Quick HQ",-288.43,-840.15,31.23,204},
        {"Bluff Tower Offices",-1555.73,-635.88,29.13,173},
        {"Akan Records",-1030.58,-256.53,37.52,65},
        {"Penris Office",-1046.17,-394.48,37.45,72},
        {"3 Alta Street Office Tower",-240.57,-990.33,28.88,202},
        {"Gruppe Sechs Office",-182.81,-834.11,30.08,291},
        {"Betta Life Office",-1234.13,-329.38,37.04,28},
        {"Wiwang Tower",-833.56,-670.94,27.6,92},
        {"Eugenics",-779.0,-590.79,30.01,29},
        {"Pisswasser Factory",946.2,-1808.15,30.81,269},
        {"Fridgit Cold Storage",856.07,-1641.24,29.81,103},
        {"Los Santos Bag Co",782.06,-1351.76,25.98,103},
        {"Larry's Lean Pork",-295.1,-1295.2,31.3,265},
        {"Vine Print",-129.64,-1390.62,29.35,23},
        {"Los Santos Bag Co",763.92,-1355.52,27.02,13},
        {"LSPD La Mesa",812.2,-1289.68,26.28,87},
        {"National Storage",798.0,-995.55,25.75,138},
        {"Big Goods",812.54,-912.62,25.45,165},
        {"Otto's Auto Parts",791.05,-812.72,25.87,98},
        {"Léyer Cosmetics",871.3,-1010.49,30.78,4},
        {"Auto Exotic",529.93,-192.01,53.01,94},
        {"Jet Abrasives",1035.67,-2095.2,31.04,5},
        {"Storm Drain Flood Control Gates",1222.56,-1077.75,38.36,72},
        {"L. T. Weld Supply Co",1167.16,-1347.27,35.22,272},
        {"L. T. Weld Supply Co",1146.13,-1405.7,34.41,174},
        {"LSFD Station 7",1191.19,-1450.15,34.38,340},
        {"Jetsam Terminal",780.43,-2982.7,5.27,105},
        {"Mirror Park Railyard",504.92,-650.91,24.56,267},
        {"Berts Tool Supply Co",339.24,-1304.76,31.77,157},
        {"Rimm Paint",-118.5,-1291.6,29.14,249},
        {"Southern Tile",-232.24,-1310.27,31.2,357},
        {"South L.S. Recycling",-317.17,-1536.08,28.11,353},
        {"Aluminum & Vinyl Wholesales",-515.32,-735.13,32.43,135},
        {"Alpha Mail Couriers",-734.0,-2466.3,13.9,50},
        {"Jetsam Distribution Center",-783.6,-2553.22,13.88,49},
        {"Big House Storage",-537.77,-2197.41,5.76,57},
        {"LS Department of Water and Power",544.26,-1659.6,28.4,218},
        {"AGL Refrigerated Storage",518.3,-1417.5,28.72,259},
        {"Post OP Terminal",1178.5,-3253.08,5.5,103},
        {"Post OP Depository",-425.12,-2783.15,5.72,334},
        {"GoPostal Building",55.97,107.15,78.55,162},
        {"Simmet Alley Traders Co-Op",432.44,-816.5,28.59,185},
        {"Textile Gallery San Andreas",492.48,-874.68,25.12,275},
        {"Vitreous Glass Masters",934.1,-1964.06,30.14,263},
        {"Straight & Direct Piping Components",-324.36,-1402.64,31.99,169},
        {"Sandy Shores Fire Station",1696.31,3581.28,35.22,200},
        {"Shady Tree Farm",2555.14,4685.56,33.5,45},
        {"Union Grain Inc",2034.89,4982.71,40.81,283},
        {"The Paint Shop",1661.75,4838.11,41.74,283},
        {"Lucky Jim's Ranch",2237.75,5151.22,56.52,134},
        {"H.J. Silos, Grapeseed",2903.63,4423.01,48.21,288},
        {"Davis Quartz Quarry",2566.84,2712.83,42.08,218},
        {"Cape Catfish",3795.62,4471.48,5.39,219},
        {"Station Ten, LS Power & Water",291.21,-23.94,74.4,248},
        {"Fern's Foreign & Domestic",40.42,-1298.9,28.88,174},
        {"Richman Hotel",-1283.77,297.61,64.55,151},
        {"The Venetian Hotel",-1333.01,-1093.16,6.47,255},
        {"The Viceroy Hotel",-824.91,-1219.64,6.89,60},
        {"The Rockford Dorset Hotel",-570.21,-387.73,34.5,350},
        {"Von Crastenburg Hotel",-1860.73,-349.9,49.4,157},
        {"Banner Hotel, Del Perro",-1666.27,-539.39,34.73,152},
        {"Von Crastenburg Hotel",-1210.79,-131.13,40.68,62},
        {"Von Crastenburg Hotel",-1229.48,-190.38,38.94,62},
        {"Emissary Hotel",112.69,-935.06,29.24,254},
        {"Alesandro Hotel",314.96,-731.24,28.95,251},
        {"Von Crastenburg Hotel",-885.03,-2185.18,8.38,134},
        {"Von Crastenburg Hotel",-882.17,-2110.89,8.22,134},
        {"Opium Nights Hotel",-692.5,-2285.45,12.99,229},
        {"Opium Nights Hotel",-751.84,-2290.5,12.34,133},
        {"Banner Hotel",-281.43,-1063.55,25.92,253},
        {"The Generic Hotel",-481.07,222.77,83.13,341},
        {"Pegasus Concierge Hotel",-310.71,223.15,87.83,12},
        {"Pegasus Concierge",-819.71,-204.98,37.13,122},
        {"Gentry Manor Hotel",-61.53,332.52,110.63,181},
        {"Vinewood Gardens Hotel",323.43,-84.47,68.97,161},
        {"Von Crastenburg Hotel",436.19,217.94,103.0,340},
        {"Hookah Palace Hotel",9.2,-976.85,28.96,341},
        {"Elkridge Hotel",278.56,-933.41,28.7,128},
        {"Vinewood Fannypackers Hostel & Motel",460.2,119.76,98.54,156},
        {"Perrera Beach Motel",-1480.1,-666.27,28.47,162},
        {"Dream View Motel",-97.31,6311.62,31.14,212},
        {"Crown Jewels Motel",-1302.72,-924.89,11.36,313},
        {"Pink Cage Motel",314.23,-241.13,53.38,229},
        {"Alta Motel",65.69,-280.23,46.86,84},
        {"Eastern Motel",321.2,2624.75,44.36,312},
        {"Bilingsgate Motel",571.64,-1736.2,29.01,335},
        {"Motor Hotel",1140.66,2664.43,38.14,68},
        {"Terminal 4 Departures",-1034.35,-2733.7,19.92,8},
        {"Terminal 4 Arrivals",-1022.24,-2732.73,13.27,328,false},
        {"1018 North Rockford Dr",-1964.53,620.0,120.91,250},
        {"1012 North Rockford Dr",-2006.45,485.54,105.75,253},
        {"1016 North Rockford Dr",-1984.08,597.92,117.89,256},
        {"1010 North Rockford Dr",-2001.02,454.0,102.19,288},
        {"1008 North Rockford Dr",-2004.27,367.02,94.34,270},
        {"1006 North Rockford Dr",-1993.72,290.89,91.23,196},
        {"1004 North Rockford Dr",-1956.93,251.06,85.2,289},
        {"1002 North Rockford Dr",-1944.26,206.33,85.06,295},
        {"1001 North Rockford Dr",-1878.7,194.41,83.71,127},
        {"1003 North Rockford Dr",-1906.89,248.29,85.87,211},
        {"1005 North Rockford Dr",-1924.41,295.34,88.95,102},
        {"1007 North Rockford Dr",-1941.95,353.41,92.11,100},
        {"1009 North Rockford Dr",-1956.75,383.03,94.22,27},
        {"1011 North Rockford Dr",-1950.8,448.97,101.33,94},
        {"1015 North Rockford Dr",-1939.07,552.1,114.79,69},
        {"1017 North Rockford Dr",-1950.36,590.66,118.83,65},
        {"1019 North Rockford Dr",-1898.12,622.84,128.28,180},
        {"1022 North Rockford Dr",-1856.79,331.81,88.27,13},
        {"1024 North Rockford Dr",-1813.21,343.05,88.28,33},
        {"1026 North Rockford Dr",-1736.7,385.54,88.71,30},
        {"1028 North Rockford Dr",-1674.36,395.27,88.59,349},
        {"1 Americano Way",-1467.07,37.42,54.2,351},
        {"2 Americano Way",-1515.25,26.59,56.5,353},
        {"3 Americano Way",-1569.38,29.55,58.98,352},
        {"4 Americano Way",-1618.43,59.11,61.11,335},
        {"1 Steele Way",-906.77,190.15,69.2,120},
        {"1 Steele Way",-953.83,178.2,65.18,166},
        {"1001 Portola Dr",-853.68,104.8,52.45,119},
        {"1 Caesars Pl",-929.26,18.35,48.07,244},
        {"2 Caesars Pl",-894.57,-3.89,43.6,304},
        {"3 Caesars Pl",-883.27,19.76,44.52,234},
        {"3673 Whispymound Dr",29.27,559.94,178.22,16},
        {"3675 Whispymound Dr",84.93,565.14,182.06,4},
        {"3677 Whispymound Dr",119.24,565.89,183.56,359},
        {"3679 Whispymound Dr",141.54,568.29,183.03,187},
        {"3681 Whispymound Dr",214.38,620.39,187.36,78},
        {"3683 Whispymound Dr",220.52,668.98,188.87,39},
        {"2041 North Conker Ave",317.69,565.51,154.26,4},
        {"2042 North Conker Ave",325.15,498.32,151.81,226},
        {"2043 North Conker Ave",332.6,470.86,150.19,7},
        {"2044 North Conker Ave",355.6,441.53,145.61,306},
        {"2045 North Conker Ave",373.76,432.99,144.49,26},
        {"3550 Didion Dr",-470.47,354.46,102.9,319},
        {"3552 Didion Dr",-444.94,344.36,105.19,11},
        {"3554 Didion Dr",-403.3,347.74,108.12,312},
        {"3556 Didion Dr",-365.46,350.81,109.09,62},
        {"3558 Didion Dr",-347.15,372.17,109.59,34},
        {"3560 Didion Dr",-304.18,385.39,110.41,32},
        {"3562 Didion Dr",-258.93,397.95,109.81,83},
        {"3564 Didion Dr",-204.2,412.82,109.61,16},
        {"3566 Didion Dr",-181.29,423.64,110.38,101},
        {"3567 Didion Dr",-88.11,424.72,112.7,106},
        {"3569 Didion Dr",17.93,372.41,112.47,92},
        {"3571 Didion Dr",23.18,368.19,112.51,238},
        {"3651 Didion Dr",-316.72,464.5,108.91,129},
        {"3581 Didion Dr",-348.63,475.34,112.63,6},
        {"3589 Didion Dr",-484.37,552.36,119.47,297},
        {"3587 Didion Dr",-465.84,544.78,120.13,352},
        {"3585 Didion Dr",-437.38,542.26,121.88,352},
        {"3583 Didion Dr",-382.19,509.99,120.03,330},
        {"6085 Milton Rd",-656.92,905.65,228.0,13},
        {"4589 Milton Rd",-598.1,860.19,210.5,6},
        {"4588 Milton Rd",-549.11,833.05,197.61,27},
        {"4587 Milton Rd",-482.76,800.09,181.32,257},
        {"4586 Milton Rd",-484.63,740.95,163.21,314},
        {"4585 Milton Rd",-531.25,703.82,150.76,211},
        {"2850 Milton Rd",-512.67,626.48,133.45,275},
        {"2848 Milton Rd",-508.45,579.74,120.09,207},
        {"3545 Milton Rd",-531.65,533.57,110.75,46},
        {"2846 Milton Rd",-543.89,541.44,110.09,229},
        {"3543 Milton Rd",-543.78,487.89,103.43,22},
        {"3548 Milton Rd",-518.82,397.34,94.01,62},
        {"3842 Milton Rd",-481.31,595.42,127.02,44},
        {"2103 Ace Jones Dr",-1533.33,435.67,108.23,5},
        {"2105 Ace Jones Dr",-1509.86,434.51,110.45,68},
        {"2107 Ace Jones Dr",-1470.3,517.37,117.27,102},
        {"1102 North Sheldon Ave",-1495.13,514.85,117.15,209},
        {"1107 North Sheldon Ave",-1289.11,630.6,138.59,126},
        {"1109 North Sheldon Ave",-1239.51,652.76,141.74,305},
        {"1111 North Sheldon Ave",-1221.59,665.99,143.82,85},
        {"1113 North Sheldon Ave",-1199.57,692.83,146.96,88},
        {"1115 North Sheldon Ave",-1163.47,744.0,154.02,53},
        {"1117 North Sheldon Ave",-1118.38,772.09,162.19,35},
        {"1112 North Sheldon Ave",-1043.56,793.33,166.95,207},
        {"1110 North Sheldon Ave",-1097.35,789.25,164.56,200},
        {"1108 North Sheldon Ave",-1121.52,782.07,165.83,261},
        {"1115 North Sheldon Ave",-995.35,786.12,171.75,22},
        {"1117 North Sheldon Ave",-970.9,763.45,175.2,344},
        {"1119 North Sheldon Ave",-907.99,785.88,185.66,9},
        {"1206 North Sheldon Ave",-869.35,793.58,190.83,15},
        {"1121 North Sheldon Ave",-826.34,812.13,200.22,23},
        {"1118 North Sheldon Ave",-937.93,795.72,181.62,180},
        {"1116 North Sheldon Ave",-958.79,799.86,177.68,185},
        {"1114 North Sheldon Ave",-994.65,807.19,172.34,230},
        {"1201 Normandy Dr",-744.72,813.72,213.8,340},
        {"1203 Normandy Dr",-659.41,810.84,199.21,6},
        {"1205 Normandy Dr",-590.61,784.96,188.53,312},
        {"1207 Normandy Dr",-701.44,710.97,159.04,286},
        {"2856 Normandy Dr",-612.5,680.68,149.75,350},
        {"2117 Normandy Dr",-555.61,666.91,144.73,317},
        {"4136 Normandy Dr",-563.43,680.7,145.71,198},
        {"1202 Normandy Dr",-666.15,756.96,174.22,341},
        {"1200 Normandy Dr",-581.44,737.62,183.65,26},
        {"1198 Normandy Dr",-600.24,805.17,190.94,180},
        {"1105 Hangman Ave",-1362.17,611.45,133.61,272},
        {"2106 Hangman Ave",-1351.39,607.92,133.53,89},
        {"1103 Hangman Ave",-1356.18,574.46,131.56,288},
        {"2108 Hangman Ave",-1360.11,557.42,128.24,51},
        {"1101 Hangman Ave",-1409.28,558.08,123.95,162},
        {"2888 Hillcrest Ave",-1050.03,767.37,166.92,335},
        {"2886 Hillcrest Ave",-1046.66,741.93,166.17,330},
        {"2884 Hillcrest Ave",-1020.35,701.01,161.47,79},
        {"2882 Hillcrest Ave",-985.67,692.93,157.4,22},
        {"2880 Hillcrest Ave",-931.99,694.2,152.67,19},
        {"2878 Hillcrest Ave",-909.47,696.35,151.11,24},
        {"2876 Hillcrest Ave",-886.3,701.4,150.56,44},
        {"2874 Hillcrest Ave",-858.3,701.35,148.46,42},
        {"2872 Hillcrest Ave",-812.63,709.14,146.57,304},
        {"2870 Hillcrest Ave",-758.75,657.15,143.26,315},
        {"2868 Hillcrest Ave",-751.32,624.46,142.03,333},
        {"2866 Hillcrest Ave",-738.22,600.98,141.61,356},
        {"2864 Hillcrest Ave",-704.27,590.57,141.83,23},
        {"2862 Hillcrest Ave",-688.48,598.31,143.14,47},
        {"2860 Hillcrest Ave",-675.02,644.8,148.5,45},
        {"2858 Hillcrest Ave",-673.91,675.36,151.74,164},
        {"2859 Hillcrest Ave",-685.11,667.15,151.27,333},
        {"2123 Cockingend Dr",-1066.31,437.4,73.93,183},
        {"2124 Cockingend Dr",-1021.03,504.15,79.51,234},
        {"2125 Cockingend Dr",-1012.74,489.54,79.03,332},
        {"2126 Cockingend Dr",-1007.61,511.69,79.49,188},
        {"2127 Cockingend Dr",-991.42,494.18,80.99,18},
        {"2128 Cockingend Dr",-975.27,514.05,81.28,150},
        {"2129 Cockingend Dr",-962.94,440.16,79.75,254},
        {"2130 Cockingend Dr",-949.83,444.2,79.52,108},
        {"2122 Mad Wayne Thunder Dr",-1082.9,455.65,76.31,238},
        {"2120 Mad Wayne Thunder Dr",-1115.64,471.24,80.4,170},
        {"2118 Mad Wayne Thunder Dr",-1154.71,475.0,84.66,189},
        {"2112 Mad Wayne Thunder Dr",-1352.93,466.36,102.3,92},
        {"2110 Mad Wayne Thunder Dr",-1413.42,535.33,122.05,36},
        {"2109 Mad Wayne Thunder Dr",-1414.61,468.67,108.5,55},
        {"2111b Mad Wayne Thunder Dr",-1386.69,459.36,105.3,76},
        {"2111 Mad Wayne Thunder Dr",-1312.84,454.41,99.41,12},
        {"2113 Mad Wayne Thunder Dr",-1294.3,454.4,97.6,19},
        {"2114 Mad Wayne Thunder Dr",-1254.97,488.65,94.15,265},
        {"2115 Mad Wayne Thunder Dr",-1270.09,457.09,94.93,54},
        {"2116 Mad Wayne Thunder Dr",-1240.52,485.66,93.01,171},
        {"2117 Mad Wayne Thunder Dr",-1215.63,462.8,90.91,358},
        {"2119 Mad Wayne Thunder Dr",-1179.65,453.59,86.48,88},
        {"2121 Mad Wayne Thunder Dr",-1087.23,434.2,74.55,274},
        {"S Mo Milton Dr",-821.47,277.54,86.11,73},
        {"S Mo Milton Dr",-866.62,383.29,86.97,38},
        {"2148 S Mo Milton Dr",-847.97,461.78,86.93,183},
        {"2146 S Mo Milton Dr",-857.85,512.4,89.15,40},
        {"2144 S Mo Milton Dr",-874.79,542.29,91.82,129},
        {"2142 S Mo Milton Dr",-916.81,578.68,98.98,148},
        {"2140 S Mo Milton Dr",-961.27,595.95,102.09,157},
        {"2134 S Mo Milton Dr",-1092.22,590.12,102.79,222},
        {"2130 S Mo Milton Dr",-1193.0,556.5,98.95,185},
        {"2131 S Mo Milton Dr",-1146.65,547.1,101.5,10},
        {"2133 S Mo Milton Dr",-1128.31,552.59,101.97,13},
        {"2135 S Mo Milton Dr",-1111.14,558.69,102.12,121},
        {"2137 S Mo Milton Dr",-1022.55,590.9,102.84,359},
        {"2139 S Mo Milton Dr",-974.18,584.53,102.16,348},
        {"2141 S Mo Milton Dr",-947.41,575.31,100.51,343},
        {"2143 S Mo Milton Dr",-924.84,565.0,99.24,359},
        {"2145 S Mo Milton Dr",-906.75,553.8,97.38,323},
        {"2147 S Mo Milton Dr",-876.4,520.95,90.24,288},
        {"2117 S Mo Milton Dr",-860.61,461.89,87.21,183},
        {"2835 Picture Perfect Dr",-808.9,434.74,90.44,3},
        {"2837 Picture Perfect Dr",-762.76,442.8,98.82,19},
        {"2839 Picture Perfect Dr",-729.97,465.75,105.54,38},
        {"2841 Picture Perfect Dr",-657.34,488.92,110.03,16},
        {"2843 Picture Perfect Dr",-617.46,496.74,107.35,354},
        {"2845 Picture Perfect Dr",-580.66,501.2,106.2,16},
        {"2844 Picture Perfect Dr",-581.68,518.35,106.05,205},
        {"2842 Picture Perfect Dr",-643.1,505.95,108.5,183},
        {"2840 Picture Perfect Dr",-683.32,498.0,110.14,200},
        {"2838 Picture Perfect Dr",-715.67,486.63,108.33,295},
        {"2836 Picture Perfect Dr",-780.14,452.37,96.99,200},
        {"1 Kimble Hill Dr",-473.69,649.01,144.17,5},
        {"2 Kimble Hill Dr",-444.43,682.19,152.42,205},
        {"3 Kimble Hill Dr",-395.67,671.08,163.06,3},
        {"4 Kimble Hill Dr",-343.26,664.04,170.76,259},
        {"5 Kimble Hill Dr",-343.65,632.07,171.74,60},
        {"6 Kimble Hill Dr",-317.51,637.95,173.89,119},
        {"7 Kimble Hill Dr",-278.07,602.78,181.44,354},
        {"8 Kimble Hill Dr",-269.77,616.57,182.44,78},
        {"9 Kimble Hill Dr",-226.52,591.92,190.23,359},
        {"10 Kimble Hill Dr",-188.34,611.27,197.26,182},
        {"11 Kimble Hill Dr",-182.34,592.75,197.55,1},
        {"13 Kimble Hill Dr",-142.46,595.07,203.53,358},
        {"3653 Wild Oats Dr",-230.76,494.12,127.92,2},
        {"3655 Wild Oats Dr",-175.99,504.19,136.77,97},
        {"3657 Wild Oats Dr",-108.9,508.07,143.18,352},
        {"3659 Wild Oats Dr",-60.65,494.01,144.37,341},
        {"3661 Wild Oats Dr",-5.67,470.03,145.68,338},
        {"3663 Wild Oats Dr",61.61,453.65,146.64,332},
        {"3664 Wild Oats Dr",52.51,467.91,146.85,214},
        {"3666 Wild Oats Dr",88.9,485.71,147.49,216},
        {"3661a Wild Oats Dr",104.32,475.35,147.1,15},
        {"3668 Wild Oats Dr",117.3,494.12,147.11,112},
        {"3667 Wild Oats Dr",172.35,481.46,142.14,81},
        {"3669 Wild Oats Dr",222.96,514.39,140.69,51},
        {"1804 Forum Dr",-153.96,-1552.62,34.5,325},
        {"1802 Forum Dr",-191.05,-1604.57,33.79,194},
        {"1800 Forum Dr",-192.05,-1671.32,33.29,189},
        {"1801 Forum Dr",-157.9,-1701.1,31.07,134},
        {"1803 Forum Dr",-175.25,-1634.58,33.02,55},
        {"1805 Forum Dr",-155.12,-1578.48,34.37,120},
        {"1807 Forum Dr",-144.09,-1561.81,34.03,354},
        {"Brouge Ave",258.77,-1680.68,29.02,219},
        {"Brouge Ave",248.3,-1693.28,28.88,241},
        {"Brouge Ave",231.03,-1713.25,28.84,227},
        {"Brouge Ave",223.38,-1722.78,28.74,272},
        {"West Mirror Drive",1070.6,-387.65,67.17,226},
        {"West Mirror Drive",1037.88,-415.8,65.9,214},
        {"West Mirror Drive",1017.0,-431.96,64.7,249},
        {"West Mirror Drive",998.74,-446.13,63.65,226},
        {"West Mirror Drive",927.85,-491.51,59.65,201},
        {"West Mirror Drive",871.68,-518.77,57.06,235},
        {"West Mirror Drive",863.31,-561.83,57.12,227},
        {"West Mirror Drive",871.14,-575.07,57.26,359},
        {"West Mirror Drive",897.78,-593.88,57.2,331},
        {"West Mirror Drive",941.0,-626.85,57.29,314},
        {"West Mirror Drive",958.51,-646.85,57.35,262},
        {"West Mirror Drive",982.1,-692.2,57.39,337},
        {"West Mirror Drive",990.3,-706.14,57.28,316},
        {"West Mirror Drive",1004.98,-723.67,57.36,312},
        {"West Mirror Drive",969.47,-633.75,57.57,119},
        {"West Mirror Drive",877.0,-546.34,57.26,108},
        {"West Mirror Drive",917.49,-514.51,58.5,33},
        {"West Mirror Drive",939.59,-504.37,59.78,24},
        {"West Mirror Drive",961.19,-492.35,61.15,83},
        {"West Mirror Drive",1007.96,-459.4,63.78,40},
        {"East Mirror Drive",1272.29,-424.99,68.91,287},
        {"East Mirror Drive",1278.62,-456.36,69.03,267},
        {"East Mirror Drive",1267.98,-497.57,68.8,265},
        {"East Mirror Drive",1260.88,-519.33,68.77,252},
        {"East Mirror Drive",1259.54,-599.09,68.64,274},
        {"East Mirror Drive",1267.68,-618.24,68.66,272},
        {"East Mirror Drive",1285.8,-682.02,65.35,277},
        {"East Mirror Drive",1273.58,-708.83,64.31,244},
        {"Bridge Street",1080.87,-483.28,64.19,81},
        {"Bridge Street",1085.04,-462.05,65.23,105},
        {"Bridge Street",1087.68,-447.79,65.97,85},
        {"Bridge Street",1092.19,-409.38,67.04,94},
        {"Bridge Street",1070.12,-449.59,65.51,304},
        {"Bridge Street",1065.49,-473.99,63.9,256},
        {"Bridge Street",1059.07,-505.78,62.48,323},
        {"Bridge Street",833.13,-191.65,72.89,116},
        {"Bridge Street",769.81,-156.03,74.63,152},
        {"1011 Jamestown St",488.23,-1814.2,28.13,322},
        {"1012 Jamestown St",504.87,-1789.68,28.29,89},
        {"1013 Jamestown St",503.7,-1780.24,28.23,101},
        {"1014 Jamestown St",505.16,-1703.75,28.98,180},
        {"1015 Jamestown St",499.19,-1718.9,29.03,240},
        {"1016 Jamestown St",489.01,-1746.64,28.33,242},
        {"1017 Jamestown St",484.66,-1760.57,28.19,277},
        {"1018 Jamestown St",484.9,-1775.32,28.24,269},
        {"1019 Jamestown St",443.21,-1841.11,27.63,132},
        {"1010 Jamestown St",433.8,-1849.58,27.54,262},
        {"1011 Jamestown St",420.33,-1862.64,26.71,318},
        {"1012 Jamestown St",407.64,-1874.72,25.91,220},
        {"1013 Jamestown St",392.99,-1889.76,25.08,232},
        {"1014 Jamestown St",371.09,-1911.35,24.31,182},
        {"1015 Jamestown St",330.18,-1950.05,24.04,133},
        {"1016 Jamestown St",319.63,-1961.86,23.81,237},
        {"1017 Jamestown St",303.92,-1980.44,21.83,230},
        {"1018 Jamestown St",295.28,-1991.68,20.52,150},
        {"1019 Jamestown St",287.76,-2000.21,19.98,228},
        {"1020 Jamestown St",265.56,-2027.08,18.43,261},
        {"1021 Jamestown St",246.26,-2049.45,17.57,325},
        {"1120 Roy Lowenstein Blvd",242.33,-1930.77,23.84,59},
        {"1124 Roy Lowenstein Blvd",261.2,-1907.65,25.65,69},
        {"1128 Roy Lowenstein Blvd",276.72,-1889.63,26.46,48},
        {"1132 Roy Lowenstein Blvd",318.72,-1835.72,26.82,45},
        {"1134 Roy Lowenstein Blvd",341.66,-1811.75,27.91,10},
        {"1144 Roy Lowenstein Blvd",398.4,-1744.45,28.96,58},
        {"1146 Roy Lowenstein Blvd",409.95,-1730.61,28.93,102},
        {"1148 Roy Lowenstein Blvd",422.45,-1716.09,28.81,154},
        {"1150 Roy Lowenstein Blvd",435.49,-1700.44,28.95,53},
        {"1139 Roy Lowenstein Blvd",340.07,-1751.95,28.83,183},
        {"1137 Roy Lowenstein Blvd",326.7,-1767.53,28.65,236},
        {"1135 Roy Lowenstein Blvd",312.44,-1784.83,27.95,224},
        {"1133 Roy Lowenstein Blvd",303.8,-1795.18,27.4,163},
        {"1099 Roy Lowenstein Blvd",186.05,-1936.37,20.68,159},
        {"1097 Roy Lowenstein Blvd",171.98,-1952.07,19.4,276},
        {"1095 Roy Lowenstein Blvd",157.29,-1968.76,18.35,232},
        {"1093 Roy Lowenstein Blvd",150.74,-1976.93,18.08,149},
        {"25 Fudge Lane",1189.76,-1650.66,41.36,33},
        {"27 Fudge Lane",1209.81,-1637.0,46.63,23},
        {"29 Fudge Lane",1241.5,-1619.51,52.19,24},
        {"31 Fudge Lane",1256.11,-1608.63,53.24,32},
        {"33 Fudge Lane",1282.84,-1589.3,52.02,16},
        {"35 Fudge Lane",1319.52,-1558.73,50.58,117},
        {"37 Fudge Lane",1359.51,-1547.48,54.89,12},
        {"39 Fudge Lane",1378.77,-1541.08,56.34,17},
        {"42 Fudge Lane",1417.96,-1507.73,60.03,181},
        {"38 Fudge Lane",1396.5,-1515.5,57.74,13},
        {"36 Fudge Lane",1379.43,-1524.7,56.62,200},
        {"34 Fudge Lane",1336.74,-1534.44,52.5,174},
        {"32 Fudge Lane",1317.38,-1539.03,50.01,199},
        {"30 Fudge Lane",1238.94,-1603.2,52.59,217},
        {"28 Fudge Lane",1217.22,-1616.75,49.08,216},
        {"26 Fudge Lane",1193.87,-1631.81,43.62,167},
        {"Del Perro Heights",-1418.22,-573.08,30.69,226},
        {"0601 Alta St",145.06,63.77,78.47,249},
        {"0602 Alta St",135.39,40.43,72.07,257},
        {"0703 - 0706 Alta St",172.86,71.44,83.39,26},
        {"0707 Alta St",206.49,52.95,83.53,10},
        {"0708 Alta St",155.48,25.85,71.66,157},
        {"1144 Alta St",95.41,-85.47,61.96,342},
        {"1145 Alta St",90.09,-102.91,58.41,313},
        {"2130 Alta Place",179.22,-89.6,69.41,274},
        {"2154 Alta Place",168.9,-116.46,61.86,281},
        {"Vista Del Mar Apartments",-1036.66,-1526.93,4.58,211},
        {"122 South Rockford Dr",-802.1,-989.5,13.12,157},
        {"2057 Vespucci Blvd",-664.77,-849.74,29.18,9},
        {"1115 Boulevard Del Perro",-1606.83,-413.87,40.84,51},
        {"Eclipse Towers",-774.17,296.92,85.26,191},
        {"Integrity Tower",254.16,-641.71,39.82,83},
        {"0605 Spanish Ave",1.16,29.4,70.69,158},
        {"1041 Spanish Ave",-264.6,112.65,68.34,273},
        {"1043 Spanish Ave",-331.61,115.11,67.17,273},
        {"1150 Spanish Ave",252.94,-84.03,69.97,7},
        {"1161 Spanish Ave",321.53,-114.8,68.23,324},
        {"1160 Spanish Ave",356.03,-127.64,65.91,334},
        {"1562 Spanish Ave",-162.18,109.61,69.7,140},
        {"1563 San Vitus Ave",-200.51,131.61,69.18,177},
        {"The Royale",-201.99,110.69,69.17,4},
        {"Eclipse Lodge Apartments",-272.41,28.08,54.66,233},
        {"Vespucci Canals",-1090.81,-957.97,1.93,200},
        {"Vespucci Canals",-1060.22,-1043.06,2.85,306},
        {"Elgin House",-11.12,165.43,94.91,281},
        {"Elgin House",-72.39,143.79,81.45,37},
        {"Richards Majestic Apartments",-963.64,-398.79,37.38,124},
        {"Apartment, R. Lowenstein Blvd",478.61,-1569.38,28.89,251},
        {"0604 Las Lagunas Blvd",-13.03,95.83,78.13,65},
        {"0605 Laguna Place",-70.1,-22.44,66.4,337},
        {"922 Las Lagunas Blvd",-80.1,-45.93,61.27,346},
        {"926 Las Lagunas Blvd",-63.89,1.24,70.51,238},
        {"2143 Las Lagunas Blvd",-50.12,-47.51,62.78,72},
        {"2142 Las Lagunas Blvd",-43.72,-13.06,69.74,62},
        {"1162 Power St",267.29,-152.15,63.41,72},
        {"1156 Power St",245.51,-146.07,63.26,253},
        {"1155 Power St",238.99,-164.22,58.94,256},
        {"Castillo Apartments, Power St",337.88,40.71,90.28,59},
        {"0702 Power St",307.91,24.69,85.09,164},
        {"0701 Power St",258.42,28.85,83.89,333},
        {"Apartment Building, Marathon Ave",-1159.33,-396.04,35.78,183},
        {"Apartment Building",-612.64,-780.28,24.93,13},
        {"Apartment Building",-551.51,-823.0,28.46,189},
        {"Apartment Building",-831.66,-845.0,19.46,10},
        {"1068 Ginger Street",-757.6,-916.89,19.59,265},
        {"Sunshine Apartments",-736.33,-879.02,21.86,98},
        {"Dream Tower",-753.5,-753.86,26.81,270},
        {"Apartment, Lindsay Circus",-744.95,-972.41,16.81,25},
        {"Apartment, Lindsay Circus",-674.66,-964.6,20.93,46},
        {"Apartment, Hawick Ave",-358.36,5.59,46.6,183},
        {"Weazel Plaza Apartments",-930.38,-456.9,37.0,98},
        {"Apartment, Abe Milton Pkwy",-424.43,-190.91,36.31,121},
        {"Apartment, Abe Milton Pkwy",-456.88,-136.62,38.03,124},
        {"0069 Cougar Ave",-1539.4,-325.41,46.98,48},
        {"Apartment, Cougar Ave",-1527.33,-279.74,48.98,234},
        {"Residence, Cougar Ave",-1613.18,-380.97,42.83,235},
        {"Residence, Cougar Ave",-1633.38,-419.07,39.72,230},
        {"Residence, Cougar Ave",-1668.92,-448.99,39.09,230},
        {"Apartment, Palomino Ave",-692.42,-1051.45,14.82,176},
        {"Vespucci Canals",-950.4,-893.82,2.04,298},
        {"Vespucci Canals",-930.23,-933.48,2.03,299},
        {"Vespucci Canals",-857.19,-1098.04,2.96,281},
        {"Apartment, Goma Street",-1135.32,-1474.11,3.97,200},
        {"Apartment, Goma Street",-1118.62,-1482.87,4.29,35},
        {"Apartment, Magellan Avenue",-1110.57,-1534.6,4.63,94},
        {"Apartment, Magellan Avenue",-1047.81,-1646.34,3.96,331},
        {"Apartment, Magellan Avenue",-1073.96,-1614.3,3.98,273},
        {"Apartment, Magellan Avenue",-1083.9,-1599.93,4.73,302},
        {"1 Barbareno Rd",-3175.58,1290.5,14.41,247},
        {"2 Barbareno Rd",-3180.39,1272.09,12.33,250},
        {"3 Barbareno Rd",-3186.91,1225.56,9.75,292},
        {"4 Barbareno Rd",-3189.55,1200.49,9.23,99},
        {"5 Barbareno Rd",-3191.74,1178.3,9.16,352},
        {"6 Barbareno Rd",-3195.36,1159.14,9.35,231},
        {"8 Barbareno Rd",-3203.74,1139.47,9.59,252},
        {"9 Barbareno Rd",-3218.27,1106.81,10.17,245},
        {"10 Barbareno Rd",-3225.72,1084.43,10.49,270},
        {"11 Barbareno Rd",-3231.25,1067.03,10.94,251},
        {"12 Barbareno Rd",-3235.46,1037.51,11.33,264},
        {"14 Barbareno Rd",-3233.92,952.49,12.9,275},
        {"15 Barbareno Rd",-3229.62,936.68,13.38,297},
        {"16 Barbareno Rd",-3225.09,928.05,13.59,293},
        {"17 Barbareno Rd",-3214.66,914.87,13.71,313},
        {"4401 Procopio Dr",-308.89,6339.39,30.83,32},
        {"4584 Procopio Dr",-107.35,6534.1,29.62,30},
        {"1893 Grapeseed Avenue",1667.45,4772.1,41.62,271},
        {"1891 Grapeseed Avenue",1672.21,4750.59,41.52,288},
        {"1889 Grapeseed Avenue",1688.63,4682.74,42.74,267},
        {"1887 Grapeseed Avenue",1685.77,4653.36,43.08,258},
        {"1886 Grapeseed Avenue",1712.53,4636.16,43.02,119},
        {"1888 Grapeseed Avenue",1705.69,4670.45,42.97,85},
    } end)()
    local EXTRA_HOUSES = (function() return {
        {"1018 North Rockford Dr",-1974.471,630.919,122.54},
        {"1012 North Rockford Dr",-2014.892,499.58,107.17},
        {"1016 North Rockford Dr",-1995.21,590.85,117.9},
        {"1010 North Rockford Dr",-2010.84,445.13,103.02},
        {"1008 North Rockford Dr",-2009.12,367.43,94.81},
        {"1006 North Rockford Dr",-1995.33,300.61,91.96},
        {"1004 North Rockford Dr",-1970.29,246.03,87.81},
        {"1002 North Rockford Dr",-1960.92,211.98,86.8},
        {"1001 North Rockford Dr",-1877.27,215.63,84.44},
        {"1003 North Rockford Dr",-1887.2,240.12,86.45},
        {"1005 North Rockford Dr",-1922.37,298.18,89.29},
        {"1007 North Rockford Dr",-1929.54,369.41,93.78},
        {"1009 North Rockford Dr",-1942.2,380.89,96.12},
        {"1011 North Rockford Dr",-1944.51,449.53,102.7},
        {"1015 North Rockford Dr",-1937.57,551.05,115.02},
        {"1017 North Rockford Dr",-1928.958,595.436,122.28},
        {"1019 North Rockford Dr",-1896.82,642.375,130.21},
        {"1022 North Rockford Dr",-1841.58,313.81,90.92},
        {"1024 North Rockford Dr",-1808.41,333.8,89.37},
        {"1026 North Rockford Dr",-1733.3,379.93,89.73},
        {"1028 North Rockford Dr",-1673.37,386.67,89.35},
        {"1 Americano Way",-1467.26,35.88,54.54},
        {"2 Americano Way",-1515.17,25.24,56.82},
        {"3 Americano Way",-1570.5,23.53,59.55},
        {"4 Americano Way",-1629.7,37.29,62.94},
        {"1 Steele Way",-903.26,191.59,69.45},
        {"1 Steele Way",-949.64,195.94,67.39},
        {"1001 Portola Dr",-831.82,114.7,55.42},
        {"1 Caesars Pl",-930.26,19.01,48.33},
        {"2 Caesars Pl",-895.69,-4.52,43.8},
        {"3 Caesars Pl",-886.89,41.79,48.76},
        {"3673 Whispymound Dr",45.58,556.26,180.08},
        {"3675 Whispymound Dr",84.89,562.37,182.57},
        {"3677 Whispymound Dr",119.2,564.51,183.96},
        {"3679 Whispymound Dr",163.31,551.59,182.34},
        {"3681 Whispymound Dr",216.06,620.78,187.64},
        {"3683 Whispymound Dr",232.0,672.51,189.95},
        {"2041 North Conker Ave",317.7,563.3,154.45},
        {"2042 North Conker Ave",316.27,500.62,153.18},
        {"2043 North Conker Ave",331.36,465.98,151.19},
        {"2044 North Conker Ave",346.95,441.28,147.7},
        {"2045 North Conker Ave",372.92,427.9,145.68},
        {"3550 Didion Dr",-468.52,329.14,104.15},
        {"3552 Didion Dr",-444.84,343.8,105.36},
        {"3554 Didion Dr",-408.97,341.66,108.91},
        {"3556 Didion Dr",-359.29,348.17,109.39},
        {"3558 Didion Dr",-328.29,370.21,110.02},
        {"3560 Didion Dr",-297.29,381.21,112.05},
        {"3562 Didion Dr",-239.82,381.82,112.43},
        {"3564 Didion Dr",-214.12,400.48,111.11},
        {"3566 Didion Dr",-178.01,423.29,110.88},
        {"3567 Didion Dr",-72.36,427.22,113.04},
        {"3569 Didion Dr",-8.47,409.27,120.13},
        {"3571 Didion Dr",41.31,360.4,116.04},
        {"3651 Didion Dr",-312.51,475.06,111.82},
        {"3581 Didion Dr",-355.32,459.06,116.47},
        {"3589 Didion Dr",-500.82,552.7,120.43},
        {"3587 Didion Dr",-458.82,537.47,121.46},
        {"3585 Didion Dr",-437.14,540.93,122.13},
        {"3583 Didion Dr",-386.4,505.07,120.41},
        {"6085 Milton Rd",-659.34,888.76,229.25},
        {"4589 Milton Rd",-599.0,852.85,211.25},
        {"4588 Milton Rd",-548.63,827.78,197.51},
        {"4587 Milton Rd",-496.07,799.09,184.19},
        {"4586 Milton Rd",-492.34,737.86,162.83},
        {"4585 Milton Rd",-533.23,708.61,152.91},
        {"2850 Milton Rd",-521.85,627.93,137.97},
        {"2848 Milton Rd",-519.14,594.95,120.84},
        {"3545 Milton Rd",-527.28,518.16,112.94},
        {"2846 Milton Rd",-552.33,540.0,110.33},
        {"3543 Milton Rd",-538.21,477.76,103.18},
        {"3548 Milton Rd",-502.37,399.91,97.41},
        {"3842 Milton Rd",-475.24,585.9,128.68},
        {"2103 Ace Jones Dr",-1540.07,421.57,110.01},
        {"2105 Ace Jones Dr",-1495.75,437.85,112.5},
        {"2107 Ace Jones Dr",-1454.26,512.88,117.63},
        {"1102 North Sheldon Ave",-1499.76,522.91,118.27},
        {"1107 North Sheldon Ave",-1278.97,628.8,142.31},
        {"1109 North Sheldon Ave",-1247.92,643.67,142.62},
        {"1111 North Sheldon Ave",-1218.73,666.08,144.53},
        {"1113 North Sheldon Ave",-1197.29,693.49,147.42},
        {"1115 North Sheldon Ave",-1165.25,728.7,155.61},
        {"1117 North Sheldon Ave",-1118.37,762.3,164.29},
        {"1112 North Sheldon Ave",-1051.57,794.85,167.01},
        {"1110 North Sheldon Ave",-1100.32,796.2,166.99},
        {"1108 North Sheldon Ave",-1129.95,783.95,163.89},
        {"1115 North Sheldon Ave",-997.1,768.5,171.5},
        {"1117 North Sheldon Ave",-972.7,753.0,176.4},
        {"1119 North Sheldon Ave",-911.8,778.4,187.0},
        {"1206 North Sheldon Ave",-867.5,785.2,191.9},
        {"1121 North Sheldon Ave",-824.6,807.6,202.6},
        {"1118 North Sheldon Ave",-931.1,807.4,184.8},
        {"1116 North Sheldon Ave",-962.7,813.1,177.6},
        {"1114 North Sheldon Ave",-998.7,816.1,173.0},
        {"1201 Normandy Dr",-746.8,808.1,215.0},
        {"1203 Normandy Dr",-655.3,803.4,199.0},
        {"1205 Normandy Dr",-594.9,780.8,189.1},
        {"1207 Normandy Dr",-707.3,709.9,162.0},
        {"2856 Normandy Dr",-606.3,673.0,151.6},
        {"2117 Normandy Dr",-559.0,664.4,145.5},
        {"4136 Normandy Dr",-565.0,683.7,146.2},
        {"1202 Normandy Dr",-663.2,741.4,174.3},
        {"1200 Normandy Dr",-579.7,733.8,184.2},
        {"1198 Normandy Dr",-599.8,806.7,191.1},
        {"1105 Hangman Ave",-1366.6,611.25,133.92},
        {"2106 Hangman Ave",-1338.54,605.89,134.38},
        {"1103 Hangman Ave",-1365.62,567.2,134.97},
        {"2108 Hangman Ave",-1346.59,560.57,130.53},
        {"1101 Hangman Ave",-1404.22,561.31,125.41},
        {"2888 Hillcrest Ave",-1055.87,761.43,167.32},
        {"2886 Hillcrest Ave",-1066.26,727.89,165.74},
        {"2884 Hillcrest Ave",-1034.18,686.01,161.3},
        {"2882 Hillcrest Ave",-972.4,685.69,158.03},
        {"2880 Hillcrest Ave",-931.2,691.19,153.47},
        {"2878 Hillcrest Ave",-908.08,694.55,151.43},
        {"2876 Hillcrest Ave",-885.71,699.43,151.27},
        {"2874 Hillcrest Ave",-853.64,695.87,148.78},
        {"2872 Hillcrest Ave",-819.78,697.54,148.11},
        {"2870 Hillcrest Ave",-765.34,650.81,145.5},
        {"2868 Hillcrest Ave",-752.46,620.55,142.41},
        {"2866 Hillcrest Ave",-732.92,593.57,142.48},
        {"2864 Hillcrest Ave",-704.01,589.44,141.93},
        {"2862 Hillcrest Ave",-686.51,596.42,143.64},
        {"2860 Hillcrest Ave",-669.69,638.66,149.53},
        {"2858 Hillcrest Ave",-661.66,681.05,153.92},
        {"2859 Hillcrest Ave",-700.48,648.63,155.18},
        {"2123 Cockingend Dr",-1052.0,432.2,77.1},
        {"2124 Cockingend Dr",-1041.1,532.4,84.6},
        {"2125 Cockingend Dr",-1009.0,479.9,79.4},
        {"2126 Cockingend Dr",-1007.5,513.0,79.6},
        {"2127 Cockingend Dr",-986.8,487.9,82.3},
        {"2128 Cockingend Dr",-968.1,509.9,81.7},
        {"2129 Cockingend Dr",-968.3,436.3,80.6},
        {"2130 Cockingend Dr",-950.6,465.0,80.8},
        {"2122 Mad Wayne Thunder Dr",-1062.4,475.7,81.3},
        {"2120 Mad Wayne Thunder Dr",-1122.5,485.3,82.2},
        {"2118 Mad Wayne Thunder Dr",-1158.7,481.6,86.1},
        {"2112 Mad Wayne Thunder Dr",-1343.5,481.3,102.8},
        {"2110 Mad Wayne Thunder Dr",-1405.9,527.2,123.8},
        {"2109 Mad Wayne Thunder Dr",-1413.4,462.6,109.2},
        {"2111b Mad Wayne Thunder Dr",-1372.2,444.1,105.9},
        {"2111 Mad Wayne Thunder Dr",-1308.0,449.5,101.0},
        {"2113 Mad Wayne Thunder Dr",-1294.3,454.4,97.6},
        {"2114 Mad Wayne Thunder Dr",-1277.3,497.2,97.9},
        {"2115 Mad Wayne Thunder Dr",-1263.8,455.6,94.8},
        {"2116 Mad Wayne Thunder Dr",-1218.4,505.9,95.7},
        {"2117 Mad Wayne Thunder Dr",-1215.8,458.5,91.9},
        {"2119 Mad Wayne Thunder Dr",-1175.0,440.2,86.8},
        {"2121 Mad Wayne Thunder Dr",-1093.0,427.2,75.7},
        {"S Mo Milton Dr",-820.0,267.9,86.4},
        {"S Mo Milton Dr",-882.0,364.5,85.4},
        {"2148 S Mo Milton Dr",-843.6,467.5,87.6},
        {"2146 S Mo Milton Dr",-849.6,509.1,90.8},
        {"2144 S Mo Milton Dr",-873.6,562.6,96.6},
        {"2142 S Mo Milton Dr",-904.5,587.1,101.0},
        {"2140 S Mo Milton Dr",-958.4,605.3,105.4},
        {"2134 S Mo Milton Dr",-1107.3,593.3,104.5},
        {"2130 S Mo Milton Dr",-1192.8,563.7,100.3},
        {"2131 S Mo Milton Dr",-1146.7,545.9,101.7},
        {"2133 S Mo Milton Dr",-1125.5,548.8,102.6},
        {"2135 S Mo Milton Dr",-1090.2,548.7,103.6},
        {"2137 S Mo Milton Dr",-1022.6,587.2,103.2},
        {"2139 S Mo Milton Dr",-974.5,582.2,102.8},
        {"2141 S Mo Milton Dr",-948.0,568.6,101.5},
        {"2143 S Mo Milton Dr",-924.7,561.9,99.9},
        {"2145 S Mo Milton Dr",-907.1,545.4,100.2},
        {"2147 S Mo Milton Dr",-884.0,518.3,92.4},
        {"2117 S Mo Milton Dr",-866.5,457.1,88.3},
        {"2835 Picture Perfect Dr",-825.1,423.8,91.8},
        {"2837 Picture Perfect Dr",-762.3,431.2,100.2},
        {"2839 Picture Perfect Dr",-718.2,449.2,106.9},
        {"2841 Picture Perfect Dr",-667.6,472.3,114.1},
        {"2843 Picture Perfect Dr",-623.2,489.4,108.8},
        {"2845 Picture Perfect Dr",-580.3,492.6,108.9},
        {"2844 Picture Perfect Dr",-595.3,529.8,107.8},
        {"2842 Picture Perfect Dr",-640.7,519.8,109.7},
        {"2840 Picture Perfect Dr",-678.6,511.2,113.5},
        {"2838 Picture Perfect Dr",-724.2,487.7,109.4},
        {"2836 Picture Perfect Dr",-782.8,459.4,100.2},
        {"1 Kimble Hill Dr",-476.5,648.0,144.4},
        {"2 Kimble Hill Dr",-446.0,685.7,153.0},
        {"3 Kimble Hill Dr",-400.0,665.2,163.8},
        {"4 Kimble Hill Dr",-340.2,668.3,172.8},
        {"5 Kimble Hill Dr",-339.9,625.6,171.4},
        {"6 Kimble Hill Dr",-307.7,643.2,176.1},
        {"7 Kimble Hill Dr",-293.5,600.9,181.6},
        {"8 Kimble Hill Dr",-257.6,632.4,187.8},
        {"9 Kimble Hill Dr",-232.5,588.4,190.5},
        {"10 Kimble Hill Dr",-189.2,618.0,199.7},
        {"11 Kimble Hill Dr",-185.5,591.2,197.8},
        {"13 Kimble Hill Dr",-126.3,588.4,204.7},
        {"3653 Wild Oats Dr",-230.2,488.3,128.8},
        {"3655 Wild Oats Dr",-174.7,502.6,137.4},
        {"3657 Wild Oats Dr",-110.0,502.7,143.3},
        {"3659 Wild Oats Dr",-66.6,490.2,144.7},
        {"3661 Wild Oats Dr",-7.7,468.3,145.9},
        {"3663 Wild Oats Dr",57.6,450.0,147.0},
        {"3664 Wild Oats Dr",42.9,468.5,148.1},
        {"3666 Wild Oats Dr",80.2,486.0,148.2},
        {"3661a Wild Oats Dr",106.9,466.9,147.6},
        {"3668 Wild Oats Dr",119.5,494.0,147.3},
        {"3667 Wild Oats Dr",166.9,473.9,142.5},
        {"3669 Wild Oats Dr",223.8,513.8,140.8},
        {"1804 Forum Dr",-170.7,-1538.3,35.1},
        {"1802 Forum Dr",-211.2,-1598.4,34.9},
        {"1800 Forum Dr",-214.2,-1667.6,34.5},
        {"1801 Forum Dr",-150.8,-1689.3,32.9},
        {"1803 Forum Dr",-160.2,-1637.1,34.0},
        {"1805 Forum Dr",-138.2,-1590.1,34.2},
        {"1807 Forum Dr",-152.6,-1576.1,34.2},
        {"Brouge Ave",252.9,-1671.8,29.7},
        {"Brouge Ave",242.0,-1688.1,29.3},
        {"Brouge Ave",223.1,-1703.2,29.7},
        {"Brouge Ave",217.2,-1717.3,29.3},
        {"West Mirror Drive",1061.3,-378.5,68.2},
        {"West Mirror Drive",1029.7,-409.2,65.9},
        {"West Mirror Drive",1011.1,-422.8,65.0},
        {"West Mirror Drive",988.0,-433.4,63.9},
        {"West Mirror Drive",921.9,-478.4,61.1},
        {"West Mirror Drive",862.4,-509.8,57.3},
        {"West Mirror Drive",844.2,-563.1,57.8},
        {"West Mirror Drive",861.6,-583.2,58.2},
        {"West Mirror Drive",887.4,-607.5,58.2},
        {"West Mirror Drive",929.4,-639.2,58.2},
        {"West Mirror Drive",943.7,-653.6,58.5},
        {"West Mirror Drive",971.2,-700.4,58.5},
        {"West Mirror Drive",979.8,-715.6,58.0},
        {"West Mirror Drive",997.2,-729.4,57.8},
        {"West Mirror Drive",979.8,-627.3,59.2},
        {"West Mirror Drive",892.7,-540.8,58.5},
        {"West Mirror Drive",924.0,-525.4,59.6},
        {"West Mirror Drive",946.3,-518.7,60.6},
        {"West Mirror Drive",969.7,-502.2,62.1},
        {"West Mirror Drive",1013.8,-468.0,64.3},
        {"East Mirror Drive",1263.2,-428.9,69.8},
        {"East Mirror Drive",1266.6,-457.6,70.5},
        {"East Mirror Drive",1252.1,-494.2,69.7},
        {"East Mirror Drive",1251.2,-515.2,69.3},
        {"East Mirror Drive",1241.3,-601.7,69.4},
        {"East Mirror Drive",1251.6,-621.7,69.4},
        {"East Mirror Drive",1271.0,-682.1,66.0},
        {"East Mirror Drive",1265.9,-703.2,64.6},
        {"Bridge Street",1089.7,-484.5,65.7},
        {"Bridge Street",1098.5,-464.6,67.3},
        {"Bridge Street",1099.5,-450.9,67.6},
        {"Bridge Street",1100.0,-411.4,67.6},
        {"Bridge Street",1056.8,-448.0,66.3},
        {"Bridge Street",1052.0,-470.8,63.9},
        {"Bridge Street",1046.4,-497.5,64.1},
        {"Bridge Street",840.0,-182.0,74.2},
        {"Bridge Street",773.4,-150.9,75.4},
        {"1011 Jamestown St",495.6,-1823.1,28.9},
        {"1012 Jamestown St",512.2,-1790.7,28.9},
        {"1013 Jamestown St",513.6,-1779.8,28.9},
        {"1014 Jamestown St",498.0,-1700.2,29.4},
        {"1015 Jamestown St",490.2,-1714.3,29.7},
        {"1016 Jamestown St",479.6,-1737.3,29.2},
        {"1017 Jamestown St",475.7,-1756.9,28.7},
        {"1018 Jamestown St",472.5,-1774.7,29.1},
        {"1019 Jamestown St",440.3,-1830.0,28.4},
        {"1010 Jamestown St",427.5,-1841.8,28.5},
        {"1011 Jamestown St",412.7,-1856.2,27.3},
        {"1012 Jamestown St",399.2,-1864.7,26.7},
        {"1013 Jamestown St",385.8,-1882.2,25.9},
        {"1014 Jamestown St",368.5,-1896.8,25.2},
        {"1015 Jamestown St",324.2,-1937.6,25.0},
        {"1016 Jamestown St",312.4,-1956.3,24.6},
        {"1017 Jamestown St",296.6,-1971.9,22.9},
        {"1018 Jamestown St",291.5,-1980.5,21.6},
        {"1019 Jamestown St",279.9,-1993.4,20.8},
        {"1020 Jamestown St",257.0,-2023.6,19.3},
        {"1021 Jamestown St",236.2,-2046.3,18.4},
        {"1120 Roy Lowenstein Blvd",250.4,-1934.8,24.7},
        {"1124 Roy Lowenstein Blvd",270.2,-1917.2,26.2},
        {"1128 Roy Lowenstein Blvd",282.8,-1898.9,27.3},
        {"1132 Roy Lowenstein Blvd",328.8,-1845.4,27.7},
        {"1134 Roy Lowenstein Blvd",348.7,-1820.7,28.9},
        {"1144 Roy Lowenstein Blvd",405.7,-1751.6,29.7},
        {"1146 Roy Lowenstein Blvd",418.7,-1735.5,29.6},
        {"1148 Roy Lowenstein Blvd",431.1,-1725.6,29.6},
        {"1150 Roy Lowenstein Blvd",443.6,-1707.2,29.7},
        {"1139 Roy Lowenstein Blvd",332.4,-1741.2,29.7},
        {"1137 Roy Lowenstein Blvd",321.3,-1759.8,29.6},
        {"1135 Roy Lowenstein Blvd",304.9,-1775.9,29.1},
        {"1133 Roy Lowenstein Blvd",300.2,-1784.3,28.4},
        {"1131 Roy Lowenstein Blvd",289.3,-1792.8,28.1},
        {"1099 Roy Lowenstein Blvd",179.0,-1924.1,21.4},
        {"1097 Roy Lowenstein Blvd",165.5,-1945.3,20.2},
        {"1095 Roy Lowenstein Blvd",148.9,-1960.6,19.5},
        {"1093 Roy Lowenstein Blvd",144.2,-1969.2,18.9},
        {"25 Fudge Lane",1193.3,-1656.3,43.0},
        {"27 Fudge Lane",1214.1,-1644.1,48.6},
        {"29 Fudge Lane",1245.1,-1626.5,53.3},
        {"31 Fudge Lane",1261.3,-1616.6,54.7},
        {"33 Fudge Lane",1286.6,-1604.5,54.8},
        {"35 Fudge Lane",1321.2,-1561.3,51.0},
        {"37 Fudge Lane",1360.5,-1555.8,56.3},
        {"39 Fudge Lane",1382.1,-1544.7,57.1},
        {"42 Fudge Lane",1411.6,-1491.0,60.7},
        {"40 Fudge Lane",1402.3,-1490.1,59.8},
        {"38 Fudge Lane",1390.7,-1507.8,58.4},
        {"36 Fudge Lane",1379.5,-1515.4,58.0},
        {"34 Fudge Lane",1338.2,-1525.0,54.4},
        {"32 Fudge Lane",1315.9,-1526.8,51.8},
        {"30 Fudge Lane",1230.7,-1591.0,53.8},
        {"28 Fudge Lane",1210.9,-1606.8,50.7},
        {"26 Fudge Lane",1193.3,-1622.9,45.2},
        {"Del Perro Heights",-1442.2,-546.1,34.7},
        {"0601 Alta St",124.5,64.8,79.74},
        {"0602 Alta St",112.25,56.62,73.51},
        {"0703 - 0706 Alta St",198.5,64.1,87.9},
        {"0707 Alta St",199.7,36.1,83.7},
        {"0708 Alta St",173.8,10.5,73.4},
        {"1144 Alta St",64.09,-81.33,66.7},
        {"1145 Alta St",74.94,-107.3,58.19},
        {"2130 Alta Place",173.9,-89.0,72.8},
        {"2154 Alta Place",156.9,-117.0,62.4},
        {"Vista Del Mar Apartments",-1029.53,-1505.1,4.9},
        {"122 South Rockford Dr",-813.13,-981.2,14.14},
        {"2057 Vespucci Blvd",-662.52,-854.18,24.46},
        {"1115 Boulevard Del Perro",-1598.22,-421.69,41.41},
        {"Eclipse Towers",-773.88,311.63,85.7},
        {"Integrity Tower",267.18,-642.04,42.02},
        {"3 Alta St",-261.18,-973.53,31.22},
        {"0605 Spanish Ave",3.6,36.3,71.5},
        {"1041 Spanish Ave",-262.2,99.0,69.3},
        {"1043 Spanish Ave",-332.6,98.9,71.2},
        {"1150 Spanish Ave",235.62,-108.02,74.35},
        {"1161 Spanish Ave",314.31,-128.14,69.98},
        {"1160 Spanish Ave",352.91,-141.05,66.69},
        {"1562 Spanish Ave",-150.9,123.4,70.2},
        {"1563 San Vitus Ave",-198.4,140.8,70.2},
        {"The Royale",-197.46,86.8,69.75},
        {"Eclipse Lodge Apartments",-273.24,28.41,54.75},
        {"Vespucci Canals",-1061.2,-944.7,2.2},
        {"Vespucci Canals",-1066.0,-1051.2,6.4},
        {"Elgin House",-36.1,170.8,95.0},
        {"Elgin House",-70.6,141.6,81.9},
        {"Richards Majestic Apartments",-937.5,-380.4,39.0},
        {"Apartment, R. Lowenstein Blvd",470.8,-1568.9,29.3},
        {"0604 Las Lagunas Blvd",12.0,84.2,78.4},
        {"0605 Laguna Place",-97.3,-12.9,66.4},
        {"922 Las Lagunas Blvd",-95.9,-35.2,62.2},
        {"926 Las Lagunas Blvd",-76.4,2.1,70.2},
        {"2143 Las Lagunas Blvd",-42.0,-58.5,63.5},
        {"2142 Las Lagunas Blvd",-26.4,-21.0,73.2},
        {"2141 Las Lagunas Blvd",-21.6,-10.3,71.1},
        {"1162 Power St",285.2,-160.3,64.6},
        {"1156 Power St",234.1,-145.3,63.8},
        {"1155 Power St",225.0,-161.0,59.1},
        {"Castillo Apartments, Power St",354.3,29.4,91.3},
        {"0702 Power St",284.2,30.9,88.5},
        {"0701 Power St",254.8,25.8,84.0},
        {"Apartment Building, Marathon Ave",-1160.5,-388.5,36.6},
        {"Apartment Building",-604.3,-782.7,25.0},
        {"Apartment Building",-551.9,-811.1,30.7},
        {"Apartment Building",-831.0,-861.3,20.7},
        {"1068 Ginger Street",-766.2,-917.1,21.3},
        {"Sunshine Apartments",-729.9,-879.8,22.7},
        {"Dream Tower",-762.9,-754.3,27.9},
        {"Apartment, Lindsay Circus",-741.8,-981.5,17.1},
        {"Apartment, Lindsay Circus",-668.0,-970.9,22.3},
        {"Apartment, Hawick Ave",-353.6,16.1,47.9},
        {"Weazel Plaza Apartments",-916.1,-452.2,39.6},
        {"Apartment, Abe Milton Pkwy",-417.0,-187.4,37.5},
        {"Apartment, Abe Milton Pkwy",-449.1,-132.7,39.1},
        {"0069 Cougar Ave",-1534.0,-326.7,47.9},
        {"Apartment, Cougar Ave",-1532.6,-275.9,49.7},
        {"Residence, Cougar Ave",-1622.4,-380.1,43.7},
        {"Residence, Cougar Ave",-1642.6,-412.0,42.1},
        {"Residence, Cougar Ave",-1667.2,-441.5,40.4},
        {"Apartment, Palomino Ave",-696.5,-1038.1,16.1},
        {"Vespucci Canals",-964.7,-894.3,2.2},
        {"Vespucci Canals",-933.8,-939.3,2.1},
        {"Vespucci Canals",-868.2,-1103.9,6.4},
        {"Apartment, Goma Street",-1142.2,-1462.8,4.6},
        {"Apartment, Goma Street",-1116.1,-1485.6,4.7},
        {"Apartment, Goma Street",-1145.7,-1465.9,7.7},
        {"Apartment, Magellan Avenue",-1108.8,-1527.4,6.8},
        {"Apartment, Magellan Avenue",-1059.0,-1657.2,4.7},
        {"Apartment, Magellan Avenue",-1078.6,-1616.5,4.4},
        {"Apartment, Magellan Avenue",-1093.8,-1608.1,8.5},
        {"1 Barbareno Rd",-3190.34,1297.37,19.07},
        {"2 Barbareno Rd",-3186.28,1273.3,12.93},
        {"3 Barbareno Rd",-3194.51,1230.73,10.05},
        {"4 Barbareno Rd",-3205.32,1198.95,9.54},
        {"5 Barbareno Rd",-3205.7,1186.27,9.66},
        {"6 Barbareno Rd",-3198.94,1164.24,9.65},
        {"7 Barbareno Rd",-3204.1,1151.96,9.65},
        {"8 Barbareno Rd",-3209.43,1146.02,9.9},
        {"9 Barbareno Rd",-3224.81,1113.62,10.58},
        {"10 Barbareno Rd",-3231.81,1079.29,10.84},
        {"11 Barbareno Rd",-3232.38,1067.4,11.02},
        {"12 Barbareno Rd",-3253.59,1042.83,11.76},
        {"14 Barbareno Rd",-3237.3,952.97,13.14},
        {"15 Barbareno Rd",-3232.34,934.62,13.8},
        {"16 Barbareno Rd",-3228.25,927.8,13.97},
        {"17 Barbareno Rd",-3218.1,912.81,13.99},
        {"4401 Procopio Dr",-302.6,6327.3,32.9},
        {"4584 Procopio Dr",-106.3,6529.9,29.9},
        {"1893 Grapeseed Avenue",1663.1,4776.2,42.0},
        {"1891 Grapeseed Avenue",1664.2,4739.8,42.0},
        {"1889 Grapeseed Avenue",1683.2,4689.6,43.1},
        {"1887 Grapeseed Avenue",1673.8,4658.4,43.4},
        {"1886 Grapeseed Avenue",1725.1,4642.4,43.9},
        {"1888 Grapeseed Avenue",1718.7,4677.4,43.7},
    } end)()
    -- Jarak order (meter, garis lurus)
    local PICKUP_MAX_DIST = 2000.0   -- titik jemput paling jauh dari pemain
    local TRIP_MIN_DIST   = 300.0    -- jarak antar paling dekat
    local TRIP_MAX_DIST   = 3000.0   -- jarak antar paling jauh
    -- Model ped penumpang (random tiap order)
    local PASSENGER_MODELS = {
        "a_m_y_business_01", "a_f_y_business_01", "a_m_y_hipster_01", "a_f_y_hipster_01",
        "a_m_y_skater_01",   "a_f_y_tourist_01",  "a_m_y_beach_01",   "a_f_y_beach_01",
    }
    -- Penumpang baru di-spawn kalau pemain sudah sedekat ini dari titik jemput
    -- (supaya area sudah ter-stream & tidak spawn jauh di tempat yang belum loaded).
    local PASSENGER_SPAWN_DIST = 150.0
    -- Penumpang menunggu & turun DEKAT JALAN RAYA. Begitu pemain sudah dalam
    -- PASSENGER_SPAWN_DIST dari sebuah titik (jemput/tujuan), script mencari jalan
    -- terdekat dengan IS_POINT_ON_ROAD (native sederhana, TANPA parameter pointer),
    -- lalu menaruh titiknya ROADSIDE_OFFSET meter dari jalan ke arah lokasi aslinya.
    -- Titik yang sudah pas di pinggir jalan tidak digeser; kalau kamu sudah set
    -- koordinat manual yang benar, tambahkan `fixed = true` di entry LOCATIONS
    -- supaya tidak diutak-atik.
    local ROADSIDE_SNAP       = true
    local ROADSIDE_OFFSET     = 4.5   -- jarak titik dari jalan (m)
    local ROADSIDE_MAX_SEARCH = 60.0  -- radius maksimum pencarian jalan (m)
    local PICKUP_RADIUS  = 7.0   -- jarak dari titik jemput supaya penumpang naik
    local DROPOFF_RADIUS = 7.0   -- jarak dari tujuan supaya penumpang turun
    local STOP_SPEED     = 2.5   -- motor harus pelan (m/s) buat naik/turunin penumpang
    local PASSENGER_SEAT = 0     -- kursi belakang motor
    local FIRST_ORDER_DELAY = { 4000, 8000 }   -- jeda (ms) order pertama setelah ON DUTY
    local NEXT_ORDER_DELAY  = { 8000, 15000 }  -- jeda (ms) order berikutnya
    local FARE_BASE     = 25   -- tarif dasar
    local FARE_PER_100M = 8    -- tambahan tarif per 100 meter jarak lurus
    ----------------------------------------------------------------
    -- KONFIGURASI ORDER MAKANAN
    ----------------------------------------------------------------
    -- Peluang (0.0 - 1.0) sebuah order baru berupa antar makanan; sisanya
    -- antar penumpang. 0.0 = tidak pernah ada order makanan, 1.0 = selalu makanan.
    local FOOD_ORDER_CHANCE = 0.4
    -- Titik ambil makanan. fixed = true supaya koordinat tidak digeser ke jalan.
    local FOOD_PICKUP = {
        name = "Warung Makan",
        x = -2840.57031, y = 6.54570436, z = 16.0931854, h = 0.0,
        fixed = true,
    }
    local FOOD_PICKUP_RADIUS  = 5.0     -- jarak dari titik ambil makanan
    local FOOD_PICKUP_TIME_MS = 2000    -- lama "mengambil makanan" (harus berhenti)
    local FOOD_FARE_BASE      = 30      -- tarif dasar order makanan
    local FOOD_FARE_PER_100M  = 6       -- tambahan per 100 m jarak lurus (resto -> tujuan)
    -- Tujuan order makanan = RUMAH WARGA. Titik di bawah adalah koordinat PINTU DEPAN
    -- rumah (posisi pintu properti GTA V). Pemain harus TURUN dari motor, jalan kaki
    -- ke depan pintu, lalu berdiri sebentar (mengetuk pintu) baru makanan diterima.
    -- Tambah rumah baru = tambah satu baris (berdiri di depan pintu, baca X/Y/Z dari
    -- teks DEBUG_HEADING). Titik ini TIDAK digeser ke pinggir jalan.
    local FOOD_DOOR_RADIUS    = 2.5     -- jarak dari pintu supaya dianggap "di depan pintu"
    local FOOD_DOOR_WAIT_MS   = 2500    -- lama berdiri mengetuk pintu sebelum makanan diterima
    local FOOD_WALK_HINT_DIST = 35.0    -- dalam jarak ini muncul petunjuk "turun & jalan kaki"
    local FOOD_HOUSES = {
        { name = "Rumah Forum Dr 23", x = -14.034, y = -1442.1, z = 31.101 },
        { name = "Rumah Forum Dr 24", x = -1.86447, y = -1442.46, z = 30.9631 },
        { name = "Rumah Forum Dr 25", x = 16.7752, y = -1443.91, z = 30.9493 },
        { name = "Rumah Forum Dr 22", x = -32.486, y = -1446.49, z = 31.8914 },
        { name = "Rumah Forum Dr 21", x = -45.7731, y = -1445.58, z = 32.4296 },
        { name = "Rumah Forum Dr 20", x = -64.3712, y = -1449.39, z = 32.5249 },
        { name = "Rumah Grove St", x = -50.4467, y = -1783.48, z = 28.3008 },
        { name = "Rumah Grove St 2", x = -42.1074, y = -1792.6, z = 27.8282 },
        { name = "Rumah Grove St 3", x = -33.8026, y = -1847.25, z = 26.1935 },
        { name = "Rumah Grove St 4", x = -20.8216, y = -1858.63, z = 25.4087 },
        { name = "Rumah Grove St 5", x = -5.07985, y = -1872.04, z = 24.151 },
        { name = "Rumah Grove St 6", x = 5.10653, y = -1884.2, z = 23.6973 },
        { name = "Rumah Grove St 8", x = 23.1462, y = -1896.66, z = 22.9659 },
        { name = "Rumah Grove St 10", x = 39.3418, y = -1911.75, z = 21.9535 },
        { name = "Rumah Grove St 13", x = 56.5978, y = -1922.63, z = 21.9111 },
        { name = "Rumah Grove St 14", x = 72.2734, y = -1938.85, z = 21.3691 },
        { name = "Rumah Grove St 16", x = 85.773, y = -1959.6, z = 21.1217 },
        { name = "Rumah Grove St 17", x = 101.07, y = -1912.3, z = 21.4074 },
        { name = "Rumah Grove St 19", x = 126.65, y = -1929.7, z = 21.3824 },
        { name = "Rumah Roy Lowenstein Blvd 2", x = 148.963, y = -1960.61, z = 19.4589 },
        { name = "Rumah Roy Lowenstein Blvd 4", x = 179.091, y = -1924.21, z = 21.371 },
        { name = "Rumah Jamestown St", x = 236.138, y = -2045.93, z = 18.38 },
        { name = "Rumah Jamestown St 3", x = 256.529, y = -2023.6, z = 19.2663 },
        { name = "Rumah Jamestown St 6", x = 291.425, y = -1980.36, z = 21.6005 },
        { name = "Rumah Jamestown St 8", x = 296.067, y = -1971.83, z = 22.9008 },
        { name = "Rumah West Mirror Drive 3", x = 861.661, y = -583.442, z = 58.1565 },
        { name = "Rumah West Mirror Drive 6", x = 886.757, y = -608.177, z = 58.4451 },
        { name = "Rumah West Mirror Drive 8", x = 903.081, y = -615.587, z = 58.4533 },
        { name = "Rumah Nikola Ave", x = 919.916, y = -569.878, z = 58.3664 },
    }
    -- Kantong keresek (shopping bag) di tangan kanan. Model dicoba berurutan,
    -- yang pertama ada di game dipakai.
    local FOOD_BAG_MODELS = { "prop_paper_bag_01", "prop_carrier_bag_01", "prop_paper_bag_small" }
    local FOOD_BAG_BONE   = 28422                                  -- PH_R_HAND (tangan kanan)
    local FOOD_BAG_POS    = { x = 0.29, y = 0.0,    z = -0.02 }    -- geser posisi di tangan
    local FOOD_BAG_ROT    = { x = 90.0, y = -100.0, z = 0.0 }     -- putar kantong
    local FOOD_BAG_ROT_ORDER = 2                                   -- urutan rotasi (kalau miring aneh coba 2)
    -- Gaya jalan membawa koper (tangan menjinjing) selama makanan dipegang.
    -- Alternatif: "move_m@bag" (jalan bawa tas). nil = tanpa animasi jalan.
    local FOOD_CARRY_CLIPSET = "MOVE_P_M_ONE_BRIEFCASE"
    ----------------------------------------------------------------
    -- STATE
    ----------------------------------------------------------------
    local state = {
        onDuty     = false,
        bike            = 0,     -- handle motor yang lagi aktif
        jobPhase        = "none", -- none | waiting | pickup | ride
        jobNextAt       = 0,      -- GET_GAME_TIMER kapan order berikutnya masuk
        order           = nil,    -- { pickup=, dest=, fare= }
        passenger       = 0,      -- handle ped penumpang yang aktif
        passengerModelName = nil,
        passengerPending   = false,
        passengerReqAt     = 0,
        passengerHideAt    = 0,   -- kapan penumpang yang sudah turun disembunyikan
        pedCache        = {},     -- [namaModel] = handle ped, dipakai ulang (tidak pernah dihapus)
        boardAttempts   = 0,
        jobBlip         = nil,
        totalEarned     = 0,
        bikeCache       = {},    -- [namaModel] = handle, dipakai ulang (tidak pernah dihapus)
        bikePending     = false, -- lagi nunggu model loaded buat spawn
        bikeModelName   = nil,
        bikeRequestedAt = 0,
        bikeWaterSince  = 0,     -- kapan motor mulai terendam air (0 = tidak terendam)
        savedOutfit = nil, -- { model, drawable, texture, palette } baju sebelum ON DUTY
        outfitHashes = nil, -- { [hash model] = { name=, drawable= } }, diisi lazy
        -- order makanan
        bag          = 0,     -- handle prop kantong (dibuat sekali, dipakai ulang)
        bagPending   = false, -- lagi nunggu model kantong loaded
        bagModelIdx  = 1,     -- indeks FOOD_BAG_MODELS yang sedang dicoba
        bagReqAt     = 0,
        bagFailed    = false, -- semua model kantong gagal -> order tetap jalan tanpa prop
        bagHeld      = false, -- kantong sedang dipegang pemain
        bagOwner     = 0,     -- ped yang memegang kantong
        foodTakeAt   = 0,     -- kapan proses "mengambil makanan" selesai
        foodDoorAt   = 0,     -- kapan "mengetuk pintu" selesai (0 = belum mulai)
        carryPed     = 0,     -- ped yang sudah diberi gaya jalan bawa koper
        carryReqAt   = 0,
        carryFailed  = false, -- clipset gagal dimuat -> tanpa animasi
        carryInVeh   = false,
        dutyBlipColour = -1, -- warna blip pangkalan yang sedang terpasang (-1 = belum diatur)
        dutyBlipTryAt  = 0,  -- throttle percobaan bikin blip kalau gagal
        errorCount = 0,
        lastErr    = nil,
        lastErrAt  = 0,
    }
    ----------------------------------------------------------------
    -- MICHAEL / UNIFORM
    ----------------------------------------------------------------
    -- Bangun tabel hash model -> drawable dari OJEK_OUTFITS (sekali saja).
    local function getOutfitHashes()
        if not state.outfitHashes then
            local t, count = {}, 0
            for modelName, drawable in pairs(OJEK_OUTFITS) do
                local h = ncall("GET_HASH_KEY", modelName)
                if type(h) == "number" and h ~= 0 then
                    t[h] = { name = modelName, drawable = drawable }
                    count = count + 1
                end
            end
            if count > 0 then state.outfitHashes = t end
        end
        return state.outfitHashes
    end
    -- Return: hash model, data outfit ({name, drawable}) kalau ped adalah
    -- Michael / Franklin / Trevor; kalau bukan return hash saja & nil.
    local function getPlayableOutfit(pedEntity)
        local model = ncall("GET_ENTITY_MODEL", pedEntity)
        local hashes = getOutfitHashes()
        if not (model and hashes) then return model, nil end
        return model, hashes[model]
    end
    local function applyOjekUniform(pedEntity)
        local model, outfit = getPlayableOutfit(pedEntity)
        if DEBUG_OJEK then
            notify("~b~[Ojek][debug] model=" .. tostring(model)
                .. " karakter=" .. tostring(outfit and outfit.name or "bukan story mode"))
        end
        if not outfit then
            if DEBUG_OJEK then
                notify("~r~[Ojek][debug] Bukan Michael/Franklin/Trevor (atau hash gagal dibaca) -> baju tidak diganti")
            end
            return
        end
        if not N.SET_PED_COMPONENT_VARIATION then
            notify("~r~[Ojek] Native SET_PED_COMPONENT_VARIATION tidak tersedia")
            return
        end
        -- Simpan baju yang sedang dipakai SEBELUM diganti, buat dikembalikan pas OFF DUTY
        if not state.savedOutfit then
            local dr = ncall("GET_PED_DRAWABLE_VARIATION", pedEntity, UPPER_BODY_COMPONENT)
            local tx = ncall("GET_PED_TEXTURE_VARIATION", pedEntity, UPPER_BODY_COMPONENT)
            local pl = ncall("GET_PED_PALETTE_VARIATION", pedEntity, UPPER_BODY_COMPONENT)
            if type(dr) == "number" then
                state.savedOutfit = { model = model, drawable = dr, texture = tx or 0, palette = pl or 0 }
                if DEBUG_OJEK then
                    notify("~b~[Ojek][debug] Baju lama disimpan: drawable " .. dr .. " tex " .. tostring(tx or 0))
                end
            end
        end
        ncall("SET_PED_COMPONENT_VARIATION", pedEntity,
            UPPER_BODY_COMPONENT, outfit.drawable, UPPER_BODY_TEXTURE, 0)
        if DEBUG_OJEK then
            local valid = ncall("IS_PED_COMPONENT_VARIATION_VALID", pedEntity,
                UPPER_BODY_COMPONENT, outfit.drawable, UPPER_BODY_TEXTURE)
            notify("~g~[Ojek][debug] SET component " .. UPPER_BODY_COMPONENT .. " -> drawable "
                .. outfit.drawable .. " (valid=" .. tostring(valid) .. ")")
        end
    end
    local function restoreDefaultUniform(pedEntity)
        local saved = state.savedOutfit
        if not saved then return end
        state.savedOutfit = nil
        -- Kembalikan hanya kalau ped saat ini masih karakter yang sama
        -- (kalau pemain sudah ganti karakter, baju lama karakter lain jangan dipasang).
        local model, outfit = getPlayableOutfit(pedEntity)
        if outfit and model == saved.model then
            ncall("SET_PED_COMPONENT_VARIATION", pedEntity,
                UPPER_BODY_COMPONENT, saved.drawable, saved.texture, saved.palette)
            if DEBUG_OJEK then
                notify("~g~[Ojek][debug] Baju lama dikembalikan: drawable " .. saved.drawable)
            end
        end
    end
    ----------------------------------------------------------------
    -- MOTOR RANDOM
    ----------------------------------------------------------------
    -- Pola non-blocking seperti ensurePickupProp() di Gacoan:
    -- REQUEST_MODEL -> cek HAS_MODEL_LOADED tiap tick -> CREATE_VEHICLE.
    -- TIDAK ada DELETE_ENTITY (rawan crash di Velora).
    local function now()
        return ncall("GET_GAME_TIMER") or 0
    end
    local function startBikeSpawn()
        math.randomseed(now())
        state.bikeModelName   = BIKE_MODELS[math.random(#BIKE_MODELS)]
        state.bikeRequestedAt = 0
        state.bikePending     = true
        if DEBUG_OJEK then
            notify("~b~[Ojek][debug] Motor terpilih: " .. state.bikeModelName)
        end
    end
    local function computeBikeSpawn(pedEntity)
        if BIKE_SPAWN then
            return BIKE_SPAWN.x, BIKE_SPAWN.y, BIKE_SPAWN.z, BIKE_SPAWN.heading or 0.0
        end
        local px, py, pz = getCoords(pedEntity)
        if not px then return nil end
        local heading = ncall("GET_ENTITY_HEADING", pedEntity) or 0.0
        local rad = math.rad(heading)
        -- heading GTA: 0 = utara (+Y), bertambah berlawanan arah jarum jam
        local fwdX, fwdY = -math.sin(rad), math.cos(rad)
        return px + fwdX * BIKE_FORWARD, py + fwdY * BIKE_FORWARD, pz, heading
    end
    local function updateBikeSpawn(pedEntity)
        if not state.bikePending then return end
        -- Pakai ulang motor model ini kalau sudah pernah dibuat (cuma tinggal
        -- ditampilkan lagi) -- tidak perlu CREATE_VEHICLE baru.
        local cached = state.bikeCache[state.bikeModelName]
        if cached then
            local stillExists = true
            if N.DOES_ENTITY_EXIST then
                stillExists = truthy(ncall("DOES_ENTITY_EXIST", cached))
            end
            if stillExists then
                local x, y, z, heading = computeBikeSpawn(pedEntity)
                if not x then return end
                ncall("SET_ENTITY_COORDS", cached, x, y, z, false, false, false, true)
                ncall("SET_ENTITY_HEADING", cached, heading)
                ncall("SET_ENTITY_VISIBLE", cached, true)
                ncall("SET_ENTITY_COLLISION", cached, true, true)
                ncall("FREEZE_ENTITY_POSITION", cached, false)
                ncall("SET_VEHICLE_FIXED", cached)
                ncall("SET_VEHICLE_ON_GROUND_PROPERLY", cached)
                state.bike = cached
                state.bikePending = false
                if BIKE_AUTO_MOUNT then
                    ncall("SET_PED_INTO_VEHICLE", pedEntity, cached, -1)
                end
                notify("~g~[Ojek] Motor " .. state.bikeModelName .. " siap!")
                return
            end
            state.bikeCache[state.bikeModelName] = nil -- sudah hilang; buat ulang di bawah
        end
        if not (N.CREATE_VEHICLE and N.REQUEST_MODEL and N.HAS_MODEL_LOADED) then
            notify("~r~[Ojek] Native CREATE_VEHICLE/REQUEST_MODEL/HAS_MODEL_LOADED tidak tersedia")
            state.bikePending = false
            return
        end
        local hash = ncall("GET_HASH_KEY", state.bikeModelName)
        if type(hash) ~= "number" or hash == 0 then
            notify("~r~[Ojek] Hash model gagal: " .. tostring(state.bikeModelName))
            state.bikePending = false
            return
        end
        if state.bikeRequestedAt == 0 then
            ncall("REQUEST_MODEL", hash)
            state.bikeRequestedAt = now()
        end
        if not truthy(ncall("HAS_MODEL_LOADED", hash)) then
            if now() - state.bikeRequestedAt > BIKE_LOAD_TIMEOUT_MS then
                notify("~r~[Ojek] Model " .. state.bikeModelName .. " gagal loaded (mungkin tidak ada di game)")
                ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hash)
                state.bikePending = false
            end
            return -- coba lagi tick berikutnya
        end
        local x, y, z, heading = computeBikeSpawn(pedEntity)
        if not x then return end
        local veh = ncall("CREATE_VEHICLE", hash, x, y, z, heading, false, false, false)
        if type(veh) ~= "number" or veh == 0 then
            notify("~r~[Ojek] CREATE_VEHICLE gagal untuk " .. state.bikeModelName)
            ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hash)
            state.bikePending = false
            return
        end
        state.bike = veh
        state.bikeCache[state.bikeModelName] = veh
        ncall("SET_VEHICLE_ON_GROUND_PROPERLY", veh)
        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hash)
        state.bikePending = false
        if BIKE_AUTO_MOUNT then
            ncall("SET_PED_INTO_VEHICLE", pedEntity, veh, -1)
        end
        if DEBUG_HEADING then
            local bh = ncall("GET_ENTITY_HEADING", veh)
            notify("~b~[Ojek][debug] Motor spawn, heading motor = " .. tostring(bh))
        end
        notify("~g~[Ojek] Motor " .. state.bikeModelName .. " siap!")
    end
    -- Sama seperti hidePickupProp() di Gacoan: TIDAK DELETE_ENTITY dan TIDAK
    -- SET_VEHICLE_AS_NO_LONGER_NEEDED (native "menghapus/melepas" itulah yang
    -- rawan crash di Velora). Motor cuma disembunyikan, collision dimatikan,
    -- dan dibekukan; handle-nya tetap di bikeCache buat dipakai ulang.
    local function releaseBike()
        state.bikePending = false
        if state.bike == 0 then return end
        local bike = state.bike
        state.bike = 0
        -- Kalau pemain masih duduk di motor, keluarkan dulu supaya dia tidak
        -- ikut invisible/beku bersama motornya.
        local pedEntity = ped()
        if pedEntity and pedEntity ~= 0
            and truthy(ncall("IS_PED_IN_VEHICLE", pedEntity, bike, false)) then
            ncall("CLEAR_PED_TASKS_IMMEDIATELY", pedEntity)
            -- Cadangan: kalau masih di dalam motor, pindahkan ke samping motor.
            if truthy(ncall("IS_PED_IN_VEHICLE", pedEntity, bike, false)) then
                local bx, by, bz = getCoords(bike)
                if bx then
                    ncall("SET_ENTITY_COORDS", pedEntity, bx + 1.5, by, bz, false, false, false, true)
                end
            end
        end
        ncall("SET_ENTITY_VISIBLE", bike, false)
        ncall("SET_ENTITY_COLLISION", bike, false, false)
        ncall("FREEZE_ENTITY_POSITION", bike, true)
    end
    ----------------------------------------------------------------
    -- ORDER PENUMPANG
    ----------------------------------------------------------------
    -- Alur: ON DUTY -> jeda -> notif pesanan + blip/rute ke titik jemput ->
    -- berhenti dekat penumpang (naik motor sendiri) -> penumpang naik, blip
    -- pindah ke tujuan -> berhenti di tujuan -> penumpang turun, dapat tarif ->
    -- jeda -> pesanan berikutnya, sampai OFF DUTY.
    -- Pola aman Gacoan: blip & ped dibuat sekali lalu cuma disembunyikan/dipakai
    -- ulang, TIDAK pernah REMOVE_BLIP / DELETE_ENTITY.
    -- Notif jejak langkah (sekali per langkah per order) -- kalau game crash,
    -- notif terakhir yang sempat muncul menunjukkan langkah mana penyebabnya.
    local function crumb(key, msg)
        if not DEBUG_OJEK then return end
        state.crumbs = state.crumbs or {}
        if state.crumbs[key] then return end
        state.crumbs[key] = true
        notify("~o~[Ojek][langkah] " .. msg)
    end
    local function randRange(r)
        return math.random(r[1], r[2])
    end
    local function drawPrompt(msg)
        if N.DRAW_RECT then
            ncall("DRAW_RECT", 0.5, 0.93, 0.5, 0.05, 0, 0, 0, 180)
        end
        if not (N.BEGIN_TEXT_COMMAND_DISPLAY_TEXT and N.END_TEXT_COMMAND_DISPLAY_TEXT) then return end
        ncall("SET_TEXT_FONT", 0)
        ncall("SET_TEXT_SCALE", 0.36, 0.36)
        ncall("SET_TEXT_COLOUR", 255, 220, 80, 255)
        ncall("SET_TEXT_OUTLINE")
        ncall("SET_TEXT_CENTRE", true)
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", tostring(msg))
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", 0.5, 0.91)
    end
    local function drawJobMarker(x, y, z, r, g, b, size)
        if not N.DRAW_MARKER then return end
        size = size or 3.0
        ncall(
            "DRAW_MARKER", 1,
            x, y, z - 1.0,
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            size, size, 1.0,
            r, g, b, 150,
            false, false, 2, false, nil, nil, false
        )
    end
    -- Hubungkan ke sistem uangmu: isi Ojek.onPay = function(amount) ... end
    -- (mis. tambah cash pemain). Kalau tidak diisi, cuma dicatat di totalEarned.
    local function payPlayer(amount)
        state.totalEarned = state.totalEarned + amount
        if type(Ojek.onPay) == "function" then
            pcall(Ojek.onPay, amount)
        end
    end
    -- Satu blip dipakai ulang buat titik jemput & tujuan (pindah koordinat +
    -- ganti warna), disembunyikan pakai alpha 0 -- tidak pernah REMOVE_BLIP.
    local function showJobBlip(x, y, z, colour)
        if not N.ADD_BLIP_FOR_COORD then return end
        if state.jobBlip and N.DOES_BLIP_EXIST
            and not truthy(ncall("DOES_BLIP_EXIST", state.jobBlip)) then
            state.jobBlip = nil
        end
        if not state.jobBlip then
            local b = ncall("ADD_BLIP_FOR_COORD", x, y, z)
            if not b then return end
            ncall("SET_BLIP_SPRITE", b, 1)
            state.jobBlip = b
        else
            ncall("SET_BLIP_COORDS", state.jobBlip, x, y, z)
        end
        ncall("SET_BLIP_COLOUR", state.jobBlip, colour)
        ncall("SET_BLIP_ALPHA", state.jobBlip, 255)
        ncall("SET_BLIP_ROUTE", state.jobBlip, true)
    end
    local function hideJobBlip()
        if not state.jobBlip then return end
        ncall("SET_BLIP_ALPHA", state.jobBlip, 0)
        ncall("SET_BLIP_ROUTE", state.jobBlip, false)
    end
    ----------------------------------------------------------------
    -- KANTONG MAKANAN (order makanan)
    ----------------------------------------------------------------
    -- Pola sama seperti motor: model diminta non-blocking, prop dibuat sekali,
    -- lalu cuma disembunyikan (SET_ENTITY_VISIBLE false) -- TIDAK DELETE_ENTITY.
    local function bagExists()
        if state.bag == 0 then return false end
        if N.DOES_ENTITY_EXIST and not truthy(ncall("DOES_ENTITY_EXIST", state.bag)) then
            state.bag = 0
            return false
        end
        return true
    end
    -- Minta kantong disiapkan (dipanggil saat order makanan dibuat).
    local function startBagLoad()
        if state.bagFailed or bagExists() then return end
        state.bagPending = true
        state.bagReqAt   = 0
    end
    local function updateBagSpawn(pedEntity)
        if not state.bagPending then return end
        if bagExists() then
            state.bagPending = false
            return
        end
        if not (N.CREATE_OBJECT and N.REQUEST_MODEL and N.HAS_MODEL_LOADED) then
            state.bagPending, state.bagFailed = false, true
            notify("~r~[Ojek] Native CREATE_OBJECT tidak tersedia -> makanan tanpa kantong")
            return
        end
        local name = FOOD_BAG_MODELS[state.bagModelIdx]
        if not name then
            state.bagPending, state.bagFailed = false, true
            notify("~r~[Ojek] Semua model kantong gagal -> makanan tanpa kantong")
            return
        end
        local hash = ncall("GET_HASH_KEY", name)
        local invalid = type(hash) ~= "number" or hash == 0
            or (N.IS_MODEL_IN_CDIMAGE and not truthy(ncall("IS_MODEL_IN_CDIMAGE", hash)))
        if invalid then
            if DEBUG_OJEK then notify("~r~[Ojek][debug] Model kantong tidak ada: " .. name) end
            state.bagModelIdx = state.bagModelIdx + 1
            state.bagReqAt    = 0
            return
        end
        if state.bagReqAt == 0 then
            ncall("REQUEST_MODEL", hash)
            state.bagReqAt = now()
        end
        if not truthy(ncall("HAS_MODEL_LOADED", hash)) then
            if now() - state.bagReqAt > BIKE_LOAD_TIMEOUT_MS then
                ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hash)
                state.bagModelIdx = state.bagModelIdx + 1
                state.bagReqAt    = 0
            end
            return
        end
        local px, py, pz = getCoords(pedEntity)
        if not px then return end
        local obj = ncall("CREATE_OBJECT", hash, px, py, pz + 0.5, false, false, false)
        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hash)
        if type(obj) ~= "number" or obj == 0 then
            state.bagModelIdx = state.bagModelIdx + 1
            state.bagReqAt    = 0
            return
        end
        ncall("SET_ENTITY_COLLISION", obj, false, false)
        ncall("SET_ENTITY_VISIBLE", obj, false)
        state.bag        = obj
        state.bagPending = false
        if DEBUG_OJEK then notify("~g~[Ojek][debug] Kantong siap: " .. name) end
    end
    -- Pasang kantong ke tangan kanan pemain. Return true kalau berhasil.
    local function attachFoodBag(pedEntity)
        if not bagExists() then
            if DEBUG_OJEK then notify("~r~[Ojek][debug] Kantong belum ada (prop gagal dibuat)") end
            return false
        end
        local bag  = state.bag
        local bone = ncall("GET_PED_BONE_INDEX", pedEntity, FOOD_BAG_BONE)
        if type(bone) ~= "number" or bone < 0 then
            if DEBUG_OJEK then notify("~r~[Ojek][debug] Bone tangan tidak ketemu: " .. tostring(bone)) end
            return false
        end
        ncall("FREEZE_ENTITY_POSITION", bag, false)
        ncall("SET_ENTITY_COLLISION", bag, false, false)
        ncall("ATTACH_ENTITY_TO_ENTITY", bag, pedEntity, bone,
            FOOD_BAG_POS.x, FOOD_BAG_POS.y, FOOD_BAG_POS.z,
            FOOD_BAG_ROT.x, FOOD_BAG_ROT.y, FOOD_BAG_ROT.z,
            true, true, false, true, FOOD_BAG_ROT_ORDER, true)
        ncall("SET_ENTITY_VISIBLE", bag, true)
        state.bagHeld  = true
        state.bagOwner = pedEntity
        if DEBUG_OJEK and N.IS_ENTITY_ATTACHED_TO_ENTITY then
            local ok = truthy(ncall("IS_ENTITY_ATTACHED_TO_ENTITY", bag, pedEntity))
            notify((ok and "~g~" or "~r~") .. "[Ojek][debug] Kantong menempel di tangan: " .. tostring(ok)
                .. " (bone " .. tostring(bone) .. ")")
        end
        return true
    end
    -- Gaya jalan membawa koper. Dipanggil tiap tick selagi kantong dipegang;
    -- request clipset non-blocking (dicek tiap tick sampai loaded).
    local function applyCarryAnim(pedEntity)
        if not FOOD_CARRY_CLIPSET or state.carryFailed or state.carryPed == pedEntity then return end
        if not (N.REQUEST_ANIM_SET and N.HAS_ANIM_SET_LOADED and N.SET_PED_MOVEMENT_CLIPSET) then
            state.carryFailed = true
            notify("~r~[Ojek] Native anim set tidak tersedia -> tanpa animasi bawa koper")
            return
        end
        if state.carryReqAt == 0 then
            ncall("REQUEST_ANIM_SET", FOOD_CARRY_CLIPSET)
            state.carryReqAt = now()
        end
        if not truthy(ncall("HAS_ANIM_SET_LOADED", FOOD_CARRY_CLIPSET)) then
            if now() - state.carryReqAt > BIKE_LOAD_TIMEOUT_MS then
                state.carryFailed = true
                notify("~r~[Ojek] Clipset " .. FOOD_CARRY_CLIPSET .. " gagal loaded -> tanpa animasi bawa koper")
            end
            return
        end
        ncall("SET_PED_MOVEMENT_CLIPSET", pedEntity, FOOD_CARRY_CLIPSET, 0.25)
        state.carryPed = pedEntity
        if DEBUG_OJEK then notify("~g~[Ojek][debug] Gaya jalan bawa koper aktif") end
    end
    local function clearCarryAnim()
        local p = state.carryPed
        state.carryPed   = 0
        state.carryReqAt = 0
        state.carryInVeh = false
        if p ~= 0 then
            ncall("RESET_PED_MOVEMENT_CLIPSET", p, 0.25)
        end
    end
    -- Sembunyikan kantong (tetap menempel, tapi tidak kelihatan & tanpa collision)
    -- dan kembalikan gaya jalan normal.
    local function hideFoodBag()
        state.foodTakeAt = 0
        state.foodDoorAt = 0
        state.bagHeld    = false
        clearCarryAnim()
        if state.bag == 0 then return end
        ncall("SET_ENTITY_VISIBLE", state.bag, false)
    end
    -- Dipanggil tiap tick (dari tick()). Selagi kantong dipegang: jaga supaya tetap
    -- menempel ke ped yang sekarang & gaya jalan bawa koper tetap aktif.
    local function maintainFoodBag(pedEntity)
        if not state.bagHeld or not pedEntity or pedEntity == 0 then return end
        -- Pemain ganti karakter -> pindahkan kantong ke ped yang sekarang.
        if state.bagOwner ~= pedEntity then
            clearCarryAnim()
            attachFoodBag(pedEntity)
        end
        -- Setelah turun dari motor, pasang ulang gaya jalan (kadang direset game).
        local inVeh = truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false))
        if state.carryInVeh and not inVeh then state.carryPed = 0 end
        state.carryInVeh = inVeh
        applyCarryAnim(pedEntity)
    end
    -- Sembunyikan penumpang (tidak dihapus). Kalau masih di motor, dikeluarkan dulu.
    local function hidePassenger()
        local p = state.passenger
        state.passenger        = 0
        state.passengerPending = false
        state.passengerHideAt  = 0
        if p == 0 then return end
        if truthy(ncall("IS_PED_IN_ANY_VEHICLE", p, false)) then
            ncall("CLEAR_PED_TASKS_IMMEDIATELY", p)
        end
        ncall("SET_ENTITY_VISIBLE", p, false)
        ncall("SET_ENTITY_COLLISION", p, false, false)
        ncall("FREEZE_ENTITY_POSITION", p, true)
    end
    -- Batalkan order yang lagi jalan lalu tunggu order berikutnya.
    local function cancelOrder(reason)
        hideJobBlip()
        hidePassenger()
        hideFoodBag()
        state.order         = nil
        state.boardAttempts = 0
        state.jobPhase      = "waiting"
        state.jobNextAt     = now() + randRange(NEXT_ORDER_DELAY)
        if reason then
            notify("~r~[Ojek] " .. reason)
        end
    end
    -- Munculkan penumpang di titik jemput (dipanggil tiap tick selagi fase
    -- "pickup" sampai berhasil -- non-blocking seperti spawn motor).
    local function updatePassengerSpawn()
        if not state.passengerPending or not state.order then return end
        local loc  = state.order.pickup
        local name = state.passengerModelName
        crumb("spawn1", "mulai spawn penumpang: " .. tostring(name))
        local cached = state.pedCache[name]
        if cached then
            local exists = true
            if N.DOES_ENTITY_EXIST then
                exists = truthy(ncall("DOES_ENTITY_EXIST", cached))
            end
            if exists then
                ncall("CLEAR_PED_TASKS_IMMEDIATELY", cached)
                ncall("SET_ENTITY_COORDS", cached, loc.x, loc.y, loc.z, false, false, false, true)
                ncall("SET_ENTITY_HEADING", cached, loc.h or 0.0)
                ncall("SET_ENTITY_VISIBLE", cached, true)
                ncall("SET_ENTITY_COLLISION", cached, true, true)
                ncall("FREEZE_ENTITY_POSITION", cached, false)
                state.passenger        = cached
                state.passengerPending = false
                return
            end
            state.pedCache[name] = nil -- sudah hilang; buat ulang di bawah
        end
        if not (N.CREATE_PED and N.REQUEST_MODEL and N.HAS_MODEL_LOADED) then
            state.passengerPending = false
            cancelOrder("Native CREATE_PED/REQUEST_MODEL/HAS_MODEL_LOADED tidak tersedia")
            return
        end
        local hash = ncall("GET_HASH_KEY", name)
        if type(hash) ~= "number" or hash == 0 then
            state.passengerPending = false
            cancelOrder("Hash model penumpang gagal: " .. tostring(name))
            return
        end
        if state.passengerReqAt == 0 then
            ncall("REQUEST_MODEL", hash)
            state.passengerReqAt = now()
        end
        if not truthy(ncall("HAS_MODEL_LOADED", hash)) then
            if now() - state.passengerReqAt > BIKE_LOAD_TIMEOUT_MS then
                ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hash)
                state.passengerPending = false
                cancelOrder("Model penumpang " .. name .. " gagal loaded")
            end
            return
        end
        crumb("spawn2", "model penumpang loaded, CREATE_PED...")
        local ped_ = ncall("CREATE_PED", 4, hash, loc.x, loc.y, loc.z, loc.h or 0.0, false, false)
        if type(ped_) ~= "number" or ped_ == 0 then
            ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hash)
            state.passengerPending = false
            cancelOrder("CREATE_PED gagal untuk " .. name)
            return
        end
        ncall("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", ped_, true)
        ncall("SET_ENTITY_VISIBLE", ped_, true)
        ncall("SET_MODEL_AS_NO_LONGER_NEEDED", hash)
        state.pedCache[name]   = ped_
        state.passenger        = ped_
        state.passengerPending = false
        crumb("spawn3", "CREATE_PED berhasil")
    end
    local function pointOnRoad(x, y, z)
        return truthy(ncall("IS_POINT_ON_ROAD", x, y, z, 0))
    end
    -- Geser titik (jemput/tujuan) ke pinggir jalan raya. Mengembalikan true kalau
    -- koordinatnya berubah. Dipanggil sekali per titik per order (pt.refined).
    local function refinePoint(pt)
        if pt.refined then return false end
        pt.refined = true
        if not ROADSIDE_SNAP or pt.fixed or not N.IS_POINT_ON_ROAD then return false end
        -- Sudah tepat di atas jalan: biarkan (kita tidak tahu arah trotoar).
        if pointOnRoad(pt.x, pt.y, pt.z) then return false end
        -- Cari titik jalan terdekat: lingkaran makin besar, 16 arah tiap lingkaran.
        local fx, fy, fr
        local r = 4.0
        while r <= ROADSIDE_MAX_SEARCH and not fx do
            for k = 0, 15 do
                local a = k * (math.pi / 8)
                local qx, qy = pt.x + math.cos(a) * r, pt.y + math.sin(a) * r
                if pointOnRoad(qx, qy, pt.z) then
                    fx, fy, fr = qx, qy, r
                    break
                end
            end
            r = r + 4.0
        end
        if not fx then
            if DEBUG_OJEK then
                notify("~r~[Ojek][debug] Jalan dekat " .. pt.name .. " tidak ketemu -> koordinat asli")
            end
            return false
        end
        if fr <= ROADSIDE_OFFSET then return false end -- sudah dekat jalan
        -- Dari titik jalan, maju ke arah lokasi asli; ambil jarak pertama yang bukan aspal.
        local dx, dy = (pt.x - fx) / fr, (pt.y - fy) / fr
        local offsets = { ROADSIDE_OFFSET, ROADSIDE_OFFSET + 2.5, ROADSIDE_OFFSET + 5.0 }
        for _, off in ipairs(offsets) do
            if off > fr then break end
            local cx, cy = fx + dx * off, fy + dy * off
            if not pointOnRoad(cx, cy, pt.z) then
                local moved = dist3(pt.x, pt.y, pt.z, cx, cy, pt.z)
                pt.x, pt.y = cx, cy
                if DEBUG_OJEK then
                    notify(string.format("~b~[Ojek][debug] %s digeser ke dekat jalan (%.1f m)", pt.name, moved))
                end
                return true
            end
        end
        return false
    end
    local function copyPoint(loc)
        return { name = loc.name, x = loc.x, y = loc.y, z = loc.z, h = loc.h, fixed = loc.fixed, refined = false }
    end
    -- pilih acak titik yang jaraknya dari (x, y) ada di rentang lo..hi
    local function pickPoint(list, x, y, lo, hi, needDest)
        local ok, any = {}, {}
        for _, l in ipairs(list) do
            if not (needDest and l.noDest) then
                local d = math.sqrt((l.x - x) ^ 2 + (l.y - y) ^ 2)
                if d >= lo and d <= hi then ok[#ok + 1] = l end
                if d >= lo then any[#any + 1] = l end
            end
        end
        if #ok == 0 then ok = (#any > 0) and any or list end
        return ok[math.random(#ok)]
    end
    local extraAdded = false
    local function addExtraPoints()
        if extraAdded then return end
        extraAdded = true
        for _, r in ipairs(EXTRA_POINTS) do
            LOCATIONS[#LOCATIONS + 1] = { name = r[1], x = r[2], y = r[3], z = r[4], h = r[5],
                                          noDest = r[6] == false, fixed = true }
        end
        for _, r in ipairs(EXTRA_HOUSES) do
            FOOD_HOUSES[#FOOD_HOUSES + 1] = { name = r[1], x = r[2], y = r[3], z = r[4] }
        end
    end
    local function playerXY()
        local x, y = getCoords(ncall("PLAYER_PED_ID"))
        return x or DUTY_LOCATION.x, y or DUTY_LOCATION.y
    end
    local function newFoodOrder()
        if #FOOD_HOUSES < 1 then return false end
        local pickup = copyPoint(FOOD_PICKUP)   -- tempat ambil makanan cuma satu
        local dest   = copyPoint(pickPoint(FOOD_HOUSES, pickup.x, pickup.y, TRIP_MIN_DIST, TRIP_MAX_DIST))
        dest.fixed   = true -- koordinat pintu, jangan digeser ke jalan
        local dist   = dist3(pickup.x, pickup.y, pickup.z, dest.x, dest.y, dest.z)
        local fare   = FOOD_FARE_BASE + math.floor(dist / 100.0 * FOOD_FARE_PER_100M)
        state.crumbs        = {}
        state.order         = { kind = "food", pickup = pickup, dest = dest, fare = fare }
        state.foodTakeAt    = 0
        state.foodDoorAt    = 0
        state.carryFailed   = false
        state.boardAttempts = 0
        state.jobPhase      = "pickup"
        startBagLoad() -- siapkan prop kantong dari sekarang
        showJobBlip(pickup.x, pickup.y, pickup.z, 17) -- oranye
        notify("~y~[Ojek] Pesanan MAKANAN masuk! Ambil di " .. pickup.name
            .. " -> antar ke pintu depan " .. dest.name .. " (Rp " .. fare .. ")")
        return true
    end
    local function newOrder()
        addExtraPoints()
        if math.random() < FOOD_ORDER_CHANCE and newFoodOrder() then return end
        local n = #LOCATIONS
        if n < 2 then
            state.jobNextAt = now() + randRange(NEXT_ORDER_DELAY)
            return
        end
        local x, y = playerXY()
        local from = pickPoint(LOCATIONS, x, y, 50.0, PICKUP_MAX_DIST)
        local pickup = copyPoint(from)
        local dest = copyPoint(pickPoint(LOCATIONS, from.x, from.y, TRIP_MIN_DIST, TRIP_MAX_DIST, true))
        local dist = dist3(pickup.x, pickup.y, pickup.z, dest.x, dest.y, dest.z)
        local fare = FARE_BASE + math.floor(dist / 100.0 * FARE_PER_100M)
        state.crumbs             = {}
        state.order              = { kind = "passenger", pickup = pickup, dest = dest, fare = fare }
        state.passengerModelName = PASSENGER_MODELS[math.random(#PASSENGER_MODELS)]
        state.passengerPending   = true
        state.passengerReqAt     = 0
        state.boardAttempts      = 0
        state.jobPhase           = "pickup"
        showJobBlip(pickup.x, pickup.y, pickup.z, 5) -- kuning
        notify("~y~[Ojek] Pesanan masuk! Jemput di " .. pickup.name
            .. " -> tujuan " .. dest.name .. " (Rp " .. fare .. ")")
    end
    local function completeOrder()
        local order = state.order
        local p = state.passenger
        -- Penumpang turun di tempat, jalan pergi, lalu disembunyikan 3 detik kemudian.
        if p ~= 0 then
            ncall("CLEAR_PED_TASKS_IMMEDIATELY", p)
            ncall("TASK_WANDER_STANDARD", p, 10.0, 10)
            state.passengerHideAt = now() + 3000
        end
        hideJobBlip()
        if order then payPlayer(order.fare) end
        notify("~g~[Ojek] Penumpang sudah sampai! Pendapatan Rp " .. (order and order.fare or 0)
            .. " (total Rp " .. state.totalEarned .. ")")
        state.order         = nil
        state.boardAttempts = 0
        state.jobPhase      = "waiting"
        state.jobNextAt     = now() + randRange(NEXT_ORDER_DELAY)
    end
    local function boardPassenger(bike, order)
        state.boardAttempts = state.boardAttempts + 1
        crumb("board1", "SET_PED_INTO_VEHICLE penumpang -> motor")
        ncall("SET_PED_INTO_VEHICLE", state.passenger, bike, PASSENGER_SEAT)
        crumb("board2", "SET_PED_INTO_VEHICLE selesai")
        if truthy(ncall("IS_PED_IN_VEHICLE", state.passenger, bike, false)) then
            state.jobPhase      = "ride"
            state.boardAttempts = 0
            local d = order.dest
            showJobBlip(d.x, d.y, d.z, 2) -- hijau
            notify("~g~[Ojek] Penumpang naik! Antar ke " .. d.name)
        elseif state.boardAttempts > 120 then
            cancelOrder("Penumpang batal naik")
        end
    end
    local function completeFoodOrder(order)
        hideFoodBag()
        hideJobBlip()
        payPlayer(order.fare)
        notify("~g~[Ojek] Makanan diterima pelanggan di depan pintu! Pendapatan Rp " .. order.fare
            .. " (total Rp " .. state.totalEarned .. ")")
        state.order         = nil
        state.boardAttempts = 0
        state.jobPhase      = "waiting"
        state.jobNextAt     = now() + randRange(NEXT_ORDER_DELAY)
    end
    local function updateFoodJob(pedEntity, order, px, py, pz, bike, inBike)
        -- Yang dicek kecepatannya: motor kalau lagi naik motor, kalau tidak pemain sendiri.
        local speedEntity = inBike and bike or pedEntity
        if state.jobPhase == "pickup" then
            local p = order.pickup
            drawJobMarker(p.x, p.y, p.z, 255, 140, 0)
            local d = dist3(px, py, pz, p.x, p.y, p.z)
            if d > FOOD_PICKUP_RADIUS then
                state.foodTakeAt = 0
                drawPrompt("Ambil makanan di " .. p.name .. " (" .. math.floor(d) .. " m)")
                return
            end
            local speed = ncall("GET_ENTITY_SPEED", speedEntity) or 0
            if speed > STOP_SPEED then
                state.foodTakeAt = 0
                drawPrompt("Berhenti untuk mengambil makanan")
                return
            end
            -- Tunggu prop kantong siap (kecuali semua model gagal -> lanjut tanpa prop).
            if not bagExists() and not state.bagFailed then
                drawPrompt("Menyiapkan makanan...")
                if not state.bagPending then startBagLoad() end
                return
            end
            if state.foodTakeAt == 0 then
                state.foodTakeAt = now() + FOOD_PICKUP_TIME_MS
            end
            drawPrompt("Mengambil makanan...")
            if now() < state.foodTakeAt then return end
            state.foodTakeAt = 0
            attachFoodBag(pedEntity)    -- kantong keresek muncul di tangan
            applyCarryAnim(pedEntity)   -- jalan seperti membawa koper
            state.jobPhase = "ride"
            local dst = order.dest
            showJobBlip(dst.x, dst.y, dst.z, 2) -- hijau
            notify("~g~[Ojek] Makanan diambil! Antar ke " .. dst.name)
            return
        end
        if state.jobPhase == "ride" then
            local dst = order.dest
            -- Tujuan = pintu depan rumah (koordinat fixed, tidak digeser ke jalan).
            drawJobMarker(dst.x, dst.y, dst.z, 0, 220, 0, 1.2)
            local d      = dist3(px, py, pz, dst.x, dst.y, dst.z)
            local onFoot = not truthy(ncall("IS_PED_IN_ANY_VEHICLE", pedEntity, false))
            -- Masih jauh dari pintu.
            if d > FOOD_DOOR_RADIUS then
                state.foodDoorAt = 0
                if d > FOOD_WALK_HINT_DIST then
                    drawPrompt("Antar makanan ke " .. dst.name .. " (" .. math.floor(d) .. " m)")
                elseif not onFoot then
                    drawPrompt("Turun dari motor, jalan kaki ke depan pintu (" .. math.floor(d) .. " m)")
                else
                    drawPrompt("Jalan ke depan pintu " .. dst.name .. " (" .. math.floor(d) .. " m)")
                end
                return
            end
            -- Sudah di depan pintu: harus jalan kaki (bukan di atas motor) dan diam.
            if not onFoot then
                state.foodDoorAt = 0
                drawPrompt("Turun dari motor dan berdiri di depan pintu")
                return
            end
            local speed = ncall("GET_ENTITY_SPEED", pedEntity) or 0
            if speed > STOP_SPEED then
                state.foodDoorAt = 0
                drawPrompt("Berhenti di depan pintu")
                return
            end
            if state.foodDoorAt == 0 then
                state.foodDoorAt = now() + FOOD_DOOR_WAIT_MS
            end
            drawPrompt("Mengetuk pintu...")
            if now() < state.foodDoorAt then return end
            state.foodDoorAt = 0
            completeFoodOrder(order)
        end
    end
    local function updateJob(pedEntity)
        -- Sembunyikan penumpang yang sudah turun setelah beberapa detik.
        if state.passengerHideAt ~= 0 and now() >= state.passengerHideAt then
            hidePassenger()
        end
        if state.jobPhase == "waiting" then
            if now() >= state.jobNextAt then newOrder() end
            return
        end
        local order = state.order
        if not order then return end
        local px, py, pz = getCoords(pedEntity)
        if not px then return end
        local bike = state.bike
        local inBike = bike ~= 0 and pedEntity ~= nil
            and truthy(ncall("IS_PED_IN_VEHICLE", pedEntity, bike, false))
        if order.kind == "food" then
            updateFoodJob(pedEntity, order, px, py, pz, bike, inBike)
            return
        end
        if state.jobPhase == "pickup" then
            local p = order.pickup
            drawJobMarker(p.x, p.y, p.z, 255, 200, 0)
            local d = dist3(px, py, pz, p.x, p.y, p.z)
            if d <= PASSENGER_SPAWN_DIST then
                if refinePoint(p) then
                    showJobBlip(p.x, p.y, p.z, 5)
                    d = dist3(px, py, pz, p.x, p.y, p.z)
                end
                updatePassengerSpawn()
                if state.jobPhase ~= "pickup" then return end -- order dibatalkan di atas
            end
            if bike == 0 then
                drawPrompt("Menunggu motor ojek muncul...")
            elseif not inBike then
                drawPrompt("Naik ke motor ojek kamu untuk jemput penumpang")
            elseif d > PICKUP_RADIUS then
                drawPrompt("Jemput penumpang di " .. p.name .. " (" .. math.floor(d) .. " m)")
            elseif state.passenger == 0 then
                drawPrompt("Penumpang sedang datang...")
            else
                local speed = ncall("GET_ENTITY_SPEED", bike) or 0
                if speed > STOP_SPEED then
                    drawPrompt("Berhenti dekat penumpang")
                else
                    drawPrompt("Penumpang naik...")
                    boardPassenger(bike, order)
                end
            end
            return
        end
        if state.jobPhase == "ride" then
            local dst = order.dest
            drawJobMarker(dst.x, dst.y, dst.z, 0, 220, 0)
            -- Kalau penumpang entah kenapa lepas dari motor selagi pemain di motor, dudukkan lagi.
            if inBike and state.passenger ~= 0
                and not truthy(ncall("IS_PED_IN_VEHICLE", state.passenger, bike, false)) then
                ncall("SET_PED_INTO_VEHICLE", state.passenger, bike, PASSENGER_SEAT)
            end
            local d = dist3(px, py, pz, dst.x, dst.y, dst.z)
            if d <= PASSENGER_SPAWN_DIST and refinePoint(dst) then
                showJobBlip(dst.x, dst.y, dst.z, 2)
                d = dist3(px, py, pz, dst.x, dst.y, dst.z)
            end
            if not inBike then
                drawPrompt("Kembali ke motor ojek untuk lanjut antar penumpang")
            elseif d > DROPOFF_RADIUS then
                drawPrompt("Antar penumpang ke " .. dst.name .. " (" .. math.floor(d) .. " m)")
            else
                local speed = ncall("GET_ENTITY_SPEED", bike) or 0
                if speed > STOP_SPEED then
                    drawPrompt("Berhenti untuk menurunkan penumpang")
                else
                    completeOrder()
                end
            end
        end
    end
    local function startJob()
        state.jobPhase  = "waiting"
        state.jobNextAt = now() + randRange(FIRST_ORDER_DELAY)
        state.order     = nil
        notify("~b~[Ojek] Menunggu pesanan masuk...")
    end
    local function resetJob()
        hideJobBlip()
        hidePassenger()
        hideFoodBag()
        state.order         = nil
        state.boardAttempts = 0
        state.jobPhase      = "none"
    end
    local function toggleDuty(pedEntity)
        state.onDuty = not state.onDuty
        if state.onDuty then
            applyOjekUniform(pedEntity)
            startBikeSpawn()
            startJob()
            notify("~g~[Ojek] Kamu sekarang ON DUTY")
        else
            restoreDefaultUniform(pedEntity)
            resetJob()      -- penumpang dikeluarkan dulu sebelum motor disembunyikan
            releaseBike()
            notify("~y~[Ojek] Kamu sekarang OFF DUTY")
        end
    end
    ----------------------------------------------------------------
    -- MOTOR RUSAK / TENGGELAM -> JOB GAGAL
    ----------------------------------------------------------------
    -- Return teks alasan kalau motor bermasalah, nil kalau aman.
    local function bikeProblem(bike)
        if BIKE_FAIL_ON_DAMAGE then
            if N.DOES_ENTITY_EXIST and not truthy(ncall("DOES_ENTITY_EXIST", bike)) then
                return "Motor ojek hilang!"
            end
            if truthy(ncall("IS_ENTITY_DEAD", bike, false)) then
                return "Motor ojek hancur!"
            end
            -- nil = native gagal dipanggil -> jangan dianggap rusak
            local driveable = ncall("IS_VEHICLE_DRIVEABLE", bike, false)
            if driveable ~= nil and not truthy(driveable) then
                return "Motor ojek rusak parah!"
            end
        end
        if BIKE_FAIL_ON_WATER then
            local level = ncall("GET_ENTITY_SUBMERGED_LEVEL", bike)
            local inWater
            if type(level) == "number" then
                inWater = level >= BIKE_SUBMERGE_LEVEL
            else
                inWater = truthy(ncall("IS_ENTITY_IN_WATER", bike))
            end
            if inWater then
                if state.bikeWaterSince == 0 then state.bikeWaterSince = now() end
                if now() - state.bikeWaterSince >= BIKE_WATER_GRACE_MS then
                    return "Motor ojek tenggelam!"
                end
            else
                state.bikeWaterSince = 0
            end
        end
        return nil
    end
    -- Hentikan job karena motor bermasalah. Bangkai/motor yang tenggelam DIBIARKAN
    -- di tempatnya (tidak di-hide / delete) dan dibuang dari cache supaya tidak
    -- dipakai ulang; motor baru baru muncul lagi setelah ON DUTY berikutnya.
    local function failDutyBike(pedEntity, reason)
        local bike = state.bike
        state.onDuty = false
        restoreDefaultUniform(pedEntity)
        resetJob() -- penumpang dikeluarkan, kantong disembunyikan, blip dimatikan
        state.bike           = 0
        state.bikePending    = false
        state.bikeWaterSince = 0
        for name, handle in pairs(state.bikeCache) do
            if handle == bike then state.bikeCache[name] = nil end
        end
        notify("~r~[Ojek] " .. reason .. " Job dihentikan, pesanan dibatalkan.")
        notify("~y~[Ojek] Kembali ke pangkalan ojek, tekan E untuk ON DUTY dan ambil motor baru.")
    end
    local function checkBikeCondition(pedEntity)
        if not state.onDuty then return end
        local bike = state.bike
        if bike == 0 then
            state.bikeWaterSince = 0
            return
        end
        local reason = bikeProblem(bike)
        if reason then failDutyBike(pedEntity, reason) end
    end
    ----------------------------------------------------------------
    -- DRAW
    ----------------------------------------------------------------
    local function drawDutyMarker()
        if not N.DRAW_MARKER then return end
        local r, g, b = 0, 180, 255       -- biru = off duty
        if state.onDuty then
            r, g, b = 255, 60, 60         -- merah = on duty
        end
        ncall(
            "DRAW_MARKER", MARKER_TYPE,
            DUTY_LOCATION.x, DUTY_LOCATION.y, DUTY_LOCATION.z - 1.0,
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            1.2, 1.2, 1.0,
            r, g, b, 150,
            false, false, 2, false, nil, nil, false
        )
    end
    local function drawDebugText(msg, x, y)
        if not (N.BEGIN_TEXT_COMMAND_DISPLAY_TEXT and N.END_TEXT_COMMAND_DISPLAY_TEXT) then return end
        ncall("SET_TEXT_FONT", 0)
        ncall("SET_TEXT_SCALE", 0.35, 0.35)
        ncall("SET_TEXT_COLOUR", 255, 255, 0, 255)
        ncall("SET_TEXT_OUTLINE")
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", tostring(msg))
        ncall("END_TEXT_COMMAND_DISPLAY_TEXT", x, y)
    end
    local function drawHeadingDebug(pedEntity)
        local px, py, pz = getCoords(pedEntity)
        if not px then return end
        local h = ncall("GET_ENTITY_HEADING", pedEntity)
        drawDebugText(string.format("HEADING: %.1f", h or 0), 0.015, 0.30)
        drawDebugText(string.format("X: %.5f  Y: %.5f  Z: %.5f", px, py, pz), 0.015, 0.33)
    end
    local function drawHelpText(text)
        if not (N.BEGIN_TEXT_COMMAND_DISPLAY_HELP and N.END_TEXT_COMMAND_DISPLAY_HELP) then return end
        ncall("BEGIN_TEXT_COMMAND_DISPLAY_HELP", "STRING")
        ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", text)
        ncall("END_TEXT_COMMAND_DISPLAY_HELP", 0, false, true, -1)
    end
    ----------------------------------------------------------------
    -- LOGIKA PER FRAME (tanpa while / WAIT)
    ----------------------------------------------------------------
    ----------------------------------------------------------------
    -- BLIP PANGKALAN OJEK
    ----------------------------------------------------------------
    -- Pola aman Gacoan: blip dibuat sekali & dipakai ulang, TIDAK pernah
    -- REMOVE_BLIP. Handle disimpan di tabel global Ojek supaya kalau script
    -- di-load ulang, blip lama dipakai lagi (tidak dobel di peta).
    local function dutyBlipAlive()
        local b = Ojek.dutyBlip
        if not b then return false end
        if N.DOES_BLIP_EXIST and not truthy(ncall("DOES_BLIP_EXIST", b)) then
            Ojek.dutyBlip = nil
            return false
        end
        return true
    end
    local function ensureDutyBlip()
        if not DUTY_BLIP_ENABLED then return end
        if not N.ADD_BLIP_FOR_COORD then return end
        if not dutyBlipAlive() then
            -- Kalau gagal, coba lagi tiap 3 detik saja (jangan tiap frame).
            local t = now()
            if t < state.dutyBlipTryAt then return end
            state.dutyBlipTryAt = t + 3000
            local b = ncall("ADD_BLIP_FOR_COORD", DUTY_LOCATION.x, DUTY_LOCATION.y, DUTY_LOCATION.z)
            if type(b) ~= "number" or b == 0 then return end
            ncall("SET_BLIP_SPRITE", b, DUTY_BLIP_SPRITE)
            ncall("SET_BLIP_SCALE", b, DUTY_BLIP_SCALE)
            ncall("SET_BLIP_AS_SHORT_RANGE", b, false) -- tampil juga di peta besar, bukan cuma minimap
            ncall("BEGIN_TEXT_COMMAND_SET_BLIP_NAME", "STRING")
            ncall("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", DUTY_BLIP_NAME)
            ncall("END_TEXT_COMMAND_SET_BLIP_NAME", b)
            Ojek.dutyBlip        = b
            state.dutyBlipColour = -1 -- paksa atur warna di bawah
        end
        local b = Ojek.dutyBlip
        local colour = state.onDuty and DUTY_BLIP_COLOUR_ON or DUTY_BLIP_COLOUR_OFF
        if state.dutyBlipColour ~= colour then
            ncall("SET_BLIP_COLOUR", b, colour)
            ncall("SET_BLIP_ALPHA", b, 255)
            state.dutyBlipColour = colour
        end
    end
    -- Dipanggil saat script dimatikan: sembunyikan (alpha 0), bukan dihapus.
    local function hideDutyBlip()
        if dutyBlipAlive() then
            ncall("SET_BLIP_ALPHA", Ojek.dutyBlip, 0)
        end
        state.dutyBlipColour = -1
    end
    local function tick()
        local pedEntity = ped()
        if DEBUG_HEADING then drawHeadingDebug(pedEntity) end
        ensureDutyBlip() -- blip pangkalan ojek selalu tampil di peta
        updateBikeSpawn(pedEntity) -- jalan terus walau pemain sudah menjauh dari marker
        updateBagSpawn(pedEntity)  -- kantong makanan (hanya aktif kalau lagi loading)
        maintainFoodBag(pedEntity) -- jaga kantong tetap di tangan + animasi bawa koper
        checkBikeCondition(pedEntity) -- motor hancur/tenggelam -> job berhenti
        if state.onDuty then updateJob(pedEntity) end
        local px, py, pz = getCoords(pedEntity)
        if not px then return end
        local d = dist3(px, py, pz, DUTY_LOCATION.x, DUTY_LOCATION.y, DUTY_LOCATION.z)
        if d > DRAW_DIST then return end
        drawDutyMarker()
        if d <= INTERACT_DIST then
            if state.onDuty then
                drawHelpText("~r~[E]~s~ Berhenti jadi Ojek Online")
            else
                drawHelpText("~g~[E]~s~ Mulai jadi Ojek Online")
            end
            -- Pola Gacoan: matikan aksi asli E dulu, lalu baca lewat
            -- IS_DISABLED_CONTROL_JUST_PRESSED.
            ncall("DISABLE_CONTROL_ACTION", 0, CTRL_INTERACT, true)
            if truthy(ncall("IS_DISABLED_CONTROL_JUST_PRESSED", 0, CTRL_INTERACT)) then
                toggleDuty(pedEntity)
            end
        end
    end
    ----------------------------------------------------------------
    -- HOOK YANG DIPANGGIL VELORA
    ----------------------------------------------------------------
    -- Velora memanggil onFrame() sendiri tiap frame -- JANGAN bikin loop manual.
    local function onFrame()
        local ok, err = pcall(tick)
        if ok then
            state.errorCount = 0
            return
        end
        local t = ncall("GET_GAME_TIMER") or 0
        local msg = tostring(err)
        if msg ~= state.lastErr or (t - state.lastErrAt) > 2000 then
            notify("~r~[Ojek] error: " .. msg)
            state.lastErr, state.lastErrAt = msg, t
        end
        state.errorCount = state.errorCount + 1
        if state.errorCount >= 30 then
            state.errorCount = 0
            state.onDuty = false
        end
    end
    -- Dipanggil saat script di-toggle off. Tidak ada entity/blip yang dibuat
    -- di script ini, jadi cukup reset state.
    local function onShutdown()
        if state.onDuty then
            restoreDefaultUniform(ped())
        end
        resetJob()
        releaseBike()
        hideDutyBlip()
        state.onDuty = false
    end
    return { onFrame = onFrame, onShutdown = onShutdown }
end
----------------------------------------------------------------------
-- 9) SHOLAT JAMAAH  (sholat_jamaah.lua)
----------------------------------------------------------------------
local function createSholat()
    local Native = HubNative -- shadow global Native: input dipalsukan saat menu hub terbuka
    --[[
      sholat_jamaah.lua  (Velora)  -- versi diperbaiki, pola sama seperti polisi_job.lua

      Cara pakai
        - Tekan PANAH KANAN untuk membuka menu
        - Atas/Bawah = pilih, Enter = mulai, Backspace = tutup menu / selesai sholat
        - "Sholat Jamaah": 4 NPC makmum muncul sejajar di belakang pemain (imam)

      Perbedaan penting dari versi lama:
        1. Hook onFrame()/onShutdown() sekarang GLOBAL (Velora memanggil global onFrame,
           bukan M.onFrame milik tabel modul).
        2. Semua native dipanggil lewat ncall (pcall + fallback ke _G), sama seperti polisi_job.lua.
        3. DISABLE_CONTROL_ACTION memakai `true`, dan tombol menu dibaca lewat
           IS_DISABLED_CONTROL_JUST_PRESSED (pola yang terbukti jalan di polisi_job.lua).
        4. END_TEXT_COMMAND_DISPLAY_TEXT dipanggil dengan 3 argumen (x, y, 0).
    ]]

    local DEBUG      = false   -- overlay kuning kiri atas; set false kalau sudah normal

    -- ============================================================
    --  SAFE NATIVE ACCESS (sama seperti polisi_job.lua)
    -- ============================================================
    local unpack = table.unpack or unpack
    local missing = {}        -- native yang tidak ada / error, ditampilkan di overlay debug
    local lastNativeErr = nil

    local function lookup(name)
        local nat = Native
        local f = nat and nat[name]
        if f == nil then f = _G[name] end
        return f
    end

    local function _perr(name, ok, ...)
        if ok then return ... end
        lastNativeErr = name .. ": " .. tostring((...))
        return nil
    end
    local function ncall(name, ...)
        local f = lookup(name)
        if not f then
            missing[name] = true
            return nil
        end
        return _perr(name, pcall(f, ...))
    end

    -- N.NAMA_NATIVE(...) == ncall("NAMA_NATIVE", ...)
    local N = setmetatable({}, {
        __index = function(t, name)
            local fn = function(...) return ncall(name, ...) end
            rawset(t, name, fn)
            return fn
        end,
    })

    -- ============================================================
    --  KONFIGURASI
    -- ============================================================
    local animConvRoofDictName = "amb@world_human_superhero@male@space_pistol@base"
    local animConvRoofName     = "base"

    local CTRL = {
        OPEN    = 175,  -- panah kanan
        OPEN2   = 190,  -- panah kanan (frontend), cadangan
        UP      = 172,  -- panah atas
        DOWN    = 173,  -- panah bawah
        SELECT  = 176,  -- Enter
        SELECT2 = 191,  -- Enter (frontend)
        BACK    = 177,  -- Backspace
        BACK2   = 202,  -- Backspace (frontend)
    }

    local JAMAAH_MODELS  = { "a_m_m_business_01", "a_m_y_business_01", "a_m_y_hipster_01", "a_m_m_eastsa_01" }
    -- posisi makmum relatif ke pemain (imam): { kanan(+)/kiri(-), depan(+)/belakang(-) } dalam meter
    local JAMAAH_OFFSETS = { { -1.5, -1.6 }, { -0.5, -1.6 }, { 0.5, -1.6 }, { 1.5, -1.6 } }

    local LOAD_TIMEOUT = 6000
    local MENU_ITEMS   = { "Sholat Sendiri", "Sholat Jamaah (+4 makmum)" }

    -- kontrol yang dikunci selama sholat
    local BLOCKED_WHILE_PRAYING = { 21, 22, 23, 24, 25, 27, 30, 31, 36, 37, 44, 75, 140, 141, 142, 257, 263, 264 }
    -- kontrol yang dikunci selama menu terbuka (panah atas = HP, 27 = HP, serangan)
    local BLOCKED_IN_MENU = { 172, 27, 24, 257, 140, 141, 142, 263, 264 }

    -- ============================================================
    --  STATE
    -- ============================================================
    local ST_IDLE, ST_MENU, ST_LOADING, ST_PRAYING = 0, 1, 2, 3

    local M = { enabled = true }

    local state       = ST_IDLE
    local menuIndex   = 1
    local mode        = nil     -- "sendiri" | "jamaah"
    local loadStart   = 0
    local startTime   = 0
    local lastCheck   = 0
    local npcs        = {}
    local modelHashes = {}
    local lastError   = nil
    local frameCount  = 0

    -- ============================================================
    --  HELPER
    -- ============================================================
    local function truthy(v)
        return v == true or (type(v) == "number" and v ~= 0)
    end

    local function now()
        return N.GET_GAME_TIMER() or 0
    end

    -- notifikasi: pakai Velora.Print kalau ada (seperti polisi_job.lua), kalau tidak subtitle GTA
    local function notify(msg)
        msg = tostring(msg):sub(1, 90)   -- teks GTA > ~99 karakter bisa crash
        if Velora and Velora.Print then
            Velora.Print(msg)
            return
        end
        N.BEGIN_TEXT_COMMAND_PRINT("STRING")
        N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(msg)
        N.END_TEXT_COMMAND_PRINT(2500, true)
    end

    local function vec3(a, b, c)
        local t = type(a)
        if t == "table" or t == "userdata" then
            local ok, x, y, z = pcall(function()
                return a.x or a[1], a.y or a[2], a.z or a[3]
            end)
            if ok and x then return x, y or 0.0, z or 0.0 end
            return 0.0, 0.0, 0.0
        end
        return a or 0.0, b or 0.0, c or 0.0
    end

    -- Input: matikan aksi asli dulu (saat menu terbuka), lalu baca lewat
    -- IS_DISABLED_CONTROL_JUST_PRESSED -- pola yang dipakai polisi_job.lua.
    local keys, prevDown = {}, {}

    local function poll()
        for _, ctrl in pairs(CTRL) do
            local down = truthy(N.IS_CONTROL_PRESSED(0, ctrl))
            local edge = truthy(N.IS_DISABLED_CONTROL_JUST_PRESSED(0, ctrl))
                or truthy(N.IS_CONTROL_JUST_PRESSED(0, ctrl))
                or (down and not prevDown[ctrl])
            prevDown[ctrl] = down
            keys[ctrl] = edge
        end
    end

    local function pressed(ctrl)
        return keys[ctrl] == true
    end

    local function drawRect(x, y, w, h, r, g, b, a)
        N.DRAW_RECT(x, y, w, h, r, g, b, a)
    end

    local function drawText(text, x, y, scale, r, g, b, a, centre)
        if JISUNG_ICONS and JISUNG_ICONS.line(text, x, y, scale, r, g, b, a, 4, centre and "center" or nil) then return end
        N.SET_TEXT_FONT(4)
        N.SET_TEXT_SCALE(0.0, scale)
        N.SET_TEXT_COLOUR(r, g, b, a)
        if centre then N.SET_TEXT_CENTRE(true) end
        N.SET_TEXT_OUTLINE()
        N.BEGIN_TEXT_COMMAND_DISPLAY_TEXT("STRING")
        N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(text)
        N.END_TEXT_COMMAND_DISPLAY_TEXT(x, y, 0)
    end

    local function disableList(list)
        for i = 1, #list do
            N.DISABLE_CONTROL_ACTION(0, list[i], true)
        end
    end

    local function playAnim(ped)
        N.TASK_PLAY_ANIM(ped, animConvRoofDictName, animConvRoofName,
            8.0, -8.0, -1, 1, 0.0, false, false, false)
    end

    local function isPlaying(ped)
        return truthy(N.IS_ENTITY_PLAYING_ANIM(ped, animConvRoofDictName, animConvRoofName, 3))
    end

    -- DELETE_PED / DELETE_ENTITY memakai pointer (out-param) dan rawan crash di Velora
    -- (lihat USE_DELETE_ENTITY = false di polisi_job.lua). Makmum TIDAK dihapus:
    -- tugasnya dihentikan, disembunyikan, dibuang ke bawah peta, lalu dipakai ulang
    -- (pool) saat sholat berjamaah berikutnya.
    local USE_DELETE_PED = false
    local KILL_PER_FRAME = 1      -- maks. makmum yang dibersihkan per frame (hindari lonjakan native)

    local npcPool = {}            -- ped makmum yang dipakai ulang (tidak dihapus)
    local killQ   = {}            -- antrian makmum yang mau disembunyikan

    local function exists(e)
        return e ~= nil and e ~= 0 and truthy(N.DOES_ENTITY_EXIST(e))
    end

    local function hideNpc(npc)
        if not exists(npc) then return end
        N.SET_ENTITY_AS_MISSION_ENTITY(npc, true, true)
        N.CLEAR_PED_TASKS_IMMEDIATELY(npc)          -- hentikan animasi SEBELUM disembunyikan
        if USE_DELETE_PED then
            N.DELETE_PED(npc)
        end
        if exists(npc) then
            N.FREEZE_ENTITY_POSITION(npc, true)
            N.SET_ENTITY_VISIBLE(npc, false, false)
            N.SET_ENTITY_COLLISION(npc, false, false)
            N.SET_ENTITY_COORDS_NO_OFFSET(npc, 0.0, 0.0, -100.0, false, false, false)
        end
    end

    local function queueHide(npc)
        if not exists(npc) then return end
        for i = 1, #killQ do
            if killQ[i] == npc then return end
        end
        killQ[#killQ + 1] = npc
        N.SET_ENTITY_VISIBLE(npc, false, false)     -- langsung tak terlihat, sisanya bertahap
    end

    local function processKills(all)
        local n, max = 0, all and 100000 or KILL_PER_FRAME
        while #killQ > 0 and n < max do
            hideNpc(table.remove(killQ, 1))
            n = n + 1
        end
    end

    -- ============================================================
    --  CLEANUP
    -- ============================================================
    local function cleanup()
        local ped = N.PLAYER_PED_ID()
        if ped and truthy(N.DOES_ENTITY_EXIST(ped)) and isPlaying(ped) then
            N.STOP_ANIM_TASK(ped, animConvRoofDictName, animConvRoofName, 1.0)
            N.CLEAR_PED_TASKS(ped)
        end

        -- makmum: hentikan & sembunyikan bertahap (processKills), BUKAN DELETE_PED
        for i = 1, #npcs do
            queueHide(npcs[i])
        end
        npcs = {}

        -- Model & anim dict sengaja TIDAK dilepas: makmum yang disembunyikan masih
        -- dipakai ulang, dan melepas dict saat ped masih ada bisa bikin crash.
        modelHashes = {}

        mode  = nil
        state = ST_IDLE
    end

    -- ============================================================
    --  MENU
    -- ============================================================
    local function drawMenu()
        local cx, top = 0.5, 0.36
        local w, rowH = 0.24, 0.045
        local n = #MENU_ITEMS
        local h = 0.05 + rowH * n + 0.045

        drawRect(cx, top + h / 2, w, h, 12, 18, 14, 215)
        drawRect(cx, top + 0.0225, w, 0.045, 20, 110, 70, 235)
        drawText("SHOLAT", cx, top + 0.006, 0.45, 255, 255, 255, 255, true)

        for i = 1, n do
            local y = top + 0.05 + rowH * (i - 1)
            if i == menuIndex then
                drawRect(cx, y + rowH / 2, w - 0.01, rowH - 0.004, 255, 255, 255, 45)
            end
            drawText(MENU_ITEMS[i], cx, y + 0.008, 0.38, 255, 255, 255, 255, true)
        end

        drawText("~INPUT_FRONTEND_UP~~INPUT_FRONTEND_DOWN~ Pilih   ~INPUT_FRONTEND_ACCEPT~ Mulai   ~INPUT_FRONTEND_CANCEL~ Tutup",
            cx, top + h - 0.032, 0.27, 200, 200, 200, 230, true)
    end

    local function startLoading(selected)
        if not truthy(N.DOES_ANIM_DICT_EXIST(animConvRoofDictName)) then
            notify("Animasi tidak ditemukan: " .. animConvRoofDictName)
            state = ST_IDLE
            return
        end

        mode = selected
        N.REQUEST_ANIM_DICT(animConvRoofDictName)

        modelHashes = {}
        if mode == "jamaah" then
            for i = 1, #JAMAAH_MODELS do
                local hash = N.GET_HASH_KEY(JAMAAH_MODELS[i])
                if hash then
                    modelHashes[#modelHashes + 1] = hash
                    N.REQUEST_MODEL(hash)
                end
            end
        end

        loadStart = now()
        state = ST_LOADING
    end

    local function handleMenu(ped)
        if truthy(N.IS_ENTITY_DEAD(ped, false)) or truthy(N.IS_PED_IN_ANY_VEHICLE(ped, false)) then
            state = ST_IDLE
            return
        end

        drawMenu()

        if pressed(CTRL.UP) then
            menuIndex = menuIndex - 1
            if menuIndex < 1 then menuIndex = #MENU_ITEMS end
        elseif pressed(CTRL.DOWN) then
            menuIndex = menuIndex + 1
            if menuIndex > #MENU_ITEMS then menuIndex = 1 end
        elseif pressed(CTRL.BACK) or pressed(CTRL.BACK2) then
            state = ST_IDLE
        elseif pressed(CTRL.SELECT) or pressed(CTRL.SELECT2) then
            startLoading(menuIndex == 1 and "sendiri" or "jamaah")
        end
    end

    -- ============================================================
    --  LOADING -> MULAI SHOLAT
    -- ============================================================
    local function allLoaded()
        if not truthy(N.HAS_ANIM_DICT_LOADED(animConvRoofDictName)) then
            return false
        end
        for i = 1, #modelHashes do
            if not truthy(N.HAS_MODEL_LOADED(modelHashes[i])) then
                return false
            end
        end
        return true
    end

    local function startPrayer()
        local ped = N.PLAYER_PED_ID()

        if truthy(N.IS_ENTITY_DEAD(ped, false)) or truthy(N.IS_PED_IN_ANY_VEHICLE(ped, false)) then
            cleanup()
            return
        end

        processKills(true)   -- pastikan makmum lama tidak disembunyikan setelah dipakai ulang

        local heading = N.GET_ENTITY_HEADING(ped) or 0.0
        npcs = {}

        if mode == "jamaah" and #modelHashes > 0 then
            for i = 1, #JAMAAH_OFFSETS do
                local off = JAMAAH_OFFSETS[i]
                local x, y, z = vec3(N.GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS(ped, off[1], off[2], 0.0))
                local npc = npcPool[i]

                if exists(npc) then
                    -- pakai ulang makmum yang tersembunyi dari sholat sebelumnya
                    N.SET_ENTITY_COORDS_NO_OFFSET(npc, x, y, z, false, false, false)
                    N.SET_ENTITY_HEADING(npc, heading)
                    N.FREEZE_ENTITY_POSITION(npc, false)
                    N.SET_ENTITY_COLLISION(npc, true, true)
                    N.SET_ENTITY_VISIBLE(npc, true, false)
                else
                    local hash = modelHashes[((i - 1) % #modelHashes) + 1]
                    npc = N.CREATE_PED(4, hash, x, y, z, heading, false, false)
                    if exists(npc) then
                        N.SET_ENTITY_AS_MISSION_ENTITY(npc, true, true)
                        N.SET_BLOCKING_OF_NON_TEMPORARY_EVENTS(npc, true)
                        N.SET_ENTITY_INVINCIBLE(npc, true)
                        N.SET_PED_CAN_RAGDOLL(npc, false)
                        npcPool[i] = npc
                    else
                        npc = nil
                    end
                end

                if npc then
                    playAnim(npc)
                    npcs[#npcs + 1] = npc
                end
            end
        end

        playAnim(ped)

        state     = ST_PRAYING
        startTime = now()
        lastCheck = startTime
    end

    local function handleLoading()
        N.REQUEST_ANIM_DICT(animConvRoofDictName)

        if allLoaded() then
            startPrayer()
        elseif now() - loadStart > LOAD_TIMEOUT then
            cleanup()
            notify("Gagal memuat animasi / model. Coba lagi.")
        end
    end

    -- ============================================================
    --  SEDANG SHOLAT
    -- ============================================================
    local function handlePraying(ped)
        disableList(BLOCKED_WHILE_PRAYING)

        local label = (mode == "jamaah") and "Sholat berjamaah" or "Sholat"
        drawText(label .. "  -  tekan ~INPUT_FRONTEND_CANCEL~ untuk selesai", 0.5, 0.92, 0.4, 255, 255, 255, 235, true)

        if pressed(CTRL.BACK) or pressed(CTRL.BACK2) then
            cleanup()
            return
        end

        if truthy(N.IS_ENTITY_DEAD(ped, false)) or truthy(N.IS_PED_IN_ANY_VEHICLE(ped, false)) then
            cleanup()
            return
        end

        local t = now()
        if t - lastCheck >= 500 then
            lastCheck = t

            if t - startTime > 1500 and not isPlaying(ped) then
                cleanup()
                return
            end

            for i = 1, #npcs do
                local npc = npcs[i]
                if truthy(N.DOES_ENTITY_EXIST(npc)) and not isPlaying(npc) then
                    playAnim(npc)
                end
            end
        end
    end

    -- ============================================================
    --  LOOP UTAMA
    -- ============================================================
    local function frame()
        -- matikan aksi asli SEBELUM membaca tombol (supaya panah atas tidak buka HP, dll)
        if state == ST_MENU then
            for _, c in pairs(CTRL) do
                N.DISABLE_CONTROL_ACTION(0, c, true)
            end
            disableList(BLOCKED_IN_MENU)
        end

        poll()
        processKills()   -- bersihkan makmum bertahap (1 per frame), juga saat state IDLE

        if not M.enabled then
            if state ~= ST_IDLE then cleanup() end
            return
        end

        local ped = N.PLAYER_PED_ID()
        if not ped then return end

        if state == ST_IDLE then
            if (pressed(CTRL.OPEN) or pressed(CTRL.OPEN2)) and not truthy(N.IS_ENTITY_DEAD(ped, false)) then
                if truthy(N.IS_PED_IN_ANY_VEHICLE(ped, false)) then
                    notify("Turun dari kendaraan dulu untuk sholat.")
                else
                    menuIndex = 1
                    state = ST_MENU
                end
            end
        elseif state == ST_MENU then
            handleMenu(ped)
        elseif state == ST_LOADING then
            handleLoading()
        elseif state == ST_PRAYING then
            handlePraying(ped)
        end
    end

    local function drawDebug()
        local txt = string.format("[SHOLAT] frame=%d on=%s state=%d kanan=%s",
            frameCount, tostring(M.enabled), state, tostring(keys[CTRL.OPEN]))
        local miss = {}
        for name in pairs(missing) do
            miss[#miss + 1] = name
            if #miss >= 3 then break end
        end
        if #miss > 0 then txt = txt .. "  MISSING: " .. table.concat(miss, ",") end
        if lastNativeErr then txt = txt .. "  NERR: " .. lastNativeErr:sub(1, 60) end
        if lastError then txt = txt .. "  ERR: " .. lastError:sub(1, 80) end
        drawText(txt, 0.01, 0.01, 0.3, 255, 230, 0, 255, false)
    end

    function M.onFrame()
        frameCount = frameCount + 1
        local ok, err = pcall(frame)
        if not ok then
            pcall(cleanup)
            err = tostring(err)
            if err ~= lastError then
                lastError = err
                if print then print("[sholat_jamaah] error: " .. err) end
            end
        end
        if DEBUG then pcall(drawDebug) end
    end

    function M.onShutdown()
        pcall(cleanup)
        pcall(processKills, true)   -- sembunyikan semua makmum sekarang (script dimatikan)
    end

    function M.setEnabled(on)
        M.enabled = on and true or false
        if not M.enabled then pcall(cleanup) end
    end

    function M.toggle()
        M.setEnabled(not M.enabled)
        return M.enabled
    end

    return { onFrame = M.onFrame, onShutdown = M.onShutdown }
end
----------------------------------------------------------------------
-- 10) JOGET SADBOR  (joget_sadbor.lua)
----------------------------------------------------------------------
local function createJogetSadbor()
    local Native = HubNative -- shadow global Native: input dipalsukan saat menu hub terbuka
    --[[
      joget_sadbor.lua  (Velora)  -- animasi Joget Sadbor (anim 1 dulu, lalu anim 2)

      Cara pakai
        - Tekan PANAH KANAN untuk membuka menu
        - Atas/Bawah = pilih, Enter = mulai, Backspace = tutup menu / berhenti
        - "Joget Bareng": 4 NPC muncul sejajar di belakang pemain, semua memutar
          animasi yang sama secara bersamaan: psadbor2 dulu, setelah selesai lanjut psadbor1

      Perbedaan penting dari versi lama:
        1. Hook onFrame()/onShutdown() sekarang GLOBAL (Velora memanggil global onFrame,
           bukan M.onFrame milik tabel modul).
        2. Semua native dipanggil lewat ncall (pcall + fallback ke _G), sama seperti polisi_job.lua.
        3. DISABLE_CONTROL_ACTION memakai `true`, dan tombol menu dibaca lewat
           IS_DISABLED_CONTROL_JUST_PRESSED (pola yang terbukti jalan di polisi_job.lua).
        4. END_TEXT_COMMAND_DISPLAY_TEXT dipanggil dengan 3 argumen (x, y, 0).
    ]]

    local DEBUG      = false   -- overlay kuning kiri atas; set false kalau sudah normal

    -- ============================================================
    --  SAFE NATIVE ACCESS (sama seperti polisi_job.lua)
    -- ============================================================
    local unpack = table.unpack or unpack
    local missing = {}        -- native yang tidak ada / error, ditampilkan di overlay debug
    local lastNativeErr = nil

    local function lookup(name)
        local nat = Native
        local f = nat and nat[name]
        if f == nil then f = _G[name] end
        return f
    end

    local function _perr(name, ok, ...)
        if ok then return ... end
        lastNativeErr = name .. ": " .. tostring((...))
        return nil
    end
    local function ncall(name, ...)
        local f = lookup(name)
        if not f then
            missing[name] = true
            return nil
        end
        return _perr(name, pcall(f, ...))
    end

    -- N.NAMA_NATIVE(...) == ncall("NAMA_NATIVE", ...)
    local N = setmetatable({}, {
        __index = function(t, name)
            local fn = function(...) return ncall(name, ...) end
            rawset(t, name, fn)
            return fn
        end,
    })

    -- ============================================================
    --  KONFIGURASI
    -- ============================================================
    -- Urutan animasi: baris paling atas diputar dulu, setelah selesai lanjut ke baris berikutnya.
    -- Mau ganti ycd/clip atau menukar urutan? Cukup ubah / tukar dua baris ini.
    local ANIMS = {
        { dict = "psadbor2@animations", clip = "psadbor2clip" },   -- diputar PERTAMA
        { dict = "psadbor1@animations", clip = "psadbor1clip" },   -- diputar KEDUA
    }
    local LOOP_LAST_ANIM = false  -- true = anim terakhir (nomor 2) diulang terus sampai Backspace
    local STAGE_DONE_AT  = 0.98   -- dianggap selesai kalau progres anim >= nilai ini (0.0 - 1.0)
    local STAGE_GRACE    = 800    -- ms setelah anim dimulai sebelum cek selesai (beri waktu blend-in)

    local CTRL = {
        OPEN    = 175,  -- panah kanan
        OPEN2   = 190,  -- panah kanan (frontend), cadangan
        UP      = 172,  -- panah atas
        DOWN    = 173,  -- panah bawah
        SELECT  = 176,  -- Enter
        SELECT2 = 191,  -- Enter (frontend)
        BACK    = 177,  -- Backspace
        BACK2   = 202,  -- Backspace (frontend)
    }

    local JAMAAH_MODELS  = { "a_m_m_business_01", "a_m_y_business_01", "a_m_y_hipster_01", "a_m_m_eastsa_01" }
    -- posisi makmum relatif ke pemain (imam): { kanan(+)/kiri(-), depan(+)/belakang(-) } dalam meter
    local JAMAAH_OFFSETS = { { -1.5, -1.6 }, { -0.5, -1.6 }, { 0.5, -1.6 }, { 1.5, -1.6 } }

    local LOAD_TIMEOUT = 6000
    local MENU_ITEMS   = { "Joget Sendiri", "Joget Bareng (+4 NPC)" }

    -- kontrol yang dikunci selama sholat
    local BLOCKED_WHILE_PRAYING = { 21, 22, 23, 24, 25, 27, 30, 31, 36, 37, 44, 75, 140, 141, 142, 257, 263, 264 }
    -- kontrol yang dikunci selama menu terbuka (panah atas = HP, 27 = HP, serangan)
    local BLOCKED_IN_MENU = { 172, 27, 24, 257, 140, 141, 142, 263, 264 }

    -- ============================================================
    --  STATE
    -- ============================================================
    local ST_IDLE, ST_MENU, ST_LOADING, ST_PRAYING = 0, 1, 2, 3

    local M = { enabled = true }

    local state       = ST_IDLE
    local menuIndex   = 1
    local mode        = nil     -- "sendiri" | "jamaah"
    local loadStart   = 0
    local startTime   = 0
    local lastCheck   = 0
    local lastNpcCheck = 0
    local stage       = 1       -- anim ke berapa yang sedang diputar
    local stageStart  = 0
    local npcs        = {}
    local modelHashes = {}
    local lastError   = nil
    local frameCount  = 0

    -- ============================================================
    --  HELPER
    -- ============================================================
    local function truthy(v)
        return v == true or (type(v) == "number" and v ~= 0)
    end

    local function now()
        return N.GET_GAME_TIMER() or 0
    end

    -- notifikasi: pakai Velora.Print kalau ada (seperti polisi_job.lua), kalau tidak subtitle GTA
    local function notify(msg)
        msg = tostring(msg):sub(1, 90)   -- teks GTA > ~99 karakter bisa crash
        if Velora and Velora.Print then
            Velora.Print(msg)
            return
        end
        N.BEGIN_TEXT_COMMAND_PRINT("STRING")
        N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(msg)
        N.END_TEXT_COMMAND_PRINT(2500, true)
    end

    local function vec3(a, b, c)
        local t = type(a)
        if t == "table" or t == "userdata" then
            local ok, x, y, z = pcall(function()
                return a.x or a[1], a.y or a[2], a.z or a[3]
            end)
            if ok and x then return x, y or 0.0, z or 0.0 end
            return 0.0, 0.0, 0.0
        end
        return a or 0.0, b or 0.0, c or 0.0
    end

    -- Input: matikan aksi asli dulu (saat menu terbuka), lalu baca lewat
    -- IS_DISABLED_CONTROL_JUST_PRESSED -- pola yang dipakai polisi_job.lua.
    local keys, prevDown = {}, {}

    local function poll()
        for _, ctrl in pairs(CTRL) do
            local down = truthy(N.IS_CONTROL_PRESSED(0, ctrl))
            local edge = truthy(N.IS_DISABLED_CONTROL_JUST_PRESSED(0, ctrl))
                or truthy(N.IS_CONTROL_JUST_PRESSED(0, ctrl))
                or (down and not prevDown[ctrl])
            prevDown[ctrl] = down
            keys[ctrl] = edge
        end
    end

    local function pressed(ctrl)
        return keys[ctrl] == true
    end

    local function drawRect(x, y, w, h, r, g, b, a)
        N.DRAW_RECT(x, y, w, h, r, g, b, a)
    end

    local function drawText(text, x, y, scale, r, g, b, a, centre)
        if JISUNG_ICONS and JISUNG_ICONS.line(text, x, y, scale, r, g, b, a, 4, centre and "center" or nil) then return end
        N.SET_TEXT_FONT(4)
        N.SET_TEXT_SCALE(0.0, scale)
        N.SET_TEXT_COLOUR(r, g, b, a)
        if centre then N.SET_TEXT_CENTRE(true) end
        N.SET_TEXT_OUTLINE()
        N.BEGIN_TEXT_COMMAND_DISPLAY_TEXT("STRING")
        N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(text)
        N.END_TEXT_COMMAND_DISPLAY_TEXT(x, y, 0)
    end

    local function disableList(list)
        for i = 1, #list do
            N.DISABLE_CONTROL_ACTION(0, list[i], true)
        end
    end

    -- flag 2 = berhenti di frame terakhir (tidak loop), supaya ped tidak "kedip" ke pose idle
    -- sebelum anim berikutnya mulai. Hanya anim terakhir yang boleh loop (flag 1).
    local function playAnim(ped, st)
        local a = ANIMS[st]
        local flag = (st == #ANIMS and LOOP_LAST_ANIM) and 1 or 2
        N.TASK_PLAY_ANIM(ped, a.dict, a.clip, 8.0, -8.0, -1, flag, 0.0, false, false, false)
    end

    local function isPlaying(ped, st)
        local a = ANIMS[st]
        return truthy(N.IS_ENTITY_PLAYING_ANIM(ped, a.dict, a.clip, 3))
    end

    local function animProgress(ped, st)
        local a = ANIMS[st]
        return tonumber(N.GET_ENTITY_ANIM_CURRENT_TIME(ped, a.dict, a.clip)) or 0.0
    end

    -- DELETE_PED / DELETE_ENTITY memakai pointer (out-param) dan rawan crash di Velora
    -- (lihat USE_DELETE_ENTITY = false di polisi_job.lua). Makmum TIDAK dihapus:
    -- tugasnya dihentikan, disembunyikan, dibuang ke bawah peta, lalu dipakai ulang
    -- (pool) saat sholat berjamaah berikutnya.
    local USE_DELETE_PED = false
    local KILL_PER_FRAME = 1      -- maks. makmum yang dibersihkan per frame (hindari lonjakan native)

    local npcPool = {}            -- ped makmum yang dipakai ulang (tidak dihapus)
    local killQ   = {}            -- antrian makmum yang mau disembunyikan

    local function exists(e)
        return e ~= nil and e ~= 0 and truthy(N.DOES_ENTITY_EXIST(e))
    end

    local function hideNpc(npc)
        if not exists(npc) then return end
        N.SET_ENTITY_AS_MISSION_ENTITY(npc, true, true)
        N.CLEAR_PED_TASKS_IMMEDIATELY(npc)          -- hentikan animasi SEBELUM disembunyikan
        if USE_DELETE_PED then
            N.DELETE_PED(npc)
        end
        if exists(npc) then
            N.FREEZE_ENTITY_POSITION(npc, true)
            N.SET_ENTITY_VISIBLE(npc, false, false)
            N.SET_ENTITY_COLLISION(npc, false, false)
            N.SET_ENTITY_COORDS_NO_OFFSET(npc, 0.0, 0.0, -100.0, false, false, false)
        end
    end

    local function queueHide(npc)
        if not exists(npc) then return end
        for i = 1, #killQ do
            if killQ[i] == npc then return end
        end
        killQ[#killQ + 1] = npc
        N.SET_ENTITY_VISIBLE(npc, false, false)     -- langsung tak terlihat, sisanya bertahap
    end

    local function processKills(all)
        local n, max = 0, all and 100000 or KILL_PER_FRAME
        while #killQ > 0 and n < max do
            hideNpc(table.remove(killQ, 1))
            n = n + 1
        end
    end

    -- ============================================================
    --  PROP TRIPOD (muncul saat joget, hilang saat joget selesai)
    -- ============================================================
    -- Cara spawn meniru script BBM (nozzle):
    --   * REQUEST_MODEL dipanggil ulang tiap frame selama loading (non-blocking, tanpa WAIT)
    --   * tanpa IS_MODEL_IN_CDIMAGE / IS_MODEL_VALID (cukup HAS_MODEL_LOADED)
    --   * CREATE_OBJECT di posisi pemain (isNetwork=false, scriptHost=true), lalu dipindah
    --   * SET_ENTITY_AS_MISSION_ENTITY + collision dimatikan
    --   * TIDAK PERNAH DELETE_ENTITY: saat selesai disembunyikan lalu dipakai ulang
    local TRIPOD_MODEL          = "tripod"
    local TRIPOD_FORWARD        = 1.0     -- meter di depan pemain
    local TRIPOD_SIDE           = 0.0     -- + kanan / - kiri
    local TRIPOD_Z              = 0.0    -- selisih tinggi dari pusat pemain (kira-kira ke tanah)
    local TRIPOD_HEADING_OFFSET = 0.0   -- 180 = menghadap pemain; ubah ke 0 kalau terbalik
    local TRIPOD_DEBUG          = false    -- tampilkan handle objek saat tripod dibuat (matikan kalau sudah beres)
    local TRIPOD_LOAD_WAIT      = 4000    -- ms maks. menunggu model; lewat itu joget jalan tanpa tripod

    local tripodHash   = nil
    local tripodObj    = nil
    local tripodUsable = false   -- true hanya kalau model 'tripod' benar-benar dikenal game

    -- PENGAMAN CRASH: REQUEST_MODEL / CREATE_OBJECT pada hash model yang TIDAK ADA di game bisa
    -- membuat game crash. Jadi model dicek dulu; kalau tidak dikenal, tripod dilewati sama sekali.
    local function tripodModelKnown()
        if not tripodHash or tripodHash == 0 then return false end
        return truthy(N.IS_MODEL_IN_CDIMAGE(tripodHash)) and truthy(N.IS_MODEL_VALID(tripodHash))
    end

    -- handle objek dianggap hidup kalau bukan nil/0 dan DOES_ENTITY_EXIST tidak mengembalikan false/0
    -- (tidak memakai truthy() murni: nilai balik native di sini kadang bukan boolean)
    local function tripodAlive()
        local e = tripodObj
        if e == nil or e == 0 or e == false then return false end
        local raw = N.DOES_ENTITY_EXIST(e)
        return raw ~= false and raw ~= 0
    end

    -- Coba beberapa kombinasi argumen CREATE_OBJECT (isNetwork, scriptHost, dynamic), lalu
    -- CREATE_OBJECT_NO_OFFSET. Berhenti di percobaan pertama yang menghasilkan handle bukan 0.
    local function tryCreateTripod(px, py, pz)
        local combos = { { false, true, false }, { true, true, false }, { false, false, false }, { true, true, true } }
        local got = {}
        for i = 1, #combos do
            local c = combos[i]
            local obj = N.CREATE_OBJECT(tripodHash, px, py, pz + 0.2, c[1], c[2], c[3])
            got[#got + 1] = tostring(obj)
            if obj and obj ~= 0 and obj ~= false then return obj, got end
        end
        local obj = N.CREATE_OBJECT_NO_OFFSET(tripodHash, px, py, pz + 0.2, false, true, false)
        got[#got + 1] = tostring(obj)
        if obj and obj ~= 0 and obj ~= false then return obj, got end
        return nil, got
    end

    local function hideTripod()
        if not tripodAlive() then return end
        N.SET_ENTITY_VISIBLE(tripodObj, false, false)
        N.FREEZE_ENTITY_POSITION(tripodObj, true)
        N.SET_ENTITY_COLLISION(tripodObj, false, false)
        N.SET_ENTITY_COORDS_NO_OFFSET(tripodObj, 0.0, 0.0, -100.0, false, false, false)
    end

    local function tripodModelLoaded()
        return tripodHash ~= nil and truthy(N.HAS_MODEL_LOADED(tripodHash))
    end

    local function showTripod(ped, heading)
        if not tripodUsable then return end
        local px, py, pz = vec3(N.GET_ENTITY_COORDS(ped, true))
        local tx, ty, tz = vec3(N.GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS(ped, TRIPOD_SIDE, TRIPOD_FORWARD, TRIPOD_Z))

        if not tripodAlive() then
            tripodObj = nil
            if not tripodModelLoaded() then
                notify("Tripod: model '" .. TRIPOD_MODEL .. "' belum ter-load.")
                return
            end
            local obj, got = tryCreateTripod(px, py, pz)
            if not obj then
                notify("Tripod: CREATE_OBJECT gagal, hasil=" .. table.concat(got, ","))
                return
            end
            tripodObj = obj
            if TRIPOD_DEBUG then
                notify("Tripod dibuat: handle=" .. tostring(obj) .. " ada=" .. tostring(N.DOES_ENTITY_EXIST(obj)))
            end
            N.SET_ENTITY_AS_MISSION_ENTITY(tripodObj, true, true)
            N.SET_MODEL_AS_NO_LONGER_NEEDED(tripodHash)
        end

        N.SET_ENTITY_COLLISION(tripodObj, false, false)
        N.FREEZE_ENTITY_POSITION(tripodObj, false)
        N.SET_ENTITY_COORDS_NO_OFFSET(tripodObj, tx, ty, tz, false, false, false)
        N.SET_ENTITY_HEADING(tripodObj, (heading + TRIPOD_HEADING_OFFSET) % 360.0)
        N.SET_ENTITY_VISIBLE(tripodObj, true, false)
        N.FREEZE_ENTITY_POSITION(tripodObj, true)
    end

    -- ============================================================
    --  CLEANUP
    -- ============================================================
    local function cleanup()
        hideTripod()   -- joget selesai/berhenti -> tripod dihilangkan
        local ped = N.PLAYER_PED_ID()
        if ped and truthy(N.DOES_ENTITY_EXIST(ped)) then
            local any = false
            for st = 1, #ANIMS do
                if isPlaying(ped, st) then
                    N.STOP_ANIM_TASK(ped, ANIMS[st].dict, ANIMS[st].clip, 1.0)
                    any = true
                end
            end
            if any then N.CLEAR_PED_TASKS(ped) end
        end

        -- makmum: hentikan & sembunyikan bertahap (processKills), BUKAN DELETE_PED
        for i = 1, #npcs do
            queueHide(npcs[i])
        end
        npcs = {}

        -- Model & anim dict sengaja TIDAK dilepas: makmum yang disembunyikan masih
        -- dipakai ulang, dan melepas dict saat ped masih ada bisa bikin crash.
        modelHashes = {}

        mode  = nil
        stage = 1
        state = ST_IDLE
    end

    -- ============================================================
    --  MENU
    -- ============================================================
    local function drawMenu()
        local cx, top = 0.5, 0.36
        local w, rowH = 0.24, 0.045
        local n = #MENU_ITEMS
        local h = 0.05 + rowH * n + 0.045

        drawRect(cx, top + h / 2, w, h, 12, 18, 14, 215)
        drawRect(cx, top + 0.0225, w, 0.045, 20, 110, 70, 235)
        drawText("JOGET SADBOR", cx, top + 0.006, 0.45, 255, 255, 255, 255, true)

        for i = 1, n do
            local y = top + 0.05 + rowH * (i - 1)
            if i == menuIndex then
                drawRect(cx, y + rowH / 2, w - 0.01, rowH - 0.004, 255, 255, 255, 45)
            end
            drawText(MENU_ITEMS[i], cx, y + 0.008, 0.38, 255, 255, 255, 255, true)
        end

        drawText("~INPUT_FRONTEND_UP~~INPUT_FRONTEND_DOWN~ Pilih   ~INPUT_FRONTEND_ACCEPT~ Mulai   ~INPUT_FRONTEND_CANCEL~ Tutup",
            cx, top + h - 0.032, 0.27, 200, 200, 200, 230, true)
    end

    local function startLoading(selected)
        for st = 1, #ANIMS do
            if not truthy(N.DOES_ANIM_DICT_EXIST(ANIMS[st].dict)) then
                notify("Animasi tidak ditemukan: " .. ANIMS[st].dict)
                state = ST_IDLE
                return
            end
        end

        mode = selected
        for st = 1, #ANIMS do
            N.REQUEST_ANIM_DICT(ANIMS[st].dict)
        end

        tripodHash   = N.GET_HASH_KEY(TRIPOD_MODEL)
        tripodUsable = tripodModelKnown()
        if tripodUsable then
            N.REQUEST_MODEL(tripodHash)
        else
            notify("Model '" .. TRIPOD_MODEL .. "' tidak ada di game, joget tanpa tripod.")
        end

        modelHashes = {}
        if mode == "jamaah" then
            for i = 1, #JAMAAH_MODELS do
                local hash = N.GET_HASH_KEY(JAMAAH_MODELS[i])
                if hash then
                    modelHashes[#modelHashes + 1] = hash
                    N.REQUEST_MODEL(hash)
                end
            end
        end

        loadStart = now()
        state = ST_LOADING
    end

    local function handleMenu(ped)
        if truthy(N.IS_ENTITY_DEAD(ped, false)) or truthy(N.IS_PED_IN_ANY_VEHICLE(ped, false)) then
            state = ST_IDLE
            return
        end

        drawMenu()

        if pressed(CTRL.UP) then
            menuIndex = menuIndex - 1
            if menuIndex < 1 then menuIndex = #MENU_ITEMS end
        elseif pressed(CTRL.DOWN) then
            menuIndex = menuIndex + 1
            if menuIndex > #MENU_ITEMS then menuIndex = 1 end
        elseif pressed(CTRL.BACK) or pressed(CTRL.BACK2) then
            state = ST_IDLE
        elseif pressed(CTRL.SELECT) or pressed(CTRL.SELECT2) then
            startLoading(menuIndex == 1 and "sendiri" or "jamaah")
        end
    end

    -- ============================================================
    --  LOADING -> MULAI SHOLAT
    -- ============================================================
    local function allLoaded()
        for st = 1, #ANIMS do
            if not truthy(N.HAS_ANIM_DICT_LOADED(ANIMS[st].dict)) then
                return false
            end
        end
        for i = 1, #modelHashes do
            if not truthy(N.HAS_MODEL_LOADED(modelHashes[i])) then
                return false
            end
        end
        -- tripod: ditunggu sebentar saja, kalau tak kunjung ada joget tetap jalan tanpa tripod
        if tripodUsable and not tripodAlive() and not tripodModelLoaded()
           and (now() - loadStart) < TRIPOD_LOAD_WAIT then
            return false
        end
        return true
    end

    local function startPrayer()
        local ped = N.PLAYER_PED_ID()

        if truthy(N.IS_ENTITY_DEAD(ped, false)) or truthy(N.IS_PED_IN_ANY_VEHICLE(ped, false)) then
            cleanup()
            return
        end

        processKills(true)   -- pastikan NPC lama tidak disembunyikan setelah dipakai ulang

        local heading = N.GET_ENTITY_HEADING(ped) or 0.0
        npcs = {}

        if mode == "jamaah" and #modelHashes > 0 then
            for i = 1, #JAMAAH_OFFSETS do
                local off = JAMAAH_OFFSETS[i]
                local x, y, z = vec3(N.GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS(ped, off[1], off[2], 0.0))
                local npc = npcPool[i]

                if exists(npc) then
                    -- pakai ulang makmum yang tersembunyi dari sholat sebelumnya
                    N.SET_ENTITY_COORDS_NO_OFFSET(npc, x, y, z, false, false, false)
                    N.SET_ENTITY_HEADING(npc, heading)
                    N.FREEZE_ENTITY_POSITION(npc, false)
                    N.SET_ENTITY_COLLISION(npc, true, true)
                    N.SET_ENTITY_VISIBLE(npc, true, false)
                else
                    local hash = modelHashes[((i - 1) % #modelHashes) + 1]
                    npc = N.CREATE_PED(4, hash, x, y, z, heading, false, false)
                    if exists(npc) then
                        N.SET_ENTITY_AS_MISSION_ENTITY(npc, true, true)
                        N.SET_BLOCKING_OF_NON_TEMPORARY_EVENTS(npc, true)
                        N.SET_ENTITY_INVINCIBLE(npc, true)
                        N.SET_PED_CAN_RAGDOLL(npc, false)
                        npcPool[i] = npc
                    else
                        npc = nil
                    end
                end

                if npc then
                    playAnim(npc, 1)
                    npcs[#npcs + 1] = npc
                end
            end
        end

        showTripod(ped, heading)   -- tripod muncul di depan pemain, menghadap pemain

        stage = 1
        playAnim(ped, 1)

        state        = ST_PRAYING
        startTime    = now()
        stageStart   = startTime
        lastCheck    = startTime
        lastNpcCheck = startTime
    end

    local function handleLoading()
        for st = 1, #ANIMS do
            N.REQUEST_ANIM_DICT(ANIMS[st].dict)
        end
        if tripodUsable and not tripodAlive() then N.REQUEST_MODEL(tripodHash) end

        if allLoaded() then
            startPrayer()
        elseif now() - loadStart > LOAD_TIMEOUT then
            cleanup()
            notify("Gagal memuat animasi / model. Coba lagi.")
        end
    end

    -- ============================================================
    --  SEDANG SHOLAT
    -- ============================================================
    -- pindah ke anim berikutnya: pemain + semua NPC serentak
    local function advanceStage(ped)
        stage = stage + 1
        stageStart = now()
        playAnim(ped, stage)
        for i = 1, #npcs do
            local npc = npcs[i]
            if exists(npc) then playAnim(npc, stage) end
        end
    end

    local function handlePraying(ped)
        disableList(BLOCKED_WHILE_PRAYING)

        local label = (mode == "jamaah") and "Joget Sadbor (bareng)" or "Joget Sadbor"
        drawText(label .. " (" .. stage .. "/" .. #ANIMS .. ")  -  tekan ~INPUT_FRONTEND_CANCEL~ untuk berhenti",
            0.5, 0.92, 0.4, 255, 255, 255, 235, true)

        if pressed(CTRL.BACK) or pressed(CTRL.BACK2) then
            cleanup()
            return
        end

        if truthy(N.IS_ENTITY_DEAD(ped, false)) or truthy(N.IS_PED_IN_ANY_VEHICLE(ped, false)) then
            cleanup()
            return
        end

        local t = now()
        local inGrace = (t - stageStart) < STAGE_GRACE

        -- cek progres anim pemain (tiap 100 ms): kalau sudah selesai -> lanjut anim berikutnya
        if t - lastCheck >= 100 then
            lastCheck = t

            if not inGrace then
                local playing  = isPlaying(ped, stage)
                local finished = (not playing) or animProgress(ped, stage) >= STAGE_DONE_AT

                if finished then
                    if stage < #ANIMS then
                        advanceStage(ped)
                        return
                    elseif (not LOOP_LAST_ANIM) or (not playing) then
                        cleanup()      -- anim terakhir selesai -> sesi berakhir
                        return
                    end
                end
            end
        end

        -- jaga NPC tetap memutar anim yang sedang berlaku (tiap 500 ms)
        if t - lastNpcCheck >= 500 then
            lastNpcCheck = t
            if not inGrace then
                for i = 1, #npcs do
                    local npc = npcs[i]
                    if exists(npc) and not isPlaying(npc, stage) then
                        playAnim(npc, stage)
                    end
                end
            end
        end
    end

    -- ============================================================
    --  LOOP UTAMA
    -- ============================================================
    local function frame()
        -- matikan aksi asli SEBELUM membaca tombol (supaya panah atas tidak buka HP, dll)
        if state == ST_MENU then
            for _, c in pairs(CTRL) do
                N.DISABLE_CONTROL_ACTION(0, c, true)
            end
            disableList(BLOCKED_IN_MENU)
        end

        poll()
        processKills()   -- bersihkan makmum bertahap (1 per frame), juga saat state IDLE

        if not M.enabled then
            if state ~= ST_IDLE then cleanup() end
            return
        end

        local ped = N.PLAYER_PED_ID()
        if not ped then return end

        if state == ST_IDLE then
            if (pressed(CTRL.OPEN) or pressed(CTRL.OPEN2)) and not truthy(N.IS_ENTITY_DEAD(ped, false)) then
                if truthy(N.IS_PED_IN_ANY_VEHICLE(ped, false)) then
                    notify("Turun dari kendaraan dulu untuk joget sadbor.")
                else
                    menuIndex = 1
                    state = ST_MENU
                end
            end
        elseif state == ST_MENU then
            handleMenu(ped)
        elseif state == ST_LOADING then
            handleLoading()
        elseif state == ST_PRAYING then
            handlePraying(ped)
        end
    end

    local function drawDebug()
        local txt = string.format("[JOGET SADBOR] frame=%d on=%s state=%d kanan=%s",
            frameCount, tostring(M.enabled), state, tostring(keys[CTRL.OPEN]))
        local miss = {}
        for name in pairs(missing) do
            miss[#miss + 1] = name
            if #miss >= 3 then break end
        end
        if #miss > 0 then txt = txt .. "  MISSING: " .. table.concat(miss, ",") end
        if lastNativeErr then txt = txt .. "  NERR: " .. lastNativeErr:sub(1, 60) end
        if lastError then txt = txt .. "  ERR: " .. lastError:sub(1, 80) end
        drawText(txt, 0.01, 0.01, 0.3, 255, 230, 0, 255, false)
    end

    function M.onFrame()
        frameCount = frameCount + 1
        local ok, err = pcall(frame)
        if not ok then
            pcall(cleanup)
            err = tostring(err)
            if err ~= lastError then
                lastError = err
                if print then print("[joget_sadbor] error: " .. err) end
            end
        end
        if DEBUG then pcall(drawDebug) end
    end

    function M.onShutdown()
        pcall(cleanup)
        pcall(processKills, true)   -- sembunyikan semua makmum sekarang (script dimatikan)
    end

    function M.setEnabled(on)
        M.enabled = on and true or false
        if not M.enabled then pcall(cleanup) end
    end

    function M.toggle()
        M.setEnabled(not M.enabled)
        return M.enabled
    end

    return { onFrame = M.onFrame, onShutdown = M.onShutdown }
end
----------------------------------------------------------------------
-- 11) MODE SINEMATIK  (cinema.lua)
-- Aktifkan lewat menu hub, lalu TAHAN L1 + R1 untuk masuk/keluar mode sinematik.
----------------------------------------------------------------------
local function createCinema()
    --[[ cinema.lua (DIGABUNG ke hub)

      cinema.lua -- Mode Sinematik: kamera bebas + jalur kamera (keyframe) + mode rekam + ekspor

      BUKA/TUTUP MODE SINEMATIK : tahan L1 lalu tekan R1 (atau sebaliknya)

      DI DALAM MODE SINEMATIK
        Stick kiri / kanan ... gerak / lihat        L2 / R2 ........ turun / naik
        L3 ................... mode cepat (toggle)   R3 ............ slow-mo dunia (toggle)
        X (silang) ........... tambah keyframe       Kotak .......... putar / hentikan pratinjau jalur
        Segitiga ............. hapus keyframe terakhir
        Lingkaran ............ REC: hitung mundur 3 detik -> jalur diputar tanpa HUD + bar sinematik
        D-pad atas / bawah ... FOV  -/+              D-pad kiri/kanan  durasi keyframe berikutnya -/+
        L1 + Kotak ........... SIMPAN jalur ke slot  R1 + Kotak ...... MUAT jalur dari slot
        L1 + D-pad kiri/kanan  ganti slot (1..5)     L1 + Lingkaran .. hapus semua keyframe
        R1 + D-pad atas ...... ganti filter warna    R1 + D-pad bawah  DOF (blur latar) on/off

      EKSPOR
        Jalur disimpan ke  /data/GoldHEN/scripthook/cinema/shotN.txt  (teks biasa, bisa disalin
        lewat USB / FTP dan dibagikan). Butuh .prx hasil build terbaru (native.writefile); kalau
        belum ada, jalur dicetak ke scripthook.log.

      VIDEO
        Script TIDAK bisa meng-encode video sendiri. Rekam videonya dengan fitur bawaan PS4:
        ketuk SHARE dua kali saat hitung mundur REC (default PS4 = mulai/stop rekam), lalu ketuk
        SHARE dua kali lagi saat tulisan SELESAI muncul. Hasilnya ada di Galeri Tangkapan Layar
        PS4; salin ke USB lewat  Pengaturan > Penyimpanan > Galeri Tangkapan Layar.
    ]]

    -- ============================================================
    --  AKSES NATIVE AMAN
    -- ============================================================
    local unpack = table.unpack or unpack

    local function lookup(name)
        local nat = HubNative -- proxy hub: input dipalsukan saat menu hub terbuka
        local f = nat and nat[name]
        if f == nil then f = _G[name] end
        return f
    end

    local lastNativeErr
    local function _perr(name, ok, ...)
        if ok then return ... end
        lastNativeErr = name .. ": " .. tostring((...))
        return nil
    end
    local function ncall(name, ...)
        local f = lookup(name)
        if not f then return nil end
        return _perr(name, pcall(f, ...))
    end

    local N = setmetatable({}, {
        __index = function(t, name)
            local fn = function(...) return ncall(name, ...) end
            rawset(t, name, fn)
            return fn
        end,
    })

    local function truthy(v) return v == true or (type(v) == "number" and v ~= 0) end
    local function F(v) return (tonumber(v) or 0) + 0.0 end   -- paksa float (argumen native float TIDAK boleh integer Lua)
    local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end

    -- ============================================================
    --  CONFIG
    -- ============================================================
    local CFG = {
        -- id kontrol (INPUT_FRONTEND_*): 201 X, 202 Lingkaran, 203 Kotak, 204 Segitiga, 205 L1, 206 R1,
        -- 207 L2, 208 R2, 209 L3, 210 R3, 187 bawah, 188 atas, 189 kiri, 190 kanan
        X = 201, CIRCLE = 202, SQUARE = 203, TRIANGLE = 204, L1 = 205, R1 = 206,
        L2 = 207, R2 = 208, L3 = 209, R3 = 210,
        DPAD_DOWN = 187, DPAD_UP = 188, DPAD_LEFT = 189, DPAD_RIGHT = 190,
        MOVE_LR = 30, MOVE_UD = 31, LOOK_LR = 1, LOOK_UD = 2,

        moveSpeed   = 6.0,     -- m/detik
        fastFactor  = 4.0,     -- pengali saat mode cepat
        lookSpeed   = 90.0,    -- derajat/detik pada defleksi stick penuh
        deadzone    = 0.12,
        fovMin      = 8.0, fovMax = 90.0, fovStep = 1.0,
        defaultDur  = 4.0,     -- detik antar keyframe
        durStep     = 0.5, durMin = 0.5, durMax = 30.0,
        countdownMs = 3000,
        doneMs      = 5000,    -- lama tulisan SELESAI
        barH        = 0.122,   -- tinggi bar sinematik 2.35:1 (pecahan layar)
        easeInOut   = true,    -- awal/akhir jalur melambat halus
        slowmoScale = 0.3,
        slots       = 5,
        filters     = { false, "cinema", "CAMERA_BW", "NG_filmic03" },   -- false = tanpa filter
        maxKeys     = 40,
        carMinSpeed = 6.0,     -- m/detik: kecepatan minimum mobil saat autopilot (~22 km/j)
        carMaxSpeed = 25.0,    -- m/detik: batas atas autopilot (~90 km/j)
        carDriveStyle = 786603, -- gaya nyetir AI "normal" (patuh lalu lintas)
    }

    -- ============================================================
    --  STATE
    -- ============================================================
    local S = {
        mode = "off",                       -- off | free | play | countdown | done
        cam = nil,
        x = 0.0, y = 0.0, z = 0.0, rx = 0.0, ry = 0.0, rz = 0.0, fov = 50.0,
        keys = {},
        nextDur = CFG.defaultDur,
        slot = 1,
        fast = false, slowmo = false, dof = false, filterIdx = 1,
        playStart = 0, playTotal = 0, playClean = false,
        modeT0 = 0, lastT = 0,
        toast = nil, toastUntil = 0,
    lock = 0,                 -- kunci kamera: 0 = bebas | 1 = IKUT target | 2 = IKUT + BIDIK target
    ltx = nil, lty = 0.0, ltz = 0.0,   -- posisi target frame lalu (untuk ikut bergerak)
    rel = false, aim = false, -- jalur disimpan RELATIF ke target (rel) / kamera membidik target (aim)
    }
    _G.CinemaActive = false

    local function now() return ncall("GET_GAME_TIMER") or 0 end

    local function toast(msg, ms)
        S.toast = msg; S.toastUntil = now() + (ms or 2500)
        if Velora and Velora.Print then Velora.Print("[cinema] " .. msg) end
    end

    -- ============================================================
    --  INPUT
    -- ============================================================
    local function held(c)
        return truthy(ncall("IS_CONTROL_PRESSED", 0, c)) or truthy(ncall("IS_DISABLED_CONTROL_PRESSED", 0, c))
    end
    local function just(c)
        return truthy(ncall("IS_CONTROL_JUST_PRESSED", 0, c)) or truthy(ncall("IS_DISABLED_CONTROL_JUST_PRESSED", 0, c))
    end
    local function axis(c)
        local v = tonumber(ncall("GET_DISABLED_CONTROL_NORMAL", 0, c)) or 0.0
        if math.abs(v) < CFG.deadzone then return 0.0 end
        return v
    end

    -- ============================================================
    --  GAMBAR
    -- ============================================================
    local function rect(x, y, w, h, r, g, b, a)
        N.DRAW_RECT(F(x), F(y), F(w), F(h), r, g, b, a)
    end

    local function drawText(text, x, y, scale, r, g, b, a, centre)
        if JISUNG_ICONS and JISUNG_ICONS.line(text, x, y, scale, r, g, b, a, 0, centre and "center" or nil) then return end
        N.SET_TEXT_FONT(0)
        N.SET_TEXT_SCALE(0.0, F(scale))
        N.SET_TEXT_COLOUR(r, g, b, a)
        N.SET_TEXT_DROPSHADOW(1, 0, 0, 0, 255)
        if centre then N.SET_TEXT_CENTRE(true) end
        N.BEGIN_TEXT_COMMAND_DISPLAY_TEXT("STRING")
        N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(text)
        N.END_TEXT_COMMAND_DISPLAY_TEXT(F(x), F(y), 0)
    end

    -- ============================================================
    --  KAMERA
    -- ============================================================
    local function camAlive()
        return S.cam ~= nil and truthy(ncall("DOES_CAM_EXIST", S.cam))
    end

    local function applyCam()
        if not camAlive() then
            -- kamera hilang (mis. script pemilik berakhir): buat ulang supaya layar tidak balik ke kamera game
            S.cam = ncall("CREATE_CAM", "DEFAULT_SCRIPTED_CAMERA", true)
            if not S.cam or S.cam == 0 then S.cam = nil; return end
            N.SET_CAM_ACTIVE(S.cam, true)
            N.RENDER_SCRIPT_CAMS(true, false, 0, true, false, 0)
        end
        N.SET_CAM_COORD(S.cam, F(S.x), F(S.y), F(S.z))
        N.SET_CAM_ROT(S.cam, F(S.rx), F(S.ry), F(S.rz), 2)
        N.SET_CAM_FOV(S.cam, F(S.fov))
        N.SET_FOCUS_POS_AND_VEL(F(S.x), F(S.y), F(S.z), 0.0, 0.0, 0.0)   -- stream dunia di sekitar kamera
        if S.dof then
            local px, py, pz = ncall("GET_ENTITY_COORDS", ncall("PLAYER_PED_ID"), true)
            local d = 10.0
            if px then d = math.sqrt((px - S.x) ^ 2 + (py - S.y) ^ 2 + (pz - S.z) ^ 2) end
            N.SET_CAM_USE_SHALLOW_DOF_MODE(S.cam, true)
            N.SET_CAM_NEAR_DOF(S.cam, F(math.max(0.5, d * 0.7)))
            N.SET_CAM_FAR_DOF(S.cam, F(d * 1.6 + 2.0))
            N.SET_CAM_DOF_STRENGTH(S.cam, 1.0)
        else
            N.SET_CAM_USE_SHALLOW_DOF_MODE(S.cam, false)
        end
    end

    local function applyFilter()
        local f = CFG.filters[S.filterIdx]
        if f then N.SET_TIMECYCLE_MODIFIER(f) else N.CLEAR_TIMECYCLE_MODIFIER() end
    end

    local function applyTimeScale()
        N.SET_TIME_SCALE(F(S.slowmo and CFG.slowmoScale or 1.0))
    end

    local function enter()
        local ped = ncall("PLAYER_PED_ID")
        if not ped or ped == 0 then return end
        if truthy(ncall("IS_SCREEN_FADED_OUT")) then return end
        local x, y, z = ncall("GET_GAMEPLAY_CAM_COORD")
        local rx, ry, rz = ncall("GET_GAMEPLAY_CAM_ROT", 2)
        if not x then return end
        S.x, S.y, S.z = x, y, z
        S.rx, S.ry, S.rz = rx or 0.0, ry or 0.0, rz or 0.0
        S.fov = tonumber(ncall("GET_GAMEPLAY_CAM_FOV")) or 50.0
        S.cam = nil
        applyCam()
        if not S.cam then toast("Gagal membuat kamera"); return end
        -- Kalau pemain di dalam mobil: mobil dijalankan otomatis (AI) selagi kamera bebas dipakai,
        -- jadi mobil TIDAK berhenti/macet saat kontrol pemain dimatikan.
        S.autoDrive = false
        if truthy(ncall("IS_PED_IN_ANY_VEHICLE", ped, false)) then
            local veh = ncall("GET_VEHICLE_PED_IS_IN", ped, false)
            if veh and veh ~= 0 then
                local spd = tonumber(ncall("GET_ENTITY_SPEED", veh)) or 0.0
                if spd > 1.0 then                       -- hanya kalau mobil memang sedang jalan
                    spd = clamp(spd, CFG.carMinSpeed, CFG.carMaxSpeed)
                    ncall("TASK_VEHICLE_DRIVE_WANDER", ped, veh, F(spd), CFG.carDriveStyle)
                    S.autoDrive = true
                end
            end
        end
        N.SET_PLAYER_CONTROL(ncall("PLAYER_ID"), false, 0)
        N.DISPLAY_RADAR(false)
        S.mode = "free"; _G.CinemaActive = true
        applyFilter()
        toast("Mode Sinematik ON", 2000)
    end

    local function leave()
        local cam = S.cam
        -- SELALU matikan render kamera script, walau handle kamera sudah mati (sebelumnya dilewati
        -- kalau DOES_CAM_EXIST false -> layar nyangkut di kamera script). 6 argumen seperti di bilyar.
        N.RENDER_SCRIPT_CAMS(false, false, 0, true, false, 0)
        if cam and truthy(ncall("DOES_CAM_EXIST", cam)) then
            N.SET_CAM_ACTIVE(cam, false)
            N.DESTROY_CAM(cam, false)
        end
        S.cam = nil
        N.CLEAR_FOCUS()
        N.SET_PLAYER_CONTROL(ncall("PLAYER_ID"), true, 0)
        if S.autoDrive then                             -- kembalikan setir ke pemain
            local ped = ncall("PLAYER_PED_ID")
            if ped and ped ~= 0 then ncall("CLEAR_PED_TASKS", ped) end
            S.autoDrive = false
        end
        N.DISPLAY_HUD(true); N.DISPLAY_RADAR(true)
        N.SET_TIME_SCALE(1.0)
        N.CLEAR_TIMECYCLE_MODIFIER()
        -- kamera gameplay balik ke belakang pemain/kendaraan (heading/pitch relatif = 0)
        N.SET_GAMEPLAY_CAM_RELATIVE_HEADING(F(0.0))
        N.SET_GAMEPLAY_CAM_RELATIVE_PITCH(F(0.0), F(1.0))
        S.mode = "off"; S.slowmo = false; S.fast = false; S.lock = 0; S.ltx = nil
        S.cleanupFrames = 5                             -- ulangi pelepasan kamera beberapa frame (lihat frame())
        _G.CinemaActive = false
    end

    -- ============================================================
    --  KUNCI KAMERA KE PEMAIN / KENDARAAN YANG DITUMPANGI
    --  Target = kendaraan kalau pemain sedang di dalam kendaraan, kalau tidak = ped pemain.
    -- ============================================================
    local function targetEntity()
        local ped = ncall("PLAYER_PED_ID")
        if not ped or ped == 0 then return nil, false end
        if truthy(ncall("IS_PED_IN_ANY_VEHICLE", ped, false)) then
            local veh = ncall("GET_VEHICLE_PED_IS_IN", ped, false)
            if veh and veh ~= 0 then return veh, true end
        end
        return ped, false
    end

    local function targetPos()
        local e = targetEntity()
        if not e then return nil end
        local x, y, z = ncall("GET_ENTITY_COORDS", e, true)
        return x, y, z
    end

    local function atan2(y, x)          -- Lua 5.1 punya math.atan2; Lua 5.3+ pakai math.atan(y, x)
        if math.atan2 then return math.atan2(y, x) end
        return math.atan(y, x)
    end

    local function aimAtTarget(tx, ty, tz)      -- arahkan rotasi kamera ke target (+0.5 m biar tidak ke kaki/roda)
        local dx, dy, dz = tx - S.x, ty - S.y, (tz + 0.5) - S.z
        local h = math.sqrt(dx * dx + dy * dy)
        if h < 0.001 and math.abs(dz) < 0.001 then return end
        S.rz = math.deg(atan2(-dx, dy))
        S.rx = clamp(math.deg(atan2(dz, h)), -89.0, 89.0)
        S.ry = 0.0
    end

    local LOCK_NAMES = { [0] = "OFF", [1] = "IKUT", [2] = "IKUT+BIDIK" }

    local function cycleLock()
        S.lock = (S.lock + 1) % 3
        S.ltx = nil
        local _, isVeh = targetEntity()
        toast("Kunci kamera: " .. LOCK_NAMES[S.lock] .. (S.lock ~= 0 and (isVeh and " (kendaraan)" or " (pemain)") or ""), 2500)
    end

    -- ============================================================
    --  KEYFRAME + JALUR
    -- ============================================================
    local function addKey()
        if #S.keys >= CFG.maxKeys then toast("Maksimal " .. CFG.maxKeys .. " keyframe"); return end
        -- Terkunci -> keyframe disimpan RELATIF ke target (jalur ikut bergerak bersama mobil/pemain).
        local lockedNow = S.lock ~= 0
        local tx, ty, tz = targetPos()
        if lockedNow and not tx then toast("Target kunci tidak ditemukan"); return end
        if #S.keys == 0 then
            S.rel, S.aim = lockedNow, (S.lock == 2)
        elseif S.rel ~= lockedNow then
            toast(lockedNow and "Jalur ini bebas (non-kunci): matikan kunci atau hapus semua keyframe"
                            or "Jalur ini terkunci: nyalakan kunci atau hapus semua keyframe", 3500)
            return
        end
        local rz = S.rz
        local prev = S.keys[#S.keys]
        if prev then                                  -- buka lilitan sudut supaya putaran lewat jalur terpendek
            while rz - prev.rz > 180 do rz = rz - 360 end
            while rz - prev.rz < -180 do rz = rz + 360 end
            S.rz = rz
        end
        local kx, ky, kz = S.x, S.y, S.z
if S.rel then kx, ky, kz = S.x - tx, S.y - ty, S.z - tz end
S.keys[#S.keys + 1] = { x = kx, y = ky, z = kz, rx = S.rx, ry = S.ry, rz = rz, fov = S.fov,
                                dur = (#S.keys == 0) and 0.0 or S.nextDur }
        toast(("Keyframe %d ditambah (durasi %.1fs)"):format(#S.keys, S.keys[#S.keys].dur))
    end

    local function delKey()
        if #S.keys == 0 then return end
        S.keys[#S.keys] = nil
        toast("Keyframe terakhir dihapus (" .. #S.keys .. " tersisa)")
    end

    local function totalTime()
        local t = 0.0
        for i = 2, #S.keys do t = t + S.keys[i].dur end
        return t
    end

    local function cr(p0, p1, p2, p3, u)                -- Catmull-Rom seragam
        return 0.5 * ((2 * p1) + (-p0 + p2) * u + (2 * p0 - 5 * p1 + 4 * p2 - p3) * u * u
            + (-p0 + 3 * p1 - 3 * p2 + p3) * u * u * u)
    end

    local function sampleKeys(e)
        local n = #S.keys
        local acc = 0.0
        for i = 1, n - 1 do
            local d = S.keys[i + 1].dur
            if e <= acc + d or i == n - 1 then
                local u = clamp((e - acc) / d, 0.0, 1.0)
                local a, b = S.keys[i], S.keys[i + 1]
                local p0 = S.keys[i - 1] or a
                local p3 = S.keys[i + 2] or b
                return cr(p0.x, a.x, b.x, p3.x, u), cr(p0.y, a.y, b.y, p3.y, u), cr(p0.z, a.z, b.z, p3.z, u),
                       cr(p0.rx, a.rx, b.rx, p3.rx, u), a.ry + (b.ry - a.ry) * u, cr(p0.rz, a.rz, b.rz, p3.rz, u),
                       a.fov + (b.fov - a.fov) * u
            end
            acc = acc + d
        end
    end

    local function startPlayback(clean)
        if #S.keys < 2 then toast("Butuh minimal 2 keyframe"); return false end
        S.playTotal = totalTime(); S.playStart = now(); S.playClean = clean; S.mode = "play"
        return true
    end

    local function stepPlayback(t)
        local e = (t - S.playStart) / 1000.0
        local p = clamp(e / S.playTotal, 0.0, 1.0)
        if CFG.easeInOut then p = p * p * (3 - 2 * p) end
        local x, y, z, rx, ry, rz, fov = sampleKeys(p * S.playTotal)
        if x then
    if S.rel then                                  -- jalur relatif: posisi = posisi target saat ini + offset
        local tx, ty, tz = targetPos()
        if tx then x, y, z = x + tx, y + ty, z + tz end
    end
    S.x, S.y, S.z, S.rx, S.ry, S.rz, S.fov = x, y, z, rx, ry, rz, fov
    if S.rel and S.aim then
        local tx, ty, tz = targetPos()
        if tx then aimAtTarget(tx, ty, tz) end
    end
end
        return e >= S.playTotal
    end

    -- ============================================================
    --  EKSPOR / IMPOR
    -- ============================================================
    local function serialize()
        local o = { "# cinema v1", ("OPT ease=%d filter=%d dof=%d rel=%d aim=%d"):format(CFG.easeInOut and 1 or 0, S.filterIdx,
            S.dof and 1 or 0, S.rel and 1 or 0, S.aim and 1 or 0) }
        for _, k in ipairs(S.keys) do
            o[#o + 1] = ("K %.3f %.3f %.3f %.3f %.3f %.3f %.2f %.2f"):format(k.x, k.y, k.z, k.rx, k.ry, k.rz, k.fov, k.dur)
        end
        return table.concat(o, "\n") .. "\n"
    end

    local function parse(text)
        local keys, rel, aim = {}, false, false
        for line in text:gmatch("[^\r\n]+") do
            local nums = {}
            if line:sub(1, 4) == "OPT " then
                rel = (line:match("rel=(%d)") == "1")
                aim = (line:match("aim=(%d)") == "1")
            end
            if line:sub(1, 2) == "K " then
                for v in line:sub(3):gmatch("%-?%d+%.?%d*") do nums[#nums + 1] = tonumber(v) end
                if #nums == 8 then
                    keys[#keys + 1] = { x = nums[1], y = nums[2], z = nums[3], rx = nums[4], ry = nums[5], rz = nums[6],
                                        fov = nums[7], dur = nums[8] }
                end
            end
            if #keys >= CFG.maxKeys then break end
        end
        return keys, rel, aim
    end

    local function slotName() return "shot" .. S.slot end

    local function saveSlot()
        if #S.keys == 0 then toast("Belum ada keyframe untuk disimpan"); return end
        local data = serialize()
        local wf = native and native.writefile
        if wf then
            local ok, res = pcall(wf, slotName(), data)
            if ok and res then toast("Jalur disimpan: cinema/" .. slotName() .. ".txt", 3000); return end
        end
        log("[cinema] ekspor (slot " .. S.slot .. "):\n" .. data)       -- cadangan: cetak ke scripthook.log
        toast("Tidak bisa tulis file; jalur dicetak ke scripthook.log", 3500)
    end

    local function loadSlot()
        local rf = native and native.readfile
        if not rf then toast("Muat file butuh .prx versi terbaru"); return end
        local ok, text = pcall(rf, slotName())
        if not ok or not text then toast("Slot " .. S.slot .. " kosong"); return end
        local keys, rel, aim = parse(text)
        if #keys == 0 then toast("File slot " .. S.slot .. " tidak valid"); return end
        S.keys, S.rel, S.aim = keys, rel, aim
        toast(("Slot %d dimuat (%d keyframe, %.1fs)"):format(S.slot, #keys, totalTime()), 3000)
    end

    -- ============================================================
    --  LOOP UTAMA
    -- ============================================================
    local function drawOverlay(t)
        if S.mode == "play" and S.playClean then return end
        if S.mode == "countdown" then
            local left = math.max(0, CFG.countdownMs - (t - S.modeT0))
            drawText(("REC dalam %d"):format(math.ceil(left / 1000)), 0.5, 0.40, 1.6, 255, 60, 60, 255, true)
            drawText("Ketuk SHARE 2x sekarang untuk mulai rekam video", 0.5, 0.50, 0.55, 255, 255, 255, 255, true)
            return
        end
        if S.mode == "done" then
            drawText("SELESAI", 0.5, 0.40, 1.6, 90, 255, 120, 255, true)
            drawText("Ketuk SHARE 2x untuk menghentikan rekaman", 0.5, 0.50, 0.55, 255, 255, 255, 255, true)
            return
        end
        -- PANEL PETUNJUK DI SISI KIRI (mode bebas / pratinjau) -- di luar area bar atas/bawah & aman di TV
        local filt = CFG.filters[S.filterIdx] or "off"
        local flags = (S.fast and "CEPAT " or "") .. (S.slowmo and "SLOMO " or "") .. (S.dof and "DOF " or "")
        local lines = {
            { "KEY " .. #S.keys .. "   slot " .. S.slot, 255, 255, 255 },
            { ("FOV %.0f   durasi %.1fs"):format(S.fov, S.nextDur), 255, 255, 255 },
            { "filter " .. tostring(filt) .. (flags ~= "" and ("   " .. flags) or ""), 255, 255, 255 },
            { "Kunci: " .. LOCK_NAMES[S.lock] .. (S.rel and "   (jalur relatif)" or ""), 120, 220, 255 },
{ S.autoDrive and "Mobil: jalan otomatis" or "Mobil: -", 120, 220, 255 },
            { "", 0, 0, 0 },
            { "~INPUT_FRONTEND_ACCEPT~  tambah keyframe", 210, 210, 210 },
            { "~INPUT_FRONTEND_X~  putar pratinjau", 210, 210, 210 },
            { "~INPUT_FRONTEND_Y~  hapus keyframe", 210, 210, 210 },
            { "~INPUT_FRONTEND_CANCEL~  REC 3 detik", 210, 210, 210 },
            { "~INPUT_FRONTEND_UP~~INPUT_FRONTEND_DOWN~  FOV", 210, 210, 210 },
            { "~INPUT_FRONTEND_LEFT~~INPUT_FRONTEND_RIGHT~  durasi", 210, 210, 210 },
            { "~INPUT_FRONTEND_LT~ / ~INPUT_FRONTEND_RT~  turun / naik", 210, 210, 210 },
            { "~INPUT_FRONTEND_LS~ cepat     ~INPUT_FRONTEND_RS~ slow-mo", 210, 210, 210 },
            { "~INPUT_FRONTEND_LB~+~INPUT_FRONTEND_X~  simpan slot", 210, 210, 210 },
            { "~INPUT_FRONTEND_RB~+~INPUT_FRONTEND_X~  muat slot", 210, 210, 210 },
            { "~INPUT_FRONTEND_LB~+~INPUT_FRONTEND_LEFT~~INPUT_FRONTEND_RIGHT~  slot", 210, 210, 210 },
            { "~INPUT_FRONTEND_LB~+~INPUT_FRONTEND_CANCEL~  hapus semua", 210, 210, 210 },
            { "~INPUT_FRONTEND_RB~+~INPUT_FRONTEND_UP~  filter", 210, 210, 210 },
            { "~INPUT_FRONTEND_RB~+~INPUT_FRONTEND_DOWN~  DOF", 210, 210, 210 },
{ "~INPUT_FRONTEND_RB~+~INPUT_FRONTEND_Y~  kunci kamera", 210, 210, 210 },
            { "~INPUT_FRONTEND_LB~+~INPUT_FRONTEND_RB~  keluar", 255, 220, 90 },
        }
        local px, py, pw = 0.015, 0.20, 0.25
        local lh = 0.0255
        local ph = 0.045 + #lines * lh
        rect(px + pw / 2, py + ph / 2, pw, ph, 0, 0, 0, 170)
        drawText("MODE SINEMATIK", px + 0.01, py + 0.006, 0.40, 255, 90, 90, 255)
        for i, l in ipairs(lines) do
            if l[1] ~= "" then
                drawText(l[1], px + 0.01, py + 0.030 + (i - 1) * lh, 0.29, l[2], l[3], l[4], 255)
            end
        end
        if lastNativeErr then drawText("NERR " .. lastNativeErr:sub(1, 70), 0.02, 0.02, 0.3, 255, 200, 0, 255) end
    end

    local function frame()
        local t = now()
        local dt = clamp((t - S.lastT) / 1000.0, 0.0, 0.1)
        if S.lastT == 0 then dt = 0.0 end
        S.lastT = t

        if S.mode == "off" then
            if (S.cleanupFrames or 0) > 0 then           -- pastikan kamera gameplay benar-benar kembali
                S.cleanupFrames = S.cleanupFrames - 1
                N.RENDER_SCRIPT_CAMS(false, false, 0, true, false, 0)
                N.SET_PLAYER_CONTROL(ncall("PLAYER_ID"), true, 0)
            elseif held(CFG.L1) and held(CFG.R1) and (just(CFG.L1) or just(CFG.R1)) then
                enter()
            end
            return
        end

        if truthy(ncall("IS_PAUSE_MENU_ACTIVE")) then return end

        -- toggle keluar
        if held(CFG.L1) and held(CFG.R1) and (just(CFG.L1) or just(CFG.R1)) then
            leave(); toast("Mode Sinematik OFF", 1500); return
        end

        -- state mesin
        if S.mode ~= "free" then S.ltx = nil end
        if S.mode == "countdown" then
            N.DISPLAY_HUD(false)
            if t - S.modeT0 >= CFG.countdownMs then startPlayback(true) end
        elseif S.mode == "play" then
            if S.playClean then N.DISPLAY_HUD(false) end
            if just(CFG.SQUARE) or just(CFG.CIRCLE) then S.mode = "free"; toast("Playback dihentikan")
            elseif stepPlayback(t) then
                if S.playClean then S.mode = "done"; S.modeT0 = t else S.mode = "free"; toast("Pratinjau selesai") end
            end
        elseif S.mode == "done" then
            if t - S.modeT0 >= CFG.doneMs then S.mode = "free"; N.DISPLAY_HUD(true); N.DISPLAY_RADAR(false) end
        else -- free
            N.DISPLAY_HUD(true); N.DISPLAY_RADAR(false)
            local l1, r1 = held(CFG.L1), held(CFG.R1)

            -- kunci kamera: ikut bergerak sebesar perpindahan target sejak frame lalu
            local ltx_, lty_, ltz_ = targetPos()
            if S.lock ~= 0 and ltx_ then
                if S.ltx then
                    S.x = S.x + (ltx_ - S.ltx); S.y = S.y + (lty_ - S.lty); S.z = S.z + (ltz_ - S.ltz)
                end
                S.ltx, S.lty, S.ltz = ltx_, lty_, ltz_
            else
                S.ltx = nil
            end

            -- gerak & lihat
            local sp = CFG.moveSpeed * (S.fast and CFG.fastFactor or 1.0) * (S.fov / 50.0)
            local lx, ly = axis(CFG.MOVE_LR), axis(CFG.MOVE_UD)
            local ax, ay = axis(CFG.LOOK_LR), axis(CFG.LOOK_UD)
            local up = (held(CFG.R2) and 1.0 or 0.0) - (held(CFG.L2) and 1.0 or 0.0)
            if S.lock ~= 2 then                               -- mode BIDIK: rotasi otomatis, stick kanan tidak memutar
                S.rz = S.rz - ax * CFG.lookSpeed * dt * (S.fov / 50.0)
                S.rx = clamp(S.rx - ay * CFG.lookSpeed * dt * (S.fov / 50.0), -89.0, 89.0)
            end
            local yaw, pit = math.rad(S.rz), math.rad(S.rx)
            local fx, fy, fz = -math.sin(yaw) * math.cos(pit), math.cos(yaw) * math.cos(pit), math.sin(pit)
            local rxv, ryv = math.cos(yaw), math.sin(yaw)
            S.x = S.x + (fx * -ly + rxv * lx) * sp * dt
            S.y = S.y + (fy * -ly + ryv * lx) * sp * dt
            S.z = S.z + (fz * -ly) * sp * dt + up * sp * dt
            if S.lock == 2 and ltx_ then
                aimAtTarget(ltx_, lty_, ltz_)
                S.ltx, S.lty, S.ltz = ltx_, lty_, ltz_
            end

            -- tombol
            if l1 and just(CFG.SQUARE) then saveSlot()
            elseif r1 and just(CFG.SQUARE) then loadSlot()
            elseif r1 and just(CFG.TRIANGLE) then cycleLock()
            elseif l1 and just(CFG.CIRCLE) then S.keys = {}; S.rel, S.aim = false, false; toast("Semua keyframe dihapus")
            elseif l1 and just(CFG.DPAD_LEFT) then S.slot = (S.slot - 2) % CFG.slots + 1; toast("Slot " .. S.slot)
            elseif l1 and just(CFG.DPAD_RIGHT) then S.slot = S.slot % CFG.slots + 1; toast("Slot " .. S.slot)
            elseif r1 and just(CFG.DPAD_UP) then S.filterIdx = S.filterIdx % #CFG.filters + 1; applyFilter()
            elseif r1 and just(CFG.DPAD_DOWN) then S.dof = not S.dof; toast("DOF " .. (S.dof and "ON" or "OFF"))
            elseif not l1 and not r1 then
                if just(CFG.X) then addKey()
                elseif just(CFG.SQUARE) then startPlayback(false)
                elseif just(CFG.TRIANGLE) then delKey()
                elseif just(CFG.CIRCLE) then
                    if #S.keys >= 2 then S.mode = "countdown"; S.modeT0 = t; applyFilter() else toast("Butuh minimal 2 keyframe") end
                elseif just(CFG.L3) then S.fast = not S.fast
                elseif just(CFG.R3) then S.slowmo = not S.slowmo; applyTimeScale()
                elseif just(CFG.DPAD_UP) then S.fov = clamp(S.fov - CFG.fovStep, CFG.fovMin, CFG.fovMax)
                elseif just(CFG.DPAD_DOWN) then S.fov = clamp(S.fov + CFG.fovStep, CFG.fovMin, CFG.fovMax)
                elseif just(CFG.DPAD_LEFT) then S.nextDur = clamp(S.nextDur - CFG.durStep, CFG.durMin, CFG.durMax)
                elseif just(CFG.DPAD_RIGHT) then S.nextDur = clamp(S.nextDur + CFG.durStep, CFG.durMin, CFG.durMax)
                end
            end
        end

        applyCam()

        -- bar sinematik + overlay
        if S.mode == "play" and S.playClean or S.mode == "countdown" or S.mode == "done" or (S.mode == "free" and false) then
            rect(0.5, CFG.barH / 2, 1.0, CFG.barH, 0, 0, 0, 255)
            rect(0.5, 1.0 - CFG.barH / 2, 1.0, CFG.barH, 0, 0, 0, 255)
        end
        if S.toast and t < S.toastUntil and not (S.mode == "play" and S.playClean) then
            drawText(S.toast, 0.5, 0.09, 0.5, 255, 255, 255, 255, true)
        end
        drawOverlay(t)
    end

    -- ============================================================
    --  KONTRAK HUB
    -- ============================================================
    local lastError
    local function onFrame()
        local ok, err = pcall(frame)
        if not ok then
            err = tostring(err)
            if err ~= lastError then lastError = err; log("[cinema] error: " .. err) end
            if S.mode ~= "off" then pcall(leave) end       -- jangan biarkan pemain terkunci/kamera tertinggal
        end
    end
    local function onActivate()
        toast("Cinema siap. Tahan ~INPUT_FRONTEND_LB~ + ~INPUT_FRONTEND_RB~ untuk membuka Mode Sinematik", 4000)
    end
    local function onShutdown()
        if S.mode ~= "off" then pcall(leave) end
    end
    return { onFrame = onFrame, onActivate = onActivate, onShutdown = onShutdown }
end
----------------------------------------------------------------------
-- 12) MAIN LAYANGAN  (kite.lua)
-- Aktifkan lewat menu hub, lalu PANAH KANAN (tap) untuk ambil layangan.
----------------------------------------------------------------------
local function createKite()
    --[[ kite.lua (DIGABUNG ke hub)
      Main layangan (story mode, jalan kaki). Aktifkan lewat menu hub (R1 + X).
      PANAH KANAN (tekan sebentar) : ambil / simpan layangan
      X (tahan)       : layangan terbang makin tinggi
      BULAT (tahan)   : gulung benang (dekat = layangan kembali ke tangan)
      SEGITIGA        : lepas benang -> layangan putus
      Tanpa DELETE_ENTITY (prop dibuat sekali, dipakai ulang, disembunyikan saat disimpan).
      Model diatur di CONFIG.ModelNames; posisi tangan di CONFIG.HandOffset; arah model di CONFIG.ModelRot.
    ]]
    local unpack = table.unpack or unpack

    local function lookup(name)
        local nat = HubNative -- proxy hub: input dipalsukan saat menu hub terbuka
        local f = nat and nat[name]
        if f == nil then f = _G[name] end
        return f
    end

    local function _pret(ok, ...) if ok then return ... end return nil end
    local function ncall(name, ...)
        local f = lookup(name)
        if not f then return nil end
        return _pret(pcall(f, ...))
    end

    local N = setmetatable({}, {
        __index = function(t, name)
            local fn = function(...) return ncall(name, ...) end
            rawset(t, name, fn)
            return fn
        end,
    })

    local function truthy(v)
        return v == true or (type(v) == "number" and v ~= 0)
    end

    local function now() return tonumber(N.GET_GAME_TIMER()) or 0 end

    local function log(msg)
        if Velora and Velora.Print then Velora.Print("[kite] " .. msg) end
    end

    -- ============================================================
    --  CONFIG
    -- ============================================================
    local CONFIG = {
        Enabled        = true,
        ShowHud        = true,    -- false = tidak menggambar teks sama sekali (uji coba kalau curiga native teks)

        -- Nama model prop, dicoba berurutan. "kite" = nama yang diminta; sisanya cadangan.
        ModelNames     = { "kite", "prop_beachflag_01" },

        -- Kontrol
        GrabControl    = 175,     -- panah kanan (INPUT_FRONTEND_RIGHT)
        RiseControl    = 201,     -- X       (INPUT_FRONTEND_ACCEPT)
        ReelControl    = 202,     -- Bulat   (INPUT_FRONTEND_CANCEL)
        ReleaseControl = 204,     -- Segitiga(INPUT_FRONTEND_Y)
        TapMaxMs       = 350,     -- panah kanan lebih lama dari ini = bukan "ambil layangan"
        StartDelayMs   = 3000,    -- tunggu setelah layar tampil sebelum aktif

        -- Posisi di tangan
        HandBoneId     = 0x49D9,  -- SKEL_R_Hand
        --               x     y     z     rotX  rotY  rotZ
        HandOffset     = { 0.10, 0.0, 0.0,  0.0,  0.0,  0.0 },
        -- Koreksi arah model saat terbang (derajat): pitch, roll, yaw
        ModelRot       = { 0.0, 0.0, 0.0 },

        -- Benang (meter)
        StartLength    = 2.5,     -- panjang benang saat baru dilepas dari tangan
        MinFlyLength   = 3.0,     -- batas turun otomatis kalau tidak ada input
        CatchLength    = 1.5,     -- digulung sampai segini -> layangan kembali ke tangan
        MaxLength      = 70.0,
        RiseSpeed      = 5.0,     -- m/detik benang keluar saat X ditahan
        ReelSpeed      = 9.0,     -- m/detik benang digulung saat Bulat ditahan
        SinkSpeed      = 0.6,     -- m/detik turun pelan tanpa input

        -- Bentuk terbang
        -- JISUNG PATCH: sudut elevasi diturunkan supaya layangan condong ke DEPAN pemain,
        -- tidak lagi tepat di atas kepala. Makin kecil angkanya = makin ke depan/rendah.
        ElevMax        = 42.0,    -- sudut elevasi (derajat) saat benang pendek (dulu 68)
        ElevMin        = 28.0,    -- sudut elevasi saat benang paling panjang (dulu 40)
        Follow         = 4.0,     -- makin besar makin cepat layangan mengikuti pemain
        -- JISUNG PATCH: layangan selalu terbang di depan pemain (arah hadap pemain) dan
        -- badan layangan menghadap ke pemain.
        FaceFront      = true,
        FrontTurnRate  = 2.0,     -- makin besar makin cepat arah layangan ikut putaran pemain
        -- JISUNG PATCH: kemiringan hadap layangan saat terbang (derajat).
        -- Negatif = miring ke bawah (hadap layangan agak menunduk). Kalau di game malah
        -- terlihat miring ke atas, ganti tandanya (mis. -20.0 jadi 20.0).
        FlyPitch       = -20.0,

        -- JISUNG PATCH: animasi mancing (tanpa prop joran) selama layangan terbang
        FlyAnimDict    = "amb@world_human_stand_fishing@idle_a",
        FlyAnimName    = "idle_c",
        FlyAnimFlag    = 49,      -- 1 = loop badan penuh; 49 = loop badan atas (masih bisa jalan)

        -- Layangan putus
        LostSpeed      = 4.5,     -- m/detik kecepatan mendatar
        LostTurnRate   = 1.6,     -- seberapa liar arahnya berubah (rad/detik)
        LostClimb      = 1.4,     -- amplitudo naik-turun
        LostLifetimeMs = 45000,   -- lalu hilang
        LostMaxDist    = 230.0,   -- atau kalau sudah sejauh ini dari pemain
    }

    -- ============================================================
    --  STATE
    -- ============================================================
    local mode        = "idle"    -- idle | loading | held | fly | lost
    local readySince  = nil
    local obj         = nil       -- handle prop (dibuat sekali, dipakai ulang)
    local modelHash   = nil
    local modelName   = nil
    local loadStart   = 0
    local attached    = false
    local stowStage   = 0         -- 0 tidak ada, 1 = sembunyikan+lepas, 2 = pindahkan jauh
    local lastPed     = nil
    local lastError   = nil
    local notice      = nil       -- { msg=, untilT= }

    local prevGrab, grabDown = false, nil
    local L           = 0.0       -- panjang benang
    local kx, ky, kz  = 0.0, 0.0, 0.0
    local baseWind    = 0.0       -- arah angin (radian), layangan terbang ke arah ini dari pemain
    local lostStart, lx, ly, lz, lz0, lang = 0, 0.0, 0.0, 0.0, 0.0, 0.0
    local animOn, animNext = false, 0   -- JISUNG PATCH: status animasi mancing saat layangan terbang
    local stopFlyAnim                   -- forward declaration (dipakai stow() sebelum definisinya)

    baseWind = math.random() * math.pi * 2

    local function setNotice(msg, ms)
        notice = { msg = msg, untilT = now() + (ms or 2500) }
        log(msg)
    end

    local function exists(e)
        return e ~= nil and e ~= 0 and e ~= false and truthy(N.DOES_ENTITY_EXIST(e))
    end

    -- ============================================================
    --  GAMBAR
    -- ============================================================
    local function drawText(msg, x, y, scale, r, g, b, a)
        N.SET_TEXT_FONT(4)
        N.SET_TEXT_SCALE(scale, scale)
        N.SET_TEXT_COLOUR(r, g, b, a)
        N.SET_TEXT_OUTLINE()
        N.SET_TEXT_CENTRE(true)
        N.BEGIN_TEXT_COMMAND_DISPLAY_TEXT("STRING")
        N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(tostring(msg))
        N.END_TEXT_COMMAND_DISPLAY_TEXT(x, y)
    end

    local function drawHud(t)
        if not CONFIG.ShowHud then return end
        if mode == "held" then
            drawText("~y~[X]~w~ terbangkan layangan   ~y~[PANAH KANAN]~w~ simpan", 0.5, 0.86, 0.38, 255, 255, 255, 235)
        elseif mode == "fly" then
            drawText("~y~[X]~w~ tahan: makin tinggi   ~y~[BULAT]~w~ gulung benang   ~y~[SEGITIGA]~w~ lepas", 0.5, 0.86, 0.38, 255, 255, 255, 235)
            local k = math.min(1.0, L / CONFIG.MaxLength)
            local cx, cy, w, h = 0.5, 0.905, 0.14, 0.010
            N.DRAW_RECT(cx, cy, w + 0.004, h + 0.006, 0, 0, 0, 200)
            if k > 0.0 then
                N.DRAW_RECT(cx - w / 2 + (w * k) / 2, cy, w * k, h, 255, 204, 0, 235)
            end
            drawText(string.format("Benang %.0f m", L), 0.5, 0.918, 0.32, 255, 255, 255, 235)
        end
        if notice then
            if t > notice.untilT then
                notice = nil
            else
                drawText(notice.msg, 0.5, 0.80, 0.42, 255, 230, 120, 240)
            end
        end
    end

    -- ============================================================
    --  PROP
    -- ============================================================
    local function pickModel()
        for i = 1, #CONFIG.ModelNames do
            local name = CONFIG.ModelNames[i]
            local h = N.GET_HASH_KEY(name)
            if h and truthy(N.IS_MODEL_IN_CDIMAGE(h)) and truthy(N.IS_MODEL_VALID(h)) then
                return h, name, (i > 1)
            end
        end
        return nil
    end

    local function attachToHand(ped)
        if not exists(obj) then return end
        local bone = N.GET_PED_BONE_INDEX(ped, CONFIG.HandBoneId)
        if not bone or bone < 0 then bone = 0 end
        local o = CONFIG.HandOffset
        N.SET_ENTITY_VISIBLE(obj, true, false)
        N.SET_ENTITY_COLLISION(obj, false, false)
        N.FREEZE_ENTITY_POSITION(obj, false)
        N.ATTACH_ENTITY_TO_ENTITY(obj, ped, bone, o[1], o[2], o[3], o[4], o[5], o[6],
            true, true, false, true, 1, true)
        attached = true
    end

    local function detachFromHand()
        if exists(obj) and attached then
            N.DETACH_ENTITY(obj, true, true)
        end
        attached = false
    end

    -- Simpan/hilangkan: TANPA DELETE_ENTITY. Dua tahap supaya detach dan pemindahan tidak
    -- terjadi di frame yang sama.
    local function stow()
        stopFlyAnim(N.PLAYER_PED_ID())
        if exists(obj) then
            N.SET_ENTITY_VISIBLE(obj, false, false)
            stowStage = 1
        else
            obj = nil
            attached = false
            stowStage = 0
        end
        mode = "idle"
    end

    local function stepStow()
        if stowStage == 0 then return end
        if not exists(obj) then
            obj = nil; attached = false; stowStage = 0
            return
        end
        if stowStage == 1 then
            detachFromHand()
            stowStage = 2
        else
            N.SET_ENTITY_AS_MISSION_ENTITY(obj, true, true)
            N.FREEZE_ENTITY_POSITION(obj, true)
            N.SET_ENTITY_COLLISION(obj, false, false)
            N.SET_ENTITY_COORDS_NO_OFFSET(obj, 0.0, 0.0, -100.0, false, false, false)
            stowStage = 0
        end
    end

    local function placeKite(x, y, z, pitch, roll, yaw)
        if not exists(obj) then return end
        local r = CONFIG.ModelRot
        N.FREEZE_ENTITY_POSITION(obj, false)
        N.SET_ENTITY_COORDS_NO_OFFSET(obj, x, y, z, false, false, false)
        N.SET_ENTITY_ROTATION(obj, pitch + r[1], roll + r[2], yaw + r[3], 2, true)
        N.FREEZE_ENTITY_POSITION(obj, true)
    end

    -- ============================================================
    --  AMBIL LAYANGAN
    -- ============================================================
    local function startGrab(ped, t)
        if stowStage ~= 0 then return end          -- masih membereskan penyimpanan sebelumnya
        if exists(obj) then
            attachToHand(ped)
            mode = "held"
            N.SET_CURRENT_PED_WEAPON(ped, 0xA2719263, true)   -- WEAPON_UNARMED
            return
        end
        obj = nil
        local h, name, isFallback = pickModel()
        if not h then
            setNotice("Model layangan '" .. tostring(CONFIG.ModelNames[1]) .. "' tidak ada di game", 3500)
            return
        end
        modelHash, modelName = h, name
        if isFallback then
            setNotice("Model '" .. tostring(CONFIG.ModelNames[1]) .. "' tidak ada, pakai pengganti: " .. name, 4000)
        end
        loadStart = t
        mode = "loading"
    end

    local function stepLoading(ped, t)
        N.REQUEST_MODEL(modelHash)
        if truthy(N.HAS_MODEL_LOADED(modelHash)) then
            local px, py, pz = N.GET_ENTITY_COORDS(ped, true)
            px, py, pz = px or 0.0, py or 0.0, pz or 0.0
            local combos = { { false, true, false }, { true, true, false }, { false, false, false } }
            local o
            for i = 1, #combos do
                local c = combos[i]
                local e = N.CREATE_OBJECT(modelHash, px, py, pz + 0.2, c[1], c[2], c[3])
                if e and e ~= 0 and e ~= false then o = e break end
            end
            N.SET_MODEL_AS_NO_LONGER_NEEDED(modelHash)
            if not o then
                setNotice("Gagal membuat layangan", 3000)
                mode = "idle"
                return
            end
            obj = o
            N.SET_ENTITY_AS_MISSION_ENTITY(obj, true, true)
            attachToHand(ped)
            N.SET_CURRENT_PED_WEAPON(ped, 0xA2719263, true)
            mode = "held"
            log("layangan dibuat, model=" .. tostring(modelName))
        elseif t - loadStart > 6000 then
            setNotice("Model layangan gagal dimuat", 3000)
            mode = "idle"
        end
    end

    -- ============================================================
    --  TERBANG
    -- ============================================================
    local function handPos(ped)
        local x, y, z = N.GET_PED_BONE_COORDS(ped, CONFIG.HandBoneId, 0.0, 0.0, 0.0)
        if not x then x, y, z = N.GET_ENTITY_COORDS(ped, true) end
        return x or 0.0, y or 0.0, z or 0.0
    end

    -- JISUNG PATCH: animasi mancing TANPA prop joran (prop tidak pernah dibuat di sini)
    local function startFlyAnim(ped, t)
        if not CONFIG.FlyAnimDict or CONFIG.FlyAnimDict == "" then return end
        if t < animNext then return end
        animNext = t + 400
        N.REQUEST_ANIM_DICT(CONFIG.FlyAnimDict)
        if not truthy(N.HAS_ANIM_DICT_LOADED(CONFIG.FlyAnimDict)) then return end
        if not truthy(N.IS_ENTITY_PLAYING_ANIM(ped, CONFIG.FlyAnimDict, CONFIG.FlyAnimName, 3)) then
            N.TASK_PLAY_ANIM(ped, CONFIG.FlyAnimDict, CONFIG.FlyAnimName,
                8.0, -8.0, -1, CONFIG.FlyAnimFlag, 0.0, false, false, false)
        end
        animOn = true
    end

    stopFlyAnim = function(ped)
        if animOn and ped and ped ~= 0 then
            N.STOP_ANIM_TASK(ped, CONFIG.FlyAnimDict, CONFIG.FlyAnimName, 1.0)
        end
        animOn = false
    end

    local function launch(ped)
        detachFromHand()
        if CONFIG.FaceFront then   -- mulai langsung di depan pemain
            baseWind = math.rad(tonumber(N.GET_ENTITY_HEADING(ped)) or 0.0) + math.pi / 2
        end
        local hx, hy, hz = handPos(ped)
        kx, ky, kz = hx, hy, hz + 0.5
        L = CONFIG.StartLength
        mode = "fly"
        log("layangan diterbangkan")
    end

    local function flyStep(ped, dt, t, inp)
        startFlyAnim(ped, t)
        if CONFIG.FaceFront then
            -- arah depan pemain (heading GTA) -> sudut matematika = heading + 90 derajat
            local want = math.rad(tonumber(N.GET_ENTITY_HEADING(ped)) or 0.0) + math.pi / 2
            local diff = (want - baseWind + math.pi) % (math.pi * 2) - math.pi
            baseWind = baseWind + diff * math.min(1.0, dt * CONFIG.FrontTurnRate)
        end
        if inp.rise then
            L = L + CONFIG.RiseSpeed * dt
        elseif inp.reel then
            L = L - CONFIG.ReelSpeed * dt
        else
            L = math.max(CONFIG.MinFlyLength, L - CONFIG.SinkSpeed * dt)
        end
        if L > CONFIG.MaxLength then
            L = CONFIG.MaxLength
            if inp.rise and not notice then setNotice("Benang sudah habis", 1500) end
        end

        -- digulung sampai habis -> kembali ke tangan
        if inp.reel and L <= CONFIG.CatchLength then
            stopFlyAnim(ped)
            attachToHand(ped)
            mode = "held"
            setNotice("Layangan ditangkap", 1800)
            return
        end

        local hx, hy, hz = handPos(ped)
        local k = math.min(1.0, L / CONFIG.MaxLength)
        local el = math.rad(CONFIG.ElevMax - (CONFIG.ElevMax - CONFIG.ElevMin) * k)
        local hd, vd = L * math.cos(el), L * math.sin(el)
        local wind = baseWind + math.sin(t * 0.0004) * 0.35
        local sway = math.min(1.0, L / 12.0)
        local sx = math.sin(t * 0.0013) * 1.4 * sway
        local sz = math.sin(t * 0.0021) * 0.7 * sway

        local tx = hx + math.cos(wind) * hd - math.sin(wind) * sx
        local ty = hy + math.sin(wind) * hd + math.cos(wind) * sx
        local tz = hz + vd + sz

        -- layangan mengikuti pelan (ada jeda, terasa seperti ditarik benang)
        local f = math.min(1.0, dt * CONFIG.Follow)
        kx = kx + (tx - kx) * f
        ky = ky + (ty - ky) * f
        kz = kz + (tz - kz) * f
        local ddx, ddy, ddz = kx - hx, ky - hy, kz - hz
        if (ddx * ddx + ddy * ddy + ddz * ddz) > (L + 20.0) * (L + 20.0) then   -- pemain teleport/jauh
            kx, ky, kz = tx, ty, tz
        end

        local yaw = math.deg(math.atan(-(hx - kx), (hy - ky)))
        local pitch = CONFIG.FlyPitch + math.sin(t * 0.0019) * 6.0 * sway   -- JISUNG PATCH: miring ke bawah
        local roll = math.sin(t * 0.0017) * 12.0 * sway
        placeKite(kx, ky, kz, pitch, roll, yaw)

        N.DRAW_LINE(hx, hy, hz, kx, ky, kz, 255, 255, 255, 190)
    end

    local function cutLoose(ped)
        stopFlyAnim(ped)
        lx, ly, lz = kx, ky, kz
        lz0 = kz
        lang = baseWind + (math.random() * 1.2 - 0.6)
        lostStart = now()
        mode = "lost"
        setNotice("Layangan putus!", 2500)
    end

    local function lostStep(ped, dt, t)
        local age = t - lostStart
        lang = lang + (math.random() * 2.0 - 1.0) * CONFIG.LostTurnRate * dt + math.sin(t * 0.0007) * 0.5 * dt
        local spd = CONFIG.LostSpeed * (0.8 + 0.4 * math.sin(t * 0.0011))
        local vz = 1.0 + CONFIG.LostClimb * math.sin(age * 0.0006)
        lx = lx + math.cos(lang) * spd * dt
        ly = ly + math.sin(lang) * spd * dt
        lz = math.max(lz0, lz + vz * dt)

        placeKite(lx, ly, lz,
            20.0 + math.sin(t * 0.0023) * 25.0,
            math.sin(t * 0.0017) * 30.0,
            (t * 0.09) % 360.0)

        -- ekor benang yang putus
        N.DRAW_LINE(lx, ly, lz, lx + math.sin(t * 0.003) * 0.6, ly + math.cos(t * 0.0027) * 0.6, lz - 3.0,
            255, 255, 255, 170)

        local px, py = N.GET_ENTITY_COORDS(ped, true)
        local far = false
        if px then
            local dx, dy = lx - px, ly - py
            far = (dx * dx + dy * dy) > CONFIG.LostMaxDist * CONFIG.LostMaxDist
        end
        if age > CONFIG.LostLifetimeMs or far then
            stow()
            setNotice("Layangan hilang di kejauhan. [PANAH KANAN] ambil lagi", 3500)
        end
    end

    -- ============================================================
    --  INPUT
    -- ============================================================
    local function pressed(c)
        return truthy(N.IS_CONTROL_PRESSED(0, c))
    end

    local BLOCK_WHILE_ACTIVE = { 22, 23, 24, 25, 45, 140, 141, 142, 143, 257 }

    local function frame()
        if not CONFIG.Enabled then return end
        local t = now()

        if not readySince then
            if truthy(N.IS_SCREEN_FADED_IN()) then readySince = t end
            return
        end
        if t - readySince < CONFIG.StartDelayMs then return end
        if truthy(N.IS_PAUSE_MENU_ACTIVE()) then return end

        local ped = N.PLAYER_PED_ID()
        if not ped or ped == 0 then return end

        local dt = tonumber(N.GET_FRAME_TIME()) or 0.016
        if dt <= 0.0 then dt = 0.016 elseif dt > 0.1 then dt = 0.1 end

        stepStow()

        -- prop hilang dibersihkan game / ganti karakter / tidak aman -> simpan
        if (mode == "held" or mode == "fly" or mode == "lost") and not exists(obj) then
            obj = nil; attached = false; mode = "idle"
        end
        if lastPed ~= nil and lastPed ~= ped and (mode == "held" or mode == "fly") then
            stow()
        end
        lastPed = ped

        local inVeh = truthy(N.IS_PED_IN_ANY_VEHICLE(ped, false))
        local dead = truthy(N.IS_ENTITY_DEAD(ped, false))
        if (inVeh or dead) and (mode == "held" or mode == "fly" or mode == "loading") then
            stow()
        end

        -- L1 / R1 dipegang = pemain mau buka menu / mode sinematik: abaikan semua input layangan
        local modifier = pressed(205) or pressed(206)
            or truthy(N.IS_DISABLED_CONTROL_PRESSED(0, 205)) or truthy(N.IS_DISABLED_CONTROL_PRESSED(0, 206))

        local usable = (not inVeh) and (not dead) and (not modifier)
            and not truthy(N.IS_PED_USING_ANY_SCENARIO(ped))   -- sedang duduk (kursi.lua) dll

        -- tap panah kanan
        local g = usable and pressed(CONFIG.GrabControl)
        if g and not prevGrab then grabDown = t end
        if modifier then grabDown = nil end
        if (not g) and prevGrab and grabDown then
            if (t - grabDown) <= CONFIG.TapMaxMs and usable then
                if mode == "idle" then
                    startGrab(ped, t)
                elseif mode == "held" then
                    stow()
                elseif mode == "fly" then
                    setNotice("Gulung benang dulu ([BULAT])", 1800)
                end
            end
            grabDown = nil
        end
        prevGrab = g

        -- kontrol aksi layangan (hanya terbaca kalau tombol tidak sedang dimatikan menu)
        local inp = { rise = false, reel = false, release = false }
        if usable then
            inp.rise = pressed(CONFIG.RiseControl)
            inp.reel = pressed(CONFIG.ReelControl)
            inp.release = pressed(CONFIG.ReleaseControl)
        end

        if mode == "held" or mode == "fly" then
            for i = 1, #BLOCK_WHILE_ACTIVE do
                N.DISABLE_CONTROL_ACTION(0, BLOCK_WHILE_ACTIVE[i], true)
            end
        end

        if mode == "loading" then
            stepLoading(ped, t)
        elseif mode == "held" then
            if inp.rise then launch(ped) end
        elseif mode == "fly" then
            if inp.release then
                cutLoose(ped)
            else
                flyStep(ped, dt, t, inp)
            end
        elseif mode == "lost" then
            lostStep(ped, dt, t)
        end

        drawHud(t)
    end

    -- ============================================================
    --  KONTRAK HUB
    -- ============================================================
    local function onFrame()
        local ok, err = pcall(frame)
        if not ok then
            err = tostring(err)
            if err ~= lastError then
                lastError = err
                log("error: " .. err)
            end
        end
    end

    local function onActivate()
        readySince = nil   -- tunggu StartDelayMs lagi setelah diaktifkan dari menu
        setNotice("Layangan siap. [PANAH KANAN] ambil layangan", 3500)
    end

    -- Dimatikan dari menu / hub shutdown: sembunyikan layangan (tanpa DELETE_ENTITY).
    local function onShutdown()
        pcall(stopFlyAnim, N.PLAYER_PED_ID())
        if exists(obj) then
            if attached then pcall(detachFromHand) end
            N.SET_ENTITY_VISIBLE(obj, false, false)
            N.FREEZE_ENTITY_POSITION(obj, true)
            N.SET_ENTITY_COORDS_NO_OFFSET(obj, 0.0, 0.0, -100.0, false, false, false)
        end
        attached = false
        stowStage = 0
        mode = "idle"
        grabDown, prevGrab = nil, false
    end

    return { onFrame = onFrame, onActivate = onActivate, onShutdown = onShutdown }
end
local function createSupirBus()
    --[[
      supir_bus.lua -- pekerjaan supir bus  (REVISI ANTI-CRASH)
        - Datangi terminal Dashhound (ikon bus di peta), TAHAN panah kanan untuk mulai.
        - Naiki bus, ikuti rute GPS. Halte BERURUTAN dalam satu jalur (halte 1 -> 2 -> ... ->
          terminal). Hanya halte aktif yang tampil (marker kuning + GPS).
        - Halte TETAP di sisi jalan tempat koordinatnya berada. GPS yang menyesuaikan: bus
          diarahkan dulu ke titik sebelum halte supaya datang searah (halte di kanan bus).
          Bus harus berhenti di lajur itu, sejajar marker.
        - Halte TERAKHIR = terminal tempat bus diambil. Begitu bus parkir di sana dan semua
          penumpang turun, job selesai.
        - Gaji per halte + bonus selesai rute (bonus berkurang kalau bus rusak).
        - Batal: TAHAN panah kanan 2,5 detik saat bekerja.

      Kenapa direvisi (sama seperti catatan di Ojek/Gacoan/Polisi):
        - TIDAK ada CreateThread/Wait. Velora memanggil onFrame() sendiri tiap frame, jadi
          semua alur (spawn bus, turun/naik penumpang) dibuat state machine NON-BLOCKING.
          Thread lama tetap jalan di belakang saat shift dibatalkan/menu di-toggle, lalu
          menyentuh entity yang sudah dilepas -> crash pas ambil penumpang.
        - TIDAK ada REMOVE_BLIP / SET_PED_AS_NO_LONGER_NEEDED / SET_VEHICLE_AS_NO_LONGER_NEEDED.
          Native itu memakai pointer (handle dikirim mentah = crash) dan terbukti rawan crash
          di Velora. Blip rute dibuat sekali & dipakai ulang (pindah koordinat), bus dan
          penumpang dibuat sekali lalu hanya disembunyikan / dipakai ulang.
        - Rute GPS cuma bisa satu di game: kalau script lain (ojek/polisi/dll) menyalakan
          rutenya sendiri, rute bus hilang. Sekarang rute dipasang ulang berkala.
        - CREATE_VEHICLE sekarang lengkap 8 argumen (sebelumnya kurang 1).
    ]]
    local DEPOT = { x = 453.5, y = -607.8, z = 28.5 }
    -- Terminal = tempat bus diambil. Bus muncul di SPAWN dan halte TERAKHIR juga di SPAWN.
    local SPAWN = { x = 462.2, y = -605.1, z = 28.5, h = 215.0 }
    -- RUTE: urutan di bawah = urutan jalan (halte 1 -> 2 -> ... -> terminal), satu jalur:
    -- ke barat lewat deretan atas, putar di ujung barat, balik lewat deretan bawah, lalu masuk terminal.
    -- Koordinat = PERKIRAAN. Script menggeser tiap halte ke TEPI KANAN jalan menurut arah jalan bus,
    -- jadi meleset beberapa meter dari jalan tidak masalah. Opsi per halte (boleh ditambah):
    --   h = 90.0   paksa arah hadap bus di halte itu (0 = utara, 90 = barat, 180 = selatan, 270 = timur)
    --   fixed = true  koordinat dipakai apa adanya (tidak digeser ke tepi kanan jalan)
    --   name = "..."  nama halte yang tampil di layar
    -- Mau tambah/ubah halte: cukup edit/sisipkan baris di sini, urutannya yang jadi rute.
    local ROUTE = {
      { name = "Halte 1", x =  307.0, y =  -766.0, z = 29.2 },
      { name = "Halte 2", x =  114.0, y =  -785.0, z = 31.3 },
      { name = "Halte 3", x = -173.0, y =  -818.0, z = 31.0 },
      { name = "Halte 4", x = -271.5, y =  -824.4, z = 31.7 },
      { name = "Halte 5", x = -503.0, y =  -668.0, z = 33.0 },
      { name = "Halte 6", x = -692.0, y =  -670.0, z = 30.8 },
      { name = "Halte 7", x = -250.0, y =  -887.0, z = 30.6 },
      { name = "Halte 8", x =  355.0, y = -1064.0, z = 29.4 },
      -- TERAKHIR: terminal pengambilan bus. Tidak digeser; di sini job selesai.
      { name = "Terminal Dashhound", x = SPAWN.x, y = SPAWN.y, z = SPAWN.z, h = SPAWN.h,
        terminal = true, fixed = true },
    }
    local PAY_STOP, PAY_BONUS = 150, 1000
    local PEDS = { "a_m_y_business_01", "a_f_y_tourist_01", "a_m_m_skater_01" }
    local KEY, SEATS = 175, 6
    local CANCEL_HOLD_MS  = 2500   -- tahan panah kanan segini lama untuk batal
    local ARRIVE_RADIUS   = 14.0   -- zona halte (m); di dalam zona + berhenti + di lajur kanan = sampai
    local TERMINAL_RADIUS = 12.0   -- zona terminal (halaman depot, tanpa cek lajur)
    local LANE_ALONG      = 10.0   -- toleransi sejajar arah jalan dari marker (m)
    local LANE_LATERAL    = 3.2    -- toleransi menyamping dari marker (m) -> harus di lajur kanan
    local LANE_FALLBACK_MS = 10000 -- berhenti di zona tapi di luar lajur selama ini = tetap diterima (cegah macet)
    local CURB_INSET      = 2.0    -- titik bus dari tepi kanan jalan (m)
    local CURB_MAX_GAP    = 7      -- celah (median) yang masih dianggap satu jalan saat cari tepi kanan (m)
    local SOLVE_RADIUS    = 250.0  -- mulai hitung arah halte sedekat ini
    local APPROACH_BACK   = 70.0   -- titik GPS sekian m SEBELUM halte (dilihat dari arah datang yang benar)
    local NANG            = 18     -- jumlah arah yang dicoba buat cari sumbu jalan (tiap 10 derajat)
    local DEBUG_COORD     = false  -- true = tampilkan X/Y/Z/heading pemain di layar (buat ambil koordinat halte)
    local LOAD_TIMEOUT_MS = 6000
    local LEAVE_MS        = 2500   -- jeda penumpang turun
    local BOARD_MS        = 8000   -- jeda penumpang naik (lewat ini dimasukkan paksa)
    local ROUTE_REFRESH_MS = 1500  -- pasang ulang rute GPS tiap sekian ms

    local N = setmetatable({}, { __index = function(t, k)
      local fn = function(...)
        local f = Native and Native[k]
        if f then return f(...) end
      end
      rawset(t, k, fn)
      return fn
    end })
    local function yes(v) return v == true or (type(v) == "number" and v ~= 0) end
    local function now() return N.GET_GAME_TIMER() or 0 end
    local function exists(e) return e ~= nil and e ~= 0 and yes(N.DOES_ENTITY_EXIST(e)) end

    -- Dibuat sekali, dipakai ulang antar shift (tidak pernah dihapus)
    local bus                 -- entity bus
    local pool = {}           -- pool[k] = ped penumpang untuk kursi k-1
    local snapped             -- titik halte final (sudah di tepi kanan jalan), diisi bertahap per frame
    local snapIdx, snapPh, sn = 1, 0, nil   -- halte yang sedang diproses, tahap, data sementara
    local routeBlip, depotBlip
    local job, holdAt, mustRelease
    local msg, msgUntil = "", 0
    local function say(s) msg, msgUntil = s, now() + 4000 end

    local function text(s, y)
      N.SET_TEXT_FONT(4); N.SET_TEXT_SCALE(0.4, 0.4); N.SET_TEXT_COLOUR(255, 255, 255, 235)
      N.SET_TEXT_OUTLINE(); N.SET_TEXT_CENTRE(true)
      N.BEGIN_TEXT_COMMAND_DISPLAY_TEXT("STRING")
      N.ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME(s)
      N.END_TEXT_COMMAND_DISPLAY_TEXT(0.5, y)
    end

    local function marker(x, y, z, size, r, g, b)
      N.DRAW_MARKER(1, x, y, z - 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
        size, size, 1.0, r or 255, g or 200, b or 0, 120, false, false, 2, false, 0, 0, false)
    end

    -- true sekali setelah tombol ditahan selama ms
    local function held(ms)
      local down = yes(N.IS_CONTROL_PRESSED(0, KEY)) or yes(N.IS_DISABLED_CONTROL_PRESSED(0, KEY))
      if Menu and Menu.blocked then down = false end
      if not down then holdAt, mustRelease = nil, false; return false end
      if mustRelease then return false end
      holdAt = holdAt or now()
      if now() - holdAt < ms then return false end
      holdAt, mustRelease = nil, true
      return true
    end

    local function addMoney(amount)
      pcall(function()
        if not (native and native.alloc) then return end
        local ped = N.PLAYER_PED_ID()
        local model = N.GET_ENTITY_MODEL(ped)
        for i, name in ipairs({ "player_zero", "player_one", "player_two" }) do
          -- bandingkan 32 bit saja (hash bisa signed/unsigned)
          if (model & 0xFFFFFFFF) == (N.GET_HASH_KEY(name) & 0xFFFFFFFF) then
            local stat = N.GET_HASH_KEY("SP" .. (i - 1) .. "_TOTAL_CASH")
            local buf = native.alloc(8)
            if yes(N.STAT_GET_INT(stat, buf, -1)) then
              N.STAT_SET_INT(stat, native.peek(buf, "i32") + amount, true)
            end
            native.free(buf)
          end
        end
      end)
    end

    ----------------------------------------------------------------
    -- BLIP RUTE (satu blip, dipakai ulang; TIDAK pernah REMOVE_BLIP)
    ----------------------------------------------------------------
    local function blipAlive(b)
      return b ~= nil and (not N.DOES_BLIP_EXIST or yes(N.DOES_BLIP_EXIST(b)))
    end
    local function showRoute(x, y, z)
      if routeBlip and not blipAlive(routeBlip) then routeBlip = nil end
      if not routeBlip then
        routeBlip = N.ADD_BLIP_FOR_COORD(x, y, z)
        if not routeBlip or routeBlip == 0 then routeBlip = nil; return end
        N.SET_BLIP_SPRITE(routeBlip, 1)
        N.SET_BLIP_COLOUR(routeBlip, 5)
      else
        N.SET_BLIP_COORDS(routeBlip, x, y, z)
      end
      N.SET_BLIP_ALPHA(routeBlip, 255)
      N.SET_BLIP_ROUTE(routeBlip, true)
    end
    local function hideRoute()
      if not routeBlip then return end
      N.SET_BLIP_ALPHA(routeBlip, 0)
      N.SET_BLIP_ROUTE(routeBlip, false)
    end

    ----------------------------------------------------------------
    -- PENUMPANG (dibuat sekali per kursi, lalu disembunyikan/dipakai ulang)
    ----------------------------------------------------------------
    local function hidePed(p)
      if not exists(p) then return end
      N.SET_ENTITY_AS_MISSION_ENTITY(p, true, true)
      N.CLEAR_PED_TASKS_IMMEDIATELY(p)
      N.FREEZE_ENTITY_POSITION(p, true)
      N.SET_ENTITY_VISIBLE(p, false, false)
      N.SET_ENTITY_COLLISION(p, false, false)
      N.SET_ENTITY_COORDS_NO_OFFSET(p, 0.0, 0.0, -100.0, false, false, false)
    end

    local function riderCount()
      local n = 0
      for k = 1, SEATS do if job.riding[k] then n = n + 1 end end
      return n
    end

    ----------------------------------------------------------------
    -- SELESAI / BATAL
    ----------------------------------------------------------------
    local function finish(reason)
      if not job then return end
      hideRoute()
      for k = 1, SEATS do hidePed(pool[k]) end
      job = nil
      if reason then say(reason) end
    end

    ----------------------------------------------------------------
    -- ALUR SHIFT (state machine, dipanggil tiap frame)
    ----------------------------------------------------------------
    local function start()
      snapped = nil
      job = { phase = "prepare", i = 1, earned = 0, riding = {}, phaseAt = now(), reqAt = 0 }
      holdAt, mustRelease = nil, true
    end

    ----------------------------------------------------------------
    -- LETAKKAN HALTE DI TEPI KANAN JALAN (lajur kita)
    ----------------------------------------------------------------
    -- Cuma pakai IS_POINT_ON_ROAD (tanpa pointer) dan dikerjakan SATU langkah per frame:
    --   tahap 0       : cari titik jalan terdekat dari koordinat perkiraan
    --   tahap 1..NANG : coba tiap arah, cari sumbu jalan (arah dengan jalan terpanjang, condong
    --                   ke arah jalan bus datang dari halte sebelumnya)
    --   tahap NANG+1  : dari tengah jalan geser ke KANAN (relatif arah bus) sampai tepi jalan
    -- Kanan dari arah hadap (fx, fy) = (fy, -fx).
    local function onRoad(x, y, z) return yes(N.IS_POINT_ON_ROAD(x, y, z, 0)) end
    local function unit(x, y)
      local l = math.sqrt(x * x + y * y)
      if l < 1e-6 then return 0.0, 1.0 end
      return x / l, y / l
    end
    local function findCenter(x, y, z)
      if onRoad(x, y, z) then return x, y end
      local r = 4.0
      while r <= 40.0 do
        for k = 0, 15 do
          local a = k * (math.pi / 8)
          local qx, qy = x + math.cos(a) * r, y + math.sin(a) * r
          if onRoad(qx, qy, z) then return qx, qy end
        end
        r = r + 4.0
      end
      return nil
    end
    local function runLen(cx, cy, z, dx, dy)      -- panjang jalan menyambung ke satu arah (m)
      local n = 0.0
      for k = 1, 12 do
        if onRoad(cx + dx * k * 2.0, cy + dy * k * 2.0, z) then n = n + 2.0 else break end
      end
      return n
    end
    local function findEdge(cx, cy, z, rx, ry, maxGap)     -- jarak dari tengah sampai tepi kanan jalan (m)
      local edge, gap = 0.0, 0
      for k = 1, 25 do
        if onRoad(cx + rx * k, cy + ry * k, z) then edge, gap = k, 0
        else
          gap = gap + 1
          if gap > (maxGap or CURB_MAX_GAP) then break end
        end
      end
      return edge
    end
    local function fwdFromHeading(h)
      local r = math.rad(h)
      return -math.sin(r), math.cos(r)
    end

    -- posisi awal (perkiraan) semua halte; dihitung ulang tepat saat bus mendekat
    local function resetStops()
      snapped, snapIdx, snapPh, sn = {}, 0, 0, nil
      for i, st in ipairs(ROUTE) do
        local prev = (i == 1) and SPAWN or ROUTE[i - 1]
        local fx, fy = unit(st.x - prev.x, st.y - prev.y)
        if st.fixed then fx, fy = fwdFromHeading(st.h or SPAWN.h) end
        snapped[i] = { x = st.x, y = st.y, z = st.z, fx = fx, fy = fy, lane = false,
                       solved = st.fixed == true, terminal = st.terminal, name = st.name }
      end
    end

    -- satu langkah per frame untuk halte ke-i
    local function solveStop(i)
      if snapIdx ~= i then snapIdx, snapPh, sn = i, 0, nil end
      local st = ROUTE[i]
      local prev = (i == 1) and SPAWN or ROUTE[i - 1]

      if snapPh == 0 then
        local vx, vy = unit(st.x - prev.x, st.y - prev.y)   -- arah datang (halte sebelumnya -> ini)
        local cx, cy = findCenter(st.x, st.y, st.z)
        sn = { cx = cx, cy = cy, vx = vx, vy = vy, bx = vx, by = vy, bs = -1.0 }
        if not cx then                                      -- tidak ada jalan ketemu: pakai apa adanya
          snapped[i].solved = true
          return
        end
        if st.h then                                        -- arah dipaksa lewat konfigurasi
          sn.bx, sn.by = fwdFromHeading(st.h)
          snapPh = NANG + 1
        else
          snapPh = 1
        end
        return
      end

      if snapPh <= NANG then
        local th = math.rad((snapPh - 1) * (180.0 / NANG))
        local dx, dy = math.cos(th), math.sin(th)
        local len = runLen(sn.cx, sn.cy, st.z, dx, dy) + runLen(sn.cx, sn.cy, st.z, -dx, -dy)
        local score = len + 6.0 * math.abs(dx * sn.vx + dy * sn.vy)   -- condong ke arah datang (pemutus seri)
        if score > sn.bs then sn.bs, sn.bx, sn.by = score, dx, dy end
        snapPh = snapPh + 1
        if snapPh > NANG then                               -- sumbu terpilih; tentukan arahnya (+/-)
          if sn.bx * sn.vx + sn.by * sn.vy < 0 then sn.bx, sn.by = -sn.bx, -sn.by end
        end
        return
      end

      -- tahap akhir: sisi jalan tempat halte berada menentukan arah datang bus
      local nx, ny = sn.by, -sn.bx                       -- normal jalan (kanan dari sumbu)
      local inside = onRoad(st.x, st.y, st.z)
      local side
      if st.h then
        local hx, hy = fwdFromHeading(st.h)
        side = (hy * nx - hx * ny) >= 0 and 1 or -1
      elseif inside then                                 -- di aspal: pilih tepi yang paling dekat
        local a = findEdge(st.x, st.y, st.z, nx, ny, 2)
        local c = findEdge(st.x, st.y, st.z, -nx, -ny, 2)
        side = (c < a) and -1 or 1                       -- seri: ikut arah dari halte sebelumnya
      else                                               -- di trotoar: sisi halte dilihat dari jalan
        side = ((st.x - sn.cx) * nx + (st.y - sn.cy) * ny) >= 0 and 1 or -1
      end
      local rx, ry = nx * side, ny * side                -- arah ke halte (kanan bus)
      local fx, fy = -ry, rx                             -- arah jalan bus
      local ox, oy = sn.cx, sn.cy
      if inside then ox, oy = st.x, st.y end
      local off = findEdge(ox, oy, st.z, rx, ry, 2) - CURB_INSET
      local px, py = ox + rx * off, oy + ry * off
      local via
      for _, back in ipairs({ APPROACH_BACK, 50.0, 35.0 }) do
        local vx, vy = px - fx * back, py - fy * back
        if onRoad(vx, vy, st.z) then via = { x = vx, y = vy }; break end
      end
      snapped[i] = { x = px, y = py, z = st.z, fx = fx, fy = fy, via = via,
                     lane = true, solved = true, name = st.name }
    end

    local function stepPrepare(t)
      if not snapped then resetStops() end
      -- bus: pakai ulang kalau masih ada
      if exists(bus) and not yes(N.IS_VEHICLE_DRIVEABLE(bus, false)) then bus = nil end
      if exists(bus) then
        N.SET_ENTITY_COORDS(bus, SPAWN.x, SPAWN.y, SPAWN.z, false, false, false, true)
        N.SET_ENTITY_HEADING(bus, SPAWN.h)
        N.SET_ENTITY_VISIBLE(bus, true, false)
        N.SET_ENTITY_COLLISION(bus, true, true)
        N.FREEZE_ENTITY_POSITION(bus, false)
        N.SET_VEHICLE_FIXED(bus)
      else
        bus = nil
        local h = N.GET_HASH_KEY("bus")
        if job.reqAt == 0 then N.REQUEST_MODEL(h); job.reqAt = t end
        if not yes(N.HAS_MODEL_LOADED(h)) then
          if t - job.reqAt > LOAD_TIMEOUT_MS then finish("Model bus gagal dimuat") end
          return
        end
        local v = N.CREATE_VEHICLE(h, SPAWN.x, SPAWN.y, SPAWN.z, SPAWN.h, false, false, false)
        N.SET_MODEL_AS_NO_LONGER_NEEDED(h)
        if not v or v == 0 then finish("Bus gagal dibuat"); return end
        bus = v
        N.SET_ENTITY_AS_MISSION_ENTITY(bus, true, true)
      end
      N.SET_VEHICLE_ON_GROUND_PROPERLY(bus)
      N.SET_PED_INTO_VEHICLE(N.PLAYER_PED_ID(), bus, -1)
      job.phase, job.routeAt = "drive", 0
      say("Shift dimulai. Antar penumpang ke tiap halte!")
    end

    -- turunkan penumpang (sebagian; semua di halte terakhir)
    local function beginUnload(t)
      local last = job.i == #ROUTE
      N.SET_VEHICLE_DOOR_OPEN(bus, 0, false, false)
      N.SET_VEHICLE_DOOR_OPEN(bus, 1, false, false)
      job.leaving = {}
      for k = 1, SEATS do
        if job.riding[k] and exists(pool[k]) and (last or k % 2 == 1) then
          N.TASK_LEAVE_VEHICLE(pool[k], bus, 0)
          job.leaving[#job.leaving + 1] = k
        end
      end
      job.phase, job.phaseAt = "unload", t
    end

    local function stepUnload(t)
      if t - job.phaseAt < LEAVE_MS then return end
      for _, k in ipairs(job.leaving) do
        hidePed(pool[k])
        job.riding[k] = nil
      end
      job.leaving = nil
      if job.i == #ROUTE then
        N.SET_VEHICLE_DOOR_SHUT(bus, 0, false)
        N.SET_VEHICLE_DOOR_SHUT(bus, 1, false)
        addMoney(PAY_STOP)
        job.earned = job.earned + PAY_STOP
        local hp = math.max(0, math.min(1000, N.GET_ENTITY_HEALTH(bus) or 0))
        local bonus = math.floor(PAY_BONUS * hp / 1000)
        addMoney(bonus)
        finish("Rute selesai! Total gaji $" .. (job.earned + bonus))
        return
      end
      job.boardLeft = math.random(1, 3)
      job.boardAt = nil
      job.phase, job.phaseAt = "board", t
    end

    -- naikkan satu penumpang per kali dipanggil (non-blocking)
    local function spawnRider(t)
      local seatK
      for k = 1, SEATS do if not job.riding[k] then seatK = k; break end end
      if not seatK then job.boardLeft = 0; return end
      local x, y, z = N.GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS(bus, 3.5, 3.0, 0.0)
      if not x then job.boardLeft = 0; return end
      local p = pool[seatK]
      if not exists(p) then
        pool[seatK] = nil
        local name = job.pedModel or PEDS[math.random(#PEDS)]
        job.pedModel = name
        local h = N.GET_HASH_KEY(name)
        if job.reqAt == 0 then N.REQUEST_MODEL(h); job.reqAt = t end
        if not yes(N.HAS_MODEL_LOADED(h)) then
          if t - job.reqAt > LOAD_TIMEOUT_MS then   -- gagal muat: lewati penumpang ini
            N.SET_MODEL_AS_NO_LONGER_NEEDED(h)
            job.pedModel, job.reqAt = nil, 0
            job.boardLeft = job.boardLeft - 1
          end
          return
        end
        p = N.CREATE_PED(4, h, x, y, z, 0.0, false, false)
        N.SET_MODEL_AS_NO_LONGER_NEEDED(h)
        job.pedModel, job.reqAt = nil, 0
        if not p or p == 0 then job.boardLeft = job.boardLeft - 1; return end
        pool[seatK] = p
        N.SET_ENTITY_AS_MISSION_ENTITY(p, true, true)
      else
        N.SET_ENTITY_COORDS(p, x, y, z, false, false, false, true)
      end
      N.FREEZE_ENTITY_POSITION(p, false)
      N.SET_ENTITY_COLLISION(p, true, true)
      N.SET_ENTITY_VISIBLE(p, true, false)
      N.CLEAR_PED_TASKS_IMMEDIATELY(p)
      N.SET_BLOCKING_OF_NON_TEMPORARY_EVENTS(p, true)
      N.TASK_ENTER_VEHICLE(p, bus, 8000, seatK - 1, 1.0, 1, 0)
      job.riding[seatK] = true
      job.boardLeft = job.boardLeft - 1
    end

    local function stepBoard(t)
      if job.boardLeft > 0 then spawnRider(t); return end
      job.boardAt = job.boardAt or t
      if t - job.boardAt < BOARD_MS then return end
      -- yang belum duduk dimasukkan paksa supaya tidak ada yang tertinggal di jalan
      for k = 1, SEATS do
        if job.riding[k] and exists(pool[k]) and not yes(N.IS_PED_IN_VEHICLE(pool[k], bus, false)) then
          N.SET_PED_INTO_VEHICLE(pool[k], bus, k - 1)
        end
      end
      N.SET_VEHICLE_DOOR_SHUT(bus, 0, false)
      N.SET_VEHICLE_DOOR_SHUT(bus, 1, false)
      addMoney(PAY_STOP)
      job.earned = job.earned + PAY_STOP
      job.i = job.i + 1
      job.phase, job.routeAt = "drive", 0
      say("+$" .. PAY_STOP .. "  Lanjut ke halte berikutnya")
    end

    ----------------------------------------------------------------
    -- FRAME
    ----------------------------------------------------------------
    local function frame()
      if yes(N.GET_IS_LOADING_SCREEN_ACTIVE()) or yes(N.IS_PAUSE_MENU_ACTIVE()) then return end
      local ped = N.PLAYER_PED_ID()
      if not ped or ped == 0 then return end
      local t = now()
      if not depotBlip or not blipAlive(depotBlip) then
        depotBlip = N.ADD_BLIP_FOR_COORD(DEPOT.x, DEPOT.y, DEPOT.z)
        if depotBlip == 0 then depotBlip = nil end
        if depotBlip then
          N.SET_BLIP_SPRITE(depotBlip, 513)
          N.SET_BLIP_AS_SHORT_RANGE(depotBlip, true)
        end
      end
      if t < msgUntil then text(msg, 0.80) end
      local x, y, z = N.GET_ENTITY_COORDS(ped, true)
      if DEBUG_COORD and x then
        text(string.format("X %.2f  Y %.2f  Z %.2f  H %.1f", x, y, z or 0.0, N.GET_ENTITY_HEADING(ped) or 0.0), 0.30)
      end
      local function dist(px, py) return math.sqrt((x - px) ^ 2 + (y - py) ^ 2) end

      if not job then
        if dist(DEPOT.x, DEPOT.y) > 40 or yes(N.IS_PED_IN_ANY_VEHICLE(ped, false)) then return end
        marker(DEPOT.x, DEPOT.y, DEPOT.z, 1.5)
        if dist(DEPOT.x, DEPOT.y) < 2.0 then
          text("Tahan ~y~[PANAH KANAN]~w~ untuk jadi supir bus", 0.88)
          if held(700) then start() end
        end
        return
      end

      if yes(N.IS_PED_DEAD_OR_DYING(ped, true)) then return finish("Shift batal") end
      if held(CANCEL_HOLD_MS) then return finish("Shift dibatalkan") end

      if job.phase == "prepare" then
        text("Menyiapkan bus...", 0.88)
        return stepPrepare(t)
      end

      if not exists(bus) or not yes(N.IS_VEHICLE_DRIVEABLE(bus, false)) then
        return finish("Bus rusak, shift batal")
      end
      if not yes(N.IS_PED_IN_VEHICLE(ped, bus, false)) then
        text("Kembali ke bus!", 0.88)
        -- selagi pemain di luar bus, jangan jalankan alur turun/naik penumpang
        if job.phase ~= "drive" then return end
      end

      local p = snapped[job.i]
      if job.phase == "drive" and not p.solved and dist(p.x, p.y) < SOLVE_RADIUS then
        solveStop(job.i); p = snapped[job.i]
      end
      local isTerm = p.terminal == true
      if isTerm then marker(p.x, p.y, p.z, 8.0, 80, 200, 80) else marker(p.x, p.y, p.z, 5.0) end
      text(string.format("%s (%d/%d)  |  Penumpang %d  |  Gaji $%d", p.name or "Halte", job.i, #ROUTE,
        riderCount(), job.earned), 0.92)

      if job.phase == "drive" then
        local d = dist(p.x, p.y)
        -- pasang ulang rute GPS berkala (script lain bisa mengambil alih satu-satunya rute).
        -- GPS: ke titik pendekatan dulu, baru ke halte
        if p.via and job.viaDone ~= job.i then
          local relx, rely = x - p.x, y - p.y
          local along = relx * p.fx + rely * p.fy
          local lat   = relx * p.fy - rely * p.fx
          local hx, hy = fwdFromHeading(N.GET_ENTITY_HEADING(bus) or 0.0)
          local searah = hx * p.fx + hy * p.fy > 0.7 and along < 0 and along > -APPROACH_BACK - 10
                         and math.abs(lat) < 12
          if searah or dist(p.via.x, p.via.y) < 20 then job.viaDone, job.routeAt = job.i, 0 end
        end
        if t - (job.routeAt or 0) > ROUTE_REFRESH_MS then
          job.routeAt = t
          local g = (p.via and job.viaDone ~= job.i) and p.via or p
          showRoute(g.x, g.y, p.z)
        end
        local inBus = yes(N.IS_PED_IN_VEHICLE(ped, bus, false))
        if inBus and d < (isTerm and TERMINAL_RADIUS or ARRIVE_RADIUS) then
          if (N.GET_ENTITY_SPEED(bus) or 0) < 0.5 then
            -- cek lajur: bus harus sejajar marker di tepi kanan jalan
            local inLane = true
            if p.lane then
              local bx, by = N.GET_ENTITY_COORDS(bus, true)
              if bx then
                local relx, rely = bx - p.x, by - p.y
                local along = relx * p.fx + rely * p.fy
                local lat   = relx * p.fy - rely * p.fx        -- + = kanan arah jalan
                inLane = math.abs(along) <= LANE_ALONG and math.abs(lat) <= LANE_LATERAL
              end
            end
            if inLane then
              job.offAt = nil
              beginUnload(t)
            else
              job.offAt = job.offAt or t
              if t - job.offAt >= LANE_FALLBACK_MS then
                job.offAt = nil
                beginUnload(t)
              else
                text("Parkir di lajur KANAN, sejajar marker kuning", 0.88)
              end
            end
          else
            text(isTerm and "Masuk terminal, berhenti" or "Berhenti di halte (lajur kanan)", 0.88)
          end
        else
          job.offAt = nil
        end
        return
      end

      -- unload / board: bus ditahan, pemain tidak bisa keluar
      N.DISABLE_CONTROL_ACTION(0, 71, true) -- gas
      N.DISABLE_CONTROL_ACTION(0, 75, true) -- keluar kendaraan
      text("Penumpang naik/turun...", 0.88)
      if job.phase == "unload" then stepUnload(t) else stepBoard(t) end
    end

    local function onActivate()
      if depotBlip and blipAlive(depotBlip) then N.SET_BLIP_ALPHA(depotBlip, 255) end
    end

    local function onShutdown()
      finish(nil)
      if depotBlip and blipAlive(depotBlip) then N.SET_BLIP_ALPHA(depotBlip, 0) end
      holdAt, mustRelease, msgUntil = nil, false, 0
    end

    return { onFrame = frame, onActivate = onActivate, onShutdown = onShutdown }
end
----------------------------------------------------------------------
-- KONFIGURASI HUB (ubah di sini kalau tombol tidak cocok)
----------------------------------------------------------------------
local HUB = {
    -- Buka menu HANYA dengan: TAHAN R1 + tekan X (Cross).
    -- R1 = INPUT_FRONTEND_RB (206) / INPUT_COVER (44). X (Cross) = INPUT_FRONTEND_ACCEPT (201).
    -- CATATAN: INPUT_JUMP (22) SENGAJA DIHAPUS dari openControls -- di gamepad kontrol 22 itu
    -- tombol KOTAK (Square), bukan X, jadi sebelumnya R1+Kotak ikut membuka menu.
    modifierControls = { 206, 44 },
    openControls     = { 201 },
    -- Menu TIDAK dibuka kalau salah satu tombol ini ikut ditahan (L1 = jisung_menu.lua: L1+X),
    -- supaya L1+R1+X tidak membuka dua menu sekaligus.
    blockOpenWhileHeld = { 205 },
    -- Navigasi di dalam menu.
    upControls      = { 172, 188 }, -- D-pad atas
    downControls    = { 173, 187 }, -- D-pad bawah
    confirmControls = { 201 },      -- X: aktifkan / matikan script terpilih
    cancelControls  = { 202, 200 }, -- Bulat (Circle) / ESC: tutup menu
    -- Selagi R1 ditahan, aksi bawaan game ini dimatikan supaya R1+X tidak
    -- sekaligus bikin karakter lompat (22) / masuk cover (44) / rem tangan (76).
    -- (44 cover / 76 rem tangan TIDAK diblok selama R1 ditahan, supaya R1 tetap jadi rem tangan;
    --  keduanya hanya diblok di frame R1+X dipencet untuk membuka menu)
    -- (22 = Kotak/lompat TIDAK lagi diblok selagi R1 ditahan, karena Kotak sudah tidak membuka menu.)
    suppressWhileModifier = {},
    suppressOnOpen        = { 21, 22, 44, 76 }, -- 21 = sprint (X di gamepad), 22 = lompat
    -- Kontrol yang dimatikan selama menu terbuka (biar tidak nyelonong ke game).
    menuDisable = { 22, 24, 25, 27, 19, 37, 44, 51, 52, 76, 140, 141, 142,
                    172, 173, 174, 175, 187, 188, 200, 201, 202, 206 },
    closeMenuOnSelect = true,  -- SUDAH TIDAK DIPAKAI: menu sekarang selalu tetap terbuka setelah X (ON/OFF), tutup cuma lewat Bulat.
    singleActive      = false, -- true: mengaktifkan satu script otomatis mematikan yang lain.
    gateCooldownMs    = 250,   -- input tetap diblokir sekian ms setelah menu ditutup.
}
----------------------------------------------------------------------
-- DAFTAR SCRIPT
----------------------------------------------------------------------
local Scripts = {
    { key = "fuel",     label = "Sistem BBM",      factory = createFuel,
      desc = "Isi BBM di pompa, gauge bensin, BBM berkurang saat nyetir" },
    { key = "billiards",label = "Bilyar 9-Ball",   factory = createBilliards,
      desc = "Main bilyar lawan AI di meja bilyar terdekat" },
    { key = "drag",     label = "Drag Race 201m",  factory = createDragRace,
      desc = "Balapan motor lawan AI dari titik start yang ditandai" },
    { key = "fishing",  label = "Memancing",       factory = createFishing,
      desc = "Mancing di tepi/dalam air (minigame power meter)" },
    { key = "lift",     label = "Lift System",     factory = createLift,
      desc = "Naik/turun lift antar lantai (~INPUT_FRONTEND_LEFT~~INPUT_FRONTEND_RIGHT~)" },
    { key = "gacoan",   label = "Mie Gacoan",       factory = createGacoan,
      desc = "Pesan mie di kasir Gacoan, duduk & makan di kursi" },
    { key = "polisi",   label = "Polisi Job",       factory = createPolisi,
      desc = "ON/OFF DUTY di Mission Row PD: Polantas, PDH, PDL (F6 / ~INPUT_FRONTEND_RIGHT~)" },
    { key = "ojek",     label = "Ojek Job",         factory = createOjek,
      desc = "ON DUTY di pangkalan ojek (E): antar penumpang & antar makanan" },
    { key = "sholat",   label = "Sholat Jamaah",    factory = createSholat,
      desc = "Sholat sendiri / berjamaah (+4 makmum): ~INPUT_FRONTEND_RIGHT~ buka menu, ~INPUT_FRONTEND_CANCEL~ selesai" },
    { key = "joget",    label = "Joget Sadbor",     factory = createJogetSadbor,
      desc = "Joget sadbor sendiri / bareng (+4 NPC): ~INPUT_FRONTEND_RIGHT~ buka menu, ~INPUT_FRONTEND_CANCEL~ berhenti" },
    { key = "cinema",   label = "Mode Sinematik",   factory = createCinema,
      desc = "Kamera bebas + jalur keyframe + rekam: tahan ~INPUT_FRONTEND_LB~+~INPUT_FRONTEND_RB~ untuk masuk/keluar" },
    { key = "kite",     label = "Main Layangan",    factory = createKite,
      desc = "Layangan: ~INPUT_FRONTEND_RIGHT~ ambil, X tahan terbang, Bulat gulung, Segitiga putus" },
    { key = "supirbus", label = "Supir Bus",        factory = createSupirBus,
      desc = "Supir bus di terminal Dashhound: halte berurutan di lajur kanan, halte terakhir = terminal. Tahan ~INPUT_FRONTEND_RIGHT~ mulai/batal" },
}
-- Buat semua modul sekali di awal. Kalau satu gagal dimuat, yang lain tetap jalan.
for _, s in ipairs(Scripts) do
    s.active = false
    local ok, mod = pcall(s.factory)
    if ok and type(mod) == "table" and type(mod.onFrame) == "function" then
        s.mod = mod
    else
        s.failed = true
        s.err = tostring(mod)
        notify("~r~[Hub] Gagal memuat " .. s.label .. ": " .. s.err)
    end
end
----------------------------------------------------------------------
-- AKTIFKAN / MATIKAN SCRIPT
----------------------------------------------------------------------
local function setActive(s, on)
    if s.failed or s.active == on then return end
    if on then
        if HUB.singleActive then
            for _, other in ipairs(Scripts) do
                if other ~= s and other.active then
                    setActive(other, false)
                end
            end
        end
        s.active = true
        if s.mod.onActivate then
            local ok, err = pcall(s.mod.onActivate)
            if not ok then notify("~r~[Hub] " .. s.label .. " onActivate error: " .. tostring(err)) end
        end
        notify("~g~[Hub] " .. s.label .. " DIAKTIFKAN.")
    else
        s.active = false
        if s.mod.onShutdown then
            local ok, err = pcall(s.mod.onShutdown)
            if not ok then notify("~r~[Hub] " .. s.label .. " onShutdown error: " .. tostring(err)) end
        end
        notify("~r~[Hub] " .. s.label .. " DIMATIKAN.")
    end
end
----------------------------------------------------------------------
-- INPUT (raw -- tidak lewat proxy, jadi tetap terbaca selagi menu terbuka)
----------------------------------------------------------------------
local function anyHeld(list)
    for _, c in ipairs(list) do
        if truthy(hn("IS_CONTROL_PRESSED", 0, c)) or truthy(hn("IS_DISABLED_CONTROL_PRESSED", 0, c)) then
            return true
        end
    end
    return false
end
local function anyJustPressed(list)
    for _, c in ipairs(list) do
        if truthy(hn("IS_CONTROL_JUST_PRESSED", 0, c)) or truthy(hn("IS_DISABLED_CONTROL_JUST_PRESSED", 0, c)) then
            return true
        end
    end
    return false
end
local function disableList(list)
    for _, c in ipairs(list) do hn("DISABLE_CONTROL_ACTION", 0, c, true) end
end
----------------------------------------------------------------------
-- MENU
----------------------------------------------------------------------
local function openMenu()
    Menu.open    = true
    Menu.blocked = true -- efek langsung di frame ini juga
    if Menu.index < 1 or Menu.index > #Scripts then Menu.index = 1 end
end
local function closeMenu()
    Menu.open      = false
    Menu.gateUntil = (hn("GET_GAME_TIMER") or 0) + HUB.gateCooldownMs
    Menu.blocked   = true -- tetap diblokir sampai cooldown lewat
end
local function drawText(msg, x, y, scale, r, g, b, a, font)
    if JISUNG_ICONS and JISUNG_ICONS.line(msg, x, y, scale, r, g, b, a, font or 0, "center") then return end
    hn("SET_TEXT_FONT", font or 0)
    hn("SET_TEXT_SCALE", scale, scale)
    hn("SET_TEXT_COLOUR", r, g, b, a)
    hn("SET_TEXT_OUTLINE")
    hn("SET_TEXT_CENTRE", true)
    hn("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
    hn("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", msg)
    hn("END_TEXT_COMMAND_DISPLAY_TEXT", x, y)
end
local function statusLabel(s)
    if s.failed then return "~o~[ERROR]" end
    if s.active then return "~g~[ON]" end
    return "~r~[OFF]"
end
-- LATAR PANEL HUB: tanpa gambar/banner (tidak ada tekstur YTD yang diminta lagi), hanya kotak polos gelap.
JISUNG_PANEL = {}
function JISUNG_PANEL.draw(cx, cy, w, h)
    hn("DRAW_RECT", cx, cy, w, h, 14, 18, 30, 235)
end
-- IKON TOMBOL (sprite). Dipakai oleh semua teks bantuan yang memuat token ~INPUT_FRONTEND_xxx~.
-- Kalau YTD "jisung_btn" (berisi btn_x, btn_o, btn_sq, btn_tr, btn_l1, btn_r1, btn_l2, btn_r2,
-- btn_l3, btn_r3, btn_up, btn_down, btn_left, btn_right) ADA di game -> token digambar sebagai ikon.
-- Kalau TIDAK ada -> line() mengembalikan false dan teks tampil dengan token bawaan game.
JISUNG_ICONS = { dict = "jisung_btn", nextReq = 0, ratio = 0.5625,
    map = { ACCEPT = "btn_x", CANCEL = "btn_o", X = "btn_sq", Y = "btn_tr",
            LB = "btn_l1", RB = "btn_r1", LT = "btn_l2", RT = "btn_r2", LS = "btn_l3", RS = "btn_r3",
            UP = "btn_up", DOWN = "btn_down", LEFT = "btn_left", RIGHT = "btn_right" } }
function JISUNG_ICONS.has(msg)
    return type(msg) == "string" and msg:find("~INPUT_FRONTEND_", 1, true) ~= nil
end
function JISUNG_ICONS.ready()
    local d = JISUNG_ICONS
    if truthy(hn("HAS_STREAMED_TEXTURE_DICT_LOADED", d.dict)) then return true end
    local t = hn("GET_GAME_TIMER") or 0
    if t >= d.nextReq then
        d.nextReq = t + 500
        hn("REQUEST_STREAMED_TEXTURE_DICT", d.dict, false)
    end
    return false
end
function JISUNG_ICONS.width(str, scale, font)
    if str == "" then return 0.0 end
    local sp = 0
    for _ in str:gmatch(" ") do sp = sp + 1 end
    local trimmed = str:gsub("^%s+", ""):gsub("%s+$", "")
    local w
    if trimmed ~= "" then
        local ok, v = pcall(function()
            hn("SET_TEXT_FONT", font)
            hn("SET_TEXT_SCALE", scale, scale)
            hn("BEGIN_TEXT_COMMAND_GET_SCREEN_WIDTH_OF_DISPLAY_TEXT", "STRING")
            hn("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", trimmed)
            return hn("END_TEXT_COMMAND_GET_SCREEN_WIDTH_OF_DISPLAY_TEXT", true)
        end)
        if ok and type(v) == "number" and v > 0 then w = v end
        if not w then w = (utf8.len(trimmed) or #trimmed) * scale * 0.0155 end
    else
        w = 0.0
    end
    return w + sp * scale * 0.0075
end
-- mode: "center" | "right" | nil (rata kiri). Return true kalau berhasil digambar dengan ikon.
function JISUNG_ICONS.line(msg, x, y, scale, r, g, b, a, font, mode)
    if not JISUNG_ICONS.has(msg) or not JISUNG_ICONS.ready() then return false end
    font = font or 0
    local ih = scale * 0.10
    local iw = ih * JISUNG_ICONS.ratio
    local segs, total
    -- JISUNG OPT: cache per teks (parse + ukur lebar cuma sekali, bukan tiap frame)
    local cache = JISUNG_ICONS._cache
    if not cache then cache = { n = 0 }; JISUNG_ICONS._cache = cache end
    local e = cache[msg]
    if e and e.scale == scale and e.font == font then
        segs, total = e.segs, e.total
    else
        segs = {}
        local pos = 1
        while true do
            local i, j, key = msg:find("~INPUT_FRONTEND_(%u+)~", pos)
            if not i then segs[#segs + 1] = { t = msg:sub(pos) }; break end
            if i > pos then segs[#segs + 1] = { t = msg:sub(pos, i - 1) } end
            local tex = JISUNG_ICONS.map[key]
            if tex then segs[#segs + 1] = { icon = tex } else segs[#segs + 1] = { t = "" } end
            pos = j + 1
        end
        local gap0 = scale * 0.008
        total = 0.0
        for _, sg in ipairs(segs) do
            if sg.icon then sg.w = iw + gap0 * 2 else sg.w = JISUNG_ICONS.width(sg.t, scale, font) end
            total = total + sg.w
        end
        if cache.n > 150 then   -- batasi ukuran cache (teks dinamis)
            for k in pairs(cache) do cache[k] = nil end
            cache.n = 0
        end
        if not e then cache.n = cache.n + 1 end
        cache[msg] = { scale = scale, font = font, segs = segs, total = total }
    end
    local gap = scale * 0.008
    local cx = x
    if mode == "center" then cx = x - total / 2 elseif mode == "right" then cx = x - total end
    local cy = y + scale * 0.056
    for _, sg in ipairs(segs) do
        if sg.icon then
            hn("DRAW_SPRITE", JISUNG_ICONS.dict, sg.icon, cx + sg.w / 2, cy, iw, ih, 0.0, 255, 255, 255, a or 255)
        elseif sg.t ~= "" and sg.t:find("%S") then
            local lead = sg.t:match("^(%s*)") or ""
            hn("SET_TEXT_FONT", font)
            hn("SET_TEXT_SCALE", scale, scale)
            hn("SET_TEXT_COLOUR", r or 255, g or 255, b or 255, a or 255)
            hn("SET_TEXT_OUTLINE")
            hn("SET_TEXT_CENTRE", false)
            hn("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
            hn("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", (sg.t:gsub("^%s+", "")))
            hn("END_TEXT_COMMAND_DISPLAY_TEXT", cx + #lead * scale * 0.0075, y)
        end
        cx = cx + sg.w
    end
    return true
end
local function drawMenu()
    local n      = #Scripts
    local cx     = 0.5
    local top    = 0.20
    local rowH   = 0.043 -- dirapatkan supaya 13 baris muat di layar
    local panelW = 0.38
    local panelH = 0.135 + n * rowH + 0.095
    local cy     = top + panelH / 2
    hn("DRAW_RECT", cx, cy, panelW + 0.006, panelH + 0.010, 255, 255, 255, 60)
    JISUNG_PANEL.draw(cx, cy, panelW, panelH)
    drawText("JISUNG PATCH", cx, top + 0.012, 0.55, 255, 255, 255, 255, 4)
    drawText("Pilih script yang ingin diaktifkan", cx, top + 0.062, 0.30, 190, 190, 190, 230)
    for i, s in ipairs(Scripts) do
        local rowCy = top + 0.125 + (i - 1) * rowH
        local sel   = (i == Menu.index)
        if sel then
            hn("DRAW_RECT", cx, rowCy, panelW - 0.03, rowH - 0.008, 40, 90, 170, 215)
        end
        local c = sel and 255 or 185
        drawText(string.format("%d. %s   %s", i, s.label, statusLabel(s)),
                 cx, rowCy - 0.016, 0.40, c, c, c, 255)
    end
    local sel = Scripts[Menu.index]
    local footY = top + 0.125 + n * rowH
    if sel then
        drawText(sel.failed and ("Gagal dimuat: " .. tostring(sel.err)) or sel.desc,
                 cx, footY - 0.004, 0.28, 255, 220, 90, 235)
    end
    drawText("~INPUT_FRONTEND_UP~~INPUT_FRONTEND_DOWN~ Pilih    ~INPUT_FRONTEND_ACCEPT~ Aktifkan / Matikan    ~INPUT_FRONTEND_CANCEL~ Tutup",
             cx, footY + 0.036, 0.26, 210, 210, 210, 225)
    -- Watermark kecil di dalam panel UI (pojok kanan-bawah panel).
    drawText("JISUNG PATCH", cx + panelW / 2 - 0.05, cy + panelH / 2 - 0.022, 0.20, 255, 255, 255, 140)
end
local function handleMenuInput()
    local n = #Scripts
    if anyJustPressed(HUB.cancelControls) then
        closeMenu()
        return
    end
    if anyJustPressed(HUB.upControls) then
        Menu.index = Menu.index - 1
        if Menu.index < 1 then Menu.index = n end
    elseif anyJustPressed(HUB.downControls) then
        Menu.index = Menu.index + 1
        if Menu.index > n then Menu.index = 1 end
    elseif anyJustPressed(HUB.confirmControls) then
        local s = Scripts[Menu.index]
        if s and not s.failed then
            setActive(s, not s.active)
            -- Menu TIDAK pernah auto-close lagi, baik saat ON maupun OFF.
            -- Tutup cuma lewat tombol Bulat (HUB.cancelControls).
        end
    end
end
----------------------------------------------------------------------
-- MAIN LOOP -- satu-satunya onFrame() yang dipanggil Velora
----------------------------------------------------------------------
local errAt = {}
local function reportError(tag, err)
    local t = hn("GET_GAME_TIMER") or 0
    if t - (errAt[tag] or -99999) > 2000 then
        errAt[tag] = t
        notify("~r~[Hub] error (" .. tag .. "): " .. tostring(err))
    end
end
local function hubTick()
    local t = hn("GET_GAME_TIMER") or 0
    Menu.blocked = Menu.open or t < Menu.gateUntil
    if not Menu.open then
        if anyHeld(HUB.modifierControls) then
            disableList(HUB.suppressWhileModifier)
            if anyJustPressed(HUB.openControls) and not anyHeld(HUB.blockOpenWhileHeld) and not _G.CinemaActive then
                disableList(HUB.suppressOnOpen)
                openMenu()
            end
        end
    else
        disableList(HUB.menuDisable)
        handleMenuInput()
        if Menu.open then drawMenu() end
    end
    -- Jalankan hanya script yang AKTIF. Tiap script diisolasi pcall.
    for _, s in ipairs(Scripts) do
        if s.active then
            local ok, err = pcall(s.mod.onFrame)
            if not ok then reportError(s.key, err) end
        end
    end
end
function onFrame()
    local ok, err = pcall(hubTick)
    if not ok then reportError("hub", err) end
end
-- Hook resmi saat toggle OFF: bereskan semua script yang sedang aktif.
function onShutdown()
    Menu.open, Menu.blocked = false, false
    for _, s in ipairs(Scripts) do
        if s.active and s.mod and s.mod.onShutdown then
            local ok, err = pcall(s.mod.onShutdown)
            if not ok then notify("~r~[Hub] " .. s.label .. " shutdown error: " .. tostring(err)) end
        end
        s.active = false
    end
end
notify("~b~Jisung Script loaded [JISUNG PATCH]. Tahan ~INPUT_FRONTEND_RB~ lalu tekan ~INPUT_FRONTEND_ACCEPT~ untuk membuka menu.")
