--[[
  sadbor_spot.lua -- NPC joget sadbor bareng + tripod + lagu radio di KOORDINAT tetap.

  Aktif otomatis sejak game dibuka (tanpa menu / tombol):
    - Pemain mendekati titik (SpawnRadius) -> NPC muncul, joget psadbor2 lalu psadbor1,
      diulang terus; tripod berdiri di depan mereka; boombox berdiri di dekat mereka dan memutar
      track radio dipaksa tiap putaran joget.
    - Pemain menjauh (DespawnRadius) -> NPC, tripod & boombox disembunyikan.

  Cara ambil koordinat: berdiri di titik yang diinginkan, lihat log dari example.lua
  ("pos=x y z"), lalu isi ke SPOTS di bawah. h = arah hadap NPC (derajat).

  Pola native (ncall/pcall), animasi, spawn tripod, dan "NPC tidak pernah di-DELETE
  (disembunyikan lalu dipakai ulang)" disalin dari modul Joget Sadbor di jisung_script.lua.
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

local function vec3(a, b, c)
    local t = type(a)
    if t == "table" or t == "userdata" then
        local ok, x, y, z = pcall(function() return a.x or a[1], a.y or a[2], a.z or a[3] end)
        if ok and x then return x, y or 0.0, z or 0.0 end
        return 0.0, 0.0, 0.0
    end
    return a or 0.0, b or 0.0, c or 0.0
end

-- ============================================================
--  KONFIGURASI  (ubah di sini)
-- ============================================================
local CONFIG = {
    Enabled = true,

    -- Titik joget. x,y,z = koordinat PEMAIN saat berdiri di titik itu (bukan tanah),
    -- h = arah hadap. Boleh lebih dari satu baris.
    -- CONTOH SAJA (Legion Square) -> GANTI dengan koordinatmu.
    SPOTS = {
        { x = -1710.5, y = -957.9, z = 7.3, h = 32.4 },
    },

    SpawnRadius    = 70.0,    -- meter: NPC muncul kalau pemain lebih dekat dari ini
    DespawnRadius  = 100.0,   -- meter: NPC hilang kalau pemain lebih jauh dari ini
    ScanIntervalMs = 500,     -- jeda cek jarak (ms)
    StartDelayMs   = 3000,    -- tunggu setelah game mulai sebelum mulai memindai
    LoadTimeoutMs  = 6000,    -- batas tunggu model/animasi

    -- Urutan animasi (sama dengan Joget Sadbor di jisung_script.lua)
    ANIMS = {
        { dict = "psadbor2@animations", clip = "psadbor2clip" },   -- PERTAMA
        { dict = "psadbor1@animations", clip = "psadbor1clip" },   -- KEDUA
    },
    StageDoneAt = 0.98,       -- anim dianggap selesai kalau progres >= ini
    StageGraceMs = 800,       -- jeda awal sebelum cek selesai (blend-in)

    -- NPC: { kanan(+)/kiri(-), depan(+)/belakang(-) } relatif ke titik, dalam meter.
    -- Baris pertama = penari utama (patokan sinkron animasi).
    NpcModels  = { "a_m_m_business_01", "a_m_y_business_01", "a_m_y_hipster_01", "a_m_m_eastsa_01" },
    NpcOffsets = { { 0.0, 0.0 }, { -1.5, -1.6 }, { -0.5, -1.6 }, { 0.5, -1.6 }, { 1.5, -1.6 } },

    -- Tripod (sama seperti di jisung_script.lua)
    Tripod = {
        Enabled       = true,
        Model         = "tripod",
        Side          = 0.0,    -- + kanan / - kiri dari titik
        Forward       = 1.0,    -- meter di depan penari utama (di skrip asli 1.0 dari pemain)
        Z             = 0.0,
        HeadingOffset = 0.0,    -- 180 kalau tripod menghadap terbalik
        LoadWaitMs    = 4000,
    },

    -- Boombox: prop yang jadi sumber suara radio (posisional, mengecil sesuai jarak).
    Boombox = {
        Enabled       = true,
        Model         = "prop_boombox_01",
        Side          = 2.5,    -- + kanan / - kiri dari titik
        Forward       = 0.5,    -- meter di depan titik
        Z             = -0.95,  -- offset tinggi dari z titik (z titik = koordinat pemain, ~1m di atas tanah)
        HeadingOffset = 0.0,
        LoadWaitMs    = 4000,
    },

    -- Sound: track RADIO bawaan GTA lewat emitter yang ditempel ke boombox.
    -- SET_RADIO_TRACK memaksa track pada stasiun (efek global), emitter membuat
    -- suaranya keluar dari boombox. CATATAN: emitter ini satu nama bersama; kalau
    -- SPOTS lebih dari satu dan aktif bersamaan, hanya satu boombox yang bunyi.
    Sound = {
        Enabled = true,
        Station = "RADIO_02_POP",          -- nama stasiun radio
        Track   = "rythm_of_the_night",    -- nama track di dat151.rel (cek di CodeWalker)
        Emitter = "SE_Script_Placed_Prop_Emitter_Boombox",  -- static emitter bawaan untuk boombox
    },
}

-- ============================================================
--  HELPER
-- ============================================================
local lastError = nil
local function now() return N.GET_GAME_TIMER() or 0 end

local function exists(e)
    return e ~= nil and e ~= 0 and e ~= false and truthy(N.DOES_ENTITY_EXIST(e))
end

local function worldOffset(spot, side, fwd)
    local r = math.rad(spot.h or 0.0)
    return spot.x + math.cos(r) * side - math.sin(r) * fwd,
           spot.y + math.sin(r) * side + math.cos(r) * fwd
end

local function hideEntity(e)
    if not exists(e) then return end
    N.SET_ENTITY_AS_MISSION_ENTITY(e, true, true)
    N.CLEAR_PED_TASKS_IMMEDIATELY(e)
    N.FREEZE_ENTITY_POSITION(e, true)
    N.SET_ENTITY_VISIBLE(e, false, false)
    N.SET_ENTITY_COLLISION(e, false, false)
    N.SET_ENTITY_COORDS_NO_OFFSET(e, 0.0, 0.0, -100.0, false, false, false)
end

local function playAnim(ped, st)
    local a = CONFIG.ANIMS[st]
    -- flag 2 = berhenti di frame terakhir supaya tidak kedip ke pose idle antar-anim
    N.TASK_PLAY_ANIM(ped, a.dict, a.clip, 8.0, -8.0, -1, 2, 0.0, false, false, false)
end

local function isPlaying(ped, st)
    local a = CONFIG.ANIMS[st]
    return truthy(N.IS_ENTITY_PLAYING_ANIM(ped, a.dict, a.clip, 3))
end

local function animProgress(ped, st)
    local a = CONFIG.ANIMS[st]
    return tonumber(N.GET_ENTITY_ANIM_CURRENT_TIME(ped, a.dict, a.clip)) or 0.0
end

-- ============================================================
--  SATU TITIK JOGET
-- ============================================================
local ST_FAR, ST_LOADING, ST_ACTIVE = 0, 1, 2

local function makeSpot(spot)
    local S = {
        state = ST_FAR, loadStart = 0, stage = 1, stageStart = 0, lastNpcCheck = 0,
        npcs = {}, pool = {}, models = {},
        tripodHash = nil, tripodObj = nil, tripodUsable = false,
        boomHash = nil, boomObj = nil, boomUsable = false,
    }
    local T = CONFIG.Tripod
    local B = CONFIG.Boombox
    local SND = CONFIG.Sound

    -- ---------- tripod ----------
    local function tripodAlive()
        local e = S.tripodObj
        if e == nil or e == 0 or e == false then return false end
        local raw = N.DOES_ENTITY_EXIST(e)
        return raw ~= false and raw ~= 0
    end

    local function tripodModelLoaded()
        return S.tripodHash ~= nil and truthy(N.HAS_MODEL_LOADED(S.tripodHash))
    end

    local function showTripod(px, py, pz)
        if not S.tripodUsable then return end
        local tx, ty = worldOffset(spot, T.Side, T.Forward)
        local tz = spot.z + T.Z

        if not tripodAlive() then
            S.tripodObj = nil
            if not tripodModelLoaded() then return end
            local combos = { { false, true, false }, { true, true, false }, { false, false, false }, { true, true, true } }
            local obj
            for i = 1, #combos do
                local c = combos[i]
                local o = N.CREATE_OBJECT(S.tripodHash, tx, ty, tz + 0.2, c[1], c[2], c[3])
                if o and o ~= 0 and o ~= false then obj = o break end
            end
            if not obj then return end
            S.tripodObj = obj
            N.SET_ENTITY_AS_MISSION_ENTITY(obj, true, true)
            N.SET_MODEL_AS_NO_LONGER_NEEDED(S.tripodHash)
        end

        N.SET_ENTITY_COLLISION(S.tripodObj, false, false)
        N.FREEZE_ENTITY_POSITION(S.tripodObj, false)
        N.SET_ENTITY_COORDS_NO_OFFSET(S.tripodObj, tx, ty, tz, false, false, false)
        N.SET_ENTITY_HEADING(S.tripodObj, ((spot.h or 0.0) + T.HeadingOffset) % 360.0)
        N.SET_ENTITY_VISIBLE(S.tripodObj, true, false)
        N.FREEZE_ENTITY_POSITION(S.tripodObj, true)
    end

    local function hideTripod()
        if tripodAlive() then hideEntity(S.tripodObj) end
    end

    -- ---------- boombox ----------
    local function boomAlive()
        local e = S.boomObj
        if e == nil or e == 0 or e == false then return false end
        local raw = N.DOES_ENTITY_EXIST(e)
        return raw ~= false and raw ~= 0
    end

    local function boomModelLoaded()
        return S.boomHash ~= nil and truthy(N.HAS_MODEL_LOADED(S.boomHash))
    end

    local function showBoombox()
        if not S.boomUsable then return end
        local bx, by = worldOffset(spot, B.Side, B.Forward)
        local bz = spot.z + B.Z

        if not boomAlive() then
            S.boomObj = nil
            if not boomModelLoaded() then return end
            local combos = { { false, true, false }, { true, true, false }, { false, false, false }, { true, true, true } }
            local obj
            for i = 1, #combos do
                local c = combos[i]
                local o = N.CREATE_OBJECT(S.boomHash, bx, by, bz + 0.2, c[1], c[2], c[3])
                if o and o ~= 0 and o ~= false then obj = o break end
            end
            if not obj then return end
            S.boomObj = obj
            N.SET_ENTITY_AS_MISSION_ENTITY(obj, true, true)
            N.SET_MODEL_AS_NO_LONGER_NEEDED(S.boomHash)
        end

        N.SET_ENTITY_COLLISION(S.boomObj, false, false)
        N.FREEZE_ENTITY_POSITION(S.boomObj, false)
        N.SET_ENTITY_COORDS_NO_OFFSET(S.boomObj, bx, by, bz, false, false, false)
        N.SET_ENTITY_HEADING(S.boomObj, ((spot.h or 0.0) + B.HeadingOffset) % 360.0)
        N.SET_ENTITY_VISIBLE(S.boomObj, true, false)
        N.FREEZE_ENTITY_POSITION(S.boomObj, true)
    end

    local function hideBoombox()
        if boomAlive() then hideEntity(S.boomObj) end
    end

    -- ---------- sound (track radio lewat emitter boombox) ----------
    local function stopSound()
        if SND.Emitter and SND.Emitter ~= "" then
            N.SET_STATIC_EMITTER_ENABLED(SND.Emitter, false)
        end
    end

    local function startSound()
        if not SND.Enabled then return end
        N.SET_RADIO_TRACK(SND.Station, SND.Track)
        if boomAlive() and SND.Emitter and SND.Emitter ~= "" then
            N.LINK_STATIC_EMITTER_TO_ENTITY(SND.Emitter, S.boomObj)
            N.SET_EMITTER_RADIO_STATION(SND.Emitter, SND.Station, 0)
            N.SET_STATIC_EMITTER_ENABLED(SND.Emitter, true)
        end
    end

    -- ---------- hide / show ----------
    local function despawn()
        hideTripod()
        hideBoombox()
        stopSound()
        for i = 1, #S.npcs do hideEntity(S.npcs[i]) end
        S.npcs = {}
        S.models = {}
        S.state = ST_FAR
    end

    local function beginLoading()
        for st = 1, #CONFIG.ANIMS do
            if not truthy(N.DOES_ANIM_DICT_EXIST(CONFIG.ANIMS[st].dict)) then
                S.cooldownUntil = now() + 15000   -- dict tidak ada: coba lagi nanti, jangan spam
                return
            end
        end
        for st = 1, #CONFIG.ANIMS do N.REQUEST_ANIM_DICT(CONFIG.ANIMS[st].dict) end

        S.tripodUsable = false
        if T.Enabled then
            S.tripodHash = N.GET_HASH_KEY(T.Model)
            -- pengaman crash: model yang tidak ada di game jangan di-request
            S.tripodUsable = S.tripodHash and S.tripodHash ~= 0
                and truthy(N.IS_MODEL_IN_CDIMAGE(S.tripodHash)) and truthy(N.IS_MODEL_VALID(S.tripodHash))
            if S.tripodUsable then N.REQUEST_MODEL(S.tripodHash) end
        end

        S.boomUsable = false
        if B.Enabled then
            S.boomHash = N.GET_HASH_KEY(B.Model)
            S.boomUsable = S.boomHash and S.boomHash ~= 0
                and truthy(N.IS_MODEL_IN_CDIMAGE(S.boomHash)) and truthy(N.IS_MODEL_VALID(S.boomHash))
            if S.boomUsable then N.REQUEST_MODEL(S.boomHash) end
        end

        S.models = {}
        for i = 1, #CONFIG.NpcModels do
            local hash = N.GET_HASH_KEY(CONFIG.NpcModels[i])
            if hash then
                S.models[#S.models + 1] = hash
                N.REQUEST_MODEL(hash)
            end
        end

        S.loadStart = now()
        S.state = ST_LOADING
    end

    local function allLoaded()
        for st = 1, #CONFIG.ANIMS do
            if not truthy(N.HAS_ANIM_DICT_LOADED(CONFIG.ANIMS[st].dict)) then return false end
        end
        for i = 1, #S.models do
            if not truthy(N.HAS_MODEL_LOADED(S.models[i])) then return false end
        end
        if S.tripodUsable and not tripodAlive() and not tripodModelLoaded()
           and (now() - S.loadStart) < T.LoadWaitMs then
            return false
        end
        if S.boomUsable and not boomAlive() and not boomModelLoaded()
           and (now() - S.loadStart) < B.LoadWaitMs then
            return false
        end
        return true
    end

    local function startDance()
        S.npcs = {}
        if #S.models == 0 then despawn() return end
        local heading = spot.h or 0.0

        for i = 1, #CONFIG.NpcOffsets do
            local off = CONFIG.NpcOffsets[i]
            local x, y = worldOffset(spot, off[1], off[2])
            local z = spot.z
            local npc = S.pool[i]

            if exists(npc) then
                N.SET_ENTITY_COORDS_NO_OFFSET(npc, x, y, z, false, false, false)
                N.SET_ENTITY_HEADING(npc, heading)
                N.FREEZE_ENTITY_POSITION(npc, false)
                N.SET_ENTITY_COLLISION(npc, true, true)
                N.SET_ENTITY_VISIBLE(npc, true, false)
            else
                local hash = S.models[((i - 1) % #S.models) + 1]
                npc = N.CREATE_PED(4, hash, x, y, z, heading, false, false)
                if exists(npc) then
                    N.SET_ENTITY_AS_MISSION_ENTITY(npc, true, true)
                    N.SET_BLOCKING_OF_NON_TEMPORARY_EVENTS(npc, true)
                    N.SET_ENTITY_INVINCIBLE(npc, true)
                    N.SET_PED_CAN_RAGDOLL(npc, false)
                    S.pool[i] = npc
                else
                    npc = nil
                end
            end

            if npc then
                playAnim(npc, 1)
                S.npcs[#S.npcs + 1] = npc
            end
        end

        showTripod()
        showBoombox()
        S.stage = 1
        S.stageStart = now()
        S.lastNpcCheck = S.stageStart
        startSound()
        S.state = ST_ACTIVE
    end

    local function advance()
        local nextStage = S.stage + 1
        local restart = false
        if nextStage > #CONFIG.ANIMS then nextStage = 1 restart = true end
        S.stage = nextStage
        S.stageStart = now()
        for i = 1, #S.npcs do
            if exists(S.npcs[i]) then playAnim(S.npcs[i], S.stage) end
        end
        if restart then startSound() end   -- putaran baru -> track dipaksa ulang
    end

    local function tickActive()
        local lead = S.npcs[1]
        if not exists(lead) then despawn() return end
        local t = now()
        local inGrace = (t - S.stageStart) < CONFIG.StageGraceMs
        if inGrace then return end

        local playing = isPlaying(lead, S.stage)
        if (not playing) or animProgress(lead, S.stage) >= CONFIG.StageDoneAt then
            advance()
            return
        end

        if t - S.lastNpcCheck >= 500 then
            S.lastNpcCheck = t
            for i = 1, #S.npcs do
                local npc = S.npcs[i]
                if exists(npc) and not isPlaying(npc, S.stage) then playAnim(npc, S.stage) end
            end
            if tripodAlive() == false and S.tripodUsable then showTripod() end
            if boomAlive() == false and S.boomUsable then showBoombox() end
        end
    end

    -- dist = jarak pemain ke titik (meter)
    function S.update(dist)
        if S.state == ST_FAR then
            if dist <= CONFIG.SpawnRadius and now() >= (S.cooldownUntil or 0) then beginLoading() end
        elseif S.state == ST_LOADING then
            if dist > CONFIG.DespawnRadius then despawn() return end
            for st = 1, #CONFIG.ANIMS do N.REQUEST_ANIM_DICT(CONFIG.ANIMS[st].dict) end
            if S.tripodUsable and not tripodAlive() then N.REQUEST_MODEL(S.tripodHash) end
            if S.boomUsable and not boomAlive() then N.REQUEST_MODEL(S.boomHash) end
            if allLoaded() then
                startDance()
            elseif now() - S.loadStart > CONFIG.LoadTimeoutMs then
                despawn()
                S.cooldownUntil = now() + 10000
            end
        elseif S.state == ST_ACTIVE then
            if dist > CONFIG.DespawnRadius then despawn() return end
            tickActive()
        end
    end

    function S.shutdown() despawn() end
    return S
end

-- ============================================================
--  LOOP UTAMA
-- ============================================================
local spots = {}
for i = 1, #CONFIG.SPOTS do spots[i] = makeSpot(CONFIG.SPOTS[i]) end

local startedAt = nil
local lastScan = 0
local dists = {}

local function frame()
    if not CONFIG.Enabled then return end
    local t = now()
    if not startedAt then startedAt = t end
    if t - startedAt < CONFIG.StartDelayMs then return end

    -- state yang sedang aktif/loading dicek tiap frame; jarak dihitung tiap ScanIntervalMs
    if t - lastScan >= CONFIG.ScanIntervalMs then
        lastScan = t
        local ped = N.PLAYER_PED_ID()
        if ped and ped ~= 0 then
            local px, py, pz = vec3(N.GET_ENTITY_COORDS(ped, true))
            for i = 1, #spots do
                local s = CONFIG.SPOTS[i]
                local dx, dy, dz = px - s.x, py - s.y, pz - s.z
                dists[i] = math.sqrt(dx * dx + dy * dy + dz * dz)
            end
        end
    end

    for i = 1, #spots do
        if dists[i] then spots[i].update(dists[i]) end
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
            if print then print("[sadbor_spot] error: " .. err) end
        end
    end
end

local prevOnShutdown = onShutdown
function onShutdown()
    if prevOnShutdown then prevOnShutdown() end
    for i = 1, #spots do pcall(spots[i].shutdown) end
end
