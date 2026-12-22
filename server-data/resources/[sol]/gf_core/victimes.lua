-- =============================================================================
--  gf_core - VICTIMES D'UN TIR (module serveur pur)
--  Liste les joueurs touchés par un `weaponDamageEvent`.
--
--  Forme attendue (documentation FiveM, non relue dans le code de FXServer ;
--  à confirmer en jeu) : `hitGlobalId` est la première entité touchée,
--  `hitGlobalIds` la liste de toutes. La liste vient du client du tireur : un
--  client modifié peut en mettre plusieurs, en double, ou des valeurs qui ne
--  sont pas des identifiants.
--
--  Les natives sont injectables (paramètre `natives`) : les tests les remplacent.
-- =============================================================================

Victimes = {}

-- Seules les références des natives sont stables. L'entité et son propriétaire
-- sont résolus à nouveau sur chaque impact.
local NATIVES = {
    entite = NetworkGetEntityFromNetworkId, existe = DoesEntityExist,
    type = GetEntityType, proprietaire = NetworkGetEntityOwner, ped = GetPlayerPed,
}

--- Joueur dont cette entité est le ped, ou nil. Second retour : true si l'entité
--- pourrait être un joueur que le serveur ne reconnaît pas (entité absente, ped sans
--- joueur) ; false pour un véhicule ou un objet, qui ne peuvent pas en être un.
local function joueurDe(netId, natives)
    local entite = natives.entite(netId)
    if not entite or entite == 0 or not natives.existe(entite) then return nil, true end
    if natives.type(entite) ~= 1 then return nil, false end
    local proprietaire = natives.proprietaire(entite)
    if proprietaire and proprietaire > 0 and natives.ped(proprietaire) == entite then return proprietaire, false end
    return nil, true
end

--- Joueurs touchés, sans doublon, dans l'ordre de l'événement ; le tireur, s'il
--- se touche lui-même, passe en premier (la cadence est comptée sur la dernière
--- victime, voir server.lua).
--- Deux identifiants différents ne donnent jamais le même joueur : joueurDe
--- exige que l'entité soit SON ped. Retirer les identifiants en double suffit.
---
--- La lecture s'arrête à la première anomalie, et `raison` la dit :
---  - 'identifiant-invalide' : une valeur qui n'est pas un entier (chaîne,
---    NaN, infini, fraction, table…), ou `hitGlobalIds` qui n'est pas une table.
---    Un flottant entier (1002.0) désigne 1002. Une valeur refusée pourrait
---    nommer un joueur : elle n'est jamais ignorée ;
---  - 'trop-de-victimes' : plus de `limite` entités différentes. La suite de la
---    liste est inconnue : l'appelant refuse l'événement entier.
--- Les valeurs absentes (nil) et 0 (aucune entité) sont ignorées.
--- @param data table données de weaponDamageEvent
--- @param limite integer
--- @param tireur integer
--- @param natives table|nil { entite, existe, type, proprietaire, ped } (natives FiveM par défaut)
--- @return integer[] victimes lues avant l'arrêt (toutes si raison vaut nil)
--- @return string|nil raison nil si la lecture est complète
--- @return integer entites entités différentes nommées par l'événement
--- @return boolean inconnue true si l'une d'elles pourrait être un joueur non reconnu
function Victimes.collecter(data, limite, tireur, natives)
    natives = natives or NATIVES
    local victimes, nombre, inconnue = {}, 0, false
    local premier, autres
    -- Examiner la cible principale puis la liste jusqu'au premier trou, comme
    -- ipairs. La liste reprend souvent pour seule valeur la cible principale.
    local netId, liste, i = data.hitGlobalId, data.hitGlobalIds, 0
    repeat
        if netId ~= nil and netId ~= 0 then
            local id = type(netId) == 'number' and math.tointeger(netId) or nil
            if not id then return victimes, 'identifiant-invalide', nombre, inconnue end
            if id ~= premier and not (autres and autres[id]) then
                if nombre >= limite then return victimes, 'trop-de-victimes', nombre, inconnue end
                if not premier then
                    premier = id
                else
                    autres = autres or {}
                    autres[id] = true
                end
                nombre = nombre + 1
                local joueur, doute = joueurDe(id, natives)
                inconnue = inconnue or doute
                if joueur and joueur == tireur then table.insert(victimes, 1, joueur)
                elseif joueur then victimes[#victimes + 1] = joueur end
            end
        end
        if i == 0 then
            if liste == nil then break end
            if type(liste) ~= 'table' then return victimes, 'identifiant-invalide', nombre, inconnue end
        end
        i = i + 1
        netId = liste[i]
    until netId == nil
    return victimes, nil, nombre, inconnue
end

--- Décision pour un tir, à partir des motifs de refus.
--- `raisons[victime]` : motif propre à la victime (mode, protege, equipe, regle-mode,
--- distance), ou nil si elle est permise. `raisonTir` : motif qui refuse le tir entier (tireur,
--- arme, dégât, cadence…), ou nil. Le tireur n'est jamais une victime permise : le
--- dégât ne lui est pas rendu.
--- Décision : 'laisser' (rien de refusé, l'événement reste tel quel) ; 'annuler'
--- (refus du tir, ou aucune victime permise autre que le tireur : tout est annulé, et
--- `raison` est le motif à journaliser) ; 'mixte' (l'événement est annulé, puis le
--- dégât est rendu aux seules `permises`). `refusees` : liste de { victime, raison },
--- dans l'ordre de l'événement.
--- @param victimes integer[]
--- @param tireur integer
--- @param raisons table
--- `raisonInconnue` : motif d'une cible non reconnue, refusée sans victime connue.
--- @param raisonTir string|nil
--- @param raisonInconnue string|nil
--- @return string decision
--- @return integer[] permises
--- @return table[] refusees
--- @return string|nil raison
function Victimes.trier(victimes, tireur, raisons, raisonTir, raisonInconnue)
    local permises, refusees = {}, {}
    for _, victime in ipairs(victimes) do
        local raison = raisons[victime]
        if raison then
            refusees[#refusees + 1] = { victime = victime, raison = raison }
        elseif victime ~= tireur then
            permises[#permises + 1] = victime
        end
    end
    if #victimes == 0 then return 'laisser', permises, refusees, nil end
    if raisonInconnue then refusees[#refusees + 1] = { raison = raisonInconnue } end
    if raisonTir then return 'annuler', permises, refusees, raisonTir end
    if #refusees == 0 then return 'laisser', permises, refusees, nil end
    if #permises == 0 then return 'annuler', permises, refusees, refusees[1].raison end
    return 'mixte', permises, refusees, nil
end

--- Dégât rendu à une victime permise d'un tir mêlé. Cas normal : `degatTir`
--- (weaponDamage) positif, pris en partie entière, rendu tel quel, borné au plafond de
--- l'arme ou, à défaut, à `degatMax` (une touche mortelle annonce 484 à 730 ; 200 =
--- vie et gilet pleins). Exception, si weaponDamage vaut 0 ou n'est pas valide
--- (absent, négatif, NaN, infini, texte) : `repliArme`, borné à `degatMax`. Le résultat
--- ne dépend ni du nombre de victimes ni de la victime : chacune prend au plus ce qu'un
--- tir simple lui donnerait.
--- @param degatTir any
--- @param repliArme integer
--- @param plafond integer|nil
--- @param degatMax integer
--- @return integer
function Victimes.montant(degatTir, repliArme, plafond, degatMax)
    if type(degatTir) == 'number' and degatTir > 0 and degatTir < math.huge then
        return math.max(1, math.min(math.floor(degatTir), plafond or degatMax, degatMax))
    end
    return math.max(1, math.min(math.floor(repliArme), degatMax))
end

-- Refus du tir écrits sur la console (au plus une ligne par minute et par joueur, voir
-- journaliserRefus). Les refus fréquents en jeu normal (mode, protege, equipe, regle-mode,
-- victime-inconnue) n'y sont jamais écrits : gf:hit les garde.
local REFUS_ECRITS = {
    ['arme-interdite'] = true, ['arme-invalide'] = true, ['arme-hors-loadout'] = true,
    ['degat-invalide'] = true, ['degat-plafond'] = true, cadence = true, distance = true,
    ['tireur-mort'] = true, ['loadout-inconnu'] = true, ['poing-degat'] = true, ['poing-cadence'] = true,
    ['identifiant-invalide'] = true, ['trop-de-victimes'] = true,
}

--- @param raison string|nil
--- @return boolean
function Victimes.refusJournalise(raison)
    return REFUS_ECRITS[raison] == true
end
