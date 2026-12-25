-- Un flot plus rapide que les lots SQL sature le tampon du journal.
-- Les lignes sont conservées dans l'ordre et les nouvelles remplacent les
-- plus anciennes, sans décaler la file à chaque perte ou écriture.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local demarrer = require('serveur_journal')

local function serveur()
    local sb, db = demarrer()
    local s = { lectures = 0, decalages = 0, requetes = {}, logs = db.logs, pret = true, sb = sb }
    sb.env.table = setmetatable({ remove = function(t, i)
        if i then s.decalages = s.decalages + #t - i end
        return table.remove(t, i)
    end }, { __index = table })
    sb.env.exports.gf_db.Pret = function() s.lectures = s.lectures + 1 return s.pret end
    local transaction = sb.env.MySQL.startTransaction
    sb.env.MySQL.startTransaction = function(traiter)
        return transaction(function(sql)
            return traiter(function(q, params)
                if q:find('INSERT INTO gf_match_events', 1, true) then
                    s.requetes[#s.requetes + 1] = params
                    if s.panne then error('base indisponible') end
                end
                return sql(q, params)
            end)
        end)
    end
    T.equal(sb.timeouts[1].due, 2000, 'délai initial')
    function s.tick(ms) sb:advance(ms or 2000) end
    function s.ajouter(t)
        -- Le temps de la ligne est indépendant de l'horloge de l'ordonnanceur.
        sb.env.GetGameTimer = function() return t end
        sb:emit('gf:phase', { mode = 'attack', phase = 'active' })
    end
    return s
end

do
    local s = serveur()
    s.tick()
    T.equal(s.lectures, 0, 'aucune lecture de disponibilité sans données')
    for t = 1, 20004 do s.ajouter(t) end
    s.ajouter(60000)
    T.equal(#s.logs, 1, 'pertes regroupées')
    T.check(s.logs[1]:find('5 lignes perdues', 1, true) ~= nil, 'cinq pertes comptabilisées')
    s.pret = false
    s.tick()
    T.equal(#s.requetes, 0, 'aucun envoi avant disponibilité')
    s.pret = true
    s.tick()
    T.equal(#s.requetes[1], 800, '200 phases par lot, 4 paramètres liés par phase')
    for i = 1, 200 do
        T.equal(s.requetes[1][4*i-2], i + 5, 'ordre après débordement ' .. i)
    end
    T.equal(#s.requetes, 5, 'cinq lots par passage en cas de retard')
    T.equal(s.requetes[2][2], 206, 'reprise à la première ligne non envoyée')
    s.tick(250)
    T.equal(#s.requetes, 10, 'pas de 250 ms tant que la file reste pleine')
    T.equal(s.decalages, 0, 'aucune ligne décalée lors des pertes et des lots')
end

do
    local s = serveur()
    s.panne = true
    s.ajouter(1)
    s.tick()
    s.tick()
    s.ajouter(2)
    s.tick()
    s.panne = false
    s.tick()
    T.equal(#s.requetes, 5, 'trois échecs puis reprise du lot et du suivant')
    for i = 1, 4 do T.equal(s.requetes[i][2], 1, 'relance du même lot ' .. i) end
    T.equal(s.requetes[5][2], 2, 'le second lot suit le premier confirmé')
    T.equal(#s.logs, 1, 'une seule alerte pendant la panne')
    T.check(s.logs[1]:find('nouvel essai', 1, true) ~= nil, 'reprise annoncée')
    s.ajouter(3)
    s.sb:arreter()
    T.equal(s.requetes[6][2], 3, 'vidange à l’arrêt')
end

-- Les manches de deux instances ne se mélangent pas.
do
    local s = serveur()
    s.sb:emit('gf:matchStarted', { mode = 'attack', instance = 101 })
    s.sb:emit('gf:phase', { mode = 'attack', instance = 101, manche = 3, phase = 'active' })
    s.sb:emit('gf:phase', { mode = 'attack', instance = 102, manche = 6, phase = 'active' })
    s.sb:emit('gf:phase', { mode = 'attack', instance = 101, phase = 'fin' })
    s.tick()
    local p = s.requetes[1]
    T.equal(p[3], 0, 'début du match à la manche zéro')
    T.equal(p[9], 3, 'manche du premier match')
    T.equal(p[14], 6, 'manche indépendante dans une autre instance')
    T.equal(p[20], 3, 'manche du premier match conservée')
    T.equal(p[18], p[1], 'même identifiant de match')
end

-- Plusieurs tours complets d'une file courte, avec retraits partiels.
local J = serveur().sb.env.Journal
for _, plafond in ipairs({ 0, -1, 0.5, 1.5, 0/0, math.huge, '7', false }) do
    local ok = pcall(J.nouveau, plafond)
    T.check(not ok, 'capacité invalide refusée à la création : ' .. tostring(plafond))
end
local unique = J.nouveau(1)
for i = 1, 3 do
    local ok, perte = J.ajouter(unique, { mode = 'attack', type = 'phase', t_ms = i })
    T.check(ok, 'ligne valide dans un tampon de taille minimale')
    T.equal(perte, i > 1, 'perte à chaque remplacement')
end
T.equal(J.extraireLot(unique, 2)[1].t_ms, 3, 'dernière ligne conservée')
local tampon, reference = J.nouveau(7), {}
for t = 1, 70 do
    J.ajouter(tampon, { mode = 'attack', type = 'phase', t_ms = t })
    reference[#reference + 1] = t
    if #reference > 7 then table.remove(reference, 1) end
    if t % 10 == 0 then
        T.equal(tampon.lignes[0], nil, 'aucune lecture avant la première ligne')
        T.equal(tampon.lignes[8], nil, 'aucune lecture après la dernière ligne')
        local lot = J.extraireLot(tampon, 4)
        local attendu = {}
        for i = 1, 4 do attendu[i] = table.remove(reference, 1) end
        T.deepEqual({lot[1].t_ms, lot[2].t_ms, lot[3].t_ms, lot[4].t_ms}, attendu, 'ordre du lot ' .. t)
        T.equal(#tampon.lignes, #reference, 'taille restante ' .. t)
        T.equal(tampon.lignes[1].t_ms, reference[1], 'tête de la file ' .. t)
    end
end
T.finish('Journal sous charge')
