--[[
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
    local nat = _G.Native
    local f = nat and nat[name]
    if f == nil then f = _G[name] end
    return f
end

local lastNativeErr
local function ncall(name, ...)
    local f = lookup(name)
    if not f then return nil end
    local packed = { pcall(f, ...) }
    if not packed[1] then lastNativeErr = name .. ": " .. tostring(packed[2]); return nil end
    return unpack(packed, 2)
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
        N.RENDER_SCRIPT_CAMS(true, false, 0, true, false)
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
    N.SET_PLAYER_CONTROL(ncall("PLAYER_ID"), false, 0)
    N.DISPLAY_RADAR(false)
    S.mode = "free"; _G.CinemaActive = true
    applyFilter()
    toast("Mode Sinematik ON", 2000)
end

local function leave()
    if camAlive() then
        N.RENDER_SCRIPT_CAMS(false, false, 0, true, false)
        N.SET_CAM_ACTIVE(S.cam, false)
        N.DESTROY_CAM(S.cam, false)
    end
    S.cam = nil
    N.CLEAR_FOCUS()
    N.SET_PLAYER_CONTROL(ncall("PLAYER_ID"), true, 0)
    N.DISPLAY_HUD(true); N.DISPLAY_RADAR(true)
    N.SET_TIME_SCALE(1.0)
    N.CLEAR_TIMECYCLE_MODIFIER()
    S.mode = "off"; S.slowmo = false; S.fast = false
    _G.CinemaActive = false
end

-- ============================================================
--  KEYFRAME + JALUR
-- ============================================================
local function addKey()
    if #S.keys >= CFG.maxKeys then toast("Maksimal " .. CFG.maxKeys .. " keyframe"); return end
    local rz = S.rz
    local prev = S.keys[#S.keys]
    if prev then                                  -- buka lilitan sudut supaya putaran lewat jalur terpendek
        while rz - prev.rz > 180 do rz = rz - 360 end
        while rz - prev.rz < -180 do rz = rz + 360 end
        S.rz = rz
    end
    S.keys[#S.keys + 1] = { x = S.x, y = S.y, z = S.z, rx = S.rx, ry = S.ry, rz = rz, fov = S.fov,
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
    if x then S.x, S.y, S.z, S.rx, S.ry, S.rz, S.fov = x, y, z, rx, ry, rz, fov end
    return e >= S.playTotal
end

-- ============================================================
--  EKSPOR / IMPOR
-- ============================================================
local function serialize()
    local o = { "# cinema v1", ("OPT ease=%d filter=%d dof=%d"):format(CFG.easeInOut and 1 or 0, S.filterIdx, S.dof and 1 or 0) }
    for _, k in ipairs(S.keys) do
        o[#o + 1] = ("K %.3f %.3f %.3f %.3f %.3f %.3f %.2f %.2f"):format(k.x, k.y, k.z, k.rx, k.ry, k.rz, k.fov, k.dur)
    end
    return table.concat(o, "\n") .. "\n"
end

local function parse(text)
    local keys = {}
    for line in text:gmatch("[^\r\n]+") do
        local nums = {}
        if line:sub(1, 2) == "K " then
            for v in line:sub(3):gmatch("%-?%d+%.?%d*") do nums[#nums + 1] = tonumber(v) end
            if #nums == 8 then
                keys[#keys + 1] = { x = nums[1], y = nums[2], z = nums[3], rx = nums[4], ry = nums[5], rz = nums[6],
                                    fov = nums[7], dur = nums[8] }
            end
        end
        if #keys >= CFG.maxKeys then break end
    end
    return keys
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
    local keys = parse(text)
    if #keys == 0 then toast("File slot " .. S.slot .. " tidak valid"); return end
    S.keys = keys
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
    -- panel status (mode bebas / pratinjau)
    local filt = CFG.filters[S.filterIdx] or "off"
    local line = ("KEY %d | slot %d | FOV %.0f | durasi berikut %.1fs | %s%s%sfilter %s"):format(
        #S.keys, S.slot, S.fov, S.nextDur, S.fast and "CEPAT | " or "", S.slowmo and "SLOMO | " or "",
        S.dof and "DOF | " or "", tostring(filt))
    rect(0.5, 0.965, 1.0, 0.07, 0, 0, 0, 150)
    drawText(line, 0.02, 0.945, 0.38, 255, 255, 255, 255)
    drawText("X +key  Kotak play  Segitiga -key  Lingkaran REC  L1+Kotak simpan  R1+Kotak muat  L1+R1 keluar",
             0.02, 0.968, 0.30, 200, 200, 200, 255)
    if lastNativeErr then drawText("NERR " .. lastNativeErr:sub(1, 70), 0.02, 0.02, 0.3, 255, 200, 0, 255) end
end

local function frame()
    local t = now()
    local dt = clamp((t - S.lastT) / 1000.0, 0.0, 0.1)
    if S.lastT == 0 then dt = 0.0 end
    S.lastT = t

    if S.mode == "off" then
        if held(CFG.L1) and held(CFG.R1) and (just(CFG.L1) or just(CFG.R1)) then enter() end
        return
    end

    if truthy(ncall("IS_PAUSE_MENU_ACTIVE")) then return end

    -- toggle keluar
    if held(CFG.L1) and held(CFG.R1) and (just(CFG.L1) or just(CFG.R1)) then
        leave(); toast("Mode Sinematik OFF", 1500); return
    end

    -- state mesin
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

        -- gerak & lihat
        local sp = CFG.moveSpeed * (S.fast and CFG.fastFactor or 1.0) * (S.fov / 50.0)
        local lx, ly = axis(CFG.MOVE_LR), axis(CFG.MOVE_UD)
        local ax, ay = axis(CFG.LOOK_LR), axis(CFG.LOOK_UD)
        local up = (held(CFG.R2) and 1.0 or 0.0) - (held(CFG.L2) and 1.0 or 0.0)
        S.rz = S.rz - ax * CFG.lookSpeed * dt * (S.fov / 50.0)
        S.rx = clamp(S.rx - ay * CFG.lookSpeed * dt * (S.fov / 50.0), -89.0, 89.0)
        local yaw, pit = math.rad(S.rz), math.rad(S.rx)
        local fx, fy, fz = -math.sin(yaw) * math.cos(pit), math.cos(yaw) * math.cos(pit), math.sin(pit)
        local rxv, ryv = math.cos(yaw), math.sin(yaw)
        S.x = S.x + (fx * -ly + rxv * lx) * sp * dt
        S.y = S.y + (fy * -ly + ryv * lx) * sp * dt
        S.z = S.z + (fz * -ly) * sp * dt + up * sp * dt

        -- tombol
        if l1 and just(CFG.SQUARE) then saveSlot()
        elseif r1 and just(CFG.SQUARE) then loadSlot()
        elseif l1 and just(CFG.CIRCLE) then S.keys = {}; toast("Semua keyframe dihapus")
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
--  SAMBUNG KE onFrame / onShutdown
-- ============================================================
local lastError
local prevOnFrame = onFrame
function onFrame()
    if prevOnFrame then prevOnFrame() end
    local ok, err = pcall(frame)
    if not ok then
        err = tostring(err)
        if err ~= lastError then lastError = err; log("[cinema] error: " .. err) end
        if S.mode ~= "off" then pcall(leave) end       -- jangan biarkan pemain terkunci/kamera tertinggal
    end
end

local prevOnShutdown = onShutdown
function onShutdown()
    if prevOnShutdown then prevOnShutdown() end
    if S.mode ~= "off" then pcall(leave) end
end

toast("Cinema siap. Tahan L1 + R1 untuk membuka Mode Sinematik", 1)
