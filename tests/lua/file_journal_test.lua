-- =============================================================================
--  Tests unitaires de la file mémoire du journal d'administration
--  (gf_admin/file_journal.lua) : une ligne n'est jamais perdue pendant une
--  panne de base tant que la file n'est pas pleine, et l'envoi s'arrête à la
--  première écriture refusée pour être repris plus tard.
--  Lancement (depuis la racine du dépôt) : lua tests/lua/file_journal_test.lua
--  Aucune native FiveM n'est appelée.
-- =============================================================================

local function racineDuDepot()
    local surcharge = os.getenv('GF_ROOT')
    if surcharge and surcharge ~= '' then return surcharge end

    local info = debug.getinfo(1, 'S')
    local chemin = info and info.source and info.source:sub(1, 1) == '@' and info.source:sub(2) or ''
    chemin = chemin:gsub('\\', '/')
    if chemin ~= '' and chemin:sub(1, 1) ~= '/' and not chemin:match('^%a:/') then chemin = './' .. chemin end

    local prefixe = chemin:match('^(.*)/tests/lua/file_journal_test%.lua$')
    if prefixe and prefixe ~= '' then return prefixe end
    return '.'
end

local RACINE = racineDuDepot()
dofile(RACINE .. '/server-data/resources/[sol]/gf_admin/file_journal.lua')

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

verifier('file : rien n’est perdu tant que la capacité n’est pas atteinte', function()
    local file = FileJournal.nouvelle(3)
    egal(0, file:ajouter('a'), 'premier ajout sans perte')
    egal(0, file:ajouter('b'), 'deuxième ajout sans perte')
    egal(0, file:ajouter('c'), 'troisième ajout sans perte')
    egal(3, file:taille(), 'taille')
end)

verifier('file : au-delà de la capacité, la plus ancienne est écartée et comptée', function()
    local file = FileJournal.nouvelle(3)
    file:ajouter('a')
    file:ajouter('b')
    file:ajouter('c')
    egal(1, file:ajouter('d'), 'une ligne écartée')
    egal(3, file:taille(), 'taille plafonnée')
    local envoyes = {}
    file:vider(function(entree) envoyes[#envoyes + 1] = entree return true end)
    egal('b,c,d', table.concat(envoyes, ','), 'ordre conservé sans la plus ancienne')
end)

verifier('vidage : une écriture refusée arrête l’envoi et garde le reste', function()
    local file = FileJournal.nouvelle(10)
    for _, lettre in ipairs({ 'a', 'b', 'c', 'd' }) do file:ajouter(lettre) end
    local tentes = {}
    file:vider(function(entree)
        tentes[#tentes + 1] = entree
        return entree ~= 'c'
    end)
    egal('a,b,c', table.concat(tentes, ','), 'envois tentés jusqu’au refus')
    egal(2, file:taille(), 'il reste c et d')
    local reste = {}
    file:vider(function(entree) reste[#reste + 1] = entree return true end)
    egal('c,d', table.concat(reste, ','), 'reprise dans l’ordre')
    egal(0, file:taille(), 'file vide après reprise')
end)

verifier('vidage : une file vide n’appelle rien', function()
    local file = FileJournal.nouvelle(2)
    local appels = 0
    file:vider(function() appels = appels + 1 return true end)
    egal(0, appels, 'appels sur file vide')
end)

verifier('un ajout pendant la confirmation ne retire jamais l’élément suivant', function()
    local file, envoyes = FileJournal.nouvelle(2), {}
    file:ajouter('a')
    file:ajouter('b')
    file:vider(function(valeur)
        if valeur == 'a' then file:ajouter('c') end
        envoyes[#envoyes + 1] = valeur
        return true
    end)
    egal('abc', table.concat(envoyes), 'les trois actions traitées dans l’ordre')
end)

verifier('capacité invalide : refusée', function()
    local ok = pcall(FileJournal.nouvelle, 0)
    egal(false, ok, 'capacité 0 refusée')
    ok = pcall(FileJournal.nouvelle, -4)
    egal(false, ok, 'capacité négative refusée')
end)

print(('%d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
