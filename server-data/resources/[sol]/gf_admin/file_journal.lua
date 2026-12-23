-- =============================================================================
--  gf_admin - FILE MÉMOIRE DU JOURNAL (module pur, aucune native FiveM)
--  Garde les lignes d'audit pendant une panne de base (gf_db pas prêt) pour
--  les écrire quand la base revient. Bornée : au-delà de la capacité, la plus
--  ancienne ligne est écartée et le nombre écarté est rendu à l'appelant.
--  Chargé par fxmanifest dans gf_admin, et par dofile dans tests/lua/.
-- =============================================================================

FileJournal = {}

local Journal = {}
Journal.__index = Journal

--- Crée une file de `capacite` lignes au plus (entier >= 1).
function FileJournal.nouvelle(capacite)
    if type(capacite) ~= 'number' or capacite < 1 or capacite % 1 ~= 0 then
        error('FileJournal : capacité entière supérieure ou égale à 1 attendue', 2)
    end
    return setmetatable({ capacite = capacite, entrees = {} }, Journal)
end

--- Ajoute une ligne. Rend le nombre de lignes écartées (0 le plus souvent).
function Journal:ajouter(entree)
    self.entrees[#self.entrees + 1] = entree
    local ecartees = 0
    while #self.entrees > self.capacite do
        table.remove(self.entrees, 1)
        ecartees = ecartees + 1
    end
    return ecartees
end

--- Nombre de lignes en attente.
function Journal:taille()
    return #self.entrees
end

--- Envoie les lignes dans l'ordre à `envoi(entree)`. Une ligne est retirée
--- seulement si `envoi` rend vrai ; au premier refus, l'envoi s'arrête et la
--- ligne reste en tête pour une reprise ultérieure.
function Journal:vider(envoi)
    while #self.entrees > 0 do
        local premiere = self.entrees[1]
        if not envoi(premiere) then return end
        -- L'attente SQL laisse entrer de nouvelles actions. En cas de
        -- saturation, l'ancienne tête peut déjà avoir quitté la file.
        if self.entrees[1] == premiere then table.remove(self.entrees, 1) end
    end
end
