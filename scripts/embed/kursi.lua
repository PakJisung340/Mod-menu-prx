--[[
  kursi.lua -- duduk di prop kursi (otomatis aktif sejak game dibuka)

  Cara pakai:
    - Dekati prop kursi mana pun (daftar model ada di CHAIR_MODELS) -> muncul tulisan
      "Tahan [PANAH KANAN] untuk duduk" + bar progres.
    - Panah kanan HARUS DITAHAN (HoldMs) sampai bar penuh, baru karakter duduk.
      Dilepas sebelum penuh = batal, bar mengulang dari nol.
    - Berdiri: tekan X (lompat) atau gerakkan stick agak jauh.
    - Tiap JENIS kursi punya animasi & posisi duduk sendiri (lihat PROFILES / MODEL_GROUPS):
      kursi biasa, kursi meja makan, kursi kantor, sofa kecil, bangku bar, kursi lipat, bench.
    - STEL POSISI LANGSUNG saat duduk (kalau badan masih tenggelam/melayang):
        D-pad atas/bawah = naik/turun, D-pad kiri/kanan = mundur/maju.
      Hasil stel diingat per model selama game jalan dan dicetak ke log
      ("[kursi] prop_chair_01a dz=+0.06 df=+0.00") supaya bisa disalin ke PROFILES/OVERRIDES.

  Catatan:
    - Native GET_CLOSEST_OBJECT_OF_TYPE hanya melihat objek dinamis. Kursi yang berupa
      objek statis peta mungkin tidak terdeteksi. Itu keterbatasan native, bukan bug.
    - Pemindaian dibatasi (ScanIntervalMs) supaya ringan, dan baru mulai setelah layar
      tampil + masa tunggu StartDelayMs (aman dari loading).
    - Kalau menghadap salah arah, ubah hdg di PROFILES (atau OVERRIDES untuk satu model).
      Kalau animasi duduk terasa tidak cocok di satu jenis, ganti scenario-nya di PROFILES.
]]

-- ============================================================
--  AKSES NATIVE AMAN
-- ============================================================
local unpack = table.unpack or unpack

local function lookup(name)
    local nat = _G.Native
    local f = nat and nat[name]
    if f == nil then f = _G[name] end
    return f
end

local function ncall(name, ...)
    local f = lookup(name)
    if not f then return nil end
    local packed = { pcall(f, ...) }
    if not packed[1] then return nil end
    return unpack(packed, 2)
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

-- ============================================================
--  CONFIG
-- ============================================================
local CONFIG = {
    Enabled        = true,    -- langsung aktif saat game dibuka
    HoldMs         = 700,     -- lama panah kanan harus ditahan untuk duduk
    SitControl     = 175,     -- INPUT_FRONTEND_RIGHT (panah kanan)
    StandControl   = 22,      -- INPUT_JUMP (X) = berdiri
    SearchRadius   = 1.6,     -- jarak maksimal ke kursi (meter)
    ScanIntervalMs = 400,     -- jeda pemindaian prop (ms)
    StartDelayMs   = 3000,    -- tunggu sekian ms setelah layar tampil sebelum mulai memindai
    IncludeBenches = true,    -- bangku/bench ikut dihitung
    StandMoveAxis  = 0.6,     -- stick digerakkan lebih dari ini = berdiri
}

-- Profil duduk per jenis kursi.
--   scenario = animasi duduk bawaan game
--   dz       = naik(+)/turun(-) posisi badan dari titik prop (meter)  <- ubah ini kalau tenggelam/melayang
--   df       = maju(+)/mundur(-) dari titik prop (meter)
--   hdg      = putar arah hadap relatif ke prop (derajat)
-- Nilai dz awal hanya perkiraan (sudah dinaikkan 3x karena sebelumnya masih kurang tinggi); stel langsung
-- dengan D-pad saat duduk, lalu salin angka dari log ke sini.
local PROFILES = {
    chair    = { scenario = "PROP_HUMAN_SEAT_CHAIR",         dz = 0.38, df = 0.0, hdg = 180.0 },  -- kursi santai
    upright  = { scenario = "PROP_HUMAN_SEAT_CHAIR_UPRIGHT", dz = 0.38, df = 0.0, hdg = 180.0 },  -- kursi meja makan, tegak
    office   = { scenario = "PROP_HUMAN_SEAT_COMPUTER",      dz = 0.40, df = 0.0, hdg = 180.0 },  -- kursi kantor
    armchair = { scenario = "PROP_HUMAN_SEAT_ARMCHAIR",      dz = 0.36, df = 0.0, hdg = 180.0 },  -- kursi sofa/empuk
    stool    = { scenario = "PROP_HUMAN_SEAT_BAR",           dz = 0.38, df = 0.0, hdg = 180.0 },  -- bangku bar
    deck     = { scenario = "PROP_HUMAN_SEAT_DECKCHAIR",     dz = 0.33, df = 0.0, hdg = 180.0 },  -- kursi lipat/santai
    bench    = { scenario = "PROP_HUMAN_SEAT_BENCH",         dz = 0.40, df = 0.0, hdg = 180.0 },  -- bench taman
}

-- Model prop bawaan GTA V per jenis. Nama yang tidak ada di game tidak berbahaya (tidak ketemu).
local MODEL_GROUPS = {
    chair = {
        "prop_chair_01a", "prop_chair_01b", "prop_chair_02", "prop_chair_03", "prop_chair_04a",
        "prop_chair_04b", "prop_chair_05", "prop_chair_06", "prop_chair_07", "prop_chair_08",
        "prop_chair_09", "prop_chair_10", "prop_chateau_chair_01", "prop_skid_chair_01",
        "prop_skid_chair_02", "prop_skid_chair_03", "prop_sol_chair", "prop_gc_chair02",
    },
    upright = {
        "prop_table_01_chr_a", "prop_table_01_chr_b", "prop_table_03_chr", "prop_table_03b_chr",
        "prop_table_04_chr", "prop_table_05_chr", "prop_table_06_chr", "prop_table_08_chr",
    },
    office = {
        "prop_off_chair_01", "prop_off_chair_03", "prop_off_chair_04", "prop_off_chair_04b",
        "prop_off_chair_04_s", "prop_off_chair_05", "prop_cs_office_chair", "v_corp_bk_chair3",
    },
    armchair = { "v_ilev_leath_chr", "v_club_stagechair" },
    stool    = { "prop_bar_stool_01", "prop_stool_01" },
    deck     = { "prop_old_deck_chair", "prop_old_deck_chair_02" },
    bench    = {
        "prop_bench_01a", "prop_bench_01b", "prop_bench_01c", "prop_bench_02", "prop_bench_03",
        "prop_bench_04", "prop_bench_05", "prop_bench_06", "prop_bench_07", "prop_bench_08",
        "prop_bench_09", "prop_bench_10", "prop_bench_11",
    },
}

-- Penyimpangan khusus satu model (menimpa profil jenisnya). Contoh:
--   prop_chair_05 = { dz = 0.18, scenario = "PROP_HUMAN_SEAT_CHAIR_UPRIGHT" },
local OVERRIDES = {
}

-- ============================================================
--  STATE
-- ============================================================
local models        = nil          -- { {hash=, scenario=}, ... } (dibuat sekali, lazy)
local readySince    = nil          -- waktu layar pertama kali tampil
local nextScanAt    = 0
local nearby        = nil          -- { obj=, x=, y=, z=, heading=, prof=, model= }
local holdStart     = nil          -- waktu mulai menahan panah kanan
local seated        = nil          -- data sesi duduk saat sedang duduk
local tuned         = {}           -- hasil stel D-pad per model: tuned[model] = { dz=, df= }
local nextTuneAt    = 0
local lastError     = nil

local function now()
    return tonumber(N.GET_GAME_TIMER()) or 0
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

local function drawPrompt(msg, progress)
    drawText(msg, 0.5, 0.88, 0.40, 255, 255, 255, 235)
    if progress then
        local cx, cy, w, h = 0.5, 0.925, 0.12, 0.010
        N.DRAW_RECT(cx, cy, w + 0.004, h + 0.006, 0, 0, 0, 200)
        if progress > 0 then
            N.DRAW_RECT(cx - w / 2 + (w * progress) / 2, cy, w * progress, h, 255, 204, 0, 235)
        end
    end
end

-- ============================================================
--  DETEKSI KURSI
-- ============================================================
local function buildModels()
    local list = {}
    for group, names in pairs(MODEL_GROUPS) do
        if group ~= "bench" or CONFIG.IncludeBenches then
            for _, name in ipairs(names) do
                local h = N.GET_HASH_KEY(name)
                if h then
                    local prof = {}
                    for k, v in pairs(PROFILES[group]) do prof[k] = v end
                    for k, v in pairs(OVERRIDES[name] or {}) do prof[k] = v end
                    list[#list + 1] = { hash = h, name = name, prof = prof }
                end
            end
        end
    end
    return list
end

local function findChair(px, py, pz)
    if not models then models = buildModels() end
    local bestObj, bestM, bestD
    for i = 1, #models do
        local m = models[i]
        local obj = N.GET_CLOSEST_OBJECT_OF_TYPE(px, py, pz, CONFIG.SearchRadius, m.hash, false, false, false)
        if type(obj) == "number" and obj ~= 0 and truthy(N.DOES_ENTITY_EXIST(obj)) then
            local ox, oy, oz = N.GET_ENTITY_COORDS(obj, true)
            if ox then
                local dx, dy = ox - px, oy - py
                local d = dx * dx + dy * dy
                if not bestD or d < bestD then bestD, bestObj, bestM = d, obj, m end
            end
        end
    end
    if not bestObj then return nil end
    local ox, oy, oz = N.GET_ENTITY_COORDS(bestObj, true)
    local hd = tonumber(N.GET_ENTITY_HEADING(bestObj)) or 0.0
    return { obj = bestObj, x = ox, y = oy, z = oz, heading = hd, prof = bestM.prof, model = bestM.name }
end

-- ============================================================
--  DUDUK / BERDIRI
-- ============================================================
local function seatPos(q)
    local r = math.rad(q.h)
    return q.bx - math.sin(r) * q.tf, q.by + math.cos(r) * q.tf, q.bz + q.tz
end

local function sitDown(ped, c)
    local prof = c.prof
    local tn = tuned[c.model] or { dz = 0.0, df = 0.0 }
    local q = {
        model = c.model, prof = prof, t0 = now(), frozen = false, armed = false,
        h = (c.heading + prof.hdg) % 360.0,
        bx = c.x, by = c.y, bz = c.z + prof.dz,       -- titik dasar (profil)
        tz = tn.dz, tf = tn.df + prof.df,             -- stel tambahan (hasil D-pad)
    }
    local x, y, z = seatPos(q)
    N.TASK_START_SCENARIO_AT_POSITION(ped, prof.scenario, x, y, z, q.h, -1, true, true)
    seated = q
    nearby, holdStart = nil, nil
end

local function standUp(ped)
    N.FREEZE_ENTITY_POSITION(ped, false)
    N.CLEAR_PED_TASKS(ped)
    seated = nil
    nearby, holdStart = nil, nil
    nextScanAt = now() + 800        -- jangan langsung duduk lagi
end

local function padPressed(c)
    return truthy(N.IS_CONTROL_PRESSED(0, c)) or truthy(N.IS_DISABLED_CONTROL_PRESSED(0, c))
end

-- stel posisi badan saat duduk: D-pad atas/bawah = tinggi, kiri/kanan = mundur/maju
local function tuneSeated(ped, t)
    local q = seated
    -- D-pad atas/bawah/kiri di game = telepon/aksi lain: matikan selama duduk
    N.DISABLE_CONTROL_ACTION(0, 172, true)
    N.DISABLE_CONTROL_ACTION(0, 173, true)
    N.DISABLE_CONTROL_ACTION(0, 174, true)
    N.DISABLE_CONTROL_ACTION(0, 27, true)

    -- baru aktif setelah panah kanan (yang dipakai untuk duduk) dilepas
    if not q.armed then
        if not padPressed(CONFIG.SitControl) and t - q.t0 > 600 then q.armed = true end
        return
    end
    if t < nextTuneAt then return end

    local dz, df = 0.0, 0.0
    if padPressed(172) then dz = 0.03 elseif padPressed(173) then dz = -0.03 end
    if padPressed(175) then df = 0.03 elseif padPressed(174) then df = -0.03 end
    if dz == 0.0 and df == 0.0 then return end

    nextTuneAt = t + 70
    q.tz, q.tf = q.tz + dz, q.tf + df
    local x, y, z = seatPos(q)
    N.SET_ENTITY_COORDS_NO_OFFSET(ped, x, y, z, false, false, false)
    tuned[q.model] = { dz = q.tz, df = q.tf - q.prof.df }
    if print then
        print(string.format("[kursi] %s  dz total=%+.2f (profil %+.2f + stel %+.2f)  df total=%+.2f",
            q.model, q.prof.dz + q.tz, q.prof.dz, q.tz, q.tf))
    end
end

local function holdingSit()
    return truthy(N.IS_CONTROL_PRESSED(0, CONFIG.SitControl))
        or truthy(N.IS_DISABLED_CONTROL_PRESSED(0, CONFIG.SitControl))
end

local function wantsStandUp()
    if truthy(N.IS_CONTROL_JUST_PRESSED(0, CONFIG.StandControl))
        or truthy(N.IS_DISABLED_CONTROL_JUST_PRESSED(0, CONFIG.StandControl)) then
        return true
    end
    local lx = tonumber(N.GET_CONTROL_NORMAL(0, 218)) or 0.0   -- INPUT_SCRIPT_LEFT_AXIS_X
    local ly = tonumber(N.GET_CONTROL_NORMAL(0, 219)) or 0.0   -- INPUT_SCRIPT_LEFT_AXIS_Y
    return math.abs(lx) > CONFIG.StandMoveAxis or math.abs(ly) > CONFIG.StandMoveAxis
end

-- ============================================================
--  LOOP
-- ============================================================
local function blocked(ped)
    if truthy(N.IS_PAUSE_MENU_ACTIVE()) then return true end
    if truthy(N.IS_PED_IN_ANY_VEHICLE(ped, false)) then return true end
    if truthy(N.IS_PED_DEAD_OR_DYING(ped, true)) then return true end
    if truthy(N.IS_PED_RAGDOLL(ped)) or truthy(N.IS_PED_FALLING(ped)) then return true end
    if truthy(N.IS_PLAYER_FREE_AIMING(N.PLAYER_ID())) then return true end
    if truthy(N.IS_PED_IN_COMBAT(ped, 0)) then return true end
    return false
end

local function frame()
    if not CONFIG.Enabled then return end
    local ped = N.PLAYER_PED_ID()
    if not ped or ped == 0 then return end

    local t = now()

    -- tunggu layar tampil & loading selesai (aman saat baru buka game)
    local faded = N.IS_SCREEN_FADED_IN()
    local loading = N.GET_IS_LOADING_SCREEN_ACTIVE()
    if faded == nil then faded = true end
    if not truthy(faded) or truthy(loading) then readySince = nil; return end
    readySince = readySince or t
    if t - readySince < CONFIG.StartDelayMs then return end
    if not truthy(N.IS_PLAYER_CONTROL_ON(N.PLAYER_ID())) and not seated then return end

    -- sedang duduk
    if seated then
        local usingScenario = truthy(N.IS_PED_USING_ANY_SCENARIO(ped))
        local grace = (t - seated.t0) < 1500           -- beri waktu skenario mulai
        if (not usingScenario and not grace) or truthy(N.IS_PED_DEAD_OR_DYING(ped, true))
            or truthy(N.IS_PED_IN_ANY_VEHICLE(ped, false)) or wantsStandUp() and not grace then
            standUp(ped)
        else
            if not seated.frozen and t - seated.t0 > 600 then
                N.FREEZE_ENTITY_POSITION(ped, true)       -- kunci posisi supaya tidak tenggelam/bergeser
                seated.frozen = true
            end
            tuneSeated(ped, t)
            drawPrompt("Tekan ~y~[X]~w~ atau gerakkan stick untuk berdiri")
            if seated and seated.armed then
                drawText("D-pad: atas/bawah = tinggi, kiri/kanan = maju/mundur", 0.5, 0.91, 0.28, 200, 200, 200, 200)
            end
        end
        return
    end

    if blocked(ped) then nearby, holdStart = nil, nil; return end

    -- pindai kursi (dibatasi supaya ringan)
    if t >= nextScanAt then
        nextScanAt = t + CONFIG.ScanIntervalMs
        local px, py, pz = N.GET_ENTITY_COORDS(ped, true)
        nearby = px and findChair(px, py, pz) or nil
        if not nearby then holdStart = nil end
    end
    if not nearby then return end

    -- cegah ped "menyapa/ngomong" saat panah kanan ditahan (sama seperti script lain)
    N.DISABLE_CONTROL_ACTION(0, 52, true)

    if holdingSit() then
        holdStart = holdStart or t
        local p = math.min(1.0, (t - holdStart) / CONFIG.HoldMs)
        drawPrompt("Tahan ~y~[PANAH KANAN]~w~ untuk duduk", p)
        if p >= 1.0 then sitDown(ped, nearby) end
    else
        holdStart = nil
        drawPrompt("Tahan ~y~[PANAH KANAN]~w~ untuk duduk", 0)
    end
end

-- ============================================================
--  HOOK (disambung ke onFrame yang sudah ada, tidak menimpa)
-- ============================================================
local prevOnFrame = onFrame
function onFrame()
    if prevOnFrame then prevOnFrame() end
    local ok, err = pcall(frame)
    if not ok then
        err = tostring(err)
        if err ~= lastError then
            lastError = err
            if print then print("[kursi] error: " .. err) end
        end
    end
end

local prevOnShutdown = onShutdown
function onShutdown()
    if prevOnShutdown then prevOnShutdown() end
    if seated then
        local ped = N.PLAYER_PED_ID()
        if ped and ped ~= 0 then N.FREEZE_ENTITY_POSITION(ped, false); N.CLEAR_PED_TASKS(ped) end
    end
end
