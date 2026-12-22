-- Une équipe par fréquence dans l'instance d'Attaque. Le client ne choisit
-- ni sa fréquence, ni les destinataires, ni le pseudo affiché.
local membres, emissions, derniere = {}, {}, {}
local instances = {}
local core = exports.gf_core

local function valide(src, equipe)
    return Config.Teams[equipe] and core:GetMode(src) == 'attack'
        and core:GetTeam(src) == equipe and GetPlayerRoutingBucket(src) == instances[src]
end

local function diffuser(equipe, bucket)
    if not equipe then return end
    local ids, voix = {}, {}
    for id, canal in pairs(membres) do
        if instances[id] == bucket and canal == equipe and valide(id, equipe) then
            ids[#ids + 1] = id
            if emissions[id] then
                voix[#voix + 1] = emissions[id].profil
            end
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

local function affecter(src, equipe, bucket)
    bucket = equipe and (bucket or Config.Bucket) or nil
    local avant = instances[src]
    local ancienne = membres[src]
    if ancienne == equipe and avant == bucket then return end
    instances[src] = bucket
    membres[src], emissions[src], derniere[src] = equipe, nil, nil
    diffuser(ancienne, avant)
    diffuser(equipe, instances[src])
    if not equipe and GetPlayerName(src) then TriggerClientEvent('gf_attack:radioState', src, false) end
end

AddEventHandler('gf_attack:radioTeam', affecter)
AddEventHandler('playerDropped', function() affecter(source, nil) end)
AddEventHandler('onResourceStop', function(res)
    if res == 'gf_core' then instances = {} membres, emissions, derniere = {}, {}, {} end
end)

RegisterNetEvent('gf_attack:radio', function(on)
    local src = source
    local equipe = membres[src]
    if type(on) ~= 'boolean' or not equipe then return end
    if not on then
        if emissions[src] then
            emissions[src] = nil
            diffuser(equipe, instances[src])
        end
        return
    end
    local now = GetGameTimer()
    if derniere[src] and now - derniere[src] < 150 then return end
    derniere[src] = now
    if not valide(src, equipe) then return end
    if emissions[src] then
        emissions[src].dernier = now
    else
        local ok, profil = pcall(function() return exports.gf_lobby:GetCfxProfile(src) end)
        if not ok or type(profil) ~= 'table' then profil = {} end
        local nom = profil.pseudo
        if not nom or nom == '' then nom = GetPlayerName(src) or '?' end
        emissions[src] = { dernier = now, profil = { id = src, name = nom, avatar = profil.avatar, debut = now } }
        diffuser(equipe, instances[src])
    end
end)

-- Relâchement perdu ou client interrompu : ne pas laisser un micro fantôme.
CreateThread(function()
    while true do
        Wait(1000)
        local now = GetGameTimer()
        local changes
        for src, etat in pairs(emissions) do
            if now - etat.dernier >= 5000 or not valide(src, membres[src]) then
                emissions[src] = nil
                local bucket = instances[src]
                changes = changes or {}
                changes[bucket] = changes[bucket] or {}
                changes[bucket][membres[src]] = true
            end
        end
        -- Les micros d'un canal peuvent expirer ensemble. N'envoyer que l'état final.
        if changes then
            for bucket, equipes in pairs(changes) do
                for equipe in pairs(equipes) do diffuser(equipe, bucket) end
            end
        end
    end
end)
