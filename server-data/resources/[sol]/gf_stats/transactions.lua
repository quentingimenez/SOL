-- Les ressources gf_stats et gf_pass chargent ce fichier côté serveur.
-- Toutes les écritures d'une opération passent par LA connexion de la
-- transaction. Le reçu est donc visible si et seulement si le jeu a payé
-- et livré. Il reste en base jusqu'à confirmation du client du titulaire.
GFReglement = {}
local R = GFReglement
local actifs = {}
local DELAI = 10000

-- Une consultation garde sa propre référence (le pass distingue deux
-- lectures successives). Les contrôles et les délais portent sur la visite.
local V = GfVisites
local function reference(v)
    if v then return { src = v.route, id = v.compte, jeton = v.jeton, uid = v.uid, presente = v.presente } end
end

function R.visite(src)
    return reference(V.lire(src))
end

function R.actuelle(v)
    return v and v.presente() or false
end

function R.parUid(valeur)
    return reference(V.chercher(math.tointeger(tonumber(valeur))))
end

AddEventHandler('playerDropped', function() V.depart(tonumber(source)) end)
AddEventHandler('gf_db:sessionRouverte', function(route, compte, jeton)
    V.rouvrir(route, compte, jeton)
end)

-- Figer l'auteur et la cible avant la requête. Le journal reste facultatif
-- quand la ressource d'administration est arrêtée.
function R.tracerDon(auteur, action, cible)
    local ok, tracer = pcall(function()
        if GetResourceState('gf_admin') == 'started' then
            return exports.gf_admin:PreparerAction(auteur, action, cible)
        end
    end)
    return function(details)
        if ok and tracer then pcall(tracer, details) end
    end
end

-- Chaque compte dispose d'une cadence propre à sa visite.
function R.cadence()
    local cle = {}
    return function(src, action)
        local v = V.lire(src)
        if not v then return true end
        local dernier = v[cle] or {}
        v[cle] = dernier
        local t = GetGameTimer()
        if dernier[action] and t >= dernier[action] and t - dernier[action] < 400 then return true end
        dernier[action] = t
        return false
    end
end

local function ligne(sql, requete, params)
    local resultat = sql(requete, params)
    if resultat.affectedRows ~= 1 then error('écriture non confirmée') end
    return resultat
end
R.ligne = ligne

-- L'unicité de la clé en base décide du doublon, y compris face à un don
-- administratif concurrent. Une insertion ignorée exige une preuve de propriété.
local function inserer(sql, compte, cle, origine, arme)
    local tableSQL, colonne = 'gf_player_vehicles', 'model'
    if arme then tableSQL, colonne = 'gf_player_weapons', 'weapon_id' end
    local insertion = ('INSERT IGNORE INTO %s (identifier, %s, origin) VALUES (?, ?, ?)'):format(tableSQL, colonne)
    local n = sql(insertion, { compte, cle, origine }).affectedRows
    if n == 1 then return 'granted' end
    if n == 0 then
        local lecture = ('SELECT %s FROM %s WHERE identifier = ? AND %s = ? FOR UPDATE'):format(colonne, tableSQL, colonne)
        local lignes = sql(lecture, { compte, cle })
        if lignes[1] and lignes[1][colonne] == cle then return 'already' end
    end
    error('remise non confirmée')
end

function R.remettre(sql, compte, genre, cle, origine, armes)
    local arme = genre == 'arme'
    if not arme and genre ~= 'vehicule' then error('type de remise inconnu') end
    if type(cle) ~= 'string' or #cle < 1 or #cle > (arme and 48 or 32) then error('article invalide') end
    if GetResourceState('gf_inventory') ~= 'started' then error('casier indisponible') end
    if arme then
        local variantes = exports.gf_inventory:ColorisArme(cle)
        if type(variantes) ~= 'table' then error('arme inconnue') end
        for _, id in ipairs(exports.gf_core:GetStarterWeapons()) do
            if id == cle then return 'already' end
        end
        local statut = inserer(sql, compte, cle, origine, true)
        armes[#armes + 1] = cle
        if statut == 'granted' then
            for _, id in ipairs(variantes) do
                inserer(sql, compte, id, 'coloris', true)
                armes[#armes + 1] = id
            end
        end
        return statut
    end
    if GetResourceState('gf_vehicles') ~= 'started' then error('catalogue des véhicules indisponible') end
    for _, vehicule in ipairs(exports.gf_vehicles:GetVehicles()) do
        if vehicule.model == cle then
            if cle == (GlobalState.gf_vehicle_base or 'gbbisonhf') then return 'already' end
            return inserer(sql, compte, cle, origine, false)
        end
    end
    error('véhicule inconnu')
end

local function relire(recu)
    local resultat = json.decode(recu.resultat)
    if type(resultat) ~= 'table' or type(resultat.donnees) ~= 'table' or not tonumber(recu.id) then
        error('reçu illisible')
    end
    resultat.numero = tonumber(recu.id)
    resultat.reprise = true
    return resultat
end

local function regler(sql, v, famille, demande, operation)
    local compte = sql('SELECT identifier FROM gf_comptes WHERE identifier = ? FOR UPDATE', { v.id })
    if not compte[1] or compte[1].identifier ~= v.id then return end
    local precedents = sql([[SELECT id, demande, resultat FROM gf_reglements
        WHERE identifier = ? AND famille = ? FOR UPDATE]], { v.id, famille })
    if precedents[1] then
        local precedent = relire(precedents[1])
        precedent.autre = precedents[1].demande ~= demande
        return precedent
    end
    local reservation = ligne(sql, [[INSERT INTO gf_reglements (identifier, famille, demande)
        VALUES (?, ?, ?)]], { v.id, famille, demande })
    local numero = tonumber(reservation.insertId)
    if not numero or numero <= 0 then return end
    local resultat, motif = operation(sql, v.id)
    if not resultat then return nil, motif end
    local contenu = json.encode(resultat)
    if type(contenu) ~= 'string' or contenu == '' then error('reçu absent') end
    ligne(sql, 'UPDATE gf_reglements SET resultat = ? WHERE id = ? AND identifier = ?', { contenu, numero, v.id })
    resultat.numero = numero
    return resultat
end

local function actualiser(v, resultat)
    if resultat.armes and #resultat.armes > 0 then
        local ok = pcall(function() exports.gf_inventory:ActualiserCasier(v.id, v.uid, resultat.armes) end)
        if not ok then print('[gf_stats] casier à actualiser au prochain chargement') end
    end
end

-- Le délai ferme la demande UI. Si le COMMIT a déjà eu lieu, le reçu reste
-- disponible. Une ancienne continuation ne peut ni ouvrir ni libérer un autre verrou.
function R.traiter(v, famille, demande, operation, termine)
    if not R.actuelle(v) then return end
    local cle = famille .. '/' .. v.jeton
    if actifs[cle] then return end
    local ticket = {}
    actifs[cle] = ticket
    local function valide()
        return actifs[cle] == ticket and R.actuelle(v)
    end
    SetTimeout(DELAI, function()
        if actifs[cle] ~= ticket then return end
        actifs[cle] = nil
        TriggerEvent('gf_stats:reglementIncertain', v.id, famille)
        if R.actuelle(v) then termine(nil, 'timeout') end
    end)
    CreateThread(function()
        local resultat, motif
        local ok, valideEnBase = pcall(function()
            if not valide() or not exports.gf_db:Pret() then return false end
            return MySQL.startTransaction(function(executer)
                local function sql(texte, params)
                    if not valide() then error('visite terminée') end
                    local reponse = executer(texte, params)
                    if not valide() or type(reponse) ~= 'table' then error('requête interrompue') end
                    return reponse
                end
                -- Le pilote valide tout retour autre que false. Contrôler aussi les exceptions.
                local reussi
                reussi, resultat, motif = pcall(regler, sql, v, famille, demande, operation)
                if not reussi then resultat, motif = nil, 'error' end
                return resultat ~= nil and valide()
            end)
        end)
        if not ok or valideEnBase ~= true then
            if resultat or not motif or motif == 'error' then
                TriggerEvent('gf_stats:reglementIncertain', v.id, famille)
            end
            resultat = nil
        elseif resultat then
            -- Une lecture a pu ne trouver aucun reçu entre le délai et le COMMIT.
            if not valide() then TriggerEvent('gf_stats:reglementIncertain', v.id, famille) end
            actualiser(v, resultat)
        end
        if actifs[cle] ~= ticket then return end
        actifs[cle] = nil
        if R.actuelle(v) then termine(resultat, motif or 'error') end
    end)
end

-- La caisse et la boutique fournissent leur réponse au lobby. Le pass a son
-- propre canal et explique lui-même une demande différente du reçu retrouvé.
function R.envoyer(v, resultat, repondre)
    if not R.actuelle(v) then return end
    if resultat.reprise then
        resultat.donnees.reprise = true
        if resultat.genre == 'boutiqueResult' then
            -- Le solde au moment de la vente peut précéder un don ou un autre mouvement.
            local ok, lignes = pcall(function()
                return MySQL.query.await('SELECT balance FROM gf_coins WHERE identifier = ?', { v.id })
            end)
            if not R.actuelle(v) then return end
            resultat.donnees.balance = ok and lignes and lignes[1] and tonumber(lignes[1].balance) or nil
        end
    end
    local pass = resultat.genre == 'claim' or resultat.genre == 'premium'
    -- Le pass et le lobby partagent le même registre d'acquittement.
    -- Une reprise terminée en retard ne doit plus atteindre le client.
    local ok, accepte = pcall(function()
        return exports.gf_stats:EnregistrerRecu(v.src, v.id, v.jeton, resultat.genre, resultat.numero)
    end)
    if not ok or not accepte or not R.actuelle(v) then return end
    TriggerClientEvent(pass and 'gf_pass:hub' or 'gf_stats:hub', v.src,
        resultat.genre, resultat.donnees, resultat.numero)
    if resultat.autre and repondre and R.actuelle(v) then
        repondre(v.src, 'error',
            'Le reçu précédent a été retrouvé. Relance la nouvelle demande pour la confirmer.')
    end
    return true
end

-- Également utilisé au retour au lobby après une coupure ou un redémarrage.
function R.reprendre(v)
    local ok, recus = pcall(function()
        return MySQL.query.await('SELECT id, resultat FROM gf_reglements WHERE identifier = ?', { v.id })
    end)
    if not ok or type(recus) ~= 'table' or not R.actuelle(v) then return false end
    for _, recu in ipairs(recus) do
        local lisible, resultat = pcall(relire, recu)
        if lisible then
            actualiser(v, resultat)
            R.envoyer(v, resultat)
        else
            print('[gf_stats] reçu conservé en attente de vérification')
        end
    end
    return #recus == 0
end
