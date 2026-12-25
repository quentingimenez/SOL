-- Les licences et les identifiants externes ne sont jamais envoyés à la NUI.
local core = exports.gf_core
local V = GfVisites
local function enregistrer(v, present)
    local id, compte, uid = v.route, v.compte, v.uid
    local nom = GetPlayerName(id)
    if not present() or not nom or not exports.gf_db:Pret() then return end
    nom = TexteAdmin.tronquer(nom, 64)
    local profil = exports.gf_lobby:GetCfxProfile(id)
    if not present() then return end
    local avatar = profil and profil.avatar or nil
    if type(avatar) ~= 'string' or not avatar:match('^https://') or #avatar > 512 then avatar = nil end
    -- L'admission a déjà résolu ou créé l'UID dans sa transaction.
    local ligne = MySQL.single.await('SELECT avatar FROM gf_annuaire WHERE identifier = ?', { compte })
    if not ligne or not present() then return end
    local nombre = MySQL.update.await([[UPDATE gf_annuaire SET pseudo=?, avatar=COALESCE(NULLIF(?,''),avatar)
        WHERE uid=? AND identifier=?]], { nom, avatar or '', uid, compte })
    if type(nombre) ~= 'number' or not present() then return end
    v.profil = { uid = uid, nom = nom, photo = avatar or ligne.avatar }
    return true
end

-- Profil public commun au panneau, aux étiquettes et au menu Échap.
local function profilPublic(id)
    local v = V.contact(id)
    local entree = v and v.profil
    if not entree or not v.presente() then return end
    local cfx = exports.gf_lobby:GetCfxProfile(id)
    if not v.presente() then return end
    return { uid = entree.uid, nom = GetPlayerName(id) or entree.nom, avatar = (cfx and cfx.avatar) or entree.photo }
end
exports('GetPublicProfile', profilPublic)

RegisterNetEvent('gf_admin:demandeIdentites', function(numero)
    if type(numero) ~= 'number' or numero % 1 ~= 0 or numero < 1 or numero > 2147483647 then return end
    local id = tonumber(source)
    if not Service.actif(id) then return end
    local v = V.lire(id)
    local now = GetGameTimer()
    if not v or not v.presente() or now < (v.prochaineRequete or 0) then return end
    v.prochaineRequete = now + 1000
    if not core:Peut(id,'panneau') or not v.presente() or not Service.actif(id) then return end
    local profils, ids = {}, {}
    for _, joueur in ipairs(GetPlayers()) do
        local cible = V.contact(tonumber(joueur))
        if cible and cible.profil and GetPlayerRoutingBucket(cible.route) == GetPlayerRoutingBucket(id) then
            profils[cible] = profilPublic(cible.route)
        end
    end
    if not v.presente() or not Service.actif(id) then return end
    for cible, profil in pairs(profils) do
        if cible.presente() and GetPlayerRoutingBucket(cible.route) == GetPlayerRoutingBucket(id) then
            local ped = GetPlayerPed(tostring(cible.route))
            local reseau = ped ~= 0 and NetworkGetNetworkIdFromEntity(ped)
            if reseau and reseau > 0 then ids[tostring(reseau)] = profil end
        end
    end
    TriggerClientEvent('gf_admin:identites',id,ids,numero)
end)

local function indexer(v)
    if not v or not v.presente() then return end
    local id = v.route
    local ticket = {}
    v.lecture = ticket
    local function courant() return v.lecture == ticket and v.presente() end
    CreateThread(function()
        for _ = 1, 25 do
            if not courant() or not GetPlayerName(id) then return end
            local ok, entree = pcall(enregistrer, v, courant)
            if ok and entree then return end
            Wait(1200)
        end
    end)
end

-- Un profil du lobby en cache peut arriver avant la réouverture du
-- registre. Celle-ci doit d'abord restituer la caméra et le service.
GfDroitsAdmin.indexer = indexer
AddEventHandler('playerJoining', function() indexer(V.lire(tonumber(source))) end)
AddEventHandler('gf_lobby:profilDisponible', function(id) indexer(V.contact(id)) end)
CreateThread(function()
    for _, id in ipairs(GetPlayers()) do indexer(V.lire(tonumber(id))) end
end)

function Service.photo(id, uid)
    local v = V.contact(id)
    if v and v.uid == uid and v.profil and v.presente() then return v.profil.photo end
end

RegisterNetEvent('gf_admin:libererInvite', function(uid)
    local src = tonumber(source)
    if type(uid) ~= 'number' or not Service.actif(src) then return end
    local present, _, agent = GfDroitsAdmin.garde(src)
    if not present() then return end
    local permanence = agent.permanence
    local cible, invite = GfDroitsAdmin.route(uid)
    if not cible then return end
    local invitation = invite.invitation
    local function actuelle()
        return present() and agent.permanence == permanence and Service.actif(src)
            and invite.presente() and invite.invitation == invitation
            and core:GetMode(cible) == 'staff' and Service.invite(cible)
    end
    if not actuelle() or not core:Peut(src, 'bring', cible) or not actuelle() then return end
    local tracer = GfAudit.preparer(src, 'retour', cible)
    if not actuelle() or not core:SetMode(cible, 'lobby') then return end
    tracer('Retour à l’accueil')
    if present() then core:Notify(src,'Joueur renvoyé à l’accueil.') end
end)

-- L'UID ne change pas lors du rattachement. Les traces historiques gardent
-- leur identifiant original. Une sanction portant déjà un Cfx lui reste liée.
local joueur = ' gf_annuaire p LEFT JOIN gf_comptes c ON c.identifier = p.identifier '
local concerne = [[(b.fivem = SUBSTRING(p.identifier,7) AND p.identifier LIKE 'fivem:%'
    OR b.fivem IS NULL AND c.ancienne_licence=CONCAT('license:',b.license)
    OR p.identifier=CONCAT('license:',b.license) AND NOT EXISTS (
        SELECT 1 FROM gf_annuaire a WHERE a.identifier=CONCAT('fivem:',b.fivem)
    ))]]
local projection = [[SELECT p.uid,p.pseudo,p.avatar, EXISTS(
    SELECT 1 FROM gf_bans b WHERE ]] .. concerne .. [[
    AND b.levee_ts IS NULL AND (b.expire_ts IS NULL OR b.expire_ts>UNIX_TIMESTAMP())
) AS banni FROM ]] .. joueur

local historique = {
    ban = [[SELECT 'Ban' AS nature, b.cree_ts AS dateTs, b.raison, b.auteur_nom AS auteur,
        b.expire_ts AS expiration, b.levee_ts AS levee, b.levee_par_nom AS responsable, b.id AS numero
        FROM ]] .. joueur .. ' JOIN gf_bans b ON ' .. concerne .. ' WHERE p.uid=?',
    avertir = [[SELECT 'Avertissement' AS nature, cree_ts AS dateTs, raison, auteur,id AS numero
        FROM gf_avertissements WHERE uid=?]],
    kick = [[SELECT 'Expulsion' AS nature,UNIX_TIMESTAMP(l.created_at) AS dateTs,l.details AS raison,
        l.admin_name AS auteur,l.id AS numero FROM ]] .. joueur .. [[ JOIN gf_admin_log l
        ON l.target_identifier IN (p.identifier,c.ancienne_licence) WHERE p.uid=? AND l.action='kick']]
}

local joueurBanni = [[FROM gf_bans b
LEFT JOIN gf_annuaire a ON a.identifier=CONCAT('fivem:',b.fivem)
LEFT JOIN gf_comptes c ON b.fivem IS NULL AND c.ancienne_licence=CONCAT('license:',b.license)
LEFT JOIN gf_annuaire p ON p.identifier=COALESCE(a.identifier,c.identifier,CONCAT('license:',b.license))
]]
local global = [[
SELECT 'Ban' AS nature, b.cree_ts AS dateTs, b.raison, b.auteur_nom AS auteur,
       b.id AS numero, p.uid, b.nom_joueur AS pseudo
]] .. joueurBanni .. [[
UNION ALL
SELECT 'Débannissement',b.levee_ts,CONCAT('Ban #',b.id),b.levee_par_nom,b.id,p.uid,b.nom_joueur
]] .. joueurBanni .. [[WHERE b.levee_ts IS NOT NULL
UNION ALL
SELECT 'Avertissement',a.cree_ts,a.raison,a.auteur,a.id,p.uid,p.pseudo
FROM gf_avertissements a JOIN gf_annuaire p ON p.uid=a.uid
UNION ALL
SELECT 'Expulsion',UNIX_TIMESTAMP(l.created_at),l.details,l.admin_name,l.id,p.uid,l.target_name
FROM gf_admin_log l LEFT JOIN gf_comptes c ON c.ancienne_licence=l.target_identifier
LEFT JOIN gf_annuaire p ON p.identifier=COALESCE(c.identifier,l.target_identifier) WHERE l.action='kick'
ORDER BY dateTs DESC,nature,numero DESC LIMIT 13 OFFSET ?
]]

local function traiter(src, req, present, cibleInitiale)
    local numero = math.tointeger(tonumber(req.page) or 1) or 1
    numero = math.max(1,math.min(numero,10000))
    if req.action == 'historique' then
        local lignes = MySQL.query.await(global, { (numero-1)*12 })
        local suite = #lignes > 12
        lignes[13] = nil
        return { lignes = lignes, suite = suite, page = numero }
    end
    if req.action == 'recherche' then
        if type(req.q) ~= 'string' or #req.q > 256 then return end
        local q = req.q:match('^%s*(.-)%s*$')
        local uid = tonumber(q:match('^#?(%d+)$') or '') or 0
        local liste = MySQL.query.await(projection .. [[WHERE p.uid=? OR LOCATE(?,p.pseudo)>0
            ORDER BY (p.uid=?) DESC,p.uid DESC LIMIT 40]], { uid, q, uid })
        return { liste = liste }
    end
    local uid = tonumber(req.uid)
    if not uid or uid < 1 or uid % 1 ~= 0 or uid > 4294967295 then return end
    local id = MySQL.scalar.await('SELECT identifier FROM gf_annuaire WHERE uid=?', { uid })
    if not id or not present() then return { erreur = 'Profil introuvable.' } end
    local message
    if req.action == 'avertir' then
        if type(req.raison) ~= 'string' or #req.raison > 640 then return end
        local raison = TexteAdmin.nettoyer(req.raison, 160)
        if raison == '' then return { erreur = 'Indique un motif.' } end
        if not core:PeutAvertir(src,id) or not present() or not Service.actif(src) then
            return { erreur = 'Action refusée pour ce joueur ou ce grade.' }
        end
        -- Le dossier peut être hors ligne. Une reconnexion n'autorise
        -- jamais à notifier la nouvelle visite pour la demande en cours.
        local ciblePresente = cibleInitiale and cibleInitiale.compte == id and cibleInitiale.presente
        local cible = ciblePresente and ciblePresente() and cibleInitiale.route or nil
        local tracer = GfAudit.preparer(src, 'avertissement', cible)
        if not present() or not Service.actif(src) then return end
        local numeroAvis = MySQL.insert.await('INSERT INTO gf_avertissements (uid,auteur,raison,cree_ts) VALUES (?,?,?,UNIX_TIMESTAMP())',
            { uid, TexteAdmin.tronquer(GetPlayerName(src), 64), raison })
        if not numeroAvis or numeroAvis <= 0 then return { erreur = 'Avertissement non enregistré.' } end
        tracer(('#%d · %s'):format(uid,raison))
        if cible and ciblePresente() then core:Notify(cible, 'Avertissement du staff · ' .. raison) end
        message = 'Avertissement enregistré.'
    end
    if not present() then return end
    local page = numero
    local fiche = MySQL.single.await(projection .. 'WHERE p.uid=?', { uid })
    if not present() then return end
    local filtre = req.action == 'avertir' and 'avertir' or req.filtre
    if not historique[filtre] then filtre = 'ban' end
    local lignes = MySQL.query.await(historique[filtre] .. ' ORDER BY dateTs DESC,numero DESC LIMIT 13 OFFSET ?',
        { uid, (page-1)*12 })
    local suite = #lignes > 12
    lignes[13] = nil
    return { filtre = filtre, fiche = fiche, lignes = lignes, suite = suite, page = page, message = message }
end

local limites = { historique = 150, recherche = 170, fiche = 50, avertir = 1200 }
RegisterNetEvent('gf_admin:dossier', function(req)
    local src = tonumber(source)
    if type(req) ~= 'table' or not limites[req.action] or not Service.actif(src) then return end
    local cle = req.action
    local now = GetGameTimer()
    local present, _, v = GfDroitsAdmin.garde(src)
    if not present() then return end
    v.dossier = v.dossier or {}
    if now < (v.dossier[cle] or 0) then
        if cle == 'avertir' then
            TriggerClientEvent('gf_admin:dossierResult',src,{seq=tonumber(req.seq),erreur='Patiente avant de recommencer.'})
        end
        return
    end
    v.dossier[cle] = now + limites[cle]
    local cible = cle == 'avertir' and V.chercher(tonumber(req.uid))
    if not core:Peut(src,'bans.voir') or not present() or not Service.actif(src) then return end
    local ok, data = pcall(traiter,src,req,present,cible)
    if present() and Service.actif(src) and core:Peut(src, 'bans.voir') and present() then
        if not ok or not data then data = { erreur = 'Dossier indisponible.' } end
        data.seq = tonumber(req.seq)
        TriggerClientEvent('gf_admin:dossierResult',src,data)
    end
end)
