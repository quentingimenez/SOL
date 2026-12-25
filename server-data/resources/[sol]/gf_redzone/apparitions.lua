-- Une apparition appartient à une inscription, une vie et une seule carte.
-- La référence de l'ordre permet aussi d'arrêter une lecture suspendue du
-- casier même si le joueur revient dans le mode avec le même compte.
local core = exports.gf_core

function GfVisites.redzone(S, sendMap, announce)
    local A = {}

    function A.active(p)
        return p and p.visite and S.players[p.visite.uid] == p and S.contacts[p.route] == p
            and GfParticipants.presente(p.route, p.visite)
    end

    function A.annuler(p)
        p.vie, p.vitesse, p.attente, p.ordreApparition = {}, nil, nil, nil
    end

    -- Le nom de l'ancien personnage peut rester visible après l'admission
    -- suivante. La nouvelle visite attend uniquement la libération de la place.
    -- Elle ne reprend jamais le score ni les rappels de l'ancienne.
    function A.attendrePlace(src, visite, inscrire)
        local demande = { route = src, reservation = visite }
        S.contacts[src] = demande
        local debut = GetGameTimer()
        local function verifier()
            if S.contacts[src] ~= demande then return end
            local statut = GfParticipants.statut(src, visite)
            if statut == false or GfParticipants.disconnected(src) then
                S.contacts[src] = nil
                return
            end
            if statut then
                local autre = S.players[visite.uid]
                local libre = not autre or GfParticipants.statut(autre.route, autre.visite) == false
                if libre or GetGameTimer() - debut >= 5000 then
                    local mode = core:GetMode(src)
                    if S.contacts[src] ~= demande then return end
                    if GfParticipants.presente(src, visite) then
                        S.contacts[src] = nil
                        if mode ~= 'redzone' then return end
                        if libre then inscrire(src, visite) else core:SetMode(src, 'lobby') end
                        return
                    end
                end
            end
            SetTimeout(statut and 250 or 1000, verifier)
        end
        SetTimeout(250, verifier)
    end

    local function clore(p, ordre)
        if not ordre.ancienneVie then return true end
        -- Fermer aussi pendant une coupure. Seul le cœur peut confirmer
        -- que la visite détient toujours cette vie. L'envoi attend A.active.
        if S.contacts[p.route] ~= p or not core:CloseLife(p.route, p.visite) then return false end
        ordre.ancienneVie = nil
        return true
    end

    -- Réserver l'ordre de chacun avant la première lecture de casier.
    -- Une arrivée en cours de rotation reçoit son propre ordre.
    function A.preparer(p, motif)
        local ordre = { motif = motif, manche = S.manche, phase = S.phase }
        ordre.ancienneVie = motif == 'rotation' and p.vie
        A.annuler(p)
        p.ordreApparition = ordre
        clore(p, ordre)
        return ordre
    end

    local function optionsPour(sp, src, actuelle)
        local equipped, enCours = core:GetEquippedWeapons(src, true)
        if not actuelle() then return end
        if enCours then return nil, true end
        local options = {
            x = sp.x + (math.random() * 2 - 1) * 2.5,
            y = sp.y + (math.random() * 2 - 1) * 2.5,
            z = sp.z, heading = sp.h or 0.0, protected = S.phase ~= 'live',
        }
        if #equipped > 0 then
            local choix = core:ResolveSelection(src, equipped)
            if not actuelle() then return end
            options.weapons = core:BuildWeaponList(choix, src)
            if not actuelle() then return end
            options.armour = core:GetSelectionSettings().armour
        else
            options.loadout = 'redzone'
        end
        return options
    end

    function A.livrer(p, ordre)
        local src, v = p.route, p.visite
        local function actuelle()
            return p.ordreApparition == ordre and p.visite == v and S.manche == ordre.manche
                and S.phase == ordre.phase and A.active(p)
        end
        if not actuelle() or ordre.lecture == v or not clore(p, ordre) then return end
        ordre.lecture = v
        if p.carte ~= S.manche then
            sendMap(src)
            p.carte = S.manche
        end
        if not ordre.position then
            local spawns = S.map.spawns
            S.spawnCursor = S.spawnCursor % #spawns + 1
            ordre.position = spawns[S.spawnCursor]
        end
        local options, enCours = optionsPour(ordre.position, src, actuelle)
        if enCours then
            -- Ne pas bloquer les autres joueurs pendant un préchargement.
            -- Un casier encore en lecture n'est pas un choix d'armes vide.
            SetTimeout(150, function()
                if not actuelle() or ordre.lecture ~= v then return end
                ordre.lecture = nil
                A.livrer(p, ordre)
            end)
            return
        end
        if not options then return end
        local function remettre()
            if not actuelle() then return end
            -- Laisser le cœur trancher une annonce reçue avant la santé
            -- à zéro. Seul cet ordre attend. Une mort confirmée l'annule.
            if core:IsDeathPending(src) then
                SetTimeout(100, remettre)
                return
            end
            p.envoi = ordre
            core:Spawn(src, options)
            if p.envoi == ordre then p.envoi = nil end
            if not actuelle() then return end
            p.ordreApparition = nil
            if ordre.motif == 'rotation' then
                announce(src, 'Redzone', S.map.name .. ' · nouvelle partie', 4000)
            elseif ordre.motif == 'entree' then
                announce(src, 'Redzone', S.map.name .. ' · rejoins la zone !', 3000)
                core:Notify(src, 'Prends ta voiture au point véhicule (E), roule jusqu\'à la zone rouge, F pour sortir. On ne peut tirer que DANS la zone. Console (F8) : lobby pour quitter.')
            end
        end
        remettre()
    end

    -- Un autre ordre du cœur (dont une reprise de l'apparition) annule
    -- les anciens rappels. Le signal de notre propre envoi est synchrone.
    AddEventHandler('gf:spawned', function(src)
        local p = S.contacts[src]
        if not p or not p.visite then return end
        p.vitesse = nil
        if not p.envoi then A.annuler(p) end
    end)

    function A.programmerRetour(p)
        local src, v, manche = p.route, p.visite, S.manche
        local attente = {}
        p.attente = attente
        if not A.active(p) then return end
        local function encoreMort()
            return p.attente == attente and S.phase == 'live' and S.manche == manche
                and p.visite == v and A.active(p)
        end
        SetTimeout(Config.RespawnDelay * 1000, function()
            if not encoreMort() then return end
            if GetResourceState('gf_killcam') == 'started' then
                local limite = GetGameTimer() + 30000
                while GetGameTimer() < limite do
                    local ok, reste = pcall(function() return exports.gf_killcam:RemainingMs(src) end)
                    if not ok or type(reste) ~= 'number' or reste <= 0 then break end
                    Wait(100)
                    if not encoreMort() then return end
                end
            end
            if encoreMort() then A.livrer(p, A.preparer(p, 'retour')) end
        end)
    end

    return A
end
