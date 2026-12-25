-- Le vrai préchargement du casier peut se terminer après la reprise du mode.
local T=dofile('tests/lua/lib/assert.lua')
local M=dofile('tests/lua/lib/monde.lua')

local function verifier(etape,delai)
    local panne,jeton,suspens,cmd=false,'visite',0,{}
    local function session() if not panne then return 'fivem:500031',jeton,31,true end end
    local db={Session=session,Route=function() return 7 end,Pret=function() return not panne end}
    db.MemeSession=function(src,id,cle) local compte,actuel=session(src) return id==compte and cle==actuel end
    local mysql={
        query={await=function(sql)
            if sql:match('FROM gf_player_weapons ') then
                if suspens>0 then coroutine.yield(suspens) end
                return {{weapon_id='dbcarrot'}}
            end
            return {}
        end},
        single={await=function(sql)
            if sql:match('gf_player_loadout') then return {slot1='dbcarrot',slot2='appistol'} end end},
    }
    local m=M.nouveau({'gf_core','gf_inventory','gf_redzone'},{
        exports={gf_db=db}, identifiants=function() return {'fivem:500031'} end,
        globals={gf_inventory={MySQL=mysql,GlobalState={}},gf_redzone={RegisterCommand=function(n,f) cmd[n]=f end}},
    })
    m:joueur(7)
    assert(m:mode(7,'lobby'))
    m:client(7,'playerJoining')
    m:avancer(500)
    local initial=m:exporte('gf_inventory','GetEquipped',7)
    assert(initial[1]=='dbcarrot',table.concat(m.erreurs,' | '))
    if etape~='entrée' then assert(m:mode(7,'redzone')) end
    m:avancer(9100)
    if etape=='retour' then
        m.joueurs[7].sante=0 m:client(7,'baseevents:onPlayerDied')
        assert(#m:emis('gf:modeKill')==1)
    end
    m:vider()
    panne=true m:natif('onResourceStop','gf_db')
    if etape=='rotation' then cmd.nextmap(0,{}) end
    if etape=='entrée' then assert(m:mode(7,'redzone')) end
    assert(#m:recus('gf_core:spawn',7)==0)
    suspens=delai
    panne=false jeton='technique'
    m:natif('gf_db:sessionRouverte',7,session(7))
    m:avancer(delai+10000)
    local current=m:exporte('gf_inventory','GetEquipped',7)
    local spawns=m:recus('gf_core:spawn',7)
    local vie=spawns[1] and spawns[1][1] or {}
    local titre=etape..' avec délai de '..delai..' ms'
    T.equal(table.concat(m.erreurs,' | '),'','sans erreur '..titre)
    T.equal(current[1],'dbcarrot','choix enregistré '..titre)
    T.equal(#spawns,1,'une apparition '..titre)
    T.equal(((vie.weapons or {})[1] or {}).name,'WEAPON_DBCARROT','bonne remise '..titre)
    T.equal(#m:recus('gf_core:updateWeapons',7),0,'pas de rattrapage tardif '..titre)
end

for _,etape in ipairs({'rotation','entrée','retour'}) do
    for _,delai in ipairs({0,900,4500,10000,10001,14001}) do verifier(etape,delai) end
end

T.finish('Redzone et relecture réelle du casier')
