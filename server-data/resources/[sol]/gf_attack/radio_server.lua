-- Canal imposé par l’équipe et l’instance. Les membres sont associés à leur
-- compte. Le second index sert à retrouver la visite d'un événement moteur.
local membres, contacts = {}, {}
local core = exports.gf_core

local function valide(m)
    if not m or membres[m.visite.compte] ~= m or contacts[m.route] ~= m then return false end
    local statut = GfParticipants.statut(m.route, m.visite)
    if statut ~= true then return statut end
    return core:GetMode(m.route) == 'attack' and core:GetTeam(m.route) == m.equipe
        and GetPlayerRoutingBucket(m.route) == m.bucket
end

-- Le registre peut être indisponible pendant une seule diffusion entre
-- deux contrôles. Couper alors le micro et garder la place pour l'écoute.
local function actualiser(m)
    local statut = valide(m)
    local changement = statut == false or (statut == nil) ~= (m.suspendu == true)
    m.suspendu = statut == nil
    if statut ~= true then m.demande, m.derniere, m.emission = nil, nil, nil end
    return statut, changement
end

local function diffuser(equipe, bucket)
    local ids, voix = {}, {}
    for _, m in pairs(membres) do
        if m.bucket == bucket and m.equipe == equipe and actualiser(m) then
            ids[#ids + 1] = m.route -- liste de routage demandée par Mumble
            if m.emission then voix[#voix + 1] = m.emission.profil end
        end
    end
    table.sort(voix, function(a, b)
        if a.debut == b.debut then return a.id < b.id end
        return a.debut > b.debut
    end)
    for _, id in ipairs(ids) do
        TriggerClientEvent('gf_attack:radioState', id, equipe, ids, voix)
    end
end

local function retirer(m)
    if contacts[m.route] == m then contacts[m.route] = nil end
    if membres[m.visite.compte] == m then membres[m.visite.compte] = nil end
end

local function affecter(src, equipe, bucket)
    local ancienne = contacts[src]
    local visite = equipe and Config.Teams[equipe] and GfAttackVisites.lire(src)
    if visite then
        bucket = bucket or Config.Bucket
        if ancienne and ancienne.visite.compte == visite.compte and ancienne.visite.jeton == visite.jeton
            and ancienne.equipe == equipe and ancienne.bucket == bucket then return end
    end
    if ancienne then retirer(ancienne) end
    if visite then
        local autre = membres[visite.compte]
        if autre then
            retirer(autre)
            if autre.equipe ~= equipe or autre.bucket ~= bucket then diffuser(autre.equipe, autre.bucket) end
        end
        local m = { visite = visite, route = src, equipe = equipe, bucket = bucket }
        membres[visite.compte], contacts[src] = m, m
    end
    if ancienne and (not visite or ancienne.equipe ~= equipe or ancienne.bucket ~= bucket) then
        diffuser(ancienne.equipe, ancienne.bucket)
    end
    if visite then
        diffuser(equipe, bucket)
    elseif ancienne and GfAttackVisites.presente(src, ancienne.visite) and GetPlayerName(src) then
        TriggerClientEvent('gf_attack:radioState', src, false)
    end
end

AddEventHandler('gf_attack:radioTeam', affecter)
AddEventHandler('playerDropped', function()
    local m = contacts[tonumber(source)]
    if not m then return end
    GfParticipants.depart(m.route, m.visite, function()
        if contacts[m.route] == m then affecter(m.route, nil) end
    end)
end)
AddEventHandler('onResourceStop', function(res)
    if res ~= 'gf_core' and res ~= 'gf_db' then return end
    -- Le registre peut ne plus répondre. Un arrêt général ne désigne
    -- personne et ne contient aucune information sur les équipes.
    if next(membres) then TriggerClientEvent('gf_attack:radioState', -1, false) end
    membres, contacts = {}, {}
end)

RegisterNetEvent('gf_attack:radio', function(on)
    local src = tonumber(source)
    local m = contacts[src]
    if type(on) ~= 'boolean' or not m then return end
    if not on then
        m.demande = nil
        if m.emission then
            m.emission = nil
            diffuser(m.equipe, m.bucket)
        end
        return
    end
    local now = GetGameTimer()
    if m.derniere and now - m.derniere < 150 then return end
    m.derniere = now
    if not valide(m) then return end
    if m.emission then
        m.emission.dernier = now
        return
    end
    local demande = {}
    m.demande = demande
    local ok, profil = pcall(function() return exports.gf_lobby:GetCfxProfile(src) end)
    if m.demande ~= demande or not valide(m) then return end
    m.demande = nil
    if not ok or type(profil) ~= 'table' then profil = {} end
    local nom = profil.pseudo
    if not nom or nom == '' then nom = m.visite.nom end
    m.emission = { dernier = now,
        profil = { id = m.visite.uid, route = src, name = nom, avatar = profil.avatar, debut = now } }
    diffuser(m.equipe, m.bucket)
end)

-- Les micros d'un canal peuvent expirer ensemble. Retirer également les
-- auditeurs qui ont quitté la visite, puis envoyer un seul état par canal.
CreateThread(function()
    while true do
        Wait(1000)
        local now, changes = GetGameTimer()
        for _, m in pairs(membres) do
            local expire = m.emission and now - m.emission.dernier >= 5000
            local statut, changement = actualiser(m)
            if statut == false then retirer(m) end
            if expire then m.emission = nil end
            if changement or expire then
                changes = changes or {}
                changes[m.bucket] = changes[m.bucket] or {}
                changes[m.bucket][m.equipe] = true
            end
        end
        if changes then
            for bucket, equipes in pairs(changes) do
                for equipe in pairs(equipes) do diffuser(equipe, bucket) end
            end
        end
    end
end)
