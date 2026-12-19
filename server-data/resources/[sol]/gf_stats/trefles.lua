-- =============================================================================
--  gf_stats - TRÈFLES (serveur) : monnaie du jeu, multiplicateur et caisses
--  Règles pures dans economie.lua (GFEconomie).
--
--  Gains : gf:modeKill (élimination créditée) et gf:matchEnded (victoire face
--  à au moins un autre joueur), en redzone et en attaque de zone, multipliés
--  selon le temps de jeu continu (repart de zéro après 5 min d'absence ; le
--  temps est gardé en mémoire, un redémarrage du serveur le remet à zéro).
--
--  Le client (gf_lobby/hub.lua) envoie :
--    gf_stats:economy               solde et multiplicateur
--    gf_stats:crates                caisses de test (prix, armes, chances)
--    gf_stats:openCrate (id caisse) ouvre une caisse payée en trèfles
--  et reçoit gf_stats:hub (type, données) : economy, crates, crateResult, error.
--
--  Commande console / admin : trefles <id joueur> <montant> (ajout de test).
--  Exports pass de combat : DepenserTrefles (débit atomique) et GagnerTrefles
--  (crédit), consommés par gf_pass pour les paliers du pass de combat.
--  Tables : gf_trefles, gf_crate_openings (migration 0007).
-- =============================================================================

local sessions = {}   -- [identifiant] = { cumul, depuis, deconnecteA } (secondes)
local soldes = {}     -- [identifiant] = solde connu (cache, relu au besoin)
local ouverture = {}  -- [src] = true pendant l'ouverture d'une caisse
local derniere = {}   -- [src] = { [type] = horodatage } : anti-spam par demande

local function maintenant() return os.time() end

local function trop(src, type)
    local t = GetGameTimer()
    derniere[src] = derniere[src] or {}
    if derniere[src][type] and t - derniere[src][type] < 400 then return true end
    derniere[src][type] = t
    return false
end

local function envoyer(src, type, donnees)
    TriggerClientEvent('gf_stats:hub', src, type, donnees)
end

local function requete(methode, sql, params, suite)
    local ok, err = pcall(function() exports.oxmysql[methode](exports.oxmysql, sql, params, suite) end)
    if not ok then
        print(('[gf_stats] requête trèfles impossible : %s'):format(tostring(err)))
        suite(nil)
    end
end

-- ---------------------------------------------------------------- temps de jeu
local function secondesDeJeu(id)
    local s = sessions[id]
    if not s then return 0 end
    return (s.cumul or 0) + (s.depuis and (maintenant() - s.depuis) or 0)
end

local function demarrerSession(src)
    local id = GFStats.identifierOf(src)
    if not id then return end
    local s = sessions[id]
    local cumul = (s and s.depuis) and secondesDeJeu(id) or GFEconomie.reprise(s, maintenant())
    sessions[id] = { cumul = cumul, depuis = maintenant() }
end

AddEventHandler('playerJoining', function()
    demarrerSession(source)
end)

AddEventHandler('playerDropped', function()
    local src = source
    ouverture[src], derniere[src] = nil, nil
    local id = GFStats.identifierOf(src)
    local s = id and sessions[id]
    if s then
        s.cumul, s.depuis, s.deconnecteA = secondesDeJeu(id), nil, maintenant()
    end
    -- Ménage : sessions abandonnées depuis plus que le délai de reprise.
    local limite = maintenant() - GFEconomie.REPRISE_MAX
    for autre, session in pairs(sessions) do
        if not session.depuis and (session.deconnecteA or 0) < limite then
            sessions[autre], soldes[autre] = nil, nil
        end
    end
end)

-- Redémarrage de la ressource : les joueurs déjà connectés repartent de zéro.
CreateThread(function()
    for _, id in ipairs(GetPlayers()) do demarrerSession(tonumber(id)) end
end)

-- ---------------------------------------------------------------- solde
local function lireSolde(id, suite)
    if soldes[id] then return suite(soldes[id]) end
    requete('scalar', 'SELECT balance FROM gf_trefles WHERE identifier = ?', { id }, function(valeur)
        soldes[id] = tonumber(valeur) or 0
        suite(soldes[id])
    end)
end

local function envoyerEtat(src)
    local id = GFStats.identifierOf(src)
    if not id then return end
    lireSolde(id, function(solde)
        local etat = GFEconomie.etat(secondesDeJeu(id))
        etat.balance = solde
        envoyer(src, 'economy', etat)
    end)
end

local RAISONS = {
    redzone_kill = 'élimination', redzone_win = 'redzone gagnée',
    attack_kill = 'élimination', attack_win = 'partie gagnée',
}

local function crediter(src, cle)
    local id = GFStats.identifierOf(src)
    local base = GFEconomie.GAINS[cle]
    if not id or not base then return end
    local mult = GFEconomie.etat(secondesDeJeu(id)).mult
    local montant = GFEconomie.gain(base, mult)
    if montant <= 0 then return end
    requete('execute', [[
        INSERT INTO gf_trefles (identifier, balance, earned) VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE balance = balance + VALUES(balance), earned = earned + VALUES(earned)
    ]], { id, montant, montant }, function(resultat)
        if resultat == nil then return end
        soldes[id] = nil
        if GetPlayerName(src) then
            local texte = ('+%d trèfles · %s'):format(montant, RAISONS[cle] or cle)
            if mult > 1 then texte = texte .. (' (x%s)'):format(mult) end
            pcall(function()
                exports.gf_core:Notify(src, texte, {
                    title = 'Trèfles', level = 'success', clovers = montant, mult = mult,
                    reason = RAISONS[cle] or cle,
                })
            end)
            envoyerEtat(src)
        end
    end)
end

AddEventHandler('gf:modeKill', function(data)
    if type(data) ~= 'table' or not data.killer then return end
    if data.mode == 'redzone' or data.mode == 'attack' then crediter(data.killer, data.mode .. '_kill') end
end)

AddEventHandler('gf:matchEnded', function(data)
    if type(data) ~= 'table' or type(data.participants) ~= 'table' then return end
    if data.mode ~= 'redzone' and data.mode ~= 'attack' then return end
    if #data.participants < GFEconomie.MIN_JOUEURS_VICTOIRE then return end
    for _, p in ipairs(data.participants) do
        if p.won and p.src then crediter(p.src, data.mode .. '_win') end
    end
end)

-- ---------------------------------------------------------------- demandes du lobby
RegisterNetEvent('gf_stats:economy', function()
    local src = source
    if trop(src, 'economy') then return end
    envoyerEtat(src)
end)

-- Contenu de chaque caisse, recalculé à chaque demande : une arme ou un
-- véhicule ajouté au serveur entre de lui-même dans sa caisse.
local function contenu(caisse)
    if caisse.type == 'arme' then
        local okC, liste = pcall(function() return exports.gf_core:GetWeaponCatalog() end)
        return GFEconomie.contenuArmes(okC and liste or {})
    end
    if GetResourceState('gf_vehicles') ~= 'started' then return {} end
    local ok, vehicules = pcall(function() return exports.gf_vehicles:GetVehicles() end)
    return GFEconomie.contenuVehicules(ok and vehicules or {})
end

RegisterNetEvent('gf_stats:crates', function()
    local src = source
    if trop(src, 'crates') then return end
    local caisses = {}
    for _, caisse in ipairs(GFEconomie.CAISSES) do
        local items = {}
        for _, item in ipairs(contenu(caisse)) do
            items[#items + 1] = { id = item.id, name = item.name, label = item.label, kind = item.kind,
                rarity = item.rarete, weight = item.poids }
        end
        caisses[#caisses + 1] = { id = caisse.id, kind = caisse.type, label = caisse.label, price = caisse.prix,
            description = caisse.description, items = items, soon = #items == 0 }
    end
    envoyer(src, 'crates', caisses)
end)

local function fin(src, donnees)
    ouverture[src] = nil
    envoyer(src, 'crateResult', donnees)
    envoyerEtat(src)
end

-- Remet l'objet gagné : arme au casier (tous ses coloris) ou véhicule au garage.
-- Rend 'granted', 'already' (déjà possédé) ou 'failed'.
local function remettre(src, item)
    local ok, _, statut = pcall(function()
        if item.kind == 'arme' then return exports.gf_inventory:GiveWeaponToLocker(src, item.id, 'crate') end
        return exports.gf_inventory:GiveVehicleToLocker(src, item.id, 'crate')
    end)
    if ok and (statut == 'granted' or statut == 'already') then return statut end
    return 'failed'
end

-- Ouverture de `nombre` caisses (1 ou 5) : débit atomique du total, tirages
-- par le serveur, remise de chaque gain ; un doublon rend la moitié du prix,
-- un échec le prix entier.
RegisterNetEvent('gf_stats:openCrate', function(caisseId, nombre)
    local src = source
    if ouverture[src] or trop(src, 'openCrate') then return end
    local caisse = type(caisseId) == 'string' and GFEconomie.caisse(caisseId)
    nombre = GFEconomie.nombreOuvertures(nombre or 1)
    local id = GFStats.identifierOf(src)
    if not caisse or not nombre or not id then return end
    local items = contenu(caisse)
    if #items == 0 then return envoyer(src, 'error', 'Cette caisse arrive bientôt.') end
    local total = caisse.prix * nombre
    ouverture[src] = true
    requete('update', [[
        UPDATE gf_trefles SET balance = balance - ?, spent = spent + ?
        WHERE identifier = ? AND balance >= ?
    ]], { total, total, id, total }, function(lignes)
        soldes[id] = nil
        if (tonumber(lignes) or 0) < 1 then
            ouverture[src] = nil
            envoyer(src, 'error', 'Pas assez de trèfles pour cette ouverture.')
            return envoyerEtat(src)
        end
        CreateThread(function()
            local gains, rembourse = {}, 0
            for _, tire in ipairs(GFEconomie.tirages(items, nombre, math.random)) do
                local statut = remettre(src, tire)
                local retour = statut == 'already' and GFEconomie.remboursement(caisse.prix)
                    or statut == 'failed' and caisse.prix or 0
                rembourse = rembourse + retour
                gains[#gains + 1] = { id = tire.id, name = tire.name, label = tire.label, kind = tire.kind,
                    rarity = tire.rarete, duplicate = statut == 'already', failed = statut == 'failed',
                    refund = retour }
                requete('insert', [[
                    INSERT INTO gf_crate_openings (identifier, crate_id, weapon_id, price, refund) VALUES (?, ?, ?, ?, ?)
                ]], { id, caisse.id, tire.id, caisse.prix, retour }, function() end)
            end
            local resultat = { crate = caisse.id, items = gains, refund = rembourse }
            if rembourse <= 0 then return fin(src, resultat) end
            requete('execute', 'UPDATE gf_trefles SET balance = balance + ?, spent = spent - ? WHERE identifier = ?',
                { rembourse, rembourse, id }, function()
                    soldes[id] = nil
                    fin(src, resultat)
                end)
        end)
    end)
end)

-- ---------------------------------------------------------------- dons d'admin
-- Crédite `montant` trèfles à un joueur connecté ; suite(true|false) une fois
-- la base à jour. Le joueur est prévenu. Partagé par la commande et l'export.
local function offrir(cible, montant, suite)
    suite = suite or function() end
    local id = cible and GetPlayerName(cible) and GFStats.identifierOf(cible)
    montant = GFEconomie.montantOffert(montant)
    if not id or not montant then return suite(false) end
    requete('execute', [[
        INSERT INTO gf_trefles (identifier, balance) VALUES (?, ?)
        ON DUPLICATE KEY UPDATE balance = balance + VALUES(balance)
    ]], { id, montant }, function(resultat)
        if resultat == nil then return suite(false) end
        soldes[id] = nil
        if GetPlayerName(cible) then
            pcall(function()
                exports.gf_core:Notify(cible, ('+%d trèfles offerts par un administrateur.'):format(montant), {
                    title = 'Trèfles', level = 'success', clovers = montant, reason = 'Offerts par un administrateur',
                })
            end)
            envoyerEtat(cible)
        end
        suite(true)
    end)
end

--- Offre `montant` trèfles à chaque joueur de `cibles` (liste d'ids serveur).
--- suite(nbCredites) quand toutes les écritures sont faites. Appelé par
--- gf_admin (bouton TRÈFLES du panneau F10), qui vérifie les droits admin.
exports('OffrirTrefles', function(cibles, montant, suite)
    suite = GFStats.estAppelable(suite) and suite or function() end
    local liste = type(cibles) == 'table' and cibles or {}
    if #liste == 0 or not GFEconomie.montantOffert(montant) then return suite(0) end
    local restants, credites = #liste, 0
    for _, cible in ipairs(liste) do
        offrir(tonumber(cible), montant, function(ok)
            if ok then credites = credites + 1 end
            restants = restants - 1
            if restants == 0 then suite(credites) end
        end)
    end
end)

RegisterCommand('trefles', function(src, args)
    local function repondre(texte)
        if src == 0 then print('[gf_stats] ' .. texte) else exports.gf_core:Notify(src, texte) end
    end
    if src ~= 0 and not exports.gf_core:Peut(src, 'don.trefles') then return repondre('Réservé aux administrateurs.') end
    local cible, montant = tonumber(args[1]), GFEconomie.montantOffert(args[2])
    if not cible or not GetPlayerName(cible) or not montant then
        return repondre('Usage : trefles <id joueur> <montant> (1 à 1 000 000).')
    end
    offrir(cible, montant, function(ok)
        if not ok then return repondre('Base indisponible.') end
        if GetResourceState('gf_admin') == 'started' then
            pcall(function() exports.gf_admin:LogAction(src, 'trefles', cible, 'montant=' .. montant) end)
        end
        repondre(('%d trèfles ajoutés à %s.'):format(montant, GetPlayerName(cible) or cible))
    end)
end, false)

-- ------------------------------------------------------------ exports pass de combat
-- Débit et crédit demandés par une autre ressource (gf_pass) : mêmes règles
-- que le jeu (débit atomique, cache invalidé, joueur prévenu, état renvoyé),
-- refus sans toucher la base si le joueur ou le montant est invalide.

--- Raison d'écriture : `defaut` si absente ou vide, sinon tronquée à 64.
local function raisonCourte(raison, defaut)
    if type(raison) ~= 'string' or raison == '' then return defaut end
    return raison:sub(1, 64)
end

--- Journal de refus : pseudo et id serveur seulement, jamais l'identifiant
--- (license) du joueur.
local function journalRefus(refus, cause, cible)
    local nom = (cible ~= nil and GetPlayerName(cible)) or cible
    print(('[gf_stats] %s : %s (%s #%s)'):format(refus, cause, tostring(nom), tostring(cible)))
end

--- Débite `montant` trèfles du joueur serveur `cible`, pour la `raison`
--- donnée. suite(true, nouveauSolde) si le débit passe, suite(false, nil)
--- sinon (joueur absent, montant invalide, solde insuffisant, panne SQL).
--- Sert au pass de combat (gf_pass) : débloquer un palier paye en trèfles.
exports('DepenserTrefles', function(cible, montant, raison, suite)
    suite = GFStats.estAppelable(suite) and suite or function() end
    cible = tonumber(cible)
    local id = cible and GetPlayerName(cible) and GFStats.identifierOf(cible)
    if not id then
        journalRefus('dépense refusée', 'joueur absent', cible)
        return suite(false, nil)
    end
    montant = GFEconomie.montantOffert(montant)
    if not montant then
        journalRefus('dépense refusée', 'montant invalide', cible)
        return suite(false, nil)
    end
    raison = raisonCourte(raison, 'dépense')
    requete('update', [[
        UPDATE gf_trefles SET balance = balance - ?, spent = spent + ?
        WHERE identifier = ? AND balance >= ?
    ]], { montant, montant, id, montant }, function(lignes)
        if lignes == nil then return suite(false, nil) end
        if (tonumber(lignes) or 0) < 1 then
            journalRefus('dépense refusée', 'solde insuffisant', cible)
            suite(false, nil)
            return envoyerEtat(cible)
        end
        soldes[id] = nil
        pcall(function()
            exports.gf_core:Notify(cible, ('-%d trèfles · %s'):format(montant, raison), {
                title = 'Trèfles', level = 'success', reason = raison,
            })
        end)
        envoyerEtat(cible)
        lireSolde(id, function(solde)
            suite(true, solde)
        end)
    end)
end)

--- Crédite `montant` trèfles au joueur serveur `cible`, pour la `raison`
--- donnée. suite(true) si le crédit passe, suite(false) sinon (joueur
--- absent, montant invalide, panne SQL). Sert au pass de combat (gf_pass) :
--- récompense d'un palier ou d'un contrat du pass.
exports('GagnerTrefles', function(cible, montant, raison, suite)
    suite = GFStats.estAppelable(suite) and suite or function() end
    cible = tonumber(cible)
    local id = cible and GetPlayerName(cible) and GFStats.identifierOf(cible)
    if not id then
        journalRefus('gain refusé', 'joueur absent', cible)
        return suite(false)
    end
    montant = GFEconomie.montantOffert(montant)
    if not montant then
        journalRefus('gain refusé', 'montant invalide', cible)
        return suite(false)
    end
    raison = raisonCourte(raison, 'gain')
    requete('execute', [[
        INSERT INTO gf_trefles (identifier, balance, earned) VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE balance = balance + VALUES(balance), earned = earned + VALUES(earned)
    ]], { id, montant, montant }, function(resultat)
        if resultat == nil then return suite(false) end
        soldes[id] = nil
        pcall(function()
            exports.gf_core:Notify(cible, ('+%d trèfles · %s'):format(montant, raison), {
                title = 'Trèfles', level = 'success', clovers = montant, reason = raison,
            })
        end)
        envoyerEtat(cible)
        suite(true)
    end)
end)
