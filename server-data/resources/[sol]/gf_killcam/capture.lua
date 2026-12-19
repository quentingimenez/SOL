-- =============================================================================
--  gf_killcam - CAPTURE (client)
--  Le tueur : la page NUI encode l'anneau des dernières secondes ; le client
--  envoie le clip rendu au serveur, morceau par morceau.
--  La victime (ou un admin) : le client rassemble les morceaux relayés par le
--  serveur, puis confie le clip complet à la page pour lecture. La victime voit
--  d'abord un écran d'attente, puis regarde le clip : le visionnage (viewing)
--  garde sa réapparition ouverte. Le corps n'est pas gelé ici : gf_redzone le gèle
--  au moment où il devient invisible.
--  Le serveur décide des destinataires, des fins d'attente et du débit d'envoi ;
--  les délais de l'écran (attente, battement) sont ceux de ce fichier et de config.lua.
-- =============================================================================

-- Tickets reçus et non encore rendus : ticket -> { echeance (horloge client), debit
-- (octets par seconde de l'envoi) }. Un ticket absent ou expiré ne produit aucun envoi.
local Attente = {}
-- Longueur maximale d'un identifiant de ticket ou de clip (contrat réseau).
local IDENTIFIANT_MAX = 48
-- Débit de repli, quand le serveur n'annonce pas un débit valable : la limite par défaut de
-- FXServer (150 fragments par seconde), calculée comme le serveur le fait.
local DEBIT_REPLI = GFKillcamDebit.sur(150, Config.Video.UploadBps)

-- Jeton de l'affichage en cours : une fermeture ou un nouvel affichage invalide
-- les minuteries précédentes.
local session = 0
-- Rassemblement des morceaux reçus (victime ou admin), un clip à la fois.
local assemblage = GFKillcamParts.assembleur({
    delaiMs = 15000,
    maxParts = Config.Video.MaxParts,
    partChars = Config.Video.PartChars,
})

-- Vrai si la valeur est un identifiant de ticket ou de clip valide.
local function identifiantValide(valeur)
    return type(valeur) == 'string' and #valeur >= 1 and #valeur <= IDENTIFIANT_MAX
        and valeur:find('^[%w%-]+$') ~= nil
end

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
            maxClipChars = video.MaxClipChars,
        },
    })
end

envoyerInit()

-- État précédent de la capture : nil tant que la première comparaison n'a pas
-- eu lieu. On n'envoie un ordre à la page qu'au changement d'état.
local etatPrecedent = nil

-- La page vient de (re)charger : un start déjà envoyé est perdu, la boucle
-- reprend donc depuis le début.
RegisterNUICallback('killcamReady', function(_, cb)
    envoyerInit()
    etatPrecedent = nil
    cb({ ok = true })
end)

-- ------------------------------------------------------------------- Horloge

-- Horloge client au moment de la demande d'heure, nil si aucune demande
-- n'attend de réponse. Sert à corriger l'heure de la moitié de l'aller-retour.
local heureDemandee = nil

-- Demande l'heure du serveur : la réponse arrive par gf_killcam:heure.
local function demanderHeure()
    heureDemandee = GetGameTimer()
    TriggerServerEvent('gf_killcam:heure')
end

-- Réponse du serveur (heure UTC en millisecondes) : ignorée si elle n'est pas
-- un nombre fini strictement positif, ou si aucune demande n'est en attente.
RegisterNetEvent('gf_killcam:heure', function(epochMs)
    if type(epochMs) ~= 'number' or epochMs ~= epochMs or epochMs <= 0 or epochMs == math.huge then return end
    if heureDemandee == nil then return end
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
local function peutCapturer()
    if not Config.Enabled then return false end
    local mode = LocalPlayer.state.gf_mode
    if type(mode) ~= 'string' or Config.Modes[mode] ~= true then return false end
    local ped = PlayerPedId()
    if ped == 0 or IsEntityDead(ped) then return false end
    return true
end

-- Avant chaque start : identité du joueur, état du HUD gf_ui et heure serveur.
-- La page dispose ainsi de tout ce qu'il faut pour dessiner l'image dès le
-- premier instant de la capture.
local function preparerCapture()
    SendNUIMessage({
        action = 'identite',
        nom = GetPlayerName(PlayerId()),
        id = GetPlayerServerId(PlayerId()),
    })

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
        local maintenant = GetGameTimer()
        local mode = LocalPlayer.state.gf_mode
        local autorise = Config.Video.Enabled == true and peutCapturer()

        local precedent = etatPrecedent
        etatPrecedent = { autorise = autorise, mode = mode }

        if precedent == nil then
            -- Premier passage : on aligne la capture sur l'état courant, sans
            -- envoyer d'arrêt à une page qui vient de charger.
            if autorise then
                preparerCapture()
                SendNUIMessage({ action = 'start' })
                prochaineHeure = maintenant + Config.Video.ClockMs
            end
        elseif autorise and not precedent.autorise then
            preparerCapture()
            SendNUIMessage({ action = 'start' })
            prochaineHeure = maintenant + Config.Video.ClockMs
        elseif not autorise and precedent.autorise then
            SendNUIMessage({ action = 'stop' })
            prochaineHeure = nil
        elseif autorise and precedent.autorise and precedent.mode ~= mode then
            -- Deux modes actifs ne partagent pas le même anneau : on le vide,
            -- et le nouveau start redemande aussitôt l'heure du serveur.
            SendNUIMessage({ action = 'stop' })
            preparerCapture()
            SendNUIMessage({ action = 'start' })
            prochaineHeure = maintenant + Config.Video.ClockMs
        elseif autorise and prochaineHeure ~= nil and maintenant >= prochaineHeure then
            -- La capture dure : on rafraîchit l'heure sans repasser par un start.
            demanderHeure()
            prochaineHeure = maintenant + Config.Video.ClockMs
        end

        Wait(500)
    end
end)

-- -------------------------------------------------------------- Clip demandé

-- Débit d'envoi du ticket : le débit annoncé par le serveur s'il est un entier entre 1 et
-- Config.Video.UploadBps, sinon le débit de repli. Un débit annoncé très bas est suivi tel
-- quel (jamais plus vite que l'annonce) : le clip qui ne tient pas dans WaitMs n'est pas envoyé.
local function debitDuTicket(bps)
    if type(bps) == 'number' and math.tointeger(bps) ~= nil
        and bps >= 1 and bps <= Config.Video.UploadBps then
        return math.tointeger(bps)
    end
    return DEBIT_REPLI
end

-- Le serveur demande au tueur le clip des dernières secondes : le ticket est
-- mémorisé avec son échéance et son débit, le clip revient par la page (killcamClip).
RegisterNetEvent('gf_killcam:clipRequest', function(ticket, durationMs, bps)
    if not identifiantValide(ticket) then return end

    local maintenant = GetGameTimer()
    -- Les tickets expirés sont retirés à chaque demande : la table reste bornée.
    for ancien, attente in pairs(Attente) do
        if maintenant > attente.echeance then Attente[ancien] = nil end
    end
    Attente[ticket] = { echeance = maintenant + Config.Video.WaitMs, debit = debitDuTicket(bps) }
    SendNUIMessage({ action = 'clip', ticket = ticket, durationMs = durationMs })
end)

-- ------------------------------------------------------------ Envoi au serveur

-- Découpe le clip rendu par la page en morceaux, ou nil s'il est invalide ou trop gros.
local function decouper(segments)
    local clip = type(segments) == 'table' and segments[1] or nil
    if type(clip) ~= 'string' or #clip > Config.Video.MaxClipChars then return nil end
    local morceaux = GFKillcamParts.split(clip, Config.Video.PartChars)
    if morceaux == nil or #morceaux > Config.Video.MaxParts then return nil end
    return morceaux
end

-- Durée d'envoi d'un clip au débit du ticket, pause du dernier morceau comprise : pour
-- chaque morceau, son temps de transfert (GFKillcamDebit.dureeMs) plus 50 ms de marge.
local function dureeEnvoiMs(morceaux, debit)
    local total = 0
    for _, data in ipairs(morceaux) do
        total = total + GFKillcamDebit.dureeMs(#data, debit) + 50
    end
    return total
end

-- File d'envoi : un clip à la fois, dans l'ordre des demandes. Chaque entrée porte
-- son ticket, ses morceaux, son débit et son échéance (celle de Attente, horloge client).
local fileEnvoi = {}
-- Vrai tant qu'un clip est en cours d'envoi, pause finale comprise.
local envoiEnCours = false

local demarrerProchain

-- Envoie le morceau `index` du clip. Après sa pause : le morceau suivant, ou, pour le
-- dernier, la fin du clip et le démarrage du clip suivant de la file.
local function envoyerMorceau(clip, index)
    local data = clip.morceaux[index]
    TriggerLatentServerEvent('gf_killcam:clipPart', clip.debit, clip.ticket, index, #clip.morceaux, data)
    SetTimeout(GFKillcamDebit.dureeMs(#data, clip.debit) + 50, function()
        if index < #clip.morceaux then
            envoyerMorceau(clip, index + 1)
        else
            envoiEnCours = false
            demarrerProchain()
        end
    end)
end

-- Prend le clip suivant de la file. Un clip qui ne peut plus être envoyé entier avant
-- son échéance n'est pas envoyé : le serveur est prévenu, et on passe au suivant.
demarrerProchain = function()
    while not envoiEnCours and #fileEnvoi > 0 do
        local clip = table.remove(fileEnvoi, 1)
        if GetGameTimer() + dureeEnvoiMs(clip.morceaux, clip.debit) > clip.echeance then
            TriggerServerEvent('gf_killcam:clipFailed', clip.ticket)
        else
            envoiEnCours = true
            envoyerMorceau(clip, 1)
        end
    end
end

-- ---------------------------------------------------------------- Clip rendu

-- La page rend le clip, ou annonce son échec. La réponse du callback part
-- toujours en premier : la page ne doit jamais attendre.
RegisterNUICallback('killcamClip', function(body, cb)
    cb({ ok = true })
    if type(body) ~= 'table' or not identifiantValide(body.ticket) then return end

    local ticket = body.ticket
    local attente = Attente[ticket]
    if attente == nil then return end
    -- Le ticket est consommé dans tous les cas : un échec de la page ne laisse
    -- pas d'entrée morte, et il ne peut pas être rejoué.
    Attente[ticket] = nil
    -- Réponse trop tardive : le serveur a déjà abandonné le ticket de son côté.
    if GetGameTimer() > attente.echeance then return end

    local morceaux = body.ok == true and decouper(body.segments) or nil
    if morceaux == nil then
        TriggerServerEvent('gf_killcam:clipFailed', ticket)
        return
    end
    -- Le clip rejoint la file : il ne part qu'une fois le précédent entièrement envoyé.
    fileEnvoi[#fileEnvoi + 1] = { ticket = ticket, morceaux = morceaux, debit = attente.debit, echeance = attente.echeance }
    demarrerProchain()
end)

-- ------------------------------------------------------------------- Lecture

-- Calque NUI : la killcam empile son nom pendant l'affichage, comme les menus
-- du dépôt, pour que gf_ui sache qui détient le focus.
local CALQUE = GetCurrentResourceName()

-- Le calque n'est empilé qu'une fois par affichage : pop sans push laisserait la
-- pile gf_ui déséquilibrée.
local calquePose = false

local function pousserCalque()
    if calquePose then return end
    calquePose = true
    pcall(function() exports.gf_ui:PushLayer(CALQUE) end)
end

local function retirerCalque()
    if not calquePose then return end
    calquePose = false
    pcall(function() exports.gf_ui:PopLayer(CALQUE) end)
end

-- ------------------------------------------------------------ Écran d'attente

-- Ticket annoncé par gf_killcam:pending, écran d'attente affiché (nil : aucun). La
-- victime est morte : cet écran n'a ni focus NUI ni calque.
local attenteId = nil
-- Jeton de la minuterie d'attente : une minuterie périmée ne fait rien.
local attenteJeton = 0
-- Marge après WaitMs : l'écran se ferme au plus tard à WaitMs + 3 s si aucun clip n'arrive.
local MARGE_ATTENTE_MS = 3000

-- Quitte l'attente sans message : le lecteur ou la liste prend l'écran.
local function quitterAttente()
    attenteId = nil
    attenteJeton = attenteJeton + 1
end

-- Ferme l'écran d'attente. Rien à rendre côté focus : il n'en a jamais pris.
local function fermerAttente()
    if attenteId == nil then return end
    assemblage:abandonner(attenteId)
    quitterAttente()
    SendNUIMessage({ action = 'close' })
end

-- Le serveur annonce le clip du kill : l'écran d'attente remplace le vide pendant le
-- transfert. Ignoré pendant une lecture ou une liste admin, qui ont déjà l'écran.
RegisterNetEvent('gf_killcam:pending', function(id, killerName)
    if not identifiantValide(id) or calquePose then return end
    attenteJeton = attenteJeton + 1
    local jeton = attenteJeton
    attenteId = id
    SendNUIMessage({
        action = 'pending',
        id = id,
        killerName = type(killerName) == 'string' and killerName or '?',
    })
    SetTimeout(Config.Video.WaitMs + MARGE_ATTENTE_MS, function()
        if attenteJeton == jeton then fermerAttente() end
    end)
end)

-- ------------------------------------------------------------- Visionnage victime

-- Clip que la victime regarde et visionnage ouvert (nil : aucun). Le serveur garde la
-- fin de l'attente de réapparition tant que ce visionnage dure.
local vueId = nil
-- Intervalle entre deux viewing(true), en millisecondes.
local BATTEMENT_VUE_MS = 1000

-- Fin du visionnage : le serveur est prévenu, la victime peut réapparaître.
local function arreterVue()
    if vueId == nil then return end
    TriggerServerEvent('gf_killcam:viewing', vueId, false)
    vueId = nil
end

-- Envoie viewing(id, true), puis le répète toutes les BATTEMENT_VUE_MS tant que
-- la lecture de ce jeton est ouverte et que le visionnage n'a pas été arrêté.
local function battementVue(jeton)
    if session ~= jeton or vueId == nil then return end
    TriggerServerEvent('gf_killcam:viewing', vueId, true)
    SetTimeout(BATTEMENT_VUE_MS, function() battementVue(jeton) end)
end

-- Ferme l'affichage en cours : rendu du focus NUI, fermeture de la page. Le jeton
-- change pour que la minuterie de sécurité ne fasse rien ensuite.
local function fermerLecture()
    session = session + 1
    arreterVue()
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'close' })
    -- En dernier : le lobby reprend le focus après nous.
    retirerCalque()
end

-- Réapparition réelle (info.spectator à false) : l'écran d'attente se ferme, et une lecture
-- victime aussi, pour que la victime ne rejoue jamais sous la killcam. gf_redzone force la
-- réapparition ~33 s après le kill, pendant que le visionnage peut encore durer. Un passage
-- en spectateur (attaque) ne ferme rien : la victime regarde encore sa killcam. Une lecture
-- ou une liste admin (vueId nil) reste ouverte.
local function fermerVictime(info)
    if type(info) == 'table' and info.spectator == true then return end
    fermerAttente()
    if vueId ~= nil then fermerLecture() end
end

AddEventHandler('gf_core:spawned', fermerVictime)
AddEventHandler('gf_ui:beforeLoadout', fermerVictime)

-- La dernière image reste disponible pour la relecture.
local function jouer(clip)
    local meta = clip.meta
    if type(meta.durationMs) ~= 'number' then return end
    local admin = meta.admin == true
    -- Le transfert latent peut finir après l'ouverture du casier ou une
    -- réapparition. Seul le ticket annoncé pour cette mort peut prendre le focus.
    if not admin and clip.id ~= attenteId then return end

    -- Le clip remplace l'écran d'attente, et un visionnage précédent se termine.
    quitterAttente()
    arreterVue()
    session = session + 1
    local jeton = session

    pousserCalque()
    -- Curseur actif : le bouton « Passer » de la page doit être cliquable.
    SetNuiFocus(true, true)
    SendNUIMessage({
        action = 'play',
        segments = { clip.data },
        durationMs = meta.durationMs,
        killerName = type(meta.killerName) == 'string' and meta.killerName or '?',
        meta = meta,
    })

    if not admin then
        -- La victime regarde : le serveur garde sa réapparition ouverte, battement après battement.
        vueId = clip.id
        battementVue(jeton)
        -- Sécurité : au plus MaxWatchMs de visionnage, puis focus rendu et page fermée.
        SetTimeout(Config.Video.MaxWatchMs, function()
            if session ~= jeton then return end
            fermerLecture()
        end)
    end
end

-- Morceau d'un clip (victime ou admin) : une fois le clip complet, il est joué.
RegisterNetEvent('gf_killcam:videoPart', function(id, index, total, data, meta)
    local clip = assemblage:recevoir(GetGameTimer(), id, index, total, data, meta)
    if clip ~= nil then jouer(clip) end
end)

-- Le serveur annonce l'abandon d'un clip : le morceau en cours est jeté.
RegisterNetEvent('gf_killcam:videoAbort', function(id)
    assemblage:abandonner(id)
    -- Le clip annoncé ne viendra pas : l'écran d'attente se ferme (sauf lecture ouverte).
    if attenteId == id and not calquePose then fermerAttente() end
end)

-- Garde-fou ou Échap côté victime : fermeture. Côté admin, la page garde la
-- dernière image (fin du clip) ou gère Échap elle-même (retour à la liste, sans
-- callback) : ces deux callbacks ne ferment rien.
RegisterNUICallback('killcamEnded', function(_, cb)
    if vueId ~= nil then fermerLecture() end
    cb({ ok = true })
end)

RegisterNUICallback('killcamSkip', function(_, cb)
    if vueId ~= nil then fermerLecture() end
    cb({ ok = true })
end)

-- La page signale une erreur de lecture : même sortie qu'un arrêt, sinon le
-- focus NUI resterait pris.
RegisterNUICallback('killcamError', function(_, cb)
    if vueId ~= nil then fermerLecture() end
    cb({ ok = true })
end)

-- Incident de capture : journal client seulement. Il ne ferme aucun affichage et
-- ne touche pas au focus.
RegisterNUICallback('captureError', function(body, cb)
    cb({ ok = true })
    local raison = type(body) == 'table' and body.reason or nil
    print(('[gf_killcam] capture : %s'):format(tostring(raison):sub(1, 160)))
end)

-- ---------------------------------------------------------------- Liste admin

-- Liste des clips gardés, réponse du serveur à la commande /killcams (admins).
RegisterNetEvent('gf_killcam:adminList', function(liste)
    if type(liste) ~= 'table' then return end
    -- La liste remplace la lecture et l'écran d'attente : plus de visionnage, plus de minuterie.
    arreterVue()
    quitterAttente()
    session = session + 1
    pousserCalque()
    SetNuiFocus(true, true)
    SendNUIMessage({ action = 'adminList', clips = liste })
end)

RegisterCommand('killcams', function()
    TriggerServerEvent('gf_killcam:adminList')
end, false)

-- Visionnage d'un clip de la liste : le serveur renvoie les morceaux.
RegisterNUICallback('killcamAdminWatch', function(body, cb)
    cb({ ok = true })
    if type(body) ~= 'table' or not identifiantValide(body.id) then return end
    TriggerServerEvent('gf_killcam:adminWatch', body.id)
end)

RegisterNUICallback('killcamAdminClose', function(_, cb)
    fermerLecture()
    cb({ ok = true })
end)

-- Arrêt de la ressource : fin du visionnage, rendu du focus NUI, sinon le joueur reste bloqué.
AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        arreterVue()
        SetNuiFocus(false, false)
        retirerCalque()
    end
end)
