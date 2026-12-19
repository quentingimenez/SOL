-- =============================================================================
--  Tests unitaires de la partie pure de gf_stats/social.lua (classement, amis,
--  recherche de joueurs). Lancement : lua5.4 tests/lua/social_test.lua
--  Aucune native FiveM : sans RegisterNetEvent, le module s'arrête après GFSocial.
-- =============================================================================

local function racineDuDepot()
    local surcharge = os.getenv('GF_ROOT')
    if surcharge and surcharge ~= '' then return surcharge end
    local info = debug.getinfo(1, 'S')
    local chemin = info and info.source and info.source:sub(1, 1) == '@' and info.source:sub(2) or ''
    chemin = chemin:gsub('\\', '/')
    if chemin ~= '' and chemin:sub(1, 1) ~= '/' and not chemin:match('^%a:/') then chemin = './' .. chemin end
    local prefixe = chemin:match('^(.*)/tests/lua/social_test%.lua$')
    if prefixe and prefixe ~= '' then return prefixe end
    return '.'
end

dofile(racineDuDepot() .. '/server-data/resources/[sol]/gf_stats/social.lua')

local reussis, echecs = 0, 0
local function verifier(nom, fonction)
    local ok, erreur = pcall(fonction)
    if ok then
        reussis = reussis + 1
    else
        echecs = echecs + 1
        print(('ECHEC  %s : %s'):format(nom, tostring(erreur)))
    end
end

local joueurs = {
    { id = 1, nom = 'Nhics', identifiant = 'license:a' },
    { id = 2, nom = 'Zhics', identifiant = 'license:b' },
    { id = 3, nom = 'alpha', identifiant = 'license:c' },
}

verifier('recherche : sans le demandeur, insensible à la casse, triée', function()
    local r = GFSocial.rechercher(joueurs, 1, '  HICS ', {})
    assert(#r == 1 and r[1].id == 2 and r[1].name == 'Zhics', 'seul Zhics hors demandeur')
    local tous = GFSocial.rechercher(joueurs, 1, '', { ['license:c'] = true })
    assert(#tous == 2 and tous[1].name == 'alpha' and tous[1].friend == true and tous[2].friend == false,
        'recherche vide : tous les autres, amis marqués')
end)

verifier('recherche : caractères spéciaux traités comme du texte', function()
    local r = GFSocial.rechercher({ { id = 9, nom = 'a.b%c', identifiant = 'x' } }, 1, '%c', {})
    assert(#r == 1, 'pas de motif Lua')
end)

verifier('recherche : limitée à MAX_RESULTATS', function()
    local beaucoup = {}
    for i = 1, 40 do beaucoup[i] = { id = i + 10, nom = ('joueur%02d'):format(i), identifiant = 'l' .. i } end
    assert(#GFSocial.rechercher(beaucoup, 1, 'joueur', {}) == GFSocial.MAX_RESULTATS)
end)

verifier('amis : en ligne d abord, nom à jour, identifiants hors de la liste client', function()
    local client, ids = GFSocial.amis({
        { friend_identifier = 'license:b', friend_name = 'AncienNom' },
        { friend_identifier = 'license:z', friend_name = 'Zoe' },
        { friend_identifier = 'license:y', friend_name = '' },
    }, { ['license:b'] = { id = 2, nom = 'Zhics' } })
    assert(client[1].name == 'Zhics' and client[1].online == true, 'ami en ligne en premier, pseudo actuel')
    assert(client[2].name == '?' and client[3].name == 'Zoe', 'hors ligne triés, nom vide remplacé')
    assert(ids[1] == 'license:b' and ids[3] == 'license:z', 'identifiants dans le même ordre')
    for _, ami in ipairs(client) do assert(ami.identifiant == nil, 'aucun identifiant envoyé au client') end
end)

verifier('classement : rangs et valeurs numériques', function()
    local top = GFSocial.classement({
        { display_name = 'Nhics', attack_wins = '12', wins = 20, kills = 300, deaths = "50", matches = 40, identifier = "privé" },
        { display_name = '', attack_wins = 3, wins = '4', kills = nil },
    })
    assert(top[1].deaths == 50 and top[1].matches == 40 and not top[1].identifier)
    assert(top[1].rank == 1 and top[1].attackWins == 12 and top[1].wins == 20 and top[1].kills == 300)
    assert(top[2].rank == 2 and top[2].name == '?' and top[2].wins == 4 and top[2].kills == 0)
end)

print(('Social : %d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
