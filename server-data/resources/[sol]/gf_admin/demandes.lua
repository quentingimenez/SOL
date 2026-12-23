-- Côté client, une réponse ne peut ouvrir que le panneau qui l'a demandée.
GfDemandesAdmin = {}
local M = GfDemandesAdmin
local serie, active, attente, dernier = 0

function M.annuler()
    active, attente = nil, nil
end

function M.service()
    M.annuler()
    dernier = nil
end

function M.demander()
    serie = serie % 2147483647 + 1
    local numero = serie
    attente = numero
    local function envoyer()
        if attente ~= numero then return end
        dernier = GetGameTimer()
        TriggerServerEvent('gf_admin:requestData', numero)
    end
    -- Regrouper les rafraîchissements trop proches du précédent envoi.
    -- Une fermeture annule également ce rappel différé.
    local delai = dernier and 500 - (GetGameTimer() - dernier) or 0
    if delai > 0 and delai <= 500 then SetTimeout(delai, envoyer) else envoyer() end
end

function M.recevoir(numero)
    if source ~= 65535 or not attente or attente ~= numero then return false end
    active, attente = numero, nil
    return true
end

function M.active() return active end
