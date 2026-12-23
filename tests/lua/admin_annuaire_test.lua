local jetons, registre, reponses, noms = {}, {}, {}, { 'Modo', 'Pilote' }
local maintenant, branche, misesAJour = 0, nil, 0
local core = {
    Peut = function() return true end,
    PeutAvertir = function(_, _, compte) return compte == 'fivem:190002' end,
    GetMode = function() return 'staff' end,
    SetMode = function(_, cible, mode) branche = { cible, mode } end,
    Notify = function() end,
}
local base = dofile('tests/lua/lib/visites.lua')({
    base = { Pret = function() return true end },
    uid = function(src) return 90000 + src end,
    route = function(uid) return uid - 90000 end,
    nom = function(src) return noms[src] end,
    jeton = function(src) return jetons[src] end,
})
local lecture, attente, insertions = nil, false, 0
local function fournir(nom, sql)
    if arg[1] == '--requetes' then print(nom .. '=' .. sql:gsub('%s+', ' ')) end
end
local profil
local env = setmetatable({
    exports = { gf_db = base, gf_core = core, gf_lobby = { GetCfxProfile = function() return profil end } },
    RegisterNetEvent = function(nom, fn) registre[nom] = fn end,
    AddEventHandler = function(nom, fn) registre[nom] = fn end,
    CreateThread = function(f) f() end,
    Wait = function() end,
    GetGameTimer = function() return maintenant end,
    GetPlayerName = function(src) return noms[src] end,
    GetPlayers = function() return { '1', '2' } end,
    GetPlayerIdentifierByType = function() return 'license:ab' end,
    GetPlayerPed = function(src) return tonumber(src) + 10 end,
    NetworkGetNetworkIdFromEntity = function(ped) return 3000 + ped end,
    TriggerClientEvent = function(nom, src, data, numero)
        reponses[#reponses + 1] = { nom, src, data, numero }
    end,
    Service = { actif = function() return true end, invite = function() return true end },
    GfAudit = { preparer = function() return function() end end, enregistrer = function() end },
    MySQL = {
        single = { await = function(sql, params)
            if type(params[1]) == 'number' then
                fournir('fiche', sql)
                return { uid = params[1] }
            end
            return { uid = tonumber(params[1]:match('%d+$')) - 100000 }
        end },
        scalar = { await = function()
            if attente then jetons[1] = 'retour' end
            return 'fivem:190002'
        end },
        update = { await = function(_, params)
            assert(params[4] == 'fivem:' .. (100000 + params[3]), 'UID et compte liés')
            misesAJour = misesAJour + 1
            return 1
        end },
        insert = { await = function(sql)
            assert(sql:find('gf_avertissements', 1, true))
            insertions = insertions + 1
            return 5
        end },
        query = { await = function(sql, params)
            lecture = { sql, params }
            return {}
        end },
    },
    source = 1,
}, { __index = _G })
local api = {}
setmetatable(env.exports, { __call = function(_, nom, fonction) api[nom] = fonction end })
env.GetPlayerRoutingBucket = function() return 900001 end
for _, fichier in ipairs({ 'texte', '../gf_db/visites', 'droits', 'annuaire' }) do
    assert(loadfile('server-data/resources/[sol]/gf_admin/' .. fichier .. '.lua', 't', env))()
end
assert(misesAJour == 2, 'les profils Cfx sont indexés avec le bon UID')
profil = { avatar = 'https://exemple.invalid/image' }
registre['gf_lobby:profilDisponible'](2)
assert(env.Service.photo(2, 90002) == profil.avatar and misesAJour == 3, 'profil disponible après la première lecture')
registre['gf_admin:libererInvite'](2)
assert(not branche, 'aucune action par numéro de connexion')
registre['gf_admin:libererInvite'](90002)
assert(branche and branche[1] == 2 and branche[2] == 'lobby')
local function dossier(action, filtre)
    maintenant = maintenant + 2000
    registre['gf_admin:dossier']({ uid = 90002, action = action, filtre = filtre, raison = 'rappel' })
end
dossier('fiche', 'ban')
fournir('bans', lecture[1])
assert(lecture[2][1] == 90002 and not reponses[1][3].erreur)
dossier('fiche', 'kick')
assert(lecture[2][1] == 90002)
fournir('kicks', lecture[1])
dossier('avertir')
assert(insertions == 1 and #reponses == 3)
attente = true
dossier('avertir')
assert(insertions == 1 and #reponses == 3, 'une visite terminée ne reçoit rien et ne sanctionne personne')
if arg[1] == '--requetes' then
    dossier('historique')
    fournir('global', lecture[1])
    return
end
local public = assert(api.GetPublicProfile(2))
assert(public.uid == 90002 and public.nom == 'Pilote' and public.avatar == profil.avatar)
local avant = #reponses
registre['gf_admin:demandeIdentites'](-1)
registre['gf_admin:demandeIdentites']({})
assert(#reponses == avant, 'aucune lecture sur une requête invalide')
registre['gf_admin:demandeIdentites'](27)
assert(reponses[#reponses][4] == 27 and not reponses[#reponses][3]['2'], 'clé réseau du ped et numéro de demande')
local badges = reponses[#reponses][3]
assert(badges['3012'].uid == 90002 and badges['3012'].nom == 'Pilote' and badges['3012'].avatar == profil.avatar)
jetons[2] = 'arrivant'
assert(not api.GetPublicProfile(2), 'aucun profil de la visite précédente')
maintenant = maintenant + 2000
registre['gf_admin:demandeIdentites'](28)
assert(reponses[#reponses][4] == 28 and not reponses[#reponses][3]['3012'], 'aucune étiquette de la visite précédente')
local n = #reponses
maintenant = maintenant + 2000
core.Peut = function() jetons[1] = 'autre' return true end
registre['gf_admin:demandeIdentites'](29)
assert(#reponses == n, 'pas de profils envoyés à un autre agent')
core.Peut = function() jetons[2] = 'suivant' return true end
branche = nil
registre['gf_admin:libererInvite'](90002)
assert(not branche, 'aucun retour forcé pour une visite différente')
attente, core.Peut = false, function() return true end
local messages = 0
core.Notify = function() messages = messages + 1 end
for _, etape in ipairs({ 'droit', 'dossier', 'absent' }) do
    local avantInsertion = insertions
    if etape == 'absent' then noms[2] = nil end
    core.Peut = function()
        if etape == 'droit' then jetons[2] = 'nouvelle' end
        return true
    end
    env.MySQL.scalar.await = function()
        if etape == 'dossier' then jetons[2] = 'encore' end
        noms[2] = 'Pilote'
        return 'fivem:190002'
    end
    dossier('avertir')
    assert(insertions == avantInsertion + 1, 'avertissement durable par UID ' .. etape)
    assert(messages == 0, 'aucune notification à une autre visite ' .. etape)
end
dossier('avertir')
assert(messages == 1, 'avertissement adressé à la visite présente')
print('Annuaire du staff, UID distinct, passé avant migration et reconnexion vérifiés')
