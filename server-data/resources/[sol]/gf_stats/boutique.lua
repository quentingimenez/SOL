-- La lecture du catalogue est indicative. Seule la transaction d'achat
-- décide à partir du compte verrouillé et du solde courant en base.
local R = GFReglement
local trop = R.cadence()
local soldes = {}

local DELAI_GARDE_SQL = 10000 -- ms : une requête sans réponse est tenue pour en panne

local function envoyer(src, type, donnees)
    TriggerClientEvent('gf_stats:hub', src, type, donnees)
end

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
        print('[gf_stats] requête boutique impossible')
        terminer(nil, 'panne')
    end
end

GfVisites.auRetrait(function(v)
    local lecture = soldes[v.compte]
    if lecture and lecture.jeton == v.jeton then soldes[v.compte] = nil end
end)

-- Tant qu'un catalogue est demandé, une écriture du même compte
-- impose de relire son solde, même si le donateur a déjà reçu le résultat.
local function invalider(id)
    local lecture = soldes[id]
    if lecture then lecture.invalide = true end
end

AddEventHandler('gf_stats:reglementIncertain', function(id, famille)
    if famille == 'boutique' then invalider(id) end
end)

local function lireSolde(v, suite)
    -- Une vente confirmée tardivement peut avoir modifié le solde. Chaque
    -- consultation relit la base et seule la dernière lecture peut répondre.
    local lecture = { jeton = v.jeton }
    soldes[v.id] = lecture
    requete('scalar', 'SELECT balance FROM gf_coins WHERE identifier = ?', { v.id }, function(valeur, panne)
        if soldes[v.id] ~= lecture or not R.actuelle(v) then return end
        if panne then return suite(nil, true) end
        return suite(tonumber(valeur) or 0)
    end)
end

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

local function envoyerBoutique(src)
    local v = R.visite(src)
    if not v then return end
    lireSolde(v, function(solde, panne)
        if not R.actuelle(v) then return end
        local lecture = soldes[v.id]
        if lecture.invalide then return envoyerBoutique(src) end
        local armes = armesPossedees(src)
        if not R.actuelle(v) then return end
        local vehicules = vehiculesPossedes(src)
        if not R.actuelle(v) or soldes[v.id] ~= lecture then return end
        if lecture.invalide then return envoyerBoutique(src) end
        soldes[v.id] = nil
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

local function acheter(sql, id, pack, contexte)
    local lignes = sql('SELECT balance FROM gf_coins WHERE identifier = ? FOR UPDATE', { id })
    local solde = lignes[1] and tonumber(lignes[1].balance) or 0
    contexte.solde = solde
    local possession = false
    if pack and not pack.soon then
        local arme = pack.kind == 'arme'
        local objet = arme and pack.id or pack.content.model
        local requeteObjet = arme
            and 'SELECT weapon_id FROM gf_player_weapons WHERE identifier = ? AND weapon_id = ? FOR UPDATE'
            or 'SELECT model FROM gf_player_vehicles WHERE identifier = ? AND model = ? FOR UPDATE'
        local deja = sql(requeteObjet, { id, objet })
        possession = deja[1] ~= nil
    end
    local decision = GFEconomie.achat(pack, solde, possession)
    if decision ~= 'ok' then return nil, decision end
    local debit = sql([[UPDATE gf_coins SET balance = balance - ?, spent = spent + ?
        WHERE identifier = ? AND balance >= ?]], { pack.price, pack.price, id, pack.price })
    if debit.affectedRows == 0 then return nil, 'funds' end
    if debit.affectedRows ~= 1 then return nil end
    local armes = {}
    local cle = pack.kind == 'arme' and pack.id or pack.content.model
    local ok, statut = pcall(R.remettre, sql, id, pack.kind, cle, 'boutique', armes)
    if not ok then return nil, 'grant' end
    if statut == 'already' then return nil, 'owned' end
    R.ligne(sql, 'INSERT INTO gf_shop_purchases (identifier, pack_id, price) VALUES (?, ?, ?)',
        { id, pack.id, pack.price })
    return { genre = 'boutiqueResult', armes = armes,
        donnees = { ok = true, id = pack.id, balance = solde - pack.price } }
end

RegisterNetEvent('gf_stats:buyPack', function(packId)
    local src = source
    local v = R.visite(src)
    if not v or trop(src, 'buyPack') then return end
    local demande = type(packId) == 'string' and packId:match('^[%w_%-]+$') and packId:sub(1, 32) or nil
    local pack = demande and #packId <= 32 and GFEconomie.packParId(demande) or nil
    local contexte = {}
    R.traiter(v, 'boutique', demande or '?', function(sql, id)
        return acheter(sql, id, pack, contexte)
    end, function(resultat, motif)
        invalider(v.id)
        if not resultat then
            if motif == 'timeout' or motif == 'error' then
                print('[gf_stats] ALERTE boutique : achat non confirmé, vérification du reçu à la prochaine demande')
                motif, contexte.solde = 'error', nil
            end
            return envoyer(src, 'boutiqueResult', { ok = false, id = demande, reason = motif, balance = contexte.solde })
        end
        local envoye = R.envoyer(v, resultat, envoyer)
        if envoye and not resultat.reprise and pack and R.actuelle(v) then
            local texte = pack.kind == 'arme'
                and ('%s ajoutée à ton casier.'):format(pack.label)
                or ('%s livré dans ton garage.'):format(pack.label)
            exports.gf_core:Notify(src, texte, {
                title = 'Boutique', level = 'success', reason = 'Pack acheté contre des coins',
            })
        end
    end)
end)

-- Les commandes et le panneau reçoivent un UID public. On le traduit une
-- seule fois avant la requête, puis on crédite le compte Cfx capturé.
local function offrir(v, montant, suite)
    if not R.actuelle(v) then return suite(false) end
    requete('execute', [[
        INSERT INTO gf_coins (identifier, balance, earned) VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE balance = balance + VALUES(balance), earned = earned + VALUES(earned)
    ]], { v.id, montant, montant }, function(resultat)
        invalider(v.id)
        if resultat == nil then
            print('[gf_stats] ALERTE don de coins non confirmé')
            return suite(false)
        end
        if R.actuelle(v) then
            pcall(function()
                exports.gf_core:Notify(v.src, ('+%d coins offerts par un administrateur.'):format(montant), {
                    title = 'Coins', level = 'success', reason = 'Offerts par un administrateur',
                })
            end)
            if R.actuelle(v) then envoyerBoutique(v.src) end
        end
        suite(true)
    end)
end

exports('OffrirCoins', function(cibles, montant, suite)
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

RegisterCommand('coins', function(src, args)
    local auteur, v = R.visite(src), R.parUid(args[1])
    local function repondre(texte)
        if src == 0 then print('[gf_stats] ' .. texte)
        elseif R.actuelle(auteur) then exports.gf_core:Notify(src, texte) end
    end
    if src ~= 0 and not exports.gf_core:Peut(src, 'don.coins') then return repondre('Réservé aux administrateurs.') end
    if src ~= 0 and not R.actuelle(auteur) then return end
    if v and not R.actuelle(v) then return end
    local montant = GFEconomie.montantOffert(args[2])
    if not v or not montant then
        return repondre('Usage : coins <UID joueur> <montant> (1 à 1 000 000).')
    end
    local nom = GetPlayerName(v.src) or 'Joueur'
    local tracer = R.tracerDon(src, 'coins', v.src)
    if not R.actuelle(v) or (src ~= 0 and not R.actuelle(auteur)) then return end
    offrir(v, montant, function(ok)
        if not ok then return repondre('Base indisponible.') end
        tracer('montant=' .. montant)
        repondre(('%d coins ajoutés à %s.'):format(montant, nom))
    end)
end, false)
