local core = exports.gf_core
local estAdmin = GfDroitsAdmin.estAdmin
local voituresDeclarees = GfDroitsAdmin.voituresDeclarees

-- ------------------------------------------------------------------ Don d'arme
-- Bouton DONNER ARME du panneau : événement serveur (la commande `give` tapée
-- côté client n'arrivait pas toujours) et résultat renvoyé au panneau. Le
-- casier (gf_inventory) débloque l'arme et tous les coloris de sa famille.
local MESSAGES_DON = {
    already = '%s possède déjà %s (tous les coloris).',
    offline = 'Joueur introuvable.',
    unknown = 'Arme inconnue.',
    unavailable = 'Inventaire indisponible. Réessaie dans un instant.',
}

RegisterNetEvent('gf_admin:give', function(cible, arme)
    local src = tonumber(source)
    local present = GfDroitsAdmin.garde(src)
    if not present() then return end
    local uid = tonumber(cible)
    local visite
    cible, visite = GfDroitsAdmin.route(uid)
    if not present() or not estAdmin(src, 'don.arme') or not present() then return end
    local function repondre(ok, message)
        if not present() then return end
        TriggerClientEvent('gf_admin:giveResult', src, { ok = ok, message = message })
    end
    local nom = cible and GetPlayerName(cible)
    if not nom then return repondre(false, MESSAGES_DON.offline) end
    local ciblePresente = visite.presente
    if not ciblePresente() then return repondre(false, MESSAGES_DON.offline) end
    local choisie
    local okCatalogue, catalogue = pcall(function() return core:GetWeaponCatalog() end)
    for _, item in ipairs(okCatalogue and type(catalogue) == 'table' and catalogue or {}) do
        if item.id == arme then choisie = item break end
    end
    if not choisie then return repondre(false, MESSAGES_DON.unknown) end
    if GetResourceState('gf_inventory') ~= 'started' then return repondre(false, MESSAGES_DON.unavailable) end
    if not present() or not ciblePresente() then return repondre(false, 'Joueur introuvable.') end
    local tracer = GfAudit.preparer(src, 'give', cible)
    if not present() or not ciblePresente() then return repondre(false, 'Joueur introuvable.') end
    local okDon, donne, statut = pcall(function()
        return exports.gf_inventory:GiveWeaponToLocker(uid, choisie.id, 'admin', present)
    end)
    if not okDon then statut = 'unavailable' end
    if okDon and donne and statut == 'granted' then
        repondre(true, ('%s ajoutée au casier de %s, avec tous ses coloris.'):format(choisie.label, nom))
        if ciblePresente() then core:Notify(cible, ('%s ajoutée à ton casier par un administrateur.'):format(choisie.label)) end
        tracer('arme=' .. choisie.id)
        return
    end
    repondre(false, (MESSAGES_DON[statut] or MESSAGES_DON.unavailable):format(nom, choisie.label))
end)

-- ------------------------------------------------------------------ Don de voiture
-- Onglet OUTILS, « DONNER UNE VOITURE » : `cible` = UID public d'un joueur connecté, ou
-- 'moi' pour l'admin lui-même. La voiture va au garage du casier (gf_inventory).
local MESSAGES_VOITURE = {
    already = '%s possède déjà %s.',
    offline = 'Joueur introuvable.',
    unknown = 'Voiture inconnue.',
    unavailable = 'Garage indisponible. Réessaie dans un instant.',
}

RegisterNetEvent('gf_admin:giveVehicle', function(cible, modele)
    local src = tonumber(source)
    local present, auteurUid = GfDroitsAdmin.garde(src)
    if not present() then return end
    local uid = cible == 'moi' and auteurUid or tonumber(cible)
    local visite
    cible, visite = GfDroitsAdmin.route(uid)
    if not present() or not estAdmin(src, 'don.voiture') or not present() then return end
    local function repondre(ok, message)
        if not present() then return end
        TriggerClientEvent('gf_admin:vehicleResult', src, { ok = ok, message = message })
    end
    local nom = cible and GetPlayerName(cible)
    if not nom then return repondre(false, MESSAGES_VOITURE.offline) end
    local ciblePresente = visite.presente
    if not ciblePresente() then return repondre(false, MESSAGES_VOITURE.offline) end
    local choisie
    for _, v in ipairs(voituresDeclarees()) do
        if v.model == modele then choisie = v break end
    end
    if not choisie then return repondre(false, MESSAGES_VOITURE.unknown) end
    if GetResourceState('gf_inventory') ~= 'started' then return repondre(false, MESSAGES_VOITURE.unavailable) end
    if not present() or not ciblePresente() then return repondre(false, 'Joueur introuvable.') end
    local tracer = GfAudit.preparer(src, 'give_vehicle', cible)
    if not present() or not ciblePresente() then return repondre(false, 'Joueur introuvable.') end
    local okDon, donne, statut = pcall(function()
        return exports.gf_inventory:GiveVehicleToLocker(uid, choisie.model, 'admin', present)
    end)
    if not okDon then statut = 'unavailable' end
    if okDon and donne and statut == 'granted' then
        local qui = cible == src and 'ton garage' or ('au garage de %s'):format(nom)
        repondre(true, ('%s ajoutée %s.'):format(choisie.label, cible == src and ('à ' .. qui) or qui))
        if cible ~= src and ciblePresente() then
            core:Notify(cible, ('%s ajoutée à ton garage par un administrateur.'):format(choisie.label))
        end
        tracer('modele=' .. choisie.model)
        return
    end
    repondre(false, (MESSAGES_VOITURE[statut] or MESSAGES_VOITURE.unavailable):format(nom, choisie.label))
end)

-- ------------------------------------------------------------------ Trèfles
-- Section TRÈFLES du panneau : `cible` = UID public d'un joueur connecté, ou 'tous'
-- pour chaque joueur connecté. gf_stats crédite (et revalide le montant),
-- prévient chaque joueur ; le résultat revient au panneau.
local DON_TREFLES_MAX = 1000000

RegisterNetEvent('gf_admin:trefles', function(cible, montant)
    local src = tonumber(source)
    local present, _, auteur = GfDroitsAdmin.garde(src)
    if not auteur then return end
    local function repondre(ok, message)
        if not present() then return end
        TriggerClientEvent('gf_admin:trefleResult', src, { ok = ok, message = message })
    end
    local cibles, gardes, libelle, route = {}, {}
    if cible == 'tous' then
        local maintenant = GetGameTimer()
        if auteur.dernierDonGlobal and maintenant - auteur.dernierDonGlobal < 1000 then return end
        auteur.dernierDonGlobal = maintenant
        -- L'annuaire indexe les visites dès l'arrivée. N'interroger les
        -- identifiants de chacune qu'après confirmation du droit de don.
        for _, valeur in ipairs(GetPlayers()) do
            local contact = GfVisites.contact(tonumber(valeur))
            if contact then
                cibles[#cibles + 1] = contact.uid
                gardes[contact.uid] = contact.presente
            end
        end
    else
        route = GfDroitsAdmin.route(cible)
        libelle = route and GetPlayerName(route)
        if libelle then
            local garde, uid = GfDroitsAdmin.garde(route)
            if uid and uid == tonumber(cible) then cibles[1], gardes[uid] = uid, garde end
        end
    end
    if not present() or not estAdmin(src, 'don.trefles') or not present() then return end
    montant = math.tointeger(tonumber(montant) or 0) or 0
    if montant < 1 or montant > DON_TREFLES_MAX then
        return repondre(false, 'Montant invalide : de 1 à 1 000 000 trèfles.')
    end
    if #cibles == 0 or (route and not gardes[cibles[1]]()) then return repondre(false, 'Joueur introuvable.') end
    if GetResourceState('gf_stats') ~= 'started' then return repondre(false, 'Trèfles indisponibles.') end
    local tracer = GfAudit.preparer(src, 'trefles', route)
    if not present() then return end
    for i = #cibles, 1, -1 do
        if not gardes[cibles[i]]() then table.remove(cibles, i) end
    end
    if #cibles == 0 then return repondre(false, 'Joueur introuvable.') end
    local ok = pcall(function()
        exports.gf_stats:OffrirTrefles(cibles, montant, function(credites)
            credites = tonumber(credites) or 0
            if credites == 0 then return repondre(false, 'Aucun joueur crédité (base indisponible).') end
            if libelle then
                repondre(true, ('%d 🍀 trèfles offerts à %s.'):format(montant, libelle))
            else
                repondre(true, ('%d 🍀 trèfles offerts à %d joueurs.'):format(montant, credites))
            end
            tracer(('montant=%d cibles=%s'):format(montant, libelle and '1' or tostring(credites)))
        end)
    end)
    if not ok then repondre(false, 'Trèfles indisponibles.') end
end)
