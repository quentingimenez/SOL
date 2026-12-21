-- =============================================================================
--  gf_lobby - MAINTIEN DU PERSONNAGE SUR LA SCÈNE (client)
--  La scène du lobby est dans le vide : seul le gel porte le personnage. Tout
--  ce qui le dégèle le fait tomber : une page qui se ferme (vu en jeu avec
--  l'éditeur de maps), une action d'administration, une autre ressource.
--  Ce fichier le remet à sa place ; la mise en place elle-même reste dans
--  client.lua (GFLobbyClient).
-- =============================================================================

-- Visibilité limitée à cette image. Les joueurs hors cadre restent dans le groupe.
local function limiterScene(etat)
    local membres = etat.party and etat.party.members
    if not membres or #membres <= 4 then return end
    local slot = 1
    for _, membre in ipairs(membres) do
        if membre.isSelf then slot = membre.slot break end
    end
    for _, membre in ipairs(membres) do
        if not GFLobbyScene.visible(slot, membre.slot) then
            local index = GetPlayerFromServerId(membre.id)
            if index ~= -1 then
                local ped = GetPlayerPed(index)
                if ped ~= 0 and ped ~= PlayerPedId() then
                    SetEntityLocallyInvisible(ped)
                    SetEntityNoCollisionEntity(PlayerPedId(), ped, true)
                end
            end
        end
    end
end

-- Remet à sa place un personnage qui n'est plus gelé. Un ped gelé n'est jamais
-- touché : une page ouverte peut l'avoir emprunté (custom de voiture sur le
-- toit de la Maze Bank, vue d'un admin).
local function tenir()
    local slot, count, angle = GFLobbyClient.place()
    -- Sans place connue (vidée à la sortie du lobby), rien à tenir : la mise en
    -- place viendra du prochain état.
    if not slot then return end
    local ped = PlayerPedId()
    if not ped or ped == 0 or not DoesEntityExist(ped) or IsEntityPositionFrozen(ped) then return end
    if GFLobbyClient.placer(slot, count) and angle ~= 0 then
        -- Éditeur de personnage : garder la rotation choisie dans la page.
        SetEntityHeading(PlayerPedId(), (Config.Stage.heading + angle) % 360)
    end
end

-- Un direct peut s'ouvrir ou se fermer en partie. Relire la pile au retour
-- au lobby et à la réouverture de la page, même sans nouvel événement.
function GFLobbyClient.synchroniserCalques(count)
    if count == nil then
        -- gf_ui est optionnel pour le lobby et peut redémarrer à part.
        local ok, nombre = pcall(function() return exports.gf_ui:GetLayers().count end)
        count = ok and type(nombre) == 'number' and nombre or 0
    end
    SendNUIMessage({ type = 'menuOverlay', data = { open = count > 0 } })
    if count > 0 then return end
    SetNuiFocus(true, true)
    SetNuiFocusKeepInput(false)
end

AddEventHandler('gf_ui:layersChanged', function(count)
    if not GFLobbyClient.etat() or type(count) ~= 'number' then return end
    GFLobbyClient.synchroniserCalques(count)
    if count > 0 then return end
    -- La page fermée a pu laisser le personnage dégelé, masqué ou ailleurs : la
    -- scène se vérifie tout de suite, sans attendre le prochain état. Sans
    -- scène à refaire (éditeur de personnage, interface suspendue), le
    -- personnage est au moins tenu.
    GFLobbyClient.reprendre()
    tenir()
end)

-- Filet : à chaque frame passée au lobby, un personnage dégelé est replacé
-- avant d'avoir eu le temps de tomber (0,2 m en 200 ms, mesuré).
CreateThread(function()
    while true do
        local etat = GFLobbyClient.etat()
        if etat then
            limiterScene(etat)
            tenir()
            Wait(0)
        else
            Wait(250)
        end
    end
end)
