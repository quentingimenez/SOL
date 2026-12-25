-- =============================================================================
--  gf_admin - SANCTIONS, RÔLES ET JOURNAL (serveur)
--  Commandes : ban, banhors, unban, bans, mp, role, journal. Chaque droit est
--  demandé à gf_core (Peut), avec la cible quand il y en a une : la hiérarchie
--  et l'auto-ciblage sont tranchés côté serveur. Chaque action réussie est
--  journalisée (GfAudit) ; les textes n'ont jamais d'identifiant.
-- =============================================================================

local core = exports.gf_core
GfSanctions = {}       -- partagé avec panneau.lua (événements de la NUI)

--- Réponse à l'auteur : console ou notification en jeu.
local function retour(src, present, texte)
    if not present() then return end
    if src == 0 then
        print('[gf_admin] ' .. texte)
    else
        core:Notify(src, texte)
    end
end

--- Droit demandé à gf_core. La console (src 0) est le fondateur.
local droit = GfDroitsAdmin.estAdmin

--- Nom affichable d'un joueur, ou un repli sans identifiant.
local function nomDe(src)
    if src == 0 then return 'console' end
    return GetPlayerName(src) or 'Joueur'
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
-- ban <uid> <durée> [raison...] : ban d'un joueur connecté, expulsé tout de suite.
RegisterCommand('ban', function(src, args)
    local present = GfDroitsAdmin.garde(src)
    if not present() then return end
    local cible, visite = GfDroitsAdmin.route(args[1])
    if not present() then return end
    if not cible or not args[2] then
        return retour(src, present, 'Usage : ban <uid> <durée> [raison] (durées : 30m, 2h, 7j, perm)')
    end
    if not droit(src, 'ban', cible) then return retour(src, present, 'Réservé aux modérateurs, sur un joueur de rang inférieur.') end
    local nom = GetPlayerName(cible) or 'Joueur'
    local tracer = GfAudit.preparer(src, 'ban', cible)
    if not present() or not visite.presente() then return end
    local ok, message = core:Bannir(src, cible, args[2], joindre(args, 3))
    if ok then
        tracer(('%s duree=%s raison=%s'):format(nom, args[2], joindre(args, 3)))
    end
    retour(src, present, message)
end, false)

-- banhors <nom exact> <durée> [raison...] : ban d'un joueur absent, par son nom.
RegisterCommand('banhors', function(src, args)
    local present = GfDroitsAdmin.garde(src)
    if not present() then return end
    if not args[1] or not args[2] then
        return retour(src, present, 'Usage : banhors <nom exact> <durée> [raison]')
    end
    local nom = tostring(args[1])
    local tracer = GfAudit.preparer(src, 'ban')
    if not present() then return end
    local ok, message = core:BannirHorsLigne(src, nom, args[2], joindre(args, 3))
    if ok then
        tracer(('%s duree=%s raison=%s hors_ligne'):format(nom, args[2], joindre(args, 3)))
    end
    retour(src, present, message)
end, false)

-- unban <numéro> : lève un ban (règles de rôle dans gf_core).
RegisterCommand('unban', function(src, args)
    local present = GfDroitsAdmin.garde(src)
    if not present() then return end
    if not args[1] then return retour(src, present, 'Usage : unban <numéro> (voir la liste avec bans)') end
    local tracer = GfAudit.preparer(src, 'unban')
    if not present() then return end
    local ok, message = core:Debannir(src, args[1])
    if ok then
        tracer(('ban=%s'):format(tostring(args[1]):sub(1, 16)))
    end
    retour(src, present, message)
end, false)

-- bans [page] : liste des bans, sans identifiant. Helper et plus.
RegisterCommand('bans', function(src, args)
    local present = GfDroitsAdmin.garde(src)
    if not present() then return end
    local ok, page = core:ListerBans(src, args[1])
    if not ok then return retour(src, present, page) end
    if #page.lignes == 0 then return retour(src, present, 'Aucun ban.') end
    for _, b in ipairs(page.lignes) do
        local etat = b.levee_ts and 'levé' or (b.expire_ts and 'jusqu’au ' .. os.date('!%d/%m %H:%M UTC', tonumber(b.expire_ts))) or 'définitif'
        retour(src, present, ('#%s %s · %s · par %s (%s)'):format(tostring(b.id), tostring(b.nom_joueur), etat,
            tostring(b.auteur_nom), tostring(b.auteur_role)))
    end
end, false)

-- ----------------------------------------------------------------- Messages
--- Message privé d'un admin à un joueur en jeu : droit (rang, pas de soi-même),
--- délai entre deux envois, texte nettoyé, journal. Rend ok, message.
--- Partagé entre la commande mp et le panneau.
function GfSanctions.envoyerMp(visite, joueur, texteBrut)
    if not visite.presente() or not joueur.presente() then return false, 'Joueur introuvable.' end
    local src, cible = visite.route, joueur.route
    if not droit(src, 'mp', cible) then return false, 'Réservé aux modérateurs, vers un autre joueur.' end
    local nom = GetPlayerName(cible)
    if not nom or not visite.presente() or not joueur.presente() then return false, 'Joueur introuvable.' end
    local maintenant = GetGameTimer()
    if src ~= 0 and visite.dernierMp and maintenant - visite.dernierMp < Config.MpDelaiMs then
        return false, 'Attends un instant avant un nouveau message.'
    end
    local texte = nettoyer(texteBrut, Config.MpLongueurMax)
    if texte == '' then return false, 'Message vide.' end
    local tracer = GfAudit.preparer(src, 'mp', cible)
    if not visite.presente() or not joueur.presente() then return false, 'Joueur introuvable.' end
    visite.dernierMp = maintenant
    core:Notify(cible, ('Message privé de %s : %s'):format(nomDe(src), texte))
    tracer('texte=' .. texte)
    return true, ('Message envoyé à %s.'):format(nom)
end

-- mp <uid> <texte> : message privé à un joueur en jeu. Modérateur et plus.
RegisterCommand('mp', function(src, args)
    local present, _, auteur = GfDroitsAdmin.garde(src)
    if not present() then return end
    local _, joueur = GfDroitsAdmin.route(args[1])
    if not joueur then return retour(src, present, 'Usage : mp <uid> <texte>') end
    local _, message = GfSanctions.envoyerMp(auteur, joueur, joindre(args, 2))
    retour(src, present, message)
end, false)

-- ----------------------------------------------------------------- Rôles
-- role <uid> <helper|moderateur|admin|aucun> : réservé au fondateur.
RegisterCommand('role', function(src, args)
    local present = GfDroitsAdmin.garde(src)
    if not present() then return end
    local cible, visite = GfDroitsAdmin.route(args[1])
    if not present() then return end
    if not cible or not args[2] then
        return retour(src, present, 'Usage : role <uid> <helper|moderateur|admin|aucun>')
    end
    local nom = GetPlayerName(cible) or 'Joueur'
    local ciblePresente = visite.presente
    local tracer = GfAudit.preparer(src, 'role', cible)
    if not present() or not ciblePresente() then return end
    local ok, message = core:DefinirRole(src, cible, args[2])
    if ok then
        tracer(('%s role=%s'):format(nom, tostring(args[2])))
        if ciblePresente() then
            if args[2] == 'aucun' then TriggerEvent('gf_admin:roleRetire', cible) end
            core:Notify(cible, ('Ton rôle d’administration a changé : %s.'):format(tostring(args[2])))
        end
    end
    retour(src, present, message)
end, false)

-- ----------------------------------------------------------------- Journal
-- journal [page] : lecture paginée, sans identifiant (helper et plus).
-- journal effacer : efface tout le journal, fondateur seul, avec une trace.
RegisterCommand('journal', function(src, args)
    local present = GfDroitsAdmin.garde(src)
    if not present() then return end
    if args[1] == 'effacer' then
        if not droit(src, 'journal.effacer') then return retour(src, present, 'Réservé au fondateur.') end
        local ok, nombre = GfAudit.effacer(src)
        if not ok then return retour(src, present, nombre) end
        return retour(src, present, ('Journal effacé (%s ligne(s)). Une trace reste dans le journal.'):format(tostring(nombre)))
    end
    if not droit(src, 'journal.voir') then return retour(src, present, 'Réservé aux helpers.') end
    local page = math.max(1, math.floor(tonumber(args[1]) or 1))
    local ok, resultat = GfAudit.lister(page, Config.PageJournal)
    if not ok then return retour(src, present, resultat) end
    if not present() or not droit(src, 'journal.voir') then return end
    if #resultat.lignes == 0 then return retour(src, present, 'Journal vide.') end
    for _, l in ipairs(resultat.lignes) do
        retour(src, present, ('%s %s %s %s'):format(dateJournal(l.created_ts), tostring(l.admin_name),
            tostring(l.action), tostring(l.details or l.target_name or '')))
    end
end, false)
