-- Pedir vaga estando em grupo (pedido do Fraga, 29/11/2026): o líder pede a vaga para o grupo todo.
-- O LFG do Forever não tem inscrição levando o grupo e o jogo não convida quem já está num grupo,
-- então, quando o outro líder aceita, cada um sai do grupo e ele convida todos.
local T = require("t")
local H = require("helpers")
local describe, it = T.describe, T.it

local function entryOf(ns, name)
    for _, id in ipairs(ns.order) do
        local e = ns.entries[id]
        if e and e.name == name then return e end
    end
end

-- forma um grupo de verdade no simulador (leader + others), como se tivessem aceitado o convite
local function party(w, leader, others)
    local P = { leader = leader, members = { leader } }
    local joined = { [leader] = true }
    for _, x in ipairs(others) do P.members[#P.members + 1] = x; joined[x] = true end
    w.syncParty(P, joined)
    w:advance(0.3)
    return P
end

local function members(c)
    local out = {}
    for _, x in ipairs((c.data.party or { members = {} }).members) do out[#out + 1] = x.name end
    table.sort(out)
    return table.concat(out, ",")
end

-- grupo listado de 3 (Lider + 2) com vaga para 2
local function setup(opts)
    opts = opts or {}
    local w = H.world(opts.world)
    w.lfg:add({ leader = "Lider", activityIDs = { 1 }, remaining = { tank = 0, healer = 1, dps = 1 }, members = opts.listing or {
        { name = "Lider", level = 25, class = "WARRIOR", role = "TANK" },
        { name = "Mago", level = 24, class = "MAGE", role = "DAMAGER" },
        { name = "Ladino", level = 26, class = "ROGUE", role = "DAMAGER" } } })
    local lead = H.login(w, { name = "Lider", account = "L", class = "WARRIOR", level = 25 })
    if opts.leaderWithoutAddon then lead.prefixes.GFQ = nil end
    local c = H.login(w, { name = "Jogador", account = "J", level = 25 })
    local friend = H.login(w, { name = "Amigo", account = "A", class = "MAGE", level = 25 })
    if opts.friendWithoutAddon then friend.prefixes.GFQ = nil end
    local extra = {}
    for i = 1, (opts.extra or 0) do
        extra[i] = H.login(w, { name = "Extra" .. i, account = "E" .. i, class = "PRIEST", level = 25 })
    end
    local others = { friend }
    for _, x in ipairs(extra) do others[#others + 1] = x end
    party(w, c, others)
    H.search(w, c)
    return w, c, H.ns(c), lead, friend, extra
end

local function clean(...)
    for _, c in ipairs({ ... }) do
        T.eq(#c.blocked, 0, c.name .. ": ação bloqueada")
        T.clean(c)
    end
end

describe("pedir vaga em grupo: quem pode", function()
    it("o líder do grupo pode pedir; o botão Pedir vaga fica ligado e a dica mostra quem vai junto", function()
        local w, c, ns = setup()
        local g = entryOf(ns, "Lider")
        T.eq((ns.CanAskToJoin(g)), true)
        T.match(ns.BuildMessage(g), "We are 2: me and Amigo %(Mage%)%. Reply and we leave our group so you can invite us%.$")
        H.db(c).filters.mode = "groups"
        ns.Refresh("teste")
        w:advance(0.5)
        local row
        for _, ch in ipairs({ c.env.GrupoFacilFrame.list:GetChildren() }) do
            if c.ui.visible(ch) and ch.name and (c:text(ch.name) or ""):find("Lider", 1, true) then row = ch end
        end
        T.ok(row, "linha do grupo na lista")
        T.eq(c:text(row.b1), "Ask to join")
        T.ok(row.b1:IsEnabled(), "Pedir vaga ligado em grupo")
        T.match(table.concat(c:hover(row.b1), "\n"), "We are 2: me and Amigo")
        clean(c)
    end)

    it("quem não é o líder do grupo não pede pelo grupo", function()
        local w, c, ns, lead, friend = setup()
        H.search(w, friend)
        local fns = H.ns(friend)
        local ok, why = fns.CanAskToJoin(entryOf(fns, "Lider"))
        T.eq(ok, false)
        T.match(why, "only your group leader can ask for the whole group")
        clean(friend)
    end)

    it("grupo sem lugar para todos: não pede", function()
        local w, c, ns = setup({ extra = 2 }) -- vocês são 4, o grupo tem 3
        local ok, why = ns.CanAskToJoin(entryOf(ns, "Lider"))
        T.eq(ok, false)
        T.match(why, "the group has no room for the 4 of you")
        clean(c)
    end)
end)

describe("pedir vaga em grupo: líder com o GrupoFacil", function()
    it("dupla: o líder aceita, os dois saem do grupo e entram no grupo dele sozinhos", function()
        local w, c, ns, lead, friend = setup()
        ns.AskToJoin(entryOf(ns, "Lider"))
        w:advance(1)
        T.eq(#c.data.whispersSent, 1, "o sussurro vai também (quem não tem o addon lê)")
        T.has(friend:chatLines(), "Jogador asked Lider for a spot for your whole group")
        local Q = H.ns(lead).Quest
        local reqs = Q.Requests()
        T.eq(#reqs, 1, "pedido na janela do líder")
        T.eq(reqs[1].size, 2)
        T.eq(reqs[1].party[1].name, "Amigo")
        T.has(lead:chatLines(), "Jogador wants to join your group with Amigo")
        -- a janela do líder mostra o pedido com +1 e a dica diz quem vem
        local lw = lead.env.GrupoFacilQuestFrame
        T.ok(lead:isVisible(lw.reqTitle))
        T.ok(H.find(lead, lw.reqBox, "%+1 with them", true), "+1 na linha do pedido")
        local yes = H.find(lead, lw.reqBox, "^Invite$", true)
        T.match(table.concat(lead:hover(yes), "\n"), "Invites the whole group %(Jogador and Amigo")
        lead:click(yes)
        w:advance(3)
        T.eq(members(lead), "Amigo,Jogador,Lider", "os dois no grupo do líder")
        T.eq(c.data.party, lead.data.party)
        T.eq(friend.data.party, lead.data.party)
        T.eq(w.refusedInvites or 0, 0, "nenhum convite a quem ainda estava em grupo")
        T.has(c:chatLines(), "Lider accepted your group: leaving your group")
        clean(c, lead, friend)
    end)

    it("grupo de 3: cada um com o GrupoFacil sai e é convidado", function()
        local w, c, ns, lead, friend, extra = setup({
            listing = { { name = "Lider", level = 25, class = "WARRIOR", role = "TANK" }, { name = "Mago", level = 24, class = "MAGE", role = "DAMAGER" } },
            extra = 1 })
        ns.AskToJoin(entryOf(ns, "Lider"))
        w:advance(1)
        local Q = H.ns(lead).Quest
        T.eq(Q.Requests()[1].size, 3)
        Q.InviteRequest(Q.Requests()[1])
        w:advance(3)
        T.eq(members(lead), "Amigo,Extra1,Jogador,Lider")
        clean(c, lead, friend, extra[1])
    end)

    it("membro sem o GrupoFacil num grupo de 3: o líder convida de novo depois, quando ele sai", function()
        local w, c, ns, lead, friend, extra = setup({
            listing = { { name = "Lider", level = 25, class = "WARRIOR", role = "TANK" }, { name = "Mago", level = 24, class = "MAGE", role = "DAMAGER" } },
            extra = 1, friendWithoutAddon = true })
        ns.AskToJoin(entryOf(ns, "Lider"))
        w:advance(1)
        local Q = H.ns(lead).Quest
        Q.InviteRequest(Q.Requests()[1])
        w:advance(3)
        T.eq(members(lead), "Extra1,Jogador,Lider", "quem tem o addon já entrou")
        -- com os outros dois fora, o grupo velho se desfez: o Amigo ficou sozinho e recebe o convite
        T.no(friend.data.inGroup)
        w:advance(8)
        T.ok(friend.data.invitePopup, "convite para o Amigo (ele aceita na janela do jogo)")
        clean(c, lead, extra[1])
    end)
end)

describe("pedir vaga em grupo: líder sem o GrupoFacil", function()
    it("sussurro com os nomes; quando ele responde, o addon oferece sair e os convites são aceitos sozinhos", function()
        local w, c, ns, lead, friend = setup({ leaderWithoutAddon = true })
        ns.AskToJoin(entryOf(ns, "Lider"))
        w:advance(1)
        T.eq(#c.data.whispersSent, 1)
        T.match(c.data.whispersSent[1].msg, "We are 2: me and Amigo %(Mage%)")
        -- o líder responde no chat
        lead.env.SendChatMessage("sure, leave your group", "WHISPER", nil, "Jogador")
        w:advance(1)
        local mv = c.env.GrupoFacilPartyMove
        T.ok(mv and c:isVisible(mv), "aviso para sair do grupo")
        T.match(c:text(mv.text), "Lider answered your group's request: \"sure, leave your group\"")
        T.ok(c.data.inGroup, "não sai sozinho sem clicar")
        c:click(mv.leave)
        w:advance(1)
        T.no(c.data.inGroup); T.no(friend.data.inGroup)
        T.no(c:isVisible(mv))
        -- o líder convida os dois na mão
        lead.env.InviteUnit("Jogador")
        lead.env.InviteUnit("Amigo")
        w:advance(2)
        T.eq(members(lead), "Amigo,Jogador,Lider", "convites aceitos sozinhos")
        clean(c, friend)
    end)

    it("Agora não fecha o aviso e ninguém sai; o aviso não volta a cada sussurro", function()
        local w, c, ns, lead, friend = setup({ leaderWithoutAddon = true })
        ns.AskToJoin(entryOf(ns, "Lider"))
        w:advance(1)
        lead.env.SendChatMessage("hm", "WHISPER", nil, "Jogador")
        w:advance(1)
        local mv = c.env.GrupoFacilPartyMove
        c:click(mv.later)
        T.no(c:isVisible(mv))
        lead.env.SendChatMessage("hm again", "WHISPER", nil, "Jogador")
        w:advance(1)
        T.no(c:isVisible(mv))
        T.ok(c.data.inGroup and friend.data.inGroup)
        clean(c, friend)
    end)
end)

describe("pedir vaga em grupo: segurança do protocolo", function()
    it("mensagens de quem não faz parte do pedido são ignoradas", function()
        local w, c, ns, lead, friend = setup()
        local stranger = H.login(w, { name = "Estranho", account = "S" })
        local Q = H.ns(c).Quest
        -- estranho manda sair do grupo, armar convite ou convidar alguém: nada acontece
        Q.OnAddonMessage("GFQ", "M1", "WHISPER", "Estranho")
        H.ns(friend).Quest.OnAddonMessage("GFQ", "W1 Estranho", "WHISPER", "Estranho")
        H.ns(friend).Quest.OnAddonMessage("GFQ", "X1 Estranho", "WHISPER", "Estranho")
        H.ns(lead).Quest.OnAddonMessage("GFQ", "F1 Jogador;Amigo", "WHISPER", "Estranho")
        w:advance(2)
        T.ok(c.data.inGroup and friend.data.inGroup, "ninguém saiu do grupo")
        T.eq(#lead.data.invites, 0, "o líder não convidou ninguém")
        -- pedido aceito: o líder só convida os nomes do pedido, mesmo que o F traga outro
        ns.AskToJoin(entryOf(ns, "Lider"))
        w:advance(1)
        local LQ = H.ns(lead).Quest
        LQ.InviteRequest(LQ.Requests()[1])
        LQ.OnAddonMessage("GFQ", "F1 Estranho", "WHISPER", "Jogador")
        w:advance(30)
        for _, n in ipairs(lead.data.invites) do T.ok(n ~= "Estranho", "convidou quem não estava no pedido") end
        clean(c, lead, friend, stranger)
    end)
end)

describe("pedir vaga em grupo: aba Missões", function()
    local ELITE = { id = 155, title = "The Defias Brotherhood", zone = "Westfall", level = 18, elite = true, size = 3, mapID = 1436 }
    local function copy(q) local o = {}; for k, v in pairs(q) do o[k] = v end; return o end
    local function login(w, name, quests, opts)
        opts = opts or {}
        opts.name, opts.account, opts.level = name, name, 18
        local c = H.login(w, opts)
        for _, q in ipairs(quests or {}) do c:addQuest(copy(q)) end
        w:advance(0.2)
        return c
    end
    local function qwin(c) return c.env.GrupoFacilQuestFrame end
    local function magnify(w, c, id) c:click((c:trackerMagnifier(id))); w:advance(1.5) end
    local function rowOf(c, name)
        for _, r in ipairs({ qwin(c).list:GetChildren() }) do
            if c.ui.visible(r) and r.entry and (c:text(r.name) or ""):find("^" .. name) then return r end
        end
    end

    it("líder com o GrupoFacil: o pedido do grupo vai em silêncio e a dupla entra no grupo da missão", function()
        local w = H.world({ hardwareEvents = true })
        local lead = login(w, "Lider", { ELITE })
        party(w, lead, { login(w, "Membro", { ELITE }) }) -- grupo de 2 (líder sozinho seria convidado para o seu)
        magnify(w, lead, ELITE.id)
        lead:click(qwin(lead).create)
        w:advance(0.5)
        local c = login(w, "Jogador", { ELITE })
        local friend = login(w, "Amigo", { ELITE }, { class = "MAGE" })
        party(w, c, { friend })
        magnify(w, c, ELITE.id)
        local row = rowOf(c, "Lider")
        T.ok(row and row.b1:IsEnabled(), "Entrar ligado em grupo")
        T.match(c:hover(row.b1)[2], "request for your whole group goes silently")
        c:click(row.b1)
        w:advance(1)
        T.eq(#c.data.whispersSent, 0, "sem sussurro de chat")
        T.has(c:chatLines(), "request for your group sent to Lider")
        local LQ = H.ns(lead).Quest
        T.eq(LQ.Requests()[1].size, 2)
        T.eq(LQ.Requests()[1].questID, ELITE.id)
        lead:click(H.find(lead, qwin(lead).reqBox, "^Invite$", true))
        w:advance(3)
        T.eq(members(lead), "Amigo,Jogador,Lider,Membro")
        T.eq(H.ns(c).Quest.myQuest, ELITE.id, "virou o grupo da missão")
        clean(c, lead, friend)
    end)

    it("sem lugar para todos (grupo da missão quase cheio): Entrar desligado com o motivo", function()
        local w = H.world({ hardwareEvents = true })
        w.lfg:add({ leader = "Cheio", activityIDs = { 20 }, members = { { name = "Cheio", level = 18, class = "ROGUE" },
            { name = "A", level = 18, class = "MAGE" }, { name = "B", level = 18, class = "MAGE" }, { name = "C", level = 18, class = "MAGE" } } })
        local c = login(w, "Jogador", { ELITE })
        local friend = login(w, "Amigo", { ELITE })
        party(w, c, { friend })
        magnify(w, c, ELITE.id)
        local row = rowOf(c, "Cheio")
        T.ok(row, "grupo na lista")
        T.no(row.b1:IsEnabled())
        T.match(c:hover(row.b1)[2], "the group has no room for the 2 of you")
        clean(c, friend)
    end)
end)

describe("pedir vaga em grupo: demonstração", function()
    it("/gf debug demo em grupo: o líder falso aceita, ninguém sai do grupo de verdade e o grupo não é avisado", function()
        local w = H.world({ hardwareEvents = true })
        local c = H.login(w, { name = "Jogador", account = "J", level = 18 })
        c:addQuest({ id = 155, title = "The Defias Brotherhood", zone = "Westfall", level = 18, elite = true, size = 3, mapID = 1436 })
        local friend = H.login(w, { name = "Amigo", account = "A", class = "MAGE", level = 18 })
        party(w, c, { friend })
        c:slash("/gf debug demo")
        w:advance(0.3)
        local row
        for _, r in ipairs({ c.env.GrupoFacilQuestFrame.list:GetChildren() }) do
            if c.ui.visible(r) and r.entry and (c:text(r.name) or ""):find("^Aldren") then row = r end
        end
        T.ok(row and row.b1:IsEnabled())
        c:click(row.b1)
        w:advance(4)
        T.has(c:chatLines(), "%[demo%] Aldren Ventobravo accepted your group%. Outside the demo")
        T.ok(c.data.inGroup and friend.data.inGroup, "ninguém saiu do grupo")
        T.eq(#friend:chatLines(), 0, "o Amigo não recebeu aviso de pedido falso")
        for _, r in ipairs(w.net.log) do T.ok(not tostring(r.to):find("^Aldren"), "nada foi para o jogador falso") end
        clean(c, friend)
    end)
end)
