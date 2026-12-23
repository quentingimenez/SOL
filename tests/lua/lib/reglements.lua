-- Les vrais événements serveur sont testés avec un moteur transactionnel en mémoire.
-- Une coupure avant commit annule toutes les mutations. Une perte de la réponse
-- après commit laisse les écritures et le reçu disponibles pour la reprise.
local root = os.getenv('GF_ROOT') or '.'
package.path = root .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local A, B = 'fivem:101', 'fivem:202'
local function copie(valeur)
    if type(valeur) ~= 'table' then return valeur end
    local resultat = {}
    for cle, v in pairs(valeur) do resultat[cle] = copie(v) end
    return resultat
end

local function serveur()
    local s = {
        etat = { trefles = 10000, coins = 2000, armes = {}, auto = {}, ouvertures = {}, achats = {}, recus = {},
            niveau = 99999, premium = 0, gains = {} },
        visite = 'a', id = A, uid = 71, numeros = 0, json = {}, historique = {}, casier = {}, messages = {}, journaux = {}, params = {},
        autos = { { model = 'keyhawk', caisse = true } }, coloris = { scarh = {} }, armesDeDepart = {},
        transactions = 0, annulations = 0, validations = 0,
    }
    s.lecturesInventaire = 0
    local function lireInventaire()
        s.lecturesInventaire = s.lecturesInventaire + 1
        return {}
    end
    local function session(src)
        if src == 7 then return s.id, s.visite, s.uid, s.reaffectee end
    end
    local base = dofile(root .. '/tests/lua/lib/comptes.lua')({ Pret = function() return true end }, session)
    local function requete(d, q, p)
        local function touche(motif) return q:find(motif, 1, true) end
        local function resultat(n) return { affectedRows = n } end
        if touche('FROM gf_comptes') then
            assert(touche('FOR UPDATE'), 'la ligne du compte arbitre les transactions')
            return { { identifier = p[1] } }
        end
        if touche('FROM gf_reglements') and touche('SELECT') then
            if p[2] then
                local recu = d.recus[p[2]]
                return recu and { copie(recu) } or {}
            end
            local liste = {}
            for _, r in pairs(d.recus) do liste[#liste + 1] = copie(r) end
            return liste
        end
        if touche('INSERT INTO gf_reglements') then
            assert(p[1] == A and not d.recus[p[2]])
            s.numeros = s.numeros + 1
            d.recus[p[2]] = { id = s.numeros, famille = p[2], demande = p[3] }
            return { insertId = s.numeros, affectedRows = 1 }
        end
        if touche('UPDATE gf_reglements') then
            for _, r in pairs(d.recus) do
                if r.id == p[2] and p[3] == A then r.resultat = p[1] return resultat(1) end
            end
            return resultat(0)
        end
        if touche('DELETE FROM gf_reglements') then
            for famille, r in pairs(d.recus) do
                if r.id == p[1] and p[2] == A then d.recus[famille] = nil return resultat(1) end
            end
            return resultat(0)
        end
        if touche('gf_trefles') or touche('gf_coins') then
            local devise = touche('gf_trefles') and 'trefles' or 'coins'
            if touche('SELECT') then return { { balance = d[devise] } } end
            if touche('balance -') then
                assert(p[3] == A and p[1] == p[2] and p[1] == p[4] and touche('balance >='))
                if d[devise] < p[1] then return resultat(0) end
                d[devise] = d[devise] - p[1]
            elseif touche('spent -') then
                assert(p[1] == p[2] and p[3] == A)
                d[devise] = d[devise] + p[1]
            else
                assert(p[1] == A)
                d[devise] = d[devise] + p[2]
            end
            return resultat(1)
        end
        if touche('gf_player_weapons') or touche('gf_player_vehicles') then
            assert(p[1] == A)
            local liste = touche('gf_player_weapons') and d.armes or d.auto
            if touche('SELECT') then return liste[p[2]] and { { weapon_id = p[2], model = p[2] } } or {} end
            if liste[p[2]] then return resultat(0) end
            liste[p[2]] = p[3]
            return resultat(1)
        end
        if touche('gf_crate_openings') or touche('gf_shop_purchases') then
            local liste = touche('gf_crate_openings') and d.ouvertures or d.achats
            liste[#liste + 1] = p
            return resultat(1)
        end
        if touche('gf_pass_progress') then
            if touche('SELECT') and not d.niveau then return {} end
            if touche('SELECT') then return { { xp = d.niveau, premium = d.premium } } end
            if touche('INSERT IGNORE') and not d.niveau then d.niveau = 0 return resultat(1) end
            if touche('premium = 1') then
                if d.premium == 1 then return resultat(0) end
                d.premium = 1
                return resultat(1)
            end
            return resultat(0)
        end
        if touche('gf_pass_grants') then
            if touche('SELECT') then return copie(d.gains) end
            assert(p[1] == A)
            for _, g in ipairs(d.gains) do
                if g.level == p[3] and g.track == p[4] then return resultat(0) end
            end
            d.gains[#d.gains + 1] = { level = p[3], track = p[4] }
            return resultat(1)
        end
        error('requête imprévue : ' .. q)
    end
    local sql = {}
    function sql.startTransaction(traiter)
        s.transactions = s.transactions + 1
        if s.debut then s.debut() end
        local courant = copie(s.etat)
        local accord = traiter(function(q, p)
            s.historique[#s.historique + 1] = q
            s.params[#s.historique] = copie(p)
            if s.avant then s.avant(q, p) end
            if s.coupure == #s.historique then error('connexion SQL perdue') end
            if s.zero and q:find(s.zero, 1, true) then return { affectedRows = 0 } end
            local reponse = requete(courant, q, p)
            if s.apres then s.apres(q, p) end
            return reponse
        end)
        assert(type(accord) == 'boolean')
        if not accord then
            s.annulations = s.annulations + 1
            if s.annuler then s.annuler() end
            return false
        end
        s.validations = s.validations + 1
        if s.avantCommit then s.avantCommit() end
        s.etat = courant
        if s.commit then s.commit() end
        return true
    end
    local function lire(q, p) return requete(s.etat, q, p) end
    sql.update = { await = function(q, p) return lire(q, p).affectedRows end }
    sql.query = { await = lire }
    local ox = {}
    function ox:scalar(q, p, suite) suite(lire(q, p)[1].balance) end
    function ox:execute(q, p, suite) suite(lire(q, p)) end
    function ox:update(q, p, suite) suite(lire(q, p).affectedRows) end
    local arsenal = { { id = 'scarh', name = 'WEAPON_SCARH', label = 'SCAR-H' } }
    local ext = {
        gf_db = base, oxmysql = ox, gf_stats = { IdentifierOf = function(_, src) return session(src) end },
        gf_core = { GetWeaponCatalog = function() return arsenal end, GetStarterWeapons = function() return s.armesDeDepart end,
            Notify = function(_, src, msg) s.messages[#s.messages + 1] = { src, msg } end },
        gf_vehicles = { GetVehicles = function() return s.autos end },
        gf_inventory = { ColorisArme = function(_, cle) return s.coloris[cle] end,
            GetObtained = lireInventaire, GetOwnedVehicles = lireInventaire,
            ActualiserCasier = function(_, id, uid, armes) s.casier[#s.casier + 1] = { id, uid, armes } end },
    }
    local function demarrer()
        local sb = F.sandbox({ source = 7, exports = ext, globals = {
            MySQL = sql, GetPlayers = function() return {} end, RegisterCommand = function() end,
            GetPlayerName = function() return 'Visiteur' end,
            GetResourceState = function(nom) return s.indisponible == nom and 'stopped' or 'started' end,
            print = function(msg) s.journaux[#s.journaux + 1] = msg end,
            GFStats = { identifierOf = session, estAppelable = function(v) return type(v) == 'function' end },
            json = {
                encode = function(t) s.json[#s.json + 1] = copie(t) return tostring(#s.json) end,
                decode = function(v) return copie(s.json[tonumber(v)]) end,
            },
        } })
        local chemin = 'server-data/resources/[sol]/gf_'
        for _, module in ipairs({ 'db/visites', 'stats/economie', 'stats/transactions', 'stats/trefles', 'stats/boutique',
            'pass/config', 'pass/regles', 'pass/server' }) do
            sb:load(chemin .. module .. '.lua')
        end
        ext.gf_stats.EnregistrerRecu = function(_, ...) return sb.provided.EnregistrerRecu(...) end
        sb.env.CreateThread = function(fn) fn() end
        s.sb = sb
    end
    s.demarrer = demarrer
    demarrer()
    function s:envoyer(event, ...) self.sb:emit(event, ...) end
    function s:dernier(genre)
        for i = #self.sb.sent, 1, -1 do
            local a = self.sb.sent[i].args
            if a[1] == genre then return a[2], a[3] end
        end
    end
    function s:chercher(fragment)
        for i, q in ipairs(self.historique) do
            if q:find(fragment, 1, true) then return i, self.params[i] end
        end
    end
    return s
end

return { serveur = serveur, A = A, B = B, copie = copie }
