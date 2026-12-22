-- =============================================================================
--  gf_pass - Pass de combat v1 (ADR 0014) : XP, consultation, réclamation des
--  récompenses et achat de la piste premium. Écoute gf:modeKill (10 XP), gf:matchEnded
--  (25/100 XP) et playerDropped (purge). N'expose aucun export : le client (gf_lobby,
--  pass.js) envoie gf_pass:pass, gf_pass:claim et gf_pass:buyPremium ; toutes les
--  réponses partent par gf_pass:hub. Le client garde chaque demande 12 s ; le délai de
--  garde du serveur (10 s) répond avant lui.
--
--  Tables (migration gf_db 0011) : gf_pass_progress et gf_pass_grants, dont
--  UNIQUE(identifier, season_id, level, track) rend une réclamation idempotente. La
--  réservation se fait AVANT la remise ; une remise refusée ou en erreur la supprime.
--  Remises : gf_stats (trèfles, atomiques), gf_inventory (armes, véhicules).
--
--  Verrou : une demande en vol bloque les suivantes du même joueur (un jeton par
--  demande), rendu à la réponse, à la déconnexion ou par le délai de garde (une erreur
--  SQL levée par oxmysql ne rappelle jamais). Avant chaque remise ou débit, joueur et
--  verrou sont revérifiés : une source réattribuée ne reçoit rien.
--
--  Pannes : une lecture en panne répond une erreur sans rien écrire. Une compensation
--  (annulation de réservation, retour arrière) est tentée deux fois, puis signalée par
--  « [gf_pass] ALERTE » : joueur et source, jamais l'identifiant.
-- =============================================================================

local derniere = {}   -- [src] = { [type] = horodatage } : anti-spam par demande
local enCours = {}    -- [src] = jeton de la réclamation ou de l'achat en vol

-- Délai de garde (ms) d'une réclamation ou d'un achat : inférieur au délai du client (12 s).
local DELAI_GARDE_MS = 10000
local PISTES = { 'free', 'premium' }

-- =============================================================================
--  Patrons gf_stats (schéma, requêtes pcallées, anti-spam, journaux)
-- =============================================================================

-- Schéma gf_db prêt ? Même patron que gf_stats : pcall + Wait, 60 s maximum.
local function attendreSchema()
    local limite = GetGameTimer() + 60000
    while true do
        local ok, pret = pcall(function() return exports.gf_db:Pret() end)
        if ok and pret then return true end
        if GetGameTimer() >= limite then
            print('[gf_pass] schéma gf_db non prêt après 60 s : poursuite sans garantie')
            return false
        end
        Wait(500)
    end
end

-- Requête SQL pcallée (methode d'oxmysql) : la suite reçoit (resultat, panne), au plus une
-- fois ; une erreur levée sans réponse est rattrapée par le délai de garde de la demande.
local function requete(methode, sql, params, suite)
    local repondu = false
    local function une_fois(resultat, panne)
        if repondu then return end
        repondu = true
        suite(resultat, panne)
    end
    local ok, err = pcall(function()
        exports.oxmysql[methode](exports.oxmysql, sql, params, une_fois)
    end)
    if ok then return end
    if repondu then
        print(('[gf_pass] erreur après réponse : %s'):format(tostring(err)))
        return
    end
    print(('[gf_pass] requête impossible : %s'):format(tostring(err)))
    une_fois(nil, true)
end

-- Anti-spam : 400 ms par joueur et par type de demande (patron trefles.lua).
local function trop(src, type)
    local t = GetGameTimer()
    derniere[src] = derniere[src] or {}
    if derniere[src][type] and t - derniere[src][type] < 400 then return true end
    derniere[src][type] = t
    return false
end

-- Journal de refus : nom du joueur seulement, jamais son identifiant.
local function journalRefus(refus, cause, src)
    local nom = (src ~= nil and GetPlayerName(src)) or src
    print(('[gf_pass] %s : %s (%s #%s)'):format(refus, cause, tostring(nom), tostring(src)))
end

-- Réponse d'erreur au joueur : affichée dans la fenêtre du pass, sans notification.
local function reponseErreur(src, message)
    TriggerClientEvent('gf_pass:hub', src, 'error', { message = message })
end

-- Nom du joueur pour les journaux de compensation (il peut être parti entre-temps).
local function nomDe(src)
    return GetPlayerName(src) or tostring(src)
end

-- Identifiant stable du joueur, exporté par gf_stats ; une erreur de l'export compte comme absent.
local function identifierOf(src)
    local ok, id = pcall(function() return exports.gf_stats:IdentifierOf(src) end)
    if ok then return id end
    print(('[gf_pass] identifiant indisponible : %s'):format(tostring(id)))
    return nil
end

-- Verrou par joueur : estLeMien() dit si le verrou est encore celui de CETTE demande,
-- liberer() le rend s'il est encore le sien. Le délai de garde en rend un en vol et
-- appelle surExpiration().
local function verrouiller(src, surExpiration)
    local jeton = {}
    enCours[src] = jeton
    local verrou = {}
    function verrou.estLeMien()
        return enCours[src] == jeton
    end
    function verrou.liberer()
        if enCours[src] == jeton then enCours[src] = nil end
    end
    SetTimeout(DELAI_GARDE_MS, function()
        if verrou.estLeMien() then
            verrou.liberer()
            surExpiration()
        end
    end)
    return verrou
end

-- Clôt une demande : rend son verrou, puis répond si genre n'est pas nil. Une demande
-- déjà close (garde, déconnexion) ne répond plus : jamais deux réponses pour la même.
local function terminer(src, verrou, genre, charge)
    if not verrou.estLeMien() then return end
    verrou.liberer()
    if genre ~= nil then TriggerClientEvent('gf_pass:hub', src, genre, charge) end
end

-- Écriture de compensation (annulation de réservation, retour arrière de la piste
-- premium) : une reprise, puis une ligne ALERTE sans identifiant ; suite() est toujours appelée.
local function compenser(methode, sql, params, src, nom, quoi, suite)
    local function tenter(numero)
        requete(methode, sql, params, function(resultat)
            if resultat ~= nil then return suite(true) end
            if numero < 2 then return tenter(numero + 1) end
            print(('[gf_pass] ALERTE : %s impossible (%s #%s)'):format(quoi, nom, tostring(src)))
            suite(false)
        end)
    end
    tenter(1)
end

-- =============================================================================
--  SQL (schéma migration gf_db 0011)
-- =============================================================================

local SQL_UPSERT_XP = [[
INSERT INTO gf_pass_progress (identifier, season_id, xp) VALUES (?, ?, ?)
ON DUPLICATE KEY UPDATE xp = xp + VALUES(xp)
]]

local SQL_PROGRESSION =
    'SELECT xp, premium FROM gf_pass_progress WHERE identifier = ? AND season_id = ?'

local SQL_GRANTS =
    'SELECT level, track FROM gf_pass_grants WHERE identifier = ? AND season_id = ?'

-- Réservation d'une récompense. affectedRows = 1 : réservée ; 0 : déjà prise ;
-- nil : panne. C'est la contrainte UNIQUE qui tranche entre deux demandes.
local SQL_RESERVER = [[
INSERT IGNORE INTO gf_pass_grants (identifier, season_id, level, track, reward_id)
VALUES (?, ?, ?, ?, ?)
]]

-- Annulation d'une réservation dont la remise a échoué : le joueur peut réessayer.
local SQL_ANNULER_RESERVATION = [[
DELETE FROM gf_pass_grants
WHERE identifier = ? AND season_id = ? AND level = ? AND track = ? AND reward_id = ?
]]

-- Piste premium : la ligne de progression est créée si elle manque, sans rien écraser.
local SQL_PREMIUM_CREER = [[
INSERT IGNORE INTO gf_pass_progress (identifier, season_id, xp, premium) VALUES (?, ?, 0, 0)
]]

-- Réservation de la piste premium AVANT le débit : affectedRows = 1 seulement si elle était à 0.
local SQL_PREMIUM_RESERVER = [[
UPDATE gf_pass_progress SET premium = 1
WHERE identifier = ? AND season_id = ? AND premium = 0
]]

-- Retour arrière si le débit des trèfles est refusé.
local SQL_PREMIUM_ANNULER = [[
UPDATE gf_pass_progress SET premium = 0
WHERE identifier = ? AND season_id = ? AND premium = 1
]]

-- =============================================================================
--  Gains d'XP : éliminations et fins de match
-- =============================================================================

-- Élimination : 10 XP pour le tueur, modes redzone et attack seulement.
AddEventHandler('gf:modeKill', function(data)
    if type(data) ~= 'table' then return end
    if data.mode ~= 'redzone' and data.mode ~= 'attack' then return end
    if type(data.killer) ~= 'number' then return end

    local id = identifierOf(data.killer)
    if id == nil then return end
    local saison = GFPass.saison(os.time())
    if saison == nil then return end

    requete('insert', SQL_UPSERT_XP, { id, saison.id, GFPass.xp('kill') }, function() end)
end)

-- Fin de match : 100 XP aux vainqueurs, 25 XP aux autres. Un match solo
-- n'écrit rien ; les participants sans identifiant sont sautés sans journal.
AddEventHandler('gf:matchEnded', function(data)
    if type(data) ~= 'table' then return end
    if data.mode ~= 'redzone' and data.mode ~= 'attack' then return end
    if type(data.participants) ~= 'table' then return end
    if #data.participants < 2 then return end

    local saison = GFPass.saison(os.time())
    if saison == nil then return end

    for _, p in ipairs(data.participants) do
        if type(p) == 'table' and type(p.src) == 'number' then
            local id = identifierOf(p.src)
            if id ~= nil then
                local gain = (p.won ~= false and p.won ~= nil)
                    and GFPass.xp('win') or GFPass.xp('played')
                requete('insert', SQL_UPSERT_XP, { id, saison.id, gain }, function() end)
            end
        end
    end
end)

-- =============================================================================
--  Consultation : état complet du pass
-- =============================================================================

RegisterNetEvent('gf_pass:pass', function()
    local src = source
    if trop(src, 'pass') then return end

    local id = identifierOf(src)
    if id == nil then
        journalRefus('consultation refusée', 'joueur sans identifiant', src)
        reponseErreur(src, 'Pass indisponible.')
        return
    end

    local saison = GFPass.saison(os.time())
    if saison == nil then
        journalRefus('consultation refusée', 'saison indisponible', src)
        reponseErreur(src, 'Pass indisponible.')
        return
    end

    requete('single', SQL_PROGRESSION, { id, saison.id }, function(ligne, panne)
        if panne then
            journalRefus('consultation refusée', 'lecture impossible : base indisponible', src)
            reponseErreur(src, 'Pass indisponible.')
            return
        end
        local xp = ligne and tonumber(ligne.xp) or 0
        local premium = ligne ~= nil and ligne.premium == 1
        requete('execute', SQL_GRANTS, { id, saison.id }, function(lignes)
            if lignes == nil then
                journalRefus('consultation refusée', 'lecture impossible : base indisponible', src)
                reponseErreur(src, 'Pass indisponible.')
                return
            end
            local pris = {}
            for _, g in ipairs(lignes) do
                pris[tostring(g.level) .. ':' .. tostring(g.track)] = true
            end

            -- Récompenses ordonnées : palier 1..30, piste free avant
            -- premium à chaque palier.
            local etat = GFPass.etat(xp)
            local rewards = {}
            for niveau = 1, GFPass.totalNiveaux() do
                for _, piste in ipairs(PISTES) do
                    local r = GFPass.recompense(niveau, piste)
                    if r ~= nil then
                        local prise = pris[niveau .. ':' .. piste] == true
                        rewards[#rewards + 1] = {
                            niveau = niveau,
                            piste = piste,
                            kind = r.kind,
                            id = r.id,
                            gta = r.gta,
                            qty = r.qty,
                            label = r.label,
                            pris = prise,
                            recuperable = GFPass.disponible(r, etat.niveau, premium, prise),
                        }
                    end
                end
            end

            TriggerClientEvent('gf_pass:hub', src, 'pass', {
                season = { id = saison.id, fin = saison.fin },
                xp = xp,
                premium = premium,
                etat = etat,
                prix = Config.Pass.Premium.prix,
                rewards = rewards,
            })
        end)
    end)
end)

-- =============================================================================
--  Réclamation d'une récompense : validations, réservation, remise, réponse
-- =============================================================================

-- Remet la récompense `r` à `src`, puis appelle rappel(acquise, statut) une seule fois.
-- gf_inventory rend (true|false, statut). Une exception compte comme un refus, sauf si le
-- rappel a déjà eu lieu (un export qui rappelle puis lève : ni deux remises, ni deux réponses).
local function remettre(src, r, rappel)
    local rendu = false
    local function une_fois(acquise, statut)
        if rendu then return end
        rendu = true
        rappel(acquise, statut)
    end

    local ok, err = pcall(function()
        if r.kind == 'trefles' then
            exports.gf_stats:GagnerTrefles(src, r.qty, 'pass de combat', function(credite)
                une_fois(credite == true, nil)
            end)
            return
        end
        if r.kind ~= 'arme' and r.kind ~= 'vehicule' then
            une_fois(false, nil)
            return
        end
        local reussi, statut
        if r.kind == 'arme' then
            reussi, statut = exports.gf_inventory:GiveWeaponToLocker(src, r.id, 'pass')
        else
            reussi, statut = exports.gf_inventory:GiveVehicleToLocker(src, r.id, 'pass')
        end
        une_fois(reussi == true and (statut == 'granted' or statut == 'already'), statut)
    end)
    if not ok and not rendu then
        print(('[gf_pass] remise en erreur : %s'):format(tostring(err)))
        une_fois(false, nil)
    end
end

RegisterNetEvent('gf_pass:claim', function(level, track)
    local src = source
    if trop(src, 'claim') or enCours[src] then return end

    level = math.tointeger(tonumber(level))
    if level == nil or (track ~= 'free' and track ~= 'premium') then
        journalRefus('réclamation refusée', 'paramètres invalides', src)
        reponseErreur(src, 'Récompense indisponible.')
        return
    end

    local id = identifierOf(src)
    if id == nil then
        journalRefus('réclamation refusée', 'joueur sans identifiant', src)
        reponseErreur(src, 'Récompense indisponible.')
        return
    end

    local saison = GFPass.saison(os.time())
    if saison == nil then
        journalRefus('réclamation refusée', 'saison indisponible', src)
        reponseErreur(src, 'Récompense indisponible.')
        return
    end

    local nom = nomDe(src)
    local verrou = verrouiller(src, function()
        reponseErreur(src, 'Demande expirée, réessaie.')
    end)

    -- 1. Lecture de la progression, puis des remises déjà prises.
    requete('single', SQL_PROGRESSION, { id, saison.id }, function(ligne, panne)
        if panne then
            journalRefus('réclamation refusée', 'lecture impossible : base indisponible', src)
            terminer(src, verrou, 'error', { message = 'Récompense indisponible.' })
            return
        end
        local xp = ligne and tonumber(ligne.xp) or 0
        local premium = ligne ~= nil and ligne.premium == 1
        requete('execute', SQL_GRANTS, { id, saison.id }, function(lignes)
            if lignes == nil then
                journalRefus('réclamation refusée', 'lecture impossible : base indisponible', src)
                terminer(src, verrou, 'error', { message = 'Récompense indisponible.' })
                return
            end
            -- Décision : seule une demande encore en vol peut réserver.
            if not verrou.estLeMien() then return end

            local pris = {}
            for _, g in ipairs(lignes) do
                pris[tostring(g.level) .. ':' .. tostring(g.track)] = true
            end
            local joueur = { xp = xp, premium = premium, pris = pris }
            if not GFPass.recuperable(joueur, level, track) then
                journalRefus('réclamation refusée',
                    'palier non atteint, piste verrouillée ou déjà prise', src)
                terminer(src, verrou, 'error', { message = 'Récompense indisponible.' })
                return
            end

            local r = GFPass.recompense(level, track)
            if r == nil then
                journalRefus('réclamation refusée', 'récompense inconnue', src)
                terminer(src, verrou, 'error', { message = 'Récompense indisponible.' })
                return
            end

            -- 2. Réservation avant toute remise. Panne ou déjà prise : rien n'est remis.
            requete('update', SQL_RESERVER, { id, saison.id, level, track, r.id }, function(reservees)
                if reservees == nil then
                    journalRefus('réclamation refusée', 'réservation impossible : base indisponible', src)
                    terminer(src, verrou, 'error', { message = 'Récompense indisponible.' })
                    return
                end
                if (tonumber(reservees) or 0) < 1 then
                    journalRefus('réclamation refusée', 'récompense déjà réservée', src)
                    terminer(src, verrou, 'error', { message = 'Récompense indisponible.' })
                    return
                end

                local function annulerReservation(suite)
                    compenser('execute', SQL_ANNULER_RESERVATION, { id, saison.id, level, track, r.id },
                        src, nom, 'annulation de la réservation', suite)
                end

                -- 3. Juste avant la remise : même joueur et verrou encore à nous.
                if not verrou.estLeMien() or identifierOf(src) ~= id then
                    print(('[gf_pass] réclamation abandonnée : joueur parti ou identité changée (%s #%s)')
                        :format(nom, tostring(src)))
                    annulerReservation(function() verrou.liberer() end)
                    return
                end

                -- 4. Remise. Refusée ou en erreur : la réservation est annulée.
                remettre(src, r, function(acquise, statut)
                    if not acquise then
                        journalRefus('réclamation refusée', 'remise impossible', src)
                        annulerReservation(function()
                            terminer(src, verrou, 'error', { message = 'Remise impossible.' })
                        end)
                        return
                    end
                    if statut == 'already' then
                        print(('[gf_pass] récompense déjà possédée : %s (#%s)')
                            :format(r.label, tostring(src)))
                    end
                    if not verrou.estLeMien() then
                        -- Remise arrivée après le délai de garde : la récompense reste
                        -- acquise avec sa réservation, et personne n'est plus à prévenir.
                        print(('[gf_pass] remise tardive : %s (%s #%s)'):format(r.label, nom, tostring(src)))
                        return
                    end
                    terminer(src, verrou, 'claim', {
                        ok = true,
                        level = level,
                        track = track,
                        kind = r.kind,
                        label = r.label,
                    })
                end)
            end)
        end)
    end)
end)

-- =============================================================================
--  Achat de la piste premium : réservation, débit atomique, retour arrière
-- =============================================================================

RegisterNetEvent('gf_pass:buyPremium', function()
    local src = source
    if trop(src, 'premium') or enCours[src] then return end

    local id = identifierOf(src)
    if id == nil then
        journalRefus('achat refusé', 'joueur sans identifiant', src)
        reponseErreur(src, 'Achat indisponible.')
        return
    end

    local saison = GFPass.saison(os.time())
    if saison == nil then
        journalRefus('achat refusé', 'saison indisponible', src)
        reponseErreur(src, 'Achat indisponible.')
        return
    end

    local nom = nomDe(src)
    local verrou = verrouiller(src, function()
        reponseErreur(src, 'Demande expirée, réessaie.')
    end)

    -- 1. Lecture de la progression : elle décide si la piste reste à acheter.
    requete('single', SQL_PROGRESSION, { id, saison.id }, function(ligne, panne)
        if panne then
            journalRefus('achat refusé', 'lecture impossible : base indisponible', src)
            terminer(src, verrou, 'error', { message = 'Achat indisponible.' })
            return
        end
        -- Décision : seule une demande encore en vol peut réserver la piste.
        if not verrou.estLeMien() then return end

        local xp = ligne and tonumber(ligne.xp) or 0
        local premium = ligne ~= nil and ligne.premium == 1
        if not GFPass.achatPremiumPossible({ xp = xp, premium = premium, pris = {} }) then
            journalRefus('achat refusé', 'piste premium déjà acquise', src)
            terminer(src, verrou, 'error', { message = 'Piste premium déjà acquise.' })
            return
        end

        -- 2. Ligne créée si absente, puis piste réservée AVANT le débit.
        requete('update', SQL_PREMIUM_CREER, { id, saison.id }, function(creee)
            if creee == nil then
                journalRefus('achat refusé', 'création impossible : base indisponible', src)
                terminer(src, verrou, 'error', { message = 'Achat indisponible.' })
                return
            end
            requete('update', SQL_PREMIUM_RESERVER, { id, saison.id }, function(reservees)
                if reservees == nil then
                    journalRefus('achat refusé', 'réservation impossible : base indisponible', src)
                    terminer(src, verrou, 'error', { message = 'Achat indisponible.' })
                    return
                end
                if (tonumber(reservees) or 0) < 1 then
                    journalRefus('achat refusé', 'piste premium déjà réservée', src)
                    terminer(src, verrou, 'error', { message = 'Piste premium déjà acquise.' })
                    return
                end

                local function rendrePiste(suite)
                    compenser('update', SQL_PREMIUM_ANNULER, { id, saison.id }, src, nom,
                        'retour arrière de la piste premium', suite)
                end

                -- 3. Juste avant le débit : même joueur et verrou encore à nous.
                if not verrou.estLeMien() or identifierOf(src) ~= id then
                    print(('[gf_pass] achat abandonné : joueur parti ou identité changée (%s #%s)')
                        :format(nom, tostring(src)))
                    rendrePiste(function() verrou.liberer() end)
                    return
                end

                -- 4. Débit atomique chez gf_stats. Refusé ou en erreur : la piste repasse à 0.
                local conclu = false
                local function debitRendu(debite)
                    if conclu then return end
                    conclu = true
                    if debite == true then
                        if not verrou.estLeMien() then
                            print(('[gf_pass] achat confirmé après le délai de garde : piste gardée (%s #%s)')
                                :format(nom, tostring(src)))
                            return
                        end
                        terminer(src, verrou, 'premium', { ok = true })
                        return
                    end
                    -- false : solde insuffisant ; nil : export en erreur (compté comme refus).
                    local message = debite == false and 'Pas assez de trèfles.' or 'Achat indisponible.'
                    journalRefus('achat refusé', debite == false and 'solde insuffisant' or 'débit en erreur', src)
                    rendrePiste(function()
                        terminer(src, verrou, 'error', { message = message })
                    end)
                end
                local ok, err = pcall(function()
                    exports.gf_stats:DepenserTrefles(src, Config.Pass.Premium.prix, 'pass premium', debitRendu)
                end)
                if not ok and not conclu then
                    print(('[gf_pass] débit impossible : %s'):format(tostring(err)))
                    debitRendu(nil)
                end
            end)
        end)
    end)
end)

-- =============================================================================
--  Déconnexion : purge de l'anti-spam et du verrou (sinon une reconnexion reste bloquée)
-- =============================================================================

AddEventHandler('playerDropped', function()
    local src = source
    derniere[src], enCours[src] = nil, nil
end)

-- =============================================================================
--  Démarrage : préviens si le schéma gf_db n'est pas prêt
-- =============================================================================

CreateThread(function()
    attendreSchema()
end)
