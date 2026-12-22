local root = os.getenv('GF_ROOT') or '.'
local base = root .. '/server-data/resources/[sol]/'
local function readFile(resource, path)
    local file = io.open(base .. resource .. '/' .. path, 'rb')
    if not file then return nil end
    local text = file:read('*a')
    file:close()
    return text
end
local env = setmetatable({
    LoadResourceFile = readFile,
    exports = { gf_weapons = { GetWeaponMeta = function(_, name)
        return readFile('gf_weapons', 'data/' .. name .. '/weapons.meta')
    end } },
}, { __index = _G })
assert(loadfile(base .. 'gf_inventory/accessories.lua', 't', env))()
local catalog = env.WeaponAccessories.catalog('WEAPON_SPECIALCARBINE')
assert(catalog.clip and #catalog.clip.options == 2 and catalog.sight and catalog.grip and catalog.light)
assert(env.WeaponAccessories.validate(catalog, { clip = 'GF_SPECIALCARBINE_CLIP_60' }), 'SPECIALCARBINE : chargeur 60')
assert(not next(env.WeaponAccessories.catalog('WEAPON_CARBINERIFLE')), 'arme GTA retirée : aucun accessoire')
local ap = env.WeaponAccessories.catalog('WEAPON_APPISTOL')
assert(ap.clip and #ap.clip.options == 2 and ap.light and ap.suppressor, 'accessoires du pistolet perforant')
assert(env.WeaponAccessories.validate(ap, { clip = 'COMPONENT_APPISTOL_CLIP_02' }), 'chargeur GTA étendu du perforant')
local oldAp = env.WeaponAccessories.validate(ap, { clip = 'GF_APPISTOL_CLIP_60' })
assert(oldAp and oldAp.clip == 'COMPONENT_APPISTOL_CLIP_01', 'pas de chargeur 60 sur le perforant')
local shotgun = env.WeaponAccessories.catalog('WEAPON_BFSHOTTYPINK')
assert(shotgun.clip and shotgun.clip.hidden, 'chargeur fixe du fusil à pompe masqué')
local oldShotgun = env.WeaponAccessories.validate(shotgun, { clip = 'GF_BFSHOTTYPINK_CLIP_60' })
assert(oldShotgun and oldShotgun.clip == shotgun.clip.default, 'ancien choix remplacé par le chargeur original')
local oldClip = env.WeaponAccessories.validate(catalog, { clip = 'COMPONENT_SPECIALCARBINE_CLIP_03' })
assert(oldClip and oldClip.clip == 'GF_SPECIALCARBINE_CLIP_60', 'ancien chargeur conservé avec limite de 60')
assert(env.WeaponAccessories.validate(catalog, { sight = 'COMPONENT_AT_SCOPE_MEDIUM', grip = '' }))
assert(not env.WeaponAccessories.validate(catalog, { sight = 'COMPONENT_AT_PI_SUPP' }), 'refuser un composant incompatible')
assert(not env.WeaponAccessories.validate(catalog, { clip = '' }), 'refuser un chargeur vide')
assert(not env.WeaponAccessories.validate(catalog, { unknown = 'COMPONENT_AT_SCOPE_MEDIUM' }), 'refuser une catégorie inconnue')
local custom = env.WeaponAccessories.catalog('WEAPON_GHOSTFAIR','mythique')
assert(custom.sight and custom.suppressor, 'composants du pack')
assert(env.WeaponAccessories.validate(custom, { suppressor = 'COMPONENT_AT_GHOSTFAIR_SUPP' }))
-- Les mitraillettes mythiques ont aussi leur chargeur de 60.
assert(env.WeaponAccessories.validate(custom, { clip = 'GF_GHOSTFAIR_CLIP_60' }), 'chargeur 60 sur le Honey Badger')
local scar = env.WeaponAccessories.catalog('WEAPON_SCARH','legendaire')
assert(scar.clip and #scar.clip.options == 2, 'chargeurs du SCAR-H')
assert(scar.sight and #scar.sight.options >= 2, 'viseurs du SCAR-H')
assert(env.WeaponAccessories.validate(scar, { sight = 'COMPONENT_AT_SCOPE_LARGE' }), 'lunette longue portée')
local legacyScope = env.WeaponAccessories.validate(scar, { sight = 'COMPONENT_AT_SCOPE_MAX' })
assert(legacyScope and legacyScope.sight == 'GF_SCARH_SCOPE_TALL', 'lunette de sniper conservée et adaptée')
assert(scar.clip.default=='GF_SCARH_CLIP_60' and scar.clip.applyDefault)
assert(scar.sight.default=='SCARH_AIMPOINT' and scar.sight.applyDefault)
assert(scar.light and scar.suppressor and scar.grip, 'autres accessoires du SCAR-H')
assert(env.WeaponAccessories.validate(scar, { clip = 'GF_SCARH_CLIP_60' }), 'chargeur 60 du SCAR-H')
local oldScarClip = env.WeaponAccessories.validate(scar, { clip = 'SCARH_BETAMAG' })
assert(oldScarClip and oldScarClip.clip == 'GF_SCARH_CLIP_60', 'ancien chargeur SCAR-H adapté')
local angel = env.WeaponAccessories.catalog('WEAPON_ANGEL9VVSPINK')
assert(not env.WeaponAccessories.validate(angel, { clip = 'GF_ANGEL9VVSPINK_CLIP_60' }), 'pas de chargeur 60 sur l Angel Pink')
local rrc3 = env.WeaponAccessories.catalog('WEAPON_RRC3_ACHROMIC','mythique')
assert(env.WeaponAccessories.validate(rrc3, { clip = 'GF_RRC3_ACHROMIC_CLIP_60' }), 'chargeur 60 sur le RRC3')
assert(custom.clip.applyDefault and rrc3.clip.applyDefault and not catalog.clip.applyDefault)
assert(rrc3.suppressor.applyDefault and rrc3.sight.applyDefault and rrc3.grip.applyDefault,
    'accessoires RRC3 installés par défaut et amovibles')
assert(env.WeaponAccessories.validate(rrc3, { suppressor = '', sight = '', grip = '' }), 'RRC3 sans accessoires')
local wolf = env.WeaponAccessories.catalog('WEAPON_WOLFRIFLE')
assert(not wolf.clip, 'Wolf Rifle garde son chargeur fixe de 100 balles')
assert(wolf.suppressor.applyDefault and env.WeaponAccessories.validate(wolf, { suppressor = '' }),
    'silencieux Wolf installé par défaut et amovible')
local ak = env.WeaponAccessories.catalog('WEAPON_AKFEMVVSBLUE')
assert(not ak.clip, 'arme de 100 balles : ne pas proposer de chargeur 60')
local queen = env.WeaponAccessories.catalog('WEAPON_QUEENBEE16YELLOW')
assert(queen.suppressor and queen.suppressor.applyDefault
    and queen.suppressor.default == 'COMPONENT_AT_QUEENBEE16YELLOW_SUPP', 'silencieux initial mais amovible')
assert(env.WeaponAccessories.validate(queen, { suppressor = '' }), 'le silencieux peut être retiré')
assert(not next(env.WeaponAccessories.catalog('../invalid')), 'refuser les chemins invalides')
assert(loadfile(base .. 'gf_core/config.lua', 't', env))()
assert(loadfile(base .. 'gf_core/config_serveur.lua', 't', env))()
assert(loadfile(base .. 'gf_core/config_degats.lua', 't', env))()
local total = 0
for id, profil in pairs(env.Config.Profils) do
    local name = env.Config.Weapons[id].name
    local groups = env.WeaponAccessories.catalog(name, profil.rarete)
    local xml = readFile('gf_weapons','data/' .. name .. '/weapons.meta')
    local extended = 'GF_' .. name:sub(8) .. '_CLIP_60'
    if xml and xml:find(extended,1,true) then
        local premium = profil.rarete == 'legendaire' or profil.rarete == 'mythique'
        assert(groups.clip and (groups.clip.default == extended) == premium, name)
        if premium then total = total+1 end
    end
end
assert(total >= 16)
print('Accessoires : compatibilités, pack personnalisé et validation serveur vérifiées')
