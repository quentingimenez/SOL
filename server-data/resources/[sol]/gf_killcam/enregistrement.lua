-- gf_killcam, cycle de capture local. L'anneau vit dans la page NUI.
-- Un changement de mode relance la capture. L'arrêt laisse le dernier clip
-- accessible si la demande serveur suit immédiatement la mort du tireur.

-- ------------------------------------------------------------------- Init

-- Envoie à la page la configuration de capture (résolution, débit, anneau).
-- Appelée au chargement et sur killcamReady : la page peut charger après ce
-- fichier et a alors besoin des valeurs à nouveau.
local function envoyerInit()
    local video = Config.Video
    SendNUIMessage({
        action = 'init',
        config = {
            width = video.Width,
            height = video.Height,
            fps = video.Fps,
            bitrate = video.Bitrate,
            ringMs = video.RingMs,
            maxClipBytes = video.MaxClipBytes,
        },
    })
end

envoyerInit()

-- Un mode actif possède son propre anneau. Hors capture, aucune horloge
-- à surveiller et aucun état à reconstruire entre deux passages.
local modeCapture

-- La page vient de (re)charger : un start déjà envoyé est perdu, la boucle
-- reprend donc depuis le début.
RegisterNUICallback('killcamReady', function(_, cb)
    envoyerInit()
    modeCapture = nil
    cb({ ok = true })
end)

-- ------------------------------------------------------------------- Horloge

-- Horloge client au moment de la demande d'heure, nil si aucune demande
-- n'attend de réponse. Sert à corriger l'heure de la moitié de l'aller-retour.
local heureDemandee = nil
local uidPublic, referenceHeure = nil, 0

local function envoyerIdentite()
    SendNUIMessage({ action = 'identite', nom = GetPlayerName(PlayerId()), id = uidPublic })
end

-- Demande l'heure du serveur : la réponse arrive par gf_killcam:heure.
local function demanderHeure()
    local maintenant = GetGameTimer()
    -- Une reprise très rapide peut encore recevoir la première réponse.
    if heureDemandee and maintenant >= heureDemandee and maintenant - heureDemandee < 5000 then return end
    heureDemandee = maintenant
    referenceHeure = referenceHeure % 2147483647 + 1
    TriggerServerEvent('gf_killcam:heure', referenceHeure)
end

-- Réponse du serveur (heure UTC en millisecondes) : ignorée si elle n'est pas
-- un nombre fini strictement positif, ou si aucune demande n'est en attente.
RegisterNetEvent('gf_killcam:heure', function(epochMs, uid, reference)
    if tonumber(source) ~= 65535 or reference ~= referenceHeure then return end
    if type(uid) ~= 'number' or not math.tointeger(uid) or uid < 1 or uid > 4294967295 then return end
    if type(epochMs) ~= 'number' or epochMs ~= epochMs or epochMs <= 0 or epochMs == math.huge then return end
    if heureDemandee == nil then return end
    uidPublic = uid
    envoyerIdentite()
    local rtt = GetGameTimer() - heureDemandee
    SendNUIMessage({ action = 'horloge', epochMs = epochMs + math.floor(rtt / 2) })
    heureDemandee = nil
end)

-- ------------------------------------------------------------- Relais du HUD

-- Chaque message déjà envoyé par gf_ui à sa page part aussi dans la capture :
-- la page de la killcam redessine le HUD dans l'image vidéo.
AddEventHandler('gf_ui:hudMessage', function(msg)
    if Config.Video.Enabled == true and type(msg) == 'table' then
        SendNUIMessage({ action = 'hud', message = msg })
    end
end)

-- ------------------------------------------------------- Préférence du joueur

-- Le joueur peut couper la killcam dans les Paramètres du lobby (préférence
-- « killcam » de gf_ui). Le serveur doit le savoir : c'est lui qui annonce le
-- clip et qui fait attendre la réapparition. Il part de la killcam active : seul
-- un choix contraire est envoyé au chargement, puis chaque changement.
local function transmettrePreference(prefs)
    if type(prefs) ~= 'table' or type(prefs.killcam) ~= 'boolean' then return end
    TriggerServerEvent('gf_killcam:preference', prefs.killcam)
end

AddEventHandler('gf_ui:prefsChanged', transmettrePreference)

do
    local ok, prefs = pcall(function() return exports.gf_ui:GetPrefs() end)
    if ok and type(prefs) == 'table' and prefs.killcam == false then
        transmettrePreference(prefs)
    end
end

-- -------------------------------------------------------------- Enregistrement

-- Capture autorisée : ressource active, mode reconnu, joueur en vie. Le ped doit
-- exister (0 signifie « pas encore créé »).
local function peutCapturer(mode)
    if not Config.Enabled then return false end
    if type(mode) ~= 'string' or Config.Modes[mode] ~= true then return false end
    local ped = PlayerPedId()
    if ped == 0 or IsEntityDead(ped) then return false end
    return true
end

-- Avant chaque start : identité du joueur, état du HUD gf_ui et heure serveur.
-- La page dispose ainsi de tout ce qu'il faut pour dessiner l'image dès le
-- premier instant de la capture.
local function preparerCapture()
    envoyerIdentite()

    local ok, etat = pcall(function() return exports.gf_ui:GetHudState() end)
    if not ok or type(etat) ~= 'table' then etat = {} end
    SendNUIMessage({ action = 'hudEtat', etat = etat })

    demanderHeure()
end

-- Prochaine demande périodique d'heure (nil quand la capture est arrêtée).
-- Un start la planifie à maintenant + ClockMs : preparerCapture a déjà demandé
-- l'heure, il ne faut pas doubler la demande au démarrage.
local prochaineHeure = nil

CreateThread(function()
    while true do
        local mode = LocalPlayer.state.gf_mode
        if Config.Video.Enabled ~= true or not peutCapturer(mode) then mode = nil end
        local maintenant = mode and GetGameTimer()
        if mode ~= modeCapture then
            if modeCapture then SendNUIMessage({ action = 'stop' }) end
            modeCapture = mode
            if mode then
                preparerCapture()
                SendNUIMessage({ action = 'start' })
                prochaineHeure = maintenant + Config.Video.ClockMs
            else
                prochaineHeure = nil
            end
        elseif mode and maintenant >= prochaineHeure then
            -- La capture dure : on rafraîchit l'heure sans repasser par un start.
            demanderHeure()
            prochaineHeure = maintenant + Config.Video.ClockMs
        end

        Wait(500)
    end
end)
