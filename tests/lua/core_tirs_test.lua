-- =============================================================================
--  Contrôle des tirs (SEC-05, SEC-24) : vrais fichiers serveur de gf_core dans
--  le bac à sable. On déclenche weaponDamageEvent comme FXServer et on lit
--  l'effet : dégât annulé ou non, motif de gf:hit, ligne de console.
--  Un motif dont le seuil n'est pas mesuré en jeu est en « journal » par
--  défaut : son refus se teste à part, en réglant son action en « refuser ».
-- =============================================================================
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local CORE = 'server-data/resources/[sol]/gf_core/'
local TIREUR, VICTIME = 1, 2
local VIE_MORT, VIE_PLEINE = 0, 200

-- Vecteur minimal : handleDeath fait #(a - b), Validation lit x, y, z.
local function vecteur(x, y, z)
    return setmetatable({ x = x, y = y, z = z }, {
        __sub = function(a, b) return vecteur(a.x - b.x, a.y - b.y, a.z - b.z) end,
        __len = function(a) return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end,
    })
end

-- options.config(Config) change un réglage avant le chargement du serveur.
local function partie(options)
    options = options or {}
    local h = { annulations = 0, touches = {}, logs = {}, distance = 10.0, vie = {}, pedAbsent = {} }
    h.regle = function() return true end
    local reglages = { resource = 'gf_core', source = 1 }
    -- Comme le relais d'exports Cfx, retirer le receveur avant d'appeler la règle.
    reglages.exports = { gf_db = require('visites')(), gf_test = { Regle = function(_, ...) return h.regle(...) end }, gf_inventory=options.inventory }
    reglages.globals = {
        print = function(ligne) h.logs[#h.logs + 1] = tostring(ligne) end,
        CancelEvent = function() h.annulations = h.annulations + 1 end,
        GetPlayerName = function(src) return 'J' .. tostring(src) end,
        GetPlayerPed = function(src) return h.pedAbsent[src] and 0 or 100 + src end,
        GetEntityCoords = function(ped)
            if ped == 0 then error('Tried to access invalid entity: 0') end
            return vecteur(ped == 100 + VICTIME and h.distance or 0.0, 0.0, 0.0)
        end,
        GetEntityHealth = function(ped) return h.vie[ped - 100] or VIE_PLEINE end,
        IsEntityDead = function(ped) return (h.vie[ped - 100] or VIE_PLEINE) <= 0 end,
        DoesEntityExist = function(entite) return entite ~= 0 end,
        GetEntityType = function() return 1 end,
        NetworkGetEntityOwner = function(entite) return entite - 100 end,
        NetworkGetEntityFromNetworkId = function(netId) return netId end,
        GetInvokingResource = function() return 'gf_test' end,
        GetResourceState = function(nom)
            return (nom=='gf_test' or (nom=='gf_inventory' and options.inventory)) and 'started' or 'missing'
        end,
        GetPlayerIdentifiers = function() return {} end,
        SetPlayerRoutingBucket = function() end,
        SetRoutingBucketPopulationEnabled = function() end,
        AddStateBagChangeHandler = function() end,
        RegisterCommand = function() end,
        IsPlayerAceAllowed = function() return false end,
    }
    local sb = F.sandbox(reglages)
    -- server.lua lit _G.Validation, _G.RateLimit… : le _G du bac à sable.
    sb.env._G = sb.env
    h.sb = sb
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    sb:load(CORE .. 'config.lua')
    sb:load(CORE .. 'config_serveur.lua')
    sb:load(CORE .. 'config_degats.lua')
    if options.config then options.config(sb.env.Config) end
    for _, fichier in ipairs({ 'validation', 'rate_limit', 'shot_validation', 'victimes', 'state_guard', 'roles', 'joueurs', 'modes',
        'server_modes', 'apparition', 'server_apparition', 'server_armes', 'server' }) do
        sb:load(CORE .. fichier .. '.lua')
    end
    sb.env.AddEventHandler('gf:hit', function(data) h.touches[#h.touches + 1] = data end)
    sb.provided.RegisterMode('duel', { label = 'Duel', bucket = 5, allowDamageExport = 'Regle' })

    function h.apparaitre(src, opts)
        opts = opts or {}
        opts.x, opts.y, opts.z = 0.0, 0.0, 0.0
        opts.weapons = opts.weapons or { { name = 'WEAPON_PISTOL' } }
        sb.provided.Spawn(src, opts)
    end

    function h.mourir(src)
        h.vie[src] = VIE_MORT
        reglages.source = src
        sb:emit('baseevents:onPlayerDied')
        h.vie[src] = VIE_PLEINE
    end

    -- Rend (motif, annulé) de la touche reçue par le serveur.
    function h.tirer(champs)
        local data = {
            hitGlobalId = 100 + VICTIME, weaponType = sb.env.ShotValidation.joaat('WEAPON_PISTOL'),
            weaponDamage = 26, overrideDefaultDamage = true, willKill = false,
            hitComponent = 10, damageTime = sb.now,
        }
        for cle, valeur in pairs(champs or {}) do data[cle] = valeur end
        local avant, deja = h.annulations, #h.touches
        sb:emit('weaponDamageEvent', tostring(TIREUR), data)
        T.equal(#h.touches - deja, 1, 'une touche journalisée, une seule')
        return h.touches[#h.touches].reason, h.annulations > avant, h.touches[#h.touches]
    end

    for _, src in ipairs({ TIREUR, VICTIME }) do
        sb.provided.SetMode(src, 'duel')
        if not options.sansApparition then h.apparaitre(src) end
    end
    h.logs = {}
    return h
end

local function attendu(h, motif, annule, message, champs)
    local obtenu, obtenuAnnule, touche = h.tirer(champs)
    T.equal(obtenu, motif, message .. ' : motif')
    T.equal(obtenuAnnule, annule, message .. ' : dégât annulé')
    T.equal(touche.accepted, not annule, message .. ' : accepted')
end

do
    local h = partie()
    local creer, copies = h.sb.env.ShotValidation.reglesTireur, 0
    h.sb.env.ShotValidation.reglesTireur = function(...)
        copies = copies+1
        return creer(...)
    end
    for _=1,100 do
        h.sb:advance(100)
        attendu(h,'ok',false,'tir avec le même équipement')
    end
    T.equal(copies,0,'copies de règles pour 100 tirs du même équipement')
    local function derniereArmure()
        local dernier=h.sb.sent[#h.sb.sent]
        T.equal(dernier.nom,'gf_core:giveWeapons','remise des armes')
        return dernier.args[2]
    end
    h.sb.provided.GiveWeapons(TIREUR, {'appistol'})
    T.equal(derniereArmure(),h.sb.env.Config.SelectionArmour,'armure par défaut')
    h.sb.provided.GiveWeapons(TIREUR, {'appistol'}, 0)
    T.equal(derniereArmure(),0,'armure explicitement nulle')
    attendu(h,'arme-hors-loadout',true,'ancienne arme après changement')
    h.apparaitre(TIREUR,{spectator=true})
    attendu(h,'protege',true,'spectateur protégé')
    h.sb.provided.SetProtected(TIREUR,false)
    attendu(h,'arme-hors-loadout',true,'aucune arme donnée au spectateur')
    h.apparaitre(TIREUR)
    attendu(h,'ok',false,'retour en jeu')
end

-- Un changement au casier remplace les droits de tir pendant la même vie.
do
    local h = partie()
    local nouvelle = { weaponType = h.sb.env.ShotValidation.joaat('WEAPON_APPISTOL'), weaponDamage = 15 }
    attendu(h, 'ok', false, 'pistolet autorisé avant la mise à jour')
    attendu(h, 'arme-hors-loadout', true, 'nouvelle arme encore absente', nouvelle)
    h.sb.sent = {}
    h.sb.provided.UpdateWeapons(TIREUR, { 'appistol' })
    T.equal(#h.sb.sent, 1, 'mise à jour sans nouvelle apparition')
    local envoi = h.sb.sent[1] or {}
    T.equal(envoi.nom, 'gf_core:updateWeapons', 'nouvel équipement transmis au client')
    T.equal(envoi.cible, TIREUR, 'équipement transmis au bon joueur')
    h.sb:advance(1000)
    attendu(h, 'arme-hors-loadout', true, 'pistolet révoqué par UpdateWeapons')
    attendu(h, 'ok', false, 'nouvelle arme autorisée par UpdateWeapons', nouvelle)
end

local function compterLogs(h, texte)
    local n = 0
    for _, ligne in ipairs(h.logs) do
        if ligne:find(texte, 1, true) then n = n + 1 end
    end
    return n
end

-- Un kill est visible par sa propre instance, y compris si son numéro est 0.
-- Les joueurs du lobby et des autres modes sont ignorés avant toute lecture.
for _, mode in ipairs({'attack', 'domination', 'redzone'}) do
    local h = partie()
    local lectures = 0
    local sb = h.sb
    sb.provided.RegisterMode(mode,{label=mode,bucket=6,allowDamageExport='Regle'})
    for i=1,20 do
        sb.provided.SetMode(i,mode)
        h.apparaitre(i)
    end
    sb.provided.SetMode(21,'duel')
    sb.env.GetPlayerRoutingBucket=function(id)
        lectures=lectures+1
        return id<=10 and 0 or 100
    end
    -- Deux morts consécutives dans des instances opposées, sans vider les joueurs.
    for _, victime in ipairs({ VICTIME, VICTIME + 10 }) do
        sb.sent,lectures={},0
        h.mourir(victime)
        local recus={}
        for _, e in ipairs(sb.sent) do
            if e.nom=='gf_ui:killfeed' then
                T.equal(e.args[1] and e.args[1].victim,'J'..victime,'victime annoncée en '..mode)
                recus[e.cible]=(recus[e.cible] or 0)+1
            end
        end
        for i=1,21 do
            local memeInstance=(i<=10)==(victime<=10)
            local oui=i<=20 and (memeInstance or mode=='redzone')
            T.equal(recus[i],oui and 1 or nil,'annonce '..mode..' victime '..victime..' joueur '..i)
        end
        T.equal(lectures,mode=='redzone' and 0 or 20,'lectures d’instance par mort '..mode)
    end
end

do
    local lectures, possede = 0,true
    local h = partie({inventory={
        GetObtained=function()
            lectures=lectures+1
            return possede and {'dbcarrot'} or {}
        end,
    }})
    local choix = {'inconnu','dbcarrot','dbcarrot','appistol','special'}
    T.deepEqual(h.sb.provided.ResolveSelection(TIREUR,choix),{'dbcarrot','appistol'},'ordre et dédoublonnage')
    T.equal(lectures,1,'une lecture par sélection')
    possede=false
    T.deepEqual(h.sb.provided.ResolveSelection(TIREUR,choix),{'appistol','special'},'arme retirée entre deux choix')
    T.equal(lectures,2,'nouvelle lecture à la sélection suivante')
    T.check(h.sb.provided.OwnsWeapon(TIREUR,'special'),'arme de départ')
    T.check(not h.sb.provided.OwnsWeapon(TIREUR,'inconnu'),'arme inconnue')
    T.equal(lectures,2,'armes de départ et inconnues sans lecture du casier')
    T.check(not h.sb.provided.OwnsWeapon(TIREUR,'dbcarrot'),'arme connue mais absente')
    possede=true
    T.check(h.sb.provided.OwnsWeapon(TIREUR,'dbcarrot'),'arme obtenue depuis la dernière lecture')
    T.equal(lectures,4,'deux contrôles des droits actuels')
end

do
    local renvoyes, requetes, cible = 0, 0, {}
    local h=partie({inventory={
        GetEquipped=function() return {'dbcarrot','pmk14'} end,
        GetObtained=function(_, _, demande)
            requetes=requetes+1
            cible=demande
            local retour={}
            for _,id in ipairs({'dbcarrot','pmk14','boneper','dragunov'}) do
                if not demande or demande[id] then retour[#retour+1]=id end
            end
            renvoyes=renvoyes+#retour
            return retour,{}
        end,
    }})
    local api=h.sb.provided
    T.check(api.OwnsWeapon(TIREUR,'pmk14'),'arme non initiale obtenue')
    T.equal(renvoyes,1,'seul l’identifiant demandé traverse la ressource')
    T.deepEqual(api.ResolveSelection(TIREUR),{'dbcarrot','pmk14'},'deux armes non initiales')
    T.equal(renvoyes,3,'seules les armes équipées reviennent du casier')
    T.deepEqual(api.ResolveSelection(TIREUR,{'absente','boneper'}),{'boneper','special'},'complément du noyau')
    T.check(cible and not cible.absente,'identifiant inconnu jamais transmis au casier')
    T.equal(requetes,3,'une lecture par action')
    T.equal(renvoyes,4,'aucune arme sans rapport avec le choix')
    T.deepEqual(api.ResolveSelection(TIREUR,{'pmk14','dbcarrot'}),{'pmk14','dbcarrot'},
        'le choix conserve son ordre même si le casier renvoie les armes en ordre inverse')
    T.equal(requetes,4,'une seule lecture pour les deux emplacements inversés')
    T.equal(renvoyes,6,'seules les deux armes demandées reviennent du casier')
    local longue={'absente','boneper','boneper','pmk14'}
    T.deepEqual(api.ResolveSelection(TIREUR,longue),{'boneper','pmk14'},'choix long avec doublons et arme absente')
    T.equal(cible,nil,'choix long jamais transmis entre ressources')
    T.deepEqual(api.ResolveSelection(TIREUR,{{'dbcarrot'},'pmk14'}),{'pmk14','special'},'choix mal formé ignoré')
    T.deepEqual(cible,{pmk14=true,special=true,appistol=true},'seuls les identifiants connus dans le filtre')
    T.equal(#api.GetOwnedWeapons(TIREUR),6,'liste complète pour un écran de casier')
    T.equal(cible,nil,'pas de filtre pour le catalogue complet')
end

do
    local accessoires=0
    local h=partie({inventory={
        GetObtained=function() return {'dbcarrot','dbcarrot','inconnu'}, {dbcarrot='grand'} end,
        GetWeaponAccessories=function(_, src, id)
            accessoires=accessoires+1
            assert(src==TIREUR and id=='dbcarrot')
            return {'petit'},{'grand'}
        end,
    }})
    local api=h.sb.provided
    local armes=api.GetOwnedWeapons(TIREUR)
    T.equal(#armes,3,'deux armes de départ et une obtenue')
    T.equal(armes[3].id,'dbcarrot','obtenue après les deux armes de départ')
    T.equal(armes[3].clipComponent,'grand','accessoire équipé joint au descriptif')
    T.deepEqual(api.ResolveSelection(TIREUR,{'special'}), {'special','appistol'}, 'compléter sans doublon')
    T.deepEqual(api.ResolveSelection(TIREUR,{}), {'special','appistol'}, 'repli sans choix')
    local sans=api.BuildWeaponList({'dbcarrot'})
    local avec=api.BuildWeaponList({'dbcarrot'},TIREUR)
    T.equal(accessoires,1,'recherche des accessoires seulement avec un joueur')
    T.deepEqual(sans[1].removeComponents,{},'aucun retrait sans joueur')
    T.deepEqual(avec[1].removeComponents,{'petit'},'chargeur de base retiré')
    T.equal(avec[1].components[#avec[1].components],'grand','chargeur ajouté')

    -- Chaque appelant peut ajouter son propre champ « owned ». Aucun tri
    -- supplémentaire et aucune fuite de ce champ vers l'appelant suivant.
    local initial=api.GetWeaponCatalog()
    for _,ligne in ipairs(initial) do
        if ligne.id=='special' then
            T.equal(ligne.famille,'SPECIALCARBINE','famille de l’arme de départ')
            T.equal(ligne.rarete,'commun','rareté de l’arme de départ')
        end
    end
    local tris=0
    h.sb.env.table=setmetatable({sort=function(...) tris=tris+1 return table.sort(...) end}, {__index=table})
    T.check(#initial>1,'catalogue rempli')
    for i=2,#initial do
        local a,b=initial[i-1],initial[i]
        assert(a.category<b.category or a.category==b.category and a.label<=b.label,'ordre du catalogue')
    end
    local premier=initial[1].id
    initial[1].owned=true
    initial[1].id='modifie'
    local suivant=api.GetWeaponCatalog()
    T.equal(suivant[1].id,premier,'une liste indépendante par appel')
    T.equal(suivant[1].owned,nil,'aucun droit hérité')
    T.equal(tris,0,'pas de nouveau tri du catalogue statique')
end

-- Réglage : ces motifs annulent le tir au lieu de le signaler en journal.
local function refuser(...)
    local motifs = { ... }
    return function(Config)
        for _, motif in ipairs(motifs) do Config.ShotValidation.actions[motif] = 'refuser' end
    end
end

-- --------------------------------------------------------------- tir honnête
do
    local h = partie()
    attendu(h, 'ok', false, 'tir honnête')
    T.equal(compterLogs(h, 'refusé'), 0, 'tir honnête : rien en console')
    -- FXServer ne rend weaponDamage que si overrideDefaultDamage est vrai : les
    -- tirs honnêtes relevés en production (31 à 50) portent donc ce drapeau, et
    -- un tir mortel porte willKill. Ni l'un ni l'autre ne doit suffire à refuser.
    attendu(h, 'ok', false, 'tir honnête avec willKill', { willKill = true, weaponDamage = 730 })
    attendu(h, 'ok', false, 'tir sans dégât forcé', { overrideDefaultDamage = false, weaponDamage = 0 })
end

-- --------------------------------------------------------------- tireur mort
-- Par défaut, un tir reçu après la tolérance est signalé, jamais annulé.
do
    local h = partie()
    local tolerance = h.sb.env.Config.ShotValidation.deadShooterGraceMs
    T.check(tolerance > 0, 'tolérance réglée')
    h.mourir(TIREUR)
    h.sb:advance(tolerance)
    attendu(h, 'ok', false, 'tir parti juste avant la mort')
    h.sb:advance(1)
    attendu(h, 'journal-tireur-mort', false, 'tireur mort, signalé seulement')
    T.equal(compterLogs(h, 'refusé'), 0, 'journal seulement : rien en console')
end

-- Réglé en refus : le tir d'un mort est annulé, sauf juste avant la mort.
do
    local h = partie({ config = refuser('tireur-mort') })
    local tolerance = h.sb.env.Config.ShotValidation.deadShooterGraceMs
    h.mourir(TIREUR)
    h.sb:advance(tolerance)
    attendu(h, 'ok', false, 'tir parti juste avant la mort')
    h.sb:advance(1)
    attendu(h, 'tireur-mort', true, 'tireur mort')
    T.equal(compterLogs(h, 'weaponDamageEvent refusé'), 1, 'refus écrit en console')
    h.apparaitre(TIREUR)
    attendu(h, 'ok', false, 'tireur réapparu')
end

-- La mort de la victime ne change rien pour le tireur.
do
    local h = partie({ config = refuser('tireur-mort') })
    h.mourir(VICTIME)
    h.sb:advance(60000)
    attendu(h, 'ok', false, 'tireur vivant, victime morte')
end

-- Changer de mode efface la mort : le nouveau mode place le joueur lui-même.
do
    local h = partie({ config = refuser('tireur-mort') })
    h.mourir(TIREUR)
    h.sb:advance(60000)
    h.sb.provided.SetMode(TIREUR, 'lobby')
    h.sb.provided.SetMode(TIREUR, 'duel')
    h.apparaitre(TIREUR)
    attendu(h, 'ok', false, 'mort oubliée après un changement de mode')
end

-- Spectateur : déjà refusé par la protection du serveur.
do
    local h = partie()
    h.apparaitre(TIREUR, { spectator = true })
    attendu(h, 'protege', true, 'spectateur')
end

-- ------------------------------------------------------------------ distance
-- Réglé en refus : au-delà de la distance maximale, le dégât est annulé.
do
    local h = partie({ config = refuser('distance') })
    local maximum = h.sb.env.Config.ShotValidation.maxDistance
    T.check(maximum > h.sb.env.Config.MaxKillDistance, 'marge au-dessus de la distance de kill')
    -- Portée OneSync par défaut : 424 m. Une touche honnête reste en dessous.
    h.distance = 424.0
    attendu(h, 'ok', false, 'limite de vue OneSync')
    h.distance = h.sb.env.Config.MaxKillDistance + 0.0
    attendu(h, 'ok', false, 'distance de kill')
    h.distance = maximum
    attendu(h, 'ok', false, 'distance maximale')
    h.distance = maximum + 0.5
    attendu(h, 'distance', true, 'au-delà de la distance maximale')
    T.equal(compterLogs(h, ': distance'), 1, 'refus écrit en console')
    h.pedAbsent[TIREUR] = true
    attendu(h, 'ok', false, 'position du tireur inconnue : pas de refus')
end

-- Par défaut, la même distance est seulement signalée.
do
    local h = partie()
    h.distance = h.sb.env.Config.ShotValidation.maxDistance + 0.5
    attendu(h, 'journal-distance', false, 'au-delà de la distance maximale, signalé')
    T.equal(compterLogs(h, 'refusé'), 0, 'journal seulement : rien en console')
end

-- ------------------------------------------------------------ loadout inconnu
-- Le mode d'observation reste testable si un opérateur le réactive explicitement.
do
    local h = partie({ sansApparition = true, config = function(c)
        c.ShotValidation.actions['loadout-inconnu'] = 'journal'
    end })
    attendu(h, 'journal-loadout-inconnu', false, 'aucune apparition dans ce mode, signalé')
end

-- Un changement de mode révoque aussi une arme qui était valable avant.
do
    local h = partie()
    attendu(h, 'ok', false, 'premier équipement')
    h.sb.provided.SetMode(TIREUR, 'lobby')
    h.sb.provided.SetMode(TIREUR, 'duel')
    h.sb.provided.SetProtected(TIREUR, false) -- fin de la protection du lobby
    attendu(h, 'loadout-inconnu', true, 'ancien équipement révoqué')
    h.sb.provided.GiveWeapons(TIREUR, { 'appistol' })
    attendu(h, 'arme-hors-loadout', true, 'ancienne arme après nouveau don')
    attendu(h, 'ok', false, 'arme attribuée par le serveur',
        { weaponType = h.sb.env.ShotValidation.joaat('WEAPON_APPISTOL') })
end

-- Par défaut, un tir sans loadout connu est annulé, les poings non.
do
    local h = partie({ sansApparition = true })
    attendu(h, 'loadout-inconnu', true, 'aucune apparition dans ce mode')
    local poing = { weaponType = h.sb.env.ShotValidation.joaat('WEAPON_UNARMED'), weaponDamage = 10 }
    attendu(h, 'ok', false, 'les poings restent permis', poing)
    h.apparaitre(TIREUR)
    attendu(h, 'ok', false, 'armes connues dès l\'apparition')
    -- Entre deux apparitions, les armes connues restent valables.
    h.sb:advance(60000)
    attendu(h, 'ok', false, 'toujours connues avant l\'apparition suivante')
    attendu(h, 'arme-hors-loadout', true, 'arme non donnée',
        { weaponType = h.sb.env.ShotValidation.joaat('WEAPON_MINIGUN') })
end

-- Portée des poings en observation puis en refus, selon la politique de distance.
do
    local h = partie({ config = refuser('distance') })
    local poing = h.sb.env.ShotValidation.joaat('WEAPON_UNARMED')
    local observation = partie()
    observation.distance = 10.1
    attendu(observation, 'journal-distance', false, 'portée anormale signalée', { weaponType = poing })
    h.distance = 10.1
    attendu(h, 'distance', true, 'coup de poing trop loin', { weaponType = poing })
    attendu(h, 'distance', true, 'poing signé trop loin', { weaponType = poing - 0x100000000 })
    attendu(h, 'ok', false, 'pistolet à la même distance')
    h.distance = 10
    attendu(h, 'ok', false, 'poing à la limite', { weaponType = poing })
end

do
    local h = partie()
    local caps = h.sb.env.Config.ShotValidation.damageCaps.WEAPON_UNARMED
    local poing = h.sb.env.ShotValidation.joaat('WEAPON_UNARMED')
    attendu(h, 'ok', false, 'coup de poing au plafond', { weaponType = poing, weaponDamage = caps.body })
    h.sb:advance(5000)
    attendu(h, 'journal-poing-degat', false, 'coup de poing énorme', { weaponType = poing, weaponDamage = caps.body + 1 })
    h.sb:advance(1)
    attendu(h, 'journal-poing-cadence', false, 'coups de poing trop rapides', { weaponType = poing, weaponDamage = 10 })
    T.equal(compterLogs(h, 'refusé'), 0, 'journal seulement : aucun refus en console')
end

-- Le même contrôle refuse dès que le réglage le demande.
do
    local h = partie({ config = refuser('poing-degat') })
    local poing = h.sb.env.ShotValidation.joaat('WEAPON_UNARMED')
    attendu(h, 'poing-degat', true, 'coup de poing refusé', { weaponType = poing, weaponDamage = 9999 })
end

-- ------------------------------------------------------- armes à feu : plafond
-- Aucun plafond ni cadence n'est réglé pour les armes à feu (chantier C6). Dès
-- qu'on en règle un, il signale, et refuse si son action est « refuser ».
local function plafondsPistolet(Config)
    Config.ShotValidation.damageCaps.WEAPON_PISTOL = { body = 50 }
    Config.ShotValidation.fireIntervals.WEAPON_PISTOL = 200
end

do
    local h = partie({ config = function(Config)
        plafondsPistolet(Config)
        refuser('degat-plafond', 'cadence')(Config)
    end })
    attendu(h, 'degat-plafond', true, 'plafond d\'une arme à feu', { weaponDamage = 51 })
    attendu(h, 'ok', false, 'tir sous le plafond')
    h.sb:advance(1)
    attendu(h, 'cadence', true, 'cadence d\'une arme à feu')
    attendu(h, 'ok', false, 'instant de tir distinct de la réception', {damageTime=2000})
    h.sb:advance(3000)
    attendu(h, 'cadence', true, 'tirs proches reçus à distance', {damageTime=2001})
end

do
    local h = partie({ config = plafondsPistolet })
    attendu(h, 'journal-degat-plafond', false, 'plafond d\'une arme à feu, signalé', { weaponDamage = 51 })
    h.sb:advance(1)
    attendu(h, 'journal-cadence', false, 'cadence d\'une arme à feu, signalée')
end

do
    local h = partie()
    for motif, action in pairs(h.sb.env.Config.ShotValidation.actions) do
        T.check(action == 'refuser' or action == 'journal', motif .. ' : action connue')
    end
end

-- ------------------------------------------------- règle du mode (SEC-24)
do
    local h = partie()
    h.regle = function() return false end
    attendu(h, 'regle-mode', true, 'refus de la règle du mode')

    local recus
    h.regle = function(...)
        T.equal(select('#', ...), 2, 'deux identifiants après retrait du receveur Cfx')
        recus = { ... }
        return true
    end
    attendu(h, 'ok', false, 'accord de la règle du mode')
    T.deepEqual(recus, { TIREUR, VICTIME }, 'tireur et victime transmis à la règle')
    T.equal(compterLogs(h, 'en erreur'), 0, 'rien en console tant que la règle marche')
end

do
    local h = partie()
    h.regle = function() error('boom') end
    attendu(h, 'ok', false, 'règle en erreur : le tir passe (réglage par défaut)')
    attendu(h, 'ok', false, 'règle toujours en erreur')
    T.equal(compterLogs(h, 'boom'), 1, 'erreur écrite une seule fois')
    T.equal(compterLogs(h, 'mode duel'), 1, 'le mode est nommé')
    h.sb:advance(h.sb.env.Config.RefusLogRateLimit.window)
    attendu(h, 'ok', false, 'règle encore en erreur')
    T.equal(compterLogs(h, 'boom'), 2, 'rappel après le délai')
end

-- Chaque mode a son propre signalement : le bruit de l'un ne cache pas l'autre.
do
    local h = partie()
    h.regle = function() error('boom') end
    attendu(h, 'ok', false, 'premier mode en erreur')
    h.sb.provided.RegisterMode('arene', { label = 'Arène', bucket = 6, allowDamageExport = 'Regle' })
    for _, src in ipairs({ TIREUR, VICTIME }) do
        h.sb.provided.SetMode(src, 'arene')
        h.apparaitre(src)
    end
    attendu(h, 'ok', false, 'second mode en erreur')
    T.equal(compterLogs(h, 'mode duel'), 1, 'erreur du premier mode')
    T.equal(compterLogs(h, 'mode arene'), 1, 'erreur du second mode')
end

do
    local h = partie({ config = function(Config) Config.ModeRuleErrorAction = 'refuser' end })
    h.regle = function() error('boom') end
    attendu(h, 'regle-mode-erreur', true, 'règle en erreur : refus demandé')
    T.equal(compterLogs(h, 'boom'), 1, 'erreur écrite')
    h.regle = function() return false end
    attendu(h, 'regle-mode', true, 'un refus normal garde son motif')
end

T.finish('Contrôle des tirs de gf_core')
