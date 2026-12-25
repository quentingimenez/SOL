-- =============================================================================
--  Tests T2 des rôles (gf_core/roles.lua) chargés dans un bac à sable Lua :
--  Peut(), Role() et DefinirRole() avec de vrais fichiers, face à un monde
--  simulé (joueurs, ACE du fondateur, table gf_admin_roles, base absente ou en
--  erreur). Couvre l'élévation : rôle forgé, rôle retiré en cours de session,
--  cible supérieure, auto-ciblage, base absente, injection SQL, valeurs absurdes.
--  Lancement (depuis la racine du dépôt) : lua tests/lua/roles_peut_test.lua
-- =============================================================================

local function racineDuDepot()
    local surcharge = os.getenv('GF_ROOT')
    if surcharge and surcharge ~= '' then return surcharge end
    local info = debug.getinfo(1, 'S')
    local chemin = info and info.source and info.source:sub(1, 1) == '@' and info.source:sub(2) or ''
    chemin = chemin:gsub('\\', '/')
    if chemin ~= '' and chemin:sub(1, 1) ~= '/' and not chemin:match('^%a:/') then chemin = './' .. chemin end
    local prefixe = chemin:match('^(.*)/tests/lua/roles_peut_test%.lua$')
    if prefixe and prefixe ~= '' then return prefixe end
    return '.'
end

local GF = racineDuDepot() .. '/server-data/resources/[sol]/gf_core/'

local monde   -- monde simulé : déclaré avant verifier, réinitialisé plus bas
local reussis, echecs = 0, 0
local function verifier(nom, fonction)
    -- Horloge avancée à chaque test : le cache des rôles expire entre deux tests.
    monde.temps = monde.temps + 60000
    local ok, erreur = pcall(fonction)
    if ok then
        reussis = reussis + 1
        print('ok      ' .. nom)
    else
        echecs = echecs + 1
        print('ECHEC   ' .. nom .. '\n        ' .. tostring(erreur))
    end
end
local function egal(attendu, obtenu, message)
    if attendu ~= obtenu then
        error(('%s : attendu %s, obtenu %s'):format(message, tostring(attendu), tostring(obtenu)), 2)
    end
end

-- Monde simulé. Joueurs : 1 fondateur (ACE), 2 helper, 3 moderateur, 4 admin,
-- 5 joueur simple, 6 autre fondateur (ACE). Rôles en base par licence.
local function reinitialiser()
    -- Horloge croissante : le cache de rôles vit dans le module, d'un test à l'autre.
    local temps = monde and monde.temps or 0
    monde = {
        temps = temps + 60000,
        identifiants = {
            [1] = { 'fivem:1', 'license:L1' }, [2] = { 'license:L2', 'ip:10.0.0.2' },
            [3] = { 'license:L3' }, [4] = { 'license:L4' }, [5] = { 'license:L5' },
            [6] = { 'license:L6' },
        },
        noms = { [1] = 'Fondateur', [2] = 'Helper', [3] = 'Modo', [4] = 'Admin', [5] = 'Joueur', [6] = 'Fondateur2' },
        aces = { [1] = true, [6] = true },
        principaux = {},
        roles = { ['fivem:100002'] = 'helper', ['fivem:100003'] = 'moderateur', ['fivem:100004'] = 'admin' },
        dbPrete = true,
        dbErreur = false,
        requetes = {},
        provided = {},
    }
end

local env = setmetatable({}, { __index = _G })
env.print = function() end
env.GetPlayerIdentifiers = function(src) return monde.identifiants[src] or {} end
env.GetPlayerName = function(src) return monde.noms[src] end
env.IsPlayerAceAllowed = function(src) return monde.aces[src] end
env.IsPrincipalAceAllowed = function(principal) return monde.principaux[principal] == true end
env.GetResourceState = function() return 'started' end
env.GetGameTimer = function() return monde.temps end
env.AddEventHandler = function() end
-- Promesse synchrone : les lectures de ces tests répondent tout de suite.
env.promise = { new = function() return { resolve = function() end } end }
env.Citizen = { Await = function() error('attente inattendue dans un test synchrone') end }
env.exports = setmetatable({}, {
    __call = function(_, nom, fn) monde.provided[nom] = fn end,
    __index = function(_, nom)
        if nom == 'gf_db' then
            if monde.arret then error('gf_db arrêté') end
            return dofile('tests/lua/lib/comptes.lua')({ Pret = function() return monde.dbPrete end }, function(src)
                if monde.absent == src then return end
                for _, identifiant in ipairs(monde.identifiants[src] or {}) do
                    if identifiant:match('^fivem:%d+$') then return identifiant, monde.jeton end
                end
                return 'fivem:' .. (100000 + src), monde.jeton
            end)
        end
        return nil
    end,
})
env.MySQL = {
    single = {
        await = function(sql, params)
            monde.requetes[#monde.requetes + 1] = { sql = sql, params = params }
            if monde.dbErreur then error('oxmysql : connexion perdue') end
            local role = monde.roles[params[1]]
            if role == nil then return nil end
            return { role = role }
        end,
    },
    update = {
        await = function(sql, params)
            monde.requetes[#monde.requetes + 1] = { sql = sql, params = params }
            if monde.dbErreur then error('oxmysql : connexion perdue') end
            -- L'écriture est visible par les lectures suivantes, comme en base.
            if sql:find('INSERT INTO gf_admin_roles', 1, true) then monde.roles[params[1]] = params[2] end
            if sql:find('DELETE FROM gf_admin_roles', 1, true) then monde.roles[params[1]] = nil end
            return 1
        end,
    },
}

reinitialiser()
assert(loadfile(racineDuDepot() .. '/server-data/resources/[sol]/gf_db/visites.lua', 't', env))()
for _, fichier in ipairs({ 'config.lua', 'config_serveur.lua', 'droits.lua', 'bans_pur.lua', 'roles.lua' }) do
    assert(loadfile(GF .. fichier, 't', env))()
end
local function peut(...) return monde.provided.Peut(...) end
local function role(...) return monde.provided.Role(...) end
local function definir(...) return monde.provided.DefinirRole(...) end
local function derniereRequete() return monde.requetes[#monde.requetes] end
-- Écritures seulement : les lectures de rôle passent aussi par la base simulée.
local function ecritures()
    local n = 0
    for _, r in ipairs(monde.requetes) do
        if r.sql:match('^%s*INSERT') or r.sql:match('^%s*UPDATE') or r.sql:match('^%s*DELETE') then n = n + 1 end
    end
    return n
end

verifier('fondateur (ACE) : tous les droits connus, sans rôle en base', function()
    egal(true, peut(1, 'role'), 'role')
    egal(true, peut(1, 'journal.effacer'), 'effacement du journal')
    egal(true, peut(1, 'don.arme'), 'don d’arme')
    egal('fondateur', role(1), 'Role(1)')
end)

verifier('ACE rendu en natif BOOL 1 : vrai pour le fondateur ; faux pour les autres', function()
    monde.aces[1] = 1
    egal(true, peut(1, 'role'), 'ACE 1')
    monde.aces[1] = 0
    egal(false, peut(1, 'role'), 'ACE 0 : plus fondateur')
    monde.aces[1] = true
end)

verifier('matrice rôles en base : helper, moderateur, admin, joueur', function()
    local attendus = {
        { 2, 'panneau', true }, { 2, 'bans.voir', true }, { 2, 'journal.voir', true },
        { 2, 'kick', false }, { 2, 'ban', false }, { 2, 'partie', false }, { 2, 'role', false },
        { 3, 'panneau', true }, { 3, 'kick', true }, { 3, 'ban', true }, { 3, 'unban', true },
        { 3, 'unban.tout', false }, { 3, 'spectate', true }, { 3, 'mp', true }, { 3, 'partie', false },
        { 3, 'resetchar', false }, { 3, 'don.arme', false }, { 3, 'role', false },
        { 4, 'kick', true }, { 4, 'unban.tout', true }, { 4, 'partie', false }, { 4, 'resetchar', true },
        { 4, 'don.arme', false }, { 4, 'role', false }, { 4, 'journal.effacer', false }, { 4, 'maps.editer', false },
        { 5, 'panneau', false }, { 5, 'kick', false },
    }
    for _, c in ipairs(attendus) do
        egal(c[3], peut(c[1], c[2]), ('Peut(%d, %s)'):format(c[1], c[2]))
    end
end)

verifier('rôle retiré en cours de session : effet immédiat (relecture à chaque appel)', function()
    egal(true, peut(3, 'kick'), 'modérateur avant le retrait')
    egal(true, definir(1, 3, 'aucun'), 'retrait par DefinirRole')
    egal(false, peut(3, 'kick'), 'modérateur après le retrait')
    definir(1, 3, 'moderateur')
end)

verifier('base absente : aucun rôle en base, le fondateur reste admis', function()
    monde.dbPrete = false
    egal(false, peut(3, 'kick'), 'modérateur sans base')
    egal(true, peut(1, 'role'), 'fondateur sans base')
    monde.dbPrete = true
end)

verifier('base en erreur : aucun rôle, pas d’erreur remontée, fondateur admis', function()
    monde.dbErreur = true
    local ok, resultat = pcall(peut, 3, 'kick')
    egal(true, ok, 'Peut ne lève pas d’erreur')
    egal(false, resultat, 'modérateur sans base en erreur')
    egal(true, peut(1, 'role'), 'fondateur avec base en erreur')
    monde.dbErreur = false
end)

verifier('rôle invalide en base (fondateur, valeur absurde) : traité comme joueur', function()
    for _, valeur in ipairs({ 'fondateur', 'superadmin', 'admin; DROP TABLE gf_bans', '' }) do
        monde.roles['fivem:100005'] = valeur
        egal(false, peut(5, 'panneau'), 'rôle forgé « ' .. valeur .. ' »')
        egal('joueur', role(5), 'Role(5) pour « ' .. valeur .. ' »')
    end
    monde.roles['fivem:100005'] = nil
end)

verifier('licence arbitraire inutilisable et compte Cfx passé en paramètre lié', function()
    local piege = "license:x' OR '1'='1"
    monde.identifiants[5] = { piege }
    monde.roles[piege] = 'admin'
    monde.temps = monde.temps + 6000
    egal(false, peut(5, 'resetchar'), 'aucun droit par la licence')
    local requete = derniereRequete()
    egal(false, requete.sql:find("OR '1'", 1, true) ~= nil, 'texte SQL sans la valeur')
    egal('fivem:100005', requete.params[1], 'valeur passée en paramètre lié')
    monde.identifiants[5] = { 'license:L5' }
    monde.roles[piege] = nil
end)

verifier('sans visite Cfx, pas de permission ni d’attribution par le fondateur', function()
    monde.absent = 3
    egal(false, peut(3, 'kick'), 'refus même si le rôle est en cache')
    egal(false, definir(1, 3, 'admin'), 'pas de compte secondaire attaché à la licence')
    monde.absent = nil
end)

verifier('action inconnue ou mal écrite : refus, même pour le fondateur', function()
    for _, action in ipairs({ 'inconnue', '', 'Panneau', 'kick ', 'console' }) do
        egal(false, peut(1, action), ('fondateur, action %q'):format(action))
    end
end)

verifier('auto-ciblage : refusé pour une action ciblant un joueur, même fondateur', function()
    egal(false, peut(1, 'kick', 1), 'fondateur se cible')
    egal(false, peut(3, 'mp', 3), 'modérateur se cible')
    egal(true, peut(3, 'kick'), 'sans cible, l’action seule est permise')
end)

verifier('screen entre fondateurs connectés', function()
    egal(true, peut(1, 'screen', 6), 'premier vers second')
    egal(true, peut(6, 'screen', 1), 'second vers premier')
    egal(false, peut(1, 'screen', 1), 'propre écran')
    egal(false, peut(4, 'screen', 1), 'admin sur fondateur')
    egal(true, peut(4, 'screen', 3), 'admin sur modérateur')
end)

verifier('kick : jamais sur un rôle égal ou supérieur, un fondateur ne se fait pas expulser', function()
    egal(true, peut(3, 'kick', 2), 'modérateur sur helper')
    egal(false, peut(3, 'kick', 4), 'modérateur sur admin')
    egal(false, peut(3, 'kick', 3), 'modérateur sur modérateur (soi-même déjà couvert)')
    egal(true, peut(4, 'kick', 3), 'admin sur modérateur')
    egal(false, peut(4, 'kick', 1), 'admin sur fondateur')
    egal(false, peut(1, 'kick', 6), 'fondateur sur un autre fondateur')
    egal(true, peut(1, 'kick', 4), 'fondateur sur admin')
end)

verifier('cible non connectée : refusée, même si son rôle semblerait inférieur', function()
    egal(false, peut(3, 'kick', 99), 'identifiant absent du serveur')
end)

verifier('valeurs de source absurdes : refus', function()
    egal(false, peut(nil, 'kick'), 'source absente')
    egal(false, peut('1', 'kick'), 'source en texte')
    egal(false, peut(-1, 'kick'), 'source négative')
end)

verifier('console (src 0) : tous les droits connus, aucun droit inconnu', function()
    egal(true, peut(0, 'role'), 'console : role')
    egal(false, peut(0, 'inconnue'), 'console : action inconnue')
end)

verifier('DefinirRole : fondateur donne helper, puis retire avec « aucun »', function()
    monde.requetes = {}
    egal(true, definir(1, 2, 'helper'), 'attribution helper')
    local requete = derniereRequete()
    egal('fivem:100002', requete.params[1], 'compte Cfx de la cible')
    egal('helper', requete.params[2], 'rôle écrit')
    egal(true, definir(1, 2, 'aucun'), 'retrait')
    egal(true, requete.sql ~= derniereRequete().sql, 'retrait : autre requête')
end)

verifier('DefinirRole : refus de tout rôle forgé, de soi-même, du fondateur et d’un non-fondateur', function()
    monde.requetes = {}
    egal(false, definir(1, 2, 'fondateur'), 'rôle fondateur écrit en base')
    egal(false, definir(1, 2, 'superadmin'), 'rôle inconnu')
    egal(false, definir(1, 1, 'helper'), 'changer son propre rôle')
    egal(false, definir(1, 6, 'helper'), 'donner un rôle à un fondateur')
    egal(false, definir(1, 99, 'helper'), 'cible absente')
    egal(0, ecritures(), 'aucune écriture pour ces refus')
end)

verifier('DefinirRole : un modérateur, un admin ou un helper ne peut rien attribuer', function()
    monde.requetes = {}
    egal(false, definir(3, 5, 'helper'), 'modérateur')
    egal(false, definir(4, 5, 'helper'), 'admin')
    egal(false, definir(2, 5, 'helper'), 'helper')
    egal(0, ecritures(), 'aucune écriture')
end)

verifier('DefinirRole : base indisponible = refus clair, aucune écriture', function()
    monde.requetes = {}
    monde.dbPrete = false
    local ok, message = definir(1, 2, 'helper')
    egal(false, ok, 'refus sans base')
    egal(0, ecritures(), 'aucune écriture sans base')
    monde.dbPrete = true
end)

verifier('soi-même via Peut : setmode et freeze permis ; kick et mp refusés ; mp et goto sans rang', function()
    egal(true, peut(1, 'setmode', 1), 'fondateur se met en mode test')
    egal(true, peut(3, 'freeze', 3), 'modérateur se gèle (test)')
    egal(false, peut(1, 'kick', 1), 'kick sur soi refusé')
    egal(false, peut(3, 'mp', 3), 'mp à soi-même refusé')
    egal(true, peut(3, 'mp', 2), 'modérateur écrit à un helper')
    egal(true, peut(3, 'goto', 4), 'modérateur rejoint un admin (sans condition de rang)')
    egal(false, peut(3, 'bring', 4), 'bring vers un admin reste soumis au rang')
end)

verifier('nom enregistré : 64 caractères au plus, UTF-8 valide', function()
    monde.noms[2] = 'a' .. string.rep('é', 80)
    egal(true, definir(1, 2, 'helper'), 'attribution')
    local requete = derniereRequete()
    egal(64, utf8.len(requete.params[3]), 'nom tronqué à 64 caractères')
    monde.noms[2] = 'Helper'
end)

verifier('arrêt de gf_db : les contrôles en cours échouent sans autoriser la visite', function()
    local present = env.GfRoles.garde(1)
    monde.arret = true
    egal(false, present(), 'même un fondateur doit encore avoir une session')
    egal(false, peut(3, 'kick', 2), 'aucune sanction')
    egal('joueur', role(1), 'pas de rôle implicite')
    egal(true, peut(0, 'role'), 'la console reste disponible')
end)

print(('%d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
