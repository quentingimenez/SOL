-- =============================================================================
--  Tests T2 des commandes de sanction et de rôles (gf_admin/sanctions.lua) et du
--  journal (gf_admin/audit.lua), branchées sur les vrais modules de gf_core
--  (roles.lua, bans.lua, droits.lua) dans un monde simulé. Chaque rôle tente
--  les commandes qu'il n'a pas : refus, rien d'écrit, rien de journalisé.
--  Lancement (depuis la racine du dépôt) : lua tests/lua/admin_sanctions_test.lua
-- =============================================================================

local function racineDuDepot()
    local surcharge = os.getenv('GF_ROOT')
    if surcharge and surcharge ~= '' then return surcharge end
    local info = debug.getinfo(1, 'S')
    local chemin = info and info.source and info.source:sub(1, 1) == '@' and info.source:sub(2) or ''
    chemin = chemin:gsub('\\', '/')
    if chemin ~= '' and chemin:sub(1, 1) ~= '/' and not chemin:match('^%a:/') then chemin = './' .. chemin end
    local prefixe = chemin:match('^(.*)/tests/lua/admin_sanctions_test%.lua$')
    if prefixe and prefixe ~= '' then return prefixe end
    return '.'
end

local RACINE = racineDuDepot() .. '/server-data/resources/[sol]/'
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

-- ------------------------------------------------------------------ monde simulé
-- Joueurs : 1 fondateur (ACE), 2 helper, 3 modérateur, 4 admin, 5 joueur, 6 autre fondateur.
local monde
local registreCore = { provided = {}, handlers = {} }   -- exports de gf_core, persistants
local envoisClient = {}                                  -- TriggerClientEvent capturés (panneau)
local registreAdmin = { provided = {}, handlers = {} }  -- exports de gf_admin, persistants
local function reinitialiser()
    -- Horloge croissante : le cache de rôles (module gf_core) expire entre deux tests.
    local temps = monde and monde.temps or 0
    monde = {
        temps = temps + 60000,
        identifiants = {
            [1] = { 'fivem:1', 'license:L1' }, [2] = { 'license:L2' }, [3] = { 'license:L3' },
            [4] = { 'license:L4' }, [5] = { 'license:L5' }, [6] = { 'license:L6' },
        },
        noms = { [1] = 'Fondateur', [2] = 'Helper', [3] = 'Modo', [4] = 'Admin', [5] = 'Joueur', [6] = 'Fondateur2' },
        aces = { [1] = true, [6] = true },
        roles = { ['fivem:100002'] = 'helper', ['fivem:100003'] = 'moderateur', ['fivem:100004'] = 'admin' },
        bans = {}, bansParId = { [10] = { auteur_role = 'admin', levee_ts = nil }, [11] = { auteur_role = 'moderateur', levee_ts = nil } },
        statsParNom = {},
        ecritures = {},           -- { sql, params } pour toute écriture
        journal = {}, journalNb = 0, bansListe = {}, statsParNom = {},
        notices = {}, drops = {},
        dbPrete = true, auditErreur = false,
        temps = 0, prochainId = 100,
    }
end

local function ecrire(sql, params)
    monde.ecritures[#monde.ecritures + 1] = { sql = sql, params = params }
end

local MySQL = {
    query = { await = function(sql, params)
        monde.sqlLus = monde.sqlLus or {}
        monde.sqlLus[#monde.sqlLus + 1] = sql
        if sql:find('gf_admin_log', 1, true) then
            if monde.reconnexion then monde.jeton = { [3] = 'nouvelle visite' } end
            return monde.journal
        end
        if sql:find('gf_stats_players', 1, true) then
            local lignes = {}
            for _, licence in ipairs(monde.statsParNom[params[1]] or {}) do lignes[#lignes + 1] = { identifier = licence } end
            return lignes
        end
        if sql:find('FROM gf_bans ORDER BY id DESC LIMIT', 1, true) then return monde.bansListe end
        if sql:find('gf_bans', 1, true) then return {} end
        return {}
    end },
    single = { await = function(sql, params)
        if sql:find('FROM gf_bans', 1, true) then return monde.bansParId[params[1]] end
        local role = monde.roles[params[1]]
        if role == nil then return nil end
        return { role = role }
    end },
    scalar = { await = function(sql)
        if sql:find('SELECT UUID()',1,true) then return ('00000000-0000-0000-0000-%012d'):format(#monde.ecritures + 1) end
        if sql:find('gf_admin_log', 1, true) then return monde.journalNb end
        return #monde.bans
    end },
    insert = {
        await = function(sql, params)
            ecrire(sql, params)
            monde.prochainId = monde.prochainId + 1
            return monde.prochainId
        end,
    },
    update = { await = function(sql, params)
        ecrire(sql, params)
        if sql:find('DELETE FROM gf_admin_log', 1, true) then return monde.journalNb end
        if sql:find('INSERT INTO gf_admin_roles', 1, true) then monde.roles[params[1]] = params[2] end
        if sql:find('DELETE FROM gf_admin_roles', 1, true) then monde.roles[params[1]] = nil end
        if sql:find('UPDATE gf_bans', 1, true) and monde.bansParId[params[5]] then
            monde.bansParId[params[5]].levee_ts = params[1]
        end
        return 1
    end },
}
-- Le moteur renvoie les résultats de requêtes bruts dans une transaction.
function MySQL.startTransaction(traiter)
    return traiter(function(sql, params)
        if sql:find('DELETE FROM gf_admin_log',1,true) then
            return { affectedRows = MySQL.update.await(sql, params) }
        end
        if monde.auditErreur then return nil end
        ecrire(sql, params)
        return { affectedRows = 1, insertId = #monde.ecritures }
    end)
end

local function environnement(registre, extra)
    local env = setmetatable({}, { __index = _G })
    env.print = function() end
    env.Wait = function() end
    env.TriggerEvent = function(nom, id)
        if nom == 'gf_admin:roleRetire' then monde.retrait = id end
    end
    env.CreateThread = function() end
    env.GetPlayerIdentifiers = function(src) return monde.identifiants[src] or {} end
    env.GetPlayers = function() return monde.connectes or {} end
    env.GetPlayerName = function(src) return monde.noms[src] end
    env.GetResourceState = function() return 'started' end
    env.GetGameTimer = function() return monde.temps end
    env.promise = { new = function() return { resolve = function() end } end }
    env.Citizen = { Await = function() error('attente inattendue dans un test synchrone') end }
    env.IsPlayerAceAllowed = function(src) return monde.aces[src] end
    env.IsPrincipalAceAllowed = function() return false end
    env.DropPlayer = function(src, msg) monde.drops[#monde.drops + 1] = { src = src, msg = msg } end
    env.AddEventHandler = function(nom, fn)
        local precedent = registre.handlers[nom]
        if precedent then
            registre.handlers[nom] = function(...) precedent(...); fn(...) end
        else
            registre.handlers[nom] = fn
        end
    end
    env.RegisterNetEvent = function(nom, fn) registre.handlers[nom] = fn end
    env.TriggerClientEvent = function(nom, cible, donnees)
        envoisClient[#envoisClient + 1] = { nom = nom, cible = cible, donnees = donnees }
    end
    env.SetTimeout = function(ms, fn) if ms == 0 then monde.suivant = fn end end
    env.MySQL = MySQL
    env.exports = setmetatable({}, {
        __call = function(_, nom, fn) registre.provided[nom] = fn end,
        __index = function(_, nom)
            if nom == 'gf_db' then
                return dofile('tests/lua/lib/visites.lua')({
                    base = { Pret = function() return monde.dbPrete end },
                    nom = function(src) return monde.noms[src] end,
                    jeton = function(src) return monde.jeton and monde.jeton[src] end,
                    route = function(uid) if uid == 98765 then return 7 end return uid end,
                    uid = function(src) return src == 7 and 98765 or src end,
                })
            end
            if nom == 'gf_core' then
                -- Exports de gf_core appelés en « deux points » : self est ignoré.
                local noyau = {}
                for _, n in ipairs({ 'Peut', 'Role', 'DefinirRole', 'Bannir', 'BannirHorsLigne', 'Debannir', 'ListerBans' }) do
                    noyau[n] = function(_, ...) return registreCore.provided[n](...) end
                end
                noyau.Notify = function(_, src, msg) monde.notices[#monde.notices + 1] = { src = src, msg = msg } end
                return noyau
            end
            return nil
        end,
    })
    for k, v in pairs(extra or {}) do env[k] = v end
    return env
end

local commandes = {}
-- Chargement : une seule fois, dans les environnements (ordre des fxmanifest).
reinitialiser()
local envCore = environnement(registreCore)
local envAdmin = environnement(registreAdmin, { RegisterCommand = function(nom, fn) commandes[nom] = fn end })
for _, fichier in ipairs({ 'gf_core/config.lua', 'gf_core/config_serveur.lua', 'gf_core/droits.lua', 'gf_core/bans_pur.lua', 'gf_db/visites.lua', 'gf_core/roles.lua', 'gf_core/bans.lua' }) do
    assert(loadfile(RACINE .. fichier, 't', envCore))()
end
for _, fichier in ipairs({ 'gf_admin/config.lua', 'gf_admin/texte.lua', 'gf_admin/file_journal.lua', 'gf_admin/audit.lua', 'gf_db/visites.lua', 'gf_admin/droits.lua', 'gf_admin/sanctions.lua', 'gf_admin/panneau.lua' }) do
    assert(loadfile(RACINE .. fichier, 't', envAdmin))()
end

-- Les commandes et exports des environnements sont repris sur le monde courant.
envAdmin.CreateThread = function(fn) fn() end
local function commande(nom, src, ...)
    return commandes[nom](src, { ... })
end
local function derniereNotice()
    return monde.notices[#monde.notices]
end
local function ecritureAvec(morceau)
    local n = 0
    for _, e in ipairs(monde.ecritures) do
        if contient(e.sql, morceau) then n = n + 1 end
    end
    return n
end
local function reset()
    reinitialiser()
    for src = 1, 6 do
        envAdmin.source = src
        registreAdmin.handlers.playerDropped()
    end
end

verifier('helper : ban, role, journal effacer refusés, aucune écriture', function()
    reset()
    commande('ban', 2, 3, '1h', 'x')
    egal(0, ecritureAvec('INSERT INTO gf_bans'), 'pas de ban écrit par un helper')
    egal(true, contient(derniereNotice().msg, 'Réservé aux modérateurs'), 'refus notifié')
    commande('role', 2, 5, 'admin')
    egal(0, ecritureAvec('gf_admin_roles'), 'pas de rôle écrit par un helper')
    commande('journal', 2, 'effacer')
    egal(0, ecritureAvec('DELETE FROM gf_admin_log'), 'pas d’effacement par un helper')
    egal(true, contient(derniereNotice().msg, 'Réservé au fondateur'), 'effacement refusé')
end)

verifier('modérateur : ban sur un helper réussi et journalisé ; ban sur un admin refusé', function()
    reset()
    commande('ban', 3, 2, '1h', 'insultes')
    egal(1, ecritureAvec('INSERT INTO gf_bans'), 'ban écrit sur helper')
    egal(1, ecritureAvec('INSERT INTO gf_admin_log'), 'action journalisée')
    reset()
    commande('ban', 3, 4, '1h', 'x')
    egal(0, ecritureAvec('INSERT INTO gf_bans'), 'ban sur admin refusé')
    egal(0, ecritureAvec('INSERT INTO gf_admin_log'), 'refus non journalisé')
end)

verifier('modérateur : déban seulement sur un ban posé par un modérateur', function()
    reset()
    commande('unban', 3, 10)
    egal(0, ecritureAvec('UPDATE gf_bans'), 'ban posé par un admin : refusé')
    commande('unban', 3, 11)
    egal(1, ecritureAvec('UPDATE gf_bans'), 'ban posé par un modérateur : levé')
    egal(1, ecritureAvec('INSERT INTO gf_admin_log'), 'déban journalisé')
end)

verifier('admin : ne peut pas nommer de rôle (réservé au fondateur)', function()
    reset()
    commande('role', 4, 2, 'moderateur')
    egal(0, ecritureAvec('gf_admin_roles'), 'aucun rôle écrit par un admin')
    egal(true, contient(derniereNotice().msg, 'Réservé au fondateur'), 'refus notifié')
end)

verifier('fondateur : nomme un modérateur, effet immédiat, puis retrait immédiat', function()
    reset()
    commande('role', 1, 2, 'moderateur')
    egal(1, ecritureAvec('gf_admin_roles'), 'rôle écrit')
    egal(1, ecritureAvec('INSERT INTO gf_admin_log'), 'changement de rôle journalisé')
    egal('moderateur', registreCore.provided.Role(2), 'rôle relu tout de suite')
    commande('role', 1, 2, 'aucun')
    egal(2, monde.retrait, 'la commande met également fin au service')
    egal(2, ecritureAvec('gf_admin_roles'), 'retrait écrit')
    egal('joueur', registreCore.provided.Role(2), 'retrait pris en compte tout de suite')
end)

verifier('fondateur : ne bannit pas un autre fondateur ni ne lui donne de rôle', function()
    reset()
    commande('ban', 1, 6, '1h', 'x')
    egal(0, ecritureAvec('INSERT INTO gf_bans'), 'fondateur protégé')
    commande('role', 1, 6, 'helper')
    egal(0, ecritureAvec('gf_admin_roles'), 'pas de rôle pour un fondateur')
end)

verifier('console (src 0) : agit comme fondateur, sans joueur cible requis', function()
    reset()
    commande('role', 0, 2, 'helper')
    egal(1, ecritureAvec('gf_admin_roles'), 'console nomme un helper')
end)

verifier('mp : envoyé à un joueur de rang inférieur, texte journalisé, délai entre deux envois', function()
    reset()
    monde.temps = 5000
    commande('mp', 3, 2, 'Bonjour', 'helper')
    local recu
    for _, n in ipairs(monde.notices) do
        if n.src == 2 then recu = n.msg end
    end
    egal(true, contient(recu, 'Bonjour helper'), 'message reçu par le destinataire')
    egal(1, ecritureAvec('INSERT INTO gf_admin_log'), 'message journalisé avec son texte')
    commande('mp', 3, 2, 'encore')
    egal(true, contient(derniereNotice().msg, 'Attends'), 'envoi trop rapproché refusé')
    monde.temps = 9000
    commande('mp', 3, 2, 'ok')
    egal(2, ecritureAvec('INSERT INTO gf_admin_log'), 'envoi suivant accepté après le délai')
end)

verifier('mp : helper refusé, même rang refusé, texte borné et nettoyé', function()
    reset()
    commande('mp', 2, 5, 'x')
    egal(0, ecritureAvec('INSERT INTO gf_admin_log'), 'helper refusé')
    commande('mp', 3, 3, 'x')
    egal(0, ecritureAvec('INSERT INTO gf_admin_log'), 'même rang refusé')
    monde.temps = 9000
    commande('mp', 3, 5, 'a;b|c' .. string.rep('x', 300))
    local message = monde.notices[#monde.notices].msg
    egal(false, contient(message, ';'), 'séparateurs retirés')
    egal(true, #message <= #('Message privé de Modo : ') + 160, 'texte borné à 160 caractères')
end)

verifier('liste du journal : helper, pagination, aucun identifiant affiché ni sélectionné', function()
    reset()
    monde.journal = { { created_at = '2026-12-01', admin_name = 'Admin', action = 'ban', target_name = 'Joueur', details = 'duree=1h' } }
    monde.journalNb = 1
    commande('journal', 2)
    egal(true, contient(derniereNotice().msg, 'Admin'), 'ligne affichée')
    egal(false, contient(derniereNotice().msg, 'license'), 'pas d’identifiant affiché')
    commande('journal', 5)
    egal(true, contient(derniereNotice().msg, 'Réservé aux helpers'), 'joueur refusé')
end)

verifier('effacement du journal : fondateur seul ; une trace reste après effacement', function()
    reset()
    monde.journalNb = 42
    commande('journal', 3, 'effacer')
    egal(0, ecritureAvec('DELETE FROM gf_admin_log'), 'modérateur refusé')
    commande('journal', 1, 'effacer')
    egal(1, ecritureAvec('DELETE FROM gf_admin_log'), 'fondateur efface')
    egal(1, ecritureAvec('INSERT INTO gf_admin_log'), 'trace laissée après l’effacement')
    local trace
    for _, e in ipairs(monde.ecritures) do
        if contient(e.sql, 'gf_admin_log') and contient(e.sql, 'INSERT') then trace = e end
    end
    egal(true, trace ~= nil and contient(table.concat(trace.params, ' '), 'journal_efface'), 'action journal_efface tracée')
end)

verifier('file du journal : base absente, les lignes attendent puis partent', function()
    reset()
    monde.dbPrete = false
    registreAdmin.provided.LogAction(1, 'role', 2, 'role=helper')
    egal(0, ecritureAvec('INSERT INTO gf_admin_log'), 'rien écrit sans base')
    monde.dbPrete = true
    envAdmin.GfAudit.viderFile()
    egal(1, ecritureAvec('INSERT INTO gf_admin_log'), 'ligne écrite au retour de la base')
end)

verifier('file du journal : échec d’écriture = ligne gardée pour une reprise', function()
    reset()
    monde.auditErreur = true
    registreAdmin.provided.LogAction(1, 'role', 2, 'role=helper')
    monde.auditErreur = false
    envAdmin.GfAudit.viderFile()
    egal(1, ecritureAvec('INSERT INTO gf_admin_log'), 'ligne reprise après l’échec')
end)

verifier('action invalide au journal (majuscules, injection) : refusée sans écriture', function()
    reset()
    registreAdmin.provided.LogAction(1, "role'; DROP TABLE gf_bans; --", nil, 'x')
    registreAdmin.provided.LogAction(1, 'Role', nil, 'x')
    egal(0, ecritureAvec('INSERT INTO gf_admin_log'), 'action refusée')
end)

verifier('refus consigné en console (S9) : une ligne par minute et par joueur, sans identifiant', function()
    reset()
    local lignes = {}
    envAdmin.print = function(...) lignes[#lignes + 1] = table.concat({ ... }, ' ') end
    monde.temps = 1000
    commande('journal', 5, 'effacer')
    commande('journal', 5, 'effacer')
    egal(1, #lignes, 'deux refus identiques dans la même minute : une seule ligne')
    egal(true, contient(lignes[1], '[gf_admin] refus'), 'préfixe [gf_admin]')
    egal(false, contient(lignes[1], 'license'), 'aucun identifiant dans la ligne')
    monde.temps = 62000
    commande('journal', 5, 'effacer')
    egal(2, #lignes, 'nouvelle ligne une minute plus tard')
    envAdmin.print = function() end
end)

verifier('détails du journal : 255 caractères au plus, UTF-8 valide', function()
    reset()
    registreAdmin.provided.LogAction(1, 'role', 2, 'ab' .. string.rep('é', 300))
    local e = monde.ecritures[#monde.ecritures]
    egal(255, utf8.len(e.params[#e.params - 1]), 'détails tronqués à 255 caractères')
end)

verifier('départ du joueur : son délai de message privé est purgé', function()
    reset()
    -- État d'un test précédent oublié : on part d'un joueur absent du module.
    envAdmin.source = 3
    registreAdmin.handlers.playerDropped()
    local t0 = monde.temps
    monde.temps = t0 + 5000
    commande('mp', 3, 2, 'premier')
    monde.temps = t0 + 5100
    envAdmin.source = 3
    registreAdmin.handlers.playerDropped()
    commande('mp', 3, 2, 'après le départ')
    egal(2, ecritureAvec('INSERT INTO gf_admin_log'), 'second message accepté après le départ')
end)

verifier('un départ tardif ne réinitialise pas le délai du refus suivant', function()
    reset()
    local lignes = {}
    local console = envAdmin.print
    envAdmin.print = function(...) lignes[#lignes + 1] = table.concat({ ... }, ' ') end
    commande('journal', 5, 'effacer')
    monde.jeton = { [5] = 'autre' }
    commande('journal', 5, 'effacer')
    envAdmin.source = 5
    registreAdmin.handlers.playerDropped()
    if monde.suivant then monde.suivant() end
    monde.temps = monde.temps + 100
    commande('journal', 5, 'effacer')
    envAdmin.print = console
    egal(2, #lignes, 'une ligne par visite, malgré le départ tardif')
    monde.jeton = { [5] = 'suivante' }
    registreAdmin.handlers.playerDropped()
    if monde.suivant then monde.suivant() end
end)

verifier('départ du joueur : son journal de refus est purgé', function()
    reset()
    local lignes = {}
    envAdmin.print = function(...) lignes[#lignes + 1] = table.concat({ ... }, ' ') end
    envAdmin.source = 5
    registreAdmin.handlers.playerDropped()
    local t0 = monde.temps
    monde.temps = t0 + 1000
    commande('journal', 5, 'effacer')
    envAdmin.source = 5
    registreAdmin.handlers.playerDropped()
    monde.temps = t0 + 1100
    commande('journal', 5, 'effacer')
    egal(2, #lignes, 'refus consigné à nouveau après le départ')
    envAdmin.print = function() end
end)

-- ----------------------------------------------------------- panneau (événements NUI)
local function evenement(nom, src, ...)
    envAdmin.source = src
    local fonction = registreAdmin.handlers[nom]
    assert(fonction, 'événement absent : ' .. nom)
    fonction(...)
end
local function derniereReponse()
    for i = #envoisClient, 1, -1 do
        if envoisClient[i].nom == 'gf_admin:panelResult' then return envoisClient[i].donnees end
    end
end
local function viderEnvois() for i = #envoisClient, 1, -1 do envoisClient[i] = nil end end

verifier('panneau : helper ne peut pas bannir (événement forgé), aucune écriture', function()
    reset(); viderEnvois()
    evenement('gf_admin:panelBan', 2, 3, 1, 'h', 'x')
    egal(false, derniereReponse().ok, 'refus signalé')
    egal(0, ecritureAvec('INSERT INTO gf_bans'), 'aucun ban écrit')
end)

verifier('panneau : modérateur bannit un helper ; refus pour un admin', function()
    reset(); viderEnvois(); monde.temps = monde.temps + 10000
    evenement('gf_admin:panelBan', 3, 2, 1, 'h', 'insultes')
    egal(true, derniereReponse().ok, 'ban accepté')
    egal(1, ecritureAvec('INSERT INTO gf_bans'), 'ban écrit')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelBan', 3, 4, 1, 'h', 'x')
    egal(false, derniereReponse().ok, 'ban d’un admin refusé')
    egal(1, ecritureAvec('INSERT INTO gf_bans'), 'pas de second ban')
end)

verifier('panneau : UID au-delà de 65535 et rejet d’une adresse moteur brute', function()
    reset(); viderEnvois(); monde.temps = monde.temps + 10000
    monde.noms[1025] = 'Grand'
    monde.identifiants[1025] = { 'license:L1025' }
    monde.noms[65535] = 'Max'
    monde.identifiants[65535] = { 'license:L65535' }
    evenement('gf_admin:panelMp', 3, 1025, 'bonjour')
    egal(true, derniereReponse().ok, 'message à l’identifiant 1025 accepté')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelMp', 3, 65535, 'bonjour')
    egal(true, derniereReponse().ok, 'message à l’identifiant 65535 accepté')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelMp', 3, 65536, 'bonjour')
    egal(false, derniereReponse().ok, 'message à un UID absent refusé')
    monde.noms[7] = 'UID élevé'
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelMp', 3, 98765, 'bonjour')
    egal(true, derniereReponse().ok, 'UID public supérieur à 65535')
    egal(7, monde.notices[#monde.notices].src, 'livraison au destinataire par le moteur')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelMp', 3, 7, 'bonjour')
    egal(false, derniereReponse().ok, 'adresse brute inconnue')
end)

verifier('la consultation du journal ne livre rien au successeur du modérateur', function()
    reset(); viderEnvois(); monde.temps = monde.temps + 10000
    monde.reconnexion = true
    evenement('gf_admin:panelJournal', 3, 1)
    egal(0, #envoisClient, 'aucune donnée au successeur')
end)

verifier('panneau : arguments invalides refusés sans aucune écriture', function()
    reset()
    local cas = {
        { 'abc', 1, 'h', 'x' }, { 2, 1.5, 'h', 'x' }, { 2, 0, 'h', 'x' }, { 2, 100000, 'h', 'x' },
        { 2, 1, 's', 'x' }, { {}, 1, 'h', 'x' }, { 2, 'trois', 'h', 'x' }, { 0, 1, 'h', 'x' },
    }
    for _, a in ipairs(cas) do
        monde.temps = monde.temps + 10000
        viderEnvois()
        evenement('gf_admin:panelBan', 3, table.unpack(a))
        local r = derniereReponse()
        egal(true, r ~= nil and r.ok == false, 'refus de ' .. tostring(a[1]) .. '/' .. tostring(a[2]) .. '/' .. tostring(a[3]))
    end
    egal(0, ecritureAvec('INSERT INTO gf_bans'), 'aucun ban écrit pour les arguments invalides')
end)

verifier('panneau : débit, un événement toutes les secondes par joueur', function()
    reset(); viderEnvois(); monde.temps = monde.temps + 10000
    evenement('gf_admin:panelBan', 3, 2, 1, 'h', 'a')
    viderEnvois()
    evenement('gf_admin:panelBan', 3, 2, 1, 'h', 'b')
    egal(0, #envoisClient, 'second événement ignoré dans la seconde')
end)

verifier('panneau : banni hors ligne par nom exact (espaces permis), noms invalides refusés', function()
    reset(); viderEnvois(); monde.temps = monde.temps + 10000
    monde.statsParNom['Jean Dupont'] = { 'license:L9' }
    evenement('gf_admin:panelBanHors', 3, '  Jean Dupont ', 1, 'j', 'absent')
    egal(true, derniereReponse().ok, 'ban hors ligne accepté')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelBanHors', 3, 'Jean\n', 1, 'j', 'x')
    egal(false, derniereReponse().ok, 'nom avec contrôle refusé')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelBanHors', 2, 'Jean Dupont', 1, 'j', 'x')
    egal(false, derniereReponse().ok, 'helper refusé')
end)

verifier('panneau : levée de ban, règle de rôle (modérateur seulement sur un ban de modérateur)', function()
    reset(); viderEnvois(); monde.temps = monde.temps + 10000
    evenement('gf_admin:panelUnban', 3, 10)
    egal(false, derniereReponse().ok, 'ban d’un admin : refusé')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelUnban', 3, 11)
    egal(true, derniereReponse().ok, 'ban d’un modérateur : levé')
    egal(1, ecritureAvec('UPDATE gf_bans'), 'une seule levée écrite')
end)

verifier('panneau : message privé refusé au helper, texte borné et journalisé', function()
    reset(); viderEnvois(); monde.temps = monde.temps + 10000
    evenement('gf_admin:panelMp', 2, 5, 'x')
    egal(false, derniereReponse().ok, 'helper refusé')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelMp', 3, 2, string.rep('a', 300))
    egal(true, derniereReponse().ok, 'message du modérateur accepté (300 caractères, borné à 160)')
    egal(1, ecritureAvec('INSERT INTO gf_admin_log'), 'message journalisé')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelMp', 3, 2, string.rep('é', 300))
    egal(false, derniereReponse().ok, 'texte trop lourd (600 octets) refusé avant tout traitement')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelMp', 3, 2, { 'table' })
    egal(false, derniereReponse().ok, 'texte non textuel refusé')
end)

verifier('panneau : rôles réservés au fondateur ; fondateur jamais nommé', function()
    reset(); viderEnvois(); monde.temps = monde.temps + 10000
    evenement('gf_admin:panelRole', 3, 5, 'admin')
    egal(false, derniereReponse().ok, 'modérateur refusé')
    egal(0, ecritureAvec('gf_admin_roles'), 'aucun rôle écrit')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelRole', 1, 2, 'fondateur')
    egal(false, derniereReponse().ok, 'rôle fondateur refusé')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelRole', 1, 6, 'helper')
    egal(false, derniereReponse().ok, 'fondateur ne reçoit pas de rôle')
    egal(0, ecritureAvec('gf_admin_roles'), 'toujours aucune écriture')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelRole', 1, 2, 'helper')
    egal(true, derniereReponse().ok, 'fondateur nomme un helper')
    egal(1, ecritureAvec('gf_admin_roles'), 'rôle écrit')
end)

verifier('panneau : liste des bans réservée aux helpers, sans identifiant', function()
    reset(); viderEnvois(); monde.temps = monde.temps + 10000
    monde.bansListe = { { id = 11, raison = 'x', auteur_role = 'moderateur', levee_ts = nil, peutLever = true } }
    evenement('gf_admin:panelBans', 5, 1)
    egal(false, derniereReponse().ok, 'joueur refusé')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelBans', 2, 'abc')
    local donnees
    for _, e in ipairs(envoisClient) do if e.nom == 'gf_admin:panelBansData' then donnees = e.donnees end end
    egal(true, donnees ~= nil and #donnees.lignes == 1, 'liste envoyée au helper')
    for _, cle in ipairs({ 'license', 'license2', 'fivem', 'discord', 'steam', 'identifier' }) do
        egal(nil, donnees.lignes[1][cle], 'aucun champ ' .. cle)
    end
end)

verifier('journal : date lisible (created_ts en secondes Unix), jamais le nombre brut', function()
    reset()
    local ts = 1764720000
    monde.journal = { { id = 1, created_ts = ts, admin_name = 'Fond', action = 'ban', target_name = 'Jo', details = 'x' },
                      { id = 2, admin_name = 'Fond', action = 'role' } }
    monde.journalNb = 2
    commande('journal', 2)
    local lignes = {}
    for _, n in ipairs(monde.notices) do if n.src == 2 then lignes[#lignes + 1] = n.msg end end
    egal(2, #lignes, 'deux lignes affichées')
    egal(true, contient(lignes[1], os.date('!%d/%m/%Y %H:%M UTC', ts)), 'date lisible, heure UTC')
    egal(false, contient(lignes[1], tostring(ts)), 'pas de nombre brut dans la ligne')
    egal(true, contient(lignes[2], '—'), 'ligne sans date : tiret, sans erreur')
    local lecture
    for _, s in ipairs(monde.sqlLus or {}) do if s:find('FROM gf_admin_log ORDER BY', 1, true) then lecture = s end end
    egal(true, lecture ~= nil and lecture:find('UNIX_TIMESTAMP(created_at) AS created_ts', 1, true) ~= nil,
        'la requête rend la date en secondes')
end)

verifier('panneau : journal refusé à un joueur sans rôle, accepté à un helper, sans identifiant', function()
    reset(); viderEnvois(); monde.temps = monde.temps + 10000
    monde.journalNb = 1
    monde.journal = { { id = 1, created_at = '2026-12-01 10:00:00', admin_name = 'Fond', action = 'ban', target_name = 'Jo', details = 'x', admin_identifier = 'license:L1' } }
    evenement('gf_admin:panelJournal', 5, 1)
    egal(false, derniereReponse().ok, 'joueur refusé')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelJournal', 2, 1)
    local donnees
    for _, e in ipairs(envoisClient) do if e.nom == 'gf_admin:panelJournalData' then donnees = e.donnees end end
    egal(true, donnees ~= nil and #donnees.lignes == 1, 'journal envoyé au helper')
    local lecture
    for _, s in ipairs(monde.sqlLus or {}) do if s:find('FROM gf_admin_log ORDER BY', 1, true) then lecture = s end end
    egal(true, lecture ~= nil and not lecture:find('identifier', 1, true), 'la requête ne lit aucun identifiant')
end)

verifier('panneau : journal réservé aux helpers ; effacement réservé au fondateur, avec trace', function()
    reset(); viderEnvois(); monde.temps = monde.temps + 10000
    monde.journalNb = 3
    evenement('gf_admin:panelErase', 3)
    egal(false, derniereReponse().ok, 'modérateur ne peut pas effacer')
    egal(0, ecritureAvec('DELETE FROM gf_admin_log'), 'rien effacé')
    monde.temps = monde.temps + 10000
    evenement('gf_admin:panelErase', 1)
    egal(true, derniereReponse().ok, 'fondateur efface')
    egal(1, ecritureAvec('DELETE FROM gf_admin_log'), 'effacement exécuté')
    egal(1, ecritureAvec('INSERT INTO gf_admin_log'), 'trace laissée')
end)

print(('%d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
