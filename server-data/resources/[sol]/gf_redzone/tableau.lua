-- =============================================================================
--  gf_redzone - TABLEAU DES SCORES (module serveur pur, sans natif FiveM)
--  Décide qui reçoit le tableau, quand, et avec combien de lignes :
--    - tableau fermé : les premiers et la ligne du joueur (version légère), au
--      plus toutes les `lightMs`, seulement si ces lignes ont changé ;
--    - tableau ouvert (touche) : toutes les lignes, tout de suite à l'ouverture,
--      puis au plus toutes les `fullMs` pendant la partie, seulement si le
--      tableau a changé ;
--    - fin de partie : toutes les lignes à tous, sans attendre.
--  Testé par tests/lua/redzone_scoreboard_test.lua.
-- =============================================================================

GFRedzoneTableau = {}
local T = GFRedzoneTableau

--- reglages = Config.Scoreboard : { top, lightMs, fullMs }.
function T.nouveau(reglages)
    return {
        reglages = reglages,
        version = 1,  -- augmente à chaque changement de score
        lu = nil,     -- dernier tableau lu, réutilisé tant que la version ne change pas
        joueurs = {}, -- [src] = { ouvert, cle, verifie, complet, legerA, completA }
    }
end

local function suivi(etat, src)
    local j = etat.joueurs[src]
    if not j then
        j = { ouvert = false }
        etat.joueurs[src] = j
    end
    return j
end

--- Un score, un joueur ou la carte a changé.
function T.changer(etat) etat.version = etat.version + 1 end

--- Début et fin de partie : le prochain envoi n'attend pas son délai.
function T.sansAttendre(etat)
    for _, j in pairs(etat.joueurs) do j.legerA, j.completA = nil, nil end
end

--- Le joueur ouvre (vrai) ou ferme (faux) son tableau. À l'ouverture, le
--- tableau complet part sans attendre `fullMs` : la demande est déjà limitée
--- par le serveur (Config.ScoreboardRateLimit).
function T.ouvrir(etat, src, ouvert)
    local j = suivi(etat, src)
    j.ouvert = ouvert
    if ouvert then j.completA = nil end
end

--- Le joueur quitte le mode.
function T.oublier(etat, src) etat.joueurs[src] = nil end

local function passe(depuis, delai, maintenant) return not depuis or maintenant - depuis >= delai end

local function texte(cells) return table.concat(cells, '\31') end

-- Lit le tableau une seule fois par version ; `rangs` et `haut` servent à
-- toutes les versions légères.
local function lire(etat, lecture)
    if not etat.lu or etat.lu.version ~= etat.version then
        local data = lecture()
        local haut, rangs, cles = {}, {}, { data.title, tostring(#data.rows) }
        for rang, ligne in ipairs(data.rows) do
            rangs[data.srcs[rang]] = rang
            if rang <= etat.reglages.top then
                haut[rang] = ligne
                cles[#cles + 1] = texte(ligne.cells)
            end
        end
        etat.lu = { version = etat.version, data = data, haut = haut, rangs = rangs, cle = table.concat(cles, '\30') }
    end
    return etat.lu
end

local function tableau(lu, lignes, src)
    return { title = lu.data.title, columns = lu.data.columns, rows = lignes,
        total = #lu.data.rows, myRank = lu.rangs[src] }
end

-- Ce que le joueur voit en version légère, résumé en un texte : sert à savoir
-- si elle a changé depuis son dernier tableau.
local function cleLegere(lu, src)
    local rang = lu.rangs[src]
    return rang and lu.cle .. '\29' .. texte(lu.data.rows[rang].cells) or lu.cle
end

local function lignesLegeres(etat, lu, src)
    local lignes = {}
    for i, ligne in ipairs(lu.haut) do lignes[i] = ligne end
    local rang = lu.rangs[src]
    if rang and rang > etat.reglages.top then lignes[#lignes + 1] = lu.data.rows[rang] end
    return lignes
end

--- Envois à faire maintenant : liste de { src, data }.
--- joueurs : table indexée par src ; fin : la partie est finie (tous regardent
--- le tableau) ; lecture() rend { title, columns, rows = { {cells} }, srcs },
--- srcs[i] étant le joueur de la ligne i. Elle n'est appelée que si besoin.
function T.envois(etat, joueurs, maintenant, fin, lecture)
    local R, liste = etat.reglages, {}
    for src in pairs(joueurs) do
        local j = suivi(etat, src)
        if fin or j.ouvert then
            if j.complet ~= etat.version and passe(j.completA, R.fullMs, maintenant) then
                local lu = lire(etat, lecture)
                j.complet, j.cle, j.completA = etat.version, cleLegere(lu, src), maintenant
                j.verifie = etat.version
                liste[#liste + 1] = { src = src, data = tableau(lu, lu.data.rows, src) }
            end
        elseif j.verifie ~= etat.version and passe(j.legerA, R.lightMs, maintenant) then
            local lu = lire(etat, lecture)
            local cle = cleLegere(lu, src)
            j.verifie = etat.version
            if cle ~= j.cle then
                local lignes = lignesLegeres(etat, lu, src)
                j.cle, j.legerA = cle, maintenant
                -- Peu de joueurs : la version légère est déjà le tableau complet.
                j.complet = #lignes == #lu.data.rows and etat.version or nil
                liste[#liste + 1] = { src = src, data = tableau(lu, lignes, src) }
            end
        end
    end
    return liste
end
