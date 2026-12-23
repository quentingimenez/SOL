-- =============================================================================
--  gf_lobby - PERSONNAGES EN BASE : COQUE (ADR 0017)
--  Relie character_store.lua (règles pures) à oxmysql, à l'ancien fichier JSON
--  et aux joueurs connectés. Aucune lecture ni écriture ne bloque le serveur.
-- =============================================================================

local Etat = GfLobbyEtat
local CharacterStore = GFLobbyCharacterStore
local notify = Etat.notify
local options = Config.CharacterStore

-- `mysql_option 'return_callback_errors'` (fxmanifest) : l'erreur arrive en
-- second argument au lieu de laisser la réponse sans suite.
local function query(sql, params, cb)
    local ok, failure = pcall(function()
        MySQL.query(sql, params, function(result, err)
            if err or type(result) ~= 'table' then cb(false, err) else cb(true, result) end
        end)
    end)
    if not ok then cb(false, failure) end
end

local store = CharacterStore.new({
    query = query,
    setTimeout = SetTimeout,
    run = CreateThread,
    pause = function() Wait(0) end,
    readFile = function() return LoadResourceFile(Etat.RESOURCE, options.legacyFile) end,
    encode = json.encode,
    decode = json.decode,
    normalize = Etat.normalizeCharacter,
    log = Etat.log,
    options = options,
})

-- Personnage connu (vrai, provisoire ou absent) : le joueur peut entrer dans le
-- lobby. Avant, il n'y entre pas : un état sans personnage ouvrirait le créateur.
local function show(uid, player)
    player.characterReady = true
    if player.inLobby then
        Etat.broadcastParty(player.partyId)
        return
    end
    local ok, mode = pcall(function() return exports.gf_core:GetMode(player.route) end)
    if ok and mode == 'lobby' and Etat.actuel(uid, player) then GfLobbyEscouade.joinLobby(uid) end
end

-- Personnage provisoire : le joueur joue, mais rien de ce qu'il porte n'est
-- enregistré tant que sa vraie ligne n'a pas été lue.
local function useTemporary(uid, player, message)
    local base = Config.Character.temporary
    player.temporary = true
    player.character = Etat.normalizeCharacter({
        name = Etat.nomPersonnage(uid), gender = base.gender, seed = base.seed, skin = base.skin,
    })
    show(uid, player)
    notify(uid, message, 'error')
end

local function loadCharacter(uid, player)
    player.storageId = player.identifier
    local function wanted() return Etat.actuel(uid, player) end
    store:load(player.storageId, wanted, function(status, character)
        if status == 'unavailable' then
            useTemporary(uid, player, 'Base de données indisponible : personnage provisoire. '
                .. 'Le tien n’est pas perdu, il revient tout seul.')
        elseif status == 'invalid' then
            -- Ligne lue mais illisible : elle n'est pas écrasée, un admin peut la réinitialiser.
            player.stored = true
            useTemporary(uid, player, 'Ton personnage enregistré est illisible. Préviens un administrateur.')
        elseif status == 'blocked' then
            useTemporary(uid, player, 'Ton personnage ne peut pas être chargé pour le moment. '
                .. 'Préviens un administrateur.')
        else
            player.stored = true
            if player.temporary then notify(uid, 'Base de données revenue : personnage rechargé.', 'success') end
            player.temporary = false
            player.character = character
            show(uid, player)
        end
    end)
end

-- Écrit la ligne du joueur. `done(true)` quand la base a confirmé, `done(false, raison)`
-- sinon. Renvoie false et la raison si la demande est refusée tout de suite.
local function writeLine(player, character, done)
    local ok, reason = store:save(player.storageId, character, done)
    if not ok then Etat.log(('personnage non enregistré (%s)'):format(reason)) end
    return ok, reason
end

-- Création et retouche : jamais avant la lecture de la ligne, ni par-dessus une
-- ligne illisible ou un personnage provisoire.
local function saveCharacter(player, character, done)
    if not player.storageId then return false, 'not_ready' end
    if not player.stored or player.temporary then return false, 'not_ready' end
    return writeLine(player, character, done)
end

-- Réinitialisation : permise dès que la ligne a été lue, même illisible (un admin
-- la répare ainsi). Jamais avant la lecture.
local function resetCharacter(player, done)
    if not player.storageId then return false, 'not_ready' end
    if not player.stored then return false, 'not_ready' end
    return writeLine(player, nil, done)
end

local function flushCharacters()
    local count = store:flush()
    if count > 0 then
        Etat.log(('arrêt avec %d écriture(s) de personnage non confirmée(s), renvoyée(s) une dernière fois')
            :format(count))
    end
end

-- L'import doit précéder les nouvelles admissions. Une panne de lecture après
-- admission laisse au joueur un personnage provisoire (Store:load).
CreateThread(function()
    while true do
        local ok, ready = pcall(function()
            return GetResourceState('gf_db') == 'started' and exports.gf_db:Pret()
        end)
        if ok and ready then break end
        Wait(1000)
    end
    store:start()
end)

-- Aucun rattachement de licence tant que l'import peut encore créer une ancienne ligne.
AddEventHandler('gf_db:checkLegacyImport', function(confirm)
    if store.opened and not store.legacy and not store.blocked then confirm() end
end)

Etat.oublierLecture = function(player)
    if player.storageId then store:oublierLecture(player.storageId) end
end
Etat.loadCharacter = loadCharacter
Etat.saveCharacter = saveCharacter
Etat.resetCharacter = resetCharacter
Etat.flushCharacters = flushCharacters

RegisterCommand('resetchar', function(src, args)
    src = tonumber(src)
    if not src then return end
    local admin = GfVisites.lire(src)
    local function memeAdmin() return src == 0 or (admin and admin.presente()) end
    if not memeAdmin() then return end
    local function tellAdmin(text, niveau)
        if not memeAdmin() then return end
        if src == 0 then print(text)
        else TriggerClientEvent('gf_lobby:notice', src, { message = text, level = niveau or 'error' }) end
    end

    local uid = math.tointeger(tonumber(args[1]))
    local cible = GfVisites.chercher(uid)
    if src ~= 0 and not exports.gf_core:Peut(src, 'resetchar') then
        return tellAdmin('Accès administrateur requis.')
    end
    if not memeAdmin() then return end
    if not uid or uid <= 0 then
        return tellAdmin(src == 0 and 'Usage : resetchar <UID>' or 'Usage : /resetchar <UID>', 'info')
    end
    if not cible or not cible.presente() or not GetPlayerName(cible.route) then
        return tellAdmin(src == 0 and ('Joueur %d introuvable.'):format(uid) or 'Joueur introuvable.')
    end
    local player = Etat.ensurePlayer(cible.route)
    if not player or player.visite ~= cible or not memeAdmin() then return end
    if src ~= 0 and not exports.gf_core:Peut(src, 'resetchar', cible.route) then
        return tellAdmin('Tu ne peux pas agir sur ce joueur.')
    end
    if not Etat.actuel(uid, player) or not memeAdmin() then return end
    if player.saving then
        tellAdmin(('Personnage du joueur %d : enregistrement en cours, réessaie.'):format(uid))
        return
    end

    local fonctionOK, tracer = pcall(function()
        if GetResourceState('gf_admin') == 'started' then
            return exports.gf_admin:PreparerAction(src, 'resetchar', cible.route)
        end
    end)
    if not Etat.actuel(uid, player) or not memeAdmin() or player.saving then return end
    player.saving = true
    local accepted = resetCharacter(player, function(ok)
        player.saving = false
        if ok and fonctionOK and tracer then pcall(tracer, 'personnage') end
        if not Etat.actuel(uid, player) then return end
        if not ok then
            tellAdmin(('Réinitialisation du joueur %d non enregistrée : la base ne répond pas.')
                :format(uid))
            return
        end
        player.character, player.temporary = nil, false
        if player.inLobby then
            if player.partyId then Etat.broadcastParty(player.partyId) end
            Etat.sendState(uid)
            GfLobbyFichier.broadcastQueueState()
        end
        notify(uid, 'Ton personnage a été réinitialisé.', 'info')

        if src ~= 0 then tellAdmin('Personnage réinitialisé.', 'success') end
    end)
    if not accepted then
        player.saving = false
        tellAdmin(('Personnage du joueur %d pas encore chargé : réessaie.'):format(uid))
    end
end, false)
