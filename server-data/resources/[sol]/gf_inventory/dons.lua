-- Dons d'armes. Chaque commande conserve son auteur et le destinataire
-- jusqu'à l'écriture. La preuve d'un don déjà confirmé survit à leur départ.
local core = exports.gf_core
local I = GFInventaireServeur
local visite, actuelle, parUid = I.visite, I.actuelle, I.parUid
local load, withInventory, actualiserCasier = I.charger, I.avecInventaire, I.actualiserCasier

local function adminData(src)
    local list = core:GetWeaponCatalog()
    local owned = {}
    for _, weapon in ipairs(core:GetOwnedWeapons(src)) do owned[weapon.id] = true end
    for _, weapon in ipairs(list) do weapon.owned = owned[weapon.id] == true end
    return list
end

-- origin : 'admin' (commande, catalogue admin), 'crate' (caisse de trèfles),
-- 'pass' (récompense du pass de combat, gf_pass) ou 'boutique' (pack payé en
-- coins, gf_stats/boutique.lua). Toute autre valeur devient 'admin'.
local ORIGINES = { admin = true, crate = true, pass = true, boutique = true }

local function grantWeapon(cible, weaponId, origin, present)
    local target = cible.src
    local function valide()
        if present ~= nil and present() ~= true then return false end
        return actuelle(target, cible)
    end
    if not valide() then return false, 'offline' end
    origin = ORIGINES[origin] and origin or 'admin'
    if type(weaponId) ~= 'string' or #weaponId < 1 or #weaponId > 48 then return false, 'unknown' end
    local chosen
    for _, weapon in ipairs(core:GetWeaponCatalog()) do
        if weapon.id == weaponId then chosen = weapon break end
    end
    if not chosen then return false, 'unknown' end
    if not valide() then return false, 'offline' end
    local entry = load(target)
    if not entry or not valide() then return false, 'unavailable' end
    local possede = core:OwnsWeapon(target, weaponId)
    if not valide() then return false, 'offline' end
    if possede then return true, 'already', chosen end
    local ajoutes = MySQL.update.await('INSERT IGNORE INTO gf_player_weapons (identifier, weapon_id, origin) VALUES (?, ?, ?)',
        { entry.id, weaponId, origin })
    if ajoutes == 0 then
        local ligne = MySQL.single.await('SELECT weapon_id FROM gf_player_weapons WHERE identifier = ? AND weapon_id = ?', { entry.id, weaponId })
        if not ligne or ligne.weapon_id ~= weaponId then return false, 'unavailable' end
    elseif ajoutes ~= 1 then
        return false, 'unavailable'
    end
    -- La ligne est écrite : la remise est acquise, même si le joueur est parti ou
    -- a changé d'identifiant pendant l'écriture. Seul le cache du joueur encore
    -- connecté avec cet identifiant est mis à jour. Une panne des coloris ne défait
    -- pas la remise : le rattrapage de load les complète au prochain chargement.
    if not pcall(actualiserCasier, entry.id, entry.uid, { weaponId }) then
        print('[gf_inventory] coloris non complétés après une remise')
    end
    return true, ajoutes == 1 and 'granted' or 'already', chosen
end

RegisterCommand('armes', function(src)
    if src == 0 then return print('[gf_inventory] La commande /armes s’utilise en jeu.') end
    local v = visite(src)
    if not v then return end
    local permis = core:Peut(src, 'don.arme')
    if not actuelle(src, v) then return end
    if not permis then return core:Notify(src, 'Réservé aux administrateurs.') end
    withInventory(src, function(entry)
        if not core:Peut(src, 'don.arme') or not actuelle(src, v) then return end
        local donnees = adminData(src)
        if actuelle(src, entry) then TriggerClientEvent('gf_inventory:openAdmin', src, donnees) end
    end)
end, false)

local function preparerTrace(src, action, cible)
    local ok, tracer = pcall(function()
        if GetResourceState('gf_admin') == 'started' then
            return exports.gf_admin:PreparerAction(src, action, cible)
        end
    end)
    return function(arme)
        if ok and tracer then pcall(tracer, 'arme=' .. arme) end
    end
end

RegisterNetEvent('gf_inventory:adminGive', function(weaponId)
    local src = source
    if type(weaponId) ~= 'string' or #weaponId > 48 then return end
    local v = visite(src)
    if not v or not core:Peut(src, 'don.arme') or not actuelle(src, v) then return end
    withInventory(src, function(entry)
        if not core:Peut(src, 'don.arme') or not actuelle(src, entry) then return end
        local tracer = preparerTrace(src, 'admin_give', src)
        local ok, status, chosen = grantWeapon(v, weaponId)
        if not ok or (status ~= 'granted' and status ~= 'already') then return end
        if status == 'granted' then tracer(weaponId) end
        if not actuelle(src, entry) then return end
        core:Notify(src, ('%s ajoutée à ton Casier.'):format(chosen.label))
        local donnees = adminData(src)
        if actuelle(src, entry) then TriggerClientEvent('gf_inventory:adminData', src, donnees) end
    end)
end)

-- Pas de contrôle admin ici : cet export serveur est appelé par des ressources de confiance.
exports('GiveWeaponToLocker', function(uid, weaponId, origin, present)
    local cible = parUid(uid)
    if not cible then return false, 'offline' end
    local ok, result, status = pcall(grantWeapon, cible, weaponId, origin, present)
    if not ok then
        print('[gf_inventory] erreur de remise d’arme')
        return false, 'error'
    end
    return result, status
end)

RegisterCommand('give', function(src, args)
    local auteurSession = src ~= 0 and visite(src)
    local uid = tonumber(args[1])
    local cibleSession = uid and parUid(uid)
    local function reply(msg)
        if src == 0 then print('[gf_inventory] ' .. msg) elseif actuelle(src, auteurSession) then core:Notify(src, msg) end
    end
    if src ~= 0 and not core:Peut(src, 'don.arme') then
        reply('Réservé aux administrateurs.')
        return
    end
    if src ~= 0 and not actuelle(src, auteurSession) then return end
    local weaponId = args[2] and args[2]:lower()
    if not uid or not weaponId then
        reply('Usage : give <UID joueur> <arme> (ex. give 12 carbine).')
        return
    end
    if cibleSession and not actuelle(cibleSession.src, cibleSession) then return end
    if not cibleSession then return reply(('Joueur %s introuvable.'):format(args[1])) end
    -- Nom lu avant la remise : la cible peut partir pendant l'écriture.
    local target = cibleSession.src
    local nom = GetPlayerName(target) or args[1]
    local tracer = preparerTrace(src, 'give', target)
    local function present() return src == 0 or actuelle(src, auteurSession) end
    local ok, _, status, chosen = pcall(grantWeapon, cibleSession, weaponId, 'admin', present)
    if not ok then
        print('[gf_inventory] erreur de remise d’arme')
        reply('Inventaire indisponible. Réessaie dans un instant.')
        return
    end
    if status == 'unknown' then
        reply(('Arme inconnue : %s (identifiant du catalogue, ex. carbine).'):format(weaponId))
        return
    end
    if status == 'offline' then
        reply(('Joueur %s introuvable.'):format(args[1]))
        return
    end
    if status == 'unavailable' then
        reply('Inventaire indisponible. Réessaie dans un instant.')
        return
    end
    if status == 'already' then
        reply(('%s possède déjà %s.'):format(nom, chosen.label))
        return
    end
    tracer(weaponId)
    reply(('%s ajoutée au Casier de %s.'):format(chosen.label, nom))
    if actuelle(target, cibleSession) then
        core:Notify(target, ('%s ajoutée à ton Casier par un administrateur.'):format(chosen.label))
    end
    if not actuelle(target, cibleSession) or (src ~= 0 and not actuelle(src, auteurSession)) then return end
    local auteur = src == 0 and 'console' or GetPlayerName(src)
    print(('[gf_inventory] %s a donné %s à %s'):format(auteur, weaponId, nom))
end, false)
