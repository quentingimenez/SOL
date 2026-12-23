-- =============================================================================
--  gf_core - RÔLES ET DROITS (serveur)
--  Peut(src, action) est l'unique décision de droits du dépôt. Ordre : console
--  (src 0) -> fondateur (ACE Config.AdminAce, défini sur la machine hôte) ->
--  rôle en base, relu à chaque appel (un retrait agit tout de suite) -> refus.
--  Base indisponible : aucun rôle en base, le fondateur reste admis. Les rôles
--  en base ne donnent jamais d'ACE. Table des droits : droits.lua.
--  Dépend de : @oxmysql (MySQL.*.await), gf_db (migration 0014_gf_roles_bans).
-- =============================================================================

GfRoles = {}

local ROLE_FONDATEUR = 'fondateur'
local MAX_NOM = 64

--- gf_db démarré et prêt (schéma à jour) : condition pour lire les rôles.
function GfRoles.baseOK()
    local ok, pret = pcall(function()
        return GetResourceState('gf_db') == 'started' and exports.gf_db:Pret() == true
    end)
    return ok and pret == true
end

-- Lecture préalable au registre ou pendant sa réouverture. Elle ne
-- donne aucun droit et ne remplace jamais la vérification d'une visite.
function GfRoles.compteMoteur(route)
    local ok, liste = pcall(GetPlayerIdentifiers, route)
    if not ok or type(liste) ~= 'table' then return end
    local trouve
    for _, valeur in ipairs(liste) do
        if type(valeur) == 'string' and valeur:sub(1, 6) == 'fivem:' then
            if trouve and valeur ~= trouve then return end
            if #valeur > 64 or not valeur:match('^fivem:[1-9]%d*$') then return end
            trouve = valeur
        end
    end
    return trouve
end

--- Le nom de la colonne SQL « license » est historique, sa valeur est le compte Cfx.
function GfRoles.compteDe(src)
    if src == 0 then return end
    local ok, compte, jeton, uid, reaffectee = pcall(function() return exports.gf_db:Session(src) end)
    if ok then return compte, jeton, uid, reaffectee end
end

function GfRoles.uidAffiche(src)
    local _, _, uid = GfRoles.compteDe(src)
    return uid or '?'
end

local function memeSession(src, compte, jeton)
    if not compte or not jeton then return false end
    local ok, visite = pcall(function() return exports.gf_db:MemeSession(src, compte, jeton) end)
    return ok and visite == true
end

function GfRoles.garde(src)
    if src == 0 then return function() return true end end
    local compte, jeton = GfRoles.compteDe(src)
    return function()
        return memeSession(src, compte, jeton)
    end
end

--- Nom affichable (64 caractères au plus), ou un repli.
local function nomDe(src)
    if src == 0 then return 'console' end
    local ok, nom = pcall(GetPlayerName, src)
    if not ok or type(nom) ~= 'string' then return 'Joueur' end
    return BansPur.tronquer(nom, MAX_NOM)
end
GfRoles.nomDe = nomDe

--- Vrai si l'identifiant complet (license:, discord:, steam:...) porte l'ACE du
--- fondateur, connecté ou non (principal `identifier.<identifiant>`). Une erreur du
--- natif compte comme « pas fondateur » : le ban s'applique alors.
local function estFondateurIdentifiant(identifiant)
    if type(identifiant) ~= 'string' or identifiant == '' then return false end
    local ok, ace = pcall(IsPrincipalAceAllowed, 'identifier.' .. identifiant, Config.AdminAce)
    return ok and (ace == true or ace == 1)
end

--- Vrai si le joueur connecté est fondateur : l'ACE du fondateur lui est accordée
--- (IsPlayerAceAllowed), ou l'un de ses identifiants complets porte cette ACE. Une
--- seule définition pour les droits, la hiérarchie, les rôles et les bans.
function GfRoles.estFondateur(src)
    local ok, ace = pcall(IsPlayerAceAllowed, src, Config.AdminAce)
    if ok and (ace == true or ace == 1) then return true end
    for _, identifiant in ipairs(GetPlayerIdentifiers(src) or {}) do
        if estFondateurIdentifiant(identifiant) then return true end
    end
    return false
end

-- Cache court des rôles par compte : une commande ou un événement spammé ne relit
-- pas la base à chaque appel. Une seule lecture SQL en vol par compte : les appels
-- simultanés attendent sa réponse. Une écriture (definirRole) ou un départ invalide
-- l'entrée ; une lecture partie avant l'invalidation ne remet pas l'ancien rôle en
-- cache (VERSION). Une lecture en erreur n'est jamais gardée.
local CACHE = {}      -- [compte] = { role = string|nil, expire = GetGameTimer() }
local EN_VOL = {}     -- [compte] = { promesse = promise } : lecture SQL en cours
local VERSION = {}    -- [compte] = n, incrémenté à chaque invalidation
local visites = GfVisites
local EN_VOL_TOUS = nil -- { promesse = promise } : lecture groupée de la table en cours
local VERSION_TOUS = 0  -- incrémenté à chaque invalidation : une lecture groupée partie avant n'est pas gardée
local MAX_IDS_LISTE = 1024   -- entrées valides traitées par appel (un nombre, pas une valeur d'id)
local MAX_ROUTE = 65535 -- borne des adresses moteur acceptées

local function invalider(license)
    if type(license) ~= 'string' then return end
    CACHE[license] = nil
    EN_VOL[license] = nil
    VERSION[license] = (VERSION[license] or 0) + 1
    EN_VOL_TOUS = nil
    VERSION_TOUS = VERSION_TOUS + 1
end

--- Lecture SQL du rôle : rend lue (bool) et le rôle, ou nil. Une erreur donne lue = false.
local function lireRoleBase(license)
    local ok, ligne = pcall(function()
        return MySQL.single.await('SELECT role FROM gf_admin_roles WHERE license = ?', { license })
    end)
    if not ok then return false, nil end
    if type(ligne) ~= 'table' or not Droits.roleValide(ligne.role) then return true, nil end
    return true, ligne.role
end

--- Rôle stocké pour ce compte, ou nil. Toute erreur ou valeur hors de la liste
--- blanche donne nil : aucun rôle n'est jamais deviné.
local function roleEnBase(license)
    if type(license) ~= 'string' or not GfRoles.baseOK() then return nil end
    local entree = CACHE[license]
    if entree and GetGameTimer() < entree.expire then return entree.role or 'joueur' end
    local encours = EN_VOL[license]
    if encours then return Citizen.Await(encours.promesse) end

    local version = VERSION[license] or 0
    local promesse = promise.new()
    EN_VOL[license] = { promesse = promesse }
    local lue, role = lireRoleBase(license)
    if EN_VOL[license] and EN_VOL[license].promesse == promesse then EN_VOL[license] = nil end
    if lue and (VERSION[license] or 0) == version then
        CACHE[license] = { role = role, expire = GetGameTimer() + Config.RoleCacheMs }
        role = role or 'joueur'
    else
        role = nil
    end
    promesse:resolve(role)
    return role
end

--- Lecture de toute la table gf_admin_roles (l'équipe seulement) : rend lue, table compte -> rôle.
local function lireTousRoles()
    local ok, lignes = pcall(function()
        return MySQL.query.await('SELECT license, role FROM gf_admin_roles', {})
    end)
    if not ok or type(lignes) ~= 'table' then return false, {} end
    local carte = {}
    for _, ligne in ipairs(lignes or {}) do
        if type(ligne.license) == 'string' and Droits.roleValide(ligne.role) then
            carte[ligne.license] = ligne.role
        end
    end
    return true, carte
end

--- Lecture groupée partagée : un seul SELECT en vol, les appels simultanés attendent sa réponse.
local function carteRoles()
    if EN_VOL_TOUS then return Citizen.Await(EN_VOL_TOUS.promesse) end
    local version = VERSION_TOUS
    local promesse = promise.new()
    EN_VOL_TOUS = { promesse = promesse }
    local lue, carte = lireTousRoles()
    if EN_VOL_TOUS and EN_VOL_TOUS.promesse == promesse then EN_VOL_TOUS = nil end
    local lecture = { lue = lue, carte = carte, version = version }
    promesse:resolve(lecture)
    return lecture
end

--- Résout les comptes des routes moteur, en une lecture groupée au plus.
--- Les index transmis à l'appelant ne sont valides que pour le même instantané.
function GfRoles.roles(ids)
    local resultat, a_lire, gardes, traites = {}, {}, {}, 0
    if type(ids) ~= 'table' then return resultat end
    for _, valeur in ipairs(ids) do
        if traites >= MAX_IDS_LISTE then break end
        local id = tonumber(valeur)
        if id and id % 1 == 0 and id >= 1 and id <= MAX_ROUTE then
            traites = traites + 1
            local v = visites.lire(id)
            if not v then
                resultat[id] = 'joueur'
            else
                gardes[id] = v.presente
                local entree = CACHE[v.compte]
                if GfRoles.estFondateur(id) then
                    resultat[id] = ROLE_FONDATEUR
                elseif entree and GetGameTimer() < entree.expire then
                    resultat[id] = entree.role or 'joueur'
                else
                    a_lire[#a_lire + 1] = { id = id, compte = v.compte }
                end
            end
        end
    end
    if #a_lire > 0 then
        local lecture = GfRoles.baseOK() and carteRoles() or { lue = false, carte = {}, version = VERSION_TOUS }
        for _, item in ipairs(a_lire) do
            local role = lecture.lue and lecture.version == VERSION_TOUS and lecture.carte[item.compte] or nil
            resultat[item.id] = role or 'joueur'
            if lecture.lue and lecture.version == VERSION_TOUS then
                CACHE[item.compte] = { role = role, expire = GetGameTimer() + Config.RoleCacheMs }
            end
        end
    end
    for id, present in pairs(gardes) do
        if not present() then resultat[id] = 'joueur' end
    end
    return resultat
end

--- Le second retour distingue une lecture indisponible d'un joueur sans rôle.
--- En particulier, une cible dont le rôle reste inconnu n'est pas sanctionnée.
function GfRoles.roleDe(src)
    if src == 0 then return ROLE_FONDATEUR, true end
    local v = visites.lire(src)
    if not v then return 'joueur', false end
    if GfRoles.estFondateur(src) then return ROLE_FONDATEUR, true end
    local role = roleEnBase(v.compte)
    if not role or not v.presente() then return 'joueur', false end
    return role, true
end

--- Hors ligne, conserver aussi la protection ACE de l'ancienne licence.
function GfRoles.roleHorsLigne(compte)
    if estFondateurIdentifiant(compte) then return ROLE_FONDATEUR end
    if compte:match('^fivem:') then
        local ok, lien = pcall(function()
            return MySQL.single.await('SELECT ancienne_licence FROM gf_comptes WHERE identifier = ?', { compte })
        end)
        if not ok then return end
        if lien and estFondateurIdentifiant(lien.ancienne_licence) then return ROLE_FONDATEUR end
    end
    return roleEnBase(compte)
end

--- Droit d'exécuter `action`. Action inconnue, src absent ou invalide : refus.
--- Si `cible` est donné pour une action ciblant un joueur (Droits.CIBLES) :
--- Droits.peutCibler applique les règles de rang et d'auto-ciblage de l'action.
function GfRoles.peut(src, action, cible)
    if type(action) ~= 'string' or Droits.MINIMUM[action] == nil then return false end
    if src == 0 then return true end
    if type(src) ~= 'number' or src < 1 then return false end
    local v = visites.lire(src)
    if not v then return false end
    local version = VERSION[v.compte]
    local idCible = cible ~= nil and Droits.estCible(action) and tonumber(cible)
    if cible ~= nil and Droits.estCible(action) and (not idCible or not GetPlayerName(idCible)) then return false end
    local ciblePresente = idCible and GfRoles.garde(idCible)
    local role = GfRoles.roleDe(src)
    if not Droits.autorise(role, action) then return false end
    if idCible then
        local roleCible, connu = GfRoles.roleDe(idCible)
        if not connu or not ciblePresente() or not Droits.peutCibler(action, role, roleCible, idCible == src) then return false end
    end
    return v.presente() and VERSION[v.compte] == version
end

--- Donne (ou retire avec 'aucun') un rôle en base. Réservé au fondateur.
--- Rend ok, message. Le fondateur ne reçoit jamais de rôle ; on ne change pas
--- son propre rôle.
function GfRoles.definirRole(acteur, cible, role)
    cible = tonumber(cible)
    if not cible or cible < 1 or not GetPlayerName(cible) then return false, 'Joueur introuvable.' end
    local present = GfRoles.garde(cible)
    if not GfRoles.peut(acteur, 'role') then return false, 'Réservé au fondateur.' end
    if not present() then return false, 'Joueur déconnecté.' end
    if cible == acteur then return false, 'Tu ne peux pas changer ton propre rôle.' end
    local license = GfRoles.compteDe(cible)
    if not license then return false, 'Identifiant introuvable.' end
    if GfRoles.estFondateur(cible) then return false, 'Le fondateur ne reçoit pas de rôle.' end
    if role ~= 'aucun' and not Droits.roleValide(role) then
        return false, 'Rôle inconnu : helper, moderateur, admin ou aucun.'
    end
    if not GfRoles.baseOK() then return false, 'Base indisponible, réessaie dans un instant.' end

    local ok, nombre = pcall(function()
        if role == 'aucun' then
            return MySQL.update.await('DELETE FROM gf_admin_roles WHERE license = ?', { license })
        else
            return MySQL.update.await(
                'INSERT INTO gf_admin_roles (license, role, nom, attribue_ts, attribue_par_nom) VALUES (?, ?, ?, ?, ?) '
                .. 'ON DUPLICATE KEY UPDATE role = VALUES(role), nom = VALUES(nom), '
                .. 'attribue_ts = VALUES(attribue_ts), attribue_par_nom = VALUES(attribue_par_nom)',
                { license, role, nomDe(cible), os.time(), nomDe(acteur) })
        end
    end)
    -- Après l'écriture : toute lecture suivante relit la base (cache et lecture en vol oubliés).
    invalider(license)
    if not ok or type(nombre) ~= 'number' then
        print('[gf_core] écriture du rôle impossible')
        return false, 'Écriture impossible, réessaie.'
    end
    if role == 'aucun' then return true, 'Rôle retiré.' end
    return true, ('Rôle défini : %s.'):format(Droits.libelle(role))
end

-- Un signal tardif du moteur ne doit pas annuler la lecture du nouvel occupant.
visites.auRetrait(function(v) invalider(v.compte) end)
AddEventHandler('playerDropped', function() visites.depart(tonumber(source)) end)

-- Vérifie aussi les cibles hors ligne, y compris les comptes en attente de migration.
exports('PeutAvertir', function(src, compte)
    if type(compte) ~= 'string' or not (compte:match('^fivem:[1-9]%d*$') or compte:match('^license:%x+$')) then
        return false
    end
    local present = GfRoles.garde(src)
    if not GfRoles.baseOK() or compte == GfRoles.compteDe(src) or not GfRoles.peut(src, 'avertir') then return false end
    for _, joueur in ipairs(GetPlayers()) do
        local id = tonumber(joueur)
        if GfRoles.compteDe(id) == compte then return GfRoles.peut(src, 'avertir', id) and present() end
    end
    local role = GfRoles.roleHorsLigne(compte)
    return Droits.peutAgirSur(GfRoles.roleDe(src), role) and present()
end)

exports('Peut', GfRoles.peut)
exports('Role', GfRoles.roleDe)
exports('Roles', GfRoles.roles)
exports('DefinirRole', GfRoles.definirRole)
