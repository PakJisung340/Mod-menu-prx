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
    - Handle lama dilepas dulu sebelum minta baru (naik kendaraan, habis pause, berkala).
    - Saat toggle OFF, bar bawaan dikembalikan (SETUP_HEALTH_ARMOUR 0).
]]

local HIDE_BAR = {
    -- false = bar HP/Armor bawaan GTA TAMPIL (script ini tidak menyentuh minimap sama sekali).
    -- true  = bar bawaan disembunyikan (hanya bar buatan hud.lua yang terlihat).
    Enabled = false,
    Mode    = 3,      -- 3 = sembunyikan bar HP + Armor (sama seperti kode asli)
    Restore = 0,      -- nilai saat dimatikan: 0 = tampilkan lagi

    -- Bar bawaan bisa muncul lagi saat game membangun ulang minimap (naik kendaraan, habis pause).
    -- JISUNG FIX minimap hitam: "minimap" adalah movie milik engine (bukan milik script). Melepasnya berulang
    -- (SET_SCALEFORM_MOVIE_AS_NO_LONGER_NEEDED) membuat game membuang movie itu -> minimap hitam/blank.
    -- Kode FiveM asli juga TIDAK pernah melepasnya. Jadi sekarang: tidak ada pelepasan, tidak ada refresh berkala.
    -- Handle hanya diminta ulang kalau movie-nya benar-benar tidak termuat (HAS_SCALEFORM_MOVIE_LOADED = false).
    ReleaseHandle = false, -- true = perilaku lama (lepas handle). Biarkan false.
    RefreshMs    = 0,      -- 0 = matikan penggantian handle berkala (lama: 3000)
    ReinitBigmap = false,  -- trik peta besar hanya sekali di awal (hud.lua sudah punya penyegaran sendiri)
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
local reqAt, gotAt = 0, 0
local needBigmap = true
local relPtr  = nil    -- satu blok int* dipakai ulang untuk melepas handle

local function nowMs()
    return tonumber((ncall("GET_GAME_TIMER"))) or 0
end

-- WAJIB dilepas sebelum minta baru; kalau tidak, slot scaleform habis dan bar muncul lagi
local function release()
    if stage == 2 then setBigmap(false) end
    if HIDE_BAR.ReleaseHandle and validHandle(minimap) and _G.native then
        pcall(function()
            relPtr = relPtr or native.alloc(4)
            native.poke(relPtr, "i32", minimap)
            ncall("SET_SCALEFORM_MOVIE_AS_NO_LONGER_NEEDED", relPtr)
        end)
    end
    minimap, stage = nil, 0
end

-- true sekali saat: baru naik kendaraan, radar tampil lagi, atau pause ditutup
local was = { veh = false, radar = true, pause = false }
local function rebuilt()
    local ped = ncall("PLAYER_PED_ID")
    local veh = ped ~= nil and truthy((ncall("IS_PED_IN_ANY_VEHICLE", ped, false)))
    local radar = _G.HudRadarShown ~= false
    local pause = truthy((ncall("IS_PAUSE_MENU_ACTIVE")))
    local hit = (veh and not was.veh) or (radar and not was.radar) or (was.pause and not pause)
    was.veh, was.radar, was.pause = veh, radar, pause
    return hit
end

local function hideBarTick()
    if not HIDE_BAR.Enabled then return end
    local t = nowMs()

    if rebuilt() then
        release()
        needBigmap = HIDE_BAR.ReinitBigmap
    elseif stage == 3 and HIDE_BAR.RefreshMs > 0 and t - gotAt >= HIDE_BAR.RefreshMs then
        release()
    end

    if stage == 0 then
        if t - reqAt < 100 then return end
        reqAt = t
        minimap = ncall("REQUEST_SCALEFORM_MOVIE", "minimap")
        if not validHandle(minimap) then return end
        gotAt = t
        stage = needBigmap and 1 or 3
    end

    local loaded, has = ncall("HAS_SCALEFORM_MOVIE_LOADED", minimap)
    if has and not truthy(loaded) then
        if t - gotAt > 1000 then release() end   -- jangan menunggu selamanya
        return
    end

    if stage == 1 then        -- SetRadarBigmapEnabled(true, false)
        setBigmap(true)
        stage = 2
        return
    elseif stage == 2 then    -- frame berikutnya: SetRadarBigmapEnabled(false, false)
        setBigmap(false)
        needBigmap = false
        stage = 3
    end

    if not sendMode(minimap, HIDE_BAR.Mode) then release() end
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
    setBigmap(false)
    release()
end

if notify and HIDE_BAR.Enabled then notify("~g~Hide Bar aktif (bar HP/Armor bawaan disembunyikan).") end
