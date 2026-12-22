-- =============================================================================
--  gf_weapons - CLIENT
--  Noms affichés des armes ajoutées et de leurs accessoires
--  (data/<ARME>/names.json, écrit par scripts/ajouter_arme.py).
-- =============================================================================
-- Le Perfo reste natif. Adapter son impact au build chargé sur le client.
local ap = joaat('WEAPON_APPISTOL')
local base = GetWeaponDamage(ap, 0)
if base > 0 then SetWeaponDamageModifier(ap, 30.0 / base) end
AddEventHandler('onClientResourceStop', function(resource)
    if resource == GetCurrentResourceName() then SetWeaponDamageModifier(ap, 1.0) end
end)

local RES = GetCurrentResourceName()
local index = LoadResourceFile(RES, 'data/index.json')
local ok, weapons = pcall(json.decode, index or '')
if ok and type(weapons) == 'table' then
    -- Plusieurs armes partagent le même libellé de pièce. Ne remplacer le
    -- texte que si la valeur fournie par le modèle suivant change.
    local labels = {}
    for _, weapon in ipairs(weapons) do
        local raw = LoadResourceFile(RES, ('data/%s/names.json'):format(weapon))
        if raw and raw ~= '' then
            local good, names = pcall(json.decode, raw)
            if good and type(names) == 'table' then
                for key, text in pairs(names) do
                    if type(key) == 'string' and type(text) == 'string' and labels[key] ~= text then
                        labels[key] = text
                        AddTextEntry(key, text)
                    end
                end
            end
        end
    end
end
