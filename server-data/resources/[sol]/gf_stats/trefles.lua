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
--  Le résultat confirmé comporte aussi un numéro de reçu à acquitter.
--  La commande trefles <UID> <montant> accepte l'UID public de l'annuaire.
--  Les exports historiques restent disponibles pour les ressources serveur.
-- =============================================================================

local R = GFReglement
local trop = R.cadence()
local sessions, soldes = {}, {}

local function maintenant() return os.time() end

local function envoyer(src, type, donnees)
    TriggerClientEvent('gf_stats:hub', src, type, donnees)
end

local function requete(methode, sql, params, suite)
    local repondu = false
    local function terminer(resultat, erreur)
        if repondu then return end
        repondu = true
        suite(resultat, erreur)
    end
    SetTimeout(10000, function() terminer(nil, true) end)
    local ok = pcall(function() exports.oxmysql[methode](exports.oxmysql, sql, params, terminer) end)
    if not ok and not repondu then
        print('[gf_stats] requête trèfles impossible')
        terminer(nil, true)
    end
end

-- ---------------------------------------------------------------- temps de jeu
local function secondesDeJeu(id)
    local s = sessions[id]
    if not s then return 0 end
    return (s.cumul or 0) + (s.depuis and (maintenant() - s.depuis) or 0)
end

local function demarrerSession(src)
    local v = R.visite(src)
    if not v then return end
    local id = v.id
    local s = sessions[id]
    if s and s.depuis and s.jeton == v.jeton then return end
    local cumul = (s and s.depuis) and secondesDeJeu(id) or GFEconomie.reprise(s, maintenant())
    sessions[id] = { cumul = cumul, depuis = maintenant(), jeton = v.jeton }
    soldes[id] = nil
end

AddEventHandler('playerJoining', function() demarrerSession(source) end)
AddEventHandler('gf_db:sessionRouverte', function(src, compte, jeton)
    local v = GfVisites.rouvrir(src, compte, jeton)
    if v then demarrerSession(v.route) end
end)

GfVisites.auRetrait(function(v)
    local id, session = v.compte, sessions[v.compte]
    if session and session.jeton == v.jeton then
        session.cumul, session.depuis, session.deconnecteA = secondesDeJeu(id), nil, maintenant()
        soldes[id] = nil
    end
    -- Conserver le cumul pendant le délai de reprise uniquement.
    local limite = maintenant() - GFEconomie.REPRISE_MAX
    for autre, ancienne in pairs(sessions) do
        if not ancienne.depuis and (ancienne.deconnecteA or 0) < limite then
            sessions[autre], soldes[autre] = nil, nil
        end
    end
end)

-- Redémarrage de la ressource : les joueurs déjà connectés repartent de zéro.
CreateThread(function()
    for _, id in ipairs(GetPlayers()) do demarrerSession(tonumber(id)) end
end)

-- Un don ou un règlement tardif peut changer le solde d'un compte pendant
-- la lecture de sa nouvelle visite. Regrouper les lecteurs du même instantané.
local function lireSolde(id, suite)
    local courant = soldes[id]
    if courant then
        if courant.solde then return suite(courant.solde) end
        courant[#courant + 1] = suite
        return
    end
    local lecture = { suite }
    soldes[id] = lecture
    requete('scalar', 'SELECT balance FROM gf_trefles WHERE identifier = ?', { id }, function(valeur, panne)
        local depassee = soldes[id] ~= lecture
        if not depassee then
            if panne then soldes[id] = nil else lecture.solde = tonumber(valeur) or 0 end
        end
        for i, repondre in ipairs(lecture) do
            lecture[i] = nil
            repondre(lecture.solde, depassee)
        end
    end)
end

local function envoyerEtat(src)
    local v = GfVisites.lire(src)
    if not v then return end
    local function repondre(solde, depassee)
        if v.consultationSolde ~= repondre or not v.presente() then return end
        if depassee then return lireSolde(v.compte, repondre) end
        v.consultationSolde = nil
        if not solde then return end
        local etat = GFEconomie.etat(secondesDeJeu(v.compte))
        etat.balance = solde
        envoyer(src, 'economy', etat)
    end
    v.consultationSolde = repondre
    lireSolde(v.compte, repondre)
end

local RAISONS = {
    redzone_kill = 'élimination', redzone_win = 'redzone gagnée',
    attack_kill = 'élimination', attack_win = 'partie gagnée',
}

local function crediter(participant, cle)
    local id = participant.compte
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
        local src = GfParticipants.route(participant)
        if src then
            local texte = ('+%d trèfles · %s'):format(montant, RAISONS[cle] or cle)
            if mult > 1 then texte = texte .. (' (x%s)'):format(mult) end
            pcall(function()
                exports.gf_core:Notify(src, texte, {
                    title = 'Trèfles', level = 'success', clovers = montant, mult = mult,
                    reason = RAISONS[cle] or cle,
                })
            end)
            if GfParticipants.route(participant) == src then envoyerEtat(src) end
        end
    end)
end

AddEventHandler('gf:modeKill', function(data)
    if type(data) ~= 'table' or data.forced or not data.killer then return end
    if data.mode ~= 'redzone' and data.mode ~= 'attack' then return end
    local tueur = GfParticipants.tueur(data)
    if tueur then crediter(tueur, data.mode .. '_kill') end
end)

AddEventHandler('gf:matchEnded', function(data)
    if type(data) ~= 'table' or data.forced or type(data.participants) ~= 'table' then return end
    if data.mode ~= 'redzone' and data.mode ~= 'attack' then return end
    local participants = GfParticipants.liste(data.participants)
    if #participants < GFEconomie.MIN_JOUEURS_VICTOIRE then return end
    for _, p in ipairs(participants) do
        if p.won == true then crediter(p, data.mode .. '_win') end
    end
end)

-- ---------------------------------------------------------------- demandes du lobby
RegisterNetEvent('gf_stats:economy', function()
    local src = source
    local v = R.visite(src)
    if not v or trop(src, 'economy') then return end
    local s = sessions[v.id]
    if not s or s.jeton ~= v.jeton then
        demarrerSession(src)
        s = sessions[v.id]
    end
    local now = GetGameTimer()
    if s and s.reprise ~= true and (not s.reprise or now < s.reprise or now - s.reprise >= 5000) then
        s.reprise = now
        CreateThread(function()
            local termine = R.reprendre(v)
            if termine and R.actuelle(v) and s.reprise == now then s.reprise = true end
        end)
    end
    -- Le solde en cache peut précéder une validation tardive de MariaDB.
    soldes[v.id] = nil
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
    local v = R.visite(src)
    if not v or trop(src, 'crates') then return end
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
    if R.actuelle(v) then envoyer(src, 'crates', caisses) end
end)

AddEventHandler('gf_stats:reglementIncertain', function(id)
    soldes[id] = nil
    if sessions[id] then sessions[id].reprise = nil end
end)

-- La clé SQL unique porte sur le compte et la famille. Garder aussi le
-- dernier numéro acquitté pour écarter une lecture de reprise concurrente.
local familles = { claim = 'pass', premium = 'pass', boutiqueResult = 'boutique', crateResult = 'caisse' }
exports('EnregistrerRecu', function(src, id, jeton, genre, numero)
    local famille = familles[genre]
    if not famille or type(numero) ~= 'number' or not math.tointeger(numero) or numero <= 0 then return false end
    local v = GfVisites.lire(src)
    if not v or v.compte ~= id or v.jeton ~= jeton then return false end
    local visite = v.recus or { numeros = {}, derniers = {}, enCours = {} }
    v.recus = visite
    local dernier = visite.derniers[famille]
    if dernier and (numero < dernier or (numero == dernier and visite.numeros[famille] ~= numero)) then
        return false
    end
    visite.numeros[famille], visite.derniers[famille] = numero, numero
    local s = sessions[id]
    if s and s.jeton == jeton then s.reprise = GetGameTimer() end
    return true
end)

RegisterNetEvent('gf_stats:confirmerRecu', function(numero)
    if type(numero) ~= 'number' or not math.tointeger(numero) or numero <= 0 then return end
    -- Un acquittement ne peut ni ouvrir ni remplacer une visite.
    local v = GfVisites.contact(tonumber(source))
    local envoi = v and v.presente() and v.recus
    if not envoi or envoi.enCours[numero] then return end
    local nature
    for famille, attendu in pairs(envoi.numeros) do
        if attendu == numero then nature = famille break end
    end
    if not nature then return end
    -- Garder la preuve d'envoi jusqu'à la confirmation de la suppression.
    -- Une réponse tardive ne peut pas effacer l'attente du reçu suivant.
    local tentative = {}
    envoi.enCours[numero] = tentative
    local function terminer(confirme)
        if envoi.enCours[numero] ~= tentative then return end
        envoi.enCours[numero] = nil
        if envoi.numeros[nature] ~= numero then return end
        if confirme then
            envoi.numeros[nature] = nil
        else
            local s = sessions[v.compte]
            if s and s.jeton == v.jeton then s.reprise = nil end
            print('[gf_stats] confirmation du reçu à reprendre')
        end
    end
    SetTimeout(10000, function() terminer(false) end)
    local ok, lignes = pcall(function()
        return MySQL.update.await('DELETE FROM gf_reglements WHERE id = ? AND identifier = ?', { numero, v.compte })
    end)
    terminer(ok and lignes == 1)
end)

AddEventHandler('gf_stats:soldeModifie', function(src, id, jeton)
    soldes[id] = nil
    local v = GfVisites.lire(src)
    if v and v.compte == id and v.jeton == jeton then envoyerEtat(src) end
end)

local function ouvrir(sql, id, caisse, nombre, items)
    local total = caisse.prix * nombre
    local debit = sql([[UPDATE gf_trefles SET balance = balance - ?, spent = spent + ?
        WHERE identifier = ? AND balance >= ?]], { total, total, id, total })
    if debit.affectedRows == 0 then return nil, 'funds' end
    if debit.affectedRows ~= 1 then return nil end
    local gains, remboursement, armes = {}, 0, {}
    for _, tire in ipairs(GFEconomie.tirages(items, nombre, math.random)) do
        local statut = R.remettre(sql, id, tire.kind, tire.id, 'crate', armes)
        local retour = statut == 'already' and GFEconomie.remboursement(caisse.prix) or 0
        remboursement = remboursement + retour
        gains[#gains + 1] = {
            id = tire.id, name = tire.name, label = tire.label, kind = tire.kind,
            rarity = tire.rarete, duplicate = statut == 'already', failed = false, refund = retour,
        }
        R.ligne(sql, [[INSERT INTO gf_crate_openings (identifier, crate_id, weapon_id, price, refund)
            VALUES (?, ?, ?, ?, ?)]], { id, caisse.id, tire.id, caisse.prix, retour })
    end
    if #gains ~= nombre then return nil end
    if remboursement > 0 then
        R.ligne(sql, 'UPDATE gf_trefles SET balance = balance + ?, spent = spent - ? WHERE identifier = ?',
            { remboursement, remboursement, id })
    end
    return { genre = 'crateResult', armes = armes,
        donnees = { crate = caisse.id, items = gains, refund = remboursement } }
end

RegisterNetEvent('gf_stats:openCrate', function(caisseId, nombre)
    local src = source
    local v = R.visite(src)
    if not v or trop(src, 'openCrate') then return end
    local caisse = type(caisseId) == 'string' and GFEconomie.caisse(caisseId)
    nombre = GFEconomie.nombreOuvertures(nombre or 1)
    if not caisse or not nombre then return end
    local items = contenu(caisse)
    if not R.actuelle(v) then return end
    if #items == 0 then return envoyer(src, 'error', 'Cette caisse arrive bientôt.') end
    R.traiter(v, 'caisse', caisse.id .. '/' .. nombre, function(sql, id)
        return ouvrir(sql, id, caisse, nombre, items)
    end, function(resultat, motif)
        soldes[v.id] = nil
        if resultat then
            R.envoyer(v, resultat, envoyer)
        else
            local message = motif == 'funds' and 'Pas assez de trèfles pour cette ouverture.'
                or 'Ouverture non confirmée. Réessaie pour vérifier le résultat.'
            envoyer(src, 'error', message)
        end
        if R.actuelle(v) then envoyerEtat(src) end
    end)
end)

-- Les commandes et le panneau reçoivent un UID public. On le traduit une
-- seule fois avant la requête, puis on crédite le compte Cfx capturé.
local function offrir(v, montant, suite)
    if not R.actuelle(v) then return suite(false) end
    requete('execute', [[
        INSERT INTO gf_trefles (identifier, balance) VALUES (?, ?)
        ON DUPLICATE KEY UPDATE balance = balance + VALUES(balance)
    ]], { v.id, montant }, function(resultat)
        soldes[v.id] = nil
        if resultat == nil then
            print('[gf_stats] ALERTE don de trèfles non confirmé')
            return suite(false)
        end
        if R.actuelle(v) then
            pcall(function()
                exports.gf_core:Notify(v.src, ('+%d trèfles offerts par un administrateur.'):format(montant), {
                    title = 'Trèfles', level = 'success', clovers = montant, reason = 'Offerts par un administrateur',
                })
            end)
            if R.actuelle(v) then envoyerEtat(v.src) end
        end
        suite(true)
    end)
end

exports('OffrirTrefles', function(cibles, montant, suite)
    suite = GFStats.estAppelable(suite) and suite or function() end
    montant = GFEconomie.montantOffert(montant)
    if type(cibles) ~= 'table' or not montant then return suite(0) end
    local liste, vus = {}, {}
    for _, uid in ipairs(cibles) do
        local v = R.parUid(uid)
        if v and not vus[v.id] then
            liste[#liste + 1], vus[v.id] = v, true
        end
    end
    local restants, credites = #liste, 0
    if restants == 0 then return suite(0) end
    for _, cible in ipairs(liste) do
        offrir(cible, montant, function(ok)
            if ok then credites = credites + 1 end
            restants = restants - 1
            if restants == 0 then suite(credites) end
        end)
    end
end)

RegisterCommand('trefles', function(src, args)
    local auteur, v = R.visite(src), R.parUid(args[1])
    local function repondre(texte)
        if src == 0 then print('[gf_stats] ' .. texte)
        elseif R.actuelle(auteur) then exports.gf_core:Notify(src, texte) end
    end
    if src ~= 0 and not exports.gf_core:Peut(src, 'don.trefles') then return repondre('Réservé aux administrateurs.') end
    if src ~= 0 and not R.actuelle(auteur) then return end
    if v and not R.actuelle(v) then return end
    local montant = GFEconomie.montantOffert(args[2])
    if not v or not montant then
        return repondre('Usage : trefles <UID joueur> <montant> (1 à 1 000 000).')
    end
    local nom = GetPlayerName(v.src) or 'Joueur'
    local tracer = R.tracerDon(src, 'trefles', v.src)
    if not R.actuelle(v) or (src ~= 0 and not R.actuelle(auteur)) then return end
    offrir(v, montant, function(ok)
        if not ok then return repondre('Base indisponible.') end
        tracer('montant=' .. montant)
        repondre(('%d trèfles ajoutés à %s.'):format(montant, nom))
    end)
end, false)

-- Les exports ponctuels prennent un UID public. Le compte Cfx est résolu
-- côté serveur avant toute attente. Le pass a son propre règlement atomique.

--- Raison d'écriture : `defaut` si absente ou vide, sinon tronquée à 64.
local function raisonCourte(raison, defaut)
    if type(raison) ~= 'string' or raison == '' then return defaut end
    local taille = utf8.len(raison)
    if not taille then return defaut end
    return taille > 64 and raison:sub(1, utf8.offset(raison, 65) - 1) or raison
end

local function journalRefus(refus, cause, cible)
    local nom = cible and GetPlayerName(cible)
    local precision = nom and (' (' .. nom .. ')') or ''
    print(('[gf_stats] %s : %s%s'):format(refus, cause, precision))
end

-- Même après une déconnexion, l'appelant attend le solde du compte débité.
-- Suivre la lecture la plus récente, sans étendre le délai si les requêtes
-- se succèdent. Le débit lui-même est déjà confirmé.
local function rendreSolde(id, suite)
    local termine = false
    local function recevoir(solde, depassee)
        if termine then return end
        if depassee then return lireSolde(id, recevoir) end
        termine = true
        suite(true, solde)
    end
    SetTimeout(10000, function()
        if not termine then recevoir(soldes[id] and soldes[id].solde) end
    end)
    lireSolde(id, recevoir)
end

--- Débite `montant` trèfles du joueur d’UID `cible`, pour la `raison`
--- donnée. suite(true, nouveauSolde) si le débit passe, suite(false, nil)
--- sinon (joueur absent, montant invalide, solde insuffisant, panne SQL).
exports('DepenserTrefles', function(cible, montant, raison, suite)
    suite = GFStats.estAppelable(suite) and suite or function() end
    local v = R.parUid(cible)
    cible = v and v.src
    local id = v and v.id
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
        if not R.actuelle(v) then
            soldes[id] = nil
            if (tonumber(lignes) or 0) < 1 then return suite(false, nil) end
            return rendreSolde(id, suite)
        end
        if (tonumber(lignes) or 0) < 1 then
            journalRefus('dépense refusée', 'solde insuffisant', cible)
            suite(false, nil)
            if R.actuelle(v) then envoyerEtat(cible) end
            return
        end
        soldes[id] = nil
        pcall(function()
            exports.gf_core:Notify(cible, ('-%d trèfles · %s'):format(montant, raison), {
                title = 'Trèfles', level = 'success', reason = raison,
            })
        end)
        if R.actuelle(v) then envoyerEtat(cible) end
        rendreSolde(id, suite)
    end)
end)

--- Crédite `montant` trèfles au joueur d’UID `cible`, pour la `raison`
--- donnée. suite(true) si le crédit passe, suite(false) sinon (joueur
--- absent, montant invalide, panne SQL).
exports('GagnerTrefles', function(cible, montant, raison, suite)
    suite = GFStats.estAppelable(suite) and suite or function() end
    local v = R.parUid(cible)
    cible = v and v.src
    local id = v and v.id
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
        if not R.actuelle(v) then return suite(true) end
        pcall(function()
            exports.gf_core:Notify(cible, ('+%d trèfles · %s'):format(montant, raison), {
                title = 'Trèfles', level = 'success', clovers = montant, reason = raison,
            })
        end)
        if R.actuelle(v) then envoyerEtat(cible) end
        suite(true)
    end)
end)
