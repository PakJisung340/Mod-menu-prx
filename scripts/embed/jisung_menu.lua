--[[
  JISUNG MENU  --  mod menu story mode untuk GTA V PS4 (plugin scripthook, Coded by Said Awali)

  BUKA MENU  : TAHAN L1, lalu tekan X
  FITUR      : Pemain (termasuk Ganti Baju), Ganti Karakter, Emote, Senjata, Kendaraan, Teleport, Dunia (termasuk Keramaian Traffic)
  NAVIGASI   : D-pad Atas/Bawah = pilih | D-pad Kiri/Kanan = ubah nilai | X = pilih/aktifkan | Bulat = kembali/tutup

  Daftar script di scripts.txt: taruh jisung_script.lua DULU, baru jisung_menu.lua
  (menu ini menyambung ke onFrame() yang sudah ada, jadi hub Jisung tetap jalan).

  Hanya story mode. Semua native dipanggil lewat tabel Native bawaan plugin.
--]]

local N = _G.Native
local PRINT = (Velora and Velora.Print) or function() end

-- Pengaturan (ubah di sini)
local CFG = {
    holdOpen  = { 205 },            -- L1  (INPUT_FRONTEND_LB)
    pressOpen = { 201 },            -- X / Cross (INPUT_FRONTEND_ACCEPT)
    up = { 188, 172 }, down = { 187, 173 }, left = { 189, 174 }, right = { 190, 175 },
    accept = { 201 }, back = { 202, 200 },
    -- kontrol yang dimatikan selama menu terbuka
    blockWhileOpen = { 22, 24, 25, 37, 44, 51, 52, 76, 140, 141, 142, 172, 173, 174, 175, 187, 188, 189, 190,
                       200, 201, 202, 203, 204, 205, 206,
                       19, 20, 27, 160, 161, 162, 163, 143, 257, 261, 262, 263, 264 },  -- roda karakter, zoom minimap (20), HP, pindah karakter, pukulan
    -- kontrol yang dimatikan selama L1 ditahan (supaya roda senjata/masuk mobil tidak ikut)
    -- (37 / roda senjata TIDAK diblok lagi di sini, supaya L1 saja tetap membuka roda senjata;
    --  37 hanya diblok saat menu terbuka atau di frame L1+X dipencet)
    blockWhileHold = { 204, 23, 19, 20, 27 },
    x = 0.155, width = 0.24, rows = 10, rowH = 0.038,
    accent = { 40, 90, 170 },       -- biru, sama dengan baris terpilih Jisung Script
}

local function call(name, ...)
    local f = N and N[name]
    if f then return f(...) end
    return nil
end
local function now() return call("GET_GAME_TIMER") or 0 end

---------------------------------------------------------------------
-- INPUT
---------------------------------------------------------------------
local function held(list)
    for _, c in ipairs(list) do
        if call("IS_CONTROL_PRESSED", 0, c) or call("IS_DISABLED_CONTROL_PRESSED", 0, c) then return true end
    end
    return false
end
local function just(list)
    for _, c in ipairs(list) do
        if call("IS_CONTROL_JUST_PRESSED", 0, c) or call("IS_DISABLED_CONTROL_JUST_PRESSED", 0, c) then return true end
    end
    return false
end
local rep = {}   -- auto-repeat untuk tombol arah
local function pressedRepeat(key, list)
    local t = now()
    if just(list) then rep[key] = t + 350; return true end
    if held(list) then
        if rep[key] and t >= rep[key] then rep[key] = t + 90; return true end
    else
        rep[key] = nil
    end
    return false
end
local function disable(list)
    for _, c in ipairs(list) do call("DISABLE_CONTROL_ACTION", 0, c, true) end
end

---------------------------------------------------------------------
-- GAMBAR
---------------------------------------------------------------------
local function rect(x, y, w, h, c, a)
    call("DRAW_RECT", x, y, w, h, c[1], c[2], c[3], a or 200)
end
local function text(msg, x, y, scale, c, a, font, mode)
    if JISUNG_ICONS and JISUNG_ICONS.line(tostring(msg), x, y, scale, c[1], c[2], c[3], a or 255, font or 4, mode) then return end
    call("SET_TEXT_FONT", font or 4)
    call("SET_TEXT_SCALE", scale, scale)
    call("SET_TEXT_COLOUR", c[1], c[2], c[3], a or 255)
    call("SET_TEXT_OUTLINE")
    if mode == "right" then
        call("SET_TEXT_RIGHT_JUSTIFY", true)
        call("SET_TEXT_WRAP", 0.0, x)
    elseif mode == "center" then
        call("SET_TEXT_CENTRE", true)
    else
        call("SET_TEXT_CENTRE", false)
    end
    call("BEGIN_TEXT_COMMAND_DISPLAY_TEXT", "STRING")
    call("ADD_TEXT_COMPONENT_SUBSTRING_PLAYER_NAME", tostring(msg))
    call("END_TEXT_COMMAND_DISPLAY_TEXT", x, y)
end

local WHITE, GREY, DARK = { 255, 255, 255 }, { 170, 170, 170 }, { 14, 18, 30 }
local GREEN, RED = { 90, 230, 130 }, { 240, 90, 90 }

local toasts = {}
local function toast(msg)
    toasts[#toasts + 1] = { msg = msg, untilT = now() + 3000 }
    if #toasts > 3 then table.remove(toasts, 1) end
    PRINT("[JisungMenu] " .. msg)
end

---------------------------------------------------------------------
-- STATE FITUR
---------------------------------------------------------------------
local F = {}                      -- flag toggle
local ptr                         -- blok memori kecil untuk native yang menulis ke pointer
local function getPtr()
    if not ptr and native and native.alloc then ptr = native.alloc(16) end
    return ptr
end

local function player() return call("PLAYER_ID") or 0 end
local function ped() return call("PLAYER_PED_ID") or 0 end
local function curVeh()
    local p = ped()
    if call("IS_PED_IN_ANY_VEHICLE", p, false) then
        local v = call("GET_VEHICLE_PED_IS_IN", p, false)
        if v and v ~= 0 then return v end
    end
    return nil
end

local function giveWeapon(name, ammo)
    call("GIVE_WEAPON_TO_PED", ped(), call("GET_HASH_KEY", name), ammo or 999, false, false)
end

local ALL_WEAPONS = {
    "WEAPON_KNIFE", "WEAPON_BAT", "WEAPON_PISTOL", "WEAPON_COMBATPISTOL", "WEAPON_APPISTOL", "WEAPON_PISTOL50",
    "WEAPON_MICROSMG", "WEAPON_SMG", "WEAPON_ASSAULTRIFLE", "WEAPON_CARBINERIFLE", "WEAPON_ADVANCEDRIFLE",
    "WEAPON_PUMPSHOTGUN", "WEAPON_SNIPERRIFLE", "WEAPON_HEAVYSNIPER", "WEAPON_RPG", "WEAPON_GRENADELAUNCHER",
    "WEAPON_MINIGUN", "WEAPON_GRENADE", "WEAPON_STICKYBOMB", "WEAPON_PARACHUTE",
}

local function moneyStat()
    local m = call("GET_ENTITY_MODEL", ped())
    local who = "SP0"
    if m == call("GET_HASH_KEY", "player_one") then who = "SP1"
    elseif m == call("GET_HASH_KEY", "player_two") then who = "SP2" end
    return who .. "_TOTAL_CASH"
end

-- Spawn kendaraan (model dimuat bertahap lewat onFrame)
local spawnReq
local function requestSpawn(model, label)
    spawnReq = { name = model, label = label, hash = call("GET_HASH_KEY", model), t0 = now() }
    toast("Memuat " .. label .. "...")
end
-- Kendaraan hasil spawn terakhir: dihapus otomatis saat spawn kendaraan baru
-- (supaya tidak menumpuk dan menghabiskan memori PS4)
local lastSpawn
local function removeLastSpawn(keep)
    local v = lastSpawn
    lastSpawn = nil
    if not v or v == keep then return end
    if not call("DOES_ENTITY_EXIST", v) then return end
    local pt = getPtr()
    if not pt then return end
    call("SET_ENTITY_AS_MISSION_ENTITY", v, true, true)   -- supaya boleh dihapus script
    native.poke(pt, "i32", v)
    call("DELETE_VEHICLE", pt)
end
local function stepSpawn()
    local r = spawnReq
    if not r then return end
    call("REQUEST_MODEL", r.hash)
    if call("HAS_MODEL_LOADED", r.hash) then
        local p = ped()
        local x, y, z = call("GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", p, 0.0, 5.0, 0.5)
        local h = call("GET_ENTITY_HEADING", p) or 0.0
        local v = call("CREATE_VEHICLE", r.hash, x, y, z, h, false, false, false)
        if v and v ~= 0 then
            call("SET_PED_INTO_VEHICLE", p, v, -1)
            removeLastSpawn(v)       -- hapus kendaraan spawn sebelumnya (pemain sudah pindah ke yang baru)
            lastSpawn = v
            toast(r.label .. " dibuat")
        else
            toast("Gagal membuat " .. r.label)
        end
        call("SET_MODEL_AS_NO_LONGER_NEEDED", r.hash)
        spawnReq = nil
    elseif now() - r.t0 > 6000 then
        toast("Model " .. r.label .. " gagal dimuat")
        spawnReq = nil
    end
end

-- Teleport: tahan entitas di udara sampai tanah ditemukan, lalu taruh PAS di tanah
local PED_OFFSET = 1.0     -- titik tengah ped ~1.0 m di atas telapak kaki. Kalau masih melayang
                           -- kecilkan (0.9), kalau kaki menancap besarkan (1.1)
local TP_TIMEOUT = 12000   -- ms. PS4 butuh waktu streaming peta, 5 detik sering kurang
local PRELOAD_MS = 4500      -- JISUNG PATCH: maks waktu memuat peta tujuan SEBELUM pindah (pemain masih di tempat asal)
-- JISUNG PATCH v2: teleport waypoint cara "turun bertahap" (teknik standar mod menu GTA V).
-- Pemain dipindah ke atas titik tujuan, lalu diturunkan tiap frame (DESCEND_STEP m) sambil
-- REQUEST_COLLISION_AT_COORD, sampai GET_GROUND_Z_FOR_3D_COORD membaca tanah. Karena pemainnya sendiri
-- yang ada di dekat tujuan, peta ikut dimuat game di sekitar pemain (lebih andal daripada preload sphere).
-- Kalau mau kembali ke cara preload lama, ubah TP_USE_PRELOAD jadi true.
local TP_USE_PRELOAD = false
local DESCEND_START = 1000.0
local DESCEND_STEP  = 25.0
local DESCEND_MIN   = -50.0
local tp

-- JISUNG PATCH: cara lama (cadangan) = tahan pemain di z=1000 sampai tanah ketemu. Area muat peta
-- dinaikkan (z=450, r=450 = tanah 0..900 m) karena yang lama (z=60, r=250) tidak menjangkau tanah
-- di atas ~310 m (Gunung Chiliad dsb.) sehingga peta tidak pernah termuat dan pemain menggantung.
local function startHover(t)
    t.phase, t.t0, t.probe, t.hits, t.lastGz = nil, now(), 1000.0, 0, nil
    call("NEW_LOAD_SCENE_STOP")
    call("NEW_LOAD_SCENE_START_SPHERE", t.x, t.y, 450.0, 450.0, 0)
    call("SET_ENTITY_COORDS_NO_OFFSET", t.e, t.x, t.y, t.z, false, false, false)
end

local function startTeleport(x, y, z, label, search)
    local p = ped()
    local v = curVeh()
    local e = v or p
    local ox, oy, oz = call("GET_ENTITY_COORDS", e, true)
    tp = { x = x, y = y, z = z, e = e, isVeh = v ~= nil, t0 = now(), label = label,
           probe = 1000.0, search = search, hits = 0, ox = ox, oy = oy, oz = oz }
    call("FREEZE_ENTITY_POSITION", e, true)
    if search then
        -- JISUNG PATCH: muat peta tujuan DULU saat pemain masih di tempat asal. Begitu tanah terbaca,
        -- pemain langsung pindah ke tanah (tidak mampir melayang di ketinggian 1000 m).
        -- Kalau gagal / terlalu lama, jatuh ke cara lama (startHover).
        if TP_USE_PRELOAD then
            call("NEW_LOAD_SCENE_STOP")
            local ok = call("NEW_LOAD_SCENE_START_SPHERE", x, y, 60.0, 250.0, 0)
            if ok == false then startHover(tp) else tp.phase = "preload" end
        else
            tp.phase, tp.dz, tp.lastGz, tp.hits = "descend", DESCEND_START, nil, 0
            call("SET_ENTITY_COORDS_NO_OFFSET", e, x, y, DESCEND_START, false, false, false)
        end
    else
        call("SET_ENTITY_COORDS_NO_OFFSET", e, x, y, z, false, false, false)
    end
end

local function snapToGround(t, gz)
    if t.isVeh then
        call("SET_ENTITY_COORDS_NO_OFFSET", t.e, t.x, t.y, gz + 1.0, false, false, false)
        call("SET_VEHICLE_ON_GROUND_PROPERLY", t.e, 5.0)
    else
        call("SET_ENTITY_COORDS_NO_OFFSET", t.e, t.x, t.y, gz + PED_OFFSET, false, false, false)
    end
end

-- Setelah teleport: pantau pemain beberapa detik. Kalau melayang (tidak turun padahal di udara),
-- cari tanah tepat di bawahnya lalu taruh di tanah.
local landing
local function startLanding(e)
    landing = { e = e, t0 = now(), tSample = 0, lastH = nil, fixes = 0 }
end

local function groundBelow(e)
    local pt = getPtr()
    local cx, cy, cz = call("GET_ENTITY_COORDS", e, true)
    if pt and cz and call("GET_GROUND_Z_FOR_3D_COORD", cx, cy, cz + 3.0, pt, false, false) then
        return native.peek(pt, "f32"), cx, cy, cz
    end
    return nil, cx, cy, cz
end

local function stepLanding()
    local l = landing
    if not l then return end
    local t = now()
    if t - l.t0 > 4000 or l.fixes >= 3 then landing = nil; return end
    if t - l.tSample < 250 then return end
    l.tSample = t

    local h = call("GET_ENTITY_HEIGHT_ABOVE_GROUND", l.e)
    if not h then return end
    local dropped = l.lastH and (l.lastH - h) > 0.05          -- sedang jatuh normal = tinggi terus berkurang
    l.lastH = h
    if h > PED_OFFSET + 0.4 and not dropped and l.t0 + 400 < t then
        -- melayang: tarik turun
        local gz, cx, cy, cz = groundBelow(l.e)
        call("SET_ENTITY_HAS_GRAVITY", l.e, true)
        call("CLEAR_PED_TASKS_IMMEDIATELY", l.e)
        if gz then
            call("SET_ENTITY_COORDS_NO_OFFSET", l.e, cx, cy, gz + PED_OFFSET, false, false, false)
        elseif cz then
            call("SET_ENTITY_COORDS_NO_OFFSET", l.e, cx, cy, cz - (h - PED_OFFSET), false, false, false)
        end
        l.fixes = l.fixes + 1
        l.lastH = nil
    end
end

local function endTeleport(msg)
    local t = tp
    if not t then return end
    call("FREEZE_ENTITY_POSITION", t.e, false)
    call("SET_ENTITY_HAS_GRAVITY", t.e, true)
    if not t.isVeh then startLanding(t.e) end
    if t.search then call("NEW_LOAD_SCENE_STOP") end
    toast(msg)
    tp = nil
end

local function stepTeleport()
    local t = tp
    if not t then return end
    local elapsed = now() - t.t0
    call("REQUEST_COLLISION_AT_COORD", t.x, t.y, t.gz or t.probe)

    -- tujuan dengan tinggi pasti (daftar tempat): tunggu collision dimuat, baru lepas
    if not t.search then
        local loaded = call("HAS_COLLISION_LOADED_AROUND_ENTITY", t.e)
        if (loaded and elapsed > 300) or elapsed > 2500 then
            call("SET_ENTITY_COORDS_NO_OFFSET", t.e, t.x, t.y, t.z, false, false, false)
            endTeleport("Teleport: " .. t.label)
        end
        return
    end

    -- JISUNG PATCH v2 fase "descend": turun bertahap dari DESCEND_START sampai tanah terbaca konsisten
    if t.phase == "descend" then
        if elapsed > TP_TIMEOUT then
            -- jangan tinggalkan pemain melayang: kembalikan ke posisi awal
            if t.ox then call("SET_ENTITY_COORDS_NO_OFFSET", t.e, t.ox, t.oy, t.oz, false, false, false) end
            endTeleport("Teleport " .. t.label .. ": tanah tidak ditemukan, dikembalikan")
            return
        end
        local pt = getPtr()
        local z = t.dz
        call("SET_ENTITY_COORDS_NO_OFFSET", t.e, t.x, t.y, z, false, false, false)
        call("REQUEST_COLLISION_AT_COORD", t.x, t.y, z)
        local found
        if pt and call("GET_GROUND_Z_FOR_3D_COORD", t.x, t.y, z, pt, false, false) then
            found = native.peek(pt, "f32")
        end
        if found and found > -90.0 then
            if t.lastGz and math.abs(found - t.lastGz) < 0.5 then t.hits = t.hits + 1 else t.hits = 1 end
            t.lastGz = found
            if t.hits >= 2 then
                t.gz, t.phase, t.tSettle = found, "settle", now()
                snapToGround(t, found)
            end
            return        -- tahan di ketinggian ini satu frame lagi untuk konfirmasi
        end
        t.hits, t.lastGz = 0, nil
        t.dz = z - DESCEND_STEP
        if t.dz < DESCEND_MIN then t.dz = DESCEND_START end   -- ulang dari atas (peta mungkin sudah termuat)
        return
    end

    -- JISUNG PATCH fase 0 = "preload": pemain masih di tempat asal (dibekukan) sambil peta tujuan dimuat.
    -- Begitu tanah tujuan terbaca konsisten, langsung pindah ke tanah (masuk fase settle di bawah).
    if t.phase == "preload" then
        local pt = getPtr()
        local sceneLoaded = call("IS_NEW_LOAD_SCENE_LOADED")
        if sceneLoaded and not t.sceneAt then t.sceneAt = now() end
        local found
        if pt and call("GET_GROUND_Z_FOR_3D_COORD", t.x, t.y, 1000.0, pt, false, false) then
            found = native.peek(pt, "f32")
        end
        if found then
            if t.lastGz and math.abs(found - t.lastGz) < 0.5 then t.hits = t.hits + 1 else t.hits = 1 end
            t.lastGz = found
            if t.hits >= 3 and (sceneLoaded or elapsed > PRELOAD_MS / 2) then
                t.gz, t.phase, t.tSettle = found, "settle", now()
                snapToGround(t, found)
                return
            end
        else
            t.hits, t.lastGz = 0, nil
        end
        if elapsed > PRELOAD_MS or (t.sceneAt and now() - t.sceneAt > 800) then
            startHover(t)          -- cara langsung gagal: pakai cara lama
        end
        return
    end

    -- waypoint: fase 1 = cari tinggi tanah, fase 2 = tahan di tanah sampai collision siap,
    -- fase 3 = "fit": ukur tinggi sebenarnya dari tanah lalu koreksi sampai kaki menyentuh tanah
    if t.phase == "settle" then
        -- cari ulang tanah tepat di bawah posisi sekarang: hasil awal bisa berasal dari data kasar
        -- (heightmap) sebelum collision siap, bisa beda beberapa meter dari tanah sebenarnya
        local pt = getPtr()
        local cx, cy, cz = call("GET_ENTITY_COORDS", t.e, true)
        if pt and cz and call("GET_GROUND_Z_FOR_3D_COORD", t.x, t.y, cz + 3.0, pt, false, false) then
            t.gz = native.peek(pt, "f32")
        end
        snapToGround(t, t.gz)
        local loaded = call("HAS_COLLISION_LOADED_AROUND_ENTITY", t.e)
        if (loaded and now() - t.tSettle > 250) or now() - t.tSettle > 2500 then
            t.phase, t.fitN = "fit", 0
        end
        return
    end
    if t.phase == "fit" then
        if not t.isVeh then
            local h = call("GET_ENTITY_HEIGHT_ABOVE_GROUND", t.e)
            local cx, cy, cz = call("GET_ENTITY_COORDS", t.e, true)
            if cz and (not h or h <= 0.0) and t.fitN < 40 then
                -- tinggi dari tanah tidak terbaca (collision belum siap): cari ulang tanah lalu pasang
                local gz2 = groundBelow(t.e)
                if gz2 then t.gz = gz2; snapToGround(t, gz2) end
                t.fitN = t.fitN + 1
                return
            end
            if h and cz and h > 0.0 and math.abs(h - PED_OFFSET) > 0.08 and t.fitN < 40 then
                call("SET_ENTITY_COORDS_NO_OFFSET", t.e, t.x, t.y, cz - (h - PED_OFFSET), false, false, false)
                t.fitN = t.fitN + 1
                return
            end
            call("CLEAR_PED_TASKS_IMMEDIATELY", t.e)     -- batalkan pose jatuh/melayang
        end
        endTeleport("Teleport: " .. t.label)
        return
    end

    local pt = getPtr()
    if pt then
        local found
        for _ = 1, 6 do
            if call("GET_GROUND_Z_FOR_3D_COORD", t.x, t.y, t.probe, pt, false, false) then
                found = native.peek(pt, "f32")
                break
            end
            t.probe = t.probe - 150.0
            if t.probe < -100.0 then t.probe = 1000.0 end
        end
        if found then
            -- hasil harus konsisten beberapa frame (hindari nilai palsu saat peta belum siap)
            if t.lastGz and math.abs(found - t.lastGz) < 0.5 then t.hits = t.hits + 1 else t.hits = 1 end
            t.lastGz = found
            if t.hits >= 3 then
                t.gz, t.phase, t.tSettle = found, "settle", now()
                snapToGround(t, found)
                return
            end
        else
            t.hits, t.lastGz = 0, nil
        end
    end

    if elapsed > TP_TIMEOUT then
        -- jangan tinggalkan pemain melayang di z=1000: kembalikan ke posisi awal
        if t.ox then call("SET_ENTITY_COORDS_NO_OFFSET", t.e, t.ox, t.oy, t.oz, false, false, false) end
        endTeleport("Teleport " .. t.label .. ": tanah tidak ditemukan, dikembalikan")
    end
end

local function teleportWaypoint()
    if not call("IS_WAYPOINT_ACTIVE") then toast("Pasang waypoint di peta dulu"); return end
    local blip = call("GET_FIRST_BLIP_INFO_ID", 8)
    local x, y = call("GET_BLIP_INFO_ID_COORD", blip)
    if not x then toast("Waypoint tidak terbaca"); return end
    if tp then endTeleport("Teleport sebelumnya dibatalkan") end
    startTeleport(x, y, 1000.0, "Waypoint", true)
end

---------------------------------------------------------------------
-- DEFINISI MENU
---------------------------------------------------------------------
local function toggle(label, key, onChange)
    return { type = "toggle", label = label, key = key, onChange = onChange }
end
local function action(label, fn) return { type = "action", label = label, run = fn } end
local function list(label, opts, run, start) return { type = "list", label = label, opts = opts, i = start or 1, run = run } end

local function placeAction(label, x, y, z)
    return action(label, function() startTeleport(x, y, z, label) end)
end
local function vehAction(label, model) return action(label, function() requestSpawn(model, label) end) end

local function withVeh(fn)
    local v = curVeh()
    if not v then toast("Naik kendaraan dulu"); return end
    fn(v)
end

local MENU_PLAYER = { title = "PEMAIN", items = {
    toggle("God Mode", "god", function(v) if not v then call("SET_PLAYER_INVINCIBLE", player(), false) end end),
    toggle("Tidak Pernah Wanted", "nowanted"),
    toggle("Stamina Tak Terbatas", "stamina"),
    toggle("Lompat Super", "superjump"),
    toggle("Lari Cepat", "fastrun", function(v) if not v then call("SET_RUN_SPRINT_MULTIPLIER_FOR_PLAYER", player(), 1.0) end end),
    toggle("Tak Terlihat", "invisible", function(v) if not v then call("SET_ENTITY_VISIBLE", ped(), true, false) end end),
    toggle("Polisi & NPC Mengabaikan", "ignore", function(v)
        call("SET_POLICE_IGNORE_PLAYER", player(), v); call("SET_EVERYONE_IGNORE_PLAYER", player(), v) end),
    toggle("Anti Ragdoll", "noragdoll", function(v) call("SET_PED_CAN_RAGDOLL", ped(), not v) end),
    action("Isi Darah & Armor", function()
        local p = ped()
        call("SET_ENTITY_HEALTH", p, call("GET_ENTITY_MAX_HEALTH", p) or 200, 0)
        call("ADD_ARMOUR_TO_PED", p, 100)
        toast("Darah & armor terisi")
    end),
    action("Bersihkan Darah", function() call("CLEAR_PED_BLOOD_DAMAGE", ped()); toast("Bersih") end),
    list("Level Wanted", { 0, 1, 2, 3, 4, 5 }, function(v)
        call("SET_PLAYER_WANTED_LEVEL", player(), v, false); call("SET_PLAYER_WANTED_LEVEL_NOW", player(), false)
        toast("Wanted " .. v) end),
    action("Uang $100.000.000", function()
        call("STAT_SET_INT", call("GET_HASH_KEY", moneyStat()), 100000000, true)
        toast("Uang diatur ke $100.000.000")
    end),
} }

local MENU_WEAPON = { title = "SENJATA", items = {
    action("Semua Senjata", function()
        for _, w in ipairs(ALL_WEAPONS) do giveWeapon(w, 999) end
        toast("Semua senjata diberikan")
    end),
    list("Beri Senjata", { "WEAPON_PISTOL", "WEAPON_COMBATPISTOL", "WEAPON_MICROSMG", "WEAPON_SMG",
        "WEAPON_ASSAULTRIFLE", "WEAPON_CARBINERIFLE", "WEAPON_PUMPSHOTGUN", "WEAPON_SNIPERRIFLE",
        "WEAPON_HEAVYSNIPER", "WEAPON_RPG", "WEAPON_GRENADELAUNCHER", "WEAPON_MINIGUN", "WEAPON_STICKYBOMB" },
        function(w) giveWeapon(w, 999); toast("Diberikan: " .. w:gsub("WEAPON_", "")) end),
    action("Hapus Semua Senjata", function() call("REMOVE_ALL_PED_WEAPONS", ped(), true); toast("Senjata dihapus") end),
    toggle("Peluru Tak Terbatas", "infammo", function(v) call("SET_PED_INFINITE_AMMO_CLIP", ped(), v) end),
    toggle("Peluru Api", "fireammo"),
    toggle("Peluru Ledak", "explammo"),
    toggle("Pukulan Ledak", "explmelee"),
} }

-- katalog kendaraan per kategori: { "Nama", "model" }
local VEH_CATS = {
    { "Super", { {"Adder","adder"}, {"Zentorno","zentorno"}, {"T20","t20"}, {"Infernus","infernus"}, {"Turismo R","turismor"},
        {"Osiris","osiris"}, {"Entity XF","entityxf"}, {"Vacca","vacca"}, {"Cheetah","cheetah"}, {"Bullet","bullet"},
        {"Voltic","voltic"}, {"Banshee","banshee"}, {"Sultan RS","sultanrs"}, {"Comet","comet2"} } },
    { "Sport", { {"Carbonizzare","carbonizzare"}, {"Feltzer","feltzer2"}, {"Elegy RH8","elegy2"}, {"Jester","jester"},
        {"Massacro","massacro"}, {"Nine-F","ninef"}, {"Surano","surano"}, {"Buffalo S","buffalo2"}, {"Fusilade","fusilade"},
        {"Kuruma","kuruma"}, {"Rapid GT","rapidgt"}, {"Lynx","lynx"} } },
    { "Muscle", { {"Dominator","dominator"}, {"Gauntlet","gauntlet"}, {"Sabre Turbo","sabregt"}, {"Vigero","vigero"},
        {"Blade","blade"}, {"Dukes","dukes"}, {"Phoenix","phoenix"}, {"Ruiner","ruiner"}, {"Stallion","stalion"},
        {"Tampa","tampa"}, {"Hotknife","hotknife"} } },
    { "Sedan & Klasik", { {"Sultan","sultan"}, {"Schafter","schafter2"}, {"Tailgater","tailgater"}, {"Washington","washington"},
        {"Stretch","stretch"}, {"Stinger","stinger"}, {"Monroe","monroe"}, {"Roosevelt (B-Type)","btype"},
        {"Coquette Classic","coquette2"}, {"Z-Type","ztype"}, {"Manana","manana"}, {"Peyote","peyote"}, {"Intruder","intruder"},
        {"Asea","asea"}, {"Fugitive","fugitive"} } },
    { "SUV & Offroad", { {"Baller","baller"}, {"Granger","granger"}, {"Cavalcade","cavalcade"}, {"Landstalker","landstalker"},
        {"BeeJay XL","bjxl"}, {"Rebel","rebel"}, {"Bodhi","bodhi2"}, {"Sandking","sandking"}, {"Dubsta","dubsta"},
        {"Mesa","mesa"}, {"Bifta","bifta"}, {"Dune Buggy","dune"}, {"Monster","monster"}, {"Patriot","patriot"} } },
    { "Motor", { {"Bati 801","bati"}, {"Akuma","akuma"}, {"Sanchez","sanchez"}, {"Double-T","double"}, {"Hexer","hexer"},
        {"Bagger","bagger"}, {"Daemon","daemon"}, {"Ruffian","ruffian"}, {"PCJ 600","pcj"}, {"Nemesis","nemesis"},
        {"Hakuchou","hakuchou"}, {"Vader","vader"}, {"Faggio (skuter)","faggio2"} } },
    { "Sepeda", { {"BMX","bmx"}, {"Cruiser","cruiser"}, {"Fixter","fixter"}, {"Scorcher","scorcher"},
        {"Tri-Cycles Race","tribike"}, {"Endurex Race","tribike2"}, {"Whippet Race","tribike3"} } },
    { "Helikopter", { {"Buzzard","buzzard2"}, {"Maverick","maverick"}, {"Frogger","frogger"}, {"Super Volito","supervolito"},
        {"Swift","swift"}, {"Annihilator","annihilator"}, {"Savage","savage"}, {"Valkyrie","valkyrie"},
        {"Cargobob","cargobob"}, {"Skylift","skylift"} } },
    { "Pesawat", { {"Luxor","luxor"}, {"Shamal","shamal"}, {"Dodo","dodo"}, {"Cuban 800","cuban800"}, {"Duster","duster"},
        {"Stunt Plane","stunt"}, {"Mallard","mallard"}, {"Besra","besra"}, {"Titan","titan"}, {"Jet","jet"},
        {"Lazer","lazer"}, {"Hydra","hydra"} } },
    { "Perahu", { {"Jetmax","jetmax"}, {"Speeder","speeder"}, {"Marquis","marquis"}, {"Dinghy","dinghy"},
        {"Sea Shark","seashark"}, {"Squalo","squalo"}, {"Suntrap","suntrap"}, {"Tropic","tropic"}, {"Toro","toro"},
        {"Submersible","submersible"} } },
    { "Polisi & Darurat", { {"Polisi","police"}, {"Polisi 2","police2"}, {"Polisi 3","police3"}, {"Motor Polisi","policeb"},
        {"Sheriff","sheriff"}, {"Sheriff SUV","sheriff2"}, {"FBI","fbi"}, {"FBI SUV","fbi2"}, {"Riot","riot"},
        {"Bus Tahanan","pbus"}, {"Ambulans","ambulance"}, {"Pemadam","firetruk"}, {"Lifeguard","lguard"} } },
    { "Militer", { {"Rhino (tank)","rhino"}, {"Barracks","barracks"}, {"Barracks 2","barracks2"}, {"Crusader","crusader"},
        {"Insurgent","insurgent"}, {"Technical","technical"} } },
    { "Truk & Layanan", { {"Bus Kota","bus"}, {"Coach","coach"}, {"Airport Bus","airbus"}, {"Tour Bus","tourbus"},
        {"Taksi","taxi"}, {"Truk Sampah","trash"}, {"Flatbed","flatbed"}, {"Derek","towtruck"}, {"Hauler","hauler"},
        {"Phantom","phantom"}, {"Packer","packer"}, {"Mixer","mixer"}, {"Rubble","rubble"}, {"Dump","dump"},
        {"Mule","mule"}, {"Benson","benson"}, {"Pounder","pounder"}, {"Forklift","forklift"}, {"Traktor","tractor"} } },
    { "Kendaraan Mod", { {"Fortuner old","gresley"}, {"BMW M4","sultanrs"}, {"Mobil tahu bulat","bodhi2"}, {"Avanza","rocoto"}, {"Dump truck","mule2"}, {"Honda brio","blista"}, {"Honda vario","faggio"}, {"Sinar jaya","airbus"}, {"Pajero","baller"}, {"Scooter","daemon"}, {"Ninja zx","bati"}, {"Bus Malika","bus"}, {"Aerox","faggio2"}, {"Becak","bmx"}, {"Civic fd","asea"}, {"Honda crf","sanchez2"}, {"Fortuner","cavalcade"}, {"Innova reborn","cavalcade2"}, {"Supra fit","pcj"}, {"Mazda Polisi","police3"}, {"DAPC wolf","police"}, {"Ninja rr","carbonrs"}, {"Rx king","enduro"}, {"Truk1","biff"}, {"Truk2","benson"}, {"Nmax","bagger"}, {"Angkot","tourbus"}, {"Bus agra mas","coach"}, {"Taxi","taxi"}, {"Satria fu","bf400"}, {"Granmax","landstalker"}, {"Fortuner GR","castigator"}, {"Triton polisi","police2"}, {"Motor polisi","policeb"}, {"Barracuda","riot"}, {"Truk Polisi","barracks"}, {"Fizr standar","akuma"}, {"Cb kuning","sanchez"}, {"Ambulan","ambulance"}, {"Fixter","fixter"}, {"Honda PCX","vindicator"}, {"Sepeda Ontel","cruiser"} } },
}

local MENU_SPAWN = { title = "SPAWN KENDARAAN", items = {} }
for _, cat in ipairs(VEH_CATS) do
    local m = { title = cat[1]:upper(), items = {} }
    for _, v in ipairs(cat[2]) do m.items[#m.items + 1] = vehAction(v[1], v[2]) end
    MENU_SPAWN.items[#MENU_SPAWN.items + 1] = { type = "sub", label = cat[1], sub = m }
end

---------------------------------------------------------------------
-- MODIFIKASI & EXTRA KENDARAAN (menu dinamis: dibangun ulang tiap dibuka)
---------------------------------------------------------------------
local refreshMenu   -- diisi di bagian NAVIGASI (membangun ulang menu yang sedang terbuka)

local function isTrue(r) return r == true or (type(r) == "number" and r ~= 0) end

local MOD_NAMES = {
    [0] = "Spoiler", "Bumper Depan", "Bumper Belakang", "Rok Samping", "Knalpot", "Rangka / Roll Cage",
    "Gril", "Kap Mesin", "Fender Kiri", "Fender Kanan", "Atap", "Mesin", "Rem", "Transmisi", "Klakson",
    "Suspensi", "Armor",
    [23] = "Roda Depan", [24] = "Roda Belakang", [25] = "Plate Holder", [26] = "Plat Vanity", [27] = "Trim Interior",
    [28] = "Ornamen", [29] = "Dashboard", [30] = "Dial", [31] = "Speaker Pintu", [32] = "Jok", [33] = "Setir",
    [34] = "Shifter", [35] = "Plaque", [36] = "Speaker", [37] = "Bagasi", [38] = "Hidrolik", [39] = "Blok Mesin",
    [40] = "Filter Udara", [41] = "Strut", [42] = "Penutup Arch", [43] = "Antena", [44] = "Part Eksterior",
    [45] = "Tangki", [46] = "Pintu", [47] = "Livery Roda", [48] = "Livery (mod)",
}
local WHEEL_TYPES = { "Sport", "Muscle", "Lowrider", "SUV", "Offroad", "Tuner", "Motor", "High End" }
local TINTS = { "Tanpa Tint", "Hitam Pekat", "Asap Gelap", "Asap Ringan", "Standar", "Limo", "Hijau" }

local function noVehMenu(menu)
    menu.items = { action("Naik kendaraan dulu", function() toast("Naik kendaraan dulu") end) }
end

local function numOptions(n)            -- "Stock", "1", "2", ... "n"
    local o = { "Stock" }
    for i = 1, n do o[#o + 1] = tostring(i) end
    return o
end

local MENU_MODS = { title = "MODIFIKASI", items = {} }
MENU_MODS.build = function()
    local v = curVeh()
    if not v then noVehMenu(MENU_MODS); return end
    call("SET_VEHICLE_MOD_KIT", v, 0)
    local items = {}

    -- tipe roda (jumlah pilihan roda berubah -> menu dibangun ulang)
    local wt = call("GET_VEHICLE_WHEEL_TYPE", v) or 0
    items[#items + 1] = list("Tipe Roda", WHEEL_TYPES, function(name)
        for i, n in ipairs(WHEEL_TYPES) do
            if n == name then
                withVeh(function(veh)
                    call("SET_VEHICLE_WHEEL_TYPE", veh, i - 1)
                    toast("Tipe roda: " .. name)
                    refreshMenu()
                end)
                break
            end
        end
    end, wt + 1)

    -- slot modifikasi yang tersedia di kendaraan ini
    for t = 0, 48 do
        if t < 17 or t > 22 then          -- 17-22 = toggle (turbo, asap ban, xenon), ditangani di bawah
            local n = call("GET_NUM_VEHICLE_MODS", v, t) or 0
            if n > 0 then
                local cur = call("GET_VEHICLE_MOD", v, t) or -1
                if cur > n - 1 then cur = n - 1 end
                local name = MOD_NAMES[t] or ("Slot " .. t)
                items[#items + 1] = list(name, numOptions(n), function(val)
                    local idx = (val == "Stock") and -1 or ((tonumber(val) or 1) - 1)
                    withVeh(function(veh)
                        call("SET_VEHICLE_MOD", veh, t, idx, false)
                        toast(name .. ": " .. val)
                    end)
                end, cur + 2)
            end
        end
    end

    -- toggle: turbo, asap ban, xenon
    local function modToggle(label, t)
        local key = "vmod" .. t
        F[key] = isTrue(call("IS_TOGGLE_MOD_ON", v, t))
        items[#items + 1] = toggle(label, key, function(on)
            withVeh(function(veh) call("TOGGLE_VEHICLE_MOD", veh, t, on) end)
        end)
    end
    modToggle("Turbo", 18)
    modToggle("Asap Ban Kustom", 20)
    modToggle("Lampu Xenon", 22)

    -- livery bawaan model (bukan slot mod)
    local lc = call("GET_VEHICLE_LIVERY_COUNT", v) or 0
    if lc > 0 then
        local cur = call("GET_VEHICLE_LIVERY", v) or 0
        if cur < 0 then cur = 0 end
        local o = {}
        for i = 1, lc do o[i] = tostring(i) end
        items[#items + 1] = list("Livery", o, function(val)
            withVeh(function(veh)
                call("SET_VEHICLE_LIVERY", veh, (tonumber(val) or 1) - 1)
                toast("Livery: " .. val)
            end)
        end, cur + 1)
    end

    -- kaca film
    local tint = call("GET_VEHICLE_WINDOW_TINT", v) or 0
    if tint < 0 or tint > 6 then tint = 0 end
    items[#items + 1] = list("Kaca Film", TINTS, function(name)
        for i, n in ipairs(TINTS) do
            if n == name then
                withVeh(function(veh) call("SET_VEHICLE_WINDOW_TINT", veh, i - 1); toast("Kaca film: " .. name) end)
                break
            end
        end
    end, tint + 1)

    items[#items + 1] = action("Lepas Semua Modifikasi", function()
        withVeh(function(veh)
            call("SET_VEHICLE_MOD_KIT", veh, 0)
            for t = 0, 48 do
                if t < 17 or t > 22 then
                    if (call("GET_NUM_VEHICLE_MODS", veh, t) or 0) > 0 then call("SET_VEHICLE_MOD", veh, t, -1, false) end
                end
            end
            call("TOGGLE_VEHICLE_MOD", veh, 18, false)
            call("TOGGLE_VEHICLE_MOD", veh, 20, false)
            call("TOGGLE_VEHICLE_MOD", veh, 22, false)
            toast("Semua modifikasi dilepas")
            refreshMenu()
        end)
    end)
    MENU_MODS.items = items
end

local MENU_EXTRA = { title = "EXTRA KENDARAAN", items = {} }
local function setAllExtras(on)
    withVeh(function(veh)
        for id = 1, 14 do
            if isTrue(call("DOES_EXTRA_EXIST", veh, id)) then call("SET_VEHICLE_EXTRA", veh, id, not on) end
        end
        toast(on and "Semua extra dinyalakan" or "Semua extra dimatikan")
        refreshMenu()
    end)
end
MENU_EXTRA.build = function()
    local v = curVeh()
    if not v then noVehMenu(MENU_EXTRA); return end
    local items = {}
    for id = 1, 14 do
        if isTrue(call("DOES_EXTRA_EXIST", v, id)) then
            local key = "vx" .. id
            F[key] = isTrue(call("IS_VEHICLE_EXTRA_TURNED_ON", v, id))
            items[#items + 1] = toggle("Extra " .. id, key, function(on)
                -- SET_VEHICLE_EXTRA: parameter terakhir true = extra DIMATIKAN
                withVeh(function(veh) call("SET_VEHICLE_EXTRA", veh, id, not on) end)
            end)
        end
    end
    if #items == 0 then
        items[1] = action("Kendaraan ini tidak punya extra", function() toast("Tidak ada extra di kendaraan ini") end)
    else
        items[#items + 1] = action("Nyalakan Semua Extra", function() setAllExtras(true) end)
        items[#items + 1] = action("Matikan Semua Extra", function() setAllExtras(false) end)
    end
    MENU_EXTRA.items = items
end

---------------------------------------------------------------------
-- GANTI BAJU (submenu di dalam menu PEMAIN; dibangun ulang tiap dibuka sesuai karakter saat ini)
-- Cara pakai: pilih bagian -> geser Kiri/Kanan pada "Model" / "Warna" -> tekan X untuk memasang.
---------------------------------------------------------------------
local OUTFIT_PARTS = {       -- { label, id komponen ped }
    { "Atasan / Jaket", 11 }, { "Kaus Dalam", 8 }, { "Celana", 4 }, { "Sepatu", 6 },
    { "Badan / Lengan", 3 }, { "Topeng", 1 }, { "Aksesoris / Dasi", 7 }, { "Tas / Parasut", 5 },
    { "Rompi / Armor", 9 }, { "Stiker / Lambang", 10 }, { "Rambut", 2 },
}
local OUTFIT_PROPS = {       -- { label, id prop }
    { "Topi / Helm", 0 }, { "Kacamata", 1 }, { "Anting / Telinga", 2 }, { "Jam Tangan", 6 }, { "Gelang", 7 },
}
local OUTFIT_RANDOM = { 11, 8, 4, 6, 7 }   -- bagian yang diacak oleh "Baju Acak" (badan/rambut/topeng tidak ikut)

local function rangeOpts(n)                -- { "1", "2", ..., "n" }
    local o = {}
    for i = 1, n do o[i] = tostring(i) end
    return o
end

local function emptyPartItems()
    return { action("Tidak ada pilihan untuk karakter ini", function() toast("Tidak ada pilihan") end) }
end

-- bagian pakaian (komponen): Model + Warna/Motif
local function componentMenu(label, comp)
    local m = { title = label:upper(), items = {} }
    m.build = function()
        local p = ped()
        local nd = call("GET_NUMBER_OF_PED_DRAWABLE_VARIATIONS", p, comp) or 0
        if nd <= 0 then m.items = emptyPartItems(); return end
        local cd = call("GET_PED_DRAWABLE_VARIATION", p, comp) or 0
        if cd < 0 or cd >= nd then cd = 0 end
        local nt = call("GET_NUMBER_OF_PED_TEXTURE_VARIATIONS", p, comp, cd) or 1
        if nt < 1 then nt = 1 end
        local ct = call("GET_PED_TEXTURE_VARIATION", p, comp) or 0
        if ct < 0 or ct >= nt then ct = 0 end
        m.items = {
            list("Model", rangeOpts(nd), function(val)
                call("SET_PED_COMPONENT_VARIATION", ped(), comp, (tonumber(val) or 1) - 1, 0, 0)
                toast(label .. ": model " .. val)
                refreshMenu()        -- jumlah pilihan warna ikut berubah
            end, cd + 1),
            list("Warna / Motif", rangeOpts(nt), function(val)
                local d = call("GET_PED_DRAWABLE_VARIATION", ped(), comp) or 0
                call("SET_PED_COMPONENT_VARIATION", ped(), comp, d, (tonumber(val) or 1) - 1, 0)
                toast(label .. ": warna " .. val)
            end, ct + 1),
        }
    end
    return m
end

-- aksesoris (prop): Model + Warna/Motif + Lepas
local function propMenu(label, prop)
    local m = { title = label:upper(), items = {} }
    m.build = function()
        local p = ped()
        local nd = call("GET_NUMBER_OF_PED_PROP_DRAWABLE_VARIATIONS", p, prop) or 0
        if nd <= 0 then m.items = emptyPartItems(); return end
        local cd = call("GET_PED_PROP_INDEX", p, prop) or -1
        local shown = (cd >= 0 and cd < nd) and cd or 0
        local nt = call("GET_NUMBER_OF_PED_PROP_TEXTURE_VARIATIONS", p, prop, shown) or 1
        if nt < 1 then nt = 1 end
        local ct = call("GET_PED_PROP_TEXTURE_INDEX", p, prop) or 0
        if ct < 0 or ct >= nt then ct = 0 end
        m.items = {
            list("Model", rangeOpts(nd), function(val)
                call("SET_PED_PROP_INDEX", ped(), prop, (tonumber(val) or 1) - 1, 0, true)
                toast(label .. ": model " .. val)
                refreshMenu()
            end, shown + 1),
            list("Warna / Motif", rangeOpts(nt), function(val)
                local d = call("GET_PED_PROP_INDEX", ped(), prop) or -1
                if d < 0 then toast("Pasang model dulu (tekan X di Model)"); return end
                call("SET_PED_PROP_INDEX", ped(), prop, d, (tonumber(val) or 1) - 1, true)
                toast(label .. ": warna " .. val)
            end, ct + 1),
            action("Lepas " .. label, function()
                call("CLEAR_PED_PROP", ped(), prop)
                toast(label .. " dilepas")
                refreshMenu()
            end),
        }
    end
    return m
end

local MENU_CLOTHES = { title = "PAKAIAN", items = {} }
for _, part in ipairs(OUTFIT_PARTS) do
    MENU_CLOTHES.items[#MENU_CLOTHES.items + 1] = { type = "sub", label = part[1], sub = componentMenu(part[1], part[2]) }
end
local MENU_PROPS = { title = "AKSESORIS", items = {} }
for _, part in ipairs(OUTFIT_PROPS) do
    MENU_PROPS.items[#MENU_PROPS.items + 1] = { type = "sub", label = part[1], sub = propMenu(part[1], part[2]) }
end

local MENU_OUTFIT = { title = "GANTI BAJU", items = {
    { type = "sub", label = "Pakaian", sub = MENU_CLOTHES },
    { type = "sub", label = "Aksesoris", sub = MENU_PROPS },
    action("Baju Acak", function()
        local p = ped()
        for _, comp in ipairs(OUTFIT_RANDOM) do
            local nd = call("GET_NUMBER_OF_PED_DRAWABLE_VARIATIONS", p, comp) or 0
            if nd > 0 then
                local d = math.random(0, nd - 1)
                local nt = call("GET_NUMBER_OF_PED_TEXTURE_VARIATIONS", p, comp, d) or 1
                if nt < 1 then nt = 1 end
                call("SET_PED_COMPONENT_VARIATION", p, comp, d, math.random(0, nt - 1), 0)
            end
        end
        toast("Baju diacak")
    end),
    action("Lepas Semua Aksesoris", function() call("CLEAR_ALL_PED_PROPS", ped()); toast("Semua aksesoris dilepas") end),
    action("Reset ke Baju Awal", function()
        local p = ped()
        call("SET_PED_DEFAULT_COMPONENT_VARIATION", p)
        call("CLEAR_ALL_PED_PROPS", p)
        toast("Baju dikembalikan ke bawaan")
    end),
} }
-- taruh "Ganti Baju" di dalam menu PEMAIN (setelah "Bersihkan Darah")
table.insert(MENU_PLAYER.items, 11, { type = "sub", label = "Ganti Baju", sub = MENU_OUTFIT })

local MENU_VEHICLE = { title = "KENDARAAN", items = {
    { type = "sub", label = "Spawn Kendaraan", sub = MENU_SPAWN },
    { type = "sub", label = "Modifikasi", sub = MENU_MODS },
    { type = "sub", label = "Extra (Pasang / Matikan)", sub = MENU_EXTRA },
    toggle("God Mode Kendaraan", "vgod"),
    action("Perbaiki", function() withVeh(function(v)
        call("SET_VEHICLE_FIXED", v); call("SET_VEHICLE_DEFORMATION_FIXED", v); call("SET_VEHICLE_DIRT_LEVEL", v, 0.0)
        toast("Kendaraan diperbaiki") end) end),
    action("Boost Kecepatan", function() withVeh(function(v) call("SET_VEHICLE_FORWARD_SPEED", v, 60.0) end) end),
    action("Tegakkan / Balik", function() withVeh(function(v) call("SET_VEHICLE_ON_GROUND_PROPERLY", v, 5.0) end) end),
    action("Warna Acak", function() withVeh(function(v)
        local r, g, b = math.random(0, 255), math.random(0, 255), math.random(0, 255)
        call("SET_VEHICLE_CUSTOM_PRIMARY_COLOUR", v, r, g, b); call("SET_VEHICLE_CUSTOM_SECONDARY_COLOUR", v, r, g, b)
        toast("Warna diubah") end) end),
    action("Upgrade Maksimal", function() withVeh(function(v)
        call("SET_VEHICLE_MOD_KIT", v, 0)
        for t = 11, 16 do
            local n = call("GET_NUM_VEHICLE_MODS", v, t) or 0
            if n > 0 then call("SET_VEHICLE_MOD", v, t, n - 1, false) end
        end
        call("TOGGLE_VEHICLE_MOD", v, 18, true)
        toast("Upgrade performa terpasang") end) end),
} }

local PLACES = {
    { "Rumah Michael", -813.6, 179.5, 72.2 },
    { "Pantai Vespucci", -1600.0, -1060.0, 13.0 },
    { "Bandara Los Santos", -1337.0, -3044.0, 13.9 },
    { "Maze Bank (atap)", -75.0, -818.0, 326.2 },
    { "Gunung Chiliad", 450.7, 5566.6, 806.2 },
    { "Papan Hollywood", 711.4, 1198.1, 348.5 },
    { "Observatorium Galileo", -438.8, 1076.9, 352.4 },
    { "Fort Zancudo", -2047.4, 3132.1, 32.8 },
    { "Sandy Shores", 1854.1, 3687.1, 34.2 },
    { "Paleto Bay", -276.0, 6226.0, 31.5 },
}
local MENU_TELEPORT = { title = "TELEPORT", items = { action("Ke Waypoint", teleportWaypoint) } }
for _, p in ipairs(PLACES) do MENU_TELEPORT.items[#MENU_TELEPORT.items + 1] = placeAction(p[1], p[2], p[3], p[4]) end

---------------------------------------------------------------------
-- GANTI KARAKTER (ganti model pemain) & EMOTE
---------------------------------------------------------------------
local charReq
local function requestChar(model, label)
    local hash = call("GET_HASH_KEY", model)
    if call("IS_MODEL_IN_CDIMAGE", hash) == false then toast("Model " .. label .. " tidak ada di game"); return end
    charReq = { hash = hash, label = label, t0 = now() }
    toast("Memuat " .. label .. "...")
end
local function stepChar()
    local r = charReq
    if not r then return end
    call("REQUEST_MODEL", r.hash)
    if call("HAS_MODEL_LOADED", r.hash) then
        call("SET_PLAYER_MODEL", player(), r.hash)
        local p = ped()
        call("SET_PED_DEFAULT_COMPONENT_VARIATION", p)
        call("SET_MODEL_AS_NO_LONGER_NEEDED", r.hash)
        if F.noragdoll then call("SET_PED_CAN_RAGDOLL", p, false) end   -- ped baru: pasang ulang fitur yang menempel di ped
        toast("Karakter: " .. r.label)
        charReq = nil
    elseif now() - r.t0 > 8000 then
        toast("Model " .. r.label .. " gagal dimuat")
        charReq = nil
    end
end

-- Emote animasi (dimuat bertahap) & skenario
local emoteReq, emoteDict
local function playEmote(label, dict, anim, flag)
    if curVeh() then toast("Turun dari kendaraan dulu"); return end
    emoteReq = { label = label, dict = dict, anim = anim, flag = flag, t0 = now() }
end
local function playScenario(label, name)
    if curVeh() then toast("Turun dari kendaraan dulu"); return end
    local p = ped()
    emoteReq = nil
    call("CLEAR_PED_TASKS_IMMEDIATELY", p)
    call("TASK_START_SCENARIO_IN_PLACE", p, name, 0, true)
    toast("Emote: " .. label)
end
local function stopEmote()
    emoteReq = nil
    call("CLEAR_PED_TASKS_IMMEDIATELY", ped())
    if emoteDict then call("REMOVE_ANIM_DICT", emoteDict); emoteDict = nil end
    toast("Emote dihentikan")
end
local function stepEmote()
    local r = emoteReq
    if not r then return end
    call("REQUEST_ANIM_DICT", r.dict)
    if call("HAS_ANIM_DICT_LOADED", r.dict) then
        local p = ped()
        call("TASK_PLAY_ANIM", p, r.dict, r.anim, 8.0, -8.0, -1, r.flag, 0.0, false, false, false)
        if emoteDict and emoteDict ~= r.dict then call("REMOVE_ANIM_DICT", emoteDict) end
        emoteDict = r.dict
        toast("Emote: " .. r.label)
        emoteReq = nil
    elseif now() - r.t0 > 5000 then
        toast("Animasi " .. r.label .. " gagal dimuat")
        emoteReq = nil
    end
end

local function sub(label, m) return { type = "sub", label = label, sub = m } end

-- {label, model}. Model lain bisa ditambah di sini.
local CHARS = {
    { "Michael", "player_zero" }, { "Franklin", "player_one" }, { "Trevor", "player_two" }, { "Windah Basudara", "a_m_y_ktown_02" }, { "Deddy Corbuzier", "a_m_y_musclbeac_02" }, { "Anak Gaul", "a_m_y_ktown_01" }, { "Jokowi", "ig_bankman" }, { "Ganjar", "ig_barry" }, { "Santri", "u_m_y_rsranger_01" }, { "Paul Walker", "s_m_m_ciasec_01" }, { "Nadeo timnas", "csb_JackHowitzer" }, { "Mauren", "g_f_y_lost_01" }, { "Pocong", "u_m_y_zombie_01" },
    { "Polisi", "s_m_y_cop_01" }, { "Polwan", "s_f_y_cop_01" }, { "Brimob", "s_m_y_swat_01" }, { "Polantas", "s_m_y_hwaycop_01" },
    { "Tentara Marinir", "s_m_y_marine_01" }, { "Pemadam Kebakaran", "s_m_y_fireman_01" },
    { "Paramedis", "s_m_m_paramedic_01" }, { "Dokter", "s_m_m_doctor_01" }, { "Satpam", "s_m_m_security_01" },
    { "Pilot", "s_m_m_pilot_01" }, { "Koki", "s_m_y_chef_01" },
    { "Pengusaha", "a_m_m_business_01" }, { "Pengusaha Wanita", "a_f_y_business_01" },
    { "Hipster Pria", "a_m_y_hipster_01" }, { "Hipster Wanita", "a_f_y_hipster_01" },
    { "Pria Pantai", "a_m_y_beach_01" }, { "Wanita Pantai", "a_f_y_beach_01" },
    { "Pelari Pria", "a_m_y_runner_01" }, { "Pelari Wanita", "a_f_y_runner_01" },
    { "Anggota Geng Ballas", "g_m_y_ballaeast_01" }, { "Astronot", "s_m_m_movspace_01" },
}
local MENU_CHAR = { title = "GANTI KARAKTER", items = {} }
for _, c in ipairs(CHARS) do
    MENU_CHAR.items[#MENU_CHAR.items + 1] = action(c[1], function() requestChar(c[2], c[1]) end)
end

-- {label, dict, anim, flag}  flag 48 = sekali putar, badan atas (boleh jalan) | 49 = tahan (ulang) | 1 = seluruh badan
local EMOTE_GESTUR = {
    { "Halo", "gestures@m@standing@casual", "gesture_hello", 48 },
    { "Dadah", "gestures@m@standing@casual", "gesture_bye_soft", 48 },
    { "Sini", "gestures@m@standing@casual", "gesture_come_here_soft", 48 },
    { "Menunjuk", "gestures@m@standing@casual", "gesture_point", 48 },
    { "Angkat Bahu", "gestures@m@standing@casual", "gesture_shrug_hard", 48 },
    { "Kesal", "gestures@m@standing@casual", "gesture_displeased", 48 },
    { "Melambai", "anim@mp_player_intcelebrationmale@wave", "wave", 48 },
    { "Hormat", "anim@mp_player_intcelebrationmale@salute", "salute", 48 },
}
local EMOTE_POSE = {
    { "Jempol", "anim@mp_player_intcelebrationmale@thumbs_up", "thumbs_up", 48 },
    { "Damai", "anim@mp_player_intcelebrationmale@peace", "peace", 48 },
    { "Tepuk Tangan", "anim@mp_player_intcelebrationmale@slow_clap", "slow_clap", 48 },
    { "Tepuk Jidat", "anim@mp_player_intcelebrationmale@face_palm", "face_palm", 48 },
    { "Jazz Hands", "anim@mp_player_intcelebrationmale@jazz_hands", "jazz_hands", 48 },
    { "You Loco", "anim@mp_player_intcelebrationmale@you_loco", "you_loco", 48 },
    { "Karate", "anim@mp_player_intcelebrationmale@karate_chops", "karate_chops", 48 },
    { "Rock", "anim@mp_player_intcelebrationmale@rock", "rock", 48 },
    { "Peluk Bro", "anim@mp_player_intcelebrationmale@bro_love", "bro_love", 48 },
    { "Angkat Tangan", "missminuteman_1ig_2", "handsup_base", 49 },
}
-- {label, nama skenario}
local EMOTE_AKTIVITAS = {
    { "Bersorak", "WORLD_HUMAN_CHEERING" }, { "Berpesta / Joget", "WORLD_HUMAN_PARTYING" },
    { "Merokok", "WORLD_HUMAN_SMOKING" }, { "Minum", "WORLD_HUMAN_DRINKING" },
    { "Telepon", "WORLD_HUMAN_STAND_MOBILE" }, { "Selfie", "WORLD_HUMAN_TOURIST_MOBILE" },
    { "Teropong", "WORLD_HUMAN_BINOCULARS" }, { "Baca Peta", "WORLD_HUMAN_TOURIST_MAP" },
    { "Berdiri Santai", "WORLD_HUMAN_HANG_OUT_STREET" }, { "Berjaga", "WORLD_HUMAN_GUARD_STAND" },
    { "Push Up", "WORLD_HUMAN_PUSH_UPS" }, { "Sit Up", "WORLD_HUMAN_SIT_UPS" }, { "Yoga", "WORLD_HUMAN_YOGA" },
    { "Pamer Otot", "WORLD_HUMAN_MUSCLE_FLEX" }, { "Jogging di Tempat", "WORLD_HUMAN_JOG_STANDING" },
    { "Berjemur", "WORLD_HUMAN_SUNBATHE_BACK" }, { "Main Musik", "WORLD_HUMAN_MUSICIAN" },
}
local function emoteMenu(title, list, scenario)
    local m = { title = title, items = {} }
    for _, e in ipairs(list) do
        m.items[#m.items + 1] = scenario
            and action(e[1], function() playScenario(e[1], e[2]) end)
            or action(e[1], function() playEmote(e[1], e[2], e[3], e[4]) end)
    end
    m.items[#m.items + 1] = action("Hentikan Emote", stopEmote)
    return m
end
local MENU_EMOTE = { title = "EMOTE", items = {
    sub("Gestur & Sapaan", emoteMenu("GESTUR & SAPAAN", EMOTE_GESTUR)),
    sub("Pose & Perayaan", emoteMenu("POSE & PERAYAAN", EMOTE_POSE)),
    sub("Aktivitas", emoteMenu("AKTIVITAS", EMOTE_AKTIVITAS, true)),
    action("Hentikan Emote", stopEmote),
} }

---------------------------------------------------------------------
-- KERAMAIAN TRAFFIC (kendaraan & pejalan kaki)
-- Pengali kepadatan dipasang tiap frame (native *_THIS_FRAME). Nilai 100% = bawaan game,
-- jadi saat semua 100% script ini tidak menyentuh traffic sama sekali.
-- Catatan: hanya mempengaruhi yang baru muncul; kendaraan/ped yang sudah ada tidak dihapus.
---------------------------------------------------------------------
local D = { veh = 1.0, rnd = 1.0, park = 1.0, ped = 1.0, scen = 1.0 }
local DENS_OPTS = { "0%", "25%", "50%", "75%", "100%" }
local DENS_VAL  = { ["0%"] = 0.0, ["25%"] = 0.25, ["50%"] = 0.5, ["75%"] = 0.75, ["100%"] = 1.0 }
local DENS_ROWS = {
    { "Mobil Lalu Lintas",  "veh"  },
    { "Mobil Acak",         "rnd"  },
    { "Mobil Parkir",       "park" },
    { "Pejalan Kaki",       "ped"  },
    { "Ped Aktivitas",      "scen" },
}
local DENS_PRESETS = { "Normal", "Sepi", "Sangat Sepi", "Kosong" }
local DENS_PRESET_VAL = { ["Normal"] = 1.0, ["Sepi"] = 0.5, ["Sangat Sepi"] = 0.25, ["Kosong"] = 0.0 }

local MENU_TRAFFIC = { title = "KERAMAIAN TRAFFIC", items = {} }
local densItems = {}
local function densIndex(v)
    for i, o in ipairs(DENS_OPTS) do if DENS_VAL[o] == v then return i end end
    return #DENS_OPTS
end
local presetItem = list("Preset", DENS_PRESETS, function(name)
    local v = DENS_PRESET_VAL[name]
    for _, r in ipairs(DENS_ROWS) do
        D[r[2]] = v
        densItems[r[2]].i = densIndex(v)
    end
    toast("Keramaian: " .. name)
end, 1)
presetItem.live = true
MENU_TRAFFIC.items[1] = presetItem
for _, r in ipairs(DENS_ROWS) do
    local it = list(r[1], DENS_OPTS, function(o)
        D[r[2]] = DENS_VAL[o]
        toast(r[1] .. ": " .. o)
    end, #DENS_OPTS)
    it.live = true
    densItems[r[2]] = it
    MENU_TRAFFIC.items[#MENU_TRAFFIC.items + 1] = it
end

local function tickTraffic()
    if D.veh  ~= 1.0 then call("SET_VEHICLE_DENSITY_MULTIPLIER_THIS_FRAME", D.veh) end
    if D.rnd  ~= 1.0 then call("SET_RANDOM_VEHICLE_DENSITY_MULTIPLIER_THIS_FRAME", D.rnd) end
    if D.park ~= 1.0 then call("SET_PARKED_VEHICLE_DENSITY_MULTIPLIER_THIS_FRAME", D.park) end
    if D.ped  ~= 1.0 then call("SET_PED_DENSITY_MULTIPLIER_THIS_FRAME", D.ped) end
    if D.scen ~= 1.0 then call("SET_SCENARIO_PED_DENSITY_MULTIPLIER_THIS_FRAME", D.scen, D.scen) end
end

local WEATHER = { "EXTRASUNNY", "CLEAR", "CLOUDS", "OVERCAST", "RAIN", "THUNDER", "FOGGY", "SMOG", "XMAS" }
local HOURS = {}
for h = 0, 23 do HOURS[#HOURS + 1] = string.format("%02d:00", h) end
local jamItem = list("Jam", HOURS, function(label)
    local h = tonumber(label:sub(1, 2)) or 12
    call("SET_CLOCK_TIME", h, 0, 0)
    toast("Jam " .. label)
end, 13)
jamItem.live = true   -- kiri/kanan langsung ganti jam, per 1 jam
local function syncJamItem()   -- samakan pilihan dengan jam game saat menu dibuka
    local h = call("GET_CLOCK_HOURS")
    if type(h) == "number" and h >= 0 and h <= 23 then jamItem.i = math.floor(h) + 1 end
end
local MENU_WORLD = { title = "DUNIA", items = {
    jamItem,
    toggle("Bekukan Waktu", "freezetime", function(v) call("PAUSE_CLOCK", v) end),
    list("Cuaca", WEATHER, function(w) call("SET_WEATHER_TYPE_NOW_PERSIST", w); toast("Cuaca " .. w) end),
    action("Cuaca Normal Lagi", function() call("CLEAR_WEATHER_TYPE_PERSIST"); toast("Cuaca kembali normal") end),
    list("Kecepatan Game", { "1.0", "0.6", "0.3", "0.1" }, function(s) call("SET_TIME_SCALE", tonumber(s) + 0.0); toast("Kecepatan " .. s .. "x") end),
    { type = "sub", label = "Keramaian Traffic", sub = MENU_TRAFFIC },
} }

local MENU_MISC = { title = "LAINNYA", items = {
    toggle("Tampilkan Koordinat", "coords"),
    action("Tutup Menu", function() end),   -- ditangani di bawah
} }

local MAIN = { title = "JISUNG MENU", items = {
    { type = "sub", label = "Pemain", sub = MENU_PLAYER },
    { type = "sub", label = "Ganti Karakter", sub = MENU_CHAR },
    { type = "sub", label = "Emote", sub = MENU_EMOTE },
    { type = "sub", label = "Senjata", sub = MENU_WEAPON },
    { type = "sub", label = "Kendaraan", sub = MENU_VEHICLE },
    { type = "sub", label = "Teleport", sub = MENU_TELEPORT },
    { type = "sub", label = "Dunia", sub = MENU_WORLD },
    { type = "sub", label = "Lainnya", sub = MENU_MISC },
} }

---------------------------------------------------------------------
-- NAVIGASI
---------------------------------------------------------------------
local M = { open = false, stack = {}, cur = MAIN, idx = 1, scroll = 0, gate = 0 }

local function setIdx(i)
    local n = #M.cur.items
    if i < 1 then i = n elseif i > n then i = 1 end
    M.idx = i
    if M.idx <= M.scroll then M.scroll = M.idx - 1 end
    if M.idx > M.scroll + CFG.rows then M.scroll = M.idx - CFG.rows end
    if M.idx == 1 then M.scroll = 0 end
    if M.idx == n then M.scroll = math.max(0, n - CFG.rows) end
end

local function enter(menu)
    M.stack[#M.stack + 1] = { menu = M.cur, idx = M.idx, scroll = M.scroll }
    if menu.build then menu.build() end      -- menu dinamis (Modifikasi / Extra) dibangun sesuai kendaraan saat ini
    M.cur, M.idx, M.scroll = menu, 1, 0
end

-- bangun ulang menu dinamis yang sedang terbuka (mis. setelah ganti tipe roda / nyalakan semua extra)
refreshMenu = function()
    local m = M.cur
    if not m.build then return end
    m.build()
    local n = #m.items
    if M.idx > n then M.idx = n end
    if M.idx < 1 then M.idx = 1 end
    M.scroll = math.max(0, math.min(M.scroll, n - CFG.rows))
end
local function back()
    local s = table.remove(M.stack)
    if not s then M.open = false; M.gate = now() + 250; return end
    M.cur, M.idx, M.scroll = s.menu, s.idx, s.scroll
end

local function handleInput()
    local items = M.cur.items
    local it = items[M.idx]
    if just(CFG.back) then back(); return end
    if pressedRepeat("up", CFG.up) then setIdx(M.idx - 1)
    elseif pressedRepeat("down", CFG.down) then setIdx(M.idx + 1)
    elseif it and it.type == "list" and (pressedRepeat("left", CFG.left) or pressedRepeat("right", CFG.right)) then
        local n = #it.opts
        if held(CFG.left) and not held(CFG.right) then it.i = (it.i - 2) % n + 1 else it.i = it.i % n + 1 end
        if it.live and it.run then it.run(it.opts[it.i]) end   -- item "live": langsung berlaku tanpa X
    elseif just(CFG.accept) and it then
        if it.type == "sub" then enter(it.sub)
        elseif it.type == "toggle" then
            F[it.key] = not F[it.key]
            if it.onChange then it.onChange(F[it.key]) end
            toast(it.label .. (F[it.key] and ": ON" or ": OFF"))
        elseif it.type == "list" then it.run(it.opts[it.i])
        elseif it.type == "action" then
            if it.label == "Tutup Menu" then M.open = false; M.gate = now() + 250 else it.run() end
        end
    end
end

---------------------------------------------------------------------
-- GAMBAR MENU
---------------------------------------------------------------------
local function drawMenu()
    local x0, w = CFG.x - CFG.width / 2, CFG.width
    local top = 0.045
    local n = #M.cur.items
    local shown = math.min(n, CFG.rows)
    local ac = CFG.accent
    local hh = 0                              -- tanpa header (tulisan & gambar dihapus)
    local by = top + hh + 0.003              -- tepi atas bar judul
    rect(CFG.x, by + 0.018, w, 0.036, DARK, 235)
    text(M.cur.title, x0 + 0.008, by + 0.004, 0.40, WHITE, 255, 4)
    text(M.idx .. " / " .. n, x0 + w - 0.008, by + 0.005, 0.35, GREY, 255, 4, "right")
    local y = by + 0.036 + CFG.rowH / 2
    for r = 1, shown do
        local i = M.scroll + r
        local it = M.cur.items[i]
        local sel = (i == M.idx)
        rect(CFG.x, y, w, CFG.rowH, sel and ac or DARK, sel and 215 or 170)
        text(it.label, x0 + 0.008, y - 0.016, 0.39, sel and WHITE or { 225, 225, 225 }, 255, 4)
        local right, col = nil, WHITE
        if it.type == "toggle" then right, col = F[it.key] and "ON" or "OFF", F[it.key] and GREEN or RED
        elseif it.type == "list" then right = "< " .. tostring(it.opts[it.i]):gsub("WEAPON_", "") .. " >"
        elseif it.type == "sub" then right = ">" end
        if right then text(right, x0 + w - 0.008, y - 0.016, 0.35, sel and WHITE or col, 255, 4, "right") end
        y = y + CFG.rowH
    end
    -- bilah petunjuk tombol: latar menempel di bawah baris terakhir, tinggi & lebarnya menutupi seluruh ikon tombol
    local foot, fs = "~INPUT_FRONTEND_UP~~INPUT_FRONTEND_DOWN~ Pilih  ~INPUT_FRONTEND_LEFT~~INPUT_FRONTEND_RIGHT~ Ubah  ~INPUT_FRONTEND_ACCEPT~ OK  ~INPUT_FRONTEND_CANCEL~ Kembali", 0.27
    local fw = w
    local ce = JISUNG_ICONS and JISUNG_ICONS._cache and JISUNG_ICONS._cache[foot]   -- lebar asli teks+ikon (frame sebelumnya)
    if ce and ce.total and ce.total + 0.016 > fw then fw = ce.total + 0.016 end
    rect(CFG.x, y + 0.002, fw, 0.042, DARK, 235)
    text(foot, CFG.x, y - 0.013, fs, GREY, 255, 4, "center")
end

local function drawToasts()
    local t = now()
    local y = 0.03
    for i = #toasts, 1, -1 do
        if toasts[i].untilT < t then table.remove(toasts, i) end
    end
    for _, ts in ipairs(toasts) do
        text(ts.msg, 0.5, y, 0.4, WHITE, 255, 4, "center")
        y = y + 0.028
    end
end

---------------------------------------------------------------------
-- FITUR PER FRAME
---------------------------------------------------------------------
local function tickFeatures()
    local pl, p = player(), ped()
    if F.god then call("SET_PLAYER_INVINCIBLE", pl, true) end
    if F.nowanted and (call("GET_PLAYER_WANTED_LEVEL", pl) or 0) > 0 then call("CLEAR_PLAYER_WANTED_LEVEL", pl) end
    if F.stamina then call("RESTORE_PLAYER_STAMINA", pl, 1.0) end
    JISUNG_INF_STAMINA = F.stamina and true or false   -- dibaca hud.lua: stamina tak terbatas = jangan blokir sprint
    if F.superjump then call("SET_SUPER_JUMP_THIS_FRAME", pl) end
    if F.fastrun then call("SET_RUN_SPRINT_MULTIPLIER_FOR_PLAYER", pl, 1.49) end
    if F.invisible then call("SET_ENTITY_VISIBLE", p, false, false) end
    if F.fireammo then call("SET_FIRE_AMMO_THIS_FRAME", pl) end
    if F.explammo then call("SET_EXPLOSIVE_AMMO_THIS_FRAME", pl) end
    if F.explmelee then call("SET_EXPLOSIVE_MELEE_THIS_FRAME", pl) end
    if F.vgod then
        local v = curVeh()
        if v then call("SET_ENTITY_INVINCIBLE", v, true) end
    end
    if F.coords then
        local x, y, z = call("GET_ENTITY_COORDS", p, true)
        if x then
            text(string.format("X %.1f  Y %.1f  Z %.1f  H %.0f", x, y, z, call("GET_ENTITY_HEADING", p) or 0.0),
                 0.5, 0.965, 0.34, WHITE, 230, 4, "center")
        end
    end
    tickTraffic()
    stepSpawn()
    stepChar()
    stepEmote()
    stepTeleport()
    stepLanding()
end

local function frame()
    local opened = false
    if held(CFG.holdOpen) then
        disable(CFG.blockWhileHold)
        if not M.open and now() >= M.gate and just(CFG.pressOpen) then
            disable({ 37, 21, 22, 71, 176 })      -- X juga = lari/gas: jangan ikut terpencet
            M.open, M.stack, M.cur, M.idx, M.scroll = true, {}, MAIN, 1, 0
            syncJamItem()
            opened = true
        end
    end
    if M.open then
        disable(CFG.blockWhileOpen)
        if not opened then handleInput() end   -- frame pembuka: X jangan ikut "accept" item pertama
        if M.open then drawMenu() end
    end
    tickFeatures()
    drawToasts()
end

-- sambung ke onFrame yang sudah ada (mis. jisung_script.lua)
local prevFrame = onFrame
local lastErr
function onFrame()
    if prevFrame then prevFrame() end
    local ok, err = pcall(frame)
    if not ok and tostring(err) ~= lastErr then
        lastErr = tostring(err)
        PRINT("[JisungMenu] error: " .. lastErr)
    end
end

toast("Jisung Menu aktif. Tahan ~INPUT_FRONTEND_LB~ + ~INPUT_FRONTEND_ACCEPT~")

-- notifikasi PS4: tertunda 5 detik setelah notifikasi script supaya tidak tertimpa
local notifyAt = now() + 5000
local prevFrame2 = onFrame
function onFrame()
    if prevFrame2 then prevFrame2() end
    if notifyAt and now() >= notifyAt then
        notifyAt = nil
        if native and native.notify then
            local B = BTN or { L1 = "L1", CROSS = "X" }
            native.notify("Jisung Menu Aktif\nBuka menu tekan " .. B.L1 .. " + " .. B.CROSS)
        end
    end
end
