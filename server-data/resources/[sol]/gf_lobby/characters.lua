-- =============================================================================
--  gf_lobby - PERSONNAGES EN BASE : COQUE (ADR 0017)
--  Relie character_store.lua (règles pures) à oxmysql, à l'ancien fichier JSON
--  et aux joueurs connectés. Aucune lecture ni écriture ne bloque le serveur.
-- =============================================================================

local Etat = GfLobbyEtat
local CharacterStore = GFLobbyCharacterStore
local Players = Etat.Players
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
local function show(src, player)
    player.characterReady = true
    if player.inLobby then
        Etat.broadcastParty(player.partyId)
        return
    end
    local ok, mode = pcall(function() return exports.gf_core:GetMode(src) end)
    if ok and mode == 'lobby' then GfLobbyEscouade.joinLobby(src) end
end

-- Personnage provisoire : le joueur joue, mais rien de ce qu'il porte n'est
-- enregistré tant que sa vraie ligne n'a pas été lue.
local function useTemporary(src, player, message)
    local base = Config.Character.temporary
    player.temporary = true
    player.character = Etat.normalizeCharacter({
        name = Etat.nomPersonnage(src), gender = base.gender, seed = base.seed, skin = base.skin,
    })
    show(src, player)
    notify(src, message, 'error')
end

local function loadCharacter(src, player)
    player.storageId = player.persistent and CharacterStore.normalizeIdentifier(player.identifier) or nil
    if not player.storageId then
        -- Personnage de session, jamais enregistré.
        player.characterReady, player.stored = true, true
        return
    end
    local function wanted() return Players[src] == player end
    store:load(player.storageId, wanted, function(status, character)
        if status == 'unavailable' then
            useTemporary(src, player, 'Base de données indisponible : personnage provisoire. '
                .. 'Le tien n’est pas perdu, il revient tout seul.')
        elseif status == 'invalid' then
            -- Ligne lue mais illisible : elle n'est pas écrasée, un admin peut la réinitialiser.
            player.stored = true
            useTemporary(src, player, 'Ton personnage enregistré est illisible. Préviens un administrateur.')
        elseif status == 'blocked' then
            useTemporary(src, player, 'Ton personnage ne peut pas être chargé pour le moment. '
                .. 'Préviens un administrateur.')
        else
            player.stored = true
            if player.temporary then notify(src, 'Base de données revenue : personnage rechargé.', 'success') end
            player.temporary = false
            player.character = character
            show(src, player)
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
    if not player.storageId then
        done(true)
        return true
    end
    if not player.stored or player.temporary then return false, 'not_ready' end
    return writeLine(player, character, done)
end

-- Réinitialisation : permise dès que la ligne a été lue, même illisible (un admin
-- la répare ainsi). Jamais avant la lecture.
local function resetCharacter(player, done)
    if not player.storageId then
        done(true)
        return true
    end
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

-- Attend les migrations aussi longtemps qu'il faut : sans base, les joueurs
-- entrent avec un personnage provisoire (character_store.lua, Store:load).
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

Etat.loadCharacter = loadCharacter
Etat.saveCharacter = saveCharacter
Etat.resetCharacter = resetCharacter
Etat.flushCharacters = flushCharacters
