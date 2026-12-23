-- Trois modes dans un seul serveur simulé. Le registre et les règles de dégâts
-- des ressources passent par le même proxy d'exports que les autres appels.
local racine = os.getenv('GF_ROOT') or '.'
package.path = racine .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local M = require('monde')
dofile(racine .. '/server-data/resources/[sol]/gf_core/shot_validation.lua')
local arme = ShotValidation.joaat('WEAPON_SPECIALCARBINE')
local m = M.nouveau({ 'gf_core', 'gf_redzone', 'gf_attack', 'gf_domination', 'gf_audit' })
local zone = m.configs.gf_redzone.Zones[1]

local function entrer(debut, fin, mode, carte)
    if carte then
        local groupes = {}
        for id = debut, fin do groupes[#groupes + 1] = { id } end
        m.appelant = 'gf_lobby'
        T.check(m:exporte('gf_' .. mode, 'PrepareMatch', groupes, carte, false), 'réservation ' .. mode)
        m.appelant = nil
    end
    for id = debut, fin do
        m:mode(id, mode)
        T.equal(m:etat(id, 'gf_mode'), mode, 'entrée du joueur ' .. id)
        if mode == 'redzone' then m.joueurs[id].pos = zone.center end
    end
end

local function tir(tireur, victime, motif, situation)
    local avant = #m:emis('gf:hit')
    m:toucher(tireur, victime, arme)
    local touches = m:emis('gf:hit')
    local touche = (touches[avant + 1] or {})[1] or {}
    T.equal(#touches, avant + 1, situation .. ' / une seule touche')
    T.equal(touche.sender, tireur, situation .. ' / tireur')
    T.equal(touche.victim, victime, situation .. ' / victime')
    T.equal(touche.reason, motif, situation .. ' / motif')
    T.equal(touche.accepted, motif == 'ok', situation .. ' / autorisation')
end

local function sansErreur()
    T.equal(table.concat(m.erreurs, '\n'), '', 'aucune erreur de script')
    local journal = table.concat(m.journal, '\n')
    T.check(not journal:find('règle de dégât en erreur', 1, true), 'aucune erreur de règle de dégâts')
    T.check(not journal:find('position illisible', 1, true), 'audit des positions sans erreur')
end

for id = 1, 48 do
    m:joueur(id)
    m:client(id, 'gf_core:ready')
end
entrer(1, 20, 'attack', 'secours_1')
entrer(21, 32, 'domination', 'nuketown')
entrer(33, 44, 'domination', 'nuketown')
entrer(45, 48, 'redzone')
m:avancer(4999)
tir(1, 2, 'protege', 'Attaque pendant la préparation')
tir(21, 32, 'regle-mode', 'Domination avant le départ')
m:avancer(1)
tir(21, 32, 'ok', 'Domination au départ')
m:avancer(27000)
sansErreur()

-- Une minute stable. Chaque joueur doit continuer à recevoir son propre HUD.
m:vider()
m:avancer(60000)
local messages = {}
for _, envoi in ipairs(m.envois) do
    if envoi.nom == 'gf_domination:state' or envoi.nom == 'gf_ui:hud' then
        local id = envoi.cible
        local attendu = id >= 21 and id <= 44 and 'gf_domination:state' or 'gf_ui:hud'
        T.equal(envoi.nom, attendu, 'HUD du joueur ' .. id)
        messages[id] = (messages[id] or 0) + 1
    end
end
for id = 1, 48 do T.equal(messages[id], 60, '60 rappels pour le joueur ' .. id) end
sansErreur()
m:vider()

-- Un échange entre ressources qui perd son premier argument peut refuser un
-- adversaire ou accepter une cible interdite par le chemin de secours.
tir(21, 22, 'equipe', 'Domination entre alliés')
tir(21, 44, 'mode', 'Domination entre deux parties')
tir(1, 32, 'mode', 'Attaque vers Domination')
local centre = zone.center
local dehors = setmetatable({ x = centre.x + zone.radius + 10, y = centre.y, z = centre.z }, getmetatable(centre))
m.joueurs[45].pos = dehors
tir(45, 48, 'regle-mode', 'Redzone tireur hors zone')
m.joueurs[45].pos = centre
m.joueurs[48].pos = dehors
tir(45, 48, 'regle-mode', 'Redzone victime hors zone')
m.joueurs[48].pos = centre
m.joueurs[45].vehicule = 3001
tir(45, 48, 'regle-mode', 'Redzone tireur en véhicule')
m.joueurs[45].vehicule = nil

-- Une élimination par partie. Un tir interdit ultérieur ne donne aucun crédit.
local parties = {
    { debut = 1, fin = 20, tireur = 1, victime = 2, mode = 'attack' },
    { debut = 21, fin = 32, tireur = 21, victime = 32, mode = 'domination' },
    { debut = 33, fin = 44, tireur = 33, victime = 44, mode = 'domination' },
    { debut = 45, fin = 48, tireur = 45, victime = 48, mode = 'redzone' },
}
for _, p in ipairs(parties) do
    tir(p.tireur, p.victime, 'ok', p.mode .. ' adversaire valide')
    if p.mode == 'redzone' then
        m.joueurs[46].pos = dehors
        tir(46, p.victime, 'regle-mode', 'tireur hors zone après un tir valide')
        m.joueurs[46].pos = centre
    else
        local allie
        for id = p.debut, p.fin do
            if id ~= p.victime and m:etat(id, 'gf_team') == m:etat(p.victime, 'gf_team') then
                allie = id
                break
            end
        end
        T.check(allie, p.mode .. ' équipe de la victime')
        if allie then tir(allie, p.victime, 'equipe', p.mode .. ' allié de la victime') end
    end
    m.joueurs[p.victime].sante = 0
    m:annoncer(p.victime, arme)
end
m:avancer(1000)
tir(21, 32, 'regle-mode', 'Domination en attente de réapparition')
local morts, credits = m:emis('gf:playerKilled'), m:emis('gf:modeKill')
T.equal(#morts, 4, 'une mort par partie')
T.equal(#credits, 4, 'un crédit par partie')
local parVictime, parMode = {}, {}
for _, mort in ipairs(morts) do parVictime[mort[1]] = { mort[2], mort[3], mort[4] } end
for _, e in ipairs(credits) do
    local v, k = e[1].victim, e[1].killer
    for _, joueur in ipairs({ v, k }) do
        T.equal(joueur.compte, 'fivem:' .. (100000 + joueur.uid), 'identité du participant confirmée')
        T.equal(joueur.jeton, tostring(m.joueurs[joueur.uid - 88000]), 'visite au moment du tir')
        T.equal(joueur.src, nil, 'aucune adresse de connexion dans le crédit')
    end
    parMode[v.uid] = { k.uid, e[1].mode }
end
T.equal(#m:recus('gf_ui:killfeed'), 48, 'aucune annonce diffusée en dehors des parties')
for _, p in ipairs(parties) do
    T.deepEqual(parVictime[p.victime], { p.tireur, arme, p.mode }, 'crédit du noyau pour ' .. p.victime)
    T.deepEqual(parMode[p.victime + 88000], { p.tireur + 88000, p.mode }, 'crédit du mode pour ' .. p.victime)
    for id = p.debut, p.fin do
        local annonces = m:recus('gf_ui:killfeed', id)
        local annonce = (annonces[1] or {})[1] or {}
        T.equal(#annonces, 1, 'une annonce pour le joueur ' .. id)
        T.equal(annonce.victim, 'Joueur' .. p.victime, 'victime de la partie du joueur ' .. id)
        T.equal(annonce.killer, 'Joueur' .. p.tireur, 'tueur de la partie du joueur ' .. id)
        T.equal(#m:recus('gf_ui:kill', id), id == p.tireur and 1 or 0, 'crédit du joueur ' .. id)
    end
end
sansErreur()
T.finish('48 joueurs, Attaque, deux parties de Domination et Redzone')
