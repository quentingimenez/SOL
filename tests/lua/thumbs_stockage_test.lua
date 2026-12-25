local T = dofile('tests/lua/lib/assert.lua')
local serveur = dofile('tests/lua/lib/stockage.lua')
local code = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='
local chemin = 'thumbs/weapons/TEST.png'
local prefixe = 'data:image/png;base64,'
local url = prefixe..code
local sb0=serveur('gf_thumbs',{})
local B=sb0.env.Base64
local png=assert(B.decode(code))
local function demander(sb,d)
    d.temps=(d.temps or 0)+1000
    sb:emit('gf_thumbs:request',d.temps,'weapons',{'TEST'})
    local retour=sb.sent[#sb.sent]
    assert(retour.nom=='gf_thumbs:data')
    return retour.args[4].TEST
end
local function index(sb)
    return (sb.env.GlobalState.gf_thumbs_fichiers or {}).weapons or {}
end
local mauvais={'','image',png:sub(1,8),png:sub(1,-2),png:sub(1,33)..png:sub(-12),
    png:sub(1,44)..'x'..png:sub(46),png..'abc'}
for i,v in ipairs(mauvais) do
    local fichiers={[chemin]=v}
    local sb,d=serveur('gf_thumbs',fichiers)
    T.check(not index(sb).TEST,'fichier invalide absent de l’index '..i)
    T.check(not demander(sb,d),'invalide à la lecture '..i)
    sb:emit('gf_thumbs:save','weapons','TEST',url,true)
    T.check(fichiers[chemin]==png,'automatique remplace la photo illisible '..i)
    T.equal(d:compter('gf_thumbs:updated'),1,'une mise à jour '..i)
    T.check(demander(sb,d)==url,'lisible après remplacement '..i)
    sb:emit('gf_thumbs:save','weapons','TEST',prefixe..B.encode(v),false)
    T.check(fichiers[chemin]==png,'photo illisible refusée en manuel '..i)
    T.equal(d:compter('gf_thumbs:updated'),1,'aucune mise à jour invalide '..i)
end
for _,cause in ipairs({'refus','zero','exception','tronque','renommage'}) do
    local fichiers={[chemin]=''}
    local sb,d=serveur('gf_thumbs',fichiers)
    d.panne=cause
    T.check(pcall(sb.emit,sb,'gf_thumbs:save','weapons','TEST',url,true),'pas d’exception '..cause)
    T.equal(d:compter('gf_thumbs:updated'),0,'aucune mise à jour '..cause)
    T.equal(#d.notifications,1,'erreur visible '..cause)
    T.check(fichiers[chemin]=='','disque intact '..cause)
end

do
    local images={[chemin]=''}
    local service,etat=serveur('gf_thumbs',images)
    etat.panne='incertain'
    service:emit('gf_thumbs:save','weapons','TEST',url,true)
    T.check((etat.notifications[1] or ''):find('incertain',1,true)~=nil,'photo incertaine signalée')
    T.equal(etat:compter('gf_thumbs:updated'),0,'aucune confirmation sans preuve')
    etat.panne=nil
    service:emit('gf_thumbs:save','weapons','TEST',url,true)
    T.equal(etat.ecritures,1,'protéger la sauvegarde déjà faite au retour du stockage')
    T.equal(demander(service,etat),url,'photo disponible au retour du disque')
end
for _, cas in ipairs({'commande','refus','enregistrement','arrivée'}) do
    local images={[chemin]=''}
    local service,etat=serveur('gf_thumbs',images)
    service.env.Config.AutoCapture=true
    etat.interdit=cas=='refus'
    etat.attente=function() etat.jeton='autre' etat.attente=nil end
    if cas=='enregistrement' then
        service:emit('gf_thumbs:save','weapons','TEST',url,false)
    elseif cas=='arrivée' then
        service:emit('gf_thumbs:lobbyReady')
    else
        etat.commandes.thumbs(1,{'weapons','TEST'})
    end
    T.equal(etat.attente,nil,'contrôle des droits exécuté '..cas)
    T.equal(etat.ecritures,0,'aucune photo remise par une autre visite '..cas)
    T.equal(etat.actions,0,'aucune trace inventée '..cas)
    T.equal(#etat.notifications,0,'aucune notification sur le nouvel écran '..cas)
    T.equal(#service.sent,0,'aucun envoi après réattribution '..cas)
end

do
    local service,etat=serveur('gf_thumbs',{})
    etat.arret=true
    etat.attente=function() error('pas de lecture des droits sur un registre arrêté') end
    service:emit('gf_thumbs:request',7,'weapons',{'TEST'})
    T.equal(#service.sent,0,'pas de réponse sur un registre arrêté')
    service:emit('gf_thumbs:save','weapons','TEST',url,false)
    T.equal(etat.ecritures,0,'pas de stockage sans droits vérifiables')
end

do
    local service,etat=serveur('gf_thumbs',{[chemin]=png})
    service.env.Config.AutoCapture=true
    etat.temps=10100
    service:emit('gf_thumbs:lobbyReady')
    service:emit('gf_thumbs:request',7,'weapons',{'TEST'})
    etat.jeton='réouverture'
    service:emit('gf_db:sessionRouverte',1,'fivem:83741',etat.jeton)
    service:emit('gf_thumbs:lobbyReady')
    service:emit('gf_thumbs:request',8,'weapons',{'TEST'})
    T.equal(etat:compter('gf_thumbs:data'),1,'le plafond reste actif après renouvellement explicite')
    T.equal(etat:compter('gf_thumbs:autoCapture'),1,'ne pas rouvrir le studio du même joueur')
end

for _, autre in ipairs({true,false}) do
    local service,etat=serveur('gf_thumbs',{[chemin]=png})
    service.env.Config.AutoCapture=true
    etat.temps=10100
    local function consommer()
        service:emit('gf_thumbs:lobbyReady')
        service:emit('gf_thumbs:request',7,'weapons',{'TEST'})
        service:emit('gf_thumbs:broken','weapons/TEST')
    end
    local avant=#etat.erreurs
    consommer()
    consommer()
    T.equal(etat:compter('gf_thumbs:data'),1,'limitation des requêtes')
    T.equal(etat:compter('gf_thumbs:autoCapture'),1,'limitation des demandes Photo')
    T.equal(#etat.erreurs-avant,1,'une alerte par visite')
    etat.jeton='nouvelle'
    if autre then etat.uid=9533 end
    consommer()
    T.equal(etat:compter('gf_thumbs:data'),2,'une nouvelle visite peut demander les photos')
    T.equal(etat:compter('gf_thumbs:autoCapture'),2,'le studio peut redémarrer')
    T.equal(#etat.erreurs-avant,2,'le remplaçant peut déclarer une erreur')
    service:emit('playerDropped')
    service:advance(1)
    consommer()
    T.equal(etat:compter('gf_thumbs:data'),2,'un départ tardif ne rend pas les crédits du remplaçant')
    T.equal(etat:compter('gf_thumbs:autoCapture'),2,'pas de deuxième studio après un départ tardif')
    T.equal(#etat.erreurs-avant,2,'le signalement de panne reste unique sur la visite active')
    etat.indisponible=true
    etat.temps=20100
    consommer()
    T.equal(etat:compter('gf_thumbs:data'),2,'aucune réponse sans session')
    T.equal(etat:compter('gf_thumbs:autoCapture'),2,'pas de capture sans session')
end

local fichiers={[chemin]=png}
local sb,d=serveur('gf_thumbs',fichiers)
T.check(index(sb).TEST,'photo livrée valide')
sb:emit('gf_thumbs:save','weapons','TEST',url,true)
T.equal(d.ecritures,0,'un second administrateur ne remplace jamais une photo valide')
T.check(demander(sb,d)==url,'photo disponible pour le nouvel arrivant')
T.equal(d:compter('gf_thumbs:updated'),1,'cache négatif invalidé')
-- Le projet contient plusieurs résolutions, y compris d'anciennes
-- miniatures. Toutes doivent rester compatibles.
local liste=assert(io.popen("find 'server-data/resources/[sol]/gf_thumbs/thumbs' -name '*.png' -type f"))
local n=0
for path in liste:lines() do
    local file=assert(io.open(path,'rb'))
    local bytes=file:read('a')
    file:close()
    T.check(sb.env.ThumbsIndex.pngValide(bytes),'photo livrée '..path)
    n=n+1
end
assert(liste:close() and n>0)
T.finish('Validation des miniatures')
