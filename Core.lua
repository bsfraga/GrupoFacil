-- GrupoFacil: lê os resultados do Looking For Group do Forever, filtra por level,
-- classe e role e manda uma mensagem pronta ao líder de um grupo.
--
-- Regras de segurança (taint e secret values do Forever, que usa as regras do Midnight):
--  * Nunca escreve em frames, campos ou controles da janela da Blizzard
--    (LFGBrowseFrame, LFGParentFrame) e nunca chama LFGBrowse_* nem ShowSearchForActivities.
--    Só lê e usa hooksecurefunc/HookScript.
--  * C_LFGList.Search só é chamado dentro do OnClick de um botão do addon (exige clique).
--  * Com o bloqueio de chat do jogo ativo (C_ChatInfo.InChatMessagingLockdown), não lê
--    resultados nem envia mensagens; todo campo lido passa por issecretvalue.

local ADDON, NS = ...
-- A versão vem do TOC. No pacote publicado o empacotador troca @project-version@ pela tag;
-- numa cópia de desenvolvimento ela aparece como "dev".
do
    local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local v = getMeta and getMeta(ADDON, "Version")
    if type(v) ~= "string" or v == "" or v:find("@", 1, true) then v = "dev" end
    NS.VERSION = v
end
local L = NS.L

local GetTime, time, type, tostring, tonumber, pairs, ipairs = GetTime, time, type, tostring, tonumber, pairs, ipairs
local format, gsub, lower = string.format, string.gsub, string.lower

------------------------------------------------------------------------
-- configuração
------------------------------------------------------------------------
-- Padrão em inglês. GrupoFacilDB.template só existe quando o jogador define um texto próprio.
NS.DEFAULT_TEMPLATE = "Hi, I'm a level {level} {spec} {class}, can I join your group?"
local OLD_PT_DEFAULT = "Olá, sou {classe} {spec} {level}, posso me juntar a vocês?" -- padrão da 0.1/0.2

local DEFAULTS = {
    sendMode = "direto",      -- "direto" envia o sussurro; "preencher" só abre o chat com o texto
    autoOpen = true,          -- abre junto com a janela do Looking For Group
    docked = true,            -- encaixado à direita da janela do Looking For Group
    debug = false,
    updateNotice = true,      -- avisa no chat quando alguém com o GrupoFacil tem versão maior (Version.lua)
    blocked = {},             -- [nome normalizado] = nome como apareceu; bloqueados pelo clique direito
    filters = {
        mode = "players",     -- "players", "groups" ou "all"
        minLevel = nil,
        maxLevel = nil,
        classes = {},         -- [classFilename] = true; vazio = todas
        roles = {},           -- tank/healer/dps = true; vazio = todas
        activities = {},      -- [activityID] = true; vazio = todas as dungeons
        hideDelisted = true,
        sort = "level",       -- "level", "name" ou "age"
    },
}

local function copyDefaults(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            copyDefaults(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

------------------------------------------------------------------------
-- utilidades
------------------------------------------------------------------------
local PREFIX = "|cff33ccffGrupoFacil|r: "
function NS.Print(msg) print(PREFIX .. tostring(msg)) end

local function isSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) == true
end
NS.isSecret = isSecret

local function anySecret(t, ...)
    for i = 1, select("#", ...) do
        if isSecret(t[select(i, ...)]) then return true end
    end
    return false
end

function NS.InLockdown()
    if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
        local ok, r = pcall(C_ChatInfo.InChatMessagingLockdown)
        return ok and r == true
    end
    return false
end

-- Erros vão para o diagnóstico (Diag.lua): GrupoFacilDB.diag.errors, com stack e contexto.
local D = NS.D
local Trace = D.Trace

function NS.Guard(fn, ...)
    return D.Call(nil, fn, ...)
end

-- Igual ao Guard, mas o nome entra no contexto do erro.
function NS.GuardTag(tag, fn, ...)
    return D.Call(tag, fn, ...)
end

-- Janela do GrupoFacil que vem para a frente quando abre ou é clicada (com as outras janelas
-- do addon no mesmo strata, os botões da de trás vazavam por cima: print do Fraga, 26/11).
function NS.Toplevel(f)
    if not f then return end
    if f.SetToplevel then f:SetToplevel(true) end
    if f.HookScript then f:HookScript("OnShow", function(self) if self.Raise then self:Raise() end end) end
end

local function normName(name)
    if type(name) ~= "string" or isSecret(name) then return nil end
    if Ambiguate then name = Ambiguate(name, "none") end
    return lower(name)
end
NS.normName = normName

------------------------------------------------------------------------
-- dados do próprio jogador
------------------------------------------------------------------------
-- Spec no Forever: os talentos são árvores do C_Traits; a spec é o grupo com mais pontos.
local function specFromTraits()
    if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits) then return nil end
    local configID = C_ClassTalents.GetActiveConfigID()
    if not configID then return nil end
    local config = C_Traits.GetConfigInfo(configID)
    local treeID = config and config.treeIDs and config.treeIDs[1]
    if not treeID then return nil end
    local groups = C_Traits.GetGroupDisplayInfoByTreeID(treeID)
    if type(groups) ~= "table" or #groups == 0 then return nil end
    local ids, names = {}, {}
    for i, g in ipairs(groups) do
        ids[i] = g.groupID
        names[g.groupID] = g.displayName
    end
    local infos = C_Traits.GetGroupCurrencyInfo(configID, ids)
    if type(infos) ~= "table" then return nil end
    local best, bestSpent = nil, 0
    for _, info in ipairs(infos) do
        local c = info.currencyInfos and info.currencyInfos[1]
        local spent = c and c.spent or 0
        if spent > bestSpent and names[info.traitNodeGroupID] then
            best, bestSpent = names[info.traitNodeGroupID], spent
        end
    end
    return best
end

-- A spec detectada fica em cache; é recalculada quando os talentos ou o level mudam.
local specCache -- nil = não calculado; false = sem spec
function NS.InvalidateSpec() specCache = nil end

-- Spec pelos talentos, ignorando a escolhida nas opções.
function NS.DetectedSpec()
    if specCache == nil then
        local ok, spec = NS.Guard(specFromTraits)
        specCache = (ok and type(spec) == "string" and spec ~= "") and spec or false
    end
    return specCache or nil
end

function NS.PlayerSpec()
    local char = GrupoFacilCharDB
    if char and char.spec and char.spec ~= "" then return char.spec end
    return NS.DetectedSpec()
end

function NS.PlayerClass()
    local char = GrupoFacilCharDB
    if char and char.classe and char.classe ~= "" then return char.classe end
    return (UnitClass("player"))
end

function NS.GetTemplate()
    local t = GrupoFacilDB and GrupoFacilDB.template
    if type(t) == "string" and t:match("%S") then return t, true end
    return NS.DEFAULT_TEMPLATE, false
end

-- Texto vazio ou nil volta ao padrão em inglês.
function NS.SetTemplate(text)
    if type(text) == "string" then text = text:gsub("^%s+", ""):gsub("%s+$", "") end
    if text == "" or text == NS.DEFAULT_TEMPLATE then text = nil end
    GrupoFacilDB.template = text
    if NS.D then NS.D.Trace("CONFIG", "mensagem %s", text and "personalizada" or "padrão (inglês)") end
    if NS.Refresh then NS.Refresh("template") end
end

-- Roles marcadas pelo jogador no Looking For Group (C_LFGListRoles, confirmado no 1.60.1).
function NS.MyRoles()
    if not (C_LFGListRoles and C_LFGListRoles.GetRoles) then return nil end
    local ok, r = pcall(C_LFGListRoles.GetRoles)
    if not ok or type(r) ~= "table" or isSecret(r) then return nil end
    return {
        tank = (not isSecret(r.tank)) and r.tank == true,
        healer = (not isSecret(r.healer)) and r.healer == true,
        dps = (not isSecret(r.dps)) and r.dps == true,
    }
end

-- Texto de {role}: em inglês, como o resto da mensagem padrão ("Tank", "Healer/DPS").
local ROLE_WORD = { tank = "Tank", healer = "Healer", dps = "DPS" }
function NS.MyRolesText()
    local r = NS.MyRoles()
    if not r then return "" end
    local t = {}
    for _, k in ipairs({ "tank", "healer", "dps" }) do
        if r[k] then t[#t + 1] = ROLE_WORD[k] end
    end
    return table.concat(t, "/")
end

-- e (opcional) = o grupo que vai receber a mensagem; dá o nome da dungeon em {activity}.
function NS.BuildMessage(e)
    local text = NS.GetTemplate()
    local class = NS.PlayerClass() or ""
    local name = UnitName("player") or ""
    local act
    if e then
        act = e.activityName or ""
    else
        act = "[" .. L["dungeon"] .. "]" -- só na prévia, sem grupo escolhido
    end
    local role = NS.MyRolesText()
    -- em grupo, o pedido diz quem vem junto (no fim, ou onde o modelo tiver {group})
    local group = NS.PartyText and NS.PartyText() or ""
    local vars = {
        group = group, grupo = group,
        class = class, classe = class,
        spec = NS.PlayerSpec() or "",
        level = tostring(UnitLevel("player") or ""),
        name = name, nome = name,
        role = role, funcao = role,
        activity = act, dungeon = act, masmorra = act,
    }
    local hasGroup = text:find("{group}", 1, true) or text:find("{grupo}", 1, true)
    text = gsub(text, "{(%a+)}", function(k) return vars[k] or ("{" .. k .. "}") end)
    if group ~= "" and not hasGroup then text = text .. " " .. group end
    text = gsub(text, "%s+([,%.!%?])", "%1") -- "sou Hunter  , posso" -> "sou Hunter, posso"
    text = gsub(text, "%s%s+", " ")
    text = gsub(text, "^%s+", "")
    text = gsub(text, "%s+$", "")
    return text
end

------------------------------------------------------------------------
-- última busca (para o botão "Buscar de novo")
------------------------------------------------------------------------
NS.lastSearch = nil   -- { category, filter, preferred, language, crossFaction, advanced, activities }
NS.searching = false

local function copyList(t)
    if type(t) ~= "table" or isSecret(t) then return nil end
    local out = {}
    for i, v in ipairs(t) do
        if isSecret(v) then return nil end
        out[i] = v
    end
    return out
end

local function rememberSearch(category, filter, preferred, language, crossFaction, advanced, activities)
    if isSecret(category) or type(category) ~= "number" or category <= 0 then return end
    -- A busca da lupa (aba Missões) não vira a "última busca" da aba Masmorras: senão o Buscar de novo
    -- de lá repetia a busca da missão e a lista de masmorras ficava vazia (teste do Fraga, 26/11).
    -- Também a busca NATIVA em "Missões e Zonas": listar para uma missão deixa a categoria da janela do
    -- jogo em Missões e Zonas, e ela continua assim depois de tirar a listagem (teste do Fraga, 26/11).
    -- O addon não mexe na janela do jogo; só não deixa essa busca virar a da aba Masmorras.
    local quest = NS.questSearching or (NS.Quest and category == NS.Quest.CATEGORY)
    NS.resultsFromQuest = quest and true or false
    if quest then
        Trace("BUSCA", "origem=%s (missões) categoria=%s atividades=%s", NS.questSearching and "lupa" or "nativa",
            tostring(category), D.str(copyList(activities)))
        return
    end
    -- uma busca da janela do jogo depois de listar: o Buscar jogadores pendente deixa de valer
    if NS.awaitPlayerSearch and not NS.addonSearching then NS.awaitPlayerSearch = false end
    NS.lastSearch = {
        category = category,
        filter = (not isSecret(filter) and filter) or 0,
        preferred = (not isSecret(preferred) and preferred) or 0,
        language = (not isSecret(language)) and language or nil,
        crossFaction = (not isSecret(crossFaction)) and crossFaction or false,
        activities = copyList(activities),
    }
    Trace("BUSCA", "origem=%s categoria=%s atividades=%s idioma=%s", NS.addonSearching and "addon" or "nativa",
        tostring(category), D.str(NS.lastSearch.activities), D.str(language))
end

-- Fallback: só lê (nunca escreve) os dropdowns da janela nativa.
local function searchFromBlizzardDropdowns()
    local browse = _G.LFGBrowseFrame
    if not (browse and browse.CategoryDropdown and browse.CategoryDropdown.GetValue) then return nil end
    local category = browse.CategoryDropdown:GetValue()
    if type(category) ~= "number" or isSecret(category) or category <= 0 then return nil end
    local acts = browse.ActivityDropdown and copyList(browse.ActivityDropdown.selectedValues)
    if (not acts or #acts == 0) and LFGUtil_GetFilteredActivities then
        acts = copyList(LFGUtil_GetFilteredActivities(category))
    end
    return { category = category, filter = 0, preferred = 0, language = nil, crossFaction = false, activities = acts }
end

local DUNGEON_CATEGORY = 2
-- Sem busca anterior (ou a única foi a da lupa): masmorras, todas, como o Looking For Group faz
-- quando nenhuma atividade está marcada.
local function dungeonSearch()
    local acts = LFGUtil_GetFilteredActivities and copyList(LFGUtil_GetFilteredActivities(DUNGEON_CATEGORY))
    return { category = DUNGEON_CATEGORY, filter = 0, preferred = 0, language = nil, crossFaction = false, activities = acts }
end

function NS.GetSearchArgs()
    if NS.lastSearch then return NS.lastSearch end
    local ok, s = NS.Guard(searchFromBlizzardDropdowns)
    -- a janela nativa pode ter ficado na categoria de Missões depois da lupa
    if ok and s and not (NS.Quest and s.category == NS.Quest.CATEGORY) then return s end
    return dungeonSearch()
end

-- O servidor responde "throttled" a buscas muito seguidas (visto no jogo: 3 buscas em ~2 s).
-- O intervalo conta a partir de QUALQUER busca, inclusive a da janela nativa.
local SEARCH_COOLDOWN = 3
local THROTTLE_PAUSE = 6
local SEARCH_TIMEOUT = 10
NS.searchReadyAt = 0
NS.searchStartedAt = 0

local function holdSearch(seconds)
    local untilT = GetTime() + seconds
    if untilT > NS.searchReadyAt then NS.searchReadyAt = untilT end
    C_Timer.After(seconds + 0.05, function() NS.Refresh("cooldown") end)
end
NS.HoldSearch = holdSearch

-- Uma busca que nunca responde não pode deixar o painel preso em "Buscando...".
function NS.MarkSearching()
    NS.searching = true
    NS.status = L["Searching..."]
    local started = GetTime()
    NS.searchStartedAt = started
    holdSearch(SEARCH_COOLDOWN)
    C_Timer.After(SEARCH_TIMEOUT, function()
        if NS.searching and NS.searchStartedAt == started then
            NS.searching = false
            NS.status = L["The search got no answer. Try again."]
            Trace("BUSCA", "sem resposta em %ds", SEARCH_TIMEOUT)
            NS.Refresh("timeout")
        end
    end)
    D.ProbeNativeSearch(SEARCH_TIMEOUT + 2)
    NS.Refresh("search")
end

-- Chamar SOMENTE de dentro de um OnClick (a busca exige clique do jogador).
function NS.SearchAgain()
    if GetTime() < NS.searchReadyAt then
        return false, format(L["wait %d s (the game limits back-to-back searches)"], math.ceil(NS.searchReadyAt - GetTime()))
    end
    if NS.InLockdown() then return false, L["the game's chat restriction is active"] end
    local s = NS.GetSearchArgs()
    if not s then return false, L["search in the Looking For Group window first"] end
    local acts = copyList(s.activities)
    Trace("BUSCA", "botão Buscar de novo: categoria=%s atividades=%s (args de %s)", tostring(s.category),
        D.str(acts), NS.lastSearch and "hook" or "dropdowns")
    NS.addonSearching = true
    local ok = NS.GuardTag("C_LFGList.Search", C_LFGList.Search, s.category, s.filter or 0, s.preferred or 0, s.language,
        s.crossFaction or false, nil, acts)
    NS.addonSearching = false
    if not ok then return false, L["the search failed (see /gf diag)"] end
    if not NS.searching then NS.MarkSearching() end -- com o hook desligado
    NS.resultsFromQuest = false -- buscou masmorras (mesmo sem o hook, o aviso da missão sai)
    if NS.awaitPlayerSearch then
        NS.awaitPlayerSearch = false
        Trace("MASMORRA", "busca dos jogadores para a listagem: atividades=%s", D.str(acts))
    end
    return true
end

-- Seu grupo foi listado pela aba Masmorras: a próxima busca é a dos jogadores dessas masmorras
-- (pedido do Fraga, 27/11). A busca exige outro clique (uma ação protegida por clique), então o
-- botão vira "Buscar jogadores" e pulsa; a lista passa para Jogadores.
function NS.OnDungeonListed(ids)
    local acts = copyList(ids)
    if not acts or #acts == 0 then return end
    NS.listedDungeons = acts
    NS.lastSearch = { category = DUNGEON_CATEGORY, filter = 0, preferred = 0, language = nil, crossFaction = false, activities = acts }
    GrupoFacilDB.filters.mode = "players"
    NS.awaitPlayerSearch = true
    NS.status = L["Your group is listed. Click Search players."]
    NS.Refresh("dungeon-listed")
end

-- A listagem saiu (tirada aqui, no Looking For Group do jogo, ou o grupo acabou).
function NS.OnListingGone(why)
    if not (NS.listedDungeons or NS.awaitPlayerSearch) then return end
    NS.listedDungeons = nil
    NS.awaitPlayerSearch = false
    if NS.status == L["Your group is listed. Click Search players."] then NS.status = nil end
    Trace("MASMORRA", "listagem saiu (%s)", tostring(why))
    NS.Refresh("listing-gone")
end

------------------------------------------------------------------------
-- leitura dos resultados
------------------------------------------------------------------------
NS.entries = {}        -- [resultID] = entry
NS.order = {}          -- resultIDs na ordem que o jogo devolveu
NS.status = nil -- a janela mostra a dica inicial
NS.stale = false

local activityCache = {}   -- [activityID] = { name, maxPlayers, minLevel, maxLevel }
local function num(v)
    if type(v) ~= "number" or isSecret(v) or v <= 0 then return nil end
    return v
end
local function activityInfo(activityID)
    if not activityID or isSecret(activityID) then return "", nil end
    local cached = activityCache[activityID]
    if cached then return cached[1], cached[2], cached[3], cached[4] end
    local info = C_LFGList.GetActivityInfoTable(activityID)
    local name = info and (info.fullName or info.shortName)
    if type(name) ~= "string" or isSecret(name) then return "", nil end
    -- faixa sugerida (no Forever minLevel vem 0; a sugestão é o que a janela mostra)
    activityCache[activityID] = { name, num(info.maxNumPlayers), num(info.minLevelSuggestion), num(info.maxLevelSuggestion) }
    return activityInfo(activityID)
end
NS.ActivityInfo = activityInfo
local function activityName(activityID) return (activityInfo(activityID)) end

local function readPlayer(p, e)
    if type(p) ~= "table" or isSecret(p) then return end
    if canaccesstable and not canaccesstable(p) then return end
    if not isSecret(p.level) and type(p.level) == "number" then e.level = p.level end
    if not isSecret(p.classFilename) and type(p.classFilename) == "string" then e.class = p.classFilename end
    if not isSecret(p.className) and type(p.className) == "string" then e.className = p.className end
    -- No Forever o servidor manda em specName só o nome da classe ("Priest"); aí não é spec.
    if not isSecret(p.specName) and type(p.specName) == "string" and p.specName ~= ""
        and p.specName ~= e.className and lower(p.specName) ~= lower(e.class or "") then
        e.specName = p.specName
    end
    if not isSecret(p.assignedRole) and type(p.assignedRole) == "string" then e.assignedRole = p.assignedRole end
    -- zona: no 1.60.1 só vem para o líder ou o jogador solo
    if not isSecret(p.areaName) and type(p.areaName) == "string" and p.areaName ~= "" then e.zone = p.areaName end
    local r = p.lfgRoles
    if type(r) == "table" and not isSecret(r) then
        e.roles = {
            tank = (not isSecret(r.tank)) and r.tank == true,
            healer = (not isSecret(r.healer)) and r.healer == true,
            dps = (not isSecret(r.dps)) and r.dps == true,
        }
    end
end

------------------------------------------------------------------------
-- amigos, guilda e ignorados (só leitura; nada muda nas listas do jogo)
------------------------------------------------------------------------
-- Uma foto de quem você conhece, feita uma vez por busca (o Battle.net custa caro).
local function bnetCharacterNames()
    local names = {}
    if not (BNGetNumFriends and C_BattleNet and C_BattleNet.GetFriendNumGameAccounts and C_BattleNet.GetFriendGameAccountInfo) then
        return names
    end
    local n = BNGetNumFriends() or 0
    for i = 1, n do
        for j = 1, (C_BattleNet.GetFriendNumGameAccounts(i) or 0) do
            local info = C_BattleNet.GetFriendGameAccountInfo(i, j)
            if type(info) == "table" and info.clientProgram == BNET_CLIENT_WOW
                and (WOW_PROJECT_ID == nil or info.wowProjectID == WOW_PROJECT_ID)
                and type(info.characterName) == "string" and not isSecret(info.characterName) then
                names[lower(info.characterName)] = true
            end
        end
    end
    return names
end

function NS.NewRelationLookup()
    local lk = { inGuild = false, legacy = false, bn = {} }
    -- comparações dentro do pcall: um valor secreto daria erro fora dele
    local ok, v = pcall(function() return IsInGuild ~= nil and IsInGuild() == true end)
    lk.inGuild = ok and v == true
    if C_FriendList and C_FriendList.GetFriendInfo then
        if C_FriendList.IsLegacyFriendSystemEnabled then
            local ok2, l = pcall(function() return C_FriendList.IsLegacyFriendSystemEnabled() == true end)
            lk.legacy = ok2 and l == true
        else
            lk.legacy = true
        end
    end
    local ok3, bn = pcall(bnetCharacterNames)
    if ok3 and type(bn) == "table" then lk.bn = bn end
    return lk
end

local function relationOf(name, lk)
    if not lk or type(name) ~= "string" or isSecret(name) then return nil end
    local short = Ambiguate and Ambiguate(name, "none") or name
    if lk.inGuild and C_GuildInfo and C_GuildInfo.MemberExistsByName then
        local ok, r = pcall(function() return C_GuildInfo.MemberExistsByName(name) == true end)
        if ok and r == true then return "guild" end
    end
    if lk.legacy then
        local ok, r = pcall(function() return C_FriendList.GetFriendInfo(name) ~= nil end)
        if ok and r == true then return "friend" end
    end
    if lk.bn[lower(name)] or lk.bn[lower(short)] then return "friend" end
    return nil
end

local function isIgnored(name)
    if type(name) ~= "string" or isSecret(name) then return false end
    local fn = (C_FriendList and C_FriendList.IsIgnored) or IsIgnored
    if not fn then return false end
    local ok, r = pcall(function() return fn(name) == true end)
    return ok and r == true
end

-- As listas do jogo mudaram (roster da guilda chegou, amigo novo, ignorado novo):
-- refaz amigo/guilda/ignorado nas linhas que já estão na tela, sem nova busca.
local relationsQueued = false
function NS.RefreshRelations()
    if relationsQueued then return end
    relationsQueued = true
    C_Timer.After(0.5, function()
        relationsQueued = false
        if NS.InLockdown() or not next(NS.entries) then return end
        NS.relLookup = NS.NewRelationLookup()
        for _, e in pairs(NS.entries) do
            if e and e.name then
                e.relation = relationOf(e.name, NS.relLookup)
                e.ignored = isIgnored(e.name)
            end
        end
        NS.Refresh("relations")
    end)
end

-- O roster da guilda só chega quando alguém pede; pedimos ao abrir a janela.
function NS.RequestGuildRoster()
    if not (IsInGuild and IsInGuild()) then return end
    if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster)
    elseif GuildRoster then pcall(GuildRoster) end
end

local function readResult(id)
    local info = C_LFGList.GetSearchResultInfo(id)
    if info == nil then return nil, "info nil" end
    if type(info) ~= "table" or isSecret(info) then return nil, "info secreta" end
    if canaccesstable and not canaccesstable(info) then return nil, "info inacessível" end
    if anySecret(info, "numMembers", "hasSelf", "isDelisted", "leaderName", "age", "activityIDs") then return nil, "campo secreto" end
    if info.hasSelf then return nil, "própria listagem" end

    local e = {
        id = id,
        name = info.leaderName,                 -- pode vir nil até o servidor mandar os dados
        key = normName(info.leaderName),
        numMembers = info.numMembers or 0,
        delisted = info.isDelisted == true,
        age = info.age,
    }
    e.solo = e.numMembers <= 1
    -- listagem com missão (o jogo aceita questID na criação): a lupa põe esses grupos no topo
    if type(info.questID) == "number" and not isSecret(info.questID) and info.questID > 0 then e.questID = info.questID end
    if e.name then
        e.relation = relationOf(e.name, NS.relLookup)
        e.ignored = isIgnored(e.name)
    end

    local acts = info.activityIDs
    e.activityIDs = {}
    if type(acts) == "table" and #acts > 0 then
        for i, a in ipairs(acts) do
            if not isSecret(a) and type(a) == "number" then e.activityIDs[#e.activityIDs + 1] = a end
        end
        local first, maxPlayers, minL, maxL = activityInfo(acts[1])
        e.maxPlayers, e.actMin, e.actMax = maxPlayers, minL, maxL
        e.activityName = first
        if #acts == 1 then
            e.activity = first
        else
            e.activity = first ~= "" and format("%s +%d", first, #acts - 1) or format("%d atividades", #acts)
        end
    else
        e.activity = ""
        e.activityName = ""
    end

    if e.solo then
        readPlayer(C_LFGList.GetSearchResultPlayerInfo(id, 1), e)
    else
        readPlayer(C_LFGList.GetSearchResultLeaderInfo(id), e)
        if C_LFGList.GetSearchResultMemberCounts then
            local c = C_LFGList.GetSearchResultMemberCounts(id)
            if type(c) == "table" and not isSecret(c) and not anySecret(c, "TANK", "HEALER", "DAMAGER") then
                e.counts = { tank = c.TANK or 0, healer = c.HEALER or 0, dps = c.DAMAGER or 0 }
                -- vagas reais por role, quando o jogo manda (confirmado no 1.60.1)
                local t, h, d = c.TANK_REMAINING, c.HEALER_REMAINING, c.DAMAGER_REMAINING
                if type(t) == "number" and type(h) == "number" and type(d) == "number"
                    and not isSecret(t) and not isSecret(h) and not isSecret(d) then
                    e.remaining = { tank = t, healer = h, dps = d }
                end
            end
        end
        -- composição: classe, level e role de cada membro
        local members = {}
        for m = 1, math.min(e.numMembers, 40) do
            -- um membro que falha não derruba o grupo (o resto da linha continua válido)
            local okP, p = pcall(C_LFGList.GetSearchResultPlayerInfo, id, m)
            if okP and type(p) == "table" and not isSecret(p) and (not canaccesstable or canaccesstable(p)) then
                local x = {}
                readPlayer(p, x)
                if x.class or x.level then
                    members[#members + 1] = { class = x.class, className = x.className, level = x.level,
                        role = x.assignedRole, leader = (not isSecret(p.isLeader)) and p.isLeader == true }
                end
            end
        end
        if #members > 0 then e.members = members end
    end
    return e
end

local function safeRead(id)
    local ok, e, why = NS.GuardTag("readResult", readResult, id)
    if ok then return e, why end
    return nil, "erro"
end

-- Amostra a forma crua dos dados (para o diagnóstico) dos primeiros resultados.
local function sampleRaw(id)
    local info = C_LFGList.GetSearchResultInfo(id)
    local solo = type(info) == "table" and not isSecret(info) and not isSecret(info.numMembers)
        and (info.numMembers or 0) <= 1
    local player
    if solo then player = C_LFGList.GetSearchResultPlayerInfo(id, 1) else player = C_LFGList.GetSearchResultLeaderInfo(id) end
    local counts = (not solo and C_LFGList.GetSearchResultMemberCounts) and C_LFGList.GetSearchResultMemberCounts(id) or nil
    local extra = {}
    -- cada membro do grupo (zona, role, level), para saber se dá para mostrar onde estão
    if not solo and type(info) == "table" and not isSecret(info) and type(info.numMembers) == "number"
        and not isSecret(info.numMembers) then
        extra.members = {}
        for m = 1, math.min(info.numMembers, 5) do
            -- como em readResult: um membro que falha não pode virar erro do diagnóstico
            local okP, p = pcall(C_LFGList.GetSearchResultPlayerInfo, id, m)
            extra.members[m] = okP and p or ("erro: " .. tostring(p))
        end
    end
    -- a primeira atividade (faixa de level, expectativa de roles)
    local acts = type(info) == "table" and not isSecret(info) and info.activityIDs
    if type(acts) == "table" and not isSecret(acts) and acts[1] and not isSecret(acts[1])
        and C_LFGList.GetActivityInfoTable then
        extra.activity = C_LFGList.GetActivityInfoTable(acts[1])
    end
    if C_LFGListRoles and C_LFGListRoles.GetRoles then
        extra.roles = C_LFGListRoles.GetRoles()
    else
        extra.roles = "C_LFGListRoles ausente"
    end
    D.Sample(id, info, player, counts, extra)
    return solo
end

local wasLockdown = false
local function checkLockdown()
    local now = NS.InLockdown()
    if now ~= wasLockdown then
        wasLockdown = now
        Trace("LOCKDOWN", now and "restrição de chat ATIVA" or "restrição de chat terminou")
    end
    return now
end
NS.CheckLockdown = checkLockdown

NS.updatesSinceRebuild = 0

function NS.RebuildAll(reason)
    if checkLockdown() then
        NS.stale = true
        NS.status = L["Game chat restriction active: list frozen."]
        Trace("RESULTADOS", "não lidos (%s): restrição de chat ativa", tostring(reason))
        return
    end
    local ok, total, results = NS.GuardTag("GetFilteredSearchResults", C_LFGList.GetFilteredSearchResults)
    if not ok or type(results) ~= "table" or isSecret(results) then
        NS.status = L["Could not read the results."]
        Trace("RESULTADOS", "falha ao ler (%s): ok=%s total=%s results=%s", tostring(reason), tostring(ok),
            D.str(total), isSecret(results) and "SECRET" or type(results))
        return
    end
    wipe(NS.entries)
    wipe(NS.order)
    if NS.CloseRowMenu then NS.CloseRowMenu() end -- a linha do menu pode ter mudado
    local okLk, lk = pcall(NS.NewRelationLookup)
    NS.relLookup = okLk and lk or nil
    local read, skipped, secretIds, players, groups = 0, {}, 0, 0, 0
    local sampledSolo, sampledGroups, sampledBad = 0, 0, 0
    for i, id in ipairs(results) do
        if isSecret(id) then
            secretIds = secretIds + 1
        else
            NS.order[#NS.order + 1] = id
            local e, why = safeRead(id)
            NS.entries[id] = e
            if e then
                read = read + 1
                if e.solo then players = players + 1 else groups = groups + 1 end
            else
                skipped[why or "?"] = (skipped[why or "?"] or 0) + 1
            end
            -- amostra até 2 jogadores solo, 3 grupos e 2 resultados que não deu para ler, por busca
            if reason == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then
                local take = false
                if not e then take = sampledBad < 2; if take then sampledBad = sampledBad + 1 end
                elseif e.solo then take = sampledSolo < 2; if take then sampledSolo = sampledSolo + 1 end
                else take = sampledGroups < 3; if take then sampledGroups = sampledGroups + 1 end end
                if take then NS.GuardTag("sampleRaw", sampleRaw, id) end
            end
        end
    end
    NS.stale = false
    NS.status = format(L["%d results in total."], #NS.order)
    NS.lastTotal = (type(total) == "number" and not isSecret(total)) and total or nil
    Trace("RESULTADOS", "%s: total=%s ids=%d lidos=%d (jogadores=%d grupos=%d) descartados=%s idsSecretos=%d updatesAntes=%d",
        tostring(reason), D.str(total), #results, read, players, groups, D.str(skipped), secretIds, NS.updatesSinceRebuild)
    NS.updatesSinceRebuild = 0
end

function NS.UpdateOne(id)
    if isSecret(id) or not NS.entries[id] and not tContains(NS.order, id) then return end
    if checkLockdown() then NS.stale = true return end
    NS.updatesSinceRebuild = NS.updatesSinceRebuild + 1
    NS.entries[id] = safeRead(id)
end

------------------------------------------------------------------------
-- filtros
------------------------------------------------------------------------
local function hasAny(set)
    for _, v in pairs(set) do if v then return true end end
    return false
end

-- Vaga por role. Com as vagas que o jogo manda (TANK_REMAINING etc.), usa elas.
-- Sem elas, estima pelo tamanho da atividade: falta tank se não tem tank; falta healer
-- se não tem healer; cabe dps se há vaga e menos de (tamanho - 2) dps.
local function groupNeeds(e, role)
    local size = e.maxPlayers
    if size and e.numMembers >= size then return false end
    if e.remaining then return (e.remaining[role] or 0) > 0 end
    if not e.counts or not size then return false end
    if role == "tank" then return e.counts.tank == 0 end
    if role == "healer" then return e.counts.healer == 0 end
    if role == "dps" then return e.counts.dps < math.max(1, size - 2) end
    return false
end
NS.GroupNeeds = groupNeeds

-- Um grupo "precisa de você" quando tem vaga para alguma role que você marcou no LFG.
-- Devolve a primeira role que serve (para o texto) ou nil.
function NS.NeedsMe(e, my)
    if not e or e.solo or e.delisted or not my then return nil end
    for _, role in ipairs({ "tank", "healer", "dps" }) do
        if my[role] and groupNeeds(e, role) then return role end
    end
    return nil
end

local function matchesRole(e, role)
    if e.solo then return e.roles and e.roles[role] or false end
    return groupNeeds(e, role)
end

local function matchesActivity(e, set)
    if not e.activityIDs then return false end
    for _, a in ipairs(e.activityIDs) do
        if set[a] then return true end
    end
    return false
end

------------------------------------------------------------------------
-- esconder nesta sessão e bloquear (clique direito numa linha)
------------------------------------------------------------------------
NS.dismissed = {}   -- [key] = nome como apareceu, só até o /reload

-- Escondido pelo jogador: bloqueado, dispensado nesta sessão ou na lista de ignorados do jogo.
function NS.IsHiddenByPlayer(e)
    if not e then return false end
    if e.ignored then return true end
    if e.key and (NS.dismissed[e.key] or (GrupoFacilDB.blocked and GrupoFacilDB.blocked[e.key])) then return true end
    return false
end

function NS.Dismiss(e)
    if not e or not e.key then return end
    NS.dismissed[e.key] = e.name or e.key
    Trace("ESCONDER", "linha escondida nesta sessão")
    NS.Refresh("dismiss")
end

-- Volta a mostrar um escondido nesta sessão (key) ou todos (nil).
function NS.Undismiss(key)
    if key then NS.dismissed[key] = nil else wipe(NS.dismissed) end
    Trace("ESCONDER", key and "linha voltou a aparecer" or "todas as linhas escondidas voltaram")
    NS.Refresh("undismiss")
end

-- Escondidos nesta sessão e bloqueados, em ordem de nome: { key, name, kind = "session" | "blocked" }.
function NS.HiddenList()
    local list = {}
    for k, v in pairs(NS.dismissed) do
        if not (GrupoFacilDB.blocked and GrupoFacilDB.blocked[k]) then
            list[#list + 1] = { key = k, name = type(v) == "string" and v or k, kind = "session" }
        end
    end
    for k, v in pairs(GrupoFacilDB.blocked or {}) do
        list[#list + 1] = { key = k, name = v, kind = "blocked" }
    end
    table.sort(list, function(a, b) return lower(a.name) < lower(b.name) end)
    return list
end

-- Desfaz tudo: escondidos nesta sessão e bloqueados.
function NS.UnhideAll()
    wipe(NS.dismissed)
    NS.Unblock("all")
end

function NS.Block(e)
    if not e or not e.key or not e.name then return end
    GrupoFacilDB.blocked[e.key] = e.name
    local n = 0
    for _ in pairs(GrupoFacilDB.blocked) do n = n + 1 end
    Trace("BLOQUEIO_LISTA", "jogador bloqueado (total %d)", n)
    NS.Print(format(L["%s blocked. Undo it in the options or with /gf unblock."], e.name))
    NS.Refresh("block")
    if NS.RefreshOptions then NS.RefreshOptions() end
end

function NS.BlockedCount()
    local n = 0
    for _ in pairs(GrupoFacilDB.blocked or {}) do n = n + 1 end
    return n
end

-- Desbloqueia um nome (como aparece ou em minúsculas) ou "all". Devolve o nome ou nil.
function NS.Unblock(name)
    local b = GrupoFacilDB.blocked
    if name == "all" then
        wipe(b)
        Trace("BLOQUEIO_LISTA", "lista de bloqueados limpa")
        NS.Refresh("unblock")
        if NS.RefreshOptions then NS.RefreshOptions() end
        return "all"
    end
    local key = normName(name)
    local shown = key and b[key]
    if not shown then
        -- aceita o começo do nome (sem o sobrenome), mas só se for um jogador só
        local prefix = "^" .. lower(name):gsub("%p", "%%%0")
        local found = {}
        for k, v in pairs(b) do
            if lower(v):find(prefix) then found[#found + 1] = k end
        end
        if #found > 1 then
            local names = {}
            for i, k in ipairs(found) do names[i] = b[k] end
            table.sort(names)
            return nil, names
        end
        if found[1] then key, shown = found[1], b[found[1]] end
    end
    if not shown then return nil end
    b[key] = nil
    Trace("BLOQUEIO_LISTA", "jogador desbloqueado (total %d)", NS.BlockedCount())
    NS.Refresh("unblock")
    if NS.RefreshOptions then NS.RefreshOptions() end
    return shown
end

------------------------------------------------------------------------
-- /who do jogador: o jogo bloqueia SendWho vindo de addon (testado pelo autor do LFG Forever),
-- então o addon só abre o chat com o /who escrito; o jogador aperta Enter. A resposta
-- (WHO_LIST_UPDATE) é lida e guardada para mostrar guilda, zona e level no tooltip.
------------------------------------------------------------------------
local WHO_TTL = 30 * 60
NS.whoCache = {}   -- [key] = { guild, zone, level, t }

function NS.PrefillWho(e)
    if not e or not e.name then return end
    local text = '/who "' .. e.name .. '"'
    local open = (ChatFrameUtil and ChatFrameUtil.OpenChat) or ChatFrame_OpenChat
    if not open then NS.Print(text) return end
    local ok = NS.GuardTag("OpenChat(/who)", open, text)
    Trace("WHO", "chat aberto com /who (o jogador envia): ok=%s", tostring(ok))
end

------------------------------------------------------------------------
-- Listas de escolha (menus) e tooltips do addon (Fraga, 26/11: uma lista ficou aberta ao trocar
-- de seção, e um tooltip ficou preso). Regras para TODA lista do addon:
--  * fecha com Esc (UISpecialFrames), ao clicar fora dela e do botão que a abriu,
--    e quando a janela, a aba ou a seção de onde ela saiu muda ou some (NS.CloseMenus);
--  * um tooltip aberto por um quadro do addon some quando esse quadro some.
------------------------------------------------------------------------
local menus = {}
function NS.RegisterMenu(m)
    for _, x in ipairs(menus) do if x == m then return end end
    menus[#menus + 1] = m
    local name = m.GetName and m:GetName()
    if name and UISpecialFrames then tinsert(UISpecialFrames, name) end
end
function NS.CloseMenus(why)
    for _, m in ipairs(menus) do
        if m:IsShown() then
            m:Hide()
            Trace("UI", "lista %s fechada (%s)", tostring(m.GetName and m:GetName()), tostring(why))
        end
    end
end
local mouseWatch = CreateFrame("Frame")
pcall(mouseWatch.RegisterEvent, mouseWatch, "GLOBAL_MOUSE_DOWN") -- pode não existir neste cliente
mouseWatch:SetScript("OnEvent", NS.D.Wrap("menus.GLOBAL_MOUSE_DOWN", function()
    for _, m in ipairs(menus) do
        if m:IsShown() and not m:IsMouseOver() then
            local o = m.owner
            local onOwner = o and o.IsShown and o:IsShown() and o:IsMouseOver()
            if not onOwner then m:Hide() end -- o clique no próprio botão abre/fecha pelo OnClick
        end
    end
end))

-- O dono do tooltip é do addon? (nome GrupoFacil* nele ou num pai; nunca mexe em quadro alheio)
local tipHooked = setmetatable({}, { __mode = "k" })
local function ours(f)
    for _ = 1, 15 do
        if type(f) ~= "table" then return false end
        local okF, forbidden = pcall(function() return f.IsForbidden and f:IsForbidden() end)
        if not okF or forbidden then return false end
        local okN, name = pcall(function() return f.GetName and f:GetName() end)
        if okN and type(name) == "string" and name:find("^GrupoFacil") then return true end
        local okP, parent = pcall(function() return f.GetParent and f:GetParent() end)
        if not okP then return false end
        f = parent
    end
    return false
end
if GameTooltip and hooksecurefunc then
    hooksecurefunc(GameTooltip, "SetOwner", function(tip, owner)
        if tip ~= GameTooltip or not owner or tipHooked[owner] or not owner.HookScript or not ours(owner) then return end
        tipHooked[owner] = true
        owner:HookScript("OnHide", function(self)
            if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
        end)
    end)
end

------------------------------------------------------------------------
-- Indicar a um amigo (plano de adesão do Fraga, 26/11): os grupos por missão só funcionam com
-- mais gente usando o addon. O addon não posta no chat (o Forever restringe mensagens de addon):
-- só põe a frase pronta na caixa do chat, no canal da guilda quando há guilda, e o jogador aperta Enter.
------------------------------------------------------------------------
NS.SHARE_URL = "curseforge.com/wow/addons/grupofacil"

function NS.ShareText()
    return format(L["I use GrupoFacil, a free addon: it finds dungeon and quest groups in Looking For Group, and players who have it find each other. Get it at %s"], NS.SHARE_URL)
end

-- Para onde a frase vai (pedido do Fraga, 26/11): sussurro a um amigo (nome completo, com
-- sobrenome), guilda, grupo, raide, dizer ou um canal numerado (/1, /2...). Só os que valem agora.
local SHARE_PREFIX = { guild = "/g ", party = "/p ", raid = "/ra ", say = "/s " }

function NS.ShareTargets()
    local out = { { key = "whisper", label = L["Whisper a friend"] } }
    if IsInGuild and IsInGuild() then out[#out + 1] = { key = "guild", label = L["Guild"] } end
    if IsInGroup and IsInGroup() then out[#out + 1] = { key = "party", label = L["Group"] } end
    if IsInRaid and IsInRaid() then out[#out + 1] = { key = "raid", label = L["Raid"] } end
    out[#out + 1] = { key = "say", label = L["Say"] }
    -- pcall direto: "x and f()" cortaria os vários valores de volta
    local list = GetChannelList and { pcall(GetChannelList) } or {}
    if list[1] then
        -- GetChannelList devolve id, nome, desativado, id, nome, desativado...
        for i = 2, #list, 3 do
            local id, name, disabled = tonumber(list[i]), list[i + 1], list[i + 2]
            if id and type(name) == "string" and not disabled then
                out[#out + 1] = { key = "ch:" .. id, label = format("/%d %s", id, name) }
            end
        end
    end
    return out
end

local function shareDB()
    local db = GrupoFacilDB
    if not db then return {} end
    if type(db.share) ~= "table" then db.share = {} end
    return db.share
end

-- O alvo escolhido, se ainda vale (saiu da guilda, do grupo, do canal: cai para guilda ou dizer).
function NS.ShareTarget()
    local want = shareDB().target
    local targets = NS.ShareTargets()
    for _, t in ipairs(targets) do if t.key == want then return t end end
    for _, t in ipairs(targets) do if t.key == "guild" then return t end end
    for _, t in ipairs(targets) do if t.key == "say" then return t end end
    return targets[1]
end

function NS.SetShareTarget(key)
    shareDB().target = key
    Trace("SHARE", "destino da indicação: %s", tostring(key))
end

-- from: de onde veio o clique (diagnóstico). friend: nome completo do personagem, para o sussurro.
function NS.RecommendAddon(from, friend)
    local text = NS.ShareText()
    local target = NS.ShareTarget()
    local key = target and target.key or "say"
    if friend and friend:gsub("%s", "") ~= "" then key = "whisper" end
    local ok
    if key == "whisper" then
        friend = friend and friend:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ") or ""
        if friend == "" then
            NS.Print(L["type your friend's full character name first (name and surname)."])
            return false
        end
        -- o mesmo caminho do sussurro ao líder: o jogo trata o nome com sobrenome
        if ChatFrameUtil and ChatFrameUtil.SendTellWithMessage then
            ok = NS.GuardTag("SendTellWithMessage(indicar)", ChatFrameUtil.SendTellWithMessage, friend, text)
        else
            local open = (ChatFrameUtil and ChatFrameUtil.OpenChat) or ChatFrame_OpenChat
            if not open then NS.Print(text) return false end
            ok = NS.GuardTag("OpenChat(indicar)", open, "/w " .. friend .. " " .. text)
        end
    else
        local prefix = SHARE_PREFIX[key] or (key:match("^ch:(%d+)$") and ("/" .. key:match("^ch:(%d+)$") .. " ")) or ""
        local open = (ChatFrameUtil and ChatFrameUtil.OpenChat) or ChatFrame_OpenChat
        if not open then NS.Print(text) return false end
        ok = NS.GuardTag("OpenChat(indicar)", open, prefix .. text)
    end
    Trace("SHARE", "frase de indicação na caixa do chat (%s, destino=%s): ok=%s", tostring(from), key, tostring(ok))
    return ok
end

function NS.WhoInfo(e)
    local c = e and e.key and NS.whoCache[e.key]
    if c and time() - c.t <= WHO_TTL then return c end
    return nil
end

function NS.OnWhoList()
    local fl = C_FriendList
    if not (fl and fl.GetNumWhoResults and fl.GetWhoInfo) then return end
    local okN, n = pcall(fl.GetNumWhoResults)
    if not okN or type(n) ~= "number" or isSecret(n) then return end
    local got = 0
    for i = 1, math.min(n, 50) do
        local ok, info = pcall(fl.GetWhoInfo, i)
        if ok and type(info) == "table" and not isSecret(info) then
            local key = normName(info.fullName)
            if key then
                local guild = info.fullGuildName
                if isSecret(guild) or type(guild) ~= "string" then guild = nil end
                local zone = info.area
                if isSecret(zone) or type(zone) ~= "string" or zone == "" then zone = nil end
                local level = info.level
                if isSecret(level) or type(level) ~= "number" then level = nil end
                NS.whoCache[key] = { guild = guild, zone = zone, level = level, t = time() }
                got = got + 1
            end
        end
    end
    Trace("WHO", "resposta do /who: %d resultado(s), %d guardado(s)", n, got)
    if got > 0 then NS.Refresh("who") end
end

-- skipRoles: ignora o filtro de role (usado para contar quantos passariam em cada role).
-- skipHidden: ignora o que o jogador escondeu (para contar quantos foram escondidos).
-- skipActs: ignora o filtro de masmorra (para contar quantos cada masmorra mostraria).
function NS.Matches(e, f, skipRoles, skipHidden, skipActs)
    if not e then return false end
    if not skipHidden and NS.IsHiddenByPlayer(e) then return false end
    if f.hideDelisted and e.delisted then return false end
    if f.mode == "players" and not e.solo then return false end
    if f.mode == "groups" and e.solo then return false end

    if f.minLevel or f.maxLevel then
        if not e.level then return false end
        if f.minLevel and e.level < f.minLevel then return false end
        if f.maxLevel and e.level > f.maxLevel then return false end
    end

    if hasAny(f.classes) then
        if not e.class or not f.classes[e.class] then return false end
    end

    if not skipActs and f.activities and hasAny(f.activities) and not matchesActivity(e, f.activities) then return false end

    if not skipRoles and hasAny(f.roles) then
        local ok = false
        for role, on in pairs(f.roles) do
            if on and matchesRole(e, role) then ok = true end
        end
        if not ok then return false end
    end
    return true
end

-- Quantos resultados passam nos outros filtros e servem para cada role.
function NS.RoleCounts()
    local f = GrupoFacilDB.filters
    local c = { tank = 0, healer = 0, dps = 0 }
    for _, id in ipairs(NS.order) do
        local e = NS.entries[id]
        if NS.Matches(e, f, true) then
            for role in pairs(c) do
                if matchesRole(e, role) then c[role] = c[role] + 1 end
            end
        end
    end
    return c
end

-- Dungeons presentes nos resultados atuais (para a lista do filtro), da mais baixa à mais alta.
function NS.ActivitiesPresent()
    local seen, list = {}, {}
    local f = GrupoFacilDB.filters
    for _, id in ipairs(NS.order) do
        local e = NS.entries[id]
        -- a contagem segue os mesmos filtros da lista (menos a própria masmorra)
        if e and e.activityIDs and NS.Matches(e, f, false, false, true) then
            for _, a in ipairs(e.activityIDs) do
                if not seen[a] then
                    local name, _, minL, maxL = activityInfo(a)
                    if name and name ~= "" then
                        seen[a] = { id = a, name = name, min = minL, max = maxL, count = 0 }
                        list[#list + 1] = seen[a]
                    end
                end
                if seen[a] then seen[a].count = seen[a].count + 1 end
            end
        end
    end
    -- filtros já marcados continuam na lista mesmo sem resultados agora
    for a, on in pairs(GrupoFacilDB.filters.activities or {}) do
        if on and not seen[a] then
            local name, _, minL, maxL = activityInfo(a)
            if name and name ~= "" then
                seen[a] = { id = a, name = name, min = minL, max = maxL, count = 0 }
                list[#list + 1] = seen[a]
            end
        end
    end
    table.sort(list, function(x, y)
        if (x.min or 99) ~= (y.min or 99) then return (x.min or 99) < (y.min or 99) end
        return x.name < y.name
    end)
    return list
end

function NS.Visible()
    local f = GrupoFacilDB.filters
    local list = {}
    local my = NS.MyRoles()
    local hidden = 0
    for _, id in ipairs(NS.order) do
        local e = NS.entries[id]
        if NS.Matches(e, f) then
            e.needsMe = NS.NeedsMe(e, my)
            list[#list + 1] = e
        elseif e and NS.IsHiddenByPlayer(e) and NS.Matches(e, f, false, true) then
            hidden = hidden + 1 -- só conta quem apareceria com os filtros atuais
        end
    end
    NS.hiddenCount = hidden
    local sort = f.sort
    table.sort(list, function(a, b)
        -- amigos e guilda primeiro, em qualquer ordem
        if (a.relation ~= nil) ~= (b.relation ~= nil) then return a.relation ~= nil end
        if sort == "age" then
            if (a.age or 1e9) ~= (b.age or 1e9) then return (a.age or 1e9) < (b.age or 1e9) end
        elseif sort ~= "name" then
            if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
        end
        if (a.key or "~") ~= (b.key or "~") then return (a.key or "~") < (b.key or "~") end
        -- desempate fixo: as linhas não trocam de lugar a cada atualização
        return (a.id or 0) < (b.id or 0)
    end)
    return list
end

------------------------------------------------------------------------
-- ações: convidar, sussurrar, pedir vaga
------------------------------------------------------------------------
function NS.CanInvite(e)
    if not e or not e.solo or e.delisted or not e.name then return false end
    if not IsInGroup() then return true end
    return UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")
end

function NS.Invite(e)
    if not NS.CanInvite(e) then return end
    if NS.InLockdown() then NS.Print(L["game chat restriction active; invite blocked."]) return end
    local fn = (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
    local ok = NS.GuardTag("InviteUnit", fn, e.name)
    Trace("CONVITE", "convite a jogador lvl %s %s: ok=%s", tostring(e.level), tostring(e.class), tostring(ok))
end

function NS.OpenWhisper(e, text)
    if not e or not e.name then return end
    local how, ok
    if text and ChatFrameUtil and ChatFrameUtil.SendTellWithMessage then
        how = "SendTellWithMessage"
        ok = NS.GuardTag(how, ChatFrameUtil.SendTellWithMessage, e.name, text)
    elseif ChatFrameUtil and ChatFrameUtil.SendTell then
        how = "SendTell"
        ok = NS.GuardTag(how, ChatFrameUtil.SendTell, e.name)
    elseif ChatFrame_SendTell then
        how = "ChatFrame_SendTell"
        ok = NS.GuardTag(how, ChatFrame_SendTell, e.name)
    else
        how = "nenhuma função de chat"
    end
    Trace("CHAT", "abrir sussurro via %s: ok=%s", how, tostring(ok))
end

------------------------------------------------------------------------
-- pedir vaga com o grupo junto (pedido do Fraga, 29/11/2026)
------------------------------------------------------------------------
-- O Looking For Group do Forever é o do Classic Era: grupo listado só tem "Enviar mensagem", não há
-- inscrição levando o grupo (como no Retail), e o jogo não convida quem já está num grupo. Então o
-- líder pede a vaga para todos; quando o outro líder aceita, cada um sai do grupo e ele convida
-- todos (protocolo W/G/M/X/F em Quest.lua).
NS.PARTY_MAX = 5

local CLASS_WORD = { WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue", PRIEST = "Priest",
    SHAMAN = "Shaman", MAGE = "Mage", WARLOCK = "Warlock", DRUID = "Druid", DEATHKNIGHT = "Death Knight", MONK = "Monk" }

-- "Nome Sobrenome" de uma unidade (o Forever dá o sobrenome no 2º valor de UnitName)
function NS.UnitFullName(unit)
    local ok, n, s = pcall(UnitName, unit)
    if not ok or type(n) ~= "string" or isSecret(n) or n == "" then return nil end
    if type(s) == "string" and not isSecret(s) and s ~= "" then return n .. " " .. s end
    return n
end

local function inRaid() return IsInRaid and IsInRaid() == true end

-- Os outros membros do seu grupo: { name, class, level }. Vazio sem grupo ou em raide.
function NS.PartyMembers()
    local out = {}
    if not IsInGroup() or inRaid() then return out end
    for i = 1, NS.PARTY_MAX - 1 do
        local u = "party" .. i
        local name = NS.UnitFullName(u)
        if name then
            local _, class = UnitClass(u)
            if type(class) ~= "string" or isSecret(class) then class = nil end
            out[#out + 1] = { name = name, class = class, level = num(UnitLevel(u)) }
        end
    end
    return out
end

-- Quantos vocês são (você + o grupo).
function NS.PartySize()
    if not IsInGroup() then return 1 end
    local n = GetNumGroupMembers and GetNumGroupMembers() or 1
    if type(n) ~= "number" or isSecret(n) then return 1 + #NS.PartyMembers() end
    return math.max(1, n)
end

-- O líder do seu grupo (nome completo), ou nil se é você ou não há grupo.
function NS.PartyLeaderName()
    if not IsInGroup() or UnitIsGroupLeader("player") then return nil end
    for i = 1, NS.PARTY_MAX - 1 do
        local u = "party" .. i
        local ok, lead = pcall(UnitIsGroupLeader, u)
        if ok and lead == true then return NS.UnitFullName(u) end
    end
    return nil
end

-- Dá para pedir vaga para o grupo todo? Só o líder, e só se o grupo tem lugar para todos.
function NS.CanAskAsGroup(e)
    if not IsInGroup() then return true end
    if inRaid() then return false, L["you are in a raid group"] end
    if not UnitIsGroupLeader("player") then return false, L["only your group leader can ask for the whole group"] end
    local n = NS.PartySize()
    local cap = (e and e.maxPlayers) or NS.PARTY_MAX
    if ((e and e.numMembers) or 1) + n > cap then return false, format(L["the group has no room for the %d of you"], n) end
    return true
end

-- "We are 2: me and Nome Sobrenome (Warrior). ..." para o sussurro (em inglês, como a mensagem padrão)
function NS.PartyText()
    if not IsInGroup() then return "" end
    local list = {}
    for _, m in ipairs(NS.PartyMembers()) do
        local cls = m.class and CLASS_WORD[m.class]
        list[#list + 1] = cls and format("%s (%s)", m.name, cls) or m.name
    end
    if #list == 0 then return "" end
    return format("We are %d: me and %s. Reply and we leave our group so you can invite us.", #list + 1, table.concat(list, ", "))
end

local SEND_INTERVAL = 3          -- segundos entre dois pedidos de vaga quaisquer
local RESEND_BLOCK = 300         -- segundos antes de pedir de novo ao mesmo líder
NS.sendReadyAt = 0
NS.pending = {}                  -- [key] = GetTime() do envio, até o jogo confirmar
NS.sent = {}                     -- [key] = time() da confirmação

function NS.CanAskToJoin(e)
    if not e or e.solo or e.delisted or not e.name or not e.key then return false, L["no leader data yet"] end
    local okGroup, whyGroup = NS.CanAskAsGroup(e)
    if not okGroup then return false, whyGroup end
    if NS.InLockdown() then return false, L["the game's chat restriction is active"] end
    local sentAt = NS.sent[e.key]
    if sentAt and time() - sentAt < RESEND_BLOCK then return false, L["already sent recently"] end
    return true
end

-- text: texto pronto (a janela de missões manda o pedido com o nome da missão)
-- quest (opcional): { id, title } da missão, para o pedido do grupo todo
function NS.AskToJoin(e, text, quest)
    local ok, why = NS.CanAskToJoin(e)
    if not ok then
        NS.Print(format(L["not sent: %s."], why))
        Trace("PEDIDO", "bloqueado pelo addon: %s", why)
        return
    end
    if GetTime() < NS.sendReadyAt then NS.Print(L["wait a few seconds between requests."]) return end
    text = text or NS.BuildMessage(e)
    if #text > 255 then text = text:sub(1, 255) end
    NS.sendReadyAt = GetTime() + SEND_INTERVAL
    -- em grupo: avisa o seu grupo e manda também o pedido em silêncio (quem tem o GrupoFacil troca sozinho)
    if IsInGroup() and NS.Quest and NS.Quest.ArmPartyAsk then
        NS.Quest.ArmPartyAsk(e, quest and quest.id or 0, (quest and quest.title) or e.activityName, true)
    end
    if GrupoFacilDB.sendMode == "preencher" then
        Trace("PEDIDO", "modo preencher, grupo de %d", e.numMembers)
        NS.OpenWhisper(e, text)
        return
    end
    local useC = C_ChatInfo and C_ChatInfo.SendChatMessage
    local send = useC or SendChatMessage
    local key = e.key
    NS.pending[key] = GetTime()
    local sent = NS.GuardTag("SendChatMessage", send, text, "WHISPER", nil, e.name)
    Trace("PEDIDO", "sussurro via %s, grupo de %d, %d caracteres: chamada ok=%s",
        useC and "C_ChatInfo.SendChatMessage" or "SendChatMessage", e.numMembers, #text, tostring(sent))
    -- Sem confirmação do jogo em 5 s: provável bloqueio silencioso ou líder offline.
    C_Timer.After(5, function()
        if NS.pending[key] then
            NS.pending[key] = nil
            Trace("PEDIDO", "SEM confirmação do jogo em 5s (bloqueio silencioso ou jogador offline)")
            NS.Print(L["the game did not confirm the request was sent. See /gf diag."])
            NS.Refresh("whisper-timeout")
        end
    end)
end

-- O jogo confirma o sussurro enviado com CHAT_MSG_WHISPER_INFORM.
function NS.OnWhisperInform(target)
    local key = normName(target)
    if not key or not NS.pending[key] then return end
    NS.pending[key] = nil
    NS.sent[key] = time()
    Trace("PEDIDO", "confirmado pelo jogo (CHAT_MSG_WHISPER_INFORM)")
    NS.Print(format(L["request sent to %s."], target))
end

------------------------------------------------------------------------
-- eventos
------------------------------------------------------------------------
local renderQueued = false
function NS.Refresh(reason)
    if renderQueued then return end
    renderQueued = true
    C_Timer.After(0.1, function()
        renderQueued = false
        if NS.Render then NS.GuardTag("Render", NS.Render) end
    end)
end

local function hookBlizzardLFG()
    if NS.hookedBlizzard or not _G.LFGParentFrame then return end
    NS.hookedBlizzard = true
    -- Só mostra/esconde o frame do addon; nada é chamado ou escrito no frame da Blizzard.
    _G.LFGParentFrame:HookScript("OnShow", D.Wrap("LFGParentFrame.OnShow", function()
        Trace("JANELA", "Looking For Group aberto")
        if GrupoFacilDB.autoOpen and NS.ShowPanel then NS.ShowPanel(true) end
    end))
    _G.LFGParentFrame:HookScript("OnHide", D.Wrap("LFGParentFrame.OnHide", function()
        if NS.HidePanelIfDocked then NS.HidePanelIfDocked() end
    end))
    Trace("HOOK", "LFGParentFrame OnShow/OnHide instalados; taint=%s", D.str(D.TaintReport()))
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("LFG_LIST_SEARCH_RESULTS_RECEIVED")
ev:RegisterEvent("LFG_LIST_SEARCH_RESULT_UPDATED")
ev:RegisterEvent("LFG_LIST_SEARCH_FAILED")
ev:RegisterEvent("GROUP_ROSTER_UPDATE")
ev:RegisterEvent("CHAT_MSG_WHISPER_INFORM")
ev:RegisterEvent("CHAT_MSG_SYSTEM")
ev:RegisterEvent("TRAIT_CONFIG_UPDATED")
ev:RegisterEvent("PLAYER_LEVEL_UP")
ev:RegisterEvent("ADDON_ACTION_BLOCKED")
ev:RegisterEvent("ADDON_ACTION_FORBIDDEN")
-- listas do jogo mudaram: refaz amigo/guilda/ignorado nas linhas atuais
for _, evName in ipairs({ "GUILD_ROSTER_UPDATE", "FRIENDLIST_UPDATE", "IGNORELIST_UPDATE", "BN_FRIEND_INFO_CHANGED", "WHO_LIST_UPDATE" }) do
    pcall(ev.RegisterEvent, ev, evName)
end
-- suas roles mudaram: refaz o destaque (se o evento não existir, o destaque só muda no próximo desenho)
if not pcall(ev.RegisterEvent, ev, "LFG_LIST_ROLE_UPDATE") then Trace("CARGA", "evento LFG_LIST_ROLE_UPDATE indisponível") end

local function onEvent(_, event, ...)
    if event == "ADDON_LOADED" then
        local name = ...
        if name == ADDON then
            GrupoFacilDB = GrupoFacilDB or {}
            GrupoFacilCharDB = GrupoFacilCharDB or {}
            copyDefaults(GrupoFacilDB, DEFAULTS)
            -- 0.1/0.2 gravavam o padrão em português; quem não personalizou passa ao padrão em inglês.
            if GrupoFacilDB.template == OLD_PT_DEFAULT then GrupoFacilDB.template = nil end
            D.Init()
            -- Captura os argumentos de cada busca (a nativa ou a do addon) sem alterar a chamada.
            -- /gf hook off desliga este hook (vale após /reload); aí o addon só lê os dropdowns.
            if GrupoFacilDB.hookSearch ~= false and C_LFGList and C_LFGList.Search then
                local ok = NS.GuardTag("hooksecurefunc(C_LFGList.Search)", hooksecurefunc, C_LFGList, "Search",
                    D.Wrap("hook C_LFGList.Search", function(...)
                        rememberSearch(...)
                        NS.MarkSearching()
                    end))
                Trace("HOOK", "hook em C_LFGList.Search: ok=%s", tostring(ok))
            else
                Trace("HOOK", "hook em C_LFGList.Search DESLIGADO (/gf hook)")
            end
            if NS.BuildUI then NS.GuardTag("BuildUI", NS.BuildUI) end
            if NS.BuildOptions then NS.GuardTag("BuildOptions", NS.BuildOptions) end
            if NS.BuildMinimapButton then NS.GuardTag("BuildMinimapButton", NS.BuildMinimapButton) end
            -- canal de bug report (BugReport.lua); db.bugs e db.inbox nunca são apagados aqui
            if NS.InitBugReports then NS.GuardTag("InitBugReports", NS.InitBugReports) end
        elseif name == "Blizzard_GroupFinder_VanillaStyle" then
            Trace("CARGA", "Blizzard_GroupFinder_VanillaStyle carregado")
            hookBlizzardLFG()
        end
    elseif event == "PLAYER_LOGIN" then
        if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("Blizzard_GroupFinder_VanillaStyle") then
            hookBlizzardLFG()
        end
        -- Retrato do ambiente alguns segundos depois do login (talentos já carregados).
        C_Timer.After(5, D.Wrap("snapshot", function() D.Snapshot("login") end))
    elseif event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then
        NS.searching = false
        NS.RebuildAll(event)
        NS.Refresh(event)
    elseif event == "LFG_LIST_SEARCH_RESULT_UPDATED" then
        local id = ...
        NS.UpdateOne(id)
        NS.Refresh(event)
    elseif event == "LFG_LIST_SEARCH_FAILED" then
        NS.searching = false
        local reason = ...
        if reason == "throttled" then
            -- A lista anterior continua na tela; só a busca nova foi recusada.
            holdSearch(THROTTLE_PAUSE)
            NS.status = format(L["Too many searches in a row; the game refused. Wait %d s."], THROTTLE_PAUSE)
        else
            NS.status = L["The search failed"] .. ((reason and not isSecret(reason)) and (": " .. tostring(reason)) or ".")
        end
        Trace("BUSCA", "LFG_LIST_SEARCH_FAILED reason=%s", D.str(reason))
        NS.Refresh(event)
    elseif event == "GROUP_ROSTER_UPDATE" then
        NS.Refresh(event)
    elseif event == "CHAT_MSG_WHISPER_INFORM" then
        local _, target = ...
        if not isSecret(target) then NS.OnWhisperInform(target) end
        NS.Refresh(event)
    elseif event == "CHAT_MSG_SYSTEM" then
        -- "Nenhum jogador chamado X": libera o pendente para não ficar marcado.
        local msg = ...
        if isSecret(msg) or type(msg) ~= "string" or not ERR_CHAT_PLAYER_NOT_FOUND_S then return end
        for key in pairs(NS.pending) do
            if msg:lower():find(key, 1, true) then
                NS.pending[key] = nil
                Trace("PEDIDO", "jogo respondeu que o jogador não está online")
            end
        end
    elseif event == "LFG_LIST_ROLE_UPDATE" then
        NS.Refresh(event)
    elseif event == "WHO_LIST_UPDATE" then
        NS.OnWhoList()
    elseif event == "GUILD_ROSTER_UPDATE" or event == "FRIENDLIST_UPDATE" or event == "IGNORELIST_UPDATE"
        or event == "BN_FRIEND_INFO_CHANGED" then
        NS.RefreshRelations()
    elseif event == "TRAIT_CONFIG_UPDATED" or event == "PLAYER_LEVEL_UP" then
        NS.InvalidateSpec()
        NS.Refresh(event)
    elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        -- Registra de qualquer addon: ajuda a ver taint vindo de outro addon no LFG.
        local who, fn = ...
        Trace("BLOQUEIO", "%s: addon=%s função=%s", event, D.str(who), D.str(fn))
        if who == ADDON then D.OnError(event .. ": " .. tostring(fn)) end
    elseif event == "LUA_WARNING" then
        local _, text = ...
        if type(text) == "string" and not isSecret(text) and text:find(ADDON, 1, true) then
            Trace("LUA_WARNING", text)
        end
    end
end

ev:SetScript("OnEvent", function(self, event, ...)
    D.Call(event, onEvent, self, event, ...)
end)
pcall(ev.RegisterEvent, ev, "LUA_WARNING") -- pode não existir neste cliente

------------------------------------------------------------------------
-- comandos (nomes em inglês; os antigos em português continuam valendo)
------------------------------------------------------------------------
local HELP = {
    "/gf - open or close the window",
    "/gf options - open the options (also in Options > AddOns > GrupoFacil)",
    "/gf tour - show the quick tour of the window",
    "/gf lang en | pt | es | mx | de | fr - addon language (reloads the UI)",
    "/gf msg - show the join request text and how it goes out now",
    "/gf msg <text> - change the text; use {class} {spec} {level} {name} {role} {activity}",
    "/gf msg default - back to the default text (English)",
    "/gf spec <name> | /gf spec auto - set or detect this character's spec",
    "/gf class <name> | /gf class auto - set or detect the class name",
    "/gf mode direct | prefill - send the whisper or only open the chat with the text",
    "/gf auto on | off - open together with Looking For Group",
    "/gf dock - attach the window next to Looking For Group again",
    "/gf minimap on | off - show or hide the minimap button",
    "/gf hook on | off - capture the native search (turn off if the native search gets stuck; applies after /reload)",
    "/gf blocked - list blocked players; /gf unblock <name> | all - unblock",
    "/gf diag - error and trace summary; /gf diag snap - save a snapshot now; /gf diag clear",
    "/gf bug - report a problem to the author (window); /gf bug <text> - report right away; /gf bug list - your reports",
    "/gf bug link - link to the comments on CurseForge (for other rulesets or factions)",
    "/gf news - what's new in this version",
    "/gf version - your version and the newest one seen among players with GrupoFacil",
    "/gf quests - quest groups window (or click the magnifier next to a quest)",
    "/gf share - put a ready message recommending GrupoFacil in the chat box (you press Enter); /gf share <name> - whisper it to a friend",
    "/gf debug on | off - show the trace in chat as it happens",
    "/gf debug demo | demo off - fake quest groups to try the Quests tab alone (nothing goes to the game)",
    "/gf debug ping [name] - test the silent message: to yourself, or to a friend who has this version",
}

local ALIAS = {
    opcoes = "options", ["opções"] = "options", config = "options",
    tutorial = "tour", ajuda = "help",
    classe = "class", modo = "mode", minimapa = "minimap", encaixar = "dock", erros = "diag", idioma = "lang", language = "lang",
    bloqueados = "blocked", desbloquear = "unblock",
    report = "bug", reportar = "bug", problema = "bug", reports = "bugs",
    missoes = "quests", ["missões"] = "quests", quest = "quests", misiones = "quests", quetes = "quests", ["quêtes"] = "quests",
    indicar = "share", recomendar = "share", recommend = "share", compartilhar = "share", invitar = "share", empfehlen = "share", partager = "share",
    versao = "version", ["versão"] = "version", ver = "version", ["versión"] = "version", version = "version",
    novidades = "news", whatsnew = "news", notes = "news", changelog = "news", novedades = "news", neuigkeiten = "news", ["nouveautés"] = "news",
}
local ON_OFF = function(v) return v and L["on"] or L["off"] end

SLASH_GRUPOFACIL1 = "/gf"
SLASH_GRUPOFACIL2 = "/grupofacil"
SlashCmdList.GRUPOFACIL = function(input)
    input = input or ""
    local cmd, rest = input:match("^%s*(%S*)%s*(.-)%s*$")
    cmd = lower(cmd or "")
    cmd = ALIAS[cmd] or cmd
    local l = lower(rest or "")
    local db, char = GrupoFacilDB, GrupoFacilCharDB
    if cmd == "" then
        if NS.TogglePanel then NS.TogglePanel() end
    elseif cmd == "options" then
        local SEC = { general = "general", geral = "general", messages = "messages", mensagens = "messages", msg = "messages",
            quests = "quests", missoes = "quests", ["missões"] = "quests", invite = "invite", convide = "invite", share = "invite",
            help = "help", ajuda = "help" }
        if NS.OpenOptions then NS.OpenOptions(SEC[l]) end
    elseif cmd == "tour" then
        if NS.StartTour then NS.StartTour() end
    elseif cmd == "quests" then
        if NS.ToggleQuestWindow then NS.ToggleQuestWindow() end
    elseif cmd == "share" then
        -- /gf share <nome sobrenome> sussurra a frase para esse amigo
        NS.RecommendAddon("/gf share", rest ~= "" and rest or nil)
    elseif cmd == "news" then
        if NS.OpenNews then NS.OpenNews("/gf news") end
    elseif cmd == "version" then
        if NS.Update then NS.Update.Status() end
    elseif cmd == "lang" then
        if l == "" or not NS.SetLanguage(l) then -- recarrega a interface quando troca
            NS.Print(format(L["language: %s (use /gf lang followed by en, pt, es, mx, de or fr)"], NS.LanguageName(NS.Language())))
        end
    elseif cmd == "msg" then
        if rest == "" then
            local t, custom = NS.GetTemplate()
            NS.Print((custom and L["text (custom): %s"] or L["text (English default): %s"]):format(t))
            NS.Print(format(L["goes out as: %s"], NS.BuildMessage()))
        elseif l == "padrao" or l == "padrão" or l == "default" then
            NS.SetTemplate(nil)
            NS.Print(format(L["default text (English): %s"], NS.BuildMessage()))
        else
            NS.SetTemplate(rest)
            NS.Print(format(L["new text: %s"], NS.BuildMessage()))
        end
    elseif cmd == "spec" or cmd == "class" then
        local key = (cmd == "spec") and "spec" or "classe" -- chave salva por personagem
        if rest == "" or l == "auto" then char[key] = nil else char[key] = rest end
        NS.InvalidateSpec()
        -- if/else: com "and/or", spec nil (sem pontos) caía no nome da classe
        local v
        if cmd == "spec" then v = NS.PlayerSpec() else v = NS.PlayerClass() end
        NS.Print(format("%s: %s", cmd, tostring(v or L["(no talent points)"])))
    elseif cmd == "mode" then
        if l == "direct" or l == "direto" then db.sendMode = "direto"
        elseif l == "prefill" or l == "preencher" then db.sendMode = "preencher" end
        NS.Print(format(L["send mode: %s"], db.sendMode == "preencher" and L["prefill"] or L["direct"]))
    elseif cmd == "auto" then
        db.autoOpen = (l ~= "off")
        NS.Print(format(L["open together with Looking For Group: %s"], ON_OFF(db.autoOpen)))
    elseif cmd == "minimap" then
        if l == "on" or l == "off" then NS.SetMinimapButtonShown(l == "on") end
        NS.Print(format(L["minimap button: %s"], ON_OFF(NS.IsMinimapButtonShown())))
    elseif cmd == "dock" then
        db.docked = true
        if NS.Dock then NS.Dock() end
    elseif cmd == "hook" then
        if l == "on" or l == "off" then
            db.hookSearch = (l == "on")
            NS.Print(format(L["search hook %s; applies after /reload."], ON_OFF(db.hookSearch)))
        else
            NS.Print(format(L["search hook: %s"], ON_OFF(db.hookSearch ~= false)))
        end
    elseif cmd == "blocked" then
        local names = {}
        for _, v in pairs(db.blocked) do names[#names + 1] = v end
        table.sort(names)
        if #names == 0 then NS.Print(L["no blocked players."])
        else NS.Print(format(L["blocked players: %s"], table.concat(names, ", "))) end
    elseif cmd == "unblock" then
        if rest == "" then
            NS.Print(L["/gf blocked - list blocked players; /gf unblock <name> | all - unblock"])
        elseif l == "all" or l == "todos" then
            NS.Unblock("all")
            NS.Print(L["blocked list cleared."])
        else
            local who, several = NS.Unblock(rest)
            if who then NS.Print(format(L["%s unblocked."], who))
            elseif several then NS.Print(format(L["more than one blocked player matches; type the full name: %s"], table.concat(several, ", ")))
            else NS.Print(format(L["not in the blocked list: %s"], rest)) end
        end
    elseif cmd == "diag" then
        if l == "limpar" or l == "clear" then
            D.Clear()
            NS.Print(L["diagnostics cleared."])
        elseif l == "snap" then
            D.Snapshot("manual")
            Trace("SNAP", "retrato manual; estado=%s", D.str(D.State()))
            NS.Print(L["snapshot saved. /reload to write it to disk."])
        else
            D.PrintSummary()
        end
    elseif cmd == "bug" or cmd == "bugs" then
        if NS.BugCommand then NS.BugCommand(cmd, rest) end
    elseif cmd == "debug" then
        local sub = l:match("^(%S*)")
        if sub == "demo" or sub == "demonstracao" or sub == "demonstração" then
            local Q = NS.Quest
            if l:match("%s(%S+)$") == "off" then
                Q.StopDemo()
                NS.Print(L["demo off."])
            else
                local ok, why = Q.StartDemo()
                if not ok then NS.Print(why) return end
                NS.Print(L["demo on: fake players in the Quests tab, nothing goes to the game. /gf debug demo off to leave."])
                if NS.ShowQuestWindow then NS.ShowQuestWindow(true) end
                if NS.QuestPick then NS.QuestPick(false) end
                if NS.RefreshQuest then NS.RefreshQuest("demo") end
            end
        elseif sub == "ping" or sub == "selftest" then
            NS.Quest.Ping((rest or ""):match("^%S+%s+(.+)$"))
        else
            db.debug = (l == "on")
            NS.Print(format(L["debug: %s"], db.debug and L["on (trace in chat)"] or L["off"]))
        end
    else
        for _, line in ipairs(HELP) do print(L[line]) end
        if NS.bugAdmin then print(L["/gf bugs - bug report inbox (author only); /gf bugs fix <id> [note]; /gf bugs flush"]) end
    end
end
SlashCmdList.GRUPOFACIL = D.Wrap("/gf", SlashCmdList.GRUPOFACIL)
