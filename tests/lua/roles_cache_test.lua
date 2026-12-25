-- =============================================================================
--  Tests du cache des rôles (gf_core/roles.lua) : cache court par licence,
--  une seule lecture SQL en vol par licence (les appels simultanés attendent le
--  même résultat), retrait immédiat par definirRole même pendant une lecture en
--  vol, aucune erreur mise en cache, purge au départ du joueur.
--  Lecture SQL asynchrone simulée par des coroutines : la suite contrôle quand
--  la réponse arrive. Lancement : lua tests/lua/roles_cache_test.lua
-- =============================================================================

local function racineDuDepot()
    local surcharge = os.getenv('GF_ROOT')
    if surcharge and surcharge ~= '' then return surcharge end
    local info = debug.getinfo(1, 'S')
    local chemin = info and info.source and info.source:sub(1, 1) == '@' and info.source:sub(2) or ''
    chemin = chemin:gsub('\\', '/')
    if chemin ~= '' and chemin:sub(1, 1) ~= '/' and not chemin:match('^%a:/') then chemin = './' .. chemin end
    local prefixe = chemin:match('^(.*)/tests/lua/roles_cache_test%.lua$')
    if prefixe and prefixe ~= '' then return prefixe end
    return '.'
end

local GF = racineDuDepot() .. '/server-data/resources/[sol]/gf_core/'

local reussis, echecs = 0, 0
local function verifier(nom, fonction)
    local ok, erreur = pcall(fonction)
    if ok then
        reussis = reussis + 1
        print('ok      ' .. nom)
    else
        echecs = echecs + 1
        print('ECHEC   ' .. nom .. '\n        ' .. tostring(erreur))
    end
end
local function egal(attendu, obtenu, message)
    if attendu ~= obtenu then
        error(('%s : attendu %s, obtenu %s'):format(message, tostring(attendu), tostring(obtenu)), 2)
    end
end

-- Promesse minimale (promise.new / resolve / Citizen.Await) : les attendants
-- sont repris par coroutine.resume quand la promesse est résolue.
local function nouvellePromesse()
    local p = { resolue = false, valeur = nil, attentes = {} }
    function p:resolve(valeur)
        self.resolue = true
        self.valeur = valeur
        for _, co in ipairs(self.attentes) do coroutine.resume(co) end
    end
    function p:attendre()
        if not self.resolue then
            self.attentes[#self.attentes + 1] = coroutine.running()
            coroutine.yield()
        end
        return self.valeur
    end
    return p
end

local monde, registre
-- Le cache vit dans le module : l'horloge ne revient jamais en arrière d'un test à l'autre.
local function reinitialiser()
    local temps = monde and monde.temps or 0
    monde = {
        identifiants = { [1] = { 'license:L1' }, [3] = { 'license:L3' } },
        noms = { [1] = 'Fondateur', [3] = 'Modo' },
        aces = { [1] = true },
        roles = { ['fivem:100003'] = 'moderateur' },
        dbPrete = true, dbErreur = false, asynchrone = false,
        selects = 0, temps = temps + 60000,
    }
end

local env = setmetatable({}, { __index = _G })
env.print = function() end
env.promise = { new = nouvellePromesse }
env.Citizen = { Await = function(p) return p:attendre() end }
env.GetPlayerIdentifiers = function(src) return monde.identifiants[src] or {} end
env.GetPlayerName = function(src) return monde.noms[src] end
env.IsPlayerAceAllowed = function(src) return monde.aces[src] end
env.IsPrincipalAceAllowed = function() return false end
env.GetResourceState = function() return 'started' end
env.SetTimeout = function(delai, action) assert(delai == 0) monde.suivant = action end
env.GetGameTimer = function() return monde.temps end
registre = { provided = {}, handlers = {} }
env.AddEventHandler = function(nom, fn) registre.handlers[nom] = fn end
env.exports = setmetatable({}, {
    __call = function(_, nom, fn) registre.provided[nom] = fn end,
    __index = function(_, nom)
        if nom == 'gf_db' then
            return dofile('tests/lua/lib/comptes.lua')({ Pret = function() return monde.dbPrete end }, function(src)
                if monde.absent == src then return end
                for _, identifiant in ipairs(monde.identifiants[src] or {}) do
                    if identifiant:match('^fivem:%d+$') then return identifiant, monde.jeton, src, monde.reaffectee end
                end
                return 'fivem:' .. (100000 + src), monde.jeton, src, monde.reaffectee
            end)
        end
        return nil
    end,
})
env.MySQL = {
    -- Lecture groupée : toute la table gf_admin_roles (équipe seulement) en une requête.
    query = {
        await = function(sql)
            monde.selects = monde.selects + 1
            if monde.asynchrone then return coroutine.yield({ sql = sql }) end
            if monde.dbErreur then error('oxmysql : connexion perdue') end
            local lignes = {}
            for licence, role in pairs(monde.roles) do lignes[#lignes + 1] = { license = licence, role = role } end
            return lignes
        end,
    },
    single = {
        await = function(sql, params)
            monde.selects = monde.selects + 1
            if monde.asynchrone then
                -- La réponse est donnée par la suite : la coroutine reste suspendue.
                return coroutine.yield({ sql = sql, params = params })
            end
            if monde.dbErreur then error('oxmysql : connexion perdue') end
            local role = monde.roles[params[1]]
            if role == nil then return nil end
            return { role = role }
        end,
    },
    update = {
        await = function(sql, params)
            if sql:find('INSERT INTO gf_admin_roles', 1, true) then monde.roles[params[1]] = params[2] end
            if sql:find('DELETE FROM gf_admin_roles', 1, true) then monde.roles[params[1]] = nil end
            return 1
        end,
    },
}

reinitialiser()
assert(loadfile(racineDuDepot() .. '/server-data/resources/[sol]/gf_db/visites.lua', 't', env))()
for _, fichier in ipairs({ 'config.lua', 'config_serveur.lua', 'droits.lua', 'bans_pur.lua', 'roles.lua' }) do
    assert(loadfile(GF .. fichier, 't', env))()
end

local function peut(...) return registre.provided.Peut(...) end
local function definir(...) return registre.provided.DefinirRole(...) end

verifier('réglage : durée du cache lue dans config_serveur.lua (5 s)', function()
    egal(5000, env.Config.RoleCacheMs, 'Config.RoleCacheMs')
end)

verifier('cache : une seule lecture SQL pendant la durée du cache', function()
    reinitialiser()
    egal(true, peut(3, 'kick'), 'premier appel')
    egal(true, peut(3, 'kick'), 'second appel')
    egal(1, monde.selects, 'une seule lecture pour deux appels')
    monde.temps = monde.temps + 6000
    egal(true, peut(3, 'kick'), 'appel après la durée du cache')
    egal(2, monde.selects, 'relecture après expiration')
end)

verifier('lecture unique : trois appels simultanés attendent la même lecture SQL', function()
    reinitialiser()
    monde.asynchrone = true
    local resultats, co = {}, {}
    for i = 1, 3 do
        co[i] = coroutine.create(function() resultats[i] = peut(3, 'kick') end)
    end
    local _, requete = coroutine.resume(co[1])
    egal('table', type(requete), 'premier appel suspendu sur une requête SQL')
    coroutine.resume(co[2])
    coroutine.resume(co[3])
    egal(1, monde.selects, 'une seule requête SQL en vol pour trois appels')
    coroutine.resume(co[1], { role = 'moderateur' })
    monde.asynchrone = false
    egal(true, resultats[1] == true and resultats[2] == true and resultats[3] == true,
        'les trois appels reçoivent le même rôle')
end)

verifier('retrait pendant une lecture en vol : agit tout de suite, la lecture ne réécrit pas l’ancien rôle', function()
    reinitialiser()
    monde.asynchrone = true
    local resultat
    local co = coroutine.create(function() resultat = peut(3, 'kick') end)
    coroutine.resume(co)
    monde.asynchrone = false
    egal(true, definir(1, 3, 'aucun'), 'retrait accepté')
    coroutine.resume(co, { role = 'moderateur' })
    egal(false, resultat, 'la lecture révoquée ne donne aucun droit')
    egal(false, peut(3, 'kick'), 'après retrait : refus immédiat')
end)

verifier('le contrôle est refusé si la visite change pendant la lecture du rôle', function()
    reinitialiser()
    monde.asynchrone = true
    local resultat
    local co = coroutine.create(function() resultat = peut(3, 'kick') end)
    assert(coroutine.resume(co))
    monde.jeton = 'reconnexion'
    assert(coroutine.resume(co, { role = 'moderateur' }))
    egal(false, resultat, 'ancienne demande sans droit sur la nouvelle visite')
    monde.asynchrone = false
end)

verifier('retrait du rôle de l’auteur pendant la lecture du rôle de la cible', function()
    reinitialiser()
    monde.noms[2] = 'Joueur'
    egal(true, peut(3, 'kick'), 'modérateur avant la demande')
    monde.asynchrone = true
    local resultat
    local co = coroutine.create(function() resultat = peut(3, 'kick', 2) end)
    assert(coroutine.resume(co))
    assert(coroutine.status(co) == 'suspended')
    monde.asynchrone = false
    egal(true, definir(0, 3, 'aucun'), 'retrait')
    assert(coroutine.resume(co, nil))
    egal(false, resultat, 'le rôle retiré ne donne aucun droit sur la cible')
end)

verifier('erreur de lecture : jamais gardée en cache', function()
    reinitialiser()
    monde.dbErreur = true
    egal(false, peut(3, 'kick'), 'lecture en erreur : refus')
    monde.dbErreur = false
    egal(true, peut(3, 'kick'), 'relecture immédiate, sans cache d’erreur')
    egal(2, monde.selects, 'deux lectures')
end)

verifier('départ du joueur : son rôle en cache est purgé', function()
    reinitialiser()
    egal(true, peut(3, 'kick'), 'lecture initiale')
    env.source = 3
    registre.handlers.playerDropped()
    egal(true, peut(3, 'kick'), 'après départ : relecture')
    egal(2, monde.selects, 'une relecture après le départ')
end)

for _, groupe in ipairs({ false, true }) do
    verifier('départ tardif sur une adresse réutilisée, lecture groupée ' .. tostring(groupe), function()
        reinitialiser()
        monde.asynchrone, monde.reaffectee, monde.jeton = true, true, 'nouvel occupant'
        local resultat
        local co = coroutine.create(function()
            if groupe then
                resultat = registre.provided.Roles({ 3 })[3] == 'moderateur'
            else
                resultat = peut(3, 'kick')
            end
        end)
        assert(coroutine.resume(co))
        assert(coroutine.status(co) == 'suspended')
        env.source = 3
        registre.handlers.playerDropped()
        if monde.suivant then monde.suivant() end
        local ligne = { role = 'moderateur', license = 'fivem:100003' }
        assert(coroutine.resume(co, groupe and {ligne} or ligne))
        egal(true, resultat, 'le rôle de la bonne visite est disponible')
        monde.asynchrone = false
        egal(true, peut(3, 'kick'), 'même rôle en cache')
        egal(1, monde.selects, 'une seule lecture')
        registre.handlers.playerDropped()
        monde.absent = 3
        if monde.suivant then monde.suivant() end
        monde.absent, monde.jeton = nil, 'nouvelle connexion'
        egal(true, peut(3, 'kick'), 'rôle relu au retour')
        egal(2, monde.selects, 'cache purgé lors du vrai départ')
    end)
end

verifier('même compte revenu sur une autre adresse avant le signal du moteur', function()
    reinitialiser()
    monde.jeton = 'première visite'
    egal(true, peut(3, 'kick'), 'rôle lu sur la première adresse')
    monde.absent, monde.jeton = 3, 'reconnexion'
    monde.identifiants[7] = { 'fivem:100003' }
    monde.asynchrone = true
    local resultat
    local co = coroutine.create(function() resultat = peut(7, 'kick') end)
    assert(coroutine.resume(co))
    egal('suspended', coroutine.status(co), 'une autre visite impose une relecture')
    env.source = 3
    registre.handlers.playerDropped()
    if monde.suivant then monde.suivant() end
    if coroutine.status(co) == 'suspended' then assert(coroutine.resume(co, { role = 'moderateur' })) end
    egal(true, resultat, 'rôle valide sur la nouvelle visite')
    monde.asynchrone = false
    egal(true, peut(7, 'kick'), 'cache de la nouvelle visite conservé')
    egal(2, monde.selects, 'une lecture par visite du compte')
end)

-- Lecture groupée (export Roles) : une requête au plus pour toute une liste.
verifier('roles : 300 joueurs = une seule lecture SQL ; le fondateur (ACE) ne lit rien', function()
    reinitialiser()
    monde.roles['fivem:100052'] = 'admin'
    local ids = { 1 }
    for i = 10, 309 do
        ids[#ids + 1] = i
        monde.identifiants[i] = { 'license:P' .. i }
        monde.noms[i] = 'P' .. i
    end
    local resultat = registre.provided.Roles(ids)
    egal(1, monde.selects, 'une seule requête SQL pour 300 joueurs')
    egal('fondateur', resultat[1], 'fondateur par ACE')
    egal('admin', resultat[52], 'membre de l’équipe')
    egal('joueur', resultat[11], 'hors équipe')
end)

verifier('roles : un second appel pendant la durée du cache ne relit rien', function()
    reinitialiser()
    local ids = {}
    for i = 10, 60 do
        ids[#ids + 1] = i
        monde.identifiants[i] = { 'license:P' .. i }
        monde.noms[i] = 'P' .. i
    end
    registre.provided.Roles(ids)
    registre.provided.Roles(ids)
    egal(1, monde.selects, 'une seule lecture pour deux appels')
end)

verifier('roles : retrait par DefinirRole : visible tout de suite, une relecture de plus', function()
    reinitialiser()
    local premier = registre.provided.Roles({ 3 })
    egal('moderateur', premier[3], 'rôle lu')
    egal(1, monde.selects, 'lecture initiale')
    egal(true, definir(1, 3, 'aucun'), 'retrait accepté')
    local apres = registre.provided.Roles({ 3 })
    egal('joueur', apres[3], 'retrait visible immédiatement')
    egal(2, monde.selects, 'une relecture après le retrait')
end)

verifier('roles : base en erreur = joueur, rien gardé en cache ; base absente = joueur sans lecture', function()
    reinitialiser()
    monde.dbErreur = true
    egal('joueur', registre.provided.Roles({ 3 })[3], 'erreur de lecture : aucun rôle')
    monde.dbErreur = false
    egal('moderateur', registre.provided.Roles({ 3 })[3], 'relecture immédiate, sans cache d’erreur')
    reinitialiser()
    monde.dbPrete = false
    egal('joueur', registre.provided.Roles({ 3 })[3], 'base absente : aucun rôle')
    egal(0, monde.selects, 'base absente : aucune requête')
end)

verifier('roles : entrées validées : entiers 1 à 65535 seulement, texte et décimales ignorés ; 1024 entrées valides au plus par appel', function()
    reinitialiser()
    local resultat = registre.provided.Roles({ 'x', 1.5, 0, 65536, 3, '4' })
    egal(nil, resultat['x'], 'texte ignoré')
    egal(true, resultat[3] ~= nil and resultat[4] ~= nil, 'entiers valides traités')
    local compte = 0
    for _ in pairs(resultat) do compte = compte + 1 end
    egal(2, compte, 'seuls 3 et 4 retenus')
    local grande = {}
    for i = 1, 1100 do grande[i] = i end
    local r2 = registre.provided.Roles(grande)
    egal(nil, r2[1025], 'au-delà de 1024 entrées valides par appel : ignoré')
end)

verifier('roles : lecture groupée partie avant un retrait : son résultat n’est pas gardé en cache', function()
    reinitialiser()
    monde.asynchrone = true
    local co = coroutine.create(function() registre.provided.Roles({ 3 }) end)
    local _, requete = coroutine.resume(co)
    egal('table', type(requete), 'lecture groupée suspendue')
    monde.asynchrone = false
    egal(true, definir(1, 3, 'aucun'), 'retrait pendant la lecture')
    coroutine.resume(co, { { license = 'fivem:100003', role = 'moderateur' } })
    egal('joueur', registre.provided.Roles({ 3 })[3], 'après le retrait : pas d’ancien rôle en cache')
end)

verifier('roles : identifiants de session jusqu’à 65535 acceptés, 65536 refusé', function()
    reinitialiser()
    monde.identifiants[1025] = { 'license:P1025' }
    monde.identifiants[65535] = { 'license:P65535' }
    monde.roles['fivem:165535'] = 'admin'
    local resultat = registre.provided.Roles({ 1025, 65535, 65536 })
    egal('joueur', resultat[1025], 'identifiant 1025 traité')
    egal('admin', resultat[65535], 'identifiant 65535 traité')
    egal(nil, resultat[65536], 'identifiant 65536 refusé')
end)

print(('%d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
