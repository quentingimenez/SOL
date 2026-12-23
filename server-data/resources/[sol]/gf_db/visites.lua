-- Registre local à la ressource serveur qui charge ce fichier.
-- Une visite peut porter l'état de travail du compte. Ne jamais la sérialiser
-- ni la transmettre au client. La route sert uniquement aux appels moteur.
GfVisites = {}
local V = GfVisites
local comptes, contacts, retraits = {}, {}, {}
local reaffectations = {}

-- Les ressources qui conservent des mesures par UID doivent aussi les
-- oublier lors d'une réattribution constatée avant le signal du moteur.
function V.auRetrait(action)
    retraits[#retraits + 1] = action
end

local function entier(n)
    return type(n) == 'number' and n > 0 and n <= 4294967295 and n % 1 == 0
end

-- Le contact sert au nettoyage d'un événement moteur, même après le départ.
-- Une action exige toujours lire() ou presente().
function V.contact(route)
    return contacts[route]
end

function V.oublier(route)
    local v = contacts[route]
    if not v then return end
    contacts[route] = nil
    if comptes[v.compte] == v then comptes[v.compte] = nil end
    for _, action in ipairs(retraits) do action(v) end
    return v
end

local function session(route) return exports.gf_db:Session(route) end
local function verifier(v) return exports.gf_db:MemeSession(v.route, v.compte, v.jeton) end

-- Pendant l'arrêt du registre, conserver uniquement la possibilité
-- de poursuivre une présence. Aucune action ne peut utiliser ce constat.
AddEventHandler('onResourceStop', function(nom)
    if nom ~= 'gf_db' then return end
    for _, v in pairs(comptes) do
        v.reprise, reaffectations[v.route] = true, true
    end
end)

local function enReprise(v)
    if not v.reprise then return false end
    local ok, ids = pcall(GetPlayerIdentifiers, v.route)
    if not ok or type(ids) ~= 'table' then return false end
    local trouve = false
    for _, id in ipairs(ids) do
        if type(id) == 'string' and id:sub(1, 6) == 'fivem:' then
            if id ~= v.compte then return false end
            trouve = true
        end
    end
    return trouve
end

-- Après une réattribution, le départ annoncé peut concerner l'ancien
-- occupant. Laisser au registre le temps de retirer la visite qui part.
function V.disconnected(route)
    local ok, name = pcall(GetPlayerName, route)
    return ok and not name
end

function V.depart(route)
    if not route then return end
    local v = contacts[route]
    if not v then
        reaffectations[route] = nil
        return
    end
    if not reaffectations[route] then return V.oublier(route) end
    SetTimeout(0, function()
        if contacts[route] ~= v then return end
        local ok, presente = pcall(verifier, v)
        if not ok then
            -- Une exception de l'export ne confirme pas le départ. Ce
            -- second contrôle ne sert qu'à conserver une visite existante.
            local lu, compte, cle, numero = pcall(session, route)
            presente = lu and compte == v.compte and cle == v.jeton and numero == v.uid
        end
        if contacts[route] ~= v then return end
        if not V.disconnected(route) and (presente or enReprise(v)) then return end
        reaffectations[route] = nil
        V.oublier(route)
    end)
end

local function lire(route, compteRepris, jetonRepris)
    if not entier(route) then return end
    local ok, compte, jeton, uid, reaffectee = pcall(session, route)
    if not ok or type(compte) ~= 'string' or #compte > 64 or not compte:match('^fivem:[1-9]%d*$')
        or type(jeton) ~= 'string' or jeton == '' or not entier(uid) then return end
    if compteRepris and (compteRepris ~= compte or jetonRepris ~= jeton) then return end
    if compteRepris or reaffectee then reaffectations[route] = true end
    local v = comptes[compte]
    if v and v.route == route and v.jeton == jeton and v.uid == uid then
        v.reprise = nil
        return v
    end
    local avant = compteRepris and v and v.route == route and v.uid == uid and v or nil
    if not avant then
        local occupant = contacts[route]
        if v then reaffectations[v.route] = true end
        if occupant then reaffectations[route] = true end
        if v then V.oublier(v.route) end
        if occupant and contacts[route] == occupant then V.oublier(route) end
        if v or occupant then
            -- Le retrait d'un responsable peut ramener ses invités au lobby
            -- et suspendre l'appel. Ne jamais écraser une visite ouverte entre-temps.
            local lu, actuel, cle, numero = pcall(session, route)
            if not lu or actuel ~= compte or cle ~= jeton or numero ~= uid then return end
            local autre = comptes[compte]
            if autre or contacts[route] then
                if autre and autre == contacts[route] and autre.jeton == jeton and autre.uid == uid then
                    return autre, nil, true
                end
                return
            end
        end
    end
    v = { compte = compte, jeton = jeton, uid = uid, route = route }
    comptes[compte], contacts[route] = v, v
    function v.presente()
        if comptes[compte] ~= v or contacts[route] ~= v then return false end
        local reussi, presente = pcall(verifier, v)
        return reussi and presente == true
    end
    return v, avant
end

function V.lire(route)
    return (lire(route))
end

-- Pendant le retrait, une lecture plus récente peut avoir ouvert la même
-- visite. On peut la consulter, mais plus y commencer l'action en attente.
function V.commencer(route)
    local v, _, depassee = lire(route)
    if not depassee then return v end
end

-- Seule l'annonce du registre peut prolonger les observations d'une
-- même visite. La nouvelle référence invalide les actions déjà en attente.
function V.rouvrir(route, compte, jeton)
    if compte and jeton then return lire(route, compte, jeton) end
end

function V.chercher(uid)
    if not entier(uid) then return end
    local ok, route = pcall(function() return exports.gf_db:Route(uid) end)
    if not ok then return end
    local v = V.lire(route)
    if v and v.uid == uid then return v end
end
