-- =============================================================================
--  gf_core - REGISTRE DES MODES CÔTÉ SERVEUR
--
--  modes.lua fournit le registre pur ; ce fichier l'instancie, l'expose à
--  server.lua (GfModeRegistre) et reçoit les enregistrements des modes.
-- =============================================================================

local GfModes, Joueurs = _G.GfModes, _G.GfJoueurs
local RateLimit = _G.RateLimit
local registre = GfModes.new()
local erreursRegle = {} -- [mode] = signalement limité d'une règle en erreur

local M = {}

function M.def(mode, accesStaff)
    if mode == 'staff' and accesStaff then return { bucket = 900001 } end
    if mode == 'lobby' then return Config.Modes.lobby end
    return GfModes.get(registre, mode)
end

-- Résout l'équipement d'apparition d'un mode et renvoie les noms d'armes.
function M.equiper(opts)
    local armes = {}
    for _, entree in ipairs(opts.weapons or {}) do armes[#armes + 1] = entree end
    if opts.loadout then
        local def = M.def(opts.loadout)
        if def and def.loadout then
            for _, entree in ipairs(def.loadout.weapons or {}) do
                armes[#armes + 1] = { name = entree[1], ammo = entree[2] }
            end
            opts.armour = def.loadout.armour
        end
        opts.loadout = nil
    end
    -- Toujours transmis, même vide : le client retire les armes précédentes.
    opts.weapons = armes
    local noms = {}
    for _, entree in ipairs(armes) do
        if entree.name then noms[#noms + 1] = entree.name end
    end
    return noms
end

function M.canJoin(mode)
    return GfModes.canJoin(registre, mode, function(def)
        return exports[def.resource][def.canJoinExport]()
    end)
end

-- Table `Modes` de server.lua ([uid] = mode). Les places se comptent toujours
-- dessus, sans compteur à part : une sortie, un changement de mode ou une
-- déconnexion libère la place sans rien faire de plus.
local occupation = {}
function M.suivre(modes) occupation = modes end

-- Message de refus si ces joueurs ne tiennent pas tous dans le mode, sinon nil.
-- Le compte et l'entrée (setMode) se suivent sans Wait : deux joueurs ne
-- peuvent pas prendre la même place.
function M.refusPlaces(mode, joueurs)
    local uids = {}
    for _, src in ipairs(joueurs) do
        local uid = Joueurs.uid(src)
        if not uid then return 'Une session de jeu est indisponible.' end
        uids[#uids + 1] = uid
    end
    return GfModes.refusPlaces(registre, mode, occupation, uids, Joueurs.route)
end

-- Refus d'un setmode admin : le plafond du mode vaut aussi pour lui (ADR 0016).
function M.refusEntree(mode, src)
    if not M.canJoin(mode) then return 'Le match est déjà en cours ou complet.' end
    return M.refusPlaces(mode, { src })
end

-- Nombre de places du mode (second retour de CountPlayersInMode), nil sans plafond.
function M.capacite(mode)
    local def = M.def(mode)
    return def and def.maxPlayers
end

exports('CheckModePlaces', M.refusPlaces)
exports('CountPlayersInMode', function(mode) return GfModes.countInMode(occupation, mode, Joueurs.route), M.capacite(mode) end)

-- Équivalent dynamique de ressource:AllowDamage(tireur, victime).
-- Le proxy Cfx consomme le premier argument avant de transmettre les deux ID.
local function appelerRegle(def, tireur, victime)
    local ressource = exports[def.resource]
    return ressource[def.allowDamageExport](ressource, tireur, victime)
end

-- Rend (autorisé, erreur). Une règle en erreur est écrite en console, au plus
-- une fois par mode et par période : chaque tir la rejoue.
function M.allowDamage(mode, sender, victim)
    local autorise, erreur = GfModes.allowDamage(registre, mode, sender, victim, appelerRegle,
        Config.ModeRuleErrorAction == 'refuser')
    local reglage = Config.RefusLogRateLimit
    if erreur and RateLimit.autoriser(erreursRegle, mode, reglage.max, reglage.window, GetGameTimer()) then
        print(('^1[gf_core] règle de dégât en erreur, mode %s (%s) : %s^0')
            :format(mode, autorise and 'tir accepté' or 'tir refusé', erreur))
    end
    return autorise, erreur
end

-- Les mondes de jeu n'ont ni piétons ni circulation (comme le lobby).
function M.desactiverPopulation()
    for _, def in pairs(Config.Modes) do
        SetRoutingBucketPopulationEnabled(def.bucket, false)
    end
end

-- Une ressource de mode s'enregistre ici. Le propriétaire est la ressource
-- appelante : elle est retirée du registre à son arrêt.
exports('RegisterMode', function(name, contrat)
    local owner = GetInvokingResource()
    if type(name) ~= 'string' or type(contrat) ~= 'table' then
        print(('^1[gf_core] RegisterMode invalide de %s^0'):format(tostring(owner)))
        return false
    end
    local copy = {}
    for key, value in pairs(contrat) do copy[key] = value end
    copy.resource = owner
    local ok, raison = GfModes.register(registre, name, copy, owner)
    if not ok then
        print(('^1[gf_core] RegisterMode refusé : %s par %s (%s)^0')
            :format(name, tostring(owner), tostring(raison)))
        return false
    end
    -- Le monde du mode est créé maintenant : sa population reste désactivée.
    SetRoutingBucketPopulationEnabled(copy.bucket, false)
    print(('^2[gf_core] mode enregistré : %s par %s (bucket %s)^0')
        :format(name, tostring(owner), tostring(copy.bucket)))
    return true
end)

AddEventHandler('onResourceStop', function(resource)
    local n = GfModes.unregisterOwner(registre, resource)
    if n > 0 then
        print(('[gf_core] %s arrêté : %s mode(s) retiré(s) du registre'):format(resource, n))
    end
end)

_G.GfModeRegistre = M
