local root = os.getenv('GF_ROOT') or '.'
local base = root .. '/server-data/resources/[sol]/'
local handlers, localEvents, exported, changes, saves = {}, {}, {}, 0, 0
local stored = { sight = 'COMPONENT_AT_SCOPE_MEDIUM' }
local casierEnvoye
local equipements = {}
local clientEvents = {}  -- { { nom, cible, data } } hors casier
local buckets = { [1] = 1007 }
local customsEnregistrees = {}
local mode, outside, tick = 'redzone', false, 0
local lecturesPossession = 0
local tris, avis = 0, 0
local core = {
    OwnsWeapon = function(_, _, id) lecturesPossession = lecturesPossession + 1 return id == 'special' end,
    GetWeaponCatalog = function() return { { id = 'special', name = 'WEAPON_SPECIALCARBINE' } } end,
    GetOwnedWeapons = function()
        lecturesPossession = lecturesPossession + 1
        return { { id = 'special', name = 'WEAPON_SPECIALCARBINE' } }
    end,
    GetMode = function() return mode end,
    Notify = function() avis = avis + 1 end,
}
local ex = { gf_core = core, gf_db = dofile('tests/lua/lib/comptes.lua')({ Pret = function() return true end }),
    gf_redzone = { CanChangeWeapons = function() return outside end },
    gf_weapons = { GetWeaponMeta = function(_, name) return nil end },
    gf_lobby = { RestoreLobbyWorld = function(_, src) buckets[src] = 1007 return true end } }
setmetatable(ex, { __call = function(_, name, fn) exported[name] = fn end })
local env = setmetatable({
    exports = ex, source = 1,
    table = setmetatable({ sort = function(...) tris = tris + 1 return table.sort(...) end }, { __index = table }),
    json = { encode = function(value) stored = value return 'stored' end, decode = function() return stored end },
    MySQL = { query = { await = function(query)
        if query:find('gf_weapon_accessories', 1, true) and stored then
            return { { weapon_id = 'special', selections = 'stored' } }
        end
        return {}
    end }, single = { await = function() end },
        prepare = { await = function() saves = saves + 1 end } },
    GetResourceState = function() return 'started' end,
    GetPlayerIdentifiers = function() return { 'license:test' } end,
    GetPlayerName = function() return 'Test' end,
    GetGameTimer = function() tick = tick + 1000 return tick end,
    RegisterNetEvent = function(name, fn) handlers[name] = fn end,
    RegisterCommand = function() end, AddEventHandler = function(name, fn) localEvents[name] = fn end,
    TriggerClientEvent = function(name, cible, data)
        if name == 'gf_inventory:locker' then casierEnvoye = data
        else clientEvents[#clientEvents + 1] = { nom = name, cible = cible, data = data } end
    end,
    GetCurrentResourceName = function() return 'gf_inventory' end,
    GetPlayerRoutingBucket = function(src) return buckets[src] or 0 end,
    SetPlayerRoutingBucket = function(src, b) buckets[src] = b end,
    SetRoutingBucketPopulationEnabled = function() end,
    SetRoutingBucketEntityLockdownMode = function() end,
    GFGarage = {
        possedes = function() return { { model = 'gt', label = 'GT', rarete = 'epique' } } end,
        equiper = function(src, modele) equipements[#equipements + 1] = { src = src, modele = modele } return true end,
        custom = function(_, modele) return modele == 'gt' and { primary = { r = 1, g = 2, b = 3 } } or nil end,
        enregistrerCustom = function(src, modele, props)
            customsEnregistrees[#customsEnregistrees + 1] = { src = src, modele = modele, props = props }
            return true
        end,
    },
    TriggerEvent = function(name) if name == 'gf_inventory:selectionChanged' then changes = changes + 1 end end,
    LoadResourceFile = function() end,
}, { __index = _G })
assert(loadfile(base .. 'gf_inventory/accessories.lua', 't', env))()
assert(loadfile(base .. 'gf_inventory/coloris.lua', 't', env))()
assert(loadfile(base .. 'gf_core/rate_limit.lua', 't', env))()
assert(loadfile(base .. 'gf_db/visites.lua', 't', env))()
assert(loadfile(base .. 'gf_inventory/custom.lua', 't', env))()
assert(loadfile(base .. 'gf_inventory/server.lua', 't', env))()
assert(loadfile(base .. 'gf_inventory/dons.lua', 't', env))()
local set = assert(handlers['gf_inventory:setAccessories'])
set('special', { sight = 'COMPONENT_AT_SCOPE_MEDIUM' })
assert(saves == 0, 'zone de combat : écriture refusée')
outside = true
set('special', { sight = 'COMPONENT_AT_PI_SUPP' })
assert(saves == 0, 'composant incompatible refusé')
local _, anciennes = exported.GetWeaponAccessories(1,'special','WEAPON_SPECIALCARBINE')
assert(#anciennes==0,'ancien réglage ignoré')
local avantRefus = avis
set('other', { sight = 'COMPONENT_AT_SCOPE_MEDIUM' })
assert(saves == 0, 'arme non possédée refusée')
assert(avis == avantRefus, 'une arme absente ne provoque pas de fausse erreur de base')
lecturesPossession = 0
set('special', { sight = 'COMPONENT_AT_SCOPE_MEDIUM' })
assert(saves == 1 and changes == 1, 'choix valide enregistré')
assert(lecturesPossession == 2, 'une lecture avant écriture et une pour le casier actualisé, obtenu ' .. lecturesPossession)
assert(stored.version == 2 and stored.choices.sight == 'COMPONENT_AT_SCOPE_MEDIUM', 'format relu après admission Cfx')
local remove, add = exported.GetWeaponAccessories(1, 'special', 'WEAPON_SPECIALCARBINE')
assert(#remove == 1 and remove[1] == 'COMPONENT_AT_SCOPE_MEDIUM' and add[1] == remove[1], 'composant transmis')
mode = 'attack'
set('special', { sight = '' })
assert(saves == 2, 'choix enregistrable en attaque')
local _, clipsAvant = exported.GetObtained(1)
assert(clipsAvant.special == nil, 'aucun chargeur initial')
tris = 0
set('special', { clip = 'GF_SPECIALCARBINE_CLIP_60' })
local _, clipsApres = exported.GetObtained(1)
assert(clipsApres.special == 'GF_SPECIALCARBINE_CLIP_60', 'nouveau chargeur visible sans nouvelle remise')
set('special', { sight = '' })
local _, clipsRetires = exported.GetObtained(1)
assert(clipsRetires.special == nil, 'chargeur retiré sans nouvelle remise')
assert(tris == 0, 'aucun tri pour un changement de chargeur')
localEvents.playerDropped()
casierEnvoye = nil
handlers['gf_inventory:requestLocker']()
assert(casierEnvoye and casierEnvoye.vehicles and casierEnvoye.vehicles[1].model == 'gt',
    'le casier envoyé contient les voitures du garage')
casierEnvoye = nil
local equiperVoiture = assert(handlers['gf_inventory:equipVehicle'], 'événement gf_inventory:equipVehicle absent')
equiperVoiture('gt')
assert(#equipements == 1 and equipements[1].src == 1 and equipements[1].modele == 'gt', 'équipement transmis au garage')
assert(casierEnvoye and casierEnvoye.vehicles, 'casier renvoyé après équipement')
equiperVoiture({ 'pas', 'un', 'texte' })
assert(#equipements == 1, 'modèle non textuel ignoré')

-- Bouton CUSTOM : monde privé, menu de gf_vehicles limité à cette voiture
-- (au lobby seulement ; les mondes sont testés par custom_monde_test.lua).
mode = 'lobby'
local ouvrirCustom = assert(handlers['gf_inventory:customVehicle'], 'événement gf_inventory:customVehicle absent')
local enregistrer = assert(handlers['gf_inventory:saveVehicleCustom'], 'événement gf_inventory:saveVehicleCustom absent')
local fermer = assert(handlers['gf_inventory:customClosed'], 'événement gf_inventory:customClosed absent')

local function dernier(nom)
    for i = #clientEvents, 1, -1 do if clientEvents[i].nom == nom then return clientEvents[i] end end
end

enregistrer('gt', { primary = { r = 9, g = 9, b = 9 } })
assert(#customsEnregistrees == 0, 'enregistrement refusé hors du menu CUSTOM')

ouvrirCustom('pasamoi')
assert(dernier('gf_vehicles:openMenu') == nil and buckets[1] == 1007, 'voiture non possédée : rien ne s’ouvre')

ouvrirCustom('gt')
local ouvert = dernier('gf_vehicles:openMenu')
assert(ouvert and ouvert.cible == 1 and ouvert.data.joueur == true and ouvert.data.base == 'gt',
    'menu ouvert en mode joueur sur la voiture choisie')
assert(ouvert.data.customs.gt.primary.r == 1, 'custom enregistrée transmise au menu')
assert(buckets[1] ~= 1007 and buckets[1] ~= 0, 'monde privé pendant la custom')

local edition=assert(ouvert.data.edition)
enregistrer('gt', {})
fermer()
assert(#customsEnregistrees==0 and buckets[1]~=1007,'édition obligatoire')
enregistrer('autre', { primary = {} }, edition)
assert(#customsEnregistrees == 0, 'seule la voiture ouverte peut être enregistrée')
enregistrer('gt', { primary = { r = 9, g = 9, b = 9 } }, edition)
assert(#customsEnregistrees == 1 and customsEnregistrees[1].modele == 'gt', 'custom transmise au garage')

fermer(edition)
assert(buckets[1] == 1007, 'retour au monde d’avant (lobby)')
enregistrer('gt', { primary = {} })
assert(#customsEnregistrees == 1, 'plus d’enregistrement après la fermeture')

-- Menu fermé sans prévenir le serveur (ressource relancée, plantage) : une
-- nouvelle ouverture referme d'abord l'ancienne session, sans perdre le monde d'origine.
local avant = #clientEvents
ouvrirCustom('gt')
ouvrirCustom('gt')
local ouvertures = 0
for i = avant + 1, #clientEvents do
    if clientEvents[i].nom == 'gf_vehicles:openMenu' then ouvertures = ouvertures + 1 end
end
assert(ouvertures == 2, 'session restée ouverte : le menu se rouvre quand même')
fermer(dernier('gf_vehicles:openMenu').data.edition)
assert(buckets[1] == 1007, 'retour au monde d’origine, pas au monde privé')

-- Arrêt de gf_inventory pendant une custom : personne ne reste dans le monde privé.
ouvrirCustom('gt')
assert(buckets[1] ~= 1007, 'dans le monde privé')
localEvents.onResourceStop('gf_inventory')
assert(buckets[1] == 1007, 'arrêt de la ressource : retour au monde d’origine')
remove, add = exported.GetWeaponAccessories(1, 'special', 'WEAPON_SPECIALCARBINE')
assert(#remove == 1 and #add == 0, 'choix restauré après reconnexion')
-- Le mode, la liste des armes et les emplacements sont obtenus par des exports.
-- S'ils rendent la main, aucune commande ne doit passer à la visite suivante.
do
    local jeton = 'menu'
    ex.gf_db = dofile('tests/lua/lib/comptes.lua')({ Pret = function() return true end }, function()
        return 'fivem:2001', jeton, 10020
    end)
    local total, messages = saves, #clientEvents
    core.GetMode = function() jeton = 'nouveau' return 'lobby' end
    ouvrirCustom('gt')
    assert(buckets[1] == 1007 and #clientEvents == messages, 'aucun transfert après la vérification du mode')
    core.GetMode = function() return 'lobby' end
    local possede = core.GetOwnedWeapons
    core.GetOwnedWeapons = function() jeton = 'autre' return possede() end
    set('special', { sight = '' })
    assert(saves == total, 'aucune écriture des accessoires après reconnexion')
    core.GetOwnedWeapons = possede
    core.ResolveSelection = function() jeton = 'suivant' return {} end
    handlers['gf_inventory:equip'](1, 'special')
    assert(saves == total, 'aucune écriture des emplacements après reconnexion')
end
print('Accessoires : propriété, zone, validation et application serveur vérifiées')
