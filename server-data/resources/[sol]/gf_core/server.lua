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
local GfArmes = _G.GfArmes
local Joueurs = _G.GfJoueurs

local Modes = {}        -- [uid] = 'lobby' | mode enregistré
GfModeRegistre.suivre(Modes)
-- Vérités serveur pour les state bags : aucune décision ne lit Player(src).state.
-- Règle d'ordre absolue : affecter la table AVANT le state:set correspondant,
-- sinon le garde verrait un écart entre la valeur reçue et la valeur serveur.
local Proteges = {}     -- [uid] = true|false
local Equipes = {}      -- [uid] = identifiant d'équipe ('A'|'B') ou nil
-- État du garde pour le signalement des anomalies : [uid][cle] = { dernier, ignores }.
-- Table passée à GardeEtat.signalable ; elle ne limite que le journal, jamais
-- le rétablissement de la valeur serveur (toujours immédiat).
local Anomalies = {}
local Spawning = {}     -- [uid] = vie dont l'apparition est encore en cours
local lastDeath = {}    -- [uid] = GetGameTimer() de la dernière mort (anti doublon)
local DeathPending = {} -- [uid] = annonce de mort qui attend la santé à 0 côté serveur
local Vies = {}         -- [uid] = vie en cours (Validation.nouvelleVie)
local Multi = {}        -- [uid] = { count, last } pour les multi-kills
local Vehicles = {}     -- [uid] = netId du véhicule de mode (redzone)
local lastDamager = {}  -- [victime] = { uid = tireur, at, weapon } (dégât serveur autorisé)
local ReglesTireurs = {} -- [uid] = règles communes complétées par les armes attribuées
local etatTirs = {}     -- [uid] = historique des tirs (cadence), géré par ShotValidation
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
local function attribuerArmes(uid, noms)
    ReglesTireurs[uid] = ShotValidation.reglesTireur(REGLES_TIRS, ShotValidation.ensembleArmes(noms))
end
GfArmes.attribuer = attribuerArmes

-- Rate-limits par joueur (voir rate_limit.lua et config_serveur.lua)
local rateVehicle = {}
local rateVehicleGone = {}
local rateReady = {}
local rateRefus = {}
local crashReported = {}

-- Supprime le véhicule de mode d'un joueur (s'il en a un)
local function supprimerVehicule(uid, bucket)
    local netId = Vehicles[uid]
    Vehicles[uid] = nil
    if not netId then return end
    local veh = NetworkGetEntityFromNetworkId(netId)
    if veh == 0 or not DoesEntityExist(veh) or GetEntityType(veh) ~= 2 then return end
    if bucket ~= nil and GetEntityRoutingBucket(veh) ~= bucket then return end
    DeleteEntity(veh)
end

local function deleteVehicle(src, bucket)
    local uid = Joueurs.uid(src)
    if uid then supprimerVehicule(uid, bucket) end
end

-- Journalise un refus sans spam : au plus un message par joueur et par minute.
local function journaliserRefus(src, evenement, raison)
    local uid = Joueurs.uid(src)
    if not uid then return end
    local reglage = Config.RefusLogRateLimit
    if not RateLimit.autoriser(rateRefus, uid, reglage.max, reglage.window, GetGameTimer()) then
        return
    end
    print(('[gf_core] %s refusé pour %s (UID %s) : %s'):format(
        evenement, GetPlayerName(src) or '?', uid, raison
    ))
end

local function autoriserRate(etat, uid, reglage)
    return RateLimit.autoriser(etat, uid, reglage.max, reglage.window, GetGameTimer())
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
    local src = tonumber(source)
    local uid = Joueurs.uid(src)
    if not uid then return end
    if not autoriserRate(rateVehicle, uid, Config.VehicleRateLimit) then
        journaliserRefus(src, 'gf_core:vehicle', 'trop de requêtes')
        return
    end

    local ok, raison, id = verifierVehicule(src, netId)
    if not ok then
        journaliserRefus(src, 'gf_core:vehicle', raison)
        return
    end

    if Vehicles[uid] and Vehicles[uid] ~= id then supprimerVehicule(uid) end
    Vehicles[uid] = id
end)

RegisterNetEvent('gf_core:vehicleGone', function()
    local src = tonumber(source)
    local uid = Joueurs.uid(src)
    if not uid then return end
    if not autoriserRate(rateVehicleGone, uid, Config.VehicleGoneRateLimit) then
        journaliserRefus(src, 'gf_core:vehicleGone', 'trop de requêtes')
        return
    end
    Vehicles[uid] = nil
end)

-- ---------------------------------------------------------------- Utilitaires
local function getMode(src)
    return Modes[Joueurs.uid(src)]
end

local function playersInMode(mode)
    local list = {}
    for uid, m in pairs(Modes) do
        if m == mode then
            local src = Joueurs.route(uid)
            if src then list[#list + 1] = src end
        end
    end
    return list
end

local function setProtected(src, on)
    local uid = Joueurs.uid(src)
    if not uid then return end
    on = on and true or false
    -- La table est la vérité : elle est posée avant le state:set (voir garde).
    Proteges[uid] = on
    Player(src).state:set('gf_protected', on, true)
    TriggerClientEvent('gf_core:setProtected', src, on)
end

local function freeze(src, on)
    local uid = Joueurs.uid(src)
    if not uid then return end
    GfApparition.actualiser(uid, { freeze = on and true or false })
    TriggerClientEvent('gf_core:freeze', src, on and true or false)
end

--- Fait apparaître un joueur.
--- opts = { x, y, z, heading, loadout = nom du mode enregistré|nil,
---          protected = bool, freeze = bool, spectator = bool,
---          vehicle = 'modele' (le joueur apparaît dans ce véhicule),
---          keepVehicle = bool (ne pas supprimer le véhicule précédent),
---          weapons = liste de BuildWeaponList (armes au choix), armour = 0..100 }
local function spawn(src, opts)
    local uid = Joueurs.uid(src)
    if not uid then return end
    GfArmes.annuler(uid)
    -- Un spectateur n'a aucune arme. Pour les autres, équiper prépare aussi
    -- la liste à transmettre au client, même vide, pour retirer l'ancienne.
    attribuerArmes(uid, opts.spectator and {} or GfModeRegistre.equiper(opts))
    ShotValidation.oublier(etatTirs, uid)

    -- L'ancien véhicule disparaît à chaque réapparition, sauf si keepVehicle
    -- (ex. un joueur mort qui passe spectateur : sa voiture reste dans la manche)
    if not opts.keepVehicle then supprimerVehicule(uid) end
    -- Même booléen pour la table et pour le state bag, table affectée en premier.
    Proteges[uid] = (opts.protected or opts.spectator) and true or false
    Player(src).state:set('gf_protected', Proteges[uid], true)
    print(('[gf_core] spawn mode=%s'):format(tostring(Modes[uid])))
    -- Fenêtre courte : un ready qui arrive juste après le spawn en cours ne
    -- doit pas renvoyer un second gf_core:spawn (le client n'a pas encore
    -- pu conserver le premier).
    GfApparition.ordonner(uid, opts)
    Vies[uid] = Validation.nouvelleVie(Vies[uid], GetGameTimer(), opts.spectator)
    lastDamager[uid], DeathPending[uid] = nil, nil -- dégât et annonce de la vie d'avant ne comptent plus
    GfApparition.suivre(uid, Spawning, Vies[uid])
    TriggerEvent('gf:spawned', src, opts.armour)
    if Joueurs.route(uid) == src then TriggerClientEvent('gf_core:spawn', src, opts) end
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

local function oublierDegats(uid)
    lastDamager[uid], DeathPending[uid] = nil, nil
    for victime, entree in pairs(lastDamager) do
        if entree.uid == uid then lastDamager[victime] = nil end
    end
    for _, attente in pairs(DeathPending) do
        if attente.tueur == uid then attente.tueur, attente.arme = nil, nil end
    end
end

local quitterCombat -- définie plus bas (départ voulu compté comme une mort, SEC-21)
--- Change le mode d'un joueur. Retourne true si le changement a eu lieu. raison = 'volontaire' : départ voulu.
local function setMode(src, mode, raison)
    local uid = Joueurs.uid(src)
    if not uid then return false end
    local def = GfModeRegistre.def(mode, mode == 'staff' and GetInvokingResource() == 'gf_admin')
    if not def then return false end
    if def.resource and GetResourceState(def.resource) ~= 'started' then
        notify(src, ('Le mode %s est indisponible pour le moment.'):format(def.label))
        return false
    end

    local old = Modes[uid]
    if old == mode then return false end
    local refus = GfModeRegistre.refusPlaces(mode, { src }) if refus then notify(src, refus) journaliserRefus(src, 'SetMode', refus) return false end

    if old and raison then quitterCombat(uid, old, raison) end -- avant la sortie du mode
    if old then
        oublierDegats(uid)
        TriggerEvent('gf:modeLeft', src, old)
        if Joueurs.route(uid) ~= src or Modes[uid] ~= old then return false end
    end
    supprimerVehicule(uid)
    Multi[uid] = nil
    -- Le spawn éventuel ci-dessous reprend la main sur les armes autorisées.
    GfArmes.annuler(uid)
    ReglesTireurs[uid] = nil
    ShotValidation.oublier(etatTirs, uid)

    GfApparition.invalider(uid)
    if Vies[uid] then Vies[uid].rotation = nil end
    Modes[uid] = mode
    local state = Player(src).state
    state:set('gf_mode', mode, true)  -- Modes[uid] est déjà affecté juste au-dessus
    -- L'équipe n'existe plus quand on change de mode : table vidée avant l'état.
    Equipes[uid] = nil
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
    local uid = Joueurs.uid(src)
    if not uid then return end
    Equipes[uid] = equipe
    Player(src).state:set('gf_team', equipe, true)
end

local function getTeam(src)
    return Equipes[Joueurs.uid(src)]
end

local function isProtected(src)
    return Proteges[Joueurs.uid(src)] == true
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
    local uid = Joueurs.uid(src)
    if not uid then return end

    local valeurs = key == 'gf_protected' and Proteges or (key == 'gf_team' and Equipes or Modes)
    local valeurServeur = valeurs[uid]

    if GardeEtat.decider(key, value, valeurServeur) ~= 'retablir' then return end

    -- On rétablit au tick suivant et seulement si le joueur est encore là.
    -- IMPORTANT : ce rétablissement est systématique et immédiat, que le
    -- signalement ci-dessous soit autorisé ou non (le rate-limit ne s'applique
    -- qu'au journal, pour ne pas donner de fenêtre au client qui insiste).
    local present = Joueurs.garde(uid)
    SetTimeout(0, function()
        if present() then
            Player(src).state:set(key, GardeEtat.normaliser(key, valeurs[uid]), true)
        end
    end)

    -- Journal de l'anomalie limité en débit (Config.StateGuard.reportIntervalMs) :
    -- ni nom de joueur ni licence (règle D5). `ignores` restitue les
    -- rétablissements non signalés depuis le dernier signalement de ce couple.
    local signaler, ignores = GardeEtat.signalable(
        Anomalies, uid, key, GetGameTimer(), Config.StateGuard.reportIntervalMs)
    if not signaler then return end

    TriggerEvent('gf:anomalie', {
        src = src, type = 'state-bag', cle = key, recu = value, serveur = valeurServeur,
        ignores = ignores,
    })
    print(('[gf_core] anomalie state-bag UID=%s cle=%s recu=%s'):format(
        uid, tostring(key), tostring(value)))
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
-- Une apparition effacerait la relecture de santé qui doit encore
-- confirmer ou écarter l'annonce de la vie actuelle.
exports('IsDeathPending', function(src)
    local uid = Joueurs.uid(src)
    return uid ~= nil and DeathPending[uid] ~= nil
end)
-- Seul le mode qui possède le joueur peut clore sa vie avant une
-- rotation. Une ancienne annonce ne doit pas compter sur la carte suivante.
exports('CloseLife', function(src, visite)
    local ressource = GetInvokingResource()
    local uid = Joueurs.uid(src)
    local mode = uid and GfModeRegistre.def(Modes[uid])
    if not ressource or not mode or mode.resource ~= ressource or not Joueurs.correspond(uid, visite) then
        return false
    end
    local vie = Vies[uid]
    if not vie or not vie.mort then vie = Validation.cloreVie(vie, GetGameTimer()) end
    vie.rotation = GfApparition.origine(src)
    -- Le verrou de l'ancienne mort cède la place à la preuve de rotation.
    Vies[uid], Multi[uid], lastDeath[uid] = vie, nil, nil
    oublierDegats(uid)
    GfArmes.annuler(uid)
    GfApparition.invalider(uid)
    return true
end)
exports('Freeze', freeze)
exports('Notify', notify)
exports('DeleteVehicle', deleteVehicle)

-- ---------------------------------------------------------------- Démarrage
CreateThread(function()
    GfModeRegistre.desactiverPopulation()
end)

-- Le client prévient quand il est prêt (fin du chargement)
RegisterNetEvent('gf_core:ready', function()
    local src = tonumber(source)
    local uid = Joueurs.uid(src)
    if not uid then
        return Joueurs.attendre(src, function(route)
            if not getMode(route) then setMode(route, 'lobby') end
        end)
    end
    if not autoriserRate(rateReady, uid, Config.ReadyRateLimit) then
        journaliserRefus(src, 'gf_core:ready', 'trop de requêtes')
        return
    end

    local current = Modes[uid]

    -- Le client peut avoir raté le premier gf_core:spawn (chargement NUI,
    -- reconnexion, redémarrage). On renvoie le lobby seulement si aucun
    -- spawn n'est déjà en cours : sinon on ajoute un doublon qui écrase le
    -- vrai spawn (souvent le fond du menu reste affiché).
    if current == 'lobby' then
        if Spawning[uid] then
            GfApparition.rappelLobby(uid, 3200, Vies, Modes, spawnLobby)
            return
        end
        spawnLobby(src)
        return
    elseif current then
        -- Apparition ratée en plein mode : rejouée une fois, avec la protection
        -- actuelle, si le serveur n'a jamais vu ce personnage (apparition.lua).
        -- Un rappel ne doit jamais soigner une cible, contourner le délai
        -- de retour ni effacer une preuve de dégât en cours de validation.
        local vie, touche = Vies[uid], lastDamager[uid]
        if Spawning[uid] or DeathPending[uid] or (vie and vie.mort) or not Joueurs.garde(uid)() then return end
        if touche and GetGameTimer() - touche.at <= Config.KillCreditWindow * 1000 then return end
        local ordre, raison = GfApparition.rejeu(uid, Proteges[uid])
        if raison then journaliserRefus(src, 'gf_core:ready', raison) end
        if ordre then spawn(src, ordre) end
        return
    end

    print('[gf_core] Joueur connecté au lobby.')
    setMode(src, 'lobby')
end)

Joueurs.auRetrait(function(uid, src, depart)
    local old = Modes[uid]
    Modes[uid] = nil
    Proteges[uid] = nil
    Equipes[uid] = nil
    GardeEtat.oublier(Anomalies, uid)
    Spawning[uid] = nil
    GfApparition.oublier(uid)
    lastDeath[uid] = nil
    Vies[uid] = nil
    oublierDegats(uid)
    Multi[uid] = nil
    if depart then supprimerVehicule(uid) else Vehicles[uid] = nil end
    ReglesTireurs[uid] = nil
    ShotValidation.oublier(etatTirs, uid)
    RateLimit.oublier(rateVehicle, uid)
    RateLimit.oublier(rateVehicleGone, uid)
    RateLimit.oublier(rateReady, uid)
    RateLimit.oublier(rateRefus, uid)
    crashReported[uid] = nil
    if depart and old then TriggerEvent('gf:modeLeft', src, old) end
end)

-- ---------------------------------------------------------------- Morts / kills
-- IsEntityDead est une native client (scripts/native.py) : côté serveur, seule la vie compte.
local LECTURE_VIE = { ped = GetPlayerPed, health = GetEntityHealth }
local function mortConfirmee(uid)
    local route = Joueurs.route(uid)
    GfApparition.reconnaitre(uid, route, Vies[uid])
    return Validation.mortConfirmee(route, LECTURE_VIE)
end

-- Tueur et arme que le serveur peut créditer maintenant. Le tueur ne vient
-- jamais du client : seulement du dernier dégât autorisé vu par
-- weaponDamageEvent, récent et dans le même mode.
local function tireurCreditable(victim, now, mode)
    local entree = lastDamager[victim]
    if not entree or not Joueurs.route(entree.uid) or lastDamager[victim] ~= entree then return end
    return Validation.tueurCreditable(entree, now, Config.KillCreditWindow * 1000, Modes[entree.uid] == mode, victim)
end

local CONTROLE_TUEUR = {
    nom = function(uid) local src = Joueurs.route(uid) return src and GetPlayerName(src) end,
    ped = function(uid) local src = Joueurs.route(uid) return src and GetPlayerPed(src) end,
    coords = GetEntityCoords, portee = Config.MaxKillDistance,
}
-- Mort retenue, annoncée, constatée par le serveur ou départ voulu : une fois par vie.
-- C'est ici, et seulement ici, que la preuve de dégât est consommée.
local function traiterMort(victim, mode, tueur, armeDegat, armeClient, constatee, depart)
    local src = Joueurs.route(victim)
    if not src or Modes[victim] ~= mode then return end
    local now = GetGameTimer()
    lastDeath[victim], lastDamager[victim], DeathPending[victim] = now, nil, nil
    ShotValidation.marquerMort(etatTirs, victim, now) -- ses tirs seront refusés jusqu'à l'apparition
    GfArmes.annuler(victim)
    Vies[victim] = Validation.cloreVie(Vies[victim], now, constatee and Config.DeathWatch.lateAnnounceMs)
    local weapon = Validation.armeDuKill(armeDegat, armeClient, ARMES_CONNUES)
    local killer, tropLoin = Validation.tueurValide(tueur, victim, mode, Modes, CONTROLE_TUEUR)
    if tropLoin then print(('[gf_core] Kill refusé (distance) : UID %s -> %s'):format(tueur, victim)) end

    if mode == 'lobby' then
        GfApparition.rappelLobby(victim, 2000, Vies, Modes, spawnLobby)
        return
    end

    local tireur = killer and Joueurs.route(killer)
    local victimName = GetPlayerName(src)
    TriggerEvent('gf:playerKilled', src, tireur, weapon, mode, depart)
    if Joueurs.route(victim) ~= src then return end
    if depart then notify(src, 'Tu as quitté un combat : compté comme une mort.') end

    -- Multi-kills (DOUBLÉ, TRIPLÉ, ...) : kills enchaînés sans mourir
    Multi[victim] = nil
    if not tireur or Joueurs.route(killer) ~= tireur then killer, tireur = nil, nil end
    if killer then
        local serie = Validation.compterSerie(Multi, killer, now, Config.MultiKillWindow * 1000)
        TriggerClientEvent('gf_ui:kill', tireur, { victim = victimName, count = serie })
    end

    -- Kill feed pour tous les joueurs du même mode : équipes lues dans la
    -- table serveur, pas dans un state bag que le client peut réécrire.
    local entry = {
        victim = victimName, victimTeam = Equipes[victim],
        killer = tireur and GetPlayerName(tireur) or nil,
        killerTeam = killer and Equipes[killer] or nil,
        weapon = weapon,
    }
    local instance = mode == 'attack' or mode == 'domination'
    local bucket = instance and GetPlayerRoutingBucket(src)
    for uid, m in pairs(Modes) do
        local p = m == mode and Joueurs.route(uid)
        if p and (not instance or p == src or GetPlayerRoutingBucket(p) == bucket) then
            TriggerClientEvent('gf_ui:killfeed', p, entry)
        end
    end
end

-- Mort annoncée par le client. Avec ValidateDeathHealth, seule une vie à 0 vue par
-- le serveur la confirme : l'annonce attend alors, sans rien effacer (Validation.suiteAnnonce).
local function handleDeath(victim, armeClient, attente)
    if not victim then return end
    local now, mode = GetGameTimer(), Modes[victim]
    if not attente then
        local vie = Vies[victim]
        if vie and vie.rotation then GfApparition.reconnaitre(victim, Joueurs.route(victim), vie) end
        if Validation.annonceEnDouble(vie, now) then return end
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
            local tireur = attente.tueur and Joueurs.continuite(attente.tueur)
            GfApparition.confirmer(victim, Config.DeathConfirm.delayMs, function()
                if DeathPending[victim] ~= attente then return end
                if tireur and not tireur() then attente.tueur, attente.arme, lastDamager[victim] = nil, nil, nil end
                handleDeath(victim, armeClient, attente)
            end)
            return
        end
        if suite ~= 'mort' then journaliserRefus(Joueurs.route(victim), 'annonce de mort', suite .. ' (' .. raison .. ')') return end
    end
    traiterMort(victim, mode, attente.tueur, attente.arme, armeClient, false)
end

-- Départ voulu en combat : compté comme une mort, au crédit du dernier tireur (ADR 0019).
-- Vie à 0 sans mort traitée : compte aussi, sinon partir effacerait cette mort.
function quitterCombat(uid, mode, raison)
    local vie, attente = Vies[uid], DeathPending[uid]
    local joueur = { actif = Config.CombatLeaveIsDeath, mode = mode, protege = Proteges[uid], mort = vie and vie.mort }
    if not DepartCombat.examiner(raison, joueur) then return end
    local killer, arme = tireurCreditable(uid, GetGameTimer(), mode)
    if attente and attente.mode == mode and attente.tueur then killer, arme = attente.tueur, attente.arme end
    if not Validation.tueurValide(killer, uid, mode, Modes, CONTROLE_TUEUR) then return end -- sans tueur, rien ne compte
    traiterMort(uid, mode, killer, arme, nil, not attente and (mortConfirmee(uid)), true)
end

-- Morts que le client n'annonce pas : le serveur lit la vie des joueurs en partie.
CreateThread(function()
    while Config.DeathWatch.enabled do
        Wait(Config.DeathWatch.intervalMs)
        local erreurs = Validation.surveillerMorts(Modes, Vies, DeathPending, mortConfirmee, GetGameTimer(),
            Config.DeathWatch, function(uid, mode, now)
                local killer, arme = tireurCreditable(uid, now, mode)
                traiterMort(uid, mode, killer, arme, nil, true)
            end, function(uid) return uid end)
        for _, erreur in ipairs(erreurs) do print('[gf_core] mort constatée : ' .. erreur) end
    end
end)

-- Ces événements sont envoyés par la ressource "baseevents" (côté client).
-- Le tueur fourni par le client est ignoré : il vient de weaponDamageEvent.
RegisterNetEvent('baseevents:onPlayerKilled')
AddEventHandler('baseevents:onPlayerKilled', function(_, data)
    local arme = type(data) == 'table' and data.weaponhash or nil
    handleDeath(Joueurs.uid(tonumber(source)), arme)
end)

RegisterNetEvent('baseevents:onPlayerDied')
AddEventHandler('baseevents:onPlayerDied', function()
    handleDeath(Joueurs.uid(tonumber(source)), nil)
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
local function raisonVictime(sender, victim, sMode, arme, tireur, cible)
    if not cible or sMode ~= Modes[cible] then return 'mode' end
    if (sMode == 'attack' or sMode == 'domination') and GetPlayerRoutingBucket(sender) ~= GetPlayerRoutingBucket(victim) then
        return 'mode'
    end
    if Proteges[cible] then return 'protege' end
    if Equipes[tireur] and Equipes[tireur] == Equipes[cible] and tireur ~= cible then return 'equipe' end
    -- Règle propre au mode (ex. limites de zone) : allowDamage(sender, victim) -> false pour bloquer.
    local autorise, erreurRegle = GfModeRegistre.allowDamage(sMode, sender, victim)
    if autorise == false then return erreurRegle and 'regle-mode-erreur' or 'regle-mode' end -- Config.ModeRuleErrorAction
    if sender == victim or not Config.ShotValidation.enabled then return nil end
    return ShotValidation.verifierDistance(Validation.distanceJoueurs(sender, victim, GetPlayerPed, GetEntityCoords), REGLES_TIRS, arme)
end

-- Contrôles du tir entier, faits une seule fois : explosion ou véhicule (jamais entre
-- joueurs), puis validation (tireur vivant, loadout, plafond, cadence). Un tir accepté
-- compte pour la cadence. Second retour : motif en mode journal.
local function raisonDuTir(uid, data)
    local typeArme = ShotValidation.normaliserHash(data.weaponType)
    if typeArme and REGLES_TIRS.interdites[typeArme] then return 'arme-interdite' end
    if not Config.ShotValidation.enabled then return nil end
    local maintenant = GetGameTimer()
    local touche = { arme = data.weaponType, degat = data.weaponDamage, composant = data.hitComponent,
        instant = data.damageTime or maintenant, maintenant = maintenant }
    local regles = ReglesTireurs[uid] or REGLES_TIRS
    local ok, raison = ShotValidation.verifierTouche(etatTirs, uid, touche, regles)
    if not ok then return raison end
    return nil, raison ~= 'ok' and raison or nil
end

-- Dégât autorisé : seule preuve gardée par le serveur pour créditer un kill. `degat` :
-- montant rendu par le serveur (tir mêlé), affiché au tireur ; sinon weaponDamage.
local function crediterDegat(sender, victim, tireur, cible, data, motif, degat)
    GfApparition.combat(tireur)
    GfApparition.combat(cible)
    GfApparition.reconnaitre(tireur, sender, Vies[tireur], true)
    GfApparition.reconnaitre(cible, victim, Vies[cible], true)
    lastDamager[cible] = { uid = tireur, at = GetGameTimer(), weapon = data.weaponType }
    TriggerClientEvent('gf_ui:hit', sender, { -- marqueur de dégâts pour le tireur
        damage = math.floor(tonumber(degat or data.weaponDamage) or 0),
        fatal = data.willKill and true or false,
    })
    journaliserHit(sender, victim, data, true, motif) -- 'ok', ou 'journal-…' (signalé sans refus)
end

AddEventHandler('weaponDamageEvent', function(sender, data)
    -- Le moteur transmet le tireur en chaîne (docs/pieges-fivem.md § 2).
    sender = tonumber(sender)
    if not sender then return end
    local tireur = Joueurs.uid(sender)
    if not tireur then CancelEvent() return end
    local victimes, raison, entites, inconnue = Victimes.collecter(data, Config.ShotValidation.maxVictims, sender)
    if raison then
        journaliserHit(sender, victimes[1], data, false, raison) -- refus : cibles illisibles ou trop nombreuses
        CancelEvent() return journaliserRefus(sender, 'weaponDamageEvent', raison)
    end
    -- Cible que le serveur ne reconnaît pas : aucune règle ne peut la juger ; un mode qui
    -- en déclare une (redzone) refuse le dégât au lieu de le laisser passer.
    local sMode = Modes[tireur]
    local regleMode = (GfModeRegistre.def(sMode) or {}).allowDamageExport
    if regleMode and #victimes == 0 then
        if entites > 0 then journaliserHit(sender, nil, data, false, 'victime-inconnue') end
        CancelEvent() return
    end
    -- Tireur au lobby, sans mode ou protégé : refus du tir entier. Sinon, motif propre à
    -- chaque victime. Les contrôles du tir tournent une seule fois, et seulement si une
    -- victime permise n'est pas le tireur : un tir sans victime permise ne compte pas.
    local raisonTir = (not sMode or sMode == 'lobby') and 'mode' or (Proteges[tireur] and 'protege') or nil
    local raisons, signaux, permise, signalTir = {}, {}, false, nil
    local cibles = {}
    if not raisonTir then
        -- Une règle de mode peut suspendre le traitement du tir. Identifier
        -- toutes les cibles avant l'appel et confirmer la visite au retour.
        local gardes = regleMode and { Joueurs.garde(tireur) }
        for _, victim in ipairs(victimes) do
            local uid = Joueurs.uid(victim)
            cibles[victim] = uid
            if gardes and uid then gardes[#gardes + 1] = Joueurs.garde(uid) end
        end
        for _, victim in ipairs(victimes) do
            raisons[victim], signaux[victim] = raisonVictime(sender, victim, sMode, data.weaponType, tireur, cibles[victim])
            permise = permise or (not raisons[victim] and victim ~= sender)
        end
        if gardes then
            for _, presente in ipairs(gardes) do if not presente() then CancelEvent() return end end
        end
        if permise then raisonTir, signalTir = raisonDuTir(tireur, data) end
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
        crediterDegat(sender, victim, tireur, cibles[victim], data, signalTir or signaux[victim] or 'ok', degat)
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

    local present = GfRoles.garde(src)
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
    if not present() then return end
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

-- Admin : /setmode [uid] [lobby|attack|redzone]
RegisterCommand('setmode', function(src, args)
    local ok, target = pcall(function() return exports.gf_db:Route(tonumber(args[1])) end)
    if not ok then target = nil end
    local cible = target and GfRoles.garde(target)
    local present = GfRoles.garde(src)
    if not GfRoles.peut(src, 'setmode', target) then
        if present() then notify(src, ADMIN_REQUIS) end
        return
    end
    if not present() or (cible and not cible()) then return end
    local mode = args[2]
    if not target or not GetPlayerName(target) or not GfModeRegistre.def(mode or '') then
        if src > 0 then notify(src, 'Utilisation : /setmode [uid] [lobby|attack|redzone]') else print('setmode [uid] [lobby|attack|redzone]') end
        return
    end
    local refus = GfModeRegistre.refusEntree(mode, target)
    if not present() or not cible() then return end
    if refus then if src > 0 then notify(src, refus) else print(refus) end return end
    local change = setMode(target, mode)
    if change and present() and cible() then
        if GetResourceState('gf_admin') == 'started' then
            pcall(function() exports.gf_admin:LogAction(src, 'setmode', target, 'mode=' .. mode) end)
        end
    end
end, false)

-- Un client signale qu'un modèle de véhicule l'a fait planter au chargement
-- (marqueur KVP resté posé) : il ne l'utilisera plus. Alerte console pour
-- l'équipe : le modèle est sans doute corrompu et doit être retiré.
RegisterNetEvent('gf_core:vehicleCrashed', function(model)
    local src = tonumber(source)
    local uid = Joueurs.uid(src)
    if not uid then return end
    if crashReported[uid] or type(model) ~= 'string' or #model > 64 or not model:match('^[%w_]+$') then return end
    crashReported[uid] = true
    print(('^1[gf_core] %s : le véhicule %s a fait planter son jeu (modèle corrompu ?)^0')
        :format(GetPlayerName(src) or 'Joueur', model))
end)
