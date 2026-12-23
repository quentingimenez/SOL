-- La durée de validité de l'adhésion glisse à chaque connexion acceptée.
-- Celle de la photo reste ancrée à la dernière vraie réponse Discord.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')
local dossier = 'server-data/resources/[sol]/gf_discord/'

local function identifiant(n)
    return ('%018d'):format(n)
end

local function serveur()
    local sb = F.sandbox({ resource = 'gf_discord' })
    local env = sb.env
    local cfg = { gf_discord_bot_token = 'factice', gf_discord_guild_id = identifiant(9999) }
    sb.appels, sb.visites = 0, 0
    env.os = { time = function() return 1000000 + sb.now // 1000 end }
    env.GetConvar = function(nom, defaut) return cfg[nom] or defaut end
    env.json = { decode = function(id)
        return { user = { id = id, username = 'nom', avatar = 'image', global_name = 'alias', autre = 'ignoré' } }
    end }
    env.print = function() end
    -- Compter les entrées parcourues pendant les connexions rapprochées.
    env.pairs = function(t)
        return function(tableau, cle)
            local k, v = next(tableau, cle)
            if k then sb.visites = sb.visites + 1 end
            return k, v
        end, t, nil
    end
    sb:load(dossier .. 'acces.lua')
    sb:load(dossier .. 'server.lua')

    function sb:entree(id, code, admin)
        local trace = {}
        env.GetPlayerIdentifiers = function() return id and { 'discord:' .. id } or {} end
        env.IsPlayerAceAllowed = function() return admin end
        env.Wait = function(ms) trace[#trace + 1] = 'wait' .. ms end
        env.PerformHttpRequest = function(_, repondre)
            self.appels = self.appels + 1
            if code == 'attente' then self.repondre = repondre
            else repondre(code or 200, code == 404 and '{"code":10007}' or id) end
        end
        self:emit('playerConnecting', 'test', nil, {
            defer = function() trace[#trace + 1] = 'defer' end,
            update = function() trace[#trace + 1] = 'update' end,
            done = function(refus) trace[#trace + 1] = refus and 'refus' or 'admis' end,
        })
        return trace
    end
    return sb
end

local admis = { 'defer', 'wait0', 'update', 'wait0', 'admis' }
local refus = { 'defer', 'wait0', 'update', 'wait0', 'refus' }

do
    local sb = serveur()
    local id = identifiant(1)
    T.deepEqual(sb:entree(nil), refus, 'Discord non lié')
    T.deepEqual(sb:entree(nil, nil, true), admis, 'administrateur')
    T.equal(sb.appels, 0, 'aucune requête dans ces deux cas')
    T.deepEqual(sb:entree(id), admis, 'membre confirmé')
    sb:advance(299000)
    T.deepEqual(sb:entree(id), admis, 'adhésion encore fraîche juste avant expiration')
    T.deepEqual(sb.provided.ProfilMembre(id), {
        id = id, username = 'nom', avatar = 'image', global_name = 'alias',
    }, 'uniquement les données publiques')
    sb:advance(1000)
    T.equal(sb.appels, 1, 'une seule requête avant cinq minutes')
    T.equal(sb.provided.ProfilMembre(id), nil, 'le profil expire après cinq minutes même en cas de reconnexion')
    T.deepEqual(sb:entree(id), admis, 'la nouvelle adhésion doit être vérifiée')
    T.equal(sb.appels, 2, 'nouvelle réponse exigée à cinq minutes')
    T.check(sb.provided.ProfilMembre(id) ~= nil, 'profil et adhésion renouvelés ensemble')
    sb:advance(300000)
    T.deepEqual(sb:entree(id, 404), refus, 'accès revérifié dès cinq minutes sans connexion')
    T.deepEqual(sb:entree(id, 503), admis, 'panne extérieure sans mise en cache')
    local trace = sb:entree(id, 'attente')
    T.equal(sb.appels, 5, 'ni le refus ni la panne ne dispensent du contrôle')
    sb:advance(7999)
    T.equal(#trace, 4, 'attente de Discord')
    sb:advance(1)
    T.deepEqual(trace, admis, 'fin du report après huit secondes')
    sb.repondre(200, id)
    T.deepEqual(trace, admis, 'une seule décision en cas de réponse tardive')
    T.equal(sb.provided.ProfilMembre(id), nil, 'aucun profil issu de la réponse tardive')
end

do
    local sb = serveur()
    local id = identifiant(2)
    sb:entree(nil, nil, true)
    sb:advance(1000)
    sb:entree(id)
    sb:advance(299000)
    sb:entree(nil, nil, true)
    T.check(sb.provided.ProfilMembre(id) ~= nil, 'profil encore valide pendant le balayage')
    sb:advance(1000)
    T.equal(sb.provided.ProfilMembre(id), nil, 'profil expiré entre deux balayages')
    T.deepEqual(sb:entree(id, 404), refus, 'adhésion expirée entre deux balayages')
end

do
    local sb = serveur()
    local profils = setmetatable({}, { __mode = 'v' })
    local function restants()
        collectgarbage('collect')
        local n = 0
        for _ in pairs(profils) do n = n + 1 end
        return n
    end
    for i = 1, 1000 do
        local id = identifiant(i)
        sb:entree(id)
        profils[i] = sb.provided.ProfilMembre(id)
    end
    T.equal(restants(), 1000, 'tous les profils récents sont conservés')
    T.equal(sb.visites, 0, 'aucun parcours par joueur pendant le pic de connexions')
    sb:advance(299000)
    local recent = identifiant(1001)
    sb:entree(recent)
    T.equal(sb.visites, 0, 'aucun balayage anticipé')
    T.equal(restants(), 1000, 'tous les profils restent valides à 299 secondes')
    sb:advance(1000)
    sb:entree(identifiant(1002))
    T.equal(restants(), 0, 'les mille profils expirés sont libérés dès le balayage')
    T.check(sb.provided.ProfilMembre(recent) ~= nil, 'le balayage conserve un profil récent')
    local visites = sb.visites
    sb:entree(recent)
    T.equal(sb.visites, visites, 'pas de deuxième balayage dans la même seconde')
    T.equal(sb.appels, 1002, 'adhésion récente conservée')
    sb.visites = 0
    sb:advance(300000)
    sb:entree(nil, nil, true)
    T.check(sb.visites <= 4, 'les mille anciens membres sont aussi sortis du cache')
    T.equal(#sb.timeouts, 0, 'aucune minuterie de purge par identifiant')
    T.equal(#sb.threads, 0, 'aucun fil permanent')
end

T.finish('Cache Discord')
