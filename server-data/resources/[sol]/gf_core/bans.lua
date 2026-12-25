-- =============================================================================
--  gf_core - BANNISSEMENTS (serveur)
--  Un ban empêche la connexion, sauf pour un fondateur (ACE) : il entre, avec une
--  trace sans identifiant. Contrôle dans playerConnecting avec deferrals :
--  ce filtre attend au plus Config.BanDelaiConnexionMs. Seule une admission
--  Cfx confirmée par gf_db permet d'entrer. En cas de panne ou de lenteur,
--  revérification toutes les Config.BanReverificationMs. Comparaison
--  sur license, license2, fivem, discord et steam, jamais sur l'adresse IP.
--  Tables : gf_bans (migration 0014). Règles pures : bans_pur.lua, droits.lua.
-- =============================================================================

GfBans = {}

local COLONNES_IDENTIFIANTS = { license = true, license2 = true, fivem = true, discord = true, steam = true }

local function journal(texte)
    print(('[gf_core] %s'):format(texte))
end

--- Le plus haut de deux rôles (Droits.RANG).
local function plusHaut(a, b)
    if (Droits.RANG[b] or 0) > (Droits.RANG[a] or 0) then return b end
    return a
end

--- Identifiants retenus d'un joueur connecté (types de BansPur seulement).
local function identifiantsDe(src)
    return BansPur.identifiantsBan(GetPlayerIdentifiers(src) or {})
end

--- Nombre ou nil (NULL SQL).
local function nombreOuNil(valeur)
    if valeur == nil then return nil end
    return tonumber(valeur)
end

--- Entier positif ou nil, sans lever d'erreur sur une valeur absente.
local function entierOuNil(valeur)
    local nombre = tonumber(valeur)
    if nombre == nil or nombre % 1 ~= 0 then return nil end
    return math.floor(nombre)
end

--- Texte de fin : date en heure UTC (le serveur ignore le fuseau du joueur), ou « définitive ».
local function finTexte(expireTs)
    if expireTs == nil then return 'définitive' end
    return os.date('!%d/%m/%Y %H:%M UTC', expireTs)
end

--- INSERT avec NULL pour les valeurs absentes : aucun trou dans les paramètres.
local function construireInsert(paires)
    local colonnes, marques, params = {}, {}, {}
    for _, paire in ipairs(paires) do
        colonnes[#colonnes + 1] = paire[1]
        if paire[2] == nil then
            marques[#marques + 1] = 'NULL'
        else
            marques[#marques + 1] = '?'
            params[#params + 1] = paire[2]
        end
    end
    local requete = ('INSERT INTO gf_bans (%s) VALUES (%s)'):format(
        table.concat(colonnes, ', '), table.concat(marques, ', '))
    return requete, params
end

--- Ban actif pour un de ces identifiants. Rend 'ok', ban|nil, ou 'indisponible'
--- (base absente ou erreur). Les valeurs passent en paramètres liés ; seuls les
--- noms de colonnes de la liste blanche entrent dans le SQL.
local function verifierIdentifiants(identifiants)
    if #identifiants == 0 then return 'ok', nil end
    if not GfRoles.baseOK() then return 'indisponible' end
    local conditions, params = {}, {}
    for _, entree in ipairs(identifiants) do
        if not COLONNES_IDENTIFIANTS[entree.type] then return 'ok', nil end
        conditions[#conditions + 1] = entree.type .. ' = ?'
        params[#params + 1] = entree.valeur
    end
    local requete = 'SELECT id, raison, expire_ts, levee_ts FROM gf_bans WHERE levee_ts IS NULL AND (expire_ts IS NULL OR expire_ts > UNIX_TIMESTAMP()) AND ('
        .. table.concat(conditions, ' OR ') .. ') ORDER BY id DESC LIMIT 20'
    local ok, lignes = pcall(function() return MySQL.query.await(requete, params) end)
    if not ok or type(lignes) ~= 'table' then return 'indisponible' end
    local maintenant = os.time()
    for _, ligne in ipairs(lignes or {}) do
        local ban = {
            id = nombreOuNil(ligne.id), raison = ligne.raison,
            expire_ts = nombreOuNil(ligne.expire_ts), levee_ts = nombreOuNil(ligne.levee_ts),
        }
        if BansPur.estActif(ban, maintenant) then return 'ok', ban end
    end
    return 'ok', nil
end
GfBans.verifierIdentifiants = verifierIdentifiants

--- Écrit un ban. Rend ok, message ou ok=false, message.
local function ecrireBan(acteur, role, nomCible, identifiants, dureeTexte, raisonBrute)
    local duree = BansPur.dureeSecondes(dureeTexte, Config.BanDureeMinS, Config.BanDureeMaxS)
    if duree == nil then
        return false, nil, 'Durée invalide : 30m, 2h, 7j ou perm (1 minute à 3650 jours).'
    end
    local maintenant = os.time()
    local expire = duree > 0 and (maintenant + duree) or nil
    local paires = {
        { 'cree_ts', maintenant }, { 'expire_ts', expire },
        { 'raison', BansPur.raisonPropre(raisonBrute) }, { 'nom_joueur', BansPur.tronquer(tostring(nomCible), 64) },
        { 'auteur_nom', GfRoles.nomDe(acteur) }, { 'auteur_role', role },
        { 'auteur_license', GfRoles.compteDe(acteur) },
    }
    for _, entree in ipairs(identifiants) do
        paires[#paires + 1] = { entree.type, entree.valeur }
    end
    local requete, params = construireInsert(paires)
    local ok, id = pcall(function() return MySQL.insert.await(requete, params) end)
    if not ok or not id then
        journal('écriture du ban impossible')
        return false, nil, 'Base indisponible : le ban n’a pas été posé, réessaie.'
    end
    return true, expire, ('Ban posé pour %s (fin : %s).'):format(tostring(nomCible), finTexte(expire))
end

--- Bannit un joueur connecté : écrit le ban puis l'expulse tout de suite.
local function bannir(acteur, cibleBrute, dureeTexte, raison)
    local cible = tonumber(cibleBrute)
    if not cible or cible < 1 or not GetPlayerName(cible) then return false, 'Joueur introuvable.' end
    if cible == acteur then return false, 'Tu ne peux pas te bannir toi-même.' end
    local present, ciblePresente = GfRoles.garde(acteur), GfRoles.garde(cible)
    local roleCible, connu = GfRoles.roleDe(cible)
    local role = GfRoles.roleDe(acteur)
    if not connu or not present() or not ciblePresente() then return false, 'Session expirée.' end
    if not Droits.autorise(role, 'ban') then return false, 'Réservé aux modérateurs.' end
    if not Droits.peutAgirSur(role, roleCible) then
        return false, 'Ce joueur a un rôle égal ou supérieur au tien.'
    end
    local identifiants = identifiantsDe(cible)
    if #identifiants == 0 then return false, 'Identifiant introuvable.' end
    local nom = GetPlayerName(cible)
    local ok, expire, message = ecrireBan(acteur, role, nom, identifiants, dureeTexte, raison)
    if not ok then return false, message end
    if ciblePresente() then DropPlayer(cible, BansPur.messageConnexion(raison, finTexte(expire))) end
    return true, message
end

--- Vrai si `src` possède exactement cet identifiant.
local function possede(src, identifiant)
    for _, autre in ipairs(GetPlayerIdentifiers(src) or {}) do
        if autre == identifiant then return true end
    end
    return false
end

--- Joueur connecté qui possède cet identifiant, ou nil.
local function connecteAvec(identifiant)
    for _, valeur in ipairs(GetPlayers() or {}) do
        local id = tonumber(valeur)
        if id and possede(id, identifiant) then return id end
    end
    return nil
end

--- Bannit un joueur absent, retrouvé par son nom exact dans gf_stats_players.
--- Refusé si le nom est absent ou ambigu, ou si la cible est fondateur.
local function bannirHorsLigne(acteur, nomRecherche, dureeTexte, raison)
    local present = GfRoles.garde(acteur)
    if not GfRoles.peut(acteur, 'ban') then return false, 'Réservé aux modérateurs.' end
    if type(nomRecherche) ~= 'string' or #nomRecherche < 1 or #nomRecherche > 64 then
        return false, 'Nom invalide.'
    end
    if not GfRoles.baseOK() then return false, 'Base indisponible, réessaie dans un instant.' end
    local ok, lignes = pcall(function()
        local numero = nomRecherche:match('^#(%d+)$')
        if numero then
            return MySQL.query.await('SELECT identifier, pseudo FROM gf_annuaire WHERE uid = ?', { tonumber(numero) })
        end
        return MySQL.query.await('SELECT identifier FROM gf_stats_players WHERE display_name = ? LIMIT 2', { nomRecherche })
    end)
    if not ok then return false, 'Base indisponible, réessaie dans un instant.' end
    if #(lignes or {}) == 0 then return false, 'Aucun joueur de ce nom dans la base.' end
    if #lignes > 1 then return false, 'Plusieurs joueurs portent ce nom : bannis-le connecté (par son UID).' end
    -- Un compte non migré peut encore être désigné par sa licence dans l'annuaire.
    local identifiant = lignes[1].identifier
    local identifiants = BansPur.identifiantsBan({ identifiant })
    if #identifiants == 0 then return false, 'Identifiant inconnu pour ce joueur.' end
    if possede(acteur, identifiant) then return false, 'Tu ne peux pas te bannir toi-même.' end
    -- Joueur connecté sous ce nom : le ban garde alors TOUS ses identifiants, et il est expulsé.
    -- Le rang de la cible est le plus haut entre l'identifiant du nom et le joueur connecté
    -- (son identifiant enregistré dans gf_stats_players peut ne pas être sa licence).
    local connecte = connecteAvec(identifiant)
    local ciblePresente = connecte and GfRoles.garde(connecte)
    local roleCible = GfRoles.roleHorsLigne(identifiant)
    if not roleCible then return false, 'Impossible de vérifier le rôle du joueur.' end
    if connecte then
        local roleEnLigne, connu = GfRoles.roleDe(connecte)
        if not connu then return false, 'Impossible de vérifier le rôle du joueur.' end
        roleCible = plusHaut(roleCible, roleEnLigne)
    end
    local role = GfRoles.roleDe(acteur)
    if not present() or (ciblePresente and not ciblePresente()) then return false, 'Session expirée.' end
    if not Droits.autorise(role, 'ban') or not Droits.peutAgirSur(role, roleCible) then
        return false, 'Ce joueur a un rôle égal ou supérieur au tien.'
    end
    local identifiantsBan = identifiants
    if connecte then identifiantsBan = identifiantsDe(connecte) end
    if #identifiantsBan == 0 then return false, 'Identifiant inconnu pour ce joueur.' end
    local reussi, expire, message = ecrireBan(acteur, role, lignes[1].pseudo or nomRecherche, identifiantsBan, dureeTexte, raison)
    if not reussi then return false, message end
    if ciblePresente and ciblePresente() then DropPlayer(connecte, BansPur.messageConnexion(raison, finTexte(expire))) end
    return true, message
end

--- Lève un ban. Modérateur : seulement un ban posé par un modérateur ; admin
--- et fondateur : tout ban. Un ban déjà levé est refusé.
local function debannir(acteur, idBrut)
    local present = GfRoles.garde(acteur)
    if not GfRoles.peut(acteur, 'unban') then return false, 'Réservé aux modérateurs.' end
    local id = entierOuNil(idBrut)
    if not id or id < 1 then return false, 'Numéro de ban invalide.' end
    local ok, ligne = pcall(function()
        return MySQL.single.await('SELECT auteur_role, levee_ts FROM gf_bans WHERE id = ?', { id })
    end)
    if not ok then return false, 'Base indisponible, réessaie dans un instant.' end
    if type(ligne) ~= 'table' then return false, 'Ban introuvable.' end
    if ligne.levee_ts ~= nil then return false, 'Ce ban est déjà levé.' end
    local role = GfRoles.roleDe(acteur)
    if not present() or not Droits.peutDebannir(role, ligne.auteur_role) then
        return false, 'Ce ban a été posé par un rôle que tu ne peux pas lever.'
    end
    local ecrit, nombre = pcall(function()
        return MySQL.update.await(
            'UPDATE gf_bans SET levee_ts = ?, levee_par_nom = ?, levee_par_role = ?, levee_par_license = ? '
            .. 'WHERE id = ? AND levee_ts IS NULL',
            { os.time(), GfRoles.nomDe(acteur), role, GfRoles.compteDe(acteur), id })
    end)
    if not ecrit or nombre ~= 1 then return false, 'Base indisponible, réessaie dans un instant.' end
    return true, 'Ban levé.'
end

--- Page de bans, sans aucun identifiant. Réservé aux helpers et plus.
local function listerBans(acteur, pageBrute)
    local present = GfRoles.garde(acteur)
    if not GfRoles.peut(acteur, 'bans.voir') then return false, 'Réservé aux helpers.' end
    local taille = Config.PageBans
    local page = math.max(1, entierOuNil(pageBrute) or 1)
    local roleActeur = GfRoles.roleDe(acteur)
    local ok, resultat = pcall(function()
        local total = MySQL.scalar.await('SELECT COUNT(*) FROM gf_bans')
        local lignes = MySQL.query.await(
            'SELECT id, cree_ts, expire_ts, levee_ts, raison, nom_joueur, auteur_nom, auteur_role, '
            .. 'levee_par_nom, levee_par_role FROM gf_bans ORDER BY id DESC LIMIT ? OFFSET ?',
            { taille, (page - 1) * taille })
        -- Drapeau par ligne : le rôle de l'acteur peut-il lever ce ban ? (aucun identifiant)
        for _, ligne in ipairs(lignes or {}) do
            ligne.peutLever = ligne.levee_ts == nil and Droits.peutDebannir(roleActeur, ligne.auteur_role) == true
        end
        return { total = tonumber(total) or 0, page = page, taille = taille, lignes = lignes or {} }
    end)
    if not ok then return false, 'Base indisponible, réessaie dans un instant.' end
    if not present() then return false, 'Session expirée.' end
    return true, resultat
end

-- Une attente représente une seule demande d'un compte Cfx. L'adresse
-- provisoire permet seulement de la transférer au contact annoncé par FiveM.
local attentes, admissions = {}, {}
local COMPTE_INDISPONIBLE = 'Vérification du compte Cfx.re indisponible. Réessaie dans un instant.'

local function correspond(demande)
    return GfRoles.compteMoteur(demande.route) == demande.compte
end

local function oublierProvisoire(route)
    for demande in pairs(attentes) do
        if not demande.admise and demande.route == route then attentes[demande] = nil end
    end
end

local function retirerAdmission(route)
    for demande in pairs(admissions) do
        if demande.route == route then admissions[demande] = nil end
    end
end

local function lier(demande)
    local compte, jeton = GfRoles.compteDe(demande.route)
    if compte == demande.compte and jeton then
        if demande.jeton and demande.jeton ~= jeton then
            attentes[demande] = nil
            return
        end
        demande.jeton = jeton
        return jeton
    end
    if compte or (not demande.jeton and GetGameTimer() - demande.debut > Config.BanAttenteTempMaxMs) then
        attentes[demande] = nil
    end
end

local function reverifier(demande)
    local src = demande.route
    if demande.suspendue then return end
    if not demande.admise or not GetPlayerName(src) then
        if GetGameTimer() - demande.debut > Config.BanAttenteTempMaxMs then attentes[demande] = nil end
        return
    end
    local jeton = lier(demande)
    if not jeton or not correspond(demande) then return end
    local present = GfRoles.garde(src)
    local etat, ban = verifierIdentifiants(identifiantsDe(src))
    if etat ~= 'ok' or not attentes[demande] or demande.suspendue or demande.route ~= src
        or demande.jeton ~= jeton or not present() then return end
    attentes[demande] = nil
    if ban and GfRoles.estFondateur(src) then
        journal(('ban n°%d ignoré : fondateur'):format(ban.id))
    elseif ban then
        journal(('expulsion après revérification : %s (ban n°%d)'):format(GetPlayerName(src), ban.id))
        DropPlayer(src, BansPur.messageConnexion(ban.raison, finTexte(ban.expire_ts)))
    end
end

function GfBans.reverifierEnAttente()
    local liste = {}
    for demande in pairs(attentes) do
        if demande.report then liste[#liste + 1] = demande end
    end
    for _, demande in ipairs(liste) do
        if attentes[demande] then reverifier(demande) end
    end
end

AddEventHandler('playerConnecting', function(nom, _, deferrals)
    local src = tonumber(source)
    deferrals.defer()
    if GetResourceState('gf_db') ~= 'started' then
        Wait(0)
        return deferrals.done(COMPTE_INDISPONIBLE)
    end
    oublierProvisoire(src)
    local compte = GfRoles.compteMoteur(src)
    if not compte then
        Wait(0)
        return deferrals.done('Compte Cfx.re introuvable ou invalide. Connecte ton compte Cfx.re à FiveM et réessaie.')
    end
    local demande = { route = src, compte = compte }
    attentes[demande] = true
    local fini = false
    local function valide() return attentes[demande] and correspond(demande) end
    local function conclure(refus, report)
        if fini then return end
        fini = true
        if not valide() then refus = COMPTE_INDISPONIBLE end
        if not refus and report then
            demande.report, demande.debut = true, GetGameTimer()
            journal(('%s : %s admis, revérification ensuite'):format(report, tostring(nom)))
        else
            attentes[demande] = nil
        end
        if refus then deferrals.done(refus) else deferrals.done() end
    end

    SetTimeout(Config.BanDelaiConnexionMs, function()
        conclure(nil, 'contrôle des bans trop lent')
    end)

    CreateThread(function()
        Wait(0)
        if fini then return end
        if not valide() then return conclure(COMPTE_INDISPONIBLE) end
        local etat, ban = verifierIdentifiants(identifiantsDe(src))
        if fini then return end
        if not valide() then return conclure(COMPTE_INDISPONIBLE) end
        if etat == 'indisponible' then return conclure(nil, 'base indisponible') end
        if ban then
            if GfRoles.estFondateur(src) then
                journal(('ban n°%d ignoré : fondateur'):format(ban.id))
                return conclure(nil)
            end
            journal(('accès refusé (ban n°%d) : %s'):format(ban.id, tostring(nom)))
            return conclure(BansPur.messageConnexion(ban.raison, finTexte(ban.expire_ts)))
        end
        conclure(nil)
    end)
end)

AddEventHandler('playerJoining', function(ancienId)
    local ancien, route = tonumber(ancienId), tonumber(source)
    retirerAdmission(route)
    local compte = GfRoles.compteMoteur(route)
    local suivi
    for demande in pairs(attentes) do
        if demande.route == ancien and demande.report and not demande.admise
            and demande.compte == compte then
            suivi = demande
        elseif demande.admise and demande.route == route then
            attentes[demande] = nil
        end
    end
    if suivi then
        suivi.route, suivi.admise = route, true
        lier(suivi)
    end
    -- Le registre a le temps de finir son propre gestionnaire playerJoining.
    local admission = { route = route, compte = compte }
    admissions[admission] = true
    SetTimeout(0, function()
        if not admissions[admission] then return end
        admissions[admission] = nil
        if not GetPlayerName(route) or not correspond(admission) then return end
        local id, jeton = GfRoles.compteDe(route)
        if id ~= compte or not jeton then return DropPlayer(route, COMPTE_INDISPONIBLE) end
        if suivi and attentes[suivi] then lier(suivi) end
    end)
end)

AddEventHandler('gf_db:sessionRouverte', function(route, compte, jeton)
    local id, actuel = GfRoles.compteDe(route)
    if not id or not actuel or id ~= compte or actuel ~= jeton then return end
    for demande in pairs(attentes) do
        if demande.admise and demande.route == route and demande.compte == compte then demande.jeton = jeton end
    end
end)

AddEventHandler('playerDropped', function()
    local route = tonumber(source)
    -- Le contrôle final de playerJoining vérifie la présence au tick
    -- suivant. Seule une nouvelle jonction peut le remplacer entre-temps.
    for demande in pairs(attentes) do
        if demande.route == route and not demande.admise then
            SetTimeout(0, function()
                if attentes[demande] and not demande.admise and not correspond(demande) then
                    attentes[demande] = nil
                end
            end)
        elseif demande.route == route then
            -- Le départ peut concerner un ancien occupant. Geler aussi
            -- la réponse en cours jusqu'à la confirmation du registre.
            demande.suspendue = true
            SetTimeout(0, function()
                if not attentes[demande] then return end
                if GetPlayerName(route) and correspond(demande) then
                    demande.suspendue = nil
                else
                    attentes[demande] = nil
                end
            end)
        end
    end
end)

CreateThread(function()
    while true do
        Wait(Config.BanReverificationMs)
        GfBans.reverifierEnAttente()
    end
end)

GfBans.bannir = bannir
GfBans.bannirHorsLigne = bannirHorsLigne
GfBans.debannir = debannir
GfBans.lister = listerBans

exports('Bannir', bannir)
exports('BannirHorsLigne', bannirHorsLigne)
exports('Debannir', debannir)
exports('ListerBans', listerBans)
