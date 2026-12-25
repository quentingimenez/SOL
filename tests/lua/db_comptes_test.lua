-- Identité résolue sur le serveur et transaction d'admission.
local F = dofile('tests/lua/lib/fivem.lua')
local cfx = 'fivem:9007199254740993'
local cle = 'license:ab1245'
local ids = { 'ip:exemple', 'discord:42', cle, 'steam:cd', cfx }

local function serveur(presents, identifiants)
    local monde = { ids = identifiants or {}, proprietaires = {}, liaisons = {}, ecritures = {}, exclusions = {}, pret = true }
    local options = { resource = 'gf_db', exports = {
        gf_db = { Pret = function() return monde.pret end },
    }, globals = {
        GetResourceState = function() return 'started' end,
        GetPlayerIdentifiers = function(src) return monde.ids[src] or {} end,
        GetPlayerName = function(src) return monde.ids[src] and 'Test' end,
        GetPlayers = function() return presents or {} end,
        DropPlayer = function(src) monde.exclusions[src] = true end,
        Wait = function() end,
        MySQL = {
            startTransaction = function(traiter)
                local preparees = {}
                local accord = traiter(function(sql, params)
                    if monde.panne then error('échec SQL') end
                    if monde.pendant then monde.pendant(sql) end
                    if sql:match('^SELECT uid FROM gf_annuaire') then
                        return monde.nouveau and {} or { { uid = monde.uid or 9842 } }
                    end
                    if sql:match('^SELECT') then
                        if sql:find('gf_comptes', 1, true) then
                            if #monde.liaisons > 0 then return monde.liaisons end
                            return { { identifier = params[1], ancienne_licence = params[2] ~= '' and params[2] or nil } }
                        end
                        assert(sql:find('gf_stats_players') and sql:find('friend_identifier') and sql:find('gf_annuaire'))
                        return monde.proprietaires
                    end
                    preparees[#preparees + 1] = { sql, params }
                    if sql:match('^INSERT INTO gf_annuaire') then
                        assert(params[1] == cfx and params[2] == 'Test')
                        return { affectedRows = 1, insertId = monde.insertId }
                    end
                    return { affectedRows = sql:find('INTO gf_comptes') and #monde.liaisons > 0 and 0 or 1 }
                end)
                if monde.tardif then monde.tardif() end
                if accord ~= false and not monde.abandon then
                    monde.ecritures = preparees
                    return true
                end
                return false
            end,
        },
    } }
    local sb = F.sandbox(options)
    sb.env.AddEventHandler('gf_db:checkLegacyImport', function(confirm)
        if not monde.import then confirm() end
    end)
    sb:load('server-data/resources/[sol]/gf_db/comptes.lua')
    local function evenement(src, nom, ...)
        options.source = src
        sb:emit(nom, ...)
    end
    local function demande(src, liste)
        monde.ids[src] = liste
        local defere, fini, refus = false, false
        local initial = #sb.threads
        evenement(src, 'playerConnecting', 'Test', nil, {
            defer = function() defere = true end,
            done = function(texte)
                assert(defere and not fini, 'une seule conclusion par demande')
                fini, refus = true, texte
            end,
        })
        for i = initial + 1, #sb.threads do sb:runThread(i) end
        assert(fini)
        return refus
    end
    local function admission(src, destination, liste)
        local erreur = demande(src, liste)
        assert(erreur == nil, erreur)
        monde.ids[src], monde.ids[destination] = nil, liste
        evenement(destination, 'playerJoining', tostring(src))
        assert(not monde.exclusions[destination])
        return sb.provided.Session(destination)
    end
    return monde, sb, demande, admission, evenement
end

do
    local m, sb, demande, admission = serveur()
    m.nouveau = true
    assert(demande(401, ids) and #m.ecritures == 0, 'aucune admission sans UID créé')
    m.insertId = 90002
    local compte, _, uid = admission(402, 2, ids)
    assert(compte == cfx and uid == 90002 and sb.provided.Route(90002) == 2 and not sb.provided.Route(2))
end

for _, liste in ipairs({
    {}, {cle}, {'discord:87', 'steam:42'}, {'fivem:0'}, {'fivem:012'},
    {'fivem:1x'}, {'fivem:12', 'fivem:13'}, {'fivem:1.0'}, {'fivem:' .. ('1'):rep(59)},
}) do
    local m, _, demande = serveur()
    assert(demande(123, liste):find('Cfx') and #m.ecritures == 0)
end

do
    local m, sb, demande, admission, evenement = serveur()
    m.proprietaires = { { identifier = cle } }
    local compte, jeton, uid = admission(60001, 7, ids)
    assert(uid == 9842 and sb.provided.Route(uid) == 7 and not sb.provided.Route(7))
    assert(compte == cfx and jeton and sb.provided.MemeSession(7, compte, jeton))
    for _, requete in ipairs(m.ecritures) do
        local sql, params = table.unpack(requete)
        if sql:match('^UPDATE ') then
            assert(params[1] == cfx and params[2] == cle)
        end
    end
    local concat = {}
    for _, requete in ipairs(m.ecritures) do concat[#concat+1] = requete[1] end
    for _, tableSql in ipairs({'gf_player_weapons', 'gf_player_loadout', 'gf_weapon_accessories',
        'gf_player_vehicles', 'gf_player_vehicle_equipped', 'gf_player_vehicle_customs', 'gf_annuaire',
        'gf_admin_roles', 'gf_stats_players', 'gf_pass_progress', 'gf_pass_grants', 'gf_friends',
        'gf_crate_openings', 'gf_coins', 'gf_trefles', 'gf_shop_purchases', 'gf_characters'}) do
        assert(table.concat(concat):find('UPDATE ' .. tableSql .. ' SET ', 1, true), tableSql)
    end
    assert(table.concat(concat):find('SET friend_identifier', 1, true))
    assert(demande(60002, ids):find('déjà'))
    evenement(7, 'playerDropped')
    assert(not sb.provided.MemeSession(7, compte, jeton) and not sb.provided.Route(uid))
    m.proprietaires = { { identifier = cfx } }
    m.liaisons = { { identifier = cfx, ancienne_licence = cle } }
    local retour, nouveau = admission(60003, 7, ids)
    assert(retour == compte and nouveau ~= jeton and not sb.provided.MemeSession(7, compte, jeton))
    m.ids[7] = { 'fivem:17' }
    assert(not sb.provided.MemeSession(7, compte, nouveau) and not sb.provided.Session(7))
    evenement(7, 'playerDropped')
    m.proprietaires, m.liaisons = {}, {}
    assert(admission(60004, 7, {'fivem:17'}) == 'fivem:17')
    sb:advance(180000)
    assert(sb.provided.Session(7) == 'fivem:17')
end

do
    local m, sb, demande = serveur()
    sb.events['gf_db:checkLegacyImport'] = nil
    assert(demande(93, ids) and #m.ecritures == 0, 'aucune admission sans réponse du service de personnages')
end

for _, scenario in ipairs({
    {proprietaires = {{identifier = cfx}, {identifier = cle}}},
    {proprietaires = {{identifier = 'discord:42'}}},
    {liaisons = {{identifier = 'fivem:2', ancienne_licence = cle}}},
    {liaisons = {{identifier = cfx, ancienne_licence = 'license:autre'}}},
    {abandon = true}, {panne = true}, {pret = false}, {import = true},
}) do
    local m, sb, demande = serveur()
    for nom, valeur in pairs(scenario) do m[nom] = valeur end
    local refus = demande(123, ids)
    assert(type(refus) == 'string' and #refus > 10 and not refus:find(cfx, 1, true))
    assert(not sb.provided.Session(123) and #m.ecritures == 0)
end

do
    local m, sb, demande, _, evenement = serveur()
    m.tardif = function() sb:advance(65000) end
    assert(demande(200, ids))
    evenement(200, 'playerJoining', '200')
    assert(m.exclusions[200] and not sb.provided.Session(200))
end
do
    local m, sb = serveur({ '7' }, { [7] = ids })
    local recu
    m.ids[7] = ids
    sb.env.AddEventHandler('gf_db:sessionRouverte', function(src, id, jeton)
        assert(sb.provided.MemeSession(src, id, jeton))
        recu = { src, id }
    end)
    local i = 1
    while i <= #sb.threads do sb:runThread(i) i = i + 1 end
    assert(recu and recu[1] == 7 and recu[2] == cfx, 'la session réouverte est signalée au lobby')
end
do
    local m, sb = serveur({ '1', '2' }, { ids, { 'fivem:4321' } })
    m.ids[1], m.ids[2] = ids, { 'fivem:4321' }
    local transaction, attente = sb.env.MySQL.startTransaction, true
    sb.env.MySQL.startTransaction = function(traiter)
        if attente then attente = false coroutine.yield() end
        return transaction(traiter)
    end
    local i, premiere = 1, nil
    while i <= #sb.threads do
        local co = coroutine.create(sb.threads[i])
        assert(coroutine.resume(co))
        if coroutine.status(co) == 'suspended' then premiere = co end
        i = i + 1
    end
    sb:advance(16000)
    assert(m.exclusions[1] and not m.exclusions[2])
    assert(sb.provided.Session(2) == 'fivem:4321', 'une requête suspendue ne bloque pas la reprise suivante')
    assert(coroutine.resume(premiere))
    assert(not sb.provided.Session(1), 'une réponse hors délai ne peut pas rouvrir le compte')
end
-- Les attentes peuvent séparer l'identité constatée à l'entrée de celle
-- que le moteur renvoie ensuite à la même adresse.
local echecs, nb = {}, 0
local function essai(nom, fn)
    local ok, erreur = pcall(fn)
    nb = nb + 1
    if not ok then
        print('ÉCHEC ' .. nom .. ' ' .. tostring(erreur))
        echecs[#echecs + 1] = nom
    end
end

local suivant = { 'fivem:2001', 'license:ab456' }
for changement, apres in pairs({
    compte = suivant, licence = { cfx, 'license:ab456' }, absence = { cle },
}) do
    essai('changement avant le premier tick ' .. changement, function()
        local m, sb, demande = serveur()
        sb.env.Wait = function() m.ids[91] = apres end
        assert(demande(91, ids), 'le refus doit concerner la demande initiale')
        assert(#m.ecritures == 0, 'aucune écriture pour le remplaçant')
    end)

    essai('changement pendant la transaction ' .. changement, function()
        local m, _, demande = serveur()
        m.proprietaires = {{ identifier = cle }}
        m.pendant = function() m.ids[91] = apres end
        local refus = demande(91, ids)
        assert(refus and #refus > 10, 'refus attendu')
        assert(#m.ecritures == 0, 'aucune migration validée après changement de titulaire')
    end)

    essai('changement au transfert ' .. changement, function()
        local m, sb, demande, _, evenement = serveur()
        assert(not demande(91, ids))
        m.ids[91], m.ids[7] = nil, apres
        evenement(7, 'playerJoining', '91')
        assert(m.exclusions[7] and not sb.provided.Session(7), 'passage incompatible refusé')
    end)
end

for _, uid in ipairs({ 1.5, 4294967296 }) do
    essai('UID invalide ' .. uid, function()
        local m, _, demande = serveur()
        m.uid = uid
        assert(demande(92, ids) and #m.ecritures == 0, 'UID invalide rejeté avant validation')
    end)
end

essai('un même UID ne peut pas écraser un compte admis', function()
    local m, sb, demande, admission = serveur()
    local compte, jeton, uid = admission(91, 7, ids)
    m.ecritures = {}
    local refus = demande(92, suivant)
    assert(refus and #m.ecritures == 0, 'UID déjà actif refusé')
    assert(sb.provided.MemeSession(7, compte, jeton) and sb.provided.Route(uid) == 7)
end)

essai('une ancienne réservation ne survit pas à la réaffectation du numéro provisoire', function()
    local m, sb, demande, _, evenement = serveur()
    assert(not demande(91, ids))
    m.uid = 9456
    assert(not demande(91, suivant))
    m.ids[91], m.ids[7], m.ids[8] = nil, ids, suivant
    evenement(7, 'playerJoining', '91')
    assert(m.exclusions[7] and not sb.provided.Session(7), 'ancienne réservation bloquée')
    evenement(8, 'playerJoining', '91')
    assert(not m.exclusions[8] and sb.provided.Session(8) == suivant[1], 'la demande active reste disponible')
end)

essai('le même compte conserve son numéro mais change de licence', function()
    local m, sb, _, admission = serveur()
    local compte, jeton, uid = admission(91, 7, ids)
    m.ids[7] = { cfx, 'license:ab456' }
    assert(not sb.provided.MemeSession(7, compte, jeton) and not sb.provided.Route(uid), 'liaison incohérente')
end)

essai('une arrivée confirmée avant le départ de l’ancien occupant', function()
    local m, sb, _, admission, evenement = serveur()
    local compte, jeton, uid = admission(91, 7, ids)
    m.uid = 9456
    local second, visite, nouveau = admission(92, 7, suivant)
    assert(not sb.provided.MemeSession(7, compte, jeton) and not sb.provided.Route(uid))
    assert(sb.provided.MemeSession(7, second, visite) and sb.provided.Route(nouveau) == 7)
    for _ = 1, 2 do
        evenement(7, 'playerDropped')
        sb:advance(1)
        assert(sb.provided.MemeSession(7, second, visite), 'un ancien départ ne retire pas le nouveau compte')
    end
    evenement(7, 'playerDropped')
    m.ids[7] = nil
    sb:advance(1)
    assert(not sb.provided.Route(nouveau), 'la vraie sortie est prise en compte')
    m.uid = uid
    assert(admission(93, 7, ids) == compte, 'les deux anciennes réservations sont libérées')
end)

essai('une ancienne reprise ne peut pas être validée à la place du nouvel arrivant', function()
    local m, sb, _, admission, evenement = serveur({ '7' }, { [7] = ids })
    m.ids[7] = ids
    local interrompre = true
    local transaction = sb.env.MySQL.startTransaction
    sb.env.MySQL.startTransaction = function(traiter)
        if interrompre then interrompre = false coroutine.yield() end
        return transaction(traiter)
    end
    local co = coroutine.create(sb.threads[1])
    assert(coroutine.resume(co))
    evenement(7, 'playerDropped')
    local compte, visite = admission(92, 7, ids)
    m.ecritures = {}
    assert(coroutine.resume(co))
    assert(not m.exclusions[7] and sb.provided.MemeSession(7, compte, visite))
    assert(#m.ecritures == 0, 'le registre ignore complètement l’ancienne demande')
end)

essai('un conflit de licence à la jonction libère la réservation correspondante', function()
    local m, _, demande, _, evenement = serveur()
    assert(not demande(91, ids))
    m.ids[91], m.ids[7] = nil, { cfx, 'license:ab456' }
    evenement(7, 'playerJoining', '91')
    assert(m.exclusions[7], 'transfert refusé')
    assert(not demande(92, ids), 'une nouvelle demande légitime doit être possible immédiatement')
end)

essai('une demande remplacée pendant SQL se termine au plus tard au délai prévu', function()
    local m, sb, demande, _, evenement = serveur()
    local appels, attente = 0, true
    m.ids[91] = ids
    local transaction = sb.env.MySQL.startTransaction
    sb.env.MySQL.startTransaction = function(traiter)
        if attente then attente = false coroutine.yield() end
        return transaction(traiter)
    end
    local co = coroutine.create(function()
        evenement(91, 'playerConnecting', 'Test', nil, {
            defer = function() end,
            done = function(erreur)
                assert(erreur and #erreur > 10, 'refus expliqué')
                appels = appels + 1
            end,
        })
    end)
    assert(coroutine.resume(co))
    assert(not demande(91, suivant), 'la nouvelle demande peut progresser')
    sb:advance(15000)
    assert(appels == 1, 'l’ancienne admission n’attend pas une requête bloquée')
    assert(coroutine.resume(co))
    assert(appels == 1, 'aucune deuxième conclusion')
    m.ids[91], m.ids[7] = nil, suivant
    evenement(7, 'playerJoining', '91')
    assert(not m.exclusions[7] and sb.provided.Session(7) == suivant[1])
end)

essai('registre de visites et comptes concordent après réattribution et départ en retard', function()
    local m, sb, _, admission, evenement = serveur()
    for _, nom in ipairs({'Session', 'MemeSession', 'Route'}) do
        sb.env.exports.gf_db[nom] = function(_, ...) return sb.provided[nom](...) end
    end
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    local V, retraits = sb.env.GfVisites, {}
    sb.env.AddEventHandler('playerDropped', function() V.depart(tonumber(sb.env.source)) end)
    V.auRetrait(function(v) retraits[#retraits + 1] = v end)
    local _, _, uid = admission(91, 7, ids)
    local premiere = V.chercher(uid)
    assert(premiere and premiere.presente())
    m.uid = 9456
    local _, _, second = admission(92, 7, suivant)
    local autre = V.lire(7)
    assert(not premiere.presente() and autre.presente() and V.chercher(second) == autre)
    assert(#retraits == 1 and retraits[1] == premiere)
    evenement(7, 'playerDropped')
    sb:advance(1)
    assert(#retraits == 1 and V.chercher(second) == autre and not V.chercher(uid))
    evenement(7, 'playerDropped')
    m.ids[7] = nil
    sb:advance(1)
    assert(#retraits == 2 and retraits[2] == autre and not V.contact(7))
end)

essai('un conflit de licence au redémarrage ne laisse pas le compte en ligne sans session', function()
    local m, sb = serveur({ '7' }, { [7] = ids })
    m.pendant = function() m.ids[7] = { cfx, 'license:ab456' } end
    sb:runThread(1)
    assert(#m.ecritures == 0 and not sb.provided.Session(7))
    assert(m.exclusions[7], 'le même Cfx reçoit un refus')
end)

essai('un autre compte présent au redémarrage ne subit pas le refus du précédent', function()
    local m, sb = serveur({ '7' }, { [7] = ids })
    m.pendant = function() m.ids[7] = suivant end
    sb:runThread(1)
    assert(#m.ecritures == 0 and not sb.provided.Session(7))
    assert(not m.exclusions[7], 'aucune exclusion transférée')
end)

for _, enSQL in ipairs({ false, true }) do
    for _, depart in ipairs({ false, true }) do
        essai('départ pendant la reprise SQL=' .. tostring(enSQL) .. ' sortie=' .. tostring(depart), function()
            local m, sb, _, _, evenement = serveur({ '7' }, { [7] = ids })
            local annonces = 0
            sb.env.AddEventHandler('gf_db:sessionRouverte', function() annonces = annonces + 1 end)
            local function signal()
                evenement(7, 'playerDropped')
                if depart then m.ids[7] = nil end
                sb:advance(1)
            end
            if enSQL then
                m.pendant = function() m.pendant = nil signal() end
            else
                signal()
            end
            local i = 1
            while i <= #sb.threads do sb:runThread(i) i = i + 1 end
            assert(not m.exclusions[7])
            if depart then
                assert(annonces == 0 and not sb.provided.Session(7) and #m.ecritures == 0)
            else
                assert(annonces == 1 and sb.provided.Session(7) == cfx, 'la présence doit être confirmée')
            end
        end)
    end
end

essai('un départ tardif juste après une reprise ne retire pas la visite confirmée', function()
    local m, sb, demande, _, evenement = serveur({ '7' }, { [7] = ids })
    sb:runThread(1)
    local compte, jeton, uid = sb.provided.Session(7)
    assert(compte == cfx)
    evenement(7, 'playerDropped')
    sb:advance(1)
    assert(sb.provided.MemeSession(7, compte, jeton) and sb.provided.Route(uid) == 7)
    evenement(7, 'playerDropped')
    m.ids[7] = nil
    sb:advance(1)
    assert(not sb.provided.Route(uid) and not demande(100, ids))
end)

for _, autre in ipairs({ { cfx, cle, 'license:ab456' }, { cfx, 'license:invalide' } }) do
    essai('un seul Cfx avec une licence conflictuelle à la reprise', function()
        local m, sb = serveur({ '7' }, { [7] = ids })
        m.pendant = function() m.ids[7] = autre end
        sb:runThread(1)
        assert(m.exclusions[7] and #m.ecritures == 0 and not sb.provided.Session(7))
    end)
end

essai('le pseudo est celui relevé avant la première attente', function()
    local m, sb, demande = serveur()
    m.nouveau, m.insertId = true, 123
    sb.env.Wait = function() sb.env.GetPlayerName = function() return 'Nom suivant' end end
    assert(not demande(91, ids))
    assert(m.ecritures[2][2][2] == 'Test')
end)

for _, depart in ipairs({true, false}) do
    essai('départ pendant le passage provisoire, réel=' .. tostring(depart), function()
        local m, sb, demande, _, evenement = serveur()
        assert(not demande(91, ids))
        m.uid = 9456
        assert(not demande(91, suivant))
        evenement(91, 'playerDropped')
        if depart then m.ids[91] = nil end
        sb:advance(1)
        if depart then
            assert(not demande(92, suivant), 'la vraie sortie libère la réservation')
        else
            m.ids[91], m.ids[7] = nil, suivant
            evenement(7, 'playerJoining', '91')
            assert(not m.exclusions[7] and sb.provided.Session(7) == suivant[1])
        end
    end)
end

essai('réouverture du compte et de la visite puis départ retardé', function()
    local m, sb, _, _, evenement = serveur({ '7' }, { [7] = ids })
    for _, nom in ipairs({'Session', 'MemeSession', 'Route'}) do
        sb.env.exports.gf_db[nom] = function(_, ...) return sb.provided[nom](...) end
    end
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    local V, retraits, nouvelle = sb.env.GfVisites, 0
    local lire = sb.env.exports.gf_db.Session
    sb.env.exports.gf_db.Session = function() return cfx, 'avant', 9842 end
    local avant = V.lire(7)
    sb.env.exports.gf_db.Session = lire
    V.auRetrait(function() retraits = retraits + 1 end)
    sb.env.AddEventHandler('playerDropped', function() V.depart(tonumber(sb.env.source)) end)
    sb.env.AddEventHandler('gf_db:sessionRouverte', function(...)
        local ancienne
        nouvelle, ancienne = V.rouvrir(...)
        assert(ancienne == avant)
    end)
    sb:runThread(1)
    assert(nouvelle and nouvelle.presente() and not avant.presente())
    evenement(7, 'playerDropped')
    sb:advance(1)
    assert(retraits == 0 and V.chercher(9842) == nouvelle, 'la visite continue sur le nouveau jeton')
    evenement(7, 'playerDropped')
    m.ids[7] = nil
    sb:advance(1)
    assert(retraits == 1 and not V.contact(7) and not sb.provided.Route(9842))
end)

essai('un premier lecteur arrivé après la réattribution est lui aussi protégé', function()
    local m, sb, _, admission, evenement = serveur()
    for _, nom in ipairs({'Session', 'MemeSession', 'Route'}) do
        sb.env.exports.gf_db[nom] = function(_, ...) return sb.provided[nom](...) end
    end
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    local V, retraits = sb.env.GfVisites, 0
    sb.env.AddEventHandler('playerDropped', function() V.depart(tonumber(sb.env.source)) end)
    V.auRetrait(function() retraits = retraits + 1 end)
    local _, _, _, avant = admission(91, 7, ids)
    assert(avant == false)
    m.uid = 9456
    local _, _, uid, reaffectee = admission(92, 7, suivant)
    assert(reaffectee == true)
    local visite = V.lire(7)
    evenement(7, 'playerDropped')
    sb:advance(1)
    assert(retraits == 0 and visite.presente() and V.chercher(uid) == visite)
    evenement(7, 'playerDropped')
    m.ids[7] = nil
    sb:advance(1)
    assert(retraits == 1 and not V.chercher(uid))
end)

assert(#echecs == 0, table.concat(echecs, ', '))
print(('Admissions Cfx supplémentaires : %d scénarios validés'):format(nb))
print('Cfx : identité, refus, transaction, conflit, double connexion, délai et réutilisation vérifiés')
