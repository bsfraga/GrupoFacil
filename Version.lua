-- GrupoFacil: aviso de versão nova (pedido do Fraga, 30/11/2026; mesmo jeito do Move Any/D4Lib).
-- Não há servidor: quem tem o GrupoFacil conta a sua versão, em silêncio, a quem também tem.
-- Quem ouve uma versão maior que a sua vê UMA linha no chat por sessão, com onde atualizar.
--
-- Por onde a versão passa (mensagem de addon "V1 <versão>", prefixo GFQ, que versões antigas ignoram):
--  * Grupo e guilda: ao entrar no mundo (10 s depois) e quando entra gente nova no grupo.
--    Quem tem versão maior e ouve uma menor responde no mesmo lugar, depois de uma espera
--    aleatória; se outro já respondeu com versão igual ou maior, fica quieto (sem coro na guilda).
--  * Sussurro: a cada jogador com o GrupoFacil que fala com você pelo addon (lupa, pedido de vaga,
--    report), uma vez por sessão e só quando a fila de sussurros do addon está vazia.
--  * Nunca canal de chat (os reinos ao vivo recusam e já desativaram canal de conta).
--
-- Regras:
--  * Versão de teste ("0.16.0-teste") e cópia de desenvolvimento ("dev") não se anunciam a quem tem
--    versão publicada: quem tem versão publicada ignora versão com sufixo. Assim o teste do autor
--    não avisa os jogadores de uma versão que ainda não está no CurseForge.
--  * Versão absurda (bem acima da sua) é ignorada: ninguém consegue mandar avisos falsos de 9.9.9.
--  * A maior versão ouvida fica salva (GrupoFacilDB.newerVersion) e o aviso volta uma vez por sessão,
--    até você atualizar ou passar NEWER_KEEP dias.
--  * Nada é enviado com o bloqueio de chat do jogo ativo (instâncias, encontros).
--  * GrupoFacilDB.updateNotice = false desliga o aviso (a versão continua sendo contada aos outros).

local ADDON, NS = ...
local L = NS.L
local D = NS.D
local Trace = D.Trace
local format, tonumber, tostring, type, pairs, GetTime, time = string.format, tonumber, tostring, type, pairs, GetTime, time

local U = {}
NS.Update = U

U.PREFIX = "GFQ"           -- o mesmo da lupa (já registrado); versões antigas ignoram o tipo "V"
U.KIND = "V1"
U.URL = "curseforge.com/wow/addons/grupofacil"

local LOGIN_DELAY = 10                 -- s depois de entrar no mundo
local GROUP_DELAY, GROUP_EVERY = 4, 30 -- s: junta mudanças do grupo; intervalo mínimo entre envios
local GUILD_EVERY = 600                -- s entre anúncios na guilda (vale entre /reload, por personagem)
local REPLY_WAIT = { PARTY = { 1, 4 }, RAID = { 1, 6 }, GUILD = { 3, 15 } }
local SAME_ROUND = 8                   -- s: anúncio meu tão recente já serve de resposta
local REPLY_EVERY = 15                 -- s entre respostas no mesmo lugar (a espera aleatória já evita o coro)
local WHISPER_MAX = 40                 -- jogadores avisados por sussurro numa sessão
local WHISPER_EVERY = 2                -- s entre sussurros de versão (depois da fila do addon)
local NEWER_KEEP = 30 * 86400          -- s que a versão nova ouvida continua lembrada
local REMIND_DELAY = 15                -- s depois de entrar no mundo para lembrar

local function isSecret(v) return NS.isSecret(v) end

------------------------------------------------------------------------
-- versões
------------------------------------------------------------------------
-- "v0.15.0", "0.15.0", "0.16.0-teste" -> { 0, 15, 0, test = bool, text = "0.16.0-teste" }
function U.Parse(v)
    if type(v) ~= "string" or isSecret(v) then return nil end
    v = v:gsub("^%s+", ""):gsub("%s+$", "")
    local a, b, c, suffix = v:match("^[vV]?(%d+)%.(%d+)%.(%d+)(.*)$")
    if not a then return nil end
    if #suffix > 20 or (suffix ~= "" and not suffix:match("^[%-%+%.][%w%-%.%+]*$")) then return nil end
    return { tonumber(a), tonumber(b), tonumber(c), test = suffix ~= "", text = v:gsub("^[vV]", "") }
end

-- -1, 0, 1 (só os números: "0.16.0-teste" e "0.16.0" são iguais)
function U.Compare(x, y)
    for i = 1, 3 do
        if x[i] ~= y[i] then return x[i] > y[i] and 1 or -1 end
    end
    return 0
end

function U.Mine() return U.Parse(NS.VERSION) end

-- uma versão que dá para levar a sério, vinda de outro jogador
local function plausible(o, m)
    if o[3] >= 100 or o[2] >= 100 then return false end
    if o[1] > m[1] + 1 then return false end
    if o[1] == m[1] + 1 then return o[2] <= 5 end
    return o[2] <= m[2] + 10
end

-- vale como aviso para mim? (versão publicada só ouve versão publicada)
local function counts(o, m)
    if o.test and not m.test then return false end
    return plausible(o, m)
end

local function db() return GrupoFacilDB or {} end
local function char()
    local c = GrupoFacilCharDB
    if type(c) ~= "table" then return {} end
    c.versionSent = type(c.versionSent) == "table" and c.versionSent or {}
    return c
end

------------------------------------------------------------------------
-- aviso
------------------------------------------------------------------------
U.notified = nil   -- texto da versão já avisada nesta sessão
U.heard = {}       -- [nome] = texto da versão (diagnóstico)

-- a maior versão nova lembrada, se ainda vale
function U.Newer()
    local m = U.Mine()
    local s = db().newerVersion
    if not m or type(s) ~= "table" then return nil end
    local o = U.Parse(s.v)
    if not o or U.Compare(o, m) <= 0 or not counts(o, m) or (time() - (tonumber(s.at) or 0)) > NEWER_KEEP then
        db().newerVersion = nil
        return nil
    end
    return o
end

local function notify(o, m)
    if db().updateNotice == false then return end
    if U.notified then
        local seen = U.Parse(U.notified)
        if seen and U.Compare(o, seen) <= 0 then return end
    end
    U.notified = o.text
    NS.Print(format(L["a new version is out: %s (you have %s). Update it in the CurseForge app or at %s"], o.text, m.text, U.URL))
end

------------------------------------------------------------------------
-- envio
------------------------------------------------------------------------
local function message(m) return U.KIND .. " " .. m.text end

local function rawBroadcast(chatType)
    local m = U.Mine()
    if not m then return false end
    if NS.InLockdown() then Trace("VERSAO", "não enviado (%s): restrição de chat", chatType) return false end
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return false end
    local ok, res = pcall(C_ChatInfo.SendAddonMessage, U.PREFIX, message(m), chatType)
    if not ok then Trace("VERSAO", "envio (%s) falhou: %s", chatType, tostring(res)) return false end
    if res ~= nil and type(res) == "number" and not isSecret(res) and res ~= 0 then
        Trace("VERSAO", "envio (%s) recusado pelo jogo: %s", chatType, tostring(res))
        return false
    end
    U.lastSent = U.lastSent or {}
    U.lastSent[chatType] = GetTime()
    char().versionSent[chatType] = time()
    Trace("VERSAO", "versão %s contada em %s", m.text, chatType)
    return true
end

local function groupType()
    if IsInRaid and IsInRaid() then return "RAID" end
    if IsInGroup and IsInGroup() then return "PARTY" end
end

-- anuncia no grupo (juntando várias mudanças em uma) respeitando o intervalo mínimo.
-- newPeople: entrou gente que ainda não ouviu. Sem isso (login), só anuncia se este grupo ainda não ouviu nesta sessão.
local groupTimer = false
U.groupPending = false
function U.AnnounceGroup(newPeople)
    local t = groupType()
    if not newPeople and t and U.lastSent and U.lastSent[t] then return end
    U.groupPending = true
    if groupTimer then return end
    groupTimer = true
    local function fire()
        groupTimer = false
        local t2 = groupType()
        if not t2 or not U.groupPending then return end
        local last = U.lastSent and U.lastSent[t2]
        if last and GetTime() - last < GROUP_EVERY then
            groupTimer = true
            C_Timer.After(GROUP_EVERY - (GetTime() - last) + 0.1, fire)
            return
        end
        U.groupPending = false
        rawBroadcast(t2)
    end
    C_Timer.After(GROUP_DELAY, fire)
end

function U.AnnounceGuild()
    if not (IsInGuild and IsInGuild()) then return end
    local at = tonumber(char().versionSent.GUILD)
    if at and time() - at < GUILD_EVERY then Trace("VERSAO", "guilda já ouviu há %d s", time() - at) return end
    rawBroadcast("GUILD")
end

-- resposta a quem tem versão menor: espera um pouco; se alguém responder antes, não manda
U.replyPending = {}
U.lastReply = {}
local function scheduleReply(chatType)
    if U.replyPending[chatType] then return end
    local last = U.lastReply[chatType]
    if last and GetTime() - last < REPLY_EVERY then return end
    -- acabei de contar a minha aqui (mesma rodada): quem tem a menor já ouviu
    local sentAt = U.lastSent and U.lastSent[chatType]
    if sentAt and GetTime() - sentAt < SAME_ROUND then return end
    local w = REPLY_WAIT[chatType] or { 1, 4 }
    local wait = w[1] + math.random() * (w[2] - w[1])
    U.replyPending[chatType] = true
    C_Timer.After(wait, function()
        if not U.replyPending[chatType] then return end
        U.replyPending[chatType] = nil
        if chatType == "GUILD" and not (IsInGuild and IsInGuild()) then return end
        if chatType ~= "GUILD" and groupType() ~= chatType then return end
        if rawBroadcast(chatType) then U.lastReply[chatType] = GetTime() end
    end)
end

-- sussurro: um por jogador e por sessão, só quando a fila do addon (lupa, pedidos) está vazia
U.told = {}
U.toldCount = 0
U.whisperQueue = {}
local pumping = false
local function pumpWhispers()
    if pumping then return end
    pumping = true
    local function step()
        local Q = NS.Quest
        local busy = Q and Q.queue and #Q.queue > 0
        if not busy and #U.whisperQueue > 0 and not NS.InLockdown() then
            local to = table.remove(U.whisperQueue, 1)
            local m = U.Mine()
            if m and Q and Q.Send then
                Q.Send(message(m), to)
                Trace("VERSAO", "versão %s contada a %s", m.text, to)
            end
        end
        if #U.whisperQueue > 0 then C_Timer.After(WHISPER_EVERY, step) else pumping = false end
    end
    C_Timer.After(WHISPER_EVERY, step)
end

function U.Tell(sender)
    if type(sender) ~= "string" or isSecret(sender) or sender == "" then return end
    local m = U.Mine()
    if not m then return end
    local Q = NS.Quest
    if Q and Q.IsDemoName and Q.IsDemoName(sender) then return end
    local k = NS.normName(sender)
    if not k or U.told[k] or U.toldCount >= WHISPER_MAX then return end
    -- já ouvi a versão dele (grupo, guilda ou sussurro) e não é menor que a minha: não precisa da minha
    local his = U.heard[k] and U.Parse(U.heard[k])
    if his and U.Compare(his, m) >= 0 then return end
    U.told[k] = true
    U.toldCount = U.toldCount + 1
    U.whisperQueue[#U.whisperQueue + 1] = sender
    pumpWhispers()
end

------------------------------------------------------------------------
-- recebimento
------------------------------------------------------------------------
local function isMe(sender)
    if NS.IsMe then return NS.IsMe(sender) end
    local n, s = UnitName("player")
    local full = s and s ~= "" and (n .. " " .. s) or n
    return NS.normName(sender) == NS.normName(full or "")
end

function U.OnVersion(sender, text, chatType)
    local m = U.Mine()
    local o = U.Parse(text)
    if not o then return end
    local k = NS.normName(sender)
    if k then U.heard[k] = o.text end
    if not m then return end
    local cmp = U.Compare(o, m)
    if chatType ~= "WHISPER" then
        -- alguém já contou uma versão igual ou maior aqui: a minha resposta não faz falta
        if cmp >= 0 and U.replyPending[chatType] then U.replyPending[chatType] = nil end
        -- versão menor: conto a minha (versão de teste não responde a quem tem versão publicada)
        if cmp < 0 and (not m.test or o.test) then scheduleReply(chatType) end
    end
    if cmp > 0 and counts(o, m) then
        local cur = U.Newer()
        if not cur or U.Compare(o, cur) > 0 then db().newerVersion = { v = o.text, at = time() } end
        if cur and U.Compare(o, cur) == 0 then db().newerVersion.at = time() end
        Trace("VERSAO", "%s tem a versão %s (a sua: %s)", tostring(sender), o.text, m.text)
        notify(o, m)
    end
end

function U.OnAddonMessage(prefix, msg, chatType, sender)
    if type(prefix) ~= "string" or isSecret(prefix) or isSecret(msg) or isSecret(sender) then return end
    if type(msg) ~= "string" or type(sender) ~= "string" then return end
    if prefix ~= U.PREFIX and prefix ~= NS.BUG_PREFIX then return end
    if isMe(sender) then return end
    local v = prefix == U.PREFIX and msg:match("^V1%s+(%S+)")
    if v then
        if chatType == "WHISPER" or chatType == "PARTY" or chatType == "RAID" or chatType == "GUILD" then
            U.OnVersion(sender, v, chatType)
        end
    end
    -- quem fala comigo pelo addon tem o GrupoFacil: conto a minha versão uma vez
    if chatType == "WHISPER" then U.Tell(sender) end
end

------------------------------------------------------------------------
-- grupo: gente nova ouve a versão
------------------------------------------------------------------------
U.members = {}
local function roster()
    local now, new = {}, false
    if not (IsInGroup and IsInGroup()) then U.members = now return false end
    local raid = IsInRaid and IsInRaid()
    local n = (GetNumGroupMembers and GetNumGroupMembers()) or 0
    for i = 1, n do
        local unit = raid and ("raid" .. i) or ("party" .. i)
        local a, b = UnitName(unit)
        if type(a) == "string" and not isSecret(a) and a ~= "" then
            local full = (type(b) == "string" and not isSecret(b) and b ~= "") and (a .. " " .. b) or a
            local k = NS.normName(full)
            if k then
                now[k] = true
                if not U.members[k] then new = true end
            end
        end
    end
    U.members = now
    return new
end

------------------------------------------------------------------------
-- eventos
------------------------------------------------------------------------
local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "CHAT_MSG_ADDON", "GROUP_ROSTER_UPDATE" }) do pcall(ev.RegisterEvent, ev, e) end

local entered = false
ev:SetScript("OnEvent", D.Wrap("Version.OnEvent", function(_, event, ...)
    if event == "CHAT_MSG_ADDON" then
        U.OnAddonMessage(...)
    elseif event == "GROUP_ROSTER_UPDATE" then
        if not entered then return end
        if roster() then U.AnnounceGroup(true) end
    elseif event == "PLAYER_ENTERING_WORLD" then
        if entered then return end
        entered = true
        if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, U.PREFIX) end
        C_Timer.After(LOGIN_DELAY, D.Wrap("Version.login", function()
            -- no grupo, o GROUP_ROSTER_UPDATE do login já pode ter anunciado: AnnounceGroup junta e respeita o intervalo
            roster()
            if groupType() then U.AnnounceGroup() end
            U.AnnounceGuild()
        end))
        C_Timer.After(REMIND_DELAY, D.Wrap("Version.remind", function()
            local o, m = U.Newer(), U.Mine()
            if o and m then notify(o, m) end
        end))
    end
end))

-- /gf version
function U.Status()
    local m = U.Mine()
    NS.Print(format(L["your version: %s"], m and m.text or tostring(NS.VERSION)))
    local o = U.Newer()
    if o then
        NS.Print(format(L["a new version is out: %s (you have %s). Update it in the CurseForge app or at %s"], o.text, m.text, U.URL))
    else
        NS.Print(L["no newer version seen among players with GrupoFacil."])
    end
end
