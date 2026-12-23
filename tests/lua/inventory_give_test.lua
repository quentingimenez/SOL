-- Test du flux « donner une arme au Casier » (commande /give, export et event admin).
-- Lancement : lua5.4 tests/lua/inventory_give_test.lua  (ou GF_ROOT=<racine> du dépôt).
-- Le serveur est chargé avec loadfile dans un environnement simulé : ni FiveM,
-- ni MySQL, ni dépendance externe. Aucune règle métier n'est recopiée ici.

local root = os.getenv('GF_ROOT') or '.'

local ok = 0

local function check(condition, message)
    if not condition then
        io.stderr:write(('ECHEC : %s\n'):format(tostring(message)))
        os.exit(1)
    end
end

-- ---------------------------------------------------------------------------
-- Faux partagés par la ressource chargée.
-- ---------------------------------------------------------------------------
local licenses = {
    [1] = 'fivem:8000',
    [2] = 'fivem:8001',
    [3] = 'fivem:8002',
}
local names = {
    [1] = 'Admin',
    [2] = 'Intrus',
    [3] = 'Cible',
}

local registry = {}                     -- [licence][id arme] = true
local writes = {}                       -- { { sql = ..., params = ... }, ... }
local notices = {}                      -- { { src = ..., message = ... }, ... }
local prints = {}                       -- chaînes produites par le print de env
local events = {}                       -- { { name, target, data }, ... }
local handlers, commands, eventHandlers, exported = {}, {}, {}, {}

local clock = 0
local hooks = {}                        -- actions jouées juste après une écriture (cas 12 à 15)
local pannesColoris = false             -- vrai : manquants() des coloris lève une erreur (cas 14)

local function registryOf(src)
    local id = licenses[src]
    if not id then return nil end
    if not registry[id] then registry[id] = {} end
    return registry[id]
end

local core = {
    Peut = function(_, src) return src == 0 or src == 1 end,
    GetWeaponCatalog = function()
        return {
            { id = 'carbine', name = 'WEAPON_CARBINE', label = 'Carbine', category = 'rifle' },
            { id = 'pistol', name = 'WEAPON_PISTOL', label = 'Pistolet', category = 'pistol' },
        }
    end,
    OwnsWeapon = function(_, src, id)
        if id == 'pistol' then return true end
        local owned = registryOf(src)
        return owned ~= nil and owned[id] == true
    end,
    Notify = function(_, src, message)
        notices[#notices + 1] = { src = src, message = message }
    end,
    GetOwnedWeapons = function() return {} end,
    GetMode = function() return 'lobby' end,
}

local exports = {
    gf_core = core,
    gf_db = dofile('tests/lua/lib/comptes.lua')({ Pret = function() return true end }, function(src)
        if names[src] then return licenses[src], hooks.jeton and hooks.jeton[src], src == 10 and 90010 or src end
    end),
}
function exports.gf_db:Route(uid)
    if uid == 90010 then return 10 end
    if uid ~= 10 and names[uid] then return uid end
end
-- exports('Nom', fn) enregistre la fonction dans exported.
setmetatable(exports, { __call = function(_, name, fn) exported[name] = fn end })

local env = setmetatable({
    source = 1,
    exports = exports,
    MySQL = {
        query = { await = function(_, params)
            local rows = {}
            local owned = params and registry[params[1]]
            if owned then
                for id in pairs(owned) do rows[#rows + 1] = { weapon_id = id } end
            end
            return rows
        end },
        single = { await = function(sql, params)
            if sql:find('gf_player_weapons') and registry[params[1]] and registry[params[1]][params[2]] then
                return { weapon_id = params[2] }
            end
        end },
        update = { await = function(sql, params)
            writes[#writes + 1] = { sql = sql, params = params }
            if sql:find('INSERT IGNORE INTO gf_player_weapons', 1, true) then
                local owned = registry[params[1]]
                if not owned then
                    owned = {}
                    registry[params[1]] = owned
                end
                if hooks.zero then return 0 end
                if hooks.concurrent then
                    hooks.concurrent, owned[params[2]] = false, true
                    return 0
                end
                if hooks.avantEcriture then
                    local fn = hooks.avantEcriture
                    hooks.avantEcriture = nil
                    fn()
                end
                owned[params[2]] = true
            end
            -- Le crochet s'exécute une fois la ligne écrite (départ ou changement d'identifiant).
            if hooks.apresEcriture then
                local action = hooks.apresEcriture
                hooks.apresEcriture = nil
                action()
            end
            return 1
        end },
    },
    GetPlayerName = function(src) return names[src] end,
    GetPlayerIdentifiers = function(src)
        local id = licenses[src]
        if id then return { id } end
        return {}
    end,
    GetResourceState = function() return 'started' end,
    GetGameTimer = function() clock = clock + 1000; return clock end,
    GetPlayers = function() return {} end,
    GetCurrentResourceName = function() return 'gf_inventory' end,
    -- Les variantes de la carabine entrent dans le catalogue au cas 17.
    LoadResourceFile = function(_, chemin)
        if chemin == 'html/data/coloris.json' then return '{"WEAPON_CARBINE":{"famille":"carabine"}}' end
        return nil
    end,
    json = {
        decode = function() return {
            WEAPON_CARBINE = { famille = 'carabine' },
            WEAPON_CARBINE_RED = { famille = 'carabine' },
            WEAPON_CARBINE_BLUE = { famille = 'carabine' },
        } end,
        encode = function() return '{}' end,
    },
    CreateThread = function() end,
    AddEventHandler = function(name, fn) eventHandlers[name] = fn end,
    RegisterNetEvent = function(name, fn) handlers[name] = fn end,
    RegisterCommand = function(name, fn) commands[name] = fn end,
    TriggerClientEvent = function(name, target, data)
        events[#events + 1] = { name = name, target = target, data = data }
    end,
    TriggerEvent = function() end,
    -- Le print du serveur est capturé ; le print du test (hors env) reste réel.
    print = function(...)
        local parts = {}
        for i = 1, select('#', ...) do parts[i] = tostring((select(i, ...))) end
        prints[#prints + 1] = table.concat(parts, '\t')
    end,
}, { __index = _G })

env.MySQL.prepare = env.MySQL.update
assert(loadfile(root .. '/server-data/resources/[sol]/gf_core/rate_limit.lua', 't', env))()
assert(loadfile(root .. '/server-data/resources/[sol]/gf_inventory/coloris.lua', 't', env))()
-- Les coloris peuvent lever une erreur après l'écriture (cas 14) : le bouchon ne lève qu'à ce moment.
do
    local coloris = env.GFInventaireColoris
    local manquantsReels = coloris.manquants
    coloris.manquants = function(...)
        if pannesColoris then error('coloris indisponibles', 0) end
        return manquantsReels(...)
    end
end
assert(loadfile(root .. '/server-data/resources/[sol]/gf_db/visites.lua', 't', env))()
assert(loadfile(root .. '/server-data/resources/[sol]/gf_inventory/custom.lua', 't', env))()
assert(loadfile(root .. '/server-data/resources/[sol]/gf_inventory/server.lua', 't', env))()
assert(loadfile(root .. '/server-data/resources/[sol]/gf_inventory/dons.lua', 't', env))()

local give = assert(commands.give, 'commande /give absente du serveur')

local function noticeIs(index, src, message)
    local notice = notices[index]
    return notice ~= nil and notice.src == src and notice.message == message
end

local function hasNotice(from, src, message)
    for i = from, #notices do
        if notices[i].src == src and notices[i].message == message then return true end
    end
    return false
end

-- 1. Joueur non admin : refus immédiat, sans écriture.
do
    local before, n = #writes, #notices
    give(2, { '3', 'carbine' })
    check(#writes == before, 'cas 1 : aucune écriture attendue')
    check(#notices == n + 1, 'cas 1 : une seule notification attendue')
    check(noticeIs(n + 1, 2, 'Réservé aux administrateurs.'), 'cas 1 : message exact')
    ok = ok + 1
end

-- 2. Admin sans argument : usage, sans écriture.
do
    local before, n = #writes, #notices
    give(1, {})
    check(#writes == before, 'cas 2 : aucune écriture attendue')
    check(#notices == n + 1, 'cas 2 : une seule notification attendue')
    check(noticeIs(n + 1, 1, 'Usage : give <UID joueur> <arme> (ex. give 12 carbine).'),
        'cas 2 : message exact')
    ok = ok + 1
end

-- 3. Identifiant de catalogue inconnu : refus, sans écriture.
do
    local before, n = #writes, #notices
    give(1, { '3', 'blaster' })
    check(#writes == before, 'cas 3 : aucune écriture attendue')
    check(#notices == n + 1, 'cas 3 : une seule notification attendue')
    check(noticeIs(n + 1, 1, 'Arme inconnue : blaster (identifiant du catalogue, ex. carbine).'),
        'cas 3 : message exact')
    ok = ok + 1
end

-- 4. Cible déconnectée : refus, sans écriture.
do
    local before, n = #writes, #notices
    give(1, { '9', 'carbine' })
    check(#writes == before, 'cas 4 : aucune écriture attendue')
    check(#notices == n + 1, 'cas 4 : une seule notification attendue')
    check(noticeIs(n + 1, 1, 'Joueur 9 introuvable.'), 'cas 4 : message exact')
    ok = ok + 1
end

-- 5. Attribution réelle (id en majuscules) : une écriture, deux notifications, casier mis à jour.
do
    local before, n = #writes, #notices
    give(1, { '3', 'CARBINE' })
    check(#writes == before + 1, 'cas 5 : exactement une écriture attendue')
    local w = writes[#writes]
    check(w.params[1] == 'fivem:8002' and w.params[2] == 'carbine' and w.params[3] == 'admin',
        'cas 5 : paramètres d’écriture exacts')
    check(#notices == n + 2, 'cas 5 : deux notifications attendues')
    check(hasNotice(n + 1, 1, 'Carbine ajoutée au Casier de Cible.'), 'cas 5 : message admin exact')
    check(hasNotice(n + 1, 3, 'Carbine ajoutée à ton Casier par un administrateur.'),
        'cas 5 : message cible exact')
    local found = false
    for _, id in ipairs(exported.GetObtained(3)) do
        if id == 'carbine' then found = true end
    end
    check(found, 'cas 5 : carbine présent dans le Casier de la cible')
    ok = ok + 1
end

-- 6. Rejeu de la même commande : aucun doublon en base.
do
    local before, n = #writes, #notices
    give(1, { '3', 'carbine' })
    check(#writes == before, 'cas 6 : aucune nouvelle écriture attendue')
    check(#notices == n + 1, 'cas 6 : une seule notification attendue')
    check(noticeIs(n + 1, 1, 'Cible possède déjà Carbine.'), 'cas 6 : message exact')
    ok = ok + 1
end

-- 7. Arme de départ déjà possédée : aucune écriture.
do
    local before, n = #writes, #notices
    give(1, { '3', 'pistol' })
    check(#writes == before, 'cas 7 : aucune écriture attendue')
    check(#notices == n + 1, 'cas 7 : une seule notification attendue')
    check(noticeIs(n + 1, 1, 'Cible possède déjà Pistolet.'), 'cas 7 : message exact')
    ok = ok + 1
end

-- 8. Console (src 0) : réponse par print, pas de Notify, pas d’écriture.
do
    local before, n, p = #writes, #notices, #prints
    give(0, { '3', 'pistol' })
    check(#writes == before, 'cas 8 : aucune écriture attendue')
    check(#notices == n, 'cas 8 : aucune notification attendue depuis la console')
    check(#prints > p, 'cas 8 : un print attendu')
    check(prints[#prints] == '[gf_inventory] Cible possède déjà Pistolet.', 'cas 8 : print exact')
    ok = ok + 1
end

-- 9. Export direct avec un id inconnu : false, 'unknown', sans écriture.
do
    local giveToLocker = assert(exported.GiveWeaponToLocker, 'export GiveWeaponToLocker absent')
    local before = #writes
    local result, reason = giveToLocker(3, 'inconnue')
    check(result == false and reason == 'unknown', 'cas 9 : retour false, unknown attendu')
    check(#writes == before, 'cas 9 : aucune écriture attendue')
    ok = ok + 1
end

-- 10. Régression du handler adminGive : écriture pour l’admin, notification et données client.
do
    local before, n, e = #writes, #notices, #events
    env.source = 1
    assert(handlers['gf_inventory:adminGive'])('carbine')
    check(#writes == before + 1, 'cas 10 : exactement une écriture attendue')
    local w = writes[#writes]
    check(w.params[1] == 'fivem:8000' and w.params[2] == 'carbine' and w.params[3] == 'admin',
        'cas 10 : paramètres d’écriture exacts')
    check(#notices == n + 1, 'cas 10 : une seule notification attendue')
    check(noticeIs(n + 1, 1, 'Carbine ajoutée à ton Casier.'), 'cas 10 : message exact')
    local sent = false
    for i = e + 1, #events do
        if events[i].name == 'gf_inventory:adminData' and events[i].target == 1 then sent = true end
    end
    check(sent, 'cas 10 : gf_inventory:adminData envoyé à l’admin')
    ok = ok + 1
end

-- 11. Récompense du pass de combat : l'origine 'pass' est écrite telle quelle, pas remplacée par 'admin' (B2).
do
    local giveToLocker = assert(exported.GiveWeaponToLocker, 'export GiveWeaponToLocker absent')
    local before = #writes
    local result, status = giveToLocker(2, 'carbine', 'pass')
    check(result == true and status == 'granted', 'cas 11 : remise granted attendue')
    check(#writes == before + 1, 'cas 11 : une écriture attendue')
    local w = writes[#writes]
    check(w.params[1] == 'fivem:8001' and w.params[2] == 'carbine' and w.params[3] == 'pass',
        'cas 11 : origine pass conservée (pas admin)')
    ok = ok + 1
end

-- 12. Le joueur quitte pendant l'écriture : la ligne est écrite, la remise est acquise (pas « offline »).
licenses[5] = 'fivem:8003'
names[5] = 'Depart'
do
    local giveToLocker = assert(exported.GiveWeaponToLocker, 'export GiveWeaponToLocker absent')
    local before = #writes
    hooks.apresEcriture = function() names[5] = nil end
    local result, status = giveToLocker(5, 'carbine', 'boutique')
    check(#writes == before + 1, 'cas 12 : une écriture attendue')
    check(writes[#writes].params[1] == 'fivem:8003', 'cas 12 : écriture pour l’identifiant de l’acheteur')
    check(result == true and status == 'granted',
        'cas 12 : remise granted attendue après le départ du joueur (obtenu ' .. tostring(result) .. ' / ' .. tostring(status) .. ')')
    ok = ok + 1
end

-- 13. L'identifiant change pendant l'écriture : la remise reste acquise pour l'acheteur, et le
-- cache de la source ne reçoit pas l'arme (elle appartient à quelqu'un d'autre désormais).
licenses[6] = 'fivem:8004'
names[6] = 'Mute'
do
    local giveToLocker = assert(exported.GiveWeaponToLocker, 'export GiveWeaponToLocker absent')
    local before = #writes
    hooks.apresEcriture = function()
        licenses[6] = 'fivem:8005'
        names[6] = 'Autre'
    end
    local result, status = giveToLocker(6, 'carbine', 'boutique')
    check(#writes == before + 1, 'cas 13 : une écriture attendue')
    check(writes[#writes].params[1] == 'fivem:8004', 'cas 13 : écriture pour l’acheteur, pas pour la source')
    check(result == true and status == 'granted',
        'cas 13 : remise granted attendue après le changement d’identifiant (obtenu ' .. tostring(result) .. ' / ' .. tostring(status) .. ')')
    local trouve = false
    for _, id in ipairs(exported.GetObtained(6)) do
        if id == 'carbine' then trouve = true end
    end
    check(not trouve, 'cas 13 : arme de l’acheteur dans le cache de la source réattribuée')
    ok = ok + 1
end

-- 14. Exception après l'écriture (coloris) : elle ne transforme pas la remise en échec.
licenses[7] = 'fivem:8006'
names[7] = 'Coloris'
do
    local giveToLocker = assert(exported.GiveWeaponToLocker, 'export GiveWeaponToLocker absent')
    local before, p = #writes, #prints
    hooks.apresEcriture = function() pannesColoris = true end
    local result, status = giveToLocker(7, 'carbine', 'boutique')
    pannesColoris = false
    check(#writes == before + 1, 'cas 14 : une écriture attendue')
    check(result == true and status == 'granted',
        'cas 14 : remise granted malgré l’exception des coloris (obtenu ' .. tostring(result) .. ' / ' .. tostring(status) .. ')')
    local trace = false
    for i = p + 1, #prints do
        if prints[i]:find('coloris', 1, true) then trace = true end
    end
    check(trace, 'cas 14 : exception des coloris absente du journal')
    ok = ok + 1
end

-- 15. /give vers un joueur qui quitte pendant l'écriture : le message garde le nom de la cible, et
-- rien n'est envoyé à la cible partie.
licenses[8] = 'fivem:8007'
names[8] = 'Partant'
do
    local n = #notices
    local trace
    exports.gf_admin = { PreparerAction = function(_, src, action, cible)
        local nom = names[cible]
        return function(details) trace = { src, action, nom, details } end
    end }
    hooks.apresEcriture = function() names[8] = nil end
    give(1, { '8', 'carbine' })
    check(trace and trace[2] == 'give' and trace[3] == 'Partant', 'don confirmé journalisé avec la cible partie')
    check(#notices == n + 1, 'cas 15 : une seule notification attendue (l’admin) ; rien pour le joueur parti')
    check(noticeIs(n + 1, 1, 'Carbine ajoutée au Casier de Partant.'), 'cas 15 : message admin avec le nom de la cible')
    ok = ok + 1
end

-- 16. Origine 'boutique' (pack acheté en coins) : écrite telle quelle, pas remplacée par 'admin'.
licenses[9] = 'fivem:8008'
names[9] = 'Neuf'
do
    local giveToLocker = assert(exported.GiveWeaponToLocker, 'export GiveWeaponToLocker absent')
    local before = #writes
    local result, status = giveToLocker(9, 'carbine', 'boutique')
    check(result == true and status == 'granted', 'cas 16 : remise granted attendue')
    check(#writes == before + 1, 'cas 16 : une écriture attendue')
    local w = writes[#writes]
    check(w.params[1] == 'fivem:8008' and w.params[2] == 'carbine' and w.params[3] == 'boutique',
        'cas 16 : origine boutique conservée (pas admin)')
    ok = ok + 1
end

-- 17. Une lecture concurrente peut trier les armes avant le retour de chacune
-- des écritures de coloris. Elle ne doit pas figer un ordre incomplet.
licenses[13], names[13] = 'fivem:8013', 'Treize'
do
    local origine = core.GetWeaponCatalog
    local catalogue = origine()
    catalogue[3] = { id = 'red', name = 'WEAPON_CARBINE_RED' }
    catalogue[4] = { id = 'blue', name = 'WEAPON_CARBINE_BLUE' }
    core.GetWeaponCatalog = function() return catalogue end
    local pendantBleu, pendantRouge
    hooks.apresEcriture = function()
        hooks.apresEcriture = function()
            pendantBleu = exported.GetObtained(13)
            hooks.apresEcriture = function() pendantRouge = exported.GetObtained(13) end
        end
    end
    local result, status = exported.GiveWeaponToLocker(13, 'carbine', 'crate')
    check(result and status == 'granted', 'cas 17 : arme remise')
    check(table.concat(pendantBleu, ',') == 'carbine', 'cas 17 : arme visible pendant le premier coloris')
    check(table.concat(pendantRouge, ',') == 'blue,carbine', 'cas 17 : premier coloris visible pendant le suivant')
    local ids = exported.GetObtained(13)
    check(table.concat(ids, ',') == 'blue,carbine,red', 'cas 17 : ordre complet après les écritures')
    core.GetWeaponCatalog = origine
    ok = ok + 1
end

-- L'INSERT, pas un cache obsolète, départage deux remises concurrentes.
names[10], licenses[10] = 'Course', 'fivem:9010'
hooks.zero = true
local reussi, statut = exported.GiveWeaponToLocker(10, 'carbine', 'admin')
check(not reussi and statut == 'offline', 'une adresse brute est refusée par le casier')
reussi, statut = exported.GiveWeaponToLocker(90010, 'carbine', 'admin')
check(not reussi and statut == 'unavailable', 'zéro ligne inexpliqué ne valide aucune remise')
hooks.zero, hooks.concurrent = false, true
reussi, statut = exported.GiveWeaponToLocker(90010, 'carbine', 'admin')
check(reussi and statut == 'already', 'une seule remise malgré deux lectures initialement vides')
check(exported.GetObtained(10)[1] == 'carbine', 'le doublon confirmé actualise le cache')

-- Nouvelle visite du même compte, casier chargé avant confirmation du don.
licenses[11], names[11] = 'fivem:8011', 'Revenu'
hooks.jeton = { [11] = 'premiere' }
hooks.avantEcriture = function()
    hooks.jeton[11] = 'seconde'
    env.source = 11
    handlers['gf_inventory:requestLocker']()
    check(#exported.GetObtained(11) == 0, 'casier vide pendant le don')
end
local livre = exported.GiveWeaponToLocker(11, 'carbine', 'admin')
check(livre and exported.GetObtained(11)[1] == 'carbine', 'le don confirmé rejoint la nouvelle visite du même compte')

-- Une remise personnelle reste traçable si l'admin quitte avant confirmation.
do
    local avant, reseau, trace = #notices, #events, nil
    env.source, licenses[1], names[1] = 1, 'fivem:11001', 'Ancien admin'
    exports.gf_admin = { PreparerAction = function(_, src, action, cible)
        local auteur = licenses[src]
        return function(details) trace = { auteur, action, cible, details } end
    end }
    hooks.apresEcriture = function() licenses[1], names[1] = 'fivem:11002', 'Remplaçant' end
    handlers['gf_inventory:adminGive']('carbine')
    check(registry['fivem:11001'].carbine, 'arme livrée au bon compte')
    check(trace and trace[1] == 'fivem:11001' and trace[2] == 'admin_give' and trace[4] == 'arme=carbine',
        'attribution personnelle confirmée et tracée après le départ')
    check(#notices == avant and #events == reseau, 'aucune réponse au remplaçant')
    ok = ok + 1
end

-- Un don ne doit jamais changer de destinataire pendant la consultation du catalogue.
do
    local avant, reseau, messages = #writes, #events, #notices
    names[12], licenses[12], hooks.jeton[12] = 'Client', 'fivem:123', 'visite1'
    local catalogue, possession, permet = core.GetWeaponCatalog, core.OwnsWeapon, core.Peut
    core.GetWeaponCatalog = function()
        licenses[12] = 'fivem:4444'
        return catalogue()
    end
    check(not exported.GiveWeaponToLocker(12, 'carbine', 'admin') and #writes == avant, 'remplacement pendant le catalogue')
    core.GetWeaponCatalog = catalogue
    core.OwnsWeapon = function()
        hooks.jeton[12] = 'visite2'
        return false
    end
    check(not exported.GiveWeaponToLocker(12, 'carbine', 'admin') and #writes == avant, 'reconnexion avant la remise')
    core.OwnsWeapon = possession
    exports.gf_admin.PreparerAction = function() licenses[12] = 'fivem:5555' end
    commands.give(0, { '12', 'carbine' })
    check(#writes == avant, 'changement de cible pendant la préparation de la trace')
    exports.gf_admin.PreparerAction = function() licenses[1] = 'fivem:456' end
    commands.give(1, { '12', 'carbine' })
    check(#writes == avant, 'changement d’auteur pendant la préparation de la trace')
    exports.gf_admin = nil
    env.source = 1
    core.Peut = function() licenses[1] = 'fivem:457' return true end
    handlers['gf_inventory:adminGive']('carbine')
    check(#writes == avant, 'changement d’administrateur pendant le contrôle')
    core.Peut = function() licenses[1] = 'fivem:458' return true end
    commands.armes(1)
    check(#events == reseau and #notices == messages, 'catalogue admin refusé après changement d’utilisateur')
    core.Peut = function() hooks.jeton[12] = 'visite3' return true end
    commands.give(1, { '12', 'carbine' })
    check(#writes == avant, 'aucune arme à la cible reconnectée pendant les droits')
    core.Peut = permet
    core.GetWeaponCatalog = function() licenses[1] = 'fivem:459' return catalogue() end
    commands.armes(1)
    check(#events == reseau, 'menu admin non transmis après changement pendant la préparation des données')
    core.GetWeaponCatalog = catalogue
    local lire, present = env.MySQL.query.await, true
    env.MySQL.query.await = function(...)
        present = false
        return lire(...)
    end
    local encore = setmetatable({}, { __call = function() return present end })
    licenses[12], hooks.jeton[12] = 'fivem:665', 'autre'
    check(not exported.GiveWeaponToLocker(12, 'carbine', 'admin', encore) and #writes == avant and not present,
        'administrateur de F10 parti pendant le chargement du casier cible')
    env.MySQL.query.await = lire
    exports.gf_db.Route = function() return 12 end
    check(not exported.GiveWeaponToLocker(55, 'carbine', 'admin') and #writes == avant, 'UID non concordant')
    exports.gf_db.Route = function() error('en maintenance') end
    check(not exported.GiveWeaponToLocker(12, 'carbine', 'admin'), 'annuaire arrêté')
    exports.gf_db.Session = function() error('en maintenance') end
    check(#exported.GetObtained(12) == 0, 'aucun casier sans identité')
    ok = ok + 1
end

-- Sécurité finale : aucun identifiant ne fuite dans les messages ou les logs.
for _, notice in ipairs(notices) do
    check(not (notice.message:find('license:', 1, true) or notice.message:find('fivem:', 1, true) or notice.message:find('ip:', 1, true)),
        'fuite d’identifiant dans une notification')
end
for _, line in ipairs(prints) do
    check(not (line:find('license:', 1, true) or line:find('fivem:', 1, true) or line:find('ip:', 1, true)),
        'fuite d’identifiant dans un print')
end

print(('%d test(s) réussi(s), 0 échec(s)'):format(ok))
