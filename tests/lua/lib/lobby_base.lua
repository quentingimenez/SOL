-- =============================================================================
--  Base des personnages du lobby (gf_lobby/characters.lua) pour les tests qui
--  ne la testent pas : import déjà fait, lignes relisibles, réponse immédiate.
--  Les pannes sont testées dans lobby_characters_test.lua. Les personnages sont
--  encodés puis relus : le test doit aussi fournir un vrai json (M.json).
-- =============================================================================

local M = { json = require('json') }

M.nouvelleBase = require('characters_db').immediate

M.gf_db = require('comptes')({ Pret = function() return true end })

-- Charge un script serveur du lobby ; l'attente de la base finit aussitôt.
function M.charger(sb, chemin)
    local avant = #sb.threads
    sb:load(chemin)
    if chemin:find('/characters.lua', 1, true) then sb:runThread(avant + 1) end
end

return M
