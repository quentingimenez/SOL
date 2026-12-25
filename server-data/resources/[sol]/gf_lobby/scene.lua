-- Décisions de la scène du lobby : faut-il refaire la mise en place du
-- personnage local, faut-il réappliquer l'apparence d'un autre membre ?
-- Le serveur renvoie l'état complet à chaque changement (file, votes, joueurs
-- en ligne) : presque toujours, rien n'a bougé dans la scène.
--
-- Module pur (aucune native FiveM) : testé hors du jeu par
-- tests/lua/lobby_scene_test.lua. Les réponses des natives BOOL valent 1 ou
-- false en Lua FiveM : on teste leur vérité, jamais `== true`.

GFLobbyScene = {}

-- Écart de position accepté, en mètres : bien au-dessus des arrondis du jeu,
-- bien en dessous de la chute de 0,2 m mesurée quand le ped est dégelé.
GFLobbyScene.POSITION_TOLERANCE = 0.05
-- Écart d'angle accepté, en degrés : la page tourne le ped par degrés entiers.
GFLobbyScene.HEADING_TOLERANCE = 0.5

-- Vrai seulement si l'écart est connu et petit : une valeur illisible (NaN) fait
-- refaire la scène au lieu de passer pour correcte.
local function samePosition(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz) <= GFLobbyScene.POSITION_TOLERANCE
end

-- Idem pour deux angles, par le plus court chemin (359° et 0° : 1° d'écart).
local function sameHeading(a, b)
    return math.abs((a - b + 180.0) % 360.0 - 180.0) <= GFLobbyScene.HEADING_TOLERANCE
end

-- Raison de refaire la mise en place du personnage local, nil s'il n'y a rien à
-- refaire. Au moindre doute, on refait.
--   done   : dernière mise en place { ped, party, slot, count, appearance }, ou nil
--   wanted : scène voulue { party, slot, count, appearance, model, x, y, z, heading }
--   seen   : ce que le jeu montre { ped, model, visible, frozen, camera, x, y, z,
--            heading } ; seul `ped` est rempli si le ped n'existe pas
function GFLobbyScene.placeReason(done, wanted, seen)
    if not done then return 'first' end
    if seen.ped ~= done.ped then return 'ped' end
    if wanted.party ~= done.party then return 'party' end
    if wanted.slot ~= done.slot then return 'slot' end
    if wanted.count ~= done.count then return 'count' end
    if wanted.appearance ~= done.appearance then return 'appearance' end
    if not seen.visible then return 'hidden' end
    if not seen.frozen then return 'unfrozen' end
    -- Sans caméra, la scène n'est plus présentée (chien de garde).
    if not seen.camera then return 'camera' end
    if seen.model ~= wanted.model then return 'model' end
    if not samePosition(seen, wanted) then return 'position' end
    if not sameHeading(seen.heading, wanted.heading) then return 'heading' end
    return nil
end

-- L'apparence d'un membre est-elle à appliquer ? Oui si elle a changé, ou si son
-- ped ou son modèle n'est plus celui de la dernière fois.
--   done : { ped, model, key } de la dernière application réussie, ou nil
function GFLobbyScene.remoteChanged(done, ped, model, key)
    return done == nil or done.ped ~= ped or done.model ~= model or done.key ~= key
end

-- Trois places communes, puis la quatrième pour soi si l'on arrive après.
function GFLobbyScene.displaySlot(slot, count)
    return math.min(slot, 4), math.min(count, 4)
end

function GFLobbyScene.visible(slot, other)
    return other <= 3 or other == math.max(slot, 4)
end

-- Les adresses de transport servent uniquement au moteur. La page reçoit
-- une copie indépendante des membres avec leurs UID publics.
function GFLobbyScene.pourInterface(etat)
    if not etat or not etat.party or type(etat.party.members) ~= 'table' then return etat end
    local function copie(original)
        local resultat = {}
        for cle, valeur in pairs(original) do resultat[cle] = valeur end
        return resultat
    end
    local page = copie(etat)
    page.party = copie(etat.party)
    page.party.members = {}
    for i, membre in ipairs(etat.party.members) do
        if type(membre) == 'table' then
            local public = copie(membre)
            public.route = nil
            page.party.members[i] = public
        end
    end
    return page
end
