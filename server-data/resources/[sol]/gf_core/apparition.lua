-- =============================================================================
--  gf_core - APPARITION RATÉE (module serveur pur, aucune native FiveM)
--
--  Un vrai client ne demande un rejeu que s'il n'a JAMAIS traité d'apparition
--  (gf_core/client.lua, hasSpawned). Le serveur juge avec ses seules données :
--    * le personnage a été vu une fois près du point ordonné : plus de rejeu
--      jusqu'à la déconnexion, quoi que le client fasse ensuite ;
--    * sinon, un seul rejeu par connexion, avec l'état actuel du joueur.
--
--  Suivi d'un joueur : suivis[uid] = { ordre, vue, rejouee }
-- =============================================================================

Apparition = {}

--- Retient le dernier ordre d'apparition, par copie : l'ordre du mode n'est
--- jamais modifié ici. `vue` et `rejouee` survivent aux réapparitions.
function Apparition.ordonner(suivis, uid, ordre)
    local suivi = suivis[uid] or {}
    suivis[uid] = suivi
    suivi.ordre = {}
    for cle, valeur in pairs(ordre) do suivi.ordre[cle] = valeur end
end

--- Met à jour l'ordre retenu quand le serveur change l'état du joueur (gel,
--- armes), pour ne pas rejouer celui d'une ancienne phase.
function Apparition.actualiser(suivis, uid, champs)
    local suivi = suivis[uid]
    if not suivi or not suivi.ordre then return end
    for cle, valeur in pairs(champs) do suivi.ordre[cle] = valeur end
end

--- Note que le serveur a vu le personnage à `distanceMax` mètres au plus du
--- point ordonné. `position` nil (pas de personnage) ou invalide : sans effet.
function Apparition.observer(suivis, uid, position, distanceMax)
    local suivi = suivis[uid]
    if not suivi or not suivi.ordre then return end
    local distance = Validation.distance(suivi.ordre, position)
    if distance and distance <= distanceMax then suivi.vue = true end
end

--- Ordre à rejouer, avec la protection actuelle, ou (nil, raison du refus).
--- Sans aucun ordre connu il n'y a rien à rejouer, et rien à refuser : nil.
function Apparition.rejeu(suivis, uid, protege)
    local suivi = suivis[uid]
    if not suivi or not suivi.ordre then return nil end
    if suivi.vue then return nil, 'personnage déjà apparu' end
    if suivi.rejouee then return nil, 'apparition déjà rejouée' end
    suivi.rejouee = true
    suivi.ordre.protected = protege
    return suivi.ordre
end
