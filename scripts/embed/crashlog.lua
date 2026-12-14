-- crashlog.lua: catatan posisi + model di sekitar pemain ke crash.log (/data/GoldHEN/scripthook)
-- Gunanya untuk crash yang bukan berasal dari script (model NPC/kendaraan bawaan/addon, atau bangunan/map).
if not (native and native.crashlog and native.alloc) then return end

local nextAt, buf, seen, count = 0, nil, {}, 0
local minFlex

local function mb(b) return b < 0 and "?" or string.format("%.1f MB", b / 1048576) end

local function ramLog()
    if not native.meminfo then return end
    local flex, direct = native.meminfo()
    local note = ""
    if flex >= 0 and (not minFlex or flex < minFlex) then
        minFlex = flex
        note = " (terendah sejauh ini)"
    end
    native.crashlog(string.format("ram bebas: flex=%s%s, direct=%s, lua=%.0f KB",
        mb(flex), note, mb(direct), collectgarbage("count")))
end

local function scan(nativeName, me, label)
    local get = Native and Native[nativeName]
    if not get then return end
    native.poke(buf, "i32", 16, 0)
    for i = 0, 15 do native.poke(buf, "i32", 0, 8 + i * 8) end
    local n
    if label == "ped" then n = get(me, buf, -1) else n = get(me, buf) end
    for i = 0, math.min(tonumber(n) or 0, 16) - 1 do
        local e = native.peek(buf, "i32", 8 + i * 8)
        if e ~= 0 then
            local model = Native.GET_ENTITY_MODEL(e)
            if model and not seen[model] then
                if count > 400 then seen, count = {}, 0 end
                seen[model], count = true, count + 1
                local name = ""
                if label == "kendaraan" then name = tostring(native.invoke(0xB1E5B0, "string", model) or "") end
                native.crashlog(string.format("model %s di sekitar: 0x%08X %s", label, model & 0xFFFFFFFF, name))
            end
        end
    end
end

local function crashTick()
    local t = Native.GET_GAME_TIMER()
    if not t or t < nextAt then return end
    nextAt = t + 2000
    local me = Native.PLAYER_PED_ID()
    if not me or me == 0 then return end
    ramLog()
    buf = buf or native.alloc((16 * 2 + 2) * 4)
    scan("GET_PED_NEARBY_VEHICLES", me, "kendaraan")
    scan("GET_PED_NEARBY_PEDS", me, "ped")
    local x, y, z = Native.GET_ENTITY_COORDS(me, true)
    if x then native.crashlog(string.format("posisi %.1f %.1f %.1f", x, y, z)) end
end

local prevOnFrame = onFrame
function onFrame()
    pcall(crashTick)
    if prevOnFrame then prevOnFrame() end
end
