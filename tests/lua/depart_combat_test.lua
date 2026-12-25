-- =============================================================================
--  Quitter un combat compte comme une mort (SEC-21, ADR 0019).
--
--  1. gf_core/depart_combat.lua : la règle pure.
--  2. Les VRAIS scripts serveur de gf_core, gf_redzone, gf_attack, gf_maps,
--     gf_menu et gf_journal, chargés dans l'ordre de leur fxmanifest.lua et
--     reliés par un faux serveur (mêmes événements, mêmes exports, même horloge).
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local RESSOURCES = RACINE .. '/server-data/resources/[sol]/'
local ARME, AUTRE_ARME = 111, 222
local TEXTE_DEPART = 'Tu as quitté un combat : compté comme une mort.'

-- =============================================================================
--  1. Règle pure
-- =============================================================================
do
    local bac = F.sandbox()
    bac:load('server-data/resources/[sol]/gf_core/validation.lua')
    local present = pcall(function()
        bac:load('server-data/resources/[sol]/gf_core/depart_combat.lua')
    end)
    local D = bac.env.DepartCombat
    T.check(present and type(D) == 'table', 'gf_core/depart_combat.lua fournit DepartCombat')
    if D then
        local function cas(champs)
            local joueur = { actif = true, mode = 'redzone', protege = false, mort = false }
            for cle, valeur in pairs(champs or {}) do
                joueur[cle] = valeur
            end
            return joueur
        end
        T.equal(D.VOLONTAIRE, 'volontaire', 'raison annoncée par les appelants')
        T.equal(D.examiner('volontaire', cas()), true, 'départ volontaire en plein mode : à examiner')
        T.equal(D.examiner(nil, cas()), false, 'sans raison : décidé par le jeu')
        T.equal(D.examiner('jeu', cas()), false, 'autre raison : décidé par le jeu')
        T.equal(D.examiner(true, cas()), false, 'raison mal formée : décidé par le jeu')
        T.equal(D.examiner('volontaire', cas({ actif = false })), false, 'règle coupée dans config_serveur.lua')
        T.equal(D.examiner('volontaire', cas({ mode = 'lobby' })), false, 'au lobby : jamais en combat')
        T.equal(D.examiner('volontaire', { actif = true }), false, 'sans mode (connexion) : jamais en combat')
        T.equal(D.examiner('volontaire', cas({ protege = true })), false, 'protégé ou spectateur')
        T.equal(D.examiner('volontaire', cas({ mort = true })), false, 'déjà mort')
    end
end

-- =============================================================================
--  2. Faux serveur
-- =============================================================================
local function vecteur(x, y, z)
    return setmetatable({ x = x, y = y, z = z or 0.0 }, {
        __sub = function(a, b) return vecteur(a.x - b.x, a.y - b.y, a.z - b.z) end,
        __len = function(a) return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end,
    })
end

local function scriptsServeur(ressource)
    local fichiers = {}
    local function ajouter(valeur)
        for _, nom in ipairs(type(valeur) == 'table' and valeur or { valeur }) do
            -- MySQL (oxmysql) est factice : voir nouvelEnv.
            if not nom:find('^@oxmysql/') then fichiers[#fichiers + 1] = nom end
        end
    end
    local manifeste = setmetatable({
        shared_script = ajouter, shared_scripts = ajouter,
        server_script = ajouter, server_scripts = ajouter,
    }, { __index = function() return function() end end })
    assert(loadfile(RESSOURCES .. ressource .. '/fxmanifest.lua', 't', manifeste))()
    return fichiers
end

local function nouveau(ressources, reglages)
    local monde = {
        maintenant = 100000, joueurs = {}, evenements = {}, envois = {}, erreurs = {},
        commandes = {}, configs = {}, sql = {}, arretees = {}, admins = {},
    }
    local gestionnaires, exportes, taches, ordre = {}, {}, {}, 0

    local function programmer(ms, fn)
        ordre = ordre + 1
        taches[#taches + 1] = { due = monde.maintenant + (ms or 0), ordre = ordre, fn = fn }
    end

    local function executer(fn, ...)
        local fil = coroutine.create(fn)
        local function reprendre(...)
            local ok, delai = coroutine.resume(fil, ...)
            if not ok then
                monde.erreurs[#monde.erreurs + 1] = tostring(delai)
            elseif coroutine.status(fil) == 'suspended' then
                programmer(delai, reprendre)
            end
        end
        reprendre(...)
    end

    local function emettre(nom, source, ...)
        for _, g in ipairs(gestionnaires[nom] or {}) do
            local avant = g.env.source
            if source then g.env.source = source end
            executer(g.fn, ...)
            g.env.source = avant
        end
    end

    local function joueurDuPed(ped)
        for src, j in pairs(monde.joueurs) do
            if j.present and j.ped == ped then return src, j end
        end
        return nil
    end

    local instances = {}
    local function nouvelEnv(ressource)
        local env = setmetatable({}, { __index = _G })
        env._G = env
        env.print = function() end
        env.vector2, env.vector3 = vecteur, vecteur
        env.GetCurrentResourceName = function() return ressource end
        env.GetInvokingResource = function() return monde.appelant end
        env.GetResourceState = function(nom)
            return exportes[nom] and not monde.arretees[nom] and 'started' or 'missing'
        end
        env.GetGameTimer = function() return monde.maintenant end
        env.GetConvar = function(_, defaut) return defaut end
        env.LoadResourceFile = function() return nil end
        env.promise = { new = function() return { resolve = function() end } end }
        env.MySQL = { single = { await = function() return nil end } }
        env.MySQL.startTransaction = function(traiter)
            return traiter(function(sql, parametres)
                if sql:find('INSERT INTO gf_match_events', 1, true) then
                    monde.sql[#monde.sql + 1] = parametres
                    local _, nombre = sql:gsub('%b()', '')
                    return { affectedRows = nombre - 1 }
                end
                return { affectedRows = 1 }
            end)
        end

        local function ecouter(nom, fn)
            if not fn then return end
            gestionnaires[nom] = gestionnaires[nom] or {}
            table.insert(gestionnaires[nom], { env = env, fn = fn })
        end
        env.RegisterNetEvent, env.AddEventHandler = ecouter, ecouter
        env.AddStateBagChangeHandler = function() end
        env.TriggerEvent = function(nom, ...)
            monde.evenements[#monde.evenements + 1] = { nom = nom, args = table.pack(...) }
            emettre(nom, nil, ...)
        end
        env.TriggerClientEvent = function(nom, cible, ...)
            monde.envois[#monde.envois + 1] = { nom = nom, cible = cible, args = { ... } }
        end
        env.TriggerLatentClientEvent = env.TriggerClientEvent
        env.CancelEvent = function() end
        env.RegisterCommand = function(nom, fn) monde.commandes[nom] = fn end
        env.CreateThread = function(fn) executer(fn) end
        env.Wait = function(ms) coroutine.yield(ms) end
        env.SetTimeout = function(ms, fn) programmer(ms, function() executer(fn) end) end

        env.exports = setmetatable({}, {
            __call = function(_, nom, fn) exportes[ressource][nom] = fn end,
            __index = function(_, cible)
                local ressourceCible
                ressourceCible = setmetatable({}, { __index = function(_, nom)
                    local fn = exportes[cible] and exportes[cible][nom]
                    if not fn then error(('No such export %s in resource %s'):format(nom, cible), 2) end
                    -- Appel « exports.r:f(...) » (le proxy passé en premier) ou « exports[r][f](...) »
                    -- (arguments directs, comme server_modes.lua) : les deux se comportent comme dans FiveM.
                    return function(...)
                        local debut = (...) == ressourceCible and 2 or 1
                        local avant = monde.appelant
                        monde.appelant = ressource
                        local r = table.pack(pcall(fn, select(debut, ...)))
                        monde.appelant = avant
                        if not r[1] then error(r[2], 2) end
                        return table.unpack(r, 2, r.n)
                    end
                end })
                return ressourceCible
            end,
        })

        env.Player = function() return { state = { set = function() end } } end
        env.GetAllVehicles = function() return {} end
        env.GetPlayers = function()
            local liste = {}
            for src, j in pairs(monde.joueurs) do
                if j.present then liste[#liste + 1] = tostring(src) end
            end
            return liste
        end
        env.GetPlayerName = function(src)
            local j = monde.joueurs[src]
            return j and j.present and ('Joueur%d'):format(src) or nil
        end
        env.GetPlayerIdentifiers = function() return {} end
        env.IsPlayerAceAllowed = function(src) return monde.admins[src] == true end
        env.SetPlayerRoutingBucket = function(src, id) instances[src] = id end
        env.GetPlayerRoutingBucket = function(src) return instances[src] or 0 end
        env.SetRoutingBucketPopulationEnabled = function() end
        env.DropPlayer = function(src) monde:deconnecter(src) end
        env.GetPlayerPed = function(src)
            local j = monde.joueurs[src]
            return j and j.present and j.ped or 0
        end
        env.GetEntityHealth = function(ped) return select(2, joueurDuPed(ped)).sante end
        env.IsEntityDead = function(ped) return select(2, joueurDuPed(ped)).sante <= 0 end
        env.GetEntityCoords = function(ped) return select(2, joueurDuPed(ped)).pos end
        env.GetVehiclePedIsIn = function() return 0 end
        env.DoesEntityExist = function(ped) return joueurDuPed(ped) ~= nil end
        env.GetEntityType = function() return 1 end
        env.NetworkGetEntityFromNetworkId = function(id) return id end
        env.NetworkGetEntityOwner = function(ped) return joueurDuPed(ped) or -1 end
        env.DeleteEntity = function() end
        return env
    end

    -- ------------------------------------------------------------- pilotage
    function monde:joueur(src)
        self.joueurs[src] = { ped = 1000 + src, sante = 200, pos = vecteur(0.0, 0.0, 0.0), present = true }
        exportes.gf_core.SetMode(src, 'lobby')
    end

    function monde:avancer(ms)
        local fin = self.maintenant + ms
        while true do
            local choisi
            for i, t in ipairs(taches) do
                if t.due <= fin and (not choisi or t.due < taches[choisi].due
                    or (t.due == taches[choisi].due and t.ordre < taches[choisi].ordre)) then
                    choisi = i
                end
            end
            if not choisi then break end
            local tache = table.remove(taches, choisi)
            self.maintenant = math.max(self.maintenant, tache.due)
            tache.fn()
        end
        self.maintenant = fin
    end

    function monde:mode(src) return exportes.gf_core.GetMode(src) end
    function monde:exporte(nom, ...) return exportes.gf_core[nom](...) end
    function monde:retirerExport(nom) exportes.gf_core[nom] = nil end
    function monde:client(src, nom, ...) emettre(nom, src, ...) end
    function monde:taper(src, commande, ...)
        self.commandes[commande](src, { ... }, commande)
    end

    -- Tir accepté qui touche, vu par le serveur (l'émetteur est une chaîne).
    function monde:toucher(tireur, victime, arme)
        emettre('weaponDamageEvent', nil, tostring(tireur), {
            hitGlobalId = self.joueurs[victime].ped, weaponType = arme or ARME,
            weaponDamage = 30, hitComponent = 0, damageTime = self.maintenant, willKill = false,
        })
    end

    function monde:annoncer(victime, arme)
        emettre('baseevents:onPlayerKilled', victime, -1, { weaponhash = arme })
    end

    function monde:deconnecter(src)
        emettre('playerDropped', src, 'Exiting')
        self.joueurs[src].present = false
    end

    -- ------------------------------------------------------------- lectures
    function monde:emis(nom)
        local liste = {}
        for _, e in ipairs(self.evenements) do
            if e.nom == nom then liste[#liste + 1] = e.args end
        end
        return liste
    end

    function monde:recus(nom, cible)
        local liste = {}
        for _, e in ipairs(self.envois) do
            if e.nom == nom and (cible == nil or e.cible == cible) then liste[#liste + 1] = e.args[1] or false end
        end
        return liste
    end

    function monde:aLu(src, texte)
        for _, n in ipairs(self:recus('gf_ui:notify', src)) do
            if n.text == texte then return true end
        end
        return false
    end

    function monde:vider() self.evenements, self.envois, self.sql = {}, {}, {} end

    -- ------------------------------------------------------------ chargement
    for _, ressource in ipairs(ressources) do
        exportes[ressource] = {}
    end
    local comptes = dofile('tests/lua/lib/visites.lua')({
        uid = function(src) return src + 81000 end,
        route = function(uid) return uid - 81000 end,
    })
    exportes.gf_db = { Pret = function() return true end,
        Route = function(uid) return comptes:Route(uid) end,
        Session = function(src) return comptes:Session(src) end,
        MemeSession = function(...) return comptes:MemeSession(...) end,
    }
    for _, ressource in ipairs(ressources) do
        local env = nouvelEnv(ressource)
        local scripts = scriptsServeur(ressource)
        local config = 'config.lua'
        for _, nom in ipairs(scripts) do
            if nom == 'config_serveur.lua' then config = nom end
        end
        for _, fichier in ipairs(scripts) do
            -- '@gf_core/rate_limit.lua' : fichier partagé d'une autre ressource.
            local chemin = fichier:gsub('^@', '')
            if chemin == fichier then chemin = ressource .. '/' .. fichier end
            assert(loadfile(RESSOURCES .. chemin, 't', env))()
            if fichier == config then
                if ressource == 'gf_core' then env.Config.ShotValidation.enabled = false end
                local regler = reglages and reglages[ressource]
                if regler then regler(env.Config) end
            end
        end
        monde.configs[ressource] = env.Config
    end
    return monde
end

-- N joueurs dans la redzone, au centre de la zone, partie en cours.
local TOUTES = { 'gf_core', 'gf_redzone', 'gf_attack', 'gf_maps', 'gf_menu', 'gf_journal', 'gf_killcam' }
local function enRedzone(n, reglages)
    local monde = nouveau(TOUTES, reglages)
    for src = 1, n do
        monde:joueur(src)
        monde:exporte('SetMode', src, 'redzone')
    end
    local centre = monde:recus('gf_redzone:map', 1)[1].center
    for src = 1, n do
        monde.joueurs[src].pos = vecteur(centre.x, centre.y, centre.z)
    end
    monde:avancer(5000)
    monde:vider()
    return monde
end

-- Match d'Attaque en pleine manche. Renvoie le monde et les joueurs par camp.
local function enAttaque(n, reglages)
    reglages = reglages or {}
    reglages.gf_attack = function(c) c.PlayersToStart = n end
    local monde = nouveau(TOUTES, reglages)
    for src = 1, n do
        monde:joueur(src)
        monde:exporte('SetMode', src, 'attack')
    end
    local c = monde.configs.gf_attack
    monde:avancer((c.SelectTime + c.PlacementTime + 4) * 1000)
    local camps = { A = {}, B = {} }
    for src = 1, n do
        local camp = monde:exporte('GetTeam', src)
        table.insert(camps[camp], src)
    end
    monde:vider()
    return monde, camps
end

local function sansErreur(monde, message)
    T.equal(#monde.erreurs, 0, message .. ' : aucune erreur (' .. tostring(monde.erreurs[1]) .. ')')
end

local function aucuneMort(monde, message)
    T.equal(#monde:emis('gf:playerKilled'), 0, message .. ' : aucune mort')
    T.equal(#monde:emis('gf:modeKill'), 0, message .. ' : aucun kill compté')
    sansErreur(monde, message)
end

local function uneMort(monde, victime, tueur, message, arme)
    local morts, kills = monde:emis('gf:playerKilled'), monde:emis('gf:modeKill')
    T.equal(#morts, 1, message .. ' : une seule mort')
    T.equal(#kills, 1, message .. ' : compté une seule fois par le mode')
    if morts[1] then
        T.equal(morts[1][1], victime, message .. ' : la victime est celui qui part')
        T.equal(morts[1][2], tueur, message .. ' : le kill va au dernier tireur')
        T.equal(morts[1][3], arme or ARME, message .. ' : l\'arme vue par le serveur')
    end
    if kills[1] then
        T.equal(kills[1][1].victim.compte, 'fivem:' .. (181000 + victime), message .. ' : victime transmise aux statistiques')
        T.equal(kills[1][1].killer.compte, 'fivem:' .. (181000 + tueur), message .. ' : tueur transmis aux statistiques')
    end
    sansErreur(monde, message)
end

-- ----------------------------------------------------- Redzone : /lobby en combat
do
    local m = enRedzone(3)
    m:toucher(1, 2)
    m:avancer(2000)
    m:taper(2, 'lobby')
    uneMort(m, 2, 1, '/lobby en combat')
    T.equal(m:mode(2), 'lobby', 'quitter reste possible : le joueur est au lobby')
    T.equal(m:emis('gf:playerKilled')[1] and m:emis('gf:playerKilled')[1][4], 'redzone', 'la mort est comptée dans le mode quitté')
    T.equal(m:emis('gf:playerKilled')[1] and m:emis('gf:playerKilled')[1][5], true, 'la mort est marquée « départ »')
    T.equal(#m:emis('gf:modeLeft'), 1, 'le joueur quitte bien le mode')
    local ordre = {}
    for _, e in ipairs(m.evenements) do
        if e.nom == 'gf:playerKilled' or e.nom == 'gf:modeLeft' then ordre[#ordre + 1] = e.nom end
    end
    T.equal(ordre[1], 'gf:playerKilled', 'la mort est comptée avant la sortie du mode')
    T.check(m:aLu(2, TEXTE_DEPART), 'le joueur est prévenu')
    T.equal(#m:recus('gf_ui:kill', 1), 1, 'le tueur voit son kill')
    T.equal(#m:recus('gf_redzone:heal', 1), 1, 'le tueur est soigné comme pour un vrai kill')
    for src = 1, 3 do
        local ligne = m:recus('gf_ui:killfeed', src)[1]
        T.check(ligne and ligne.killer == 'Joueur1' and ligne.victim == 'Joueur2' and ligne.weapon == ARME,
            ('fil des morts du joueur %d'):format(src))
    end
    -- Suite : ni deuxième mort, ni réapparition dans la redzone.
    m:avancer(30000)
    uneMort(m, 2, 1, '30 s après le départ')
    local lobby = m.configs.gf_core.Lobby
    for _, opts in ipairs(m:recus('gf_core:spawn', 2)) do
        T.check(math.abs(opts.x - lobby.x) < 10, 'le partant n\'apparaît qu\'au lobby')
    end
    T.equal(#m:recus('gf_core:spawn', 2), 1, 'une seule apparition pour le partant')
    -- Série et score du tueur, lus dans son affichage.
    local affichage = m:recus('gf_ui:hud', 1)
    affichage = affichage[#affichage]
    T.equal(affichage.left.value, 1, 'un kill au tableau du tueur')
    T.equal(affichage.left.sub, 'Série : 1', 'la série du tueur avance')
end

-- Le deuxième départ du même combat n'est pas compté une deuxième fois.
do
    local m = enRedzone(3)
    m:toucher(1, 2)
    m:taper(2, 'lobby')
    m:taper(2, 'lobby')
    m:taper(2, 'redzone')
    m:taper(2, 'lobby')
    uneMort(m, 2, 1, 'allers-retours après un départ')
end

-- Série de kills du partant cassée, mort comptée : visible au classement.
do
    local m = enRedzone(3)
    m:toucher(2, 3)
    m.joueurs[3].sante = 0
    m:annoncer(3)
    m:avancer(1000)
    m:vider()
    m:toucher(1, 2)
    m:taper(2, 'attack')
    uneMort(m, 2, 1, '/attack en combat')
    T.equal(m:mode(2), 'lobby', '/attack ramène au lobby')
    local multi = m:recus('gf_ui:kill', 1)[1]
    T.equal(multi and multi.count, 1, 'multi-kill du tueur : premier kill')
end

-- Un multi-kill se poursuit avec un kill obtenu sur un départ.
do
    local m = enRedzone(4)
    m:toucher(1, 3)
    m.joueurs[3].sante = 0
    m:annoncer(3)
    m:toucher(1, 2)
    m:taper(2, 'lobby')
    local kills = m:recus('gf_ui:kill', 1)
    T.equal(#kills, 2, 'deux kills pour le tueur')
    T.equal(kills[2] and kills[2].count, 2, 'DOUBLÉ : la vraie mort puis le départ')
end

-- Le dernier tireur gagne, avec l'arme de son tir.
do
    local m = enRedzone(3)
    m:toucher(1, 2, ARME)
    m:toucher(3, 2, AUTRE_ARME)
    m:taper(2, 'lobby')
    uneMort(m, 2, 3, 'deux tireurs', AUTRE_ARME)
end

-- -------------------------------------------------------------- Pas en combat
do
    local m = enRedzone(2)
    m:taper(2, 'lobby')
    aucuneMort(m, 'jamais touché')
    T.equal(m:mode(2), 'lobby', 'jamais touché : retour au lobby')
    T.check(not m:aLu(2, TEXTE_DEPART), 'jamais touché : pas de message')
end
do
    local m = enRedzone(2)
    local fenetre = m.configs.gf_core.KillCreditWindow * 1000
    m:toucher(1, 2)
    m:avancer(fenetre - 1)
    m:taper(2, 'lobby')
    uneMort(m, 2, 1, 'juste avant la fin de la fenêtre')
end
do
    local m = enRedzone(2)
    local fenetre = m.configs.gf_core.KillCreditWindow * 1000
    m:toucher(1, 2)
    m:avancer(fenetre)
    m:taper(2, 'lobby')
    aucuneMort(m, 'dégât trop vieux')
    T.check(not m:aLu(2, TEXTE_DEPART), 'dégât trop vieux : pas de message')
end
do
    local m = enRedzone(3)
    m:toucher(1, 2)
    m:deconnecter(1)
    m:taper(2, 'lobby')
    aucuneMort(m, 'tireur déconnecté')
end
do
    local m = enRedzone(3)
    m:toucher(1, 2)
    m:taper(1, 'lobby')
    m:vider()
    m:taper(2, 'lobby')
    aucuneMort(m, 'tireur parti au lobby')
end
do
    local m = enRedzone(3)
    m:toucher(1, 2)
    local p = m.joueurs[1].pos
    m.joueurs[1].pos = vecteur(p.x + m.configs.gf_core.MaxKillDistance + 50, p.y, p.z)
    m:taper(2, 'lobby')
    aucuneMort(m, 'tireur trop loin (même contrôle que les kills)')
end
do
    -- Le tireur, lui, part sans rien perdre.
    local m = enRedzone(2)
    m:toucher(1, 2)
    m:taper(1, 'lobby')
    aucuneMort(m, 'le tireur non touché s\'en va')
end
do
    -- Déjà dans le mode demandé : rien ne change.
    local m = enRedzone(2)
    m:toucher(1, 2)
    m:taper(2, 'redzone')
    aucuneMort(m, '/redzone dans la redzone')
    T.equal(m:mode(2), 'redzone', '/redzone dans la redzone : on y reste')
end

-- -------------------------------------------------- Décidé par le jeu : sans frais
for _, raison in ipairs({ 'sans raison', 'raison inconnue' }) do
    local m = enRedzone(2)
    m:toucher(1, 2)
    m:exporte('SetMode', 2, 'lobby', raison == 'raison inconnue' and 'match' or nil)
    aucuneMort(m, 'SetMode ' .. raison)
    T.equal(m:mode(2), 'lobby', 'SetMode ' .. raison .. ' : au lobby')
end
do
    local m = enRedzone(3)
    m.admins[3] = true
    m:toucher(1, 2)
    m:taper(3, 'setmode', '2', 'lobby')
    T.equal(m:mode(2), 'redzone', '/setmode ignore le numéro de connexion')
    m:taper(3, 'setmode', '81002', 'lobby')
    aucuneMort(m, '/setmode d\'un admin')
    T.equal(m:mode(2), 'lobby', '/setmode d\'un admin : au lobby')
end
do
    local m = enRedzone(2)
    m.admins[1] = true
    m:toucher(1, 2)
    m:taper(1, 'endgame')
    m:taper(2, 'lobby')
    aucuneMort(m, 'fin de partie (joueur protégé)')
end
do
    -- Nouvelle partie lancée aussitôt : le dégât de l'ancienne ne compte plus.
    local m = enRedzone(2)
    m.admins[1] = true
    m:toucher(1, 2)
    m:taper(1, 'nextmap')
    m:taper(2, 'lobby')
    aucuneMort(m, 'nouvelle partie')
end
do
    local m = enRedzone(2)
    m:toucher(1, 2)
    m:exporte('Spawn', 2, { x = 0.0, y = 0.0, z = 0.0, spectator = true })
    m:taper(2, 'lobby')
    aucuneMort(m, 'spectateur')
end
do
    -- Protection posée sans réapparition (bouton du mode).
    local m = enRedzone(2)
    m:toucher(1, 2)
    m:exporte('SetProtected', 2, true)
    m:taper(2, 'lobby')
    aucuneMort(m, 'joueur protégé')
end
do
    -- Mode refusé (ressource arrêtée) : le joueur ne bouge pas, rien à compter.
    local m, camps = enAttaque(4)
    local victime, tireur = camps.A[1], camps.B[1]
    m:toucher(tireur, victime)
    m.arretees.gf_redzone = true
    m:taper(victime, 'redzone')
    aucuneMort(m, 'mode indisponible')
    T.equal(m:mode(victime), 'attack', 'mode indisponible : il reste en Attaque')
end

-- ------------------------------------------------------- Pas de double comptage
do
    local m = enRedzone(3)
    m:toucher(1, 2)
    m.joueurs[2].sante = 0
    m:annoncer(2)
    m:avancer(200)
    m:taper(2, 'lobby')
    uneMort(m, 2, 1, 'déjà mort, en attente de réapparition')
    T.check(not m:aLu(2, TEXTE_DEPART), 'déjà mort : pas de message de départ')
end
do
    -- Tirs sur le corps : la mort est déjà comptée.
    local m = enRedzone(3)
    m:toucher(1, 2)
    m.joueurs[2].sante = 0
    m:annoncer(2)
    m:toucher(3, 2)
    -- 2 s : au-delà du délai anti-doublon de 1,5 s, avant la réapparition (3 s).
    m:avancer(2000)
    m:taper(2, 'lobby')
    uneMort(m, 2, 1, 'tirs sur le corps puis départ')
end
do
    -- Réapparu puis touché de nouveau : c'est un nouveau combat.
    local m = enRedzone(3)
    m:toucher(1, 2)
    m.joueurs[2].sante = 0
    m:annoncer(2)
    m.joueurs[2].sante = 200
    -- Réapparition : 3 s, plus l'attente du clip de la killcam (Config.Video.WaitMs).
    m:avancer(3000 + m.configs.gf_killcam.Video.WaitMs + 1000)
    T.equal(#m:recus('gf_core:spawn', 2), 1, 'nouveau combat : le joueur est réapparu')
    m:vider()
    m:toucher(3, 2, AUTRE_ARME)
    m:taper(2, 'lobby')
    uneMort(m, 2, 3, 'nouveau combat après réapparition', AUTRE_ARME)
end
do
    -- La mort est annoncée mais pas encore vue par le serveur : une seule mort.
    local m = enRedzone(3)
    m:toucher(1, 2)
    m:annoncer(2)
    aucuneMort(m, 'mort annoncée, pas encore confirmée')
    m:taper(2, 'lobby')
    uneMort(m, 2, 1, 'départ pendant une mort annoncée')
    m.joueurs[2].sante = 0
    m:avancer(10000)
    uneMort(m, 2, 1, 'la mort annoncée ne compte pas en plus')
end
do
    -- Fausse annonce pour effacer la preuve, puis tir d'un autre joueur.
    local m = enRedzone(3)
    m:toucher(1, 2)
    m:annoncer(2)
    m:toucher(3, 2, AUTRE_ARME)
    m:taper(2, 'lobby')
    uneMort(m, 2, 1, 'annonce puis autre tir : le kill reste au premier')
end
do
    -- Mort annoncée sans aucun tireur (chute) : le départ ne crédite personne.
    local m = enRedzone(3)
    m:annoncer(2)
    m:taper(2, 'lobby')
    aucuneMort(m, 'chute annoncée puis départ')
end
do
    -- Annonce en attente effacée par une nouvelle apparition décidée par le jeu.
    local m = enRedzone(3)
    m.admins[3] = true
    m:toucher(1, 2)
    m:annoncer(2)
    m:taper(3, 'nextmap')
    m:taper(2, 'lobby')
    aucuneMort(m, 'annonce d\'avant la nouvelle partie')
end
do
    -- L'annonce du client arrive juste après le départ : pas de deuxième mort.
    local m, camps = enAttaque(4)
    local victime, tireur = camps.A[1], camps.B[1]
    m:toucher(tireur, victime)
    m:taper(victime, 'redzone')
    m.joueurs[victime].sante = 0
    m:annoncer(victime, ARME)
    m:avancer(1000)
    uneMort(m, victime, tireur, '/redzone depuis l\'Attaque puis annonce en retard')
    T.equal(m:emis('gf:playerKilled')[1] and m:emis('gf:playerKilled')[1][4], 'attack', 'comptée en Attaque, pas en Redzone')
    T.equal(m:mode(victime), 'redzone', 'le joueur est bien passé en Redzone')
end
do
    -- Vie à 0, mort ni annoncée ni encore constatée (SEC-03) : partir ne l'efface pas.
    local m = enRedzone(3)
    m:toucher(1, 2)
    m.joueurs[2].sante = 0
    m:taper(2, 'lobby')
    uneMort(m, 2, 1, 'vie à 0 pas encore constatée, puis départ')
    m.joueurs[2].sante = 200
    m:annoncer(2)
    m:avancer(20000)
    uneMort(m, 2, 1, 'annonce en retard d\'une mort comptée au départ')
end
do
    -- Même chose vers un autre mode : l'annonce arrive après l'anti-doublon (1,5 s).
    local m, camps = enAttaque(4)
    local victime, tireur = camps.A[1], camps.B[1]
    m:toucher(tireur, victime)
    m.joueurs[victime].sante = 0
    m:taper(victime, 'redzone')
    m:avancer(2000)
    m:annoncer(victime)
    uneMort(m, victime, tireur, 'annonce en retard dans le nouveau mode')
end
do
    -- Mourir remet la série de kills à zéro.
    local m = enRedzone(4)
    local function tuer(tireur, victime)
        m:toucher(tireur, victime)
        m.joueurs[victime].sante = 0
        m:annoncer(victime)
        m.joueurs[victime].sante = 200
    end
    tuer(1, 2)
    tuer(1, 3)
    local vus = m:recus('gf_ui:kill', 1)
    T.equal(vus[2] and vus[2].count, 2, 'deux kills enchaînés : doublé')
    tuer(4, 1)
    m:vider()
    tuer(1, 4)
    vus = m:recus('gf_ui:kill', 1)
    T.equal(vus[1] and vus[1].count, 1, 'mort entre deux kills : la série repart à un')
end
do
    -- Départ compté pendant une annonce en attente : l'annonce ne revient pas ensuite.
    local m = enRedzone(3)
    m:toucher(1, 2)
    m:annoncer(2)
    m:toucher(3, 2)
    m:taper(2, 'lobby')
    uneMort(m, 2, 1, 'annonce en attente : le premier tireur vu garde le kill')
end
do
    -- Dernier tireur trop loin : le départ ne compte pas, et la preuve reste.
    local m = enRedzone(3)
    m:toucher(1, 2)
    m.joueurs[1].pos = vecteur(m.configs.gf_core.MaxKillDistance + 5000.0, 0.0)
    m:taper(2, 'lobby')
    aucuneMort(m, 'dernier tireur trop loin')
end
do
    -- Aller-retour rapide : pas de réapparition en trop dans la redzone.
    local m = enRedzone(3)
    m:toucher(1, 2)
    m:taper(2, 'lobby')
    m:taper(2, 'redzone')
    m:vider()
    m:avancer(3000 + m.configs.gf_killcam.Video.WaitMs + 1000) -- réapparition, clip attendu
    T.equal(#m:recus('gf_core:spawn', 2), 0, 'retour rapide : aucune réapparition en retard')
end
do
    -- Une vraie mort fait toujours réapparaître (redzone).
    local m = enRedzone(3)
    m:toucher(1, 2)
    m.joueurs[2].sante = 0
    m:annoncer(2)
    m:avancer(3000 + m.configs.gf_killcam.Video.WaitMs + 1000) -- réapparition, clip attendu
    T.equal(#m:recus('gf_core:spawn', 2), 1, 'vraie mort : une réapparition')
    T.equal(m:emis('gf:playerKilled')[1][5], nil, 'vraie mort : pas marquée « départ »')
end

-- --------------------------------------------------------------- Attaque de zone
do
    local m, camps = enAttaque(2)
    local victime, tireur = camps.A[1], camps.B[1]
    m:toucher(tireur, victime)
    m:taper(victime, 'lobby')
    uneMort(m, victime, tireur, 'Attaque à deux, /lobby en combat')
    local manches = m:emis('gf:roundEnded')
    T.equal(#manches, 1, 'la manche se termine par élimination')
    T.equal(manches[1] and manches[1][1].gagnant, 'B', 'le camp du tueur gagne la manche')
    m:avancer(5000)
    for _, a in ipairs(m:recus('gf_ui:announce', victime)) do
        T.check(a.title ~= 'Éliminé', 'le partant ne reçoit pas « Éliminé, tu regardes tes alliés »')
    end
    T.equal(#m:recus('gf_attack:spectate', victime), 0, 'le partant ne devient pas spectateur')
end
do
    local m, camps = enAttaque(4)
    local victime, tireur = camps.A[1], camps.B[1]
    m:toucher(tireur, victime)
    m:taper(victime, 'lobby')
    uneMort(m, victime, tireur, 'Attaque à quatre, /lobby en combat')
    T.equal(#m:emis('gf:roundEnded'), 0, 'un allié reste en vie : la manche continue')
end
do
    -- Le jeu renvoie tout le monde au lobby : personne ne perd rien.
    local m, camps = enAttaque(2)
    local victime, tireur = camps.A[1], camps.B[1]
    m:toucher(tireur, victime)
    m:exporte('SetMode', victime, 'lobby')
    aucuneMort(m, 'retour au lobby par le jeu (Attaque)')
end
do
    -- Les règles pures : un départ ne programme ni spectateur ni réapparition.
    local bac = F.sandbox()
    bac:load('server-data/resources/[sol]/gf_attack/rules.lua')
    local R = bac.env.AttackRules
    local function types(phase, depart)
        local etat = R.nouveau({
            PlayersToStart = 2, MaxPlayers = 10, WinRounds = 3, EndDelayMs = 6000, MatchEndDelayMs = 15000,
        }, function() return 1 end)
        for src, camp in pairs({ [1] = 'A', [2] = 'B', [3] = 'A' }) do
            etat.equipes[src], etat.vivants[src] = camp, true
            etat.stats[src] = { kills = 0, deaths = 0 }
        end
        etat.phase = phase
        local vus = {}
        for _, e in ipairs(R.mort(etat, 1, 2, 1000, depart)) do
            vus[e.type .. (e.modele and (':' .. e.modele) or '')] = true
        end
        T.equal(etat.stats[1].deaths, 1, phase .. ' : mort comptée')
        T.equal(etat.stats[2].kills, 1, phase .. ' : kill compté')
        return vus, etat
    end
    local vus, etat = types('live', true)
    T.check(not vus['annonce:elimine'], 'départ : pas d\'annonce d\'élimination')
    T.check(not vus.spectateurDiffere, 'départ : pas de passage en spectateur')
    T.check(vus.vivant and etat.vivants[1] == false, 'départ : plus en vie pour la manche')
    T.check(vus.statistiquesKill and vus.recompenseKevlar, 'départ : kill et kevlar du tueur')
    vus = types('waiting', true)
    T.check(not vus.placementDiffere, 'départ hors manche : pas de réapparition')
    vus = types('live', nil)
    T.check(vus['annonce:elimine'] and vus.spectateurDiffere, 'vraie mort : annonce et spectateur')
    vus = types('waiting', nil)
    T.check(vus.placementDiffere, 'vraie mort hors manche : réapparition')
end

-- ----------------------------------------------- Autres départs voulus par le joueur
do
    local m = enRedzone(2)
    m.admins[2] = true
    m:toucher(1, 2)
    m:taper(2, 'editor')
    uneMort(m, 2, 1, 'éditeur de cartes ouvert en combat')
end
do
    local m = enRedzone(2)
    m.admins[2] = true
    m:toucher(1, 2)
    m:taper(2, 'startround')
    uneMort(m, 2, 1, '/startround tapé en combat')
    T.equal(m:mode(2), 'attack', '/startround : passé en Attaque')
end
do
    -- DÉCISION À PRENDRE (ADR 0019) : QUITTER ferme la session, ce n'est pas un changement
    -- de mode. Tant que l'utilisateur n'a pas tranché, le comportement d'origine est gardé.
    local m = enRedzone(2)
    m:toucher(1, 2)
    m:client(2, 'gf_menu:quit')
    aucuneMort(m, 'bouton QUITTER en combat (décision en attente)')
    T.equal(m.joueurs[2].present, false, 'bouton QUITTER : déconnecté')
    T.equal(#m:emis('gf:modeLeft'), 1, 'bouton QUITTER : sorti du mode une fois')
end
do
    local m = enRedzone(2)
    m:client(2, 'gf_menu:quit')
    aucuneMort(m, 'bouton QUITTER hors combat')
    T.equal(m.joueurs[2].present, false, 'bouton QUITTER hors combat : déconnecté')
end

-- ------------------------------------------------- Coupure de connexion : sans frais
do
    local m = enRedzone(2)
    m:toucher(1, 2)
    m:deconnecter(2)
    m:avancer(10000)
    aucuneMort(m, 'connexion perdue en combat')
end
do
    -- L'identifiant du joueur parti mort est réutilisé : l'ancien état est oublié.
    local m = enRedzone(3)
    m:toucher(1, 2)
    m.joueurs[2].sante = 0
    m:annoncer(2)
    m:deconnecter(2)
    m:exporte('SetProtected', 1, false)
    m.joueurs[2].present, m.joueurs[2].sante = true, 200
    m:vider()
    m:client(2, 'gf_core:ready')
    m:exporte('SetMode', 2, 'redzone')
    m:toucher(1, 2)
    m:taper(2, 'lobby')
    uneMort(m, 2, 1, 'joueur revenu puis parti en combat')
end

-- Départ hors combat : aucun délai anti-doublon posé, une mort juste après compte.
do
    local m = enRedzone(3)
    m:taper(2, 'lobby')
    m:taper(2, 'redzone')
    m:vider()
    m:toucher(1, 2)
    m.joueurs[2].sante = 0
    m:annoncer(2)
    uneMort(m, 2, 1, 'mort juste après un départ hors combat')
end

-- Killcam : un départ ne demande pas de clip au tueur ; une vraie mort, si (témoin positif).
local function echantillon(t)
    return { t = t, x = 0.0, y = 0.0, z = 0.0, h = 0.0, cx = 0.0, cy = 0.0, cz = 0.0,
        rx = 0.0, ry = 0.0, rz = 0.0, a = false, s = false, w = 0, v = 0 }
end
local function tamponTueur(m)
    local lot = {}
    for i = 1, 5 do lot[i] = echantillon(i) end
    m:client(1, 'gf_killcam:samples', lot)
end
do
    local video = function(c) c.Video.Enabled = true end
    local m = enRedzone(2, { gf_killcam = video })
    tamponTueur(m)
    m:toucher(1, 2)
    m:taper(2, 'lobby')
    m:avancer(4000)
    T.equal(#m:recus('gf_killcam:clipRequest', 1), 0, 'killcam : aucun clip demandé pour un départ')
    sansErreur(m, 'killcam, départ')
end
do
    local video = function(c) c.Video.Enabled = true end
    local m = enRedzone(2, { gf_killcam = video })
    tamponTueur(m)
    m:toucher(1, 2)
    m.joueurs[2].sante = 0
    m:annoncer(2)
    m:avancer(4000)
    T.equal(#m:recus('gf_killcam:clipRequest', 1), 1, 'killcam : une vraie mort demande le clip au tueur')
    sansErreur(m, 'killcam, mort')
end

-- ------------------------------------------------------------- Interrupteur, journal
do
    local m = enRedzone(2, { gf_core = function(c) c.CombatLeaveIsDeath = false end })
    m:toucher(1, 2)
    m:taper(2, 'lobby')
    aucuneMort(m, 'règle coupée dans config_serveur.lua')
    T.equal(m:mode(2), 'lobby', 'règle coupée : retour au lobby')
end
do
    local function lignesMort(partir)
        local m = enRedzone(2)
        m:toucher(1, 2)
        if partir then
            m:taper(2, 'lobby')
        else
            m.joueurs[2].sante = 0
            m:annoncer(2)
        end
        m:avancer(4000)
        local lignes = {}
        for _, parametres in ipairs(m.sql) do
            for _, p in ipairs(parametres) do
                if type(p) == 'string' and p:find('"arme"', 1, true) and p:find('"tueur"', 1, true) then
                    lignes[#lignes + 1] = p
                end
            end
        end
        return lignes
    end
    local depart, vraie = lignesMort(true), lignesMort(false)
    T.equal(#depart, 1, 'journal : une ligne pour le départ')
    T.check(depart[1] and depart[1]:find('"depart":true', 1, true), 'journal : le départ est marqué')
    T.equal(#vraie, 1, 'journal : une ligne pour la vraie mort')
    T.check(vraie[1] and not vraie[1]:find('"depart"', 1, true), 'journal : la vraie mort ne change pas')
end

T.finish('depart_combat_test')
