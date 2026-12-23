-- Vrai journal et vrai manifeste, avec disque et transactions réutilisables
-- à travers plusieurs démarrages de la ressource.
local F = dofile('tests/lua/lib/fivem.lua')
local J = dofile('tests/lua/lib/json.lua')
local chemin = F.root() .. '/server-data/resources/[sol]/gf_journal/'

local function decoder(requete, parametres)
    local lignes, index = {}, 0
    local champs = {'match_id','mode','manche','t_ms','type','donnees'}
    for tuple in assert(requete:match('VALUES (.+)')):gmatch('%b()') do
        local ligne, i = {}, 0
        for valeur in tuple:gmatch('[^,%s()]+') do
            i = i + 1
            if valeur == '?' then
                index = index + 1
                ligne[champs[i]] = assert(parametres[index])
            else
                assert(valeur == 'NULL')
            end
        end
        assert(i == #champs and type(ligne.donnees) == 'string')
        ligne.donnees = J.decode(ligne.donnees)
        lignes[#lignes+1] = ligne
    end
    assert(index == #parametres)
    return lignes
end

local function initialiser(d)
    d = d or { fichiers = {}, recus = {}, lignes = {}, lots = {}, logs = {}, uid = {}, jeton = {},
        mondes = {}, equipes = {}, modes = {}, pseudos = {}, absents = {}, essais = 0 }
    local sb
    local comptes = dofile('tests/lua/lib/comptes.lua')({Pret=function() return not d.panne end},function(src)
        if d.absents[src] then return end
        local uid=d.uid[src] or 3000+src
        return 'fivem:'..(800000+uid),d.jeton[src] or 'visite-'..uid,uid,d.reaffectee
    end)
    function comptes:Route(uid)
        local src=uid-3000
        local _,_,actuel=self:Session(src)
        if actuel==uid then return src end
    end
    local function recevoir(lignes)
        for _, l in ipairs(lignes) do d.lignes[#d.lignes+1]=l end
        d.lots[#d.lots+1]=#lignes
    end
    local function transaction(traiter)
        d.essais=d.essais+1
        if d.bloquer then
            d.bloquer=false
            coroutine.yield('sql')
        end
        if d.retard then sb.now=sb.now+d.retard end
        local cle, lignes
        local sansErreur,ok=pcall(traiter,function(sql, valeurs)
            if sql:find('gf_journal_lots',1,true) then
                cle=valeurs[1]
                if sql:find('SELECT',1,true) then
                    return d.recus[cle] and {{cle=cle}} or {}
                end
                assert(cle and #cle<=64)
                return {affectedRows=d.recus[cle] and 0 or 1}
            end
            assert(sql:find('INSERT INTO gf_match_events',1,true))
            if d.echec=='exception' then error('échec simulé') end
            if d.echec=='nil' then return nil end
            lignes=decoder(sql,valeurs)
            return {affectedRows=d.echec=='incomplet' and #lignes-1 or #lignes}
        end)
        -- oxmysql imprime les paramètres si une erreur lui remonte du callback.
        if not sansErreur then d.divulgation=true return false end
        if not ok then return false end
        if lignes then
            assert(cle and not d.recus[cle], 'doublon')
            d.recus[cle]=true
            recevoir(lignes)
        end
        if d.echec=='acquittement' then error('réponse perdue après validation') end
        return true
    end
    sb=F.sandbox({
        files=d.fichiers,
        globals={
            json=J,
            GetPlayerName=function(i) return d.pseudos[i] or 'J'..i end,
            GetPlayerRoutingBucket=function(i) return d.mondes[i] or 2 end,
            GetPlayerIdentifiers=function(i) return {'license:ancienne'..i,'fivem:'..(803000+i)} end,
            GetResourceState=function() return 'started' end,
            GetCurrentResourceName=function() return 'gf_journal' end,
            print=function(message) d.logs[#d.logs+1]=tostring(message) end,
            Wait=coroutine.yield,
            MySQL={
                startTransaction=transaction,
                -- Écriture avant migration, pour reproduire les régressions.
                insert={await=function(sql,p) recevoir(decoder(sql,p)) return 1 end},
            },
        },
        exports={
            gf_db=comptes,
            gf_core={
                GetTeam=function(_,i) return d.equipes[i] end,
                GetMode=function(_,i) return d.modes[i] or 'redzone' end,
            },
        },
    })
    local programmer, suspendus = sb.env.SetTimeout, {}
    sb.env.SetTimeout = function(ms, fn)
        programmer(ms, function()
            local co=coroutine.create(fn)
            local ok,signal=coroutine.resume(co)
            assert(ok,signal)
            if signal=='sql' then suspendus[#suspendus+1]=co end
        end)
    end
    local enregistrer=sb.env.SaveResourceFile
    sb.env.SaveResourceFile=function(res,p,s,n)
        if d.disque=='erreur' then return false end
        if d.disque=='tronque' then d.fichiers[p]=s:sub(1,7) return true end
        assert(n==#s and p:match('^reprise/[%w_-]+%.json$'))
        return enregistrer(res,p,s,n)
    end
    local manifeste=setmetatable({server_scripts=function(fichiers)
        for _,p in ipairs(fichiers) do
            if p:sub(1,7)=='@gf_db/' then assert(loadfile(chemin..'../'..p:sub(2),'t',sb.env))() end
            if p:sub(1,1)~='@' then assert(loadfile(chemin..p,'t',sb.env))() end
        end
    end},{__index=function() return function() end end})
    assert(loadfile(chemin..'fxmanifest.lua','t',manifeste))()
    local fils={}
    for i,fn in ipairs(sb.threads) do
        fils[i]=coroutine.wrap(fn)
        fils[i]()
    end
    function sb:tour()
        local precedents=suspendus
        suspendus={}
        self:advance(2000)
        for _,fn in ipairs(fils) do fn() end
        for _,co in ipairs(precedents) do assert(coroutine.resume(co)) end
    end
    function sb:ajouter(n,debut)
        for i=1,n do
            self:emit('gf:anomalie',{src=7,type='controle',numero=(debut or 0)+i})
        end
    end
    function sb:arreter()
        local depart = #self.threads
        self:emit('onResourceStop','gf_journal')
        for index = depart+1,#self.threads do
            local ok,signal = coroutine.resume(coroutine.create(self.threads[index]))
            assert(ok,signal)
        end
    end
    return sb,d
end

return initialiser
