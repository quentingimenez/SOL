-- Une place par UID. Le second index sert seulement à retrouver la place
-- depuis une adresse fournie par le moteur. Ces fiches restent sur le serveur.
GfAttackVisites = {}
local M, P = GfAttackVisites, GfParticipants
local core = exports.gf_core
local places, contacts = {}, {}
M.lire = P.capturer

function M.presente(src, visite)
    if not visite or GetResourceState('gf_db') ~= 'started' then return false end
    local ok, present = pcall(function() return exports.gf_db:MemeSession(src, visite.compte, visite.jeton) end)
    return ok and present == true
end

function M.place(partie, uid)
    local p = places[uid]
    if p and p.partie == partie and p.entree then return p end
end

function M.contact(src)
    return contacts[src]
end

function M.occupe(p)
    return p and p.entree and places[p.visite.uid] == p and contacts[p.route] == p
end

function M.active(p)
    return M.occupe(p) and P.presente(p.route, p.visite)
end

function M.retirer(p, refuser)
    if not p or contacts[p.route] ~= p then return end
    local uid = p.visite.uid
    if places[uid] == p then places[uid] = nil end
    if p.partie then
        p.partie.reservations[uid] = nil
        p.partie.etat.groupes[uid] = nil
    end
    -- Un transfert retardé ne doit pas retomber dans le monde de test.
    -- Une nouvelle réservation validée peut remplacer ce refus.
    contacts[p.route] = refuser and { route = p.route, visite = p.visite, refuse = true } or nil
end

function M.deconnexion(src)
    local p = contacts[src]
    if not p then return end
    local v = p.visite
    P.depart(src, v, function()
        if contacts[src] ~= p or p.visite ~= v then return end
        if p.entree then p.partie.leave(p) end
        M.retirer(p)
    end)
end

function M.vider()
    places, contacts = {}, {}
end

local function libre(p, maintenant)
    return not p or p.refuse or (not p.entree and
        (maintenant >= p.fin or P.statut(p.route, p.visite) == false))
end

function M.expirer()
    local t
    for _, p in pairs(contacts) do
        if p.fin then
            t = t or GetGameTimer()
            if t >= p.fin then M.retirer(p, true) end
        end
    end
end

-- Les joueurs déjà entrés et les transferts en cours se partagent la
-- capacité d'une seule instance. Ne pas compter les places à remplacer.
function M.restantes(partie, candidats, t)
    local n = Config.MaxPlayers - AttackRules.nombreJoueurs(partie.etat)
    for uid, p in pairs(partie.reservations) do
        if (not candidats or not candidats[uid]) and not libre(p, t or GetGameTimer()) then n = n - 1 end
    end
    return n
end

function M.annuler(partie)
    partie.force, partie.lancement = false, nil
    for _, p in pairs(partie.reservations) do M.retirer(p, true) end
end

-- Le lobby projette ses escouades en adresses au dernier instant. Capturer
-- les visites avant tout appel à une autre ressource et tout valider avant
-- d'échanger une réservation prouvée caduque.
function M.reserver(partie, escouades, force, cle, preparer)
    local etat, demande, etape = partie.etat, partie.lancement, partie.etape
    if not AttackRules.estOuvert(etat) or (force ~= nil and type(force) ~= 'boolean') then return false end
    if partie.bucket == Config.Bucket and (demande or force)
        and (not force or not demande or demande.cle ~= cle or next(demande.groupe)) then return false end
    local groupes, candidats, n = P.groupes(escouades, Config.MaxPlayers - AttackRules.nombreJoueurs(etat))
    if not groupes then return false end
    if preparer and not preparer() then return false end
    for _, p in pairs(candidats) do
        if core:GetMode(p.route) ~= 'lobby' then return false end
    end
    local t = GetGameTimer()
    if partie.etape ~= etape or partie.lancement ~= demande or (demande and next(demande.groupe)) then return false end
    for uid, p in pairs(candidats) do
        if not P.presente(p.route, p.visite) or not libre(places[uid], t)
            or not libre(contacts[p.route], t) then return false end
    end
    if n > M.restantes(partie, candidats, t) then return false end
    for uid, p in pairs(candidats) do
        M.retirer(places[uid], true)
        M.retirer(contacts[p.route])
        p.partie, p.fin = partie, t + 5000
        places[uid], contacts[p.route], partie.reservations[uid] = p, p, p
        if demande then demande.groupe[uid] = p end
    end
    AttackRules.definirGroupes(etat, groupes)
    return true
end

-- La partie principale permet aussi une entrée directe, sans réservation.
-- Une promesse existante reste liée à la visite exacte qui l'a demandée.
function M.entrer(principale, src)
    local p = contacts[src]
    if p and p.entree then
        if P.statut(src, p.visite) ~= false then return end
        p.partie.leave(p, true)
        if p.partie ~= principale then
            core:SetMode(src, 'lobby')
            return
        end
        p = nil
    end
    if p then
        if p.refuse or GetGameTimer() >= p.fin or not P.presente(src, p.visite) then
            M.retirer(p)
            core:SetMode(src, 'lobby')
            return
        end
        p.partie.reservations[p.visite.uid] = nil
        p.fin = nil
    else
        local v = M.lire(src)
        if not v or places[v.uid] or M.restantes(principale) <= 0 then
            core:SetMode(src, 'lobby')
            return
        end
        p = { visite = v, route = src, partie = principale }
        places[v.uid], contacts[src] = p, p
    end
    p.entree, p.vie = true, {}
    p.partie.join(p)
end

-- Une réouverture ou la disparition d'une visite invalide aussi un tableau
-- dont les compteurs n'ont pas bougé.
function M.parcourir(etat, agir)
    local changement = false
    for uid, equipe in pairs(etat.equipes) do
        local st = etat.stats[uid]
        local present = M.active(st.place)
        if st.diffusion ~= present then
            st.diffusion = present
            changement = true
        end
        if present then agir(st.place.route, equipe, st, uid) end
    end
    return changement
end

local function reprendre(p)
    local suite, vie = p.suite, p.vie
    p.suite, p.reprise = nil, vie
    for _, action in ipairs(suite) do action() end
    if p.reprise == vie then p.reprise = nil end
end

-- Une visite remplacée quitte la manche comme lors d'un départ ordinaire.
-- Le forfait se décide après le dernier retrait, même si les deux camps se vident.
function M.actualiser(etat, livrer)
    local disponible, remplaces = true, {}
    for _, st in pairs(etat.stats) do
        local p = st.place
        local statut = P.statut(p.route, p.visite)
        if statut == false then
            remplaces[#remplaces + 1] = p
        elseif statut == nil or p.reprise == p.vie then
            disponible = false
        elseif p.suite then
            if livrer then reprendre(p) end
            disponible = false
        end
    end
    for i, p in ipairs(remplaces) do p.partie.leave(p, true, i < #remplaces) end
    return disponible
end

function M.depart(p, remplace, differerVictoire)
    local partie, uid = p.partie, p.visite.uid
    local etat = partie.etat
    if remplace or P.statut(p.route, p.visite) == false then
        TriggerEvent('gf:participationRetiree', {
            mode = 'attack', instance = partie.bucket, joueur = p.visite, equipe = etat.equipes[uid],
        })
        M.retirer(p)
    end
    return AttackRules.depart(etat, uid, GetGameTimer(), differerVictoire)
end

local function confirmer(etat, p)
    if p then return P.confirmer(p.route, p.visite, etat.equipes[p.visite.uid]) end
end

function M.mort(etat, victime, tueur, depart)
    local cible = confirmer(etat, victime)
    if cible == false then return {} end
    local auteur = confirmer(etat, tueur)
    victime.vie, victime.suite = {}, nil
    -- Une identité indisponible ne doit pas bloquer le retour du mort.
    local credit = auteur and cible and auteur.uid
    local effets = AttackRules.mort(etat, victime.visite.uid, credit, GetGameTimer(), depart, not cible)
    return effets, cible, auteur
end

local numero = 0

function M.demande()
    numero = numero + 1
    return { cle = ('%s-%s'):format(GetGameTimer(), numero), groupe = {} }
end

function M.liberer(partie)
    local demande = partie.lancement
    partie.lancement = nil
    if not demande then return end
    for uid, p in pairs(demande.groupe) do
        if partie.reservations[uid] == p then M.retirer(p, true) end
    end
end

-- Il faut retrouver la place d'au moins un membre du groupe effectivement
-- arrivé. Une nouvelle inscription du même UID est une autre place.
function M.transferes(etat, partie, demande)
    if partie.lancement ~= demande or not AttackRules.estOuvert(etat) then return false end
    local arrive = false
    for _, p in pairs(demande.groupe) do
        if M.occupe(p) then
            local statut = P.statut(p.route, p.visite)
            if statut == nil then return false end
            if statut then arrive = true end
        end
    end
    M.liberer(partie)
    return arrive
end

function M.differer(etat, p, delai, fn)
    local uid, manche, phase = p.visite.uid, etat.manche, etat.phase
    local rappel = {}
    p.rappel = rappel
    function rappel.agir()
        if not rappel.pret or p.rappel ~= rappel or not M.active(p) then return end
        p.rappel = nil
        if etat.manche ~= manche then return end
        -- Les transitions sélection -> placement -> combat ne génèrent
        -- aucune apparition. Un décès en préparation reste à traiter.
        if etat.phase == phase or ((phase == 'select' or phase == 'place')
            and (etat.phase == 'place' or etat.phase == 'live')) then fn(uid) end
    end
    SetTimeout(delai, function()
        rappel.pret = true
        rappel.agir()
    end)
end

function M.reouvrir(src, compte, jeton)
    local p = contacts[src]
    local nouvelle = M.lire(src)
    if not nouvelle or nouvelle.compte ~= compte or nouvelle.jeton ~= jeton then return end
    if not M.occupe(p) then
        -- Le noyau a pu basculer le mode juste avant une coupure du registre.
        if core:GetMode(src) == 'attack' and contacts[src] == p and M.presente(src, nouvelle) then
            M.retirer(p)
            core:SetMode(src, 'lobby')
        end
        return
    end
    if p.visite.compte ~= compte or nouvelle.uid ~= p.visite.uid or p.visite.jeton == jeton then return end
    local etat, uid = p.partie.etat, nouvelle.uid
    p.visite = nouvelle
    TriggerEvent('gf_attack:radioTeam', src, etat.equipes[uid], p.partie.bucket)
    Player(src).state:set('gf_alive', etat.vivants[uid] == true, true)
    if p.rappel then p.rappel.agir() end
    if p.suite then reprendre(p) end
end
