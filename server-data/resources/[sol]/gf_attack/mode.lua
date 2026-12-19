-- Enregistrement du mode auprès de gf_core : la règle d'entrée reste dans
-- AttackRules, gf_core ne connaît que le contrat du mode.
local function enregistrer()
    exports.gf_core:RegisterMode('attack', {
        label = 'Attaque de zone',
        bucket = Config.Bucket,
        canJoinExport = 'CanJoin',
    })
end

enregistrer()

-- Si gf_core redémarre, son registre est neuf : on réenregistre le mode.
AddEventHandler('onResourceStart', function(res)
    if res == 'gf_core' then enregistrer() end
end)
