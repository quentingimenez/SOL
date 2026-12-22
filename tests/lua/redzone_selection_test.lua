-- Le casier avertit la Redzone après une écriture. Les vrais serveurs gf_core
-- et gf_redzone doivent lire le choix courant et les droits une seule fois.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T, M = require('assert'), require('monde')
local src = 7
local choix, obtenues, chargeur = {}, { 'dbcarrot' }, 'grand'
local emplacements, droits = 0, 0
local monde = M.nouveau({ 'gf_core', 'gf_redzone' }, { exports = { gf_inventory = {
    GetEquipped = function(id)
        T.equal(id, src, 'casier du bon joueur')
        emplacements = emplacements + 1
        return choix
    end,
    GetObtained = function(id)
        T.equal(id, src, 'droits du bon joueur')
        droits = droits + 1
        return obtenues
    end,
    GetWeaponAccessories = function(_, id)
        if id == 'dbcarrot' then return { 'origine' }, { chargeur } end
        return {}, {}
    end,
} } })
local joueur = monde:joueur(src)
local armes = monde.configs.gf_core.Weapons
monde:mode(src, 'redzone')
local apparition = monde:recus('gf_core:spawn', src)[1][1]
local defaut = monde.configs.gf_redzone.Loadout
for i, arme in ipairs(defaut.weapons) do
    T.deepEqual(apparition.weapons[i], { name = arme[1], ammo = arme[2] }, 'apparition sans choix')
end
T.equal(apparition.armour, defaut.armour, 'gilet de Redzone sans choix')
local carte = monde:recus('gf_redzone:map', src)[1][1]
joueur.pos.x, joueur.pos.y = carte.center.x + carte.radius + 2, carte.center.y

local function changer(a, b)
    emplacements, droits = 0, 0
    monde:vider()
    monde:natif('gf_inventory:selectionChanged', src)
    local messages = monde:recus('gf_core:updateWeapons', src)
    local attendu = a and 1 or 0
    T.equal(#messages, attendu, 'un seul remplacement si autorisé')
    T.equal(emplacements, attendu, 'lectures des emplacements')
    T.equal(droits, attendu, 'lectures des armes possédées')
    if not a then return end
    local liste = messages[1][1]
    T.equal(#liste, 2, 'deux armes')
    T.equal(liste[1].name, armes[a].name, 'premier emplacement')
    T.equal(liste[2].name, armes[b].name, 'deuxième emplacement')
    if a == 'dbcarrot' then
        T.equal(liste[1].components[#liste[1].components], chargeur, 'chargeur actuel')
        T.deepEqual(liste[1].removeComponents, { 'origine' }, 'chargeur à enlever')
    end
end
choix = { 'dbcarrot', 'appistol' }
changer('dbcarrot', 'appistol')
chargeur = 'petit'
changer('dbcarrot', 'appistol')
obtenues = {}
changer('appistol', 'special')
choix = {}
changer('special', 'appistol')
joueur.pos.x = carte.center.x + carte.radius + 1
changer()
T.equal(#monde:recus('gf_ui:notify', src), 1, 'application reportée à la limite du combat')
monde:mode(src, 'lobby')
changer()
T.equal(#monde:recus('gf_ui:notify', src), 0, 'aucune notification en dehors du mode')
choix = { 'appistol', 'special' }
monde:mode(src, 'redzone')
apparition = monde:recus('gf_core:spawn', src)[1][1]
T.equal(apparition.weapons[1].name, armes.appistol.name, 'choix enregistré à la réapparition')
T.equal(apparition.armour, monde.configs.gf_core.SelectionArmour, 'gilet avec choix')
T.deepEqual(monde.erreurs, {}, 'aucune erreur serveur')
T.finish('Redzone et casier')
