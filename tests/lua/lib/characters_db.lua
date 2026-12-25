-- =============================================================================
--  Fausse base pour les tests des personnages (gf_characters).
--  Elle INTERPRÈTE le SQL du produit : colonnes, valeurs, clause ON DUPLICATE
--  KEY UPDATE évaluée de gauche à droite comme MariaDB. Retirer une garde dans
--  le SQL change donc le résultat des tests. Un SQL inconnu est une erreur.
--
--  db.mode : 'ok'      réponse au prochain db:run()
--            'error'   réponse d'erreur, rien d'exécuté
--            'silent'  ni exécution ni réponse (oxmysql quand la base tombe)
--            'late'    gardé de côté : db:release() l'exécute plus tard
--  Ce n'est PAS MariaDB : syntaxe et schéma se vérifient sur une vraie base.
-- =============================================================================

local D = {}
D.__index = D

local KEYS = { gf_characters = 'identifier', gf_character_imports = 'source' }

function D.new()
    return setmetatable({
        tables = { gf_characters = {}, gf_character_imports = {} },
        mode = 'ok', queue = {}, held = {}, writes = 0, reads = 0,
    }, D)
end

-- Découpe aux virgules hors parenthèses.
local function splitTop(text)
    local out, depth, start = {}, 0, 1
    for i = 1, #text do
        local c = text:sub(i, i)
        if c == '(' then
            depth = depth + 1
        elseif c == ')' then
            depth = depth - 1
        elseif c == ',' and depth == 0 then
            out[#out + 1] = text:sub(start, i - 1)
            start = i + 1
        end
    end
    out[#out + 1] = text:sub(start)
    for i, item in ipairs(out) do out[i] = item:match('^%s*(.-)%s*$') end
    return out
end

-- Traduit une expression SQL simple en Lua et l'évalue : `row` est la ligne en
-- base, `new` la ligne proposée (VALUES(colonne)).
local function evaluate(expression, row, new)
    local lua = expression:gsub('VALUES%((%w[%w_]*)%)', 'new.%1')
    lua = lua:gsub(' AND ', ' and ')
    lua = lua:gsub('IF%(', 'iff('):gsub('GREATEST%(', 'max('):gsub('([^<>=])=([^=])', '%1==%2')
    local chunk = assert(load('return ' .. lua, 'sql', 't', setmetatable({
        new = new,
        max = math.max,
        iff = function(condition, a, b)
            if condition then return a end
            return b
        end,
    }, { __index = row })), 'SQL non compris : ' .. expression)
    return chunk()
end

local function runInsert(self, sql, params)
    local name, columns, values, update = sql:match(
        '^INSERT INTO (%S+) (%b()) VALUES%s+(.-)%s*ON DUPLICATE KEY UPDATE%s+(.+)$')
    assert(name and self.tables[name], 'INSERT non compris : ' .. sql)
    local names = splitTop(columns:sub(2, -2))
    local cursor = 0
    for group in values:gmatch('%b()') do
        local items = splitTop(group:sub(2, -2))
        assert(#items == #names, 'INSERT : colonnes et valeurs différentes')
        local row = {}
        for i, item in ipairs(items) do
            if item == '?' then
                cursor = cursor + 1
                row[names[i]] = params[cursor]
            elseif item ~= 'NULL' then
                row[names[i]] = assert(tonumber(item), 'valeur non comprise : ' .. item)
            end
        end
        local key = row[KEYS[name]]
        assert(type(key) == 'string' and #key <= 64, 'clé invalide')
        assert(row.character_data == nil or #row.character_data <= 65535, 'texte trop long')
        local current = self.tables[name][key]
        if not current then
            self.tables[name][key] = row
        else
            local suite = update:gsub('%?', function()
                cursor = cursor + 1
                return tostring(assert(math.tointeger(params[cursor])))
            end)
            for _, assignment in ipairs(splitTop(suite)) do
                local column, expression = assignment:match('^([%w_]+)%s*=%s*(.+)$')
                assert(column, 'affectation non comprise : ' .. assignment)
                current[column] = evaluate(expression, current, row)
            end
        end
    end
    self.writes = self.writes + 1
    return { affectedRows = 1 }
end

local function runSelect(self, sql, params)
    local columns, name, where = sql:match('^SELECT (.-) FROM (%S+) WHERE (.+)$')
    assert(name and self.tables[name], 'SELECT non compris : ' .. sql)
    local key = KEYS[name]
    assert(where:find('^' .. key .. ' = %?$') or where:find('^' .. key .. ' IN %('),
        'WHERE non compris : ' .. where)
    self.reads = self.reads + 1
    local rows = {}
    for _, value in ipairs(params) do
        local row = self.tables[name][value]
        if row then
            local copy = {}
            for _, column in ipairs(splitTop(columns)) do copy[column] = row[column] end
            rows[#rows + 1] = copy
        end
    end
    return rows
end

function D:execute(op)
    local sql = op.sql:gsub('%s+', ' '):match('^%s*(.-)%s*$')
    local _, placeholders = sql:gsub('%?', '')
    assert(placeholders == #op.params,
        ('%d paramètres attendus, %d reçus : %s'):format(placeholders, #op.params, sql))
    if sql:find('^INSERT') then return runInsert(self, sql, op.params) end
    return runSelect(self, sql, op.params)
end

-- Serveur de test sans latence, avec un stockage isolé à chaque démarrage.
function D.immediate()
    local db = D.new()
    local source = 'characters.json'
    db.tables.gf_character_imports[source] = { source = source }
    return {
        query = function(sql, params, cb)
            cb(db:execute({ sql = sql, params = params }))
        end,
    }
end

function D:query(sql, params, cb)
    local op = { sql = sql, params = params, cb = cb, mode = self.mode }
    if op.mode == 'silent' then return end
    if op.mode == 'late' then
        self.held[#self.held + 1] = op
        return
    end
    self.queue[#self.queue + 1] = op
end

-- Exécute ce qui attend, réponses comprises, jusqu'au calme (ou `limit` requêtes).
function D:run(limit)
    local done = 0
    while #self.queue > 0 and (not limit or done < limit) do
        assert(done < 2000, 'file de requêtes sans fin : une écriture se relance sans fin')
        local op = table.remove(self.queue, 1)
        if op.mode == 'error' then
            op.cb(false, 'x was unable to execute a query!\nQuery: x\n["license:secret"]\nConnection lost')
        else
            op.cb(true, self:execute(op))
        end
        done = done + 1
    end
    return done
end

-- Exécute les requêtes retardées, puis donne leur réponse tardive.
function D:release()
    local held = self.held
    self.held = {}
    for _, op in ipairs(held) do op.cb(true, self:execute(op)) end
end

return D
