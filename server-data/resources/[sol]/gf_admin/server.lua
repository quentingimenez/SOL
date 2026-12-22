-- =============================================================================
--  gf_admin - SERVEUR
--  Seule source de vérité du panneau : droits et liste des joueurs sont lus
--  côté serveur. Aucune donnée d'identifiant (license, IP, Discord, nom) ne
--  transite dans les messages, les événements ou les journaux.
-- =============================================================================

local core = exports.gf_core
local DERNIERE_DEMANDE = {}  -- [src] = GetGameTimer() de la dernière demande admise
local DERNIERE_FIN_SPECTATE = {} -- [src] = GetGameTimer() du dernier arrêt local signalé
local DELAI_MS = 500
local Geles = {}             -- [src] = true tant que le joueur est gelé par un admin
local Spectating = {}        -- [admin] = { target = id, bucket = monde d'origine }

-- Texte libre : supprime contrôles et séparateurs, réduit les espaces, tronque.
-- Aucun identifiant ne doit passer par là (license, IP, Discord, steam...).
local function nettoyerTexte(texte, max)
    if type(texte) ~= 'string' then return '' end
    local propre = texte:gsub('%c', ' '):gsub('[;|\\`"]', '')
    propre = propre:gsub('%s+', ' '):gsub('^%s+', ''):gsub('%s+$', '')
    if max and #propre > max then propre = propre:sub(1, max) end
    return propre
end

local function reply(src, msg)
    if src == 0 then
        print('[gf_admin] ' .. msg)
    else
        core:Notify(src, msg)
    end
end

-- Droits : gf_core décide (Peut). Un refus ne produit RIEN d'autre que la
-- notification d'origine. `cible` (id) active la hiérarchie et l'auto-ciblage.
local function estAdmin(src, action, cible)
    if src == 0 then return true end
    local ok, admin = pcall(function() return core:Peut(src, action, cible) end)
    admin = ok and admin == true
    if not admin then GfAudit.refus(src, action, GetGameTimer()) end
    return admin
end

-- Cible connectée : GetPlayerName est vérifié avant toute action.
local function cibleValide(args)
    local cible = tonumber(args[1])
    if not cible then return nil, nil end
    local nom = GetPlayerName(cible)
    if not nom then return nil, nil end
    return cible, nom
end

local function joindreArgs(args, depart)
    local morceaux = {}
    for i = depart, #args do
        morceaux[#morceaux + 1] = tostring(args[i])
    end
    return table.concat(morceaux, ' ')
end

-- Un seul événement réseau, sans argument : tout vient de `source`.
-- Voitures déclarées par gf_vehicles (dépôt et pack carspack), pour le don de
-- voiture du panneau : { { model, label, marque? }, ... }.
local function voituresDeclarees()
    if GetResourceState('gf_vehicles') ~= 'started' then return {} end
    local ok, liste = pcall(function() return exports.gf_vehicles:GetVehicles() end)
    local voitures = {}
    for _, v in ipairs(ok and type(liste) == 'table' and liste or {}) do
        if type(v) == 'table' and type(v.model) == 'string' then
            voitures[#voitures + 1] = { model = v.model, label = v.label or v.model, marque = v.marque }
        end
    end
    return voitures
end

RegisterNetEvent('gf_admin:requestData', function()
    local src = tonumber(source)
    if not src or src < 1 or not GetPlayerName(src) then return end

    -- Filtrer les répétitions avant la lecture des permissions.
    local maintenant = GetGameTimer()
    -- La confirmation et l'ouverture du panneau sont deux étapes distinctes.
    local actif = Service.actif(src)
    local precedente = DERNIERE_DEMANDE[src]
    if precedente and precedente.actif == actif and maintenant - precedente.instant < DELAI_MS then
        return
    end
    DERNIERE_DEMANDE[src] = { instant = maintenant, actif = actif }

    -- Les droits sont vérifiés avant toute lecture de données.
    local okAdmin, admin = pcall(function() return core:Peut(src, 'panneau') end)
    if not okAdmin or admin ~= true then return end

    if not actif then
        local mode = core:GetMode(src)
        if mode and mode ~= 'staff' then TriggerClientEvent('gf_admin:proposerService', src) end
        return
    end

    local players = GfDroitsAdmin.joueurs()
    local droits = GfDroitsAdmin.droitsDe(src)
    local okCatalogue, catalogue = pcall(function() return droits.donArme and core:GetWeaponCatalog() end)
    local weapons = okCatalogue and type(catalogue) == 'table' and catalogue or {}

    if not Service.actif(src) then return end
    TriggerClientEvent('gf_admin:data', src, {
        players = players, weapons = weapons, vehicles = droits.donVoiture and voituresDeclarees() or {}, droits = droits,
    })
end)

-- ------------------------------------------------------------------ Don d'arme
-- Bouton DONNER ARME du panneau : événement serveur (la commande `give` tapée
-- côté client n'arrivait pas toujours) et résultat renvoyé au panneau. Le
-- casier (gf_inventory) débloque l'arme et tous les coloris de sa famille.
local MESSAGES_DON = {
    already = '%s possède déjà %s (tous les coloris).',
    offline = 'Joueur introuvable.',
    unknown = 'Arme inconnue.',
    unavailable = 'Inventaire indisponible. Réessaie dans un instant.',
}

RegisterNetEvent('gf_admin:give', function(cible, arme)
    local src = tonumber(source)
    if not estAdmin(src, 'don.arme') then return end
    local function repondre(ok, message)
        TriggerClientEvent('gf_admin:giveResult', src, { ok = ok, message = message })
    end
    cible = tonumber(cible)
    local nom = cible and GetPlayerName(cible)
    if not nom then return repondre(false, MESSAGES_DON.offline) end
    local choisie
    local okCatalogue, catalogue = pcall(function() return core:GetWeaponCatalog() end)
    for _, item in ipairs(okCatalogue and type(catalogue) == 'table' and catalogue or {}) do
        if item.id == arme then choisie = item break end
    end
    if not choisie then return repondre(false, MESSAGES_DON.unknown) end
    if GetResourceState('gf_inventory') ~= 'started' then return repondre(false, MESSAGES_DON.unavailable) end
    local okDon, donne, statut = pcall(function()
        return exports.gf_inventory:GiveWeaponToLocker(cible, choisie.id, 'admin')
    end)
    if not okDon then statut = 'unavailable' end
    if okDon and donne and statut == 'granted' then
        repondre(true, ('%s ajoutée au casier de %s, avec tous ses coloris.'):format(choisie.label, nom))
        core:Notify(cible, ('%s ajoutée à ton casier par un administrateur.'):format(choisie.label))
        pcall(function() exports.gf_admin:LogAction(src, 'give', cible, 'arme=' .. choisie.id) end)
        return
    end
    repondre(false, (MESSAGES_DON[statut] or MESSAGES_DON.unavailable):format(nom, choisie.label))
end)

-- ------------------------------------------------------------------ Don de voiture
-- Onglet OUTILS, « DONNER UNE VOITURE » : `cible` = id d'un joueur connecté, ou
-- 'moi' pour l'admin lui-même. La voiture va au garage du casier (gf_inventory).
local MESSAGES_VOITURE = {
    already = '%s possède déjà %s.',
    offline = 'Joueur introuvable.',
    unknown = 'Voiture inconnue.',
    unavailable = 'Garage indisponible. Réessaie dans un instant.',
}

RegisterNetEvent('gf_admin:giveVehicle', function(cible, modele)
    local src = tonumber(source)
    if not estAdmin(src, 'don.voiture') then return end
    local function repondre(ok, message)
        TriggerClientEvent('gf_admin:vehicleResult', src, { ok = ok, message = message })
    end
    cible = cible == 'moi' and src or tonumber(cible)
    local nom = cible and GetPlayerName(cible)
    if not nom then return repondre(false, MESSAGES_VOITURE.offline) end
    local choisie
    for _, v in ipairs(voituresDeclarees()) do
        if v.model == modele then choisie = v break end
    end
    if not choisie then return repondre(false, MESSAGES_VOITURE.unknown) end
    if GetResourceState('gf_inventory') ~= 'started' then return repondre(false, MESSAGES_VOITURE.unavailable) end
    local okDon, donne, statut = pcall(function()
        return exports.gf_inventory:GiveVehicleToLocker(cible, choisie.model, 'admin')
    end)
    if not okDon then statut = 'unavailable' end
    if okDon and donne and statut == 'granted' then
        local qui = cible == src and 'ton garage' or ('au garage de %s'):format(nom)
        repondre(true, ('%s ajoutée %s.'):format(choisie.label, cible == src and ('à ' .. qui) or qui))
        if cible ~= src then
            core:Notify(cible, ('%s ajoutée à ton garage par un administrateur.'):format(choisie.label))
        end
        pcall(function() exports.gf_admin:LogAction(src, 'give_vehicle', cible, 'modele=' .. choisie.model) end)
        return
    end
    repondre(false, (MESSAGES_VOITURE[statut] or MESSAGES_VOITURE.unavailable):format(nom, choisie.label))
end)

-- ------------------------------------------------------------------ Trèfles
-- Section TRÈFLES du panneau : `cible` = id d'un joueur connecté, ou 'tous'
-- pour chaque joueur connecté. gf_stats crédite (et revalide le montant),
-- prévient chaque joueur ; le résultat revient au panneau.
local DON_TREFLES_MAX = 1000000

RegisterNetEvent('gf_admin:trefles', function(cible, montant)
    local src = tonumber(source)
    if not estAdmin(src, 'don.trefles') then return end
    local function repondre(ok, message)
        TriggerClientEvent('gf_admin:trefleResult', src, { ok = ok, message = message })
    end
    montant = math.floor(tonumber(montant) or 0)
    if montant < 1 or montant > DON_TREFLES_MAX then
        return repondre(false, 'Montant invalide : de 1 à 1 000 000 trèfles.')
    end
    local cibles, libelle = {}, nil
    if cible == 'tous' then
        for _, id in ipairs(GetPlayers()) do cibles[#cibles + 1] = tonumber(id) end
    else
        cible = tonumber(cible)
        libelle = cible and GetPlayerName(cible)
        if libelle then cibles[1] = cible end
    end
    if #cibles == 0 then return repondre(false, 'Joueur introuvable.') end
    if GetResourceState('gf_stats') ~= 'started' then return repondre(false, 'Trèfles indisponibles.') end
    local ok = pcall(function()
        exports.gf_stats:OffrirTrefles(cibles, montant, function(credites)
            credites = tonumber(credites) or 0
            if credites == 0 then return repondre(false, 'Aucun joueur crédité (base indisponible).') end
            if libelle then
                repondre(true, ('%d 🍀 trèfles offerts à %s.'):format(montant, libelle))
            else
                repondre(true, ('%d 🍀 trèfles offerts à %d joueurs.'):format(montant, credites))
            end
            pcall(function()
                exports.gf_admin:LogAction(src, 'trefles', libelle and cibles[1] or nil,
                    ('montant=%d cibles=%s'):format(montant, libelle and '1' or tostring(credites)))
            end)
        end)
    end)
    if not ok then repondre(false, 'Trèfles indisponibles.') end
end)

-- ------------------------------------------------------------------ Commandes
-- kick <id> [raison...]
RegisterCommand('kick', function(src, args)
    if not estAdmin(src, 'kick') then
        core:Notify(src, 'Réservé aux administrateurs.')
        return
    end
    if args[1] == nil then
        reply(src, 'Usage : kick <id> [raison] (ex. kick 12 triche)')
        return
    end

    local cible, nom = cibleValide(args)
    if cible and not estAdmin(src, 'kick', cible) then
        reply(src, 'Tu ne peux pas agir sur ce joueur.')
        return
    end
    if not cible then
        reply(src, ('Joueur %s introuvable.'):format(tostring(args[1])))
        return
    end
    if src ~= 0 and cible == src then
        reply(src, 'Tu ne peux pas t’expulser toi-même.')
        return
    end

    local raison = nettoyerTexte(joindreArgs(args, 2), 80)
    if raison == '' then raison = 'aucune raison' end
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'kick', cible, 'raison=' .. raison) end)
    end
    DropPlayer(cible, 'Expulsé par un administrateur : ' .. raison)
    reply(src, ('%s expulsé.'):format(nom))
end, false)

-- goto <id> : déplace l'administrateur près de la cible (en jeu seulement).
RegisterCommand('goto', function(src, args)
    if not estAdmin(src, 'goto') then
        core:Notify(src, 'Réservé aux administrateurs.')
        return
    end
    if src == 0 then
        reply(src, 'Commande à utiliser en jeu.')
        return
    end
    if args[1] == nil then
        reply(src, 'Usage : goto <id> (ex. goto 12)')
        return
    end

    local cible, nom = cibleValide(args)
    if cible and not estAdmin(src, 'goto', cible) then
        reply(src, 'Tu ne peux pas agir sur ce joueur.')
        return
    end
    if not cible then
        reply(src, ('Joueur %s introuvable.'):format(tostring(args[1])))
        return
    end
    if cible == src then
        reply(src, 'Tu ne peux pas te téléporter toi-même.')
        return
    end
    if GetPlayerRoutingBucket(src) ~= GetPlayerRoutingBucket(cible) then
        reply(src, ('%s est dans un autre mode : utilise d’abord setmode.'):format(nom))
        return
    end

    local coords = GetEntityCoords(GetPlayerPed(cible))
    TriggerEvent('gf:teleported', src) -- gf_audit : déplacement voulu
    TriggerClientEvent('gf_admin:teleport', src, {
        x = coords.x + 1.5, y = coords.y, z = coords.z,
    })
    reply(src, ('Téléporté près de %s.'):format(nom))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'goto', cible, nil) end)
    end
end, false)

-- bring <id> : amène la cible près de l'administrateur (en jeu seulement).
RegisterCommand('bring', function(src, args)
    if not estAdmin(src, 'bring') then
        core:Notify(src, 'Réservé aux administrateurs.')
        return
    end
    if src == 0 then
        reply(src, 'Commande à utiliser en jeu.')
        return
    end
    if args[1] == nil then
        reply(src, 'Usage : bring <id> (ex. bring 12)')
        return
    end

    local cible, nom = cibleValide(args)
    if cible and not estAdmin(src, 'bring', cible) then
        reply(src, 'Tu ne peux pas agir sur ce joueur.')
        return
    end
    if not cible then
        reply(src, ('Joueur %s introuvable.'):format(tostring(args[1])))
        return
    end
    if cible == src then
        reply(src, 'Tu ne peux pas te ramener toi-même.')
        return
    end
    if Service.actif(src) and core:GetMode(src) == 'staff' and core:GetMode(cible) ~= 'staff' then
        if Service.convoquer(src, cible) then
            reply(src, nom .. ' rejoint la zone staff.')
            core:Notify(cible, 'Tu as été convoqué dans la zone staff. /lobby pour revenir.')
            pcall(function() exports.gf_admin:LogAction(src, 'bring', cible, nil) end)
        else
            reply(src, 'Le joueur doit être à l’accueil, hors file. Utilise LOBBY si nécessaire.')
        end
        return
    end
    if GetPlayerRoutingBucket(src) ~= GetPlayerRoutingBucket(cible) then
        reply(src, ('%s est dans un autre mode : utilise d’abord setmode.'):format(nom))
        return
    end

    local coords = GetEntityCoords(GetPlayerPed(src))
    TriggerEvent('gf:teleported', cible) -- gf_audit : déplacement voulu
    TriggerClientEvent('gf_admin:teleport', cible, {
        x = coords.x + 1.5, y = coords.y, z = coords.z,
    })
    core:Notify(cible, 'Un administrateur t’a téléporté.')
    reply(src, ('%s téléporté près de toi.'):format(nom))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'bring', cible, nil) end)
    end
end, false)

-- heal <id> : soin accordé, tracé par gf_audit avant le signalement client.
RegisterCommand('heal', function(src, args)
    if not estAdmin(src, 'soin') then
        core:Notify(src, 'Réservé aux administrateurs.')
        return
    end
    if args[1] == nil then
        reply(src, 'Usage : heal <id> (ex. heal 12)')
        return
    end

    local cible, nom = cibleValide(args)
    if cible and not estAdmin(src, 'soin', cible) then
        reply(src, 'Tu ne peux pas agir sur ce joueur.')
        return
    end
    if not cible then
        reply(src, ('Joueur %s introuvable.'):format(tostring(args[1])))
        return
    end

    TriggerEvent('gf:healGranted', cible)
    TriggerClientEvent('gf_admin:heal', cible)
    core:Notify(cible, 'Un administrateur t’a soigné.')
    reply(src, ('%s soigné.'):format(nom))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'heal', cible, nil) end)
    end
end, false)

-- freeze <id> : bascule le gel côté cible.
RegisterCommand('freeze', function(src, args)
    if not estAdmin(src, 'freeze') then
        core:Notify(src, 'Réservé aux administrateurs.')
        return
    end
    if args[1] == nil then
        reply(src, 'Usage : freeze <id> (ex. freeze 12)')
        return
    end

    local cible, nom = cibleValide(args)
    if cible and not estAdmin(src, 'freeze', cible) then
        reply(src, 'Tu ne peux pas agir sur ce joueur.')
        return
    end
    if not cible then
        reply(src, ('Joueur %s introuvable.'):format(tostring(args[1])))
        return
    end

    local nouvelEtat = not Geles[cible]
    if nouvelEtat then Geles[cible] = true else Geles[cible] = nil end
    core:Freeze(cible, nouvelEtat)
    if nouvelEtat then
        core:Notify(cible, 'Un administrateur t’a gelé.')
        reply(src, ('%s gelé.'):format(nom))
    else
        core:Notify(cible, 'Un administrateur t’a dégelé.')
        reply(src, ('%s dégelé.'):format(nom))
    end
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'freeze', cible, nouvelEtat and 'etat=gele' or 'etat=degele') end)
    end
end, false)

-- announce <texte...> : annonce globale, sans identifiant dans le texte.
RegisterCommand('announce', function(src, args)
    if not estAdmin(src, 'annonce') then
        core:Notify(src, 'Réservé aux administrateurs.')
        return
    end

    local usage = 'Usage : announce <texte> (ex. announce Redémarrage dans 5 minutes)'
    local texte = nettoyerTexte(joindreArgs(args, 1))
    if texte == '' or #texte > 120 then
        reply(src, usage)
        return
    end

    TriggerClientEvent('gf_ui:announce', -1, {
        title = 'ANNONCE', subtitle = texte, duration = 8000,
    })
    reply(src, 'Annonce envoyée.')

    local auteur = 'console'
    if src ~= 0 then auteur = GetPlayerName(src) or ('joueur %d'):format(src) end
    print(('[gf_admin] Annonce de %s : %s'):format(auteur, texte))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'announce', nil, 'texte=' .. texte) end)
    end
end, false)

-- spectate <id> : l'admin suit la cible sans la prévenir (jeu seulement).
-- stop : restaure le monde d'origine et coupe la vue ; silencieux = vrai uniquement
-- lors d'un changement de cible (aucun reply, mais spectateStop bien envoyé).
local function stop(admin, message, silencieux)
    local etat = Spectating[admin]
    if not etat then return end
    if admin ~= 0 then
        SetPlayerRoutingBucket(admin, etat.bucket)
    end
    Spectating[admin] = nil
    TriggerEvent('gf:spectating', admin, false) -- gf_audit
    TriggerClientEvent('gf_admin:spectateStop', admin)
    if not silencieux and GetPlayerName(admin) ~= nil then
        reply(admin, message or 'Vue arrêtée.')
    end
end

-- L'ancien monde ne doit plus être restauré après le changement de mode.
AddEventHandler('gf:modeLeft', function(id)
    if Spectating[id] then stop(id, nil, true) end
end)

RegisterCommand('spectate', function(src, args)
    if not estAdmin(src, 'spectate') then
        core:Notify(src, 'Réservé aux administrateurs.')
        return
    end
    if src == 0 then
        reply(src, 'Commande à utiliser en jeu.')
        return
    end

    -- Sans argument : arrêt si une vue est en cours, sinon l'usage.
    if args[1] == nil then
        if Spectating[src] then
            stop(src)
        else
            reply(src, 'Usage : spectate <id> (ex. spectate 12) ; spectate seul pour arrêter.')
        end
        return
    end

    local cible, nom = cibleValide(args)
    if cible and not estAdmin(src, 'spectate', cible) then
        reply(src, 'Tu ne peux pas agir sur ce joueur.')
        return
    end
    if not cible then
        reply(src, ('Joueur %s introuvable.'):format(tostring(args[1])))
        return
    end
    if cible == src then
        reply(src, "Tu ne peux pas te regarder toi-même.")
        return
    end

    -- Même cible : arrêt simple. Autre cible : arrêt muet puis nouvelle vue.
    if Spectating[src] then
        if Spectating[src].target == cible then
            stop(src)
            return
        end
        stop(src, nil, true)
    end

    local bucket = GetPlayerRoutingBucket(src)
    if GetPlayerRoutingBucket(cible) ~= bucket then
        SetPlayerRoutingBucket(src, GetPlayerRoutingBucket(cible))
    end
    local coords = GetEntityCoords(GetPlayerPed(cible))
    Spectating[src] = { target = cible, bucket = bucket }
    TriggerEvent('gf:spectating', src, true) -- gf_audit : le ped suit la cible
    TriggerClientEvent('gf_admin:spectateStart', src, {
        target = cible, name = nom, x = coords.x, y = coords.y, z = coords.z,
    })
    reply(src, ('Vue de %s. Tape spectate pour arrêter.'):format(nom))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'spectate', cible, nil) end)
    end
end, false)

-- Suivi : une seule boucle, une passe complète avant chaque Wait (global).
CreateThread(function()
    while true do
        -- Une passe complète sur Spectating.
        for admin, etat in pairs(Spectating) do
            if GetPlayerName(admin) == nil then
                -- Admin parti : nettoyage muet, sans changer de monde ni d'événement.
                Spectating[admin] = nil
            elseif GetPlayerName(etat.target) == nil then
                -- Cible partie : retour dans le monde d'origine de l'admin.
                stop(admin, 'Le joueur a quitté le serveur : vue arrêtée.')
            else
                if GetPlayerRoutingBucket(etat.target) ~= GetPlayerRoutingBucket(admin) then
                    SetPlayerRoutingBucket(admin, GetPlayerRoutingBucket(etat.target))
                end
                local coords = GetEntityCoords(GetPlayerPed(etat.target))
                TriggerClientEvent('gf_admin:spectatePos', admin, {
                    x = coords.x, y = coords.y, z = coords.z,
                })
            end
        end
        Wait(1000)
    end
end)

-- Le client peut arrêter sa caméra seul (respawn de l'admin, cible introuvable
-- après 5 s). On réconcilie cet arrêt local sans rien renvoyer au client.
-- Aucun contrôle admin : cet événement ne retire que l'état propre à `src`
-- (Spectating[src]), il ne peut donc pas toucher un autre joueur.
RegisterNetEvent('gf_admin:spectateEnded', function(...)
    local src = tonumber(source)
    -- arguments ignorés : le contrat n'en transmet aucun
    if select('#', ...) > 0 then return end
    -- rate-limit 1 / 500 ms par joueur, AVANT le contrôle d'état
    local maintenant = GetGameTimer()
    if DERNIERE_FIN_SPECTATE[src] and maintenant - DERNIERE_FIN_SPECTATE[src] < 500 then return end
    DERNIERE_FIN_SPECTATE[src] = maintenant
    local etat = Spectating[src]
    if not etat then return end
    -- le client a déjà arrêté sa caméra : restauration silencieuse
    if src ~= 0 then SetPlayerRoutingBucket(src, etat.bucket) end
    Spectating[src] = nil
end)

AddEventHandler('playerDropped', function()
    local src = tonumber(source)
    DERNIERE_DEMANDE[src] = nil
    DERNIERE_FIN_SPECTATE[src] = nil
    Geles[src] = nil
    -- Admin parti : nettoyage muet, sans changer son monde ni envoyer d'événement.
    if Spectating[src] then Spectating[src] = nil end
end)
