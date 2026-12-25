-- =============================================================================
--  gf_admin - SERVEUR
--  Seule source de vérité du panneau : droits et liste des joueurs sont lus
--  côté serveur. Aucune donnée d'identifiant (license, IP, Discord, nom) ne
--  transite dans les messages, les événements ou les journaux.
-- =============================================================================

local core = exports.gf_core
local DELAI_MS = 500
local Spectating = {} -- une vue par compte administrateur
local reference = GetGameTimer() % 2147483647

-- Texte libre : supprime contrôles et séparateurs, réduit les espaces, tronque.
-- Aucun identifiant ne doit passer par là (license, IP, Discord, steam...).
local function nettoyerTexte(texte, max)
    if type(texte) ~= 'string' then return '' end
    local propre = texte:gsub('%c', ' '):gsub('[;|\\`"]', '')
    propre = propre:gsub('%s+', ' '):gsub('^%s+', ''):gsub('%s+$', '')
    if max and #propre > max then propre = propre:sub(1, max) end
    return propre
end

local function reply(src, msg)
    if src == 0 then
        print('[gf_admin] ' .. msg)
    else
        core:Notify(src, msg)
    end
end

-- Droits : gf_core décide (Peut). Un refus ne produit RIEN d'autre que la
-- notification d'origine. `cible` (id) active la hiérarchie et l'auto-ciblage.
local estAdmin = GfDroitsAdmin.estAdmin

-- Fixer les deux visites avant le premier accès aux droits. Une adresse
-- réattribuée ne doit pas permettre de viser son nouvel occupant.
local function commande(src, args, action, usage, enJeu)
    local present, _, auteur = GfDroitsAdmin.garde(src)
    if not present() then return end
    local permanence = auteur.permanence
    local demande, initiale
    if action == 'spectate' then
        demande, initiale = {}, auteur.vue
        auteur.demandeVue = demande
        if not args[1] and initiale then return auteur end
    end
    local cible, joueur = GfDroitsAdmin.route(args[1])
    local nom = cible and GetPlayerName(cible)
    local function courante()
        return present() and (not joueur or joueur.presente())
            and (action ~= 'bring' or permanence == auteur.permanence)
            and (not demande or (auteur.demandeVue == demande and auteur.vue == initiale))
    end
    if not courante() then return end
    local permis = estAdmin(src, action)
    if not courante() then return end
    if not permis then core:Notify(src, 'Réservé aux administrateurs.') return end
    if enJeu and src == 0 then reply(src, 'Commande à utiliser en jeu.') return end
    if args[1] == nil then reply(src, usage) return end
    if not nom then
        reply(src, ('Joueur %s introuvable.'):format(tostring(args[1])))
        return
    end
    permis = estAdmin(src, action, cible)
    if not courante() then return end
    if not permis then reply(src, 'Tu ne peux pas agir sur ce joueur.') return end
    return auteur, joueur, nom, courante
end

local function joindreArgs(args, depart)
    local morceaux = {}
    for i = depart, #args do
        morceaux[#morceaux + 1] = tostring(args[i])
    end
    return table.concat(morceaux, ' ')
end

-- Voitures déclarées par gf_vehicles (dépôt et pack carspack), pour le don de
-- voiture du panneau : { { model, label, marque? }, ... }.
local voituresDeclarees = GfDroitsAdmin.voituresDeclarees

-- Le numéro de demande sert uniquement à rattacher la réponse au panneau.
local function envoyerPanneau(visite, numero, actif)
    local src = visite.route
    local demande = { instant = GetGameTimer(), actif = actif, permanence = visite.permanence }
    visite.panneauDemande = demande
    local function present()
        return visite.panneauDemande == demande and not demande.suivante
            and visite.permanence == demande.permanence and visite.presente()
    end

    -- Le contrôle des droits peut attendre la base. La réponse appartient
    -- toujours à la visite qui a ouvert le panneau.
    local okAdmin, admin = pcall(function() return core:Peut(src, 'panneau') end)
    if not okAdmin or admin ~= true or not present() then return end

    if not actif then
        local mode = core:GetMode(src)
        if mode and mode ~= 'staff' and present() then TriggerClientEvent('gf_admin:proposerService', src, numero) end
        return
    end

    local players = GfDroitsAdmin.joueurs()
    if not present() then return end
    local droits = GfDroitsAdmin.droitsDe(src, present)
    local okCatalogue, catalogue = pcall(function() return droits.donArme and core:GetWeaponCatalog() end)
    local weapons = okCatalogue and type(catalogue) == 'table' and catalogue or {}

    local vehicles = droits.donVoiture and voituresDeclarees() or {}
    if not present() or not core:Peut(src, 'panneau') or not present() or not Service.actif(src) then return end
    TriggerClientEvent('gf_admin:data', src, {
        players = players(), weapons = weapons, vehicles = vehicles, droits = droits,
    }, numero)
end

RegisterNetEvent('gf_admin:requestData', function(numero)
    if type(numero) ~= 'number' or numero % 1 ~= 0 or numero < 1 or numero > 2147483647 then return end
    local src = tonumber(source)
    if not src or src < 1 or not GetPlayerName(src) then return end
    local visite = GfVisites.commencer(src)
    if not visite or not visite.presente() then return end

    -- Deux envois espacés de 500 ms peuvent arriver plus près l'un de l'autre.
    -- Garder le dernier numéro avec au plus un rappel par visite et par service.
    local actif = Service.actif(src)
    local avant = visite.panneauDemande
    local ecart = avant and GetGameTimer() - avant.instant
    if avant and avant.actif == actif and avant.permanence == visite.permanence
        and ecart >= 0 and ecart < DELAI_MS then
        if not avant.suivante then
            SetTimeout(DELAI_MS - ecart, function()
                if visite.panneauDemande == avant and visite.permanence == avant.permanence
                    and visite.presente() and Service.actif(src) == actif then
                    envoyerPanneau(visite, avant.suivante, actif)
                end
            end)
        end
        avant.suivante = numero
        return
    end
    envoyerPanneau(visite, numero, actif)
end)

-- ------------------------------------------------------------------ Commandes
-- kick <uid> [raison...]
RegisterCommand('kick', function(src, args)
    local _, joueur, nom, courante = commande(src, args, 'kick',
        'Usage : kick <uid> [raison] (ex. kick 12 triche)')
    if not joueur then return end
    local cible = joueur.route
    if src ~= 0 and cible == src then
        reply(src, 'Tu ne peux pas t’expulser toi-même.')
        return
    end

    local raison = nettoyerTexte(joindreArgs(args, 2), 80)
    if raison == '' then raison = 'aucune raison' end
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'kick', cible, 'raison=' .. raison) end)
    end
    if not courante() then return end
    DropPlayer(cible, 'Expulsé par un administrateur : ' .. raison)
    reply(src, ('%s expulsé.'):format(nom))
end, false)

-- goto <uid> : déplace l'administrateur près de la cible (en jeu seulement).
RegisterCommand('goto', function(src, args)
    local _, joueur, nom = commande(src, args, 'goto',
        'Usage : goto <uid> (ex. goto 12)', true)
    if not joueur then return end
    local cible = joueur.route
    if cible == src then
        reply(src, 'Tu ne peux pas te téléporter toi-même.')
        return
    end
    if GetPlayerRoutingBucket(src) ~= GetPlayerRoutingBucket(cible) then
        reply(src, ('%s est dans un autre mode : utilise d’abord setmode.'):format(nom))
        return
    end

    local coords = GetEntityCoords(GetPlayerPed(cible))
    TriggerEvent('gf:teleported', src) -- gf_audit : déplacement voulu
    TriggerClientEvent('gf_admin:teleport', src, {
        x = coords.x + 1.5, y = coords.y, z = coords.z,
    })
    reply(src, ('Téléporté près de %s.'):format(nom))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'goto', cible, nil) end)
    end
end, false)

-- bring <uid> : amène la cible près de l'administrateur (en jeu seulement).
RegisterCommand('bring', function(src, args)
    local _, joueur, nom, courante = commande(src, args, 'bring',
        'Usage : bring <uid> (ex. bring 12)', true)
    if not joueur then return end
    local cible = joueur.route
    if cible == src then
        reply(src, 'Tu ne peux pas te ramener toi-même.')
        return
    end
    if Service.actif(src) and core:GetMode(src) == 'staff' and core:GetMode(cible) ~= 'staff' then
        local convoque = Service.convoquer(src, cible)
        if not courante() then return end
        if convoque then
            reply(src, nom .. ' rejoint la zone staff.')
            core:Notify(cible, 'Tu as été convoqué dans la zone staff. /lobby pour revenir.')
            pcall(function() exports.gf_admin:LogAction(src, 'bring', cible, nil) end)
        else
            reply(src, 'Le joueur doit être à l’accueil, hors file. Utilise LOBBY si nécessaire.')
        end
        return
    end
    if GetPlayerRoutingBucket(src) ~= GetPlayerRoutingBucket(cible) then
        reply(src, ('%s est dans un autre mode : utilise d’abord setmode.'):format(nom))
        return
    end

    local coords = GetEntityCoords(GetPlayerPed(src))
    TriggerEvent('gf:teleported', cible) -- gf_audit : déplacement voulu
    TriggerClientEvent('gf_admin:teleport', cible, {
        x = coords.x + 1.5, y = coords.y, z = coords.z,
    })
    core:Notify(cible, 'Un administrateur t’a téléporté.')
    reply(src, ('%s téléporté près de toi.'):format(nom))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'bring', cible, nil) end)
    end
end, false)

-- heal <uid> : soin accordé, tracé par gf_audit avant le signalement client.
RegisterCommand('heal', function(src, args)
    local _, joueur, nom = commande(src, args, 'soin',
        'Usage : heal <uid> (ex. heal 12)')
    if not joueur then return end
    local cible = joueur.route
    TriggerEvent('gf:healGranted', cible)
    TriggerClientEvent('gf_admin:heal', cible)
    core:Notify(cible, 'Un administrateur t’a soigné.')
    reply(src, ('%s soigné.'):format(nom))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'heal', cible, nil) end)
    end
end, false)

-- freeze <uid> : bascule le gel côté cible.
RegisterCommand('freeze', function(src, args)
    local _, joueur, nom = commande(src, args, 'freeze',
        'Usage : freeze <uid> (ex. freeze 12)')
    if not joueur then return end
    local cible = joueur.route
    local nouvelEtat = not joueur.gele
    joueur.gele = nouvelEtat
    core:Freeze(cible, nouvelEtat)
    if nouvelEtat then
        core:Notify(cible, 'Un administrateur t’a gelé.')
        reply(src, ('%s gelé.'):format(nom))
    else
        core:Notify(cible, 'Un administrateur t’a dégelé.')
        reply(src, ('%s dégelé.'):format(nom))
    end
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'freeze', cible, nouvelEtat and 'etat=gele' or 'etat=degele') end)
    end
end, false)

-- announce <texte...> : annonce globale, sans identifiant dans le texte.
RegisterCommand('announce', function(src, args)
    local present = GfDroitsAdmin.garde(src)
    if not present() then return end
    if not estAdmin(src, 'annonce') then
        if present() then core:Notify(src, 'Réservé aux administrateurs.') end
        return
    end

    if not present() then return end
    local usage = 'Usage : announce <texte> (ex. announce Redémarrage dans 5 minutes)'
    local texte = nettoyerTexte(joindreArgs(args, 1))
    if texte == '' or #texte > 120 then
        reply(src, usage)
        return
    end

    TriggerClientEvent('gf_ui:announce', -1, {
        title = 'ANNONCE', subtitle = texte, duration = 8000,
    })
    reply(src, 'Annonce envoyée.')

    local auteur = 'console'
    if src ~= 0 then auteur = GetPlayerName(src) or 'Joueur' end
    print(('[gf_admin] Annonce de %s : %s'):format(auteur, texte))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'announce', nil, 'texte=' .. texte) end)
    end
end, false)

-- Une fin locale ou une position tardive ne s'applique qu'à sa propre vue.
local function retirer(etat)
    local admin = etat.admin
    if Spectating[admin.compte] == etat then Spectating[admin.compte] = nil end
    if admin.vue == etat then admin.vue, admin.quitterVue = nil, nil end
    local suivis = etat.joueur.suivis
    if suivis then suivis[etat] = nil end
end

local function stop(etat, message, silencieux, dejaFermee, reprise)
    if not etat or etat.admin.vue ~= etat then return end
    local admin = reprise or etat.admin
    if not admin.presente() then return end
    local src = admin.route
    retirer(etat)
    if not etat.modeQuitte then SetPlayerRoutingBucket(src, etat.bucket) end
    TriggerEvent('gf:spectating', src, false)
    if not dejaFermee then TriggerClientEvent('gf_admin:spectateStop', src, etat.reference) end
    if not silencieux and GetPlayerName(src) ~= nil then reply(src, message or 'Vue arrêtée.') end
end

local function quitter(id)
    local admin = GfVisites.contact(id)
    if not admin then return end
    admin.demandeVue = nil
    stop(admin.vue, nil, true)
end
AddEventHandler('gf:modeLeft', function(id)
    local v = GfVisites.contact(id)
    if v then v.gele = nil end
    quitter(id)
    -- Si la présence est inconnue, le prochain mode choisira le monde
    -- avant que la vue puisse être fermée. Ne plus le remplacer ensuite.
    if v and v.vue then v.vue.modeQuitte = true end
end)
AddEventHandler('gf:spawned', function(id)
    local v = GfVisites.contact(id)
    if v then v.gele = nil end
end)
AddEventHandler('gf_admin:roleRetire', quitter)

-- L'UID est public. Seul l'objet réseau courant désigne le personnage
-- à charger. Une réapparition peut donner un autre objet au même joueur.
local function position(joueur, numero)
    local ped = GetPlayerPed(tostring(joueur.route))
    if not ped or ped == 0 then return end
    local reseau = NetworkGetNetworkIdFromEntity(ped)
    if not reseau or reseau <= 0 then return end
    local coords = GetEntityCoords(ped)
    return { reference = numero, reseau = reseau, x = coords.x, y = coords.y, z = coords.z }
end

RegisterCommand('spectate', function(src, args)
    local admin, joueur, nom = commande(src, args, 'spectate',
        'Usage : spectate <uid> (ex. spectate 12) ; spectate seul pour arrêter.', true)
    if not admin then return end
    if not joueur or (admin.vue and admin.vue.joueur == joueur) then stop(admin.vue) return end
    if joueur == admin then reply(src, "Tu ne peux pas te regarder toi-même.") return end
    reference = reference % 2147483647 + 1
    local debut = position(joueur, reference)
    if not debut then reply(src, 'Personnage indisponible pour le moment.') return end
    stop(admin.vue, nil, true)
    local cible = joueur.route
    local bucket = GetPlayerRoutingBucket(src)
    if GetPlayerRoutingBucket(cible) ~= bucket then
        SetPlayerRoutingBucket(src, GetPlayerRoutingBucket(cible))
    end
    local etat = { admin = admin, joueur = joueur, bucket = bucket, reference = reference }
    Spectating[admin.compte], admin.vue = etat, etat
    admin.quitterVue = function() retirer(etat) end
    joueur.suivis = joueur.suivis or {}
    joueur.suivis[etat] = true
    joueur.suivie = function()
        for suivi in pairs(joueur.suivis) do
            stop(suivi, 'Le joueur a quitté le serveur : vue arrêtée.')
        end
    end
    TriggerEvent('gf:spectating', src, true)
    debut.target, debut.name = joueur.uid, nom
    TriggerClientEvent('gf_admin:spectateStart', src, debut)
    reply(src, ('Vue de %s. Tape spectate pour arrêter.'):format(nom))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'spectate', cible, nil) end)
    end
end, false)

-- Si le registre est déjà arrêté, ne pas restaurer un monde à l'aveugle.
-- La réouverture de la même connexion permet de terminer la restauration.
AddEventHandler('onResourceStop', function(nom)
    if nom ~= 'gf_db' and nom ~= 'gf_admin' then return end
    for _, etat in pairs(Spectating) do stop(etat, nil, true) end
end)
function GfDroitsAdmin.fermerVue(v)
    local etat = Spectating[v.compte]
    if etat and etat.admin.route == v.route and etat.admin.uid == v.uid then
        stop(etat, nil, true, false, v)
    end
end

-- Le client ne réémet pas sa fin. Si le registre est momentanément absent,
-- la vue garde sa demande jusqu'au prochain contrôle de la même visite.
local function fermerEnAttente(etat)
    if etat.modeQuitte then stop(etat, nil, true) return true end
    if not etat.finDemandee then return false end
    local v, maintenant = etat.admin, GetGameTimer()
    if v.vue ~= etat then return true end
    local ecart = v.finVue and maintenant - v.finVue
    if ecart and ecart >= 0 and ecart < DELAI_MS then
        if not etat.finDifferee then
            etat.finDifferee = true
            SetTimeout(DELAI_MS - ecart, function() fermerEnAttente(etat) end)
        end
        return false
    end
    if v.presente() then
        v.finVue = maintenant
        stop(etat, nil, true, true)
    end
    return true
end

local function suivre(etat)
    local admin, joueur = etat.admin, etat.joueur
    local src, cible = admin.route, joueur.route
    if not GetPlayerName(src) then retirer(etat) return end
    if not admin.presente() then
        local v = GfVisites.lire(src)
        if v and v ~= admin then retirer(etat) end
        return
    end
    if fermerEnAttente(etat) then return end
    if not GetPlayerName(cible) or not joueur.presente() then
        stop(etat, 'Le joueur a quitté le serveur : vue arrêtée.')
        return
    end
    local permis = estAdmin(src, 'spectate', cible, true)
    if admin.vue ~= etat or not admin.presente() then return end
    if fermerEnAttente(etat) then return end
    if not permis or not joueur.presente() then
        stop(etat, 'Autorisation retirée : vue arrêtée.')
        return
    end
    local point = position(joueur, etat.reference)
    if not point then return end
    if GetPlayerRoutingBucket(cible) ~= GetPlayerRoutingBucket(src) then
        SetPlayerRoutingBucket(src, GetPlayerRoutingBucket(cible))
    end
    TriggerClientEvent('gf_admin:spectatePos', src, point)
end

CreateThread(function()
    while true do
        local enCours = {}
        for _, etat in pairs(Spectating) do enCours[#enCours + 1] = etat end
        for _, etat in ipairs(enCours) do
            if etat.admin.vue == etat then suivre(etat) end
        end
        Wait(1000)
    end
end)

RegisterNetEvent('gf_admin:spectateEnded', function(numero, ...)
    if select('#', ...) > 0 or type(numero) ~= 'number' then return end
    local v = GfVisites.contact(tonumber(source))
    local etat = v and v.vue
    if not etat or etat.reference ~= numero then return end
    etat.finDemandee = true
    fermerEnAttente(etat)
end)
