-- Monde privé du menu CUSTOM. L'UID public propose un emplacement, le jeton
-- de visite du compte Cfx autorise la lecture et la fermeture du menu.
GFInventaireCustom = {}
local MONDE_PRIVE, CAPACITE = 1000000, 65536

function GFInventaireCustom.new(deps)
    local routes, sessions, mondes = {}, {}, {}
    local compteur = 0
    local M = {}

    local function actuelle(src, menu)
        -- Une ancienne action ne doit ni enregistrer une visite ni
        -- libérer un monde privé encore utilisé pour une autre édition.
        return deps.actuelle(src, menu)
    end

    local function session(src)
        local menu = sessions[routes[src]]
        if not menu then return end
        if actuelle(src, menu) then return menu end
    end

    function M.oublier(src, jeton)
        local menu = sessions[routes[src]]
        if not menu or (jeton and menu.jeton ~= jeton) then return end
        routes[src], sessions[menu.jeton], mondes[menu.monde] = nil, nil, nil
    end

    function M.ouvrir(src, modele, v)
        if not v or not v.jeton or not v.id or not v.uid then return false end
        if deps.mode(src) ~= 'lobby' or not actuelle(src, v) then return false end
        M.oublier(src)
        -- Deux UID peuvent partager les mêmes bits de poids faible. Une
        -- réservation reste exclusive, même avec des UID sur 32 bits.
        local debut = (v.uid - 1) % CAPACITE
        for i = 0, CAPACITE-1 do
            local monde = MONDE_PRIVE + (debut+i) % CAPACITE + 1
            if not mondes[monde] then
                deps.placer(src, monde)
                routes[src], mondes[monde] = v.jeton, true
                -- Référence de fenêtre publique, distincte du jeton privé.
                compteur = compteur + 1
                local edition = ('%d-%d'):format(GetGameTimer(), compteur)
                sessions[v.jeton] = { id=v.id, jeton=v.jeton, modele=modele, monde=monde, edition=edition }
                return edition
            end
        end
        return false
    end

    function M.modele(src, edition)
        local menu = session(src)
        if menu and menu.edition == edition then return menu.modele end
    end

    function M.fermer(src, edition)
        local menu = session(src)
        if not menu or menu.edition ~= edition then return end
        M.oublier(src)
        if deps.mode(src) == 'lobby' and actuelle(src, menu) then deps.replacer(src, menu) end
    end

    function M.reouvrir(src, compte, jeton)
        local menu = sessions[routes[src]]
        if not menu or (menu.jeton == jeton and menu.id == compte) then return end
        -- Ne pas laisser un joueur bloqué si la fermeture est intervenue
        -- pendant l'indisponibilité du registre. Toute édition sera rouverte.
        M.oublier(src)
        if menu.id ~= compte then return end
        local v = { id = compte, jeton = jeton }
        if deps.mode(src) == 'lobby' and actuelle(src, v) then deps.replacer(src, v) end
        if actuelle(src, v) then return menu.edition end
    end

    function M.fermerTout()
        for src,jeton in pairs(routes) do M.fermer(src, sessions[jeton].edition) end
    end

    return M
end
