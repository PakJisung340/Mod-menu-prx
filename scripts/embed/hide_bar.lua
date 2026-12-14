--[[
  hide_bar.lua -- sembunyikan bar HP/Armor bawaan GTA (di bawah minimap)

  Disesuaikan dari kode FiveM:
      Citizen.CreateThread(function()
          local minimap = RequestScaleformMovie("minimap")
          SetRadarBigmapEnabled(true, false); Wait(0); SetRadarBigmapEnabled(false, false)
          while true do Wait(0)
              BeginScaleformMovieMethod(minimap, "SETUP_HEALTH_ARMOUR")
              ScaleformMovieMethodAddParamInt(3)
              EndScaleformMovieMethod()
          end
      end)

  Perbedaan di sini:
    - Tidak ada Citizen.CreateThread / Wait(0): semuanya dijalankan dari onFrame() (1x per frame).
    - Native dipanggil lewat tabel Native (nama UPPER_SNAKE_CASE) dengan pcall, jadi kalau
      satu native tidak ada, script tidak crash.
    - "Wait(0)" di antara bigmap ON dan OFF diganti 2 frame berurutan (tanpa memblokir game).
    - Handle scaleform dicek ulang tiap frame; kalau basi (habis pause/loading) diminta ulang.
    - Saat toggle OFF, bar bawaan dikembalikan (SETUP_HEALTH_ARMOUR 0).
]]

local HIDE_BAR = {
    Enabled = true,
    Mode    = 3,      -- 3 = sembunyikan bar HP + Armor (sama seperti kode asli)
    Restore = 0,      -- nilai saat dimatikan: 0 = tampilkan lagi

    -- Radar hud.lua hanya tampil di kendaraan. Setelah radar disembunyikan lama lalu tampil lagi
    -- (naik kendaraan ke-2, dst) game membangun ulang minimap & bar HP/Armor bawaan muncul lagi.
    -- Maka tiap radar tampil kembali, inisialisasi ulang (handle baru + trik peta besar).
    ReinitAfterMs = 1000,   -- radar harus tersembunyi minimal segini lama supaya dianggap "dibangun ulang"
    ReinitBigmap  = true,   -- ulangi trik peta besar ON/OFF (beberapa frame). Kalau minimap terasa kedip, ubah ke false
}

local function lookup(name)
    local nat = _G.Native
    local f = nat and nat[name]
    if f == nil then f = _G[name] end
    return f
end

local function ncall(name, ...)
    local f = lookup(name)
    if not f then return nil, false end
    local ok, a = pcall(f, ...)
    if not ok then return nil, false end
    return a, true
end

local function truthy(v) return v == true or (type(v) == "number" and v ~= 0) end
local function validHandle(h) return tonumber(h) ~= nil and tonumber(h) ~= 0 end

local function setBigmap(on)
    -- SetRadarBigmapEnabled (FiveM) = SET_BIGMAP_ACTIVE (nama yang dipakai di Velora)
    local _, ok = ncall("SET_BIGMAP_ACTIVE", on, false)
    if not ok then ncall("SET_RADAR_BIGMAP_ENABLED", on, false) end
end

local function sendMode(handle, mode)
    local began = ncall("BEGIN_SCALEFORM_MOVIE_METHOD", handle, "SETUP_HEALTH_ARMOUR")
    if not truthy(began) then return false end
    ncall("SCALEFORM_MOVIE_METHOD_ADD_PARAM_INT", mode)
    ncall("END_SCALEFORM_MOVIE_METHOD")
    return true
end

local minimap = nil
local stage   = 0      -- 0 = minta handle, 1 = bigmap ON, 2 = bigmap OFF, 3 = jalan terus
local reqAt   = 0
local bigmapDone = false   -- toggle peta besar cukup SEKALI (seperti kode asli); handle basi tidak mengulanginya

local function nowMs()
    local g = ncall("GET_GAME_TIMER")
    return tonumber(g) or 0
end

-- radar sedang tampil? (hud.lua mengisi _G.HudRadarShown; cadangan: IS_RADAR_HIDDEN)
local function radarShownNow()
    local v = _G.HudRadarShown
    if v ~= nil then return v and true or false end
    local hid, ok = ncall("IS_RADAR_HIDDEN")
    if ok and hid ~= nil then return not truthy(hid) end
    return true
end

local hiddenSince = nil
local function watchRadar()
    local t = nowMs()
    if not radarShownNow() then
        hiddenSince = hiddenSince or t
        return
    end
    if hiddenSince and (t - hiddenSince) >= HIDE_BAR.ReinitAfterMs and stage == 3 then
        -- radar tampil lagi setelah lama tersembunyi: minta handle baru + ulangi inisialisasi
        minimap, stage = nil, 0
        bigmapDone = not HIDE_BAR.ReinitBigmap
    end
    hiddenSince = nil
end

local function hideBarTick()
    if not HIDE_BAR.Enabled then return end
    watchRadar()

    if stage == 0 then
        local t = nowMs()
        if t - reqAt < 100 then return end
        reqAt = t
        minimap = ncall("REQUEST_SCALEFORM_MOVIE", "minimap")
        if not validHandle(minimap) then return end
        stage = bigmapDone and 3 or 1
        return
    end

    -- tunggu scaleform siap (jika native cek-nya ada)
    local loaded, has = ncall("HAS_SCALEFORM_MOVIE_LOADED", minimap)
    if has and not truthy(loaded) then return end

    if stage == 1 then        -- SetRadarBigmapEnabled(true, false)
        setBigmap(true)
        stage = 2
        return
    elseif stage == 2 then    -- Wait(0) lewat -> SetRadarBigmapEnabled(false, false)
        setBigmap(false)
        bigmapDone = true
        stage = 3
        return
    end

    -- stage 3: loop utama (tiap frame)
    if not sendMode(minimap, HIDE_BAR.Mode) then
        -- handle basi (pause / loading) -> minta handle baru (tanpa toggle peta besar lagi)
        minimap, stage = nil, 0
    end
end

-- API opsional untuk script lain / menu
function HideBar_Set(on) HIDE_BAR.Enabled = on and true or false end

-- sambung ke hook yang sudah ada supaya script lain tidak tertimpa
local prevOnFrame = onFrame
function onFrame()
    pcall(hideBarTick)   -- duluan: tetap jalan walau script lain error di frame ini
    if prevOnFrame then prevOnFrame() end
end

local prevOnShutdown = onShutdown
function onShutdown()
    if prevOnShutdown then prevOnShutdown() end
    HIDE_BAR.Enabled = false
    if validHandle(minimap) then pcall(sendMode, minimap, HIDE_BAR.Restore) end
end

if notify then notify("~g~Hide Bar aktif (bar HP/Armor bawaan disembunyikan).") end
