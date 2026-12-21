AddEventHandler('gf_menu:carteNative', function(active)
    if active and GFLobbyClient.etat() then SetNuiFocus(false, false) end
end)

RegisterNetEvent('gf_lobby:matchPrompt', function(data)
    for _, m in ipairs(data.maps or {}) do
        if m.center then
            local c = m.center
            local code = GetNameOfZone(c.x, c.y, c.z)
            local label = GetLabelText(code)
            m.district = label ~= 'NULL' and label or code
        end
    end
    SendNUIMessage({ type = 'matchPrompt', data = data })
end)

RegisterNUICallback('acceptMatch', function(data, cb)
    if type(data) ~= 'table' or type(data.token) ~= 'number' then return cb({ok=false}) end
    TriggerServerEvent('gf_lobby:acceptMatch', data.token)
    cb({ok=true})
end)
