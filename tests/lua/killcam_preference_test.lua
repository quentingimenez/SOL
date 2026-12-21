-- =============================================================================
--  gf_killcam - client (capture.lua) : le choix « killcam » des Paramètres
--  (gf_ui:GetPrefs, gf_ui:prefsChanged) est transmis au serveur par
--  gf_killcam:preference. Sans choix contraire, rien n'est envoyé : le serveur
--  part de la killcam active.
--  Lancement (racine du dépôt) : lua5.4 tests/lua/killcam_preference_test.lua
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local RESSOURCE = 'server-data/resources/[sol]/gf_killcam/'

-- Client de test. `lirePrefs` remplace l'export gf_ui:GetPrefs (nil : export absent).
local function client(lirePrefs)
    local sb
    sb = F.sandbox({
        resource = 'gf_killcam',
        globals = {
            LocalPlayer = { state = { gf_mode = 'attack' } },
            PlayerId = function() return 1 end,
            PlayerPedId = function() return 10 end,
            IsEntityDead = function() return false end,
            GetPlayerName = function() return 'Victime' end,
            GetPlayerServerId = function() return 2 end,
            RegisterCommand = function() end,
            TriggerLatentServerEvent = function(nom, bps, ...)
                sb.sent[#sb.sent + 1] = { nom = nom, args = { bps, ... } }
            end,
        },
        exports = {
            gf_ui = {
                GetHudState = function() return {} end,
                PushLayer = function() end,
                PopLayer = function() end,
                GetPrefs = lirePrefs,
            },
        },
    })
    sb:load(RESSOURCE .. 'config.lua')
    sb:load(RESSOURCE .. 'parts.lua')
    sb:load(RESSOURCE .. 'debit.lua')
    sb:load(RESSOURCE .. 'enregistrement.lua')
    sb:load(RESSOURCE .. 'capture.lua')
    return sb
end

-- Valeurs envoyées au serveur par gf_killcam:preference, dans l'ordre.
local function envois(sb)
    local liste = {}
    for _, envoi in ipairs(sb.sent) do
        if envoi.nom == 'gf_killcam:preference' then liste[#liste + 1] = envoi.args[1] end
    end
    return liste
end

-- Killcam coupée sur ce poste : le serveur l'apprend dès le chargement.
do
    local sb = client(function() return { hitmarker = true, killfeed = true, killcam = false } end)
    T.deepEqual(envois(sb), { false }, 'chargement, killcam coupée : préférence envoyée au serveur')
end

-- Killcam active (valeur par défaut) : rien à dire au serveur.
do
    local sb = client(function() return { hitmarker = true, killfeed = true, killcam = true } end)
    T.deepEqual(envois(sb), {}, 'chargement, killcam active : aucun envoi')
end

-- Export absent, en erreur ou réponse illisible : aucun plantage, aucun envoi.
for nom, lire in pairs({
    ['export absent'] = false,
    ['export en erreur'] = function() error('gf_ui arrêté') end,
    ['réponse illisible'] = function() return 'x' end,
}) do
    local ok, sb = pcall(client, lire or nil)
    T.check(ok, nom .. ' : capture.lua se charge sans erreur (' .. tostring(sb) .. ')')
    if ok then T.deepEqual(envois(sb), {}, nom .. ' : aucun envoi') end
end

-- Changement dans les Paramètres : transmis aussitôt, dans les deux sens.
do
    local sb = client(function() return { killcam = true } end)
    sb:emit('gf_ui:prefsChanged', { hitmarker = true, killfeed = true, killcam = false })
    T.deepEqual(envois(sb), { false }, 'prefsChanged : killcam coupée transmise')
    sb:emit('gf_ui:prefsChanged', { hitmarker = true, killfeed = true, killcam = true })
    T.deepEqual(envois(sb), { false, true }, 'prefsChanged : killcam réactivée transmise')

    -- Un changement qui ne dit rien de lisible sur la killcam n'envoie rien.
    sb:emit('gf_ui:prefsChanged', 'x')
    sb:emit('gf_ui:prefsChanged', nil)
    sb:emit('gf_ui:prefsChanged', { killcam = 'non' })
    T.deepEqual(envois(sb), { false, true }, 'prefsChanged illisible : aucun envoi')
end

T.finish('killcam préférence')
