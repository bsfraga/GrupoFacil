-- Aviso de versão nova (pedido do Fraga, 30/11/2026, no jeito do Move Any): quem tem o GrupoFacil conta
-- a versão em silêncio (grupo, guilda, sussurro a quem já fala pelo addon); quem ouve uma maior vê uma
-- linha no chat por sessão.
local T = require("t")
local H = require("helpers")
local describe, it = T.describe, T.it

local NOTICE = "a new version is out"

local function login(w, name, version, extra)
    local opts = { name = name, account = name, level = 25, addonVersion = { GrupoFacil = version } }
    for k, v in pairs(extra or {}) do opts[k] = v end
    return H.login(w, opts)
end

local function party(w, leader, others)
    local P = { leader = leader, members = { leader } }
    local joined = { [leader] = true }
    for _, x in ipairs(others) do P.members[#P.members + 1] = x; joined[x] = true end
    w.syncParty(P, joined)
    return P
end

local function count(c, pat)
    local n = 0
    for _, l in ipairs(c:chatLines()) do if l:find(pat, 1, true) then n = n + 1 end end
    return n
end

local function sent(w, from, chatType)
    return w.net:find(function(r) return r.from == from and r.prefix == "GFQ" and r.msg:match("^V1 ")
        and (chatType == nil or r.chatType == chatType or (chatType == "WHISPER" and r.chatType == nil)) end)
end

describe("versão nova", function()
    it("lê e compara versões do pacote, de teste e de desenvolvimento", function()
        local w = H.world()
        local c = login(w, "Jogador", "v0.16.0")
        local U = H.ns(c).Update
        T.eq(U.Mine().text, "0.16.0", "o pacote vem como v0.16.0 (nome da tag)")
        T.no(U.Mine().test)
        local t = U.Parse("0.16.1-teste")
        T.ok(t.test and t[3] == 1)
        T.eq(U.Compare(U.Parse("0.16.0"), U.Parse("0.15.9")), 1)
        T.eq(U.Compare(U.Parse("0.9.0"), U.Parse("0.10.0")), -1, "compara número, não texto")
        T.eq(U.Compare(U.Parse("0.16.0-teste"), U.Parse("0.16.0")), 0)
        T.no(U.Parse("dev"))
        T.no(U.Parse("@project-version@"))
        T.no(U.Parse("0.16.0|cffff0000x"), "sufixo estranho não vale")
        T.clean(c)
    end)

    it("no grupo: quem tem versão menor vê uma linha, uma vez só, e quem tem a maior não vê nada", function()
        local w = H.world()
        local new = login(w, "Novo", "0.16.1")
        local old = login(w, "Velho", "0.16.0")
        w:advance(12)
        party(w, new, { old })
        w:advance(6)
        T.eq(count(old, NOTICE), 1, "avisou quem tem a versão menor")
        T.ok(old:chatHas("0%.16%.1 %(you have 0%.16%.0%)"), "diz as duas versões")
        T.ok(old:chatHas("curseforge%.com/wow/addons/grupofacil"), "diz onde atualizar")
        T.eq(count(new, NOTICE), 0)
        w:advance(60)
        T.eq(#sent(w, "Novo", "PARTY"), 1, "sem gente nova, o grupo ouve a versão uma vez só (o login não repete)")
        -- entra mais gente: anunciam de novo, mas o aviso não se repete na sessão
        local third = login(w, "Terceiro", "0.16.0")
        w:advance(12)
        party(w, new, { old, third })
        w:advance(40)
        T.eq(count(old, NOTICE), 1, "uma vez por sessão")
        T.eq(count(third, NOTICE), 1, "quem chegou também soube")
        T.ok(#sent(w, "Novo", "PARTY") <= 3, "sem coro no grupo")
        T.clean(new); T.clean(old); T.clean(third)
    end)

    it("na guilda: ao entrar, quem tem versão maior responde e os outros ficam quietos", function()
        local w = H.world()
        local g = {}
        for i = 1, 4 do g[i] = login(w, "Guildeiro" .. i, "0.16.2", { guild = "Os Bons" }) end
        w:advance(15)
        local before = 0
        for i = 1, 4 do before = before + #sent(w, "Guildeiro" .. i, "GUILD") end
        local c = login(w, "Jogador", "0.16.0", { guild = "Os Bons" })
        w:advance(40)
        T.eq(count(c, NOTICE), 1, "o atrasado soube pela guilda")
        local after = 0
        for i = 1, 4 do after = after + #sent(w, "Guildeiro" .. i, "GUILD") end
        T.ok(after - before <= 2, "respostas na guilda: " .. (after - before))
        T.eq(#sent(w, "Jogador", "GUILD"), 1)
        -- /reload não anuncia de novo na guilda (10 minutos entre anúncios)
        c:reload()
        w:advance(20)
        T.eq(#sent(w, "Jogador", "GUILD"), 1, "reload não repete o anúncio")
        T.clean(c)
    end)

    it("pelo sussurro do addon: o ping chega e a versão volta, uma vez por jogador", function()
        local w = H.world()
        local old = login(w, "Velho", "0.16.0")
        local new = login(w, "Novo", "0.17.0")
        w:advance(12)
        old:slash("/gf debug ping Novo")
        w:advance(10)
        T.eq(count(old, NOTICE), 1, "soube pelo sussurro")
        T.eq(#sent(w, "Novo", "WHISPER"), 1)
        old:slash("/gf debug ping Novo")
        w:advance(10)
        T.eq(#sent(w, "Novo", "WHISPER"), 1, "uma vez por jogador na sessão")
        T.clean(old); T.clean(new)
    end)

    it("lembra a versão nova a cada sessão até atualizar; /gf version e o minimapa mostram", function()
        local w = H.world()
        local new = login(w, "Novo", "0.16.1")
        local old = login(w, "Velho", "0.16.0")
        w:advance(12)
        party(w, new, { old })
        w:advance(6)
        T.eq(count(old, NOTICE), 1)
        old:slash("/gf version")
        T.ok(old:chatHas("your version: 0%.16%.0"))
        new:logout()
        old:logout()
        old = login(w, "Velho", "0.16.0")
        w:advance(20)
        T.eq(count(old, NOTICE), 3, "voltou na sessão seguinte, sozinho (mais a linha do /gf version)")
        T.eq(H.ns(old).Update.Newer().text, "0.16.1")
        old:logout()
        -- atualizou: nada de aviso e a lembrança some
        old = login(w, "Velho", "0.16.1")
        w:advance(20)
        T.eq(count(old, NOTICE), 3)
        T.no(H.db(old).newerVersion)
        T.clean(old)
    end)

    it("versão de teste não avisa quem tem versão publicada; versão absurda é ignorada", function()
        local w = H.world()
        local dev = login(w, "Autor", "0.17.0-teste")
        local pub = login(w, "Jogador", "0.16.0")
        local fake = login(w, "Falso", "0.16.0")
        w:advance(12)
        party(w, dev, { pub, fake })
        w:advance(10)
        T.eq(count(pub, NOTICE), 0, "teste do autor não anuncia versão que não saiu")
        H.ns(fake).Update.Mine = function() return H.ns(fake).Update.Parse("9.9.9") end
        H.ns(fake).Update.AnnounceGroup(true)
        w:advance(40)
        T.eq(count(pub, NOTICE), 0, "9.9.9 não vale")
        -- dois de teste se avisam (o autor testando com um amigo)
        local w2 = H.world()
        local a = login(w2, "Autor", "0.17.0-teste")
        local b = login(w2, "Amigo", "0.16.0-teste")
        w2:advance(12)
        party(w2, a, { b })
        w2:advance(6)
        T.eq(count(b, NOTICE), 1, "teste avisa teste")
        T.clean(pub); T.clean(a); T.clean(b)
    end)

    it("desligado nas opções não avisa; cópia de desenvolvimento e bloqueio de chat não enviam nada", function()
        local w = H.world()
        local new = login(w, "Novo", "0.16.1")
        local old = login(w, "Velho", "0.16.0")
        H.db(old).updateNotice = false
        local devc = H.login(w, { name = "Dev", account = "Dev", level = 25 })
        local locked = login(w, "Preso", "0.16.5")
        locked.chatLockdown = true
        w:advance(12)
        party(w, new, { old, devc, locked })
        w:advance(40)
        T.eq(count(old, NOTICE), 0, "opção desligada")
        T.eq(#sent(w, "Dev"), 0, "dev não conta versão")
        T.eq(#sent(w, "Preso"), 0, "nada com o bloqueio de chat")
        T.eq(count(new, NOTICE), 0)
        T.clean(old); T.clean(devc)
    end)

    it("a opção fica em Geral e o minimapa mostra a versão nova", function()
        local w = H.world()
        local new = login(w, "Novo", "0.16.1")
        local old = login(w, "Velho", "0.16.0")
        w:advance(12)
        party(w, new, { old })
        w:advance(6)
        old:slash("/gf options")
        local opt = old.env.GrupoFacilOptionsFrame
        local cb = opt.content.updateNotice
        T.ok(cb and cb:GetChecked(), "ligado por padrão")
        old:click(cb)
        T.eq(H.db(old).updateNotice, false)
        local btn = old.env.GrupoFacilMinimapButton
        btn:GetScript("OnEnter")(btn)
        T.ok(old:chatHas(NOTICE))
        local tip = old.env.GameTooltip
        local found = false
        for _, l in ipairs(old.ui.state(tip).lines or {}) do if l.text:find("New version out: 0.16.1", 1, true) then found = true end end
        T.ok(found, "dica do minimapa")
        T.clean(old)
    end)
end)
