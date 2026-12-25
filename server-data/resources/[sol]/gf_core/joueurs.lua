-- Le compte Cfx possède un UID permanent dans gf_annuaire. Le jeu indexe
-- son état par cet UID. Seule la liaison avec le moteur utilise une route.
local J = {}
local presences, contacts, nettoyages = {}, {}, {}
-- Une adresse libérée sans signal de départ peut encore le recevoir.
-- Ce repère de transport ne donne accès à aucun état de jeu.
local reaffectations = {}

function J.auRetrait(action)
    nettoyages[#nettoyages + 1] = action
end

local function retirer(v, depart)
    if not v or presences[v.uid] ~= v then return end
    presences[v.uid], contacts[v.route] = nil, nil
    if not depart then reaffectations[v.route] = true end
    for _, action in ipairs(nettoyages) do action(v.uid, v.route, depart) end
end

-- Le registre peut être arrêté alors qu'un joueur en partie demande à
-- revenir au lobby. Continuer seulement sa visite déjà confirmée. Aucune
-- nouvelle admission ni attribution économique pendant cette coupure.
local compteMoteur = GfRoles.compteMoteur

-- Le client peut terminer ses deux demandes avant la réouverture de la base.
-- Retenir une seule intention de rejoindre, sans mode ni droit de jeu.
local attentes = {}
local function attenteDe(route)
    for compte, demande in pairs(attentes) do
        if demande.route == route then return compte, demande end
    end
end

-- Une demande peut être remplacée par une autre demande ou directement
-- par une admission, sur cette adresse ou sur une autre.
local function deplacerAttentes(route, compte)
    local ancien = attenteDe(route)
    if ancien and ancien ~= compte then
        attentes[ancien], reaffectations[route] = nil, true
    end
    local avant = attentes[compte]
    if avant and avant.route ~= route then
        attentes[compte], reaffectations[avant.route] = nil, true
    end
end

function J.attendre(route, suite)
    if not route or route <= 0 then return end
    local compte = compteMoteur(route)
    if not compte or (attentes[compte] and attentes[compte].route == route) then return end
    local avant = contacts[route]
    if avant and avant.compte ~= compte then retirer(avant, false) end
    deplacerAttentes(route, compte)
    local demande = { route = route, suite = suite }
    attentes[compte] = demande
    SetTimeout(75000, function()
        if attentes[compte] == demande then attentes[compte] = nil end
    end)
end

function J.uid(route)
    if type(route) ~= 'number' or route <= 0 or route % 1 ~= 0 then return nil end
    local avant = contacts[route]
    local compte, jeton, uid, reaffectee = GfRoles.compteDe(route)
    if not compte then
        if avant and (avant.reprise or GetResourceState('gf_db') ~= 'started') and compteMoteur(route) == avant.compte then
            return avant.uid
        end
        return nil
    end
    if type(compte) ~= 'string' or #compte > 64 or not compte:match('^fivem:[1-9]%d*$')
        or type(jeton) ~= 'string' or jeton == '' or type(uid) ~= 'number'
        or uid <= 0 or uid > 4294967295 or uid % 1 ~= 0 then return nil end
    if reaffectee then reaffectations[route] = true end
    if avant and avant.uid == uid and avant.compte == compte and avant.jeton == jeton then return uid end

    -- Une réattribution peut être observée avant la notification de départ.
    -- Oublier les références sans toucher au nouveau personnage du moteur.
    deplacerAttentes(route, compte)
    retirer(avant, false)
    retirer(presences[uid], false)
    local v = { route = route, uid = uid, compte = compte, jeton = jeton }
    presences[uid], contacts[route] = v, v
    return uid
end

function J.route(uid)
    local v = presences[uid]
    if v and J.uid(v.route) == uid and presences[uid] == v then return v.route end
    return nil
end

-- Confronter une fiche serveur à la visite encore détenue par le cœur.
-- Pendant une coupure, cette comparaison permet uniquement de clore la
-- vie déjà ouverte. Elle ne donne aucun droit de livraison.
function J.correspond(uid, visite)
    local v = presences[uid]
    return v ~= nil and type(visite) == 'table' and v.compte == visite.compte
        and v.uid == visite.uid and v.jeton == visite.jeton
end

function J.garde(uid)
    local v = presences[uid]
    if not v then return function() return false end end
    local jeton = v.jeton
    return function()
        if presences[uid] ~= v or v.jeton ~= jeton then return false end
        local compte, actuel, id = GfRoles.compteDe(v.route)
        return compte == v.compte and actuel == jeton and id == uid
    end
end

-- Un constat de position ou de dégât peut survivre au seul renouvellement
-- du registre. Une reconnexion du même compte crée une autre présence.
function J.continuite(uid)
    local v = presences[uid]
    return function()
        return v ~= nil and presences[uid] == v and J.route(uid) == v.route
    end
end

AddEventHandler('playerDropped', function()
    local route = tonumber(source)
    if not route then return end
    local v = contacts[route]
    local compte, demande = attenteDe(route)
    if not reaffectations[route] then
        if demande then attentes[compte] = nil end
        return retirer(v, true)
    end
    -- Après réattribution, identifier au tick suivant la visite encore
    -- présente, y compris si le registre n'a pas terminé son ouverture.
    local token = v and v.jeton
    SetTimeout(0, function()
        local gone = GfVisites.disconnected(route)
        if demande and attentes[compte] == demande and (gone or compteMoteur(route) ~= compte) then
            attentes[compte] = nil
        end
        if v and contacts[route] == v and v.jeton == token and (gone or J.route(v.uid) ~= route) then retirer(v, true) end
        if not contacts[route] and not attenteDe(route) then reaffectations[route] = nil end
    end)
end)

AddEventHandler('onResourceStop', function(nom)
    if nom ~= 'gf_db' then return end
    for _, v in pairs(presences) do
        v.reprise, reaffectations[v.route] = true, true
    end
end)

-- Cette notification est réservée au redémarrage du registre sans départ.
-- Une nouvelle connexion normale repart toujours d'un état vide.
AddEventHandler('gf_db:sessionRouverte', function(route, compte, jeton)
    local compteActuel, actuel, uid = GfRoles.compteDe(route)
    if not uid or compteActuel ~= compte or actuel ~= jeton then return end
    reaffectations[route] = true
    local v = contacts[route]
    if v and v.uid == uid and v.compte == compte then v.jeton, v.reprise = jeton, nil end
    local demande = attentes[compte]
    if not demande or demande.route ~= route then return end
    SetTimeout(0, function()
        if attentes[compte] ~= demande then return end
        attentes[compte] = nil
        local id, visite, numero = GfRoles.compteDe(route)
        if id == compte and visite == jeton and numero == uid then demande.suite(route) end
    end)
end)

_G.GfJoueurs = J
