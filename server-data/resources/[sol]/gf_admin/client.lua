-- =============================================================================
--  gf_admin - CLIENT
--  Panneau d'administration NUI (touche F10). Les droits sont revérifiés côté
--  serveur : aucun état d'administrateur n'est conservé ici.
--  Toute fermeture passe par fermer() : un seul endroit remet le focus.
-- =============================================================================

local demandes = GfDemandesAdmin
local ouvert, serviceSurPlace, spectateEnCours = false, false, false

-- FiveM transmet le callback NUI comme référence de fonction : une table avec
-- un métaméthode __call, pas une fonction Lua. Tester seulement type(cb)
-- laissait chaque réponse sans effet.
local function estAppelable(valeur)
    if type(valeur) == 'function' then return true end
    local meta = getmetatable(valeur)
    return type(meta) == 'table' and rawget(meta, '__call') ~= nil
end

--- Un callback NUI vient du viewport : s'il n'est pas appelable, FiveM
--- l'ignore. Ne pas lever d'erreur, ne pas répondre deux fois.
local function repondre(cb, reponse)
    if not estAppelable(cb) then return end
    cb(reponse)
end

-- ------------------------------------------------------------------- Ouverture

local function ouvrir(message)
    if ouvert then return end
    ouvert = true
    exports.gf_ui:PushLayer(GetCurrentResourceName())
    SetNuiFocus(true, true)
    SetNuiFocusKeepInput(false)
    SendNUIMessage({ type = message or 'open' })
end

local function fermer()
    demandes.annuler()
    if not ouvert then return end
    ouvert = false
    SetNuiFocus(false, false)
    SetNuiFocusKeepInput(false)
    SendNUIMessage({ type = 'close' })
    -- En dernier : le lobby reprend le focus après nous.
    exports.gf_ui:PopLayer(GetCurrentResourceName())
end

AddEventHandler('gf_admin:repriseVol', fermer)

RegisterNetEvent('gf_admin:enService', function(actif, enPartie)
    if tonumber(source) ~= 65535 then return end
    demandes.service()
    serviceSurPlace = actif == true and enPartie == true
    if actif == false then fermer() end
end)

RegisterNetEvent('gf_admin:proposerService', function(numero)
    if demandes.recevoir(numero) then ouvrir('proposerService') end
end)

RegisterNUICallback('service', function(data, cb)
    if ouvert and type(data) == 'table' and type(data.entrer) == 'boolean' then
        fermer()
        TriggerServerEvent('gf_admin:service', data.entrer)
    end
    repondre(cb, { ok = true })
end)

AddEventHandler('gf_admin:sortieRapide', function()
    if not ouvert then ouvrir('confirmerSortie') end
end)

RegisterNUICallback('libererInvite', function(data, cb)
    if ouvert and type(data) == 'table' then
        TriggerServerEvent('gf_admin:libererInvite', tonumber(data.uid))
    end
    repondre(cb, { ok = true })
end)

RegisterNUICallback('dossier', function(data, cb)
    if ouvert and type(data) == 'table' then TriggerServerEvent('gf_admin:dossier', data) end
    repondre(cb, { ok = true })
end)

RegisterNetEvent('gf_admin:dossierResult', function(data)
    if ouvert then SendNUIMessage({ type = 'dossier', data = data }) end
end)

-- Passerelle de test NUI : fermeture demandée par la console serveur.
RegisterNetEvent('gf_testbridge:fermer', function(page)
    if page == GetCurrentResourceName() then fermer() end
end)

-- ---------------------------------------------------------------------- État

RegisterNetEvent('gf_core:modeChanged', function(mode)
    serviceSurPlace = false
    fermer()
end)

-- ------------------------------------------------------------------- Commande

RegisterCommand('admin', function()
    if spectateEnCours then
        ExecuteCommand('spectate')
    elseif ouvert then
        fermer()
    else
        demandes.demander()
    end
end, false)

RegisterKeyMapping('admin', 'SOL PVP : panneau admin', 'keyboard', 'F10')

AddEventHandler('gf_admin:open', demandes.demander)

-- Trèfles offerts depuis le panneau (html/trefles.js) : un joueur ou 'tous'.
RegisterNUICallback('trefles', function(data, cb)
    if type(data) == 'table' and ouvert then
        local cible = data.cible == 'tous' and 'tous' or tonumber(data.cible)
        if cible then TriggerServerEvent('gf_admin:trefles', cible, tonumber(data.montant)) end
    end
    repondre(cb, { ok = true })
end)

RegisterNetEvent('gf_admin:trefleResult', function(resultat)
    if not ouvert or type(resultat) ~= 'table' then return end
    SendNUIMessage({ type = 'trefleResult', ok = resultat.ok == true, message = tostring(resultat.message or '') })
end)

-- Don de voiture (html/vehicules.js) : à un joueur ou à soi ('moi').
RegisterNUICallback('giveVehicle', function(data, cb)
    if type(data) == 'table' and ouvert and type(data.model) == 'string' then
        local cible = data.cible == 'moi' and 'moi' or tonumber(data.cible)
        if cible then TriggerServerEvent('gf_admin:giveVehicle', cible, data.model) end
    end
    repondre(cb, { ok = true })
end)

RegisterNetEvent('gf_admin:vehicleResult', function(resultat)
    if not ouvert or type(resultat) ~= 'table' then return end
    SendNUIMessage({ type = 'vehicleResult', ok = resultat.ok == true, message = tostring(resultat.message or '') })
end)

-- Résultat du don d'arme, affiché sous le bouton DONNER ARME (html/don.js).
RegisterNetEvent('gf_admin:giveResult', function(resultat)
    if not ouvert or type(resultat) ~= 'table' then return end
    SendNUIMessage({ type = 'giveResult', ok = resultat.ok == true, message = tostring(resultat.message or '') })
end)

-- ------------------------------------------------------------------ Données

RegisterNetEvent('gf_admin:data', function(data, numero)
    if type(data) ~= 'table' or not demandes.recevoir(numero) then return end
    if not serviceSurPlace and not TerrassePrete then return end
    if not ouvert then ouvrir() end

    local players = type(data.players) == 'table' and data.players or {}
    local weapons = type(data.weapons) == 'table' and data.weapons or {}
    local vehicles = type(data.vehicles) == 'table' and data.vehicles or {}
    local droits = type(data.droits) == 'table' and data.droits or {}

    local noms = {}
    for _, weapon in ipairs(weapons) do
        if type(weapon) == 'table' and type(weapon.name) == 'string' then
            noms[#noms + 1] = weapon.name
        end
    end

    local function actuel() return ouvert and demandes.active() == numero end
    CreateThread(function()
        if not actuel() then return end
        local photos = {}
        if GetResourceState('gf_thumbs') == 'started' then
            local ok, result = pcall(function()
                return exports.gf_thumbs:Get('weapons', noms)
            end)
            if ok and type(result) == 'table' then photos = result end
        end
        -- Le panneau peut avoir été fermé pendant le chargement des photos.
        if actuel() then
            SendNUIMessage({
                type = 'data',
                data = { players = players, weapons = weapons, vehicles = vehicles, droits = droits },
                photos = photos,
            })
        end
        -- Photos des voitures (DONNER UNE VOITURE, html/vehicules.js) : envoyées
        -- à part, après la liste, car les photos prises en jeu arrivent par lots
        -- du serveur (plusieurs secondes pour un gros pack).
        local modeles = {}
        for _, v in ipairs(vehicles) do
            if type(v) == 'table' and type(v.model) == 'string' then modeles[#modeles + 1] = v.model end
        end
        if #modeles > 0 and actuel() and GetResourceState('gf_thumbs') == 'started' then
            local ok, result = pcall(function() return exports.gf_thumbs:Get('vehicles', modeles) end)
            if ok and type(result) == 'table' and actuel() then
                SendNUIMessage({ type = 'vehiclePhotos', photos = result })
            end
        end
    end)
end)

-- -------------------------------------------------------------- NUI → client

RegisterNUICallback('ready', function(_, cb)
    repondre(cb, { ok = true })
end)

RegisterNUICallback('close', function(_, cb)
    fermer()
    repondre(cb, { ok = true })
end)

RegisterNUICallback('refresh', function(_, cb)
    if ouvert then demandes.demander() end
    repondre(cb, { ok = true })
end)

RegisterNUICallback('run', function(data, cb)
    if type(data) ~= 'table' then
        repondre(cb, { ok = false })
        return
    end

    local command = data.command
    local args = data.args
    if args == nil then args = {} end

    local ligne = GFAdminCommands.build(command, args)
    if not ligne then
        repondre(cb, { ok = false })
        return
    end

    -- Les commandes qui ouvrent un autre menu rendent d'abord le focus au jeu.
    if GFAdminCommands.opensUi(command) then fermer() end

    -- Don d'arme : événement serveur, dont le résultat revient au panneau
    -- (gf_admin:giveResult), au lieu de la commande `give` sans retour.
    if command == 'give' then
        TriggerServerEvent('gf_admin:give', tonumber(args[1]), tostring(args[2]):lower())
        repondre(cb, { ok = true })
        return
    end

    local numero = demandes.active()
    ExecuteCommand(ligne)
    SetTimeout(600, function()
        if ouvert and numero and demandes.active() == numero then demandes.demander() end
    end)
    repondre(cb, { ok = true })
end)

-- --------------------------------------------------- Actions demandées au client

-- Téléportation validée côté serveur : la table et ses coordonnées doivent être
-- des nombres finis. Aucun effet si le ped n'existe pas (joueur en chargement).
RegisterNetEvent('gf_admin:teleport', function(p)
    if type(p) ~= 'table' then return end
    local x, y, z = p.x, p.y, p.z
    if type(x) ~= 'number' or type(y) ~= 'number' or type(z) ~= 'number' then return end
    if x ~= x or y ~= y or z ~= z then return end -- NaN
    if x == math.huge or x == -math.huge
        or y == math.huge or y == -math.huge
        or z == math.huge or z == -math.huge then return end

    local ped = PlayerPedId()
    if ped == 0 then return end
    SetEntityCoords(ped, x, y, z, false, false, false, false)
end)

-- Soin accordé par un administrateur (le serveur a déjà tracé l'audit).
RegisterNetEvent('gf_admin:heal', function()
    local ped = PlayerPedId()
    if ped == 0 or IsEntityDead(ped) then return end
    SetEntityHealth(ped, GetEntityMaxHealth(ped))
end)

-- ----------------------------------------------------------------- Spectate

-- La session locale invalide les attentes de chargement. La référence du
-- serveur rattache chaque mise à jour et chaque arrêt à une seule vue.
local spectateActif, session, spectatePed, spectateDernierMouvement = false, 0, 0, 0
local spectateReseau, spectateNom, spectatePos, spectateSauvegarde

--- Un nombre doit être fini : NaN et infinis sont rejetés.
local function nombreFini(valeur)
    return type(valeur) == 'number' and valeur > -math.huge and valeur < math.huge
end

--- UID, objet réseau ou référence de vue.
local function idValide(valeur)
    return nombreFini(valeur) and valeur % 1 == 0 and valeur > 0
end

--- Coordonnées : table avec trois nombres finis (x, y, z).
local function coordsValides(p)
    if type(p) ~= 'table' then return false end
    return nombreFini(p.x) and nombreFini(p.y) and nombreFini(p.z)
end

--- Remettre le ped exactement dans son état d'origine. Ne pas forcer false :
--- gf_core peut avoir gelé ou protégé le joueur avant la vue.
local function restaurerEtat(ped, etat)
    if ped == 0 or not DoesEntityExist(ped) or etat == nil then return end
    SetEntityCoords(ped, etat.x, etat.y, etat.z, false, false, false, false)
    SetEntityHeading(ped, etat.heading)
    SetEntityVisible(ped, etat.visible, false)
    SetEntityCollision(ped, not etat.collisionDesactivee, true)
    FreezeEntityPosition(ped, etat.gele)
    SetEntityInvincible(ped, etat.invincible)
end

-- Un arrêt local indique au serveur quelle vue il peut fermer.
local function arreter(prevenirServeur, reapparu)
    if not spectateEnCours then return end
    local reference = spectateSauvegarde.reference
    spectateActif = false
    spectateEnCours = false
    -- Invalider l'attente en cours avant toute autre opération.
    session = session + 1

    local ped = spectateSauvegarde.ped
    DoScreenFadeOut(250)
    -- Le natif attend le ped du spectateur (celui du joueur admin).
    NetworkSetInSpectatorMode(false, PlayerPedId())
    -- Après une réapparition, gf_core vient de placer et d'équiper le ped.
    -- Seule la protection du joueur était propre à la caméra.
    SetPlayerInvincible(PlayerId(), spectateSauvegarde.invincible)
    if not reapparu and ped == PlayerPedId() then restaurerEtat(ped, spectateSauvegarde) end

    spectatePed, spectateReseau, spectateNom, spectatePos, spectateSauvegarde = 0, nil, nil, nil, nil
    DoScreenFadeIn(250)
    if prevenirServeur then TriggerServerEvent('gf_admin:spectateEnded', reference) end
end

-- Le serveur confirme chaque nouveau personnage. Même si la route est
-- recyclée entre deux positions, elle ne suffit jamais à choisir une cible.
local function resoudreCible()
    if not spectateReseau then return end
    for _, player in ipairs(GetActivePlayers()) do
        local ped = GetPlayerPed(player)
        if ped ~= 0 and DoesEntityExist(ped) and NetworkGetEntityIsNetworked(ped)
            and NetworkGetNetworkIdFromEntity(ped) == spectateReseau then
            if spectatePed ~= 0 and spectatePed ~= ped then return end
            local coords = GetEntityCoords(ped)
            if coordsValides(coords) then spectatePos = { x = coords.x, y = coords.y, z = coords.z } end
            return ped
        end
    end
end

--- Thread unique de la vue : texte chaque frame, déplacement toutes les 500 ms.
local function threadSpectate(maSession)
    CreateThread(function()
        while spectateActif and session == maSession do
            Wait(0)
            -- arreter() peut être intervenu pendant le Wait : sortir sans
            -- rien réactiver ni toucher à un état déjà remis à nil.
            if not spectateActif or session ~= maSession then break end

            SetTextFont(4)
            SetTextScale(0.35, 0.35)
            SetTextColour(255, 255, 255, 215)
            SetTextCentre(true)
            SetTextOutline()
            BeginTextCommandDisplayText('STRING')
            AddTextComponentSubstringPlayerName(
                ('VUE DE %s — spectate (F8) ou F10 pour arrêter'):format(spectateNom))
            EndTextCommandDisplayText(0.5, 0.95)

            local maintenant = GetGameTimer()
            if maintenant - spectateDernierMouvement >= 500 then
                spectateDernierMouvement = maintenant
                if not spectateActif or session ~= maSession or spectateSauvegarde == nil then
                    break
                end
                local ped = resoudreCible()
                if not ped and spectatePed ~= 0 then
                    -- L'objet réseau peut être réutilisé. Attendre la prochaine position serveur.
                    NetworkSetInSpectatorMode(false, PlayerPedId())
                    spectatePed, spectateReseau = 0, nil
                elseif ped and spectatePed == 0 then
                    spectatePed = ped
                    NetworkSetInSpectatorMode(true, ped)
                end
                local admin = spectateSauvegarde.ped
                if spectatePos and admin ~= 0 and DoesEntityExist(admin) then
                    SetEntityCoords(admin, spectatePos.x, spectatePos.y, spectatePos.z - 10.0,
                        false, false, false, false)
                end
            end
        end
    end)
end

--- Démarrage : arrêter une vue existante, puis préparer le ped admin et
--- attendre jusqu'à 5 s l'apparition de la cible.
local function demarrer(d)
    if not coordsValides(d) or not idValide(d.reference) or not idValide(d.reseau)
        or not idValide(d.target) or type(d.name) ~= 'string' then return end

    if spectateEnCours then arreter() end
    TriggerEvent('gf_admin:avantSpectate')

    local ped = PlayerPedId()
    if ped == 0 or not DoesEntityExist(ped) then
        TriggerServerEvent('gf_admin:spectateEnded', d.reference)
        return
    end

    local coordsAdmin = GetEntityCoords(ped)
    spectateSauvegarde = {
        ped = ped, reference = d.reference,
        x = coordsAdmin.x, y = coordsAdmin.y, z = coordsAdmin.z,
        heading = GetEntityHeading(ped),
        visible = IsEntityVisible(ped),
        -- GetEntityCollisionDisabled : true signifie collision désactivée.
        collisionDesactivee = GetEntityCollisionDisabled(ped),
        gele = IsEntityPositionFrozen(ped),
        invincible = GetPlayerInvincible(PlayerId()),
    }

    spectateReseau = d.reseau
    spectateNom = d.name
    spectatePos = { x = d.x, y = d.y, z = d.z }
    spectatePed = 0
    spectateEnCours = true
    local maSession = session + 1
    session = maSession

    DoScreenFadeOut(250)
    SetEntityVisible(ped, false, false)
    SetEntityCollision(ped, false, true)
    FreezeEntityPosition(ped, true)
    SetEntityInvincible(ped, true)
    SetPlayerInvincible(PlayerId(), true)
    SetEntityCoords(ped, d.x, d.y, d.z - 10.0, false, false, false, false)
    RequestCollisionAtCoord(d.x, d.y, d.z)

    local deadline = GetGameTimer() + 5000
    local cible = nil
    while GetGameTimer() < deadline and session == maSession do
        cible = resoudreCible()
        if cible ~= 0 and cible ~= nil then break end
        Wait(50)
    end

    -- Arrêt, remplacement ou respawn pendant l'attente : ne rien activer.
    if session ~= maSession or not spectateSauvegarde then return end

    if cible == nil or cible == 0 then
        arreter(true)
        TriggerEvent('gf_ui:notify', {
            text = 'Joueur introuvable à proximité : vue annulée.',
            level = 'error',
        })
        return
    end

    spectatePed = cible
    spectateActif = true
    spectateDernierMouvement = GetGameTimer()
    NetworkSetInSpectatorMode(true, cible)
    DoScreenFadeIn(250)
    threadSpectate(maSession)
end

RegisterNetEvent('gf_admin:spectateStart', function(d)
    if source == 65535 then demarrer(d) end
end)

RegisterNetEvent('gf_admin:spectatePos', function(p)
    if source ~= 65535 or not spectateSauvegarde or not coordsValides(p)
        or p.reference ~= spectateSauvegarde.reference or not idValide(p.reseau) then return end
    if spectatePed ~= 0 and spectateReseau ~= p.reseau then
        NetworkSetInSpectatorMode(false, PlayerPedId())
        spectatePed = 0
    end
    spectateReseau = p.reseau
    spectatePos = { x = p.x, y = p.y, z = p.z }
end)

RegisterNetEvent('gf_admin:spectateStop', function(numero)
    if source == 65535 and spectateSauvegarde and spectateSauvegarde.reference == numero then arreter() end
end)

-- gf_core dégèle le ped à chaque spawn : arrêter immédiatement et prévenir le
-- serveur, qui doit savoir que la vue n'est plus active.
RegisterNetEvent('gf_core:spawned', function()
    if spectateEnCours then arreter(true, true) end
end)

-- -------------------------------------------------------------- Fin de ressource

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then return end
    if spectateEnCours then arreter() end
    if ouvert then fermer() end
end)

-- ----------------------------------------------------------------------------
-- Panneau : sanctions, messages privés, rôles et journal. La NUI demande ; le
-- serveur décide (droits, cible, débit, taille). Le client ne contrôle que la
-- forme des arguments et répond toujours au callback.
local function nombreArg(valeur)
    return type(valeur) == 'number' and valeur == valeur and valeur > -1e9 and valeur < 1e9
end

local function texteArg(valeur, max)
    return type(valeur) == 'string' and #valeur <= max
end

local function ouvertPourPanneau(data)
    return type(data) == 'table' and ouvert
end

RegisterNUICallback('panelBan', function(data, cb)
    if ouvertPourPanneau(data) and nombreArg(data.cible) and texteArg(data.unite, 4)
        and (data.unite == 'perm' or nombreArg(data.nombre))
        and (data.raison == nil or texteArg(data.raison, 200)) then
        TriggerServerEvent('gf_admin:panelBan', data.cible, data.nombre, data.unite, data.raison)
    end
    repondre(cb, { ok = true })
end)

RegisterNUICallback('panelBanHors', function(data, cb)
    if ouvertPourPanneau(data) and texteArg(data.nom, 256) and texteArg(data.unite, 4)
        and (data.unite == 'perm' or nombreArg(data.nombre))
        and (data.raison == nil or texteArg(data.raison, 200)) then
        TriggerServerEvent('gf_admin:panelBanHors', data.nom, data.nombre, data.unite, data.raison)
    end
    repondre(cb, { ok = true })
end)

RegisterNUICallback('panelUnban', function(data, cb)
    if ouvertPourPanneau(data) and nombreArg(data.numero) then
        TriggerServerEvent('gf_admin:panelUnban', data.numero)
    end
    repondre(cb, { ok = true })
end)

RegisterNUICallback('panelMp', function(data, cb)
    if ouvertPourPanneau(data) and nombreArg(data.cible) and texteArg(data.texte, 400) then
        TriggerServerEvent('gf_admin:panelMp', data.cible, data.texte)
    end
    repondre(cb, { ok = true })
end)

RegisterNUICallback('panelRole', function(data, cb)
    if ouvertPourPanneau(data) and nombreArg(data.cible) and texteArg(data.role, 16) then
        TriggerServerEvent('gf_admin:panelRole', data.cible, data.role)
    end
    repondre(cb, { ok = true })
end)

RegisterNUICallback('panelBans', function(data, cb)
    if ouvertPourPanneau(data) then
        TriggerServerEvent('gf_admin:panelBans', nombreArg(data.page) and data.page or 1)
    end
    repondre(cb, { ok = true })
end)

RegisterNUICallback('panelJournal', function(data, cb)
    if ouvertPourPanneau(data) then
        TriggerServerEvent('gf_admin:panelJournal', nombreArg(data.page) and data.page or 1)
    end
    repondre(cb, { ok = true })
end)

RegisterNUICallback('panelErase', function(_, cb)
    if ouvert then TriggerServerEvent('gf_admin:panelErase') end
    repondre(cb, { ok = true })
end)

-- Résultats serveur relayés à la NUI (aucun identifiant n'y figure).
RegisterNetEvent('gf_admin:panelResult', function(resultat)
    if type(resultat) ~= 'table' then return end
    SendNUIMessage({
        type = 'panelResult', action = tostring(resultat.action or ''),
        ok = resultat.ok == true, message = tostring(resultat.message or ''),
    })
end)

RegisterNetEvent('gf_admin:panelBansData', function(donnees)
    if type(donnees) ~= 'table' then return end
    SendNUIMessage({ type = 'bansData', data = donnees })
end)

RegisterNetEvent('gf_admin:panelJournalData', function(donnees)
    if type(donnees) ~= 'table' then return end
    SendNUIMessage({ type = 'journalData', data = donnees })
end)
