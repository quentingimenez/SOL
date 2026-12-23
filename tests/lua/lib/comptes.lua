-- Doublure du contrat serveur gf_db. Le test peut fournir son propre registre
-- et réutiliser une adresse de transport ou reconnecter le même compte.
return function(base, session)
    base = base or {}
    session = session or function(src)
        if src and src > 0 then return 'fivem:' .. (100000 + src), 'visite-' .. src end
    end
    local routes = {}
    function base:Session(src)
        if not tonumber(src) or tonumber(src) <= 0 then return end
        local id, jeton, uid, reaffectee = session(src)
        if type(id) == 'string' and id:match('^fivem:[1-9]%d*$') then
            routes[uid or src] = src
            return id, jeton or id, uid or src, reaffectee == true
        end
    end
    function base:Route(uid)
        local src = routes[uid]
        if src then
            local _, _, courant = self:Session(src)
            if courant == uid then return src end
        end
    end
    function base:MemeSession(src, compte, jeton)
        local id, actuel = self:Session(src)
        return id ~= nil and id == compte and actuel == jeton
    end
    return base
end
