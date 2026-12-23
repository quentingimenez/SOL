-- Trois numéros très différents. Ni l’adresse ni l’UID ne servent de clé de compte.
local F = dofile('tests/lua/lib/fivem.lua')
local T = dofile('tests/lua/lib/assert.lua')
local compte, jeton, uid = 'fivem:' .. ('9'):rep(58), 'première visite', 4294967295
local cle, visite, dispo, identifiants = compte, jeton, true, { 'license:ab', compte }
local base = dofile('tests/lua/lib/comptes.lua')(nil, function(src)
    if src == 7 and dispo then return cle, visite, uid, true end
end)
local nom = ('é'):rep(80)
local sb = F.sandbox({ exports = { gf_db = base }, globals = {
    GetPlayerName = function() return nom end,
    GetPlayerIdentifiers = function() return identifiants end,
    GetResourceState = function() return 'started' end,
} })
sb:load('server-data/resources/[sol]/gf_db/participants.lua')
local P = sb.env.GfParticipants
local arrivee = P.capturer(7)
T.equal(arrivee.compte, compte, 'Cfx sans perte de précision')
T.equal(arrivee.nom, ('é'):rep(64), 'pseudo UTF-8 limité à 64 caractères')
T.equal(P.route(arrivee), 7, 'adresse du joueur confirmé')
local victime = P.confirmer(7, arrivee, 'B')
T.equal(victime.equipe, 'B', 'équipe au moment du fait')
T.equal(victime.src, nil, 'aucune adresse')
T.equal(victime.route, nil, 'aucune référence au transport')
victime.nom = 'autre'
T.equal(arrivee.nom, ('é'):rep(64), 'copie indépendante')
T.equal(arrivee.equipe, nil, 'aucune mutation de l’inscription')
nom = '\255'
T.equal(P.capturer(7).nom, '?', 'nom invalide')
for _, mauvais in ipairs({ 7, 'fivem:7', {}, { compte = compte, uid = 1, nom = 'sans jeton' } }) do
    T.check(not P.valide(mauvais), 'identité incomplète')
    T.check(not P.presente(7, mauvais), 'aucune présence pour une identité incomplète')
    T.check(not P.route(mauvais), 'aucune distribution')
end
for _, mauvais in ipairs({ 'fivem:1x', 'fivem:1\n', 'fivem:0', 'fivem:01', 'fivem:1.0',
    compte .. '0', 'license:ab', 'discord:7', '7', 7 }) do
    T.check(not P.valide({ compte = mauvais, jeton = jeton, uid = uid, nom = 'J' }), 'compte invalide')
end
for _, mauvais in ipairs({ -1, 0, 3.5, '7', 4294967296 }) do
    T.check(not P.valide({ compte = compte, jeton = jeton, uid = mauvais, nom = 'J' }), 'UID invalide')
end
sb.env.GetResourceState = function() return 'stopping' end
T.check(not P.capturer(7), 'aucune nouvelle inscription si le registre s’arrête')
T.check(not P.route(arrivee), 'aucun rappel en cours d’arrêt')
sb.env.GetResourceState = function() return 'started' end
-- Un export peut répondre pendant la réouverture avant que la fiche soit
-- complète. Aucune valeur partielle ne permet une nouvelle inscription.
do
    local original = base.Session
    for _, valeurs in ipairs({ { 'fivem:03', jeton, uid }, { compte, '', uid }, { compte, jeton, 0 } }) do
        base.Session = function() return table.unpack(valeurs) end
        T.equal(P.capturer(7), nil, 'aucune admission partielle')
    end
    base.Session = original
    identifiants = { compte, compte }
    T.equal(P.titulaire(7), compte, 'plusieurs mentions du même compte')
    for _, ids in ipairs({ { compte, 'fivem:7' }, { compte .. '0' }, { 'fivem:0' }, { 'fivem:1x', compte } }) do
        identifiants = ids
        T.equal(P.titulaire(7), false, 'une preuve contradictoire exige un refus')
    end
    identifiants = { compte }
    local lireNom = sb.env.GetPlayerName
    sb.env.GetPlayerName = function() return nil end
    T.equal(P.titulaire(7), nil, 'aucun titulaire après le départ')
    sb.env.GetPlayerName = lireNom
end
visite = 'autre visite'
T.equal(P.confirmer(7, arrivee), false, 'même compte revenu')
T.check(not P.route(arrivee), 'aucun rappel au compte revenu')
cle = 'fivem:91'
T.equal(P.confirmer(7, arrivee), false, 'adresse réattribuée')
T.check(not P.route(arrivee), 'aucun rappel au remplaçant')
dispo = false
T.check(not P.presente(7, {}), 'deux absences ne confirment pas une présence')
T.equal(P.confirmer(7, arrivee).compte, compte, 'panne de la base, même compte encore vérifiable')
T.check(not P.route(arrivee), 'aucun envoi réseau pendant la panne')
identifiants = { compte, 'fivem:92' }
T.check(not P.confirmer(7, arrivee), 'conflit de comptes')
identifiants = { 'license:ab' }
T.check(not P.confirmer(7, arrivee), 'absence de Cfx pendant la panne')
local liste, total = P.liste({ arrivee, arrivee, {}, { src = 2 }, { uid = arrivee.uid } })
T.equal(#liste, 1, 'fiche unique dans le bilan')
T.equal(total, 1, 'pas de second participant inventé')
-- Le même signal peut précéder ou suivre la libération du contact par
-- le registre. Il ne rend pas les éléments de transport publics.
for _, cas in ipairs({ 'même visite', 'nouvelle visite', 'nouveau compte', 'parti', 'panne', 'conflit' }) do
    cle, visite, dispo, identifiants = compte, jeton, true, { compte }
    local p = P.capturer(7)
    T.deepEqual(p, { compte = compte, uid = uid, jeton = jeton, nom = '?' }, 'fiche inchangée')
    local departs = 0
    P.depart(7, p, function() departs = departs + 1 end)
    T.equal(departs, 0, 'aucune fermeture avant la confirmation, ' .. cas)
    if cas == 'nouvelle visite' then visite = 'suivante'
    elseif cas == 'nouveau compte' then cle = 'fivem:75'
    elseif cas == 'parti' then dispo, identifiants = false, {}
    elseif cas == 'panne' then dispo = false
    elseif cas == 'conflit' then dispo, identifiants = false, { compte, 'fivem:70' } end
    sb:advance(1)
    local conserver = cas == 'même visite' or cas == 'panne'
    T.equal(departs, conserver and 0 or 1, 'seul le titulaire confirmé reste, ' .. cas)
end

-- Pendant l'arrêt du registre le Cfx moteur prouve seulement que la
-- présence existante continue. Aucun envoi ni ouverture ne devient possible.
do
    local departs = 0
    dispo, identifiants = false, { compte }
    local function retirer() departs = departs + 1 end
    P.depart(7, arrivee, retirer)
    sb:advance(1)
    T.equal(departs, 0, 'coupure antérieure au départ tardif')
    T.check(not P.presente(7, arrivee), 'pas de droit pendant la coupure')
    P.depart(7, arrivee, retirer)
    identifiants = {}
    sb:advance(1)
    T.equal(departs, 1, 'départ réel pendant la coupure')
end
-- L'ordre des rappels de gf_db et du mode n'est pas garanti. Le nom
-- peut disparaître avant la session, ou l'export peut déjà être arrêté.
for _,cas in ipairs({'sans nom', 'session en retard', 'export arrêté', 'natif indisponible', 'copie'}) do
    sb.env.GetPlayerName = function() return 'J' end
    local original = base.Session
    base.Session = function() return compte, jeton, uid, cas ~= 'export arrêté' end
    local p = P.capturer(7)
    if cas == 'copie' then
        p = P.confirmer(7, p)
        T.equal(P.route(p), 7, 'la copie est vérifiée par le registre')
    end
    identifiants = {compte}
    if cas == 'export arrêté' then base.Session = function() error('arrêt simulé') end
    elseif cas ~= 'session en retard' then base.Session = function() return nil end end
    local retraits = 0
    P.depart(7, p, function() retraits = retraits + 1 end)
    T.equal(retraits, 0, 'aucune fermeture immédiate, ' .. cas)
    if cas == 'sans nom' or cas == 'session en retard' then sb.env.GetPlayerName = function() return nil end
    elseif cas == 'natif indisponible' then sb.env.GetPlayerName = function() error('lecture impossible') end end
    sb:advance(1)
    T.equal(retraits, (cas == 'sans nom' or cas == 'session en retard') and 1 or 0, 'preuve moteur, ' .. cas)
    base.Session = original
end
-- Une réaffectation peut être observée par le registre avant que le
-- mode reçoive le départ de l'ancienne adresse.
do
    local original,route,nomInitial=base.Session,base.Route,sb.env.GetPlayerName
    for _,cas in ipairs({'valide','présent','illisible','sans route','registre arrêté',
        'route initiale','pas de session','autre compte','autre UID','jeton vide','route illisible'}) do
        sb.env.GetPlayerName=function(src)
            if cas=='illisible' then error('nom absent') end
            if src~=7 or cas=='présent' then return 'Présent' end
        end
        identifiants={compte}
        sb.env.GetResourceState=function() return cas=='registre arrêté' and 'stopped' or 'started' end
        base.Route=function(_,id)
            if cas=='route illisible' then error('annuaire absent') end
            if id==uid and cas~='sans route' then return cas=='route initiale' and 7 or 19 end
        end
        base.Session=function(_,src)
            if src~=19 or cas=='pas de session' then return end
            return cas=='autre compte' and 'fivem:8' or compte, cas=='jeton vide' and '' or 'nouveau',
                cas=='autre UID' and 8 or uid
        end
        if cas=='valide' then
            T.equal(P.statut(7,arrivee),false,'ancienne adresse clairement quittée')
        else
            T.equal(P.statut(7,arrivee),nil,'absence sans preuve de remplacement, '..cas)
        end
        T.equal(P.presente(7,arrivee),false,'jamais de remise après disparition, '..cas)
    end
    base.Session,base.Route,sb.env.GetPlayerName=original,route,nomInitial
end
T.finish('Identités des participants')
