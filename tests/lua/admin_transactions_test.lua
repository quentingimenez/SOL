-- Opérations temporelles du journal avec confirmations perdues et purge concurrente.
local root = os.getenv('GF_ROOT') or '.'
package.path = root .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local function serveur()
    local s = { lignes = {}, uuid = 0, pret = true, sequence = {}, journal = {}, visite = 'a' }
    local base = require('comptes')({ Pret = function() return s.pret end }, function(src)
        if src == 7 then return 'fivem:71071', s.visite, 91 end
    end)
    local function uuid()
        if s.echec == 'cle' then coroutine.yield() end
        s.uuid = s.uuid + 1
        return ('00000000-0000-0000-0000-%012d'):format(s.uuid)
    end
    local sql = { scalar = { await = uuid } }
    function sql.startTransaction(traiter)
        if s.echec == 'exception' then error('refus immédiat') end
        local lignes = { table.unpack(s.lignes) }
        local ok, accord = pcall(traiter, function(texte, params)
            if texte:find('DELETE FROM gf_admin_log',1,true) then
                local n = #lignes
                if s.suppression then s.suppression() end
                lignes = {}
                return { affectedRows = n }
            end
            if texte:find('SELECT UUID()',1,true) then return { { cle = uuid() } } end
            assert(texte:find('INSERT INTO gf_admin_log',1,true))
            local cle = params[#params]
            s.sequence[#s.sequence + 1] = cle
            if s.echec == 'muet' then coroutine.yield() end
            if s.echec == 'detail' then error('refus de la requête ' .. table.concat(params, ' ')) end
            if s.echec == 'refus' then return nil end
            if s.echec == 'sans effet' then return { affectedRows = 0, insertId = 0 } end
            if s.echec == 'trace' and table.concat(params, ' '):find('journal_efface') then
                error('marqueur inaccessible')
            end
            for i, ligne in ipairs(lignes) do
                if ligne.cle == cle then
                    assert(texte:find('ON DUPLICATE KEY UPDATE',1,true))
                    return { affectedRows = 0, insertId = i }
                end
            end
            lignes[#lignes+1] = { cle = cle, texte = table.concat(params, ' ') }
            return { affectedRows = 1, insertId = #lignes }
        end)
        if not ok then
            s.erreurPilote = accord
            return false
        end
        if not accord or s.echec == 'transaction' then return false end
        s.lignes = lignes
        if s.echec == 'apres' then error('accusé perdu') end
        return true
    end
    local sb = F.sandbox({ exports = { gf_db = base }, globals = {
        MySQL = sql, GetPlayerName = function() return 'Visiteur' end,
        GetResourceState = function() return 'started' end,
        print = function(ligne) s.journal[#s.journal + 1] = ligne end,
    } })
    for _, nom in ipairs({ 'texte','file_journal','audit' }) do
        sb:load('server-data/resources/[sol]/gf_admin/' .. nom .. '.lua')
    end
    sb.env.CreateThread = function(fn)
        local co = coroutine.create(fn)
        local ok, err = coroutine.resume(co)
        assert(ok,err)
        if coroutine.status(co) == 'suspended' then s.tardif = co end
    end
    s.sb, s.audit, s.action = sb, sb.env.GfAudit, sb.provided.LogAction
    return s
end

for _, panne in ipairs({ 'exception','refus','sans effet','muet','transaction','apres','detail' }) do
    local s = serveur()
    s.echec = panne
    s.action(7,'role',nil,'premier')
    assert(not s.erreurPilote, 'détail de la transaction privé après ' .. panne)
    assert(#s.lignes == (panne == 'apres' and 1 or 0), panne)
    s.echec = nil
    s.sb:advance(60000)
    s.audit.viderFile()
    assert(#s.lignes == 1 and s.lignes[1].texte:find('premier'), 'action à reprendre après ' .. panne)
    assert(s.lignes[1].texte:find('fivem:71071',1,true) and #s.lignes[1].cle == 36)
    s.action(7,'role',nil,'deuxieme')
    if s.tardif then assert(coroutine.resume(s.tardif)) end
    s.audit.viderFile()
    assert(#s.lignes == 2 and s.lignes[2].texte:find('deuxieme'), 'ni perte ni doublon après ' .. panne)
    for _, ligne in ipairs(s.journal) do assert(not ligne:find('fivem:',1,true)) end
end

for _, panne in ipairs({ 'trace', 'transaction', 'visite', 'aucune' }) do
    local s = serveur()
    s.action(7,'role',nil,'historique')
    s.pret = false
    s.action(7,'role',nil,'attente')
    s.pret = true
    s.echec = panne
    local concomitant = false
    s.suppression = function()
        if panne == 'visite' then s.visite = 'b' end
        s.action(7,'role',nil,'nouvelle')
        concomitant = true
        assert(s.audit.effacer(7) == false, 'deux purges simultanées')
    end
    local ok, n = s.audit.effacer(7)
    assert(not s.erreurPilote, 'la transaction ne divulgue pas son exception au pilote SQL')
    s.echec = nil
    s.audit.viderFile()
    if panne == 'aucune' then
        assert(ok and n == 2 and concomitant and #s.lignes == 2)
        assert(s.lignes[1].texte:find('journal_efface') and s.lignes[1].texte:find('2 ligne'))
        assert(s.lignes[2].texte:find('nouvelle'))
    else
        assert(not ok, 'aucun succès annoncé après ' .. panne)
        assert(#s.lignes == (concomitant and 3 or 2), 'retour arrière ' .. panne)
        assert(s.lignes[1].texte:find('historique') and s.lignes[2].texte:find('attente'))
    end
end
for _, panne in ipairs({ 'cle', 'suppression', 'muet' }) do
    local s, resultat = serveur()
    s.action(7,'role',nil,'historique')
    s.echec = panne
    if panne == 'suppression' then s.suppression = function() coroutine.yield() end end
    local co = coroutine.create(function() resultat = s.audit.effacer(7) end)
    assert(coroutine.resume(co))
    assert(coroutine.status(co) == 'suspended')
    s.echec, s.suppression = nil, nil
    s.action(7,'role',nil,'apres')
    s.sb:advance(60000)
    s.audit.viderFile()
    assert(#s.lignes == 2, 'file bloquée pendant une purge sans réponse à ' .. panne)
    assert(coroutine.resume(co))
    assert(resultat == false and #s.lignes == 2 and s.lignes[1].texte:find('historique'))
    assert(s.audit.effacer(7) and #s.lignes == 1, 'nouvelle purge possible')
end
-- La limite de la purge doit déjà être fixée pendant la reprise préalable.
for _, attente in ipairs({ 'cle', 'muet' }) do
    local s, resultat, nombre = serveur()
    s.action(7,'role',nil,'historique')
    s.pret = false
    s.action(7,'role',nil,'attente')
    s.pret, s.echec = true, attente
    local co = coroutine.create(function() resultat, nombre = s.audit.effacer(7) end)
    assert(coroutine.resume(co))
    assert(coroutine.status(co) == 'suspended')
    s.echec = nil
    s.action(7,'role',nil,'nouvelle')
    assert(coroutine.resume(co))
    assert(coroutine.status(co) == 'dead')
    s.audit.viderFile()
    assert(s.lignes[#s.lignes].texte:find('nouvelle'), 'action perdue pendant la reprise ' .. attente)
    if resultat then
        assert(nombre == 2 and #s.lignes == 2 and s.lignes[1].texte:find('journal_efface'))
    else
        assert(#s.lignes == 3 and s.lignes[1].texte:find('historique') and s.lignes[2].texte:find('attente'))
    end
end
print('Journal admin, sept pannes et neuf scénarios de purge vérifiés')
