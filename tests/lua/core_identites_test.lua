-- Réutilisation des adresses moteur dans le cœur du jeu. Tous les UID sont
-- différents des adresses et tous les comptes dépassent la précision d'un double.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T, F = require('assert'), require('fivem')
local base = 'server-data/resources/[sol]/gf_core/'
local function rien() end
local function demarrer()
    local s = { ids = { 8021, 8113, 8355 }, jetons = { 'a', 'b', 'c' }, morts = {}, commandes = {},
        positions = {}, suppressions = 0, equipements = 0 }
    local function compte(src) return 'fivem:765432109876543' .. s.ids[src] end
    local db = dofile('tests/lua/lib/comptes.lua')({}, function(src)
        if not s.panne and s.ids[src] then return compte(src), s.jetons[src], s.ids[src] end
    end)
    function db:Route(uid)
        for src, numero in pairs(s.ids) do if numero == uid then return src end end
    end
    local function attendre(nom)
        if s.attente == nom then
            s.attente, s.jetons[1] = nil, 'remplacement'
        end
    end
    local options = { resource = 'gf_core', source = 1, exports = {
        gf_db = db,
        integration = {
            Entree = function() attendre('entree') return true end,
            Regle = function() attendre('tir') return true end,
        },
        gf_inventory = {
            GetObtained = function() attendre('obtenues') return { 'dbcarrot' } end,
            GetEquipped = function() attendre('selection') return { 'dbcarrot' } end,
            GetWeaponAccessories = function() attendre('accessoires') return {}, { 'lanceur' } end,
        },
    }, globals = {
        GetResourceState = function(nom) return (nom == 'gf_db' and s.panne) and 'stopped' or 'started' end,
        GetInvokingResource = function() return 'integration' end,
        GetPlayerName = function(i) return s.ids[i] and ('joueur-' .. i) end,
        GetPlayerIdentifiers = function(i) return s.ids[i] and { s.mauvais or compte(i) } or {} end,
        GetPlayerPed = function(i) assert(s.ids[tonumber(i)], 'route attendue') return 100 + i end,
        GetEntityCoords = function() return { x = 5, y = 10, z = 2 } end,
        GetEntityHealth = function() return s.sante or 0 end,
        NetworkGetEntityFromNetworkId = function(i) return i end,
        NetworkGetEntityOwner = function(i) return i == 888 and 1 or i - 100 end,
        GetEntityType = function(i) return i == 888 and 2 or 1 end,
        GetPlayerRoutingBucket = function(i) return s.positions[i] end,
        SetPlayerRoutingBucket = function(i, n) s.positions[i] = n end,
        DoesEntityExist = function() return true end,
        DeleteEntity = function() s.suppressions = s.suppressions + 1 end,
        RegisterCommand = function(nom, action) s.commandes[nom] = action end,
        AddStateBagChangeHandler = rien, SetRoutingBucketPopulationEnabled = rien,
        CancelEvent = function() s.annule = true end,
        print = rien, MySQL = {},
    } }
    local sb = F.sandbox(options)
    sb.env._G = sb.env
    sb:load(base .. 'config.lua')
    for ligne in io.lines(F.root() .. '/' .. base .. 'fxmanifest.lua') do
        local fichier = ligne:match("^server_script '([^']+)'")
        if fichier then sb:script(base, fichier) end
    end
    local core = sb.provided
    s.core, s.sb, s.db = core, sb, db
    sb.env.AddEventHandler('gf:playerKilled', function(v, t)
        s.morts[#s.morts + 1] = { victime = v, tireur = t }
    end)
    sb.env.AddEventHandler('gf:armourGranted', function() s.equipements = s.equipements + 1 end)
    sb.env.Config.ShotValidation.enabled = false
    core.RegisterMode('duel', { label = 'Duel', bucket = 42, maxPlayers = 2, canJoinExport = 'Entree', allowDamageExport = 'Regle' })
    function s.entrer(route)
        core.SetMode(route, 'duel')
        core.Spawn(route, { x = 5, y = 10, z = 2, weapons = { { name = 'WEAPON_PISTOL' } } })
        core.SetTeam(route, route == 1 and 'A' or 'B')
    end
    function s.emettre(route, nom, ...)
        options.source = route
        sb:emit(nom, ...)
    end
    function s.tirer()
        s.annule = false
        sb:emit('weaponDamageEvent', '1', {
            hitGlobalId = 102, weaponDamage = 20, weaponType = sb.env.ShotValidation.joaat('WEAPON_PISTOL'),
        })
    end
    function s.reprendre(route, jeton)
        s.panne = false
        s.jetons[route] = jeton
        sb:emit('gf_db:sessionRouverte', route, compte(route), jeton)
    end
    function s.envois(nom)
        local n = 0
        for _, msg in ipairs(sb.sent) do if msg.nom == nom then n = n + 1 end end
        return n
    end
    return s
end

for _, cause in ipairs({ 'compte', 'jeton' }) do
    local s = demarrer()
    s.emettre(1, 'gf_core:ready')
    s.entrer(1)
    s.core.SetProtected(1, true)
    s.emettre(1, 'gf_core:vehicle', 888)
    T.equal(s.core.GetTeam(1), 'A', 'équipe initiale')
    T.equal(s.core.IsProtected(1), true, 'protection initiale')
    s.jetons[1] = 'autre'
    if cause == 'compte' then s.ids[1] = 9001 end
    T.equal(s.core.CountPlayersInMode('duel'), 0, 'pas de place fantôme avant toute action, ' .. cause)
    T.equal(s.core.GetMode(1), nil, 'aucun mode hérité, ' .. cause)
    T.equal(s.core.GetTeam(1), nil, 'aucune équipe héritée, ' .. cause)
    T.equal(s.core.IsProtected(1), false, 'aucune protection héritée, ' .. cause)
    T.equal(s.core.CountPlayersInMode('duel'), 0, 'aucune place fantôme, ' .. cause)
    s.sb.sent = {}
    s.emettre(1, 'gf_core:ready')
    T.equal(s.core.GetMode(1), 'lobby', 'nouvel arrivant sans limite de la visite précédente, ' .. cause)
    T.equal(s.envois('gf_core:spawn'), 1, 'première apparition de la nouvelle visite')
    T.equal(s.suppressions, 0, 'un numéro de véhicule associé à une adresse recyclée ne suffit pas')
    s.emettre(1, 'gf_core:vehicle', 888)
    s.emettre(1, 'playerDropped')
    s.sb:advance(1)
    T.equal(s.core.GetMode(1), 'lobby', 'départ tardif sur la même adresse, ' .. cause)
    T.equal(s.suppressions, 0, 'aucune suppression sur un départ tardif, ' .. cause)
    s.emettre(1, 'playerDropped')
    s.ids[1] = nil
    s.sb:advance(1)
    T.equal(s.suppressions, 1, 'le véhicule est bien retiré au vrai départ, ' .. cause)
end

for _, cause in ipairs({ 'stable', 'tireur', 'victime', 'réouverture', 'absent' }) do
    local s = demarrer()
    s.entrer(1)
    s.entrer(2)
    s.tirer()
    T.check(not s.annule, 'premier dégât valide')
    if cause == 'tireur' then s.jetons[1] = 'remplacement'
    elseif cause == 'victime' then s.ids[2], s.jetons[2] = 8790, 'retour'
    elseif cause == 'réouverture' then s.reprendre(1, 'réouvert')
    elseif cause == 'absent' then s.ids[1] = nil end
    s.emettre(2, 'baseevents:onPlayerDied')
    local mort = s.morts[1]
    if cause == 'victime' then
        T.equal(#s.morts, 0, 'ne pas attribuer une ancienne mort au remplaçant')
    else
        T.check(mort and mort.victime == 2, 'victime adressée au moteur')
        if mort then
            local stable = cause == 'stable' or cause == 'réouverture'
            T.equal(mort.tireur, stable and 1 or nil, 'crédit au tireur admis, ' .. cause)
            T.equal(s.envois('gf_ui:kill'), stable and 1 or 0, 'notification personnelle du tir, ' .. cause)
        end
    end
end

do
    local s = demarrer()
    s.entrer(1)
    s.entrer(2)
    s.attente = 'tir'
    s.tirer()
    T.equal(s.attente, nil, 'règle du mode exécutée')
    T.check(s.annule, 'changement de visite pendant la vérification du tir')
    T.equal(s.envois('gf_ui:hit'), 0, 'aucun retour sur la nouvelle visite')
    s.emettre(2, 'baseevents:onPlayerDied')
    T.check(s.morts[1] and not s.morts[1].tireur, 'personne ne reçoit le crédit de ce tir')
end

for _, cause in ipairs({ 'réouverture', 'retour', 'remplacement' }) do
    local s = demarrer()
    s.entrer(1)
    s.entrer(2)
    s.tirer()
    s.sante = 100
    s.emettre(2, 'baseevents:onPlayerDied')
    T.equal(#s.morts, 0, 'mort en attente')
    if cause == 'réouverture' then
        s.reprendre(1, 'réouvert')
    else
        if cause == 'remplacement' then s.ids[1] = 9001 end
        s.jetons[1] = 'nouveau'
    end
    s.reprendre(2, 'réouverte')
    s.sante = 0
    s.sb:advance(250)
    T.equal(#s.morts, 1, 'une seule mort malgré la réouverture')
    T.equal(s.morts[1] and s.morts[1].tireur, cause == 'réouverture' and 1 or nil,
        'crédit en attente, ' .. cause)
end

do
    local s = demarrer()
    s.entrer(1)
    s.jetons[1] = 'autre'
    s.entrer(1)
    s.emettre(1, 'gf_core:vehicle', 888)
    s.emettre(1, 'playerDropped')
    s.ids[1] = nil
    s.sb:advance(1)
    T.equal(s.suppressions, 1, 'le vrai départ reste traité même si aucun signal tardif ne survient')
end

for _, phase in ipairs({ 'accessoires', 'selection', 'obtenues' }) do
    local s = demarrer()
    s.entrer(1)
    s.sb.sent, s.attente = {}, phase
    if phase == 'accessoires' then s.core.GiveWeapons(1, { 'dbcarrot' })
    else s.core.UpdateWeapons(1, {}) end
    T.equal(s.attente, nil, 'lecture des armes, ' .. phase)
    T.equal(s.envois('gf_core:giveWeapons') + s.envois('gf_core:updateWeapons'), 0,
        'pas de livraison à la visite suivante, ' .. phase)
    T.equal(s.equipements, 0, 'pas de grâce de protection, ' .. phase)
end

do
    local s = demarrer()
    s.core.SetMode(1, 'lobby')
    s.attente = 'entree'
    s.commandes.setmode(0, { '8021', 'duel' })
    T.equal(s.attente, nil, 'contrôle du mode réellement effectué')
    T.equal(s.positions[1], 0, 'une autorisation ancienne ne déplace pas le nouveau personnage')
end

do
    local s = demarrer()
    s.entrer(1)
    s.ids[3], s.ids[1], s.jetons[3] = 8021, nil, 'nouveau'
    s.emettre(3, 'gf_core:ready')
    T.equal(s.core.CountPlayersInMode('duel'), 0, 'aucune ancienne place du même compte')
    T.equal(s.core.GetMode(3), 'lobby', 'même compte revenu sur une autre adresse')
    s.emettre(1, 'playerDropped')
    T.equal(s.core.GetMode(3), 'lobby', 'départ tardif sans effet sur la nouvelle visite')
end

for _, phase in ipairs({ 'déplacé', 'en attente', 'deux attentes', 'départ réel' }) do
    local s = demarrer()
    if phase == 'deux attentes' then
        s.panne = true
        s.emettre(1, 'gf_core:ready')
    else
        s.entrer(1)
    end
    if phase == 'déplacé' then
        s.ids[3], s.ids[1], s.jetons[3] = 8021, nil, 'déplacé'
        s.emettre(3, 'gf_core:ready')
    else
        s.panne = true
    end
    s.ids[1], s.jetons[1] = 9001, 'nouveau'
    s.emettre(1, 'gf_core:ready')
    if s.panne then
        s.sb:advance(10000)
        s.emettre(1, 'gf_core:ready')
    end
    s.emettre(1, 'playerDropped')
    if phase == 'départ réel' then
        s.ids[1] = nil
        s.sb:advance(1)
        s.ids[1] = 9001
    end
    if s.panne then s.reprendre(1, 'admise') end
    s.sb:advance(10)
    T.equal(s.core.GetMode(1), phase ~= 'départ réel' and 'lobby' or nil,
        'le départ concerne la visite et non son successeur, ' .. phase)
    if phase == 'déplacé' then T.equal(s.core.GetMode(3), 'lobby', 'aucune fermeture du joueur déplacé') end
end

-- Réattributions successives, avec ou sans registre lors des anciennes
-- arrivées. Tester les deux ordres d'un départ en rafale et de sa confirmation.
for masque = 0, 7 do
    for _, grouper in ipairs({ false, true }) do
        local s = demarrer()
        for i = 1, 3 do
            s.ids[1], s.jetons[1] = 9000 + i, 'passage-' .. i
            s.panne = masque & (1 << (i - 1)) ~= 0
            s.emettre(1, 'gf_core:ready')
        end
        s.panne = false
        s.ids[1], s.jetons[1] = 9888, 'final'
        s.emettre(1, 'gf_core:ready')
        for _ = 1, 3 do
            s.emettre(1, 'playerDropped')
            if not grouper then s.sb:advance(1) end
        end
        s.sb:advance(1)
        T.equal(s.core.GetMode(1), 'lobby', 'trois arrivées puis départs tardifs ' .. masque .. tostring(grouper))
        s.emettre(1, 'playerDropped')
        s.ids[1] = nil
        s.sb:advance(1)
        T.equal(s.core.CountPlayersInMode('lobby'), 0, 'le départ réel libère la place')
    end
end

for _, panne in ipairs({ true, false }) do
    local s = demarrer()
    s.panne = true
    s.emettre(1, 'gf_core:ready')
    s.ids[3], s.ids[1], s.jetons[3] = 8021, 9001, 'retour'
    s.panne = panne
    s.emettre(3, 'gf_core:ready')
    if panne then s.reprendre(3, 'retour') end
    s.emettre(1, 'gf_core:ready')
    s.emettre(1, 'playerDropped')
    s.sb:advance(1)
    T.equal(s.core.GetMode(1), 'lobby', 'adresse réutilisée après déplacement de la demande, ' .. tostring(panne))
    T.equal(s.core.GetMode(3), 'lobby', 'le déplacement est confirmé')
end

for _, renouveler in ipairs({ false, true }) do
    local s = demarrer()
    s.entrer(1)
    if renouveler then s.reprendre(1, 'réouvert') end
    s.sb:advance(3000)
    s.sb.env.GetEntityCoords = function() return { x = 1700, y = 1100, z = 167 } end
    s.emettre(1, 'gf_core:ready')
    T.equal(s.envois('gf_core:spawn'), 1, 'une apparition confirmée malgré la réouverture ' .. tostring(renouveler))
end

for _, cause in ipairs({ 'même compte', 'autre compte', 'départ', 'autre visite', 'démarrage normal' }) do
    local s = demarrer()
    s.panne = true
    s.emettre(1, 'gf_core:ready')
    s.sb:advance(10000)
    s.emettre(1, 'gf_core:ready')
    T.equal(s.envois('gf_core:spawn'), 0, 'aucune admission pendant la panne')
    if cause == 'autre compte' then s.ids[1] = 9001 end
    if cause == 'départ' then s.emettre(1, 'playerDropped') end
    s.reprendre(1, 'admise')
    if cause == 'autre visite' then s.jetons[1] = 'suivante' end
    if cause == 'démarrage normal' then s.emettre(1, 'gf_core:ready') end
    s.sb:advance(4000)
    local entree = cause == 'même compte' or cause == 'démarrage normal'
    T.equal(s.core.GetMode(1), entree and 'lobby' or nil, 'reprise différée pour la bonne personne, ' .. cause)
    T.equal(s.envois('gf_core:spawn'), entree and 1 or 0, 'aucune perte ni doublon au démarrage, ' .. cause)
end

do
    local s = demarrer()
    s.panne = true
    s.emettre(1, 'gf_core:ready')
    T.equal(s.core.GetMode(1), nil, 'pas de première admission sans compte')
    T.equal(s.envois('gf_core:spawn'), 0, 'pas de personnage sans compte')
    s.panne = false
    s.entrer(1)
    s.panne = true
    s.commandes.lobby(1)
    T.equal(s.core.GetMode(1), 'lobby', 'retour au lobby pour un compte confirmé pendant une coupure')
    s.mauvais = 'fivem:98283719101234'
    T.equal(s.core.GetMode(1), nil, 'le registre indisponible ne rend pas une adresse fiable')
end

for _, phase in ipairs({ 'rouverte', 'réouverture en cours', 'sortie pendant la reprise' }) do
    local s = demarrer()
    s.entrer(1)
    s.core.SetProtected(1, true)
    s.emettre(1, 'onResourceStop', 'gf_db')
    s.panne = true
    if phase == 'rouverte' then s.reprendre(1, 'visite-rouverte') end
    s.emettre(1, 'playerDropped')
    if phase == 'sortie pendant la reprise' then s.ids[1] = nil end
    s.sb:advance(1)
    if phase == 'réouverture en cours' then s.reprendre(1, 'visite-rouverte') end
    if phase ~= 'sortie pendant la reprise' then
        T.equal(s.core.GetMode(1), 'duel', 'mode conservé après départ antérieur, ' .. phase)
        T.equal(s.core.GetTeam(1), 'A', 'équipe conservée après départ antérieur, ' .. phase)
        T.equal(s.core.IsProtected(1), true, 'protection conservée après départ antérieur, ' .. phase)
        s.emettre(1, 'playerDropped')
        s.ids[1] = nil
        s.sb:advance(1)
    end
    T.equal(s.core.CountPlayersInMode('duel'), 0, 'le vrai départ retire la visite, ' .. phase)
end

do
    local s = demarrer()
    local session = s.db.Session
    function s.db:Session(src)
        local id, jeton, uid = session(self, src)
        return id, jeton, uid, true
    end
    s.entrer(1)
    s.emettre(1, 'playerDropped')
    s.sb:advance(1)
    T.equal(s.core.GetMode(1), 'duel', 'départ antérieur à la première observation du joueur par le cœur')
    s.emettre(1, 'playerDropped')
    s.ids[1] = nil
    s.sb:advance(1)
    T.equal(s.core.CountPlayersInMode('duel'), 0, 'la vraie sortie avec réattribution annoncée')
end

for _, attente in ipairs({false, true}) do
    local s = demarrer()
    s.entrer(1)
    s.emettre(1, 'onResourceStop', 'gf_db')
    s.panne = true
    if attente then
        s.ids[1] = 9001
        s.emettre(1, 'gf_core:ready')
    end
    s.emettre(1, 'playerDropped')
    local nom = s.sb.env.GetPlayerName
    s.sb.env.GetPlayerName = function() return nil end
    s.sb:advance(1)
    s.sb.env.GetPlayerName = nom
    s.reprendre(1, 'autre-connexion')
    s.sb:advance(1)
    T.equal(s.core.GetMode(1), nil, 'aucune reprise après départ avec Cfx résiduel, attente ' .. tostring(attente))
end

T.finish('Cœur du jeu et visites Cfx')
