-- Deux connexions d'un même compte ont des jetons différents. Ni les droits
-- ni une action qui attend la base ne passent de l'une à l'autre.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T, F = require('assert'), require('fivem')
local function rien() end
local function essai(avecService)
    local s = { jetons = { 'a', 'b', 'c' }, actions = {}, commandes = {}, appels = {}, mondes = { 0, 0, 5 } }
    function s.attente(etape)
        s.appels[etape] = (s.appels[etape] or 0) + 1
        if etape == s.etape and s.appels[etape] == (s.rang or 1) then
            if s.interrompre then s.interrompre() else s.jetons[s.remplace] = 'retour' end
        end
    end
    local function action(nom)
        s.actions[#s.actions + 1] = nom
        return true, 'ok'
    end
    local core = {
        Peut = function() s.attente('droit') return true end,
        Roles = function() s.attente('liste') return { 'admin', 'helper', 'joueur' } end,
        GetTeam = function() return 'A' end, GetMode = function() return 'lobby' end,
        GetWeaponCatalog = function() return { { id = 'fusil', label = 'Fusil' } } end,
        Freeze = function(_, _, etat) action(etat and 'gel' or 'dégel') end,
        Notify = function(_, cible, msg)
            if cible ~= 1 or msg:find('Message privé de') then action('notification') end
        end,
        ListerBans = function() return true, {} end,
    }
    for _, nom in ipairs({ 'Bannir', 'BannirHorsLigne', 'Debannir', 'DefinirRole' }) do
        core[nom] = function() return action(nom) end
    end
    local function donner() action('don') return true, 'granted' end
    local function audit() s.attente('trace') return rien end
    local db = require('visites')({
        uid = function(i) return 70000 + i end, route = function(uid) return uid - 70000 end,
        jeton = function(i) return s.jetons[i] end,
        nom = function(i) return s.jetons[i] end,
    })
    local sb = F.sandbox({ resource = 'gf_admin', source = 1, exports = {
        gf_core = core, gf_db = db, gf_admin = { LogAction = audit },
        gf_inventory = { GiveWeaponToLocker = donner, GiveVehicleToLocker = donner },
        gf_vehicles = { GetVehicles = function() return { { model = 'sol' } } end },
        gf_stats = { OffrirTrefles = function(_, uids) s.uids = uids action('trèfles') end },
    }, globals = {
        GfAudit = { preparer = audit, refus = rien, enregistrer = rien,
            effacer = function() return action('effacer') end, lister = function() return true, {} end },
        RegisterCommand = function(nom, fn) s.commandes[nom] = fn end,
        Wait = coroutine.yield, GetResourceState = function() return 'started' end,
        GetPlayerRoutingBucket = function(i) return s.mondes[i] end,
        SetPlayerRoutingBucket = function(i, monde) s.mondes[i] = monde action('monde') end,
        GetPlayers = function() return { '1', '2', '3' } end,
        GetPlayerName = function(i) return s.jetons[i] end, GetPlayerPing = function() return 30 end,
        NetworkGetNetworkIdFromEntity = function(ped) return 800 + ped end,
        GetPlayerPed = function(i) return 100 + tonumber(i) end, GetEntityCoords = function() return { x = 1, y = 2, z = 3 } end,
        DropPlayer = function() action('expulsion') end,
        Service = { actif = function() return true end, photo = function() s.attente('photo') return 'image' end },
    } })
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    local fichiers = { 'config', 'texte', 'droits', 'sanctions', 'panneau', 'dons', 'server' }
    if avecService then
        table.insert(fichiers, 6, 'service')
        s.modes = { 'lobby', 'lobby', 'attack' }
        sb.env.SetRoutingBucketPopulationEnabled = rien
        sb.env.exports.gf_lobby = { EnRecherche = function() return false end }
        core.Spawn = rien
        function core:GetMode(i) return s.modes[i] end
        function core:SetMode(i, mode)
            sb.env.TriggerEvent('gf:modeLeft', i, s.modes[i])
            s.modes[i], s.mondes[i] = mode, mode == 'staff' and 900001 or 0
            return true
        end
    end
    for _, f in ipairs(fichiers) do
        sb:load('server-data/resources/[sol]/gf_admin/' .. f .. '.lua')
    end
    for i = 1, 3 do sb.env.GfVisites.lire(i) end
    s.sb, s.env, s.db = sb, sb.env, db
    function s.lancer(nom, ...)
        if s.commandes[nom] then s.commandes[nom](1, { ... }) else sb:emit('gf_admin:' .. nom, ...) end
    end
    function s.recevoir(nom)
        for i = #sb.sent, 1, -1 do
            local message = sb.sent[i]
            if message.nom == 'gf_admin:' .. nom then return message.args[1] end
        end
    end
    function s.verifier(titre)
        T.equal(#s.actions, 0, titre .. ' sans action ' .. table.concat(s.actions, ','))
        for _, msg in ipairs(sb.sent) do
            local refus = msg.cible == 1 and type(msg.args[1]) == 'table' and msg.args[1].ok == false
            T.check(s.remplace ~= 1 and refus, titre .. ' sans envoi à la visite remplacée ' .. msg.nom)
        end
    end
    return s
end

local function interrompre(etape, rang, commande, ...)
    for i = 1, 2 do
        local s = essai()
        s.etape, s.rang, s.remplace = etape, rang, i
        s.lancer(commande, ...)
        local titre = ('%s, %s %d, remplacement %d'):format(commande, etape, rang, i)
        T.equal(s.jetons[i], 'retour', titre .. ' attente atteinte')
        s.verifier(titre)
    end
end
for _, nom in ipairs({ 'kick', 'goto', 'bring', 'heal', 'freeze', 'spectate' }) do
    for i = 1, 2 do interrompre('droit', i, nom, '70002') end
end
interrompre('trace', 1, 'kick', '70002')
for _, nom in ipairs({ 'panelBan', 'ban', 'mp', 'panelMp', 'give', 'giveVehicle', 'trefles' }) do
    local argument = ({ give = 'fusil', giveVehicle = 'sol', trefles = 50, ban = '1h' })[nom] or '1'
    interrompre('droit', 1, nom, '70002', argument, 'h')
end
for _, nom in ipairs({ 'panelBan', 'ban', 'role', 'panelRole' }) do
    local role = nom == 'role' or nom == 'panelRole'
    interrompre('trace', 1, nom, '70002', role and 'helper' or '1', 'h')
end
for _, cas in ipairs({ { 'panelJournal', 2 }, { 'panelBans', 1 }, { 'panelErase', 1 } }) do
    local s = essai()
    s.etape, s.rang, s.remplace = 'droit', cas[2], 1
    s.lancer(cas[1], 1)
    T.equal(s.jetons[1], 'retour', cas[1] .. ' dernier contrôle')
    s.verifier(cas[1])
end
do
    local s = essai()
    s.etape, s.remplace = 'droit', 2
    s.lancer('trefles', 'tous', 5)
    T.deepEqual(s.uids, { 70001, 70003 }, 'visites présentes au début et à la fin de la demande')
    s.lancer('freeze', '70002')
    s.jetons[2] = 'autre'
    s.lancer('freeze', '70002')
    T.equal(s.actions[#s.actions - 1], 'gel', 'la connexion suivante ne doit pas hériter du gel')
    s.lancer('panelMp', 70002, 'bonjour')
    s.jetons[1] = 'nouveau'
    s.lancer('panelMp', 70002, 'nouvelle demande')
    T.equal(s.recevoir('panelResult').ok, true, 'le délai de la visite précédente est oublié')
    T.equal(#s.sb.sent, 2, 'les deux demandes ont obtenu une réponse')
end
for _, etape in ipairs({ 'liste', 'photo', 'droit' }) do
    local s = essai()
    s.etape, s.rang, s.remplace = etape, etape == 'liste' and 1 or 3, 2
    s.lancer('requestData', 42)
    local d = s.recevoir('data')
    T.check(d and #d.players == 2 and d.players[1].uid == 70001 and d.players[2].uid == 70003,
        'F10 oublie la visite remplacée lors de la lecture ' .. etape)
end
do
    local s = essai()
    s.lancer('spectate', '70003')
    local debut = s.recevoir('spectateStart')
    T.check(debut and type(debut.reference) == 'number' and debut.reference > 0, 'référence opaque de vue')
    s.lancer('spectate', '70002')
    local suite = s.recevoir('spectateStart')
    T.check(suite and suite.reference ~= debut.reference and s.recevoir('spectateStop') == debut.reference,
        'un arrêt explicite vise exclusivement la première vue')
    s.sb:advance(1000)
    s.sb.sent, s.actions = {}, {}
    s.lancer('spectateEnded', debut.reference)
    s.lancer('spectateEnded')
    s.verifier('arrêts tardif et incomplet ignorés')
    local suivi = coroutine.create(s.sb.threads[1])
    assert(coroutine.resume(suivi))
    local pos = s.recevoir('spectatePos')
    T.check(pos and pos.reference == suite.reference, 'position de la seconde vue uniquement')
    s.lancer('spectateEnded', suite.reference)
    T.equal(#s.actions, 1, 'fin locale de la seconde vue')
    s.lancer('spectate', '70003')
    s.sb.sent, s.actions, s.jetons[1], s.mondes[1] = {}, {}, 'autre', 42
    s.sb:emit('gf:modeLeft', 1)
    s.verifier('aucun retour dans un ancien monde pour le nouvel arrivant')
    T.equal(s.mondes[1], 42, 'monde inchangé')
end
do
    local s = essai()
    s.etape = 'droit'
    s.interrompre = function() s.lancer('spectate', '70003') end
    s.lancer('spectate', '70002')
    T.equal(s.recevoir('spectateStart').target, 70003, 'une demande lente ne remplace pas la vue plus récente')
    T.check(not s.recevoir('spectateStop'), 'aucune fermeture de la vue plus récente')
end
for _, changement in ipairs({ 'aucun', 'visite', 'vue' }) do
    local s = essai()
    s.lancer('spectate', '70003')
    s.lancer('spectateEnded', s.recevoir('spectateStart').reference)
    s.lancer('spectate', '70003')
    local numero = s.recevoir('spectateStart').reference
    for _ = 1, 15 do s.lancer('spectateEnded', numero) end
    T.equal(#s.sb.timeouts, 1, 'une seule fin à confirmer si deux caméras se ferment dans les 500 ms')
    s.sb:advance(499)
    T.equal(s.mondes[1], 5, 'le délai est respecté')
    if changement == 'visite' then s.jetons[1], s.mondes[1] = 'retour', 42 end
    if changement == 'vue' then s.lancer('spectate', '70002') end
    s.actions, s.sb.sent = {}, {}
    s.sb:advance(1)
    if changement == 'aucun' then
        T.equal(s.mondes[1], 0, 'un arrêt unique libère le monde même après deux vues rapprochées')
    else
        s.verifier('la fin différée ne touche pas une autre ' .. changement)
    end
end
-- Le client n'envoie sa fin qu'une fois. L'indisponibilité peut tomber à
-- la réception, au rappel de 500 ms ou pendant la lecture des permissions.
for _, phase in ipairs({ 'réception', 'rappel', 'droits' }) do
    for _, suite in ipairs({ 'retour', 'remplacement' }) do
        local s = essai()
        if phase == 'rappel' then
            s.lancer('spectate', '70003')
            s.lancer('spectateEnded', s.recevoir('spectateStart').reference)
        end
        s.lancer('spectate', '70003')
        local numero = s.recevoir('spectateStart').reference
        local fins, meme = 0, s.db.MemeSession
        s.env.AddEventHandler('gf:spectating', function(i, actif)
            if i == 1 and not actif then fins = fins + 1 end
        end)
        s.sb.sent, s.actions = {}, {}
        local function coupure()
            s.db.MemeSession = function() error('coupure brève') end
        end
        local function retour()
            if suite == 'remplacement' then s.jetons[1], s.mondes[1] = 'autre', 42 end
            s.db.MemeSession = meme
        end
        local function passe() assert(coroutine.resume(coroutine.create(s.sb.threads[1]))) end
        if phase == 'droits' then
            s.appels, s.etape = {}, 'droit'
            s.interrompre = function()
                coupure()
                s.lancer('spectateEnded', numero)
                retour()
            end
        else
            if phase == 'réception' then coupure() end
            s.lancer('spectateEnded', numero)
            if phase == 'rappel' then
                s.sb:advance(499)
                coupure()
                s.sb:advance(1)
            end
            passe()
            T.equal(s.mondes[1], 5, 'pas de restauration à l’aveugle')
            T.equal(fins, 0, 'aucune fermeture adressée à une visite incertaine')
            retour()
        end
        passe()
        passe()
        local titre = phase .. ', ' .. suite
        T.equal(s.mondes[1], suite == 'retour' and 0 or 42, 'monde définitif, ' .. titre)
        T.equal(fins, suite == 'retour' and 1 or 0, 'audit des mouvements, ' .. titre)
        T.equal(#s.sb.sent, 0, 'aucune position après l’arrêt local, ' .. titre)
    end
end

-- Droits retirés en cours de vue, y compris si une lecture se termine
-- après le départ de l'une des deux visites ou un changement de cible.
for _, suite in ipairs({ 'seul', 'autre', 'remplacement', 'perte' }) do
    local s = essai()
    s.lancer('spectate', '70003')
    local vue = s.recevoir('spectateStart')
    s.actions, s.sb.sent = {}, {}
    local core = s.env.exports.gf_core
    local peut = core.Peut
    core.Peut = function()
        core.Peut = peut
        if suite == 'autre' then s.lancer('spectate', '70002') end
        if suite == 'remplacement' then s.jetons[1] = 'retour' end
        return false
    end
    if suite == 'seul' then s.lancer('spectate')
    else assert(coroutine.resume(coroutine.create(s.sb.threads[1]))) end
    if suite == 'remplacement' then s.verifier('reconnexion pendant le suivi')
    else
        T.equal(s.recevoir('spectateStop'), vue.reference, 'révocation ou arrêt volontaire ' .. suite)
        T.equal(s.mondes[1], 0, 'le monde est restauré après ' .. suite)
        if suite == 'autre' then
            local seconde = s.recevoir('spectateStart')
            T.check(seconde and seconde.target == 70002, 'la révocation tardive ne ferme pas la nouvelle vue')
        end
    end
    T.check(not s.recevoir('spectatePos'), 'aucune position après ' .. suite)
end

for _, suite in ipairs({ 'sur place', 'lobby pendant la panne', 'retour avant réouverture' }) do
    local s = essai(true)
    s.lancer('service', true)
    T.equal(s.mondes[1], 900001, 'service sur la terrasse')
    s.lancer('spectate', '70003')
    T.equal(s.mondes[1], 5, 'suivi dans le monde de la cible')
    local meme = s.db.MemeSession
    s.db.MemeSession = function() error('registre arrêté') end
    s.sb:emit('onResourceStop', 'gf_db')
    if suite ~= 'sur place' then
        s.env.exports.gf_core:SetMode(1, 'lobby')
        T.equal(s.mondes[1], 0, 'le lobby a changé le monde pendant la panne')
    end
    if suite == 'retour avant réouverture' then
        s.db.MemeSession = meme
        assert(coroutine.resume(coroutine.create(s.sb.threads[1])))
        T.equal(s.mondes[1], 0, 'le suivi ne redirige plus dans le monde de la cible')
        T.check(not s.recevoir('spectatePos'), 'aucune nouvelle position après le changement de mode')
    end
    s.db.MemeSession, s.jetons[1] = meme, 'reprise'
    s.sb:emit('gf_db:sessionRouverte', 1, 'fivem:170001', 'reprise')
    T.equal(s.modes[1], 'lobby', 'mode rendu après le service')
    T.equal(s.mondes[1], 0, 'la caméra ne ramène pas sur la terrasse après le service, ' .. suite)
    T.check(s.recevoir('spectateStop'), 'fin de la vue réconciliée')
end

for _, rang in ipairs({ 1, 2, 3 }) do
    local s = essai(true)
    s.lancer('service', true)
    s.appels, s.etape, s.rang = {}, 'droit', rang
    s.interrompre = function()
        s.lancer('service', false)
        if rang ~= 1 then
            s.sb:advance(1000)
            s.lancer('service', true)
        end
    end
    s.lancer('bring', '70002')
    T.check(s.appels.droit >= rang, 'convocation, passage aux droits ' .. rang)
    T.equal(s.modes[2], 'lobby', 'une ancienne convocation ne survit pas à la sortie du service ' .. rang)
    T.check(not s.recevoir('teleport'), 'aucune téléportation après la sortie ' .. rang)
end

for _, mode in ipairs({ 'lobby', 'changement' }) do
    local s = essai()
    s.lancer('freeze', '70002')
    if mode == 'changement' then s.sb:emit('gf:modeLeft', 2, 'lobby') end
    s.jetons[2] = 'reprise'
    s.sb:emit('gf_db:sessionRouverte', 2, 'fivem:170002', 'reprise')
    s.lancer('freeze', '70002')
    T.equal(s.actions[#s.actions - 1], mode == 'lobby' and 'dégel' or 'gel', 'gel manuel après réouverture ' .. mode)
end
do
    local s = essai()
    local lectures = 0
    local session = s.db.Session
    s.db.Session = function(self, id)
        if id ~= 1 then lectures = lectures + 1 end
        return session(self, id)
    end
    s.env.exports.gf_core.Peut = function() return false end
    for _ = 1, 50 do s.lancer('trefles', 'tous', 1) end
    T.equal(lectures, 0, 'aucune lecture des identifiants des autres joueurs sur un don refusé')
    s.verifier('don collectif refusé')
end

do
    local s = essai()
    s.lancer('spectate', '70002')
    local vue = s.recevoir('spectateStart')
    s.env.source = 2
    s.env.TriggerEvent('playerDropped')
    T.equal(s.recevoir('spectateStop'), vue.reference, 'départ de la cible traité sans attendre la prochaine passe')
    s.lancer('spectate', '70003')
    s.env.source = 1
    s.env.TriggerEvent('playerDropped')
    s.sb.sent, s.actions = {}, {}
    s.env.source = 3
    s.env.TriggerEvent('playerDropped')
    s.verifier('le départ de la cible après celui de l’observateur ne déclenche aucun retour')
end
do
    local s = essai()
    for _, n in ipairs({ 0, '5', 1.5, 2147483648, {} }) do s.lancer('requestData', n) end
    T.check(not s.appels.droit, 'numéros de panneau invalides refusés avant toute lecture de rôle')
    s.etape = 'liste'
    s.interrompre = function()
        s.sb:advance(500)
        s.lancer('requestData', 51)
    end
    s.lancer('requestData', 50)
    T.equal(#s.sb.sent, 1, 'une seule réponse après deux demandes concurrentes')
    T.equal(s.sb.sent[1].args[2], 51, 'la demande la plus récente gagne')
end

-- Le second paquet met 30 ms au lieu de 100. Le client a pourtant espacé
-- les envois de 500 ms. Une seule lecture doit partir à l'échéance serveur.
for _, suite in ipairs({ 'normal', 'reconnexion', 'service', 'demande suivante', 'droits retirés' }) do
    local s = essai()
    s.sb:advance(100)
    s.lancer('requestData', 10)
    s.sb:advance(430)
    for n = 11, 40 do s.lancer('requestData', n) end
    s.sb:advance(69)
    T.equal(#s.sb.sent, 1, 'aucune réponse prématurée')
    T.equal(s.appels.liste, 1, 'aucune relecture prématurée')
    T.equal(#s.sb.timeouts, 1, 'un seul rappel F10 à la fois')
    if suite == 'reconnexion' then s.jetons[1] = 'retour' end
    if suite == 'service' then s.env.Service.actif = function() return false end end
    if suite == 'droits retirés' then s.env.exports.gf_core.Peut = function() return false end end
    if suite == 'demande suivante' then
        s.sb.now = 600
        s.lancer('requestData', 41)
    end
    s.env.source = 3
    s.sb:advance(1)
    local attendu = suite == 'normal' and 40 or suite == 'demande suivante' and 41
    T.equal(#s.sb.sent, attendu and 2 or 1, 'réponse différée selon la visite et les droits, ' .. suite)
    T.equal(s.appels.liste, attendu and 2 or 1, 'lecture différée au plus une fois, ' .. suite)
    if attendu and s.sb.sent[2] then
        T.equal(s.sb.sent[2].args[2], attendu, 'seul le dernier numéro est rendu')
        T.equal(s.sb.sent[2].cible, 1, 'réponse à la visite initiale')
    end
end
local function depart(s, id)
    s.env.source = id
    s.env.TriggerEvent('playerDropped')
    s.env.source = 1
    s.sb:advance(1)
end

-- Le moteur peut annoncer le départ de l’ancien occupant après l’ouverture
-- de la nouvelle vue. Le vrai départ reste traité, dans les deux sens.
for _, id in ipairs({1, 3}) do
    local s = essai()
    s.jetons[id] = 'seconde'
    s.lancer('spectate', '70003')
    local vue = s.recevoir('spectateStart')
    assert(vue)
    depart(s, id)
    T.equal(s.mondes[1], 5, 'le suivi reste dans le monde de la cible')
    T.check(not s.recevoir('spectateStop'), 'aucune fermeture tardive, visite ' .. id)
    T.check(s.env.GfVisites.contact(1) and s.env.GfVisites.contact(1).vue,
        'le suivi appartient à la nouvelle visite ' .. id)
    s.jetons[3] = 'retour de la cible'
    depart(s, 3)
    T.equal(s.recevoir('spectateStop'), vue.reference, 'le départ réel finit la vue ' .. id)
    T.equal(s.mondes[1], 0, 'retour dans le monde initial')
end

do
    local s = essai()
    s.jetons[2] = 'visite suivante'
    s.lancer('freeze', '70002')
    depart(s, 2)
    s.lancer('freeze', '70002')
    T.equal(s.actions[#s.actions - 1], 'dégel', 'le nouveau titulaire peut être dégelé après un ancien départ')
end

for _, id in ipairs({ 1, 2 }) do
    local s = essai(true)
    s.jetons[id] = 'en fonction'
    s.lancer('service', true)
    s.lancer('bring', '70002')
    assert(s.modes[2] == 'staff')
    depart(s, id)
    T.check(s.env.Service.actif(1), 'service préservé après un signal tardif ' .. id)
    T.check(s.env.Service.invite(2), 'invitation préservée ' .. id)
    T.equal(s.modes[2], 'staff', 'conserver l’invité sur la terrasse')
    s.jetons[1] = 'après service'
    s.env.GfVisites.lire(1)
    T.equal(s.modes[2], 'lobby', 'une nouvelle visite du responsable libère ses invités')
    T.check(not s.env.Service.invite(2), 'invitation close après remplacement')
end

-- Une nouvelle visite doit interrompre le suivi de la cible même lorsque
-- le moteur n'a pas encore livré l'événement de départ.
do
    local s = essai()
    s.lancer('spectate', '70003')
    local vue = s.recevoir('spectateStart')
    s.jetons[3] = 'autre'
    s.env.GfVisites.lire(3)
    T.equal(s.recevoir('spectateStop'), vue.reference, 'la cible remplacée ferme la vue immédiatement')
    T.equal(s.mondes[1], 0, 'le surveillant retrouve son monde immédiatement')
end

-- Le renvoi d'un invité au lobby peut prendre du temps. Le message de fin
-- de service ne doit jamais être envoyé à la visite arrivée entre-temps.
do
    local s = essai(true)
    s.lancer('service', true)
    s.lancer('bring', '70002')
    local core = s.env.exports.gf_core
    local changer = core.SetMode
    function core:SetMode(id, mode)
        local ok = changer(self, id, mode)
        if id == 2 and mode == 'lobby' then
            s.jetons[1], s.modes[1], s.mondes[1] = 'nouvelle connexion', 'lobby', 0
            s.env.GfVisites.lire(1)
        end
        return ok
    end
    s.sb.sent = {}
    s.jetons[1] = 'registre'
    s.sb:emit('gf_db:sessionRouverte', 1, 'fivem:170001', 'registre')
    T.equal(s.modes[2], 'lobby', 'destination de l’invité confirmée')
    T.equal(#s.sb.sent, 0, 'aucune fin de service envoyée au remplaçant')
end

-- Pendant le retour d'un invité, le responsable peut aussi avoir changé
-- de mode. La fin de son ancienne permanence n'a plus à le déplacer.
do
    local s = essai(true)
    s.lancer('service', true)
    s.lancer('bring', '70002')
    local core = s.env.exports.gf_core
    local changer = core.SetMode
    function core:SetMode(id, mode)
        local ok = changer(self, id, mode)
        if id == 2 and mode == 'lobby' then changer(self, 1, 'attack') end
        return ok
    end
    s.lancer('service', false)
    T.equal(s.modes[2], 'lobby', 'invité rendu à son monde')
    T.equal(s.modes[1], 'attack', 'le renvoi tardif de l’invité ne clôt pas une partie')
end

-- Une demande en cours de vérification ne suffit pas à prendre la relève
-- d'un service. Le responsable doit pouvoir quitter la terrasse dans les
-- deux ordres, même si les droits sont refusés ou si le registre rouvre.
for _, reprise in ipairs({ false, true }) do
    for _, premier in ipairs({ 'sortie', 'lecture' }) do
        for _, droits in ipairs({ true, false }) do
            local s = essai(true)
            s.lancer('service', true)
            s.lancer('bring', '70002')
            s.sb:advance(1001)
            local core = s.env.exports.gf_core
            local changer = core.SetMode
            function core:SetMode(id, mode)
                if id == 2 and mode == 'lobby' then coroutine.yield() end
                return changer(self, id, mode)
            end
            local sortie = coroutine.create(function()
                if reprise then
                    s.jetons[1] = 'registre'
                    s.sb:emit('gf_db:sessionRouverte', 1, 'fivem:170001', 'registre')
                else
                    s.lancer('service', false)
                end
            end)
            assert(coroutine.resume(sortie))
            assert(coroutine.status(sortie) == 'suspended')
            function core:Peut() coroutine.yield() return droits end
            local lecture = coroutine.create(function() s.lancer('service', true) end)
            assert(coroutine.resume(lecture))
            assert(coroutine.status(lecture) == 'suspended')
            if premier == 'sortie' then
                assert(coroutine.resume(sortie))
                assert(coroutine.resume(lecture))
            else
                assert(coroutine.resume(lecture))
                assert(coroutine.resume(sortie))
            end
            local cas = ('reprise %s, %s puis suite, droits %s'):format(reprise, premier, droits)
            T.equal(s.modes[2], 'lobby', 'destination de l’invité ' .. cas)
            T.equal(s.modes[1], 'lobby', 'sortie effective du responsable ' .. cas)
            local v = s.env.GfVisites.contact(1)
            T.check(v and not v.demandeService and not v.service, 'plus de demande résiduelle ' .. cas)
        end
    end
end

do
    local s = essai(true)
    s.env.exports.gf_core.Peut = function() return false end
    s.lancer('service', true)
    T.check(not s.env.GfVisites.contact(1).demandeService, 'une demande refusée est terminée')
end

-- La lecture d’un UID peut libérer la précédente permanence du joueur
-- ciblé, donc attendre le retour d’un invité au lobby.
local function interruption(action, auteur)
    local s = essai(true)
    s.lancer('service', true)
    s.lancer('bring', '70002')
    local core = s.env.exports.gf_core
    local changer = core.SetMode
    function core:SetMode(id, mode)
        if id == 2 and mode == 'lobby' then coroutine.yield() end
        return changer(self, id, mode)
    end
    s.jetons[1], s.modes[1], s.mondes[1] = 'retour', 'lobby', 0
    s.env.source = auteur and 1 or 3
    s.sb.sent, s.actions = {}, {}
    local don = ({ give = 'fusil', giveVehicle = 'sol', trefles = 50 })[action]
    local co = coroutine.create(function()
        if don then s.env.TriggerEvent('gf_admin:' .. action, auteur and 70003 or 70001, don)
        elseif action == 'service' then s.lancer(action, false)
        elseif action == 'requestData' then s.lancer(action, 41)
        elseif auteur then s.lancer(action, '70003')
        elseif action == 'panelBan' then s.env.TriggerEvent('gf_admin:panelBan', 70001, 1, 'h')
        elseif action == 'panelRole' then s.env.TriggerEvent('gf_admin:panelRole', 70001, 'helper')
        elseif action == 'panelMp' then s.env.TriggerEvent('gf_admin:panelMp', 70001, 'bonjour')
        else s.commandes[action](3, { '70001', 'bonjour' }) end
    end)
    assert(coroutine.resume(co))
    assert(coroutine.status(co) == 'suspended')
    return s, function()
        assert(coroutine.resume(co))
        assert(coroutine.status(co) == 'dead')
        T.equal(s.modes[2], 'lobby', 'retour de l’ancien invité pendant ' .. action)
    end
end

for _, nom in ipairs({ 'mp', 'panelMp' }) do
    local s, finir = interruption(nom)
    s.jetons[3] = 'remplaçant'
    finir()
    T.equal(#s.actions, 0, nom .. ' aucun message au nom du nouvel agent')
    T.check(not s.env.GfVisites.lire(3).dernierMp, nom .. ' pas de délai consommé pour le remplaçant')
    s.commandes.mp(3, { '70001', 'nouveau message' })
    T.check(s.env.GfVisites.lire(3).dernierMp, nom .. ' le nouvel agent peut écrire immédiatement')
end

do
    local s, finir = interruption('spectate')
    s.commandes.spectate(3, { '70002' })
    local recente = s.recevoir('spectateStart')
    assert(recente and recente.target == 70002)
    finir()
    T.equal(s.recevoir('spectateStart').reference, recente.reference, 'la vue récente reste active')
    T.check(not s.recevoir('spectateStop'), 'une demande lente ne ferme pas la nouvelle vue')
end

do
    local s, finir = interruption('bring')
    s.modes[3] = 'lobby'
    s.env.TriggerEvent('gf_admin:service', true)
    T.check(s.env.Service.actif(3), 'la permanence suivante est ouverte')
    finir()
    T.equal(s.modes[1], 'lobby', 'la convocation ne passe pas à la permanence suivante')
end

-- La visite qui change peut aussi être celle de l'auteur. Son premier
-- appel attend alors la libération de l'ancien invité dès la garde initiale.
do
    local s, finir = interruption('spectate', true)
    s.lancer('spectate', '70002')
    local vue = s.recevoir('spectateStart')
    assert(vue and vue.target == 70002)
    finir()
    T.equal(s.recevoir('spectateStart').reference, vue.reference, 'vue conservée pendant la garde de l’auteur')
    T.check(not s.recevoir('spectateStop'), 'aucune fermeture par la demande rattrapée')
end

for _, action in ipairs({ 'service', 'bring', 'requestData' }) do
    local s, finir = interruption(action, true)
    s.modes[3] = 'lobby'
    s.lancer('service', true)
    assert(s.env.Service.actif(1))
    local v = s.env.GfVisites.contact(1)
    local actuelle = v.permanence
    if action == 'requestData' then
        s.sb.sent = {}
        s.lancer('requestData', 42)
        T.equal(s.sb.sent[1].args[2], 42, 'réponse au panneau actuel')
    end
    finir()
    T.check(s.env.Service.actif(1) and v.permanence == actuelle, 'permanence intacte après ' .. action)
    T.equal(s.modes[3], 'lobby', 'aucune convocation tardive après ' .. action)
    if action == 'requestData' then
        s.sb:advance(500)
        T.equal(#s.sb.sent, 1, 'aucune relance du panneau remplacé')
    end
end

-- Si l'auteur change à nouveau avant le retour, le titulaire suivant
-- ne doit pas être consulté pour les droits d'une demande antérieure.
for _, action in ipairs({ 'announce', 'give', 'giveVehicle', 'trefles' }) do
    local s, finir = interruption(action, true)
    local appels = s.appels.droit
    s.jetons[1] = 'encore un autre'
    finir()
    T.equal(#s.sb.sent, 0, 'aucune diffusion pour le remplaçant, ' .. action)
    T.equal(s.appels.droit, appels, 'aucune lecture des droits du remplaçant, ' .. action)
end

for _, action in ipairs({ 'give', 'giveVehicle', 'trefles', 'ban', 'panelBan', 'role', 'panelRole' }) do
    local s, finir = interruption(action)
    local appels, traces = s.appels.droit, s.appels.trace
    s.jetons[3] = 'autre agent'
    finir()
    T.equal(s.appels.droit, appels, 'aucune lecture après le retour de la cible, ' .. action)
    T.equal(s.appels.trace, traces, 'aucune préparation du journal au nom du remplaçant, ' .. action)
    T.equal(#s.actions, 0, 'aucune action pour un autre agent, ' .. action)
end

-- La photo en cache du lobby peut être annoncée avant la réouverture
-- dans gf_admin. Cette annonce ne donne aucun droit de renouveler la visite.
for _, ordre in ipairs({ 'avant', 'après' }) do
    local s = essai(true)
    s.sb:load('server-data/resources/[sol]/gf_admin/annuaire.lua')
    s.lancer('freeze', '70002')
    s.lancer('service', true)
    s.lancer('spectate', '70003')
    local vue = s.recevoir('spectateStart')
    local meme = s.db.MemeSession
    s.db.MemeSession = function() error('coupure') end
    s.sb:emit('onResourceStop', 'gf_db')
    s.db.MemeSession = meme
    for i = 1, 2 do
        s.jetons[i] = 'renouvelée-' .. i
        if ordre == 'avant' then s.sb:emit('gf_lobby:profilDisponible', i) end
        s.sb:emit('gf_db:sessionRouverte', i, 'fivem:' .. (170000 + i), s.jetons[i])
        if ordre == 'après' then s.sb:emit('gf_lobby:profilDisponible', i) end
    end
    T.equal(s.recevoir('spectateStop'), vue.reference, 'fin du suivi après la reprise, photo ' .. ordre)
    T.equal(s.mondes[1], 0, 'monde rendu après la reprise, photo ' .. ordre)
    T.equal(s.modes[1], 'lobby', 'service rendu après la reprise, photo ' .. ordre)
    s.lancer('freeze', '70002')
    T.equal(s.actions[#s.actions - 1], 'dégel', 'dégel après la reprise, photo ' .. ordre)
end

-- Deux invitations distinctes de la même personne au même responsable.
-- Une commande de renvoi en attente ne clôt pas la nouvelle invitation.
do
    local s = essai(true)
    s.sb:load('server-data/resources/[sol]/gf_admin/annuaire.lua')
    s.lancer('service', true)
    s.lancer('bring', '70002')
    local core = s.env.exports.gf_core
    local peut = core.Peut
    function core:Peut() coroutine.yield() return true end
    local demande = coroutine.create(function() s.lancer('libererInvite', 70002) end)
    assert(coroutine.resume(demande))
    assert(coroutine.status(demande) == 'suspended')
    core.Peut = peut
    core:SetMode(2, 'lobby')
    s.lancer('bring', '70002')
    assert(s.env.Service.invite(2))
    assert(coroutine.resume(demande))
    T.check(s.env.Service.invite(2), 'la dernière convocation reste valide')
    T.equal(s.modes[2], 'staff', 'un retour d’une ancienne invitation reste sans effet')
    s.lancer('libererInvite', 70002)
    T.equal(s.modes[2], 'lobby', 'une commande actuelle peut libérer l’invité')
end

-- Même si l’export de notification reprend après un changement, le journal
-- doit désigner les personnes auxquelles le message était destiné.
do
    local s, traces = essai(), {}
    function s.env.GfAudit.preparer(src, action, cible)
        local acteur, cibleInitiale = s.jetons[src], s.jetons[cible]
        return function() traces[#traces + 1] = {acteur, cibleInitiale, action} end
    end
    function s.env.exports.gf_core:Notify(cible, message)
        if cible == 2 and message:find('Message privé de') then s.jetons[1], s.jetons[2] = 'suite', 'nouveau' end
    end
    s.lancer('mp', '70002', 'information')
    T.equal(#traces, 1, 'un seul message tracé')
    T.deepEqual(traces[1], {'a', 'b', 'mp'}, 'les deux titulaires sont fixés avant la notification')
end

T.finish('Administration et visites Cfx')
