-- Le clic du joueur prime sur le préchargement. Une requête déjà envoyée
-- est encore annulable si le titulaire de la visite a changé entre-temps.
local F = dofile('tests/lua/lib/fivem.lua')
local T = dofile('tests/lua/lib/assert.lua')
local racine = 'server-data/resources/[sol]/'
local function scenario(cas)
    local visite, modele, pause = 1, 'gt', nil
    local function attendre(point)
        if pause == point then pause = nil coroutine.yield() end
    end
    local db = {
        single = { await = function() end },
        query = { await = function(sql)
            if sql:find('gf_player_vehicle_equipped') then return {{ model = modele }} end
            if sql:find('gf_player_vehicles') then return {{ model = 'gt' }} end
            return {}
        end },
        update = { await = function(sql, p)
            assert(sql:find('gf_player_vehicle_equipped') and p[1] == 'fivem:2001')
            attendre('écriture')
            modele = p[2]
            return 1
        end },
    }
    dofile('tests/lua/lib/garage_sql.lua')(db, attendre)
    local messages = {}
    local sb = F.sandbox({ resource = 'gf_inventory', exports = {
        gf_db = dofile('tests/lua/lib/comptes.lua')({ Pret = function() return true end }, function()
            return 'fivem:2001', tostring(visite), 90001
        end),
        gf_core = { GetOwnedWeapons = function() return {} end,
            Notify = function(_, _, msg) messages[#messages + 1] = msg end },
        gf_vehicles = { GetVehicles = function() return {{model='base'}, {model='gt'}} end },
    }, globals = {
        GetResourceState = function() return 'started' end,
        GetPlayerName = function() return 'A' end,
        RegisterCommand = function() end,
        MySQL = db,
    } })
    sb.env.GlobalState.gf_vehicle_base = 'base'
    for _, chemin in ipairs({ 'gf_db/visites','gf_core/rate_limit','gf_inventory/coloris','gf_inventory/custom',
        'gf_inventory/garage','gf_inventory/server','gf_inventory/dons' }) do
        sb:load(racine .. chemin .. '.lua')
    end
    local function clic(m) sb:emit('gf_inventory:equipVehicle', m) end
    local function choix() return sb.env.Player(1).state.gf_vehicle end
    local function suspendre(m, point)
        pause = point
        local co = coroutine.create(function() clic(m) end)
        assert(coroutine.resume(co))
        assert(coroutine.status(co) == 'suspended', 'attente SQL ' .. point)
        return function() assert(coroutine.resume(co)) assert(coroutine.status(co) == 'dead') end
    end
    if cas == 'lecture en erreur' or cas == 'lecture sans réponse' then
        modele = 'base'
        local lire, panne = db.query.await, false
        db.query.await = function(sql, params)
            if panne and sql:find('gf_player_vehicles') then
                if cas == 'lecture en erreur' then error('refus de lecture') end
                return nil
            end
            return lire(sql, params)
        end
        sb:emit('playerJoining')
        local terminer = suspendre('gt', 'écriture')
        sb:runThread(1)
        panne = true
        terminer()
        T.equal(modele, 'gt', 'choix enregistré après le préchargement')
        T.equal(choix(), modele, 'état publié après ' .. cas)
        return
    end
    sb:emit('playerJoining')
    local terminer = suspendre('base', 'écriture')
    sb:runThread(1)
    terminer()
    T.equal(modele, 'base', 'choix enregistré pendant le préchargement')
    T.equal(choix(), modele, 'état publié après le préchargement')
    sb:advance(500)
    terminer = suspendre('gt', cas)
    sb:emit('playerDropped')
    visite = 2
    sb:emit('playerJoining')
    sb:runThread(2)
    clic('base')
    T.equal(choix(), 'base', 'nouveau véhicule avant le retour SQL')
    local avant = #messages
    terminer()
    T.equal(#messages, avant, 'aucune réponse de la visite précédente')
    T.equal(modele, 'base', 'dernière visite persistée après ' .. cas)
    T.equal(choix(), modele, 'état conforme au garage après ' .. cas)
end
scenario('écriture')
scenario('verrou')
scenario('lecture en erreur')
scenario('lecture sans réponse')
T.finish('Accès concurrents au garage')
