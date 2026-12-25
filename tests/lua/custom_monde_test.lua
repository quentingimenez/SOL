-- Menu CUSTOM d'une voiture : dans quel monde (routing bucket) est le joueur ?
-- Les vrais fichiers serveur de gf_inventory et de gf_lobby tournent ensemble ;
-- seuls gf_core (modes), la base et les natives sont simulés. Chaque requête SQL
-- met le handler en pause : le joueur peut changer de mode pendant l'attente.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local B = require('lobby_base')
local F = require('fivem')

local BASE = 'server-data/resources/[sol]/'
local MONDES = { lobby = 0, attack = 1, redzone = 2 }

-- Scripts serveur déclarés par le manifeste de gf_inventory, dans l'ordre.
local function scriptsInventaire()
    local fichier = assert(io.open(F.root() .. '/' .. BASE .. 'gf_inventory/fxmanifest.lua', 'r'))
    local texte = fichier:read('a')
    fichier:close()
    local chemins = {}
    for script in assert(texte:match('server_scripts%s*(%b{})')):gmatch("'([^']+)'") do
        local ressource, chemin = script:match('^@([%w_]+)/(.+)$')
        if not ressource then
            chemins[#chemins + 1] = BASE .. 'gf_inventory/' .. script
        elseif ressource ~= 'oxmysql' then
            chemins[#chemins + 1] = BASE .. ressource .. '/' .. chemin
        end
    end
    return chemins
end

local SCRIPTS_LOBBY = {
    'config.lua', 'config_serveur.lua', 'queue.lua', 'diffusion.lua', 'etat.lua', 'character_store.lua', 'characters.lua', 'fichier.lua', 'escouade.lua', 'lancement.lua', 'server.lua',
}

local function nouveauServeur()
    local S = {
        mondes = {}, modes = {}, presents = {}, messages = {}, journal = {}, attentes = {},
        customs = {}, reglages = {},
        lobbyDemarre = true, corePanne = false, lobbyPanne = false, inventaireDabord = true,
    }
    local inventaire, lobby
    local horloge = 10000

    local function exportsDe(fournis)
        return setmetatable({}, { __index = function(_, nom)
            return function(_, ...) return assert(fournis()[nom], 'export absent : ' .. nom)(...) end
        end })
    end
    local core = {
        GetMode = function(_, src)
            if S.corePanne == true or S.corePanne == src then error('gf_core arrêté') end
            return S.modes[src]
        end,
        SetMode = function(_, src, mode) return S.changerMode(src, mode) end,
        GetPlayersInMode = function() return {} end,
        Notify = function(_, src, message) S.messages[#S.messages + 1] = { src = src, texte = message } end,
        GetOwnedWeapons = function() return {} end,
        GetWeaponCatalog = function() return {} end,
        OwnsWeapon = function() return false end,
    }
    local function attendre()
        S.requetes = (S.requetes or 0) + 1
        if S.lent then coroutine.yield() end
    end
    local communs = {
        GetGameTimer = function() return horloge end,
        GetNumPlayerIndices = function() return 0 end,
        GetPlayers = function()
            local liste = {}
            for src in pairs(S.presents) do liste[#liste + 1] = tostring(src) end
            return liste
        end,
        GetPlayerName = function(src) return S.presents[tonumber(src)] and ('Joueur%d'):format(src) or nil end,
        GetPlayerIdentifiers = function(src) return { 'license:' .. tostring(src) } end,
        GetResourceState = function(nom)
            if nom == 'gf_lobby' and not S.lobbyDemarre then return 'stopped' end
            return 'started'
        end,
        GetConvar = function(_, defaut) return defaut end,
        GetPlayerRoutingBucket = function(src) return S.mondes[src] or 0 end,
        SetPlayerRoutingBucket = function(src, monde) S.mondes[src] = monde end,
        SetRoutingBucketPopulationEnabled = function(monde, actif)
            S.reglages[monde] = S.reglages[monde] or {}
            S.reglages[monde].population = actif
        end,
        SetRoutingBucketEntityLockdownMode = function(monde, verrou)
            S.reglages[monde] = S.reglages[monde] or {}
            S.reglages[monde].verrou = verrou
        end,
        IsPlayerAceAllowed = function() return false end,
        RegisterCommand = function() end,
        json = { encode = function() return '{}' end, decode = function() return {} end },
        os = setmetatable({ time = function() return horloge // 1000 end }, { __index = os }),
        print = function(...) S.journal[#S.journal + 1] = table.concat({ ... }, ' ') end,
        MySQL = {
            query = { await = function(sql)
                attendre()
                if sql:find('gf_player_vehicle_customs', 1, true) then return { { props = '{}' } } end
                return {}
            end },
            single = { await = function() attendre() end },
            prepare = { await = function() attendre() end },
            update = { await = function(sql, valeurs)
                attendre()
                if sql:find('gf_player_vehicle_customs', 1, true) then
                    S.customs[#S.customs + 1] = { id = valeurs[1], modele = valeurs[2] }
                end
                return 1
            end },
        },
    }

    dofile('tests/lua/lib/garage_sql.lua')(communs.MySQL, attendre)
    inventaire = F.sandbox({ resource = 'gf_inventory', globals = communs, exports = {
        gf_core = core,
        gf_db = dofile('tests/lua/lib/comptes.lua')({ Pret = function() return true end }, function(src)
            local uid = (S.identites or {})[src] or src
            return 'fivem:' .. (100000 + uid), (S.jetons or {})[src] or 'visite-' .. uid, uid
        end),
        gf_vehicles = {
            GetVehicles = function() return { { model = 'gt', label = 'GT' }, { model = 'rare', label = 'Rare' } } end,
            SanitizeCustom = function(_, props) return props end,
        },
        gf_lobby = exportsDe(function()
            if S.lobbyPanne then error('gf_lobby en panne') end
            return lobby.provided
        end),
    } })
    inventaire.env.GlobalState.gf_vehicle_base = 'gt'
    for _, chemin in ipairs(scriptsInventaire()) do inventaire:load(chemin) end

    lobby = F.sandbox({ resource = 'gf_lobby', globals = communs, overrides = { MySQL = B.nouvelleBase(), json = B.json }, exports = {
        gf_core = core,
        gf_db = B.gf_db,
        gf_attack = { CanJoin = function() return true end, GetMapChoices = function() return {} end },
    } })
    lobby:load(BASE .. 'gf_db/visites.lua')
    for _, fichier in ipairs(SCRIPTS_LOBBY) do B.charger(lobby, BASE .. 'gf_lobby/' .. fichier) end

    S.inventaire, S.lobby = inventaire, lobby
    S.base = lobby.env.Config.BucketBase

    -- Événement interne reçu par les deux ressources, dans un ordre ou l'autre.
    function S.evenement(nom, ...)
        local ordre = S.inventaireDabord and { inventaire, lobby } or { lobby, inventaire }
        for _, sb in ipairs(ordre) do
            for _, fn in ipairs(sb.events[nom] or {}) do fn(...) end
        end
    end

    -- Événement réseau envoyé par un joueur : le handler peut se mettre en pause.
    local function lancer(fn)
        local co = coroutine.create(fn)
        local ok, erreur = coroutine.resume(co)
        assert(ok, erreur)
        if coroutine.status(co) ~= 'dead' then S.attentes[#S.attentes + 1] = co end
    end
    function S.net(sb, nom, src, ...)
        horloge = horloge + 5000
        local args = table.pack(...)
        for _, fn in ipairs(assert(sb.events[nom], 'événement absent : ' .. nom)) do
            lancer(function()
                sb.env.source = src
                fn(table.unpack(args, 1, args.n))
            end)
        end
    end
    -- La base répond : chaque handler en pause avance jusqu'à sa requête suivante.
    function S.repondre()
        local liste = S.attentes
        S.attentes = {}
        for _, co in ipairs(liste) do lancer(function()
            local ok, erreur = coroutine.resume(co)
            assert(ok, erreur)
            while coroutine.status(co) ~= 'dead' do
                coroutine.yield()
                ok, erreur = coroutine.resume(co)
                assert(ok, erreur)
            end
        end) end
    end
    function S.finirRequetes()
        while #S.attentes > 0 do S.repondre() end
    end

    -- Même ordre que setMode dans gf_core/server.lua.
    function S.changerMode(src, mode)
        local ancien = S.modes[src]
        if ancien == mode then return false end
        if ancien then S.evenement('gf:modeLeft', src, ancien) end
        S.modes[src] = mode
        S.mondes[src] = MONDES[mode]
        S.evenement('gf:modeJoined', src, mode)
        return true
    end
    function S.connecter(src)
        S.presents[src] = true
        S.changerMode(src, 'lobby')
    end
    function S.deconnecter(src)
        S.presents[src] = nil
        local ancien = S.modes[src]
        S.modes[src] = nil
        for _, sb in ipairs({ inventaire, lobby }) do sb.env.source = src end
        S.evenement('playerDropped')
        if ancien then S.evenement('gf:modeLeft', src, ancien) end
        S.mondes[src] = nil
    end
    function S.personnage(src)
        S.net(lobby, 'gf_lobby:createCharacter', src, { name = 'x', gender = 'male', seed = 1, skin = 0 })
    end
    function S.escouade(src) return lobby.env.GfLobbyEtat.Players[src].partyId end
    function S.mondeLobby(src) return S.base + S.escouade(src) end
    -- `invite` rejoint l'escouade de `chef`.
    function S.rejoindre(chef, invite)
        S.net(lobby, 'gf_lobby:invite', chef, { id = invite })
        local offre = lobby.env.GfLobbyEtat.Invites[invite]
        S.net(lobby, 'gf_lobby:respondInvite', invite,
            { partyId = S.escouade(chef), accept = true, inviteId = offre and offre.inviteId })
    end

    function S.ouvrir(src, modele) S.net(inventaire, 'gf_inventory:customVehicle', src, modele or 'gt') end
    function S.edition(src)
        for i=#inventaire.sent,1,-1 do
            local e=inventaire.sent[i]
            if e.nom=='gf_vehicles:openMenu' and e.cible==src then return e.args[1].edition end
        end
    end
    function S.fermer(src) S.net(inventaire, 'gf_inventory:customClosed', src, S.edition(src)) end
    function S.enregistrer(src, modele)
        S.net(inventaire, 'gf_inventory:saveVehicleCustom', src, modele or 'gt', {}, S.edition(src))
    end
    function S.arreter(ressource) S.evenement('onResourceStop', ressource) end
    function S.menus(src)
        local n = 0
        for _, envoi in ipairs(inventaire.sent) do
            if envoi.nom == 'gf_vehicles:openMenu' and envoi.cible == src then n = n + 1 end
        end
        return n
    end
    function S.messagesLobby()
        local n = 0
        for _, message in ipairs(S.messages) do
            if message.texte:find('seulement au lobby', 1, true) then n = n + 1 end
        end
        return n
    end
    function S.refusJournalises()
        local n = 0
        for _, ligne in ipairs(S.journal) do
            if ligne:find('[gf_inventory]', 1, true) and ligne:find('hors du lobby', 1, true) then n = n + 1 end
        end
        return n
    end
    return S
end

-- Un ancien menu ne peut plus réécrire la personnalisation après la
-- reconnexion du même compte, même quand son INSERT finit en dernier.
for _, point in ipairs({ 'écriture', 'verrou' }) do
    local S = nouveauServeur()
    local e = S.inventaire.env
    local stock, pause = nil, point
    local function attendre(etape)
        if pause == etape then pause = nil coroutine.yield() end
    end
    e.json.encode = function(p) return p end
    e.json.decode = function(p) return type(p) == 'table' and p or require('json').decode(p) end
    e.MySQL.update.await = function(sql, p)
        assert(sql:find('gf_player_vehicle_customs'))
        attendre('écriture')
        stock = p[3]
        return 1
    end
    dofile('tests/lua/lib/garage_sql.lua')(e.MySQL, attendre)
    local function sauvegarder(r)
        S.net(S.inventaire, 'gf_inventory:saveVehicleCustom', 1, 'gt', { rouge = r }, S.edition(1))
    end
    S.connecter(1)
    S.ouvrir(1)
    sauvegarder(42)
    T.equal(#S.attentes, 1, 'sauvegarde en vol pendant ' .. point)
    S.deconnecter(1)
    S.jetons = { [1] = 'suivante' }
    S.connecter(1)
    S.ouvrir(1)
    sauvegarder(100)
    T.equal(stock and stock.rouge, 100, 'choix de la nouvelle visite')
    S.finirRequetes()
    T.equal(stock and stock.rouge, 100, 'dernière custom conservée après ' .. point)
    T.equal(e.Player(1).state.gf_vehicle_custom.rouge, 100, 'custom publiée après ' .. point)
end

-- Une sauvegarde de peinture croise soit une sélection déjà enregistrée
-- dont la lecture est encore suspendue, soit le préchargement de connexion.
for _, cas in ipairs({ 'sélection', 'normal', 'erreur', 'nil' }) do
    local S = nouveauServeur()
    local e = S.inventaire.env
    local stock, modele, pause, echec = {}, 'gt', false, false
    e.json.encode = function(p) return p end
    e.json.decode = function(p) return p end
    e.MySQL.update.await = function(sql,p)
        if sql:find('gf_player_vehicle_customs') then stock[p[2]] = p[3]
        elseif sql:find('gf_player_vehicle_equipped') then modele = p[2]
        else error('écriture inconnue') end
        return 1
    end
    e.MySQL.query.await = function(sql,p)
        if sql:find('gf_player_vehicle_customs') then
            local props = stock[p[2]]
            if pause == 'lecture' then pause = false coroutine.yield() end
            if echec and cas == 'erreur' then error('refus de lecture') end
            if echec and cas == 'nil' then return nil end
            return {{ props = props }}
        end
        if sql:find('gf_player_vehicles') then return {{ model = 'rare' }} end
        if sql:find('gf_player_vehicle_equipped') then return {{ model = modele }} end
        return {}
    end
    dofile('tests/lua/lib/garage_sql.lua')(e.MySQL, function(point)
        if point == pause then pause = false coroutine.yield() end
    end)
    local function clic(m) S.net(S.inventaire,'gf_inventory:equipVehicle',1,m) end
    S.connecter(1)
    if cas == 'sélection' then
        clic('gt')
        T.equal(e.Player(1).state.gf_vehicle, 'gt', 'choix initial confirmé')
        S.ouvrir(1, 'rare')
        pause = 'lecture'
        clic('rare')
        T.equal(#S.attentes, 1, 'lecture de la peinture après le choix')
        T.equal(modele, 'rare', 'choix déjà enregistré')
    else
        S.net(S.inventaire,'playerJoining',1)
        S.ouvrir(1, 'gt')
        pause = 'écriture'
    end
    S.net(S.inventaire,'gf_inventory:saveVehicleCustom',1,modele,{rouge=110},S.edition(1))
    if cas == 'sélection' then
        S.fermer(1)
    else
        T.equal(#S.attentes, 1, 'écriture de la peinture en vol')
        S.inventaire:runThread(1)
        echec = true
    end
    S.finirRequetes()
    local etat = e.Player(1).state
    if cas == 'sélection' then
        T.equal(etat.gf_vehicle, modele, 'nouvelle voiture confirmée')
        T.check(S.messages[#S.messages].texte:find('Custom enregistrée',1,true) ~= nil,
            'aucun message périmé après la confirmation de la peinture')
    end
    T.equal(stock[modele].rouge, 110, 'personnalisation conservée ' .. cas)
    T.equal((etat.gf_vehicle_custom or {}).rouge, 110, 'personnalisation publiée ' .. cas)
end

for _, cas in ipairs({ 'erreur', 'nil' }) do
    local S = nouveauServeur()
    local db = S.inventaire.env.MySQL
    local lire = db.query.await
    db.query.await = function(sql, params)
        if sql:find('gf_player_vehicle_customs') then
            if cas == 'erreur' then error('refus de lecture') end
            return nil
        end
        return lire(sql, params)
    end
    S.connecter(1)
    S.ouvrir(1, 'gt')
    T.equal(S.menus(1), 0, 'aucune édition sur une peinture indisponible ' .. cas)
    T.check((S.messages[#S.messages] or {}).texte == 'Garage indisponible. Réessaie dans un instant.',
        'lecture impossible signalée ' .. cas)
end

-- Monde privé d'un joueur, mesuré et non recopié du code.
local function mondePrive(src)
    local S = nouveauServeur()
    S.connecter(src)
    S.ouvrir(src)
    return S.mondes[src]
end

-- ------------------------------------------------------------ cas normal au lobby
do
    local S = nouveauServeur()
    S.connecter(1)
    S.connecter(2)
    local avant = S.mondes[1]
    T.equal(avant, S.mondeLobby(1), 'lobby : départ dans le monde de son escouade')
    S.ouvrir(1)
    T.equal(S.menus(1), 1, 'lobby : le menu s’ouvre')
    T.check(S.mondes[1] ~= avant and S.mondes[1] ~= S.mondes[2], 'lobby : monde privé pendant la custom')
    T.deepEqual(S.reglages[S.mondes[1]], { population = false, verrou = 'strict' }, 'lobby : monde privé vide et verrouillé')
    local menu = S.inventaire.sent[#S.inventaire.sent].args[1]
    T.check(menu.edition and menu.edition~='visite-1','référence d’édition distincte de la visite')
    T.deepEqual(menu, { joueur = true, base = 'gt', edition = menu.edition, customs = { gt = {} } }, 'lobby : menu de cette voiture, avec sa custom')
    S.enregistrer(1, 'rare')
    T.equal(#S.customs, 0, 'lobby : seule la voiture ouverte s’enregistre')
    S.enregistrer(1)
    T.equal(#S.customs, 1, 'lobby : custom enregistrée')
    S.fermer(1)
    T.equal(S.mondes[1], avant, 'lobby : retour dans le monde de son escouade')
    S.enregistrer(1)
    T.equal(#S.customs, 1, 'lobby : plus d’enregistrement après la fermeture')
    S.enregistrer(1, nil)
    S.net(S.inventaire, 'gf_inventory:saveVehicleCustom', 1, nil, {})
    T.equal(#S.customs, 1, 'sans menu ouvert : un modèle absent n’enregistre rien')
    T.equal(#S.messages, 1, 'lobby : seul message, la custom enregistrée')
    S.ouvrir(1, 'rare')
    T.equal(S.menus(1), 1, 'voiture non possédée : rien ne s’ouvre')
    T.equal(S.mondes[1], avant, 'voiture non possédée : le monde ne change pas')
    T.equal(S.refusJournalises(), 0, 'lobby : aucun refus de mode')
end

-- Menu fermé sans prévenir (plantage de la page) : il se rouvre.
do
    local S = nouveauServeur()
    S.connecter(1)
    S.ouvrir(1)
    S.ouvrir(1)
    T.equal(S.menus(1), 2, 'réouverture : le menu se rouvre')
    S.fermer(1)
    T.equal(S.mondes[1], S.mondeLobby(1), 'réouverture : retour dans le monde de son escouade')
end

-- ------------------------------------------------------------ critère 1 : refus hors lobby
for _, mode in ipairs({ 'attack', 'redzone' }) do
    local S = nouveauServeur()
    S.connecter(1)
    S.changerMode(1, mode)
    S.ouvrir(1)
    T.equal(S.mondes[1], MONDES[mode], mode .. ' : le monde ne change pas')
    T.equal(S.menus(1), 0, mode .. ' : le menu ne s’ouvre pas')
    T.equal(#S.messages, 1, mode .. ' : un message au joueur')
    T.check(S.messages[1] and S.messages[1].src == 1 and S.messages[1].texte:find('lobby', 1, true),
        mode .. ' : le message parle du lobby')
    T.equal(S.refusJournalises(), 1, mode .. ' : refus journalisé')
    T.check(table.concat(S.journal, ' '):find('UID 1', 1, true) ~= nil, 'le refus indique l’UID')
    S.ouvrir(1)
    T.equal(S.refusJournalises(), 1, mode .. ' : pas plus d’une ligne par minute et par joueur')
    S.enregistrer(1)
    T.equal(#S.customs, 0, mode .. ' : rien ne s’enregistre')
    -- Le refus ne laisse rien derrière lui : tout remarche au lobby.
    S.changerMode(1, 'lobby')
    S.fermer(1)
    T.equal(S.mondes[1], S.mondeLobby(1), mode .. ' : customClosed sans menu ne fait rien')
    S.ouvrir(1)
    T.equal(S.menus(1), 1, mode .. ' : le menu s’ouvre de retour au lobby')
end

-- La limite du journal est par joueur, sur une minute.
do
    local S = nouveauServeur()
    for src = 1, 2 do
        S.connecter(src)
        S.changerMode(src, 'attack')
        S.ouvrir(src)
    end
    T.equal(S.refusJournalises(), 2, 'journal : une ligne pour chaque joueur')
    for _ = 1, 10 do S.ouvrir(1) end
    T.equal(S.refusJournalises(), 2, 'journal : rien de plus avant une minute')
    for _ = 1, 3 do S.ouvrir(1) end
    T.equal(S.refusJournalises(), 3, 'journal : une nouvelle ligne après une minute')
end

-- Le journal repart de zéro pour un joueur qui se reconnecte.
do
    local S = nouveauServeur()
    for _ = 1, 2 do
        S.connecter(1)
        S.changerMode(1, 'attack')
        S.ouvrir(1)
        S.deconnecter(1)
    end
    T.equal(S.refusJournalises(), 2, 'reconnexion : le refus est de nouveau journalisé')
end

-- Connecté mais pas encore placé dans un mode.
do
    local S = nouveauServeur()
    S.presents[1] = true
    S.ouvrir(1)
    T.equal(S.mondes[1], nil, 'sans mode : le monde ne change pas')
    T.equal(S.menus(1), 0, 'sans mode : le menu ne s’ouvre pas')
end

-- Le mode est vérifié au moment du changement : partie lancée, ou joueur parti,
-- pendant n'importe laquelle des requêtes SQL de l'ouverture.
do
    local S = nouveauServeur()
    S.connecter(1)
    S.ouvrir(1)
    local requetes = S.requetes
    T.check(requetes >= 3, 'ouverture : plusieurs requêtes SQL (' .. requetes .. ')')
    for k = 1, requetes do
        S = nouveauServeur()
        S.connecter(1)
        S.lent = true
        S.ouvrir(1)
        for _ = 1, k - 1 do S.repondre() end
        T.equal(#S.attentes, 1, ('requête %d : ouverture en attente'):format(k))
        S.changerMode(1, 'attack')
        S.finirRequetes()
        T.equal(S.mondes[1], MONDES.attack, ('requête %d : le monde du match ne change pas'):format(k))
        T.equal(S.menus(1), 0, ('requête %d : le menu ne s’ouvre pas en match'):format(k))

        S = nouveauServeur()
        S.connecter(1)
        S.lent = true
        S.ouvrir(1)
        for _ = 1, k - 1 do S.repondre() end
        S.deconnecter(1)
        S.finirRequetes()
        T.equal(S.mondes[1], nil, ('requête %d : rien pour un joueur parti'):format(k))
        T.equal(S.menus(1), 0, ('requête %d : pas de menu pour un joueur parti'):format(k))
        T.equal(S.messagesLobby() + S.refusJournalises(), 0, ('requête %d : ni message ni journal pour un joueur parti'):format(k))
    end
end

-- ------------------------------------------------------------ critères 2 et 4 : changement de mode
for _, inventaireDabord in ipairs({ true, false }) do
    for _, mode in ipairs({ 'attack', 'redzone' }) do
        local nom = ('%s (%s)'):format(mode, inventaireDabord and 'inventaire d’abord' or 'lobby d’abord')
        local S = nouveauServeur()
        S.inventaireDabord = inventaireDabord
        S.connecter(1)
        S.ouvrir(1)
        S.changerMode(1, mode)
        T.equal(S.mondes[1], MONDES[mode], nom .. ' : dans le monde du match, pas dans l’ancien')
        S.enregistrer(1)
        T.equal(#S.customs, 0, nom .. ' : session effacée, rien ne s’enregistre')
        S.fermer(1)
        T.equal(S.mondes[1], MONDES[mode], nom .. ' : customClosed ne touche pas un joueur en match')
        S.changerMode(1, 'lobby')
        S.fermer(1)
        T.equal(S.mondes[1], S.mondeLobby(1), nom .. ' : de retour au lobby, monde de son escouade')
        S.enregistrer(1)
        T.equal(#S.customs, 0, nom .. ' : l’ancienne session ne revient pas')
    end
end

-- Aller-retour : la session ouverte avant le match ne sert plus après.
do
    local S = nouveauServeur()
    S.connecter(1)
    S.ouvrir(1)
    S.changerMode(1, 'attack')
    S.changerMode(1, 'lobby')
    S.enregistrer(1)
    T.equal(#S.customs, 0, 'aller-retour : session effacée')
end

-- Chacun des deux événements suffit à effacer la session, sans changer le monde.
-- Le numéro de joueur peut arriver en texte (gf_lobby l'accepte aussi).
for _, cas in ipairs({ { 'gf:modeLeft', 1 }, { 'gf:modeJoined', 1 }, { 'gf:modeLeft', '1' }, { 'gf:modeJoined', '1' } }) do
    local nom, id = cas[1], cas[2]
    local S = nouveauServeur()
    S.connecter(1)
    S.connecter(2)
    S.ouvrir(1)
    S.ouvrir(2)
    S.modes[1], S.mondes[1] = 'attack', MONDES.attack
    for _, fn in ipairs(S.inventaire.events[nom] or {}) do fn(id, 'attack') end
    T.equal(S.mondes[1], MONDES.attack, nom .. ' : le monde ne change pas')
    S.modes[1] = 'lobby'
    S.enregistrer(1)
    T.equal(#S.customs, 0, nom .. ' : session effacée')
    S.enregistrer(2)
    T.equal(#S.customs, 1, nom .. ' : la session de l’autre joueur reste')
end

-- gf_core émet gf:modeLeft alors que le joueur est encore noté au lobby, et
-- place lui-même le joueur : la custom ne doit changer le monde dans aucun cas.
for _, nom in ipairs({ 'gf:modeLeft', 'gf:modeJoined' }) do
    local S = nouveauServeur()
    S.connecter(1)
    S.ouvrir(1)
    local prive = S.mondes[1]
    for _, fn in ipairs(S.inventaire.events[nom] or {}) do fn(1, 'lobby') end
    T.equal(S.mondes[1], prive, nom .. ' encore au lobby : la custom ne change pas le monde')
end

-- Sans menu ouvert, customClosed ne déplace personne (admin au lobby qui suit
-- un joueur dans un autre monde).
do
    local S = nouveauServeur()
    S.connecter(1)
    S.mondes[1] = MONDES.attack
    S.fermer(1)
    T.equal(S.mondes[1], MONDES.attack, 'customClosed sans menu : le monde ne change pas')
end

-- Même sans événement reçu, fermer ne sort jamais un joueur d'un match.
do
    local S = nouveauServeur()
    S.connecter(1)
    S.ouvrir(1)
    S.modes[1], S.mondes[1] = 'redzone', MONDES.redzone
    S.fermer(1)
    T.equal(S.mondes[1], MONDES.redzone, 'mode changé sans événement : monde du match conservé')
    S.modes[1] = 'lobby'
    S.enregistrer(1)
    T.equal(#S.customs, 0, 'mode changé sans événement : la session est quand même fermée')
end

-- Déconnexion pendant la custom : le numéro de joueur repart sans session.
do
    local S = nouveauServeur()
    S.connecter(1)
    S.ouvrir(1)
    S.presents[1], S.modes[1] = nil, nil
    S.inventaire.env.source = 1
    for _, fn in ipairs(S.inventaire.events.playerDropped) do fn() end
    S.presents[1], S.modes[1] = true, 'lobby'
    S.enregistrer(1)
    T.equal(#S.customs, 0, 'déconnexion : session effacée')
end

-- ------------------------------------------------------------ critère 3 : monde d'aujourd'hui
do
    local S = nouveauServeur()
    for src = 1, 3 do
        S.connecter(src)
        S.personnage(src)
    end
    local avant = S.mondeLobby(2)
    S.ouvrir(2)
    S.rejoindre(1, 2)
    T.equal(S.escouade(2), S.escouade(1), 'escouade rejointe pendant la custom')
    S.fermer(2)
    T.equal(S.mondes[2], S.mondes[1], 'escouade rejointe : monde de la nouvelle escouade')
    T.check(S.mondes[2] ~= avant, 'escouade rejointe : plus l’ancien monde')

    S.ouvrir(2)
    S.net(S.lobby, 'gf_lobby:kickMember', 1, { id = 2 })
    S.fermer(2)
    T.equal(S.mondes[2], S.mondeLobby(2), 'exclu pendant la custom : monde de sa nouvelle escouade')
    T.check(S.mondes[2] ~= S.mondes[1], 'exclu pendant la custom : séparé de l’ancienne escouade')

    -- Escouade quittée puis match puis lobby : seul le monde actuel compte.
    S.rejoindre(1, 2)
    S.ouvrir(2)
    S.net(S.lobby, 'gf_lobby:leaveParty', 2)
    S.ouvrir(2)
    S.fermer(2)
    T.equal(S.mondes[2], S.mondeLobby(2), 'escouade quittée : monde de sa nouvelle escouade')
end

-- gf_lobby : l'export ne replace qu'un joueur du lobby.
do
    local S = nouveauServeur()
    S.connecter(1)
    local replacer = S.lobby.provided.RestoreLobbyWorld
    T.check(type(replacer) == 'function', 'gf_lobby fournit RestoreLobbyWorld')
    if replacer then
        S.mondes[1] = 999
        T.equal(replacer(1), true, 'RestoreLobbyWorld : joueur du lobby replacé')
        T.equal(S.mondes[1], S.mondeLobby(1), 'RestoreLobbyWorld : monde de son escouade')
        S.changerMode(1, 'attack')
        T.equal(replacer(1), false, 'RestoreLobbyWorld : refusé en match')
        T.equal(S.mondes[1], MONDES.attack, 'RestoreLobbyWorld : monde du match conservé')
        T.equal(replacer(42), false, 'RestoreLobbyWorld : joueur inconnu')
        S.changerMode(1, 'lobby')
        S.lobby.env.GfLobbyEtat.Players[1].partyId = nil
        T.equal(replacer(1), false, 'RestoreLobbyWorld : joueur sans escouade')
    end
end

-- gf_lobby absent ou en panne : monde de base du mode lobby.
do
    local coreEnv = F.sandbox({ globals = { vector3 = function() return {} end } })
    coreEnv:load(BASE .. 'gf_core/config.lua')
    coreEnv:load(BASE .. 'gf_core/config_serveur.lua')
    local mondeBase = coreEnv.env.Config.Modes.lobby.bucket
    for _, panne in ipairs({ 'arrêté', 'en panne', 'joueur inconnu' }) do
        local S = nouveauServeur()
        S.connecter(1)
        S.ouvrir(1)
        if panne == 'arrêté' then S.lobbyDemarre = false
        elseif panne == 'en panne' then S.lobbyPanne = true
        else S.lobby.env.GfLobbyEtat.Players[1].inLobby = false end
        S.fermer(1)
        T.equal(S.mondes[1], mondeBase, 'gf_lobby ' .. panne .. ' : monde de base du lobby')
        local erreurs = 0
        for _, ligne in ipairs(S.journal) do
            if ligne:find('gf_lobby en panne', 1, true) then erreurs = erreurs + 1 end
        end
        T.equal(erreurs, panne == 'en panne' and 1 or 0, 'gf_lobby ' .. panne .. ' : erreur au journal seulement en panne')
    end
end

-- ------------------------------------------------------------ arrêt de la ressource
do
    local S = nouveauServeur()
    for src = 1, 4 do S.connecter(src) end
    for src = 1, 3 do S.ouvrir(src) end
    S.modes[2], S.mondes[2] = 'attack', MONDES.attack
    local prive1 = S.mondes[1]
    S.arreter('gf_autre')
    T.equal(S.mondes[1], prive1, 'arrêt d’une autre ressource : rien ne bouge')
    S.arreter('gf_inventory')
    T.equal(S.mondes[1], S.mondeLobby(1), 'arrêt : le joueur 1 retrouve son escouade')
    T.equal(S.mondes[3], S.mondeLobby(3), 'arrêt : le joueur 3 retrouve son escouade')
    T.equal(S.mondes[2], MONDES.attack, 'arrêt : un joueur en match n’est pas touché')
end
-- gf_core ne répond pas pour un joueur : les autres sont quand même replacés.
for enPanne = 1, 3 do
    local S = nouveauServeur()
    for src = 1, 3 do
        S.connecter(src)
        S.ouvrir(src)
    end
    local prive = S.mondes[enPanne]
    S.corePanne = enPanne
    S.arreter('gf_inventory')
    for src = 1, 3 do
        local attendu = src == enPanne and prive or S.mondeLobby(src)
        T.equal(S.mondes[src], attendu, ('arrêt, gf_core en panne pour %d : joueur %d'):format(enPanne, src))
    end
    local vu = false
    for _, ligne in ipairs(S.journal) do vu = vu or ligne:find('gf_core arrêté', 1, true) ~= nil end
    T.check(vu, 'arrêt, gf_core en panne : erreur au journal')
end

-- ------------------------------------------------------------ PS-15 : numéros de mondes
-- Le joueur 1 reste connecté pendant que 5 000 autres passent : le suivant
-- reçoit l'escouade 5001, donc le monde 6001.
do
    local S = nouveauServeur()
    S.connecter(1)
    for src = 2, 5000 do
        S.connecter(src)
        S.deconnecter(src)
    end
    S.connecter(5001)
    S.ouvrir(1)
    T.check(S.mondes[1] ~= S.mondes[5001],
        ('garage du joueur 1 et escouade %d : mondes différents (%d)'):format(S.escouade(5001), S.mondes[5001]))
    -- 500 000 escouades : 69 jours sans redémarrage à 300 par heure.
    T.check(S.mondes[1] > S.base + 500000, 'garages au-dessus de 500 000 escouades')
    T.check(mondePrive(65535) <= 2147483647, 'numéro de monde accepté par FXServer (entier 32 bits)')
    T.check(mondePrive(1) ~= mondePrive(2), 'un monde privé par joueur')
end

-- Deux adresses successives du même compte, un autre compte à l'ancienne
-- adresse et deux UID dont les bits faibles coïncident.
do
    local S = nouveauServeur()
    S.identites = {[1]=700,[4]=700,[7]=700+65536,[8]=4294967295}
    S.connecter(1)
    S.ouvrir(1)
    local premier = S.mondes[1]
    S.deconnecter(1)
    S.connecter(4)
    S.ouvrir(4)
    T.equal(S.mondes[4],premier,'garage indépendant de l’adresse de connexion')
    S.identites[4]=701
    S.enregistrer(4)
    T.equal(#S.customs,0,'aucun enregistrement par un autre compte à la même adresse')
    S.fermer(4)
    T.equal(S.mondes[4],premier,'ancienne fermeture sans effet sur la nouvelle visite')
    S.identites[4]=700
    for _,src in ipairs({7,8}) do S.connecter(src) S.ouvrir(src) end
    T.check(S.mondes[4]~=S.mondes[7] and S.mondes[4]~=S.mondes[8] and S.mondes[8]~=S.mondes[7],
        'garages séparés même en cas de collision')
    T.check(S.mondes[8]>1000000 and S.mondes[8]<=2147483647,'grand UID dans les limites du moteur')
end

for _, meme in ipairs({true, false}) do
    local S = nouveauServeur()
    S.connecter(1)
    S.ouvrir(1)
    local ancienne = S.edition(1)
    S.identites, S.jetons = {[1] = meme and 1 or 202}, {[1] = 'autre-visite'}
    S.ouvrir(1)
    local courante = S.edition(1)
    T.check(courante and courante ~= ancienne, 'la visite suivante reçoit sa propre édition')
    S.inventaire.env.source = 1
    for _, fn in ipairs(S.inventaire.events.playerDropped) do fn() end
    S.inventaire:advance(1)
    S.net(S.inventaire, 'gf_inventory:customClosed', 1, ancienne)
    T.check(S.mondes[1] > 1000000, 'ancienne édition sans effet après un départ tardif')
    S.enregistrer(1)
    T.equal(#S.customs, 1, 'enregistrement du nouveau titulaire, même compte ' .. tostring(meme))
    S.fermer(1)
    T.check(S.mondes[1] <= 1000000, 'le titulaire peut revenir au lobby, même compte ' .. tostring(meme))
end

-- Si gf_db rouvre la visite, le client doit sortir explicitement de
-- l'édition interrompue et pouvoir recommencer sur le bon compte.
do
    local S=nouveauServeur()
    S.connecter(1)
    S.ouvrir(1)
    local edition=S.edition(1)
    local avant=#S.inventaire.sent
    S.jetons={[1]='suivante'}
    S.evenement('gf_db:sessionRouverte',1,'fivem:100001','ancienne')
    T.equal(#S.inventaire.sent,avant,'annonce périmée sans effet')
    S.evenement('gf_db:sessionRouverte',1,'fivem:100001','suivante')
    local event=S.inventaire.sent[avant+1] or {}
    T.equal(event.nom,'gf_vehicles:annulerCustom','ordre de fermeture après réouverture')
    T.equal(event.cible,1,'ordre à la bonne visite')
    T.check(event.args and event.args[1]==edition,'seule la précédente édition est invalidée')
    T.check(((S.messages[1] or {}).texte or ''):find('rouvrir',1,true)~=nil,'réouverture indiquée au joueur')
    T.equal(S.mondes[1],S.mondeLobby(1),'retour dans le monde du lobby')
    S.enregistrer(1)
    T.equal(#S.customs,0,'ancienne édition ignorée')
    S.ouvrir(1)
    T.check(S.edition(1)~=edition,'référence renouvelée')
    S.net(S.inventaire,'gf_inventory:saveVehicleCustom',1,'gt',{},edition)
    S.net(S.inventaire,'gf_inventory:customClosed',1,edition)
    T.equal(#S.customs,0,'pas de sauvegarde tardive après réouverture')
    T.check(S.mondes[1]~=S.mondeLobby(1),'pas de fermeture tardive')
    S.evenement('gf_db:sessionRouverte',1,'fivem:100001','suivante')
    S.enregistrer(1)
    T.equal(#S.customs,1,'nouvelle édition utilisable')
    S.identites={[1]=2}
    S.evenement('gf_db:sessionRouverte',1,'fivem:100002','suivante')
    T.equal(#S.messages,2,'aucun message pour un autre titulaire')
end

-- ------------------------------------------------------------ propriété : suites au hasard
for graine = 1, 150 do
    local etat = graine * 2654435761 % 4294967296
    local function hasard(n)
        etat = (etat * 1103515245 + 12345) % 2147483648
        return (etat // 65536) % n + 1
    end
    local S = nouveauServeur()
    local N = 4
    local historique = {}
    local ferme = {} -- [src] = true tant que le joueur n'a rien ouvert depuis
    for src = 1, N do
        S.connecter(src)
        S.personnage(src)
        ferme[src] = true
    end
    local actions = {
        ouvrir = function(src) ferme[src] = false S.ouvrir(src) end,
        fermer = function(src)
            S.fermer(src)
            if #S.attentes == 0 then ferme[src] = true end
        end,
        enregistrer = function(src) S.enregistrer(src) end,
        match = function(src) S.changerMode(src, hasard(2) == 1 and 'attack' or 'redzone') end,
        lobby = function(src)
            if S.changerMode(src, 'lobby') and #S.attentes == 0 then ferme[src] = true end
        end,
        inviter = function(src)
            local autre = hasard(N)
            local groupe = S.lobby.env.GfLobbyEtat.Players[src]
            if groupe and groupe.partyId and autre ~= src then S.rejoindre(src, autre) end
        end,
        quitter = function(src) S.net(S.lobby, 'gf_lobby:leaveParty', src) end,
        exclure = function(src) S.net(S.lobby, 'gf_lobby:kickMember', src, { id = hasard(N) }) end,
        reconnecter = function(src)
            S.deconnecter(src)
            S.connecter(src)
            S.personnage(src)
            if #S.attentes == 0 then ferme[src] = true end
        end,
        lent = function() S.lent = not S.lent if not S.lent then S.finirRequetes() end end,
        repondre = function() S.repondre() end,
        ordre = function() S.inventaireDabord = not S.inventaireDabord end,
    }
    local noms = {}
    for nom in pairs(actions) do noms[#noms + 1] = nom end
    table.sort(noms)
    local probleme
    for _ = 1, 60 do
        local nom, src = noms[hasard(#noms)], hasard(N)
        historique[#historique + 1] = nom .. src
        actions[nom](src)
        for joueur = 1, N do
            local mode, monde = S.modes[joueur], S.mondes[joueur]
            if mode ~= 'lobby' then
                if monde ~= MONDES[mode] then probleme = ('joueur %d en %s dans le monde %s'):format(joueur, mode, monde) end
            elseif ferme[joueur] and monde ~= S.mondeLobby(joueur) then
                probleme = ('joueur %d au lobby, menu fermé, dans le monde %s au lieu de %s')
                    :format(joueur, monde, S.mondeLobby(joueur))
            elseif monde < 100000 and monde ~= S.mondeLobby(joueur) then
                probleme = ('joueur %d au lobby dans un monde étranger : %s'):format(joueur, monde)
            end
        end
        if probleme then break end
    end
    if probleme then
        T.check(false, ('graine %d : %s après %s'):format(graine, probleme, table.concat(historique, ' ')))
        break
    end
    T.check(true, 'graine ' .. graine)
end

T.finish('Monde de la custom de voiture')
