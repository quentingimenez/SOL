-- =============================================================================
--  Tests unitaires du module pur des droits (gf_core/droits.lua).
--  Les attendus sont écrits à la main : pour chaque action, la liste des rôles
--  qui peuvent l'exécuter. Ils ne sont pas recalculés depuis le module.
--  Lancement (depuis la racine du dépôt) : lua tests/lua/droits_test.lua
--  Aucune native FiveM n'est appelée.
-- =============================================================================

local function racineDuDepot()
    local surcharge = os.getenv('GF_ROOT')
    if surcharge and surcharge ~= '' then return surcharge end

    local info = debug.getinfo(1, 'S')
    local chemin = info and info.source and info.source:sub(1, 1) == '@' and info.source:sub(2) or ''
    chemin = chemin:gsub('\\', '/')
    if chemin ~= '' and chemin:sub(1, 1) ~= '/' and not chemin:match('^%a:/') then chemin = './' .. chemin end

    local prefixe = chemin:match('^(.*)/tests/lua/droits_test%.lua$')
    if prefixe and prefixe ~= '' then return prefixe end
    return '.'
end

local RACINE = racineDuDepot()
dofile(RACINE .. '/server-data/resources/[sol]/gf_core/droits.lua')

local reussis, echecs = 0, 0

local function verifier(nom, fonction)
    local ok, erreur = pcall(fonction)
    if ok then
        reussis = reussis + 1
        print('ok      ' .. nom)
    else
        echecs = echecs + 1
        print('ECHEC   ' .. nom .. '\n        ' .. tostring(erreur))
    end
end

local function egal(attendu, obtenu, message)
    if attendu ~= obtenu then
        error(('%s : attendu %s, obtenu %s'):format(message, tostring(attendu), tostring(obtenu)), 2)
    end
end

local function contient(liste, valeur)
    for _, v in ipairs(liste) do
        if v == valeur then return true end
    end
    return false
end

-- Attendus : rôles autorisés, écrits à la main d'après la règle de jeu.
local TOUS = { 'joueur', 'helper', 'moderateur', 'admin', 'fondateur' }
local ATTENDUS = {
    panneau = { 'helper', 'moderateur', 'admin', 'fondateur' },
    ['bans.voir'] = { 'helper', 'moderateur', 'admin', 'fondateur' },
    ['journal.voir'] = { 'helper', 'moderateur', 'admin', 'fondateur' },
    kick = { 'moderateur', 'admin', 'fondateur' },
    ban = { 'moderateur', 'admin', 'fondateur' },
    unban = { 'moderateur', 'admin', 'fondateur' },
    ['unban.tout'] = { 'admin', 'fondateur' },
    spectate = { 'moderateur', 'admin', 'fondateur' },
    screen = { 'moderateur', 'admin', 'fondateur' },
    ['goto'] = { 'moderateur', 'admin', 'fondateur' },
    bring = { 'moderateur', 'admin', 'fondateur' },
    freeze = { 'moderateur', 'admin', 'fondateur' },
    mp = { 'moderateur', 'admin', 'fondateur' },
    partie = { 'fondateur' },
    avertir = { 'moderateur', 'admin', 'fondateur' },
    resetchar = { 'admin', 'fondateur' },
    ['don.arme'] = { 'fondateur' },
    ['don.voiture'] = { 'fondateur' },
    ['don.trefles'] = { 'fondateur' },
    ['don.coins'] = { 'fondateur' },
    role = { 'fondateur' },
    ['journal.effacer'] = { 'fondateur' },
    annonce = { 'fondateur' },
    soin = { 'fondateur' },
    setmode = { 'fondateur' },
    setteam = { 'fondateur' },
    ['maps.editer'] = { 'fondateur' },
    photos = { 'fondateur' },
    killcams = { 'fondateur' },
    ['vehicule.custom'] = { 'fondateur' },
}

verifier('tableau : les actions du module sont exactement celles du tableau attendu', function()
    local attendues, obtenues = {}, {}
    for action in pairs(ATTENDUS) do attendues[#attendues + 1] = action end
    for action in pairs(Droits.MINIMUM) do obtenues[#obtenues + 1] = action end
    table.sort(attendues)
    table.sort(obtenues)
    egal(table.concat(attendues, ','), table.concat(obtenues, ','), 'liste des actions')
end)

verifier('matrice complète : chaque rôle × chaque action', function()
    for action, roles in pairs(ATTENDUS) do
        for _, role in ipairs(TOUS) do
            local attendu = contient(roles, role)
            egal(attendu, Droits.autorise(role, action), ('autorise(%s, %s)'):format(role, action))
        end
    end
end)

verifier('valeur inconnue : action absente ou mal écrite refusée pour tous les rôles', function()
    for _, action in ipairs({ 'inconnue', '', 'kick ', 'KICK', 'don', 'console' }) do
        for _, role in ipairs(TOUS) do
            egal(false, Droits.autorise(role, action), ('autorise(%s, %q)'):format(role, action))
        end
    end
end)

verifier('valeur inconnue : rôle absent, faux ou mal écrit refusé', function()
    for _, role in ipairs({ nil, '', 'Admin', 'admin ', 'superadmin', 'root', 42, true }) do
        egal(false, Droits.autorise(role, 'kick'), ('autorise(%s, kick)'):format(tostring(role)))
        egal(false, Droits.autorise(role, 'panneau'), ('autorise(%s, panneau)'):format(tostring(role)))
    end
end)

verifier('rôles en base : seuls helper, moderateur et admin sont acceptés', function()
    egal(true, Droits.roleValide('helper'), 'helper')
    egal(true, Droits.roleValide('moderateur'), 'moderateur')
    egal(true, Droits.roleValide('admin'), 'admin')
    for _, role in ipairs({ 'fondateur', 'joueur', '', 'Admin', 'admin ', 'root', nil }) do
        egal(false, Droits.roleValide(role), ('roleValide(%s)'):format(tostring(role)))
    end
end)

verifier('hiérarchie : on n’agit que sur un rôle strictement inférieur', function()
    local cas = {
        { 'moderateur', 'helper', true },
        { 'moderateur', 'moderateur', false },
        { 'moderateur', 'admin', false },
        { 'admin', 'moderateur', true },
        { 'admin', 'helper', true },
        { 'admin', 'admin', false },
        { 'admin', 'fondateur', false },
        { 'fondateur', 'admin', true },
        { 'fondateur', 'fondateur', false },
        { 'helper', 'joueur', true },
        { 'joueur', 'joueur', false },
        { 'moderateur', 'joueur', true },
    }
    for _, c in ipairs(cas) do
        egal(c[3], Droits.peutAgirSur(c[1], c[2]), ('peutAgirSur(%s, %s)'):format(c[1], c[2]))
    end
end)

verifier('hiérarchie : rôle inconnu ou absent refusé des deux côtés', function()
    egal(false, Droits.peutAgirSur(nil, 'joueur'), 'acteur absent')
    egal(false, Droits.peutAgirSur('moderateur', nil), 'cible absente')
    egal(false, Droits.peutAgirSur('moderateur', 'inconnu'), 'cible inconnue')
    egal(false, Droits.peutAgirSur('inconnu', 'joueur'), 'acteur inconnu')
end)

verifier('déban : modérateur seulement sur un ban posé par un modérateur', function()
    local cas = {
        { 'moderateur', 'moderateur', true },
        { 'moderateur', 'admin', false },
        { 'moderateur', 'fondateur', false },
        { 'moderateur', 'helper', false },
        { 'moderateur', 'joueur', false },
        { 'helper', 'moderateur', false },
        { 'joueur', 'moderateur', false },
        { 'admin', 'moderateur', true },
        { 'admin', 'admin', true },
        { 'admin', 'fondateur', true },
        { 'fondateur', 'moderateur', true },
        { 'fondateur', 'fondateur', true },
        { 'admin', nil, false },
        { nil, 'moderateur', false },
    }
    for _, c in ipairs(cas) do
        egal(c[3], Droits.peutDebannir(c[1], c[2]),
            ('peutDebannir(%s, %s)'):format(tostring(c[1]), tostring(c[2])))
    end
end)

verifier('cibles : les actions sur un joueur sont listées, les dons et le journal ne le sont pas', function()
    for _, action in ipairs({ 'avertir', 'kick', 'ban', 'spectate', 'screen', 'goto', 'bring', 'freeze', 'mp', 'resetchar', 'soin', 'setmode', 'setteam' }) do
        egal(true, Droits.estCible(action), action)
    end
    for _, action in ipairs({ 'panneau', 'don.arme', 'don.voiture', 'don.trefles', 'don.coins', 'role', 'partie', 'journal.effacer', 'annonce', 'bans.voir', 'journal.voir', 'unban', 'unban.tout', 'maps.editer', 'photos' }) do
        egal(false, Droits.estCible(action), action)
    end
end)

verifier('libellés : chaque rôle a un libellé français non vide', function()
    for _, role in ipairs({ 'joueur', 'helper', 'moderateur', 'admin', 'fondateur' }) do
        local libelle = Droits.libelle(role)
        egal(true, type(libelle) == 'string' and #libelle > 0, 'libellé de ' .. role)
    end
    egal('Modérateur', Droits.libelle('moderateur'), 'libellé modérateur')
    egal('Joueur', Droits.libelle('valeur absurde'), 'libellé de repli')
end)

verifier('soi-même : setmode, setteam, soin, resetchar et freeze permis ; kick, ban, spectate, screen, goto, bring, mp refusés', function()
    for _, action in ipairs({ 'setmode', 'setteam', 'soin', 'resetchar', 'freeze' }) do
        egal(true, Droits.peutCibler(action, 'fondateur', 'fondateur', true), action .. ' sur soi')
        egal(true, Droits.peutCibler(action, 'moderateur', 'moderateur', true), action .. ' sur soi (modérateur)')
    end
    for _, action in ipairs({ 'avertir', 'kick', 'ban', 'spectate', 'screen', 'goto', 'bring', 'mp' }) do
        egal(false, Droits.peutCibler(action, 'fondateur', 'fondateur', true), action .. ' sur soi')
    end
end)

verifier('screen : seuls deux fondateurs distincts peuvent se voir à rang égal', function()
    egal(true, Droits.peutCibler('screen', 'fondateur', 'fondateur', false), 'entre fondateurs')
    egal(false, Droits.peutCibler('screen', 'admin', 'admin', false), 'entre admins')
    egal(false, Droits.peutCibler('screen', 'moderateur', 'moderateur', false), 'entre modérateurs')
    egal(false, Droits.peutCibler('spectate', 'fondateur', 'fondateur', false), 'spectateur inchangé')
end)

verifier('autre joueur : rang strict pour les sanctions, mp et goto sans condition de rang', function()
    egal(true, Droits.peutCibler('kick', 'moderateur', 'helper', false), 'kick sur un helper')
    egal(false, Droits.peutCibler('kick', 'moderateur', 'moderateur', false), 'kick sur un collègue')
    egal(false, Droits.peutCibler('freeze', 'moderateur', 'moderateur', false), 'freeze sur un collègue')
    egal(true, Droits.peutCibler('mp', 'moderateur', 'moderateur', false), 'mp à un collègue')
    egal(true, Droits.peutCibler('mp', 'moderateur', 'admin', false), 'mp à un admin')
    egal(true, Droits.peutCibler('goto', 'moderateur', 'admin', false), 'goto vers un admin')
    egal(true, Droits.peutCibler('setmode', 'fondateur', 'admin', false), 'setmode sur un admin')
    egal(false, Droits.peutCibler('setmode', 'fondateur', 'fondateur', false), 'setmode sur un autre fondateur')
end)

verifier('action non ciblante : aucune restriction de cible', function()
    egal(true, Droits.peutCibler('panneau', 'helper', 'admin', false), 'panneau ne vise personne')
end)

print(('%d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
