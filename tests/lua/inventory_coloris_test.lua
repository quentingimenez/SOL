-- =============================================================================
--  Tests de gf_inventory/coloris.lua : débloquer une arme donne tous ses coloris.
--  Lancement : lua5.4 tests/lua/inventory_coloris_test.lua
-- =============================================================================

local root = os.getenv('GF_ROOT') or '.'
dofile(root .. '/server-data/resources/[sol]/gf_inventory/coloris.lua')

local reussis, echecs = 0, 0
local function verifier(nom, fonction)
    local ok, erreur = pcall(fonction)
    if ok then reussis = reussis + 1 else echecs = echecs + 1 print(('ECHEC  %s : %s'):format(nom, tostring(erreur))) end
end

local catalogue = {
    { id = 'augblue', name = 'WEAPON_AUGVVSBLUE' },
    { id = 'auggold', name = 'WEAPON_AUGVVSGOLD' },
    { id = 'augpink', name = 'WEAPON_AUGVVSPINK' },
    { id = 'g18red', name = 'WEAPON_G18RED' },
    { id = 'g18blue', name = 'WEAPON_G18BLUE' },
    { id = 'special', name = 'WEAPON_SPECIALCARBINE' },
}
local familles = {
    WEAPON_AUGVVSBLUE = 'AUGVVS', WEAPON_AUGVVSGOLD = 'AUGVVS', WEAPON_AUGVVSPINK = 'AUGVVS',
    WEAPON_G18RED = 'G18', WEAPON_G18BLUE = 'G18',
}

local function decoder(texte)
    -- Décodeur minimal pour le test : { "NOM": { "famille": "F" }, ... }
    local resultat = {}
    for nom, famille in texte:gmatch('"([%w_]+)"%s*:%s*{%s*"famille"%s*:%s*"([%w_]+)"') do
        resultat[nom] = { famille = famille }
    end
    return resultat
end

verifier('familles : lues depuis le JSON, vide si illisible', function()
    local f = GFInventaireColoris.familles('{"WEAPON_G18RED": {"famille": "G18"}}', decoder)
    assert(f.WEAPON_G18RED == 'G18')
    assert(next(GFInventaireColoris.familles(nil, decoder)) == nil, 'texte absent')
    assert(next(GFInventaireColoris.familles('x', function() error('json') end)) == nil, 'JSON invalide')
end)

verifier('autres : tous les coloris de la famille, sans l arme elle-même', function()
    local ids = GFInventaireColoris.autres(catalogue, familles, 'auggold')
    table.sort(ids)
    assert(#ids == 2 and ids[1] == 'augblue' and ids[2] == 'augpink', table.concat(ids, ','))
    assert(#GFInventaireColoris.autres(catalogue, familles, 'special') == 0, 'arme sans famille')
    assert(#GFInventaireColoris.autres(catalogue, familles, 'inconnue') == 0, 'arme inconnue')
end)

verifier('manquants : complète chaque famille possédée, sans doublon', function()
    local ajout = GFInventaireColoris.manquants(catalogue, familles, { augblue = true, augpink = true, g18red = true, special = true })
    assert(#ajout == 2 and ajout[1] == 'auggold' and ajout[2] == 'g18blue', table.concat(ajout, ','))
    assert(#GFInventaireColoris.manquants(catalogue, familles, { special = true }) == 0, 'rien à ajouter')
    assert(#GFInventaireColoris.manquants(catalogue, familles, {}) == 0, 'aucune possession')
    local doublons = { catalogue[1], {id = 'augblue', name = 'WEAPON_G18RED'}, catalogue[2], catalogue[2], catalogue[5] }
    local seuls = GFInventaireColoris.manquants(doublons, familles, { augblue = true })
    assert(#seuls == 1 and seuls[1] == 'auggold', 'première famille seulement et coloris sans doublon')
end)

verifier('manquants : coût borné à deux parcours de 300 armes pour 100 familles', function()
    local armes, groupes, possedees, lectures = {}, {}, {}, 0
    for i = 1, 300 do
        local id = ('a%03d'):format(i)
        armes[i] = setmetatable({name = id}, { __index = function(_, k)
            if k == 'id' then lectures = lectures + 1 return id end
        end })
        groupes[id] = 'g' .. ((i-1) // 3)
        if i % 3 == 1 then possedees[id] = true end
    end
    local ajout = GFInventaireColoris.manquants(armes, groupes, possedees)
    assert(#ajout == 200 and ajout[1] == 'a002' and ajout[200] == 'a300')
    assert(lectures <= 600, 'lectures des identifiants : ' .. lectures)
end)

verifier('memeFamille : deux coloris d une même arme, pas la même arme ni une autre', function()
    assert(GFInventaireColoris.memeFamille(catalogue, familles, 'augblue', 'auggold'))
    assert(not GFInventaireColoris.memeFamille(catalogue, familles, 'augblue', 'augblue'), 'même arme')
    assert(not GFInventaireColoris.memeFamille(catalogue, familles, 'augblue', 'g18red'), 'autre famille')
    assert(not GFInventaireColoris.memeFamille(catalogue, familles, 'special', 'augblue'), 'sans famille')
    assert(not GFInventaireColoris.memeFamille(catalogue, familles, nil, 'augblue'), 'emplacement vide')
end)

print(('Coloris de l inventaire : %d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
