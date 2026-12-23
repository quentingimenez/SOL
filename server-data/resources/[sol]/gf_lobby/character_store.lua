-- =============================================================================
--  gf_lobby - PERSONNAGES EN BASE : RÈGLES (module pur, ADR 0017)
--  Une ligne par joueur dans gf_characters (gf_db/migrations/0013). Aucune
--  native : temps, requêtes, JSON et journal sont injectés par characters.lua.
--
--  Règles tenues ici :
--    1. rien n'est écrit pour un joueur dont la ligne n'a pas été lue ;
--    2. une seule écriture à la fois par joueur. Elle n'est confirmée au joueur
--       qu'après relecture de la valeur stockée ; sans réponse ou en erreur, elle est
--       annoncée non enregistrée et n'est jamais rejouée ;
--    3. `revision` : 0 = venue du fichier, 1 et plus = écrite en jeu. Une ligne
--       n'est jamais remplacée par une révision plus ancienne ou égale ;
--    4. base muette ou en erreur : « indisponible », jamais « pas de personnage » ;
--    5. fichier de secours illisible : un joueur sans ligne est « bloqué », il
--       ne reçoit pas de personnage vide à la place de celui qui s'y trouve.
-- =============================================================================

GFLobbyCharacterStore = {}
local M = GFLobbyCharacterStore
local Store = {}
Store.__index = Store

M.IDENTIFIER_MAX = 64 -- gf_characters.identifier VARCHAR(64)
M.IMPORT_SOURCE = 'characters.json'

-- Types d'identifiants choisis par findIdentifier (etat.lua).
local PREFIXES = { license = true, license2 = true, fivem = true, discord = true, steam = true }

M.SQL = {
    read = 'SELECT character_data, revision FROM gf_characters WHERE identifier = ?',
    write = [[
INSERT INTO gf_characters (identifier, character_data, revision) VALUES (?, ?, ?)
ON DUPLICATE KEY UPDATE
    character_data = IF(revision <= ? AND VALUES(revision) > revision, VALUES(character_data), character_data),
    revision = IF(revision <= ?, GREATEST(revision, VALUES(revision)), revision)]],
    -- Réinitialisation : la ligne reste, vide, pour que l'import ne la recrée pas.
    reset = [[
INSERT INTO gf_characters (identifier, character_data, revision) VALUES (?, NULL, ?)
ON DUPLICATE KEY UPDATE
    character_data = IF(revision <= ? AND VALUES(revision) > revision, VALUES(character_data), character_data),
    revision = IF(revision <= ?, GREATEST(revision, VALUES(revision)), revision)]],
    importDone = 'SELECT source FROM gf_character_imports WHERE source = ?',
    importMark = [[
INSERT INTO gf_character_imports (source, entries, kept, rejected) VALUES (?, ?, ?, ?)
ON DUPLICATE KEY UPDATE entries = VALUES(entries), kept = VALUES(kept), rejected = VALUES(rejected)]],
}

-- Lot d'import : ne touche jamais une ligne écrite en jeu (revision > 0).
function M.importInsertSql(count)
    return 'INSERT INTO gf_characters (identifier, character_data, revision) VALUES '
        .. ('(?, ?, 0), '):rep(count - 1) .. '(?, ?, 0)'
        .. ' ON DUPLICATE KEY UPDATE'
        .. ' character_data = IF(revision = 0, VALUES(character_data), character_data)'
end

function M.importCheckSql(count)
    return 'SELECT identifier, character_data, revision FROM gf_characters WHERE identifier IN ('
        .. ('?, '):rep(count - 1) .. '?)'
end

--- Clé de la ligne d'un joueur : minuscules, type connu, 64 caractères au plus.
function M.normalizeIdentifier(value)
    if type(value) ~= 'string' or #value > M.IDENTIFIER_MAX then return nil end
    local identifier = value:lower()
    local prefix = identifier:match('^([%l%d]+):[%l%d]+$')
    if not prefix or not PREFIXES[prefix] then return nil end
    return identifier
end

-- Une donnée tordue qui ferait planter le schéma vaut « invalide ».
local function normalized(raw, deps)
    local ok, character = pcall(deps.normalize, raw)
    return ok and character or nil
end

--- Texte JSON -> personnage valide, ou nil.
function M.decodeCharacter(text, deps)
    if type(text) ~= 'string' then return nil end
    local ok, raw = pcall(deps.decode, text)
    if not ok then return nil end
    return normalized(raw, deps)
end

--- Personnage -> texte JSON borné et relisible, ou nil et la raison.
function M.encodeCharacter(character, deps)
    local ok, text = pcall(deps.encode, character)
    if not ok or type(text) ~= 'string' then return nil, 'encode' end
    if #text > deps.options.maxBytes then return nil, 'too_large' end
    if not M.decodeCharacter(text, deps) then return nil, 'unreadable' end
    return text
end

--- Dernière ligne d'une erreur oxmysql : le reste contient les paramètres, donc
--- des identifiants de joueurs, interdits dans le journal (D5).
function M.shortError(failure)
    local text = tostring(failure):sub(-400)
    return (text:match('^.*\n([^\n]+)%s*$') or text):sub(1, 160)
end

--- Choisit entre la ligne en base et l'entrée du fichier pas encore importée.
--- Renvoie le texte (nil : pas de personnage) et la révision.
function M.choose(row, legacy)
    if row then
        local revision = tonumber(row.revision) or 0
        if revision > 0 or not legacy then return row.character_data, revision end
    end
    return legacy, 0
end

--- Lit l'ancien fichier. Renvoie { entries = { { identifier, payload } }, rejected },
--- ou nil et 'absent' | 'unreadable' (JSON illisible : il peut manquer des personnages)
--- | 'no_valid' (fichier lisible, aucun personnage valable). `pause` (facultatif)
--- rend la main au serveur.
function M.planImport(raw, deps, pause)
    if type(raw) ~= 'string' or raw == '' then return nil, 'absent' end
    local ok, decoded = pcall(deps.decode, raw)
    if not ok or type(decoded) ~= 'table' then return nil, 'unreadable' end
    local characters = decoded.characters or decoded
    if type(characters) ~= 'table' then return nil, 'unreadable' end

    local keys, rejected = {}, 0
    for key in pairs(characters) do
        if type(key) == 'string' then keys[#keys + 1] = key else rejected = rejected + 1 end
    end
    -- Ordre fixe, minuscules d'abord : si deux clés ne diffèrent que par la casse,
    -- celle que le jeu utilise (minuscules) gagne.
    table.sort(keys, function(a, b) return a > b end)

    local entries, seen = {}, {}
    for index, key in ipairs(keys) do
        local identifier = M.normalizeIdentifier(key)
        local character = identifier and not seen[identifier] and normalized(characters[key], deps)
        local payload = character and M.encodeCharacter(character, deps)
        if payload then
            seen[identifier] = true
            entries[#entries + 1] = { identifier = identifier, payload = payload }
        else
            rejected = rejected + 1
        end
        if pause and index % deps.options.importChunk == 0 then pause() end
    end
    -- Rien de valable dans un fichier non vide : ne pas déclarer l'import fait.
    -- Le fichier est lisible : aucun joueur n'est bloqué pour autant.
    if #entries == 0 and rejected > 0 then return nil, 'no_valid' end
    return { entries = entries, rejected = rejected }
end

--- Compare un lot importé à ce que la base a gardé.
function M.verifyChunk(chunk, rows)
    local byId, result = {}, { kept = 0, missing = 0, different = 0 }
    for _, row in ipairs(rows) do byId[row.identifier] = row end
    for _, entry in ipairs(chunk) do
        local row = byId[entry.identifier]
        if not row then
            result.missing = result.missing + 1
        elseif (tonumber(row.revision) or 0) > 0 then
            result.kept = result.kept + 1
        elseif row.character_data ~= entry.payload then
            result.different = result.different + 1
        end
    end
    return result
end

--- deps : query(sql, params, cb(ok, résultat)), setTimeout(ms, fn), run(fn),
--- pause(), readFile(), encode, decode, normalize, log(texte), options.
function M.new(deps)
    return setmetatable({
        deps = deps,
        opened = false, -- vrai quand la base est prête et le fichier examiné
        waiting = {},   -- lectures demandées avant l'ouverture
        legacy = nil,   -- [identifiant] = texte, le temps de l'import
        revisions = {}, -- dernière révision demandée, même après un refus
        confirmees = {}, -- dernière révision effectivement lue en base
        relectures = {}, -- dernière visite connectée à avertir en cas d'écriture tardive
        pending = {},   -- [identifiant] = écriture pas encore confirmée
    }, Store)
end

-- Requête avec limite de temps : oxmysql ne rappelle jamais quand la base tombe
-- (docs/pieges-fivem.md § 8). Après expiration seule une confirmation
-- tardive d'écriture peut déclencher une nouvelle lecture, sans double réponse.
function Store:ask(sql, params, timeoutMs, done, tardive)
    local settled, expiree = false, false
    local function settle(ok, result)
        if settled then
            if expiree and ok and tardive then
                expiree = false
                tardive()
            end
            return
        end
        settled = true
        if ok then self.failing = nil end
        done(ok, result)
    end
    self.deps.setTimeout(timeoutMs, function()
        if settled then return end
        expiree = true
        settle(false, 'sans réponse')
    end)
    self.deps.query(sql, params, settle)
end

-- Une ligne de journal par panne, pas une par joueur et par essai.
function Store:report(what, failure)
    if self.failing then return end
    self.failing = true
    self.deps.log(('base indisponible (%s de personnage : %s)'):format(what, M.shortError(failure)))
end

-- ---------------------------------------------------------------- Lecture

--- Lit le personnage d'un joueur. `wanted()` dit si le joueur attend encore.
--- done('ready', personnage ou nil), done('invalid') si la ligne est illisible,
--- done('unavailable') une fois si la base tarde ; la lecture continue ensuite.
function Store:load(identifier, wanted, done)
    local options = self.deps.options
    local finished, warned, numero = false, false, 0
    local attempt

    local function unavailable()
        if finished or warned or not wanted() then return end
        warned = true
        done('unavailable')
    end

    local function finish(payload)
        finished = true
        if payload == nil then return done('ready', nil) end
        local character = M.decodeCharacter(payload, self.deps)
        if character then return done('ready', character) end
        self.deps.log('personnage illisible en base : laissé tel quel (docs/lobby.md § 9)')
        done('invalid')
    end

    -- Une autre session peut encore avoir une sauvegarde en vol. Sa valeur
    -- n'est pas définitive. Relire le résultat en base après succès ou échec.
    local function attendreEcriture()
        local entry = self.pending[identifier]
        if not entry then return false end
        entry.readers = entry.readers or {}
        entry.readers[#entry.readers + 1] = attempt
        return true
    end

    attempt = function()
        if not wanted() or attendreEcriture() then return end
        if not self.opened then
            self.waiting[#self.waiting + 1] = attempt
            return
        end
        numero = numero + 1
        local tour, avant = numero, self.revisions[identifier]
        self:ask(M.SQL.read, { identifier }, options.queryTimeoutMs, function(ok, rows)
            if tour ~= numero or not wanted() then return end
            if not ok then
                self:report('lecture', rows)
                unavailable()
                self.deps.setTimeout(options.retryMs, attempt)
                return
            end
            if attendreEcriture() then return end
            -- Une sauvegarde peut avoir entièrement fini depuis ce SELECT.
            -- Repartir de l'état confirmé au lieu de publier la réponse périmée.
            if avant ~= self.revisions[identifier] then return attempt() end
            -- Fichier de secours illisible et aucune ligne : un personnage s'y trouve
            -- peut-être. Pas de créateur à sa place ; la ligne, elle, reste intacte.
            if not rows[1] and self.blocked then
                finished = true
                return done('blocked')
            end
            local payload, revision = M.choose(rows[1], self.legacy and self.legacy[identifier])
            self.confirmees[identifier] = math.max(self.confirmees[identifier] or 0, revision)
            self.revisions[identifier] = math.max(self.revisions[identifier] or 0, revision)
            finish(payload)
        end)
    end

    self.relectures[identifier] = attempt
    attempt()
    if not finished then self.deps.setTimeout(options.queryTimeoutMs, unavailable) end
end

-- ---------------------------------------------------------------- Écriture

--- Enregistre (ou réinitialise si `character` est nil). Renvoie true si la demande
--- est prise en charge, sinon false et 'not_loaded' | 'encode' | 'too_large' |
--- 'unreadable'. N'attend pas la base. `done(true)` quand la base a confirmé cette
--- écriture (ou une plus récente qui la couvre) ; `done(false, 'unavailable')` si
--- elle a échoué ou n'a pas répondu dans le délai. Une écriture échouée n'est pas
--- rejouée : elle a pu passer quand même, la révision garantit seulement qu'une
--- version plus ancienne n'écrase jamais une plus récente.
function Store:save(identifier, character, done)
    local revision = self.revisions[identifier]
    if not revision then return false, 'not_loaded' end
    local payload
    if character ~= nil then
        local reason
        payload, reason = M.encodeCharacter(character, self.deps)
        if not payload then return false, reason end
    end
    self.revisions[identifier] = revision + 1
    local entry = self.pending[identifier]
    local isNew = entry == nil
    if isNew then
        entry = { payload = payload, revision = revision + 1, waiters = {} }
        self.pending[identifier] = entry
    else
        -- Écriture en cours : push() enverra cette valeur à la suite de celle-ci.
        entry.payload, entry.revision = payload, revision + 1
    end
    if done then entry.waiters[#entry.waiters + 1] = { revision = revision + 1, done = done } end
    if isNew then self:push(identifier, entry) end
    return true
end

-- Confirme les demandes couvertes par une écriture réussie (révision égale ou
-- plus ancienne). Les autres attendent la suite.
local function confirm(entry, revision)
    local due, waiting = {}, {}
    for _, waiter in ipairs(entry.waiters) do
        if waiter.revision <= revision then due[#due + 1] = waiter else waiting[#waiting + 1] = waiter end
    end
    entry.waiters = waiting
    for _, waiter in ipairs(due) do waiter.done(true) end
end

-- Une écriture échouée ou sans réponse n'est pas rejouée : toutes ses demandes
-- sont annoncées non enregistrées.
local function abandon(entry)
    local due = entry.waiters
    entry.waiters = {}
    for _, waiter in ipairs(due) do waiter.done(false, 'unavailable') end
end

-- Une révision réservée puis refusée crée un trou. Une ancienne requête
-- même de numéro supérieur ne dépasse jamais une ligne qu'elle n'a pas lue.
local function writeQuery(identifier, entry, lue)
    if entry.payload == nil then return M.SQL.reset, { identifier, entry.revision, lue, lue } end
    return M.SQL.write, { identifier, entry.payload, entry.revision, lue, lue }
end

local function relire(entry)
    for _, lire in ipairs(entry.readers or {}) do lire() end
end

function Store:push(identifier, entry, reprise)
    local timeout = self.deps.options.queryTimeoutMs
    local revision, payload = entry.revision, entry.payload
    local sql, params = writeQuery(identifier, entry, self.confirmees[identifier])

    local function echec(motif)
        self:report('écriture', motif)
        self.pending[identifier] = nil
        abandon(entry)
        relire(entry)
    end

    local function verifier(ok, rows)
        if not ok then return echec(rows) end
        local row = rows[1]
        local observee = row and tonumber(row.revision)
        if not observee or rows[2] then return echec('ligne non confirmée') end
        self.revisions[identifier] = math.max(self.revisions[identifier], observee)
        local connue = self.confirmees[identifier]
        self.confirmees[identifier] = math.max(connue, observee)
        if observee > revision or observee < connue then return echec('révision différente') end
        if observee ~= revision or row.character_data ~= payload then
            -- Le serveur précédent a pu écrire la même révision entre la
            -- lecture initiale et notre requête. Seul le serveur encore actif
            -- peut reprendre ce choix, une fois, sur la révision suivante.
            if reprise or entry.fermee or observee <= connue or observee >= 4294967295 then
                return echec('révision déjà utilisée')
            end
            entry.revision = math.max(entry.revision, observee + 1)
            self.revisions[identifier] = entry.revision
            return self:push(identifier, entry, true)
        end
        confirm(entry, revision)
        if entry.revision ~= revision and not entry.fermee then
            return self:push(identifier, entry) -- modifié entre-temps
        end
        self.pending[identifier] = nil
        if entry.fermee then abandon(entry) end
        relire(entry)
    end

    self:ask(sql, params, timeout, function(ok, failure)
        if not ok then return echec(failure) end
        -- ON DUPLICATE KEY peut réussir sans changer la ligne.
        self:ask(M.SQL.read, { identifier }, timeout, verifier)
    end, function()
        local relireVisite = self.relectures[identifier]
        if relireVisite then relireVisite() end
    end)
end

function Store:oublierLecture(identifier)
    self.relectures[identifier] = nil
end

--- Dernière tentative à l'arrêt : renvoie le nombre d'écritures non confirmées.
--- Rejouer une écriture déjà passée ne change rien (révision égale).
function Store:flush()
    local count = 0
    for identifier, entry in pairs(self.pending) do
        count = count + 1
        entry.fermee = true
        local sql, params = writeQuery(identifier, entry, self.confirmees[identifier])
        self.deps.query(sql, params, function() end)
    end
    return count
end

-- ---------------------------------------------------------------- Démarrage

--- À appeler quand le schéma est prêt : examine le fichier si l'import n'est
--- pas marqué fait, ouvre les lectures, puis importe en arrière-plan.
function Store:start()
    local deps, options = self.deps, self.deps.options
    self:ask(M.SQL.importDone, { M.IMPORT_SOURCE }, options.queryTimeoutMs, function(ok, rows)
        if not ok then
            self:report('démarrage', rows)
            deps.setTimeout(options.retryMs, function() self:start() end)
            return
        end
        if rows[1] then return self:open() end
        deps.run(function()
            local plan, reason = M.planImport(deps.readFile(), deps, deps.pause)
            if not plan then
                if reason == 'unreadable' then
                    self.blocked = true
                    deps.log(('ERREUR %s illisible : import non fait, fichier gardé tel quel. '
                        .. 'Le réparer puis redémarrer gf_lobby.'):format(options.legacyFile))
                elseif reason == 'no_valid' then
                    deps.log(('%s : aucun personnage valable, import non fait, fichier gardé tel quel.')
                        :format(options.legacyFile))
                end
                return self:open()
            end
            self.legacy = {}
            for _, entry in ipairs(plan.entries) do self.legacy[entry.identifier] = entry.payload end
            self:open()
            self:import(plan)
        end)
    end)
end

function Store:open()
    self.opened = true
    local waiting = self.waiting
    self.waiting = {}
    for _, attempt in ipairs(waiting) do attempt() end
end

--- Import par lots, vérifiés un par un, puis marque « fait ». Un échec reprend
--- tout depuis le début : chaque lot peut être rejoué sans rien changer.
function Store:import(plan)
    local deps, options = self.deps, self.deps.options
    local kept = 0
    local nextChunk

    local function failed(step, detail)
        deps.log(('import des personnages : échec (%s : %s), nouvel essai dans %d s'):format(
            step, M.shortError(detail), options.importRetryMs // 1000))
        deps.setTimeout(options.importRetryMs, function() self:import(plan) end)
    end

    local function mark()
        local counts = { M.IMPORT_SOURCE, #plan.entries, kept, plan.rejected }
        self:ask(M.SQL.importMark, counts, options.importTimeoutMs, function(ok, failure)
            if not ok then return failed('marque', failure) end
            self.legacy = nil
            deps.log(('import des personnages terminé : %d en base, dont %d déjà plus récents ; %d rejetés ; %s gardé')
                :format(#plan.entries, kept, plan.rejected, options.legacyFile))
        end)
    end

    nextChunk = function(first)
        if first > #plan.entries then return mark() end
        local last = math.min(first + options.importChunk - 1, #plan.entries)
        local chunk, values, identifiers = {}, {}, {}
        for i = first, last do
            local entry = plan.entries[i]
            chunk[#chunk + 1] = entry
            identifiers[#identifiers + 1] = entry.identifier
            values[#values + 1] = entry.identifier
            values[#values + 1] = entry.payload
        end
        self:ask(M.importInsertSql(#chunk), values, options.importTimeoutMs, function(ok, failure)
            if not ok then return failed('écriture', failure) end
            self:ask(M.importCheckSql(#chunk), identifiers, options.importTimeoutMs, function(read, rows)
                if not read then return failed('vérification', rows) end
                local result = M.verifyChunk(chunk, rows)
                if result.missing + result.different > 0 then
                    return failed('vérification', ('%d absents, %d différents'):format(
                        result.missing, result.different))
                end
                kept = kept + result.kept
                nextChunk(last + 1)
            end)
        end)
    end

    nextChunk(1)
end
