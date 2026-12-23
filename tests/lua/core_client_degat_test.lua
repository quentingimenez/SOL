-- =============================================================================
--  gf_core/client.lua : dégât rendu par le serveur (gf_core:degat).
--  Un joueur vivant, ni protégé ni spectateur, reçoit un entier positif une
--  seule fois, avec ApplyDamageToPed(ped, degat, true). Dans tous les autres
--  cas, rien n'est appliqué.
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/core_client_degat_test.lua
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')

local dossier = (os.getenv('GF_ROOT') or '.') .. '/server-data/resources/[sol]/gf_core/'

-- Un client neuf : écouteurs par nom d'événement, appels à ApplyDamageToPed, et
-- `etat.mort` que le test peut changer. Les natives absentes ne font rien.
local function client()
    local handlers, appels, etat = {}, {}, { mort = false }
    local function ecouter(nom, fn)
        local precedent = handlers[nom]
        handlers[nom] = precedent and function(...) precedent(...) fn(...) end or fn
    end
    -- Modules client chargés avant client.lua dans le manifeste : seuls leurs
    -- noms globaux sont utiles ici, leurs fonctions ne font rien.
    local function module()
        return setmetatable({}, { __index = function() return function() end end })
    end
    local marqueur = { recover = function() return nil end, isBad = function() return false end }
    -- Les threads du chargement (boucles du HUD) ne tournent pas. Le corps du spawn,
    -- lui, s'exécute tout de suite : `synchrone` passe à vrai après le chargement.
    -- Les attentes (fondu, chargement du modèle) rendent la main sans durer : au-delà
    -- d'un budget, une erreur coupe la boucle.
    local synchrone, attentes = false, 0
    local api = {}
    local env = setmetatable({
        Config = {},
        exports = function(nom, fn) api[nom] = fn end,
        LocalPlayer = { state = {} },
        joaat = function(nom) return #tostring(nom) end,
        CrashMarker = { new = function() return marqueur end },
        GFChute = module(),
        RegisterNetEvent = function(nom, fn) if fn then ecouter(nom, fn) end end,
        AddEventHandler = ecouter,
        CreateThread = function(fn) if synchrone then fn() end end,
        Wait = function()
            attentes = attentes + 1
            if attentes > 1000 then error('attente sans fin (test)') end
        end,
        GetGameTimer = function() return 0 end,
        IsScreenFadedOut = function() return true end,
        HasModelLoaded = function() return true end,
        PlayerPedId = function() return 10 end,
        PlayerId = function() return 0 end,
        IsEntityDead = function() return etat.mort end,
        ApplyDamageToPed = function(ped, degat, armure)
            appels[#appels + 1] = { ped = ped, degat = degat, armure = armure }
        end,
    }, { __index = function(_, cle) return _G[cle] or function() end end })
    assert(loadfile(dossier .. 'config.lua', 't', env))()
    assert(loadfile(dossier .. 'client.lua', 't', env))()
    synchrone = true
    return { handlers = handlers, appels = appels, etat = etat, env = env, api = api, marqueur = marqueur }
end

local function degat(c, valeur) c.handlers['gf_core:degat'](valeur) end

-- Vivant, ni protégé ni spectateur : le dégât est appliqué une fois, armure d'abord.
do
    local c = client()
    degat(c, 30)
    T.equal(#c.appels, 1, 'vivant : dégât appliqué une fois')
    T.equal(c.appels[1] and c.appels[1].degat, 30, 'vivant : montant reçu')
    T.equal(c.appels[1] and c.appels[1].armure, true, 'vivant : armure d\'abord')
end

-- Touche mortelle : le serveur rend 200 (vie et gilet pleins) ; le client l'applique tel quel.
do
    local c = client()
    degat(c, 200)
    T.equal(#c.appels, 1, 'mortel : dégât appliqué une fois')
    T.equal(c.appels[1] and c.appels[1].degat, 200, 'mortel : 200 appliqué tel quel')
end

-- Protégé : aucun dégât.
do
    local c = client()
    c.handlers['gf_core:setProtected'](true)
    degat(c, 30)
    T.equal(#c.appels, 0, 'protégé : aucun dégât')
end

-- Spectateur : aucun dégât (le spawn en spectateur pose le drapeau).
do
    local c = client()
    c.handlers['gf_core:spawn']({ x = 0, y = 0, z = 0, heading = 0, spectator = true })
    degat(c, 30)
    T.equal(#c.appels, 0, 'spectateur : aucun dégât')
end

-- Spectateur dont la protection est levée (le spawn pose les deux) : le drapeau de
-- spectateur seul bloque le dégât.
do
    local c = client()
    c.handlers['gf_core:spawn']({ x = 0, y = 0, z = 0, heading = 0, spectator = true })
    c.handlers['gf_core:setProtected'](false)
    degat(c, 30)
    T.equal(#c.appels, 0, 'spectateur non protégé : aucun dégât')
end

-- Mort : aucun dégât.
do
    local c = client()
    c.etat.mort = true
    degat(c, 30)
    T.equal(#c.appels, 0, 'mort : aucun dégât')
end

-- Valeur qui n'est pas un entier positif : aucun dégât.
do
    local c = client()
    for _, valeur in ipairs({ 1.5, 0, -3, '30', true }) do
        degat(c, valeur)
    end
    T.equal(#c.appels, 0, 'valeur invalide : aucun dégât')
end

-- Les deux demandes du moteur, lors du spawn et via GiveModeVehicle,
-- doivent être libérées, y compris si le délai expire en cours de chargement.
for _, charge in ipairs({ false, true }) do
    local c = client()
    local demandes, finies, creees, termines, horloge = {}, {}, 0, 0, 0
    c.marqueur.begin = function() end
    c.marqueur.finish = function() termines = termines + 1 end
    c.env.GetGameTimer = function() horloge = horloge + 1000 return horloge end
    c.env.RequestModel = function(hash) demandes[#demandes + 1] = hash end
    c.env.SetModelAsNoLongerNeeded = function(hash) finies[#finies + 1] = hash end
    c.env.IsModelInCdimage = function() return true end
    c.env.IsModelAVehicle = function() return true end
    c.env.GlobalState = {}
    c.env.HasModelLoaded = function() return charge end
    c.env.CreateVehicle = function() creees = creees + 1 return 0 end
    c.handlers['gf_core:spawn']({ x = 0, y = 0, z = 0, spectator = true })
    c.api.GiveModeVehicle('modele_test', 1, 2, 3)
    T.equal(#demandes, 2, 'deux demandes de modèle')
    T.equal(#finies, 2, 'les deux demandes sont libérées')
    T.equal(finies[1], demandes[1], 'même modèle de joueur')
    T.equal(finies[2], demandes[2], 'même modèle de véhicule')
    T.equal(creees, charge and 1 or 0, 'aucune création sans chargement')
    T.equal(termines, 1, 'un seul retrait du marqueur de chargement')
end

T.finish('gf_core client : dégât rendu et modèles libérés')
