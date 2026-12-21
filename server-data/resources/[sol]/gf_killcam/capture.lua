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
local function nouvelAssemblage()
    return GFKillcamParts.assembleur({
        delaiMs = 15000,
        maxParts = Config.Video.MaxParts,
        partBytes = Config.Video.PartBytes,
        maxBytes = Config.Video.MaxClipBytes,
    })
end

local assemblage = nouvelAssemblage()

-- Vrai si la valeur est un identifiant de ticket ou de clip valide.
local function identifiantValide(valeur)
    return type(valeur) == 'string' and #valeur >= 1 and #valeur <= IDENTIFIANT_MAX
        and valeur:find('^[%w%-]+$') ~= nil
end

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
-- mémorisé avec son échéance et son débit, la page envoie le fichier par killcamUpload ou signale un refus par killcamClip.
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

-- Un seul clip à la fois. La réservation inclut la dernière pause, car
-- le moteur peut encore être en train de transmettre le dernier morceau.
local fileEnvoi = {}
local finEnCours

local function pauseEnvoi(taille, debit)
    return GFKillcamDebit.dureeMs(taille, debit) + 50
end

-- Ne pas copier des mégaoctets dans la file quand le temps disponible
-- est déjà pris par les clips précédents. Vérification répétée au départ.
local function planifier(ticket, fichier, attente)
    local video = Config.Video
    if not GFKillcamParts.webm(fichier) or #fichier > video.MaxClipBytes then return false end
    local nombre = math.ceil(#fichier / video.PartBytes)
    if nombre > video.MaxParts then return false end
    local dernier = #fichier - (nombre - 1) * video.PartBytes
    local duree = (nombre - 1) * pauseEnvoi(video.PartBytes, attente.debit) + pauseEnvoi(dernier, attente.debit)
    local maintenant = GetGameTimer()
    local debut = math.max(maintenant, finEnCours or maintenant)
    for _, precedent in ipairs(fileEnvoi) do debut = debut + precedent.reste end
    if debut + duree > attente.echeance then return false end

    fileEnvoi[#fileEnvoi + 1] = {
        ticket = ticket, debit = attente.debit, echeance = attente.echeance,
        morceaux = GFKillcamParts.split(fichier, video.PartBytes), total = nombre, reste = duree,
    }
    return true
end

local demarrerProchain

-- Un ralentissement du jeu peut retarder la minuterie. Recalculer la fin
-- prévue à chaque morceau et ne garder en mémoire que ceux qui restent.
local function envoyerMorceau(clip, index)
    local fin = GetGameTimer() + clip.reste
    if fin > clip.echeance then
        TriggerServerEvent('gf_killcam:clipFailed', clip.ticket)
        finEnCours = nil
        return false
    end
    finEnCours = fin
    local data = clip.morceaux[index]
    local pause = pauseEnvoi(#data, clip.debit)
    TriggerLatentServerEvent('gf_killcam:clipPart', clip.debit, clip.ticket, index, clip.total, data)
    clip.morceaux[index] = nil
    clip.reste = clip.reste - pause
    SetTimeout(pause, function()
        if index < clip.total and envoyerMorceau(clip, index + 1) then return end
        finEnCours = nil
        demarrerProchain()
    end)
    return true
end

demarrerProchain = function()
    while not finEnCours and #fileEnvoi > 0 do
        if envoyerMorceau(table.remove(fileEnvoi, 1), 1) then return end
    end
end

-- ---------------------------------------------------------------- Clip rendu

-- Seule la page de cette ressource peut déposer ou retirer des octets.
-- Répondre même en cas de refus pour ne pas suspendre la requête NUI.
local function pontBinaire(nom, traiter)
    RegisterRawNuiCallback(nom, function(req, cb)
        local statut, corps = 403, nil
        if type(req) == 'table' and req.resource == GetCurrentResourceName()
            and req.method == 'POST' and type(req.path) == 'string' then
            statut, corps = traiter(req.path, req.body)
        end
        cb({
            status = statut,
            headers = { ['Content-Type'] = 'application/octet-stream', ['Cache-Control'] = 'no-store' },
            body = corps or '',
        })
    end)
end

-- Le ticket est consommé une seule fois, succès ou refus de la capture.
local function rendreClip(ticket, fichier)
    if not identifiantValide(ticket) then return 404 end
    local attente = Attente[ticket]
    if attente == nil then return 404 end
    Attente[ticket] = nil
    if GetGameTimer() > attente.echeance then return 404 end

    if not planifier(ticket, fichier, attente) then
        TriggerServerEvent('gf_killcam:clipFailed', ticket)
        return 400
    end
    demarrerProchain()
    return 200
end

pontBinaire('killcamUpload', function(chemin, fichier)
    return rendreClip(chemin:match('^%?ticket=([%w%-]+)$'), fichier)
end)

-- Les refus de l'encodeur restent de petits messages JSON.
RegisterNUICallback('killcamClip', function(body, cb)
    cb({ ok = true })
    if type(body) == 'table' and body.ok == false then rendreClip(body.ticket, nil) end
end)

-- La page retire le fichier complet une seule fois. Tout changement de vue
-- rend une requête précédente caduque, même si le clip porte le même nom.
local videoEnAttente
pontBinaire('killcamVideo', function(chemin)
    if not videoEnAttente or chemin ~= '?session=' .. session then return 404 end
    local video = videoEnAttente
    videoEnAttente = nil
    return 200, video
end)

-- ------------------------------------------------------------------- Lecture

-- Calque NUI : la killcam empile son nom pendant l'affichage, comme les menus
-- du dépôt, pour que gf_ui sache qui détient le focus.
local CALQUE = GetCurrentResourceName()

-- Le calque n'est empilé qu'une fois par affichage : pop sans push laisserait la
-- pile gf_ui déséquilibrée.
local calquePose = false
local sessionListe
local demandeAdmin

local function annulerArchive()
    if demandeAdmin then
        TriggerServerEvent('gf_killcam:adminCancel', demandeAdmin.numero)
        assemblage:abandonner(demandeAdmin.id)
        demandeAdmin = nil
    end
end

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
    if attenteId and attenteId ~= id then assemblage:abandonner(attenteId) end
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
    videoEnAttente = nil
    sessionListe = nil
    annulerArchive()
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
    if admin then
        if not demandeAdmin or demandeAdmin.id ~= clip.id then return end
        demandeAdmin = nil
    elseif clip.id ~= attenteId then
        return
    end

    -- Le clip remplace l'écran d'attente, et un visionnage précédent se termine.
    quitterAttente()
    arreterVue()
    session = session + 1
    local jeton = session

    pousserCalque()
    -- Curseur actif : le bouton « Passer » de la page doit être cliquable.
    SetNuiFocus(true, true)
    videoEnAttente = clip.data
    SendNUIMessage({
        action = 'play',
        session = jeton,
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
RegisterNetEvent('gf_killcam:videoPart', function(id, index, total, data, meta, numero)
    if numero ~= nil then
        if not demandeAdmin or numero ~= demandeAdmin.numero or id ~= demandeAdmin.id then return end
    elseif not attenteId or id ~= attenteId then
        return
    end
    if index == 1 and not GFKillcamParts.webm(data) then return end
    local clip = assemblage:recevoir(GetGameTimer(), id, index, total, data, meta)
    if clip ~= nil then jouer(clip) end
end)

-- Le serveur annonce l'abandon d'un clip : le morceau en cours est jeté.
RegisterNetEvent('gf_killcam:videoAbort', function(id)
    assemblage:abandonner(id)
    -- Le clip annoncé ne viendra pas : l'écran d'attente se ferme (sauf lecture ouverte).
    if attenteId == id and not calquePose then fermerAttente() end
end)

-- Un ancien clic ou une erreur tardive ne ferme pas la lecture suivante.
local function finVictime(body, cb)
    if vueId and type(body) == 'table' and body.session == session then fermerLecture() end
    cb({ ok = true })
end

RegisterNUICallback('killcamEnded', finVictime)
RegisterNUICallback('killcamSkip', finVictime)
RegisterNUICallback('killcamError', finVictime)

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
    fermerAttente()
    annulerArchive()
    videoEnAttente = nil
    session = session + 1
    pousserCalque()
    SetNuiFocus(true, true)
    -- Le jeton de la liste reste valable pendant les relectures successives.
    sessionListe = session
    SendNUIMessage({ action = 'adminList', session = sessionListe, clips = liste })
end)

RegisterCommand('killcams', function()
    TriggerServerEvent('gf_killcam:adminList')
end, false)

-- Visionnage d'un clip de la liste : le serveur renvoie les morceaux.
RegisterNUICallback('killcamAdminWatch', function(body, cb)
    cb({ ok = true })
    if not sessionListe or type(body) ~= 'table' or body.session ~= sessionListe then return end
    if not identifiantValide(body.id) then return end
    annulerArchive()
    -- Une même archive peut être demandée à nouveau. Les morceaux d'une
    -- ancienne lecture sont distingués par le numéro de la demande.
    session = session + 1
    videoEnAttente = nil
    assemblage = nouvelAssemblage()
    local demande = { id = body.id, numero = session }
    demandeAdmin = demande
    TriggerServerEvent('gf_killcam:adminWatch', body.id, session)
    SetTimeout(20000, function()
        if demandeAdmin == demande then annulerArchive() end
    end)
end)

RegisterNUICallback('killcamAdminClose', function(body, cb)
    if sessionListe and type(body) == 'table' and body.session == sessionListe then fermerLecture() end
    cb({ ok = true })
end)

-- Arrêt de la ressource : fin du visionnage, rendu du focus NUI, sinon le joueur reste bloqué.
AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        annulerArchive()
        videoEnAttente = nil
        arreterVue()
        SetNuiFocus(false, false)
        retirerCalque()
    end
end)
