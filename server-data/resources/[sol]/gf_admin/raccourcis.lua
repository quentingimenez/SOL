local service, vol, noms = false, false, false
local surPlace = false
local origine, pilote, opacite
local vitesses, cran = { 4, 12, 25, 45, 70 }, 3
-- Un identifiant réseau peut être réutilisé. La réponse ne met à jour
-- que les personnages présents sans interruption depuis la demande.
local acteurs, prochain, numero, demande = {}, 0, 0, nil
RegisterNetEvent('gf_admin:identites', function(ids, sequence)
    if tonumber(source) ~= 65535 or not noms or not demande or sequence ~= demande.numero
        or type(ids) ~= 'table' or GetGameTimer() >= demande.date + 2000 then return end
    for cle, acteur in pairs(demande.personnages) do
        acteur.profil, acteur.expire = ids[cle], demande.date + 4000
    end
    demande = nil
end)
local touches = {}
local actions = { vol = true, noms = true, sortie = true }
local function valide(k)
    return type(k) == 'number' and k % 1 == 0 and
        (k == 0 or (k >= 65 and k <= 90) or (k >= 48 and k <= 57)
        or (k >= 112 and k <= 123 and k ~= 121 and k ~= 119))
end
for action in pairs(actions) do
    local k = GetResourceKvpInt('staff_' .. action)
    touches[action] = valide(k) and k or 0
end

local dui, texture, cases, rappel
local parUid, libre
local function etat()
    if not noms and dui then
        DestroyDui(dui)
        dui, texture, cases = nil, nil, nil
        parUid, libre = nil, nil
    end
    if not noms then acteurs, demande = {}, nil end
    SendNUIMessage({ type = 'raccourcis', touches = touches, vol = vol, noms = noms })
end

local function atterrir()
    if not vol then return end
    vol = false
    local ped = pilote
    if not DoesEntityExist(ped) then return end
    if ped == PlayerPedId() and not surPlace and TerrassePrete then
        local p = GetEntityCoords(ped)
        local ok, z = GetGroundZFor_3dCoord(p.x, p.y, 1553.0, false)
        if ok and math.abs(z - 1550) < 0.2 and p.x*p.x+p.y*p.y < 35*35 then
            SetEntityCoordsNoOffset(ped,p.x,p.y,z+1.05,false,false,false)
        else
            SetEntityCoordsNoOffset(ped,origine.x,origine.y,origine.z,false,false,false)
        end
    end
    SetEntityAlpha(ped, opacite, false)
    SetEntityCollision(ped, true, true)
    FreezeEntityPosition(ped, false)
    origine = nil
end

local function basculer(action)
    if not service or not (surPlace or TerrassePrete) then return end
    if action == 'vol' then
        if vol then atterrir() else
            local ped = PlayerPedId()
            if IsPedInAnyVehicle(ped, false) or IsEntityDead(ped) then return end
            pilote, opacite = ped, GetEntityAlpha(ped)
            SetEntityAlpha(ped, 153, false)
            origine = GetEntityCoords(ped)
            FreezeEntityPosition(ped, true)
            SetEntityCollision(ped, false, false)
            vol = true
            TriggerEvent('gf_admin:repriseVol')
        end
    elseif action == 'noms' then
        noms = not noms
        prochain = 0
    elseif action == 'sortie' then
        TriggerEvent('gf_admin:sortieRapide')
    end
    etat()
end

RegisterNUICallback('raccourcis', function(d, cb)
    if service and (surPlace or TerrassePrete) and type(d) == 'table' then
        if actions[d.action] and valide(d.touche) then
            for autre, k in pairs(touches) do
                if autre ~= d.action and k == d.touche and k ~= 0 then cb({ ok = false }) return end
            end
            touches[d.action] = d.touche
            SetResourceKvpInt('staff_' .. d.action, d.touche)
        elseif actions[d.action] and d.touche == nil then
            basculer(d.action)
        end
        etat()
    end
    cb({ ok = true })
end)

local controlesVol = {21,22,24,25,32,33,34,35,36,37,14,15}
local function axe(i,j)
    return (IsDisabledControlPressed(0,i) and 1 or 0) - (IsDisabledControlPressed(0,j) and 1 or 0)
end
local function mouvement()
    local ped = pilote
    local cam = GetGameplayCamRot(2)
    for _, key in ipairs(controlesVol) do DisableControlAction(0,key,true) end
    if IsDisabledControlJustPressed(0,15) then cran = math.min(#vitesses,cran+1) end
    if IsDisabledControlJustPressed(0,14) then cran = math.max(1,cran-1) end
    SetEntityHeading(ped, cam.z)
    local av, dr, haut = axe(32,33), axe(35,34), axe(22,36)
    local mobile = av ~= 0 or dr ~= 0 or haut ~= 0
    if surPlace and not mobile then return end
    local p = GetEntityCoords(ped)
    if mobile then
        local a, b = math.rad(cam.z), math.rad(cam.x)
        local sinA, cosA, cosB = math.sin(a), math.cos(a), math.cos(b)
        local avant = vector3(-sinA*cosB, cosA*cosB, math.sin(b))
        local droite = vector3(cosA, sinA, 0.0)
        local vitesse = vitesses[cran] * (IsDisabledControlPressed(0,21) and 3 or 1)
        local direction = avant*av + droite*dr + vector3(0,0,haut)
        p = p + direction * (math.min(GetFrameTime(),0.1)*vitesse/math.max(1,#direction))
    end
    if surPlace then
        SetEntityCoordsNoOffset(ped,p.x,p.y,p.z,true,true,false)
        return
    end
    -- Le périmètre et l'altitude de la terrasse ne concernent que son instance.
    local facteur = math.max(1, math.sqrt(p.x*p.x+p.y*p.y)/120)
    SetEntityCoordsNoOffset(ped,p.x/facteur,p.y/facteur,math.max(1550.7, math.min(1650.0,p.z)),true,true,false)
end

-- Une texture de 4 x 16 fiches. La projection reste dans la boucle du jeu.
local function etiquette(joueur,u,updates,refresh,now,releve)
    local ped = GetPlayerPed(joueur)
    if not DoesEntityExist(ped) or not NetworkGetEntityIsNetworked(ped) then return end
    local net = NetworkGetNetworkIdFromEntity(ped)
    if not net or net == 0 then return end
    local acteur = acteurs[ped]
    if not acteur or acteur.net ~= net then
        acteur = { net = net }
        acteurs[ped] = acteur
    end
    acteur.present = true
    if releve then releve[tostring(net)] = acteur end
    local profil = acteur.profil
    if not profil or now >= acteur.expire then return end
    local p = GetPedBoneCoords(ped,31086,0.0,0.0,0.0)
    local visible,x,y = GetScreenCoordFromWorldCoord(p.x,p.y,p.z+0.29)
    if not visible then return end
    local uid = profil.uid
    if not uid then return end
    local slot = parUid[uid]
    if not slot then
        -- La première case libre avance seulement à l'arrivée d'une fiche.
        -- Une fiche disparue libère sa place en fin d'image.
        while cases[libre] do libre=libre+1 end
        if libre>64 then return end
        slot, parUid[uid], libre = libre, libre, libre+1
    end
    local max = math.max(1,GetEntityMaxHealth(ped)-100)
    local pv = IsEntityDead(ped) and 0 or math.floor((GetEntityHealth(ped)-100)*100/max+0.5)
    pv = math.max(0,math.min(100,pv))
    local armure = GetPedArmour(ped)
    local old = cases[slot]
    if refresh or not old or old.nom~=profil.nom or old.avatar~=profil.avatar
        or old.vie~=pv or old.armure~=armure then
        local v = {slot=slot-1, nom=profil.nom, uid=uid, avatar=profil.avatar, vie=pv, armure=armure}
        updates[#updates+1] = v
        cases[slot]=v
    end
    cases[slot].visible=true
    -- Ne pas montrer la fiche précédente pendant la réaffectation.
    if not old then return end
    local a,b = ((slot-1)%4)/4, math.floor((slot-1)/4)/16
    DrawSpriteUv('sol_staff_tags','profils',x,y-0.032,0.256*u,0.064,a,b,a+0.25,b+0.0625,0.0,255,255,255,255)
end

local updates = {}
local function afficherNoms()
    local now = GetGameTimer()
    local releve = now >= prochain and {} or nil
    if not dui then
        cases, rappel, parUid, libre = {}, 0, {}, 1
        dui = CreateDui('https://cfx-nui-gf_admin/html/etiquettes.html',1536,1536)
    end
    if not IsDuiAvailable(dui) then return end
    if not texture then
        texture = CreateRuntimeTxd('sol_staff_tags')
        CreateRuntimeTextureFromDuiHandle(texture,'profils',GetDuiHandle(dui))
    end
    local refresh = now>=rappel
    if refresh then rappel=now+1000 end
    local moi, u = PlayerId(), 1/math.max(1,GetAspectRatio(false))
    etiquette(moi,u,updates,refresh,now,releve)
    for _, joueur in ipairs(GetActivePlayers()) do
        if joueur ~= moi then etiquette(joueur,u,updates,refresh,now,releve) end
    end
    for ped,acteur in pairs(acteurs) do
        if acteur.present then acteur.present = nil else acteurs[ped] = nil end
    end
    if releve then
        prochain, numero = now + 2000, numero % 2147483647 + 1
        demande = { numero = numero, date = now, personnages = releve }
        TriggerServerEvent('gf_admin:demandeIdentites', numero)
    end
    for i,v in pairs(cases) do
        if v.visible then
            v.visible=false
        else
            cases[i], parUid[v.uid] = nil, nil
            libre=math.min(i,libre)
        end
    end
    if #updates>0 then
        SendDuiMessage(dui,json.encode(updates))
        for i=1,#updates do updates[i]=nil end
    end
end

local function quitter()
    atterrir()
    service, noms, surPlace = false, false, false
    etat()
end
RegisterNetEvent('gf_admin:enService', function(actif, enPartie)
    if tonumber(source) ~= 65535 then return end
    if actif == false then quitter() return end
    service, surPlace = true, enPartie == true
end)
RegisterNetEvent('gf_core:modeChanged', quitter)
AddEventHandler('gf_admin:avantSpectate', function() atterrir() noms = false etat() end)
AddEventHandler('onResourceStop', function(nom)
    if nom == GetCurrentResourceName() then quitter() end
end)
CreateThread(function()
    while true do
        if vol and (not (surPlace or TerrassePrete) or pilote ~= PlayerPedId() or IsEntityDead(pilote)) then
            atterrir()
            etat()
        end
        if service and (surPlace or TerrassePrete) then
            if not IsNuiFocused() and not IsPauseMenuActive() and not NetworkIsInSpectatorMode() then
                for action,k in pairs(touches) do
                    if k ~= 0 and IsRawKeyPressed(k) then basculer(action) end
                end
                if vol then mouvement() end
            end
            if noms then afficherNoms() end
            Wait(0)
        else
            Wait(250)
        end
    end
end)
