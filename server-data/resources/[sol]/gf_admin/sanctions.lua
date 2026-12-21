-- =============================================================================
--  gf_admin - SANCTIONS, RÔLES ET JOURNAL (serveur)
--  Commandes : ban, banhors, unban, bans, mp, role, journal. Chaque droit est
--  demandé à gf_core (Peut), avec la cible quand il y en a une : la hiérarchie
--  et l'auto-ciblage sont tranchés côté serveur. Chaque action réussie est
--  journalisée (GfAudit) ; les textes n'ont jamais d'identifiant.
-- =============================================================================

local core = exports.gf_core
local DERNIER_MP = {}  -- [src] = GetGameTimer() du dernier message privé envoyé
GfSanctions = {}       -- partagé avec panneau.lua (événements de la NUI)

--- Réponse à l'auteur : console ou notification en jeu.
local function retour(src, texte)
    if src == 0 then
        print('[gf_admin] ' .. texte)
    else
        core:Notify(src, texte)
    end
end

--- Droit demandé à gf_core. La console (src 0) est le fondateur.
local function droit(src, action, cible)
    if src == 0 then return true end
    local ok, ouvert = pcall(function() return core:Peut(src, action, cible) end)
    ouvert = ok and ouvert == true
    if not ouvert then GfAudit.refus(src, action, GetGameTimer()) end
    return ouvert
end

--- Nom affichable d'un joueur, ou un repli sans identifiant.
local function nomDe(src)
    if src == 0 then return 'console' end
    return GetPlayerName(src) or ('joueur ' .. tostring(src))
end

--- Texte libre : contrôles et séparateurs retirés, espaces réduits, borné en caractères.
local function nettoyer(texte, max)
    return TexteAdmin.nettoyer(texte, max)
end

--- Arguments à partir de `depart`, réunis par des espaces.
--- Date lisible d'une ligne du journal (secondes Unix, via UNIX_TIMESTAMP) ; « — » si absente.
local function dateJournal(secondes)
    if type(secondes) ~= 'number' then return '—' end
    return os.date('!%d/%m/%Y %H:%M UTC', math.floor(secondes))
end

local function joindre(args, depart)
    local morceaux = {}
    for i = depart, #args do morceaux[#morceaux + 1] = tostring(args[i]) end
    return table.concat(morceaux, ' ')
end

-- ----------------------------------------------------------------- Bannissement
-- ban <id> <durée> [raison...] : ban d'un joueur connecté, expulsé tout de suite.
RegisterCommand('ban', function(src, args)
    local cible = tonumber(args[1])
    if not cible or not args[2] then
        return retour(src, 'Usage : ban <id> <durée> [raison] (durées : 30m, 2h, 7j, perm)')
    end
    if not droit(src, 'ban', cible) then return retour(src, 'Réservé aux modérateurs, sur un joueur de rang inférieur.') end
    local nom = GetPlayerName(cible) or tostring(cible)
    local ok, message = core:Bannir(src, cible, args[2], joindre(args, 3))
    if ok then
        GfAudit.enregistrer(src, 'ban', nil, ('%s duree=%s raison=%s'):format(nom, args[2], joindre(args, 3)))
    end
    retour(src, message)
end, false)

-- banhors <nom exact> <durée> [raison...] : ban d'un joueur absent, par son nom.
RegisterCommand('banhors', function(src, args)
    if not args[1] or not args[2] then
        return retour(src, 'Usage : banhors <nom exact> <durée> [raison]')
    end
    local nom = tostring(args[1])
    local ok, message = core:BannirHorsLigne(src, nom, args[2], joindre(args, 3))
    if ok then
        GfAudit.enregistrer(src, 'ban', nil, ('%s duree=%s raison=%s hors_ligne'):format(nom, args[2], joindre(args, 3)))
    end
    retour(src, message)
end, false)

-- unban <numéro> : lève un ban (règles de rôle dans gf_core).
RegisterCommand('unban', function(src, args)
    if not args[1] then return retour(src, 'Usage : unban <numéro> (voir la liste avec bans)') end
    local ok, message = core:Debannir(src, args[1])
    if ok then
        GfAudit.enregistrer(src, 'unban', nil, ('ban=%s'):format(tostring(args[1]):sub(1, 16)))
    end
    retour(src, message)
end, false)

-- bans [page] : liste des bans, sans identifiant. Helper et plus.
RegisterCommand('bans', function(src, args)
    local ok, page = core:ListerBans(src, args[1])
    if not ok then return retour(src, page) end
    if #page.lignes == 0 then return retour(src, 'Aucun ban.') end
    for _, b in ipairs(page.lignes) do
        local etat = b.levee_ts and 'levé' or (b.expire_ts and 'jusqu’au ' .. os.date('!%d/%m %H:%M UTC', tonumber(b.expire_ts))) or 'définitif'
        retour(src, ('#%s %s · %s · par %s (%s)'):format(tostring(b.id), tostring(b.nom_joueur), etat,
            tostring(b.auteur_nom), tostring(b.auteur_role)))
    end
end, false)

-- ----------------------------------------------------------------- Messages
--- Message privé d'un admin à un joueur en jeu : droit (rang, pas de soi-même),
--- délai entre deux envois, texte nettoyé, journal. Rend ok, message.
--- Partagé entre la commande mp et le panneau.
function GfSanctions.envoyerMp(src, cible, texteBrut)
    cible = tonumber(cible)
    if not cible then return false, 'Joueur introuvable.' end
    if not droit(src, 'mp', cible) then return false, 'Réservé aux modérateurs, vers un autre joueur.' end
    if not GetPlayerName(cible) then return false, 'Joueur introuvable.' end
    local maintenant = GetGameTimer()
    if src ~= 0 and DERNIER_MP[src] and maintenant - DERNIER_MP[src] < Config.MpDelaiMs then
        return false, 'Attends un instant avant un nouveau message.'
    end
    local texte = nettoyer(texteBrut, Config.MpLongueurMax)
    if texte == '' then return false, 'Message vide.' end
    DERNIER_MP[src] = maintenant
    core:Notify(cible, ('Message privé de %s : %s'):format(nomDe(src), texte))
    GfAudit.enregistrer(src, 'mp', cible, 'texte=' .. texte)
    return true, ('Message envoyé à %s.'):format(nomDe(cible))
end

-- mp <id> <texte> : message privé à un joueur en jeu. Modérateur et plus.
RegisterCommand('mp', function(src, args)
    local cible = tonumber(args[1])
    if not cible then return retour(src, 'Usage : mp <id> <texte>') end
    local _, message = GfSanctions.envoyerMp(src, cible, joindre(args, 2))
    retour(src, message)
end, false)

-- ----------------------------------------------------------------- Rôles
-- role <id> <helper|moderateur|admin|aucun> : réservé au fondateur.
RegisterCommand('role', function(src, args)
    local cible = tonumber(args[1])
    if not cible or not args[2] then
        return retour(src, 'Usage : role <id> <helper|moderateur|admin|aucun>')
    end
    local nom = GetPlayerName(cible) or tostring(cible)
    local ok, message = core:DefinirRole(src, cible, args[2])
    if ok then
        GfAudit.enregistrer(src, 'role', cible, ('%s role=%s'):format(nom, tostring(args[2])))
        if GetPlayerName(cible) then
            core:Notify(cible, ('Ton rôle d’administration a changé : %s.'):format(tostring(args[2])))
        end
    end
    retour(src, message)
end, false)

-- ----------------------------------------------------------------- Journal
-- journal [page] : lecture paginée, sans identifiant (helper et plus).
-- journal effacer : efface tout le journal, fondateur seul, avec une trace.
RegisterCommand('journal', function(src, args)
    if args[1] == 'effacer' then
        if not droit(src, 'journal.effacer') then return retour(src, 'Réservé au fondateur.') end
        local ok, nombre = GfAudit.effacer(src)
        if not ok then return retour(src, nombre) end
        return retour(src, ('Journal effacé (%s ligne(s)). Une trace reste dans le journal.'):format(tostring(nombre)))
    end
    if not droit(src, 'journal.voir') then return retour(src, 'Réservé aux helpers.') end
    local page = math.max(1, math.floor(tonumber(args[1]) or 1))
    local ok, resultat = GfAudit.lister(page, Config.PageJournal)
    if not ok then return retour(src, resultat) end
    if #resultat.lignes == 0 then return retour(src, 'Journal vide.') end
    for _, l in ipairs(resultat.lignes) do
        retour(src, ('%s %s %s %s'):format(dateJournal(l.created_ts), tostring(l.admin_name),
            tostring(l.action), tostring(l.details or l.target_name or '')))
    end
end, false)

-- Départ du joueur : son délai de message privé et ses refus consignés sont oubliés.
AddEventHandler('playerDropped', function()
    local src = tonumber(source)
    DERNIER_MP[src] = nil
    GfAudit.oublierJoueur(src)
end)
