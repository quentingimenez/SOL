-- Le véritable handler playerConnecting avec horloge, réseau et deferrals pilotés.
local root = os.getenv('GF_ROOT') or '.'
package.path = root .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local ID, AUTRE = '123456789012345678', '223456789012345678'
local GUILDE, SECONDE_GUILDE = string.rep('3', 18), string.rep('4', 18)
local base = 'server-data/resources/[sol]/gf_discord/'

local function serveur()
    local s = { tick = 0, date = 1000, compte = ID, appels = {}, logs = {}, code = 200 }
    s.config = { gf_discord_bot_token = 'fictif', gf_discord_guild_id = GUILDE }
    local sb = F.sandbox({ resource = 'gf_discord', source = 7, globals = {
        os = { time = function() return s.date end },
        print = function(ligne) s.logs[#s.logs + 1] = ligne end,
        GetConvar = function(nom, defaut) return s.config[nom] or defaut end,
        GetPlayerIdentifiers = function(src)
            assert(src == 7)
            return s.compte and { 'discord:' .. s.compte } or {}
        end,
        IsPlayerAceAllowed = function(src, nom)
            assert(src == 7 and nom == 'sol.admin')
            return s.admin
        end,
        Wait = function(ms)
            assert(ms == 0)
            s.tick = s.tick + 1
            if s.apresAttente then s.apresAttente() end
        end,
        PerformHttpRequest = function(url, rappel)
            s.appels[#s.appels + 1] = { url = url, rappel = rappel }
            if s.code then rappel(s.code, s.corps or s.compte) end
        end,
        json = { decode = function(texte)
            if texte == 'illisible' then error('JSON invalide') end
            return { user = { id = texte, username = 'Essai', avatar = 'image', email = 'privé' } }
        end },
    } })
    sb:load(base .. 'acces.lua')
    sb:load(base .. 'server.lua')
    s.sb, s.profil = sb, sb.provided.ProfilMembre
    function s:connecter()
        local d = { appels = 0 }
        self.sb:emit('playerConnecting', 'Test', nil, {
            defer = function() d.report = self.tick end,
            update = function() d.etape = self.tick end,
            done = function(raison)
                d.fin, d.raison, d.appels = self.tick, raison, d.appels + 1
            end,
        })
        return d
    end
    return s
end

local function verifierFin(d, accepte)
    assert(d.appels == 1, 'done doit être appelé exactement une fois')
    assert(d.report < d.etape and d.etape < d.fin, 'defer, update et done sur trois ticks distincts')
    assert((d.raison == nil) == accepte, 'décision inattendue')
end

local echecs, reussis = 0, 0
local function essai(nom, cas)
    local ok, err = pcall(cas, serveur())
    if not ok then
        print('ÉCHEC ' .. nom .. ' ' .. tostring(err))
        echecs = echecs + 1
    else
        reussis = reussis + 1
    end
end

essai('admin, compte non lié, contrôle désactivé', function(s)
    s.compte, s.admin = nil, true
    verifierFin(s:connecter(), true)
    s.admin = false
    verifierFin(s:connecter(), false)
    s.config.gf_discord_required = 'false'
    assert(s:connecter().report == nil)
    assert(#s.appels == 0)
end)

essai('HTTP 200 immédiat, cache, aucun second done à huit secondes', function(s)
    local a = s:connecter()
    local b = s:connecter()
    s.sb:advance(8000)
    verifierFin(a, true)
    verifierFin(b, true)
    assert(#s.appels == 1)
end)

essai('refus certain seulement pour le membre inconnu, pannes non mémorisées', function(s)
    for _, code in ipairs({ 404, 401, 403, 429, 503, 0 }) do
        s.code, s.corps = code, '{"code":10004}'
        verifierFin(s:connecter(), true)
    end
    s.code, s.corps = 404, '{"code":10007}'
    verifierFin(s:connecter(), false)
    assert(#s.appels == 7 and #s.logs >= 7)
    s.code, s.corps = 503, ID
    verifierFin(s:connecter(), true)
    assert(not s.profil(ID), 'un profil plausible avec un statut d’erreur ne vaut pas vérification')
end)

essai('à 8 s le délai gagne sur une réponse tardive, même sur le même numéro de joueur', function(s)
    s.code = nil
    local a = s:connecter()
    s.sb:advance(7999)
    assert(a.appels == 0)
    s.sb:advance(1)
    s.compte, s.code = AUTRE, 200
    local b = s:connecter()
    s.appels[1].rappel(200, ID)
    verifierFin(a, true)
    verifierFin(b, true)
    assert(not s.profil(ID) and s.profil(AUTRE).id == AUTRE)
end)

essai('identité et privilège saisis avant toute suspension', function(s)
    s.apresAttente = function() s.compte, s.admin = AUTRE, true end
    s:connecter()
    assert(#s.appels == 1 and s.appels[1].url:find(ID, 1, true), 'numéro 7 réattribué')
    assert(not s.profil(AUTRE))
end)

essai('les reconnexions ne repoussent jamais la vérification à 300 s', function(s)
    s:connecter()
    for _, delai in ipairs({ 240, 299 }) do
        s.date = 1000 + delai
        s:connecter()
        local profil = s.profil(ID)
        assert(profil.id == ID and profil.avatar == 'image' and profil.email == nil)
        assert(#s.appels == 1)
    end
    s.date, s.code, s.corps = 1300, 404, '{"code":10007}'
    assert(not s.profil(ID))
    local d = s:connecter()
    assert(#s.appels == 2, 'nouvelle demande obligatoire à cinq minutes')
    verifierFin(d, false)
end)

essai('vraie réponse décalée, trois connexions à 0, 240 et 480 secondes', function(s)
    s.code = nil
    local a = s:connecter()
    s.date = 1004
    s.appels[1].rappel(200, ID)
    s.appels[1].rappel(404, '{"code":10007}')
    assert(a.appels == 1)
    s.date, s.code = 1240, 200
    s:connecter()
    s.date = 1303
    assert(s.profil(ID) and #s.appels == 1)
    s.date = 1480
    s:connecter()
    assert(#s.appels == 2 and s.profil(ID))
end)

essai('pas de réutilisation si le profil est invalide, le serveur change ou l’horloge recule', function(s)
    for _, corps in ipairs({ 'illisible', AUTRE }) do
        s.corps = corps
        s:connecter()
        assert(not s.profil(ID) and not s.profil(AUTRE))
    end
    s.corps = ID
    s:connecter()
    assert(#s.appels == 3 and s.profil(ID))
    s.config.gf_discord_guild_id = SECONDE_GUILDE
    assert(not s.profil(ID))
    s:connecter()
    s.date = 900
    assert(not s.profil(ID))
    s:connecter()
    assert(#s.appels == 5)
end)

essai('purge périodique des profils inactifs, même sans autre connexion', function(s)
    s:connecter()
    s.date = 1360
    s.sb:advance(360000)
    -- Simuler ensuite le retour des deux horloges au début pour distinguer
    -- une vraie purge de la seule vérification de fraîcheur à la lecture.
    s.date, s.sb.now = 1001, 1000
    assert(not s.profil(ID), 'un profil purgé ne réapparaît pas si l’heure est corrigée')
end)

essai('un décalage d’horloge ne prolonge pas les cinq minutes réelles', function(s)
    s:connecter()
    s.date = 1150
    s.sb:advance(299999)
    assert(s.profil(ID))
    s.sb:advance(1)
    assert(not s.profil(ID), 'l’horloge monotone fait aussi expirer le cache')
    s:connecter()
    assert(#s.appels == 2)
end)

essai('une réponse antérieure à un refus plus récent ne rétablit pas le cache', function(s)
    s.code = nil
    local a = s:connecter()
    local b = s:connecter()
    s.appels[2].rappel(404, '{"code":10007}')
    s.appels[1].rappel(200, ID)
    verifierFin(a, true)
    verifierFin(b, false)
    assert(not s.profil(ID), 'aucune fiche obsolète pour le compte refusé')
end)

essai('le transport HTTP échoue avant de planifier une réponse', function(s)
    s.sb.env.PerformHttpRequest = function() error('transport indisponible') end
    local d = s:connecter()
    assert(d.appels == 1, 'aucune raison d’attendre la minuterie si le transport a échoué')
    s.sb:advance(8000)
    verifierFin(d, true)
    assert(not s.profil(ID) and #s.logs >= 1)
end)

essai('cache borné même en cas d’arrivées simultanées', function(s)
    for numero = 1, 4097 do
        s.compte = ('5%017d'):format(numero)
        s:connecter()
    end
    local presents = 0
    for numero = 1, 4097 do
        if s.profil(('5%017d'):format(numero)) then presents = presents + 1 end
    end
    assert(presents == 4096, 'plafond de 4096 entrées')
end)

print(('%d réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
