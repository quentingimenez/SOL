-- Deux étapes d'oxmysql utilisées par le garage. Le verrou appartient au
-- compte. La requête reste sans effet si le serveur refuse la transaction.
return function(db, pause)
    function db.startTransaction(traiter)
        local titulaire, ecriture, params
        local accord = traiter(function(sql, valeurs)
            if sql:find('FROM gf_comptes', 1, true) then
                assert(sql:find('FOR UPDATE', 1, true))
                titulaire = valeurs[1]
                if pause then pause('verrou') end
                return { { identifier = titulaire } }
            end
            assert(sql:find('INSERT INTO gf_player_vehicle_', 1, true))
            assert(titulaire and titulaire == valeurs[1] and not ecriture)
            ecriture, params = sql, valeurs
            if pause then pause('écriture') end
            return { affectedRows = 1 }
        end)
        -- Comme le pilote, une réponse explicite false annule les écritures.
        if accord == false then return false end
        if ecriture then db.update.await(ecriture, params) end
        return true
    end
end
