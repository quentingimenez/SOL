-- Une instance conserve son propre cycle jusqu'à une unique clôture.
-- Les noms des joueurs partis sont figés au départ et suivent leur bilan.
GfAttackBilan = {}
local M = GfAttackBilan

function M.tableau(etat, eachPlayer)
    local rows = {}
    eachPlayer(function(_, t, st, uid)
        rows[#rows + 1] = {
            cells = { st.nom, Config.Teams[t].label, st.kills, st.deaths,
                etat.vivants[uid] and 'En vie' or '—' },
            color = Config.Teams[t].color,
        }
    end)
    table.sort(rows, function(a, b) return a.cells[3] > b.cells[3] end)
    local data = {
        title = ('Attaque de zone · %d - %d'):format(etat.score.A, etat.score.B),
        columns = { 'Joueur', 'Équipe', 'Kills', 'Morts', 'État' },
        rows = rows,
    }
    eachPlayer(function(src) TriggerClientEvent('gf_ui:scoreboard', src, data) end)
end

local function classement(bilan, winner, participants, partis, score)
    local players = {}
    for _, p in ipairs(partis) do
        players[#players + 1] = {
            name = p.nom or '?', team = p.equipe,
            kills = p.kills, deaths = p.deaths,
        }
    end
    for _, p in ipairs(participants) do
        players[#players + 1] = {
            compte = p.compte, name = p.nom, team = p.equipe,
            kills = p.kills, deaths = p.deaths,
        }
    end
    table.sort(players, function(a, b)
        if a.kills ~= b.kills then return a.kills > b.kills end
        if a.deaths ~= b.deaths then return a.deaths < b.deaths end
        return a.name < b.name
    end)
    -- Journal local : mêmes lignes triées que celles envoyées aux clients.
    local journalRows = {}
    for _, player in ipairs(players) do
        journalRows[#journalRows + 1] = {
            name = player.name, team = player.team, kills = player.kills, deaths = player.deaths,
        }
    end
    TriggerEvent('gf:matchResults', { mode = 'attack', instance = bilan.bucket, forced = bilan.essai, rows = journalRows })
    local best = players[1] and players[1].kills or 0
    local scoreText = ('%s %d - %d %s'):format(
        Config.Teams.A.label, score.A, score.B, Config.Teams.B.label)
    for _, destinataire in ipairs(participants) do
        local rows = {}
        for _, player in ipairs(players) do
            rows[#rows + 1] = {
                name = player.name, team = Config.Teams[player.team].label,
                color = Config.Teams[player.team].color, kills = player.kills,
                deaths = player.deaths, mine = player.compte == destinataire.compte,
                best = best > 0 and player.kills == best,
            }
        end
        local src = GfParticipants.route(destinataire)
        if src then
            TriggerClientEvent('gf_ui:match_results', src, {
                won = destinataire.equipe == winner, score = scoreText, rows = rows,
            })
        end
    end
end

function M.nouveau(etat, bucket)
    return { etat = etat, bucket = bucket, actif = false, essai = false }
end

function M.debut(bilan, carte)
    local etat, joueurs = bilan.etat, {}
    bilan.essai, bilan.actif = etat.essai == true, true
    for uid, equipe in pairs(etat.equipes) do
        -- Les morts déjà retenues entre l'entrée et la première sélection
        -- font partie du classement, avant l'ouverture du journal du match.
        local st = etat.stats[uid]
        local p = GfParticipants.confirmer(st.place.route, st.place.visite, equipe)
        if p then
            p.kills, p.deaths = st.kills, st.deaths
            joueurs[#joueurs + 1] = p
        end
    end
    TriggerEvent('gf:matchStarted', {
        mode = 'attack', instance = bilan.bucket, map = carte, joueurs = joueurs, forced = bilan.essai,
    })
end

function M.fin(bilan, effet, carte)
    if not bilan.actif then return end
    bilan.actif = false
    local participants = {}
    for _, p in ipairs(effet.participants) do
        local st = bilan.etat.stats[p.uid]
        local fiche = st and GfParticipants.confirmer(st.place.route, st.place.visite, p.equipe)
        if fiche then
            fiche.won = p.equipe == effet.gagnant
            fiche.kills, fiche.deaths = p.kills, p.deaths
            participants[#participants + 1] = fiche
        end
    end
    TriggerEvent('gf:matchEnded', {
        mode = 'attack', instance = bilan.bucket, forced = bilan.essai, map = carte,
        participants = participants, score = { A = effet.score.A, B = effet.score.B },
    })
    classement(bilan, effet.gagnant, participants, effet.partis, effet.score)
end

function M.abandon(bilan, raison)
    if not bilan.actif then return end
    bilan.actif = false
    TriggerEvent('gf:matchAborted', {
        mode = 'attack', instance = bilan.bucket, forced = bilan.essai, raison = raison,
    })
end
