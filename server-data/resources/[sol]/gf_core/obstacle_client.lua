-- Un relevé ponctuel à la mort, depuis le jeu de la victime. Aucun balayage
-- des autres joueurs. Le serveur traite ce relevé comme une indication.
AddEventHandler('baseevents:onPlayerKilled', function(id)
    if type(id) ~= 'number' or id <= 0 or id % 1 ~= 0 then return end
    local index = GetPlayerFromServerId(id)
    if index == -1 then return end
    local tireur, victime = GetPlayerPed(index), PlayerPedId()
    if tireur == victime or not DoesEntityExist(tireur) or not DoesEntityExist(victime) then return end
    local visible = HasEntityClearLosToEntity(tireur, victime, 17)
    if visible ~= false and visible ~= 0 then return end
    local reseau = NetworkGetNetworkIdFromEntity(tireur)
    if type(reseau) == 'number' and reseau > 0 and reseau <= 65535 and reseau % 1 == 0 then
        TriggerServerEvent('gf_audit:obstacle', reseau)
    end
end)
