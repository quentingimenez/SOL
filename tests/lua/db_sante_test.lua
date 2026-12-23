-- Le déploiement ne peut réussir ni sur une version périmée ni avant les migrations.
local F = dofile('tests/lua/lib/fivem.lua')
local racine = 'server-data/resources/[sol]/gf_db/'

local function serveur(historique)
    local handler, ecritures, annonces = nil, 0, 0
    local sb = F.sandbox({ resource = 'gf_db', globals = {
        GlobalState = { gf_db_version = 99 },
        SetHttpHandler = function(fn) handler = fn end,
        MySQL = {
            ready = { await = function() end },
            query = { await = function(sql)
                if sql:match('^SELECT version') then return historique end
                if sql:match('^SELECT 1') then ecritures = ecritures + 1 end
            end },
            insert = { await = function() end },
        },
        Migrations = { { version = 1, nom = 'init', fichier = 'un.sql' } },
        LoadResourceFile = function() return 'SELECT 1;' end,
        TriggerEvent = function(nom) if nom == 'gf_db:pret' then annonces = annonces + 1 end end,
    } })
    sb:load(racine .. 'plan.lua')
    sb:load(racine .. 'server.lua')
    local function appel(methode, chemin, attendu, corps)
        local statut, texte
        assert(handler, 'aucune sonde HTTP')
        handler({ method = methode, path = chemin }, {
            writeHead = function(code, headers)
                statut = code
                assert(headers['Cache-Control'] == 'no-store')
            end,
            send = function(valeur) texte = valeur or '' end,
        })
        assert(statut == attendu and texte == corps)
    end
    appel('GET', '/sante', 503, '')
    appel('GET', '/autre', 404, '')
    appel('POST', '/sante', 404, '')
    assert(sb.env.GlobalState.gf_db_version == nil)
    sb:runThread(1)
    if historique and #historique == 0 then
        appel('GET', '/sante', 200, '1')
        assert(annonces == 1 and ecritures == 1 and sb.provided.Pret() and sb.provided.Version() == 1)
        sb:emit('onResourceStop', 'gf_db')
        appel('GET', '/sante', 503, '')
    else
        appel('GET', '/sante', 503, '')
        assert(annonces == 0 and ecritures == 0)
    end
    assert(not sb.provided.Pret() and not sb.provided.Version() and sb.env.GlobalState.gf_db_version == nil)
end

serveur({})
serveur(nil)
serveur({ { version = 2, somme = 'inconnue' } })
print('gf_db : sonde, arrêt et erreurs de lecture vérifiés')
