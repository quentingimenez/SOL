-- =============================================================================
--  Tests T2 des bannissements (gf_core/bans.lua) chargés dans un bac à sable :
--  contrôle à la connexion (deferrals, délai maximal, base en erreur, revérifi-
--  cation), pose et levée d'un ban selon la hiérarchie, ban hors ligne par nom,
--  liste sans identifiant. Aucune comparaison sur l'adresse IP.
--  Lancement (depuis la racine du dépôt) : lua tests/lua/bans_connexion_test.lua
-- =============================================================================

local function racineDuDepot()
    local surcharge = os.getenv('GF_ROOT')
    if surcharge and surcharge ~= '' then return surcharge end
    local info = debug.getinfo(1, 'S')
    local chemin = info and info.source and info.source:sub(1, 1) == '@' and info.source:sub(2) or ''
    chemin = chemin:gsub('\\', '/')
    if chemin ~= '' and chemin:sub(1, 1) ~= '/' and not chemin:match('^%a:/') then chemin = './' .. chemin end
    local prefixe = chemin:match('^(.*)/tests/lua/bans_connexion_test%.lua$')
    if prefixe and prefixe ~= '' then return prefixe end
    return '.'
end

local GF = racineDuDepot() .. '/server-data/resources/[sol]/gf_core/'
local MAINTENANT = os.time()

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
local function contient(texte, morceau)
    return type(texte) == 'string' and texte:find(morceau, 1, true) ~= nil
end

-- Registre persistant : les modules y enregistrent handlers et exports une fois.
local registre = { handlers = {}, provided = {} }
local monde
local function reinitialiser()
    -- Horloge croissante : le cache des rôles (module gf_core) expire entre deux tests.
    local temps = monde and monde.temps or 0
    monde = {
        temps = temps + 60000,
        identifiants = {
            [1] = { 'fivem:1', 'license:L1' }, [2] = { 'license:L2', 'ip:10.0.0.2', 'fivem:100002' },
            [3] = { 'license:L3', 'fivem:100003' }, [4] = { 'license:L4', 'fivem:100004' },
            [5] = { 'license:L5', 'discord:55', 'fivem:100005' },
        },
        noms = { [1] = 'Fondateur', [2] = 'Helper', [3] = 'Modo', [4] = 'Admin', [5] = 'Joueur' },
        aces = { [1] = true },
        principaux = {},
        roles = { ['fivem:100002'] = 'helper', ['fivem:100003'] = 'moderateur', ['fivem:100004'] = 'admin' },
        bans = {},          -- lignes renvoyées à la recherche par identifiant
        bansParId = {},     -- [id] = { auteur_role, levee_ts }
        statsParNom = {},   -- [nom] = { licence, ... } (gf_stats_players)
        inserts = {}, updates = {}, requetes = {},
        dbPrete = true, dbErreur = false,
        prochainId = 100,
        drops = {}, timers = {}, threads = {},
        attentes = 0,
        journal = {},      -- lignes de console (print) du module gf_core
        natifErreur = false, -- vrai : les natifs d'ACE lèvent une erreur
    }
end

local env = setmetatable({}, { __index = _G })
env.print = function(texte) monde.journal[#monde.journal + 1] = tostring(texte) end
env.Wait = function() monde.attentes = monde.attentes + 1 end
env.GetGameTimer = function() return monde.temps end
env.promise = { new = function() return { resolve = function() end } end }
env.Citizen = { Await = function() error('attente inattendue dans un test synchrone') end }
env.GetPlayerIdentifiers = function(src) return monde.identifiants[src] or {} end
env.GetPlayers = function() return monde.connectes or {} end
env.GetPlayerName = function(src) return monde.noms[src] end
env.IsPlayerAceAllowed = function(src)
    if monde.natifErreur then error('natif ACE en erreur') end
    return monde.aces[src]
end
env.IsPrincipalAceAllowed = function(principal)
    if monde.natifErreur then error('natif ACE en erreur') end
    return monde.principaux[principal] == true
end
env.GetResourceState = function() return monde.arretBase and 'stopped' or 'started' end
env.DropPlayer = function(src, msg) monde.drops[#monde.drops + 1] = { src = src, msg = msg } end
env.AddEventHandler = function(nom, fn) registre.handlers[nom] = fn end
env.SetTimeout = function(ms, fn) monde.timers[#monde.timers + 1] = { ms = ms, fn = fn } end
env.CreateThread = function(fn) monde.threads[#monde.threads + 1] = fn end
env.exports = setmetatable({}, {
    __call = function(_, nom, fn) registre.provided[nom] = fn end,
    __index = function(_, nom)
        if nom == 'gf_db' then
            return dofile('tests/lua/lib/comptes.lua')({ Pret = function() return monde.dbPrete end }, function(src)
                if monde.absent == src then return end
                for _, identifiant in ipairs(monde.identifiants[src] or {}) do
                    if identifiant:match('^fivem:%d+$') then return identifiant, monde.jeton end
                end
                return 'fivem:' .. (100000 + src), monde.jeton
            end)
        end
        return nil
    end,
})

local function panne(sql)
    monde.requetes[#monde.requetes + 1] = sql
    if monde.dbErreur then error('oxmysql : connexion perdue') end
end

env.MySQL = {
    query = {
        await = function(sql, params)
            panne(sql)
            if monde.pendantLecture then monde.pendantLecture() end
            if sql:find('gf_stats_players', 1, true) then
                local lignes = {}
                for _, licence in ipairs(monde.statsParNom[params[1]] or {}) do
                    lignes[#lignes + 1] = { identifier = licence }
                end
                return lignes
            end
            local lignes = {}
            for _, ban in ipairs(monde.bans) do
                for _, valeur in ipairs(params) do
                    if ban.valeurs[valeur] then
                        lignes[#lignes + 1] = { id = ban.id, raison = ban.raison, expire_ts = ban.expire_ts, levee_ts = ban.levee_ts }
                        break
                    end
                end
            end
            return lignes
        end,
    },
    single = {
        await = function(sql, params)
            panne(sql)
            if sql:find('FROM gf_comptes', 1, true) then return { ancienne_licence = monde.ancien } end
            if sql:find('FROM gf_bans', 1, true) then return monde.bansParId[params[1]] end
            local role = monde.roles[params[1]]
            if role == nil then return nil end
            return { role = role }
        end,
    },
    scalar = {
        await = function(sql)
            panne(sql)
            return #monde.bans
        end,
    },
    insert = {
        await = function(sql, params)
            panne(sql)
            if monde.pendantEcriture then monde.pendantEcriture() end
            monde.prochainId = monde.prochainId + 1
            monde.inserts[#monde.inserts + 1] = { sql = sql, params = params, id = monde.prochainId }
            return monde.prochainId
        end,
    },
    update = {
        await = function(sql, params)
            panne(sql)
            monde.updates[#monde.updates + 1] = { sql = sql, params = params }
            return 1
        end,
    },
}

-- Un seul monde pour tous les modules : leurs exports y sont enregistrés.
reinitialiser()
assert(loadfile(racineDuDepot() .. '/server-data/resources/[sol]/gf_db/visites.lua', 't', env))()
for _, fichier in ipairs({ 'config.lua', 'config_serveur.lua', 'droits.lua', 'bans_pur.lua', 'roles.lua', 'bans.lua' }) do
    assert(loadfile(GF .. fichier, 't', env))()
end

local function bannir(...) return registre.provided.Bannir(...) end
local function debannir(...) return registre.provided.Debannir(...) end
local function horsLigne(...) return registre.provided.BannirHorsLigne(...) end
local function lister(...) return registre.provided.ListerBans(...) end

--- Connexion simulée : déclenche le handler, puis exécute son thread.
local function connecter(src)
    local dfr = { defers = 0, conclusions = {} }
    dfr.defer = function() dfr.defers = dfr.defers + 1; dfr.attenteAvantDefer = monde.attentes end
    dfr.done = function(message)
        dfr.attenteAuDone = monde.attentes
        dfr.conclusions[#dfr.conclusions + 1] = { accepte = message == nil, message = message }
    end
    local nombreThreads = #monde.threads
    registre.handlers.playerConnecting(monde.noms[src] or 'inconnu', nil, dfr)
    -- Le handler crée son thread de vérification : on l'exécute.
    if #monde.threads > nombreThreads then
        monde.threads[#monde.threads]()
    end
    return dfr
end

-- Le handler reçoit `source` : on le fixe avant chaque connexion simulée.
local function connecterAvecSource(src)
    env.source = src
    return connecter(src)
end

local function banActif(valeurs, raison, expire)
    local ban = { id = monde.prochainId + 50, raison = raison, expire_ts = expire, levee_ts = nil, valeurs = {} }
    for _, v in ipairs(valeurs) do ban.valeurs[v] = true end
    monde.bans[#monde.bans + 1] = ban
    return ban
end

verifier('aucune nouvelle admission en l’absence du gestionnaire de comptes Cfx', function()
    reinitialiser()
    monde.arretBase = true
    local resultat = connecterAvecSource(5).conclusions[1]
    egal(false, resultat.accepte, 'vérification impossible')
    egal(true, contient(resultat.message, 'Cfx'), 'motif expliqué')
    egal(0, #monde.requetes, 'aucune lecture si la ressource est arrêtée')
end)

verifier('une admission sans visite confirmée ne donne pas accès au jeu', function()
    reinitialiser()
    env.source, monde.absent = 5, 5
    registre.handlers.playerJoining(900)
    for _, t in ipairs(monde.timers) do if t.ms == 0 then t.fn() end end
    egal(1, #monde.drops, 'admission interrompue au redémarrage')
    egal(true, contient(monde.drops[1].msg, 'Cfx'), 'explication')
end)

verifier('un contrôle de session différé ne vise pas le nouvel arrivant', function()
    reinitialiser()
    env.source, monde.absent = 5, 5
    registre.handlers.playerJoining(900)
    local premier = monde.timers[#monde.timers]
    registre.handlers.playerDropped()
    registre.handlers.playerJoining(901)
    assert(premier, 'contrôle attendu')
    premier.fn()
    egal(0, #monde.drops, 'aucun effet sur une prochaine admission')
end)

verifier('connexion sans ban : accès accordé, defer appelé une fois', function()
    reinitialiser()
    env.source = 5
    local dfr = connecterAvecSource(5)
    egal(1, dfr.defers, 'defer appelé une fois')
    egal(1, #dfr.conclusions, 'une seule conclusion')
    egal(true, dfr.conclusions[1].accepte, 'accepté')
end)

verifier('ban actif sur la licence : refus avec raison, sans identifiant dans le message', function()
    reinitialiser()
    banActif({ 'L5' }, 'triche', MAINTENANT + 3600)
    local dfr = connecterAvecSource(5)
    local c = dfr.conclusions[1]
    egal(false, c.accepte, 'refusé')
    egal(true, contient(c.message, 'triche'), 'raison affichée')
    egal(false, contient(c.message, 'license'), 'aucun identifiant dans le message')
end)

verifier('ban sur discord (autre identifiant du même joueur) : refus', function()
    reinitialiser()
    banActif({ '55' }, 'spam', nil)
    local dfr = connecterAvecSource(5)
    egal(false, dfr.conclusions[1].accepte, 'refusé par son identifiant Discord')
    egal(true, contient(dfr.conclusions[1].message, 'Fin : définitive'), 'ban définitif annoncé')
end)

verifier('ban expiré ou levé : accès accordé', function()
    reinitialiser()
    banActif({ 'L5' }, 'ancien', MAINTENANT - 10)
    egal(true, connecterAvecSource(5).conclusions[1].accepte, 'ban expiré')
    reinitialiser()
    local leve = banActif({ 'L5' }, 'levé', nil)
    leve.levee_ts = MAINTENANT - 5
    egal(true, connecterAvecSource(5).conclusions[1].accepte, 'ban levé')
end)

verifier('ban sur adresse IP seulement : jamais comparée, accès accordé', function()
    reinitialiser()
    banActif({ '10.0.0.2' }, 'ip', nil)
    local dfr = connecterAvecSource(2)
    egal(true, dfr.conclusions[1].accepte, 'l’IP n’est pas un critère')
    for _, requete in ipairs(monde.requetes) do
        egal(false, contient(requete, '10.0.0.2'), 'requête sans IP')
    end
end)

verifier('base en erreur à la connexion : accès accordé, revérification ensuite', function()
    reinitialiser()
    monde.dbErreur = true
    local dfr = connecterAvecSource(5)
    egal(true, dfr.conclusions[1].accepte, 'joueur admis pendant la panne')
    registre.handlers.playerJoining(5)
    monde.dbErreur = false
    banActif({ 'L5' }, 'panne', nil)
    env.GfBans.reverifierEnAttente()
    egal(1, #monde.drops, 'expulsion à la revérification')
    egal(5, monde.drops[1].src, 'bon joueur expulsé')
    egal(true, contient(monde.drops[1].msg, 'Banni'), 'message d’expulsion')
end)

verifier('base absente (gf_db pas prêt) : accès accordé, revérification ensuite', function()
    reinitialiser()
    monde.dbPrete = false
    egal(true, connecterAvecSource(5).conclusions[1].accepte, 'admis sans base')
    egal(0, #monde.requetes, 'aucune requête sans base')
end)

verifier('délai dépassé : accès accordé à l’échéance, puis conclusion unique', function()
    reinitialiser()
    banActif({ 'L5' }, 'lent', nil)
    env.source = 5
    local dfr = { defers = 0, conclusions = {} }
    dfr.defer = function() dfr.defers = dfr.defers + 1 end
    dfr.done = function(message) dfr.conclusions[#dfr.conclusions + 1] = { accepte = message == nil, message = message } end
    registre.handlers.playerConnecting('Joueur', nil, dfr)
    egal(0, #dfr.conclusions, 'pas de conclusion avant la fin du thread ou du délai')
    local delai = monde.timers[#monde.timers]
    egal(env.Config.BanDelaiConnexionMs, delai.ms, 'délai maximal configuré')
    delai.fn()
    egal(1, #dfr.conclusions, 'conclusion à l’échéance')
    egal(true, dfr.conclusions[1].accepte, 'admis à l’échéance')
    local thread = monde.threads[#monde.threads]
    thread()
    egal(1, #dfr.conclusions, 'le thread tardif ne conclut pas une seconde fois')
    registre.handlers.playerJoining(5)
    env.GfBans.reverifierEnAttente()
    egal(1, #monde.drops, 'joueur admis trop lentement revérifié et expulsé')
end)

verifier('bannir : joueur connecté de rang inférieur, expulsé tout de suite, ban écrit sans IP', function()
    reinitialiser()
    local ok, message = bannir(3, 2, '1h', 'insultes')
    egal(true, ok, 'refus inattendu : ' .. tostring(message))
    egal(1, #monde.inserts, 'un ban écrit')
    local params = monde.inserts[1].params
    egal(false, contient(table.concat(params, ' '), '10.0.0.2'), 'IP absente du ban')
    egal(true, contient(table.concat(params, ' '), 'L2'), 'licence retenue')
    egal(2, monde.drops[1].src, 'expulsion immédiate')
end)

verifier('une expulsion différée ne vise pas le nouvel occupant de la route', function()
    reinitialiser()
    monde.pendantEcriture = function() monde.jeton = 'autre-visite' end
    egal(true, bannir(3, 5, '1h', 'x'), 'ban conservé pour le destinataire initial')
    egal(0, #monde.drops, 'expulsion obsolète ignorée')
    egal(true, contient(table.concat(monde.inserts[1].params, ' '), 'fivem:100003'), 'auteur Cfx')
end)

verifier('le compte migré reste protégé par l’ACE de l’ancienne licence hors ligne', function()
    reinitialiser()
    monde.ancien = 'license:ab'
    monde.statsParNom['Patron'] = { 'fivem:9999' }
    monde.principaux['identifier.license:ab'] = true
    egal(false, horsLigne(3, 'Patron', '1d', 'x'), 'fondateur migré')
    egal(0, #monde.inserts, 'aucune sanction')
end)

verifier('bannir : refus de rang égal ou supérieur, auto-ciblage, durée invalide, helper', function()
    reinitialiser()
    egal(false, bannir(2, 5, '1h', 'x'), 'helper ne bannit pas')
    egal(false, bannir(3, 4, '1h', 'x'), 'modérateur sur admin')
    egal(false, bannir(3, 3, '1h', 'x'), 'auto-ciblage')
    egal(false, bannir(3, 5, '45s', 'x'), 'durée trop courte')
    egal(false, bannir(3, 5, '9999999d', 'x'), 'durée trop longue')
    egal(false, bannir(3, 99, '1h', 'x'), 'cible absente')
    egal(0, #monde.inserts, 'aucun ban écrit')
    egal(0, #monde.drops, 'personne expulsé')
end)

verifier('bannir : durée perm écrit une fin NULL', function()
    reinitialiser()
    egal(true, bannir(1, 5, 'perm', 'définitif'), 'fondateur bannit en définitif')
    egal(true, contient(monde.inserts[1].sql, 'NULL'), 'expire_ts NULL dans le SQL')
end)

verifier('debannir : modérateur ne lève que les bans posés par un modérateur', function()
    reinitialiser()
    monde.bansParId[10] = { auteur_role = 'admin', levee_ts = nil }
    monde.bansParId[11] = { auteur_role = 'moderateur', levee_ts = nil }
    monde.bansParId[12] = { auteur_role = 'moderateur', levee_ts = MAINTENANT - 9 }
    egal(false, debannir(3, 10), 'ban posé par un admin')
    egal(true, debannir(3, 11), 'ban posé par un modérateur')
    egal(false, debannir(3, 12), 'ban déjà levé')
    egal(false, debannir(3, 99), 'ban inconnu')
    egal(false, debannir(2, 11), 'helper ne lève rien')
    egal(true, debannir(4, 10), 'admin lève le ban d’un admin')
    egal(2, #monde.updates, 'seules les levées autorisées sont écrites (modérateur sur modérateur, admin)')
end)

verifier('bannir hors ligne : nom unique, licence retrouvée ; refus si ambigu, fondateur ou rang supérieur', function()
    reinitialiser()
    monde.statsParNom['Absent'] = { 'license:L9' }
    monde.statsParNom['Doublon'] = { 'license:L8', 'license:L7' }
    monde.statsParNom['Chef'] = { 'license:LF' }
    monde.principaux['identifier.license:LF'] = true
    monde.statsParNom['Admin'] = { 'fivem:100004' }
    egal(true, horsLigne(3, 'Absent', '1d', 'hors ligne'), 'joueur absent bloqué')
    egal(false, horsLigne(3, 'Doublon', '1d', 'x'), 'nom ambigu')
    egal(false, horsLigne(3, 'Chef', '1d', 'x'), 'fondateur hors ligne')
    egal(false, horsLigne(3, 'Admin', '1d', 'x'), 'admin hors ligne, modérateur')
    egal(false, horsLigne(3, 'Inconnu', '1d', 'x'), 'nom absent')
    egal(1, #monde.inserts, 'un seul ban écrit')
    egal(true, contient(table.concat(monde.inserts[1].params, ' '), 'L9'), 'licence du joueur absent retenue')
end)

verifier('liste des bans : helper et plus ; aucune ligne ne contient d’identifiant', function()
    reinitialiser()
    banActif({ 'L5' }, 'triche', nil)
    egal(false, (lister(5, 1)), 'joueur ne liste pas')
    local ok, page = lister(2, 1)
    egal(true, ok, 'helper liste')
    egal(1, page.total, 'nombre total')
    local liste
    for _, requete in ipairs(monde.requetes) do
        if requete:find('LIMIT', 1, true) then liste = requete end
    end
    egal(true, liste ~= nil, 'requête de liste exécutée')
    egal(false, contient(liste, 'license') or contient(liste, 'fivem') or contient(liste, 'discord'),
        'la requête de liste ne sélectionne aucun identifiant')
end)

verifier('deferrals : un tick (Wait) entre defer et done, même sans identifiant', function()
    reinitialiser()
    monde.identifiants[7] = {}
    monde.noms[7] = 'Sans'
    local dfr = connecterAvecSource(7)
    egal(false, dfr.conclusions[1].accepte, 'absence de compte refusée dès ce filtre')
    egal(true, contient(dfr.conclusions[1].message, 'Cfx'), 'motif compréhensible')
    egal(true, dfr.attenteAuDone > dfr.attenteAvantDefer, 'un tick entre defer et done')
end)

verifier('playerJoining : une revérification en attente suit le nouvel identifiant', function()
    reinitialiser()
    monde.dbErreur = true
    monde.identifiants[900] = { 'license:L3', 'fivem:100003' }
    local dfr = connecterAvecSource(900)
    egal(true, dfr.conclusions[1].accepte, 'admis pendant la panne')
    monde.dbErreur = false
    banActif({ 'L3' }, 'panne', nil)
    env.GfBans.reverifierEnAttente()
    egal(0, #monde.drops, 'pas de purge sans nom : rien d’expulsé pendant le chargement')
    env.source = 3
    registre.handlers.playerJoining(900)
    env.GfBans.reverifierEnAttente()
    egal(1, #monde.drops, 'une expulsion après le transfert')
    egal(3, monde.drops[1].src, 'expulsion sur le nouvel identifiant, pas sur l’ancien')
end)

verifier('playerDropped : l’attente est purgée pour l’identifiant qui quitte', function()
    reinitialiser()
    monde.dbErreur = true
    monde.identifiants[900] = { 'license:L3', 'fivem:100003' }
    connecterAvecSource(900)
    monde.dbErreur = false
    banActif({ 'L3' }, 'panne', nil)
    env.source = 3
    registre.handlers.playerJoining(900)
    env.source = 3
    registre.handlers.playerDropped()
    env.GfBans.reverifierEnAttente()
    egal(0, #monde.drops, 'aucune expulsion après départ : attente purgée')
end)

verifier('ban hors ligne : le joueur connecté sous ce nom est expulsé, et le ban garde tous ses identifiants', function()
    reinitialiser()
    monde.connectes = { '5' }
    monde.statsParNom['Joueur'] = { 'license:L5' }
    egal(true, horsLigne(3, 'Joueur', '1h', 'hors ligne'), 'ban hors ligne accepté')
    egal(1, #monde.drops, 'joueur connecté expulsé')
    egal(5, monde.drops[1].src, 'le bon joueur')
    egal(true, contient(monde.drops[1].msg, 'Banni'), 'message d’expulsion')
    egal(true, contient(table.concat(monde.inserts[1].params, ' '), '55'), 'identifiant Discord retenu dans le ban')
end)

verifier('ban hors ligne : un autre joueur connecté n’est pas expulsé', function()
    reinitialiser()
    monde.connectes = { '4' }
    monde.statsParNom['Joueur'] = { 'license:L5' }
    egal(true, horsLigne(3, 'Joueur', '1h', 'hors ligne'), 'ban hors ligne accepté')
    egal(0, #monde.drops, 'personne d’autre expulsé')
end)

-- Lignes de console qui contiennent `motif`.
local function traces(motif)
    local trouvees = {}
    for _, ligne in ipairs(monde.journal) do
        if contient(ligne, motif) then trouvees[#trouvees + 1] = ligne end
    end
    return trouvees
end

-- Fondateur reconnu par son seul identifiant Discord (principal identifier.discord:777),
-- sa licence n'est pas un principal fondateur. Son nom est « Chef ».
local function fondateurDiscord()
    monde.identifiants[6] = { 'license:LF', 'discord:777', 'fivem:100006' }
    monde.noms[6] = 'Chef'
    monde.principaux['identifier.discord:777'] = true
    monde.statsParNom['Chef'] = { 'license:LF' }
end

verifier('fondateur reconnu par discord seulement : ban par nom ou par id refusé quand il est connecté', function()
    reinitialiser()
    fondateurDiscord()
    monde.connectes = { '6' }
    egal(false, (horsLigne(3, 'Chef', '1h', 'x')), 'ban par nom refusé : fondateur connecté')
    egal(false, (bannir(3, 6, '1h', 'x')), 'ban par id refusé : fondateur')
    egal(0, #monde.inserts, 'aucun ban écrit')
    egal(0, #monde.drops, 'fondateur non expulsé')
end)

verifier('fondateur reconnu par discord seulement : ne reçoit aucun rôle', function()
    reinitialiser()
    fondateurDiscord()
    local ok, message = registre.provided.DefinirRole(1, 6, 'admin')
    egal(false, ok, 'rôle refusé au fondateur')
    egal('Le fondateur ne reçoit pas de rôle.', message, 'message de refus')
end)

verifier('fondateur reconnu par discord seulement : ban par nom posé hors ligne, admis à la connexion, trace sans identifiant', function()
    reinitialiser()
    fondateurDiscord()
    egal(true, (horsLigne(3, 'Chef', '1h', 'hors ligne')), 'ban par nom accepté : fondateur absent')
    banActif({ 'LF' }, 'hors ligne', MAINTENANT + 3600)
    local dfr = connecterAvecSource(6)
    egal(true, dfr.conclusions[1].accepte, 'fondateur admis malgré le ban')
    egal(0, #monde.drops, 'fondateur non expulsé')
    local trace = traces('ignoré : fondateur')
    egal(1, #trace, 'une trace « ban n°X ignoré : fondateur »')
    egal(true, contient(trace[1], 'ban n°'), 'numéro de ban dans la trace')
    egal(false, contient(trace[1], 'LF') or contient(trace[1], '777') or contient(trace[1], 'license')
        or contient(trace[1], 'discord'), 'aucun identifiant dans la trace')
end)

verifier('joueur ordinaire banni : refusé à la connexion, aucune exemption', function()
    reinitialiser()
    banActif({ 'L5' }, 'triche', nil)
    local dfr = connecterAvecSource(5)
    egal(false, dfr.conclusions[1].accepte, 'joueur ordinaire refusé')
    egal(0, #traces('ignoré : fondateur'), 'aucune exemption journalisée')
end)

verifier('erreur du natif d’ACE : pas de statut fondateur, le ban s’applique (refus)', function()
    reinitialiser()
    fondateurDiscord()
    monde.natifErreur = true
    banActif({ 'LF' }, 'natif', nil)
    local dfr = connecterAvecSource(6)
    egal(false, dfr.conclusions[1].accepte, 'refusé quand le natif échoue')
    egal(0, #traces('ignoré : fondateur'), 'aucune exemption sur erreur de natif')
end)

verifier('revérification : fondateur reconnu par discord non expulsé, trace sans identifiant', function()
    reinitialiser()
    fondateurDiscord()
    monde.dbErreur = true
    egal(true, connecterAvecSource(6).conclusions[1].accepte, 'admis pendant la panne')
    registre.handlers.playerJoining(6)
    monde.dbErreur = false
    banActif({ 'LF' }, 'panne', nil)
    env.GfBans.reverifierEnAttente()
    egal(0, #monde.drops, 'fondateur non expulsé à la revérification')
    egal(1, #traces('ignoré : fondateur'), 'trace de fondateur ignoré à la revérification')
end)

verifier('ban hors ligne : le rang le plus haut compte, même si le nom mène à un autre identifiant', function()
    reinitialiser()
    monde.identifiants[9] = { 'license:L4', 'fivem:100004' }
    monde.noms[9] = 'Mixte'
    monde.connectes = { '9' }
    monde.statsParNom['Mixte'] = { 'license:L4' }
    egal(false, (horsLigne(3, 'Mixte', '1h', 'x')), 'admin connecté sous ce nom : refusé par le rang')
    egal(0, #monde.inserts, 'aucun ban écrit')
    egal(0, #monde.drops, 'personne expulsée')
end)

local function fauxJoueur(route, numero)
    monde.identifiants[route] = { 'license:ab' .. numero, 'fivem:' .. numero }
    monde.noms[route] = 'Test' .. numero
    monde.jeton = 'visite-' .. numero
end

local function differe(ancien, route, numero)
    fauxJoueur(ancien, numero)
    monde.dbErreur = true
    local resultat = connecterAvecSource(ancien).conclusions[1]
    egal(true, resultat.accepte, 'vérification reportée')
    monde.dbErreur = false
    monde.noms[ancien], monde.identifiants[ancien] = nil, nil
    fauxJoueur(route, numero)
    env.source = route
    registre.handlers.playerJoining(ancien)
    for _, t in ipairs(monde.timers) do if t.ms == 0 then t.fn() end end
end

for _, meme in ipairs({true, false}) do
    verifier('revérification liée à la visite et non à la route, même compte ' .. tostring(meme), function()
        reinitialiser()
        differe(501, 51, 801)
        fauxJoueur(51, meme and 801 or 901)
        monde.jeton = 'nouveau'
        local avant = #monde.requetes
        env.GfBans.reverifierEnAttente()
        egal(avant, #monde.requetes, 'aucune lecture pour une visite différente')
        egal(0, #monde.drops, 'aucune ancienne expulsion')
    end)
end

verifier('changement pendant la requête du contrôle initial', function()
    reinitialiser()
    fauxJoueur(53, 803)
    monde.pendantLecture = function() fauxJoueur(53, 903) end
    local dfr = connecterAvecSource(53)
    egal(1, #dfr.conclusions, 'une seule réponse')
    egal(false, dfr.conclusions[1].accepte, 'admission interrompue')
    egal(true, contient(dfr.conclusions[1].message, 'Cfx'), 'motif générique')
end)

verifier('un délai échu ne dépose aucune attente sur le remplaçant', function()
    reinitialiser()
    fauxJoueur(54, 804)
    env.source = 54
    local appels, refus = 0
    registre.handlers.playerConnecting('Essai', nil, {
        defer = function() end,
        done = function(texte) appels, refus = appels + 1, texte end,
    })
    local delai = monde.timers[#monde.timers]
    fauxJoueur(54, 904)
    delai.fn()
    monde.threads[#monde.threads]()
    env.GfBans.reverifierEnAttente()
    egal(1, appels, 'une seule conclusion')
    egal(true, contient(refus, 'Cfx'), 'ancienne admission refusée')
    egal(0, #monde.requetes, 'pas de lecture pour le remplaçant')
end)

verifier('une autre personne ne récupère pas une vérification par le seul numéro provisoire', function()
    reinitialiser()
    fauxJoueur(505, 805)
    monde.dbErreur = true
    connecterAvecSource(505)
    monde.dbErreur = false
    monde.noms[505], monde.identifiants[505] = nil, nil
    fauxJoueur(55, 905)
    env.source = 55
    registre.handlers.playerJoining(505)
    local avant = #monde.requetes
    env.GfBans.reverifierEnAttente()
    egal(avant, #monde.requetes, 'pas de transfert vers un compte différent')
end)

verifier('une reprise explicite du service garde le contrôle de sanction à effectuer', function()
    reinitialiser()
    differe(506, 56, 806)
    monde.jeton = 'jeton-de-reprise'
    local reprise = registre.handlers['gf_db:sessionRouverte']
    if reprise then reprise(56, 'fivem:806', monde.jeton) end
    banActif({ '806' }, 'test', nil)
    env.GfBans.reverifierEnAttente()
    env.GfBans.reverifierEnAttente()
    egal(1, #monde.drops, 'un seul contrôle effectif après la reprise')
    egal(56, monde.drops[1].src, 'bon titulaire')
end)

verifier('une réponse SQL ancienne ne solde pas la nouvelle attente de la même visite', function()
    reinitialiser()
    differe(507, 57, 807)
    banActif({ '807' }, 'test', nil)
    monde.pendantLecture = function()
        monde.pendantLecture = nil
        registre.handlers.playerDropped()
        differe(508, 57, 807)
    end
    env.GfBans.reverifierEnAttente()
    egal(0, #monde.drops, 'le contrôle retiré ne décide pas pour le suivant')
    env.GfBans.reverifierEnAttente()
    egal(1, #monde.drops, 'la nouvelle vérification reste à faire')
end)

verifier('un numéro provisoire visible ne suffit pas pour revérifier une sanction', function()
    reinitialiser()
    fauxJoueur(509, 809)
    monde.dbErreur = true
    connecterAvecSource(509)
    monde.dbErreur = false
    banActif({ '809' }, 'test', nil)
    local avant = #monde.requetes
    env.GfBans.reverifierEnAttente()
    egal(avant, #monde.requetes, 'aucune lecture avant le transfert')
    egal(0, #monde.drops, 'pas de sanction prématurée')
    monde.noms[509], monde.identifiants[509] = nil, nil
    fauxJoueur(59, 809)
    env.source = 59
    registre.handlers.playerJoining(509)
    env.GfBans.reverifierEnAttente()
    egal(1, #monde.drops, 'contrôle à la fin de la jonction')
    egal(59, monde.drops[1].src, 'route définitive')
end)

verifier('un départ tardif ne supprime pas le contrôle du titulaire confirmé', function()
    reinitialiser()
    differe(510, 60, 810)
    differe(511, 60, 811)
    banActif({ '811' }, 'test', nil)
    registre.handlers.playerDropped()
    env.GfBans.reverifierEnAttente()
    egal(0, #monde.drops, 'attendre la confirmation du registre')
    for _, t in ipairs(monde.timers) do if t.ms == 0 then t.fn() end end
    env.GfBans.reverifierEnAttente()
    egal(1, #monde.drops, 'contrôle du nouveau titulaire préservé')
end)

verifier('un refus provisoire ne retire pas un contrôle déjà lié à une visite', function()
    reinitialiser()
    differe(512, 61, 812)
    fauxJoueur(61, 912)
    banActif({ '912' }, 'test', nil)
    egal(false, connecterAvecSource(61).conclusions[1].accepte, 'autre demande refusée')
    fauxJoueur(61, 812)
    banActif({ '812' }, 'test', nil)
    env.GfBans.reverifierEnAttente()
    egal(1, #monde.drops, 'première visite toujours surveillée')
end)

verifier('un départ pendant le contrôle suspend aussi une réponse déjà en vol', function()
    reinitialiser()
    differe(513, 62, 813)
    banActif({ '813' }, 'test', nil)
    monde.pendantLecture = function()
        monde.pendantLecture = nil
        registre.handlers.playerDropped()
    end
    env.GfBans.reverifierEnAttente()
    egal(0, #monde.drops, 'aucun effet entre le départ et la confirmation du registre')
    monde.noms[62], monde.identifiants[62] = nil, nil
    for _, t in ipairs(monde.timers) do if t.ms == 0 then t.fn() end end
    fauxJoueur(62, 813)
    env.GfBans.reverifierEnAttente()
    egal(0, #monde.drops, 'vraie sortie traitée')
end)

verifier('une admission périmée ne devient pas un contrôle sur une autre visite', function()
    reinitialiser()
    fauxJoueur(514, 814)
    monde.dbErreur = true
    connecterAvecSource(514)
    monde.temps = monde.temps + env.Config.BanAttenteTempMaxMs + 1
    monde.dbErreur = false
    banActif({ '814' }, 'test', nil)
    env.GfBans.reverifierEnAttente()
    registre.handlers.playerJoining(514)
    env.GfBans.reverifierEnAttente()
    egal(0, #monde.drops, 'un numéro resté visible ne vaut pas admission')
end)

verifier('un départ tardif laisse le contrôle final de la nouvelle admission en place', function()
    reinitialiser()
    env.source, monde.absent = 5, 5
    registre.handlers.playerJoining(900)
    registre.handlers.playerDropped()
    for _, t in ipairs(monde.timers) do if t.ms == 0 then t.fn() end end
    egal(1, #monde.drops, 'admission absente du registre refusée')
    egal(true, contient(monde.drops[1].msg, 'Cfx'), 'motif du refus')
end)

verifier('une vraie sortie avant le contrôle final ne déclenche pas d’exclusion', function()
    reinitialiser()
    env.source, monde.absent = 5, 5
    registre.handlers.playerJoining(900)
    registre.handlers.playerDropped()
    monde.noms[5], monde.identifiants[5] = nil, nil
    for _, t in ipairs(monde.timers) do if t.ms == 0 then t.fn() end end
    egal(0, #monde.drops, 'départ normal')
end)

verifier('une sortie tardive pendant la reprise du registre conserve la sanction à vérifier', function()
    reinitialiser()
    differe(515, 65, 815)
    monde.absent = 65
    registre.handlers.playerDropped()
    for _, t in ipairs(monde.timers) do if t.ms == 0 then t.fn() end end
    monde.absent, monde.jeton = nil, 'après-reprise'
    registre.handlers['gf_db:sessionRouverte'](65, 'fivem:815', monde.jeton)
    banActif({ '815' }, 'test', nil)
    env.GfBans.reverifierEnAttente()
    egal(1, #monde.drops, 'sanction appliquée à la visite rouverte')
end)

for _, depart in ipairs({true, false}) do
    verifier('contrôle reporté et départ sur le numéro provisoire, réel=' .. tostring(depart), function()
        reinitialiser()
        monde.dbErreur = true
        for _, numero in ipairs({816, 916}) do
            fauxJoueur(516, numero)
            egal(true, connecterAvecSource(516).conclusions[1].accepte, 'vérification reportée')
        end
        monde.dbErreur = false
        registre.handlers.playerDropped()
        if depart then monde.noms[516], monde.identifiants[516] = nil, nil end
        for _, t in ipairs(monde.timers) do if t.ms == 0 then t.fn() end end
        fauxJoueur(66, 916)
        env.source = 66
        registre.handlers.playerJoining(516)
        banActif({ '916' }, 'test', nil)
        env.GfBans.reverifierEnAttente()
        egal(depart and 0 or 1, #monde.drops, 'vérification réservée à la bonne arrivée')
    end)
end

print(('%d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
