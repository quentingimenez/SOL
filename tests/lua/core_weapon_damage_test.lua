-- =============================================================================
--  gf_core : handler weaponDamageEvent (T2, vrai server.lua dans un faux FiveM).
--  Toutes les victimes d'un même événement sont vérifiées.
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/core_weapon_damage_test.lua
--
--  Les fichiers chargés sont ceux du fxmanifest.lua, dans son ordre : un module
--  oublié dans le manifeste fait échouer ce test.
--  Forme des données : CWeaponDamageEvent::SetTargetPlayers (ServerGameState.cpp)
--  donne soit { hitGlobalId }, soit les peds de tous les joueurs visés.
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local DOSSIER = 'server-data/resources/[sol]/gf_core/'

-- Joueurs : 1 tireur, 2 et 3 ennemis, 4 coéquipier, 5 protégé, 6 au lobby,
-- 7 hors zone (règle du mode), 9 autre ennemi (netId non contigu).
local TIREUR, ENNEMI, ENNEMI2, ALLIE, PROTEGE, LOBBY, HORS_ZONE = 1, 2, 3, 4, 5, 6, 7
local OBJET, VEHICULE, PNJ, INCONNU = 2000, 2001, 2002, 2999
-- Joueurs dont le ped vient d'être supprimé, ou n'est pas lu comme un ped.
local DISPARU, PAS_UN_PED = 60, 59

local function netId(src) return 1000 + src end
local function ped(src) return 100 + src end

local function scriptsServeur()
    local fichier = assert(io.open(F.root() .. '/' .. DOSSIER .. 'fxmanifest.lua', 'r'))
    local texte = fichier:read('a')
    fichier:close()
    local liste = {}
    for mot, nom in texte:gmatch("\n(%l+_script) '([^']+)'") do
        -- '@ressource/…' : fourni par une autre ressource (ici MySQL, factice).
        local duDossier = nom:sub(1, 1) ~= '@'
        if duDossier and (mot == 'shared_script' or mot == 'server_script') then liste[#liste + 1] = nom end
    end
    assert(#liste > 5, 'fxmanifest.lua illisible')
    return liste
end

local function vecteur()
    return setmetatable({}, {
        __sub = function() return vecteur() end,
        __len = function() return 0 end,
    })
end

local MODULE = scriptsServeur()

-- options.config(Config) règle la configuration avant le chargement de server.lua.
local function nouveau(options)
    options = options or {}
    local controles = {}
    local sb = F.sandbox({
        exports = {
            jeu_test = {
                -- Le premier argument de l'export est son receveur Cfx.
                AllowDamage = function(_, tireur, victime)
                    controles[#controles + 1] = { tireur, victime }
                    return victime ~= HORS_ZONE
                end,
            },
        },
    })
    local env = sb.env
    env._G = env
    local h = { sb = sb, annulations = 0, touches = {}, morts = {}, journal = {} }
    h.controles = controles

    env.print = function(texte) h.journal[#h.journal + 1] = tostring(texte) end
    env.CancelEvent = function() h.annulations = h.annulations + 1 end
    env.GetInvokingResource = function() return 'jeu_test' end
    env.GetResourceState = function(nom) return nom == 'jeu_test' and 'started' or 'missing' end
    env.SetRoutingBucketPopulationEnabled = function() end
    env.SetPlayerRoutingBucket = function() end
    env.AddStateBagChangeHandler = function() end
    env.RegisterCommand = function() end
    env.GetPlayerIdentifiers = function() return {} end
    -- Base vide : les rôles et les bans ne sont pas testés ici.
    env.MySQL = { single = { await = function() end }, query = { await = function() return {} end } }
    env.GetPlayerName = function(src) return 'joueur' .. tostring(src) end
    env.IsEntityDead = function() return true end
    env.GetEntityHealth = function() return 0 end
    -- h.loin[src] = mètres entre ce joueur et les autres (0 par défaut).
    h.loin = {}
    env.GetEntityCoords = function(entite)
        local position = vecteur()
        position.x, position.y, position.z = h.loin[entite - ped(0)] or 0.0, 0.0, 0.0
        return position
    end
    env.DoesEntityExist = function(entite) return entite ~= 0 and entite ~= ped(DISPARU) end
    env.GetPlayerPed = function(src) return ped(src) end

    -- Entités réseau : le ped de chaque joueur, un objet, un véhicule et un PNJ
    -- appartenant au joueur 2 (un ennemi) : ce ne sont pas des victimes joueurs.
    local entites = {
        [OBJET] = { id = 900, type = 3, proprietaire = ENNEMI },
        [VEHICULE] = { id = 901, type = 2, proprietaire = ENNEMI },
        [PNJ] = { id = 902, type = 1, proprietaire = ENNEMI },
    }
    local parId = { [900] = entites[OBJET], [901] = entites[VEHICULE], [902] = entites[PNJ] }
    local function ajouterJoueur(src)
        local fiche = { id = ped(src), type = src == PAS_UN_PED and 3 or 1, proprietaire = src }
        entites[netId(src)] = fiche
        parId[fiche.id] = fiche
    end
    for src = 1, 60 do ajouterJoueur(src) end
    env.NetworkGetEntityFromNetworkId = function(id)
        assert(math.type(id) == 'integer', 'netId non entier transmis à la native')
        return entites[id] and entites[id].id or 0
    end
    env.GetEntityType = function(entite) return parId[entite] and parId[entite].type or 0 end
    env.NetworkGetEntityOwner = function(entite) return parId[entite] and parId[entite].proprietaire or 0 end

    for _, nom in ipairs(MODULE) do
        sb:load(DOSSIER .. nom)
        if nom == 'config_serveur.lua' and options.config then options.config(env.Config) end
    end

    env.AddEventHandler('gf:hit', function(touche) h.touches[#h.touches + 1] = touche end)
    env.AddEventHandler('gf:playerKilled', function(victime, tueur, arme)
        h.morts[#h.morts + 1] = { victime = victime, tueur = tueur or 'personne', arme = arme }
    end)

    local e = sb.provided
    T.check(e.RegisterMode('jeu', { label = 'Jeu', bucket = 1, allowDamageExport = 'AllowDamage' }), 'mode de test enregistré')
    T.check(e.RegisterMode('autre', { label = 'Autre', bucket = 2 }), 'second mode enregistré')
    local function entrer(src, mode, equipe, protege)
        e.SetMode(src, mode)
        if mode ~= 'lobby' then
            e.SetTeam(src, equipe)
            e.Spawn(src, {
                x = 0, y = 0, z = 0, heading = 0, protected = protege,
                weapons = { { name = 'WEAPON_PISTOL', ammo = 10 }, { name = 'WEAPON_PUMPSHOTGUN', ammo = 10 } },
            })
        end
    end
    for src = 8, 60 do entrer(src, 'jeu', 'B') end
    entrer(TIREUR, 'jeu', 'A')
    entrer(ENNEMI, 'jeu', 'B')
    entrer(ENNEMI2, 'jeu', 'B')
    entrer(ALLIE, 'jeu', 'A')
    entrer(PROTEGE, 'jeu', 'B', true)
    entrer(LOBBY, 'lobby')
    entrer(HORS_ZONE, 'jeu', 'B')
    h.entrer = entrer

    -- Arme en hash signé ou non : la valeur vient du vrai module joaat.
    h.pistolet = env.ShotValidation.joaat('WEAPON_PISTOL')
    h.pompe = env.ShotValidation.joaat('WEAPON_PUMPSHOTGUN')

    sb.sent, h.journal = {}, {}
    h.touches, h.annulations = {}, 0

    -- Tir : `cibles` est la liste hitGlobalIds ; hitGlobalId suit le format réel
    -- de FXServer (la première cible) sauf si `champs` en impose un autre.
    function h.tirer(cibles, champs)
        h.touches, h.annulations, h.sb.sent = {}, 0, {}
        local data = {
            hitGlobalId = cibles and cibles[1] or 0, hitGlobalIds = cibles,
            weaponType = h.pistolet, weaponDamage = 30, hitComponent = 0,
            damageTime = h.sb.now, willKill = false, damageType = 3,
        }
        for cle, valeur in pairs(champs or {}) do
            if valeur == 'ABSENT' then data[cle] = nil else data[cle] = valeur end
        end
        -- FXServer passe le tireur en chaîne.
        for _, handler in ipairs(h.sb.events.weaponDamageEvent) do handler(tostring(TIREUR), data) end
    end

    function h.marqueurs()
        local liste = {}
        for _, envoi in ipairs(h.sb.sent) do
            if envoi.nom == 'gf_ui:hit' then liste[#liste + 1] = envoi end
        end
        return liste
    end

    -- Dégâts rendus par le serveur (gf_core:degat), ciblés sur une victime ou toutes.
    function h.degats(victime)
        local liste = {}
        for _, envoi in ipairs(h.sb.sent) do
            if envoi.nom == 'gf_core:degat' and (victime == nil or envoi.cible == victime) then
                liste[#liste + 1] = envoi
            end
        end
        return liste
    end

    -- Qui serait crédité si cette victime mourait maintenant ?
    function h.tueur(victime)
        h.morts = {}
        h.sb.now = h.sb.now + 2000 -- au-delà de l'anti-doublon de mort
        env.source = victime
        h.sb.events['baseevents:onPlayerDied'][1]()
        return h.morts[1] and h.morts[1].tueur
    end
    return h
end

local function refus(h, victime, raison, nom)
    T.equal(h.annulations, 1, nom .. ' : événement annulé une fois')
    T.equal(#h.touches, 1, nom .. ' : une seule touche journalisée')
    local touche = h.touches[1] or {}
    T.equal(touche.accepted, false, nom .. ' : touche refusée')
    T.equal(touche.reason, raison, nom .. ' : motif')
    T.equal(touche.victim, victime, nom .. ' : victime journalisée')
    T.equal(touche.sender, TIREUR, nom .. ' : tireur journalisé en nombre')
    T.equal(#h.marqueurs(), 0, nom .. ' : aucun marqueur de dégâts')
end

local function accepte(h, victimes, nom)
    T.equal(h.annulations, 0, nom .. ' : événement non annulé')
    T.equal(#h.touches, #victimes, nom .. ' : une touche par victime')
    T.equal(#h.marqueurs(), #victimes, nom .. ' : un marqueur par victime')
    for i, victime in ipairs(victimes) do
        local touche = h.touches[i] or {}
        T.equal(touche.victim, victime, nom .. ' : victime ' .. i)
        T.equal(touche.accepted, true, nom .. ' : acceptée ' .. i)
        T.equal(touche.reason, 'ok', nom .. ' : motif ok ' .. i)
    end
end

-- Dégât rendu à une victime permise d'un tir mêlé : le repli de Config, sauf précision.
local DEGAT_REPLI = 30

local function trouve(h, victime, acceptee)
    for _, touche in ipairs(h.touches) do
        if touche.victim == victime and touche.accepted == acceptee then return touche end
    end
end

-- Tir mêlé : l'événement est annulé ; chaque victime permise reçoit le dégât rendu
-- une fois et est créditée (un marqueur par ennemi permis) ; chaque victime refusée
-- est journalisée avec son motif, ne reçoit rien et n'est pas créditée.
local function mixte(h, permises, refusees, nom, degat)
    degat = degat or DEGAT_REPLI
    local journalisees, marqueurs = #refusees, 0
    for _, victime in ipairs(permises) do
        if victime ~= TIREUR then journalisees, marqueurs = journalisees + 1, marqueurs + 1 end
    end
    T.equal(h.annulations, 1, nom .. ' : événement annulé une fois')
    T.equal(#h.touches, journalisees, nom .. ' : une touche par victime journalisée')
    for _, r in ipairs(refusees) do
        local touche = trouve(h, r.victime, false)
        T.equal(touche and touche.reason, r.raison, nom .. ' : motif de la victime refusée ' .. r.victime)
        T.equal(#h.degats(r.victime), 0, nom .. ' : rien rendu à la victime refusée ' .. r.victime)
    end
    for _, victime in ipairs(permises) do
        if victime ~= TIREUR then
            T.check(trouve(h, victime, true) ~= nil, nom .. ' : victime permise acceptée ' .. victime)
        end
        local rendus = h.degats(victime)
        T.equal(#rendus, 1, nom .. ' : dégât rendu une fois à ' .. victime)
        T.equal(rendus[1] and rendus[1].args[1], degat, nom .. ' : montant rendu à ' .. victime)
    end
    T.equal(#h.marqueurs(), marqueurs, nom .. ' : un marqueur par ennemi permis')
end

-- ------------------------------------------------- 1. Une seule victime : inchangé
do
    local h = nouveau()
    h.tirer({ netId(ENNEMI) })
    accepte(h, { ENNEMI }, 'tir normal')
    local marqueur = h.marqueurs()[1]
    T.equal(marqueur.cible, TIREUR, 'marqueur envoyé au tireur')
    T.equal(marqueur.args[1].damage, 30, 'dégât du marqueur')
    T.equal(marqueur.args[1].fatal, false, 'marqueur non mortel')
    T.equal(h.touches[1].weapon, h.pistolet, 'arme journalisée')
    T.equal(h.touches[1].damage, 30, 'dégât journalisé')
    T.equal(h.tueur(ENNEMI), TIREUR, 'kill crédité au tireur')

    h = nouveau()
    h.tirer({ netId(ENNEMI) }, { weaponDamage = 41.9, willKill = true })
    T.equal(h.marqueurs()[1].args[1].damage, 41, 'dégât arrondi vers le bas')
    T.equal(h.marqueurs()[1].args[1].fatal, true, 'marqueur mortel')

    -- Formes équivalentes d'une seule cible.
    for nom, champs in pairs({
        ['hitGlobalId à 0'] = { hitGlobalId = 0 },
        ['hitGlobalId absent'] = { hitGlobalId = 'ABSENT' },
        ['hitGlobalIds absent'] = { hitGlobalIds = 'ABSENT' },
        ['hitGlobalIds vide'] = { hitGlobalIds = {} },
    }) do
        h = nouveau()
        h.tirer({ netId(ENNEMI) }, champs)
        accepte(h, { ENNEMI }, nom)
    end

    -- Se blesser soi-même : ni annulé, ni journalisé, ni crédité.
    h = nouveau()
    h.tirer({ netId(TIREUR) }, { weaponType = h.sb.env.ShotValidation.joaat('WEAPON_EXPLOSION') })
    T.equal(h.annulations, 0, 'dégât sur soi : non annulé')
    T.equal(#h.touches, 0, 'dégât sur soi : non journalisé')
    T.equal(#h.marqueurs(), 0, 'dégât sur soi : sans marqueur')
    T.equal(h.tueur(TIREUR), 'personne', 'dégât sur soi : aucun tueur')
end

-- ------------------------- 2. Aucune victime joueur, mode sans règle : rien ne se passe
do
    local h = nouveau()
    h.entrer(TIREUR, 'autre', 'A')
    for nom, cibles in pairs({
        objet = { OBJET }, vehicule = { VEHICULE }, pnj = { PNJ }, inconnu = { INCONNU },
        ['deux objets'] = { OBJET, VEHICULE }, zero = { 0 }, vide = {},
        ['ped disparu'] = { netId(DISPARU) }, ['entité non ped'] ={ netId(PAS_UN_PED) },
    }) do
        h.tirer(cibles)
        T.equal(h.annulations, 0, nom .. ' : non annulé')
        T.equal(#h.touches, 0, nom .. ' : rien de journalisé')
        T.equal(#h.sb.sent, 0, nom .. ' : rien envoyé')
    end
    h.tirer(nil, { hitGlobalId = 'ABSENT' })
    T.equal(h.annulations, 0, 'aucun identifiant : non annulé')
    h.sb.events.weaponDamageEvent[1]('pas un joueur', { hitGlobalId = netId(PROTEGE) })
    T.equal(h.annulations, 0, 'tireur illisible : ignoré')
    for _, ligne in ipairs(h.journal) do
        T.check(not ligne:find('refusé', 1, true), 'aucun refus écrit dans la console')
    end
end

-- ---------------- 2 bis. Aucune victime joueur, mode à règle (redzone) : dégât refusé
do
    local h = nouveau()
    for nom, cibles in pairs({
        objet = { OBJET }, vehicule = { VEHICULE }, pnj = { PNJ }, inconnu = { INCONNU },
        ['ped disparu'] = { netId(DISPARU) }, ['entité non ped'] = { netId(PAS_UN_PED) },
    }) do
        h.tirer(cibles)
        refus(h, nil, 'victime-inconnue', 'mode à règle, ' .. nom)
        T.equal(#h.sb.sent, 0, 'mode à règle, ' .. nom .. ' : rien envoyé')
    end
    for nom, cibles in pairs({ zero = { 0 }, vide = {} }) do
        h.tirer(cibles)
        T.equal(h.annulations, 1, 'mode à règle, ' .. nom .. ' : annulé')
        T.equal(#h.touches, 0, 'mode à règle, ' .. nom .. ' : aucune cible à journaliser')
    end
    T.equal(#h.journal, 0, 'mode à règle : rien dans la console')

    -- Mêlée à un joueur permis : le joueur prend le dégât, l'inconnue ne prend rien.
    for nom, inconnue in pairs({ pnj = PNJ, inconnu = INCONNU, ['ped disparu'] = netId(DISPARU) }) do
        h = nouveau()
        h.tirer({ netId(ENNEMI), inconnue })
        local n = 'mode à règle, ennemi puis ' .. nom
        T.equal(h.annulations, 1, n .. ' : événement annulé une fois')
        T.equal(#h.touches, 2, n .. ' : deux touches journalisées')
        T.check(trouve(h, ENNEMI, true) ~= nil, n .. ' : ennemi accepté')
        T.equal((trouve(h, nil, false) or {}).reason, 'victime-inconnue', n .. ' : inconnue refusée')
        T.equal(#h.degats(ENNEMI), 1, n .. ' : dégât rendu à l\'ennemi')
        T.equal(#h.degats(), 1, n .. ' : dégât rendu à lui seul')
    end
    -- Un véhicule ou un objet n'est pas un joueur : le tir reste tel quel.
    for nom, chose in pairs({ objet = OBJET, vehicule = VEHICULE }) do
        h = nouveau()
        h.tirer({ netId(ENNEMI), chose })
        accepte(h, { ENNEMI }, 'mode à règle, ennemi puis ' .. nom)
    end
    -- Inconnue mêlée au tireur seul : personne à qui rendre le dégât.
    h = nouveau()
    h.tirer({ netId(TIREUR), INCONNU })
    refus(h, nil, 'victime-inconnue', 'mode à règle, tireur et inconnue')
    -- Sans règle de mode, une inconnue ne change rien.
    h = nouveau()
    h.entrer(TIREUR, 'autre', 'A')
    h.entrer(ENNEMI, 'autre', 'B')
    h.tirer({ netId(ENNEMI), INCONNU })
    accepte(h, { ENNEMI }, 'mode sans règle, ennemi puis inconnue')
end

-- ------------------------------------- 3. Chaque interdit, seul puis mêlé à un ennemi
local function explosion(h) return { weaponType = h.sb.env.ShotValidation.joaat('WEAPON_EXPLOSION') } end
local function horsLoadout(h) return { weaponType = h.sb.env.ShotValidation.joaat('WEAPON_RPG') } end
local function tropFort() return { weaponDamage = 51 } end
local function plafond(config)
    config.ShotValidation.damageCaps = { WEAPON_PISTOL = { body = 50, head = 50 } }
    config.ShotValidation.actions['degat-plafond'] = 'refuser'
end

-- Une règle par victime distincte, dans l'ordre des cibles, même lorsque
-- l'événement répète un identifiant et que la cible du milieu est interdite.
do
    local h = nouveau()
    h.tirer({ netId(ENNEMI2), netId(HORS_ZONE), netId(ENNEMI), netId(ENNEMI2) })
    T.deepEqual(h.controles, {
        { TIREUR, ENNEMI2 }, { TIREUR, HORS_ZONE }, { TIREUR, ENNEMI },
    }, 'export de dégâts, tireur puis victime pour chaque cible distincte')
    mixte(h, { ENNEMI2, ENNEMI }, { { victime = HORS_ZONE, raison = 'regle-mode' } }, 'règle par cible')
end

-- Interdits liés à la victime : l'ennemi seul serait permis.
for raison, cible in pairs({
    mode = LOBBY, protege = PROTEGE, equipe = ALLIE, ['regle-mode'] = HORS_ZONE,
}) do
    local h = nouveau()
    h.tirer({ netId(cible) })
    refus(h, cible, raison, raison .. ' seul')

    -- Un ennemi permis dans le tir reçoit le dégât rendu ; la victime interdite est
    -- journalisée seule, et l'événement est annulé pour tout le monde.
    for nom, cibles in pairs({
        ['en second'] = { netId(ENNEMI), netId(cible) },
        ['en premier'] = { netId(cible), netId(ENNEMI) },
        ['en troisième'] = { netId(ENNEMI), netId(ENNEMI2), netId(cible) },
    }) do
        h = nouveau()
        h.tirer(cibles)
        local permises = nom == 'en troisième' and { ENNEMI, ENNEMI2 } or { ENNEMI }
        mixte(h, permises, { { victime = cible, raison = raison } }, raison .. ' ' .. nom)
        T.equal(h.tueur(ENNEMI), TIREUR, raison .. ' ' .. nom .. ' : ennemi crédité au tireur')
    end

    -- Sans ennemi permis, rien n'est rendu : l'événement est simplement annulé.
    for nom, cibles in pairs({
        ['après un objet'] = { OBJET, netId(cible) },
        ['après un véhicule'] = { VEHICULE, netId(cible) },
    }) do
        h = nouveau()
        h.tirer(cibles)
        refus(h, cible, raison, raison .. ' ' .. nom)
        T.equal(h.tueur(ENNEMI), 'personne', raison .. ' ' .. nom .. ' : ennemi non crédité')
    end

    -- Le tireur n'est jamais une victime à qui le dégât est rendu : avec une victime
    -- refusée et aucun ennemi permis, le tir est annulé sans rien rendu.
    for nom, cibles in pairs({
        ['après le tireur'] = { netId(TIREUR), netId(cible) },
        ['avant le tireur'] = { netId(cible), netId(TIREUR) },
    }) do
        h = nouveau()
        h.tirer(cibles)
        refus(h, cible, raison, raison .. ' ' .. nom)
        T.equal(#h.degats(), 0, raison .. ' ' .. nom .. ' : aucun dégât rendu')
    end

    -- hitGlobalId seul désigne l'ennemi, la liste cache l'interdit (et l'inverse).
    h = nouveau()
    h.tirer({ netId(cible) }, { hitGlobalId = netId(ENNEMI) })
    mixte(h, { ENNEMI }, { { victime = cible, raison = raison } }, raison .. ' caché dans la liste')
    h = nouveau()
    h.tirer({ netId(ENNEMI) }, { hitGlobalId = netId(cible) })
    mixte(h, { ENNEMI }, { { victime = cible, raison = raison } }, raison .. ' hors de la liste')
end

-- Interdits liés au tir : la première victime est journalisée.
for raison, cas in pairs({
    ['arme-interdite'] = { champs = explosion },
    ['arme-hors-loadout'] = { champs = horsLoadout },
    ['degat-plafond'] = { champs = tropFort, config = plafond },
    ['degat-invalide'] = { champs = function() return { weaponDamage = -1 } end },
}) do
    for nom, cibles in pairs({
        seul = { netId(ENNEMI) }, deux = { netId(ENNEMI), netId(ENNEMI2) },
        ['avec le tireur'] = { netId(ENNEMI), netId(TIREUR) },
        ['après le tireur'] = { netId(TIREUR), netId(ENNEMI) },
    }) do
        local h = nouveau({ config = cas.config })
        h.tirer(cibles, cas.champs(h))
        refus(h, ENNEMI, raison, raison .. ' ' .. nom)
        T.equal(#h.journal, 1, raison .. ' ' .. nom .. ' : refus écrit une fois dans la console')
        T.check((h.journal[1] or ''):find(raison, 1, true), raison .. ' ' .. nom .. ' : motif dans la console')
        T.equal(h.tueur(ENNEMI), 'personne', raison .. ' ' .. nom .. ' : non crédité')
    end
end

-- Tireur lui-même interdit.
do
    local h = nouveau()
    h.sb.provided.SetProtected(TIREUR, true)
    h.tirer({ netId(ENNEMI), netId(ENNEMI2) })
    refus(h, ENNEMI, 'protege', 'tireur protégé')
    h = nouveau()
    h.sb.provided.SetMode(ENNEMI2, 'autre')
    h.tirer({ netId(ENNEMI), netId(ENNEMI2) })
    mixte(h, { ENNEMI }, { { victime = ENNEMI2, raison = 'mode' } }, 'seconde victime dans un autre mode')
end

-- ------------------------------------------------- 4. Plusieurs victimes permises
do
    local h = nouveau()
    h.tirer({ netId(ENNEMI), netId(ENNEMI2) }, { weaponType = h.pompe, weaponDamage = 12 })
    accepte(h, { ENNEMI, ENNEMI2 }, 'fusil à pompe sur deux ennemis')
    T.equal(h.tueur(ENNEMI), TIREUR, 'premier ennemi crédité')
    T.equal(h.tueur(ENNEMI2), TIREUR, 'second ennemi crédité')

    -- Deux plombs du même tir arrivent en deux événements : toujours permis.
    h = nouveau({ config = function(c) c.ShotValidation.fireIntervals = { WEAPON_PUMPSHOTGUN = 800 } end })
    h.sb.now = 5000
    h.tirer({ netId(ENNEMI) }, { weaponType = h.pompe })
    accepte(h, { ENNEMI }, 'premier plomb')
    h.tirer({ netId(ENNEMI2) }, { weaponType = h.pompe })
    accepte(h, { ENNEMI2 }, 'second plomb du même instant')

    h = nouveau()
    h.tirer({ netId(ENNEMI), netId(TIREUR) })
    T.equal(h.annulations, 0, 'ennemi et soi-même : permis')
    T.equal(#h.touches, 1, 'ennemi et soi-même : une touche')
    T.equal(h.touches[1].victim, ENNEMI, 'ennemi et soi-même : la victime est l\'ennemi')
    T.equal(#h.marqueurs(), 1, 'ennemi et soi-même : un marqueur')

    -- Identifiants flottants entiers : mêmes joueurs qu'en entier.
    h = nouveau()
    h.tirer({ netId(ENNEMI), netId(ENNEMI2) }, { hitGlobalIds = { netId(ENNEMI) + 0.0, netId(ENNEMI2) + 0.0 } })
    accepte(h, { ENNEMI, ENNEMI2 }, 'identifiants flottants entiers')

    -- Doublons : une victime citée plusieurs fois compte une fois.
    h = nouveau()
    h.tirer({ netId(ENNEMI), netId(ENNEMI), netId(ENNEMI2), netId(ENNEMI) })
    accepte(h, { ENNEMI, ENNEMI2 }, 'doublons')
    h = nouveau()
    h.tirer({ netId(ENNEMI2), netId(ENNEMI) }, { hitGlobalId = netId(ENNEMI) })
    accepte(h, { ENNEMI, ENNEMI2 }, 'hitGlobalId répété plus loin dans la liste')

    -- Un objet au milieu ne cache pas la suite.
    h = nouveau()
    h.tirer({ OBJET, netId(ENNEMI), VEHICULE, netId(ENNEMI2), netId(PAS_UN_PED) })
    accepte(h, { ENNEMI, ENNEMI2 }, 'joueurs mêlés à des objets')
end

-- ------------------------------------- 5. La cadence est comptée une fois par tir
local function cadence(config)
    config.ShotValidation.fireIntervals = { WEAPON_PISTOL = 200 }
    config.ShotValidation.actions.cadence = 'refuser'
end
do
    -- Une victime : même comportement qu'avant.
    local h = nouveau({ config = cadence })
    h.sb.now = 5000
    h.tirer({ netId(ENNEMI) })
    accepte(h, { ENNEMI }, 'cadence : premier tir')
    h.sb.now = 5100
    h.tirer({ netId(ENNEMI) })
    refus(h, ENNEMI, 'cadence', 'cadence : tir trop rapide')
    h.sb.now = 5200
    h.tirer({ netId(ENNEMI) })
    accepte(h, { ENNEMI }, 'cadence : tir suivant')

    -- Deux victimes dans un tir : acceptées ensemble, la cadence suit l'instant du tir.
    h = nouveau({ config = cadence })
    h.sb.now = 5000
    h.tirer({ netId(ENNEMI), netId(ENNEMI2) })
    accepte(h, { ENNEMI, ENNEMI2 }, 'cadence : deux victimes en un tir')
    h.sb.now = 5100
    h.tirer({ netId(ENNEMI), netId(ENNEMI2) })
    -- Le refus porte sur le tir : il est journalisé sur la première victime permise.
    refus(h, ENNEMI, 'cadence', 'cadence : deux victimes trop tôt')
    h.sb.now = 5200
    h.tirer({ netId(ENNEMI), netId(ENNEMI2) })
    accepte(h, { ENNEMI, ENNEMI2 }, 'cadence : deux victimes à temps')

    -- L'horloge avance pendant le traitement (pas de damageTime) : la seconde
    -- victime du même tir ne doit pas être comptée comme un second tir.
    h = nouveau({ config = cadence })
    h.sb.now = 5000
    local horloge = h.sb.env.GetGameTimer
    h.sb.env.GetGameTimer = function()
        h.sb.now = h.sb.now + 10
        return horloge()
    end
    h.tirer({ netId(ENNEMI), netId(ENNEMI2) }, { damageTime = 'ABSENT' })
    accepte(h, { ENNEMI, ENNEMI2 }, 'cadence : une fois par tir, pas par victime')

    -- Un tir mêlé (un ennemi permis) compte : le tir suivant, trop proche, est refusé.
    for nom, cibles in pairs({
        ['mêlé en second'] = { netId(ENNEMI), netId(PROTEGE) },
        ['mêlé en premier'] = { netId(PROTEGE), netId(ENNEMI) },
    }) do
        h = nouveau({ config = cadence })
        h.sb.now = 5000
        h.tirer(cibles)
        mixte(h, { ENNEMI }, { { victime = PROTEGE, raison = 'protege' } }, 'cadence : ' .. nom)
        h.sb.now = 5100
        h.tirer({ netId(ENNEMI) })
        refus(h, ENNEMI, 'cadence', 'cadence : tir mêlé compté, ' .. nom)
    end
    -- Un tir où aucune victime n'est permise ne compte pas, comme avant.
    h = nouveau({ config = cadence })
    h.sb.now = 5000
    h.tirer({ netId(PROTEGE) })
    refus(h, PROTEGE, 'protege', 'cadence : tir refusé seul')
    h.sb.now = 5100
    h.tirer({ netId(ENNEMI) })
    accepte(h, { ENNEMI }, 'cadence : tir refusé seul non compté')

    -- Se citer soi-même dans la liste ne permet pas d'échapper à la cadence.
    for nom, cibles in pairs({
        ['tireur en dernier'] = { netId(ENNEMI), netId(TIREUR) },
        ['tireur en premier'] = { netId(TIREUR), netId(ENNEMI) },
        ['tireur au milieu'] = { netId(ENNEMI), netId(TIREUR), netId(ENNEMI) },
    }) do
        h = nouveau({ config = cadence })
        h.sb.now = 5000
        h.tirer(cibles)
        T.equal(h.annulations, 0, nom .. ' : premier tir permis')
        h.sb.now = 5100
        h.tirer(cibles)
        refus(h, ENNEMI, 'cadence', nom)
    end
end

-- --------------------------------------------------------- 6. Nombre de victimes
do
    local function foule(n)
        local liste = {}
        for i = 1, n do liste[i] = netId(7 + i) end
        return liste
    end
    local maximum = nouveau().sb.env.Config.ShotValidation.maxVictims
    T.equal(math.type(maximum), 'integer', 'maxVictims est un entier')
    -- 8 plombs au plus par cartouche (BulletsInBatch de gf_weapons) : jamais en dessous.
    T.check(maximum and maximum >= 8 and maximum < 50, 'maxVictims laisse passer toute cartouche')

    local h = nouveau()
    h.tirer(foule(maximum or 16))
    T.equal(h.annulations, 0, 'au maximum : permis')
    T.equal(#h.touches, maximum, 'au maximum : toutes les victimes comptées')

    h = nouveau()
    h.tirer(foule((maximum or 16) + 1))
    refus(h, 8, 'trop-de-victimes', 'au-delà du maximum')
    T.equal(h.tueur(8), 'personne', 'au-delà du maximum : aucun crédit')
    T.equal(#h.journal, 1, 'au-delà du maximum : refus écrit dans la console')
    T.check((h.journal[1] or ''):find('trop-de-victimes', 1, true), 'motif dans la console')

    -- Un interdit caché derrière le maximum ne passe pas.
    h = nouveau()
    local cibles = foule(maximum or 16)
    cibles[#cibles + 1] = netId(PROTEGE)
    h.tirer(cibles)
    T.equal(h.annulations, 1, 'interdit caché derrière le maximum : annulé')
    T.equal(#h.marqueurs(), 0, 'interdit caché derrière le maximum : aucun marqueur')

    -- Les doublons ne remplissent pas la limite.
    h = nouveau({ config = function(c) c.ShotValidation.maxVictims = 2 end })
    h.tirer({ netId(ENNEMI), netId(ENNEMI), netId(ENNEMI), netId(ENNEMI2) })
    accepte(h, { ENNEMI, ENNEMI2 }, 'limite lue dans la configuration, doublons ignorés')
    h.tirer({ netId(ENNEMI), netId(ENNEMI2), netId(9) })
    refus(h, ENNEMI, 'trop-de-victimes', 'limite réglée à 2')
end

-- ------------------------------------- 7. Identifiant qui n'est pas un entier
-- Refus de tout l'événement : rien n'est ignoré, rien n'est crédité.
do
    for nom, champs in pairs({
        ['hitGlobalIds non table'] = { hitGlobalIds = 7 },
        ['chaîne dans la liste'] = { hitGlobalIds = { netId(ENNEMI), '1003' } },
        ['NaN dans la liste'] = { hitGlobalIds = { netId(ENNEMI), 0 / 0 } },
        ['fraction dans la liste'] = { hitGlobalIds = { netId(ENNEMI), netId(ENNEMI2) + 0.5 } },
    }) do
        local h = nouveau()
        h.tirer({ netId(ENNEMI) }, champs)
        refus(h, ENNEMI, 'identifiant-invalide', nom)
        T.equal(h.tueur(ENNEMI), 'personne', nom .. ' : non crédité')
    end
end

-- ----------------------------------- 8. Tir mêlé : coéquipier et ennemi (fusil à pompe)
do
    local h = nouveau()
    h.tirer({ netId(ALLIE), netId(ENNEMI) }, { weaponType = h.pompe, weaponDamage = 12 })
    mixte(h, { ENNEMI }, { { victime = ALLIE, raison = 'equipe' } }, 'pompe : coéquipier et ennemi', 12)
    T.equal(h.tueur(ENNEMI), TIREUR, 'pompe : l\'ennemi tué est crédité au tireur')
    T.equal(h.morts[1] and h.morts[1].arme, h.pompe, 'pompe : kill avec l\'arme du tir')
    T.equal(h.tueur(ENNEMI), nil, 'pompe : une seule mort par vie')
end

-- Le client annonce une autre arme pour la mort : c'est l'arme du tir enregistrée qui compte.
do
    local h = nouveau()
    h.tirer({ netId(ENNEMI) }, { weaponType = h.pompe })
    h.sb.now = h.sb.now + 2000
    h.sb.env.source = ENNEMI
    h.sb.events['baseevents:onPlayerKilled'][1](nil, { weaponhash = h.pistolet })
    T.equal(h.morts[1] and h.morts[1].tueur, TIREUR, 'arme annoncée : kill au tireur')
    T.equal(h.morts[1] and h.morts[1].arme, h.pompe, 'arme annoncée par le client ignorée')
end

-- ------------- 9. Tricheur : une victime n'obtient jamais plus qu'un tir simple
do
    -- Un joueur d'un autre mode ajouté à la liste : l'ennemi reçoit le dégât rendu seul.
    local h = nouveau()
    h.sb.provided.SetMode(10, 'autre')
    h.tirer({ netId(ENNEMI), netId(10) }, { weaponDamage = 0 })
    mixte(h, { ENNEMI }, { { victime = 10, raison = 'mode' } }, 'tricheur : joueur d\'un autre mode')

    h = nouveau()
    h.tirer({ netId(ENNEMI), netId(PROTEGE) }, { weaponDamage = 0 })
    mixte(h, { ENNEMI }, { { victime = PROTEGE, raison = 'protege' } }, 'tricheur : ennemi protégé')

    -- Une victime citée trois fois : permise, comptée une fois, rien rendu (dégât natif).
    h = nouveau()
    h.tirer({ netId(ENNEMI), netId(ENNEMI), netId(ENNEMI) }, { weaponDamage = 0 })
    T.equal(h.annulations, 0, 'tricheur : victime en double, non annulé')
    T.equal(#h.degats(), 0, 'tricheur : victime en double, rien rendu')
    T.equal(#h.marqueurs(), 1, 'tricheur : victime en double, un marqueur')

    -- Quinze ennemis permis et un protégé : chacun reçoit le dégât rendu une seule fois.
    h = nouveau()
    local liste, permis = {}, {}
    for i = 1, 15 do
        liste[i] = netId(7 + i)
        permis[i] = 7 + i
    end
    liste[16] = netId(PROTEGE)
    h.tirer(liste, { weaponDamage = 0 })
    mixte(h, permis, { { victime = PROTEGE, raison = 'protege' } }, 'tricheur : seize victimes')

    -- Seize ennemis permis, sans refus : rien n'est rendu, le dégât reste natif.
    h = nouveau()
    local tous = {}
    for i = 1, 16 do tous[i] = netId(7 + i) end
    h.tirer(tous, { weaponDamage = 0 })
    T.equal(h.annulations, 0, 'tricheur : seize ennemis permis, non annulé')
    T.equal(#h.degats(), 0, 'tricheur : seize ennemis permis, rien rendu')

    -- Un tir mêlé compte une seule fois pour la cadence, quel que soit le nombre de victimes.
    h = nouveau({ config = cadence })
    h.sb.now = 5000
    h.tirer({ netId(ENNEMI), netId(ENNEMI2), netId(PROTEGE) })
    h.sb.now = 5100
    h.tirer({ netId(ENNEMI2) })
    refus(h, ENNEMI2, 'cadence', 'tricheur : tir mêlé compté une fois')
end

-- ----------------- 10. Refus du tir ou du tireur : tout est annulé, rien n'est rendu
do
    -- Arme interdite : l'ennemi permis du mélange ne reçoit ni dégât ni crédit.
    local h = nouveau()
    h.tirer({ netId(ALLIE), netId(ENNEMI) }, explosion(h))
    refus(h, ENNEMI, 'arme-interdite', 'refus du tir dans un mélange')
    T.equal(#h.degats(), 0, 'refus du tir dans un mélange : rien rendu')
    T.equal(h.tueur(ENNEMI), 'personne', 'refus du tir dans un mélange : non crédité')

    -- Tireur protégé : tout est annulé, la première victime est journalisée.
    h = nouveau()
    h.sb.provided.SetProtected(TIREUR, true)
    h.tirer({ netId(ALLIE), netId(ENNEMI) })
    refus(h, ALLIE, 'protege', 'tireur protégé dans un mélange')
    T.equal(#h.degats(), 0, 'tireur protégé dans un mélange : rien rendu')

    -- Un plafond de l'arme est la borne du dégât rendu, à la place du repli.
    h = nouveau({ config = plafond })
    h.tirer({ netId(ENNEMI), netId(PROTEGE) }, { weaponDamage = 45 })
    mixte(h, { ENNEMI }, { { victime = PROTEGE, raison = 'protege' } }, 'plafond de l\'arme', 45)
end

-- --------- 11. Le tireur dans sa propre liste : jamais de dégât rendu à lui-même
do
    -- Tireur et coéquipier : annulé, rien rendu au tireur.
    local h = nouveau()
    h.tirer({ netId(TIREUR), netId(ALLIE) })
    refus(h, ALLIE, 'equipe', 'tireur et coéquipier')
    T.equal(#h.degats(), 0, 'tireur et coéquipier : rien rendu')

    -- Tireur, ennemi et coéquipier : le dégât va à l'ennemi seul, jamais au tireur.
    h = nouveau()
    h.tirer({ netId(TIREUR), netId(ENNEMI), netId(ALLIE) })
    mixte(h, { ENNEMI }, { { victime = ALLIE, raison = 'equipe' } }, 'tireur, ennemi et coéquipier')
    T.equal(#h.degats(TIREUR), 0, 'tireur, ennemi et coéquipier : aucun dégât rendu au tireur')

    -- Tireur et ennemi, sans refus : laissé tel quel, rien rendu.
    h = nouveau()
    h.tirer({ netId(TIREUR), netId(ENNEMI) })
    accepte(h, { ENNEMI }, 'tireur et ennemi')
    T.equal(#h.degats(), 0, 'tireur et ennemi : rien rendu')
end

-- ------- 12. Touche mortelle (484 annoncé, willKill) : 200 rendus, la victime meurt, un kill
do
    local h = nouveau()
    h.tirer({ netId(ENNEMI), netId(ALLIE) }, { weaponDamage = 484, willKill = true })
    mixte(h, { ENNEMI }, { { victime = ALLIE, raison = 'equipe' } }, 'touche mortelle 484', 200)
    local marqueur = h.marqueurs()[1]
    T.equal(marqueur.args[1].damage, 200, 'touche mortelle : marqueur à 200')
    T.equal(marqueur.args[1].fatal, true, 'touche mortelle : marqueur mortel')
    T.equal(h.tueur(ENNEMI), TIREUR, 'touche mortelle : la victime meurt, kill au tireur')
    T.equal(h.morts[1] and h.morts[1].victime, ENNEMI, 'touche mortelle : la victime est morte')
    T.equal(h.morts[1] and h.morts[1].arme, h.pistolet, 'touche mortelle : kill avec l\'arme du tir')
    T.equal(h.tueur(ENNEMI), nil, 'touche mortelle : une seule mort par vie')
end

-- ------------- 13. Repli par arme (weaponDamage absent ou nul) : table ou repli commun
do
    local h = nouveau()
    local jak12 = h.sb.env.ShotValidation.joaat('WEAPON_JAK12')
    local chargement = { x = 0, y = 0, z = 0, heading = 0,
        weapons = { { name = 'WEAPON_JAK12', ammo = 10 }, { name = 'WEAPON_PISTOL', ammo = 10 } } }
    h.sb.provided.Spawn(TIREUR, chargement)
    h.tirer({ netId(ENNEMI), netId(ALLIE) }, { weaponType = jak12, weaponDamage = 0 })
    mixte(h, { ENNEMI }, { { victime = ALLIE, raison = 'equipe' } }, 'fusil à pompe, weaponDamage 0', 52)

    h = nouveau()
    h.sb.provided.Spawn(TIREUR, chargement)
    -- weaponDamage absent : la validation existante refuse le tir (degat-invalide) avant
    -- tout calcul ; le repli n'entre donc en jeu que pour une valeur nulle.
    h.tirer({ netId(ENNEMI), netId(ALLIE) }, { weaponType = jak12, weaponDamage = 'ABSENT' })
    refus(h, ENNEMI, 'degat-invalide', 'fusil à pompe, weaponDamage absent')

    -- Une arme sans ligne dans degatsMeles : le repli commun.
    h = nouveau()
    h.tirer({ netId(ENNEMI), netId(ALLIE) }, { weaponDamage = 0 })
    mixte(h, { ENNEMI }, { { victime = ALLIE, raison = 'equipe' } }, 'pistolet, weaponDamage 0', DEGAT_REPLI)

    -- weaponDamage positif : c'est le montant, même pour un fusil à pompe (484 : borné à 200).
    h = nouveau()
    h.sb.provided.Spawn(TIREUR, chargement)
    h.tirer({ netId(ENNEMI), netId(ALLIE) }, { weaponType = jak12, weaponDamage = 484 })
    mixte(h, { ENNEMI }, { { victime = ALLIE, raison = 'equipe' } }, 'fusil à pompe, 484', 200)
end

-- ------------- 13 bis. Plafond de l'arme : le plafond du corps borne le dégât rendu
do
    local h = nouveau({ config = function(c)
        c.ShotValidation.damageCaps = { WEAPON_PISTOL = { body = 40, head = 60 } }
    end })
    -- Tir à la tête (composant 20) : ShotValidation accepte 55 (plafond de la tête 60) ;
    -- le dégât rendu reste borné au plafond du corps (40).
    h.tirer({ netId(ENNEMI), netId(ALLIE) }, { weaponDamage = 55, hitComponent = 20 })
    mixte(h, { ENNEMI }, { { victime = ALLIE, raison = 'equipe' } }, 'plafond du corps sur tir à la tête', 40)
end

-- ------------- 14. Console : seuls les refus du tir s'écrivent
do
    local h = nouveau()
    h.tirer({ netId(ENNEMI), netId(ALLIE) })
    T.equal(#h.journal, 0, 'coéquipier dans un mélange : rien dans la console')

    h = nouveau()
    h.tirer({ netId(ALLIE) })
    T.equal(#h.journal, 0, 'coéquipier seul : rien dans la console')

    h = nouveau()
    h.sb.provided.SetProtected(TIREUR, true)
    h.tirer({ netId(ENNEMI), netId(ENNEMI2) })
    T.equal(#h.journal, 0, 'tireur protégé : rien dans la console')

    h = nouveau()
    h.tirer({ netId(ALLIE), netId(ENNEMI) }, explosion(h))
    T.equal(#h.journal, 1, 'arme interdite dans un mélange : écrite une fois')
end

-- ----------------------------- La distance est jugée victime par victime (SEC-05)
for _, ordre in ipairs({ 'proche en premier', 'loin en premier' }) do
    local cibles = ordre == 'proche en premier' and { netId(ENNEMI), netId(ENNEMI2) } or { netId(ENNEMI2), netId(ENNEMI) }
    local function tirLointain(action, actif)
        local h = nouveau({ config = function(config)
            config.ShotValidation.actions.distance = action
            config.ShotValidation.enabled = actif ~= false
        end })
        h.loin[ENNEMI2] = h.sb.env.Config.ShotValidation.maxDistance + 1.0
        h.tirer(cibles)
        return h
    end
    local h = tirLointain('refuser')
    mixte(h, { ENNEMI }, { { victime = ENNEMI2, raison = 'distance' } }, 'distance, ' .. ordre)
    T.equal(h.tueur(ENNEMI2), 'personne', 'distance, ' .. ordre .. ' : le joueur trop loin n\'est pas crédité')

    h = tirLointain('journal')
    T.equal(h.annulations, 0, 'distance signalée, ' .. ordre .. ' : non annulé')
    T.equal(trouve(h, ENNEMI2, true).reason, 'journal-distance', 'distance signalée, ' .. ordre .. ' : joueur loin')
    T.equal(trouve(h, ENNEMI, true).reason, 'ok', 'distance signalée, ' .. ordre .. ' : joueur proche')

    h = tirLointain('refuser', false)
    T.equal(h.annulations, 0, 'distance, ' .. ordre .. ' : contrôle éteint avec ShotValidation')
end
do
    -- Seule victime trop loin : tout est annulé, et le refus est écrit en console.
    local h = nouveau({ config = function(config) config.ShotValidation.actions.distance = 'refuser' end })
    h.loin[ENNEMI] = h.sb.env.Config.ShotValidation.maxDistance + 1.0
    h.tirer({ netId(ENNEMI) })
    refus(h, ENNEMI, 'distance', 'distance seule')
    T.equal(#h.journal, 1, 'distance seule : écrite en console')
end

T.finish('gf_core weaponDamageEvent')
