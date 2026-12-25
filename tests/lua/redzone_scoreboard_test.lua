-- =============================================================================
--  gf_redzone/server.lua : combien le tableau des scores coûte au réseau.
--  Le VRAI serveur est chargé dans l'ordre de son fxmanifest, avec 48, 100 et
--  300 joueurs et une mort toutes les 45 s par joueur.
--   - tableau fermé : 10 premiers + sa propre ligne, au plus toutes les 3 s et
--     seulement si ces lignes ont changé ;
--   - tableau ouvert (touche) ou fin de partie : tableau complet ;
--   - demandes du client validées et limitées en débit.
--  Lancement : lua5.4 tests/lua/redzone_scoreboard_test.lua
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')

local RESSOURCES = RACINE .. '/server-data/resources/[sol]/'

-- ---------------------------------------------------------------- Taille réseau
-- Taille msgpack d'une valeur (format des événements FiveM).
local function taille(v)
    local t = type(v)
    if t == 'nil' or t == 'boolean' then return 1 end
    if t == 'number' then
        if math.type(v) ~= 'integer' then return 9 end
        if v >= 0 and v < 128 then return 1 elseif v >= 0 and v < 256 then return 2 end
        return v >= 0 and v < 65536 and 3 or 9
    end
    if t == 'string' then return #v + (#v < 32 and 1 or #v < 256 and 2 or 3) end
    local n, total = 0, 0
    local liste = #v > 0
    for cle, valeur in pairs(v) do
        n = n + 1
        total = total + taille(valeur) + (liste and 0 or taille(cle))
    end
    return total + (n < 16 and 1 or 3)
end

-- ---------------------------------------------------------------- Faux serveur
local function scriptsServeur()
    local liste = {}
    local function ajouter(v)
        for _, f in ipairs(type(v) == 'table' and v or { v }) do liste[#liste + 1] = f end
    end
    local env = setmetatable({
        shared_script = ajouter, shared_scripts = ajouter,
        server_script = ajouter, server_scripts = ajouter,
    }, { __index = function() return function() end end })
    assert(loadfile(RESSOURCES .. 'gf_redzone/fxmanifest.lua', 't', env))()
    return liste
end

local function vec(x, y, z)
    return setmetatable({ x = x, y = y, z = z }, {
        __sub = function(a, b) return vec(a.x - b.x, a.y - b.y) end,
        __len = function(v) return math.sqrt(v.x ^ 2 + v.y ^ 2) end,
    })
end

local function nouveauServeur()
    local sv = { ms = 1000000, envois = {}, journal = {}, noms = {}, api = {}, ecarts = {}, signaux = {},
        tris = 0, assemblages = 0, peds = 0, positions = 0, lecturesNoms = 0 }
    local handlers, commandes, boucle, echantillon, centre = {}, {}, nil, nil, nil
    sv.vies, sv.cycle, sv.rappels, sv.jetons = {}, {}, {}, {}
    local comptes = require('visites')({
        uid = function(id) return 3000 + id end, jeton = function(id) return sv.jetons[id] or 'visite' end,
        reaffectee = function() return sv.reaffectee end,
    })
    local function ecouter(nom, fn)
        handlers[nom] = handlers[nom] or {}
        table.insert(handlers[nom], fn)
    end
    local core = setmetatable({
        GetMode = function() return 'redzone' end,
        IsDeathPending = function() return false end,
        CloseLife = function() return true end,
        Spawn = function(_, src) sv.vies[src] = (sv.vies[src] or 0) + 1 end,
        GetEquippedWeapons = function() return {} end,
        Peut = function()
            if sv.pendantDroit then sv.pendantDroit() end
            if sv.remplacer then sv.jetons[1]='autre' return sv.accord end
            return true
        end,
        Notify = function() sv.notices = (sv.notices or 0) + 1 end,
    }, { __index = function() return function() end end })
    local env = setmetatable({
        exports = setmetatable({ gf_core = core, gf_db = comptes,
            gf_maps = { GetActiveMaps = function() if sv.pendantCarte then sv.pendantCarte() end return {} end },
            gf_admin = { LogAction = function(_, src, nom)
                sv.actions = sv.actions or {}
                sv.actions[#sv.actions+1] = { auteur=src, commande=nom }
            end },
            gf_killcam = { RemainingMs = function() return sv.kc end } }, { __call = function(_, nom, fn) sv.api[nom] = fn end }),
        table = setmetatable({
            sort = function(...) sv.tris = sv.tris + 1 return table.sort(...) end,
            concat = function(...) sv.assemblages = sv.assemblages + 1 return table.concat(...) end,
        }, { __index = table }),
        os = setmetatable({ time = function() return sv.ms // 1000 end }, { __index = os }),
        print = function(texte) sv.journal[#sv.journal + 1] = texte end,
        vector2 = vec, vector3 = vec,
        AddEventHandler = ecouter, RegisterNetEvent = ecouter,
        RegisterCommand = function(nom, fn) commandes[nom] = fn end,
        TriggerEvent = function(nom, donnees)
            sv.signaux[nom] = donnees
            if nom:match('^gf:match') then
                T.equal(donnees.mode, 'redzone', 'mode du cycle')
                sv.cycle[#sv.cycle + 1] = nom:sub(9)
            end
        end,
        TriggerClientEvent = function(nom, cible, data)
            if nom == 'gf_redzone:map' then centre = data.center end
            sv.envois[#sv.envois + 1] = { nom = nom, cible = cible, data = data }
        end,
        CreateThread = function(fn) echantillon, boucle = boucle, coroutine.create(fn) end,
        Wait = function(ms) coroutine.yield(ms) end,
        SetTimeout = function(_, fn) sv.rappels[#sv.rappels + 1] = coroutine.create(fn) end,
        GetGameTimer = function() return sv.ms end,
        GetPlayerName = function(src)
            sv.lecturesNoms = sv.lecturesNoms + 1
            return sv.noms[src] or ('Joueur_%04d'):format(src)
        end,
        GetPlayerPed = function(src) sv.peds = sv.peds + 1 return sv.absent == src and 0 or src end,
        GetEntityCoords = function(src)
            sv.positions = sv.positions + 1
            return vec(centre.x + (sv.ecarts[src] or 0), centre.y, 0.0)
        end,
        GetVehiclePedIsIn = function(src) return sv.vehicule == src and 7 or 0 end,
        GetPlayerIdentifiers = function(src) -- moteur encore disponible pendant la panne du registre
            if sv.confirmerCompte then return { 'fivem:' .. (103000 + src) } end
        end,
        GetResourceState = function(r)
            if r == 'gf_db' then return sv.panne and 'stopped' or 'started' end
            if r == 'gf_admin' or r == 'gf_maps' then return 'started' end
            return r == 'gf_killcam' and sv.kc and 'started' or 'stopped'
        end,
        GetCurrentResourceName = function() return 'gf_redzone' end,
        GetPlayers = function() return {} end,
    }, { __index = _G })
    for _, fichier in ipairs(scriptsServeur()) do
        local autre, nom = fichier:match('^@([%w_]+)/(.+)$')
        local chemin = RESSOURCES .. (autre and (autre .. '/' .. nom) or ('gf_redzone/' .. fichier))
        assert(loadfile(chemin, 't', env))()
    end
    assert(coroutine.resume(boucle))
    assert(coroutine.resume(echantillon))
    function sv.echantillonner()
        sv.ms = sv.ms + 100
        local ok, delai = coroutine.resume(echantillon)
        assert(ok and delai == 100)
    end

    function sv.emettre(nom, src, ...)
        env.source = src
        for _, fn in ipairs(handlers[nom] or {}) do fn(...) end
    end
    function sv.reouverturePartielle(joueur)
        joueur = joueur or 1
        env.exports.gf_db = setmetatable({ Session = function(_, id)
            if id == joueur then return comptes:Session(id) end
        end }, { __index = comptes })
        sv.panne = false
        sv.jetons[joueur] = 'réouverture'
        sv.emettre('gf_db:sessionRouverte', 0, joueur, 'fivem:' .. (103000 + joueur), 'réouverture')
    end
    function sv.suspendre(oui)
        sv.panne = oui
        env.exports.gf_db = not oui and comptes or nil
    end
    function sv.rejoindre(src) sv.emettre('gf:modeJoined', src, src, 'redzone') end
    function sv.partir(src) sv.emettre('gf:modeLeft', src, src, 'redzone') end
    function sv.tuer(victime, tueur) sv.emettre('gf:playerKilled', tueur, victime, tueur, 'WEAPON', 'redzone') end
    function sv.ouvrir(src, oui) sv.emettre('gf_redzone:scoreboard', src, oui) end
    function sv.commande(nom, src) commandes[nom](src or 1) end
    function sv.secondes(n)
        for _ = 1, n do
            sv.ms = sv.ms + 1000
            local ok, erreur = coroutine.resume(boucle)
            assert(ok, erreur)
        end
    end
    -- Tableaux envoyés depuis le dernier appel (à un joueur, ou à tous).
    function sv.tableaux(cible)
        local liste = {}
        for _, e in ipairs(sv.envois) do
            if e.nom == 'gf_ui:scoreboard' and (not cible or e.cible == cible) then
                liste[#liste + 1] = e
            end
        end
        sv.envois = {}
        return liste
    end
    return sv
end

local function partie(nb)
    local sv = nouveauServeur()
    for src = 1, nb do sv.rejoindre(src) end
    sv.secondes(5)
    sv.tableaux()
    return sv
end

local function ligneDe(data, nom)
    for _, ligne in ipairs(data.rows) do
        if ligne.cells[2] == nom then return ligne end
    end
end

-- Les lectures du tireur ne sont pas répétées et un tir impossible
-- n'interroge jamais la victime. Carte initiale de rayon 70 m.
do
    local sv = partie(48)
    local function tir(attendu, peds, positions, motif)
        sv.peds, sv.positions = 0, 0
        T.equal(sv.api.AllowDamage(1, 2), attendu, motif)
        T.equal(sv.peds, peds, motif .. ' / personnages')
        T.equal(sv.positions, positions, motif .. ' / positions')
    end
    sv.absent = 1
    tir(false, 1, 0, 'tireur absent')
    sv.absent, sv.vehicule = nil, 1
    tir(false, 1, 0, 'tireur en voiture')
    sv.vehicule, sv.ecarts[1] = nil, 71.01
    tir(false, 1, 1, 'tireur dehors')
    sv.peds = 0
    sv.ecarts[101] = 80
    T.check(not sv.api.CanChangeWeapons(101), 'pas de casier Redzone pour un non-participant')
    T.equal(sv.peds, 0, 'aucune lecture pour un non-participant')
    T.check(sv.api.CanChangeWeapons(1), 'casier hors marge')
    T.equal(sv.peds, 1, 'un personnage pour le casier')
    sv.ecarts[1] = 71
    T.check(not sv.api.CanChangeWeapons(1), 'casier à la limite')
    tir(true, 2, 2, 'tireur juste dans la marge')
    sv.absent = 2
    tir(false, 2, 1, 'victime absente')
    sv.absent, sv.ecarts[2] = nil, 70
    tir(false, 2, 2, 'victime à la limite')
    sv.ecarts[2] = 68
    sv.echantillonner()
    tir(true, 2, 2, 'victime dedans')
    sv.ecarts[2] = 69.5
    sv.echantillonner()
    tir(false, 2, 2, 'victime en sortie rapide')
    sv.commande('endgame')
    tir(false, 0, 0, 'fin de partie')
    sv.echantillonner()
    T.equal(sv.positions, 0, 'aucune vitesse à échantillonner pendant le podium')
    sv.commande('nextmap')
    tir(true, 2, 2, 'nouvelle carte sans la vitesse de la précédente')
end

-- Une seule version du classement pour le HUD, le tableau et le podium.
do
    local sv = partie(100)
    local function hud(src)
        for i = #sv.envois, 1, -1 do
            local e = sv.envois[i]
            if e.nom == 'gf_ui:hud' and e.cible == src then return e.data end
        end
    end
    T.equal(sv.tris, 1, 'un tri initial malgré deux affichages')
    sv.tris, sv.assemblages = 0, 0
    sv.secondes(60)
    T.equal(sv.tris, 0, 'aucun tri pendant une minute stable')
    T.equal(sv.assemblages, 0, 'aucune clé de tableau reconstruite sans changement')
    T.equal(hud(1).timer, 535, 'le décompte continue')
    sv.lecturesNoms = 0
    for i = 2, 6 do sv.tuer(i, 1) end
    T.equal(sv.lecturesNoms, 0, 'le nom de la série est déjà connu à l’inscription')
    local annonces = 0
    for _,e in ipairs(sv.envois) do
        if e.nom == 'gf_ui:announce' and e.data.title:find('Joueur_0001', 1, true) then annonces = annonces + 1 end
    end
    T.equal(annonces, 100, 'la série du joueur inscrit est annoncée à chacun')
    sv.ouvrir(1, true)
    sv.secondes(4)
    T.equal(sv.tris, 1, 'un seul tri après les kills, y compris à l’ouverture')
    T.equal(hud(1).subtitle, 'Classement : 1er / 100', 'premier du classement')
    T.equal(hud(1).left.value, 5, 'HUD actualisé à la série')
    T.equal(hud(2).right.value, 1, 'la victime aussi')
    sv.partir(2)
    sv.secondes(1)
    T.equal(hud(1).subtitle, 'Classement : 1er / 99', 'HUD après départ')
    sv.rejoindre(2)
    sv.secondes(1)
    T.equal(hud(2).right.value, 0, 'retour sans la mort précédente')
    T.equal(hud(1).subtitle, 'Classement : 1er / 100', 'HUD après retour')
    sv.tris, sv.assemblages = 0, 0
    sv.commande('endgame')
    T.equal(sv.assemblages, 1, 'un seul assemblage du podium')
    sv.secondes(1)
    T.equal(sv.tris, 0, 'aucun tri supplémentaire pour le podium')
    T.equal(hud(1).subtitle, 'Nouvelle partie dans', 'fin malgré le classement inchangé')
    sv.commande('nextmap')
    sv.secondes(1)
    T.equal(hud(1).title, 'Redzone · Vespucci Beach', 'titre de la nouvelle carte')
    T.equal(hud(1).left.value, 0, 'nouvelle carte sans la série précédente')
end

-- Une mort toutes les 45 s par joueur, victime tirée au sort.
local function combat(sv, nb, duree)
    local du = 0.0
    for _ = 1, duree do
        du = du + nb / 45
        while du >= 1 do
            du = du - 1
            local victime = math.random(nb)
            sv.tuer(victime, math.random(nb))
        end
        sv.secondes(1)
    end
end

-- ---------------------------------------------------------------- Charge
math.randomseed(48)
for _, nb in ipairs({ 48, 100, 300 }) do
    local sv = partie(nb)
    combat(sv, nb, 120) -- mise en route : des scores variés
    sv.tableaux()
    combat(sv, nb, 60)
    local hud = 0
    for _, e in ipairs(sv.envois) do
        if e.nom == 'gf_ui:hud' then hud = hud + taille({ e.data }) end
    end
    local envois = sv.tableaux()
    local octets, parJoueur, trop = 0, {}, 0
    for _, e in ipairs(envois) do
        octets = octets + taille({ e.data })
        parJoueur[e.cible] = (parJoueur[e.cible] or 0) + 1
        if #e.data.rows > 11 then trop = trop + 1 end
    end
    print(('%3d joueurs : %5d tableaux en 60 s, %9.1f octets/s (HUD %8.1f octets/s)'):format(
        nb, #envois, octets / 60, hud / 60))
    T.check(#envois <= nb * 21, ('%d joueurs : au plus un tableau toutes les 3 s par joueur (%d)'):format(nb, #envois))
    T.check(#envois > 0, ('%d joueurs : le tableau suit la partie'):format(nb))
    T.equal(trop, 0, ('%d joueurs : tableau fermé, 11 lignes au plus'):format(nb))
    T.check(octets / 60 <= nb * 250, ('%d joueurs : 250 octets/s par joueur au plus (%.0f)'):format(nb, octets / 60 / nb))
    local plus = 0
    for _, n in pairs(parJoueur) do plus = math.max(plus, n) end
    T.check(plus <= 21, ('%d joueurs : aucun joueur au-dessus de 21 messages par minute (%d)'):format(nb, plus))
    -- Plus personne ne meurt : le dernier état part, puis plus rien.
    sv.secondes(5)
    sv.tableaux()
    sv.secondes(60)
    T.equal(#sv.tableaux(), 0, ('%d joueurs : rien ne change, rien ne part'):format(nb))
end

-- ---------------------------------------------------------------- Version légère
do
    local sv = partie(40)
    for victime = 2, 20 do
        for _ = 1, victime do sv.tuer(victime, 1) end -- plus le numéro est grand, plus il meurt
    end
    sv.secondes(6)
    local recus = sv.tableaux(20)
    local data = recus[#recus] and recus[#recus].data or { rows = {}, columns = {} }
    local function cellule(ligne, colonne) return data.rows[ligne] and data.rows[ligne].cells[colonne] end
    T.equal(#data.rows, 11, 'léger : 10 premiers et sa ligne')
    T.equal(data.total, 40, 'effectif complet du podium')
    T.equal(data.myRank, 40, 'rang personnel hors du top 10')
    T.equal(cellule(1, 1), '#1', 'léger : le premier en tête')
    T.equal(cellule(1, 2), 'Joueur_0001', 'léger : le premier est le meilleur')
    T.equal(cellule(10, 1), '#10', 'léger : le dixième ensuite')
    T.equal(cellule(11, 2), 'Joueur_0020', 'léger : ma ligne à la fin')
    T.equal(cellule(11, 1), '#40', 'léger : mon vrai rang')
    T.equal(cellule(11, 4), 20, 'léger : mes morts')
    T.equal(table.concat(data.columns, ','), 'Rang,Joueur,Kills,Morts,K/D,Meilleure série', 'léger : mêmes colonnes')
    T.equal(data.title, 'Redzone · Pillbox Hill', 'léger : même titre')

    -- Ma ligne change seule (hors des 10 premiers) : moi seul reçois un tableau.
    sv.secondes(5)
    sv.tableaux()
    sv.tuer(20, nil)
    sv.secondes(6)
    local envois = sv.tableaux()
    T.equal(#envois, 1, 'léger : seul le joueur concerné est prévenu')
    T.equal(envois[1] and envois[1].cible, 20, 'léger : c est bien lui')

    -- Le top 10 change : tout le monde reçoit un tableau, une seule fois.
    sv.tuer(21, 1)
    sv.secondes(6)
    T.equal(#sv.tableaux(), 40, 'léger : un top 10 changé part à tous, une fois')
end

do
    -- Premier du classement : pas de ligne en double.
    local sv = partie(40)
    sv.tuer(2, 1)
    sv.secondes(6)
    local recus = sv.tableaux(1)
    T.equal(#recus, 1, 'léger : un seul message pour un changement')
    T.equal(recus[1] and #recus[1].data.rows, 10, 'léger : le premier ne se voit pas deux fois')
end

do
    -- Changement juste après un envoi : il attend ses 3 s, mais il part.
    local sv = partie(40)
    sv.tuer(2, 1)
    sv.secondes(1)
    T.equal(#sv.tableaux(1), 1, 'cadence : le premier changement part à la seconde suivante')
    sv.tuer(3, 1)
    sv.secondes(2)
    T.equal(#sv.tableaux(1), 0, 'cadence : le deuxième attend')
    sv.secondes(1)
    local recus = sv.tableaux(1)
    T.equal(recus[1] and recus[1].data.rows[1].cells[3], 2, 'cadence : le deuxième part 3 s après le premier')
end

-- ---------------------------------------------------------------- Module seul
do
    -- Le classement (tri et noms de tous) est lu une seule fois par changement.
    local env = setmetatable({}, { __index = _G })
    assert(loadfile(RESSOURCES .. 'gf_redzone/tableau.lua', 't', env))()
    local M = env.GFRedzoneTableau
    local etat = M.nouveau({ top = 2, lightMs = 3000, fullMs = 2000 })
    local joueurs, lectures = { ['fivem:41'] = true, ['fivem:42'] = true, ['fivem:43'] = true, ['fivem:49'] = true }, 0
    local function lecture()
        lectures = lectures + 1
        return {
            title = 't', columns = { 'Joueur' }, comptes = { 'fivem:41', 'fivem:42', 'fivem:43' },
            rows = { { cells = { 'a' } }, { cells = { 'b' } }, { cells = { 'c' } } },
        }
    end
    local envois = M.envois(etat, joueurs, 1000, false, lecture)
    T.equal(#envois, 4, 'module : chacun reçoit son premier tableau')
    for _, e in ipairs(envois) do
        -- Le compte 49 n'est pas encore dans le classement : le haut seul, sans erreur.
        T.equal(#e.data.rows, e.compte == 'fivem:43' and 3 or 2, 'module : lignes du compte ' .. e.compte)
        T.check(not e.data.comptes and not e.data.compte, 'aucune identité privée dans la réponse')
    end
    for t = 2000, 60000, 1000 do T.equal(#M.envois(etat, joueurs, t, false, lecture), 0, 'module : rien de neuf') end
    M.ouvrir(etat, 'fivem:41', true)
    M.envois(etat, joueurs, 61000, false, lecture)
    M.envois(etat, joueurs, 62000, true, lecture)
    T.equal(lectures, 1, 'module : une seule lecture par changement')
    M.changer(etat)
    M.envois(etat, joueurs, 70000, true, lecture)
    T.equal(lectures, 2, 'module : relu après un changement')
end

-- ---------------------------------------------------------------- Ouverture
do
    local sv = partie(100)
    sv.ouvrir(7, true)
    local envois = sv.tableaux()
    T.equal(#envois, 1, 'ouverture : réponse immédiate, au seul demandeur')
    T.equal(envois[1] and envois[1].cible, 7, 'ouverture : au demandeur')
    T.equal(envois[1] and #envois[1].data.rows, 100, 'ouverture : tableau complet')
    T.check(envois[1] and ligneDe(envois[1].data, 'Joueur_0007'), 'ouverture : le demandeur y figure')

    -- Ouvert : il suit la partie en complet, les autres restent en léger.
    combat(sv, 100, 60)
    local complets, autres, autresComplets = 0, 0, 0
    for _, e in ipairs(sv.tableaux()) do
        if e.cible == 7 then
            complets = complets + 1
            T.equal(#e.data.rows, 100, 'ouvert : toujours complet')
        else
            autres = autres + 1
            if #e.data.rows > 11 then autresComplets = autresComplets + 1 end
        end
    end
    T.check(complets >= 29 and complets <= 31, ('ouvert : rafraîchi toutes les 2 s (%d)'):format(complets))
    T.check(autres > 0, 'ouvert : les autres reçoivent toujours leur tableau')
    T.equal(autresComplets, 0, 'ouvert : les autres restent en léger')

    -- Rien ne change : le tableau ouvert n'est pas renvoyé.
    sv.secondes(5)
    sv.tableaux()
    sv.secondes(30)
    T.equal(#sv.tableaux(), 0, 'ouvert : rien ne change, rien ne part')

    -- Fermer puis rouvrir sans changement : le joueur a déjà le bon tableau.
    sv.ouvrir(7, false)
    sv.secondes(5)
    sv.ouvrir(7, true)
    T.equal(#sv.tableaux(), 0, 'réouverture : rien à renvoyer')
    sv.ouvrir(7, false)

    -- Fermé : de nouveau en léger, puis complet à la réouverture.
    combat(sv, 100, 10)
    local legers = 0
    for _, e in ipairs(sv.tableaux(7)) do
        legers = legers + 1
        T.check(#e.data.rows <= 11, 'refermé : version légère')
    end
    T.check(legers >= 1, 'refermé : la version légère suit')
    sv.ouvrir(7, true)
    local rouvert = sv.tableaux(7)
    T.equal(rouvert[1] and #rouvert[1].data.rows, 100, 'réouverture : complet')

    -- Le départ d'un joueur oublie son tableau ouvert.
    sv.partir(7)
    sv.rejoindre(7)
    sv.secondes(1)
    local retour = sv.tableaux(7)
    T.equal(#retour, 1, 'retour : le tableau part dès la première seconde')
    T.check(retour[1] and #retour[1].data.rows <= 11, 'retour : tableau fermé, version légère')
end

do
    -- Un changement plus récent que la dernière seconde est déjà compté.
    local sv = partie(100)
    sv.tuer(60, 7)
    sv.ouvrir(7, true)
    local envois = sv.tableaux(7)
    local ligne = envois[1] and ligneDe(envois[1].data, 'Joueur_0007')
    T.equal(ligne and ligne.cells[3], 1, 'ouverture : scores à jour')
end

do
    -- Changement loin du top 10 et de ma ligne : rien en léger, mais le tableau
    -- complet rouvert plus tard doit le montrer.
    local sv = partie(100)
    for victime = 1, 20 do sv.tuer(victime, 100) end
    sv.secondes(6)
    sv.ouvrir(7, true)
    sv.ouvrir(7, false)
    sv.tableaux()
    sv.tuer(20, nil)
    sv.secondes(6)
    sv.tableaux()
    sv.ouvrir(7, true)
    local recus = sv.tableaux(7)
    local ligne = recus[1] and ligneDe(recus[1].data, 'Joueur_0020')
    T.equal(ligne and ligne.cells[4], 2, 'réouverture : un changement invisible en léger est compté')
end

do
    -- À 10 joueurs ou moins, la version légère est déjà complète.
    local sv = partie(10)
    sv.ouvrir(3, true)
    T.equal(#sv.tableaux(), 0, 'petit serveur : rien à renvoyer à l ouverture')
    -- À 11, seul le onzième a déjà tout : les autres reçoivent le complet.
    sv = partie(11)
    local total = 0
    for src = 1, 11 do
        sv.ouvrir(src, true)
        local recus = sv.tableaux(src)
        total = total + #recus
        for _, e in ipairs(recus) do T.equal(#e.data.rows, 11, 'onze joueurs : complet') end
    end
    T.equal(total, 10, 'onze joueurs : le onzième a déjà tout')
end

-- ---------------------------------------------------------------- Débit des demandes
do
    local sv = partie(100)
    for i = 1, 200 do
        sv.ms = sv.ms + 10
        if i % 5 == 0 then sv.tuer(50 + i % 50, 1) end
        sv.ouvrir(7, true)
        sv.ouvrir(7, false)
    end
    local n = #sv.tableaux()
    T.check(n >= 1 and n <= 10, ('demandes en rafale : une réponse au plus par ouverture acceptée, 10 par 5 s (%d)'):format(n))
    T.equal(#sv.journal, 1, 'demandes en rafale : un seul refus journalisé')
    T.check((sv.journal[1] or ''):find('[gf_redzone]', 1, true) ~= nil, 'refus : préfixe de la ressource')
    T.check((sv.journal[1] or ''):find('UID 3007', 1, true) ~= nil, 'refus : numéro du joueur')
    T.check((sv.journal[1] or ''):find('Joueur_0007', 1, true) ~= nil, 'refus rattaché au bon nom')

    -- La rafale passée, le joueur retrouve son tableau.
    sv.ms = sv.ms + 6000
    sv.tuer(99, 1)
    sv.ouvrir(7, true)
    T.equal(#sv.tableaux(7), 1, 'après la rafale : accepté')
end

do
    -- Quitter la redzone ne remet pas le compteur à zéro ; se déconnecter, oui
    -- (le numéro peut resservir à un autre joueur).
    local sv = partie(100)
    for _ = 1, 30 do sv.ouvrir(7, true) end
    sv.partir(7)
    sv.rejoindre(7)
    sv.tableaux()
    sv.ouvrir(7, true)
    T.equal(#sv.tableaux(7), 0, 'retour en redzone : toujours limité')
    T.equal(#sv.journal, 1, 'retour en redzone : refus déjà journalisé')
    sv.emettre('playerDropped', 7, 'quit')
    sv.partir(7)
    sv.rejoindre(7)
    sv.ouvrir(7, true)
    local recus = sv.tableaux(7)
    T.equal(recus[1] and #recus[1].data.rows, 100, 'nouveau joueur au même numéro : accepté')
    for _ = 1, 30 do sv.ouvrir(7, true) end
    T.equal(#sv.journal, 2, 'nouveau joueur au même numéro : refus journalisé')
end

-- Un ancien départ ne doit pas rendre le débit à un nouveau titulaire.
-- Une vraie réattribution, même sans notification de départ, repart de zéro.
for _,demande in ipairs({true,false,'invalide'}) do
    local sv = partie(12)
    for _ = 1, 21 do sv.ouvrir(7, true) sv.ouvrir(7, false) end
    sv.tableaux()
    sv.emettre('onResourceStop', 0, 'gf_db')
    sv.jetons[7] = 'réouverture'
    sv.ouvrir(7, demande)
    sv.emettre('gf_db:sessionRouverte', 0, 7, 'fivem:103007', 'réouverture')
    sv.tuer(11, 2)
    sv.ouvrir(7, true)
    T.equal(#sv.tableaux(7), 0, 'une requête avant la confirmation ne libère pas le débit, ' .. tostring(demande))
    T.equal(#sv.journal, 1, 'aucune nouvelle ligne de refus à la reprise, ' .. tostring(demande))
end
for _, reprise in ipairs({ false, true }) do
    local sv = partie(12)
    sv.reaffectee = true
    for _ = 1, 21 do sv.ouvrir(7, true) sv.ouvrir(7, false) end
    sv.tableaux()
    if reprise then
        sv.emettre('onResourceStop', 0, 'gf_db')
        sv.jetons[7] = 'réouverture'
        sv.emettre('gf_db:sessionRouverte', 0, 7, 'fivem:103007', 'réouverture')
    end
    sv.tuer(11, 2)
    sv.emettre('playerDropped', 7)
    for _, rappel in ipairs(sv.rappels) do assert(coroutine.resume(rappel)) end
    sv.ouvrir(7, true)
    T.equal(#sv.tableaux(7), 0, 'débit intact malgré le départ précédent, reprise ' .. tostring(reprise))
    T.equal(#sv.journal, 1, 'aucune nouvelle ligne de refus')
    sv.partir(7)
    sv.jetons[7] = 'autre connexion'
    sv.rejoindre(7)
    sv.tableaux()
    sv.ouvrir(7, true)
    T.equal(#sv.tableaux(7), 1, 'nouvelle visite indépendante malgré l’absence de départ')
    sv.ouvrir(7, 'invalide')
    T.equal(#sv.journal, 2, 'nouveau journal des refus')
end

do
    local sv = partie(12)
    for _ = 1, 21 do sv.ouvrir(7, true) end
    sv.partir(7)
    sv.jetons[7] = 'autre connexion'
    sv.rejoindre(7)
    sv.tableaux()
    sv.ouvrir(7, true)
    T.equal(#sv.tableaux(7), 1, 'le nouveau titulaire ne reçoit pas les limites de l’ancien')
end

do
    -- Un joueur honnête qui ouvre et ferme vite (5 fois en 5 s) n'est pas refusé.
    local sv = partie(100)
    for _ = 1, 5 do
        sv.ouvrir(7, true)
        sv.ms = sv.ms + 500
        sv.ouvrir(7, false)
        sv.ms = sv.ms + 500
    end
    T.equal(#sv.journal, 0, 'ouvertures rapides : aucun refus')
end

do
    -- Rouvert juste après un changement : le complet part tout de suite, puis
    -- rien tant que rien ne change.
    local sv = partie(100)
    sv.ouvrir(7, true)
    sv.ouvrir(7, false)
    sv.tuer(99, 1)
    sv.tableaux()
    sv.ouvrir(7, true)
    local recus = sv.tableaux(7)
    T.equal(#recus, 1, 'ouverture rapide : le complet part tout de suite')
    T.equal(recus[1] and #recus[1].data.rows, 100, 'ouverture rapide : il est complet')
    sv.secondes(3)
    T.equal(#sv.tableaux(7), 0, 'ouverture rapide : rien de plus sans changement')
end

do
    -- Un léger reçu pendant la fermeture remplace le complet du joueur : rouvert
    -- aussitôt, il doit recevoir le complet, pas le léger.
    local sv = partie(100)
    sv.ouvrir(7, true)
    sv.ouvrir(7, false)
    sv.tableaux()
    sv.tuer(2, 1) -- change le top 10 : version légère pour les fermés
    sv.secondes(1)
    local leger = sv.tableaux(7)
    T.equal(#leger, 1, 'léger fermé : reçu à la seconde suivante')
    T.check(leger[1] and #leger[1].data.rows <= 11, 'léger fermé : version légère')
    sv.ouvrir(7, true)
    local rouvert = sv.tableaux(7)
    T.equal(rouvert[1] and #rouvert[1].data.rows, 100, 'réouverture aussitôt après un léger : complet')
end

do
    -- Une fermeture n'est jamais refusée : elle arrête les envois complets.
    local sv = partie(100)
    for _ = 1, 30 do sv.ouvrir(7, true) end
    sv.ouvrir(7, false)
    sv.tableaux()
    combat(sv, 100, 10)
    local recus = sv.tableaux(7)
    T.check(#recus > 0, 'fermeture en pleine rafale : la version légère reprend')
    for _, e in ipairs(recus) do
        T.check(#e.data.rows <= 11, 'fermeture en pleine rafale : prise en compte')
    end
end

do
    -- Fermer ne fait aucun travail : le changement part à la seconde suivante.
    local sv = partie(100)
    sv.ouvrir(7, true)
    sv.tableaux()
    sv.tuer(7, 1)
    sv.ouvrir(7, false)
    T.equal(#sv.tableaux(), 0, 'fermeture : aucun envoi immédiat')
    sv.secondes(1)
    T.check(#sv.tableaux(7) == 1, 'fermeture : la version légère suit à la seconde suivante')
end

do
    -- Demandes invalides ou hors redzone : aucun envoi, aucune erreur.
    local sv = partie(100)
    for _, faux in ipairs({ 1, 0, 'true', {}, 1.5 }) do sv.ouvrir(7, faux) end
    sv.ouvrir(7, nil)
    T.equal(#sv.tableaux(), 0, 'demande invalide : ignorée')
    T.equal(#sv.journal, 1, 'demande invalide : journalisée une fois par minute')
    T.check((sv.journal[1] or ''):find('argument', 1, true) ~= nil, 'demande invalide : raison')
    sv.ms = sv.ms + 59999
    sv.ouvrir(7, 'true')
    T.equal(#sv.journal, 1, 'demande invalide : pas deux lignes dans la même minute')
    sv.ms = sv.ms + 1
    sv.ouvrir(7, 'true')
    T.equal(#sv.journal, 2, 'demande invalide : de nouveau journalisée une minute après')
    sv.ouvrir(500, true)
    T.equal(#sv.tableaux(), 0, 'joueur inconnu : ignoré')
    sv.partir(8)
    sv.secondes(3)
    sv.tableaux()
    sv.ouvrir(8, true)
    T.equal(#sv.tableaux(), 0, 'joueur parti : ignoré')
end

-- ---------------------------------------------------------------- Fin de partie
do
    local sv = partie(100)
    combat(sv, 100, 30)
    sv.secondes(6)
    sv.ouvrir(7, true) -- complet juste avant la fin : ne retarde pas le tableau final
    sv.tuer(50, 1)
    sv.tableaux()
    sv.commande('endgame')
    local montres = 0
    for _, e in ipairs(sv.envois) do
        if e.nom == 'gf_ui:scoreboard_show' and e.data == 15000 then montres = montres + 1 end
    end
    T.equal(montres, 100, 'fin : le tableau s affiche 15 s chez tous')
    sv.secondes(1)
    local envois, complets = sv.tableaux(), 0
    for _, e in ipairs(envois) do if #e.data.rows == 100 then complets = complets + 1 end end
    T.equal(#envois, 100, 'fin : un tableau par joueur')
    T.equal(complets, 100, 'fin : tableau complet pour tous')
    sv.ouvrir(7, false)
    sv.secondes(5)
    T.equal(#sv.tableaux(), 0, 'fin : rien de plus si rien ne change')

    -- Un départ pendant l'affichage : tableau complet à jour, jamais la version légère.
    sv.partir(100)
    sv.secondes(3)
    envois, complets = sv.tableaux(), 0
    for _, e in ipairs(envois) do if #e.data.rows == 99 then complets = complets + 1 end end
    T.equal(#envois, 99, 'fin : une mise à jour par joueur')
    T.equal(complets, 99, 'fin : la mise à jour est complète')

    -- Nouvelle partie : scores à zéro et nouveau titre dès la première seconde.
    local premier
    for _ = 1, 20 do
        sv.secondes(1)
        local carte = false
        for _, e in ipairs(sv.envois) do carte = carte or e.nom == 'gf_redzone:map' end
        local recus = sv.tableaux(9)
        if carte then
            premier = recus[1] and recus[1].data
            break
        end
    end
    T.equal(premier and premier.title, 'Redzone · Vespucci Beach', 'nouvelle partie : nouveau titre aussitôt')
    T.equal(premier and premier.rows[1].cells[3], 0, 'nouvelle partie : scores à zéro')
    T.check(premier and #premier.rows <= 11, 'nouvelle partie : retour à la version légère')

    -- /nextmap juste après : le nouveau titre n'attend pas les 3 s.
    sv.commande('nextmap')
    sv.secondes(1)
    local suivant = sv.tableaux(9)
    T.equal(suivant[1] and suivant[1].data.title, 'Redzone · Mirror Park', 'nextmap : titre aussitôt')
end

do
    -- Le nom d'un joueur part tel quel : c'est la page qui l'affiche comme du texte.
    local sv = nouveauServeur()
    sv.noms[1] = '<img src=x onerror=alert(1)>'
    sv.rejoindre(1)
    sv.secondes(1)
    local recus = sv.tableaux(1)
    T.equal(recus[1] and recus[1].data.rows[1].cells[2], '<img src=x onerror=alert(1)>', 'nom brut transmis')
end

local function reprendre(sv, i)
    local ok, err = coroutine.resume(sv.rappels[i])
    assert(ok, err)
end

for _,intermediaire in ipairs({'aucune', 'ouverture','fermeture','invalide'}) do
    local sv=partie(12)
    sv.reaffectee=true
    for _=1,21 do sv.ouvrir(7,true) sv.ouvrir(7,false) end
    sv.tableaux()
    sv.partir(7)
    sv.emettre('onResourceStop',0,'gf_db')
    sv.suspendre(true)
    sv.confirmerCompte=true
    sv.emettre('playerDropped',7)
    for i=1,#sv.rappels do reprendre(sv,i) end
    sv.suspendre(false)
    sv.jetons[7]='réouverture'
    if intermediaire=='ouverture' then sv.ouvrir(7,true) end
    if intermediaire=='fermeture' then sv.ouvrir(7,false) end
    if intermediaire=='invalide' then sv.ouvrir(7,'invalide') end
    sv.emettre('gf_db:sessionRouverte',0,7,'fivem:103007','réouverture')
    sv.rejoindre(7)
    sv.tableaux()
    sv.tuer(11,2)
    sv.ouvrir(7,true)
    T.equal(#sv.tableaux(7),0,'limite conservée après la sortie, '..intermediaire)
    T.equal(#sv.journal,1,'un seul diagnostic pour la même visite, '..intermediaire)
    sv.secondes(5)
    sv.tableaux()
    sv.tuer(11,2)
    sv.ouvrir(7,true)
    T.equal(#sv.tableaux(7),1,'nouvelle fenêtre après la sortie, '..intermediaire)
end

for _, cmd in ipairs({ 'endgame', 'nextmap' }) do
    local sv=partie(2)
    sv.pendantDroit=function()
        sv.pendantDroit=nil
        sv.commande('nextmap',2)
    end
    sv.commande(cmd,1)
    T.equal(table.concat(sv.cycle,','),'Started,Aborted,Started','la commande précédente expire, '..cmd)
    T.equal(#sv.actions,1,'une seule opération administrative, '..cmd)
    T.equal(sv.actions[1].auteur,2,'auteur de la rotation, '..cmd)
end
do
    local sv=partie(2)
    sv.pendantCarte=function() sv.jetons[1]='nouvelle' end
    sv.commande('nextmap',1)
    T.equal(#sv.cycle,1,'aucune clôture après la disparition du demandeur')
    T.equal(sv.actions,nil,'pas de commande au nom du remplaçant')
    T.equal(sv.vies[2],1,'le coéquipier reste dans la partie')
end

for _, cmd in ipairs({ 'nextmap', 'endgame' }) do
    for _, accord in ipairs({ true, false }) do
        local sv = partie(1)
        local nb = sv.notices
        sv.remplacer, sv.accord = true, accord
        sv.commande(cmd)
        T.equal(#sv.cycle, 1, 'commande annulée pour une autre visite, ' .. cmd)
        T.equal(sv.notices, nb, 'aucune réponse sur une autre visite, ' .. cmd)
    end
end

do
    for _, avant in ipairs({true,false}) do
        local jeu = partie(2)
        jeu.partir(1)
        jeu.suspendre(true)
        jeu.envois={}
        jeu.rejoindre(1)
        T.equal(jeu.vies[1],1,'aucune apparition sans visite')
        T.equal(#jeu.envois,0,'aucun envoi à une entrée non confirmée')
        if avant then jeu.tuer(1) end
        jeu.suspendre(false)
        jeu.jetons[1]='réouverture'
        jeu.emettre('gf_db:sessionRouverte', 0, 1, 'fivem:103001', 'réouverture')
        jeu.emettre('gf_db:sessionRouverte', 0, 1, 'fivem:103001', 'réouverture')
        T.equal(jeu.vies[1],2,'une seule admission confirmée après la reprise')
        T.equal(#jeu.rappels,0,'aucun retour hérité d’une place non confirmée')
        if not avant then jeu.tuer(1) end
        for i = 1, #jeu.rappels do reprendre(jeu, i) end
        T.equal(jeu.vies[1], avant and 2 or 3, 'entrée en panne puis mort '..(avant and 'avant' or 'après')..' la reprise')
        jeu.commande('endgame')
        local deces
        for _, ligne in ipairs(jeu.signaux['gf:matchResults'].rows) do
            if ligne.name == 'Joueur_0001' then deces = ligne.deaths end
        end
        T.equal(deces, avant and 0 or 1, 'seul le décès confirmé figure au classement')
        T.equal(jeu.signaux['gf:modeKill'] ~= nil, not avant, 'journal cohérent avec le classement')
    end
    local sv = partie(2)
    sv.suspendre(true)
    sv.tuer(1)
    sv.suspendre(false)
    sv.jetons[1] = 'réouverture'
    sv.emettre('gf_db:sessionRouverte', 0, 1, 'fivem:103001', 'réouverture')
    for i = 1, #sv.rappels do reprendre(sv, i) end
    T.equal(sv.vies[1], 2, 'retour après une mort survenue pendant le redémarrage de la base')
end

for _, camera in ipairs({ false, true }) do
    for _, action in ipairs({ 'normale', 'retour', 'carte', 'jeton', 'vie', 'autre mort', 'fin' }) do
        local sv = partie(2)
        sv.tuer(1, 2)
        if camera then
            sv.kc = 1100
            reprendre(sv, 1)
            sv.kc = 0
        end
        if action == 'retour' then sv.partir(1) sv.rejoindre(1)
        elseif action == 'carte' then sv.commande('nextmap')
        elseif action == 'jeton' then sv.jetons[1] = 'nouvelle'
        elseif action == 'vie' then sv.emettre('gf:spawned', 1, 1)
        elseif action == 'autre mort' then sv.tuer(1, 2)
        elseif action == 'fin' then sv.commande('endgame') end
        local initial = sv.vies[1]
        reprendre(sv, 1)
        T.equal(sv.vies[1], initial + (action == 'normale' and 1 or 0),
            'rappel de mort ' .. action .. ', caméra ' .. tostring(camera))
        if action == 'autre mort' then
            reprendre(sv, 2)
            T.equal(sv.vies[1], initial + 1, 'seul le dernier rappel est valable')
        end
    end
end

do
    local sv = partie(1)
    sv.partir(1)
    sv.rejoindre(1)
    sv.commande('nextmap')
    sv.commande('endgame')
    sv.partir(1)
    sv.rejoindre(1)
    sv.emettre('onResourceStop', 0, 'gf_redzone')
    sv.emettre('onResourceStop', 0, 'gf_core')
    T.equal(table.concat(sv.cycle, ','), 'Started,Aborted,Started,Aborted,Started,Ended,Results,Started,Aborted',
        'chaque partie possède une seule clôture, même à la rotation ou à l’arrêt')
end

do
    local sv = partie(1)
    sv.tuer(1)
    sv.jetons[1] = 'réouverture'
    sv.emettre('gf_db:sessionRouverte', 0, 1, 'fivem:103001', 'réouverture')
    sv.emettre('gf_db:sessionRouverte', 0, 1, 'fivem:103001', 'réouverture')
    T.equal(#sv.rappels, 2, 'nouvel ordre unique pour la même personne')
    reprendre(sv, 1)
    T.equal(sv.vies[1], 1, 'ancienne minuterie invalidée')
    reprendre(sv, 2)
    T.equal(sv.vies[1], 2, 'retour de la visite rouverte')
end

do
    local sv = partie(3)
    local debut = sv.signaux['gf:matchStarted'].joueurs[1]
    T.equal(debut.src, nil, 'aucune adresse dans le début de partie')
    T.equal(debut.compte, 'fivem:103001', 'premier compte de la partie')
    sv.tuer(2, 1)
    local mort = sv.signaux['gf:modeKill']
    T.equal(mort.victim.compte, 'fivem:103002', 'victime de la partie')
    T.equal(mort.killer.compte, 'fivem:103001', 'tireur de la partie')
    sv.noms[1] = 'Nouvelle arrivée'
    sv.jetons[1] = 'remplaçant'
    sv.tuer(3, 1)
    T.equal(sv.signaux['gf:modeKill'].killer, false, 'le remplaçant ne reçoit aucun point')
    sv.envois = {}
    sv.commande('endgame')
    sv.secondes(1)
    sv.ouvrir(1, true)
    local remis = 0
    for _, e in ipairs(sv.envois) do
        T.check(e.cible ~= 1, 'aucun envoi à la visite remplacée, ' .. e.nom)
        if e.nom == 'gf_ui:scoreboard' then
            remis = remis + 1
            T.equal(e.data.total, 2, 'même effectif dans le bilan et le tableau final')
            T.check(not ligneDe(e.data, sv.noms[1]), 'aucune ligne du remplaçant')
            T.equal(e.data.rows[1].cells[2], sv.signaux['gf:matchResults'].rows[1].name, 'même premier dans les deux bilans')
        end
    end
    T.equal(remis, 2, 'deux tableaux remis')
    local partieQuittee = sv.signaux['gf:participationRetiree'] or {}
    T.equal((partieQuittee.joueur or {}).compte, 'fivem:103001', 'retrait du compte inscrit')
    T.equal((partieQuittee.joueur or {}).jeton, 'visite', 'retrait de la visite inscrite')
    for _, p in ipairs(sv.signaux['gf:matchEnded'].participants) do
        T.equal(p.src, nil, 'aucune adresse dans les résultats')
        T.check(p.jeton ~= 'remplaçant', 'aucun remplaçant dans le bilan')
    end
end

do
    local sv = partie(3)
    sv.ouvrir(2, true)
    sv.tableaux()
    sv.jetons[1] = 'nouvelle'
    sv.secondes(3)
    local recus = sv.tableaux(2)
    T.equal(#recus, 1, 'cache du classement invalidé au changement de visite')
    T.equal(recus[1] and recus[1].data.total, 2, 'la place libérée ne reste pas dans les scores')
    sv.commande('nextmap')
    T.equal(sv.vies[1], 1, 'aucune réapparition de l’ancienne inscription à la rotation')
end

for _, rotations in ipairs({1, 2}) do
    local sv = partie(2)
    sv.commande('endgame')
    sv.suspendre(true)
    sv.secondes(15)
    if rotations == 2 then sv.secondes(1200) end
    T.equal(sv.vies[1],1,'aucune apparition sans visite active à la rotation')
    sv.suspendre(false)
    sv.jetons[1]='réouverture'
    for _ = 1, 2 do sv.emettre('gf_db:sessionRouverte',0,1,'fivem:103001','réouverture') end
    local cartes = 0
    for _, e in ipairs(sv.envois) do
        if e.cible == 1 and e.nom == 'gf_redzone:map' then
            cartes = cartes + 1
            T.equal(e.data.name,sv.signaux['gf:matchStarted'].map,'seule la dernière carte est envoyée')
        end
    end
    T.equal(cartes,1,'la dernière rotation est rattrapée une fois')
    T.equal(sv.vies[1],2,'une seule apparition à la réouverture')
    T.equal(sv.vies[2],1,'le second joueur attend encore sa propre confirmation')
end
do
    local sv = partie(4)
    sv.tuer(4,3)
    sv.partir(4)
    sv.jetons[3] = 'remplaçant'
    sv.commande('endgame')
    sv.secondes(1)
    local premier = sv.signaux['gf:matchEnded'].participants[1]
    T.check(premier.won, 'le premier du bilan est crédité')
    local vue = sv.tableaux(1)[1]
    T.equal(vue.data.rows[1].cells[2], premier.nom, 'même premier à égalité après exclusion')
end
do
    local sv = partie(2)
    sv.confirmerCompte = true
    sv.suspendre(true)
    sv.tuer(2, 1)
    T.equal((sv.signaux['gf:modeKill'].killer or {}).compte, 'fivem:103001', 'point du compte confirmé')
    T.equal(sv.signaux['gf:healGranted'], nil, 'aucun soin sur la seule confirmation du compte')
    T.equal(#sv.envois, 0, 'aucun envoi réseau sans visite confirmée')
end
do
    local sv = partie(1)
    sv.jetons[1] = 'remplaçant'
    sv.secondes(1)
    T.equal(table.concat(sv.cycle, ','), 'Started,Aborted', 'aucune partie fantôme après le dernier remplacement')
    sv.rejoindre(1)
    T.equal(table.concat(sv.cycle, ','), 'Started,Aborted,Started', 'nouvelle inscription indépendante')
end
do
    local sv=partie(2)
    sv.tuer(1,2)
    sv.confirmerCompte=true
    sv.suspendre(true)
    sv.reouverturePartielle()
    sv.envois={}
    sv.commande('endgame')
    sv.secondes(1)
    local premier = sv.signaux['gf:matchEnded'].participants[1]
    T.check(premier.won and premier.compte=='fivem:103002','vainqueur admis avant la panne')
    for _,e in ipairs(sv.envois) do
        T.check(e.cible~=2,'aucune remise avant réouverture, '..e.nom)
    end
    local vue = sv.tableaux(1)[1]
    T.equal(vue.data.total,2,'le gagnant fait partie du bilan affiché')
    T.equal(vue.data.rows[1].cells[2],premier.nom,'seconde place conservée par le joueur déjà réadmis')
    sv.suspendre(false)
    sv.noms[2]='Nom actualisé'
    sv.jetons[2]='retour'
    sv.emettre('gf_db:sessionRouverte',0,2,'fivem:103002','retour')
    sv.secondes(3)
    local retour=sv.tableaux(2)[1]
    T.equal(retour.data.rows[1].cells[2],premier.nom,'même nom au bilan après reprise')
end
-- À égalité exacte, l’ordre des confirmations après une panne et les
-- numéros choisis par le moteur ne déterminent ni le podium ni le gain.
for _, ordre in ipairs({ {1,2}, {2,1}, {9,1,7,4,6,2,5,8,3} }) do
    for _, actif in ipairs(ordre) do
        local sv = nouveauServeur()
        for _,id in ipairs(ordre) do sv.rejoindre(id) end
        sv.secondes(5)
        sv.ouvrir(actif, true)
        local avant = sv.tableaux(actif)
        sv.confirmerCompte = true
        sv.suspendre(true)
        sv.reouverturePartielle(actif)
        sv.commande('endgame', actif)
        sv.secondes(1)
        local apres = sv.tableaux(actif)
        local joueurs = sv.signaux['gf:matchEnded'].participants
        T.equal(#joueurs, #ordre, 'toutes les inscriptions confirmées sont classées')
        for rang, id in ipairs(ordre) do
            local attendu = 'fivem:' .. (103000 + id)
            local p = joueurs[rang]
            T.equal(p.compte, attendu, 'ordre stable de la visite ' .. id .. ' avec ' .. actif .. ' réadmis')
            T.equal(p.won, rang == 1, 'une seule victoire à égalité')
            T.equal(avant[#avant].data.rows[rang].cells[2], p.nom, 'même rang avant la coupure')
            T.equal(apres[#apres].data.rows[rang].cells[2], p.nom, 'même rang au résultat')
        end
    end
end

T.finish('tableau de la redzone')
