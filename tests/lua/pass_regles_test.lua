-- =============================================================================
--  Tests de gf_pass : XP, paliers, saison, récompenses et conditions de retrait.
--  Lancement : lua5.4 tests/lua/pass_regles_test.lua
-- =============================================================================

local root = os.getenv('GF_ROOT') or '.'
local base = root .. '/server-data/resources/[sol]/gf_pass/'
dofile(base .. 'config.lua')
dofile(base .. 'regles.lua')
local P = GFPass

local reussis, echecs = 0, 0
local function verifier(nom, fonction)
    local ok, erreur = pcall(fonction)
    if ok then reussis = reussis + 1 else echecs = echecs + 1 print(('ECHEC  %s : %s'):format(nom, tostring(erreur))) end
end

verifier('xp : kill 10, played 25, win 100, action inconnue nil', function()
    assert(P.xp('kill') == 10)
    assert(P.xp('played') == 25)
    assert(P.xp('win') == 100)
    assert(P.xp('bogus') == nil)
    assert(P.xp(nil) == nil)
end)

verifier('seuil : cumul des paliers, 80 puis 180 puis 300, 11100 au palier 30', function()
    assert(P.seuil(1) == 80)
    assert(P.seuil(2) == 180)
    assert(P.seuil(3) == 300)
    assert(P.seuil(30) == 11100)
    assert(P.seuil(0) == nil)
    assert(P.seuil(31) == nil)
    assert(P.seuil('x') == nil)
    assert(P.seuil(1.5) == nil)
end)

verifier('niveauAtteint : palier en cours, plafonné à 30, invalide 0', function()
    assert(P.niveauAtteint(0) == 0)
    assert(P.niveauAtteint(79) == 0)
    assert(P.niveauAtteint(80) == 1)
    assert(P.niveauAtteint(179) == 1)
    assert(P.niveauAtteint(180) == 2)
    assert(P.niveauAtteint(11100) == 30)
    assert(P.niveauAtteint(999999) == 30)
    assert(P.niveauAtteint(-5) == 0)
    assert(P.niveauAtteint(nil) == 0)
end)

verifier('seuils et niveaux : les deux côtés de chaque limite de palier', function()
    local total, paliers = 0, Config.Pass.Paliers
    for i = 1, paliers.nombre do
        total = total + paliers.base + (i - 1) * paliers.croissance
        assert(P.seuil(i) == total)
        assert(P.niveauAtteint(total - 1) == i - 1)
        assert(P.niveauAtteint(total) == i)
        assert(P.niveauAtteint(total + 1) == i)
    end
end)

verifier('etat : niveau, prochain seuil, reste et progression du palier courant', function()
    local debut = P.etat(0)
    assert(debut.niveau == 0 and debut.prochainSeuil == 80 and debut.reste == 80 and debut.progression == 0)
    assert(P.etat(80).niveau == 1)
    local milieu = P.etat(130)
    assert(milieu.niveau == 1 and milieu.prochainSeuil == 180 and milieu.reste == 50)
    assert(milieu.progression > 0 and milieu.progression < 1)
    local fin = P.etat(11100)
    assert(fin.niveau == 30 and fin.prochainSeuil == nil and fin.reste == nil and fin.progression == 1)
end)

verifier('saison : mois civil UTC exact, février bissextile, invalides nil', function()
    local nov = P.saison(1793494800) -- 2026-11-01T01:00:00Z
    assert(nov.id == '2026-11', nov.id)
    assert(nov.debut == 1793491200, ('début : %d'):format(nov.debut))
    assert(nov.fin == 1796083200, ('fin : %d'):format(nov.fin))
    local dec = P.saison(1797336000) -- 2026-12-15T12:00:00Z
    assert(dec.id == '2026-12', dec.id)
    assert(dec.debut == 1796083200, ('début : %d'):format(dec.debut))
    assert(dec.fin == 1798761600, ('fin : %d'):format(dec.fin))
    local jan = P.saison(1767225601) -- 2026-01-01T00:00:01Z
    assert(jan.id == '2026-01' and jan.debut == 1767225600 and jan.fin == 1769904000)
    local fev = P.saison(1706745601) -- 2024-02-01T00:00:01Z, février 2024 bissextile
    assert(fev.id == '2024-02' and fev.debut == 1706745600 and fev.fin == 1709251200)
    local fin2025 = P.saison(1767225599) -- 2025-12-31T23:59:59Z
    assert(fin2025.id == '2025-12' and fin2025.debut == 1764547200 and fin2025.fin == 1767225600)
    assert(P.saison(nil) == nil)
    assert(P.saison(-1) == nil)
end)

verifier('recompense : entrées de la config, palier ou piste inconnus nil', function()
    local scarh = P.recompense(4, 'free')
    assert(scarh.id == 'scarh' and scarh.kind == 'arme' and scarh.qty == 1 and scarh.label == 'SCAR-H')
    assert(P.recompense(8, 'free') == nil)
    assert(P.recompense(20, 'free').kind == 'vehicule' and P.recompense(20, 'free').id == 'keyhawk')
    assert(P.recompense(30, 'free').kind == 'trefles' and P.recompense(30, 'free').qty == 1500)
    assert(P.recompense(13, 'premium') == nil)
    assert(P.recompense(30, 'premium').id == 'gstbisxl3' and P.recompense(30, 'premium').kind == 'vehicule')
    assert(P.recompense(31, 'free') == nil)
    assert(P.recompense(1, 'autre') == nil)
end)

verifier('rewards : 58 entrées uniques sur les 30 paliers des deux pistes', function()
    assert(#Config.Pass.Rewards == 58)
    local index = {}
    for _, recompense in ipairs(Config.Pass.Rewards) do
        local cle = tostring(recompense.niveau) .. ':' .. tostring(recompense.piste)
        assert(not index[cle], 'récompense en double : ' .. cle)
        index[cle] = recompense
    end
    for niveau = 1, P.totalNiveaux() do
        for _, piste in ipairs({ 'free', 'premium' }) do
            local r = index[niveau .. ':' .. piste]
            if (niveau == 8 and piste == 'free') or (niveau == 13 and piste == 'premium') then
                assert(r == nil)
                goto suivant
            end
            assert(r ~= nil, ('entrée manquante : %s:%s'):format(niveau, piste))
            assert(r.kind == 'trefles' or r.kind == 'arme' or r.kind == 'vehicule', r.kind)
            assert(type(r.qty) == 'number' and r.qty > 0)
            assert(type(r.label) == 'string' and #r.label > 0)
            if r.kind == 'trefles' then
                assert(r.id == 'trefles', 'les trèfles ont id = trefles')
            else
                assert(type(r.id) == 'string' and #r.id > 0 and r.qty == 1, 'arme ou véhicule : id et qty = 1')
            end
            ::suivant::
        end
    end
    assert(P.recompense(4, 'free') == index['4:free'], 'recompense doit rendre la table de la config')
    assert(P.recompense(4, 'premium') == index['4:premium'])
end)

verifier('photos : chaque arme porte son nom GTA du catalogue gf_core, chaque véhicule sa vignette', function()
    local function fichierPresent(chemin)
        local f = io.open(chemin, 'rb')
        if f then f:close() return true end
        return false
    end
    local catalogue = { Config = {} }
    assert(loadfile(root .. '/server-data/resources/[sol]/gf_core/config.lua', 't', catalogue))()
    local vignettes = root .. '/server-data/resources/[sol]/gf_thumbs/thumbs/'
    local armes, vehicules = 0, 0
    for _, r in ipairs(Config.Pass.Rewards) do
        if r.kind == 'arme' then
            armes = armes + 1
            local arme = catalogue.Config.Weapons[r.id]
            assert(arme ~= nil, 'arme absente du catalogue gf_core : ' .. r.id)
            assert(r.gta == arme.name, ('%s : gta %s, catalogue %s'):format(r.id, tostring(r.gta), arme.name))
            assert(fichierPresent(vignettes .. 'weapons/' .. r.gta .. '.png'), 'vignette absente : ' .. r.gta)
        elseif r.kind == 'vehicule' then
            vehicules = vehicules + 1
            assert(fichierPresent(vignettes .. 'vehicles/' .. r.id .. '.png'), 'vignette absente : ' .. r.id)
        end
    end
    assert(armes == 8 and vehicules == 3, ('8 armes et 3 véhicules attendus, trouvé %d et %d'):format(armes, vehicules))
end)

verifier('recuperable : palier atteint, premium exigé sur sa piste, une seule fois', function()
    local joueur = { xp = 80, premium = false, pris = {} }
    assert(P.recuperable(joueur, 1, 'free') == true)
    assert(P.recuperable(joueur, 2, 'free') == false)
    assert(P.recuperable(joueur, 1, 'premium') == false)
    local premium = { xp = 80, premium = true }
    assert(P.recuperable(premium, 1, 'premium') == true)
    premium.pris = { ['1:premium'] = true }
    assert(P.recuperable(premium, 1, 'premium') == false)
    assert(P.recuperable(joueur, 0, 'free') == false)
    assert(P.recuperable(joueur, 31, 'free') == false)
    assert(P.recuperable(nil, 1, 'free') == false)
    assert(P.recuperable(joueur, 1, 'bogus') == false)
end)

verifier('achatPremiumPossible : vrai seulement pour un joueur non premium', function()
    assert(P.achatPremiumPossible({ premium = false }) == true)
    assert(P.achatPremiumPossible({ premium = true }) == false)
    assert(P.achatPremiumPossible(nil) == false)
end)

verifier('totalNiveaux : 30 paliers', function()
    assert(P.totalNiveaux() == 30)
end)

verifier('propriétés (graine 42) : niveaux monotones, seuils croissants, mois enchaînés', function()
    math.randomseed(42)
    local xpTires = {}
    for i = 1, 1000 do xpTires[i] = math.random(0, 15000) end
    table.sort(xpTires)
    local precedent = -1
    for _, xp in ipairs(xpTires) do
        local niveau = P.niveauAtteint(xp)
        assert(niveau >= precedent, ('niveau non décroissant : %d puis %d (xp %d)'):format(precedent, niveau, xp))
        precedent = niveau
    end
    for n = 1, 29 do
        assert(P.seuil(n) < P.seuil(n + 1), ('seuil(%d) pas strictement croissant'):format(n))
    end
    for _ = 1, 1000 do
        local t = math.random(1767225600, 1828848000)
        local s = P.saison(t)
        assert(s ~= nil, ('saison(%d) nil'):format(t))
        assert(s.debut <= t, ('début après t : %d'):format(s.debut))
        assert(s.fin > t, ('fin pas après t : %d'):format(s.fin))
        assert(s.fin == P.saison(s.fin).debut, ('le mois suivant ne commence pas à %d'):format(s.fin))
    end
end)

verifier('mise en forme : aucune instruction après un end sur la même ligne (regles.lua)', function()
    local fichier = assert(io.open(base .. 'regles.lua', 'r'))
    local contenu = fichier:read('a')
    fichier:close()
    assert(not contenu:find('%f[%w_]end[ \t]+local%f[^%w_]'), 'end et local sur la même ligne')
end)

print(('Pass : %d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
