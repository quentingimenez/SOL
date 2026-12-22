-- =============================================================================
--  gf_killcam - SERVEUR
--  Un ticket par kill : le tueur envoie son clip par morceaux, le serveur le
--  relaie à la victime, puis le range en RAM pour les admins. Abandon si le clip
--  n'arrive pas à temps ou si un morceau est refusé. Aucun identifiant (licence,
--  IP, ...) n'est lu, gardé ni envoyé. Aucun clip n'est écrit sur disque ni en base.
-- =============================================================================

-- Heure serveur (UTC) estimée : base + GetGameTimer(). Fixée une fois au
-- chargement pour ne pas suivre les changements de l'horloge système.
local base = os.time() * 1000 - GetGameTimer()

-- Un ticket garde chaque morceau une seule fois, à son index d'origine.
-- Le décompte ne change qu'à l'arrivée d'un nouvel index.
local Tickets = {}
-- Compteur des tickets : garantit l'unicité même si math.random se répète.
local compteurTicket = 0
-- Le téléchargement en attente et la lecture ont chacun leur ticket.
-- Une réponse d'une mort précédente ne doit pas libérer la suivante.
local Attentes = {}
-- Dernière réponse d'heure par joueur, pour le rate-limit.
local DerniereHeure = {}
local HEURE_INTERVALLE = 5000
-- Dernière demande de liste admin par joueur : une par seconde au plus.
local DerniereListe = {}
local LISTE_INTERVALLE = 1000
-- Envoi admin en cours, par admin : un seul à la fois.
local EnvoiAdmin = {}
-- Le débit reste réservé si l'admin ferme la liste ou change de vidéo.
local ProchainEnvoi = {}
-- Clip complet que la victime peut regarder : victime -> { id, debut, fin }. debut (horloge
-- serveur) est posé au premier viewing(true) accepté ; nil tant que la lecture n'a pas commencé.
local Vues = {}
-- Dernier viewing(true) accepté, par joueur (rate-limit).
local DerniereVue = {}
-- Joueurs qui ont coupé la killcam dans leurs Paramètres (gf_killcam:preference) :
-- joueur -> true. Absent : killcam active. Effacé au départ du joueur.
local SansKillcam = {}

-- Visionnage : chaque viewing(true) repousse la fin de l'attente de 2,5 s, sans dépasser
-- MaxWatchMs depuis le premier message ; un message true par 400 ms et par joueur. Après
-- le transfert du dernier morceau, la lecture a 5 s pour démarrer.
local FENETRE_VUE_MS = 2500
local VUE_INTERVALLE = 400
local DEMARRAGE_LECTURE_MS = 5000

local IDENTIFIANT_MAX = 48

-- Stock des clips pour les admins (RAM uniquement). Nil si la configuration est
-- invalide : aucun clip n'est alors gardé.
local Store = GFKillcamStore.nouveau({
    keepMs = Config.Video.KeepMs,
    maxClips = Config.Video.MaxClips,
    maxBytes = Config.Video.MaxStoreBytes,
})

-- Un seul réveil pour toutes les archives. Même si la partie se termine,
-- les dernières vidéos expirent sans attendre un nouvel accès au stock.
local purgePrevue = false
local function planifierPurge()
    local delai = Store:purger(GetGameTimer())
    purgePrevue = delai ~= nil
    if purgePrevue then SetTimeout(delai, planifierPurge) end
end

-- ---------------------------------------------------------------- Utilitaires

-- Entier au sens strict : un nombre dont la valeur est entière, jamais une chaîne.
local function entier(valeur)
    if type(valeur) ~= 'number' then return nil end
    return math.tointeger(valeur)
end

-- Identifiant de ticket ou de clip : caractères [%w%-], 48 au plus.
local function identifiantValide(valeur)
    return type(valeur) == 'string' and #valeur >= 1 and #valeur <= IDENTIFIANT_MAX
        and valeur:find('^[%w%-]+$') ~= nil
end

-- Joueur connecté : identifiant entier de 1 au moins, présent sur le serveur.
-- Le nom vaut pour ce contrôle uniquement. Relire la présence après chaque attente.
local function joueurConnecte(src)
    local id = entier(src)
    if id == nil or id < 1 then return false end
    local nom = GetPlayerName(src)
    return nom ~= nil, nom
end

-- Vrai si le joueur a le droit de voir la liste. Sous pcall : une ressource gf_core indisponible
-- ne doit jamais interrompre le handler.
local function estAdmin(src)
    local ok, admin = pcall(function() return exports.gf_core:Peut(src, 'killcams') end)
    return ok and admin == true
end

-- Ticket court et unique, jamais réutilisé tant qu'il est ouvert.
local function nouveauTicket()
    local ticket
    repeat
        compteurTicket = compteurTicket + 1
        ticket = ('k%d-%x'):format(compteurTicket, math.random(0, 0xffffff))
    until Tickets[ticket] == nil
    return ticket
end

-- Débit d'envoi demandé au tueur, d'après la limite d'envoi latent de FXServer : la convar
-- est relue à chaque kill (150 si elle est absente ou farfelue), et le débit reste sous
-- Config.Video.UploadBps (debit.lua).
local function debitEnvoi()
    local limite = tonumber(GetConvar('rateLimiter_latentEventFlood_rate', '150'))
    return GFKillcamDebit.sur(limite, Config.Video.UploadBps)
end

-- Abandon d'un ticket : il est retiré, l'attente de la victime est levée, et la
-- victime est prévenue si elle est toujours là. Sans effet sur un ticket absent.
local function abandonner(ticket)
    local t = Tickets[ticket]
    if t == nil then return end
    Tickets[ticket] = nil
    local attente = Attentes[t.victime]
    if not attente or attente.id ~= ticket then return end
    Attentes[t.victime] = nil
    if not t.victimeAbsente and joueurConnecte(t.victime) then
        TriggerClientEvent('gf_killcam:videoAbort', t.victime, ticket)
    end
end

-- Envoi d'un clip gardé à un admin : les morceaux partent un par un, chacun
-- attend son temps de transfert avant le suivant. Le départ de l'admin annule
-- le reste.
local function diffuserAdmin(admin, id, envoi)
    local clip

    local function suivant(index)
        if EnvoiAdmin[admin] ~= envoi then return end
        -- La vérification des droits peut attendre la base. Une fermeture ou un départ pendant
        -- cet appel doit aussi arrêter le tout premier morceau.
        local autorise = estAdmin(admin)
        if EnvoiAdmin[admin] ~= envoi then return end
        if not autorise or not joueurConnecte(admin) then
            EnvoiAdmin[admin] = nil
            return
        end
        if index == 1 then
            clip = Store:get(id, GetGameTimer())
            if not clip then
                EnvoiAdmin[admin] = nil
                return
            end
        end
        local data = clip.parts[index]
        local total = #clip.parts
        local meta
        if index == 1 then
            meta = {
                durationMs = clip.durationMs,
                killerName = clip.killerName,
                killerId = clip.killerId,
                victimName = clip.victimName,
                victimId = clip.victimId,
                weapon = clip.weapon,
                mode = clip.mode,
                killedAt = clip.killedAt,
                admin = true,
            }
        end
        local pause = GFKillcamDebit.dureeMs(#data, Config.Video.ForwardBps) + 50
        ProchainEnvoi[admin] = GetGameTimer() + pause
        TriggerLatentClientEvent('gf_killcam:videoPart', admin, Config.Video.ForwardBps,
            id, index, total, data, meta, envoi.demande)
        if index == total then
            EnvoiAdmin[admin] = nil
        else
            SetTimeout(pause, function() suivant(index + 1) end)
        end
    end

    local attente = (ProchainEnvoi[admin] or 0) - GetGameTimer()
    if attente > 0 then
        SetTimeout(attente, function() suivant(1) end)
    else
        suivant(1)
    end
end

-- ------------------------------------------------------------------- Heure

-- Heure du serveur pour l'horloge incrustée dans la vidéo. Une réponse par
-- joueur toutes les 5 s ; un refus ne repousse pas l'échéance.
RegisterNetEvent('gf_killcam:heure', function()
    if Config.Video.Enabled ~= true then return end

    local src = source
    if not joueurConnecte(src) then return end

    local maintenant = GetGameTimer()
    local precedent = DerniereHeure[src]
    if precedent and maintenant - precedent < HEURE_INTERVALLE then return end

    DerniereHeure[src] = maintenant
    TriggerClientEvent('gf_killcam:heure', src, base + maintenant)
end)

-- ------------------------------------------------------------------- Kill

-- Au kill : un ticket est ouvert et le tueur reçoit la demande de clip. La
-- victime attend au plus WaitMs ; passé ce délai sans clip complet, le ticket
-- est abandonné.
AddEventHandler('gf:playerKilled', function(victime, tueur, arme, mode, depart)
    if depart then return end -- départ voulu : aucun clip demandé au tueur (SEC-21)
    if not Config.Enabled or Config.Video.Enabled ~= true or Store == nil then return end
    if type(mode) ~= 'string' or Config.Modes[mode] ~= true then return end
    local id = entier(victime)
    if id == nil or id < 1 then return end
    local present, nomTueur = joueurConnecte(tueur)
    if not present or tueur == victime then return end

    local maintenant = GetGameTimer()
    -- Durée demandée au tueur : bornée à 3..12 secondes.
    local secondes = math.max(3, math.min(12, Config.ReplaySeconds))
    local durationMs = secondes * 1000
    local ticket = nouveauTicket()
    -- Une victime qui a coupé la killcam est traitée comme une victime absente :
    -- rien ne lui est annoncé ni relayé, et elle n'attend pas. Le clip reste
    -- demandé au tueur, pour les admins.
    local nomVictime = GetPlayerName(id)
    local victimeAbsente = nomVictime == nil or SansKillcam[id] == true

    Tickets[ticket] = {
        victime = id,
        tueur = tueur,
        meta = {
            durationMs = durationMs,
            killerName = nomTueur,
            killerId = tueur,
            victimName = nomVictime or '?',
            victimId = id,
            weapon = entier(arme) or 0,
            mode = mode,
            killedAt = base + maintenant,
            admin = false,
        },
        total = nil,
        octets = 0,
        nombre = 0,
        recus = {},
        victimeAbsente = victimeAbsente,
    }

    TriggerClientEvent('gf_killcam:clipRequest', tueur, ticket, durationMs, debitEnvoi())
    -- La victime, si elle est là et veut sa killcam, attend le clip et affiche
    -- aussitôt l'écran d'attente.
    if not victimeAbsente then
        Attentes[id] = { id = ticket, fin = maintenant + Config.Video.WaitMs }
        TriggerClientEvent('gf_killcam:pending', id, ticket, nomTueur or '?')
    end
    SetTimeout(Config.Video.WaitMs, function()
        abandonner(ticket)
    end)
end)

-- ------------------------------------------------------------ Morceaux du tueur

-- Morceau du clip envoyé par le tueur. Tout refus abandonne le ticket ; un
-- morceau dont l'index est déjà reçu est ignoré sans effet.
RegisterNetEvent('gf_killcam:clipPart', function(ticket, index, total, data)
    local src = source
    if not identifiantValide(ticket) then return end
    local t = Tickets[ticket]
    if t == nil then return end
    if src ~= t.tueur then
        abandonner(ticket)
        return
    end
    if not GFKillcamParts.valide(index, total, data, Config.Video.MaxParts, Config.Video.PartBytes) then
        abandonner(ticket)
        return
    end

    local i = math.tointeger(index)
    local n = math.tointeger(total)
    if t.total ~= nil and t.total ~= n then
        abandonner(ticket)
        return
    end
    if i == 1 and not GFKillcamParts.webm(data) then
        abandonner(ticket)
        return
    end
    if t.recus[i] then return end
    if t.octets + #data > Config.Video.MaxClipBytes then
        abandonner(ticket)
        return
    end

    t.total = n
    t.recus[i] = data
    t.nombre = t.nombre + 1
    t.octets = t.octets + #data

    -- Relais immédiat à la victime, tant qu'elle est là.
    local meta = i == 1 and t.meta or nil
    local attente = Attentes[t.victime]
    local destinataire = attente and attente.id == ticket and not t.victimeAbsente and joueurConnecte(t.victime)
    if destinataire then
        TriggerLatentClientEvent('gf_killcam:videoPart', t.victime, Config.Video.ForwardBps,
            ticket, i, n, data, meta)
    end

    if t.nombre < n then return end
    local maintenant = GetGameTimer()

    -- Clip complet : rangé en RAM pour les admins, et la victime attend sa fin.
    Tickets[ticket] = nil
    Store:ajouter(maintenant, {
        id = ticket,
        parts = t.recus,
        killedAt = t.meta.killedAt,
        killerName = t.meta.killerName,
        killerId = t.meta.killerId,
        victimName = t.meta.victimName,
        victimId = t.meta.victimId,
        weapon = t.meta.weapon,
        mode = t.meta.mode,
        durationMs = t.meta.durationMs,
    })
    if not purgePrevue then planifierPurge() end
    -- La victime attend le transfert du dernier morceau puis 5 s pour démarrer la lecture ;
    -- ensuite, c'est son visionnage qui garde la fenêtre ouverte.
    if destinataire then
        Attentes[t.victime] = nil
        local transfert = GFKillcamDebit.dureeMs(#data, Config.Video.ForwardBps)
        Vues[t.victime] = { id = ticket, fin = maintenant + transfert + DEMARRAGE_LECTURE_MS }
    end
end)

-- Le tueur ne peut pas fournir le clip : abandon du ticket, s'il est le sien.
RegisterNetEvent('gf_killcam:clipFailed', function(ticket)
    local src = source
    if not identifiantValide(ticket) then return end
    local t = Tickets[ticket]
    if t == nil or src ~= t.tueur then return end
    abandonner(ticket)
end)

-- --------------------------------------------------------------- Admins

-- Liste des clips gardés, du plus récent au plus ancien. Une demande par
-- seconde au plus ; seuls les admins reçoivent une réponse.
RegisterNetEvent('gf_killcam:adminList', function()
    local src = source
    if not joueurConnecte(src) then return end

    local maintenant = GetGameTimer()
    local precedent = DerniereListe[src]
    if precedent and maintenant - precedent.debut < LISTE_INTERVALLE then return end
    local demande = { debut = maintenant }
    DerniereListe[src] = demande

    -- La vérification des droits peut suspendre ce traitement. Un départ, une reconnexion au
    -- même identifiant ou une nouvelle demande invalide cette réponse.
    if Store == nil or not estAdmin(src) or DerniereListe[src] ~= demande then return end
    TriggerClientEvent('gf_killcam:adminList', src, Store:liste(GetGameTimer()))
end)

-- Visionnage d'un clip gardé, demandé par un admin.
RegisterNetEvent('gf_killcam:adminWatch', function(id, session)
    local src = source
    local demande = entier(session)
    if not demande or demande < 1 or demande > 0x7fffffff then return end
    if Store == nil or not identifiantValide(id) then return end
    if not joueurConnecte(src) or EnvoiAdmin[src] ~= nil then return end
    local envoi = { demande = demande }
    EnvoiAdmin[src] = envoi
    diffuserAdmin(src, id, envoi)
end)

-- La fermeture d'une liste ou le choix d'un autre clip annule uniquement
-- le transfert demandé par cet admin. Le morceau déjà transmis reste borné.
RegisterNetEvent('gf_killcam:adminCancel', function(demande)
    local src = source
    local envoi = EnvoiAdmin[src]
    if envoi and envoi.demande == demande then EnvoiAdmin[src] = nil end
end)

-- ---------------------------------------------------------------- Visionnage

-- La victime regarde son clip : viewing(id, true) repousse la fin de son attente de
-- réapparition de 2,5 s, sans dépasser MaxWatchMs depuis le premier message ;
-- viewing(id, false) la lève aussitôt. Seul le clip complet de la victime compte
-- (identifiant vérifié, joueur vérifié). Un true par 400 ms et par joueur, les autres
-- sont ignorés sans repousser l'échéance ; un false n'est pas limité, pour que la
-- fermeture ne soit jamais ignorée.
RegisterNetEvent('gf_killcam:viewing', function(id, ouvert)
    local src = source
    if not identifiantValide(id) or type(ouvert) ~= 'boolean' then return end
    if not joueurConnecte(src) then return end
    local vue = Vues[src]
    if vue == nil or vue.id ~= id then return end

    if ouvert == false then
        Vues[src] = nil
        return
    end

    local maintenant = GetGameTimer()
    local precedent = DerniereVue[src]
    if precedent and maintenant - precedent < VUE_INTERVALLE then return end
    DerniereVue[src] = maintenant

    if vue.debut == nil then vue.debut = maintenant end
    vue.fin = math.min(maintenant + FENETRE_VUE_MS, vue.debut + Config.Video.MaxWatchMs)
end)

-- ------------------------------------------------------------- Préférence

-- Le joueur a coupé (false) ou remis (true) la killcam dans ses Paramètres. Le
-- choix ne vaut que pour ses propres morts à venir : il ne voit plus de killcam
-- et n'attend plus de clip. Seul un booléen est lu ; pas de limite de fréquence,
-- le message ne fait que poser ou retirer un drapeau.
RegisterNetEvent('gf_killcam:preference', function(active)
    local src = source
    if type(active) ~= 'boolean' or not joueurConnecte(src) then return end
    SansKillcam[src] = (active == false) or nil
end)

-- ------------------------------------------------------------------ Départs

-- Un joueur qui part ne reçoit plus rien, et ses attentes sont levées.
-- Tueur parti : le ticket est abandonné, la victime est prévenue. Victime
-- partie : le clip continue pour les admins, mais plus rien ne lui est relayé.
AddEventHandler('playerDropped', function()
    local src = source
    Attentes[src] = nil
    ProchainEnvoi[src] = nil
    DerniereHeure[src] = nil
    DerniereListe[src] = nil
    DerniereVue[src] = nil
    EnvoiAdmin[src] = nil
    Vues[src] = nil
    SansKillcam[src] = nil

    local aAbandonner = {}
    for ticket, t in pairs(Tickets) do
        if t.tueur == src then
            aAbandonner[#aAbandonner + 1] = ticket
        elseif t.victime == src then
            t.victimeAbsente = true
        end
    end
    for _, ticket in ipairs(aAbandonner) do
        abandonner(ticket)
    end
end)

-- ------------------------------------------------------------------- Export

exports('RemainingMs', function(victime)
    local active = Attentes[victime] or Vues[victime]
    if not active then return 0 end
    local reste = active.fin - GetGameTimer()
    if reste <= 0 then return 0 end
    return math.floor(reste)
end)
