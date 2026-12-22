-- La page conserve les formes du viseur. Seul le masquage du point GTA
-- doit être renouvelé à chaque image où le profil est visible.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local T = require('assert')
local root = 'server-data/resources/[sol]/gf_menu/'
local masques, couches = 0, {}
local function no() return false end
local sb = F.sandbox({globals={
    GetHashKey = function(name) return name end,
    GetResourceKvpString = no, SetResourceKvp = no, DeleteResourceKvp = no,
    json = { encode = function() return '{}' end },
    IsPauseMenuActive = no, IsEntityDead = no, IsPedInAnyVehicle = no,
    PlayerPedId = function() return 1 end,
    GetSelectedPedWeapon = function() return 2 end,
    IsPedArmed = function() return true end, GetWeapontypeGroup = no,
    HideHudComponentThisFrame = function(id) assert(id == 14) masques = masques + 1 end,
    SetNuiZindex = function(index) couches[#couches + 1] = index end,
    Wait = coroutine.yield,
}})
sb:load(root .. 'crosshair_regles.lua')
sb:load(root .. 'crosshair.lua')
local tick = coroutine.wrap(sb.threads[1])
local function appliquer(x)
    local rects = {}
    for i = 1, 18 do rects[i] = {x=x, y=i, w=2, h=4, r=255, g=i, b=90, a=200} end
    assert(sb:nuiCall('crosshairAppliquer', {reglages={}, rects=rects}).ok)
    return rects
end

local function verifier(formes, images, situation)
    local avant = #sb.nuiMessages
    for _ = 1, images do
        local precedent = masques
        T.equal(tick(), formes and 0 or 75, situation .. ' / attente')
        T.equal(masques - precedent, formes and 1 or 0, situation .. ' / masquage par image')
        T.equal(#sb.nuiMessages, avant + 1, situation .. ' / un seul envoi dès la première image')
    end
    T.deepEqual(sb.nuiMessages[avant + 1], {type='reticuleJeu', formes=formes}, situation)
end

verifier(false, 2, 'démarrage sans profil')
local premier = appliquer(6)
verifier(premier, 60, 'viseur stable sur 60 images')
sb.env.GFCrosshairRegles.pagePrete()
verifier(premier, 2, 'renvoi du profil après rechargement de la page')
verifier(appliquer(-4), 2, 'remplacement du profil sans désactivation')
assert(sb:nuiCall('crosshairAppliquer', {aucun=true}).ok)
verifier(false, 2, 'retour au réticule GTA')
T.deepEqual(couches, {10000}, 'priorité NUI fixée une seule fois')
T.equal(#sb.focusCalls, 0, 'le viseur ne prend pas le focus')
T.finish('Viseur NUI et masquage du réticule GTA')
