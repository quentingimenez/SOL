-- =============================================================================
--  gf_journal - SERVEUR
--  Écoute les événements de match, les met en tampon et les écrit par lots dans
--  MariaDB (table gf_match_events, voir gf_db/migrations/0002_*.sql).
--
--  Aucun événement n'est émis ni diffusé aux clients : cette ressource est un
--  simple observatoire. Les identifiants ne sont stockés que dans la colonne
--  `donnees` (JSON) et ne sont jamais écrits dans un log console.
-- =============================================================================

local matchs, presences, contacts = {}, {}, {}
local compteurMatch = math.random(0, 0x7FFFFFFF)

-- Compte Cfx confirmé et UID public. L'adresse réseau et le jeton restent
-- dans les variables locales du serveur pendant la visite.
local function fiche(p)
    if not GfParticipants.valide(p) then return false end
    return { id = p.compte, uid = p.uid, nom = p.nom }
end

local function joueur(src)
    return fiche(GfParticipants.capturer(src))
end

-- Le compte suit le match. L'index de transport ne sert qu'aux événements
-- moteur, notamment au départ et pendant une admission encore en attente.
local function memoriser(src, visite)
    local ancienne = contacts[src]
    if ancienne and ancienne.identite and presences[ancienne.identite.compte] == ancienne then
        presences[ancienne.identite.compte] = nil
    end
    contacts[src] = visite
    if not visite then return end
    visite.route = src
    if visite.identite then
        local compte = visite.identite.compte
        local autre = presences[compte]
        if autre then contacts[autre.route] = nil end
        presences[compte] = visite
    end
end

local function memeVisite(src, visite)
    local v = visite.identite
    if not v then return false end
    local ok, meme = pcall(function() return exports.gf_db:MemeSession(src, v.compte, v.jeton) end)
    return ok and meme == true
end

local function equipeDe(src)
    if type(src) ~= 'number' or GetResourceState('gf_core') ~= 'started' then return nil end
    local ok, equipe = pcall(function()
        return exports.gf_core:GetTeam(src)
    end)
    if not ok then return nil end
    return equipe
end

local function modeDe(src)
    if GetResourceState('gf_core') ~= 'started' then return nil end
    local ok, mode = pcall(function()
        return exports.gf_core:GetMode(src)
    end)
    if not ok then return nil end
    return mode
end

local function cleMatch(mode, instance)
    if (mode == 'attack' or mode == 'domination') and instance then return mode .. ':' .. instance end
    return mode
end

local function instanceDe(src)
    if src and GetPlayerRoutingBucket then return GetPlayerRoutingBucket(src) end
end

local function ajouter(typeLigne, mode, donnees, manche, instance)
    if type(mode) ~= 'string' or mode == '' then return end
    local match = matchs[cleMatch(mode, instance)]
    if mode == 'attack' or mode == 'domination' then donnees.instance = instance end
    if match then donnees.forced = match.essai end
    Journal.consigner({
        match_id = match and match.id,
        mode = mode,
        manche = manche or (match and match.manche),
        t_ms = GetGameTimer(),
        type = typeLigne,
        donnees = donnees,
    })
end

function Journal.interrompre()
    for cle, match in pairs(matchs) do
        ajouter('abandon', match.mode, { raison = 'arrêt du journal' }, nil, match.instance)
        matchs[cle] = nil
    end
end

local function confirmerArrivee(visite, participantFinal)
    local src, v = visite.route, visite.identite
    if contacts[src] ~= visite or visite.annoncee or not v then return end
    if participantFinal then
        if participantFinal.compte ~= v.compte or participantFinal.jeton ~= v.jeton then return end
        visite.equipe = participantFinal.equipe or visite.equipe
    else
        if not memeVisite(src, visite) then return end
        visite.equipe = equipeDe(src) or visite.equipe
        visite.instance = visite.instance or instanceDe(src)
    end
    visite.annoncee = true
    ajouter('arrivee', visite.mode, { joueur = fiche(v), equipe = visite.equipe }, nil, visite.instance)
end

AddEventHandler('gf:hit', function(data)
    if type(data) ~= 'table' then return end
    local mode = modeDe(data.sender)
    if type(mode) ~= 'string' or mode == '' then return end

    ajouter('touche', mode, {
        tireur = joueur(data.sender) or false,
        victime = joueur(data.victim) or false,
        arme = data.weapon,
        degats = tonumber(data.damage) or 0,
        willKill = data.willKill and true or false,
        composant = data.component,
        accepte = data.accepted and true or false,
        raison = tostring(data.reason or '?'),
    }, nil, instanceDe(data.sender))
end)

AddEventHandler('gf:matchStarted', function(data)
    if type(data) ~= 'table' then return end
    local mode = data.mode
    if type(mode) ~= 'string' or mode == '' then return end

    compteurMatch = compteurMatch + 1
    local cle = cleMatch(mode, data.instance)
    matchs[cle] = {
        id = Journal.nouvelIdMatch(mode, os.time(), compteurMatch),
        manche = 0, essai = data.forced == true, mode = mode, instance = data.instance,
    }
    -- Effectif au coup d'envoi : les joueurs restés à 0 kill / 0 mort sans ligne
    -- rattachée au match seraient sinon absents du recalcul.
    local listeJoueurs = {}
    local inscrits = GfParticipants.liste(data.joueurs)
    for _, p in ipairs(inscrits) do
        local visite = presences[p.compte]
        if visite and visite.mode == mode and visite.identite.jeton == p.jeton then
            visite.instance, visite.equipe = data.instance, p.equipe
        elseif not visite then
            -- Lors d'une rotation après relance du journal, les joueurs restés
            -- en jeu n'émettent aucune nouvelle entrée.
            local src = GfParticipants.route(p)
            if src and not contacts[src] and modeDe(src) == mode
                and (not data.instance or instanceDe(src) == data.instance) then
                memoriser(src, { identite = p, mode = mode, equipe = p.equipe, instance = data.instance, annoncee = true })
            end
        end
        listeJoueurs[#listeJoueurs + 1] = {
            joueur = fiche(p), equipe = p.equipe, kills = p.kills, deaths = p.deaths,
        }
    end
    ajouter('debut_match', mode, { map = data.map, joueurs = listeJoueurs }, 0, data.instance)
end)

-- Les transferts décidés par le serveur peuvent provoquer la fin de la
-- partie immédiatement. Enregistrer l'équipe avant le classement final.
AddEventHandler('gf_attack:radioTeam', function(src, equipe, instance)
    if (equipe ~= 'A' and equipe ~= 'B') or not matchs[cleMatch('attack', instance)] then return end
    local visite = contacts[src]
    if visite and (visite.mode ~= 'attack' or (visite.instance and visite.instance ~= instance)) then return end
    if instance and instanceDe(src) ~= instance then return end
    local p
    if visite then p = GfParticipants.confirmer(src, visite.identite)
    else p = GfParticipants.capturer(src) end
    if not p then return end
    if visite then visite.equipe = equipe end
    ajouter('equipe', 'attack', { joueur = fiche(p), equipe = equipe }, nil, instance)
end)

AddEventHandler('gf:phase', function(data)
    if type(data) ~= 'table' then return end
    local mode = data.mode
    if type(mode) ~= 'string' or mode == '' then return end

    local match = matchs[cleMatch(mode, data.instance)]
    if match and data.manche ~= nil then match.manche = data.manche end
    ajouter('phase', mode, { phase = data.phase, manche = data.manche }, data.manche, data.instance)
end)

AddEventHandler('gf:roundEnded', function(data)
    if type(data) ~= 'table' then return end
    local mode = data.mode
    if type(mode) ~= 'string' or mode == '' then return end

    ajouter('fin_manche', mode, {
        manche = data.manche,
        gagnant = data.gagnant,
        raison = data.raison,
        score = data.score,
        map = data.map,
    }, nil, data.instance)
end)

AddEventHandler('gf:matchResults', function(data)
    if type(data) ~= 'table' then return end
    local mode = data.mode
    if type(mode) ~= 'string' or mode == '' then return end

    local rows = {}
    for _, row in ipairs(data.rows or {}) do
        rows[#rows+1] = { name = row.name, team = row.team, kills = row.kills, deaths = row.deaths }
    end
    ajouter('resultats', mode, { rows = rows }, nil, data.instance)
    matchs[cleMatch(mode, data.instance)] = nil
end)

AddEventHandler('gf:matchAborted', function(data)
    if type(data) ~= 'table' then return end
    local mode = data.mode
    if type(mode) ~= 'string' or mode == '' then return end

    ajouter('abandon', mode, { raison = data.raison }, nil, data.instance)
    matchs[cleMatch(mode, data.instance)] = nil
end)

AddEventHandler('gf:matchEnded', function(data)
    if type(data) ~= 'table' then return end
    local mode = data.mode
    if type(mode) ~= 'string' or mode == '' then return end

    local participants = {}
    local inscrits = GfParticipants.liste(data.participants)
    for _, p in ipairs(inscrits) do
        local visite = presences[p.compte]
        if visite and visite.mode == mode and (not visite.instance or visite.instance == data.instance) then
            confirmerArrivee(visite, p)
        end
        participants[#participants+1] = { joueur = fiche(p), won = p.won == true }
    end
    ajouter('fin_match', mode, {
        map = data.map,
        score = data.score,
        participants = participants,
        winner = data.winner,
    }, nil, data.instance)
end)

local function quitter(src, mode)
    if type(mode) ~= 'string' or mode == '' then return end
    local visite = contacts[src]
    if not visite or visite.mode ~= mode then return end
    memoriser(src, nil)
    if not visite.identite then return end
    -- gf_db peut avoir déjà fermé la visite. La fiche du mode est alors
    -- la seule source fiable, même si le moteur ne connaît plus la route.
    local present = not GfParticipants.disconnected(src) and memeVisite(src, visite)
    ajouter('depart', mode, {
        joueur = fiche(visite.identite),
        equipe = (present and equipeDe(src)) or visite.equipe,
    }, nil, visite.instance or (present and instanceDe(src) or nil))
end

-- La place a changé de titulaire sans réception du départ moteur. Fermer
-- exclusivement la participation inscrite dans le mode et le monde d'origine.
AddEventHandler('gf:participationRetiree', function(data)
    if type(data) ~= 'table' or not GfParticipants.valide(data.joueur) then return end
    local p, mode = data.joueur, data.mode
    local visite = presences[p.compte]
    if not visite or visite.mode ~= mode or visite.identite.jeton ~= p.jeton or visite.identite.uid ~= p.uid then return end
    if mode == 'attack' or mode == 'domination' then
        if not data.instance or (visite.instance and visite.instance ~= data.instance) then return end
        visite.instance, visite.equipe = data.instance, data.equipe or visite.equipe
    elseif mode ~= 'redzone' then return end
    quitter(visite.route, mode)
end)

AddEventHandler('gf:modeJoined', function(src, mode)
    if type(mode) ~= 'string' or mode == '' then return end
    local v = GfParticipants.capturer(src)
    -- Après redémarrage, le mode peut avoir envoyé son début de partie
    -- dans son propre gestionnaire de l'entrée avant cet écouteur.
    local actuelle = contacts[src]
    if v and actuelle and actuelle.mode == mode and actuelle.identite
        and actuelle.identite.jeton == v.jeton and actuelle.identite.compte == v.compte then return end
    if actuelle and actuelle.identite and v and (actuelle.identite.compte ~= v.compte
        or actuelle.identite.jeton ~= v.jeton) then quitter(src, actuelle.mode) end
    if v then
        local autre = presences[v.compte]
        if autre and autre.route ~= src and autre.identite.jeton ~= v.jeton then quitter(autre.route, autre.mode) end
    end
    -- L'ouverture de gf_db peut encore être en cours. Ne retenir alors
    -- qu'une attente pour le titulaire moteur, sans inscrire de résultat.
    local visite = { identite = v, mode = mode }
    if not v then
        visite.attente = GfParticipants.titulaire(src)
        if not visite.attente then return end
        if actuelle and actuelle.identite then
            if actuelle.mode == mode and actuelle.identite.compte == visite.attente then return end
            quitter(src, actuelle.mode)
        end
    end
    memoriser(src, visite)
    SetTimeout(0, function() confirmerArrivee(visite) end)
end)

AddEventHandler('gf_db:sessionRouverte', function(src, compte, jeton)
    local visite = contacts[src]
    if not visite or (visite.identite and visite.identite.compte or visite.attente) ~= compte then return end
    local v = GfParticipants.capturer(src)
    if not v or v.compte ~= compte or v.jeton ~= jeton then return end
    visite.identite, visite.attente = v, nil
    memoriser(src, visite)
    confirmerArrivee(visite)
end)

AddEventHandler('gf:modeLeft', quitter)
AddEventHandler('playerDropped', function()
    local src = tonumber(source)
    local visite = contacts[src]
    if not visite then return end
    local v = visite.identite
    local function fermer()
        if contacts[src] == visite and visite.identite == v then quitter(src, visite.mode) end
    end
    if v then return GfParticipants.depart(src, v, fermer) end
    SetTimeout(0, function()
        if GfParticipants.titulaire(src) ~= visite.attente then fermer() end
    end)
end)

AddEventHandler('gf:playerKilled', function(victim, killer, weapon, mode, depart)
    if type(mode) ~= 'string' or mode == '' then return end
    ajouter('mort', mode, {
        victime = joueur(victim) or false,
        tueur = killer and joueur(killer) or false,
        arme = weapon,
        depart = depart or nil, -- départ voulu compté comme une mort (SEC-21)
    }, nil, instanceDe(victim))
end)

AddEventHandler('gf:modeKill', function(data)
    if type(data) ~= 'table' then return end
    local mode = data.mode
    if type(mode) ~= 'string' or mode == '' then return end

    local victime, tueur = fiche(data.victim), GfParticipants.tueur(data)
    ajouter('kill', mode, {
        forced = data.forced == true,
        victime = victime, tueur = fiche(tueur),
        equipe_victime = victime and data.victim.equipe or nil,
        equipe_tueur = tueur and tueur.equipe or nil,
    }, nil, data.instance)
end)

-- Anomalies génériques : handler ouvert à tous les chantiers (C4 state bags,
-- C3 vie/soins...). On ne garde dans `detail` que des champs simples, pour ne
-- jamais écrire de table imbriquée ni de donnée non sérialisable dans la base.
AddEventHandler('gf:anomalie', function(data)
    if type(data) ~= 'table' or type(data.src) ~= 'number' then return end

    local mode = modeDe(data.src) or 'aucun'
    local detail = {}
    for cle, valeur in pairs(data) do
        local t = type(valeur)
        if cle ~= 'src' and (t == 'string' or t == 'number' or t == 'boolean') then
            detail[cle] = valeur
        end
    end

    ajouter('anomalie', mode, {
        joueur = joueur(data.src) or false,
        type = tostring(data.type),
        detail = detail,
    }, nil, instanceDe(data.src))
end)
