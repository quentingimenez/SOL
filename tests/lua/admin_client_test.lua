-- =============================================================================
--  Tests du client de gf_admin : ce que le serveur envoie arrive bien à la NUI,
--  et ce que la NUI demande arrive bien au serveur (SEC-15).
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/admin_client_test.lua
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')

local DOSSIER = 'server-data/resources/[sol]/gf_admin/'
local ok = 0

local function verifier(condition, message)
    if not condition then
        io.stderr:write(('ECHEC : %s\n'):format(tostring(message)))
        os.exit(1)
    end
    ok = ok + 1
end

local function egal(obtenu, attendu, message)
    verifier(obtenu == attendu, ('%s (attendu %s, obtenu %s)'):format(message, tostring(attendu), tostring(obtenu)))
end

local function panneau()
    local rien = function() end
    local commandes = {}
    local sb = F.sandbox({
        source = 65535,
        resource = 'gf_admin',
        exports = { gf_ui = { PushLayer = rien, PopLayer = rien } },
        globals = {
            TerrassePrete = true, SetNuiFocusKeepInput = rien, RegisterKeyMapping = rien,
            RegisterCommand = function(k, fn) commandes[k] = fn end,
            GetResourceState = function() return 'stopped' end,
        },
    })
    sb:load(DOSSIER .. 'demandes.lua')
    sb:load(DOSSIER .. 'client.lua')
    sb.commandes = commandes
    return sb
end

-- Ouvre le panneau avec les données du serveur, rend les données vues par la NUI.
local function ouvrir(sb, donnees)
    local demande = sb.sent[#sb.sent]
    if not demande or demande.nom ~= 'gf_admin:requestData' then
        sb:emit('gf_admin:open')
        demande = table.remove(sb.sent)
    end
    sb:emit('gf_admin:data', donnees, demande.args[1])
    sb:runThread(#sb.threads)
    for i = #sb.nuiMessages, 1, -1 do
        if sb.nuiMessages[i].type == 'data' then return sb.nuiMessages[i].data end
    end
end

-- Service sur place : reproduire le second F10 sans charger la terrasse.
for _, mode in ipairs({ 'attack', 'redzone', 'domination' }) do
    local sb = panneau()
    sb.env.TerrassePrete = false
    sb:emit('gf_core:modeChanged', mode)
    sb.commandes.admin()
    sb:emit('gf_admin:proposerService', sb.sent[#sb.sent].args[1])
    egal(sb.focus[1], true, mode .. ' : confirmation')
    sb:nuiCall('service', { entrer = true })
    egal(sb.focus[1], false, mode .. ' : retour au jeu')
    sb:emit('gf_admin:enService', true, true)
    sb.commandes.admin()
    egal(sb.sent[#sb.sent].nom, 'gf_admin:requestData', 'second F10')
    verifier(ouvrir(sb, {players={}}) ~= nil, mode .. ' : données reçues')
    egal(sb.focus[1], true, mode .. ' : panneau ouvert')
    sb:nuiCall('close', {})
    egal(sb.focus[1], false, mode .. ' : fermeture')
    sb:emit('gf_admin:enService', false)
    sb:emit('gf_admin:data', {})
    egal(sb.focus[1], false, mode .. ' : réponse tardive ignorée')
end

-- Droits : transmis tels quels, sans quoi le panneau cache bans, rôles et journal.
do
    local droits = { ban = true, role = true, bansVoir = true, kick = false }
    local vu = ouvrir(panneau(), { players = {}, weapons = {}, vehicles = {}, droits = droits })
    verifier(type(vu.droits) == 'table', 'les droits arrivent à la NUI')
    for cle, valeur in pairs(droits) do egal(vu.droits[cle], valeur, 'droit transmis : ' .. cle) end

    for _, faux in ipairs({ false, 'tout', 1 }) do
        vu = ouvrir(panneau(), { players = {}, droits = faux })
        egal(type(vu.droits), 'table', 'droits mal formés : table vide')
        egal(next(vu.droits), nil, 'droits mal formés : aucun droit')
    end
    vu = ouvrir(panneau(), { players = { { id = 3, role = 'helper' } } })
    egal(next(vu.droits), nil, 'droits absents : aucun droit')
    egal(vu.players[1].role, 'helper', 'le rôle de chaque joueur arrive à la NUI')
end

-- Chaque droit lu par la NUI est envoyé par le serveur, et inversement.
do
    local function lire(nom)
        local f = assert(io.open(F.root() .. '/' .. DOSSIER .. nom, 'r'))
        local texte = f:read('a')
        f:close()
        return texte
    end
    local envoyes, lus = {}, {}
    local table_droits = lire('droits.lua'):match('ACTIONS_DROITS = {(.-)\n}')
    for cle in table_droits:gmatch("([%a]+) = '") do envoyes[cle] = true end
    for cle in table_droits:gmatch("%['([%a]+)'%] = '") do envoyes[cle] = true end
    for cle in lire('html/sanctions.js'):match('function visibilite(.-)\n  }'):gmatch('d%.(%a+) === true') do lus[cle] = true end
    for cle in lire('html/staff.js'):gmatch('droits%.(%a+)') do lus[cle] = true end
    verifier(next(envoyes) and next(lus), 'listes de droits trouvées')
    for cle in pairs(lus) do verifier(envoyes[cle], 'droit lu par la NUI mais jamais envoyé : ' .. cle) end
    for cle in pairs(envoyes) do
        -- « unban » est jugé ban par ban (peutLever) : la NUI ne le lit pas.
        verifier(lus[cle] or cle == 'unban', 'droit envoyé mais jamais lu : ' .. cle)
    end
end

-- Demandes de la NUI : relayées au serveur quand le panneau est ouvert, avec leurs arguments.
local DEMANDES = {
    { 'panelBan', { cible = 4, nombre = 2, unite = 'j', raison = 'triche' }, { 4, 2, 'j', 'triche' } },
    { 'panelBanHors', { nom = 'Bob', nombre = 1, unite = 'h', raison = 'x' }, { 'Bob', 1, 'h', 'x' } },
    { 'panelUnban', { numero = 7 }, { 7 } },
    { 'panelMp', { cible = 4, texte = 'bonjour' }, { 4, 'bonjour' } },
    { 'panelRole', { cible = 4, role = 'helper' }, { 4, 'helper' } },
    { 'panelBans', { page = 2 }, { 2 } },
    { 'panelJournal', { page = 3 }, { 3 } },
    { 'panelErase', {}, {} },
}
for _, demande in ipairs(DEMANDES) do
    local nom, donnees, attendu = demande[1], demande[2], demande[3]
    local sb = panneau()
    egal(sb:nuiCall(nom, donnees).ok, true, nom .. ' : répond même panneau fermé')
    egal(#sb.sent, 0, nom .. ' : rien n\'est envoyé panneau fermé')
    ouvrir(sb, { players = {} })
    egal(sb:nuiCall(nom, donnees).ok, true, nom .. ' : répond')
    egal(#sb.sent, 1, nom .. ' : une demande envoyée')
    egal(sb.sent[1].nom, 'gf_admin:' .. nom, nom .. ' : bon événement')
    egal(#sb.sent[1].args, #attendu, nom .. ' : nombre d\'arguments')
    for i, valeur in ipairs(attendu) do egal(sb.sent[1].args[i], valeur, nom .. ' : argument ' .. i) end
end

-- Réponses du serveur : relayées à la NUI.
for evenement, type_nui in pairs({ panelBansData = 'bansData', panelJournalData = 'journalData', panelResult = 'panelResult' }) do
    local sb = panneau()
    sb:emit('gf_admin:' .. evenement, { action = 'ban', ok = true, message = 'fait', lignes = { 1 } })
    egal(#sb.nuiMessages, 1, evenement .. ' : un message à la NUI')
    egal(sb.nuiMessages[1].type, type_nui, evenement .. ' : type')
    sb:emit('gf_admin:' .. evenement, 'pas une table')
    egal(#sb.nuiMessages, 1, evenement .. ' : valeur mal formée ignorée')
end

-- Les démarrages, positions et arrêts viennent uniquement du serveur.
-- Deux vues successives peuvent concerner le même personnage réseau.
do
    local sb = panneau()
    local env, suivi, mouvements, visible = sb.env, {}, {}, true
    local function oui() return true end
    for _, nom in ipairs({ 'PlayerId', 'GetEntityHeading', 'GetEntityCollisionDisabled', 'IsEntityPositionFrozen',
        'GetPlayerInvincible', 'SetEntityVisible', 'SetEntityCollision', 'FreezeEntityPosition',
        'SetEntityInvincible', 'SetPlayerInvincible', 'DoScreenFadeIn', 'DoScreenFadeOut', 'RequestCollisionAtCoord',
        'SetEntityHeading', 'SetTextFont', 'SetTextScale', 'SetTextColour', 'SetTextCentre', 'SetTextOutline',
        'BeginTextCommandDisplayText', 'AddTextComponentSubstringPlayerName', 'EndTextCommandDisplayText' }) do
        env[nom] = function() return false end
    end
    env.Wait = coroutine.yield
    env.PlayerPedId = function() return 7 end
    env.GetActivePlayers = function() return { 0, 2 } end
    env.GetPlayerPed = function(i) return i + 7 end
    env.GetPlayerFromServerId = function() error('une route ne désigne pas le personnage') end
    env.DoesEntityExist = function(ped) return ped == 7 or (ped == 9 and visible) end
    env.NetworkGetNetworkIdFromEntity = function(ped) return 300 + ped end
    env.IsEntityVisible, env.NetworkGetEntityIsNetworked = oui, oui
    env.GetEntityCoords = function() return { x = 1, y = 2, z = 3 } end
    env.NetworkSetInSpectatorMode = function(actif, ped) suivi[#suivi + 1] = actif and ped or false end
    env.SetEntityCoords = function(_, x) mouvements[#mouvements + 1] = x end
    local function vue(reference, x)
        return { reference = reference, target = 70002, reseau = 309, x = x or 5, y = 7, z = 8, name = 'Bob' }
    end
    env.source = 4
    env.TriggerEvent('gf_admin:spectateStart', vue(1))
    sb:emit('gf_admin:spectateStart', vue(nil))
    egal(#suivi, 0, 'démarrage local ou sans référence refusé')
    sb:emit('gf_admin:spectateStart', vue(2))
    egal(suivi[1], 9, 'seul le personnage désigné par le serveur est suivi')
    sb:emit('gf_admin:spectateStop', 1)
    env.source = 4
    env.TriggerEvent('gf_admin:spectateStop', 2)
    egal(#suivi, 1, 'arrêts ancien et local ignorés')
    visible = false
    sb:emit('gf_admin:spectatePos', vue(2, 22))
    sb:emit('gf_admin:spectatePos', vue(1, 23))
    env.source = 4
    env.TriggerEvent('gf_admin:spectatePos', vue(2, 24))
    local fil = coroutine.create(sb.threads[#sb.threads])
    assert(coroutine.resume(fil))
    sb:advance(500)
    assert(coroutine.resume(fil))
    egal(mouvements[#mouvements], 22, 'seules les coordonnées de la bonne vue sont utilisées')
    env.GetPlayerPed = function(i) return i == 2 and 12 or 7 end
    env.DoesEntityExist = function(ped) return ped == 7 or ped == 12 end
    env.NetworkGetNetworkIdFromEntity = function() return 309 end
    env.GetActivePlayers = function() return { 2 } end
    sb:advance(500)
    assert(coroutine.resume(fil))
    egal(suivi[#suivi] == 12, false, 'un numéro réseau réattribué ne suffit pas pour observer un nouveau personnage')
    sb:emit('gf_admin:spectatePos', vue(2, 25))
    sb:advance(500)
    assert(coroutine.resume(fil))
    egal(suivi[#suivi], 12, 'une nouvelle position confirmée permet de suivre le personnage réapparu')
    local position = #mouvements
    local etats, joueur = {}, {}
    for _, nom in ipairs({ 'SetEntityVisible', 'SetEntityCollision', 'FreezeEntityPosition',
        'SetEntityInvincible', 'SetEntityHeading' }) do
        env[nom] = function() etats[#etats + 1] = nom end
    end
    env.SetPlayerInvincible = function(_, actif) joueur[#joueur + 1] = actif end
    sb:emit('gf_core:spawned')
    egal(#mouvements, position, 'ne pas déplacer le personnage qui vient de réapparaître')
    egal(#etats, 0, 'le mode vient de définir le nouvel état du personnage')
    egal(joueur[1], false, 'fin de la protection du joueur en observation')
    egal(suivi[#suivi], false, 'fin à la réapparition')
    egal(sb.sent[1].nom, 'gf_admin:spectateEnded', 'le serveur est averti')
    egal(sb.sent[1].args[1], 2, 'fin de la vue exacte')
    env.PlayerPedId = function() return 0 end
    sb:emit('gf_admin:spectateStart', vue(3))
    egal(sb.sent[2].args[1], 3, 'personnage indisponible au départ, restaurer le monde')
end

do
    local sb = panneau()
    ouvrir(sb, {})
    sb:advance(1000)
    sb:nuiCall('refresh', {})
    local numero = sb.sent[#sb.sent].args[1]
    verifier(type(numero) == 'number' and numero > 0, 'les demandes F10 ont une référence')
    sb:nuiCall('close', {})
    sb:emit('gf_admin:data', { players = {} }, numero)
    sb:emit('gf_admin:proposerService', numero)
    egal(sb.focus[1], false, 'fermeture pendant les droits, aucune réouverture')
    sb:advance(500)
    sb.commandes.admin()
    local actuelle = sb.sent[#sb.sent].args[1]
    verifier(actuelle ~= numero, 'la demande suivante est distincte')
    sb:emit('gf_admin:data', { players = {} }, actuelle)
    local ancien = #sb.threads
    sb:emit('gf_admin:data', { players = {} }, numero)
    egal(#sb.threads, ancien, 'une ancienne réponse est ignorée')
    sb:nuiCall('close', {})
    sb:advance(500)
    sb.commandes.admin()
    ouvrir(sb, { players = { { uid = 71 } } })
    local n = #sb.nuiMessages
    sb:runThread(ancien)
    egal(#sb.nuiMessages, n, 'pas de données ou de photos de l’ouverture précédente')
    sb:nuiCall('close', {})
    sb:nuiCall('refresh', {})
    sb:advance(1000)
    egal(#sb.sent, 3, 'un rafraîchissement du panneau fermé est ignoré')
end

for _, famille in ipairs({ 'weapons', 'vehicles' }) do
    local sb = panneau()
    sb.env.GetResourceState = function() return 'started' end
    local n
    sb.env.exports.gf_thumbs = { Get = function(_, cle)
        if cle == famille then
            sb:nuiCall('close', {})
            sb:advance(500)
            sb.commandes.admin()
            sb:emit('gf_admin:data', { players = {} }, sb.sent[#sb.sent].args[1])
            n = #sb.nuiMessages
        end
        return { photo = 'ancienne' }
    end }
    ouvrir(sb, { weapons = { { name = 'arme' } }, vehicles = { { model = 'sol' } } })
    egal(#sb.nuiMessages, n, 'fermeture pendant les photos ' .. famille)
end

do
    local sb = panneau()
    ouvrir(sb, {})
    for _ = 1, 5 do sb:nuiCall('refresh', {}) end
    sb:advance(499)
    egal(#sb.sent, 0, 'rafraîchissements regroupés')
    sb:advance(1)
    egal(#sb.sent, 1, 'une seule demande à 500 ms')
    sb:nuiCall('refresh', {})
    sb:nuiCall('close', {})
    sb:advance(500)
    egal(#sb.sent, 1, 'le rappel est annulé à la fermeture')
end

print(('Panneau admin, côté client : %d test(s) réussi(s), 0 échec(s)'):format(ok))
