-- Cible temporaire Mumble, sans changer le canal du vocal de proximité.
local CIBLE = 17
local COMBAT_ROLL = 3 -- CTaskCombatRoll
local GESTE_RADIO = 1 | 16 | 32 -- boucle secondaire limitée au haut du corps
local canal, membres, volumes = nil, {}, {}
local appui, autorise, generation = false, false, 0
local objet, acteur
local sortieEnCours, apresRoulade = false, false
local clips = {}
for direction, angles in pairs({ fwd = { '00', '45', '-45', '90', '135' },
                                  bwd = { '135', '-135', '180', '-45', '-90' } }) do
    for phase = 1, 2 do
        for _, angle in ipairs(angles) do
            clips[#clips + 1] = ('combatroll_%s_p%d_%s'):format(direction, phase, angle)
        end
    end
end

-- Le raccourci reste efficace sur un appui bref, indépendamment du réseau.
local function finirRoulade(ped)
    if sortieEnCours then return end
    sortieEnCours = true
    local debut = GetGameTimer()
    CreateThread(function()
        while ped == PlayerPedId() and not IsEntityDead(ped) and not IsPedRagdoll(ped)
            and LocalPlayer.state.gf_mode == 'attack' and GetIsTaskActive(ped, COMBAT_ROLL) do
            -- Certains packs ne publient pas le clip natif. Demander alors
            -- une sortie normale à GTA, sans réinitialiser la position.
            if GetGameTimer() - debut >= 130 then
                ClearPedTasks(ped)
                break
            end
            for _, banque in ipairs({ 'move_strafe@roll', 'move_strafe@roll_fps' }) do
                for _, clip in ipairs(clips) do
                    if IsEntityPlayingAnim(ped, banque, clip, 3) then
                        SetEntityAnimSpeed(ped, banque, clip, 8.0)
                    end
                end
            end
            Wait(0)
        end
        sortieEnCours = false
    end)
end

local function armePrioritaire(ped)
    return IsPlayerFreeAiming(PlayerId()) or IsPedShooting(ped)
        or IsControlPressed(0, 25) or IsControlPressed(0, 24) or IsControlPressed(0, 257)
end
local dict, geste = 'cellphone@str', 'cellphone_call_listen_a'
local modele = joaat('prop_cs_hand_radio')

local function enlever()
    if objet and DoesEntityExist(objet) then DeleteEntity(objet) end
    if acteur and DoesEntityExist(acteur) then StopAnimTask(acteur, dict, geste, 3.0) end
    objet, acteur = nil, nil
end

local function animer(ticket)
    CreateThread(function()
        local limite = GetGameTimer() + 2500
        RequestAnimDict(dict)
        RequestModel(modele)
        while generation == ticket and GetGameTimer() < limite do
            local ped = PlayerPedId()
            -- La voix est déjà routée. Ne pas superposer le geste à la sortie de roulade.
            if HasAnimDictLoaded(dict) and HasModelLoaded(modele) and not GetIsTaskActive(ped, COMBAT_ROLL) then
                if IsEntityDead(ped) or IsPedRagdoll(ped) or armePrioritaire(ped) then break end
                local pos = GetEntityCoords(ped)
                objet = CreateObjectNoOffset(modele, pos.x, pos.y, pos.z, false, false, false)
                if objet ~= 0 then
                    SetEntityCollision(objet, false, false)
                    AttachEntityToEntity(objet, ped, GetPedBoneIndex(ped, 28422),
                        -0.01, -0.01, 0.02, 0.0, 0.0, 0.0, false, false, false, true, 2, true)
                end
                acteur = ped
                TaskPlayAnim(ped, dict, geste, 2.5, -2.5, -1, GESTE_RADIO, 1.0, false, false, false)
                break
            end
            Wait(0)
        end
        SetModelAsNoLongerNeeded(modele)
        RemoveAnimDict(dict)
    end)
end

local function arreter()
    if not appui then return end
    generation = generation + 1
    appui = false
    if autorise then
        MumbleSetVoiceTarget(0)
        MumbleClearVoiceTarget(CIBLE)
        autorise = false
    end
    enlever()
    TriggerServerEvent('gf_attack:radio', false)
end

local function ecouter(voix)
    local actifs = {}
    local moi = GetPlayerServerId(PlayerId())
    for _, v in ipairs(voix) do
        if v.id ~= moi then
            actifs[v.id] = true
            MumbleSetVolumeOverrideByServerId(v.id, 0.85)
        end
    end
    for id in pairs(volumes) do
        if not actifs[id] then MumbleSetVolumeOverrideByServerId(id, -1.0) end
    end
    volumes = actifs
    TriggerEvent('gf_ui:radio', { speakers = voix, self = moi, team = canal })
end

local function quitter()
    arreter()
    canal, membres = nil, {}
    ecouter({})
end

RegisterNetEvent('gf_attack:radioState', function(equipe, ids, voix)
    if not Config.Teams[equipe] then quitter() return end
    if equipe ~= canal then quitter() end
    canal, membres = equipe, ids
    local moi, emis = GetPlayerServerId(PlayerId()), false
    for _, v in ipairs(voix) do
        if v.id == moi then emis = true end
    end
    ecouter(voix)
    if not appui then return end
    if not emis then
        if autorise then arreter() end
        return
    end
    -- Conserver uniquement les coéquipiers, même hors de la portée OneSync.
    MumbleClearVoiceTargetPlayers(CIBLE)
    for _, id in ipairs(membres) do
        if id ~= moi then MumbleAddVoiceTargetPlayerByServerId(CIBLE, id) end
    end
    if not autorise then
        MumbleSetVoiceTarget(CIBLE)
        autorise = true
        -- Après une roulade, garder les deux mains sur l'arme pour cet appui.
        if not apresRoulade then animer(generation) end
    end
end)

local function disponible()
    return canal and LocalPlayer.state.gf_mode == 'attack' and MumbleIsConnected()
        and not IsPauseMenuActive() and not IsNuiFocused() and not IsEntityDead(PlayerPedId())
end

RegisterCommand('+gf_teamradio', function()
    if appui or not disponible() then return end
    local ped = PlayerPedId()
    apresRoulade = GetIsTaskActive(ped, COMBAT_ROLL)
    if apresRoulade then finirRoulade(ped) end
    appui = true
    generation = generation + 1
    local ticket = generation
    TriggerServerEvent('gf_attack:radio', true)
    CreateThread(function()
        local debut = GetGameTimer()
        local rappel = debut + 2000
        while ticket == generation and disponible() do
            -- Alt gauche commande aussi la roue des personnages de GTA.
            DisableControlAction(0, 19, true)
            local now = GetGameTimer()
            if not autorise and now - debut > 1500 then break end
            if autorise then
                for groupe = 0, 2 do SetControlNormal(groupe, 249, 1.0) end
                if now >= rappel then
                    TriggerServerEvent('gf_attack:radio', true)
                    rappel = now + 2000
                end
                if acteur and (acteur ~= PlayerPedId() or IsPedRagdoll(acteur) or armePrioritaire(acteur)) then enlever() end
            end
            Wait(0)
        end
        if ticket == generation then arreter() end
    end)
end, false)
RegisterCommand('-gf_teamradio', arreter, false)
RegisterKeyMapping('+gf_teamradio', 'SOL PVP : radio d’équipe (maintenir)', 'keyboard', 'LMENU')

RegisterNetEvent('gf_attack:clear', quitter)
RegisterNetEvent('gf_core:modeChanged', function(mode)
    if mode ~= 'attack' then quitter() end
end)
AddEventHandler('onClientResourceStop', function(res)
    if res == GetCurrentResourceName() or res == 'gf_core' then quitter() end
end)
