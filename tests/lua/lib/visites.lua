-- Registre de visites pour les tests des commandes. Chaque UID peut différer
-- de l'adresse moteur. Les tests de gf_db exercent le véritable index inverse.
return function(options)
    options = options or {}
    local base = dofile('tests/lua/lib/comptes.lua')(options.base, function(src)
        local uid = options.uid and options.uid(src) or src
        return 'fivem:' .. (100000 + uid), options.jeton and options.jeton(src), uid,
            options.reaffectee and options.reaffectee(src)
    end)
    function base:Route(uid)
        if type(uid) ~= 'number' or uid < 1 or uid % 1 ~= 0 or uid > 4294967295 then return end
        local src = uid
        if options.route then src = options.route(uid) end
        if not src or (options.nom and not options.nom(src)) then return end
        local _, _, courant = self:Session(src)
        if courant == uid then return src end
    end
    return base
end
