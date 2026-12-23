-- =============================================================================
--  Faux serveur FiveM à plusieurs ressources, pour les tests Lua.
--
--  Les VRAIS fichiers serveur des ressources sont chargés (ordre de leur
--  fxmanifest.lua) et partagent la même horloge, les mêmes événements et les
--  mêmes exports. Le test pilote les joueurs (vie vue par le serveur, position)
--  et lit ce que le serveur a émis. Comme dans FiveM :
--    - exports.x:F(...) enlève le premier argument (self) ;
--    - IsEntityDead est un natif client : absent du faux serveur ;
--    - une native appelée sur une entité disparue lève une erreur ;
--    - Wait suspend le fil, y compris dans un SetTimeout ;
--    - une erreur dans un fil ou un gestionnaire n'arrête que lui (monde.erreurs).
--
--    local M = require('monde')
--    local monde = M.nouveau({ 'gf_core', 'gf_redzone' })
--    monde:joueur(1) ; monde:mode(1, 'redzone') ; monde:avancer(1000)
-- =============================================================================

local M = {}

local function racine()
    local surcharge = os.getenv('GF_ROOT')
    if surcharge and surcharge ~= '' then return surcharge end
    return '.'
end

local RESSOURCES = racine() .. '/server-data/resources/[sol]/'

local function vecteur(x, y, z)
    return setmetatable({ x = x, y = y, z = z or 0.0 }, {
        __sub = function(a, b) return vecteur(a.x - b.x, a.y - b.y, a.z - b.z) end,
        __len = function(a) return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end,
    })
end

-- Scripts serveur d'une ressource, dans l'ordre de son fxmanifest.lua.
local function scriptsServeur(ressource)
    local fichiers = {}
    local function ajouter(valeur)
        for _, nom in ipairs(type(valeur) == 'table' and valeur or { valeur }) do
            -- MySQL (oxmysql) est factice : voir nouvelEnv.
            if not nom:find('^@oxmysql/') then fichiers[#fichiers + 1] = nom end
        end
    end
    local manifeste = setmetatable({
        shared_script = ajouter, shared_scripts = ajouter,
        server_script = ajouter, server_scripts = ajouter,
    }, { __index = function() return function() end end })
    assert(loadfile(RESSOURCES .. ressource .. '/fxmanifest.lua', 't', manifeste))()
    return fichiers
end

function M.nouveau(ressources, options)
    options = options or {}
    local monde = {
        maintenant = 100000,  -- GetGameTimer() ; loin de 0 pour ne rien cacher
        joueurs = {},         -- [src] = { ped, sante, pos, present }
        evenements = {},      -- TriggerEvent : { nom, args }
        envois = {},          -- TriggerClientEvent : { nom, cible, args }
        erreurs = {},
        journal = {},
        configs = {},         -- [ressource] = Config
        natifs = 0,           -- lectures de vie faites par le serveur
    }
    local gestionnaires, exportes, taches, fils = {}, {}, {}, 0
    local etats = {}

    local function executer(fn, ...)
        local fil = coroutine.create(fn)
        local function reprendre(...)
            local ok, delai = coroutine.resume(fil, ...)
            if not ok then
                monde.erreurs[#monde.erreurs + 1] = tostring(delai)
            elseif coroutine.status(fil) == 'suspended' then
                fils = fils + 1
                taches[#taches + 1] = { due = monde.maintenant + (delai or 0), ordre = fils, fn = reprendre }
            end
        end
        reprendre(...)
    end

    local function emettre(nom, source, ...)
        for _, g in ipairs(gestionnaires[nom] or {}) do
            local avant = g.env.source
            if source then g.env.source = source end
            executer(g.fn, ...)
            g.env.source = avant
        end
    end

    local function entite(ped)
        for _, j in pairs(monde.joueurs) do
            if j.present and j.ped == ped then return j end
        end
        error('Tried to access invalid entity: ' .. tostring(ped), 2)
    end

    local instances = {}
    local function nouvelEnv(ressource)
        local env = setmetatable({}, { __index = _G })
        env._G = env
        env.print = function(...)
            monde.journal[#monde.journal + 1] = table.concat({ ... }, ' ')
        end
        env.vector2 = vecteur
        env.vector3 = vecteur
        env.GetCurrentResourceName = function() return ressource end
        env.GetInvokingResource = function() return monde.appelant end
        env.GetResourceState = function(nom) return exportes[nom] and 'started' or 'missing' end
        env.GetGameTimer = function() return monde.maintenant end
        env.GetConvar = function(_, defaut) return defaut end

        local function ecouter(nom, fn)
            if not fn then return end
            gestionnaires[nom] = gestionnaires[nom] or {}
            table.insert(gestionnaires[nom], { env = env, fn = fn })
        end
        env.RegisterNetEvent, env.AddEventHandler = ecouter, ecouter
        env.AddStateBagChangeHandler = function() end
        env.TriggerEvent = function(nom, ...)
            monde.evenements[#monde.evenements + 1] = { nom = nom, args = { ... } }
            emettre(nom, nil, ...)
        end
        env.TriggerClientEvent = function(nom, cible, ...)
            monde.envois[#monde.envois + 1] = { nom = nom, cible = cible, args = { ... } }
        end
        env.TriggerLatentClientEvent = env.TriggerClientEvent
        env.CancelEvent = function() end
        env.RegisterCommand = function() end

        env.CreateThread = function(fn) executer(fn) end
        env.Wait = function(ms) coroutine.yield(ms) end
        env.SetTimeout = function(ms, fn)
            fils = fils + 1
            taches[#taches + 1] = {
                due = monde.maintenant + (ms or 0), ordre = fils, fn = function() executer(fn) end,
            }
        end

        env.exports = setmetatable({}, {
            __call = function(_, nom, fn) exportes[ressource][nom] = fn end,
            __index = function(_, cible)
                return setmetatable({}, { __index = function(_, nom)
                    local fn = exportes[cible] and exportes[cible][nom]
                    if not fn then error(('No such export %s in resource %s'):format(nom, cible), 2) end
                    return function(_, ...)
                        local avant = monde.appelant
                        monde.appelant = ressource
                        local r = table.pack(pcall(fn, ...))
                        monde.appelant = avant
                        if not r[1] then error(r[2], 2) end
                        return table.unpack(r, 2, r.n)
                    end
                end })
            end,
        })

        env.Player = function(src)
            etats[src] = etats[src] or {}
            return { state = { set = function(_, cle, valeur) etats[src][cle] = valeur end } }
        end
        env.GetAllVehicles = function() return {} end
        env.GetPlayers = function()
            local liste = {}
            for src, j in pairs(monde.joueurs) do
                if j.present then liste[#liste + 1] = tostring(src) end
            end
            return liste
        end
        env.GetPlayerName = function(src)
            local j = monde.joueurs[src]
            return j and j.present and (j.nom or ('Joueur%d'):format(src)) or nil
        end
        env.GetPlayerIdentifiers = options.identifiants or function() return {} end
        env.GetPlayerLastMsg = function() return 0 end -- connexion active sans retard
        -- Base vide : les rôles et les bans ne sont pas testés ici.
        env.MySQL = { single = { await = function() end }, query = { await = function() return {} end } }
        env.IsPlayerAceAllowed = function() return false end
        env.SetPlayerRoutingBucket = function(src, id) instances[src] = id end
        env.GetPlayerRoutingBucket = function(src) return instances[src] or 0 end
        env.SetRoutingBucketPopulationEnabled = function() end
        env.GetPlayerPed = function(src)
            if src == nil then error('Argument at index 0 was null.', 2) end
            local j = monde.joueurs[src]
            return j and j.present and j.ped or 0
        end
        env.GetEntityHealth = function(ped)
            monde.natifs = monde.natifs + 1
            local j = entite(ped)
            if j.vieEnErreur then error('Tried to access invalid entity', 2) end
            return j.sante
        end
        env.GetPedArmour = function(ped) return entite(ped) and 0 end
        env.GetEntityCoords = function(ped)
            local j = entite(ped)
            if j.positionEnErreur then error('Tried to access invalid entity', 2) end
            return j.pos
        end
        env.GetVehiclePedIsIn = function(ped) return entite(ped).vehicule or 0 end
        env.DoesEntityExist = function(ped) return (pcall(entite, ped)) end
        env.GetEntityType = function() return 1 end
        env.NetworkGetEntityFromNetworkId = function(id) return id end
        env.NetworkGetEntityOwner = function(ped)
            for src, j in pairs(monde.joueurs) do
                if j.present and j.ped == ped then return src end
            end
            return -1
        end
        env.DeleteEntity = function() end
        return env
    end

    -- ------------------------------------------------------------- pilotage
    function monde:joueur(src)
        self.joueurs[src] = {
            ped = 1000 + src, sante = 200, pos = vecteur(0.0, 0.0, 0.0), present = true,
        }
        return self.joueurs[src]
    end

    function monde:avancer(ms)
        local fin = self.maintenant + ms
        while true do
            local choisi
            for i, t in ipairs(taches) do
                if t.due <= fin and (not choisi or t.due < taches[choisi].due
                    or (t.due == taches[choisi].due and t.ordre < taches[choisi].ordre)) then
                    choisi = i
                end
            end
            if not choisi then break end
            local tache = table.remove(taches, choisi)
            self.maintenant = math.max(self.maintenant, tache.due)
            tache.fn()
        end
        self.maintenant = fin
    end

    -- Événement envoyé par le client `src`.
    function monde:client(src, nom, ...) emettre(nom, src, ...) end

    -- Événement natif du serveur (weaponDamageEvent : l'émetteur est une chaîne).
    function monde:natif(nom, ...) emettre(nom, nil, ...) end

    function monde:exporte(ressource, nom, ...) return exportes[ressource][nom](...) end

    function monde:mode(src, mode) return exportes.gf_core.SetMode(src, mode) end

    -- Tir qui touche, vu par le serveur.
    function monde:toucher(tireur, victime, arme)
        emettre('weaponDamageEvent', nil, tostring(tireur), {
            hitGlobalId = self.joueurs[victime].ped, weaponType = arme,
            weaponDamage = 30, hitComponent = 0, damageTime = self.maintenant, willKill = false,
        })
    end

    function monde:annoncer(victime, arme)
        emettre('baseevents:onPlayerKilled', victime, -1, arme ~= nil and { weaponhash = arme } or {})
    end

    function monde:quitter(src)
        emettre('playerDropped', src, 'Exiting')
        self.joueurs[src].present = false
    end

    function monde:etat(src, cle) return (etats[src] or {})[cle] end

    -- ------------------------------------------------------------- lectures
    function monde:emis(nom)
        local liste = {}
        for _, e in ipairs(self.evenements) do
            if e.nom == nom then liste[#liste + 1] = e.args end
        end
        return liste
    end

    function monde:recus(nom, cible)
        local liste = {}
        for _, e in ipairs(self.envois) do
            if e.nom == nom and (cible == nil or e.cible == cible) then liste[#liste + 1] = e.args end
        end
        return liste
    end

    function monde:vider() self.evenements, self.envois, self.journal = {}, {}, {} end

    -- ------------------------------------------------------------ chargement
    for _, ressource in ipairs(ressources) do exportes[ressource] = {} end
    local comptes = dofile(racine() .. '/tests/lua/lib/visites.lua')({
        uid = function(src) return src + 88000 end,
        route = function(uid) return uid - 88000 end,
        jeton = function(src) return tostring(monde.joueurs[src]) end,
    })
    exportes.gf_db = {
        Session = function(src) return comptes:Session(src) end,
        Route = function(uid) return comptes:Route(uid) end,
        MemeSession = function(...) return comptes:MemeSession(...) end,
    }
    for nom, liste in pairs(options.exports or {}) do exportes[nom] = liste end
    for _, ressource in ipairs(ressources) do
        local env = nouvelEnv(ressource)
        -- Une ressource peut recevoir une base ou une horloge d'essai
        -- sans changer les autres ressources du même serveur.
        local specifiques = options.globals and options.globals[ressource]
        for nom, valeur in pairs(specifiques or {}) do env[nom] = valeur end
        local scripts = scriptsServeur(ressource)
        local config = 'config.lua'
        for _, nom in ipairs(scripts) do
            if nom == 'config_serveur.lua' then config = nom end
        end
        for _, fichier in ipairs(scripts) do
            local chemin = fichier:gsub('^@', '')
            if chemin == fichier then chemin = ressource .. '/' .. fichier end
            assert(loadfile(RESSOURCES .. chemin, 't', env))()
            local regler = options.config and options.config[ressource]
            if fichier == config and regler then regler(env.Config) end
        end
        monde.configs[ressource] = env.Config
    end
    return monde
end

return M
