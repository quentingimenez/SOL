-- Une lecture du casier appartient à la demande, à la vie et à la visite.
-- Le même compte peut changer de mode ou réapparaître sans changer de jeton.
local T = dofile('tests/lua/lib/assert.lua')
local M = dofile('tests/lua/lib/monde.lua')

local function partie(point)
    local pause, attente = false, false
    local function interroger(nom)
        if pause and point==nom then
            pause, attente = false, true
            coroutine.yield(3000)
            attente = false
        end
    end
    local inventaire = {
        GetEquipped = function() interroger('casier') return {'dbcarrot'} end,
        GetObtained = function() interroger('propriété') return {'dbcarrot'} end,
        GetWeaponAccessories = function() interroger('accessoires') return {},{'composant-test'} end,
    }
    local m = M.nouveau({'gf_core','gf_domination'},{exports={gf_inventory=inventaire}})
    m:joueur(1)
    m:client(1,'gf_core:ready')
    local function entrer()
        m.appelant = 'gf_lobby'
        assert(m:exporte('gf_domination','PrepareMatch',{{1}},'nuketown',true))
        m.appelant = nil
        assert(m:mode(1,'domination'))
    end
    entrer()
    m:avancer(5250)
    assert(#m.erreurs==0,table.concat(m.erreurs,' | '))
    m:vider()
    pause = true
    return m, entrer, function() return attente end
end

for _,point in ipairs({'casier','propriété','accessoires'}) do
    for _,cas in ipairs({'stable','lobby','retour','mort','réapparition','reconnexion','deuxième choix'}) do
        local m, entrer, attente = partie(point)
        m:natif('gf_inventory:selectionChanged',1)
        assert(attente() and #m:recus('gf_core:updateWeapons')==0)
        if cas=='lobby' or cas=='retour' then
            assert(m:mode(1,'lobby'))
            if cas=='retour' then entrer() end
        elseif cas=='mort' or cas=='réapparition' then
            if cas=='mort' then m:avancer(2500) end
            m.joueurs[1].sante=0
            m:annoncer(1)
            assert(#m:emis('gf:modeKill')==1)
            if cas=='réapparition' then
                m:avancer(2250)
                assert(#m:recus('gf_core:spawn',1)==1)
                m.joueurs[1].sante=200
            end
        elseif cas=='reconnexion' then
            m:quitter(1)
            m:joueur(1)
            m:client(1,'gf_core:ready')
        elseif cas=='deuxième choix' then
            m:natif('gf_inventory:selectionChanged',1)
            T.equal(#m:recus('gf_core:updateWeapons',1),1,'le dernier choix est prêt en premier')
        end
        m:avancer(cas=='mort' and 500 or 3000)
        local titre=point..', '..cas
        T.check(not attente(), 'fin du rappel, '..titre)
        T.equal(#m:recus('gf_core:updateWeapons',1), (cas=='stable' or cas=='deuxième choix') and 1 or 0,
            'aucune ancienne sélection réappliquée, '..titre)
        T.equal(table.concat(m.erreurs,' | '),'','aucune erreur, '..titre)
    end
end

-- Le mode peut également se terminer pendant une lecture sans respawn.
for _,action in ipairs({'GiveWeapons','UpdateWeapons'}) do
    for _,cas in ipairs({'stable','refus','mode arrêté','apparition'}) do
        local m, _, attente = partie('accessoires')
        local valide = true
        local function verifier()
            if cas=='mode arrêté' and not valide then error('ressource arrêtée') end
            return valide
        end
        local commande = coroutine.wrap(function()
            if action=='GiveWeapons' then
                m:exporte('gf_core',action,1,{'dbcarrot'},100,verifier)
            else
                m:exporte('gf_core',action,1,{'dbcarrot'},verifier)
            end
        end)
        commande()
        assert(attente())
        if cas=='apparition' then m:exporte('gf_core','Spawn',1,{x=1,y=2,z=3})
        elseif cas~='stable' then valide=false end
        commande()
        local event = action=='GiveWeapons' and 'gf_core:giveWeapons' or 'gf_core:updateWeapons'
        T.equal(#m:recus(event,1),cas=='stable' and 1 or 0,action..', '..cas)
        T.equal(#m:emis('gf:armourGranted'),action=='GiveWeapons' and cas=='stable' and 1 or 0,
            'gilet uniquement sur une demande valide')
    end
end
-- Les anciens appelants sans rappel de mode doivent bénéficier des mêmes
-- contrôles de vie et de priorité que ceux qui fournissent une condition.
for _, action in ipairs({'GiveWeapons','UpdateWeapons'}) do
    for _, cas in ipairs({'stable','choix suivant','mort','mode sans apparition','validation suspendue'}) do
        local m, _, attente = partie('accessoires')
        local condition
        if cas=='validation suspendue' then
            condition=function()
                if not attente() then coroutine.yield('vérification') end
                return true
            end
        end
        local commande=coroutine.wrap(function()
            if action=='GiveWeapons' then m:exporte('gf_core',action,1,{'dbcarrot'},88,condition)
            else m:exporte('gf_core',action,1,{'dbcarrot'},condition) end
        end)
        local premier=commande()
        if cas=='validation suspendue' then
            if premier~='vérification' then assert(commande()=='vérification') end
        else assert(attente()) end
        if cas=='choix suivant' or cas=='validation suspendue' then
            m:exporte('gf_core','GiveWeapons',1,{'appistol'},75)
        elseif cas=='mort' then
            m.joueurs[1].sante=0
            m:annoncer(1)
            assert(#m:emis('gf:modeKill')==1)
        elseif cas=='mode sans apparition' then
            m.appelant='gf_admin'
            assert(m:mode(1,'staff'))
            T.equal(#m:recus('gf_core:spawn',1),0,'pas de nouvelle vie pour le changement de mode')
        end
        commande()
        local dons=m:recus('gf_core:giveWeapons',1)
        local changements=m:recus('gf_core:updateWeapons',1)
        local nouveau=cas=='choix suivant' or cas=='validation suspendue'
        T.equal(#dons+#changements,(nouveau or cas=='stable') and 1 or 0,action..', '..cas)
        T.equal(#m:emis('gf:armourGranted'),#dons,'aucune attribution de gilet isolée')
        if nouveau then
            T.equal(dons[1][1][1].name,'WEAPON_APPISTOL','dernier choix conservé')
            T.equal(dons[1][2],75,'gilet de la nouvelle demande')
        elseif cas=='stable' and action=='GiveWeapons' then
            T.equal(#dons[1][1],1,'le don explicite ne complète pas avec les choix par défaut')
        end
    end
end

-- L'intention existe avant la lecture ou l'écriture SQL. Sa persistance
-- pour le compte et sa remise immédiate en jeu sont indépendantes.
for _, point in ipairs({'lecture','file','écriture','accessoires'}) do
    for _,cas in ipairs({'stable','lobby','retour','réapparition','reconnexion'}) do
        local jeton, attente, ecritures = 'initiale',false,0
        local db = {
            Pret = function() return true end,
            Session = function() return 'fivem:20001',jeton,2 end,
            MemeSession = function(_,id,t) return id=='fivem:20001' and t==jeton end,
            Route = function(uid) if uid==2 then return 1 end end,
        }
        local function delai()
            attente=true
            coroutine.yield(3000)
            attente=false
        end
        local sql = {
            single={await=function() if point=='lecture' or point=='file' then delai() end end},
            query={await=function() return {} end},
            prepare={await=function(q,params)
                if q:match('INSERT INTO gf_player_loadout') or q:match('INSERT INTO gf_weapon_accessories') then
                    assert(params[1]=='fivem:20001')
                    ecritures=ecritures+1
                    if point=='écriture' or point=='accessoires' then delai() end
                end
                return 1
            end},
        }
        local m=M.nouveau({'gf_core','gf_inventory','gf_domination'},{exports={gf_db=db},
            globals={gf_inventory={MySQL=sql,GlobalState={},json={encode=function() return '{}' end}}}})
        m:joueur(1)
        m:client(1,'gf_core:ready')
        local function entrer()
            m.appelant='gf_lobby'
            assert(m:exporte('gf_domination','PrepareMatch',{{1}},'nuketown',true))
            m.appelant=nil
            assert(m:mode(1,'domination'))
        end
        entrer()
        m:avancer(5250)
        m:vider()
        if point=='file' then
            m:client(1,'gf_inventory:requestLocker')
            assert(attente)
        end
        if point=='accessoires' then m:client(1,'gf_inventory:setAccessories','special',{})
        else m:client(1,'gf_inventory:equip',1,'appistol') end
        assert(attente and #m:recus('gf_core:updateWeapons')==0,table.concat(m.erreurs,' | '))
        if point=='file' then m:client(1,'gf_inventory:equip',1,'special') end
        if point=='écriture' then
            m:avancer(400)
            m:client(1,'gf_inventory:equip',1,'special')
        end
        if cas=='lobby' or cas=='retour' then
            assert(m:mode(1,'lobby'))
            if cas=='retour' then entrer() end
        elseif cas=='réapparition' then
            m.joueurs[1].sante=0
            m:annoncer(1)
            m:avancer(2250)
            assert(#m:recus('gf_core:spawn',1)==1)
            m.joueurs[1].sante=200
        elseif cas=='reconnexion' then
            m:quitter(1)
            jeton='nouvelle'
            m:joueur(1)
            m:client(1,'gf_core:ready')
        end
        m:avancer(3000)
        local titre=point..', '..cas
        T.equal(table.concat(m.erreurs,' | '),'','SQL simulé, '..titre)
        local lecture=point=='lecture' or point=='file'
        T.equal(ecritures,cas=='reconnexion' and lecture and 0 or 1,'persistance du choix, '..titre)
        T.equal(#m:emis('gf_inventory:selectionChanged'),cas=='stable' and 1 or 0,'remise de la vie actuelle, '..titre)
        T.equal(#m:recus('gf_core:updateWeapons',1),cas=='stable' and 1 or 0,'aucune arme tardive, '..titre)
        if cas~='reconnexion' and point~='accessoires' then
            T.equal(m:exporte('gf_inventory','GetEquipped',1)[1],'appistol','cache actualisé, '..titre)
        end
    end
end
T.finish('Casier, demandes et vies')
