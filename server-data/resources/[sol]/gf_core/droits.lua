-- =============================================================================
--  gf_core - DROITS (module pur, Lua 5.4, aucune native FiveM)
--  Point de vérité unique : rôle -> actions. Un rôle a les droits des rôles
--  inférieurs. Le fondateur n'est jamais stocké : gf_core le reconnaît à l'ACE
--  (Config.AdminAce) et lui donne le rôle 'fondateur'. Une action absente de
--  Droits.MINIMUM, ou un rôle inconnu, est toujours refusé (défaut = refus).
--  Chargé par fxmanifest dans gf_core, et par dofile dans tests/lua/.
-- =============================================================================

Droits = {}

-- Rang de chaque rôle. Un rôle inconnu n'a pas de rang.
Droits.RANG = { joueur = 0, helper = 1, moderateur = 2, admin = 3, fondateur = 4 }

-- Rôle minimum pour chaque action. Voir docs/adr/0018-roles-et-bannissements.md.
Droits.MINIMUM = {
    panneau = 'helper',
    ['bans.voir'] = 'helper',
    ['journal.voir'] = 'helper',
    avertir = 'moderateur',
    kick = 'moderateur',
    ban = 'moderateur',
    unban = 'moderateur',
    ['unban.tout'] = 'admin',
    spectate = 'moderateur',
    screen = 'moderateur',
    ['goto'] = 'moderateur',
    bring = 'moderateur',
    freeze = 'moderateur',
    mp = 'moderateur',
    partie = 'fondateur',
    resetchar = 'admin',
    ['don.arme'] = 'fondateur',
    ['don.voiture'] = 'fondateur',
    ['don.trefles'] = 'fondateur',
    ['don.coins'] = 'fondateur',
    role = 'fondateur',
    ['journal.effacer'] = 'fondateur',
    annonce = 'fondateur',
    soin = 'fondateur',
    setmode = 'fondateur',
    setteam = 'fondateur',
    ['maps.editer'] = 'fondateur',
    photos = 'fondateur',
    killcams = 'fondateur', -- vidéos de l'écran des joueurs
    ['vehicule.custom'] = 'fondateur',
}

-- Actions qui visent un autre joueur : hiérarchie stricte et pas de soi-même.
Droits.CIBLES = {
    avertir = true, kick = true, ban = true, spectate = true, screen = true, ['goto'] = true,
    bring = true, freeze = true, mp = true, resetchar = true, soin = true,
    setmode = true, setteam = true,
}

-- Actions ciblant un joueur que le rôle peut viser sur lui-même (outils de test).
Droits.SOI_AUTORISE = { setmode = true, setteam = true, soin = true, resetchar = true, freeze = true }

-- Actions sans condition de rang sur un autre joueur : un modérateur écrit à un
-- collègue ou le rejoint. Le soi-même reste refusé pour elles.
Droits.SANS_RANG = { mp = true, ['goto'] = true }

-- Rôles qui peuvent être écrits en base. 'fondateur' n'y est jamais écrit.
local ROLES_EN_BASE = { helper = true, moderateur = true, admin = true }

local LIBELLES = {
    joueur = 'Joueur', helper = 'Helper', moderateur = 'Modérateur',
    admin = 'Admin', fondateur = 'Fondateur',
}

local function rang(role)
    if type(role) ~= 'string' then return nil end
    return Droits.RANG[role]
end

--- Vrai si le rôle peut être stocké en base (helper, moderateur ou admin).
function Droits.roleValide(role)
    return type(role) == 'string' and ROLES_EN_BASE[role] == true
end

--- Vrai si le rôle a le droit d'exécuter l'action.
function Droits.autorise(role, action)
    local r = rang(role)
    local minimum = type(action) == 'string' and Droits.MINIMUM[action] or nil
    local rangMinimum = minimum and rang(minimum) or nil
    if r == nil or rangMinimum == nil then return false end
    return r >= rangMinimum
end

--- Vrai si l'acteur peut agir sur la cible : rang strictement supérieur.
function Droits.peutAgirSur(acteur, cible)
    local ra, rc = rang(acteur), rang(cible)
    if ra == nil or rc == nil then return false end
    return ra > rc
end

--- Vrai si l'acteur peut lever un ban posé par un auteur de rôle `auteur`.
--- Admin et fondateur : tous les bans. Modérateur : seulement ceux posés par
--- un modérateur. Les autres rôles ne lèvent rien.
function Droits.peutDebannir(acteur, auteur)
    if rang(auteur) == nil then return false end
    if Droits.autorise(acteur, 'unban.tout') then return true end
    return acteur == 'moderateur' and auteur == 'moderateur' and Droits.autorise(acteur, 'unban')
end

--- Vrai si l'action vise un autre joueur (hiérarchie et auto-ciblage refusés).
function Droits.estCible(action)
    return type(action) == 'string' and Droits.CIBLES[action] == true
end

--- Vrai si le rôle peut viser la cible pour cette action (hors contrôle du droit
--- lui-même). Action non ciblante : pas de restriction ici.
function Droits.peutCibler(action, roleActeur, roleCible, estSoi)
    if not Droits.estCible(action) then return true end
    if estSoi then return Droits.SOI_AUTORISE[action] == true end
    if action == 'screen' and roleActeur == 'fondateur' and roleCible == 'fondateur' then return true end
    if Droits.SANS_RANG[action] then return true end
    return Droits.peutAgirSur(roleActeur, roleCible)
end

--- Libellé affiché au joueur. Un rôle inconnu s'affiche comme un joueur.
function Droits.libelle(role)
    return LIBELLES[role] or 'Joueur'
end
