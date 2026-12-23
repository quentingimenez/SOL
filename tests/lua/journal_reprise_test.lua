local T=dofile('tests/lua/lib/assert.lua')
local serveur=dofile('tests/lua/lib/serveur_journal.lua')

local function verifier(d,n,sujet)
    T.equal(#d.lignes,n,sujet)
    for i,ligne in ipairs(d.lignes) do
        assert(ligne.donnees.detail.numero==i,'ordre des lignes '..sujet..' '..i)
    end
    for _,taille in ipairs(d.lots) do assert(taille<=200 and taille>0,'taille du lot') end
end

for _,n in ipairs({0,1,200,201,401}) do
    for _,panne in ipairs({false,true}) do
        local s,d=serveur()
        d.panne=panne
        s:ajouter(n)
        s:emit('onResourceStop','gf_menu')
        T.equal(#d.lignes,0,'arrêt d’une autre ressource')
        s:arreter()
        verifier(d,panne and 0 or n,'arrêt '..n)
        d.panne=false
        local suite=serveur(d)
        suite:tour()
        verifier(d,n,'reprise '..n)
        suite:arreter()
        serveur(d):tour()
        verifier(d,n,'deuxième redémarrage '..n)
    end
end

for _,cause in ipairs({'exception','incomplet','nil','acquittement'}) do
    local s,d=serveur()
    d.echec=cause
    s:ajouter(201)
    for _=1,5 do s:tour() end
    s:ajouter(200,201)
    s:arreter()
    verifier(d,cause=='acquittement' and 200 or 0,'panne '..cause)
    T.check(not d.divulgation,'paramètres privés inaccessibles au journal d’erreur du pilote '..cause)
    d.echec=nil
    local reprise=serveur(d)
    reprise:tour()
    reprise:arreter()
    verifier(d,401,'reprise '..cause)
    serveur(d):tour()
    verifier(d,401,'pas de doublon après '..cause)
end

do
    local s,d=serveur()
    s:ajouter(401)
    d.retard=1200
    s:arreter()
    T.check(d.essais==1,'délai borné à l’arrêt')
    d.retard=nil
    serveur(d):tour()
    verifier(d,401,'arrêt trop court')
end

do
    local s,d=serveur()
    s:ajouter(401)
    d.bloquer=true
    s:tour()
    s:arreter()
    verifier(d,0,'aucune seconde écriture concurrente')
    serveur(d):tour()
    verifier(d,401,'tentative suspendue récupérée')
    s:tour()
    verifier(d,401,'réponse tardive après arrêt')
end

do
    local s,d=serveur()
    s:ajouter(401)
    d.panne=true
    s:arreter()
    local copie={}
    for path,contenu in pairs(d.fichiers) do copie[path]=contenu end
    T.check(next(copie)~=nil,'repli persistant')
    local suivant=serveur(d)
    d.disque='tronque'
    suivant:ajouter(2,401)
    suivant:arreter()
    for path,contenu in pairs(copie) do
        T.equal(d.fichiers[path],contenu,'dernière copie vérifiée intacte')
    end
    T.check(table.concat(d.logs,' '):find('perdu')~=nil,'perte signalée si disque et SQL indisponibles')
    d.disque,d.panne=nil,false
    serveur(d):tour()
    verifier(d,401,'copie antérieure relue')
end

do
    local s,d=serveur()
    s:ajouter(2000)
    s:tour()
    T.check(#d.lignes>=401 and #d.lignes<=1000,'rattrapage limité par passage')
    for _=1,3 do s:tour() end
    verifier(d,2000,'rattrapage complet')
end

-- Le premier appel SQL ne reviendra jamais. La boucle doit continuer,
-- y compris après un premier passage réussi et une nouvelle arrivée.
do
    local s,d=serveur()
    d.bloquer=true
    s:ajouter(1001)
    s:tour()
    s:advance(35000)
    for _=1,3 do s:advance(2000) end
    s:ajouter(300,1001)
    s:advance(2000)
    verifier(d,1301,'aucune réponse de la première tentative')
end

-- Un pilote suspendu ne doit empêcher ni la fin de l'arrêt ni son bilan.
for _,disque in ipairs({'normal','erreur'}) do
    local s,d=serveur()
    d.bloquer,d.disque=true,disque
    s:ajouter(201)
    local co=coroutine.create(function() s:arreter() end)
    assert(coroutine.resume(co))
    T.equal(coroutine.status(co),'dead','aucune attente SQL à l’arrêt '..disque)
    local logs=table.concat(d.logs,' ')
    T.check(logs:find('201') and logs:find(disque=='erreur' and 'perdu' or 'reprise'),
        'bilan fourni même si SQL ne répond plus '..disque)
    if disque=='normal' then serveur(d):tour() verifier(d,201,'copie autonome') end
end

-- Ne pas écraser une sauvegarde manifestement invalide.
do
    local _,d=serveur()
    local invalide='{"format":1,"version":999,"nombre":1,"lots":[]}'
    d.fichiers['reprise/a.json']=invalide
    local s=serveur(d)
    d.panne=true
    s:ajouter(1)
    s:arreter()
    T.equal(d.fichiers['reprise/a.json'],invalide,'copie illisible préservée')
    T.check(table.concat(d.logs,' '):find('illisible')~=nil,'erreur de lecture signalée')
end

T.finish('Vidange et reprise du journal')
