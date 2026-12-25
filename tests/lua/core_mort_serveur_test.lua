-- =============================================================================
--  Mort constatée par le serveur (gf_core), et ce qui en découle en Attaque et
--  en Redzone. Les vrais fichiers serveur de gf_core, gf_attack, gf_redzone et
--  gf_audit tournent dans le faux serveur de tests/lua/lib/monde.lua.
--  Lancement : lua5.4 tests/lua/core_mort_serveur_test.lua
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local M = require('monde')

dofile(RACINE .. '/server-data/resources/[sol]/gf_core/shot_validation.lua')
local joaat = ShotValidation.joaat
local CARABINE, PISTOLET = joaat('WEAPON_SPECIALCARBINE'), joaat('WEAPON_APPISTOL')

local TOUT = { 'gf_core', 'gf_attack', 'gf_redzone', 'gf_audit' }

-- Redzone en cours, joueurs vivants au centre de la zone, apparus depuis 20 s.
local function redzone(nombre, options)
    local monde = M.nouveau(TOUT, options)
    for src = 1, nombre do
        local j = monde:joueur(src)
        monde:client(src, 'gf_core:ready')
        monde:mode(src, 'redzone')
        j.pos = monde.configs.gf_redzone.Zones[1].center
    end
    monde:avancer(20000)
    monde:vider()
    return monde
end

local function morts(monde) return monde:emis('gf:playerKilled') end
local function mort(monde, rang) return morts(monde)[rang or 1] or {} end
local function reapparitions(monde, src) return #monde:recus('gf_core:spawn', src) end

local function lignesJournal(monde, texte)
    local n = 0
    for _, l in ipairs(monde.journal) do
        if l:find(texte, 1, true) then n = n + 1 end
    end
    return n
end

local function scenario(nom, fn)
    local ok, erreur = xpcall(fn, debug.traceback)
    if not ok then T.check(false, nom .. ' : ' .. tostring(erreur)) end
end

local function sansErreur(monde, nom)
    T.equal(table.concat(monde.erreurs, '\n'), '', nom .. ' : aucune erreur de script')
end

-- ----------------------------------------------------- mort jamais annoncée
scenario('mort non annoncée', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde.joueurs[2].sante = 0
    monde:avancer(2000)
    T.equal(#morts(monde), 1, 'mort non annoncée : constatée une seule fois')
    local m = mort(monde)
    T.equal(m[1], 2, 'mort non annoncée : victime')
    T.equal(m[2], 1, 'mort non annoncée : tueur vu par le serveur')
    T.equal(m[3], CARABINE, 'mort non annoncée : arme vue par le serveur')
    T.equal(m[4], 'redzone', 'mort non annoncée : mode')
    T.equal(#monde:recus('gf_ui:kill', 1), 1, 'mort non annoncée : le tireur voit son kill')
    T.equal(#monde:recus('gf_ui:killfeed', 1), 1, 'mort non annoncée : kill feed')
    sansErreur(monde, 'mort non annoncée')
end)

scenario('mort non annoncée sans tireur', function()
    local monde = redzone(2)
    monde.joueurs[2].sante = 0
    monde:avancer(2000)
    T.equal(#morts(monde), 1, 'mort sans tireur : constatée')
    T.equal(mort(monde)[2], nil, 'mort sans tireur : personne ne reçoit le kill')
end)

scenario('délai de constat', function()
    local monde = redzone(1)
    local reglage = monde.configs.gf_core.DeathWatch or {}
    local intervalle, lectures = reglage.intervalMs or 0, reglage.reads or 0
    T.check(intervalle > 0 and intervalle <= 1000, 'délai : la boucle passe au moins une fois par seconde')
    T.check(lectures >= 2, 'délai : au moins deux lectures pour conclure')
    monde.joueurs[1].sante = 0
    monde:avancer(intervalle * (lectures - 1))
    T.equal(#morts(monde), 0, 'délai : les premières lectures ne suffisent pas')
    monde:avancer(intervalle)
    T.equal(#morts(monde), 1, 'délai : la dernière lecture conclut')
end)

-- ------------------------------------------------------------- jamais à tort
scenario('lecture passagère à 0', function()
    local monde = redzone(1)
    local intervalle = (monde.configs.gf_core.DeathWatch or {}).intervalMs or 500
    for _ = 1, 10 do
        monde.joueurs[1].sante = 0
        monde:avancer(intervalle)
        monde.joueurs[1].sante = 200
        monde:avancer(intervalle)
    end
    T.equal(#morts(monde), 0, 'lecture passagère à 0 : aucune mort')
end)

scenario('lectures à 0 séparées par un personnage absent', function()
    local monde = redzone(1)
    local intervalle = (monde.configs.gf_core.DeathWatch or {}).intervalMs or 500
    local ped = monde.joueurs[1].ped
    for _ = 1, 4 do
        monde.joueurs[1].ped, monde.joueurs[1].sante = ped, 0
        monde:avancer(intervalle)
        monde.joueurs[1].ped = 0
        monde:avancer(intervalle)
    end
    T.equal(#morts(monde), 0, 'lectures à 0 non consécutives : aucune mort')
end)

scenario('jamais vu vivant', function()
    local monde = redzone(1)
    monde:mode(1, 'lobby')
    monde.joueurs[1].sante = 0
    monde:mode(1, 'redzone')
    monde:vider()
    monde:avancer(60000)
    T.equal(#morts(monde), 0, 'jamais vu vivant depuis son apparition : aucune mort')
end)

scenario('personnage remplacé', function()
    local monde = redzone(1)
    monde.joueurs[1].ped, monde.joueurs[1].sante = 5555, 0
    monde:avancer(10000)
    T.equal(#morts(monde), 0, 'nouveau personnage pas encore synchronisé : aucune mort')
    monde.joueurs[1].sante = 200
    monde:avancer(1000)
    monde.joueurs[1].sante = 0
    monde:avancer(2000)
    T.equal(#morts(monde), 1, 'nouveau personnage vu vivant puis mort : constaté')
end)

scenario('personnage absent', function()
    local monde = redzone(1)
    monde.joueurs[1].ped = 0
    monde:avancer(10000)
    T.equal(#morts(monde), 0, 'sans personnage : aucune mort')
    sansErreur(monde, 'sans personnage')
end)

scenario('lobby', function()
    local monde = redzone(1)
    monde:mode(1, 'lobby')
    monde:avancer(20000)
    monde:vider()
    local avant = monde.natifs
    monde.joueurs[1].sante = 0
    monde:avancer(10000)
    T.equal(#morts(monde), 0, 'lobby : aucune mort')
    T.equal(monde.natifs, avant, 'lobby : la vie n\'est même pas lue')
end)

scenario('vie à 0 reçue en retard, sans dégât', function()
    -- Mort annoncée sans dégât : le serveur voit la vie à 200, puis à 0 plus tard.
    local monde = redzone(1)
    monde:client(1, 'baseevents:onPlayerDied')
    monde:avancer(2500)
    T.equal(#morts(monde), 0, 'vie en retard : rien tant que la vie est à 200')
    monde.joueurs[1].sante = 0
    monde:avancer(2000)
    T.equal(#morts(monde), 1, 'vie en retard : constatée par la surveillance')
    monde:avancer(4000)
    T.equal(reapparitions(monde, 1), 1, 'vie en retard : le joueur réapparaît')
    monde.joueurs[1].sante = 200
    monde:avancer(20000)
    T.equal(#morts(monde), 1, 'vie en retard : pas de seconde mort')
end)

scenario('mort pendant la grâce', function()
    local monde = redzone(2)
    monde.joueurs[2].sante = 0
    monde:avancer(5500)
    T.equal(reapparitions(monde, 2), 1, 'grâce : la victime est réapparue')
    monde.joueurs[2].sante = 200
    monde:avancer(1000)
    monde:vider()
    monde:toucher(1, 2, CARABINE)
    monde.joueurs[2].sante = 0
    monde:avancer(15000)
    T.equal(#morts(monde), 1, 'grâce : mort cachée juste après l\'apparition constatée à la fin')
    T.equal(mort(monde)[2], 1, 'grâce : kill gardé')
end)

scenario('une lecture en erreur', function()
    local monde = redzone(3)
    monde.joueurs[1].vieEnErreur = true
    monde.joueurs[2].sante, monde.joueurs[3].sante = 0, 0
    monde:avancer(2000)
    T.equal(#morts(monde), 2, 'une lecture en erreur ne cache pas les autres morts')
    monde.joueurs[1].vieEnErreur, monde.joueurs[1].sante = false, 0
    monde:avancer(2000)
    T.equal(#morts(monde), 3, 'la boucle continue après une lecture en erreur')
end)

scenario('une suite en erreur', function()
    local monde = redzone(3)
    monde:toucher(1, 2, CARABINE)
    monde:toucher(1, 3, CARABINE)
    monde.joueurs[2].positionEnErreur = true -- la distance du tueur ne peut pas se calculer
    monde.joueurs[2].sante, monde.joueurs[3].sante = 0, 0
    monde:avancer(2000)
    T.equal(mort(monde)[1], 3, 'une erreur pendant une mort n\'empêche pas la suivante')
    monde.joueurs[2].positionEnErreur = false
    monde.joueurs[1].sante = 0
    monde:avancer(2000)
    T.equal(mort(monde, 2)[1], 1, 'la boucle survit à une erreur pendant une mort')
    T.equal(lignesJournal(monde, 'mort constatée : UID 88002'), 1, 'l\'erreur est écrite dans la console')
end)

scenario('réglage coupé', function()
    local monde = redzone(1, { config = { gf_core = function(c)
        if c.DeathWatch then c.DeathWatch.enabled = false end
    end } })
    monde.joueurs[1].sante = 0
    monde:avancer(10000)
    T.equal(#morts(monde), 0, 'Config.DeathWatch.enabled = false : aucun constat')
end)

-- --------------------------------------------------------- pas de double mort
scenario('constat puis annonce', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde.joueurs[2].sante = 0
    monde:avancer(1500)
    monde:annoncer(2, CARABINE)
    monde:avancer(1800) -- plus que l'anti-doublon de 1,5 s
    monde:annoncer(2, CARABINE)
    monde:avancer(200)
    T.equal(#morts(monde), 1, 'constat puis annonces : une seule mort')
end)

scenario('annonce puis constat', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde.joueurs[2].sante = 0
    monde:annoncer(2, CARABINE)
    T.equal(#morts(monde), 1, 'annonce confirmée : traitée tout de suite')
    T.equal(lignesJournal(monde, 'annonce de mort refusé'), 0, 'annonce confirmée : rien dans la console')
    monde:avancer(2900)
    T.equal(#morts(monde), 1, 'annonce puis constat : une seule mort avant la réapparition')
    monde:avancer(20000) -- réapparition envoyée, client lent : la vie reste à 0
    T.equal(#morts(monde), 1, 'annonce puis constat : une seule mort après la réapparition')
end)

scenario('annonce reçue après la réapparition', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde.joueurs[2].sante = 0
    monde:avancer(1500)
    T.equal(#morts(monde), 1, 'annonce tardive : mort constatée')
    monde:avancer(3500)
    T.equal(reapparitions(monde, 2), 1, 'annonce tardive : réapparition envoyée')
    monde.joueurs[2].sante = 200
    monde:annoncer(2, CARABINE)
    monde:avancer(6000)
    T.equal(#morts(monde), 1, 'annonce tardive : ne compte pas une seconde mort')
    monde:vider()
    -- La mort suivante, annoncée et réelle, compte normalement.
    monde.joueurs[2].sante = 0
    monde:annoncer(2, CARABINE)
    T.equal(#morts(monde), 1, 'annonce tardive : la mort suivante compte')
end)

scenario('annonce tardive : durée limitée', function()
    local monde = redzone(2)
    monde.joueurs[2].sante = 0
    monde:avancer(5500)
    monde.joueurs[2].sante = 200
    monde:avancer(20000)
    monde:vider()
    monde.joueurs[2].sante = 0
    monde:annoncer(2, nil)
    T.equal(#morts(monde), 1, 'longtemps après, une annonce est une nouvelle mort')
end)

scenario('annonce déjà reçue avant la réapparition', function()
    local monde = redzone(2)
    monde.joueurs[2].sante = 0
    monde:avancer(1500)
    monde:annoncer(2, nil)       -- annonce de la mort déjà constatée
    monde:avancer(3500)
    monde.joueurs[2].sante = 200
    monde:avancer(1000)
    monde:vider()
    monde.joueurs[2].sante = 0   -- nouvelle mort, annoncée aussitôt
    monde:annoncer(2, nil)
    T.equal(#morts(monde), 1, 'la mort suivante n\'est pas avalée')
end)

scenario('mort annoncée, puis mort suivante annoncée', function()
    -- Une mort annoncée ne doit avaler aucune annonce suivante.
    local monde = redzone(2)
    monde.joueurs[2].sante = 0
    monde:annoncer(2, nil)
    monde:avancer(3500)
    monde.joueurs[2].sante = 200
    monde:avancer(1000)
    monde:vider()
    monde.joueurs[2].sante = 0
    monde:annoncer(2, nil)
    T.equal(#morts(monde), 1, 'deux morts annoncées : la seconde compte')
end)

scenario('annonce en attente et nouvelle annonce', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, CARABINE)
    monde:avancer(300)
    monde:annoncer(2, CARABINE)
    monde.joueurs[2].sante = 0
    monde:avancer(2500)
    T.equal(#morts(monde), 1, 'deux annonces et un constat : une seule mort')
end)

-- ------------------------------------------------------------- fausse annonce
scenario('fausse annonce avec un dégât récent', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:avancer(1000)
    monde:annoncer(2, PISTOLET)
    monde:avancer(6000)
    T.equal(#morts(monde), 0, 'fausse annonce : aucune mort')
    T.equal(reapparitions(monde, 2), 0, 'fausse annonce : ni soin ni téléportation')
    T.equal(#monde:recus('gf_redzone:heal', 2), 0, 'fausse annonce : pas de soin')
    monde.joueurs[2].sante = 0
    monde:avancer(2000)
    T.equal(#morts(monde), 1, 'fausse annonce puis vraie mort : comptée une fois')
    T.equal(mort(monde)[2], 1, 'fausse annonce puis vraie mort : le tireur garde son kill')
    T.equal(mort(monde)[3], CARABINE, 'fausse annonce puis vraie mort : arme du serveur')
end)

scenario('fausse annonce, longtemps après', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, PISTOLET)
    monde:avancer(60000)
    T.equal(#morts(monde), 0, 'fausse annonce : aucune mort en une minute')
    T.equal(reapparitions(monde, 2), 0, 'fausse annonce : aucune réapparition en une minute')
end)

scenario('fausse annonce juste avant le tir', function()
    local monde = redzone(2)
    monde:annoncer(2, nil)
    monde:avancer(600)
    monde:toucher(1, 2, CARABINE)
    monde:avancer(6000)
    T.equal(#morts(monde), 0, 'annonce avant le tir : aucune mort')
    T.equal(reapparitions(monde, 2), 0, 'annonce avant le tir : pas de réapparition')
    monde.joueurs[2].sante = 0
    monde:avancer(2000)
    T.equal(mort(monde)[2], 1, 'annonce avant le tir : le tireur a son kill')
end)

scenario('fausses annonces répétées', function()
    local monde = redzone(2)
    for _ = 1, 6 do
        monde:toucher(1, 2, CARABINE)
        monde:annoncer(2, nil)
        monde:avancer(1000)
    end
    T.equal(#morts(monde), 0, 'annonces répétées : aucune mort')
    monde.joueurs[2].sante = 0
    monde:avancer(2000)
    T.equal(#morts(monde), 1, 'annonces répétées : une seule mort')
    T.equal(mort(monde)[2], 1, 'annonces répétées : kill gardé')
end)

scenario('annonces répétées : l\'attente ne se prolonge pas', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    for _ = 1, 10 do -- dans la fenêtre de crédit : une attente relancée garderait le tireur
        monde:annoncer(2, nil)
        monde:avancer(1000)
    end
    T.equal(#morts(monde), 0, 'insister ne traite rien : la vie reste à 200')
    monde:avancer(6000) -- fin de l'attente de 15 s : l'annonce est refusée
    monde.joueurs[2].sante = 0
    monde:avancer(3000)
    T.equal(#morts(monde), 1, 'la mort est constatée quand la vie passe à 0')
    T.equal(mort(monde)[2], nil, 'l\'attente n\'a pas été prolongée : aucun kill')
end)

scenario('personnage absent pendant l\'attente', function()
    local monde = redzone(2)
    local ped = monde.joueurs[2].ped
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, nil)
    monde.joueurs[2].ped = 0
    monde:avancer(600)
    T.equal(#morts(monde), 0, 'personnage perdu pendant l\'attente : rien n\'est traité')
    monde.joueurs[2].ped, monde.joueurs[2].sante = ped, 0
    monde:avancer(2000)
    T.equal(#morts(monde), 1, 'personnage revenu mort : la surveillance a repris')
    T.equal(mort(monde)[2], 1, 'personnage revenu mort : kill gardé')
end)

scenario('personnage absent au moment de l\'annonce', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    local ped = monde.joueurs[2].ped
    monde.joueurs[2].ped = 0
    monde:annoncer(2, nil)
    T.equal(#morts(monde), 0, 'personnage absent : annonce refusée')
    T.equal(lignesJournal(monde, 'annonce de mort refusé'), 1, 'personnage absent : refus écrit dans la console')
    monde.joueurs[2].ped = ped
    monde:avancer(600)
    monde.joueurs[2].sante = 0
    monde:avancer(2000)
    T.equal(mort(monde)[2], 1, 'personnage absent : la preuve n\'est pas perdue')
end)

-- -------------------------------------------- vrai joueur, vie en retard
scenario('vraie mort, vie en retard, dégât récent', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, CARABINE)
    monde:avancer(5000)
    monde.joueurs[2].sante = 0
    monde:avancer(1000)
    T.equal(#morts(monde), 1, 'vie en retard : mort traitée')
    T.equal(mort(monde)[2], 1, 'vie en retard : kill crédité')
    monde:avancer(4000)
    T.equal(reapparitions(monde, 2), 1, 'vie en retard : réapparition')
end)

scenario('vraie mort, vie très en retard : preuve gardée', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:avancer(5000)
    monde:annoncer(2, CARABINE)
    monde:avancer(7000) -- le dégât a plus de 10 s, mais pas au moment de l'annonce
    monde.joueurs[2].sante = 0
    monde:avancer(1000)
    T.equal(mort(monde)[2], 1, 'vie très en retard : kill crédité')
end)

scenario('vraie mort, vie en retard de 12 s : kill gardé', function()
    -- Le dégât a plus de KillCreditWindow (10 s) quand la vie arrive à 0 :
    -- l'attente gardée pour un tireur rattrape ce retard.
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, CARABINE)
    monde:avancer(12000)
    monde.joueurs[2].sante = 0
    monde:avancer(1000)
    T.equal(#morts(monde), 1, 'vie très en retard : mort traitée')
    T.equal(mort(monde)[2], 1, 'vie très en retard : kill crédité')
end)

scenario('le premier tireur reste le tueur', function()
    local monde = redzone(3)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, CARABINE)
    monde:avancer(1000)
    monde:toucher(3, 2, PISTOLET) -- tire sur le corps
    monde.joueurs[2].sante = 0
    monde:avancer(1000)
    T.equal(mort(monde)[2], 1, 'tirer sur le corps ne vole pas le kill')
    T.equal(mort(monde)[3], CARABINE, 'tirer sur le corps ne change pas l\'arme')
end)

scenario('vie jamais à 0 après une annonce, dégât récent', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, CARABINE)
    local attente = (monde.configs.gf_core.DeathConfirm or {}).damagedWaitMs or 0
    T.check(attente >= 10000, 'attente : au moins la fenêtre de crédit')
    monde:avancer(attente + 1000)
    T.equal(#morts(monde), 0, 'vie à 200 : aucune mort traitée')
    T.equal(reapparitions(monde, 2), 0, 'vie à 200 : ni soin ni réapparition')
    T.equal(#monde:recus('gf_redzone:heal', 2), 0, 'vie à 200 : pas de soin')
    sansErreur(monde, 'vie jamais à 0')
end)

scenario('vie jamais à 0 après une annonce, sans dégât', function()
    local monde = redzone(2)
    monde:annoncer(2, nil)
    monde:avancer(10000)
    T.equal(#morts(monde), 0, 'sans dégât, vie à 200 : aucune mort traitée')
    T.equal(reapparitions(monde, 2), 0, 'sans dégât, vie à 200 : aucune réapparition')
end)

scenario('vie jamais à 0 après une annonce, dégât ancien', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:avancer(11000)
    monde:annoncer(2, nil)
    monde:avancer(5000)
    T.equal(#morts(monde), 0, 'dégât ancien, vie à 200 : aucune mort traitée')
    T.equal(reapparitions(monde, 2), 0, 'dégât ancien, vie à 200 : aucune réapparition')
end)

scenario('vérification de la vie désactivée', function()
    local monde = redzone(2, { config = { gf_core = function(c) c.ValidateDeathHealth = false end } })
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, nil)
    T.equal(#morts(monde), 1, 'ValidateDeathHealth = false : annonce crue sur parole')
    T.equal(mort(monde)[2], 1, 'ValidateDeathHealth = false : kill crédité')
end)

-- ------------------------------------- annonce en attente et nouvelle vie
scenario('annonce en attente, nouvelle apparition : le tireur de l\'ancienne vie ne compte pas', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, nil)                 -- attente, avec le tireur, jusqu'à 15 s
    monde:avancer(1000)
    monde:exporte('gf_core', 'Spawn', 2, { x = 0.0, y = 0.0, z = 0.0, heading = 0.0 })
    monde:avancer(10000)                   -- nouvelle vie, à 200 : rien
    T.equal(#morts(monde), 0, 'nouvelle vie : rien tant que la vie est à 200')
    monde.joueurs[2].sante = 0
    monde:avancer(3000)
    T.equal(#morts(monde), 1, 'nouvelle vie : une mort, constatée par la surveillance')
    T.equal(mort(monde)[2], nil, 'nouvelle vie : le tireur de l\'ancienne vie ne crédite pas cette mort')
end)

scenario('annonce en attente puis nouvelle apparition', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, nil)
    monde:avancer(1000)
    monde:exporte('gf_core', 'Spawn', 2, { x = 0.0, y = 0.0, z = 0.0, heading = 0.0 })
    monde:avancer(20000)
    T.equal(#morts(monde), 0, 'nouvelle apparition : l\'ancienne annonce ne tue pas')
end)

scenario('annonce en attente puis changement de mode', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, nil)
    monde:avancer(1000)
    monde:mode(2, 'lobby')
    monde:avancer(20000)
    T.equal(#morts(monde), 0, 'changement de mode : l\'annonce ne suit pas')
    T.equal(reapparitions(monde, 2), 1, 'changement de mode : une seule apparition au lobby')
end)

-- Mode enregistré par une autre ressource, qui ne fait apparaître personne.
local function modeSansApparition(monde)
    monde.appelant = 'gf_audit'
    monde:exporte('gf_core', 'RegisterMode', 'essai', { label = 'Essai', bucket = 9 })
    monde.appelant = nil
end

scenario('annonce en attente puis mode sans apparition', function()
    local monde = redzone(2)
    modeSansApparition(monde)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, nil)
    monde:mode(2, 'essai')
    monde.joueurs[2].sante = 0
    monde:avancer(300)
    T.equal(reapparitions(monde, 2), 0, 'mode sans apparition : aucune apparition')
    T.equal(#morts(monde), 0, 'mode sans apparition : l\'annonce de Redzone ne compte plus')
end)

scenario('annonce répétée juste après un changement de mode', function()
    local monde = redzone(2)
    monde.joueurs[2].sante = 0
    monde:annoncer(2, nil)
    monde:avancer(200)
    monde:mode(2, 'lobby')
    monde:annoncer(2, nil)
    monde:avancer(5000)
    T.equal(reapparitions(monde, 2), 1, 'annonce répétée : pas de seconde apparition au lobby')
end)

scenario('annonce avant tout mode', function()
    local monde = redzone(1)
    monde:joueur(2).sante = 0
    monde:annoncer(2, nil)
    monde:avancer(20000)
    T.equal(#morts(monde), 0, 'joueur sans mode : annonce ignorée')
    sansErreur(monde, 'joueur sans mode')
end)

scenario('mode sans apparition connue', function()
    local monde = redzone(1)
    modeSansApparition(monde)
    monde:joueur(2).sante = 0
    monde:mode(2, 'essai') -- aucune apparition reçue : le serveur ne suit pas de vie
    monde:annoncer(2, nil)
    monde:avancer(2000)
    monde:annoncer(2, nil)
    T.equal(#morts(monde), 1, 'sans vie connue : annonce traitée une seule fois')
    T.equal(mort(monde)[4], 'essai', 'sans vie connue : mode')
    sansErreur(monde, 'sans vie connue')
end)

scenario('annonce refaite après une nouvelle apparition', function()
    -- L'ancienne attente ne doit pas repartir à côté de la nouvelle.
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, nil)
    monde:avancer(100)
    monde:exporte('gf_core', 'Spawn', 2, { x = 0.0, y = 0.0, z = 0.0, heading = 0.0 })
    monde:avancer(100)
    monde:annoncer(2, nil)
    monde.joueurs[2].sante = 0
    monde:avancer(100)
    T.equal(#morts(monde), 0, 'l\'ancienne attente ne répond plus')
    monde:avancer(200)
    T.equal(#morts(monde), 1, 'la nouvelle attente répond, une seule fois')
end)

scenario('mort juste après une arrivée au lobby', function()
    local monde = redzone(1)
    monde:mode(1, 'lobby')
    monde:vider()
    monde.joueurs[1].sante = 0
    monde:client(1, 'baseevents:onPlayerDied')
    monde:avancer(3500)
    T.equal(reapparitions(monde, 1), 1, 'mort pendant le chargement, retour sur la même visite')
end)

scenario('mort annoncée au lobby', function()
    local monde = redzone(1)
    monde:mode(1, 'lobby')
    monde:avancer(5000)
    monde:vider()
    monde.joueurs[1].sante = 0
    monde:client(1, 'baseevents:onPlayerDied')
    monde:avancer(2500)
    T.equal(#morts(monde), 0, 'lobby : une mort n\'est pas un événement de jeu')
    T.equal(reapparitions(monde, 1), 1, 'lobby : le joueur réapparaît')
end)

scenario('déconnexion', function()
    local monde = redzone(3)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, nil)
    monde:quitter(2)
    monde.joueurs[3].sante = 0
    monde:avancer(600)
    monde:quitter(3)
    monde:avancer(30000)
    T.equal(#morts(monde), 0, 'déconnexion : aucune mort')
    T.equal(#monde:emis('gf:modeLeft'), 2, 'déconnexion : les modes sont prévenus')
    sansErreur(monde, 'déconnexion')
end)

scenario('même numéro après une déconnexion', function()
    local monde = redzone(2)
    monde.joueurs[2].sante = 0
    monde:avancer(1500)
    monde:quitter(2)
    monde:joueur(2)
    monde:client(2, 'gf_core:ready')
    monde:mode(2, 'redzone')
    monde:avancer(1000)
    monde:vider()
    monde.joueurs[2].sante = 0
    monde:annoncer(2, nil)
    T.equal(#morts(monde), 1, 'le suivant n\'hérite pas de l\'annonce due par l\'ancien')
end)

scenario('tireur parti', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, nil)
    monde:quitter(1)
    monde.joueurs[2].sante = 0
    monde:avancer(1000)
    T.equal(#morts(monde), 1, 'tireur parti : mort traitée')
    T.equal(mort(monde)[2], nil, 'tireur parti : aucun kill')
end)

scenario('tireur remplacé pendant la confirmation', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, nil)
    monde:quitter(1)
    monde:joueur(1).pos = monde.joueurs[2].pos
    monde:mode(1, 'redzone')
    monde.joueurs[2].sante = 0
    monde:avancer(1000)
    T.equal(#morts(monde), 1, 'tireur remplacé, la mort reste comptée')
    T.equal(mort(monde)[2], nil, 'aucune élimination pour la nouvelle visite')
    T.equal(#monde:recus('gf_ui:kill', 1), 0, 'aucun message pour le remplaçant')
end)

scenario('retour au lobby avant un ancien rappel', function()
    local monde = redzone(1)
    monde:mode(1, 'lobby')
    monde:avancer(5000)
    monde.joueurs[1].sante = 0
    monde:client(1, 'baseevents:onPlayerDied')
    monde:mode(1, 'redzone')
    monde:mode(1, 'lobby')
    monde.joueurs[1].sante = 200
    monde:vider()
    monde:avancer(2500)
    T.equal(reapparitions(monde, 1), 0, 'le décès de la vie précédente ne déplace personne')
end)

scenario('tireur passé dans un autre mode', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:mode(1, 'lobby')
    monde.joueurs[2].sante = 0
    monde:avancer(2000)
    T.equal(#morts(monde), 1, 'tireur sorti du mode : mort constatée')
    T.equal(mort(monde)[2], nil, 'tireur sorti du mode : aucun kill')
    T.equal(mort(monde)[3], nil, 'tireur sorti du mode : son arme n\'est pas retenue')
end)

scenario('preuve consommée', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde.joueurs[2].sante = 0
    monde:annoncer(2, nil)
    monde:avancer(3500)
    monde.joueurs[2].sante = 200
    monde:avancer(1000)
    monde:vider()
    monde.joueurs[2].sante = 0
    monde:client(2, 'baseevents:onPlayerDied')
    T.equal(#morts(monde), 1, 'seconde mort sans tir : traitée')
    T.equal(mort(monde)[2], nil, 'une preuve ne sert qu\'une fois')
end)

scenario('tueur trop loin', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde.joueurs[1].pos = monde.configs.gf_redzone.Zones[2].center
    monde.joueurs[2].sante = 0
    monde:avancer(2000)
    T.equal(#morts(monde), 1, 'tueur trop loin : mort constatée')
    T.equal(mort(monde)[2], nil, 'tueur trop loin : aucun kill')
end)

-- -------------------------------------------------------------- morts ordinaires
scenario('chute, noyade, suicide', function()
    local monde = redzone(2)
    monde.joueurs[2].sante = 0
    monde:client(2, 'baseevents:onPlayerDied')
    T.equal(#morts(monde), 1, 'suicide : traité tout de suite')
    T.equal(mort(monde)[2], nil, 'suicide : aucun tueur')
    T.equal(mort(monde)[3], nil, 'suicide : aucune arme')
end)

scenario('écrasement', function()
    local monde = redzone(2)
    local ecrase = joaat('WEAPON_RUN_OVER_BY_CAR')
    monde:toucher(1, 2, ecrase) -- refusé : jamais de dégât de véhicule entre joueurs
    monde.joueurs[2].sante = 0  -- écrasé : la vie tombe à 0 sur le serveur
    monde:annoncer(2, ecrase)
    monde:avancer(2500)
    T.equal(#morts(monde), 1, 'écrasement : traité')
    T.equal(mort(monde)[2], nil, 'écrasement : aucun kill')
    T.equal(mort(monde)[3], ecrase, 'écrasement : arme connue gardée')
end)

scenario('écrasement, vie en retard', function()
    local monde = redzone(2)
    local ecrase = joaat('WEAPON_RUN_OVER_BY_CAR')
    monde:annoncer(2, ecrase) -- l'annonce arrive avant que la vie soit à 0
    monde:avancer(800)
    monde.joueurs[2].sante = 0
    monde:avancer(1500)
    T.equal(#morts(monde), 1, 'écrasement en retard : traité pendant l\'attente')
    T.equal(mort(monde)[3], ecrase, 'écrasement en retard : arme connue gardée')
end)

-- -------------------------------------------------------------------- arme du kill
local function armeDuKill(valeurClient, armeServeur)
    local monde = redzone(2)
    if armeServeur then monde:toucher(1, 2, armeServeur) end
    monde.joueurs[2].sante = 0
    monde:annoncer(2, valeurClient)
    T.equal(#morts(monde), 1, 'arme : la mort est traitée quelle que soit la valeur du client')
    local feed = (monde:recus('gf_ui:killfeed', 1)[1] or {})[1] or {}
    T.equal(feed.weapon, mort(monde)[3], 'arme : le kill feed et l\'événement disent la même chose')
    return mort(monde)[3]
end

scenario('arme du kill', function()
    T.equal(armeDuKill(PISTOLET, CARABINE), CARABINE, 'arme : celle du serveur gagne')
    T.equal(armeDuKill(PISTOLET, nil), PISTOLET, 'arme : sans dégât, arme connue du client')
    T.equal(armeDuKill(PISTOLET - 0x100000000, nil), PISTOLET, 'arme : hash signé reconnu')
    T.equal(armeDuKill(joaat('WEAPON_UNARMED'), nil), joaat('WEAPON_UNARMED'), 'arme : poings connus')
    T.equal(armeDuKill(joaat('WEAPON_RPG'), nil), nil, 'arme : inconnue refusée')
    T.equal(armeDuKill('WEAPON_APPISTOL', nil), nil, 'arme : texte refusé')
    T.equal(armeDuKill({ 1, 2 }, nil), nil, 'arme : table refusée')
    T.equal(armeDuKill(0 / 0, nil), nil, 'arme : NaN refusé')
    T.equal(armeDuKill(PISTOLET + 0.5, nil), nil, 'arme : décimal refusé')
    T.equal(armeDuKill(true, nil), nil, 'arme : booléen refusé')
end)

-- ------------------------------------------------------------------------ audit
scenario('audit', function()
    local monde = redzone(2)
    monde:natif('gf:hit', { victim = 2, willKill = true, accepted = true })
    monde:toucher(1, 2, CARABINE)
    monde.joueurs[2].sante = 0
    monde:avancer(2000)
    monde.joueurs[2].sante = 200
    monde:avancer(10000)
    T.equal(#monde:emis('gf:anomalie'), 0, 'audit : une mort constatée ne laisse aucune anomalie')
end)

-- ================================================================== REDZONE
local function classement(monde)
    local recus = monde:recus('gf_ui:scoreboard', 1)
    local dernier = recus[#recus] or {}
    local lignes = {}
    for _, ligne in ipairs(dernier[1] and dernier[1].rows or {}) do
        lignes[ligne.cells[2]] = { kills = ligne.cells[3], morts = ligne.cells[4], serie = ligne.cells[6] }
    end
    return lignes
end

local function ligne(monde, src) return classement(monde)['Joueur' .. src] or {} end
local function statistique(monde) return (monde:emis('gf:modeKill')[1] or {})[1] or {} end

scenario('Redzone : suites complètes d\'une mort cachée', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde.joueurs[2].sante = 0
    monde:avancer(2000)
    T.equal(ligne(monde, 1).kills, 1, 'Redzone : kill du tireur')
    T.equal(ligne(monde, 1).serie, 1, 'Redzone : série du tireur')
    T.equal(ligne(monde, 2).morts, 1, 'Redzone : mort de la victime')
    T.equal(#monde:recus('gf_redzone:heal', 1), 1, 'Redzone : le tueur est soigné')
    T.equal((monde:emis('gf:healGranted')[1] or {})[1], 1, 'Redzone : soin déclaré à l\'audit')
    T.equal(statistique(monde).killer.compte, 'fivem:' .. (188000 + 1), 'Redzone : kill compté pour les statistiques')
    T.equal(statistique(monde).victim.compte, 'fivem:' .. (188000 + 2), 'Redzone : victime des statistiques')
    monde:avancer(5000)
    T.equal(reapparitions(monde, 2), 1, 'Redzone : réapparition une seule fois')
    local spawn = (monde:recus('gf_core:spawn', 2)[1] or {})[1] or {}
    T.equal(spawn.protected, false, 'Redzone : réapparition sans protection en partie')
    sansErreur(monde, 'Redzone')
end)

scenario('Redzone : constat et annonce ne comptent qu\'une fois', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde.joueurs[2].sante = 0
    monde:avancer(1200)
    monde:annoncer(2, CARABINE)
    monde:avancer(6000)
    T.equal(ligne(monde, 1).kills, 1, 'Redzone : un seul kill')
    T.equal(ligne(monde, 2).morts, 1, 'Redzone : une seule mort')
    T.equal(reapparitions(monde, 2), 1, 'Redzone : une seule réapparition')
end)

scenario('Redzone : tueur hors de la zone', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    local centre = monde.configs.gf_redzone.Zones[1].center
    monde.joueurs[1].pos = setmetatable(
        { x = centre.x + 200.0, y = centre.y, z = centre.z }, getmetatable(centre))
    monde.joueurs[2].sante = 0
    monde:avancer(2000)
    T.equal(ligne(monde, 1).kills, 0, 'Redzone hors zone : pas de kill')
    T.equal(ligne(monde, 2).morts, 1, 'Redzone hors zone : mort comptée')
    T.equal(statistique(monde).killer, false, 'Redzone hors zone : pas de tueur')
    T.equal(#monde:recus('gf_redzone:heal', 1), 0, 'Redzone hors zone : pas de soin')
end)

scenario('Redzone : fausse annonce', function()
    local monde = redzone(2)
    monde:toucher(1, 2, CARABINE)
    monde:annoncer(2, nil)
    monde:avancer(8000)
    T.equal(#monde:emis('gf:modeKill'), 0, 'Redzone fausse annonce : aucune mort')
    T.equal(reapparitions(monde, 2), 0, 'Redzone fausse annonce : aucune réapparition')
end)

scenario('Redzone : annonce de série', function()
    local monde = redzone(2)
    for _ = 1, 5 do
        monde:toucher(1, 2, CARABINE)
        monde.joueurs[2].sante = 0
        monde:avancer(6000)
        monde.joueurs[2].sante = 200
        monde:avancer(12000)
    end
    local serie = false
    for _, e in ipairs(monde:recus('gf_ui:announce', 2)) do
        serie = serie or (e[1].title or ''):find('5 kills', 1, true) ~= nil
    end
    T.check(serie, 'Redzone : série de 5 annoncée avec des morts constatées par le serveur')
end)

scenario('Redzone : départ avant la réapparition', function()
    local monde = redzone(2)
    monde.joueurs[2].sante = 0
    monde:avancer(1500)
    T.equal(#morts(monde), 1, 'Redzone départ : mort constatée')
    monde:mode(2, 'lobby')
    monde.joueurs[2].sante = 200
    monde:vider()
    monde:avancer(10000)
    T.equal(reapparitions(monde, 2), 0, 'Redzone : pas de réapparition après un départ')
end)

scenario('Redzone : killcam', function()
    local reste = 2000
    local monde = redzone(2, { exports = { gf_killcam = {
        RemainingMs = function() return reste end,
    } } })
    monde.joueurs[2].sante = 0
    monde:avancer(6000)
    T.equal(#morts(monde), 1, 'Redzone killcam : mort constatée')
    T.equal(reapparitions(monde, 2), 0, 'Redzone : la killcam retarde la réapparition')
    reste = 0
    monde:avancer(500)
    T.equal(reapparitions(monde, 2), 1, 'Redzone : réapparition à la fin de la killcam')
end)

-- ================================================================== ATTAQUE
-- Match d'Attaque à `nombre` joueurs, amené jusqu'à la phase demandée.
local function attaque(nombre, phase)
    local monde = M.nouveau(TOUT, { config = {
        gf_attack = function(c) c.PlayersToStart = nombre end,
    } })
    for src = 1, nombre do
        monde:joueur(src)
        monde:client(src, 'gf_core:ready')
        monde:mode(src, 'attack')
    end
    monde:avancer(1000) -- début de la sélection
    monde:avancer(phase == 'live' and 40000 or 13000)
    local camps = { A = {}, B = {} }
    for src = 1, nombre do
        table.insert(camps[monde:exporte('gf_core', 'GetTeam', src)], src)
    end
    monde:vider()
    return monde, camps
end

local function annonces(monde, cible, titre)
    local n = 0
    for _, e in ipairs(monde:recus('gf_ui:announce', cible)) do
        if e[1].title == titre then n = n + 1 end
    end
    return n
end

local function finDeManche(monde) return (monde:emis('gf:roundEnded')[1] or {})[1] or {} end

scenario('Attaque : la dernière mort cachée termine la manche', function()
    local monde, camps = attaque(2, 'live')
    local tireur, victime = camps.A[1], camps.B[1]
    monde:toucher(tireur, victime, PISTOLET)
    monde.joueurs[victime].sante = 0
    monde:avancer(2000)
    T.equal(statistique(monde).killer.compte, 'fivem:' .. (188000 + tireur), 'Attaque : kill compté pour les statistiques')
    T.equal(statistique(monde).victim.compte, 'fivem:' .. (188000 + victime), 'Attaque : victime des statistiques')
    T.equal(mort(monde)[4], 'attack', 'Attaque : mode')
    T.equal(monde:etat(victime, 'gf_alive'), false, 'Attaque : victime éliminée')
    T.equal(annonces(monde, victime, 'Éliminé'), 1, 'Attaque : annonce « Éliminé »')
    T.equal(finDeManche(monde).gagnant, 'A', 'Attaque : la manche se termine, l\'autre équipe gagne')
    T.equal((finDeManche(monde).score or {}).A, 1, 'Attaque : score')
    monde:avancer(3500)
    T.equal(#monde:recus('gf_attack:spectate', victime), 1, 'Attaque : le mort passe spectateur une seule fois')
    sansErreur(monde, 'Attaque')
end)

scenario('Attaque : récompense du kill', function()
    local monde, camps = attaque(4, 'live')
    local tireur, victime = camps.A[1], camps.B[1]
    monde:client(tireur, 'gf_attack:useItem', 'kevlar')
    monde:avancer(100)
    monde:vider()
    monde:toucher(tireur, victime, PISTOLET)
    monde.joueurs[victime].sante = 0
    monde:avancer(2000)
    local objets = monde:recus('gf_attack:items', tireur)
    T.equal(((objets[#objets] or {})[1] or {}).kevlar, 2, 'Attaque : kevlar gagné')
    T.equal(#monde:emis('gf:roundEnded'), 0, 'Attaque : la manche continue, un allié vit encore')
    local tableaux, lignes = monde:recus('gf_ui:scoreboard', tireur), {}
    for _, l in ipairs(((tableaux[#tableaux] or {})[1] or {}).rows or {}) do lignes[l.cells[1]] = l.cells end
    T.equal((lignes['Joueur' .. tireur] or {})[3], 1, 'Attaque : kill au classement')
    T.equal((lignes['Joueur' .. victime] or {})[4], 1, 'Attaque : mort au classement')
end)

scenario('Attaque : un mort spectateur n\'est plus surveillé', function()
    local monde, camps = attaque(4, 'live')
    local victime = camps.B[1]
    monde.joueurs[victime].sante = 0
    monde:avancer(6000)
    T.equal(#morts(monde), 1, 'Attaque : mort constatée une fois')
    monde.joueurs[victime].sante = 200 -- spectateur : le personnage est ranimé, caché
    monde:avancer(10000)
    monde.joueurs[victime].sante = 0
    monde:avancer(10000)
    T.equal(#morts(monde), 1, 'Attaque : un spectateur ne meurt pas une seconde fois')
    monde.joueurs[camps.A[1]].sante = 0
    monde:avancer(2000)
    T.equal(#morts(monde), 2, 'Attaque : les vivants restent surveillés')
end)

scenario('Attaque : constat et annonce ne comptent qu\'une fois', function()
    local monde, camps = attaque(4, 'live')
    local tireur, victime = camps.A[1], camps.B[1]
    monde:toucher(tireur, victime, PISTOLET)
    monde.joueurs[victime].sante = 0
    monde:avancer(1500)
    monde:annoncer(victime, PISTOLET)
    monde:avancer(1600)
    monde:annoncer(victime, PISTOLET)
    monde:avancer(3000)
    T.equal(#monde:emis('gf:modeKill'), 1, 'Attaque : un seul kill')
    T.equal(#monde:recus('gf_attack:spectate', victime), 1, 'Attaque : une seule bascule spectateur')
end)

scenario('Attaque : fausse annonce', function()
    local monde, camps = attaque(2, 'live')
    local tireur, victime = camps.A[1], camps.B[1]
    monde:toucher(tireur, victime, PISTOLET)
    monde:annoncer(victime, nil)
    monde:avancer(8000)
    T.equal(#monde:emis('gf:modeKill'), 0, 'Attaque fausse annonce : aucune mort')
    T.equal(monde:etat(victime, 'gf_alive'), true, 'Attaque fausse annonce : toujours en vie')
    T.equal(#monde:emis('gf:roundEnded'), 0, 'Attaque fausse annonce : la manche continue')
    T.equal(reapparitions(monde, victime), 0, 'Attaque fausse annonce : ni soin ni téléportation')
    monde.joueurs[victime].sante = 0
    monde:avancer(2000)
    T.equal(statistique(monde).killer.compte, 'fivem:' .. (188000 + tireur), 'Attaque fausse annonce : kill gardé')
    T.equal(#monde:emis('gf:roundEnded'), 1, 'Attaque fausse annonce : la vraie mort termine la manche')
end)

scenario('Attaque : dégâts hors zone', function()
    local monde, camps = attaque(4, 'live')
    local victime = camps.B[1]
    monde.joueurs[victime].sante = 0 -- ApplyDamageToPed côté client : aucun tireur
    monde:client(victime, 'baseevents:onPlayerDied')
    T.equal(#monde:emis('gf:modeKill'), 1, 'Attaque hors zone : mort comptée')
    T.equal(statistique(monde).killer, false, 'Attaque hors zone : aucun tueur')
    T.equal(monde:etat(victime, 'gf_alive'), false, 'Attaque hors zone : éliminé')
end)

scenario('Attaque : mort hors du combat', function()
    local monde, camps = attaque(4, 'place')
    local victime = camps.B[1]
    monde.joueurs[victime].sante = 0
    monde:avancer(1500)
    T.equal(#morts(monde), 1, 'Attaque placement : mort constatée')
    T.equal(monde:etat(victime, 'gf_alive'), true, 'Attaque placement : pas d\'élimination')
    monde:avancer(2500)
    T.equal(reapparitions(monde, victime), 1, 'Attaque placement : remis en jeu')
    T.equal(#monde:recus('gf_attack:spectate', victime), 0, 'Attaque placement : pas spectateur')
end)

scenario('Attaque : tir d\'un coéquipier', function()
    local monde, camps = attaque(4, 'live')
    local allie, victime = camps.B[2], camps.B[1]
    monde:toucher(allie, victime, PISTOLET)
    monde.joueurs[victime].sante = 0
    monde:avancer(2000)
    T.equal(statistique(monde).killer, false, 'Attaque : pas de kill sur un allié')
end)

scenario('Attaque : déconnexion', function()
    local monde, camps = attaque(2, 'live')
    monde:quitter(camps.B[1])
    monde:avancer(2000)
    T.equal(#morts(monde), 0, 'Attaque déconnexion : pas de mort')
    T.equal(finDeManche(monde).gagnant, 'A', 'Attaque déconnexion : forfait')
end)

scenario('Attaque : manche suivante', function()
    local monde, camps = attaque(2, 'live')
    local victime = camps.B[1]
    monde.joueurs[victime].sante = 0
    monde:avancer(5500)
    monde.joueurs[victime].sante = 200
    monde:avancer(40000) -- manche 2, combat
    T.equal(monde:etat(victime, 'gf_alive'), true, 'Attaque : de nouveau en vie à la manche 2')
    monde:vider()
    monde.joueurs[victime].sante = 0
    monde:avancer(2000)
    T.equal(#morts(monde), 1, 'Attaque : surveillé de nouveau à la manche 2')
    T.equal(#monde:emis('gf:matchEnded'), 1, 'Attaque : deuxième manche gagnée, match terminé')
end)

T.finish('Mort constatée par le serveur')
