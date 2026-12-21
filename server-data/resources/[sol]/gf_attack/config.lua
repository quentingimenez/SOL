-- gf_attack : réglages nécessaires au client. Les règles restent dans config_serveur.lua.
Config = {}
Config.Items = {
    bandage = {
        label = 'Bandage', key = '3', stat = 'health', amount = 50, duration = 3.0,
        anim = { dict = 'mp_arresting', name = 'a_uncuff' },
    },
    kevlar = {
        label = 'Kevlar', key = '4', stat = 'armour', amount = 50, duration = 3.5,
        anim = { dict = 'clothingtie', name = 'try_tie_negative_a' },
    },
}

-- Opacité du remplissage rouge de la zone sur la carte (0 à 255).
-- 255 = rouge plein ; plus bas = on voit les rues à travers, mais les cercles
-- qui composent le remplissage se devinent un peu là où ils se chevauchent.
Config.MapFillAlpha = 210

Config.Teams = {
    A = { label = 'Équipe Rouge', color = '#ff5a5f' },
    B = { label = 'Équipe Bleue', color = '#4ea8ff' },
}
