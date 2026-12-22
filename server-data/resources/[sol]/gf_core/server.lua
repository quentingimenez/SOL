-- =============================================================================
--  gf_core - SERVEUR
--  Rôle : savoir dans quel mode est chaque joueur, le faire apparaître,
--  valider les morts/kills et bloquer les tirs interdits (coéquipiers, lobby).
--
--  Événements émis (pour les modes de jeu, côté serveur) :
--    gf:modeJoined (src, mode)          un joueur entre dans un mode
--    gf:modeLeft   (src, mode)          un joueur quitte un mode (ou se déconnecte)
--    gf:playerKilled (victim, killer, weaponHash, mode, depart)   killer peut être nil ; depart = départ voulu (ADR 0019)
-- =============================================================================

local Validation = _G.Validation
local RateLimit = _G.RateLimit
local ShotValidation = _G.ShotValidation
local GardeEtat = _G.GardeEtat
local GfModeRegistre = _G.GfModeRegistre
local GfApparition = _G.GfApparition

local Modes = {}        -- [src] = 'lobby' | mode enregistré
GfModeRegistre.suivre(Modes)
-- Vérités serveur pour les state bags : aucune décision ne lit Player(src).state.
-- Règle d'ordre absolue : affecter la table AVANT le state:set correspondant,
-- sinon le garde verrait un écart entre la valeur reçue et la valeur serveur.
local Proteges = {}     -- [src] = true|false
local Equipes = {}      -- [src] = identifiant d'équipe ('A'|'B') ou nil
-- État du garde pour le signalement des anomalies : [src][cle] = { dernier, ignores }.
-- Table passée à GardeEtat.signalable ; elle ne limite que le journal, jamais
-- le rétablissement de la valeur serveur (toujours immédiat).
local Anomalies = {}
local Spawning = {}     -- [src] = true tant qu'un spawn vient d'être envoyé (anti doublon)
local lastDeath = {}    -- [src] = GetGameTimer() de la dernière mort (anti doublon)
local DeathPending = {} -- [src] = annonce de mort qui attend la santé à 0 côté serveur
local Vies = {}         -- [src] = vie en cours (Validation.nouvelleVie)
local Multi = {}        -- [src] = { count, last } pour les multi-kills
local Vehicles = {}     -- [src] = netId du véhicule de mode (redzone)
local lastDamager = {}  -- [victime] = { src = tireur, at, weapon } (dégât serveur autorisé)
local ReglesTireurs = {} -- [src] = règles communes complétées par les armes attribuées
local etatTirs = {}     -- [src] = historique des tirs (cadence), géré par ShotValidation
local ADMIN_REQUIS = 'Réservé aux administrateurs. Ouvre la console (F8) et tape whoami pour voir ton identifiant.'

-- Règles statiques construites une seule fois au démarrage à partir de Config.
-- Elles sont partagées par tous les tirs : aucun ensemble n'est reconstruit
-- à chaque weaponDamageEvent.
local plafondsTirs, cadencesTirs, composantsTete = {}, {}, {}
for nom, plafond in pairs(Config.ShotValidation.damageCaps) do
    plafondsTirs[ShotValidation.joaat(nom)] = { corps = plafond.body, tete = plafond.head }
end
for nom, ms in pairs(Config.ShotValidation.fireIntervals) do
    cadencesTirs[ShotValidation.joaat(nom)] = ms
end
for _, composant in ipairs(Config.ShotValidation.headComponents) do
    composantsTete[composant] = true
end
-- Repli d'un fusil à pompe quand weaponDamage vaut 0 : Config.ShotValidation.degatsMeles
-- (Damage x plombs x partPlombs, arrondi), indexé par hash comme les autres tables.
local repliMelees = {}
for nom, arme in pairs(Config.ShotValidation.degatsMeles) do
    repliMelees[ShotValidation.joaat(nom)] = math.floor(arme.damage * arme.plombs * Config.ShotValidation.partPlombs + 0.5)
end
for _, id in ipairs({ 'dbcarrot', 'pmk14', 'boneper', 'dragunov' }) do
    local w = Config.Weapons[id]
    if w then repliMelees[ShotValidation.joaat(w.name)] = Config.ShotValidation.degatMax end
end
local REGLES_TIRS = {
    toujoursAutorisees = ShotValidation.ensembleArmes(Config.ShotValidation.alwaysAllowed),
    interdites = ShotValidation.ensembleArmes(Config.ShotValidation.forbidden),
    plafonds = plafondsTirs,
    cadences = cadencesTirs,
    composantsTete = composantsTete,
    toleranceMs = Config.ShotValidation.networkToleranceMs,
    toleranceMortMs = Config.ShotValidation.deadShooterGraceMs, distanceMax = Config.ShotValidation.maxDistance,
    exigerLoadout = Config.ShotValidation.requireLoadout, actions = Config.ShotValidation.actions,
}
local ARMES_CONNUES = Validation.armesConnues(Config, ShotValidation.joaat)

-- Les règles sont en lecture seule. Les préparer quand le serveur attribue
-- les armes évite de copier toute la configuration à chaque touche.
local function attribuerArmes(src, noms)
    ReglesTireurs[src] = ShotValidation.reglesTireur(REGLES_TIRS, ShotValidation.ensembleArmes(noms))
end

-- Rate-limits par joueur (voir rate_limit.lua et config_serveur.lua)
local rateVehicle = {}
local rateVehicleGone = {}
local rateReady = {}
local rateRefus = {}

-- Supprime le véhicule de mode d'un joueur (s'il en a un)
local function deleteVehicle(src, bucket)
    local netId = Vehicles[src]
    Vehicles[src] = nil
    if not netId then return end
    local veh = NetworkGetEntityFromNetworkId(netId)
    if veh == 0 or not DoesEntityExist(veh) or GetEntityType(veh) ~= 2 then return end
    if bucket ~= nil and GetEntityRoutingBucket(veh) ~= bucket then return end
    DeleteEntity(veh)
end

-- Journalise un refus sans spam : au plus un message par joueur et par minute.
local function journaliserRefus(src, evenement, raison)
    local reglage = Config.RefusLogRateLimit
    if not RateLimit.autoriser(rateRefus, src, reglage.max, reglage.window, GetGameTimer()) then
        return
    end
    print(('[gf_core] %s refusé pour %s (id %d) : %s'):format(
        evenement, GetPlayerName(src) or '?', src, raison
    ))
end

local function autoriserRate(etat, src, reglage)
    return RateLimit.autoriser(etat, src, reglage.max, reglage.window, GetGameTimer())
end

-- Dépendances natives injectées dans le module pur validation.lua.
local function verifierVehicule(src, netId)
    return Validation.verifierVehicule(netId, src, {
        entityFromNetId = NetworkGetEntityFromNetworkId,
        entityExists = DoesEntityExist,
        entityType = GetEntityType,
        entityOwner = NetworkGetEntityOwner,
        entityCoords = GetEntityCoords,
        playerCoords = function(joueur)
            local ped = GetPlayerPed(joueur)
            if not ped or ped == 0 then return nil end
            return GetEntityCoords(ped)
        end,
        maxDistance = Config.VehicleBindDistance,
    })
end

-- Le client signale le véhicule qu'il vient de recevoir. Il ne peut le faire
-- que pour une entité qui lui appartient (propriétaire réseau), du bon type,
-- proche de lui, et sans dépasser le rate-limit.
RegisterNetEvent('gf_core:vehicle', function(netId)
    local src = source
    if not autoriserRate(rateVehicle, src, Config.VehicleRateLimit) then
        journaliserRefus(src, 'gf_core:vehicle', 'trop de requêtes')
        return
    end

    local ok, raison, id = verifierVehicule(src, netId)
    if not ok then
        journaliserRefus(src, 'gf_core:vehicle', raison)
        return
    end

    if Vehicles[src] and Vehicles[src] ~= id then deleteVehicle(src) end
    Vehicles[src] = id
end)

RegisterNetEvent('gf_core:vehicleGone', function()
    local src = source
    if not autoriserRate(rateVehicleGone, src, Config.VehicleGoneRateLimit) then
        journaliserRefus(src, 'gf_core:vehicleGone', 'trop de requêtes')
        return
    end
    Vehicles[src] = nil
end)

-- ---------------------------------------------------------------- Utilitaires
local function getMode(src)
    return Modes[src]
end

local function playersInMode(mode)
    local list = {}
    for src, m in pairs(Modes) do
        if m == mode then list[#list + 1] = src end
    end
    return list
end

local function setProtected(src, on)
    on = on and true or false
    -- La table est la vérité : elle est posée avant le state:set (voir garde).
    Proteges[src] = on
    Player(src).state:set('gf_protected', on, true)
    TriggerClientEvent('gf_core:setProtected', src, on)
end

local function freeze(src, on)
    GfApparition.actualiser(src, { freeze = on and true or false })
    TriggerClientEvent('gf_core:freeze', src, on and true or false)
end

--- Fait apparaître un joueur.
--- opts = { x, y, z, heading, loadout = nom du mode enregistré|nil,
---          protected = bool, freeze = bool, spectator = bool,
---          vehicle = 'modele' (le joueur apparaît dans ce véhicule),
---          keepVehicle = bool (ne pas supprimer le véhicule précédent),
---          weapons = liste de BuildWeaponList (armes au choix), armour = 0..100 }
local function spawn(src, opts)
    -- Un spectateur n'a aucune arme. Pour les autres, équiper prépare aussi
    -- la liste à transmettre au client, même vide, pour retirer l'ancienne.
    attribuerArmes(src, opts.spectator and {} or GfModeRegistre.equiper(opts))
    ShotValidation.oublier(etatTirs, src)

    -- L'ancien véhicule disparaît à chaque réapparition, sauf si keepVehicle
    -- (ex. un joueur mort qui passe spectateur : sa voiture reste dans la manche)
    if not opts.keepVehicle then deleteVehicle(src) end
    -- Même booléen pour la table et pour le state bag, table affectée en premier.
    Proteges[src] = (opts.protected or opts.spectator) and true or false
    Player(src).state:set('gf_protected', Proteges[src], true)
    print(('[gf_core] spawn %s mode=%s'):format(src, tostring(Modes[src])))
    -- Fenêtre courte : un ready qui arrive juste après le spawn en cours ne
    -- doit pas renvoyer un second gf_core:spawn (le client n'a pas encore
    -- pu conserver le premier).
    Spawning[src] = true
    GfApparition.ordonner(src, opts)
    Vies[src] = Validation.nouvelleVie(Vies[src], GetGameTimer(), opts.spectator)
    lastDamager[src], DeathPending[src] = nil, nil -- dégât et annonce de la vie d'avant ne comptent plus
    SetTimeout(3000, function()
        Spawning[src] = nil
        GfApparition.observer(src)
    end)
    TriggerEvent('gf:spawned', src, opts.armour)
    TriggerClientEvent('gf_core:spawn', src, opts)
end

-- opts (facultatif) : { title, level, clovers, mult, reason } ; clovers affiche la carte
-- « +N trèfles » de gf_ui au lieu d'une notification texte.
local function notify(src, msg, opts)
    local data = { text = msg }
    if type(opts) == 'table' then
        data.title, data.level = opts.title, opts.level
        data.clovers, data.mult, data.reason = opts.clovers, opts.mult, opts.reason
    end
    TriggerClientEvent('gf_ui:notify', src, data)
end

local function spawnLobby(src)
    local l = Config.Lobby
    spawn(src, {
        x = l.x + math.random(-6, 6), y = l.y + math.random(-6, 6), z = l.z,
        heading = l.heading, protected = true,
    })
    TriggerClientEvent('gf_ui:hud', src, {
        title = 'Lobby',
        subtitle = 'Console F8 : attack → Attaque de zone • redzone → Redzone',
    })
end

local quitterCombat -- définie plus bas (départ voulu compté comme une mort, SEC-21)
--- Change le mode d'un joueur. Retourne true si le changement a eu lieu. raison = 'volontaire' : départ voulu.
local function setMode(src, mode, raison)
    local def = GfModeRegistre.def(mode, mode == 'staff' and GetInvokingResource() == 'gf_admin')
    if not def then return false end
    if def.resource and GetResourceState(def.resource) ~= 'started' then
        notify(src, ('Le mode %s est indisponible pour le moment.'):format(def.label))
        return false
    end

    local old = Modes[src]
    if old == mode then return false end
    local refus = GfModeRegistre.refusPlaces(mode, { src }) if refus then notify(src, refus) journaliserRefus(src, 'SetMode', refus) return false end

    if old and raison then quitterCombat(src, old, raison) end -- avant la sortie du mode
    if old then TriggerEvent('gf:modeLeft', src, old) end
    deleteVehicle(src)
    Multi[src] = nil
    -- Le spawn éventuel ci-dessous reprend la main sur les armes autorisées.
    ReglesTireurs[src] = nil
    ShotValidation.oublier(etatTirs, src)

    Modes[src] = mode
    local state = Player(src).state
    state:set('gf_mode', mode, true)  -- Modes[src] est déjà affecté juste au-dessus
    -- L'équipe n'existe plus quand on change de mode : table vidée avant l'état.
    Equipes[src] = nil
    state:set('gf_team', nil, true)
    SetPlayerRoutingBucket(src, def.bucket)

    TriggerClientEvent('gf_ui:hud', src, nil)
    TriggerClientEvent('gf_ui:scoreboard', src, nil)
    TriggerClientEvent('gf_ui:killfeed', src, nil) -- le kill feed est propre à chaque mode
    TriggerClientEvent('gf_core:modeChanged', src, mode)

    if mode == 'lobby' then
        spawnLobby(src)
    end

    TriggerEvent('gf:modeJoined', src, mode)
    return true
end

-- ---------------------------------------------------------------- Équipe
-- Change l'équipe tenue par le serveur. Les ressources de mode appellent
-- désormais cet export au lieu d'écrire directement dans le state bag.
local function setTeam(src, equipe)
    Equipes[src] = equipe
    Player(src).state:set('gf_team', equipe, true)
end

local function getTeam(src)
    return Equipes[src]
end

local function isProtected(src)
    return Proteges[src] == true
end

-- ---------------------------------------------------------------- Garde des state bags
-- AddStateBagChangeHandler ne peut pas REFUSER un changement : le handler est
-- appelé après coup. On compare donc la valeur reçue à la table serveur qui
-- fait foi et, en cas d'écart, on rétablit la valeur serveur au tick suivant.
-- Aucune décision du serveur ne lit le state bag : le rétablissement ne sert
-- qu'à remettre les clients à la vérité, jamais à déterminer une règle de jeu.
AddStateBagChangeHandler(nil, nil, function(bagName, key, value)
    -- Clé non surveillée : aucun travail à faire.
    if GardeEtat.CLES[key] == nil then return end

    -- Seuls les sacs des joueurs nous intéressent ( forme 'player:N' ).
    local src = GardeEtat.joueurDuSac(bagName)
    if not src then return end

    local valeurServeur
    if key == 'gf_protected' then
        valeurServeur = Proteges[src]
    elseif key == 'gf_team' then
        valeurServeur = Equipes[src]
    else -- gf_mode
        valeurServeur = Modes[src]
    end

    if GardeEtat.decider(key, value, valeurServeur) ~= 'retablir' then return end

    -- On rétablit au tick suivant et seulement si le joueur est encore là.
    -- IMPORTANT : ce rétablissement est systématique et immédiat, que le
    -- signalement ci-dessous soit autorisé ou non (le rate-limit ne s'applique
    -- qu'au journal, pour ne pas donner de fenêtre au client qui insiste).
    SetTimeout(0, function()
        if GetPlayerName(src) then
            Player(src).state:set(key, GardeEtat.normaliser(key, valeurServeur), true)
        end
    end)

    -- Journal de l'anomalie limité en débit (Config.StateGuard.reportIntervalMs) :
    -- ni nom de joueur ni licence (règle D5). `ignores` restitue les
    -- rétablissements non signalés depuis le dernier signalement de ce couple.
    local signaler, ignores = GardeEtat.signalable(
        Anomalies, src, key, GetGameTimer(), Config.StateGuard.reportIntervalMs)
    if not signaler then return end

    TriggerEvent('gf:anomalie', {
        src = src, type = 'state-bag', cle = key, recu = value, serveur = valeurServeur,
        ignores = ignores,
    })
    print(('[gf_core] anomalie state-bag src=%s cle=%s recu=%s'):format(
        tostring(src), tostring(key), tostring(value)))
end)

-- ---------------------------------------------------------------- Exports
exports('SetMode', setMode)
exports('GetMode', getMode)
exports('GetPlayersInMode', playersInMode)
exports('Spawn', spawn)
exports('SetProtected', setProtected)
exports('SetTeam', setTeam)
exports('GetTeam', getTeam)
exports('IsProtected', isProtected)
exports('Freeze', freeze)
exports('Notify', notify)
exports('DeleteVehicle', deleteVehicle)

-- ---------------------------------------------------------------- Armes au choix
-- Le casier complète les armes de départ et précise le chargeur équipé.
local function inventory()
    return GetResourceState('gf_inventory') == 'started' and exports.gf_inventory or nil
end
local function ownedWeapons(src, indexOnly, filtre)
    local list, seen = not indexOnly and {}, {}
    local function add(id)
        local w = Config.Weapons[id]
        if w and not seen[id] then
            seen[id] = true
            if list then list[#list + 1] = { id = id, label = w.label, category = w.category, name = w.name } end
        end
    end
    for _, id in ipairs(Config.StarterWeapons) do add(id) end
    local inv = inventory()
    if inv then
        local ok, ids, clips = pcall(function() return inv:GetObtained(src, filtre) end)
        if ok and type(ids) == 'table' then
            for _, id in ipairs(ids) do add(id) end
            if list and type(clips) == 'table' then
                for _, w in ipairs(list) do w.clipComponent = clips[w.id] end
            end
        end
    end
    return list or seen
end

local function equippedWeapons(src)
    local inv = inventory()
    if not inv then return {} end
    local ok, ids = pcall(function() return inv:GetEquipped(src) end)
    return ok and type(ids) == 'table' and ids or {}
end

local function owns(src, id)
    if not Config.Weapons[id] then return false end
    for _, starter in ipairs(Config.StarterWeapons) do if id == starter then return true end end
    return ownedWeapons(src, true, { [id] = true })[id] == true
end

-- Compléter le choix du joueur avec les armes de départ.
local function resolveSelection(src, ids)
    local result, seen = {}, {}
    if type(ids) ~= 'table' or #ids == 0 then ids = equippedWeapons(src) end
    local listes = { ids, Config.DefaultSelection }
    local owned = ownedWeapons(src, true, Validation.filtreSelection(listes, Config))
    for _, choix in ipairs(listes) do
        for _, id in ipairs(choix) do
            if #result >= Config.SelectionCount then return result end
            if type(id) == 'string' and not seen[id] and owned[id] then
                seen[id] = true
                result[#result + 1] = id
            end
        end
    end
    return result
end

-- Liste d'armes prête à donner (accessoires et couleur compris)
local function buildWeaponList(ids, src)
    local list = {}
    local inv = src and inventory()
    for _, id in ipairs(ids or {}) do
        local w = Config.Weapons[id]
        if w then
            local remove, selected = {}, {}
            if inv then
                local ok, a, b = pcall(function() return inv:GetWeaponAccessories(src, id, w.name) end)
                if ok and type(a) == 'table' and type(b) == 'table' then remove, selected = a, b end
            end
            local components = {}
            for _, component in ipairs(w.components or {}) do components[#components + 1] = component end
            for _, component in ipairs(selected) do components[#components + 1] = component end
            list[#list + 1] = { name = w.name, ammo = w.ammo or 250, components = components, removeComponents = remove, tint = w.tint }
        end
    end
    return list
end

local function equipWeapons(src, ids, armour)
    local liste = buildWeaponList(ids, src)
    local noms = {}
    for _, entree in ipairs(liste) do noms[#noms + 1] = entree.name end
    attribuerArmes(src, noms)
    GfApparition.actualiser(src, { weapons = liste, armour = armour })
    return liste
end

local function giveWeapons(src, ids, armour)
    armour = armour or Config.SelectionArmour
    TriggerClientEvent('gf_core:giveWeapons', src, equipWeapons(src, ids, armour), armour)
    TriggerEvent('gf:armourGranted', src)
end

-- Change les armes d'un joueur déjà apparu (liste d'ids envoyée par le mode).
local function updateWeapons(src, ids)
    TriggerClientEvent('gf_core:updateWeapons', src, equipWeapons(src, resolveSelection(src, ids)))
end

exports('GetOwnedWeapons', function(src) return ownedWeapons(src) end)
exports('GetEquippedWeapons', equippedWeapons)
exports('OwnsWeapon', owns)
-- Seul l'ordre est commun. Le casier enrichit chaque liste avec les droits du joueur.
local ordreArmes = {}
for id in pairs(Config.Weapons) do ordreArmes[#ordreArmes + 1] = id end
table.sort(ordreArmes, function(i, j)
    local a, b = Config.Weapons[i], Config.Weapons[j]
    if a.category ~= b.category then return a.category < b.category end
    return a.label < b.label
end)
exports('GetWeaponCatalog', function()
    local list, profils = {}, Config.Profils or {}
    for _, id in ipairs(ordreArmes) do
        local w, profil = Config.Weapons[id], profils[id] or {}
        list[#list + 1] = { id = id, name = w.name, label = w.label, category = w.category,
            rarete = profil.rarete, famille = profil.famille }
    end
    return list
end)
exports('GetStarterWeapons', function() return Config.StarterWeapons end)
exports('ResolveSelection', resolveSelection)
exports('BuildWeaponList', buildWeaponList)
exports('GiveWeapons', giveWeapons)
exports('UpdateWeapons', updateWeapons)
exports('GetSelectionSettings', function()
    return { count = Config.SelectionCount, armour = Config.SelectionArmour }
end)

-- ---------------------------------------------------------------- Démarrage
CreateThread(function()
    GfModeRegistre.desactiverPopulation()
end)

-- Le client prévient quand il est prêt (fin du chargement)
RegisterNetEvent('gf_core:ready', function()
    local src = source
    if not autoriserRate(rateReady, src, Config.ReadyRateLimit) then
        journaliserRefus(src, 'gf_core:ready', 'trop de requêtes')
        return
    end

    local current = Modes[src]

    -- Le client peut avoir raté le premier gf_core:spawn (chargement NUI,
    -- reconnexion, redémarrage). On renvoie le lobby seulement si aucun
    -- spawn n'est déjà en cours : sinon on ajoute un doublon qui écrase le
    -- vrai spawn (souvent le fond du menu reste affiché).
    if current == 'lobby' then
        if Spawning[src] then
            print(('[gf_core] ready %s : spawn lobby manqué, renvoi dans 3.2 s'):format(src))
            SetTimeout(3200, function()
                if Modes[src] == 'lobby' and not Spawning[src] then spawnLobby(src) end
            end)
            return
        end
        print(('[gf_core] ready %s : nouveau spawn lobby'):format(src))
        spawnLobby(src)
        return
    elseif current then
        -- Apparition ratée en plein mode : rejouée une fois, avec la protection
        -- actuelle, si le serveur n'a jamais vu ce personnage (apparition.lua).
        if Spawning[src] then return end
        local ordre, raison = GfApparition.rejeu(src, Proteges[src])
        if raison then journaliserRefus(src, 'gf_core:ready', raison) end
        if ordre then spawn(src, ordre) end
        return
    end

    local ids = {}
    for _, id in ipairs(GetPlayerIdentifiers(src)) do
        if not id:find('^ip:') then ids[#ids + 1] = id end
    end
    print(('[gf_core] %s connecté. Identifiants : %s'):format(GetPlayerName(src), table.concat(ids, ', ')))

    setMode(src, 'lobby')
end)

AddEventHandler('playerDropped', function()
    local src = source
    local old = Modes[src]
    Modes[src] = nil
    Proteges[src] = nil
    Equipes[src] = nil
    GardeEtat.oublier(Anomalies, src)
    Spawning[src] = nil
    GfApparition.oublier(src)
    lastDeath[src] = nil
    Vies[src] = nil
    DeathPending[src] = nil
    lastDamager[src] = nil
    for victime, entree in pairs(lastDamager) do
        if entree.src == src then lastDamager[victime] = nil end
    end
    Multi[src] = nil
    deleteVehicle(src)
    ReglesTireurs[src] = nil
    ShotValidation.oublier(etatTirs, src)
    RateLimit.oublier(rateVehicle, src)
    RateLimit.oublier(rateVehicleGone, src)
    RateLimit.oublier(rateReady, src)
    RateLimit.oublier(rateRefus, src)
    if old then TriggerEvent('gf:modeLeft', src, old) end
end)

-- ---------------------------------------------------------------- Morts / kills
-- IsEntityDead est une native client (scripts/native.py) : côté serveur, seule la vie compte.
local LECTURE_VIE = { ped = GetPlayerPed, health = GetEntityHealth }
local function mortConfirmee(victime) return Validation.mortConfirmee(victime, LECTURE_VIE) end

-- Tueur et arme que le serveur peut créditer maintenant. Le tueur ne vient
-- jamais du client : seulement du dernier dégât autorisé vu par
-- weaponDamageEvent, récent et dans le même mode.
local function tireurCreditable(victim, now, mode)
    local entree = lastDamager[victim]
    return Validation.tueurCreditable(entree, now, Config.KillCreditWindow * 1000,
        entree ~= nil and Modes[entree.src] == mode, victim)
end

local CONTROLE_TUEUR = { nom = GetPlayerName, ped = GetPlayerPed, coords = GetEntityCoords, portee = Config.MaxKillDistance }
-- Mort retenue, annoncée, constatée par le serveur ou départ voulu : une fois par vie.
-- C'est ici, et seulement ici, que la preuve de dégât est consommée.
local function traiterMort(victim, mode, tueur, armeDegat, armeClient, constatee, depart)
    local now = GetGameTimer()
    lastDeath[victim], lastDamager[victim], DeathPending[victim] = now, nil, nil
    ShotValidation.marquerMort(etatTirs, victim, now) -- ses tirs seront refusés jusqu'à l'apparition
    Vies[victim] = Validation.cloreVie(Vies[victim], now, constatee and Config.DeathWatch.lateAnnounceMs)
    local weapon = Validation.armeDuKill(armeDegat, armeClient, ARMES_CONNUES)
    local killer, tropLoin = Validation.tueurValide(tueur, victim, mode, Modes, CONTROLE_TUEUR)
    if tropLoin then print(('[gf_core] Kill refusé (distance) : %s -> %s'):format(GetPlayerName(tueur), GetPlayerName(victim))) end

    if mode == 'lobby' then
        SetTimeout(2000, function()
            if Modes[victim] == 'lobby' then spawnLobby(victim) end
        end)
        return
    end

    TriggerEvent('gf:playerKilled', victim, killer, weapon, mode, depart)
    if depart then notify(victim, 'Tu as quitté un combat : compté comme une mort.') end

    -- Multi-kills (DOUBLÉ, TRIPLÉ, ...) : kills enchaînés sans mourir
    Multi[victim] = nil
    local victimName = GetPlayerName(victim)
    if killer then
        local serie = Validation.compterSerie(Multi, killer, now, Config.MultiKillWindow * 1000)
        TriggerClientEvent('gf_ui:kill', killer, { victim = victimName, count = serie })
    end

    -- Kill feed pour tous les joueurs du même mode : équipes lues dans la
    -- table serveur, pas dans un state bag que le client peut réécrire.
    local entry = {
        victim = victimName, victimTeam = Equipes[victim],
        killer = killer and GetPlayerName(killer) or nil,
        killerTeam = killer and Equipes[killer] or nil,
        weapon = weapon,
    }
    local instance = mode == 'attack' or mode == 'domination'
    local bucket = instance and GetPlayerRoutingBucket(victim)
    for p, m in pairs(Modes) do
        if m == mode and (not instance or p == victim or GetPlayerRoutingBucket(p) == bucket) then
            TriggerClientEvent('gf_ui:killfeed', p, entry)
        end
    end
end

-- Mort annoncée par le client. Avec ValidateDeathHealth, seule une vie à 0 vue par
-- le serveur la confirme : l'annonce attend alors, sans rien effacer (Validation.suiteAnnonce).
local function handleDeath(victim, armeClient, attente)
    local now, mode = GetGameTimer(), Modes[victim]
    if not attente then
        if Validation.annonceEnDouble(Vies[victim], now) then return end
        if lastDeath[victim] and now - lastDeath[victim] < 1500 then return end
        if DeathPending[victim] then return end
        attente = { debut = now, essai = 0, mode = mode }
    end
    DeathPending[victim] = nil
    if not mode or mode ~= attente.mode then return end

    -- Le premier tireur vu est gardé pendant toute l'attente.
    if not attente.tueur then attente.tueur, attente.arme = tireurCreditable(victim, now, mode) end
    if Config.ValidateDeathHealth then
        local morte, raison = mortConfirmee(victim)
        attente.essai = attente.essai + 1
        local suite = Validation.suiteAnnonce(attente, morte, raison, now, Config.DeathConfirm)
        if suite == 'attendre' then
            DeathPending[victim] = attente
            SetTimeout(Config.DeathConfirm.delayMs, function()
                if DeathPending[victim] == attente then handleDeath(victim, armeClient, attente) end
            end)
            return
        end
        if suite ~= 'mort' then journaliserRefus(victim, 'annonce de mort', suite .. ' (' .. raison .. ')') return end
    end
    traiterMort(victim, mode, attente.tueur, attente.arme, armeClient, false)
end

-- Départ voulu en combat : compté comme une mort, au crédit du dernier tireur (ADR 0019).
-- Vie à 0 sans mort traitée : compte aussi, sinon partir effacerait cette mort.
function quitterCombat(src, mode, raison)
    local vie, attente = Vies[src], DeathPending[src]
    local joueur = { actif = Config.CombatLeaveIsDeath, mode = mode, protege = Proteges[src], mort = vie and vie.mort }
    if not DepartCombat.examiner(raison, joueur) then return end
    local killer, arme = tireurCreditable(src, GetGameTimer(), mode)
    if attente and attente.mode == mode and attente.tueur then killer, arme = attente.tueur, attente.arme end
    if not Validation.tueurValide(killer, src, mode, Modes, CONTROLE_TUEUR) then return end -- sans tueur, rien ne compte
    traiterMort(src, mode, killer, arme, nil, not attente and (mortConfirmee(src)), true)
end

-- Morts que le client n'annonce pas : le serveur lit la vie des joueurs en partie.
CreateThread(function()
    while Config.DeathWatch.enabled do
        Wait(Config.DeathWatch.intervalMs)
        local erreurs = Validation.surveillerMorts(Modes, Vies, DeathPending, mortConfirmee, GetGameTimer(),
            Config.DeathWatch, function(src, mode, now)
                local killer, arme = tireurCreditable(src, now, mode)
                traiterMort(src, mode, killer, arme, nil, true)
            end)
        for _, erreur in ipairs(erreurs) do print('[gf_core] mort constatée : ' .. erreur) end
    end
end)

-- Ces événements sont envoyés par la ressource "baseevents" (côté client).
-- Le tueur fourni par le client est ignoré : il vient de weaponDamageEvent.
RegisterNetEvent('baseevents:onPlayerKilled')
AddEventHandler('baseevents:onPlayerKilled', function(_, data)
    local arme = type(data) == 'table' and data.weaponhash or nil
    handleDeath(source, arme)
end)

RegisterNetEvent('baseevents:onPlayerDied')
AddEventHandler('baseevents:onPlayerDied', function()
    handleDeath(source, nil)
end)

-- ---------------------------------------------------------------- Anti friendly-fire
-- Exécuté par le serveur pour CHAQUE tir qui touche. Refus du tir entier (tireur,
-- arme, cadence) : tout est annulé. Victime interdite seule : tout est annulé et le
-- dégât est rendu aux autres victimes permises (voir weaponDamageEvent).
-- Journal local des touches : purement observatoire, aucun effet sur le jeu.
-- Émet gf:hit avec le détail de la touche et le motif d'acceptation/refus.
local function journaliserHit(sender, victim, data, accepted, reason)
    TriggerEvent('gf:hit', {
        sender = sender, victim = victim, weapon = data.weaponType,
        damage = tonumber(data.weaponDamage) or 0,
        willKill = data.willKill and true or false,
        component = data.hitComponent,
        accepted = accepted, reason = reason,
    })
end

-- Motif propre à UNE victime (mode, protégé, équipe, règle du mode, distance), ou nil si
-- elle est permise. Second retour : motif en mode journal, signalé sans refuser.
local function raisonVictime(sender, victim, sMode, arme)
    if sMode ~= Modes[victim] or ((sMode == 'attack' or sMode == 'domination') and GetPlayerRoutingBucket(sender) ~= GetPlayerRoutingBucket(victim)) then return 'mode' end
    if Proteges[victim] then return 'protege' end
    if Equipes[sender] and Equipes[sender] == Equipes[victim] and sender ~= victim then return 'equipe' end
    -- Règle propre au mode (ex. limites de zone) : allowDamage(sender, victim) -> false pour bloquer.
    local autorise, erreurRegle = GfModeRegistre.allowDamage(sMode, sender, victim)
    if autorise == false then return erreurRegle and 'regle-mode-erreur' or 'regle-mode' end -- Config.ModeRuleErrorAction
    if sender == victim or not Config.ShotValidation.enabled then return nil end
    return ShotValidation.verifierDistance(Validation.distanceJoueurs(sender, victim, GetPlayerPed, GetEntityCoords), REGLES_TIRS, arme)
end

-- Contrôles du tir entier, faits une seule fois : explosion ou véhicule (jamais entre
-- joueurs), puis validation (tireur vivant, loadout, plafond, cadence). Un tir accepté
-- compte pour la cadence. Second retour : motif en mode journal.
local function raisonDuTir(sender, data)
    local typeArme = ShotValidation.normaliserHash(data.weaponType)
    if typeArme and REGLES_TIRS.interdites[typeArme] then return 'arme-interdite' end
    if not Config.ShotValidation.enabled then return nil end
    local maintenant = GetGameTimer()
    local touche = { arme = data.weaponType, degat = data.weaponDamage, composant = data.hitComponent,
        instant = data.damageTime or maintenant, maintenant = maintenant }
    local regles = ReglesTireurs[sender] or REGLES_TIRS
    local ok, raison = ShotValidation.verifierTouche(etatTirs, sender, touche, regles)
    if not ok then return raison end
    return nil, raison ~= 'ok' and raison or nil
end

-- Dégât autorisé : seule preuve gardée par le serveur pour créditer un kill. `degat` :
-- montant rendu par le serveur (tir mêlé), affiché au tireur ; sinon weaponDamage.
local function crediterDegat(sender, victim, data, motif, degat)
    journaliserHit(sender, victim, data, true, motif) -- 'ok', ou 'journal-…' (signalé sans refus)
    lastDamager[victim] = { src = sender, at = GetGameTimer(), weapon = data.weaponType }
    TriggerClientEvent('gf_ui:hit', sender, { -- marqueur de dégâts pour le tireur
        damage = math.floor(tonumber(degat or data.weaponDamage) or 0),
        fatal = data.willKill and true or false,
    })
end

AddEventHandler('weaponDamageEvent', function(sender, data)
    -- Le tireur arrive en CHAÎNE, nos tables sont indexées par nombre (docs/pieges-fivem.md § 2).
    sender = tonumber(sender)
    if not sender then return end
    local victimes, raison, entites, inconnue = Victimes.collecter(data, Config.ShotValidation.maxVictims, sender)
    if raison then
        journaliserHit(sender, victimes[1], data, false, raison) -- refus : cibles illisibles ou trop nombreuses
        CancelEvent() return journaliserRefus(sender, 'weaponDamageEvent', raison)
    end
    -- Cible que le serveur ne reconnaît pas : aucune règle ne peut la juger ; un mode qui
    -- en déclare une (redzone) refuse le dégât au lieu de le laisser passer.
    local sMode = Modes[sender]
    local regleMode = (GfModeRegistre.def(sMode) or {}).allowDamageExport
    if regleMode and #victimes == 0 then
        if entites > 0 then journaliserHit(sender, nil, data, false, 'victime-inconnue') end
        CancelEvent() return
    end
    -- Tireur au lobby, sans mode ou protégé : refus du tir entier. Sinon, motif propre à
    -- chaque victime. Les contrôles du tir tournent une seule fois, et seulement si une
    -- victime permise n'est pas le tireur : un tir sans victime permise ne compte pas.
    local raisonTir = (not sMode or sMode == 'lobby') and 'mode' or (Proteges[sender] and 'protege') or nil
    local raisons, signaux, permise, signalTir = {}, {}, false, nil
    if not raisonTir then
        for _, victim in ipairs(victimes) do
            raisons[victim], signaux[victim] = raisonVictime(sender, victim, sMode, data.weaponType)
            permise = permise or (not raisons[victim] and victim ~= sender)
        end
        if permise then raisonTir, signalTir = raisonDuTir(sender, data) end
    end
    local decision, permises, refusees, motif =
        Victimes.trier(victimes, sender, raisons, raisonTir, regleMode and inconnue and 'victime-inconnue' or nil)

    if decision == 'annuler' then
        if raisonTir then
            -- Refus du tir : journalisé sur la première victime permise (hors tireur).
            journaliserHit(sender, permises[1] or victimes[1], data, false, motif)
        else
            for _, r in ipairs(refusees) do journaliserHit(sender, r.victime, data, false, r.raison) end
        end
        CancelEvent()
        if Victimes.refusJournalise(motif) then journaliserRefus(sender, 'weaponDamageEvent', motif) end
        return
    end

    -- Tir mêlé : tout est annulé (CancelEvent vaut pour toutes les cibles), puis le dégât
    -- est rendu par le serveur aux seules victimes permises. Tir sans mélange : inchangé.
    local degat = nil
    if decision == 'mixte' then
        CancelEvent()
        for _, r in ipairs(refusees) do journaliserHit(sender, r.victime, data, false, r.raison) end
        local arme = ShotValidation.normaliserHash(data.weaponType)
        local plafond = arme and plafondsTirs[arme] and plafondsTirs[arme].corps or nil
        local repli = arme and repliMelees[arme] or Config.ShotValidation.degatRepli
        degat = Victimes.montant(data.weaponDamage, repli, plafond, Config.ShotValidation.degatMax)
    end
    for _, victim in ipairs(permises) do
        if degat then TriggerClientEvent('gf_core:degat', victim, degat) end
        crediterDegat(sender, victim, data, signalTir or signaux[victim] or 'ok', degat)
    end
end)

-- ---------------------------------------------------------------- Explosions
-- Aucune explosion n'a sa place dans le jeu (pas d'arme explosive, véhicules
-- indestructibles) : toute explosion envoyée par un client est annulée, donc
-- jamais diffusée aux autres joueurs. `sender` arrive en chaîne (voir plus haut).
AddEventHandler('explosionEvent', function(sender, ev)
    CancelEvent()
    local src = tonumber(sender)
    if src then
        journaliserRefus(src, 'explosionEvent', ('type %s'):format(tostring(type(ev) == 'table' and ev.explosionType or '?')))
    end
end)

-- ---------------------------------------------------------------- Commandes
RegisterCommand('lobby', function(src)
    if src > 0 then setMode(src, 'lobby', DepartCombat.VOLONTAIRE) end
end, false)

-- /attack : la recherche de partie se lance depuis le lobby (file serveur de
-- gf_lobby) ; la commande y ramène le joueur.
RegisterCommand('attack', function(src)
    if src <= 0 then return end
    local def = GfModeRegistre.def('attack')
    if not def or (def.resource and GetResourceState(def.resource) ~= 'started') then
        return notify(src, 'Le mode Attaque de zone est indisponible pour le moment.')
    end
    if getMode(src) ~= 'lobby' then setMode(src, 'lobby', DepartCombat.VOLONTAIRE) end
    notify(src, 'Choisis Attaque de zone dans le lobby puis JOUER pour lancer la recherche.')
end, false)

RegisterCommand('redzone', function(src)
    if src > 0 then setMode(src, 'redzone', DepartCombat.VOLONTAIRE) end
end, false)

-- /whoami : aide un joueur à trouver l'identifiant à mettre dans ADMIN_IDENTIFIERS.
-- Aucune adresse IP n'est jamais affichée (filtre explicite des préfixes).
RegisterCommand('whoami', function(src)
    if src == 0 then
        print("[gf_core] La commande /whoami s'utilise en jeu.")
        return
    end

    local prefixes = { 'license:', 'license2:', 'fivem:', 'discord:', 'steam:', 'xbl:', 'live:' }
    local ids = {}
    for _, identifiant in ipairs(GetPlayerIdentifiers(src) or {}) do
        for _, prefix in ipairs(prefixes) do
            if identifiant:sub(1, #prefix) == prefix then
                ids[#ids + 1] = identifiant
                break
            end
        end
    end

    local role = GfRoles.roleDe(src)
    notify(src, 'Rôle : ' .. Droits.libelle(role))
    if #ids > 0 then
        notify(src, 'Identifiants : ' .. table.concat(ids, ', '))
    else
        notify(src, 'Identifiants : aucun')
    end
    if role == 'joueur' then
        notify(src, 'Un fondateur peut te donner un rôle depuis la fiche joueur du panneau F10.')
    end
end, false)

-- Admin : /setmode [id] [lobby|attack|redzone]
RegisterCommand('setmode', function(src, args)
    if not GfRoles.peut(src, 'setmode', tonumber(args[1])) then
        notify(src, ADMIN_REQUIS)
        return
    end
    local target, mode = tonumber(args[1]), args[2]
    if not target or not GetPlayerName(target) or not GfModeRegistre.def(mode or '') then
        if src > 0 then notify(src, 'Utilisation : /setmode [id] [lobby|attack|redzone]') else print('setmode [id] [lobby|attack|redzone]') end
        return
    end
    local refus = GfModeRegistre.refusEntree(mode, target)
    if refus then if src > 0 then notify(src, refus) else print(refus) end return end
    local change = setMode(target, mode)
    if change then
        if GetResourceState('gf_admin') == 'started' then
            pcall(function() exports.gf_admin:LogAction(src, 'setmode', target, 'mode=' .. mode) end)
        end
    end
end, false)

-- Un client signale qu'un modèle de véhicule l'a fait planter au chargement
-- (marqueur KVP resté posé) : il ne l'utilisera plus. Alerte console pour
-- l'équipe : le modèle est sans doute corrompu et doit être retiré.
local crashReported = {}
RegisterNetEvent('gf_core:vehicleCrashed', function(model)
    local src = source
    if crashReported[src] or type(model) ~= 'string' or #model > 64 or not model:match('^[%w_]+$') then return end
    crashReported[src] = true
    print(('^1[gf_core] %s : le véhicule %s a fait planter son jeu (modèle corrompu ?)^0')
        :format(GetPlayerName(src) or src, model))
end)
AddEventHandler('playerDropped', function() crashReported[source] = nil end)
