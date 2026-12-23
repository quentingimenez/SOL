-- Charge les scripts serveur du manifeste avec un disque conservé entre
-- deux démarrages et des erreurs injectées sur une seule opération.
local F = dofile('tests/lua/lib/fivem.lua')
local J = dofile('tests/lua/lib/json.lua')
local base = 'server-data/resources/[sol]/'

return function(nom, fichiers, erreur)
    local d = { ecritures=0, notifications={}, actions=0, publications=0, erreurs={}, panne=erreur }
    d.commandes={}
    local registre = dofile('tests/lua/lib/comptes.lua')({},function(route)
        if d.indisponible then return end
        local uid = d.uid or (8740 + route)
        return 'fivem:'..(75000 + uid),d.jeton or 'origine',uid
    end)
    local prefixe = '@'..nom..'/'
    local systeme = setmetatable({}, {__index=os})
    local function chemin(p)
        assert(p:sub(1,#prefixe)==prefixe, 'chemin en dehors de la ressource')
        return p:sub(#prefixe+1)
    end
    systeme.rename = function(a,b)
        a,b = chemin(a),chemin(b)
        if d.panne == 'renommage' then return nil,'refus',13 end
        assert(a~=b and fichiers[a])
        fichiers[b],fichiers[a] = fichiers[a],nil
        d.bascule=true
        if d.panne == 'apresException' then error('après bascule') end
        if d.panne == 'apresCfxLong' or d.panne == 'incertain' then
            d.restantes=3
            return nil,'refus',13
        end
        if d.panne == 'renomme' or d.panne == 'apresCfx' or d.panne == 'apresDossier' then return nil,'refus',13 end
        return true
    end
    local ioRessource = { readdir=function(p)
        if d.bascule and d.panne == 'incertain' then error('répertoire indisponible') end
        if d.bascule and d.panne == 'apresDossier' then d.bascule=false error('dossier') end
        local repertoire = chemin(p):gsub('/$','')..'/'
        local liste = {}
        for cle in pairs(fichiers) do
            if cle:sub(1,#repertoire)==repertoire then liste[#liste+1]=cle:sub(#repertoire+1) end
        end
        return { close=function() end, lines=function()
            local i=0
            return function() i=i+1 return liste[i] end
        end }
    end }
    local sb = F.sandbox({
        resource=nom, files=fichiers,
        globals={
            GetResourceState=function() return d.arret and 'stopped' or 'started' end,
            GetPlayerName=function() return 'Opérateur' end,
            RegisterCommand=function(c,action) d.commandes[c]=action end,
            GetGameTimer=function() return d.temps or 0 end,
            os=systeme, io=ioRessource,
            print=function(msg) d.erreurs[#d.erreurs+1]=msg end,
            json={ decode=J.decode, encode=function(data)
                if d.panne=='codec' then error('encodage') end
                if d.panne=='json' then return '{' end
                return J.encode(data)
            end },
            SaveResourceFile=function(res,p,contenu,n)
                assert(res==nom and (n==-1 or n==#contenu))
                d.ecritures=d.ecritures+1
                if d.panne=='exception' then error('disque') end
                if d.panne=='refus' then return false end
                if d.panne=='zero' then return 0 end
                fichiers[p] = d.panne=='tronque' and contenu:sub(1,3) or contenu
                return 1
            end,
            LoadResourceFile=function(res,p)
                if res=='carspack' and p=='vehicules.json' then return nil end
                assert(res==nom)
                if (d.restantes or 0)>0 and (p:match('%.json$') or p:match('%.png$')) then
                    d.restantes=d.restantes-1
                    error('aucune lecture après renommage')
                end
                if d.bascule and (d.panne == 'apresCfx' or d.panne == 'apresLecture') then
                    d.bascule=false
                    error('lecture après renommage')
                end
                if d.panne=='lecture' and p:match('%.json$') then error('lecture') end
                if d.panne=='illisible' and p:match('%.json$') then return nil end
                return fichiers[p]
            end,
        },
        exports={
            gf_db=registre,
            gf_core={
                Peut=function()
                    if d.attente then d.attente() end
                    return not d.interdit
                end,
                Notify=function(_,_,msg) d.notifications[#d.notifications+1]=msg end,
            },
            gf_admin={LogAction=function() d.actions=d.actions+1 end},
        },
    })
    sb.env.AddEventHandler('gf_maps:updated',function() d.publications=d.publications+1 end)
    local function script(n)
        local path = n:sub(1,1)=='@' and n:sub(2) or nom..'/'..n
        sb:load(base..path)
    end
    local function scripts(liste) for _,n in ipairs(liste) do script(n) end end
    local m = setmetatable({
        data_file=function() return function() end end,
        server_scripts=scripts, server_script=script,
        shared_scripts=scripts, shared_script=script,
    },{__index=function() return function() end end})
    assert(loadfile(F.root()..'/'..base..nom..'/fxmanifest.lua','t',m))()
    function d:compter(numero)
        local n=0
        for _,e in ipairs(sb.sent) do if e.nom==numero then n=n+1 end end
        return n
    end
    return sb,d
end
