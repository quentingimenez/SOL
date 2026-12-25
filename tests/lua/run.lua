-- =============================================================================
--  Tests unitaires des modules serveur purs de gf_core.
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/run.lua
--  Aucune native FiveM n'est appelée : les modules testés reçoivent leurs
--  dépendances en paramètre.
-- =============================================================================

local function racineDuDepot()
    local surcharge = os.getenv('GF_ROOT')
    if surcharge and surcharge ~= '' then return surcharge end

    local info = debug.getinfo(1, 'S')
    local chemin = info and info.source and info.source:sub(1, 1) == '@' and info.source:sub(2) or ''
    chemin = chemin:gsub('\\', '/')
    if chemin ~= '' and chemin:sub(1, 1) ~= '/' and not chemin:match('^%a:/') then chemin = './' .. chemin end

    local prefixe = chemin:match('^(.*)/tests/lua/run%.lua$')
    if prefixe and prefixe ~= '' then return prefixe end
    return '.'
end

local RACINE = racineDuDepot()
local MODULES = RACINE .. '/server-data/resources/[sol]/gf_core/'

dofile(MODULES .. 'validation.lua')
dofile(MODULES .. 'rate_limit.lua')

local reussis, echecs = 0, 0

local function verifier(nom, fonction)
    local ok, erreur = pcall(fonction)
    if ok then
        reussis = reussis + 1
        print(('ok      %s'):format(nom))
    else
        echecs = echecs + 1
        print(('ECHEC   %s\n        %s'):format(nom, tostring(erreur)))
    end
end

local function egal(attendu, obtenu, message)
    if attendu ~= obtenu then
        error(('%s : attendu %s, obtenu %s'):format(message, tostring(attendu), tostring(obtenu)), 2)
    end
end

local function vrai(valeur, message)
    if not valeur then error(message, 2) end
end

local function dependancesVehicule(surcharges)
    local deps = {
        entityFromNetId = function() return 11 end,
        entityExists = function() return true end,
        entityType = function() return 2 end,
        entityOwner = function() return 42 end,
        entityCoords = function() return { x = 0.0, y = 0.0, z = 0.0 } end,
        playerCoords = function() return { x = 0.0, y = 0.0, z = 0.0 } end,
        maxDistance = 50.0,
    }
    for cle, valeur in pairs(surcharges or {}) do
        deps[cle] = valeur
    end
    return deps
end

-- ---------------------------------------------------------------- netId
verifier('netId : entiers positifs acceptés', function()
    egal(42, Validation.normaliserNetId(42), 'entier')
    egal(7, Validation.normaliserNetId(7.0), 'flottant entier')
    egal(65535, Validation.normaliserNetId('65535'), 'chaîne numérique')
end)

verifier('netId : valeurs invalides refusées', function()
    local invalides = { 0, -1, 12.5, 'abc', '12a', '', math.huge, -math.huge, 0 / 0, true, {} }
    for _, valeur in ipairs(invalides) do
        egal(nil, Validation.normaliserNetId(valeur), 'valeur ' .. tostring(valeur))
    end
    egal(nil, Validation.normaliserNetId(nil), 'nil')
end)

-- ---------------------------------------------------------------- distance
verifier(
    'distance : triangle 3-4-5',
    function() egal(5.0, Validation.distance({ x = 0, y = 0, z = 0 }, { x = 3, y = 4, z = 0 }), 'distance') end
)

verifier('distance : positions invalides', function()
    egal(nil, Validation.distance(nil, { x = 0, y = 0, z = 0 }), 'nil')
    egal(nil, Validation.distance({ x = 0, y = 0 }, { x = 0, y = 0, z = 0 }), 'z manquant')
    egal(nil, Validation.distance({ x = 0 / 0, y = 0, z = 0 }, { x = 0, y = 0, z = 0 }), 'NaN')
end)

-- ---------------------------------------------------------------- distance entre joueurs (SEC-05)
verifier('distanceJoueurs : distance entre deux peds', function()
    local peds = { [1] = 101, [2] = 102 }
    local coords = { [101] = { x = 0, y = 0, z = 0 }, [102] = { x = 3, y = 4, z = 0 } }
    egal(5.0, Validation.distanceJoueurs(1, 2, function(src) return peds[src] end,
        function(ped) return coords[ped] end), 'distance')
end)

verifier('distanceJoueurs : ped absent, position jamais lue', function()
    local function interdit(ped) error('position lue pour le ped ' .. tostring(ped)) end
    for _, absent in ipairs({ 1, 2 }) do
        for _, sansPed in ipairs({ { valeur = 0 }, { valeur = nil } }) do
            egal(nil, Validation.distanceJoueurs(1, 2, function(src)
                if src == absent then return sansPed.valeur end
                return 100 + src
            end, interdit), ('joueur %d, ped %s'):format(absent, tostring(sansPed.valeur)))
        end
    end
end)

-- ---------------------------------------------------------------- véhicule
verifier('véhicule : cas valide', function()
    local ok, raison, id = Validation.verifierVehicule(12, 42, dependancesVehicule())
    vrai(ok, 'refusé : ' .. tostring(raison))
    egal('ok', raison, 'raison')
    egal(12, id, 'netId normalisé')
end)

verifier('véhicule : netId invalide refusé', function()
    local ok, raison = Validation.verifierVehicule('abc', 42, dependancesVehicule())
    egal(false, ok, 'ok')
    egal('netId', raison, 'raison')
end)

verifier('véhicule : entité inexistante refusée', function()
    local deps = dependancesVehicule({ entityExists = function() return false end })
    local ok, raison = Validation.verifierVehicule(12, 42, deps)
    egal(false, ok, 'ok')
    egal('introuvable', raison, 'raison')
end)

verifier('véhicule : mauvais type refusé', function()
    local deps = dependancesVehicule({ entityType = function() return 1 end })
    local ok, raison = Validation.verifierVehicule(12, 42, deps)
    egal(false, ok, 'ok')
    egal('type', raison, 'raison')
end)

verifier('véhicule : mauvais propriétaire refusé', function()
    local deps = dependancesVehicule({ entityOwner = function() return 43 end })
    local ok, raison = Validation.verifierVehicule(12, 42, deps)
    egal(false, ok, 'ok')
    egal('proprietaire', raison, 'raison')
end)

verifier('véhicule : distance trop grande refusée', function()
    local deps = dependancesVehicule({
        entityCoords = function() return { x = 51.0, y = 0.0, z = 0.0 } end,
    })
    local ok, raison = Validation.verifierVehicule(12, 42, deps)
    egal(false, ok, 'ok')
    egal('distance', raison, 'raison')
end)

verifier('véhicule : distance limite acceptée', function()
    local deps = dependancesVehicule({
        entityCoords = function() return { x = 50.0, y = 0.0, z = 0.0 } end,
    })
    local ok = Validation.verifierVehicule(12, 42, deps)
    vrai(ok, '50 m doit être accepté')
end)

verifier('véhicule : position indisponible refusée', function()
    local deps = dependancesVehicule({ playerCoords = function() return nil end })
    local ok, raison = Validation.verifierVehicule(12, 42, deps)
    egal(false, ok, 'ok')
    egal('position', raison, 'raison')
end)

verifier('véhicule : distance maximale invalide refusée', function()
    local deps = dependancesVehicule({ maxDistance = 0 / 0 })
    local ok, raison = Validation.verifierVehicule(12, 42, deps)
    egal(false, ok, 'ok')
    egal('distance', raison, 'raison')
end)

-- ---------------------------------------------------------------- rate-limit
verifier('rate-limit : 2 autorisés puis refus, reset après la fenêtre', function()
    local etat = {}
    vrai(RateLimit.autoriser(etat, 'vehicule', 2, 1000, 0), '1re action')
    vrai(RateLimit.autoriser(etat, 'vehicule', 2, 1000, 100), '2e action')
    egal(false, RateLimit.autoriser(etat, 'vehicule', 2, 1000, 999), '3e avant la fenêtre')
    vrai(RateLimit.autoriser(etat, 'vehicule', 2, 1000, 1000), '1re action de 0 expirée')
    -- La fenêtre glisse : l'action de 100 ms est encore comptée à 1001 ms.
    egal(false, RateLimit.autoriser(etat, 'vehicule', 2, 1000, 1001), 'fenêtre glissante')
end)

verifier('rate-limit : clés indépendantes', function()
    local etat = {}
    vrai(RateLimit.autoriser(etat, 'a', 1, 1000, 0), 'a')
    egal(false, RateLimit.autoriser(etat, 'a', 1, 1000, 1), 'a bloqué')
    vrai(RateLimit.autoriser(etat, 'b', 1, 1000, 1), 'b indépendant')
end)

verifier('rate-limit : oubli de la clé', function()
    local etat = {}
    vrai(RateLimit.autoriser(etat, 'a', 1, 1000, 0), '1re')
    egal(false, RateLimit.autoriser(etat, 'a', 1, 1000, 1), 'bloqué')
    RateLimit.oublier(etat, 'a')
    vrai(RateLimit.autoriser(etat, 'a', 1, 1000, 2), 'après oubli')
end)

-- ---------------------------------------------------------------- kills
verifier('kill : dégât récent crédité', function()
    local uid, arme = Validation.tueurCreditable({ uid = 7, at = 5000, weapon = 42 }, 9000, 10000, true, 8)
    egal(7, uid, 'tueur')
    egal(42, arme, 'arme')
end)

verifier('kill : dégât ancien refusé', function()
    local uid = Validation.tueurCreditable({ uid = 7, at = 0, weapon = 42 }, 10000, 10000, true, 8)
    egal(nil, uid, 'tueur')
end)

verifier('kill : dégât absent refusé', function()
    local uid = Validation.tueurCreditable(nil, 9000, 10000, true, 8)
    egal(nil, uid, 'tueur')
end)

verifier("kill : tueur d'un autre mode refusé", function()
    local uid = Validation.tueurCreditable({ uid = 7, at = 5000, weapon = 42 }, 9000, 10000, false, 8)
    egal(nil, uid, 'tueur')
end)

verifier('kill : auto-kill refusé', function()
    local uid = Validation.tueurCreditable({ uid = 7, at = 5000, weapon = 42 }, 9000, 10000, true, 7)
    egal(nil, uid, 'tueur')
end)

verifier('kill : fenêtre invalide refusée', function()
    local uid = Validation.tueurCreditable({ uid = 7, at = 5000, weapon = 42 }, 9000, 0 / 0, true, 8)
    egal(nil, uid, 'tueur')
end)

-- ---------------------------------------------------------------- mort
verifier('mort : santé nulle confirmée', function()
    local ok, raison = Validation.mortConfirmee(1, {
        ped = function() return 5 end,
        health = function() return 0 end,
    })
    vrai(ok, 'refusé : ' .. tostring(raison))
    egal('mort', raison, 'raison')
end)

verifier('mort : joueur vivant refusé', function()
    local ok, raison = Validation.mortConfirmee(1, {
        ped = function() return 5 end,
        health = function() return 150 end,
    })
    egal(false, ok, 'ok')
    egal('vivant', raison, 'raison')
end)

verifier('mort : ped absent refusé', function()
    local ok, raison = Validation.mortConfirmee(1, {
        ped = function() return 0 end,
        health = function() return 0 end,
    })
    egal(false, ok, 'ok')
    egal('ped', raison, 'raison')
end)

verifier('mort : native dead prioritaire sur une santé encore positive', function()
    local ok, raison = Validation.mortConfirmee(1, {
        ped = function() return 5 end,
        health = function() return 150 end,
        dead = function() return true end,
    })
    vrai(ok, 'refusé : ' .. tostring(raison))
    egal('mort', raison, 'raison')
end)

verifier('mort : native dead muette, santé nulle acceptée', function()
    local ok, raison = Validation.mortConfirmee(1, {
        ped = function() return 5 end,
        health = function() return 0 end,
        dead = function() return false end,
    })
    vrai(ok, 'refusé : ' .. tostring(raison))
    egal('mort', raison, 'raison')
end)

verifier('mort : native dead en erreur, santé positive refusée', function()
    local ok, raison = Validation.mortConfirmee(1, {
        ped = function() return 5 end,
        health = function() return 150 end,
        dead = function() error('native absente') end,
    })
    egal(false, ok, 'ok')
    egal('vivant', raison, 'raison')
end)

verifier('mort : le personnage lu est rendu', function()
    for _, sante in ipairs({ 0, 150 }) do
        local _, _, ped = Validation.mortConfirmee(1, {
            ped = function() return 5 end,
            health = function() return sante end,
        })
        egal(5, ped, 'personnage, vie ' .. sante)
    end
    local _, _, ped = Validation.mortConfirmee(1, {
        ped = function() return 5 end,
        health = function() return 150 end,
        dead = function() return true end,
    })
    egal(5, ped, 'personnage, native dead')
end)

-- ---------------------------------------------------------------- vies
local REGLES_VIE = { reads = 2, graceMs = 8000 }

verifier('vie : deux lectures à 0 hors de la grâce', function()
    local vie = Validation.nouvelleVie(nil, 0)
    egal(false, Validation.constaterMort(vie, 5, 'vivant', 8000, REGLES_VIE), 'vivant')
    egal(false, Validation.constaterMort(vie, 5, 'mort', 8500, REGLES_VIE), 'première lecture')
    egal(true, Validation.constaterMort(vie, 5, 'mort', 9000, REGLES_VIE), 'seconde lecture')
end)

verifier('vie : la grâce finit exactement à graceMs', function()
    local vie = Validation.nouvelleVie(nil, 1000)
    Validation.constaterMort(vie, 5, 'vivant', 1500, REGLES_VIE)
    Validation.constaterMort(vie, 5, 'mort', 2000, REGLES_VIE)
    egal(false, Validation.constaterMort(vie, 5, 'mort', 8999, REGLES_VIE), 'dans la grâce')
    egal(true, Validation.constaterMort(vie, 5, 'mort', 9000, REGLES_VIE), 'fin de la grâce')
end)

verifier('vie : lectures ratées sans personnage vu vivant', function()
    local vie = Validation.nouvelleVie(nil, 0)
    for _ = 1, 5 do
        egal(false, Validation.constaterMort(vie, nil, nil, 9000, REGLES_VIE), 'lecture ratée')
        egal(false, Validation.constaterMort(vie, nil, 'sante', 9000, REGLES_VIE), 'vie illisible')
    end
end)

verifier('vie : reads à 0 ne tue jamais un vivant', function()
    local vie = Validation.nouvelleVie(nil, 0)
    egal(false, Validation.constaterMort(vie, 5, 'vivant', 9000, { reads = 0, graceMs = 0 }), 'vivant')
    egal(true, Validation.constaterMort(vie, 5, 'mort', 9000, { reads = 0, graceMs = 0 }), 'mort')
end)

verifier('vie : annonce attendue une seule fois, et pas après la limite', function()
    local vie = Validation.nouvelleVie(Validation.cloreVie(nil, 1000, 500), 1200)
    egal(true, Validation.annonceEnDouble(vie, 1499), 'avant la limite')
    egal(false, Validation.annonceEnDouble(vie, 1499), 'une seule fois')
    vie = Validation.nouvelleVie(Validation.cloreVie(nil, 1000, 500), 1200)
    egal(false, Validation.annonceEnDouble(vie, 1500), 'à la limite')
end)

verifier('vie : sans vie connue, une annonce compte', function()
    egal(false, Validation.annonceEnDouble(nil, 0), 'aucune vie')
    egal(false, Validation.annonceEnDouble(Validation.nouvelleVie(nil, 0), 0), 'vie ouverte')
    egal(true, Validation.annonceEnDouble(Validation.cloreVie(nil, 0), 0), 'vie fermée')
    egal(true, Validation.annonceEnDouble(Validation.cloreVie(nil, 0, false), 0), 'vie fermée, annoncée')
end)

verifier('vie : une mort annoncée efface une annonce encore attendue', function()
    local vie = Validation.nouvelleVie(Validation.cloreVie(nil, 0, 10000), 100)
    vie = Validation.nouvelleVie(Validation.cloreVie(vie, 200, false), 300)
    egal(false, Validation.annonceEnDouble(vie, 400), 'annonce suivante')
end)

verifier('annonce : suite donnée selon la vie, les essais et le tireur', function()
    local regles = { tries = 8, damagedWaitMs = 15000 }
    local sansTireur = { debut = 0, essai = 7 }
    egal('mort', Validation.suiteAnnonce(sansTireur, true, 'mort', 0, regles), 'vue morte')
    egal('refus', Validation.suiteAnnonce(sansTireur, false, 'ped', 0, regles), 'personnage absent')
    egal('attendre', Validation.suiteAnnonce(sansTireur, false, 'vivant', 0, regles), 'essai 7')
    sansTireur.essai = 8
    egal('non-vue', Validation.suiteAnnonce(sansTireur, false, 'vivant', 0, regles), 'essai 8')
    local avecTireur = { debut = 1000, essai = 8, tueur = 3 }
    egal('attendre', Validation.suiteAnnonce(avecTireur, false, 'vivant', 15999, regles), 'tireur à créditer')
    egal('non-vue', Validation.suiteAnnonce(avecTireur, false, 'vivant', 16000, regles), 'fin de l\'attente')
end)

verifier('surveillance : joueur sans vie ou annonce en attente ignoré', function()
    local vie = Validation.nouvelleVie(nil, 0)
    vie.ped, vie.zeros = 2, 1
    local lus = {}
    local erreurs = Validation.surveillerMorts({ [1] = 'redzone', [2] = 'redzone' }, { [2] = vie }, { [2] = {} },
        function(src)
            lus[#lus + 1] = src
            return true, 'mort', src
        end, 9000, REGLES_VIE, function() error('aucune mort attendue') end)
    egal(0, #lus, 'aucune lecture')
    egal(0, #erreurs, 'aucune mort')
end)

verifier('surveillance : erreurs isolées, vie changée en cours de passage ignorée', function()
    local modes = { [1] = 'redzone', [2] = 'redzone', [3] = 'redzone' }
    local vies, traites = {}, {}
    for src = 1, 3 do
        vies[src] = Validation.nouvelleVie(nil, 0)
        vies[src].ped, vies[src].zeros = src, 1
    end
    local erreurs = Validation.surveillerMorts(modes, vies, {}, function(src) return true, 'mort', src end, 9000,
        REGLES_VIE, function(src, mode, maintenant)
            traites[#traites + 1] = src
            egal('redzone', mode, 'mode')
            egal(9000, maintenant, 'heure')
            -- Le premier traité fait réapparaître un joueur et change l'autre de mode.
            if #traites == 1 then
                local autres = {}
                for autre = 1, 3 do
                    if autre ~= src then autres[#autres + 1] = autre end
                end
                vies[autres[1]] = Validation.nouvelleVie(nil, 9000)
                modes[autres[2]] = 'attack'
            end
            error('panne')
        end)
    egal(1, #traites, 'un seul joueur traité')
    egal(1, #erreurs, 'erreur rendue')
    vrai(erreurs[1]:find('panne', 1, true), 'texte de l\'erreur')
end)

verifier('arme : le serveur gagne, celle du client doit être connue', function()
    local connues = Validation.armesConnues({
        Weapons = { a = { name = 'A' } },
        ShotValidation = { alwaysAllowed = { 'B' }, forbidden = { 'C' } },
    }, function(nom) return ({ A = 0xF0000000, B = 2, C = 3 })[nom] end)
    egal(9, Validation.armeDuKill(9, 2, connues), 'serveur')
    egal(2, Validation.armeDuKill(nil, 2, connues), 'toujours autorisée')
    egal(3, Validation.armeDuKill(nil, 3.0, connues), 'mort du jeu')
    egal(0xF0000000, Validation.armeDuKill(nil, 0xF0000000, connues), 'catalogue')
    egal(0xF0000000, Validation.armeDuKill(nil, 0xF0000000 - 0x100000000, connues), 'hash signé')
    for _, valeur in ipairs({ 4, 'A', '2', true, {}, 0 / 0, math.huge, 2.5, 2 - 0x200000000 }) do
        egal(nil, Validation.armeDuKill(nil, valeur, connues), 'valeur ' .. tostring(valeur))
    end
    egal(nil, Validation.armeDuKill(nil, nil, connues), 'aucune arme')
end)

-- ------------------------------------------------ dernier contrôle du tueur
local function tueurValide(surcharges)
    local c = { tueur = 7, victime = 8, modes = { [7] = 'redzone', [8] = 'redzone' }, distance = 10, pedAbsent = {} }
    for cle, valeur in pairs(surcharges or {}) do c[cle] = valeur end
    local tueur, tropLoin = Validation.tueurValide(c.tueur, c.victime, 'redzone', c.modes, {
        nom = function(src) return src ~= c.sansNom and 'J' .. src or nil end,
        ped = function(src) return c.pedAbsent[src] and 0 or 100 + src end,
        coords = function(ped)
            if ped == 0 then error('Tried to access invalid entity: 0') end
            return { x = ped == 108 and c.distance or 0, y = 0, z = 0 }
        end,
        portee = 600,
    })
    return tostring(tueur) .. '/' .. tostring(tropLoin)
end

verifier('tueurValide : connecté, même mode, à portée', function()
    egal('7/false', tueurValide(), 'tueur correct')
    egal('7/false', tueurValide({ distance = 600 }), 'à la limite')
    egal('nil/true', tueurValide({ distance = 600.5 }), 'trop loin')
    egal('nil/false', tueurValide({ tueur = false }), 'aucun tueur')
    egal('nil/false', tueurValide({ tueur = 8 }), 'soi-même')
    egal('nil/false', tueurValide({ modes = { [7] = 'attack', [8] = 'redzone' } }), 'autre mode')
    egal('nil/false', tueurValide({ modes = { [8] = 'redzone' } }), 'tueur sans mode')
    egal('nil/false', tueurValide({ sansNom = 7 }), 'tueur déconnecté')
    egal('7/false', tueurValide({ pedAbsent = { [7] = true }, distance = 9999 }), 'tueur sans personnage')
    egal('7/false', tueurValide({ pedAbsent = { [8] = true }, distance = 9999 }), 'victime sans personnage')
end)

verifier('compterSerie : kills enchaînés dans la fenêtre', function()
    local series = {}
    egal(1, Validation.compterSerie(series, 7, 1000, 8000), 'premier kill')
    egal(2, Validation.compterSerie(series, 7, 9000, 8000), 'à la limite de la fenêtre')
    egal(3, Validation.compterSerie(series, 7, 10000, 8000), 'la fenêtre repart du dernier kill')
    egal(1, Validation.compterSerie(series, 8, 10000, 8000), 'un autre joueur a sa propre série')
    egal(1, Validation.compterSerie(series, 7, 18001, 8000), 'fenêtre dépassée')
    series[7] = nil
    egal(1, Validation.compterSerie(series, 7, 18002, 8000), 'série effacée (mort)')
end)

print(('\n%d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
