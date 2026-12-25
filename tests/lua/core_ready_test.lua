-- =============================================================================
--  SEC-01 - `gf_core:ready` ne doit jamais rendre protection, vie, armure ou
--  position à un joueur déjà apparu, mais doit rattraper une apparition ratée.
--
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/core_ready_test.lua
--
--  Les vrais scripts serveur de gf_core sont chargés dans l'ordre de leur
--  fxmanifest.lua : le test suit le manifeste, il ne le recopie pas.
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local CORE = 'server-data/resources/[sol]/gf_core/'
local SRC = 7
local PED = 70
local SPAWN = { x = 1500.0, y = -600.0, z = 40.0 }
local SCENE_LOBBY = { x = 0.0, y = 0.0, z = 1000.0 } -- gf_lobby : Config.Stage
local ORIGINE = { x = 0.0, y = 0.0, z = 70.0 }       -- personnage jamais apparu
local LOIN = { x = 2200.0, y = -600.0, z = 40.0 }    -- plus loin dans la même carte

local function scriptsServeur()
    local liste = {}
    for ligne in io.lines(F.root() .. '/' .. CORE .. 'fxmanifest.lua') do
        local script = ligne:match("^server_script '([^']+)'")
        if script then liste[#liste + 1] = script end
    end
    return liste
end

-- `monde` : ce que le serveur voit du joueur ; ped = 0 quand il charge encore.
local function demarrer()
    local monde = { ped = 0, coords = ORIGINE, logs = {} }
    local sb = F.sandbox({
        resource = 'gf_core',
        source = SRC,
        exports = { gf_db = require('visites')({
            uid = function() return 842 end,
            jeton = function() return monde.jeton or 'actuel' end,
        }) },
        globals = {
            print = function(texte) monde.logs[#monde.logs + 1] = tostring(texte) end,
            RegisterCommand = function() end,
            AddStateBagChangeHandler = function(_, _, fn) monde.sac = fn end,
            SetRoutingBucketPopulationEnabled = function() end,
            SetPlayerRoutingBucket = function() end,
            GetResourceState = function(nom) return nom == 'gf_inventory' and 'missing' or 'started' end,
            GetInvokingResource = function() return 'gf_test' end,
            GetPlayerName = function() return 'Joueur' end,
            GetPlayerIdentifiers = function() return { 'license:ab439', 'fivem:543', 'discord:111' } end,
            -- Base vide : les rôles et les bans ne sont pas testés ici.
            MySQL = {
                single = { await = function() return nil end },
                query = { await = function() return {} end },
                update = { await = function() return 0 end },
            },
            GetPlayerPed = function() return monde.ped end,
            GetEntityHealth = function(ped)
                T.equal(ped, PED, 'santé lue sur un personnage présent')
                if monde.muet then error('santé indisponible') end
                if monde.sansLecture then return nil end
                return monde.sante or 200
            end,
            GetEntityCoords = function(ped)
                T.check(ped == PED, 'position lue sur un personnage présent')
                return monde.coords
            end,
        },
    })
    sb.env._G = sb.env -- server.lua lit ses modules par _G
    sb:load(CORE .. 'config.lua')
    for _, script in ipairs(scriptsServeur()) do sb:script(CORE, script) end
    sb.provided.RegisterMode('attack', { label = 'Attaque', bucket = 11 })
    sb.provided.RegisterMode('redzone', { label = 'Redzone', bucket = 12 })

    local jeu = { sb = sb, monde = monde, core = sb.provided }
    jeu.graces = 0 -- événements qui ouvrent une grâce dans gf_audit
    for _, nom in ipairs({ 'gf:spawned', 'gf:armourGranted', 'gf:healGranted' }) do
        sb.env.AddEventHandler(nom, function() jeu.graces = jeu.graces + 1 end)
    end

    -- Ordres d'apparition envoyés au client, dans l'ordre.
    function jeu.spawns()
        local liste = {}
        for _, envoi in ipairs(sb.sent) do
            if envoi.nom == 'gf_core:spawn' then liste[#liste + 1] = envoi.args[1] end
        end
        return liste
    end

    -- Le personnage apparaît vraiment, là où le serveur le voit.
    function jeu.apparaitre(point)
        monde.ped, monde.coords = PED, point
        sb:advance(3000)
    end

    -- Envoie ready hors de la limite de débit ; rend le nombre d'ordres reçus.
    function jeu.ready()
        sb:advance(6000)
        local avant = #jeu.spawns()
        sb:emit('gf_core:ready')
        return #jeu.spawns() - avant
    end

    return jeu
end

local function spawnAttaque(jeu)
    jeu.core.Spawn(SRC, {
        x = SPAWN.x, y = SPAWN.y, z = SPAWN.z, heading = 0.0,
        vehicle = 'bison', freeze = true, protected = true,
    })
end

local function spawnRedzone(jeu, armour)
    jeu.core.Spawn(SRC, {
        x = SPAWN.x, y = SPAWN.y, z = SPAWN.z, heading = 0.0,
        armour = armour, protected = false,
    })
end

-- Suite réelle d'une manche d'Attaque : choix, placement (armes, dégel), combat.
local function jusquAuCombat(jeu)
    jeu.core.GiveWeapons(SRC, jeu.sb.env.Config.DefaultSelection, 100)
    jeu.core.Freeze(SRC, false)
    jeu.core.SetProtected(SRC, false)
end

-- ---------------------------------------------------------------- Critère 1
do -- Attaque : ready rejoué en plein combat
    local jeu = demarrer()
    jeu.ready()
    jeu.apparaitre(SCENE_LOBBY)
    jeu.core.SetMode(SRC, 'attack')
    spawnAttaque(jeu)
    jeu.apparaitre(SPAWN)
    jusquAuCombat(jeu)
    local graces = jeu.graces

    jeu.monde.coords = LOIN
    T.equal(jeu.ready(), 0, 'attaque : aucune nouvelle apparition')
    T.equal(jeu.core.IsProtected(SRC), false, 'attaque : protection non rendue')
    T.equal(jeu.sb.env.Player(SRC).state.gf_protected, false, 'attaque : état public non protégé')
    T.equal(jeu.graces, graces, 'attaque : aucune grâce gf_audit')
    T.check(table.concat(jeu.monde.logs, '\n'):find('gf_core:ready refusé', 1, true),
        'attaque : refus journalisé')

    -- Personnage caché au serveur : il est déjà apparu, donc refus quand même.
    jeu.monde.ped = 0
    T.equal(jeu.ready(), 0, 'attaque : refus même sans personnage visible')
    T.equal(jeu.graces, graces, 'attaque : toujours aucune grâce')
end

do -- Redzone : ready rejoué pour être soigné et téléporté
    local jeu = demarrer()
    jeu.ready()
    jeu.apparaitre(SCENE_LOBBY)
    jeu.core.SetMode(SRC, 'redzone')
    spawnRedzone(jeu, 100)
    jeu.apparaitre(SPAWN)
    local graces = jeu.graces
    jeu.monde.coords = LOIN
    for essai = 1, 3 do
        T.equal(jeu.ready(), 0, 'redzone : aucune nouvelle apparition, essai ' .. essai)
    end
    T.equal(jeu.graces, graces, 'redzone : aucune grâce gf_audit')
end

do -- Joueur réapparu ailleurs : la première apparition vue suffit
    local jeu = demarrer()
    jeu.core.SetMode(SRC, 'redzone')
    spawnRedzone(jeu)
    jeu.apparaitre(SPAWN)
    jeu.core.Spawn(SRC, { x = LOIN.x, y = LOIN.y, z = LOIN.z, protected = false })
    T.equal(jeu.ready(), 0, 'réapparition : pas de rejeu')
end

do -- Apparition lente, vue seulement au moment du ready
    local jeu = demarrer()
    jeu.core.SetMode(SRC, 'redzone')
    spawnRedzone(jeu)
    jeu.sb:advance(3000) -- pas encore de personnage
    jeu.monde.ped, jeu.monde.coords = PED, SPAWN
    T.equal(jeu.ready(), 0, 'apparition lente : pas de rejeu')
end

for _, cas in ipairs({ 0, -1, 0/0, math.huge, 'absent', 'muet' }) do
    local jeu = demarrer()
    jeu.core.SetMode(SRC, 'redzone')
    spawnRedzone(jeu)
    jeu.apparaitre(ORIGINE)
    jeu.monde.sante, jeu.monde.sansLecture, jeu.monde.muet = cas, cas == 'absent', cas == 'muet'
    T.equal(jeu.ready(), 0, 'aucun rappel quand la santé est morte ou illisible ' .. tostring(cas))
    jeu.monde.sante, jeu.monde.sansLecture, jeu.monde.muet = 200, false, false
    T.equal(jeu.ready(), 1, 'apparition ratée rattrapée après une lecture valide')
end

-- ---------------------------------------------------------------- Critère 2
do -- Client placé dans un mode pendant son chargement, prêt en plein combat
    local jeu = demarrer()
    jeu.core.SetMode(SRC, 'attack')
    spawnAttaque(jeu)
    jeu.sb:advance(3000)
    jusquAuCombat(jeu)
    jeu.monde.ped, jeu.monde.coords = PED, ORIGINE

    T.equal(jeu.ready(), 1, 'chargement : le personnage est rendu')
    local liste = jeu.spawns()
    local ordre = liste[#liste]
    T.equal(ordre.protected, false, 'chargement : protection de la phase réelle')
    T.equal(jeu.core.IsProtected(SRC), false, 'chargement : protection serveur')
    T.equal(ordre.freeze, false, 'chargement : joueur dégelé comme les autres')
    T.check(#(ordre.weapons or {}) > 0, 'chargement : armes données')
    T.equal(ordre.armour, 100, 'chargement : armure donnée')
    T.equal(ordre.x, SPAWN.x, 'chargement : point ordonné par le serveur')

    T.equal(jeu.ready(), 0, 'chargement : une seule fois par connexion')
end

do -- Même cas, partie finie entre-temps : le joueur doit être protégé
    local jeu = demarrer()
    jeu.core.SetMode(SRC, 'redzone')
    spawnRedzone(jeu)
    jeu.sb:advance(3000)
    jeu.core.SetProtected(SRC, true)
    T.equal(jeu.ready(), 1, 'sans personnage : apparition rejouée')
    local liste = jeu.spawns()
    T.equal(liste[#liste].protected, true, 'protection actuelle : oui')
    T.equal(jeu.core.IsProtected(SRC), true, 'protection serveur : oui')
end

do -- Joueur absent du serveur (natif muet) : pas d'erreur, apparition rejouée
    local jeu = demarrer()
    jeu.core.SetMode(SRC, 'redzone')
    spawnRedzone(jeu)
    jeu.monde.ped = nil
    T.equal(jeu.ready(), 1, 'natif muet : apparition rejouée')
    T.check(not table.concat(jeu.monde.logs, '\n'):find('refusé', 1, true),
        'rejeu accordé : aucun refus journalisé')
end

do -- Spectateur : le rejeu ne le fait pas revenir en jeu
    local jeu = demarrer()
    jeu.core.SetMode(SRC, 'attack')
    jeu.core.Spawn(SRC, { x = SPAWN.x, y = SPAWN.y, z = SPAWN.z, spectator = true, keepVehicle = true })
    T.equal(jeu.ready(), 1, 'spectateur : apparition rejouée')
    local liste = jeu.spawns()
    T.equal(liste[#liste].spectator, true, 'spectateur : le reste')
    T.equal(jeu.core.IsProtected(SRC), true, 'spectateur : toujours protégé')
end

-- Armure donnée avec les armes : celle demandée, sinon celle du réglage.
for _, cas in ipairs({ { demandee = 60, attendue = 60 }, { attendue = 'reglage' } }) do
    local jeu = demarrer()
    local attendue = cas.attendue == 'reglage' and jeu.sb.env.Config.SelectionArmour or cas.attendue
    jeu.core.SetMode(SRC, 'attack')
    spawnAttaque(jeu)
    jeu.sb:advance(3000)
    jeu.core.GiveWeapons(SRC, jeu.sb.env.Config.DefaultSelection, cas.demandee)
    jeu.ready()
    local liste = jeu.spawns()
    T.equal(liste[#liste].armour, attendue, 'armure rejouée : ' .. tostring(cas.attendue))
end

do -- Armes changées depuis l'ordre raté
    local jeu = demarrer()
    jeu.core.SetMode(SRC, 'redzone')
    spawnRedzone(jeu, 50)
    jeu.sb:advance(3000)
    jeu.core.UpdateWeapons(SRC, {})
    T.equal(jeu.ready(), 1, 'armes changées : apparition rejouée')
    local liste = jeu.spawns()
    T.check(#liste[#liste].weapons > 0, 'armes actuelles rendues')
    T.equal(liste[#liste].armour, 50, 'armure de l\'ordre gardée')
end

do -- Ordre encore en route : pas de doublon, rattrapage au ready suivant
    local jeu = demarrer()
    jeu.core.SetMode(SRC, 'redzone')
    jeu.sb:advance(10000)
    spawnRedzone(jeu)
    jeu.sb:emit('gf_core:ready')
    T.equal(#jeu.spawns(), 1, 'ordre en route : pas de doublon')
    T.equal(jeu.ready(), 1, 'ordre raté : rattrapé ensuite')
end

do -- Déconnexion : rien ne reste du joueur précédent
    local jeu = demarrer()
    jeu.core.SetMode(SRC, 'redzone')
    spawnRedzone(jeu)
    jeu.apparaitre(SPAWN)
    jeu.sb:emit('playerDropped')
    jeu.monde.ped = 0
    jeu.core.SetMode(SRC, 'redzone')
    T.equal(jeu.ready(), 0, 'nouvelle session : aucun ordre à rejouer')
    spawnRedzone(jeu)
    jeu.sb:advance(3000)
    T.equal(jeu.ready(), 1, 'nouvelle session : apparition ratée rejouée')
end

-- ---------------------------------------------------------------- Critère 3
do -- Lobby : inchangé
    local jeu = demarrer()
    T.equal(jeu.ready(), 1, 'lobby : première connexion')
    local texte = table.concat(jeu.monde.logs, ' ')
    for _, secret in ipairs({ 'license:ab439', 'fivem:543', 'discord:111' }) do
        T.check(not texte:find(secret, 1, true), 'aucun identifiant persistant dans le journal')
    end
    T.equal(jeu.core.GetMode(SRC), 'lobby', 'lobby : mode posé')
    T.equal(jeu.spawns()[1].protected, true, 'lobby : joueur protégé')
    jeu.apparaitre(SCENE_LOBBY)
    T.equal(jeu.ready(), 1, 'lobby : ready renvoie le lobby')
    T.equal(jeu.ready(), 1, 'lobby : et encore')
    jeu.apparaitre(jeu.spawns()[3])
    T.equal(jeu.ready(), 1, 'lobby : même une fois vu au point du lobby')

    -- Ready pendant une apparition en cours : renvoi 3,2 s plus tard.
    jeu.core.SetMode(SRC, 'redzone')
    jeu.sb:advance(6000)
    jeu.core.SetMode(SRC, 'lobby')
    local avant = #jeu.spawns()
    jeu.sb:emit('gf_core:ready')
    T.equal(#jeu.spawns(), avant, 'lobby : pas de doublon immédiat')
    jeu.sb:advance(3000)
    jeu.sb:advance(200)
    T.equal(#jeu.spawns(), avant + 1, 'lobby : renvoi différé')
end

for _, cas in ipairs({ 'départ', 'autre vie', 'réouverture' }) do
    local j = demarrer()
    j.core.SetMode(SRC, 'lobby')
    j.sb:emit('gf_core:ready')
    if cas == 'départ' then j.sb:emit('playerDropped') end
    if cas == 'réouverture' then j.monde.jeton = 'renouvelé'
    else j.core.SetMode(SRC, 'redzone') j.core.SetMode(SRC, 'lobby') end
    local nb = #j.spawns()
    j.sb:advance(3200)
    T.equal(#j.spawns(), nb, 'le renvoi différé appartient à la vie initiale, ' .. cas)
end

do
    local j = demarrer()
    j.core.SetMode(SRC, 'redzone')
    spawnRedzone(j)
    j.sb:advance(1600)
    spawnRedzone(j)
    j.sb:advance(1500)
    j.sb:emit('gf_core:ready')
    T.equal(#j.spawns(), 2, 'un ancien rappel ne déverrouille pas la dernière apparition')
end

do
    local j = demarrer()
    j.core.SetMode(SRC, 'lobby')
    local player = j.sb.env.Player(SRC)
    j.monde.sac('player:7', 'gf_mode', 'inconnu')
    j.core.SetMode(SRC, 'redzone')
    j.sb:advance(0)
    T.equal(player.state.gf_mode, 'redzone', 'la correction ne rétablit pas un ancien mode')
    j.monde.sac('player:7', 'gf_mode', 'inconnu')
    j.monde.jeton = 'nouveau'
    player.state.gf_mode = 'autre'
    j.sb:advance(0)
    T.equal(player.state.gf_mode, 'autre', 'pas de correction sur une visite plus récente')
    T.check(not table.concat(j.monde.logs, ' '):match('src=7'), 'aucune route dans le journal')
end

T.finish('gf_core:ready')
