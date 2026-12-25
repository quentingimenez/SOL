-- Audit passif : aucun envoi au client, aucune sanction, aucune modification
-- de l'état des joueurs. Les événements écoutés ici sont locaux au serveur.

local etat = AuditVie.nouveau()
local regles = {
    fenetreMortMs = Config.Audit.fenetreMortMs,
    graceMs = Config.Audit.graceMs,
    tolerance = Config.Audit.tolerance,
    vieMax = Config.Audit.vieMax,
    armureMax = Config.Audit.armureMax,
}

local positions = AuditPosition.nouveau()
local reglesPosition = Config.Audit.position
local Signalements = {} -- limite de débit du journal, par joueur (GardeEtat.signalable)

-- Les objets de visite sont propres à la ressource. L'UID identifie le
-- compte et la référence de visite délimite les observations dans le temps.
local Audites = {}
local series, rapports, morts = {}, {}, {}
local visee = Config.Audit.visee

local function numero(route)
    local v = GfVisites.lire(route)
    return v and v.uid
end

local function signalerVisee(uid, motif, maintenant, detail)
    local v = Audites[uid]
    if not v or not v.presente() then return end
    if not GardeEtat.signalable(Signalements, uid, motif, maintenant, visee.signalementMs) then return end
    detail.src, detail.type = v.route, motif
    TriggerEvent('gf:anomalie', detail)
    print(('[gf_audit] anomalie %s UID %s'):format(motif, uid))
end

-- Une seule observation par rafale très courte (plombs et cibles multiples).
-- Une touche au corps interrompt la série. Les refus ne comptent jamais.
local function observerTouche(data, maintenant, cible)
    local uid = numero(data.sender)
    if not Config.Audit.enabled or not Audites[uid] or not Audites[cible]
        or uid == cible or data.accepted ~= true or type(data.weapon) ~= 'number' then return end
    local serie = series[uid]
    if data.component ~= 20 then series[uid] = nil return end
    if not serie or maintenant < serie[#serie].instant then
        serie = {}
        series[uid] = serie
    elseif maintenant - serie[#serie].instant < visee.intervalleMs then return end
    if #serie >= visee.tetes then table.remove(serie, 1) end
    serie[#serie + 1] = { instant = maintenant, cible = cible }
    local duree = maintenant - serie[1].instant
    if #serie < visee.tetes or duree > visee.fenetreMs then return end
    local vues, distinctes = {}, 0
    for _, touche in ipairs(serie) do
        if not vues[touche.cible] then
            vues[touche.cible] = true
            distinctes = distinctes + 1
        end
    end
    if distinctes >= visee.victimes then
        signalerVisee(uid, 'serie-tete', maintenant, { touches = #serie, victimes = distinctes, dureeMs = duree })
    end
end

-- Les deux messages peuvent arriver dans n'importe quel ordre. Une victime
-- ne peut fournir qu'une indication sur sa propre mort validée par gf_core.
local function rapprocher(victime, maintenant)
    local rapport, mort = rapports[victime], morts[victime]
    if not rapport or not mort then return end
    rapports[victime], morts[victime] = nil, nil
    if rapport.tueur == mort.tueur and math.abs(rapport.instant - mort.instant) <= visee.correlationMs then
        signalerVisee(mort.tueur, 'obstacle-signale', maintenant, { origine = 'victime', confirme = false })
    end
end

-- Le client indique le personnage qu'il voyait, jamais un numéro de
-- connexion à croire sur parole. Vérifier également l'occupation actuelle.
local function tireurObserve(reseau)
    local ped = NetworkGetEntityFromNetworkId(reseau)
    if not ped or ped == 0 or not DoesEntityExist(ped) or GetEntityType(ped) ~= 1 then return end
    local route = NetworkGetEntityOwner(ped)
    if route and route > 0 and GetPlayerPed(route) == ped then return route end
end

RegisterNetEvent('gf_audit:obstacle', function(reseau)
    if not Config.Audit.enabled or type(reseau) ~= 'number' or reseau <= 0 or reseau > 65535 or reseau % 1 ~= 0 then return end
    local victime = numero(tonumber(source))
    if not Audites[victime] then return end
    local ok, route = pcall(tireurObserve, reseau)
    if not ok or not route then return end
    local tueur = numero(route)
    if not Audites[tueur] or victime == tueur then return end
    local maintenant = GetGameTimer()
    if not GardeEtat.signalable(Signalements, victime, 'rapport', maintenant, visee.correlationMs) then return end
    rapports[victime] = { tueur = tueur, instant = maintenant }
    rapprocher(victime, maintenant)
end)

local function oublierVisee(uid)
    series[uid], rapports[uid], morts[uid] = nil, nil, nil
    for victime, r in pairs(rapports) do if r.tueur == uid then rapports[victime] = nil end end
    for victime, m in pairs(morts) do if m.tueur == uid then morts[victime] = nil end end
end

local function rejoindre(route, mode)
    local v = GfVisites.lire(route)
    if v then Audites[v.uid] = Config.Audit.modes[mode] and v or nil end
end
AddEventHandler('gf:modeJoined', rejoindre)

AddEventHandler('gf_db:sessionRouverte', function(route, compte, jeton)
    local v = GfVisites.rouvrir(route, compte, jeton)
    if v then rejoindre(route, exports.gf_core:GetMode(route)) end
end)

AddEventHandler('gf:spawned', function(src)
    local uid = numero(src)
    if not uid then return end
    series[uid], rapports[uid], morts[uid] = nil, nil, nil
    AuditVie.apparition(etat, uid, GetGameTimer(), regles)
    AuditPosition.apparition(positions, uid, GetGameTimer(), reglesPosition)
end)

-- Le serveur vient de déplacer ce joueur (téléportation admin).
AddEventHandler('gf:teleported', function(src)
    local uid = numero(src)
    if not uid then return end
    AuditPosition.sautPrevu(positions, uid, GetGameTimer(), reglesPosition)
end)

-- Début ou fin du mode spectateur (mort en Attaque, vue admin).
AddEventHandler('gf:spectating', function(src, actif)
    local uid = numero(src)
    if not uid or type(actif) ~= 'boolean' then return end
    AuditPosition.observateur(positions, uid, actif, GetGameTimer(), reglesPosition)
end)

local function soin(src)
    local uid = numero(src)
    if uid then AuditVie.soinAccorde(etat, uid, GetGameTimer(), regles) end
end
AddEventHandler('gf:armourGranted', soin)
AddEventHandler('gf:healGranted', soin)

AddEventHandler('gf:itemUsed', function(src, stat, quantite, dureeMs)
    local uid = numero(src)
    if uid then AuditVie.objetUtilise(etat, uid, stat, quantite, dureeMs, GetGameTimer(), regles) end
end)

AddEventHandler('gf:hit', function(data)
    if type(data) ~= 'table' then return end
    local cible = numero(data.victim)
    if not cible then return end
    local maintenant = GetGameTimer()
    AuditVie.touche(etat, cible, data.willKill, data.accepted, maintenant)
    observerTouche(data, maintenant, cible)
end)

AddEventHandler('gf:playerKilled', function(victime, tueur, arme, mode, depart)
    local victim, killer = numero(victime), numero(tueur)
    if not victim then return end
    AuditVie.mort(etat, victim)
    series[victim], morts[victim] = nil, nil
    if not Config.Audit.enabled or depart or not Audites[victim] or not Audites[killer] or killer == victim then
        rapports[victim] = nil
        return
    end
    local maintenant = GetGameTimer()
    morts[victim] = { tueur = killer, instant = maintenant }
    rapprocher(victim, maintenant)
end)

local function effacer(uid)
    oublierVisee(uid)
    Audites[uid] = nil
    AuditVie.oublier(etat, uid)
    AuditPosition.oublier(positions, uid)
end

AddEventHandler('gf:modeLeft', function(src)
    local uid = numero(src)
    if uid then effacer(uid) end
end)

GfVisites.auRetrait(function(v)
    effacer(v.uid)
    GardeEtat.oublier(Signalements, v.uid)
end)

AddEventHandler('playerDropped', function() GfVisites.depart(tonumber(source)) end)

-- gf_audit redémarré en cours de partie : reprend les joueurs déjà en match.
for mode, actif in pairs(Config.Audit.modes) do
    if actif then
        for _, src in ipairs(exports.gf_core:GetPlayersInMode(mode)) do rejoindre(src, mode) end
    end
end

-- Les deux audits partagent les mêmes lectures, sans attente entre la mesure
-- et la validation. Le module pur protège déjà l'appel facultatif à IsEntityDead.
local releve = {}
local DEPS_MORT = {
    ped = function() return releve.ped end,
    health = function() return releve.vie end,
    dead = IsEntityDead,
}

local function auditerVie(uid, src, ped, mort, vie)
    local okMesure, armure = pcall(GetPedArmour, ped)
    if not okMesure then return end
    local maintenant = GetGameTimer()
    local anomalies = AuditVie.mesure(etat, uid, vie, armure, mort, maintenant, regles)
    for _, anomalie in ipairs(anomalies) do
        local cle = anomalie.type .. ':' .. (anomalie.stat or '')
        local ecrire, ignores = GardeEtat.signalable(Signalements, uid, cle, maintenant, Config.Audit.signalementVieMs)
        if ecrire then
            anomalie.src, anomalie.ignores = src, ignores
            TriggerEvent('gf:anomalie', anomalie)
            print(('[gf_audit] anomalie %s UID %s (%d autres)'):format(anomalie.type, uid, ignores))
        end
    end
end

-- Position vue par le serveur. Dans un véhicule, GetEntityCoords(ped) rend déjà
-- la position du véhicule, qui dépend du réseau de son propriétaire.
local function lireReleve(src, ped, mort)
    local pos = GetEntityCoords(ped)
    local vehicule = GetVehiclePedIsIn(ped, false)
    local silence = GetPlayerLastMsg(src)
    if vehicule ~= 0 then
        local proprietaire = NetworkGetEntityOwner(vehicule)
        if proprietaire > 0 and proprietaire ~= src then
            silence = math.max(silence, GetPlayerLastMsg(proprietaire))
        end
    end
    releve.x, releve.y, releve.z = pos.x, pos.y, pos.z
    releve.vehicule, releve.mort, releve.silenceMs = vehicule ~= 0, mort, silence
end

local function auditerPosition(uid, src, ped, mort)
    local maintenant = GetGameTimer()
    local ok, erreur = pcall(lireReleve, src, ped, mort)
    if not ok then
        if GardeEtat.signalable(Signalements, uid, 'lecture', maintenant, reglesPosition.signalementMs) then
            print(('[gf_audit] position illisible UID %s : %s'):format(uid, tostring(erreur)))
        end
        return
    end

    local anomalie = AuditPosition.mesure(positions, uid, releve, maintenant, reglesPosition)
    if not anomalie then return end
    local signaler, ignores = GardeEtat.signalable(
        Signalements, uid, anomalie.type, maintenant, reglesPosition.signalementMs)
    if not signaler then return end

    anomalie.src, anomalie.ignores = src, ignores
    TriggerEvent('gf:anomalie', anomalie)
    print(('[gf_audit] anomalie %s UID %s : %.0f m en %d ms (permis %.0f m, %s)'):format(
        anomalie.type, uid, anomalie.distance, anomalie.dureeMs, anomalie.permis,
        anomalie.vehicule and 'véhicule' or 'à pied'))
end

CreateThread(function()
    while true do
        Wait(Config.Audit.intervalleMs)
        if Config.Audit.enabled and GetResourceState('gf_db') == 'started' then
            for uid, v in pairs(Audites) do
                local src = v.route
                local okPed, ped
                if v.presente() then okPed, ped = pcall(GetPlayerPed, src) end
                if okPed and ped and ped ~= 0 then
                    local okVie, vie = pcall(GetEntityHealth, ped)
                    releve.ped, releve.vie = ped, okVie and vie or nil
                    local mort = Validation.mortConfirmee(src, DEPS_MORT)
                    if okVie then auditerVie(uid, src, ped, mort, vie) end
                    -- Une lecture de vie en échec ne prouve pas que le joueur
                    -- est vivant. Une mort déjà confirmée reste utilisable.
                    if reglesPosition.enabled and (okVie or mort) then auditerPosition(uid, src, ped, mort) end
                end
            end
        end
    end
end)
