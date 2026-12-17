--[[
  adzan_spbu.lua -- adzan di area SPBU tiap masuk waktu sholat (otomatis aktif sejak game dibuka)
  Berdiri sendiri seperti kursi.lua: tidak perlu di-ON lewat menu Jisung Script.
]]

local function notify(msg)
    if Velora and Velora.Print then Velora.Print(msg) end
end

--[[
  Cara kerja (mengikuti pola joget_sadbor.lua: native.playsound(file, loop))
    - Otomatis aktif sejak game dibuka (tanpa menu).
    - Tiap jam game masuk waktu sholat (lihat PRAYERS) DAN pemain berada
      dalam radius SPBU, adzan diputar sekali.
    - Makin jauh dari SPBU suara makin kecil (fade perlahan), hilang total di
      batas RADIUS, lalu adzan berhenti. Butuh native.setvolume (PRX versi ini);
      kalau PRX lama, adzan langsung berhenti saat keluar radius.
    - Pemain masuk SPBU saat adzan masih dalam jendela waktu -> adzan mulai dari awal.
    - File suara: assets/adzan.wav (WAV PCM 16-bit) ditanam ke plugin saat build,
      lalu ditulis ke /data/GoldHEN/scripthook/ otomatis (sama seperti sadbor.wav).
    - Catatan: pemutar suara cuma punya 1 jalur. Kalau joget sadbor sedang
      memutar suara, adzan tidak memotongnya.
]]
local SOUND_FILE  = "adzan.wav"
local SOUND_LOOP  = false
local RADIUS      = 60.0       -- meter dari titik SPBU: di batas ini suara hilang total
local FULL_RADIUS = 12.0       -- dalam jarak ini suara penuh; antara FULL_RADIUS..RADIUS makin pelan
local FADE_CHECK_MS = 100      -- jeda update volume saat adzan berbunyi (ms)
local WINDOW_MIN  = 25         -- jendela (menit JAM GAME) setelah masuk waktu, adzan masih boleh mulai
local DURATION_MS = 240000     -- perkiraan lama file adzan (ms real) -> setelah itu dianggap selesai
local CHECK_MS    = 1000       -- jeda pengecekan (ms)

-- jam dalam GAME. 1 menit game = ~2 detik real. Ubah sesuai selera.
local PRAYERS = {
    { name = "Subuh",   h =  4, m = 30 },
    { name = "Dzuhur",  h = 12, m =  0 },
    { name = "Ashar",   h = 15, m = 15 },
    { name = "Maghrib", h = 18, m =  0 },
    { name = "Isya",    h = 19, m = 15 },
}

-- titik SPBU (koordinat perkiraan; tambah/ubah sesuai kebutuhan)
local SPBU = {
    { x =  265.6, y = -1260.3, z = 29.3,  name = "SPBU Strawberry" },
    { x = -724.6, y =  -935.2, z = 19.2,  name = "SPBU Little Seoul" },
    { x =  620.8, y =   269.1, z = 103.1, name = "SPBU Vinewood" },
    { x = 1208.9, y = -1402.6, z = 35.2,  name = "SPBU El Burro" },
    { x =-2096.2, y =  -320.3, z = 13.2,  name = "SPBU Del Perro" },
    { x = 2581.0, y =   362.0, z = 108.5, name = "SPBU Tataviam" },
    { x = 1701.3, y =  6416.0, z = 32.8,  name = "SPBU Paleto Bay" },
    { x = 2679.9, y =  3263.9, z = 55.2,  name = "SPBU Grand Senora" },
    { x =  -70.2, y = -1761.8, z = 29.5,  name = "SPBU Davis" },
    { x = 1181.4, y =  -330.8, z = 69.3,  name = "SPBU Mirror Park" },
    { x = 2005.1, y =  3773.9, z = 32.4,  name = "SPBU Sandy Shores" },
    { x = 1687.2, y =  4929.4, z = 42.1,  name = "SPBU Grapeseed" },
    { x =  264.9, y =  2606.6, z = 44.9,  name = "SPBU Harmony" },
    { x =-1437.6, y =  -276.7, z = 46.2,  name = "SPBU Morningwood" },
}

local unpack = table.unpack or unpack
local function ncall(name, ...)
    local f = _G.Native and _G.Native[name]
    if f == nil then f = _G[name] end
    if not f then return nil end
    local r = { pcall(f, ...) }
    if not r[1] then return nil end
    return unpack(r, 2)
end

local M = { enabled = true }
local playing     = false    -- adzan SAYA yang sedang diputar
local playStart   = 0
local lastCheck   = 0
local fired       = {}       -- fired[nama] = true kalau sudah diputar di jendela ini
local currentName = nil

local function nowMs() return ncall("GET_GAME_TIMER") or 0 end

local function stopAdzan()
    if playing then
        if native and native.stopsound then pcall(native.stopsound) end
        playing = false
    end
    currentName = nil
end

-- jarak (datar x/y) ke SPBU terdekat; nil kalau koordinat pemain gagal dibaca
local function nearestSpbu()
    local p = ncall("PLAYER_PED_ID")
    if not p then return nil end
    local x, y = ncall("GET_ENTITY_COORDS", p, true)
    if not x then return nil end
    local best
    for _, s in ipairs(SPBU) do
        local dx, dy = x - s.x, y - s.y
        local d = math.sqrt(dx * dx + dy * dy)
        if not best or d < best then best = d end
    end
    return best
end

local function nearSpbu()
    local d = nearestSpbu()
    return d ~= nil and d <= RADIUS
end

-- 1.0 dekat SPBU -> 0.0 di batas RADIUS (turun linear)
local function volumeFor(d)
    if d <= FULL_RADIUS then return 1.0 end
    if d >= RADIUS then return 0.0 end
    return (RADIUS - d) / (RADIUS - FULL_RADIUS)
end

local function setVol(v)
    if native and native.setvolume then pcall(native.setvolume, v) end
end

-- waktu sholat yang jendelanya sedang berlaku (menit game sejak masuk waktu < WINDOW_MIN)
local function activePrayer(hh, mm)
    local cur = hh * 60 + mm
    for _, pr in ipairs(PRAYERS) do
        local diff = (cur - (pr.h * 60 + pr.m)) % 1440
        if diff < WINDOW_MIN then return pr end
    end
    return nil
end

local function startAdzan(pr)
    if not (native and native.playsound) then return false end
    local ok, res = pcall(native.playsound, SOUND_FILE, SOUND_LOOP)
    if ok and res then
        playing, playStart, currentName = true, nowMs(), pr.name
        local d = nearestSpbu()
        setVol(d and volumeFor(d) or 1.0)
        fired[pr.name] = true
        return true
    end
    fired[pr.name] = true   -- file tidak ada: jangan dicoba tiap detik
    notify("Suara tidak ada: " .. SOUND_FILE)
    return false
end

local lastFade = 0

local function frame()
    if not M.enabled then return end
    local t = nowMs()

    -- saat adzan berbunyi: update volume (fade) tiap FADE_CHECK_MS
    if playing then
        if t - lastFade < FADE_CHECK_MS then return end
        lastFade = t
        local d = nearestSpbu()
        local canFade = native and native.setvolume
        if not d or d >= RADIUS or (not canFade and d > RADIUS)
           or (t - playStart) >= DURATION_MS then
            local hh = tonumber(ncall("GET_CLOCK_HOURS")) or 0
            local mm = tonumber(ncall("GET_CLOCK_MINUTES")) or 0
            local pr = activePrayer(hh, mm)
            local left = d and d >= RADIUS
            stopAdzan()
            if left and pr then fired[pr.name] = nil end  -- boleh mulai lagi kalau balik ke SPBU
        else
            setVol(volumeFor(d))
        end
        return
    end

    if t - lastCheck < CHECK_MS then return end
    lastCheck = t

    local hh = tonumber(ncall("GET_CLOCK_HOURS"))
    local mm = tonumber(ncall("GET_CLOCK_MINUTES"))
    if not (hh and mm) then return end

    local pr = activePrayer(hh, mm)
    -- reset penanda untuk waktu sholat yang jendelanya sudah lewat
    for _, p in ipairs(PRAYERS) do
        if fired[p.name] and not (pr and pr.name == p.name) then fired[p.name] = nil end
    end

    if pr and not fired[pr.name] and nearSpbu() then startAdzan(pr) end
end

function M.onFrame()
    local ok, err = pcall(frame)
    if not ok then
        stopAdzan()
        if print then print("[adzan_spbu] error: " .. tostring(err)) end
    end
end

function M.onShutdown()
    stopAdzan()
    fired = {}
end

-- ============================================================
--  HOOK (disambung ke onFrame yang sudah ada, tidak menimpa)
-- ============================================================
local prevOnFrame = onFrame
function onFrame()
    if prevOnFrame then prevOnFrame() end
    M.onFrame()
end

local prevOnShutdown = onShutdown
function onShutdown()
    if prevOnShutdown then prevOnShutdown() end
    M.onShutdown()
end
