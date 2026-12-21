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

--- Premier identifiant `license:` du joueur, ou nil.
function GfRoles.licenseDe(src)
    for _, identifiant in ipairs(GetPlayerIdentifiers(src) or {}) do
        if type(identifiant) == 'string' and identifiant:find('^license:') then return identifiant end
    end
    return nil
end

--- Nom affichable (64 caractères au plus), ou un repli.
local function nomDe(src)
    if src == 0 then return 'console' end
    local ok, nom = pcall(GetPlayerName, src)
    if not ok or type(nom) ~= 'string' then return 'joueur ' .. tostring(src) end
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

-- Cache court des rôles par licence : une commande ou un événement spammé ne relit
-- pas la base à chaque appel. Une seule lecture SQL en vol par licence : les appels
-- simultanés attendent sa réponse. Une écriture (definirRole) ou un départ invalide
-- l'entrée ; une lecture partie avant l'invalidation ne remet pas l'ancien rôle en
-- cache (VERSION). Une lecture en erreur n'est jamais gardée.
local CACHE = {}      -- [licence] = { role = string|nil, expire = GetGameTimer() }
local EN_VOL = {}     -- [licence] = { promesse = promise } : lecture SQL en cours
local VERSION = {}    -- [licence] = n, incrémenté à chaque invalidation
local ID_LICENCE = {} -- [src] = licence, pour purger au départ du joueur
local EN_VOL_TOUS = nil -- { promesse = promise } : lecture groupée de la table en cours
local VERSION_TOUS = 0  -- incrémenté à chaque invalidation : une lecture groupée partie avant n'est pas gardée
local MAX_IDS_LISTE = 1024   -- entrées valides traitées par appel (un nombre, pas une valeur d'id)
local MAX_ID_SESSION = 65535 -- valeur maximale d'un identifiant de session (FXServer ne les réutilise pas)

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

--- Rôle stocké pour cette licence, ou nil. Toute erreur ou valeur hors de la liste
--- blanche donne nil : aucun rôle n'est jamais deviné.
local function roleEnBase(license)
    if type(license) ~= 'string' or not GfRoles.baseOK() then return nil end
    local entree = CACHE[license]
    if entree and GetGameTimer() < entree.expire then return entree.role end
    local encours = EN_VOL[license]
    if encours then return Citizen.Await(encours.promesse) end

    local version = VERSION[license] or 0
    local promesse = promise.new()
    EN_VOL[license] = { promesse = promesse }
    local lue, role = lireRoleBase(license)
    if EN_VOL[license] and EN_VOL[license].promesse == promesse then EN_VOL[license] = nil end
    if lue and (VERSION[license] or 0) == version then
        CACHE[license] = { role = role, expire = GetGameTimer() + Config.RoleCacheMs }
    end
    promesse:resolve(role)
    return role
end

--- Lecture de toute la table gf_admin_roles (l'équipe seulement) : rend lue, table licence -> rôle.
local function lireTousRoles()
    local ok, lignes = pcall(function()
        return MySQL.query.await('SELECT license, role FROM gf_admin_roles', {})
    end)
    if not ok then return false, {} end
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

--- Rôles d'une liste d'identifiants de session : { [id] = rôle }. Entrées : entiers de 1 à
--- 65535 (identifiants de session) ; le reste est ignoré, 1024 entrées valides au plus sont traitées par appel. Le fondateur est reconnu par ACE
--- (sans lecture) ; les licences en cache sont servies sans lecture ; les autres partent dans
--- UNE lecture groupée au plus. Base absente ou en erreur : 'joueur', rien n'est gardé.
function GfRoles.roles(ids)
    local resultat, a_lire, traites = {}, {}, 0
    if type(ids) ~= 'table' then return resultat end
    for _, valeur in ipairs(ids) do
        if traites >= MAX_IDS_LISTE then break end
        local id = tonumber(valeur)
        if id and id % 1 == 0 and id >= 1 and id <= MAX_ID_SESSION then
            traites = traites + 1
            if GfRoles.estFondateur(id) then
                resultat[id] = ROLE_FONDATEUR
            else
                local licence = GfRoles.licenseDe(id)
                if not licence then
                    resultat[id] = 'joueur'
                else
                    ID_LICENCE[id] = licence
                    local entree = CACHE[licence]
                    if entree and GetGameTimer() < entree.expire then
                        resultat[id] = entree.role or 'joueur'
                    else
                        a_lire[#a_lire + 1] = { id = id, licence = licence }
                    end
                end
            end
        end
    end
    if #a_lire > 0 then
        local lecture = GfRoles.baseOK() and carteRoles() or { lue = false, carte = {}, version = VERSION_TOUS }
        for _, item in ipairs(a_lire) do
            local role = lecture.lue and lecture.carte[item.licence] or nil
            resultat[item.id] = role or 'joueur'
            if lecture.lue and lecture.version == VERSION_TOUS then
                CACHE[item.licence] = { role = role, expire = GetGameTimer() + Config.RoleCacheMs }
            end
        end
    end
    return resultat
end

--- Rôle effectif d'un joueur connecté : 'fondateur', rôle en base, ou 'joueur'.
function GfRoles.roleDe(src)
    if src == 0 or GfRoles.estFondateur(src) then return ROLE_FONDATEUR end
    local licence = GfRoles.licenseDe(src)
    if licence then ID_LICENCE[src] = licence end
    return roleEnBase(licence) or 'joueur'
end

--- Rôle effectif d'un identifiant complet (joueur connecté ou non) : fondateur si
--- l'ACE lui est accordée, sinon rôle en base, sinon 'joueur'.
function GfRoles.roleDeLicence(license)
    if estFondateurIdentifiant(license) then return ROLE_FONDATEUR end
    return roleEnBase(license) or 'joueur'
end

--- Droit d'exécuter `action`. Action inconnue, src absent ou invalide : refus.
--- Si `cible` est donné pour une action ciblant un joueur (Droits.CIBLES) :
--- refus de l'auto-ciblage, et refus si le rôle de la cible est égal ou supérieur.
function GfRoles.peut(src, action, cible)
    if type(action) ~= 'string' or Droits.MINIMUM[action] == nil then return false end
    if src == 0 then return true end
    if type(src) ~= 'number' or src < 1 then return false end
    local role = GfRoles.roleDe(src)
    if not Droits.autorise(role, action) then return false end
    if cible ~= nil and Droits.estCible(action) then
        local idCible = tonumber(cible)
        if not idCible or not GetPlayerName(idCible) then return false end
        if not Droits.peutCibler(action, role, GfRoles.roleDe(idCible), idCible == src) then return false end
    end
    return true
end

--- Donne (ou retire avec 'aucun') un rôle en base. Réservé au fondateur.
--- Rend ok, message. Le fondateur ne reçoit jamais de rôle ; on ne change pas
--- son propre rôle.
function GfRoles.definirRole(acteur, cible, role)
    if not GfRoles.peut(acteur, 'role') then return false, 'Réservé au fondateur.' end
    cible = tonumber(cible)
    if not cible or cible < 1 or not GetPlayerName(cible) then return false, 'Joueur introuvable.' end
    if cible == acteur then return false, 'Tu ne peux pas changer ton propre rôle.' end
    local license = GfRoles.licenseDe(cible)
    if not license then return false, 'Identifiant introuvable.' end
    if GfRoles.estFondateur(cible) then return false, 'Le fondateur ne reçoit pas de rôle.' end
    if role ~= 'aucun' and not Droits.roleValide(role) then
        return false, 'Rôle inconnu : helper, moderateur, admin ou aucun.'
    end
    if not GfRoles.baseOK() then return false, 'Base indisponible, réessaie dans un instant.' end

    local ok, erreur = pcall(function()
        if role == 'aucun' then
            MySQL.update.await('DELETE FROM gf_admin_roles WHERE license = ?', { license })
        else
            MySQL.update.await(
                'INSERT INTO gf_admin_roles (license, role, nom, attribue_ts, attribue_par_nom) VALUES (?, ?, ?, ?, ?) '
                .. 'ON DUPLICATE KEY UPDATE role = VALUES(role), nom = VALUES(nom), '
                .. 'attribue_ts = VALUES(attribue_ts), attribue_par_nom = VALUES(attribue_par_nom)',
                { license, role, nomDe(cible), os.time(), nomDe(acteur) })
        end
    end)
    -- Après l'écriture : toute lecture suivante relit la base (cache et lecture en vol oubliés).
    invalider(license)
    if not ok then
        print(('[gf_core] écriture du rôle impossible : %s'):format(tostring(erreur)))
        return false, 'Écriture impossible, réessaie.'
    end
    if role == 'aucun' then return true, 'Rôle retiré.' end
    return true, ('Rôle défini : %s.'):format(Droits.libelle(role))
end

-- Départ du joueur : son rôle en cache est oublié ; le prochain appel relit la base.
AddEventHandler('playerDropped', function()
    local src = source
    invalider(ID_LICENCE[src])
    ID_LICENCE[src] = nil
end)

-- Vérifie aussi les cibles hors ligne. Une licence ne quitte jamais le serveur.
exports('PeutAvertir', function(src, licence)
    if type(licence) ~= 'string' or not licence:match('^license:%x+$') then return false end
    if not GfRoles.baseOK() or licence == GfRoles.licenseDe(src) or not GfRoles.peut(src, 'avertir') then return false end
    for _, joueur in ipairs(GetPlayers()) do
        local id = tonumber(joueur)
        if GfRoles.licenseDe(id) == licence then return GfRoles.peut(src, 'avertir', id) end
    end
    return Droits.peutAgirSur(GfRoles.roleDe(src), GfRoles.roleDeLicence(licence))
end)

exports('Peut', GfRoles.peut)
exports('Role', GfRoles.roleDe)
exports('Roles', GfRoles.roles)
exports('DefinirRole', GfRoles.definirRole)
