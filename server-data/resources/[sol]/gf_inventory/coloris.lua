-- Coloris d'une même arme (familles de gf_menu/html/data/coloris.json, générées
-- par scripts/coloris_armes.py) : débloquer une arme donne toute sa famille.
-- Module pur, sans native FiveM : testé par tests/lua/inventory_coloris_test.lua.

GFInventaireColoris = {}

--- Familles par nom d'arme, à partir du texte JSON du fichier (vide si illisible).
--- decoder : fonction JSON → table (json.decode dans FXServer).
function GFInventaireColoris.familles(texte, decoder)
    local familles = {}
    if type(texte) ~= 'string' or type(decoder) ~= 'function' then return familles end
    local ok, data = pcall(decoder, texte)
    if not ok or type(data) ~= 'table' then return familles end
    for nom, info in pairs(data) do
        if type(nom) == 'string' and type(info) == 'table' and type(info.famille) == 'string' then
            familles[nom] = info.famille
        end
    end
    return familles
end

--- Identifiants du catalogue des autres coloris de la famille de weaponId.
--- catalogue = { { id, name }, ... } ; familles = { [nom] = famille }.
function GFInventaireColoris.autres(catalogue, familles, weaponId)
    local famille
    for _, weapon in ipairs(catalogue) do
        if weapon.id == weaponId then famille = familles[weapon.name] break end
    end
    local ids = {}
    if not famille then return ids end
    for _, weapon in ipairs(catalogue) do
        if weapon.id ~= weaponId and familles[weapon.name] == famille then ids[#ids + 1] = weapon.id end
    end
    return ids
end

--- Vrai si a et b sont deux coloris différents d'une même arme (même famille).
function GFInventaireColoris.memeFamille(catalogue, familles, a, b)
    if type(a) ~= 'string' or type(b) ~= 'string' or a == b then return false end
    local fa, fb
    for _, weapon in ipairs(catalogue) do
        if weapon.id == a then fa = familles[weapon.name] end
        if weapon.id == b then fb = familles[weapon.name] end
    end
    return fa ~= nil and fa == fb
end

--- Coloris à ajouter pour que chaque arme possédée ait toute sa famille.
--- possedees = { [id] = true } ; renvoie une liste d'identifiants sans doublon.
function GFInventaireColoris.manquants(catalogue, familles, possedees)
    local ajout, vus, debloquees = {}, {}, {}
    if not next(possedees) then return ajout end
    -- Chaque famille possédée est complétée en un seul passage collectif.
    for _, arme in ipairs(catalogue) do
        local id = arme.id
        if possedees[id] and not vus[id] then
            vus[id] = true
            local famille = familles[arme.name]
            if famille then debloquees[famille] = true end
        end
    end
    for _, arme in ipairs(catalogue) do
        local id = arme.id
        if not vus[id] and debloquees[familles[arme.name]] then
            vus[id] = true
            ajout[#ajout + 1] = id
        end
    end
    table.sort(ajout)
    return ajout
end
