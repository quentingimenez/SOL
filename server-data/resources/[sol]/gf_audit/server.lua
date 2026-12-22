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

-- Joueurs audités : [src] = true. Tenue par les événements de gf_core, pour ne
-- demander aucun mode par export dans la boucle.
local Audites = {}
local series, rapports, morts = {}, {}, {}
local visee = Config.Audit.visee

local function signalerVisee(src, motif, maintenant, detail)
    if not GardeEtat.signalable(Signalements, src, motif, maintenant, visee.signalementMs) then return end
    detail.src, detail.type = src, motif
    TriggerEvent('gf:anomalie', detail)
    print(('[gf_audit] anomalie %s joueur %d'):format(motif, src))
end

-- Une seule observation par rafale très courte (plombs et cibles multiples).
-- Une touche au corps interrompt la série. Les refus ne comptent jamais.
local function observerTouche(data, maintenant)
    local src, cible = data.sender, data.victim
    if not Config.Audit.enabled or not Audites[src] or not Audites[cible]
        or src == cible or data.accepted ~= true or type(data.weapon) ~= 'number' then return end
    local serie = series[src]
    if data.component ~= 20 then series[src] = nil return end
    if not serie or maintenant < serie[#serie].instant then
        serie = {}
        series[src] = serie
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
        signalerVisee(src, 'serie-tete', maintenant, { touches = #serie, victimes = distinctes, dureeMs = duree })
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

RegisterNetEvent('gf_audit:obstacle', function(tueur)
    local victime = tonumber(source)
    if not Config.Audit.enabled or not Audites[victime] or type(tueur) ~= 'number'
        or not Audites[tueur] or victime == tueur then return end
    local maintenant = GetGameTimer()
    if not GardeEtat.signalable(Signalements, victime, 'rapport', maintenant, visee.correlationMs) then return end
    rapports[victime] = { tueur = tueur, instant = maintenant }
    rapprocher(victime, maintenant)
end)

local function oublierVisee(src)
    series[src], rapports[src], morts[src] = nil, nil, nil
    for victime, r in pairs(rapports) do if r.tueur == src then rapports[victime] = nil end end
    for victime, m in pairs(morts) do if m.tueur == src then morts[victime] = nil end end
end

AddEventHandler('gf:modeJoined', function(src, mode)
    -- nil hors des modes audités : la boucle ne parcourt que les joueurs en match.
    Audites[src] = Config.Audit.modes[mode] and true or nil
end)

AddEventHandler('gf:spawned', function(src)
    series[src], rapports[src], morts[src] = nil, nil, nil
    AuditVie.apparition(etat, src, GetGameTimer(), regles)
    AuditPosition.apparition(positions, src, GetGameTimer(), reglesPosition)
end)

-- Le serveur vient de déplacer ce joueur (téléportation admin).
AddEventHandler('gf:teleported', function(src)
    if type(src) ~= 'number' then return end
    AuditPosition.sautPrevu(positions, src, GetGameTimer(), reglesPosition)
end)

-- Début ou fin du mode spectateur (mort en Attaque, vue admin).
AddEventHandler('gf:spectating', function(src, actif)
    if type(src) ~= 'number' or type(actif) ~= 'boolean' then return end
    AuditPosition.observateur(positions, src, actif, GetGameTimer(), reglesPosition)
end)

AddEventHandler('gf:armourGranted', function(src)
    AuditVie.soinAccorde(etat, src, GetGameTimer(), regles)
end)

AddEventHandler('gf:healGranted', function(src)
    AuditVie.soinAccorde(etat, src, GetGameTimer(), regles)
end)

AddEventHandler('gf:itemUsed', function(src, stat, quantite, dureeMs)
    AuditVie.objetUtilise(etat, src, stat, quantite, dureeMs, GetGameTimer(), regles)
end)

AddEventHandler('gf:hit', function(data)
    if type(data) ~= 'table' or type(data.victim) ~= 'number' then return end
    local maintenant = GetGameTimer()
    AuditVie.touche(etat, data.victim, data.willKill, data.accepted, maintenant)
    observerTouche(data, maintenant)
end)

AddEventHandler('gf:playerKilled', function(victim, killer, arme, mode, depart)
    if type(victim) ~= 'number' then return end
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

AddEventHandler('gf:modeLeft', function(src)
    oublierVisee(src)
    Audites[src] = nil
    AuditVie.oublier(etat, src)
    AuditPosition.oublier(positions, src)
end)

AddEventHandler('playerDropped', function()
    local src = tonumber(source)
    if not src then return end
    oublierVisee(src)
    Audites[src] = nil
    AuditVie.oublier(etat, src)
    AuditPosition.oublier(positions, src)
    GardeEtat.oublier(Signalements, src)
end)

-- gf_audit redémarré en cours de partie : reprend les joueurs déjà en match.
for mode, actif in pairs(Config.Audit.modes) do
    if actif then
        for _, src in ipairs(exports.gf_core:GetPlayersInMode(mode)) do Audites[src] = true end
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

local function auditerVie(src, ped, mort, vie)
    local okMesure, armure = pcall(GetPedArmour, ped)
    if not okMesure then return end
    local maintenant = GetGameTimer()
    local anomalies = AuditVie.mesure(etat, src, vie, armure, mort, maintenant, regles)
    for _, anomalie in ipairs(anomalies) do
        local cle = anomalie.type .. ':' .. (anomalie.stat or '')
        local ecrire, ignores = GardeEtat.signalable(Signalements, src, cle, maintenant, Config.Audit.signalementVieMs)
        if ecrire then
            anomalie.src, anomalie.ignores = src, ignores
            TriggerEvent('gf:anomalie', anomalie)
            print(('[gf_audit] anomalie %s joueur %d (%d autres)'):format(anomalie.type, src, ignores))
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

local function auditerPosition(src, ped, mort)
    local maintenant = GetGameTimer()
    local ok, erreur = pcall(lireReleve, src, ped, mort)
    if not ok then
        if GardeEtat.signalable(Signalements, src, 'lecture', maintenant, reglesPosition.signalementMs) then
            print(('[gf_audit] position illisible joueur %d : %s'):format(src, tostring(erreur)))
        end
        return
    end

    local anomalie = AuditPosition.mesure(positions, src, releve, maintenant, reglesPosition)
    if not anomalie then return end
    local signaler, ignores = GardeEtat.signalable(
        Signalements, src, anomalie.type, maintenant, reglesPosition.signalementMs)
    if not signaler then return end

    anomalie.src, anomalie.ignores = src, ignores
    TriggerEvent('gf:anomalie', anomalie)
    print(('[gf_audit] anomalie %s joueur %d : %.0f m en %d ms (permis %.0f m, %s)'):format(
        anomalie.type, src, anomalie.distance, anomalie.dureeMs, anomalie.permis,
        anomalie.vehicule and 'véhicule' or 'à pied'))
end

CreateThread(function()
    while true do
        Wait(Config.Audit.intervalleMs)
        if Config.Audit.enabled then
            for src in pairs(Audites) do
                local okPed, ped = pcall(GetPlayerPed, src)
                if okPed and ped and ped ~= 0 then
                    local okVie, vie = pcall(GetEntityHealth, ped)
                    releve.ped, releve.vie = ped, okVie and vie or nil
                    local mort = Validation.mortConfirmee(src, DEPS_MORT)
                    if okVie then auditerVie(src, ped, mort, vie) end
                    -- Une lecture de vie en échec ne prouve pas que le joueur
                    -- est vivant. Une mort déjà confirmée reste utilisable.
                    if reglesPosition.enabled and (okVie or mort) then auditerPosition(src, ped, mort) end
                end
            end
        end
    end
end)
