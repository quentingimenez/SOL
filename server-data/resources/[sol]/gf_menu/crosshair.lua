-- =============================================================================
--  gf_menu - CROSSHAIR (client)
--  Dessine en jeu le crosshair réglé dans l'onglet CROSSHAIR du menu pause, à la
--  place du réticule de GTA, quand le joueur tient une arme à feu à pied.
--  Sans profil actif, GTA conserve son réticule natif.
--  Réglages et profils sont gardés sur le poste du joueur (KVP de la ressource).
--  Les formes viennent de la page (html/js/crosshair_geo.js), revalidées par
--  crosshair_regles.lua. docs/menu-pause.md § Crosshair.
-- =============================================================================

local Regles = GFCrosshairRegles

local KVP_ACTIF = 'gf_menu:crosshair:actif'     -- { reglages, rects } ou absent
local KVP_PROFILS = 'gf_menu:crosshair:profils' -- liste de { nom, reglages }
local TAILLE_MAX_JSON = 16384

local UNARMED = GetHashKey('WEAPON_UNARMED')
local GROUPE_SNIPER = GetHashKey('GROUP_SNIPER')
local RETICULE = 14 -- composant HUD du réticule de GTA

local function lire(cle)
    local texte = GetResourceKvpString(cle)
    if type(texte) ~= 'string' or texte == '' then return nil end
    local ok, valeur = pcall(json.decode, texte)
    return ok and valeur or nil
end

local function ecrire(cle, valeur)
    if valeur == nil then
        DeleteResourceKvp(cle)
        return true
    end
    local texte = json.encode(valeur)
    if #texte > TAILLE_MAX_JSON then return false end
    SetResourceKvp(cle, texte)
    return true
end

local function chargerActif()
    local donnee = lire(KVP_ACTIF)
    if type(donnee) ~= 'table' then return nil end
    local rects = Regles.validerRects(donnee.rects)
    if not rects or #rects == 0 then return nil end
    return { reglages = type(donnee.reglages) == 'table' and donnee.reglages or {}, rects = rects }
end

local function chargerProfils()
    local profils = lire(KVP_PROFILS)
    local sortie = {}
    for _, p in ipairs(type(profils) == 'table' and profils or {}) do
        if type(p) == 'table' and Regles.nettoyerNom(p.nom) and type(p.reglages) == 'table' then
            sortie[#sortie + 1] = { nom = Regles.nettoyerNom(p.nom), reglages = p.reglages }
        end
    end
    return sortie
end

local actif = chargerActif()
local profils = chargerProfils()

-- --------------------------------------------------------------- Affichage

local function doitAfficher()
    if IsPauseMenuActive() then return false end
    local ped = PlayerPedId()
    if IsEntityDead(ped) or IsPedInAnyVehicle(ped, false) then return false end
    local arme = GetSelectedPedWeapon(ped)
    if arme == UNARMED or not IsPedArmed(ped, 4) then return false end
    -- Lunette de sniper : GTA dessine sa propre visée, on ne la recouvre pas.
    if GetWeapontypeGroup(arme) == GROUPE_SNIPER and IsFirstPersonAimCamActive() then return false end
    return true
end

-- Le HUD HTML passe devant les primitives GTA. Garder la visée sur une
-- couche transparente prioritaire, sans prendre la souris ni le clavier.
local dernier
function GFCrosshairRegles.pagePrete() dernier = nil end
CreateThread(function()
    SetNuiZindex(10000)
    while true do
        local dessin = actif and doitAfficher() and actif.rects or false
        if dessin ~= dernier then
            SendNUIMessage({type='reticuleJeu', formes=dessin})
            dernier = dessin
        end
        if dessin then HideHudComponentThisFrame(RETICULE) end
        Wait(dessin and 0 or 75)
    end
end)

-- -------------------------------------------------------------- NUI → client

local function etat()
    return {
        ok = true,
        actif = actif and actif.reglages or false,
        profils = profils,
    }
end

RegisterNUICallback('crosshairEtat', function(_, cb)
    cb(etat())
end)

--- { aucun = true } rend le point de GTA ; sinon { reglages, rects }.
RegisterNUICallback('crosshairAppliquer', function(data, cb)
    data = type(data) == 'table' and data or {}
    if data.aucun == true then
        actif = nil
        ecrire(KVP_ACTIF, nil)
        cb(etat())
        return
    end
    local rects = Regles.validerRects(data.rects)
    if not rects or type(data.reglages) ~= 'table' then
        cb({ ok = false, error = 'invalide' })
        return
    end
    local nouveau = #rects > 0 and { reglages = data.reglages, rects = rects } or nil
    if not ecrire(KVP_ACTIF, nouveau) then
        cb({ ok = false, error = 'trop_grand' })
        return
    end
    actif = nouveau
    cb(etat())
end)

RegisterNUICallback('crosshairEnregistrer', function(data, cb)
    data = type(data) == 'table' and data or {}
    local liste = Regles.ajouterProfil(profils, data.nom, data.reglages)
    if not liste or not ecrire(KVP_PROFILS, liste) then
        cb({ ok = false, error = 'invalide' })
        return
    end
    profils = liste
    cb(etat())
end)

RegisterNUICallback('crosshairSupprimer', function(data, cb)
    data = type(data) == 'table' and data or {}
    local liste = Regles.supprimerProfil(profils, data.nom)
    ecrire(KVP_PROFILS, liste)
    profils = liste
    cb(etat())
end)
