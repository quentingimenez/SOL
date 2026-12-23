-- Un catalogue de 300 armes et 50 armes débloquées. Comme dans gf_core,
-- chaque lecture de propriété relit GetObtained et ajoute l'arme de départ.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T, F = require('assert'), require('fivem')
local commandes, possedees = {}, {}
local lectures, controles, tris, ecritures = 0, 0, 0, 0
local function arme(i) return { id = 'a' .. i, name = 'WEAPON_' .. i, label = 'Arme ' .. i } end
for i = 2, 51 do possedees[#possedees+1] = { weapon_id = arme(i).id } end
local core = {
    Peut = function(_, src) return src == 1 end,
    GetWeaponCatalog = function()
        local resultat = {}
        for i = 1, 300 do resultat[i] = arme(i) end
        return resultat
    end,
    GetMode = function() return 'lobby' end,
    Notify = function() end,
}
local sb = F.sandbox({
    resource = 'gf_inventory',
    exports = { gf_core = core, gf_db = require('visites')({base = { Pret = function() return true end }}) },
    globals = {
        GetResourceState = function() return 'started' end,
        GetPlayerName = function() return 'Test' end,
        GetPlayerIdentifiers = function() return { 'fivem:100001' } end,
        RegisterCommand = function(nom, fn) commandes[nom] = fn end,
        json = { decode = function() return { version = 2, choices = { clip = 'chargeur' } } end },
        table = setmetatable({ sort = function(...) tris = tris+1 return table.sort(...) end }, {__index = table}),
        MySQL = {
            query = { await = function(sql)
                if sql:find('gf_player_weapons', 1, true) then return possedees end
                if sql:find('gf_weapon_accessories', 1, true) then return {{weapon_id = 'a2', selections = '{}'}} end
                return {}
            end },
            single = { await = function() return { slot1 = 'a51', slot2 = 'a1' } end },
            prepare = { await = function() ecritures = ecritures + 1 end },
            update = { await = function() ecritures = ecritures + 1 return 1 end },
        },
    },
})
function core:GetOwnedWeapons(src)
    lectures = lectures + 1
    local liste = { arme(1) }
    for _, id in ipairs(sb.provided.GetObtained(src)) do liste[#liste+1] = arme(id:sub(2)) end
    return liste
end
function core:OwnsWeapon(src, id)
    controles = controles + 1
    local index = { a1 = true }
    for _, obtenu in ipairs(sb.provided.GetObtained(src)) do index[obtenu] = true end
    return index[id] == true
end
sb:load('server-data/resources/[sol]/gf_db/visites.lua')
sb:load('server-data/resources/[sol]/gf_core/rate_limit.lua')
for _, nom in ipairs({'accessories', 'coloris', 'custom', 'server', 'dons'}) do
    sb:load('server-data/resources/[sol]/gf_inventory/' .. nom .. '.lua')
end

commandes.armes(2)
T.equal(lectures, 0, 'aucune lecture si la permission manque')
commandes.armes(1)
local liste = sb.sent[1].args[1]
T.equal(#liste, 300, 'catalogue intégral')
for i, a in ipairs(liste) do T.equal(a.owned, i <= 51, 'propriété de ' .. a.id) end
T.equal(lectures, 1, 'une seule lecture pour /armes')
T.equal(controles, 0, 'aucun contrôle individuel du catalogue')
T.equal(tris, 1, 'un tri initial')
lectures, controles, tris = 0, 0, 0
T.deepEqual(sb.provided.GetEquipped(1), {'a51','a1'}, 'emplacements dans leur ordre, arme de départ comprise')
T.equal(lectures, 0, 'aucune fiche complète pour les emplacements')
T.equal(controles, 2, 'contrôle léger des deux emplacements')
T.equal(tris, 0, 'aucun tri sans changement')
local filtre = { a1=true, a2=true, a52=true, autre=true }
local extraits, extraitsClips = sb.provided.GetObtained(1,filtre)
T.deepEqual(extraits, {'a2'}, 'seule l’arme possédée et demandée est renvoyée')
T.deepEqual(extraitsClips, {a2='chargeur'}, 'chargeur de la seule arme demandée')
local rien, aucun = sb.provided.GetObtained(1,{})
T.deepEqual(rien, {}, 'filtre vide')
T.deepEqual(aucun, {}, 'aucun chargeur hors filtre')
T.equal(tris, 0, 'aucun tri pour une lecture ciblée')
local avant = sb.provided.GetObtained(1)
avant[1] = 'absente'
local apres, clips = sb.provided.GetObtained(1)
T.deepEqual(clips, { a2 = 'chargeur' }, 'chargeurs transmis avec les identifiants')
T.equal(apres[1], 'a10', 'liste triée indépendante de celle du consommateur')
T.equal(#apres, 50, 'les armes de départ ne sont pas un gain')
local ok, statut = sb.provided.GiveWeaponToLocker(1, 'a52', 'crate')
T.check(ok and statut == 'granted' and ecritures == 1, 'une seule écriture pour une remise')
T.deepEqual(sb.provided.GetObtained(1,{a52=true}),{'a52'},'remise visible immédiatement')
T.equal(tris,0,'la lecture ciblée après remise ne construit pas le catalogue')
T.equal(#sb.provided.GetObtained(1), 51, 'arme ajoutée dans le cache')
T.equal(tris, 1, 'un seul nouveau tri après remise')
sb:emit('playerDropped')
local vide, sansChargeur = sb.provided.GetObtained(1)
T.deepEqual(vide, {}, 'aucun cache hérité à la déconnexion')
T.deepEqual(sansChargeur, {}, 'aucun chargeur hérité à la déconnexion')
T.deepEqual(sb.provided.GetEquipped(1), {}, 'aucun emplacement hérité')
T.finish('Coût du casier et du catalogue')
