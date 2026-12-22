-- =============================================================================
--  gf_stats - BOUTIQUE (serveur) : packs du lobby payés en coins (v1)
--  Règles pures dans economie.lua (GFEconomie.BOUTIQUE, GFEconomie.achat).
--
--  v1 sans paiement réel : aucun Tebex, aucun webhook ; les coins sont
--  crédités par la commande console/admin `coins` ou l'export OffrirCoins.
--  Aucune conversion entre coins et trèfles. Catalogue déterministe : le
--  joueur voit le contenu du pack avant d'acheter.
--
--  Le client (gf_lobby/hub.lua) envoie :
--    gf_stats:boutique              catalogue, solde, états possédés
--    gf_stats:buyPack (id du pack)  achat d'un pack payé en coins
--  et reçoit gf_stats:hub (type, données) : boutique, boutiqueResult.
--
--  Commande console / admin : coins <id joueur> <montant> (ajout de test).
--  Tables : gf_coins, gf_shop_purchases (migration 0012).
--
--  Pannes : oxmysql n'appelle pas le rappel d'une requête qui échoue (il écrit
--  l'erreur dans la console). Toute requête passe donc par `requete`, qui
--  répond après DELAI_GARDE_SQL sans résultat : (nil, 'panne'). Une lecture en
--  panne n'écrit rien ; un débit sans réponse a une issue inconnue : une ligne
--  `[gf_stats] ALERTE` demande une vérification à la main.
-- =============================================================================

local DELAI_GARDE_SQL = 10000 -- ms : une requête sans réponse est tenue pour en panne

local soldes = {}       -- [identifiant] = solde lu dans la base (jamais une valeur de panne)
local achatEnCours = {} -- [src] = numéro de la demande d'achat qui tient le verrou (nil hors achat)
local derniere = {}     -- [src] = { [type] = horodatage } : anti-spam par demande
local demandes = 0      -- numérotation des demandes d'achat (jeton du verrou)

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

-- Vrai si la source porte encore l'identifiant `id`. Après chaque aller-retour
-- SQL, le numéro peut avoir été repris par un autre joueur.
local function memeJoueur(src, id)
    local ok, courant = pcall(GFStats.identifierOf, src)
    return ok and courant == id
end

-- Une requête appelle `suite` exactement une fois : avec le résultat, ou, si
-- rien n'est revenu après DELAI_GARDE_SQL, avec (nil, 'panne'). Un rappel
-- tardif est ignoré. Une panne synchrone de l'export compte aussi comme panne.
local function requete(methode, sql, params, suite)
    local terminee = false
    local function terminer(...)
        if terminee then return end
        terminee = true
        suite(...)
    end
    SetTimeout(DELAI_GARDE_SQL, function()
        if terminee then return end
        print('[gf_stats] requête boutique sans réponse (délai de garde dépassé)')
        terminer(nil, 'panne')
    end)
    local ok, err = pcall(function() exports.oxmysql[methode](exports.oxmysql, sql, params, terminer) end)
    if not ok then
        if terminee then error(err, 0) end -- erreur de la suite elle-même : on ne la masque pas
        print(('[gf_stats] requête boutique impossible : %s'):format(tostring(err)))
        terminer(nil, 'panne')
    end
end

AddEventHandler('playerDropped', function()
    local id = GFStats.identifierOf(source)
    achatEnCours[source], derniere[source] = nil, nil
    if id then soldes[id] = nil end
end)

-- ---------------------------------------------------------------- solde
-- suite(solde) ; suite(nil, true) si la lecture est en panne (jamais mise en
-- cache). Une ligne absente veut dire solde 0 : aucun achat ni don n'a eu lieu.
local function lireSolde(id, suite)
    if soldes[id] then return suite(soldes[id]) end
    requete('scalar', 'SELECT balance FROM gf_coins WHERE identifier = ?', { id }, function(valeur, panne)
        if panne then return suite(nil, true) end
        soldes[id] = tonumber(valeur) or 0
        return suite(soldes[id])
    end)
end

-- ---------------------------------------------------------------- possession
-- Armes possédées (ids de gf_core) et véhicules possédés (modèles), pour
-- marquer les packs déjà acquis. gf_inventory absent : rien n'est marqué,
-- l'achat reste possible et la remise décidera.
local function armesPossedees(src)
    local ok, liste = pcall(function() return exports.gf_inventory:GetObtained(src) end)
    if not ok or type(liste) ~= 'table' then return nil end
    local vus = {}
    for _, id in ipairs(liste) do vus[id] = true end
    return vus
end

local function vehiculesPossedes(src)
    local ok, liste = pcall(function() return exports.gf_inventory:GetOwnedVehicles(src) end)
    if not ok or type(liste) ~= 'table' then return nil end
    local vus = {}
    for _, v in ipairs(liste) do
        if type(v) == 'table' and type(v.model) == 'string' then vus[v.model] = true end
    end
    return vus
end

local function possede(pack, armes, vehicules)
    if pack.kind == 'arme' then return (armes or {})[pack.id] == true end
    return (vehicules or {})[pack.content.model] == true
end

-- ---------------------------------------------------------------- catalogue
-- Catalogue, solde et états possédés : recalculés à chaque demande, une
-- arme ou un véhicule obtenu entre de lui-même dans son état « possédé ».
-- Solde illisible : le catalogue part sans solde et avec `error` (pas de faux 0).
local function envoyerBoutique(src)
    local id = GFStats.identifierOf(src)
    if not id then return end
    lireSolde(id, function(solde, panne)
        if not memeJoueur(src, id) then return end
        local armes, vehicules = armesPossedees(src), vehiculesPossedes(src)
        local packs = {}
        for _, pack in ipairs(GFEconomie.BOUTIQUE.packs) do
            packs[#packs + 1] = {
                id = pack.id, kind = pack.kind, label = pack.label,
                description = pack.description, price = pack.price,
                soon = pack.soon or nil, content = pack.content,
                owned = possede(pack, armes, vehicules),
            }
        end
        if panne then
            return envoyer(src, 'boutique', { packs = packs, storeUrl = '', error = 'error' })
        end
        envoyer(src, 'boutique', { packs = packs, balance = solde, storeUrl = '' })
    end)
end

RegisterNetEvent('gf_stats:boutique', function()
    local src = source
    if trop(src, 'boutique') then return end
    envoyerBoutique(src)
end)

-- ---------------------------------------------------------------- achat
-- Verrou : une demande tient achatEnCours[src] (son numéro) jusqu'à sa réponse.
-- Le numéro empêche un rappel tardif de libérer le verrou d'une demande plus
-- récente. La réponse ne part que si la source porte toujours l'identifiant de
-- l'acheteur (garde memeJoueur).
local function liberer(src, numero)
    if achatEnCours[src] == numero then achatEnCours[src] = nil end
end

-- Fin de la demande : libère le verrou, puis répond. `solde` absent (lecture en
-- panne, issue inconnue) : la réponse ne porte pas de solde, le client garde le
-- dernier connu.
local function repondreAchat(src, id, numero, donnees, solde)
    liberer(src, numero)
    if solde ~= nil then donnees.balance = solde end
    if not memeJoueur(src, id) then return end
    envoyer(src, 'boutiqueResult', donnees)
end

-- Comme repondreAchat, mais lit d'abord le solde réel (refus après un débit
-- atomique refusé par la base).
local function repondreAchatLu(src, id, numero, donnees)
    lireSolde(id, function(solde)
        repondreAchat(src, id, numero, donnees, solde)
    end)
end

-- Remet le pack acheté : arme au casier ou véhicule au garage. Rend 'granted', 'already' (déjà possédé) ou 'failed'.
local function remettre(src, pack)
    local ok, _, statut = pcall(function()
        if pack.kind == 'arme' then return exports.gf_inventory:GiveWeaponToLocker(src, pack.id, 'boutique') end
        return exports.gf_inventory:GiveVehicleToLocker(src, pack.content.model, 'boutique')
    end)
    if ok and (statut == 'granted' or statut == 'already') then return statut end
    return 'failed'
end

-- Rend le prix d'un pack débité sans objet remis. suite(true) si la base l'a
-- rendu ; sinon une ligne ALERTE « à régulariser » (nom et numéro de source,
-- jamais d'identifiant) et suite(false).
local function rembourser(src, id, nom, pack, suite)
    requete('update', 'UPDATE gf_coins SET balance = balance + ?, spent = spent - ? WHERE identifier = ?',
        { pack.price, pack.price, id }, function(lignes)
            soldes[id] = nil
            if lignes ~= nil and (tonumber(lignes) or 0) >= 1 then return suite(true) end
            print(('[gf_stats] ALERTE boutique : remboursement en échec pour %s (id %d) : achat débité sans objet remis, à régulariser')
                :format(nom, src))
            return suite(false)
        end)
end

-- Après le débit : remise du pack, puis réponse. Si la source ne porte plus
-- l'identifiant de l'acheteur, rien n'est remis, le prix est rendu et rien ne
-- part vers la source.
local function livrer(src, id, nom, numero, pack, soldeAvant)
    if not memeJoueur(src, id) then
        print(('[gf_stats] boutique : pack %s non remis, la source %d n\'est plus celle de %s (remboursement demandé)')
            :format(pack.id, src, nom))
        return rembourser(src, id, nom, pack, function() liberer(src, numero) end)
    end
    local statut = remettre(src, pack)
    if statut == 'granted' then
        requete('insert', [[
            INSERT INTO gf_shop_purchases (identifier, pack_id, price) VALUES (?, ?, ?)
        ]], { id, pack.id, pack.price }, function(resultat)
            if resultat == nil then
                print(('[gf_stats] ALERTE boutique : achat livré mais non journalisé pour %s (id %d) : pack %s, prix %d')
                    :format(nom, src, pack.id, pack.price))
            end
        end)
        if memeJoueur(src, id) then
            pcall(function()
                local texte = pack.kind == 'arme'
                    and ('%s ajoutée à ton casier.'):format(pack.label)
                    or ('%s livré dans ton garage.'):format(pack.label)
                exports.gf_core:Notify(src, texte, {
                    title = 'Boutique', level = 'success', reason = 'Pack acheté contre des coins',
                })
            end)
        end
        return repondreAchat(src, id, numero, { ok = true, id = pack.id }, soldeAvant - pack.price)
    end
    -- Doublon à l'octroi (« owned ») ou remise échouée (« grant ») : le prix est rendu.
    return rembourser(src, id, nom, pack, function(rendu)
        if not rendu then
            return repondreAchat(src, id, numero, { ok = false, id = pack.id, reason = 'refund' }, soldeAvant - pack.price)
        end
        local raison = statut == 'already' and 'owned' or 'grant'
        return repondreAchat(src, id, numero, { ok = false, id = pack.id, reason = raison }, soldeAvant)
    end)
end

-- Achat d'un pack : re-validation pure (GFEconomie.achat), débit atomique,
-- remise au casier ou au garage. Un échec ou un doublon rembourse le prix
-- entier ; seul un pack livré est journalisé dans gf_shop_purchases.
RegisterNetEvent('gf_stats:buyPack', function(packId)
    local src = source
    if achatEnCours[src] or trop(src, 'buyPack') then return end
    local id = GFStats.identifierOf(src)
    if not id then return end
    local nom = GetPlayerName(src) or '?'
    local demande = type(packId) == 'string' and packId:sub(1, 32) or nil
    local pack = demande and GFEconomie.packParId(demande) or nil
    local idDemande = pack and pack.id or demande
    demandes = demandes + 1
    local numero = demandes
    achatEnCours[src] = numero
    lireSolde(id, function(solde, panne)
        if panne then
            return repondreAchat(src, id, numero, { ok = false, id = idDemande, reason = 'error' })
        end
        -- Le garage relit les véhicules en base. Une arme ne le consulte pas.
        local owned
        if pack and not pack.soon then
            if pack.kind == 'arme' then
                owned = possede(pack, armesPossedees(src))
            else
                owned = possede(pack, nil, vehiculesPossedes(src))
            end
        end
        local decision = GFEconomie.achat(pack, solde, owned)
        if decision ~= 'ok' then
            return repondreAchat(src, id, numero, { ok = false, id = idDemande, reason = decision }, solde)
        end
        -- Débit atomique : 0 ligne modifiée = solde insuffisant (le solde a
        -- pu bouger entre la re-validation et l'écriture).
        requete('update', [[
            UPDATE gf_coins SET balance = balance - ?, spent = spent + ?
            WHERE identifier = ? AND balance >= ?
        ]], { pack.price, pack.price, id, pack.price }, function(lignes)
            soldes[id] = nil
            if lignes == nil then
                -- Issue inconnue : le débit a peut-être eu lieu, à vérifier à la main.
                print(('[gf_stats] ALERTE boutique : débit de %d coins pour %s (id %d) sans réponse de la base, à vérifier à la main')
                    :format(pack.price, nom, src))
                return repondreAchat(src, id, numero, { ok = false, id = pack.id, reason = 'error' })
            end
            if (tonumber(lignes) or 0) < 1 then
                return repondreAchatLu(src, id, numero, { ok = false, id = pack.id, reason = 'funds' })
            end
            CreateThread(function() livrer(src, id, nom, numero, pack, solde) end)
        end)
    end)
end)

-- ---------------------------------------------------------------- dons d'admin
-- Crédite `montant` coins à un joueur connecté ; suite(true|false) une fois
-- la base à jour. Le joueur est prévenu et son affichage rafraîchi.
-- Partagé par la commande et l'export.
local function offrir(cible, montant, suite)
    suite = suite or function() end
    local id = cible and GetPlayerName(cible) and GFStats.identifierOf(cible)
    montant = GFEconomie.montantOffert(montant)
    if not id or not montant then return suite(false) end
    local nom = GetPlayerName(cible)
    requete('execute', [[
        INSERT INTO gf_coins (identifier, balance, earned) VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE balance = balance + VALUES(balance), earned = earned + VALUES(earned)
    ]], { id, montant, montant }, function(resultat)
        soldes[id] = nil
        if resultat == nil then
            print(('[gf_stats] ALERTE don de %d coins pour %s (id %d) : issue inconnue, à vérifier à la main')
                :format(montant, nom, cible))
            return suite(false)
        end
        if GetPlayerName(cible) then
            pcall(function()
                exports.gf_core:Notify(cible, ('+%d coins offerts par un administrateur.'):format(montant), {
                    title = 'Coins', level = 'success', reason = 'Offerts par un administrateur',
                })
            end)
            envoyerBoutique(cible)
        end
        suite(true)
    end)
end

--- Offre `montant` coins à chaque joueur de `cibles` (liste d'ids serveur).
--- suite(nbCredites) quand toutes les écritures sont faites.
exports('OffrirCoins', function(cibles, montant, suite)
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

RegisterCommand('coins', function(src, args)
    local function repondre(texte)
        if src == 0 then print('[gf_stats] ' .. texte) else exports.gf_core:Notify(src, texte) end
    end
    if src ~= 0 and not exports.gf_core:Peut(src, 'don.coins') then return repondre('Réservé aux administrateurs.') end
    local cible, montant = tonumber(args[1]), GFEconomie.montantOffert(args[2])
    if not cible or not GetPlayerName(cible) or not montant then
        return repondre('Usage : coins <id joueur> <montant> (1 à 1 000 000).')
    end
    offrir(cible, montant, function(ok)
        if not ok then return repondre('Base indisponible.') end
        if GetResourceState('gf_admin') == 'started' then
            pcall(function() exports.gf_admin:LogAction(src, 'coins', cible, 'montant=' .. montant) end)
        end
        repondre(('%d coins ajoutés à %s.'):format(montant, GetPlayerName(cible) or cible))
    end)
end, false)
