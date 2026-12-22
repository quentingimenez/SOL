-- Les licences et les identifiants externes ne sont jamais envoyés à la NUI.
local core = exports.gf_core
local cache, delais = {}, {}
local function identite(id)
    return GetPlayerIdentifierByType(id, 'license')
end

local function enregistrer(id)
    local licence, nom = identite(id), GetPlayerName(id)
    if not licence or not nom or not exports.gf_db:Pret() then return end
    local profil = exports.gf_lobby:GetCfxProfile(id)
    local avatar = profil and profil.avatar or nil
    if type(avatar) ~= 'string' or not avatar:match('^https://') or #avatar > 512 then avatar = nil end
    local ancien = cache[id]
    if ancien and ancien.licence == licence and ancien.nom == nom and ancien.avatar == avatar then return ancien end
    local ligne = MySQL.single.await('SELECT uid, avatar FROM gf_annuaire WHERE identifier = ?', { licence })
    if not ligne then
        MySQL.insert.await('INSERT IGNORE INTO gf_annuaire (identifier,pseudo) VALUES (?,?)', { licence, nom })
        ligne = MySQL.single.await('SELECT uid, avatar FROM gf_annuaire WHERE identifier = ?', { licence })
    end
    if not ligne or identite(id) ~= licence then return end
    MySQL.update.await("UPDATE gf_annuaire SET pseudo=?, avatar=COALESCE(NULLIF(?,''),avatar) WHERE uid=?",
        { nom, avatar or '', ligne.uid })
    if identite(id) ~= licence then return end
    cache[id] = { uid = ligne.uid, licence = licence, nom = nom, avatar = avatar, photo = avatar or ligne.avatar }
    return cache[id]
end

-- Profil public commun au panneau, aux étiquettes et au menu Échap.
local function profilPublic(id)
    local entree = cache[id]
    if not entree then return end
    local cfx = exports.gf_lobby:GetCfxProfile(id)
    return { uid = entree.uid, nom = GetPlayerName(id) or entree.nom, avatar = (cfx and cfx.avatar) or entree.photo }
end
exports('GetPublicProfile', profilPublic)

local requetes = {}
RegisterNetEvent('gf_admin:demandeIdentites', function()
    local id = tonumber(source)
    if not Service.actif(id) then return end
    local now = GetGameTimer()
    if now < (requetes[id] or 0) then return end
    requetes[id] = now + 1000
    if not core:Peut(id,'panneau') then return end
    local ids = {}
    for cible in pairs(cache) do
        if GetPlayerRoutingBucket(cible) == GetPlayerRoutingBucket(id) then
            ids[tostring(cible)] = profilPublic(cible)
        end
    end
    TriggerClientEvent('gf_admin:identites',id,ids)
end)

local function indexer(id)
    CreateThread(function()
        for _ = 1, 25 do
            if not GetPlayerName(id) then return end
            local ok, entree = pcall(enregistrer, id)
            if ok and entree then return end
            Wait(1200)
        end
    end)
end

AddEventHandler('playerJoining', function() indexer(tonumber(source)) end)
AddEventHandler('playerDropped', function()
    local id = tonumber(source)
    cache[id], delais[id], requetes[id] = nil, nil, nil
end)
CreateThread(function()
    for _, id in ipairs(GetPlayers()) do indexer(tonumber(id)) end
end)

function Service.completer(joueurs)
    for _, joueur in ipairs(joueurs) do
        local ok, profil = pcall(enregistrer, joueur.id)
        if ok and profil then
            joueur.uid, joueur.avatar = profil.uid, profil.photo
            joueur.name = profil.nom
        end
    end
end

RegisterNetEvent('gf_admin:libererInvite', function(cible, uid)
    local src = tonumber(source)
    if type(cible) ~= 'number' or not Service.actif(src) then return end
    local p = cache[cible]
    if not p or p.uid ~= uid or not core:Peut(src, 'bring', cible) then return end
    if core:GetMode(cible) ~= 'staff' or not Service.invite(cible) or p.licence ~= identite(cible) then return end
    core:SetMode(cible, 'lobby')
    GfAudit.enregistrer(src, 'retour', cible, 'Retour à l’accueil')
    core:Notify(src,'Joueur renvoyé à l’accueil.')
end)

local projection = [[SELECT p.uid,p.pseudo,p.avatar, EXISTS(
    SELECT 1 FROM gf_bans b WHERE b.license=SUBSTRING(p.identifier,9)
    AND b.levee_ts IS NULL AND (b.expire_ts IS NULL OR b.expire_ts>UNIX_TIMESTAMP())
) AS banni FROM gf_annuaire p ]]

local historique = {
    ban = [[SELECT 'Ban' AS nature, cree_ts AS dateTs, raison, auteur_nom AS auteur,
        expire_ts AS expiration, levee_ts AS levee, levee_par_nom AS responsable, id AS numero
        FROM gf_bans WHERE license=SUBSTRING(?,9)]],
    avertir = [[SELECT 'Avertissement' AS nature, cree_ts AS dateTs, raison, auteur,id AS numero
        FROM gf_avertissements WHERE uid=?]],
    kick = [[SELECT 'Expulsion' AS nature,UNIX_TIMESTAMP(created_at) AS dateTs,details AS raison,
        admin_name AS auteur,id AS numero FROM gf_admin_log WHERE target_identifier=? AND action='kick']]
}

local global = [[
SELECT 'Ban' AS nature, b.cree_ts AS dateTs, b.raison, b.auteur_nom AS auteur,
       b.id AS numero, p.uid, b.nom_joueur AS pseudo
FROM gf_bans b LEFT JOIN gf_annuaire p ON p.identifier=CONCAT('license:',b.license)
UNION ALL
SELECT 'Débannissement',b.levee_ts,CONCAT('Ban #',b.id),b.levee_par_nom,b.id,p.uid,b.nom_joueur
FROM gf_bans b LEFT JOIN gf_annuaire p ON p.identifier=CONCAT('license:',b.license) WHERE b.levee_ts IS NOT NULL
UNION ALL
SELECT 'Avertissement',a.cree_ts,a.raison,a.auteur,a.id,p.uid,p.pseudo
FROM gf_avertissements a JOIN gf_annuaire p ON p.uid=a.uid
UNION ALL
SELECT 'Expulsion',UNIX_TIMESTAMP(l.created_at),l.details,l.admin_name,l.id,p.uid,l.target_name
FROM gf_admin_log l LEFT JOIN gf_annuaire p ON p.identifier=l.target_identifier WHERE l.action='kick'
ORDER BY dateTs DESC,nature,numero DESC LIMIT 13 OFFSET ?
]]

local function traiter(src, req)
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
    if not id then return { erreur = 'Profil introuvable.' } end
    local message
    if req.action == 'avertir' then
        if type(req.raison) ~= 'string' or #req.raison > 640 then return end
        local raison = TexteAdmin.nettoyer(req.raison, 160)
        if raison == '' then return { erreur = 'Indique un motif.' } end
        if not core:PeutAvertir(src,id) or not Service.actif(src) then
            return { erreur = 'Action refusée pour ce joueur ou ce grade.' }
        end
        MySQL.insert.await('INSERT INTO gf_avertissements (uid,auteur,raison,cree_ts) VALUES (?,?,?,UNIX_TIMESTAMP())',
            { uid, GetPlayerName(src), raison })
        local cible
        for _, valeur in ipairs(GetPlayers()) do
            if identite(tonumber(valeur)) == id then cible = tonumber(valeur) break end
        end
        GfAudit.enregistrer(src,'avertissement',cible,('#%d · %s'):format(uid,raison))
        if cible then core:Notify(cible, 'Avertissement du staff · ' .. raison) end
        message = 'Avertissement enregistré.'
    end
    local page = numero
    local fiche = MySQL.single.await(projection .. 'WHERE p.uid=?', { uid })
    local filtre = req.action == 'avertir' and 'avertir' or req.filtre
    if not historique[filtre] then filtre = 'ban' end
    local lignes = MySQL.query.await(historique[filtre] .. ' ORDER BY dateTs DESC,numero DESC LIMIT 13 OFFSET ?',
        { filtre == 'avertir' and uid or id, (page-1)*12 })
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
    delais[src] = delais[src] or {}
    if now < (delais[src][cle] or 0) then
        if cle == 'avertir' then
            TriggerClientEvent('gf_admin:dossierResult',src,{seq=tonumber(req.seq),erreur='Patiente avant de recommencer.'})
        end
        return
    end
    delais[src][cle] = now + limites[cle]
    if not core:Peut(src,'bans.voir') then return end
    local licence = identite(src)
    local ok, data = pcall(traiter,src,req)
    if licence and identite(src) == licence and Service.actif(src) then
        if not ok or not data then data = { erreur = 'Dossier indisponible.' } end
        data.seq = tonumber(req.seq)
        TriggerClientEvent('gf_admin:dossierResult',src,data)
    end
end)
