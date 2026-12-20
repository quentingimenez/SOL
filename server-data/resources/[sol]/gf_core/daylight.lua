-- Une seule horloge pour le lobby, les photos et tous les modes.
-- Réappliquer après une resynchronisation réseau, sans boucle par image.
CreateThread(function()
    while true do
        NetworkOverrideClockTime(12, 0, 0)
        Wait(1000)
    end
end)

AddEventHandler('onClientResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        NetworkClearClockTimeOverride()
    end
end)
