-- =============================================================================
--  gf_admin - JOURNAL D'AUDIT (serveur)
--  Trace les actions d'administration réussies dans gf_admin_log. Aucun
--  identifiant (license, IP, Discord) n'est écrit dans les journaux texte : il
--  ne transite que vers la base, sous forme de paramètres liés. Pendant une
--  panne de base, les lignes attendent en mémoire (file_journal.lua) et partent
--  quand la base revient. Lecture paginée et effacement : sanctions.lua.
-- =============================================================================

GfAudit = {}

-- Dernier refus consigné par visite et par action, au plus une ligne par minute.
local DELAI_REFUS_MS = 60000

local RESOURCE = 'gf_admin'
local COLONNES = '(admin_identifier, admin_name, action, target_identifier, target_name, details, cle)'
local MAX_ACTION = 32
local MAX_DETAILS = 255
local TAILLE_FILE = 200
local FILE = FileJournal.nouvelle(TAILLE_FILE)

--- Coupe les détails à MAX_DETAILS caractères, sans casser un caractère UTF-8.
local function tronquer(texte)
    return TexteAdmin.tronquer(texte, MAX_DETAILS)
end

-- L'adresse n'est utile que pour relever le compte de la visite en cours.
local function compteDe(src)
    if src == 0 then return end
    local ok, id, jeton = pcall(function() return exports.gf_db:Session(src) end)
    if ok then return id, jeton end
end

--- Nom lisible d'un joueur, avec repli si la native ne répond pas.
local function nameOf(src)
    local ok, name = pcall(GetPlayerName, src)
    if ok and name ~= nil then return TexteAdmin.tronquer(tostring(name), 64) end
    return 'joueur'
end

--- Construit l'INSERT : le mot-clé SQL NULL pour les valeurs absentes, un `?`
--- et un paramètre lié seulement pour les valeurs présentes. On évite ainsi
--- les trous nil dans le tableau de paramètres (même procédé que gf_journal).
--- Seuls des noms de colonnes, `?` et `NULL` sont concaténés au SQL.
local function inserer(valeurs)
    local champs, params = {}, {}
    for i = 1, 7 do
        local valeur = valeurs[i]
        if valeur == nil then
            champs[#champs + 1] = 'NULL'
        else
            champs[#champs + 1] = '?'
            params[#params + 1] = valeur
        end
    end
    local requete = ('INSERT INTO gf_admin_log %s VALUES (%s)'):format(
        COLONNES, table.concat(champs, ', '))
    return requete, params
end

--- gf_db doit être démarré ET prêt. Toute erreur (export absent, exception)
--- est absorbée : pas d'écriture, pas d'erreur remontée à l'appelant.
local function pret()
    local ok, ready = pcall(function()
        return GetResourceState('gf_db') == 'started' and exports.gf_db:Pret() == true
    end)
    return ok and ready == true
end

local envoi, purge
local ajouts = 0
local function cleDeReprise(valeurs)
    local cle = valeurs[7] or MySQL.scalar.await('SELECT UUID()')
    if type(cle) ~= 'string' or #cle ~= 36 then return false end
    valeurs[7] = valeurs[7] or cle
    return true
end

-- Le numéro de ligne existant confirme aussi le cas où le COMMIT a réussi
-- mais où sa réponse a été perdue. Seule la clé de reprise est unique.
local function confirmer(sql, valeurs)
    local requete, params = inserer(valeurs)
    local resultat = sql(requete .. ' ON DUPLICATE KEY UPDATE id = LAST_INSERT_ID(id)', params)
    return type(resultat) == 'table' and (tonumber(resultat.insertId) or 0) > 0
end

-- Les exceptions du rappel peuvent contenir les paramètres SQL. Renvoyer
-- un refus explicite au pilote avant qu'il journalise l'exception.
local function transaction(operation)
    return MySQL.startTransaction(function(sql)
        local ok, accord = pcall(operation, sql)
        return ok and accord == true
    end)
end

local function vider()
    if envoi or purge or not pret() then return false end
    local ticket = {}
    envoi = ticket
    SetTimeout(35000, function()
        if envoi == ticket then envoi = nil end
    end)
    FILE:vider(function(valeurs)
        local ok, accord = pcall(function()
            if envoi ~= ticket or not cleDeReprise(valeurs) or envoi ~= ticket then return false end
            return transaction(function(sql)
                return envoi == ticket and confirmer(sql, valeurs) and envoi == ticket
            end)
        end)
        return ok and accord == true and envoi == ticket
    end)
    if envoi ~= ticket then return false end
    envoi = nil
    return FILE:taille() == 0
end

function GfAudit.viderFile()
    if FILE:taille() == 0 or envoi or purge or not pret() then return end
    CreateThread(vider)
end

--- Fige les comptes et les noms avant toute attente. L'appelant ne confirme
--- la trace qu'en cas de succès, même si les participants ont quitté le jeu.
function GfAudit.preparer(src, action, target)
    -- Validation stricte : refus silencieux, sans print et sans écriture.
    if type(action) ~= 'string' or #action < 1 or #action > MAX_ACTION
        or not action:find('^[a-z_]+$') then
        return function() end
    end

    local adminName, adminIdentifier
    if src == 0 then
        adminName = 'console'
    else
        adminName = nameOf(src)
        adminIdentifier = compteDe(src)
    end

    -- La cible est un id joueur, éventuellement fourni en chaîne numérique.
    local targetId = tonumber(target)
    local targetName, targetIdentifier
    if targetId and targetId > 0 then
        local ok, name = pcall(GetPlayerName, targetId)
        if ok and name ~= nil then
            targetName = TexteAdmin.tronquer(tostring(name), 64)
            targetIdentifier = compteDe(targetId)
        end
    end

    return function(details)
        local detailTexte
        if details ~= nil then
            local ok, texte = pcall(tostring, details)
            if ok then detailTexte = tronquer(texte) end
        end

        -- Journal texte court : noms et action seulement, jamais d'identifiant.
        local parts = { '[' .. RESOURCE .. ']', adminName, action }
        if targetName then parts[#parts + 1] = targetName end
        if detailTexte then parts[#parts + 1] = detailTexte end
        print(table.concat(parts, ' '))

        local valeurs = { adminIdentifier, adminName, action, targetIdentifier, targetName, detailTexte }
        ajouts = ajouts + 1
        local ecartees = FILE:ajouter(valeurs)
        if ecartees > 0 then
            print(('[%s] file du journal pleine : %d ligne(s) ancienne(s) écartée(s)'):format(RESOURCE, ecartees))
        end
        GfAudit.viderFile()
    end
end

function GfAudit.enregistrer(src, action, target, details)
    GfAudit.preparer(src, action, target)(details)
end

--- Consigne un refus d'action (S9) : console seulement, sans identifiant, une
--- ligne par minute et par joueur et par action. Rend true si la ligne est écrite.
function GfAudit.refus(src, action, maintenant)
    if type(src) ~= 'number' or src < 1 or type(action) ~= 'string' then return false end
    local v = GfVisites.lire(src)
    if not v then return false end
    local derniers = v.refus or {}
    local dernier = derniers[action]
    if dernier and maintenant >= dernier and maintenant - dernier < DELAI_REFUS_MS then return false end
    derniers[action] = maintenant
    v.refus = derniers
    print(('[%s] refus : %s (%s)'):format(RESOURCE, nameOf(src), action))
    return true
end


--- La purge ne passe pas devant un envoi actif. Un échec pendant la
--- reprise ou l'écriture du marqueur conserve le journal précédent.
function GfAudit.effacer(src)
    local indisponible = 'Base indisponible, réessaie dans un instant.'
    local debut = ajouts
    if not pret() then return false, indisponible end
    local id, jeton = compteDe(src)
    local function actuel()
        return src == 0 or (id ~= nil and exports.gf_db:MemeSession(src, id, jeton))
    end
    local nom = src == 0 and 'console' or nameOf(src)
    if not actuel() then return false, indisponible end
    if envoi or purge or (FILE:taille() > 0 and not vider()) then
        return false, 'Écritures du journal en attente, réessaie dans un instant.'
    end
    -- vider() peut avoir aussi confirmé des actions arrivées entre deux
    -- requêtes. Le DELETE ne doit pas les inclure dans la demande initiale.
    if ajouts ~= debut then
        return false, 'Le journal a changé. Relis-le avant de confirmer l’effacement.'
    end
    local ticket = {}
    purge = ticket
    local function validePourPurge()
        return purge == ticket and actuel()
    end
    SetTimeout(35000, function()
        if purge ~= ticket then return end
        purge = nil
        GfAudit.viderFile()
    end)
    local nombre
    local ok, valide = pcall(function()
        local trace = { id, nom, 'journal_efface' }
        if not validePourPurge() or not cleDeReprise(trace) or not validePourPurge() then return false end
        return transaction(function(sql)
            if not validePourPurge() then return false end
            local resultat = sql('DELETE FROM gf_admin_log', {})
            nombre = resultat and math.tointeger(resultat.affectedRows)
            if not nombre or nombre < 0 or not validePourPurge() then return false end
            trace[6] = ('%d ligne(s)'):format(nombre)
            return confirmer(sql, trace) and validePourPurge()
        end)
    end)
    if purge ~= ticket then return false, indisponible end
    purge = nil
    GfAudit.viderFile()
    if not ok or valide ~= true or not nombre then return false, indisponible end
    print(('[%s] %s journal_efface %d ligne(s)'):format(RESOURCE, nom, nombre))
    return true, nombre
end

--- Page du journal, sans identifiant (ni admin_identifier ni target_identifier).
function GfAudit.lister(page, taille)
    if not pret() then return false, 'Base indisponible, réessaie dans un instant.' end
    local ok, resultat = pcall(function()
        local total = MySQL.scalar.await('SELECT COUNT(*) FROM gf_admin_log')
        local lignes = MySQL.query.await(
            'SELECT id, UNIX_TIMESTAMP(created_at) AS created_ts, admin_name, action, target_name, details FROM gf_admin_log '
            .. 'ORDER BY id DESC LIMIT ? OFFSET ?',
            { taille, (page - 1) * taille })
        if not tonumber(total) or type(lignes) ~= 'table' then error('lecture interrompue') end
        return { total = tonumber(total), lignes = lignes }
    end)
    if not ok then return false, 'Base indisponible, réessaie dans un instant.' end
    return true, resultat
end

-- Relance l'envoi de la file dès que la base revient.
CreateThread(function()
    while true do
        Wait(5000)
        GfAudit.viderFile()
    end
end)

exports('PreparerAction', GfAudit.preparer)
exports('LogAction', GfAudit.enregistrer)
