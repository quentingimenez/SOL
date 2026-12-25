-- Une adresse de transport change entre playerConnecting et playerJoining et
-- peut être réutilisée. Seul le serveur lit les identifiants. Rien ne vient du client.
local ABSENT = 'Compte Cfx.re introuvable ou invalide. Connecte ton compte Cfx.re à FiveM et réessaie.'
local CONFLIT = 'Plusieurs comptes ou données incompatibles. Contacte le staff. Tes données sont conservées.'
local INDISPONIBLE = 'Vérification du compte indisponible. Réessaie dans un instant.'
local DOUBLON = 'Ce compte est déjà connecté ou en cours de connexion.'
local enCours, actives, routes, annuaire = {}, {}, {}, {}
local entrees, reaffectations = {}, {}
local serie = 0

-- Le mode « titulaire » sert seulement à notifier un refus au même
-- compte Cfx lorsque ses licences ne permettent plus l’admission.
local function identifiants(src, mode)
    local ok, liste = pcall(GetPlayerIdentifiers, src)
    if not ok or type(liste) ~= 'table' then return end
    local compte, licence, anciens = nil, nil, mode == 'historique' and {} or nil
    for _, id in ipairs(liste) do
        if type(id) == 'string' then
            if id:match('^fivem:') then
                if #id > 64 or not id:match('^fivem:[1-9]%d*$') or (compte and compte ~= id) then return end
                compte = id
            elseif mode ~= 'titulaire' and id:match('^license:') then
                if #id > 64 or not id:match('^license:[%da-fA-F]+$') then return end
                if licence and licence ~= id:lower() then return end
                licence = id:lower()
            elseif anciens and #id <= 64 and (id:match('^steam:%x+$') or id:match('^discord:%d+$') or id:match('^license2:%x+$')) then
                anciens[#anciens + 1] = id:lower()
            end
        end
    end
    return compte, licence, anciens
end

-- Le nom de la colonne des rôles est historique. Une ancienne clé est renommée
-- sans addition de soldes, écrasement de personnage ou changement d'UID.
local references = {
    { 'gf_stats_players', 'identifier', true },
    { 'gf_player_weapons' }, { 'gf_player_loadout', 'identifier', true },
    { 'gf_weapon_accessories', 'identifier', true },
    { 'gf_player_vehicles' }, { 'gf_player_vehicle_equipped', 'identifier', true },
    { 'gf_player_vehicle_customs', 'identifier', true },
    { 'gf_trefles', 'identifier', true }, { 'gf_coins', 'identifier', true },
    { 'gf_crate_openings' }, { 'gf_shop_purchases' },
    { 'gf_pass_progress', 'identifier', true }, { 'gf_pass_grants' },
    { 'gf_characters', 'identifier', true }, { 'gf_annuaire' },
    { 'gf_admin_roles', 'license' }, { 'gf_friends' }, { 'gf_friends', 'friend_identifier' },
}

local function proprietaires(sql, cles)
    local liste, params = {}, {}
    local marques = ('?,'):rep(#cles - 1) .. '?'
    for _, ref in ipairs(references) do
        local champ = ref[2] or 'identifier'
        liste[#liste + 1] = ('SELECT %s AS identifier FROM %s WHERE %s IN (%s)'):format(champ, ref[1], champ, marques)
        for _, valeur in ipairs(cles) do params[#params + 1] = valeur end
    end
    return sql(table.concat(liste, ' UNION '), params)
end

local function rattacher(sql, demande)
    local compte, licence = demande.compte, demande.licence
    -- InnoDB arbitre aussi deux demandes simultanées d'une même licence.
    local resultat = sql([[INSERT IGNORE INTO gf_comptes (identifier, ancienne_licence) VALUES (?, NULLIF(?, ''))]], { compte, licence or '' })
    if not resultat then return false end
    local liens = sql([[SELECT identifier, ancienne_licence FROM gf_comptes
        WHERE identifier = ? OR ancienne_licence = ? FOR UPDATE]], { compte, licence or '' })
    if type(liens) ~= 'table' or #liens ~= 1 then return false, CONFLIT end
    local lien = liens[1]
    if lien.identifier ~= compte or (licence and lien.ancienne_licence and licence ~= lien.ancienne_licence) then
        return false, CONFLIT
    end
    local cles = { compte }
    if licence then cles[#cles + 1] = licence end
    for _, id in ipairs(demande.anciens) do cles[#cles + 1] = id end
    local lignes = proprietaires(sql, cles)
    if type(lignes) ~= 'table' then return false end
    if #lignes > 1 then return false, CONFLIT end
    local ancien = lignes[1] and lignes[1].identifier
    if ancien and ancien ~= compte then
        -- Un lien Steam/Discord ne prouve jamais la propriété d'un ancien compte.
        if ancien ~= licence or resultat.affectedRows ~= 1 then return false, CONFLIT end
        for _, ref in ipairs(references) do
            local champ = ref[2] or 'identifier'
            local extra = ref[3] and ', updated_at = updated_at' or ''
            local requete = ('UPDATE %s SET %s = ?%s WHERE %s = ?'):format(ref[1], champ, extra, champ)
            if not sql(requete, { compte, ancien }) then return false end
        end
    end
    if licence and not lien.ancienne_licence then
        if not sql('UPDATE gf_comptes SET ancienne_licence = ? WHERE identifier = ?', { licence, compte }) then return false end
    end
    -- L'UID public reste celui du dossier existant. Ne pas exposer le compte Cfx.
    local fiches = sql('SELECT uid FROM gf_annuaire WHERE identifier = ? FOR UPDATE', { compte })
    if not fiches then return false end
    if fiches[1] then
        demande.uid = tonumber(fiches[1].uid)
    else
        local nouvelle = sql('INSERT INTO gf_annuaire (identifier, pseudo) VALUES (?, ?)', { compte, demande.nom })
        demande.uid = nouvelle and tonumber(nouvelle.insertId)
    end
    local uid = demande.uid
    if not uid or uid <= 0 or uid > 4294967295 or uid % 1 ~= 0 or annuaire[uid] then return false, CONFLIT end
    return true
end

local function correspond(src, demande)
    local compte, licence = identifiants(src)
    return compte == demande.compte and licence == demande.licence
end

local function enAttente(demande)
    return entrees[demande.src] == demande and enCours[demande.compte] == demande
        and correspond(demande.src, demande)
end

local function verifier(demande)
    if not exports.gf_db:Pret() then return INDISPONIBLE end
    -- Le propriétaire de l'import doit confirmer immédiatement, y compris
    -- au redémarrage. Sans écouteur, aucune ancienne clé n'est déplacée.
    local ready = false
    TriggerEvent('gf_db:checkLegacyImport', function() ready = true end)
    if not ready then return INDISPONIBLE end
    local motif
    local valide = MySQL.startTransaction(function(sql)
        if not enAttente(demande) then return false end
        local ok, accord, erreur = pcall(rattacher, sql, demande)
        motif = erreur
        return ok and accord == true and enAttente(demande)
    end)
    if valide ~= true then return motif or INDISPONIBLE end
end

local function session(src)
    local route = routes[tonumber(src)]
    if not route or actives[route.compte] ~= route or not correspond(route.src, route) then return nil end
    -- Le quatrième résultat impose la confirmation des départs ambigus,
    -- même si la ressource vient seulement de rencontrer ce compte.
    return route.compte, route.jeton, route.uid, reaffectations[route.src] == true
end
exports('Session', session)
exports('Route', function(uid)
    local route = annuaire[uid]
    if route and session(route.src) == route.compte then return route.src end
end)
exports('MemeSession', function(src, compte, jeton)
    local id, courant = session(src)
    return id ~= nil and id == compte and courant == jeton
end)

local function liberer(demande)
    if enCours[demande.compte] == demande then enCours[demande.compte] = nil end
    if entrees[demande.src] == demande then entrees[demande.src] = nil end
end

-- Le numéro provisoire relie deux événements du moteur. Une nouvelle
-- demande à cet endroit invalide aussi les requêtes SQL encore en vol.
local function preparer(src)
    if entrees[src] then liberer(entrees[src]) end
    local compte, licence, anciens = identifiants(src, 'historique')
    if not compte then return end
    local nom = GetPlayerName(src) or 'Joueur'
    if not utf8.len(nom) or utf8.len(nom) > 64 then nom = 'Joueur' end
    local demande = { src = src, compte = compte, licence = licence, anciens = anciens, nom = nom }
    entrees[src] = demande
    return demande
end

local function retirer(route)
    if routes[route.src] == route then routes[route.src] = nil end
    if actives[route.compte] == route then actives[route.compte] = nil end
    if annuaire[route.uid] == route then annuaire[route.uid] = nil end
end

local function ouvrir(src, demande)
    liberer(demande)
    local ancienne = routes[src]
    if ancienne then
        -- L'admission et l'adresse ont été confirmées pour un autre compte.
        retirer(ancienne)
        reaffectations[src] = true
    end
    serie = serie + 1
    demande.jeton = ('%d-%d-%d'):format(os.time(), GetGameTimer(), serie)
    demande.src, demande.anciens = src, nil
    actives[demande.compte], routes[src], annuaire[demande.uid] = demande, demande, demande
end

local function reserver(demande, terminer, reprise)
    local src, compte = demande.src, demande.compte
    local fini = false
    local function conclure(erreur)
        if fini then return end
        fini = true
        -- Un conflit de licence reste un refus pour le compte en cours
        -- de reprise. Une adresse passée à un autre compte ne suffit pas.
        local proprietaire = reprise and erreur and entrees[src] == demande and identifiants(src, 'titulaire') == compte
        if erreur then liberer(demande) end
        if not reprise then return terminer(erreur) end
        if proprietaire then DropPlayer(src, erreur) end
    end
    if entrees[src] ~= demande or not correspond(src, demande) then return conclure(CONFLIT) end
    if enCours[compte] or actives[compte] then return conclure(DOUBLON) end
    enCours[compte] = demande
    -- Même remplacée pendant SQL, chaque demande doit conclure une fois.
    SetTimeout(15000, function() conclure(INDISPONIBLE) end)
    local ok, erreur = pcall(verifier, demande)
    if not ok or erreur then return conclure(ok and erreur or INDISPONIBLE) end
    if not enAttente(demande) or annuaire[demande.uid] then return conclure(CONFLIT) end
    demande.admise = true
    if reprise then
        ouvrir(src, demande)
        reaffectations[src] = true
        TriggerEvent('gf_db:sessionRouverte', src, compte, demande.jeton)
    else
        -- Un autre filtre peut encore refuser. La réservation n'est pas une session.
        SetTimeout(120000, function() liberer(demande) end)
    end
    conclure()
end

AddEventHandler('playerConnecting', function(_, _, deferrals)
    local src = tonumber(source)
    deferrals.defer()
    local demande = preparer(src)
    Wait(0)
    if not demande then return deferrals.done(ABSENT) end
    reserver(demande, deferrals.done)
end)

AddEventHandler('playerJoining', function(ancien)
    local src = tonumber(source)
    local compte = identifiants(src)
    local demande = enCours[compte]
    if not demande or not demande.admise or entrees[tonumber(ancien)] ~= demande
        or not correspond(src, demande) or actives[compte] or annuaire[demande.uid] then
        if demande and demande.admise and entrees[tonumber(ancien)] == demande then liberer(demande) end
        return DropPlayer(src, compte and CONFLIT or ABSENT)
    end
    ouvrir(src, demande)
end)

-- Au redémarrage du registre, une requête bloquée pour un compte
-- ne retarde ni la confirmation ni le refus des autres joueurs.
local function reprendre(src)
    local demande = preparer(src)
    if not demande then
        DropPlayer(src, ABSENT)
    else
        demande.reprise = true
        CreateThread(function()
            local limite = GetGameTimer() + 60000
            while entrees[src] == demande and not exports.gf_db:Pret() and GetGameTimer() < limite do Wait(250) end
            if entrees[src] ~= demande then return end
            if routes[src] or not GetPlayerName(src) then return liberer(demande) end
            reserver(demande, nil, true)
        end)
    end
end

AddEventHandler('playerDropped', function()
    local src = tonumber(source)
    local demande = entrees[src]
    if demande then
        if demande.reprise then
            liberer(demande)
            -- Annuler même la transaction en vol. Si le départ concernait
            -- une visite antérieure, repartir avec une demande distincte.
            SetTimeout(0, function()
                if routes[src] or entrees[src] or not GetPlayerName(src) then return end
                if identifiants(src, 'titulaire') ~= demande.compte then return end
                if not correspond(src, demande) then return DropPlayer(src, CONFLIT) end
                reprendre(src)
            end)
        else
            -- Le transport provisoire a lui aussi pu être réattribué.
            SetTimeout(0, function()
                if entrees[src] == demande and not correspond(src, demande) then liberer(demande) end
            end)
        end
    end
    local route = routes[src]
    if not route then return end
    if not reaffectations[src] then return retirer(route) end
    -- Après réattribution, vérifier au tick suivant que c'est bien la
    -- visite courante qui a disparu. Le moteur peut annoncer l'ancien départ.
    SetTimeout(0, function()
        if routes[src] == route and (not GetPlayerName(src) or not correspond(src, route)) then
            reaffectations[src] = nil
            retirer(route)
        end
    end)
end)

for _, valeur in ipairs(GetPlayers()) do reprendre(tonumber(valeur)) end
