-- FIFO des événements. Les lots déjà confiés à SQL ou au disque gardent
-- exactement les mêmes lignes et la même clé à chaque tentative.
local CAPACITE, TAILLE_LOT = 20000, 200
local LOTS_PAR_PASSAGE, DELAI_ARRET = 5, 1000
local lots, scellees, sauver = Journal.reprise(CAPACITE, TAILLE_LOT)
local tete, fin, protegees = 1, #lots, scellees
local tampon = Journal.nouveau(CAPACITE)
tampon.limite = CAPACITE - scellees
local tentative, arret, signale
local prochainPoint, prochainLog, pertes = 0, GetGameTimer() + 60000, 0
local prefixe = ('%x-%x-%x-%x-'):format(os.time(), GetGameTimer() & 0xFFFFFFFF,
    math.random(0, 0x7FFFFFFF), math.random(0, 0x7FFFFFFF))
local numero = 0

local function signaler(force)
    local total = tampon.perdues + tampon.rejetees
    if total == pertes or (not force and GetGameTimer() < prochainLog) then return end
    print(('[gf_journal] %d lignes perdues (%d depuis le démarrage)'):format(total - pertes, total))
    pertes, prochainLog = total, GetGameTimer() + 60000
end

function Journal.consigner(ligne)
    if arret then return end
    -- Le producteur peut réutiliser ses propres tables avant le prochain lot.
    ligne.donnees = Journal.encoderJson(ligne.donnees)
    if Journal.valide(ligne) then
        Journal.ajouter(tampon, ligne)
    else
        tampon.rejetees = tampon.rejetees + 1
    end
    signaler(false)
end

local function sceller()
    local lignes = Journal.extraireLot(tampon, TAILLE_LOT)
    if #lignes == 0 then return end
    numero, fin = numero + 1, fin + 1
    lots[fin] = { cle = prefixe .. numero, lignes = lignes }
    scellees = scellees + #lignes
    tampon.limite = CAPACITE - scellees
end

local function sauvegarder(force)
    if not force and GetGameTimer() < prochainPoint then return end
    prochainPoint = GetGameTimer() + 30000
    while Journal.taille(tampon) > 0 do sceller() end
    if scellees == protegees then return end
    local copie = {}
    for i = tete, fin do copie[#copie+1] = lots[i] end
    if sauver(copie, scellees) then protegees = scellees end
end

local function construireInsert(lot)
    local colonnes = '(match_id, mode, manche, t_ms, type, donnees)'
    local groupes = {}
    local params = {}

    for _, ligne in ipairs(lot) do
        local valeurs = {}
        -- match_id : NULL autorisé en base.
        if ligne.match_id ~= nil then
            valeurs[#valeurs + 1] = '?'
            params[#params + 1] = ligne.match_id
        else
            valeurs[#valeurs + 1] = 'NULL'
        end
        -- mode et type : NOT NULL en base, donc toujours paramétrés (jamais NULL).
        valeurs[#valeurs + 1] = '?'
        params[#params + 1] = ligne.mode
        if ligne.manche ~= nil then
            valeurs[#valeurs + 1] = '?'
            params[#params + 1] = ligne.manche
        else
            valeurs[#valeurs + 1] = 'NULL'
        end
        valeurs[#valeurs + 1] = '?'
        params[#params + 1] = ligne.t_ms
        valeurs[#valeurs + 1] = '?'
        params[#params + 1] = ligne.type
        valeurs[#valeurs + 1] = '?'
        params[#params + 1] = ligne.donnees

        groupes[#groupes + 1] = '(' .. table.concat(valeurs, ', ') .. ')'
    end

    local requete = ('INSERT INTO gf_match_events %s VALUES %s'):format(
        colonnes, table.concat(groupes, ', '))
    return requete, params
end

--- Tente d'écrire un lot. Retourne true si le lot peut être oublié.

local function ecrire(lot, ticket)
    local requete, params = construireInsert(lot.lignes)
    local function inscrire(sql)
        if ticket ~= tentative then return false end
        local r = sql('INSERT IGNORE INTO gf_journal_lots (cle) VALUES (?)', {lot.cle})
        if not r then return false end
        if r.affectedRows == 0 then
            local existant = sql('SELECT cle FROM gf_journal_lots WHERE cle = ?', {lot.cle})
            return existant and existant[1] and existant[1].cle == lot.cle or false
        end
        if r.affectedRows ~= 1 then return false end
        local resultat = sql(requete, params)
        return resultat and resultat.affectedRows == #lot.lignes and ticket == tentative or false
    end
    return MySQL.startTransaction(function(sql)
        -- oxmysql peut inclure les paramètres de la requête dans une
        -- exception qui remonte au pilote. Signaler uniquement un refus.
        local ok, confirme = pcall(inscrire, sql)
        return ok and confirme == true
    end)
end

local function relancer()
    if arret then return end
    sauvegarder(false)
    if not signale then
        signale = true
        print('[gf_journal] lot non confirmé, nouvel essai prévu')
    end
end

local function acquitter(lot)
    local n = #lot.lignes
    lots[tete] = nil
    tete, scellees = tete + 1, scellees - n
    if tete > fin then tete, fin = 1, 0 end
    tampon.limite = CAPACITE - scellees
    if protegees > 0 then
        protegees = protegees - n
        -- Après la dernière confirmation, ne conserver aucun profil sur disque.
        -- Si l'effacement échoue, les reçus SQL protègent aussi la vieille copie.
        if protegees == 0 and sauver({}, 0) then sauver({}, 0) end
    end
end

local function vider(maximum, limite)
    if tentative or (scellees == 0 and Journal.taille(tampon) == 0) then return end
    local ok, pret = pcall(function() return exports.gf_db:Pret() end)
    if not ok or not pret then return relancer() end
    for _ = 1, maximum do
        if limite and GetGameTimer() >= limite then return end
        if tete > fin then sceller() end
        local lot = lots[tete]
        if not lot then return end
        local ticket = {}
        tentative = ticket
        if not arret then
            SetTimeout(35000, function()
                if tentative ~= ticket then return end
                tentative = nil
                relancer()
            end)
        end
        local lance, confirme = pcall(ecrire, lot, ticket)
        if tentative ~= ticket then return end
        tentative = nil
        if not lance or confirme ~= true then return relancer() end
        signale = nil
        acquitter(lot)
    end
end

-- Programmer le prochain tour avant de rendre la main au pilote. Une
-- coroutine SQL qui ne répond plus n'emporte pas le traitement des suivants.
local rappel
local function tour()
    if arret then return end
    signaler(false)
    local ticket = {}
    rappel = ticket
    SetTimeout(2000, function() if rappel == ticket then tour() end end)
    vider(LOTS_PAR_PASSAGE)
    if rappel == ticket and not signale and not tentative and scellees + Journal.taille(tampon) >= TAILLE_LOT then
        -- Reprendre la cadence de rattrapage dès la première requête réussie.
        rappel = nil
        SetTimeout(250, tour)
    end
end
SetTimeout(2000, tour)

AddEventHandler('onResourceStop', function(ressource)
    if ressource ~= GetCurrentResourceName() or arret then return end
    Journal.interrompre()
    arret = true
    local limite = GetGameTimer() + DELAI_ARRET
    -- FiveM peut détruire la coroutine dès son premier appel asynchrone.
    -- La copie est donc synchrone et précède même la consultation de gf_db.
    sauvegarder(true)
    if scellees > protegees then
        print(('[gf_journal] arrêt sans confirmation ni copie, %d lignes potentiellement perdues')
            :format(scellees - protegees))
    elseif scellees > 0 then
        print(('[gf_journal] %d lignes conservées pour la reprise'):format(scellees))
    end
    signaler(true)

    -- Le moteur peut mettre fin à la ressource avant le prochain tick.
    -- Le bilan et la sauvegarde précèdent donc tout appel potentiellement
    -- suspendu. L'essai supplémentaire ne retarde jamais le retour.
    if tentative then
        tentative = nil
    elseif scellees > 0 then
        CreateThread(function() vider(CAPACITE, limite) end)
    end
end)
