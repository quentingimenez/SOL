-- =============================================================================
--  Test de gf_audit/server.lua (vrais fichiers du manifeste, faux FiveM) :
--  relevés de position, exceptions venues du serveur, journal sans sanction,
--  limite de débit et coût par joueur.
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/audit_server_test.lua
-- =============================================================================

local racine = os.getenv('GF_ROOT') or '.'
package.path = racine .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local SOL = 'server-data/resources/[sol]/'

-- Scripts serveur du manifeste, dans l'ordre : le test charge ce que FXServer
-- charge, un fichier oublié dans fxmanifest.lua le fait échouer.
local function scriptsDuManifeste()
    local f = assert(io.open(racine .. '/' .. SOL .. 'gf_audit/fxmanifest.lua', 'r'))
    local texte = f:read('a')
    f:close()
    local liste = {}
    for nom in assert(texte:match('server_scripts%s*(%b{})')):gmatch("'([^']+)'") do
        local autre, chemin = nom:match('^@([%w_]+)/(.+)$')
        liste[#liste + 1] = SOL .. (autre and (autre .. '/' .. chemin) or ('gf_audit/' .. nom))
    end
    return liste
end

-- Ouvre gf_audit avec des joueurs simulés : [src] = { x, y, vehicule, silence, sante }.
local function ouvrir(presents)
    local s = { joueurs = {}, vehicules = {}, anomalies = {}, lignes = {}, appels = {}, exports = {}, interdits = {} }
    local passe = false
    s.jetons, s.decalages = {}, {}
    local registre = dofile('tests/lua/lib/comptes.lua')({}, function(route)
        s.lectures = (s.lectures or 0) + 1
        if s.pause then return end
        local uid = (s.decalages[route] or 9000) + route
        return 'fivem:' .. (70000 + uid), s.jetons[route] or 'visite-' .. uid, uid
    end)

    local function compter(nom, fn)
        return function(...)
            s.appels[nom] = (s.appels[nom] or 0) + 1
            return fn(...)
        end
    end
    local function joueurDuPed(ped) return s.joueurs[ped - 1000] end
    local function interdit(nom)
        return function() s.interdits[#s.interdits + 1] = nom end
    end

    local core = setmetatable({}, { __index = function(_, nom)
        return function(_, argument)
            s.exports[nom] = (s.exports[nom] or 0) + 1
            if nom == 'GetPlayersInMode' then return (presents or {})[argument] or {} end
            if nom == 'GetMode' then return 'attack' end
            return nil
        end
    end })

    local sb = F.sandbox({
        resource = 'gf_audit',
        exports = { gf_core = core, gf_db = registre },
        globals = {
            GetResourceState = function() return s.arret and 'stopped' or 'started' end,
            print = function(texte) s.lignes[#s.lignes + 1] = tostring(texte) end,
            GetPlayers = compter('GetPlayers', function()
                local liste = {}
                for src in pairs(s.joueurs) do liste[#liste + 1] = tostring(src) end
                return liste
            end),
            GetPlayerName = function(src) return s.joueurs[src] and 'joueur' .. src or nil end,
            GetPlayerPed = compter('GetPlayerPed', function(src)
                local j = s.joueurs[src]
                if j and j.deconnecte then error('joueur déconnecté') end
                return j and not j.sansPed and 1000 + src or 0
            end),
            GetEntityHealth = compter('GetEntityHealth', function(ped)
                local j = joueurDuPed(ped)
                if j.supprime then error('entité supprimée') end
                return j.sante or 200
            end),
            GetPedArmour = compter('GetPedArmour', function(ped) return joueurDuPed(ped).armure or 0 end),
            IsEntityDead = compter('IsEntityDead', function(ped)
                if joueurDuPed(ped).sansNatifMort then error('natif indisponible') end
                return (joueurDuPed(ped).sante or 200) <= 0
            end),
            GetEntityCoords = compter('GetEntityCoords', function(ped)
                local j = joueurDuPed(ped)
                if j.casse then error('entité invalide') end
                return { x = j.x, y = j.y, z = j.z or 30.0 }
            end),
            GetVehiclePedIsIn = compter('GetVehiclePedIsIn', function(ped, dernier)
                if dernier then return 999 end
                return joueurDuPed(ped).vehicule or 0
            end),
            GetPlayerLastMsg = compter('GetPlayerLastMsg', function(src)
                return s.joueurs[src] and s.joueurs[src].silence or 20
            end),
            NetworkGetEntityFromNetworkId = function(id)
                if id == 7999 then error('entité disparue') end
                return id - 6000
            end,
            DoesEntityExist = function(h) return joueurDuPed(h) ~= nil or s.vehicules[h] ~= nil end,
            GetEntityType = function(h) return joueurDuPed(h) and 1 or 2 end,
            NetworkGetEntityOwner = compter('NetworkGetEntityOwner', function(entite)
                if joueurDuPed(entite) then return s.autre or entite - 1000 end
                return s.vehicules[entite] or -1
            end),
            DropPlayer = interdit('DropPlayer'),
            SetEntityCoords = interdit('SetEntityCoords'),
            SetPlayerRoutingBucket = interdit('SetPlayerRoutingBucket'),
            CancelEvent = interdit('CancelEvent'),
        },
        -- Une passe de boucle par appel de tic() : Wait rend la main une fois.
        overrides = { Wait = function()
            if passe then passe = false else error(F.STOP, 0) end
        end },
    })
    for _, chemin in ipairs(scriptsDuManifeste()) do sb:load(chemin) end
    s.config = sb.env.Config.Audit
    sb.env.AddEventHandler('gf:anomalie', function(a) s.anomalies[#s.anomalies + 1] = a end)
    sb.now = 100000

    function s.tic(n)
        for _ = 1, n or 1 do
            sb.now = sb.now + 1000
            passe = true
            sb:runThread(1)
        end
        return s
    end
    function s.emettre(nom, ...) sb:emit(nom, ...) return s end
    function s.quitter(src)
        sb.env.source = src
        for _, fn in ipairs(sb.events.playerDropped or {}) do fn() end
        return s
    end
    function s.rejoindre(src, mode)
        s.joueurs[src] = { x = 500.0, y = -800.0 }
        return s.emettre('gf:modeJoined', src, mode or 'attack')
    end
    function s.deplacements()
        local n = 0
        for _, a in ipairs(s.anomalies) do
            if a.type == 'deplacement-impossible' then n = n + 1 end
        end
        return n
    end
    s.sb = sb
    return s
end

-- ------------------------------------------------------------ Détection
for _, mode in ipairs({ 'attack', 'redzone' }) do
    local s = ouvrir().rejoindre(7, mode).tic(3)
    s.joueurs[7].x = s.joueurs[7].x + 800
    s.tic()
    T.equal(s.deplacements(), 1, mode .. ' : téléportation signalée')
    local a = s.anomalies[1] or {}
    T.equal(a.src, 7, mode .. ' : joueur signalé')
    T.equal(a.distance, 800.0, mode .. ' : distance')
    T.equal(a.ignores, 0, mode .. ' : aucun signalement ignoré')
    for cle, valeur in pairs(a) do
        T.check(type(valeur) ~= 'table', mode .. ' : champ simple pour le journal : ' .. cle)
    end
    local ligne = s.lignes[#s.lignes] or ''
    T.check(ligne:find('[gf_audit] anomalie deplacement-impossible UID 9007', 1, true) ~= nil,
        mode .. ' : ligne de journal')
    T.check(ligne:find('800', 1, true) ~= nil, mode .. ' : distance dans la ligne de journal')
    T.equal(#s.interdits, 0, mode .. ' : aucune sanction')
    T.equal(#s.sb.sent, 0, mode .. ' : aucun envoi au client')
end

do
    local s = ouvrir().rejoindre(7, 'lobby').tic(3)
    s.joueurs[7].x = s.joueurs[7].x + 800
    T.equal(s.tic().deplacements(), 0, 'lobby : aucun contrôle')

    -- Retour au lobby depuis un mode : plus de contrôle non plus.
    s = ouvrir().rejoindre(7).tic(3).emettre('gf:modeLeft', 7, 'attack').emettre('gf:modeJoined', 7, 'lobby')
    s.tic(1)
    s.joueurs[7].x = s.joueurs[7].x + 800
    T.equal(s.tic(3).deplacements(), 0, 'retour au lobby : aucun contrôle')
    s.emettre('gf:modeLeft', 7, 'lobby').emettre('gf:modeJoined', 7, 'attack').tic(1)
    s.joueurs[7].x = s.joueurs[7].x + 800
    T.equal(s.tic().deplacements(), 1, 'retour en match : contrôle rétabli')

    -- Sortie du mode : la position d'avant est oubliée.
    s = ouvrir().rejoindre(7).tic(3).emettre('gf:modeLeft', 7, 'attack')
    s.joueurs[7].x = s.joueurs[7].x + 800
    T.equal(s.emettre('gf:modeJoined', 7, 'redzone').tic(2).deplacements(), 0, 'position oubliée en quittant le mode')

    s = ouvrir().rejoindre(7).tic(3)
    s.config.position.enabled = false
    s.joueurs[7].x = s.joueurs[7].x + 800
    T.equal(s.tic(3).deplacements(), 0, 'réglage position coupé')

    s = ouvrir().rejoindre(7).tic(3)
    s.config.enabled = false
    s.joueurs[7].x = s.joueurs[7].x + 800
    T.equal(s.tic(3).deplacements(), 0, 'audit coupé')

    -- gf_audit redémarre alors que des joueurs sont déjà en match.
    s = ouvrir({ attack = { 7 }, redzone = { 8 } })
    s.joueurs[7], s.joueurs[8] = { x = 1.0, y = 1.0 }, { x = 1.0, y = 1.0 }
    s.tic(2)
    s.joueurs[7].x, s.joueurs[8].x = 900.0, 900.0
    T.equal(s.tic().deplacements(), 2, 'joueurs déjà en match au démarrage de gf_audit')
end

-- ------------------------------------------------------------ Exceptions
do
    -- gf_attack place le joueur avant que gf_audit ne reçoive gf:modeJoined.
    local s = ouvrir()
    s.joueurs[7] = { x = 0.5, y = 0.5 }
    s.emettre('gf:spawned', 7, 100).emettre('gf:modeJoined', 7, 'attack').tic(2)
    s.joueurs[7].x = 4000.0
    T.equal(s.tic(10).deplacements(), 0, 'apparition en entrant dans le mode')
    s.joueurs[7].x = 8000.0
    T.equal(s.tic().deplacements(), 1, 'téléportation après l’apparition')

    s = ouvrir().rejoindre(7).tic(3).emettre('gf:spawned', 7, 100).tic(2)
    s.joueurs[7].x = s.joueurs[7].x + 4000
    T.equal(s.tic(3).deplacements(), 0, 'réapparition')

    s = ouvrir().rejoindre(7).tic(3).emettre('gf:teleported', 7).tic(1)
    s.joueurs[7].x = s.joueurs[7].x + 4000
    T.equal(s.tic(3).deplacements(), 0, 'téléportation décidée par le serveur')

    s = ouvrir().rejoindre(7).tic(3).emettre('gf:spectating', 7, true)
    for _ = 1, 5 do
        s.joueurs[7].x = s.joueurs[7].x + 900
        s.tic()
    end
    T.equal(s.deplacements(), 0, 'spectateur')
    s.emettre('gf:spectating', 7, false).tic(1)
    s.joueurs[7].x = s.joueurs[7].x - 4500
    T.equal(s.tic(5).deplacements(), 0, 'fin du mode spectateur : retour à sa place')
    s.joueurs[7].x = s.joueurs[7].x + 900
    T.equal(s.tic().deplacements(), 1, 'contrôle rétabli après le mode spectateur')

    -- Spectateur d'Attaque : l'apparition de la manche suivante le remet en jeu.
    s = ouvrir().rejoindre(7).tic(3).emettre('gf:spawned', 7).emettre('gf:spectating', 7, true).tic(30)
    s.emettre('gf:spawned', 7, 100).tic(2)
    s.joueurs[7].x = s.joueurs[7].x + 900
    T.equal(s.tic(5).deplacements(), 0, 'manche suivante : apparition acceptée')
    s.joueurs[7].x = s.joueurs[7].x + 900
    T.equal(s.tic().deplacements(), 1, 'manche suivante : contrôle rétabli')

    -- Événements mal formés : ignorés sans erreur.
    s = ouvrir().rejoindre(7).tic(2)
    s.emettre('gf:teleported', nil).emettre('gf:teleported', '7').emettre('gf:spectating', nil, true)
    s.emettre('gf:spectating', '7', true)
    s.joueurs[7].x = s.joueurs[7].x + 900
    T.equal(s.tic().deplacements(), 1, 'événements mal formés : aucune exception accordée')

    -- Drapeau spectateur qui n'est pas un booléen : ignoré, ni fin ni saut accordé.
    s = ouvrir().rejoindre(7).tic(2)
    s.emettre('gf:spectating', 7).emettre('gf:spectating', 7, 'true').emettre('gf:spectating', 7, 1)
    s.joueurs[7].x = s.joueurs[7].x + 900
    T.equal(s.tic().deplacements(), 1, 'drapeau spectateur non booléen : aucune exception ni saut accordé')

    -- Mort : le corps bouge.
    s = ouvrir().rejoindre(7).tic(3)
    s.joueurs[7].sante = 0
    s.joueurs[7].x = s.joueurs[7].x + 900
    T.equal(s.tic(2).deplacements(), 0, 'corps déplacé')

    s = ouvrir().rejoindre(7).tic(3)
    s.joueurs[7].sansNatifMort, s.joueurs[7].sante = true, 0
    s.joueurs[7].x = s.joueurs[7].x + 900
    T.equal(s.tic(2).deplacements(), 0, 'vie à zéro suffisante si IsEntityDead échoue')

    s = ouvrir().rejoindre(7).tic(3)
    s.joueurs[7].sansNatifMort, s.joueurs[7].supprime = true, true
    s.joueurs[7].x = s.joueurs[7].x + 900
    T.equal(s.tic().deplacements(), 0, 'état de mort illisible, aucun déplacement imputé au joueur')
    s.joueurs[7].sansNatifMort, s.joueurs[7].sante = false, 0
    s.appels = {}
    T.equal(s.tic().deplacements(), 0, 'mort confirmée même si la lecture de vie lève une erreur')
    T.equal(s.appels.GetEntityCoords, 1, 'position du corps prise en compte après confirmation')

    -- Véhicule : 100 m en une seconde, possible en voiture, pas à pied.
    s = ouvrir().rejoindre(7).tic(3)
    s.joueurs[7].vehicule = 55
    s.vehicules[55] = 7
    s.tic(1)
    s.joueurs[7].x = s.joueurs[7].x + 100
    T.equal(s.tic().deplacements(), 0, 'véhicule rapide')
    s.joueurs[7].vehicule = nil
    s.tic(5)
    s.joueurs[7].x = s.joueurs[7].x + 100
    T.equal(s.tic().deplacements(), 1, 'même distance à pied')

    -- Coupure réseau du joueur : 6 s de silence, 110 m vus d'un coup.
    s = ouvrir().rejoindre(7).tic(3)
    s.joueurs[7].silence = 2000
    s.tic(6)
    s.joueurs[7].silence = 20
    s.joueurs[7].x = s.joueurs[7].x + 110
    T.equal(s.tic(3).deplacements(), 0, 'coupure réseau du joueur')

    -- Passager : c'est le réseau du conducteur qui compte.
    s = ouvrir().rejoindre(7).rejoindre(8).tic(3)
    s.joueurs[7].vehicule, s.joueurs[8].vehicule = 55, 55
    s.vehicules[55] = 8
    s.tic(1)
    s.joueurs[8].silence = 4000
    s.tic(6)
    s.joueurs[8].silence = 20
    s.joueurs[7].x, s.joueurs[8].x = s.joueurs[7].x + 600, s.joueurs[8].x + 600
    T.equal(s.tic(3).deplacements(), 0, 'passager d’un conducteur coupé du réseau')

    -- Passager coupé, conducteur présent : même règle.
    s = ouvrir().rejoindre(7).rejoindre(8).tic(3)
    s.joueurs[7].vehicule, s.joueurs[8].vehicule = 55, 55
    s.vehicules[55] = 8
    s.tic(1)
    s.joueurs[7].silence = 4000
    s.tic(6)
    s.joueurs[7].silence = 20
    s.joueurs[7].x = s.joueurs[7].x + 600
    T.equal(s.tic(3).deplacements(), 0, 'passager coupé du réseau')

    -- Véhicule sans propriétaire joueur : pas de natif appelé sur le joueur 0 ou -1.
    s = ouvrir().rejoindre(7).tic(1)
    s.joueurs[7].vehicule = 55
    for _, proprietaire in ipairs({ -1, 0, 7 }) do
        s.vehicules[55] = proprietaire
        s.appels.GetPlayerLastMsg = 0
        s.tic(1)
        T.equal(s.appels.GetPlayerLastMsg, 1, 'un seul délai lu, propriétaire ' .. proprietaire)
    end

    -- Ped absent ou natif en échec : la boucle continue pour les autres.
    s = ouvrir().rejoindre(6).rejoindre(7).rejoindre(8).tic(3)
    s.joueurs[6].casse = true
    s.joueurs[8].sansPed = true
    s.joueurs[7].x = s.joueurs[7].x + 800
    T.equal(s.tic(3).deplacements(), 1, 'un joueur illisible ne bloque pas les autres')
    local erreurs = 0
    for _, ligne in ipairs(s.lignes) do
        if ligne:find('entité invalide', 1, true) then erreurs = erreurs + 1 end
    end
    T.equal(erreurs, 1, 'erreur de lecture journalisée une seule fois par 10 s')
    T.equal(#s.lignes, 2, 'joueur sans ped : ni lecture ni ligne de journal')

    -- Déconnexion : rien ne reste.
    s = ouvrir().rejoindre(7).tic(3).quitter(7)
    s.joueurs[7].x = s.joueurs[7].x + 800
    s.appels = {}
    T.equal(s.tic(3).deplacements(), 0, 'joueur déconnecté')
    T.deepEqual(s.appels, {}, 'joueur déconnecté : plus aucun natif')
    s.rejoindre(7)
    s.joueurs[7].x = 9000.0
    T.equal(s.tic(3).deplacements(), 0, 'numéro repris : la position de l’ancien joueur est oubliée')

    s = ouvrir().rejoindre(7).tic(1).emettre('gf:modeLeft', 7, 'attack')
    s.appels = {}
    s.tic(2)
    T.deepEqual(s.appels, {}, 'joueur sorti du mode : plus aucun natif')
end

-- ------------------------------------------------------- Limite de débit
do
    local s = ouvrir().rejoindre(7).rejoindre(8).tic(2)
    for _ = 1, 35 do
        s.joueurs[7].x = s.joueurs[7].x + 800
        s.tic()
    end
    T.equal(s.deplacements(), 4, '35 téléportations en 35 s : un signalement toutes les 10 s')
    T.equal(#s.lignes, 4, 'une ligne de journal par signalement')
    T.equal(s.anomalies[2] and s.anomalies[2].ignores, 9, 'signalements ignorés comptés')
    s.joueurs[8].x = s.joueurs[8].x + 800
    s.tic()
    T.equal(s.deplacements(), 5, 'la limite d’un joueur ne cache pas un autre')

    -- Un nouveau joueur qui reprend le numéro de session n'hérite pas de la limite.
    s.quitter(7).rejoindre(7).tic(2)
    s.joueurs[7].x = s.joueurs[7].x + 800
    T.equal(s.tic().deplacements(), 6, 'limite effacée à la déconnexion')

    -- Changer de mode n'efface pas la limite.
    s.emettre('gf:modeLeft', 7, 'attack').emettre('gf:modeJoined', 7, 'redzone').tic(1)
    s.joueurs[7].x = s.joueurs[7].x + 800
    T.equal(s.tic().deplacements(), 6, 'limite gardée au changement de mode')
end

-- ------------------------------------------------------------------ Coût
do
    local s = ouvrir().rejoindre(1).rejoindre(2).rejoindre(3).rejoindre(4).tic(2)
    s.joueurs[1].deconnecte = true
    s.joueurs[2].supprime, s.joueurs[2].casse = true, true
    s.joueurs[3].sansPed = true
    s.joueurs[4].x = s.joueurs[4].x + 800
    s.appels = {}
    local ok = pcall(s.tic)
    T.check(ok, 'déconnexion ou disparition du ped pendant la mesure : la boucle continue')
    T.equal(s.appels.GetEntityHealth, 2, 'aucune lecture de vie sur un ped absent ou déconnecté')
    T.equal(s.appels.IsEntityDead, 2, 'aucune validation de mort sur un ped absent ou déconnecté')
    T.equal(s.appels.GetPedArmour, 1, 'seul le joueur encore lisible a une mesure complète')
    T.equal(s.deplacements(), 1, 'les autres mesures restent actives')
    s.quitter(1).quitter(2).quitter(3)
    s.appels = {}
    s.tic()
    T.equal(s.appels.GetPlayerPed, 1, 'les joueurs déconnectés ne sont plus audités')
end

do
    local s = ouvrir()
    for src = 1, 300 do s.rejoindre(src, src % 2 == 0 and 'attack' or 'redzone') end
    s.appels, s.exports, s.lectures = {}, {}, 0
    s.tic(10)
    local natifs = 0
    for _, n in pairs(s.appels) do natifs = natifs + n end
    T.deepEqual(s.exports, {}, '300 joueurs, 10 passes : aucun export de mode')
    T.equal(s.lectures, 3000, 'un contrôle local de la visite par joueur et par mesure')
    T.equal(s.appels.GetPlayers, nil, 'aucune liste de joueurs reconstruite')
    T.equal(s.appels.GetPlayerPed, 3000, 'un ped lu par joueur et par passe')
    T.equal(s.appels.GetEntityHealth, 3000, 'une vie lue par joueur et par passe')
    T.check(natifs / 3000 <= 7, ('natifs par joueur et par seconde : %.1f'):format(natifs / 3000))
    T.equal(s.deplacements(), 0, '300 joueurs immobiles : aucune anomalie')
    T.equal(#s.sb.threads, 1, 'une seule boucle')
    print(('  natifs par joueur et par seconde : %.1f'):format(natifs / 3000))

    -- Pire cas : tous en véhicule, conducteur d'un autre numéro (deux natifs de plus).
    s = ouvrir()
    for src = 1, 300 do
        s.rejoindre(src, 'attack')
        s.joueurs[src].vehicule = 5000 + src
        s.vehicules[5000 + src] = src % 300 + 1
    end
    s.appels = {}
    s.tic(10)
    local pireCas = 0
    for _, n in pairs(s.appels) do pireCas = pireCas + n end
    T.check(pireCas / 3000 <= 9, ('en véhicule : natifs par joueur et par seconde %.1f'):format(pireCas / 3000))
    T.equal(s.deplacements(), 0, '300 joueurs en véhicule immobiles : aucune anomalie')
    print(('  en véhicule, propriétaire distant : %.1f natifs par joueur et par seconde'):format(pireCas / 3000))

    -- Les joueurs du lobby ne coûtent rien.
    s = ouvrir()
    for src = 1, 300 do s.rejoindre(src, 'lobby') end
    s.appels = {}
    s.tic(10)
    T.deepEqual(s.appels, {}, '300 joueurs au lobby : aucun natif')

    -- Réglage coupé : aucun natif de position.
    s = ouvrir().rejoindre(7)
    s.config.position.enabled = false
    s.appels = {}
    s.tic(1)
    T.equal(s.appels.GetEntityCoords, nil, 'réglage coupé : aucune position lue')
end

-- ------------------------------------------- Audit de vie : inchangé
do
    local s = ouvrir().rejoindre(7).emettre('gf:spawned', 7, 100).tic(5)
    s.joueurs[7].sante = 120
    s.tic(1)
    s.joueurs[7].sante = 200
    s.tic(1)
    local types = {}
    for _, a in ipairs(s.anomalies) do types[#types + 1] = a.type .. ' ' .. a.src end
    T.deepEqual(types, { 'soin-sans-objet 7' }, 'soin sans objet toujours signalé')

    s = ouvrir().rejoindre(7).emettre('gf:spawned', 7, 100).tic(5)
    s.joueurs[7].sante = 120
    s.tic(1)
    s.joueurs[7].sante = 0
    s.tic(1)
    s.joueurs[7].sante = 200
    s.tic(1)
    T.equal(#s.anomalies, 0, 'vie remise après une mort : pas une anomalie')
end

local function duel()
    return ouvrir().rejoindre(1).rejoindre(2).rejoindre(3).rejoindre(4)
end

local function toucher(s, n, unique)
    for i = 1, n do
        s.sb:advance(150)
        s.emettre('gf:hit', { sender = 2, victim = unique or ({ 1, 3, 4 })[(i-1)%3+1],
            accepted = true, component = 20, weapon = 453432689 })
    end
end

for _, cause in ipairs({ 'déplacement', 'tir', 'soin', 'autorisation', 'rapport', 'auteur' }) do
    for _, changer in ipairs({ false, true }) do
        local s = duel()
        local cible = cause == 'rapport' and 1 or 2
        if cause == 'déplacement' then s.tic(4) end
        if cause == 'tir' then toucher(s, 7) end
        if cause == 'soin' then s.joueurs[2].sante = 120 s.tic(4) end
        if cause == 'autorisation' then s.emettre('gf:spectating', 2, true) end
        if cause == 'rapport' or cause == 'auteur' then s.emettre('gf_audit:obstacle', 7002) end
        if changer then s.decalages[cible] = 10000 end
        s.jetons[cible] = 'nouvelle'
        s.rejoindre(cible)
        if cause == 'déplacement' then
            s.joueurs[2].x = 1600
            s.tic()
        elseif cause == 'tir' then
            toucher(s, 1)
        elseif cause == 'soin' then
            s.tic()
        elseif cause == 'autorisation' then
            s.tic(4)
            s.joueurs[2].x = 1600
            s.tic()
        else
            s.emettre('gf:playerKilled', 1, 2)
        end
        T.equal(#s.anomalies, cause == 'autorisation' and 1 or 0,
            'aucun historique hérité, ' .. cause .. ' / changement de compte ' .. tostring(changer))
    end
end

for _, autre in ipairs({ true, false }) do
    local s = duel()
    if autre then s.decalages[2] = 10000 end
    s.jetons[2] = 'nouvelle'
    s.rejoindre(2)
    s.quitter(2)
    s.sb:advance(1)
    s.tic(4)
    s.joueurs[2].x = 1600
    s.tic()
    T.equal(s.deplacements(), 1, 'mesures conservées au départ tardif, ' .. tostring(autre))
    s.quitter(2)
    s.pause = true
    s.sb:advance(1)
    s.pause = false
    s.appels = {}
    s.tic()
    T.equal(s.appels.GetPlayerPed, 3, 'le vrai départ met fin aux relevés')
end

for _, reprise in ipairs({true, false}) do
    local s = duel()
    s.joueurs[2].sante = 120
    s.tic(4).emettre('gf:itemUsed',2,'health',50,3000)
    s.jetons[2] = 'réouverte'
    if reprise then
        s.emettre('gf_db:sessionRouverte', 2, 'fivem:79002', 'réouverte')
    else
        s.rejoindre(2)
        s.joueurs[2].sante = 120
    end
    s.tic(2)
    s.joueurs[2].sante = 170
    s.tic()
    T.equal(#s.anomalies, reprise and 0 or 1, 'soin en cours lors de la réouverture, ' .. tostring(reprise))
end

do
    local s = duel().tic(4)
    s.emettre('gf:spectating', 2, true)
    local ancienne = s.sb.env.GfVisites.lire(2)
    s.jetons[2] = 'réouverte'
    s.emettre('gf_db:sessionRouverte', 2, 'fivem:79001', 'réouverte')
    s.emettre('gf_db:sessionRouverte', 2, 'fivem:79002', 'autre')
    T.equal(s.sb.env.GfVisites.contact(2), ancienne, 'aucune réouverture sur une annonce périmée')
    s.emettre('gf_db:sessionRouverte', 2, 'fivem:79002', 'réouverte')
    local nouvelle = s.sb.env.GfVisites.lire(2)
    T.check(nouvelle ~= ancienne and nouvelle.presente() and not ancienne.presente(), 'les actions en attente restent invalides')
    s.tic(5)
    s.joueurs[2].x = 1600
    s.tic()
    T.equal(s.deplacements(), 0, 'le même spectateur reste dispensé à la réouverture')
    s.emettre('gf:spawned', 2)
    s.tic(21) -- fin de la fenêtre de déplacement liée à l’apparition
    s.joueurs[2].x = 3100
    s.tic()
    T.equal(s.deplacements(), 1, 'nouvelle apparition du spectateur en jeu')
end

do
    local s = duel().tic(4)
    s.arret = true
    local avant = s.lectures
    s.tic(2)
    T.equal(s.lectures, avant, 'pas de sollicitation du registre arrêté')
    s.arret = false
    s.jetons[2] = 'déjà parti'
    s.joueurs[2].x = 1600
    s.tic()
    T.equal(#s.anomalies, 0, 'aucune mesure sur un remplaçant avant son entrée dans le mode')
    s.pause = true
    s.emettre('gf:modeJoined', 2, 'attack')
    s.tic()
    s.pause = false
    s.joueurs[2].x = 500
    s.emettre('gf_db:sessionRouverte', 2, 'fivem:79002', 'déjà parti')
    s.tic(4)
    T.equal(s.deplacements(), 0, 'aucune alerte avant le déplacement de contrôle')
    s.joueurs[2].x = 2400
    s.tic()
    T.equal(s.deplacements(), 1, 'mesures rétablies après confirmation de la visite')
end

do
    local s = duel()
    for _, id in ipairs({ 2, 0, -5, 7200, 7999, 7002.5, '7002', {}, 0 / 0 }) do
        s.emettre('gf_audit:obstacle', id)
    end
    s.autre = 3
    s.emettre('gf_audit:obstacle', 7002).emettre('gf:playerKilled', 1, 2)
    T.equal(#s.anomalies, 0, 'ni adresse réseau ni personnage sans propriétaire concordant')
end

do
    local s = duel()
    toucher(s, 7, 1)
    toucher(s, 1, 3)
    toucher(s, 1, 4)
    T.equal(#s.anomalies, 1, 'fenêtre glissante avec troisième cible à la neuvième touche')
end

do
    local s = duel()
    toucher(s, 7)
    local coup = { sender = 2, victim = 3, accepted = true, component = 20, weapon = 453432689 }
    s.emettre('gf:hit', coup)
    T.equal(#s.anomalies, 0, 'plombs simultanés ignorés')
    s.sb:advance(150)
    coup.accepted = false
    s.emettre('gf:hit', coup)
    T.equal(#s.anomalies, 0, 'touche refusée ignorée')
    coup.accepted, coup.component = true, 10
    s.emettre('gf:hit', coup)
    toucher(s, 1)
    T.equal(#s.anomalies, 0, 'le corps interrompt la série')
end

do
    local s = duel()
    toucher(s, 12, 1)
    T.equal(#s.anomalies, 0, 'une cible répétée ne suffit pas')
    s.emettre('gf:modeLeft', 2).rejoindre(2)
    toucher(s, 7)
    T.equal(#s.anomalies, 0, 'série incomplète')
    s.sb:advance(21000)
    toucher(s, 7)
    T.equal(#s.anomalies, 0, 'série expirée')
    toucher(s, 1)
    T.equal((s.anomalies[1] or {}).type, 'serie-tete', 'série sur trois cibles')
    toucher(s, 8)
    T.equal(#s.anomalies, 1, 'limite des signalements')
    T.equal(#s.interdits, 0, 'aucune sanction')
end

do
    local s = duel()
    s.emettre('gf_audit:obstacle', 7003).emettre('gf:playerKilled', 1, 2)
    T.equal(#s.anomalies, 0, 'tueur contesté ignoré')
    s.emettre('gf:spawned', 1)
    s.sb:advance(3000)
    s.emettre('gf_audit:obstacle', 7002)
    T.equal(#s.anomalies, 0, 'rapport client seul ignoré')
    s.emettre('gf:playerKilled', 1, 2)
    T.equal((s.anomalies[1] or {}).type, 'obstacle-signale', 'victime et tueur confirmés')
    T.equal((s.anomalies[1] or {}).src, 2, 'attribution du serveur')
    s.sb:advance(61000)
    s.emettre('gf:playerKilled', 1, 2).emettre('gf_audit:obstacle', 7002)
    T.equal(#s.anomalies, 2, 'ordre réseau inversé')
    T.equal(#s.interdits, 0, 'aucune sanction')
end

for _, raison in ipairs({ 'départ', 'hors délai', 'déconnexion', 'réapparition', 'désactivé' }) do
    local s = duel()
    s.emettre('gf_audit:obstacle', 7002)
    if raison == 'hors délai' then s.sb:advance(2100) end
    if raison == 'déconnexion' then s.quitter(2).rejoindre(2) end
    if raison == 'réapparition' then s.emettre('gf:spawned', 1) end
    if raison == 'désactivé' then s.config.enabled = false end
    s.emettre('gf:playerKilled', 1, 2, 0, 'attack', raison == 'départ')
    T.equal(#s.anomalies, 0, 'obstacle ignoré : ' .. raison)
end

do
    local s = ouvrir().rejoindre(7).tic(2)
    s.joueurs[7].z = 200
    s.tic()
    T.equal((s.anomalies[1] or {}).type, 'montee-impossible', 'forte montée sans déplacement horizontal')
    s.joueurs[7].z = 400
    s.tic()
    T.equal(#s.anomalies, 1, 'montées répétées regroupées')
    T.equal(#s.interdits, 0, 'montée sans sanction')
end

do
    local s = ouvrir().rejoindre(7).emettre('gf:spawned', 7, 100)
    s.joueurs[7].sante, s.joueurs[7].armure = 300, 150
    s.tic(2)
    T.equal(#s.anomalies, 0, 'grâce à l’apparition')
    s.tic(15)
    T.equal((s.anomalies[1] or {}).type, 'vie-hors-limite', 'vie excessive stable')
    T.equal((s.anomalies[2] or {}).type, 'armure-hors-limite', 'armure excessive stable')
    T.equal(#s.anomalies, 2, 'une ligne par motif pendant la minute')
    s.quitter(7).rejoindre(7)
    s.joueurs[7].armure = 150
    s.tic(6)
    T.equal(#s.anomalies, 3, 'identifiant réutilisé sans hériter de la limite')
    T.equal(#s.interdits, 0, 'aucune sanction sur les valeurs observées')
end

do
    local s = ouvrir().rejoindre(7).tic(4)
    for _ = 1, 8 do
        s.joueurs[7].sante = 130
        s.tic()
        s.joueurs[7].sante = 200
        s.tic()
    end
    T.equal(#s.anomalies, 1, 'soins répétés regroupés')
    s.tic(60)
    s.joueurs[7].sante = 130
    s.tic()
    s.joueurs[7].sante = 200
    s.tic()
    T.equal((s.anomalies[2] or {}).ignores, 7, 'soins regroupés comptés')
end

T.finish('audit serveur')
