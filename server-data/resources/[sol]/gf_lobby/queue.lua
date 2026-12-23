-- =============================================================================
--  gf_lobby - FILE D'ATTENTE DES ESCOUADES (module pur)
--  Gère l'ordre d'arrivée des escouades en attente d'un match. Aucune native
--  FiveM, aucune horloge : l'ordre vient d'un compteur interne incrémenté à
--  chaque inscription. Le fichier peut être chargé dans un bac à sable : il
--  ne crée qu'un seul global, LobbyQueue.
-- =============================================================================

-- luacheck: globals LobbyQueue
LobbyQueue = {}

local Q = LobbyQueue

-- Crée une file vide. entries[partyId] = { mode = 'attack', order = n }.
function Q.new()
    return { entries = {}, seq = 0 }
end

-- Inscrit une escouade. Renvoie false si elle est déjà présente, sans toucher
-- à son ordre d'arrivée. Une réinscription après leave() prend un nouvel ordre.
function Q.join(q, partyId, mode)
    if not q or not q.entries or q.entries[partyId] then return false end
    q.seq = q.seq + 1
    q.entries[partyId] = { mode = mode or 'attack', order = q.seq }
    return true
end

-- Retire une escouade de la file. Renvoie false si elle n'y était pas.
function Q.leave(q, partyId)
    if not q or not q.entries or not q.entries[partyId] then return false end
    q.entries[partyId] = nil
    return true
end

-- Dit si une escouade est inscrite.
function Q.has(q, partyId)
    return q ~= nil and q.entries ~= nil and q.entries[partyId] ~= nil
end

-- Compare deux escouades pour le tri d'après leur ordre d'arrivée. En cas
-- d'égalité (ne devrait pas arriver), l'identifiant départage pour garder un
-- tri total et déterministe. Les ordres sont conservés à part, dans `orders`.
local function makeComparator(orders)
    return function(a, b)
        local oa, ob = orders[a.partyId], orders[b.partyId]
        if oa == ob then return a.partyId < b.partyId end
        return oa < ob
    end
end

-- Une escouade est prête si elle a au moins un membre, n'est pas en train de
-- lancer, et si tous ses membres sont éligibles.
local function isReady(party, isEligible)
    local members = party.members
    if type(members) ~= 'table' or #members < 1 or party.launching == true then return false end
    for _, src in ipairs(members) do
        if not isEligible(src) then return false end
    end
    return true
end

-- Liste des escouades prêtes, triées par ordre croissant. Chaque élément est
-- { partyId = id, members = { src... } } avec une copie des membres : ni
-- parties ni les listes de membres ne sont modifiées. Une escouade est prête
-- si elle existe, a au moins un membre, n'est pas en train de lancer, et si
-- tous ses membres sont éligibles. Une entrée dont l'escouade a disparu de
-- parties est retirée de la file.
function Q.ready(q, parties, isEligible, mode)
    local ready = {}

    if not q or not q.entries or type(parties) ~= 'table' then return ready end

    -- On collecte d'abord les entrées valides pour pouvoir purger les
    -- escouades disparues sans perturber le parcours.
    local stale = {}
    local orders = {}
    for partyId, entry in pairs(q.entries) do
        local party = parties[partyId]
        if type(party) ~= 'table' then
            stale[#stale + 1] = partyId
        else
            if (not mode or entry.mode == mode) and isReady(party, isEligible) then
                local copied = {}
                for i, src in ipairs(party.members) do copied[i] = src end
                ready[#ready + 1] = {
                    partyId = partyId,
                    members = copied,
                }
                orders[partyId] = entry.order
            end
        end
    end

    for _, partyId in ipairs(stale) do q.entries[partyId] = nil end

    table.sort(ready, makeComparator(orders))
    return ready
end

-- Nombre total de joueurs dans les escouades prêtes. Réutilise ready() pour
-- ne compter que celles qui sont réellement prêtes.
function Q.count(q, parties, isEligible)
    local total = 0
    for _, squad in ipairs(Q.ready(q, parties, isEligible)) do
        total = total + #squad.members
    end
    return total
end

-- Prend la première combinaison admissible dans l'ordre de la file.
-- En cas de blocage seulement, possible[i][n] dit si les groupes à partir
-- de i peuvent compléter une sélection de n personnes sans la scinder.
function Q.pick(readyList, min, max)
    if type(readyList) ~= 'table' then return nil end

    local chosen = {}
    local total = 0
    for _, squad in ipairs(readyList) do
        local size = #squad.members
        if total + size <= max then
            chosen[#chosen + 1] = squad
            total = total + size
        end
    end

    if total >= min then return chosen end
    local possible = { [#readyList + 1] = {} }
    for n = min, max do possible[#readyList + 1][n] = true end
    for i = #readyList, 1, -1 do
        local suite, taille = possible[i + 1], #readyList[i].members
        local ligne = {}
        for n = 0, max do ligne[n] = suite[n] or suite[n + taille] end
        possible[i] = ligne
    end
    if not possible[1][0] then return nil end
    chosen, total = {}, 0
    for i, squad in ipairs(readyList) do
        local n = total + #squad.members
        if possible[i + 1][n] then
            chosen[#chosen + 1], total = squad, n
        end
    end
    return chosen
end

-- Dépouille les votes de la carte. `votes` associe chaque `src` à l'identifiant
-- voté, `voters` liste les `src` dont le vote compte, et `choices` liste les
-- candidats { id, name }. Seuls les votes d'un `voters` portant sur un id
-- présent dans `choices` sont comptés. Renvoie `winnerId` (nil si aucun vote
-- valide) et `counts` ([id] = nombre). En cas d'égalité au maximum, les
-- candidats ex aequo sont pris dans l'ORDRE de `choices` (ordre stable) et le
-- gagnant est `candidates[aleatoire(#candidates)]` : `choices` fixe donc
-- l'ordre de référence du tirage. Sans `aleatoire`, le premier candidat gagne ;
-- un résultat hors bornes est ramené dans 1..#candidates. La fonction est pure :
-- ni `votes`, ni `voters`, ni `choices` ne sont modifiés, et elle n'appelle
-- aucune native FiveM ni horloge. Un argument nil ou mal formé donne un gagnant
-- nil et des comptes vides plutôt qu'une erreur.
function Q.tally(votes, voters, choices, aleatoire)
    local counts = {}

    if type(votes) ~= 'table' or type(voters) ~= 'table' or type(choices) ~= 'table' then
        return nil, counts
    end

    -- Liste des identifiants admissibles, dans l'ordre de `choices`, et les
    -- doublons d'id éventuels ne comptent qu'une seule fois comme candidat.
    local allowed = {}
    local candidates = {}
    for _, choice in ipairs(choices) do
        if type(choice) == 'table' then
            local id = choice.id
            if id ~= nil and not allowed[id] then
                allowed[id] = true
                candidates[#candidates + 1] = id
            end
        end
    end

    -- Un vote ne compte que si son src figure parmi les voters et si son id
    -- est un candidat connu. On ne touche qu'à `counts`, jamais aux entrées.
    for _, src in ipairs(voters) do
        local id = votes[src]
        if id ~= nil and allowed[id] then
            counts[id] = (counts[id] or 0) + 1
        end
    end

    -- Aucun vote valide : pas de gagnant.
    local best = 0
    for _, id in ipairs(candidates) do
        if (counts[id] or 0) > best then best = counts[id] end
    end
    if best == 0 then return nil, counts end

    -- Ex aequo au maximum : on tire parmi les candidats dans l'ordre de
    -- `choices`, en bornant le tirage à 1..#tied.
    local tied = {}
    for _, id in ipairs(candidates) do
        if (counts[id] or 0) == best then tied[#tied + 1] = id end
    end

    local index = 1
    if type(aleatoire) == 'function' then
        local drawn = aleatoire(#tied)
        if type(drawn) == 'number' and drawn == math.floor(drawn) then
            if drawn < 1 then
                index = 1
            elseif drawn > #tied then
                index = #tied
            else
                index = drawn
            end
        end
    end

    return tied[index], counts
end

-- Résumé de la file pour l'affichage, en un seul parcours, sans copie ni tri.
-- Renvoie le nombre de joueurs prêts, le nombre d'escouades prêtes et les voix
-- par carte. Votent les membres éligibles de toutes les escouades inscrites,
-- même si un coéquipier absent empêche l'escouade d'être prête.
function Q.summary(q, parties, isEligible, votes, choices, mode)
    local size, squads, voters = 0, 0, {}
    local other = {size=0, parties=0, maps={}, connues={}}
    for partyId, entry in pairs(q.entries) do
        local party = parties[partyId]
        if mode and entry.mode ~= mode then
            if type(party)=='table' and isReady(party,isEligible) then
                other.size=other.size+#party.members
                other.parties=other.parties+1
            end
        elseif type(party) == 'table' then
            if isReady(party, isEligible) then
                size = size + #party.members
                squads = squads + 1
            end
            for _, src in ipairs(party.members or {}) do
                if isEligible(src) then voters[#voters + 1] = src end
            end
        end
    end
    local _, counts = Q.tally(votes, voters, choices)
    return size, squads, counts, other
end
