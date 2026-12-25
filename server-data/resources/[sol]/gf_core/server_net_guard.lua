-- =============================================================================
--  gf_core - GARDE RÉSEAU CÔTÉ SERVEUR (SEC-06)
--  Annule les actions qu'un client envoie sur le personnage d'un AUTRE joueur
--  (armes, tâches, effets, tirs) et les entités réseau créées hors liste. Les
--  règles sont dans net_guard.lua, les réglages dans Config.NetGuard. Aucune
--  sanction ici. Chaque gestionnaire est écrit en clair : un test vérifie qu'il
--  ne disparaît pas (tests/test_depot.py).
-- =============================================================================

local Joueurs = _G.GfJoueurs
-- [uid][événement] = dernier refus écrit : GardeEtat limite le journal en débit.
local limites = {}
local debits = {}

local function refuser(src, evenement, detail)
    CancelEvent()
    local uid = Joueurs.uid(src)
    if not uid then return end
    local ecrire, ignores = GardeEtat.signalable(limites, uid, evenement, GetGameTimer(), Config.NetGuardLogIntervalMs)
    if not ecrire then return end
    TriggerEvent('gf:anomalie', {
        type = 'refus-reseau', src = src, evenement = evenement, motif = detail, ignores = ignores,
    })
    local suite = ignores > 0 and (' (%d autres non écrits)'):format(ignores) or ''
    print(('[gf_core] %s refusé pour %s (UID %s) : %s%s')
        :format(evenement, GetPlayerName(src) or '?', uid, detail, suite))
end

Joueurs.auRetrait(function(uid)
    GardeEtat.oublier(limites, uid)
    debits[uid] = nil
end)

-- ---------------------------------------------------------------- personnages
--- Type et propriétaire d'une entité réseau à partir de son identifiant (nil si absente).
local function entiteDe(id)
    local entite = NetworkGetEntityFromNetworkId(id)
    if not entite or entite == 0 or not DoesEntityExist(entite) then return nil end
    return { type = GetEntityType(entite), proprietaire = NetworkGetEntityOwner(entite) }
end

local function surPersonnage(evenement)
    return function(sender, data)
        if not Config.NetGuard[evenement] then return end
        local src = tonumber(sender)
        local uid = Joueurs.uid(src)
        if not uid then CancelEvent() return end
        if GardeReseau.debitDepasse(debits, uid, evenement, GetGameTimer()) then
            return refuser(src, evenement, 'débit dépassé')
        end
        local detail, cible = GardeReseau.refusePersonnage(evenement, data, src, entiteDe)
        if cible then detail = detail .. ', propriétaire UID ' .. GfRoles.uidAffiche(cible) end
        if detail then refuser(src, evenement, detail) end
    end
end

AddEventHandler('giveWeaponEvent', surPersonnage('giveWeaponEvent'))
AddEventHandler('removeWeaponEvent', surPersonnage('removeWeaponEvent'))
AddEventHandler('removeAllWeaponsEvent', surPersonnage('removeAllWeaponsEvent'))
AddEventHandler('clearPedTasksEvent', surPersonnage('clearPedTasksEvent'))
AddEventHandler('startProjectileEvent', surPersonnage('startProjectileEvent'))
AddEventHandler('ptFxEvent', surPersonnage('ptFxEvent'))
AddEventHandler('fireEvent', surPersonnage('fireEvent'))

-- ---------------------------------------------------------------- entités
local permis = {
    peds = ShotValidation.ensembleArmes(Config.NetGuardAllowed.peds),
    scripts = {},
}
for _, nom in ipairs(Config.NetGuardAllowed.objectScripts) do permis.scripts[nom] = true end

-- Le catalogue est relu de temps en temps : gf_vehicles peut redémarrer.
local catalogueLu
local function lireCatalogue()
    local maintenant = GetGameTimer()
    if catalogueLu and maintenant - catalogueLu < Config.NetGuardAllowed.vehiclesCacheMs then return end
    catalogueLu = maintenant
    permis.vehicules = GardeReseau.vehiculesPermis(GlobalState.gf_vehicle_versions, Config.NetGuardAllowed.vehicles)
end

AddEventHandler('entityCreating', function(entity)
    if not Config.NetGuard.entityCreating or not DoesEntityExist(entity) then return end
    local entite = { type = GetEntityType(entity) }
    if entite.type == 1 or entite.type == 2 then
        -- Absent pour un objet : le natif n'existe que pour ces deux types.
        entite.population = GetEntityPopulationType(entity)
        local joueur = entite.type == 1 and IsPedAPlayer(entity)
        entite.joueur = joueur == true or joueur == 1
    else
        entite.script = GetEntityScript(entity)
    end
    entite.modele = GetEntityModel(entity)
    lireCatalogue()
    local detail = GardeReseau.entiteRefusee(entite, permis)
    local categorie = GardeReseau.categorie(entite)
    if not detail and not categorie then return end
    local src = tonumber(NetworkGetEntityOwner(entity))
    if detail then return refuser(src, 'entityCreating', detail) end
    if not src or src <= 0 then return end
    local uid = Joueurs.uid(src)
    if not uid then CancelEvent() return end
    if GardeReseau.debitDepasse(debits, uid, categorie, GetGameTimer()) then
        refuser(src, 'entityCreating', 'débit dépassé : ' .. categorie)
    end
end)
