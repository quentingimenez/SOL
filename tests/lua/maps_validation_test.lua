local T = dofile('tests/lua/lib/assert.lua')
local J = dofile('tests/lua/lib/json.lua')
local F = dofile('tests/lua/lib/fivem.lua')
local serveur = dofile('tests/lua/lib/stockage.lua')
local function p(x,y,z) return { x=x,y=y,z=z or 1.0 } end
local function carte(nom,points)
    return {name=nom,points=points,attackSpawn=p(10,10),defenseSpawn=p(1,1)}
end
local triangle={p(0,0),p(4,0),p(0,4)}
local function sauver(m,valide,sujet)
    local fichiers={}
    local sb,d=serveur('gf_maps',fichiers)
    sb:emit('gf_maps:save','attack',m)
    local active=sb.provided.GetActiveMaps('attack')
    T.equal(#active,valide and 1 or 0,sujet)
    T.equal(d:compter(valide and 'gf_maps:saved' or 'gf_maps:error'),1,sujet..' retour éditeur')
    if not valide then T.equal(d.ecritures,0,sujet..' aucune écriture') end
    return (active[1] or {}).name
end
for _,v in ipairs({
    {'trois fois le même point',{p(0,0),p(0,0),p(0,0)}},
    {'mêmes XY et hauteurs différentes',{p(1,0,2),p(1,0,4),p(0,2),p(5,2)}},
    {'fermeture en double',{p(0,0),p(4,0),p(0,4),p(0,0)}},
    {'points alignés',{p(0,0),p(1,1),p(2,2)}},
    {'croisement à aire signée non nulle',{p(0,0),p(3,3),p(0,3),p(5,0)}},
    {'pointe sur un segment distant',{p(0,0),p(4,0),p(3,3),p(2,0),p(0,3)}},
    {'retour sur soi',{p(0,0),p(5,0),p(3,0),p(4,4),p(0,4)}},
    {'sommet non numérique',{p(0,0),p(4,0),p(3,0/0),p(0,4)}},
    {'sommet manquant',{[1]=p(0,0),[2]=p(4,0),[3]=p(0,4),[5]=p(3,3)}},
}) do sauver(carte('carte',v[2]),false,v[1]) end

for n=3,65 do
    local points,autre={},{}
    for i=1,n do
        local angle=2*math.pi*i/n
        local r=i%2==0 and 5 or 12
        points[i]=p(r*math.cos(angle)+6000,r*math.sin(angle)-5000)
        autre[n-i+1]=points[i]
    end
    for _,liste in ipairs({points,autre}) do
        sauver(carte('Zone',liste),n<=64,'contour simple de '..n..' points')
    end
end
for _,fin in ipairs({'é','🌊','界'}) do
    for _,nom in ipairs({string.rep('x',39)..fin,string.rep(fin,40)}) do
        for _,suite in ipairs({'','abcdef'}) do
            local obtenu=sauver(carte(nom..suite,triangle),true,'nom de 40 caractères')
            T.equal(obtenu,nom,'limite UTF-8 intacte')
            T.equal(obtenu and utf8.len(obtenu),40,'40 caractères Unicode')
        end
    end
end
sauver(carte('abc\255',triangle),false,'nom invalide')
sauver(carte(false,triangle),false,'nom non textuel')
sauver(carte('   <> ',triangle),false,'nom vide une fois nettoyé')
T.equal(sauver(carte(' \n<Tôt>  ',triangle),true,'nom nettoyé'),'Tôt','suppression des contrôles')

-- Vérifier le format historique avec les cartes livrées sur le serveur.
local fichier='data/maps.json'
local flux=assert(io.open(F.root()..'/server-data/resources/[sol]/gf_maps/'..fichier,'rb'))
local raw=flux:read('a')
flux:close()
local cartes=J.decode(raw)
local sb,d=serveur('gf_maps',{[fichier]=raw})
T.equal(#sb.provided.GetMaps('redzone'),#cartes.redzone,'redzones historiques')
T.equal(#sb.provided.GetMaps('attack'),#cartes.attack,'zones historiques')
sb:emit('gf_maps:save','attack',carte('Nouvelle',triangle))
T.equal(d.actions,1,'fichier historique éditable')
-- Le moteur compare les coordonnées publiées à des nombres. Les anciennes
-- cartes peuvent contenir des nombres encodés en texte ou hors des bornes.
local ancienne=carte(' Zone <> ',{p(0,0),p(4,0),p(0,'4')})
ancienne.id,ancienne.enabled='attaque1',false
ancienne.attackSpawn.h='180'
ancienne.defenseSpawn.z=3000
local brut=J.encode({redzone={},attack={ancienne}})
local fichiers={[fichier]=brut}
local moteur=serveur('gf_maps',fichiers)
local zone=moteur.provided.GetMaps('attack')[1]
T.equal(zone.points[3].y,4,'coordonnée du contour numérique')
T.equal(zone.attackSpawn.h,180,'orientation numérique')
T.equal(zone.defenseSpawn.z,2500,'coordonnée bornée')
T.equal(zone.name,'Zone','nom validé au chargement')
T.equal(zone.id,'attaque1','ID historique inchangé')
T.equal(#moteur.provided.GetActiveMaps('attack'),0,'désactivation historique')
T.equal(fichiers[fichier],brut,'lecture sans écriture implicite')
moteur:emit('gf_maps:setEnabled','attack','attaque1',true)
T.equal(serveur('gf_maps',fichiers).provided.GetActiveMaps('attack')[1].points[3].y,4,'rechargement de la zone')
T.finish('Contours et noms de carte')
