-- Chargé uniquement côté serveur. Un résultat appartient à la visite qui a
-- participé. Sa remise réseau éventuelle est une opération distincte.
GfParticipants = {}
local P = GfParticipants
-- Seule une admission ordinaire observée depuis le dernier démarrage
-- autorise le retrait immédiat. Les copies reçues par événement passent
-- toujours par la confirmation. Aucune marque n'est transmise avec la fiche.
local immediate = setmetatable({}, { __mode = 'k' })
AddEventHandler('onResourceStop', function(name)
    if name == 'gf_db' then immediate = setmetatable({}, { __mode = 'k' }) end
end)

local function visiteValide(jeton, uid)
    return type(jeton) == 'string' and #jeton > 0
        and type(uid) == 'number' and uid > 0 and uid <= 4294967295 and uid % 1 == 0
end

local function identite(compte, jeton, uid)
    return type(compte) == 'string' and #compte <= 64 and compte:match('^fivem:[1-9]%d*$') ~= nil
        and visiteValide(jeton, uid)
end

function P.valide(p)
    if type(p) ~= 'table' or not identite(p.compte, p.jeton, p.uid) or type(p.nom) ~= 'string' then return false end
    local taille = utf8.len(p.nom)
    return taille ~= nil and taille <= 64
end

local function readSession(src) return exports.gf_db:Session(src) end

local function session(src)
    if type(src) ~= 'number' or src <= 0 or GetResourceState('gf_db') ~= 'started' then return end
    local ok, id, jeton, uid, reaffectee = pcall(readSession, src)
    if ok and identite(id, jeton, uid) then return id, jeton, uid, reaffectee end
end

function P.capturer(src)
    local compte, jeton, uid, reaffectee = session(src)
    if not compte then return end
    local ok, nom = pcall(GetPlayerName, src)
    local taille = ok and type(nom) == 'string' and utf8.len(nom)
    if not taille then nom = '?'
    elseif taille > 64 then nom = nom:sub(1, utf8.offset(nom, 65) - 1) end
    local v = { compte = compte, jeton = jeton, uid = uid, nom = nom }
    if not reaffectee then immediate[v] = true end
    return v
end

local function meme(v, compte, jeton, uid)
    return v.compte == compte and v.jeton == jeton and v.uid == uid
end

-- Comme dans comptes.lua, un nom disparu au tick de confirmation
-- l'emporte sur des identifiants encore lisibles. Une erreur de lecture
-- ne démontre pas à elle seule une déconnexion.
function P.disconnected(src)
    local ok, name = pcall(GetPlayerName, src)
    return ok and not name
end

-- Le redémarrage de gf_db ne doit pas faire disparaître un fait de jeu
-- constaté sur un compte déjà admis. Cette vérification ne permet ni
-- d'admettre un compte ni de lui adresser une notification.
function P.titulaire(src)
    if P.disconnected(src) then return end
    local ok, ids = pcall(GetPlayerIdentifiers, src)
    if not ok or type(ids) ~= 'table' then return end
    local compte
    for _, id in ipairs(ids) do
        if type(id) == 'string' and id:sub(1, 6) == 'fivem:' then
            if (compte and id ~= compte) or #id > 64 or not id:match('^fivem:[1-9]%d*$') then return false end
            compte = id
        end
    end
    return compte
end

local function confirmerCompte(src, compte)
    local id = P.titulaire(src)
    if id ~= nil then return id == compte end
end

-- Un départ peut appartenir à l'occupant précédent. Dans ce cas, attendre
-- la confirmation de gf_db ou, pendant sa reprise, celle du moteur. Seul
-- l'appelant sait si la réservation capturée est encore la sienne.
function P.depart(src, v, retirer)
    if not v then return retirer() end
    if immediate[v] and GetResourceState('gf_db') == 'started' then
        local ok, _, _, _, reaffectee = pcall(readSession, src)
        if ok and not reaffectee then return retirer() end
    end
    SetTimeout(0, function()
        local actuel, cle, numero = session(src)
        if actuel then
            if meme(v, actuel, cle, numero) and not P.disconnected(src) then return end
        elseif confirmerCompte(src, v.compte) then
            return
        end
        retirer()
    end)
end

-- false = adresse réattribuée, nil = identité momentanément invérifiable.
function P.confirmer(src, visite, equipe)
    if not P.valide(visite) then return nil end
    local id, jeton, uid = session(src)
    if id then
        if not meme(visite, id, jeton, uid) then return false end
    else
        local confirme = confirmerCompte(src, visite.compte)
        if not confirme then return confirme end
    end
    return { compte = visite.compte, jeton = visite.jeton, uid = visite.uid, nom = visite.nom, equipe = equipe }
end

-- Un joueur peut revenir ailleurs avant le signal de départ de l'ancienne
-- adresse. Il faut à la fois la disparition du nom et une nouvelle visite
-- du même titulaire prouvée par l'annuaire. Une panne garde la place.
local function revenuAilleurs(src, visite)
    if GetResourceState('gf_db') ~= 'started' or not P.disconnected(src) then return false end
    local ok, route = pcall(function() return exports.gf_db:Route(visite.uid) end)
    if not ok or not route or route == src then return false end
    local compte, _, uid = session(route)
    return compte == visite.compte and uid == visite.uid
end

-- Seule une visite confirmée permet un envoi. Un remplacement certain
-- libère la place, une suspension de l'annuaire la conserve.
function P.statut(src, visite)
    if not P.valide(visite) then return nil end
    local compte, jeton, uid = session(src)
    if compte then return meme(visite, compte, jeton, uid) end
    local confirme = confirmerCompte(src, visite.compte)
    if confirme == false or (confirme == nil and revenuAilleurs(src, visite)) then return false end
    return nil
end

function P.presente(src, visite)
    -- Un envoi exige le jeton exact. Aucune recherche d'adresse de repli.
    if not P.valide(visite) then return false end
    local compte, jeton, uid = session(src)
    return compte ~= nil and meme(visite, compte, jeton, uid)
end

function P.route(p)
    if not P.valide(p) or GetResourceState('gf_db') ~= 'started' then return end
    local ok, src = pcall(function() return exports.gf_db:Route(p.uid) end)
    if ok and src and P.presente(src, p) then return src end
end

function P.tueur(data)
    local v, t = data.victim, data.killer
    if P.valide(v) and P.valide(t) and t.compte ~= v.compte and t.uid ~= v.uid then return t end
end

-- Une seule ligne par compte, même en cas de doublon dans un bilan.
-- Le pass conserve la taille du match en cas de fiche individuelle manquante.
function P.liste(entrees)
    local resultat, vus, manquants = {}, {}, {}
    if type(entrees) == 'table' then
        for _, p in ipairs(entrees) do
            if P.valide(p) then
                if not vus[p.compte] and not vus[p.uid] then
                    vus[p.compte], vus[p.uid] = true, true
                    resultat[#resultat + 1] = p
                end
            elseif type(p) == 'table' and p.compte == nil and visiteValide(p.jeton, p.uid) then
                manquants[p.uid] = true
            end
        end
    end
    local effectif = #resultat
    for uid in pairs(manquants) do
        if not vus[uid] then effectif = effectif + 1 end
    end
    return resultat, effectif
end

-- Les deux files livrent des listes d'adresses aux exports serveur.
-- Convertir une seule fois à l'entrée, sans accepter le préfixe d'une
-- liste trouée ni deux places pour un même titulaire.
local function complet(liste, plafond)
    if type(liste) ~= 'table' or #liste == 0 or #liste > plafond then return false end
    for i in pairs(liste) do
        if type(i) ~= 'number' or i < 1 or i > #liste or i % 1 ~= 0 then return false end
    end
    for i = 1, #liste do if liste[i] == nil then return false end end
    return true
end

function P.groupes(groupes, plafond)
    if not complet(groupes, plafond) then return end
    local resultat, places, comptes, nombre = {}, {}, {}, 0
    for i, groupe in ipairs(groupes) do
        if not complet(groupe, math.min(10, plafond - nombre)) then return end
        local membres = {}
        for j, route in ipairs(groupe) do
            if type(route) ~= 'number' or route <= 0 or route % 1 ~= 0 then return end
            local v = P.capturer(route)
            if not v or places[v.uid] or comptes[v.compte] then return end
            places[v.uid] = { visite = v, route = route }
            comptes[v.compte], membres[j] = true, v.uid
            nombre = nombre + 1
        end
        resultat[i] = membres
    end
    return resultat, places, nombre
end
