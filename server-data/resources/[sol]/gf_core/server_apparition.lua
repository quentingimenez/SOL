-- =============================================================================
--  gf_core - APPARITION RATÉE CÔTÉ SERVEUR
--
--  apparition.lua fournit la règle pure ; ce fichier tient le suivi des joueurs,
--  lit leur position par les natives et expose le tout à server.lua
--  (GfApparition).
-- =============================================================================

local Apparition, Joueurs = _G.Apparition, _G.GfJoueurs
local suivis, rappels, lectures = {}, {}, {}

local M = {}

function M.ordonner(uid, ordre)
    Apparition.ordonner(suivis, uid, ordre)
end

function M.actualiser(uid, champs)
    Apparition.actualiser(suivis, uid, champs)
end

-- Un zéro reçu avant la première lecture périodique peut encore concerner
-- l'ancienne carte. Retenir la position au moment précis de la fermeture.
local function position(ped)
    if not ped or ped == 0 then return end
    local ok, pos = pcall(GetEntityCoords, ped)
    if ok and (type(pos) == 'table' or type(pos) == 'vector3') then return pos end
end

local function lireSante(ped)
    if not ped or ped == 0 then return end
    local ok, sante = pcall(GetEntityHealth, ped)
    if ok and type(sante) == 'number' and sante >= 0 and sante < math.huge then return sante end
end

function M.origine(src)
    local ped = GetPlayerPed(src)
    local pos = position(ped)
    return { ped = ped, sante = lireSante(ped), position = pos and { x = pos.x, y = pos.y, z = pos.z } }
end

-- Le client pose le personnage sur le sol après la téléportation. La
-- différence d'altitude avec le point saisi n'est donc pas un déplacement.
local function distanceAuPoint(ordre, pos)
    if not ordre or not pos then return end
    return Validation.distance(ordre, { x = pos.x, y = pos.y, z = ordre.z })
end

-- Le remplacement du personnage, son déplacement vers le nouveau point ou
-- une touche autorisée après l'apparition établissent la nouvelle vie.
function M.reconnaitre(uid, src, vie, touche)
    if not vie or vie.mort or not vie.rotation or not src then return end
    local avant, ped = vie.rotation, GetPlayerPed(src)
    if not ped or ped == 0 then return end
    local remplace = avant.ped and avant.ped ~= 0 and avant.ped ~= ped
    if not touche and not remplace then
        local suivi = suivis[uid]
        local pos = position(ped)
        local distance = suivi and distanceAuPoint(suivi.ordre, pos)
        -- Le rayon large du rappel client ne prouve pas une téléportation.
        -- Exiger une arrivée près du point et un déplacement vers celui-ci.
        if not distance then return end
        local initiale = distanceAuPoint(suivi.ordre, avant.position)
        local deplace = distance <= 5 and initiale and initiale - distance >= 1
        if not deplace then
            local sante = lireSante(ped)
            if not sante or sante == 0 then
                avant.proche, avant.arrivee = nil, nil
                return
            end
            -- Le joueur peut déjà repartir à pied avant la fin du délai.
            -- Conserver la proximité observée sur ce personnage vivant.
            -- Un pas de quelques centimètres pendant le fondu ne suffit pas.
            if distance <= 1 then
                avant.proche = true
                if initiale and initiale - distance >= 0.1 and distance <= 0.05 then avant.arrivee = true end
            end
            local age = GetGameTimer() - vie.depuis
            local soigne = avant.proche and avant.sante and sante > avant.sante
            -- Le client attend jusqu'à une seconde pour le fondu de sortie.
            -- À point identique, attendre aussi la fin de la livraison.
            if not (soigne or (avant.arrivee and age >= 1000) or (avant.proche and age >= 3000)) then return end
        end
    end
    vie.ped, vie.rotation, vie.annonceDue = ped, nil, nil
end

function M.observer(uid)
    local src = Joueurs.route(uid)
    if not src then return end
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then return end
    Apparition.observer(suivis, uid, position(ped), Config.SpawnConfirmDistance)
end

-- Une ancienne minuterie ne doit jamais lever la protection d'une
-- apparition plus récente, même après un retour immédiat au lobby.
function M.suivre(uid, enCours, vie)
    local present = Joueurs.continuite(uid)
    enCours[uid], rappels[uid], lectures[uid] = vie, nil, nil
    -- Le joueur peut déjà avoir quitté le point lors du rappel à trois
    -- secondes. Vérifier aussi la livraison sans dépendre de DeathWatch.
    if vie.rotation then
        local function verifier()
            if enCours[uid] ~= vie or vie.mort or not vie.rotation or not present() then return end
            M.reconnaitre(uid, Joueurs.route(uid), vie)
            if vie.rotation then SetTimeout(250, verifier) end
        end
        SetTimeout(250, verifier)
    end
    SetTimeout(3000, function()
        if enCours[uid] ~= vie then return end
        enCours[uid] = nil
        if present() then
            M.observer(uid)
            if vie.rotation then M.reconnaitre(uid, Joueurs.route(uid), vie) end
        end
    end)
end

-- Une annonce exige parfois une deuxième lecture de la santé. Une coupure
-- peut survenir avant cette lecture ou entre cette lecture et le retour.
local function differer(file, uid, ms, action)
    local rappel = { presente = Joueurs.garde(uid) }
    file[uid] = rappel
    function rappel.agir()
        if not rappel.pret or file[uid] ~= rappel or not rappel.presente() then return end
        file[uid] = nil
        action()
    end
    SetTimeout(ms, function()
        rappel.pret = true
        rappel.agir()
    end)
end

function M.confirmer(uid, ms, action)
    differer(lectures, uid, ms, action)
end

function M.rappelLobby(uid, ms, courantes, modes, apparaitre)
    local vie = courantes[uid]
    if not vie then return end
    differer(rappels, uid, ms, function()
        local src = Joueurs.route(uid)
        if src and courantes[uid] == vie and modes[uid] == 'lobby' then apparaitre(src) end
    end)
end

AddEventHandler('gf_db:sessionRouverte', function(src, compte, jeton)
    local id, visite, uid = GfRoles.compteDe(src)
    -- Une première apparition peut être suspendue. La lecture de santé
    -- existe alors déjà, même sans ordre d'apparition antérieur.
    if not uid or id ~= compte or visite ~= jeton or Joueurs.route(uid) ~= src then return end
    for _, file in ipairs({lectures, rappels}) do
        local rappel = file[uid]
        if rappel then
            rappel.presente = Joueurs.garde(uid)
            -- Laisser les modes recevoir le même jeton avant toute mort imbriquée.
            SetTimeout(0, rappel.agir)
        end
    end
end)

function M.combat(uid)
    -- Une touche autorisée prouve que les deux personnages ont participé,
    -- même si leur position était illisible à la première observation.
    if suivis[uid] then suivis[uid].vue = true end
end

function M.rejeu(uid, protege)
    local src = Joueurs.route(uid)
    if not src then return end
    local ped = GetPlayerPed(src)
    if ped and ped ~= 0 and (lireSante(ped) or 0) <= 0 then return end
    M.observer(uid)
    return Apparition.rejeu(suivis, uid, protege)
end

-- Une arrivée ou une rotation peut attendre le casier. Le client ne doit
-- alors plus rejouer l'ancien ordre. La preuve du premier envoi est durable
-- pour cette visite, même si sa prochaine position est encore inconnue.
function M.invalider(uid)
    if suivis[uid] then suivis[uid].ordre = nil end
    rappels[uid], lectures[uid] = nil, nil
end

function M.oublier(uid)
    suivis[uid], rappels[uid], lectures[uid] = nil, nil, nil
end

_G.GfApparition = M
