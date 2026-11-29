-- Listar o grupo para masmorras pela aba Masmorras (pedido do Fraga, 27/11): escolher até 3 masmorras,
-- listar com um clique (CreateListing com os campos do botão do jogo, sem missão nem descrição) e, no
-- clique seguinte, buscar os jogadores dessas masmorras. Nada da janela do jogo é tocado.
local T = require("t")
local H = require("helpers")
local describe, it = T.describe, T.it

local function world(cfg)
    cfg = cfg or {}
    if cfg.hardwareEvents == nil then cfg.hardwareEvents = true end
    return H.world(cfg)
end

local function login(w, opts)
    opts = opts or {}
    opts.name = opts.name or "Lider"
    opts.account = opts.account or opts.name
    opts.level = opts.level or 20
    local c = H.login(w, opts)
    w:advance(0.2)
    c:slash("/gf")
    w:advance(0.3)
    return c
end

local function refs(c) return H.ns(c).UIRefs end
local function menu(c) return c.env.GrupoFacilListMenu end
-- caixa da masmorra no menu, pelo nome
local function item(c, name)
    for _, it in ipairs(menu(c).items) do
        if c.ui.visible(it) and (c:text(it.text) or ""):find(name, 1, true) then return it end
    end
end
local function names(c)
    local out = {}
    for _, it in ipairs(menu(c).items) do
        if c.ui.visible(it) then out[#out + 1] = (c:text(it.text) or ""):match("^(.-)%s%s") or c:text(it.text) end
    end
    return out
end

-- lista Deadmines e Wailing Caverns pelo menu
local function listTwo(w, c)
    c:click(refs(c).listGroup)
    c:click(item(c, "Deadmines"))
    c:click(item(c, "Wailing Caverns"))
    c:click(menu(c).go)
    w:advance(0.5)
end

describe("listar grupo de masmorra", function()
    it("o botão abre a lista das masmorras do seu level, com a opção de ver todas", function()
        local w = world()
        local c = login(w, { level = 20 })
        local b = refs(c).listGroup
        T.ok(H.shown(c, b), "botão Listar grupo na aba Masmorras")
        T.eq(c:text(b), "List group")
        c:click(b)
        T.ok(H.shown(c, menu(c)), "lista aberta")
        local n = names(c)
        T.eq(#n, 3, "do level 20: Deadmines, Wailing Caverns, Shadowfang Keep; veio " .. table.concat(n, ", "))
        T.ok(item(c, "Shadowfang Keep") and not item(c, "Gnomeregan"), "só as do seu level")
        T.eq(c:text(menu(c).toggle), "All dungeons (5)")
        c:click(menu(c).toggle)
        T.eq(#names(c), 5, "todas")
        T.ok(item(c, "Gnomeregan"))
        T.no(menu(c).go:IsEnabled(), "Listar desligado sem masmorra marcada")
        T.eq(#c.blocked, 0)
        -- troca de aba fecha a lista
        c:click(c.env.GrupoFacilFrame.tabQuests)
        T.no(H.shown(c, menu(c)), "fecha ao trocar de aba")
        T.clean(c)
    end)

    it("no máximo 3 masmorras: a quarta fica desligada", function()
        local w = world()
        local c = login(w, { level = 25 })
        c:click(refs(c).listGroup)
        c:click(menu(c).toggle)
        c:click(item(c, "Deadmines"))
        c:click(item(c, "Wailing Caverns"))
        c:click(item(c, "Shadowfang Keep"))
        T.no(item(c, "Gnomeregan"):IsEnabled(), "a quarta não dá para marcar")
        T.ok(item(c, "Deadmines"):IsEnabled(), "as marcadas continuam desmarcáveis")
        T.match(c:text(menu(c).count), "3 of 3")
        c:click(item(c, "Deadmines"))
        T.ok(item(c, "Gnomeregan"):IsEnabled(), "desmarcou uma: libera")
        T.clean(c)
    end)

    it("lista com um clique, com os campos do botão do jogo, e a busca vira Buscar jogadores", function()
        local w = world()
        local c = login(w, { level = 20 })
        listTwo(w, c)
        local created = c.data.createdListings[1]
        T.ok(created, "CreateListing chamado")
        T.eq(#created.activityIDs, 2)
        T.eq(created.activityIDs[1], 1)
        T.eq(created.activityIDs[2], 2)
        T.eq(created.generalPlaystyle, 2, "estilo obrigatório do Forever")
        T.eq(created.voiceMode, 0)
        T.eq(created.questID, nil)
        T.eq(created.comment, nil, "sem descrição")
        T.eq(#c.blocked, 0, "uma ação protegida por clique")
        T.has(c:chatLines(), "your group is listed in Looking For Group, in Dungeons: Deadmines, Wailing Caverns")
        T.eq(c.env.C_LFGList.HasActiveEntryInfo(), true)
        T.eq(c:text(refs(c).listGroup), "Remove listing")
        T.eq(c:text(refs(c).search), "Search players")
        T.ok(H.shown(c, refs(c).search.glow), "Buscar jogadores pulsa")
        T.eq(H.db(c).filters.mode, "players", "a lista passa para Jogadores")
        T.clean(c)
    end)

    it("Buscar jogadores busca as masmorras listadas e mostra os jogadores", function()
        local w = world()
        local c = login(w, { level = 20 })
        w.lfg:add({ leader = "Cura", members = { { name = "Cura", level = 20, class = "PRIEST", roles = { healer = true } } }, activityIDs = { 1 } })
        w.lfg:add({ leader = "Tanque", members = { { name = "Tanque", level = 21, class = "WARRIOR", roles = { tank = true } } }, activityIDs = { 2 } })
        w.lfg:add({ leader = "Longe", members = { { name = "Longe", level = 34, class = "MAGE", roles = { dps = true } } }, activityIDs = { 3 } })
        listTwo(w, c)
        c:click(refs(c).search)
        w:advance(1)
        T.eq(#c.blocked, 0)
        local s = c.lastSearch
        T.eq(s.category, 2)
        T.eq(#s.activities, 2, "só as masmorras listadas")
        local rows = table.concat(H.rows(c), "\n")
        T.match(rows, "Cura")
        T.match(rows, "Tanque")
        T.no(rows:find("Longe"), "masmorra que não foi listada fica fora")
        T.eq(c:text(refs(c).search), "Search again")
        T.no(H.shown(c, refs(c).search.glow), "para de pulsar depois do clique")
        T.clean(c)
    end)

    it("a listagem que o jogo confirma depois da espera ainda vira Buscar jogadores", function()
        local w = world({ listingDelay = 12 })
        local c = login(w, { level = 20 })
        c:click(refs(c).listGroup)
        c:click(item(c, "Deadmines"))
        c:click(menu(c).go)
        T.ok(c.data.createdListings and #c.data.createdListings == 1, "CreateListing chamado")
        w:advance(10.5)
        T.has(c:chatLines(), "the game did not create the listing")
        w:advance(2)
        T.eq(c.env.C_LFGList.HasActiveEntryInfo(), true)
        T.has(c:chatLines(), "your group is listed in Looking For Group, in Dungeons: Deadmines")
        T.eq(c:text(refs(c).listGroup), "Remove listing")
        T.eq(c:text(refs(c).search), "Search players")
        T.eq(H.db(c).filters.mode, "players")
        T.clean(c)
    end)

    it("Tirar listagem tira o grupo e o botão volta a Listar grupo", function()
        local w = world()
        local c = login(w, { level = 20 })
        listTwo(w, c)
        w:advance(3) -- o intervalo entre ações
        c:click(refs(c).listGroup)
        w:advance(2.5)
        T.eq(c.env.C_LFGList.HasActiveEntryInfo(), false)
        T.eq(c:text(refs(c).listGroup), "List group")
        T.eq(c:text(refs(c).search), "Search again", "sem listagem não há Buscar jogadores")
        T.no(H.shown(c, menu(c)), "tirar não abre a lista")
        T.eq(#c.blocked, 0)
        T.clean(c)
    end)

    it("tirar pela janela do jogo também volta o botão", function()
        local w = world()
        local c = login(w, { level = 20 })
        listTwo(w, c)
        w.lfg:removeActive(c)
        w:advance(2)
        T.eq(c:text(refs(c).listGroup), "List group")
        T.eq(c:text(refs(c).search), "Search again")
        T.clean(c)
    end)

    it("as masmorras do filtro já vêm marcadas", function()
        local w = world()
        local c = login(w, { level = 20 })
        H.db(c).filters.activities[4] = true
        c:click(refs(c).listGroup)
        T.ok(item(c, "Shadowfang Keep"):GetChecked(), "Shadowfang Keep do filtro")
        T.ok(menu(c).go:IsEnabled())
        T.clean(c)
    end)

    it("em grupo, só o líder lista; o jogo recusar avisa sem ficar mudo", function()
        local w = world({ refuseListing = true })
        local c = login(w, { level = 20 })
        c.data.inGroup, c.data.leader = true, false
        c:fireEvent("GROUP_ROSTER_UPDATE")
        w:advance(0.3)
        T.no(refs(c).listGroup:IsEnabled(), "membro não lista")
        c.data.leader = true
        c:fireEvent("GROUP_ROSTER_UPDATE")
        w:advance(0.3)
        T.ok(refs(c).listGroup:IsEnabled(), "líder lista")
        listTwo(w, c)
        T.has(c:chatLines(), "the game did not accept the listing")
        T.eq(c:text(refs(c).listGroup), "List group")
        T.ok(refs(c).listGroup:IsEnabled(), "dá para tentar de novo")
        T.clean(c)
    end)

    it("em português, o botão e a lista cabem sem cobrir nada", function()
        local w = world()
        local c = login(w, { level = 20, locale = "ptBR" })
        H.db(c).language = "pt"
        c:reload()
        w:advance(0.5)
        c:slash("/gf")
        w:advance(0.3)
        T.eq(c:text(refs(c).listGroup), "Listar grupo")
        c:click(refs(c).listGroup)
        local m = menu(c)
        local mr = c.ui.rect(m)
        for _, it in ipairs(m.items) do
            if c.ui.visible(it) then
                local r = c.ui.rect(it.text)
                T.ok(r.l >= mr.l and r.r <= mr.r + 0.5 and r.b >= mr.b and r.t <= mr.t, "masmorra dentro da lista")
            end
        end
        local gr, cr = c.ui.rect(m.go), c.ui.rect(m.count)
        T.ok(gr.l >= mr.l and gr.r <= mr.r and gr.b >= mr.b, "Listar dentro da lista")
        T.ok(cr.r <= gr.l, "contagem antes do Listar")
        T.clean(c)
    end)
end)

describe("filtro de masmorra: Todas as masmorras", function()
    local function fmenu(c) return c.env.GrupoFacilDungeonMenu end
    local function fnames(c)
        local out = {}
        for _, it in ipairs(fmenu(c).items) do
            if c.ui.visible(it) then out[#out + 1] = c:text(it.text) end
        end
        return out
    end

    it("mostra todas as masmorras do Looking For Group, não só as dos resultados", function()
        local w = world()
        local c = login(w, { level = 20 })
        w.lfg:add({ leader = "Cura", members = { { name = "Cura", level = 20, class = "PRIEST", roles = { healer = true } } }, activityIDs = { 1 } })
        H.search(w, c, 2, { 1, 2, 3, 4, 5 })
        c:click(H.find(c, c.env.GrupoFacilFrame, "^All dungeons$", true))
        T.ok(H.shown(c, fmenu(c)), "lista do filtro aberta")
        T.eq(#fnames(c), 1, "só a dos resultados: " .. table.concat(fnames(c), ", "))
        H.db(c).filters.activities[1] = true
        c:click(fmenu(c).all)
        T.eq(next(H.db(c).filters.activities), nil, "limpa o filtro")
        local n = fnames(c)
        T.eq(#n, 5, "todas: " .. table.concat(n, ", "))
        T.match(n[#n], "Scarlet Monastery: Library", "na ordem de nível")
        T.match(table.concat(n, "\n"), "Gnomeregan.-%(0%)")
        T.ok(H.shown(c, fmenu(c).onlyResults))
        c:click(fmenu(c).onlyResults)
        T.eq(#fnames(c), 1, "volta só para as dos resultados")
        T.no(H.shown(c, fmenu(c).onlyResults))
        T.clean(c)
    end)

    it("muitas masmorras viram colunas dentro da lista, sem nada cortado (português)", function()
        local LFG = require("sim.lfg")
        local extra = {}
        for i = 1, 35 do
            local id = 500 + i
            LFG.ACTIVITIES[id] = { fullName = "Masmorra de Teste " .. i, shortName = "T" .. i, maxNumPlayers = 5,
                minLevelSuggestion = 30 + i, maxLevelSuggestion = 38 + i, categoryID = 2 }
            extra[#extra + 1] = id
        end
        local ok, err = pcall(function()
            local w = world()
            local c = login(w, { level = 20 })
            H.db(c).language = "pt"
            c:reload()
            w:advance(0.5)
            c:slash("/gf")
            w:advance(0.3)
            c:click(H.find(c, c.env.GrupoFacilFrame, "^Todas as masmorras$", true))
            c:click(fmenu(c).all)
            local m = fmenu(c)
            local mr = c.ui.rect(m)
            local count = 0
            for _, it in ipairs(m.items) do
                if c.ui.visible(it) then
                    count = count + 1
                    local r, b = c.ui.rect(it.text), c.ui.rect(it)
                    T.ok(r.l >= mr.l and r.r <= mr.r + 0.5 and r.b >= mr.b and r.t <= mr.t, "masmorra " .. count .. " dentro da lista")
                    T.ok(b.l >= mr.l and b.b >= mr.b, "caixa " .. count .. " dentro da lista")
                end
            end
            T.eq(count, 40, "as 40 masmorras")
            local ar, orr = c.ui.rect(m.all), c.ui.rect(m.onlyResults)
            T.ok(orr.r <= mr.r and ar.r <= orr.l, "botões do topo dentro e sem sobrepor")
            T.clean(c)
        end)
        for _, id in ipairs(extra) do LFG.ACTIVITIES[id] = nil end
        if not ok then error(err, 0) end
    end)
end)
