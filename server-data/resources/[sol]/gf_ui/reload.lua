-- Mesure locale du début de l'animation à sa fin, seulement de vide à plein.
-- Une nouvelle version de l'équilibrage peut invalider les mesures via le préfixe.
local function key(hash, capacity)
    return ('reload:v1:%d:%d'):format(hash & 0xffffffff, capacity)
end

RegisterNUICallback('reloadTime', function(data, cb)
    local capacity = math.tointeger(tonumber(data.capacity))
    if type(data.name) ~= 'string' or not capacity or capacity <= 0 then return cb(0) end
    cb(GetResourceKvpInt(key(joaat(data.name), capacity)))
end)

CreateThread(function()
    local pending
    while true do
        local ped = PlayerPedId()
        local loading = IsPedReloading(ped)
        local hash = (pending or loading) and GetSelectedPedWeapon(ped)
        if (pending or loading) and (IsEntityDead(ped) or (pending and (pending.hash ~= hash or pending.ped ~= ped))) then
            pending = nil
        elseif pending and not loading then
            local elapsed = GetGameTimer() - pending.start
            local ok, count = GetAmmoInClip(ped, hash)
            if ok and count == pending.capacity and elapsed >= 200 and elapsed <= 15000 then
                SetResourceKvpInt(key(hash, count), elapsed)
            end
            pending = nil
        elseif loading and not pending then
            local ok, count = GetAmmoInClip(ped, hash)
            local capacity = GetMaxAmmoInClip(ped, hash, true)
            if ok and count == 0 and capacity > 0 then
                pending = { ped = ped, hash = hash, capacity = capacity, start = GetGameTimer() }
            end
        end
        Wait(loading and 0 or 25)
    end
end)
