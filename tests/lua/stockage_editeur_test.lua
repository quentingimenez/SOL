local T = dofile('tests/lua/lib/assert.lua')
local J = dofile('tests/lua/lib/json.lua')
local serveur = dofile('tests/lua/lib/stockage.lua')
local fichier, vehicule = 'data/maps.json','custom/custom.json'
local function point(x,y) return {x=x,y=y,z=10,h=0} end
local function carte(nom, id)
    return {name=nom or 'Port',id=id,enabled=true,center=point(10,20),radius=30,
        spawns={point(5,2)},garages={point(3,6)}}
end
local avant = J.encode({attack={},redzone={carte('Avant','rz_1')}})
local choix = J.encode({base='gbbisonhf',baseVersion=2,customs={gbbisonhf={plate='AVANT'}}})
local function tentative(sb,nom,...)
    local ok = pcall(sb.emit,sb,nom,...)
    T.check(ok,nom..' sans exception')
end
local function aucunePublication(sb,d,action)
    local liste=sb.provided.GetActiveMaps('redzone')
    T.equal(#liste,1,action..' conserve le nombre de cartes')
    T.equal((liste[1] or {}).name,'Avant',action..' conserve la carte')
    T.equal(d:compter('gf_maps:saved'),0,action..' aucune confirmation')
    T.equal(d:compter('gf_maps:error'),1,action..' erreur visible')
    T.equal(d.publications+d.actions,0,action..' aucune publication ou trace de succès')
end
for _,cause in ipairs({'refus','zero','exception','tronque','renommage','codec','json','lecture','externe'}) do
    for _,op in ipairs({'creation','edition','desactivation','suppression'}) do
        local fichiers = {[fichier]=avant}
        local sb,d=serveur('gf_maps',fichiers)
        d.panne=cause
        if cause=='externe' then fichiers[fichier]='modification extérieure' end
        local reference=fichiers[fichier]
        if op=='creation' then tentative(sb,'gf_maps:save','redzone',carte())
        elseif op=='edition' then tentative(sb,'gf_maps:save','redzone',carte('Après','rz_1'))
        elseif op=='desactivation' then tentative(sb,'gf_maps:setEnabled','redzone','rz_1',false)
        else tentative(sb,'gf_maps:delete','redzone','rz_1') end
        local sujet=op..' '..cause
        aucunePublication(sb,d,sujet)
        T.equal(fichiers[fichier],reference,sujet..' disque intact')
        if cause~='externe' then
            local relu,service=pcall(serveur,'gf_maps',fichiers)
            T.check(relu and (service.provided.GetActiveMaps('redzone')[1] or {}).name=='Avant',
                sujet..' au redémarrage')
        end
    end

    local fichiers = {[vehicule]=choix}
    local sb,d=serveur('gf_vehicles',fichiers)
    d.panne=cause
    if cause=='externe' then fichiers[vehicule]='choix extérieur' end
    local reference=fichiers[vehicule]
    tentative(sb,'gf_vehicles:saveCustom','keyhawk',{plate='APRES'})
    T.equal(sb.env.GlobalState.gf_vehicle_base,'gbbisonhf','modèle intact '..cause)
    T.equal(sb.env.GlobalState.gf_vehicle_customs.keyhawk,nil,'propriétés intactes '..cause)
    T.equal(d.actions,0,'aucune trace de succès '..cause)
    T.check((d.notifications[1] or ''):lower():find('impossible')~=nil,'erreur visible '..cause)
    T.equal(fichiers[vehicule],reference,'fichier intact '..cause)
    if cause~='externe' then
        local relu,service=pcall(serveur,'gf_vehicles',fichiers)
        T.check(relu and service.env.GlobalState.gf_vehicle_base=='gbbisonhf','après redémarrage '..cause)
    end
end

for _,v in ipairs({'','{','{"autre":true}','{"redzone":true,"attack":[]}','{"customs":42}','{"attack":[1],"redzone":[]}'}) do
    for _,nom in ipairs({'gf_maps','gf_vehicles'}) do
        local path = nom=='gf_maps' and fichier or vehicule
        local fichiers={[path]=v}
        local ok,sb,d=pcall(serveur,nom,fichiers)
        T.check(ok,'démarrage avec fichier invalide '..nom)
        if ok then
            if nom=='gf_maps' then tentative(sb,'gf_maps:save','redzone',carte())
            else tentative(sb,'gf_vehicles:saveCustom','keyhawk',{plate='TEST'}) end
            T.equal(d.actions+d.publications,0,'lecture seule '..nom)
            T.equal(fichiers[path],v,'fichier illisible préservé '..nom)
        end
    end
end
for _,panne in ipairs({'lecture','illisible'}) do
    for _,nom in ipairs({'gf_maps','gf_vehicles'}) do
        local path = nom=='gf_maps' and fichier or vehicule
        local fichiers={[path]='à conserver'}
        local ok,sb,d=pcall(serveur,nom,fichiers,panne)
        T.check(ok,'échec de lecture contenu '..nom)
        if ok then
            d.panne=nil
            if nom=='gf_maps' then tentative(sb,'gf_maps:save','redzone',carte())
            else tentative(sb,'gf_vehicles:saveCustom','keyhawk',{plate='TEST'}) end
            T.equal(fichiers[path],'à conserver','aucun remplacement après lecture impossible '..nom)
        end
    end
end

for _,cause in ipairs({'normal','renomme','apresLecture','apresCfx','apresCfxLong','apresDossier','apresException'}) do
    local fichiers={}
    local sb,d=serveur('gf_maps',fichiers)
    d.panne=cause
    sb:emit('gf_maps:save','redzone',carte())
    local id = (sb.provided.GetMaps('redzone')[1] or {}).id
    T.check(id and d:compter('gf_maps:saved')==1,'création confirmée')
    sb:emit('gf_maps:save','redzone',carte('Pont',id))
    sb:emit('gf_maps:setEnabled','redzone',id,false)
    local relu=serveur('gf_maps',fichiers)
    T.equal(relu.provided.GetMaps('redzone')[1].name,'Pont','nom persistant')
    T.equal(#relu.provided.GetActiveMaps('redzone'),0,'désactivation persistante')
    sb:emit('gf_maps:delete','redzone',id)
    T.equal(#serveur('gf_maps',fichiers).provided.GetMaps('redzone'),0,'suppression persistante')
    T.equal(d.actions,4,'une trace par succès')
    T.equal(d.publications,4,'une seule mise à jour par succès')
    local veh,etat=serveur('gf_vehicles',fichiers)
    etat.panne=cause
    veh:emit('gf_vehicles:saveCustom','keyhawk',{plate='OK'})
    local publie=serveur('gf_vehicles',fichiers).env.GlobalState
    T.equal(publie.gf_vehicle_base,'keyhawk','choix persistant')
    T.equal(publie.gf_vehicle_customs.keyhawk.plate,'OK','custom persistante')
    T.equal(etat.actions,1,'trace après enregistrement')
end

-- Le volume disparaît entièrement après un renommage dont Cfx annonce
-- l'échec. Ne pas promettre que le disque est inchangé ni le réécrire.
for _,nom in ipairs({'gf_maps','gf_vehicles'}) do
    local fichiers={[fichier]=avant,[vehicule]=choix}
    local sb,d=serveur(nom,fichiers)
    d.panne='incertain'
    local function enregistrer()
        if nom=='gf_maps' then tentative(sb,'gf_maps:save','redzone',carte())
        else tentative(sb,'gf_vehicles:saveCustom','keyhawk',{plate='APRES'}) end
    end
    enregistrer()
    local retour=(d.notifications[1] or (((sb.sent[1] or {}).args or {})[1]) or ''):lower()
    T.check(retour:find('incertain',1,true) and retour:find('recharg',1,true),'résultat incertain indiqué '..nom)
    T.equal(d.actions+d.publications,0,'aucun succès annoncé sur résultat incertain '..nom)
    d.panne=nil
    enregistrer()
    T.equal(d.ecritures,1,'réécriture interdite avant rechargement '..nom)
    local relu=serveur(nom,fichiers)
    if nom=='gf_maps' then T.equal(#relu.provided.GetMaps('redzone'),2,'carte récupérée après rechargement')
    else T.equal(relu.env.GlobalState.gf_vehicle_base,'keyhawk','modèle récupéré après rechargement') end
end
T.finish('Persistance des cartes et du véhicule de base')
