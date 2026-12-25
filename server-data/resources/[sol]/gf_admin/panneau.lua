-- =============================================================================
--  gf_admin - PANNEAU : SANCTIONS, MESSAGES, RÔLES ET JOURNAL (serveur)
--  Événements envoyés par la NUI (relayés par client.lua). Chacun vérifie le type,
--  la plage, la taille et le débit de ses arguments, puis laisse le serveur décider
--  du droit (gf_core : Peut, ou les exports de bans et de rôles) avec la cible.
--  Les réponses ne contiennent jamais d'identifiant (license, discord, steam...).
-- =============================================================================

local core = exports.gf_core
local DELAI_LISTE_MS = 500
local DELAI_ACTION_MS = 1000
local MAX_ENTIER = 1000000000
local MAX_PAGE = 10000
local MAX_TEXTE_BRUT = 400  -- taille maximale d'un argument texte reçu
local ROLES_ATTRIBUABLES = { helper = true, moderateur = true, admin = true, aucun = true }
local UNITES = { m = true, h = true, j = true }

--- Débit : un événement par joueur toutes les `delai` millisecondes.
local function admis(src, nom, delai)
    local maintenant = GetGameTimer()
    local v = GfVisites.lire(src)
    if not v then return false end
    v.panneau = v.panneau or {}
    local dernier = v.panneau
    if dernier[nom] and maintenant - dernier[nom] < delai then return false end
    dernier[nom] = maintenant
    return true
end

--- Droit demandé à gf_core (Peut), cible comprise. Erreur = refus.
local function droit(src, action, cible)
    return GfDroitsAdmin.estAdmin(src, action, cible, true)
end

--- Réponse d'une action : succès ou refus, message court sans identifiant.
local function reponse(src, present, action, ok, message)
    if not present() then return end
    TriggerClientEvent('gf_admin:panelResult', src, {
        action = action, ok = ok == true, message = tostring(message or ''),
    })
end

--- Entier (nombre ou chaîne numérique) dans [min, max] ; sinon nil.
local function entier(valeur, min, max)
    if type(valeur) ~= 'number' and type(valeur) ~= 'string' then return nil end
    local n = tonumber(valeur)
    if n == nil or n % 1 ~= 0 or n < min or n > max then return nil end
    return math.floor(n)
end

--- Texte libre borné, contrôles retirés ; nil si absent ou vide.
local function texte(valeur, max)
    if type(valeur) ~= 'string' or #valeur > MAX_TEXTE_BRUT then return nil end
    local propre = TexteAdmin.nettoyer(valeur, max)
    if propre == '' then return nil end
    return propre
end

--- Nom exact d'un joueur absent : espaces des bords retirés, 64 caractères au plus,
--- UTF-8 valide, sans contrôle. Les noms avec espaces sont acceptés.
local function nomExact(valeur)
    if type(valeur) ~= 'string' or #valeur > 256 then return nil end
    local propre = valeur:match('^%s*(.-)%s*$')
    local longueur = propre and utf8.len(propre)
    if not longueur or longueur < 1 or longueur > 64 or propre:find('%c') then return nil end
    return propre
end

--- Durée saisie : nombre et unité m, h ou j ; « perm » = définitif. Rend la durée
--- au format attendu par gf_core (« 30m », « 2h », « 7j », « perm ») ou nil.
local function duree(nombre, unite)
    if unite == 'perm' then return 'perm' end
    if type(unite) ~= 'string' or not UNITES[unite] then return nil end
    local n = entier(nombre, 1, 99999)
    if not n then return nil end
    return tostring(n) .. unite
end

-- Bannir un joueur connecté (cible = UID public).
RegisterNetEvent('gf_admin:panelBan', function(cible, nombre, unite, raison)
    local src = tonumber(source)
    local present = GfDroitsAdmin.garde(src)
    if not present() or not admis(src, 'panelBan', DELAI_ACTION_MS) then return end
    local id, visite = GfDroitsAdmin.route(cible)
    if not present() then return end
    local dureeTexte = duree(nombre, unite)
    if not id or not dureeTexte then return reponse(src, present, 'ban', false, 'Cible ou durée invalide.') end
    if not droit(src, 'ban', id) then return reponse(src, present, 'ban', false, 'Refusé : rang égal ou supérieur, ou pas de droit.') end
    local motif = texte(raison, 80)
    local nom = GetPlayerName(id) or 'Joueur'
    local tracer = GfAudit.preparer(src, 'ban', id)
    if not present() or not visite.presente() then return end
    local ok, message = core:Bannir(src, id, dureeTexte, motif)
    if ok then
        tracer(('%s duree=%s raison=%s'):format(nom, dureeTexte, motif or 'aucune raison'))
    end
    reponse(src, present, 'ban', ok, message)
end)

-- Bannir un joueur absent, par son nom exact (base gf_stats_players).
RegisterNetEvent('gf_admin:panelBanHors', function(nom, nombre, unite, raison)
    local src = tonumber(source)
    local present = GfDroitsAdmin.garde(src)
    if not present() or not admis(src, 'panelBanHors', DELAI_ACTION_MS) then return end
    local nomPropre = nomExact(nom)
    local dureeTexte = duree(nombre, unite)
    if not nomPropre or not dureeTexte then return reponse(src, present, 'banHors', false, 'Nom ou durée invalide.') end
    if not droit(src, 'ban') then return reponse(src, present, 'banHors', false, 'Réservé aux modérateurs.') end
    local motif = texte(raison, 80)
    local tracer = GfAudit.preparer(src, 'ban')
    if not present() then return end
    local ok, message = core:BannirHorsLigne(src, nomPropre, dureeTexte, motif)
    if ok then
        tracer(('%s duree=%s raison=%s hors_ligne'):format(nomPropre, dureeTexte, motif or 'aucune raison'))
    end
    reponse(src, present, 'banHors', ok, message)
end)

-- Lever un ban par son numéro (règles de rôle dans gf_core).
RegisterNetEvent('gf_admin:panelUnban', function(numero)
    local src = tonumber(source)
    local present = GfDroitsAdmin.garde(src)
    if not present() or not admis(src, 'panelUnban', DELAI_ACTION_MS) then return end
    local id = entier(numero, 1, MAX_ENTIER)
    if not id then return reponse(src, present, 'unban', false, 'Numéro de ban invalide.') end
    local tracer = GfAudit.preparer(src, 'unban')
    if not present() then return end
    local ok, message = core:Debannir(src, id)
    if ok then tracer(('ban=%d'):format(id)) end
    reponse(src, present, 'unban', ok, message)
end)

-- Message privé : droit, délai, texte nettoyé et journal sont dans sanctions.lua.
RegisterNetEvent('gf_admin:panelMp', function(cible, texteBrut)
    local src = tonumber(source)
    local present, _, auteur = GfDroitsAdmin.garde(src)
    if not present() or not admis(src, 'panelMp', DELAI_ACTION_MS) then return end
    local _, joueur = GfDroitsAdmin.route(cible)
    if not joueur or type(texteBrut) ~= 'string' or #texteBrut > MAX_TEXTE_BRUT then
        return reponse(src, present, 'mp', false, 'Destinataire ou message invalide.')
    end
    local ok, message = GfSanctions.envoyerMp(auteur, joueur, texteBrut)
    reponse(src, present, 'mp', ok, message)
end)

-- Donner, retirer ou changer un rôle (fondateur). Le fondateur ne reçoit jamais de rôle.
RegisterNetEvent('gf_admin:panelRole', function(cible, role)
    local src = tonumber(source)
    local present = GfDroitsAdmin.garde(src)
    if not present() or not admis(src, 'panelRole', DELAI_ACTION_MS) then return end
    local id, visite = GfDroitsAdmin.route(cible)
    if not present() then return end
    if not id or type(role) ~= 'string' or not ROLES_ATTRIBUABLES[role] then
        return reponse(src, present, 'role', false, 'Joueur ou rôle invalide.')
    end
    local nom = GetPlayerName(id) or 'Joueur'
    local ciblePresente = visite.presente
    local tracer = GfAudit.preparer(src, 'role', id)
    if not present() or not ciblePresente() then return end
    local ok, message = core:DefinirRole(src, id, role)
    if ok then
        tracer(('%s role=%s'):format(nom, role))
        if ciblePresente() then
            if role == 'aucun' then TriggerEvent('gf_admin:roleRetire', id) end
            core:Notify(id, ('Ton rôle d’administration a changé : %s.'):format(role))
        end
    end
    reponse(src, present, 'role', ok, message)
end)

-- Liste paginée des bans (helper et plus). Aucun identifiant dans la réponse.
RegisterNetEvent('gf_admin:panelBans', function(page)
    local src = tonumber(source)
    local present = GfDroitsAdmin.garde(src)
    if not present() or not admis(src, 'panelBans', DELAI_LISTE_MS) then return end
    local ok, donnees = core:ListerBans(src, entier(page, 1, MAX_PAGE) or 1)
    if not ok then return reponse(src, present, 'bansVoir', false, donnees) end
    if not present() or not droit(src, 'bans.voir') then return end
    TriggerClientEvent('gf_admin:panelBansData', src, donnees)
end)

-- Journal paginé (helper et plus). Aucun identifiant dans la réponse.
RegisterNetEvent('gf_admin:panelJournal', function(page)
    local src = tonumber(source)
    local present = GfDroitsAdmin.garde(src)
    if not present() or not admis(src, 'panelJournal', DELAI_LISTE_MS) then return end
    if not droit(src, 'journal.voir') then return reponse(src, present, 'journalVoir', false, 'Réservé aux helpers.') end
    local numero = entier(page, 1, MAX_PAGE) or 1
    local ok, donnees = GfAudit.lister(numero, Config.PageJournal)
    if not ok then return reponse(src, present, 'journalVoir', false, donnees) end
    if not present() or not droit(src, 'journal.voir') then return end
    TriggerClientEvent('gf_admin:panelJournalData', src, {
        total = donnees.total, page = numero, taille = Config.PageJournal, lignes = donnees.lignes,
    })
end)

-- Effacer tout le journal (fondateur seul) : une ligne de trace reste.
RegisterNetEvent('gf_admin:panelErase', function()
    local src = tonumber(source)
    local present = GfDroitsAdmin.garde(src)
    if not present() or not admis(src, 'panelErase', DELAI_ACTION_MS) then return end
    if not droit(src, 'journal.effacer') then return reponse(src, present, 'journalErase', false, 'Réservé au fondateur.') end
    local ok, nombre = GfAudit.effacer(src)
    if not ok then return reponse(src, present, 'journalErase', false, nombre) end
    reponse(src, present, 'journalErase', true, ('Journal effacé (%s ligne(s)). Une trace reste dans le journal.'):format(tostring(nombre)))
end)
