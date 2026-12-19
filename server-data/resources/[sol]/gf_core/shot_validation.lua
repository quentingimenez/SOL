-- =============================================================================
--  gf_core - SHOT VALIDATION (module serveur pur)
--  Validation des tirs reçus via `weaponDamageEvent` : hachage des armes,
--  normalisation des identifiants, préparation des ensembles de loadout et
--  contrôle des dégâts (plafonds, cadence).
--
--  Aucune native FiveM ici : ce module ne lit jamais l'horloge et ne touche
--  qu'aux données qui lui sont fournies. L'appelant (server.lua) injecte
--  `touche.instant` (typiquement GetGameTimer()) et les règles de Config.
--  Cela permet de tester toutes ces règles avec un simple interpréteur Lua.
-- =============================================================================

ShotValidation = {}

local MASQUE_32 = 0xFFFFFFFF

--- Nombre fini, éventuellement entier ou flottant (NaN et infinis exclus).
--- @param valeur any
--- @return boolean
local function estNombreFini(valeur)
    return type(valeur) == 'number' and valeur == valeur and valeur ~= math.huge and valeur ~= -math.huge
end

--- Hache une chaîne avec l'algorithme Jenkins one-at-a-time utilisé par GTA.
--- La casse est ignorée (les majuscules ASCII sont minusculisées avant le
--- hachage) : 'WEAPON_PISTOL' et 'weapon_pistol' donnent le même hash.
--- Chaque étape est masquée sur 32 bits ; le résultat est un entier non signé
--- compris dans [0, 2^32 - 1].
--- @param nom string
--- @return integer hash non signé sur 32 bits
function ShotValidation.joaat(nom)
    if type(nom) ~= 'string' then return 0 end

    local hash = 0
    for i = 1, #nom do
        local octet = nom:byte(i)
        -- Minusculisation ASCII : 'A' (65) .. 'Z' (90) -> 'a' .. 'z'.
        if octet >= 65 and octet <= 90 then octet = octet + 32 end

        hash = (hash + octet) & MASQUE_32
        hash = (hash + (hash << 10)) & MASQUE_32
        hash = hash ~ (hash >> 6)
    end

    hash = (hash + (hash << 3)) & MASQUE_32
    hash = hash ~ (hash >> 11)
    hash = (hash + (hash << 15)) & MASQUE_32
    return hash
end

--- Convertit un hash d'arme (signé ou non) en entier non signé sur 32 bits.
--- Refuse nil, les chaînes, les booléens, les tables, les décimaux, NaN et
--- les infinis. Exemple : -1569615261 -> 2725352035 (WEAPON_UNARMED).
--- @param valeur any
--- @return integer|nil
function ShotValidation.normaliserHash(valeur)
    if not estNombreFini(valeur) then return nil end
    local entier = math.tointeger(valeur)
    if not entier then return nil end
    return entier & MASQUE_32
end

--- Construit un ensemble de hashes d'armes à partir d'une liste de noms.
--- Les entrées qui ne sont pas des chaînes sont ignorées, et une valeur qui
--- n'est pas une table donne une table vide.
--- @param noms table|nil
--- @return table ensemble [hash] = true
function ShotValidation.ensembleArmes(noms)
    local ensemble = {}
    if type(noms) ~= 'table' then return ensemble end

    for _, nom in pairs(noms) do
        if type(nom) == 'string' then
            ensemble[ShotValidation.joaat(nom)] = true
        end
    end
    return ensemble
end

-- Entrée d'un tireur, créée au besoin. nil quand `etat` n'est pas une table.
local function entree(etat, tireur)
    if type(etat) ~= 'table' then return nil end
    if type(etat[tireur]) ~= 'table' then etat[tireur] = {} end
    return etat[tireur]
end

--- Note la mort d'un tireur ; `oublier` l'efface à l'apparition suivante.
--- La première mort est gardée : se redéclarer mort ne prolonge pas la tolérance.
--- @param etat table|nil
--- @param tireur any
--- @param instant number horloge du serveur
function ShotValidation.marquerMort(etat, tireur, instant)
    if not estNombreFini(instant) then return end
    local connue = entree(etat, tireur)
    if connue and connue.mort == nil then connue.mort = instant end
end

--- Règles d'un tireur : les règles communes plus son loadout.
--- @param communes table
--- @param autorisees table|nil ensemble de hashes, nil si inconnu
--- @return table
function ShotValidation.reglesTireur(communes, autorisees)
    local regles = {}
    for cle, valeur in pairs(communes) do regles[cle] = valeur end
    regles.autorisees = autorisees
    return regles
end

-- Motif signalé sans refuser. Toute autre valeur, faute de frappe comprise, refuse.
local function enJournal(regles, motif)
    return type(regles.actions) == 'table' and regles.actions[motif] == 'journal'
end

-- Portée de mêlée adaptée de Warden (ADR 0023), limitée aux poings dans SOL.
local POINGS = ShotValidation.joaat('WEAPON_UNARMED')
local PORTEE_POINGS = 10.0

--- Distance entre le tireur et UNE victime : un même tir peut en toucher plusieurs.
--- `regles` = { distanceMax = mètres (nil = non contrôlée), actions }.
--- Retourne (refus, signal) : ('distance', nil), (nil, 'journal-distance') ou (nil, nil).
--- @param distance number|nil mètres ; inconnue ou invalide : pas de refus
--- @param regles table
--- @return string|nil, string|nil
function ShotValidation.verifierDistance(distance, regles, arme)
    if not estNombreFini(regles.distanceMax) or not estNombreFini(distance) then return nil, nil end
    local maximum = regles.distanceMax
    if ShotValidation.normaliserHash(arme) == POINGS then maximum = math.min(maximum, PORTEE_POINGS) end
    if distance <= maximum then return nil, nil end
    if enJournal(regles, 'distance') then return nil, 'journal-distance' end
    return 'distance', nil
end

--- Vérifie une touche d'arme.
---
--- `touche` = {
---   arme = data.weaponType,
---   degat = data.weaponDamage,
---   composant = data.hitComponent,
---   instant = data.damageTime ou GetGameTimer() fourni par l'appelant,
---   maintenant = horloge du serveur (tireur mort), nil = non contrôlé,
--- }
---
--- `regles` = {
---   autorisees = ensemble de hashes ou nil (loadout),
---   exigerLoadout = true pour refuser un loadout inconnu (nil),
---   toujoursAutorisees = ensemble de hashes (poings),
---   plafonds = { [hash] = { corps = n, tete = n } },
---   composantsTete = { [n] = true },
---   cadences = { [hash] = millisecondes },
---   toleranceMs = n,
---   toleranceMortMs = n, nil = un tireur mort n'est pas contrôlé,
---   actions = { [motif] = 'journal' } pour signaler sans refuser,
--- }
---
--- L'état `etat` est une table indexée par tireur, dont chaque entrée est
--- { arme, instant, armeLibre, instantLibre, mort }. Il n'est modifié que si la
--- touche est acceptée. Les armes toujours autorisées (« libres ») ont leur
--- propre mémoire : alterner tir et poing ne remet aucune cadence à zéro.
---
--- Retourne (ok, raison). Refus : 'arme-invalide', 'degat-invalide',
--- 'tireur-mort', 'loadout-inconnu', 'arme-hors-loadout', 'degat-plafond',
--- 'cadence', 'poing-degat' ou 'poing-cadence'.
--- Accepté : 'ok', ou 'journal-<motif>' quand le motif est en mode journal.
--- @param etat table
--- @param tireur any
--- @param touche table
--- @param regles table|nil
--- @return boolean, string
function ShotValidation.verifierTouche(etat, tireur, touche, regles)
    if type(touche) ~= 'table' then return false, 'arme-invalide' end

    local arme = ShotValidation.normaliserHash(touche.arme)
    if not arme then return false, 'arme-invalide' end

    local degat = touche.degat
    if not estNombreFini(degat) or degat < 0 then return false, 'degat-invalide' end

    regles = type(regles) == 'table' and regles or {}

    -- Seul le premier motif en mode journal est signalé.
    local signal = 'ok'
    local function refuse(motif)
        if not enJournal(regles, motif) then return true end
        if signal == 'ok' then signal = 'journal-' .. motif end
        return false
    end

    local precedent = type(etat) == 'table' and type(etat[tireur]) == 'table' and etat[tireur] or {}

    -- Tireur mort : un tir parti juste avant la mort peut arriver après elle.
    if estNombreFini(regles.toleranceMortMs) and estNombreFini(touche.maintenant) and precedent.mort
        and touche.maintenant - precedent.mort > regles.toleranceMortMs
        and refuse('tireur-mort') then
        return false, 'tireur-mort'
    end

    local libre = type(regles.toujoursAutorisees) == 'table' and regles.toujoursAutorisees[arme] or false

    -- Loadout inconnu (nil) : filtré seulement si la règle l'exige.
    if not libre and regles.autorisees == nil then
        if regles.exigerLoadout and refuse('loadout-inconnu') then return false, 'loadout-inconnu' end
    elseif not libre and (type(regles.autorisees) ~= 'table' or not regles.autorisees[arme]) then
        if refuse('arme-hors-loadout') then return false, 'arme-hors-loadout' end
    end

    -- Plafond de dégât : la tête utilise son propre plafond lorsqu'il est
    -- défini, et retombe sur le plafond corps sinon.
    if type(regles.plafonds) == 'table' then
        local plafondArme = regles.plafonds[arme]
        if type(plafondArme) == 'table' then
            local estTete = type(regles.composantsTete) == 'table'
                and regles.composantsTete[touche.composant] and true or false
            local maximum = estTete and plafondArme.tete or nil
            if maximum == nil then maximum = plafondArme.corps end

            local motif = libre and 'poing-degat' or 'degat-plafond'
            if estNombreFini(maximum) and degat > maximum and refuse(motif) then
                return false, motif
            end
        end
    end

    -- Cadence : on compare uniquement deux touches acceptées consécutives du
    -- même tireur avec la même arme. Un intervalle nul (plusieurs projectiles
    -- d'un même tir) est toléré, un intervalle négatif (désordre réseau) est
    -- accepté sans écraser l'état.
    local champArme = libre and 'armeLibre' or 'arme'
    local champInstant = libre and 'instantLibre' or 'instant'
    local tolerance = estNombreFini(regles.toleranceMs) and regles.toleranceMs or 0
    local instantValide = estNombreFini(touche.instant)
    local cadence = type(regles.cadences) == 'table' and regles.cadences[arme] or nil
    -- Aucune soustraction si un des deux instants n'est pas un nombre fini
    -- (champ réseau inattendu) : la touche est acceptée sans contrôle.
    if estNombreFini(cadence) and precedent[champArme] == arme
        and instantValide and estNombreFini(precedent[champInstant]) then
        local intervalle = touche.instant - precedent[champInstant]
        local motif = libre and 'poing-cadence' or 'cadence'
        if intervalle > 0 and intervalle < cadence - tolerance and refuse(motif) then
            return false, motif
        end
        -- Désordre réseau : on ne met pas à jour l'état.
        if intervalle < 0 then return true, signal end
    end

    -- On ne mémorise qu'un instant fini, sous peine de corrompre l'état pour
    -- les touches suivantes (et de lever une erreur sur la soustraction). Une
    -- arme libre sans cadence réglée n'a rien à mémoriser.
    if not instantValide or (libre and cadence == nil) then return true, signal end
    local memoire = entree(etat, tireur)
    if memoire then
        memoire[champArme], memoire[champInstant] = arme, touche.instant
    end
    return true, signal
end

--- Oublie un tireur : dernières touches et mort (apparition, changement de mode…).
--- Ne fait rien quand `etat` n'est pas une table.
--- @param etat table|nil
--- @param tireur any
function ShotValidation.oublier(etat, tireur)
    if type(etat) ~= 'table' then return end
    etat[tireur] = nil
end
