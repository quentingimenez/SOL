-- Un appel au casier peut suspendre une liste d'effets. Retenir la place
-- et la vie de chaque destinataire avant le premier appel. Une réouverture
-- de la même place peut relancer une lecture avec le nouveau jeton.
local V = GfAttackVisites
local core = exports.gf_core
local L = {}
V.livraisons = L

local function livraison(p, etape, effet, appliquer)
    local vie = p.vie
    local function valide()
        return p.partie.etape == etape and p.vie == vie and V.occupe(p)
    end
    local function agir()
        if not valide() then return end
        local v = p.visite
        local function actuelle()
            return p.visite == v and valide() and GfParticipants.presente(p.route, v)
        end
        -- Les rappels revérifient leur destinataire une fois prêts.
        if effet.type == 'spectateurDiffere' or effet.type == 'placementDiffere' or actuelle() then
            if appliquer(effet, p, actuelle) ~= false or not valide() then return end
        end
        if p.visite ~= v then return agir() end
        p.suite = p.suite or {}
        p.suite[#p.suite + 1] = agir
    end
    return agir
end

function L.executer(partie, effets, appliquer, victime, tueur)
    if not effets[1] then return end
    local transition
    for _, e in ipairs(effets) do
        if e.type == 'phase' or e.type == 'retourLobby' then
            transition = true
        elseif e.type == 'apparition' or e.type == 'spectateur' then
            local p = V.place(partie, e.uid)
            if p then
                p.vie, p.rappel, p.suite = {}, nil, nil
                p.placement = e.mode == 'place' and p.vie or nil
            end
        end
    end
    -- Un lancement direct se déroule sur le fil de la commande ou du
    -- rappel de la file. Le tic attend aussi l'ouverture du bilan.
    if transition then partie.etape = { envoi = true } end
    local etape, actions = partie.etape, {}
    for i, e in ipairs(effets) do
        if e.uid then
            local p = V.place(partie, e.uid)
            if p then actions[i] = livraison(p, etape, e, appliquer) end
        end
    end
    for i, e in ipairs(effets) do
        if partie.etape ~= etape then return end
        if actions[i] then actions[i]()
        elseif not e.uid then appliquer(e, nil, nil, victime, tueur) end
    end
    if transition then etape.envoi = nil end
end

function L.apparition(p, opts)
    p.placement, p.apparait = nil, true
    core:Spawn(p.route, opts)
    p.apparait = nil
end

function L.apparu(p)
    if not V.occupe(p) then return end
    p.rappel = nil
    if not p.apparait then p.vie, p.suite = {}, nil end
end

-- Le dernier choix achevé à temps est conservé d'une manche à l'autre.
-- Un ancien clic ne peut remplacer une sélection plus récente.
function L.choix(p, ids)
    if not V.active(p) or p.partie.etat.phase ~= 'select' then return end
    local etape, v, vie, demande = p.partie.etape, p.visite, p.vie, {}
    p.demande = demande
    local choix = core:ResolveSelection(p.route, ids)
    if p.demande == demande and p.visite == v and p.vie == vie
        and p.partie.etape == etape and V.active(p) then p.choix = choix end
end

function L.menu(p, actuelle)
    local armes = core:GetOwnedWeapons(p.route)
    if not actuelle() then return false end
    local selection = core:ResolveSelection(p.route, p.choix)
    if not actuelle() then return false end
    local restant = math.max(math.ceil((p.partie.etat.echeance - GetGameTimer()) / 1000), 1)
    TriggerClientEvent('gf_ui:loadout_open', p.route, {
        title = 'Choisis tes 2 armes', weapons = armes, selected = selection,
        count = core:GetSelectionSettings().count, seconds = restant,
    })
end

function L.armer(p, actuelle)
    local choix = core:ResolveSelection(p.route, p.choix)
    if not actuelle() then return false end
    core:GiveWeapons(p.route, choix, nil, actuelle)
    if not actuelle() then return false end
end

-- Bandages et kevlars appartiennent à cette participation uniquement.
function L.objets(p, action)
    if action == 'reset' then
        p.objets = { bandage = Config.StartBandages, kevlar = Config.StartKevlars }
    else
        p.objets = nil
    end
    p.utilisation = nil
    if GetPlayerName(p.route) then TriggerClientEvent('gf_attack:items', p.route, p.objets) end
end

function L.recompenser(p)
    local inv = p.objets
    if inv and p.partie.etat.vivants[p.visite.uid] and inv.kevlar < Config.MaxKevlars then
        inv.kevlar = math.min(Config.MaxKevlars, inv.kevlar + Config.KevlarPerKill)
        TriggerClientEvent('gf_attack:items', p.route, inv)
    end
end

function L.utiliser(p, item)
    local def = type(item) == 'string' and Config.Items[item] or nil
    if not def or not V.active(p) then return end
    local etat = p.partie.etat
    if not etat.vivants[p.visite.uid] or (etat.phase ~= 'place' and etat.phase ~= 'live') then return end
    local t = GetGameTimer()
    if p.utilisation and t < p.utilisation then return end
    local inv = p.objets
    if not inv or (inv[item] or 0) <= 0 then return end
    inv[item] = inv[item] - 1
    local duree = math.floor(def.duration * 1000)
    p.utilisation = t + duree
    TriggerClientEvent('gf_attack:applyItem', p.route, item)
    TriggerClientEvent('gf_attack:items', p.route, inv)
    TriggerEvent('gf:itemUsed', p.route, def.stat, def.amount, duree)
end
