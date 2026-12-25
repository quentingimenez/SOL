-- XP et récompenses du pass de combat. Les achats et les remises passent
-- par le même règlement transactionnel que la boutique et les caisses.
local R = GFReglement
local trop = R.cadence()

local PISTES = { 'free', 'premium' }
local function attendreSchema()
    local limite = GetGameTimer() + 60000
    while true do
        local ok, pret = pcall(function() return exports.gf_db:Pret() end)
        if ok and pret then return true end
        if GetGameTimer() >= limite then
            print('[gf_pass] schéma gf_db non prêt après 60 s : accès en attente')
            return false
        end
        Wait(500)
    end
end

local function requete(methode, sql, params, suite)
    local repondu = false
    local function une_fois(resultat, panne)
        if repondu then return end
        repondu = true
        suite(resultat, panne)
    end
    SetTimeout(10000, function() une_fois(nil, true) end)
    local ok = pcall(function()
        exports.oxmysql[methode](exports.oxmysql, sql, params, une_fois)
    end)
    if ok then return end
    if repondu then
        print('[gf_pass] erreur après réponse')
        return
    end
    print('[gf_pass] requête impossible')
    une_fois(nil, true)
end

local function journalRefus(refus, cause, src)
    local nom = GetPlayerName(src)
    print(('[gf_pass] %s : %s%s'):format(refus, cause, nom and ' (' .. nom .. ')' or ''))
end

local function reponseErreur(src, message)
    TriggerClientEvent('gf_pass:hub', src, 'error', { message = message })
end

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

local SQL_PREMIUM_CREER = [[
INSERT IGNORE INTO gf_pass_progress (identifier, season_id, xp, premium) VALUES (?, ?, 0, 0)
]]

-- Réservation de la piste premium AVANT le débit : affectedRows = 1 seulement si elle était à 0.
local SQL_PREMIUM_RESERVER = [[
UPDATE gf_pass_progress SET premium = 1
WHERE identifier = ? AND season_id = ? AND premium = 0
]]

AddEventHandler('gf:modeKill', function(data)
    if type(data) ~= 'table' or data.forced then return end
    if data.mode ~= 'redzone' and data.mode ~= 'attack' then return end
    local tueur = GfParticipants.tueur(data)
    if not tueur then return end
    local saison = GFPass.saison(os.time())
    if saison == nil then return end

    requete('insert', SQL_UPSERT_XP, { tueur.compte, saison.id, GFPass.xp('kill') }, function() end)
end)

-- Fin de match : 100 XP aux vainqueurs, 25 XP aux autres. Un match solo
-- n'écrit rien ; les participants sans identifiant sont sautés sans journal.
AddEventHandler('gf:matchEnded', function(data)
    if type(data) ~= 'table' or data.forced then return end
    if data.mode ~= 'redzone' and data.mode ~= 'attack' then return end
    local participants, effectif = GfParticipants.liste(data.participants)
    if effectif < 2 then return end

    local saison = GFPass.saison(os.time())
    if saison == nil then return end

    for _, p in ipairs(participants) do
        local gain = GFPass.xp(p.won == true and 'win' or 'played')
        requete('insert', SQL_UPSERT_XP, { p.compte, saison.id, gain }, function() end)
    end
end)

-- Une consultation plus récente ou un règlement confirmé invalide les
-- réponses encore en vol, y compris au sein d'une même visite.
local lectures = {}
RegisterNetEvent('gf_pass:pass', function()
    local src = source
    local v = R.visite(src)
    local id = v and v.id
    if id == nil then
        journalRefus('consultation refusée', 'joueur sans identifiant', src)
        reponseErreur(src, 'Pass indisponible.')
        return
    end

    if trop(src, 'pass') then return end
    local saison = GFPass.saison(os.time())
    if saison == nil then
        journalRefus('consultation refusée', 'saison indisponible', src)
        reponseErreur(src, 'Pass indisponible.')
        return
    end

    lectures[id] = v
    requete('single', SQL_PROGRESSION, { id, saison.id }, function(ligne, panne)
        if lectures[id] ~= v then return end
        lectures[id] = nil
        if not R.actuelle(v) then return end
        if panne then
            journalRefus('consultation refusée', 'lecture impossible : base indisponible', src)
            reponseErreur(src, 'Pass indisponible.')
            return
        end
        local xp = ligne and tonumber(ligne.xp) or 0
        local premium = ligne ~= nil and ligne.premium == 1
        lectures[id] = v
        requete('execute', SQL_GRANTS, { id, saison.id }, function(lignes)
            if lectures[id] ~= v then return end
            lectures[id] = nil
            if not R.actuelle(v) then return end
            if type(lignes) ~= 'table' then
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

local function progression(sql, id, saison)
    local ligne = sql(SQL_PROGRESSION .. ' FOR UPDATE', { id, saison.id })[1]
    return { xp = ligne and tonumber(ligne.xp) or 0, premium = ligne ~= nil and ligne.premium == 1, pris = {} }
end

local function reclamer(sql, id, saison, level, track)
    local joueur = progression(sql, id, saison)
    local lignes = sql(SQL_GRANTS .. ' FOR UPDATE', { id, saison.id })
    for _, g in ipairs(lignes) do joueur.pris[g.level .. ':' .. g.track] = true end
    if not GFPass.recuperable(joueur, level, track) then
        return nil, 'palier non atteint, piste verrouillée ou déjà prise'
    end
    local r = GFPass.recompense(level, track)
    if not r then return nil, 'récompense inconnue' end
    local reservation = sql(SQL_RESERVER, { id, saison.id, level, track, r.id })
    if reservation.affectedRows ~= 1 then return nil, 'récompense déjà réservée' end
    local armes, statut = {}, nil
    if r.kind == 'trefles' then
        if not math.tointeger(r.qty) or r.qty < 1 or r.qty > 1000000 then return nil, 'montant invalide' end
        local credit = sql([[INSERT INTO gf_trefles (identifier, balance, earned) VALUES (?, ?, ?)
            ON DUPLICATE KEY UPDATE balance = balance + VALUES(balance), earned = earned + VALUES(earned)]],
            { id, r.qty, r.qty })
        if not credit.affectedRows or credit.affectedRows < 1 then return nil, 'remise impossible' end
    else
        local ok
        ok, statut = pcall(R.remettre, sql, id, r.kind, r.id, 'pass', armes)
        if not ok then return nil, 'remise impossible' end
    end
    if os.time() >= saison.fin then return nil, 'saison indisponible' end
    return {
        genre = 'claim', armes = armes, montant = r.kind == 'trefles' and r.qty or nil, deja = statut == 'already',
        donnees = { ok = true, season = saison.id, level = level, track = track, kind = r.kind, label = r.label },
    }
end

local function acheter(sql, id, saison)
    local joueur = progression(sql, id, saison)
    if not GFPass.achatPremiumPossible(joueur) then return nil, 'piste premium déjà acquise' end
    sql(SQL_PREMIUM_CREER, { id, saison.id })
    local reserve = sql(SQL_PREMIUM_RESERVER, { id, saison.id })
    if reserve.affectedRows ~= 1 then return nil, 'piste premium déjà réservée' end
    local prix = Config.Pass.Premium.prix
    if not math.tointeger(prix) or prix <= 0 or prix > 1000000 then return nil, 'montant invalide' end
    local paiement = sql([[UPDATE gf_trefles SET balance = balance - ?, spent = spent + ?
        WHERE identifier = ? AND balance >= ?]], { prix, prix, id, prix })
    if paiement.affectedRows == 0 then return nil, 'solde insuffisant' end
    if paiement.affectedRows ~= 1 then return nil end
    if os.time() >= saison.fin then return nil, 'saison indisponible' end
    return { genre = 'premium', montant = -prix, donnees = { ok = true, season = saison.id } }
end

local messages = {
    ['solde insuffisant'] = 'Pas assez de trèfles.',
    ['piste premium déjà acquise'] = 'Piste premium déjà acquise.',
    ['piste premium déjà réservée'] = 'Piste premium déjà acquise.',
    ['remise impossible'] = 'Remise impossible.',
    timeout = 'Demande expirée, réessaie.',
}

local function regler(src, reclamation, level, track)
    local v = R.visite(src)
    if v and trop(src, reclamation and 'claim' or 'premium') then return end
    local refus = reclamation and 'réclamation refusée' or 'achat refusé'
    local indisponible = reclamation and 'Récompense indisponible.' or 'Achat indisponible.'
    local saison = GFPass.saison(os.time())
    if not v or not saison then
        journalRefus(refus, not v and 'joueur sans identifiant' or 'saison indisponible', src)
        return reponseErreur(src, indisponible)
    end
    if reclamation then
        level = math.tointeger(tonumber(level))
        if not level or level < 1 or level > GFPass.totalNiveaux() or (track ~= 'free' and track ~= 'premium') then
            journalRefus(refus, 'paramètres invalides', src)
            return reponseErreur(src, indisponible)
        end
    end
    local demande = saison.id .. '/' .. (reclamation and (level .. '/' .. track) or 'premium')
    R.traiter(v, 'pass', demande, function(sql, id)
        if reclamation then return reclamer(sql, id, saison, level, track) end
        return acheter(sql, id, saison)
    end, function(resultat, motif)
        if not resultat then
            journalRefus(refus, motif == 'error' and 'base indisponible' or motif, src)
            return reponseErreur(src, messages[motif] or indisponible)
        end
        lectures[v.id] = nil
        if resultat.deja then print('[gf_pass] récompense déjà possédée') end
        local envoye = R.envoyer(v, resultat)
        if envoye and resultat.autre and R.actuelle(v) then
            reponseErreur(src, 'Demande précédente retrouvée. Réessaie pour cette opération.')
        end
        if resultat.montant and R.actuelle(v) then
            TriggerEvent('gf_stats:soldeModifie', src, v.id, v.jeton)
            if envoye and not resultat.reprise and R.actuelle(v) then
                local raison = resultat.montant > 0 and 'pass de combat' or 'pass premium'
                exports.gf_core:Notify(src, ('%+d trèfles · %s'):format(resultat.montant, raison),
                    { title = 'Trèfles', level = 'success', reason = raison,
                      clovers = resultat.montant > 0 and resultat.montant or nil })
            end
        end
    end)
end

RegisterNetEvent('gf_pass:claim', function(level, track) regler(source, true, level, track) end)
RegisterNetEvent('gf_pass:buyPremium', function() regler(source, false) end)

CreateThread(function() attendreSchema() end)
