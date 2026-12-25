-- Un même numéro de joueur accueille 1 000 comptes différents. Les profils
-- ne sont retenus ici que par référence faible, comme après leur déconnexion.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T, F = require('assert'), require('fivem')
local DEBUT, SIX_HEURES = 100000, 6 * 3600

local function serveur()
    local s = {
        temps = DEBUT, membre = true, photo = true, visites = 0,
        ids = {}, requetes = {}, appels = 0,
    }
    local options = {
        resource = 'gf_lobby',
        exports = { gf_db = require('comptes')({}, function(src)
            local ids = s.ids[src]
            if not ids then return end
            for _,id in ipairs(ids) do
                if id:match('^fivem:') then return id,tostring(ids),src end
            end
            return 'fivem:'..(500000+src),tostring(ids),src
        end), gf_discord = { ProfilMembre = function(_, id)
            if s.membre then return { id = id, avatar = s.photo and 'image' .. id or nil } end
        end } },
        globals = {
            GetPlayerName = function(src) return s.ids[src] and 'Test' end,
            GetPlayerIdentifiers = function(src) return s.ids[src] end,
            GetResourceState = function() return 'started' end,
            GetConvar = function() return 'fictif' end,
            os = { time = function() return s.temps end },
            json = { decode = function() return s.reponse end },
            PerformHttpRequest = function(url, callback)
                s.requetes[#s.requetes + 1] = { url = url, callback = callback }
                s.appels = s.appels + 1
            end,
            -- Coût des parcours de tables, sans dépendre de la vitesse du poste.
            pairs = function(t)
                local function suivant(tab, cle)
                    local k, v = next(tab, cle)
                    if k then s.visites = s.visites + 1 end
                    return k, v
                end
                return suivant, t
            end,
        },
    }
    local sb = F.sandbox(options)
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    sb:load('server-data/resources/[sol]/gf_lobby/queue.lua')
    sb:load('server-data/resources/[sol]/gf_lobby/etat.lua')
    sb:load('server-data/resources/[sol]/gf_lobby/cfx.lua')
    sb:load('server-data/resources/[sol]/gf_lobby/cfx_serveur.lua')
    s.sb, s.profil = sb, sb.provided.GetCfxProfile
    function s:arriver(src, ...)
        self.ids[src] = { ... }
        options.source = src
        sb:emit('playerJoining')
        return self.profil(src)
    end
    function s:partir(src)
        self.ids[src], options.source = nil, src
        sb:emit('playerDropped')
    end
    function s:repondre(code, corps)
        local requete = table.remove(self.requetes, 1)
        requete.callback(code, corps)
    end
    return s
end

local function vivants(refs)
    collectgarbage('collect')
    local n = 0
    for _ in pairs(refs) do n = n + 1 end
    return n
end

local function memoire()
    collectgarbage('collect')
    return collectgarbage('count')
end

do
    local s, refs = serveur(), setmetatable({}, { __mode = 'v' })
    for i = 1, 1000 do
        refs[i] = s:arriver(1, 'discord:' .. i, 'fivem:' .. i)
        s:partir(1)
    end
    T.equal(vivants(refs), 1000, 'les profils frais restent disponibles')
    T.equal(#s.sb.timeouts, 0, 'ni minuterie par compte, ni réveil périodique')
    T.equal(#s.sb.threads, 0, 'pas de boucle au repos')
    s.temps, s.membre = DEBUT + SIX_HEURES - 1, false
    T.equal(s:arriver(2, 'discord:1'), refs[1], 'profil encore frais à six heures moins une seconde')
    T.equal(s.appels, 0, 'priorité Discord préservée, pas de requête distante')
    T.equal(s.visites, 0, 'aucune visite complète avant la première échéance')
    s.temps = DEBUT + SIX_HEURES
    T.equal(s:arriver(3, 'discord:2'), nil, 'profil à renouveler à six heures exactement')
    T.equal(s.appels, 1, 'consultation du profil expiré')
    T.equal(vivants(refs), 1, 'le profil du joueur présent est le seul encore retenu')
    T.check(s.profil(2) and s.profil(2).avatar:find('image1.png', 1, true), 'photo en cours inchangée')
    s:partir(2)
    T.equal(vivants(refs), 0, 'plus aucun ancien profil après le dernier départ')
    T.check(s.visites <= 2000, 'pas de parcours complet à chaque arrivée')
end

do
    local s = serveur()
    s.photo = false
    for i = 1, 1000 do
        assert(not s:arriver(1, 'discord:' .. i))
        s:partir(1)
    end
    s.temps, s.membre = DEBUT + 59, false
    T.equal(s:arriver(1, 'discord:123'), nil, 'une absence ne devient jamais un profil')
    T.equal(s.appels, 0, 'absence gardée jusqu’à 59 secondes incluses')
    s:partir(1)
    -- Une absence n'a pas d'objet profil à suivre par référence faible.
    -- Même en ne comptant que 32 octets par entrée, 1 000 absences expirées
    -- libèrent plus de 30 Kio, au-delà des variations des requêtes en cours.
    local avant = memoire()
    s.temps = DEBUT + 60
    s:arriver(1, 'discord:234')
    T.equal(s.appels, 1, 'absence redemandée dès la soixantième seconde')
    local liberee = avant - memoire()
    T.check(liberee > 30, ('libération de 1 000 absences expirées, %.1f Kio récupérés'):format(liberee))
end

do
    -- Une purge qui laisse une photo fraîche doit aussi prévoir son retrait,
    -- même si les arrivées suivantes n'apportent plus aucun profil.
    local s, refs = serveur(), setmetatable({}, { __mode = 'v' })
    refs[1] = s:arriver(1, 'discord:1')
    s:partir(1)
    s.photo = false
    s:arriver(1, 'discord:2')
    s:partir(1)
    s.temps = DEBUT + 60
    s:arriver(2)
    T.equal(vivants(refs), 1, 'profil à conserver après la première purge')
    s.temps = DEBUT + SIX_HEURES
    s:arriver(3)
    T.equal(vivants(refs), 0, 'deuxième purge sans nouvelle photo')
end

do
    -- Chaque seconde, une absence expire et une autre est mémorisée.
    -- Une lecture doit respecter sa durée même entre deux nettoyages.
    local s = serveur()
    s.photo = false
    for i = 1, 60 do
        s.temps = DEBUT + i
        s:arriver(1, 'discord:' .. i)
        s:partir(1)
    end
    s.membre = false
    for i = 1, 60 do
        s.temps = DEBUT + i + 60
        s:arriver(1, 'discord:' .. i)
        assert(s.appels == i, 'absence expirée du compte ' .. i)
        s:repondre(404)
        s:partir(1)
    end
    T.check(s.visites <= 120, 'aucun balayage de la table à chaque échéance rapprochée')
end

do
    local s = serveur()
    s:arriver(1, 'fivem:11', 'steam:110000100000000')
    s:arriver(2, 'fivem:22', 'steam:110000100000001')
    s.sb:advance(1499)
    T.equal(s.appels, 0, 'regroupement du forum encore ouvert')
    s.sb:advance(1)
    T.equal(s.appels, 1, 'une requête forum pour les deux arrivées')
    s.reponse = { users = { { id = 11, avatar_template = '/user_avatar/sol/{size}/1.png' } } }
    s:repondre(200, 'forum')
    T.equal(s.profil(1).source, 'cfx', 'photo du forum avant Steam')
    T.check(s.requetes[1].url:find('steamcommunity.com', 1, true), 'sans carte, repli Steam')
    s:repondre(200, '<profile><avatarFull>https://avatars.fastly.steamstatic.com/photo.jpg</avatarFull></profile>')
    T.equal(s.profil(2).source, 'steam', 'photo Steam en dernier recours')
    s:partir(2)
    s.temps = DEBUT + 60
    s:arriver(3, 'fivem:22', 'steam:110000100000001')
    s.sb:advance(1500)
    T.equal(s.appels, 3, 'la seule absence du forum a expiré')
    s:repondre(200, 'forum')
    T.equal(s.profil(3).source, 'steam', 'la photo Steam encore fraîche est toujours utilisable')
    T.equal(s.appels, 3, 'aucun deuxième appel Steam')
end

do
    local s = serveur()
    s:arriver(1, 'fivem:33')
    s.sb:advance(1500)
    s:partir(1)
    s:arriver(1, 'discord:44')
    s.reponse = { users = { { id = 33, avatar_template = '/user_avatar/sol/{size}/1.png' } } }
    s:repondre(200, 'forum')
    T.equal(s.profil(1).source, 'discord', 'une ancienne réponse ne remplace pas le joueur suivant')
    T.equal(s:arriver(2, 'fivem:33').source, 'cfx', 'la carte reste liée au bon identifiant')
    T.equal(s.appels, 1, 'carte du bon identifiant disponible sans nouvelle requête')
end

do
    local s = serveur()
    s:arriver(1, 'fivem:77')
    s.sb:advance(1500)
    local ancienne = table.remove(s.requetes, 1)
    s:partir(1)
    s:arriver(5, 'fivem:77')
    s.sb:advance(1500)
    s.reponse = { users = { { id = 77, avatar_template = '/user_avatar/sol/{size}/2.png' } } }
    s:repondre(200, 'forum')
    local recente = assert(s.profil(5)).avatar
    s.reponse.users[1].avatar_template = '/user_avatar/sol/{size}/1.png'
    ancienne.callback(200, 'forum')
    T.equal(s.profil(5).avatar, recente, 'une visite terminée ne remplace pas le profil courant')
    s:partir(5)
    T.equal(s:arriver(6, 'fivem:77').avatar, recente, 'carte de la dernière visite en cache')
    T.equal(s.appels, 2, 'cache réutilisé après les réponses désordonnées')
end

do
    local s = serveur()
    s:arriver(7, 'discord:11')
    local courant = assert(s:arriver(7, 'discord:22'))
    s.sb:emit('playerDropped')
    s.sb:advance(1)
    T.equal(s.profil(7), courant, 'le départ ancien ne retire pas le profil actif')
    s:partir(7)
    s.sb:advance(1)
    T.equal(s.profil(7), nil, 'le vrai départ retire le profil')
end

T.finish('Durées et mémoire des profils du lobby')
