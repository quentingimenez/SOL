-- =============================================================================
--  gf_killcam - client (capture.lua) : écran d'attente de la victime
--  (gf_killcam:pending) et sa fermeture (abandon du clip, délai, réapparition
--  réelle). Un passage en spectateur (attaque) ne ferme rien.
--  Les vrais config.lua, parts.lua et capture.lua sont exécutés dans le bac à
--  sable tests/lua/lib/fivem.lua : aucune règle n'est recopiée ici.
--  Lancement (racine du dépôt) : lua5.4 tests/lua/killcam_attente_test.lua
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local RESSOURCE = 'server-data/resources/[sol]/gf_killcam/'
local EPOCH = 1700000000000
-- Écran d'attente : fermé au plus tard WaitMs + 3 s après l'annonce.
local ATTENTE_MS = 12000
local MARGE_ATTENTE_MS = 3000

-- Client de test : ped 10 vivant, mode attack, joueur 1 (Victime), serveur 2.
local function client()
    local ctx = { ped = 10, mort = false, nom = 'Victime' }
    local etat = { gf_mode = 'attack' }
    local calques = { push = {}, pop = {} }
    local sb
    sb = F.sandbox({
        resource = 'gf_killcam',
        globals = {
            LocalPlayer = { state = etat },
            PlayerId = function() return 1 end,
            PlayerPedId = function() return ctx.ped end,
            IsEntityDead = function() return ctx.mort end,
            GetPlayerName = function() return ctx.nom end,
            GetPlayerServerId = function() return 2 end,
            RegisterCommand = function() end,
            TriggerLatentServerEvent = function(nom, bps, ...)
                sb.sent[#sb.sent + 1] = { nom = nom, args = { bps, ... } }
            end,
        },
        exports = {
            gf_ui = {
                GetHudState = function() return { ecran = 'jeu' } end,
                PushLayer = function(_, nom) calques.push[#calques.push + 1] = nom end,
                PopLayer = function(_, nom) calques.pop[#calques.pop + 1] = nom end,
            },
        },
    })
    sb:load(RESSOURCE .. 'config.lua')
    sb:load(RESSOURCE .. 'parts.lua')
    sb:load(RESSOURCE .. 'debit.lua')
    sb:load(RESSOURCE .. 'enregistrement.lua')
    sb:load(RESSOURCE .. 'capture.lua')
    sb.ctx, sb.etat, sb.calques = ctx, etat, calques
    return sb
end

-- Messages envoyés à la page NUI, filtrés par action.
local function messages(sb, action)
    local liste = {}
    for _, message in ipairs(sb.nuiMessages) do
        if message.action == action then liste[#liste + 1] = message end
    end
    return liste
end

-- Nombre de viewing(id, valeur) envoyés au serveur pour ce clip.
local function viewings(sb, id, valeur)
    local n = 0
    for _, envoi in ipairs(sb.sent) do
        if envoi.nom == 'gf_killcam:viewing' and envoi.args[1] == id and envoi.args[2] == valeur then
            n = n + 1
        end
    end
    return n
end

-- Un scénario : une erreur est signalée sans interrompre les autres.
local function scenario(nom, fn)
    local ok, erreur = pcall(fn)
    if not ok then T.check(false, nom .. ' : erreur ' .. tostring(erreur)) end
end

-- Clip complet : deux morceaux, meta sur le premier. Victime par défaut ; admin = true
-- pour une liste admin.
local function recevoirClip(sb, id, admin)
    local demande
    if admin then
        sb:emit('gf_killcam:adminList', { { id = id } })
        sb:nuiCall('killcamAdminWatch', { session = messages(sb, 'adminList')[1].session, id = id })
        demande = sb.sent[#sb.sent].args[2]
    end
    sb:emit('gf_killcam:videoPart', id, 1, 2, '\x1a\x45\xdf\xa3AAAA', {
        durationMs = 8000, killerName = 'Tueur', killerId = 2,
        victimName = 'Victime', victimId = 1, weapon = 24, mode = 'attack',
        killedAt = EPOCH, admin = admin == true,
    }, demande)
    sb:emit('gf_killcam:videoPart', id, 2, 2, 'BBBB', nil, demande)
end

-- ---------------------------------------------------------------- écran d'attente
scenario('attente : affiché sans focus NUI ni calque', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k1-abc', 'Tueur')
    local attentes = messages(sb, 'pending')
    T.equal(#attentes, 1, 'attente : écran affiché à l annonce')
    T.equal(attentes[1] and attentes[1].id, 'k1-abc', 'attente : identifiant du ticket')
    T.equal(attentes[1] and attentes[1].killerName, 'Tueur', 'attente : nom du tueur')
    T.equal(#sb.focusCalls, 0, 'attente : aucun focus NUI pris')
    T.equal(#sb.calques.push, 0, 'attente : aucun calque empilé')
end)

scenario('attente : nom du tueur non textuel remplacé par ?', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k2-abc', 42)
    local attente = messages(sb, 'pending')[1]
    T.equal(attente and attente.killerName, '?', 'attente : nom non textuel remplacé')
end)

scenario('attente : annonce mal formée ignorée', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'a b', 'Tueur')
    sb:emit('gf_killcam:pending', 42, 'Tueur')
    T.equal(#messages(sb, 'pending'), 0, 'attente : identifiant mal formé ignoré')
end)

scenario('attente : annonce ignorée pendant une lecture', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k3-abc', 'Tueur')
    recevoirClip(sb, 'k3-abc')
    sb:emit('gf_killcam:pending', 'k4-abc', 'Tueur')
    T.equal(#messages(sb, 'pending'), 1, 'attente : pas d écran d attente par-dessus la lecture')
end)

scenario('attente : fermée par l abandon du même clip', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k5-abc', 'Tueur')
    sb:emit('gf_killcam:videoAbort', 'k5-abc')
    T.equal(#messages(sb, 'close'), 1, 'attente : fermée à l abandon du clip')
    T.equal(#sb.focusCalls, 0, 'attente : aucun focus touché')
    T.equal(#sb.calques.pop, 0, 'attente : aucun calque retiré')
    sb:advance(ATTENTE_MS + MARGE_ATTENTE_MS)
    T.equal(#messages(sb, 'close'), 1, 'attente : la minuterie ne referme pas une seconde fois')
end)

scenario('attente : abandon d un autre clip sans effet', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k6-abc', 'Tueur')
    sb:emit('gf_killcam:videoAbort', 'k7-abc')
    T.equal(#messages(sb, 'close'), 0, 'attente : abandon d un autre clip, écran conservé')
end)

scenario('attente : fermée au plus tard à WaitMs + 3 s', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k8-abc', 'Tueur')
    sb:advance(ATTENTE_MS + MARGE_ATTENTE_MS - 1)
    T.equal(#messages(sb, 'close'), 0, 'attente : encore ouverte à WaitMs + 3 s moins 1 ms')
    sb:advance(1)
    T.equal(#messages(sb, 'close'), 1, 'attente : fermée à WaitMs + 3 s')
end)

scenario('attente : fermée par la réapparition', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k9-abc', 'Tueur')
    sb:emit('gf_core:spawned', { vehicle = nil, spectator = false })
    T.equal(#messages(sb, 'close'), 1, 'attente : fermée à la réapparition')
    T.equal(#sb.focusCalls, 0, 'attente : aucun focus touché')
end)

scenario('attente : réapparition sans attente sans effet', function()
    local sb = client()
    sb:emit('gf_core:spawned', { spectator = false })
    T.equal(#messages(sb, 'close'), 0, 'réapparition : rien à fermer sans attente')
end)

scenario('attente : le clip remplace l écran sans fermeture', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k10-abc', 'Tueur')
    recevoirClip(sb, 'k10-abc')
    T.equal(#messages(sb, 'play'), 1, 'attente : le clip démarre')
    T.equal(#messages(sb, 'close'), 0, 'attente : pas de fermeture, la lecture remplace l écran')
    sb:advance(ATTENTE_MS + MARGE_ATTENTE_MS)
    T.equal(#messages(sb, 'close'), 0, 'attente : la minuterie d attente ne ferme pas la lecture')
end)

scenario('attente : une nouvelle annonce remplace la minuterie précédente', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k11-abc', 'Tueur')
    sb:advance(5000)
    sb:emit('gf_killcam:pending', 'k12-abc', 'Tueur')
    sb:advance(ATTENTE_MS + MARGE_ATTENTE_MS - 5000)
    T.equal(#messages(sb, 'close'), 0, 'attente : la minuterie de la première annonce ne ferme pas la seconde')
    sb:advance(5000)
    T.equal(#messages(sb, 'close'), 1, 'attente : la seconde annonce se ferme à son échéance')
end)

-- ---------------------------------------------------------------- réapparition
-- Un passage à l'attaque (spectateur) ne ferme rien : la victime voit encore sa killcam.
scenario('réapparition : passage spectateur pendant l attente, l écran reste', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k13-abc', 'Tueur')
    sb:emit('gf_core:spawned', { vehicle = nil, spectator = true })
    T.equal(#messages(sb, 'close'), 0, 'réapparition : passage spectateur, écran d attente conservé')
end)

scenario('réapparition : passage spectateur pendant une lecture victime, la lecture continue', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k15-abc', 'Tueur')
    recevoirClip(sb, 'k15-abc')
    local focusAvant = #sb.focusCalls
    sb:emit('gf_core:spawned', { vehicle = nil, spectator = true })
    T.equal(#messages(sb, 'close'), 0, 'réapparition : passage spectateur, lecture victime conservée')
    T.equal(#sb.focusCalls, focusAvant, 'réapparition : passage spectateur, aucun focus rendu')
    T.equal(viewings(sb, 'k15-abc', false), 0, 'réapparition : passage spectateur, aucun viewing false')
end)

-- Réapparition réelle (gf_redzone la force ~33 s après le kill) : la victime ne rejoue jamais.
scenario('réapparition : réelle pendant une lecture victime, la lecture se ferme', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k16-abc', 'Tueur')
    recevoirClip(sb, 'k16-abc')
    T.equal(#messages(sb, 'play'), 1, 'réapparition : la lecture victime démarre')
    sb:emit('gf_core:spawned', { vehicle = nil, spectator = false })
    T.equal(#messages(sb, 'close'), 1, 'réapparition : réelle, la page de lecture victime se ferme')
    T.equal(viewings(sb, 'k16-abc', false), 1, 'réapparition : viewing(id, false) envoyé au serveur')
    local dernier = sb.focusCalls[#sb.focusCalls]
    T.equal(dernier and dernier[1], false, 'réapparition : focus NUI rendu')
    T.equal(dernier and dernier[2], false, 'réapparition : curseur NUI rendu')
end)

scenario('réapparition : réelle pendant une lecture admin, la lecture reste', function()
    local sb = client()
    recevoirClip(sb, 'k17-abc', true)
    T.equal(#messages(sb, 'play'), 1, 'admin : la lecture admin démarre')
    sb:emit('gf_core:spawned', { vehicle = nil, spectator = false })
    T.equal(#messages(sb, 'close'), 0, 'admin : réapparition, la lecture admin reste ouverte')
    T.equal(viewings(sb, 'k17-abc', false), 0, 'admin : aucun viewing, une liste admin n est pas un visionnage victime')
end)

scenario('équipement : la lecture en pause rend les commandes avant le menu', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'fin-1', 'Tueur')
    recevoirClip(sb, 'fin-1')
    sb:emit('gf_ui:beforeLoadout')
    T.equal(viewings(sb, 'fin-1', false), 1, 'visionnage interrompu')
    T.equal(#messages(sb, 'close'), 1, 'lecteur fermé')
    sb:emit('gf_core:spawned', { spectator = false })
    sb:nuiCall('killcamSkip', {}) -- clic parti avant la fermeture du lecteur
    T.equal(#messages(sb, 'close'), 1, 'le menu conserve le focus')
end)

scenario('équipement : une vidéo tardive ne reprend pas les commandes', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'fin-2', 'Tueur')
    sb:emit('gf_ui:beforeLoadout')
    T.equal(#messages(sb, 'close'), 1, 'attente fermée')
    sb:emit('gf_core:spawned', { spectator = false })
    sb:emit('gf_killcam:pending', 'fin-3', 'Autre')
    recevoirClip(sb, 'fin-2')
    T.equal(#messages(sb, 'play'), 0, 'ancien clip ignoré')
    T.equal(#sb.focusCalls, 0, 'aucune prise du focus')
    recevoirClip(sb, 'fin-3')
    T.equal(#messages(sb, 'play'), 1, 'nouvelle manche autorisée')
end)

T.finish('killcam attente')
