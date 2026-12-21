-- =============================================================================
--  gf_ui - relais du HUD vers la capture de killcam.
--  Chaque message NUI (hud, annonce, notification, kill feed, armes, objets,
--  classement...) part d'abord vers la page, puis par l'evenement local
--  gf_ui:hudMessage. L'export GetHudState rend les derniers etats dans une
--  table neuve, sans exposer la table interne.
--
--  package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
--  lua5.4 tests/lua/ui_hud_relais_test.lua   (GF_ROOT = racine du depot)
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local UI = 'server-data/resources/[sol]/gf_ui/'

-- ---------------------------------------------------------------- Bac a sable

-- Commandes enregistrees par gf_ui (raccourci du classement).
local commandes = {}
local raccourcis = {}

local sb = F.sandbox({
    resource = 'gf_ui',
    globals = {
        joaat = function() return 1 end,
        RegisterCommand = function(nom, fn) commandes[nom] = fn end,
        RegisterKeyMapping = function(commande, libelle, mapper, touche) raccourcis[commande] = touche end,
        SetNuiFocusKeepInput = function() end,
        LocalPlayer = { state = { gf_mode = 'lobby' } },
        PlayerId = function() return 1 end,
        GetPlayerName = function(id) return id == 1 and 'Moi' or nil end,
        GetPlayerServerId = function(id) return id end,
        -- gf_thumbs est arrete : requestWeaponPhotos ne cree aucun thread.
        GetResourceState = function() return 'stopped' end,
        -- Thread vitals : joueur en vie, 150 PV sur 200 et 25 de kevlar.
        PlayerPedId = function() return 1 end,
        IsEntityVisible = function() return true end,
        GetEntityMaxHealth = function() return 200 end,
        GetEntityHealth = function() return 150 end,
        IsEntityDead = function() return false end,
        GetPedArmour = function() return 25 end,
        GetResourceKvpString = function() return nil end,
    },
})

-- Ordre observe : message NUI puis relais (ou l'inverse si le code regresse).
local journal = {}
local envoyerNui = sb.env.SendNUIMessage

sb.env.SendNUIMessage = function(msg)
    journal[#journal + 1] = { genre = 'nui', msg = msg }
    envoyerNui(msg)
end

sb.env.AddEventHandler('gf_ui:hudMessage', function(msg)
    journal[#journal + 1] = { genre = 'relais', msg = msg }
end)

-- Ordre du fxmanifest : la pile de calques, les préférences, puis le client.
sb:load(UI .. 'layers.lua')
sb:load(UI .. 'prefs.lua')
sb:load(UI .. 'client.lua')

-- ------------------------------------------------------------------- Helpers

local function vider()
    journal = {}
    sb.nuiMessages = {}
end

local function messagesNui()
    local liste = {}
    for i = 1, #journal do
        if journal[i].genre == 'nui' then liste[#liste + 1] = journal[i].msg end
    end
    return liste
end

local function messagesRelais()
    local liste = {}
    for i = 1, #journal do
        if journal[i].genre == 'relais' then liste[#liste + 1] = journal[i].msg end
    end
    return liste
end

-- Vérifie un message relayé tel quel : NUI d'abord, relais identique ensuite.
local function verifierRelais(nom, charge, attendu)
    vider()
    sb:emit(nom, charge)
    T.equal(#journal, 2, nom .. ' : message NUI puis relais')
    T.equal(journal[1].genre, 'nui', nom .. ' : NUI emis en premier')
    T.deepEqual(journal[1].msg, attendu, nom .. ' : message NUI')
    T.equal(journal[2].genre, 'relais', nom .. ' : relais emis ensuite')
    T.deepEqual(journal[2].msg, attendu, nom .. ' : relais identique')
end

-- ------------------------------------------------------- Cas 1 : hud relaye

vider()
local hud = { title = 'SOL PVP', subtitle = 'Test', timer = 42 }
sb:emit('gf_ui:hud', hud)
T.equal(#journal, 2, 'cas 1 : message NUI puis relais')
T.equal(journal[1].genre, 'nui', 'cas 1 : NUI emis en premier')
T.deepEqual(journal[1].msg, { type = 'hud', data = hud }, 'cas 1 : message NUI du hud')
T.equal(journal[2].genre, 'relais', 'cas 1 : relais emis ensuite')
T.deepEqual(journal[2].msg, { type = 'hud', data = hud }, 'cas 1 : relais identique')
T.equal(sb.provided.GetHudState().hud, hud, 'cas 1 : dernier hud memorise')

-- ------------------------------------------- Cas 2 : loadout_open non relaye

vider()
local focusAvant
sb.env.AddEventHandler('gf_ui:beforeLoadout', function()
    focusAvant = #sb.focusCalls
end)
local appels = #sb.focusCalls
sb:emit('gf_ui:loadout_open', nil)
T.equal(focusAvant, appels, 'killcam fermée avant la prise de focus du menu')
T.equal(sb.focusCalls[appels + 1][1], true, 'le menu prend ensuite le focus')
T.equal(#messagesRelais(), 0, 'cas 2 : loadout_open non relaye')
T.equal(#messagesNui(), 1, 'cas 2 : loadout_open envoye a la page')
T.equal(messagesNui()[1].type, 'loadout_open', 'cas 2 : type loadout_open')

-- L'ecran de fin de match n'est pas non plus un calque du HUD.
vider()
sb:emit('gf_ui:match_results', { rows = {} })
T.equal(#messagesRelais(), 0, 'cas 2 : match_results non relaye')
T.equal(messagesNui()[1].type, 'match_results', 'cas 2 : match_results envoye a la page')

-- -------------------------------------------- Cas 5 : armes et objets relayes

vider()
local armes = {
    { key = '1', name = 'WEAPON_PISTOL', label = 'Pistolet', clip = 12, clipMax = 12, active = true },
}
sb:emit('gf_ui:weapons', armes)
T.equal(#journal, 2, 'cas 5 : armes NUI puis relais')
T.deepEqual(journal[1].msg, { type = 'weapons', data = armes }, 'cas 5 : message NUI des armes')
T.deepEqual(journal[2].msg, { type = 'weapons', data = armes }, 'cas 5 : relais des armes')
T.equal(sb.provided.GetHudState().weapons, armes, 'cas 5 : dernieres armes memorisees')

local objets = { { id = 'bandage', key = '3', label = 'Bandage', count = 2 } }
sb:emit('gf_ui:items', objets)
T.equal(#journal, 4, 'cas 5 : objets NUI puis relais')
T.deepEqual(journal[3].msg, { type = 'items', data = objets }, 'cas 5 : message NUI des objets')
T.deepEqual(journal[4].msg, { type = 'items', data = objets }, 'cas 5 : relais des objets')
T.equal(sb.provided.GetHudState().items, objets, 'cas 5 : derniers objets memorises')

-- --------------------------------------- Cas 6 : killfeed nil -> killfeed_clear

vider()
sb:emit('gf_ui:killfeed', nil)
T.equal(#journal, 2, 'cas 6 : killfeed_clear NUI puis relais')
T.deepEqual(journal[1].msg, { type = 'killfeed_clear' }, 'cas 6 : NUI killfeed_clear')
T.deepEqual(journal[2].msg, { type = 'killfeed_clear' }, 'cas 6 : relais killfeed_clear')

-- -------------------------------------------------- Cas 4 : hud nil efface

vider()
sb:emit('gf_ui:hud', nil)
T.equal(#journal, 2, 'cas 4 : hud nil NUI puis relais')
T.deepEqual(journal[1].msg, { type = 'hud' }, 'cas 4 : NUI hud nil')
T.deepEqual(journal[2].msg, { type = 'hud' }, 'cas 4 : relais hud nil')
T.equal(sb.provided.GetHudState().hud, nil, 'cas 4 : etat hud efface')

-- ------------------------------------------- Autres messages relayes du HUD

verifierRelais('gf_ui:announce', { title = 'Annonce', subtitle = 'Test', duration = 3000 },
    { type = 'announce', data = { title = 'Annonce', subtitle = 'Test', duration = 3000 } })
verifierRelais('gf_ui:hit', { damage = 25, direction = 'front' },
    { type = 'hit', data = { damage = 25, direction = 'front' } })
verifierRelais('gf_ui:kill', { text = 'DOUBLE KILL' },
    { type = 'kill', data = { text = 'DOUBLE KILL' } })
verifierRelais('gf_ui:scoreboard', { title = 'Classement', columns = {}, rows = {} },
    { type = 'scoreboard', data = { title = 'Classement', columns = {}, rows = {} } })

-- Notify : gf_ui normalise le texte et les valeurs par defaut.
vider()
sb:emit('gf_ui:notify', { text = 'Bien joue' })
T.equal(#journal, 2, 'notify : message NUI puis relais')
T.deepEqual(journal[1].msg, {
    type = 'notify',
    data = { text = 'Bien joue', level = 'info', title = 'SOL PVP', duration = 5000 },
}, 'notify : message NUI normalise')
T.deepEqual(journal[2].msg, journal[1].msg, 'notify : relais identique')

-- scoreboard_show : visible true puis false, passes par afficher.
vider()
sb:emit('gf_ui:scoreboard_show', 100)
T.deepEqual(messagesNui()[1], { type = 'scoreboard_visible', visible = true },
    'scoreboard_show : NUI visible')
T.deepEqual(messagesRelais()[1], { type = 'scoreboard_visible', visible = true },
    'scoreboard_show : relais visible')
sb:advance(100)
T.deepEqual(messagesNui()[2], { type = 'scoreboard_visible', visible = false },
    'scoreboard_show : NUI masque apres le delai')
T.deepEqual(messagesRelais()[2], { type = 'scoreboard_visible', visible = false },
    'scoreboard_show : relais masque apres le delai')

-- Commandes +gf_scoreboard / -gf_scoreboard : les deux chemins relayent.
vider()
T.equal(type(commandes['+gf_scoreboard']), 'function', 'commande +gf_scoreboard enregistree')
T.equal(type(commandes['-gf_scoreboard']), 'function', 'commande -gf_scoreboard enregistree')
commandes['+gf_scoreboard']()
T.equal(#journal, 2, 'commande + : NUI puis relais')
T.deepEqual(journal[1].msg, { type = 'scoreboard_visible', visible = true }, 'commande + : NUI')
T.deepEqual(journal[2].msg, { type = 'scoreboard_visible', visible = true }, 'commande + : relais')
commandes['-gf_scoreboard']()
T.equal(#journal, 4, 'commande - : NUI puis relais')
T.deepEqual(journal[3].msg, { type = 'scoreboard_visible', visible = false }, 'commande - : NUI')
T.deepEqual(journal[4].msg, { type = 'scoreboard_visible', visible = false }, 'commande - : relais')

-- Raccourci par défaut : TAB (l'ancien défaut Z est la touche physique W en
-- AZERTY). Aucun conflit avec la roue d'armes de GTA : gf_core coupe déjà le
-- contrôle 37 en permanence, et un mapping FiveM reste indépendant des
-- contrôles GTA désactivés (comme les touches 1 à 4 des items).
T.equal(raccourcis['+gf_scoreboard'], 'TAB', 'raccourci classement : TAB par défaut')

-- ------------------------------------------------------- Thread vitals relaye

-- Le harnais relance le corps du thread a chaque appel : on garde une meme
-- invocation pour deux tours de boucle, sinon l'etat local (shown) serait
-- reinitialise et le masquage ne pourrait pas etre observe.
local attenteNormale = sb.env.Wait
local tours = 0

vider()
sb.env.LocalPlayer.state.gf_mode = 'attack'
sb.env.Wait = function()
    tours = tours + 1
    if tours == 1 then return end
    error(F.STOP, 0)
end
sb:runThread(2)
sb.env.Wait = attenteNormale
T.equal(#journal, 2, 'vitals : une seule emission sur deux tours sans changement')
T.deepEqual(journal[1].msg, { type = 'vitals', data = { health = 50, armour = 25 } },
    'vitals : message NUI')
T.deepEqual(journal[2].msg, { type = 'vitals', data = { health = 50, armour = 25 } },
    'vitals : relais')
T.deepEqual(sb.provided.GetHudState().vitals, { health = 50, armour = 25 },
    'vitals : etat memorise')

-- Masquage : dans la meme invocation, le deuxieme tour voit le mode lobby et
-- envoie data nil, relaye et memorise.
tours = 0
vider()
sb.env.LocalPlayer.state.gf_mode = 'attack'
sb.env.Wait = function()
    tours = tours + 1
    if tours == 1 then
        sb.env.LocalPlayer.state.gf_mode = 'lobby'
        return
    end
    error(F.STOP, 0)
end
sb:runThread(2)
sb.env.Wait = attenteNormale
T.equal(#journal, 4, 'vitals nil : donnees puis masquage')
T.deepEqual(journal[1].msg, { type = 'vitals', data = { health = 50, armour = 25 } },
    'vitals nil : donnees NUI')
T.deepEqual(journal[2].msg, { type = 'vitals', data = { health = 50, armour = 25 } },
    'vitals nil : donnees relais')
T.deepEqual(journal[3].msg, { type = 'vitals' }, 'vitals nil : masquage NUI')
T.deepEqual(journal[4].msg, { type = 'vitals' }, 'vitals nil : masquage relais')
T.equal(sb.provided.GetHudState().vitals, nil, 'vitals nil : etat efface')

-- ------------------------- Cas 3 : GetHudState rend les etats sans les exposer

local etatHud = { title = 'Etat courant' }
local etatItems = { { id = 'kevlar', count = 1 } }
local etatArmes = { { key = '1', name = 'WEAPON_SMG', active = true } }
local etatScore = { title = 'Score', columns = {}, rows = {} }

sb:emit('gf_ui:hud', etatHud)
sb:emit('gf_ui:items', etatItems)
sb:emit('gf_ui:weapons', etatArmes)
sb:emit('gf_ui:scoreboard', etatScore)

-- Le thread vitals est masque : on le relance en jeu pour alimenter l'etat.
sb.env.LocalPlayer.state.gf_mode = 'attack'
sb:runThread(2)

local premier = sb.provided.GetHudState()
local second = sb.provided.GetHudState()
T.check(premier ~= second, 'cas 3 : deux appels rendent deux tables distinctes')
T.equal(premier.hud, etatHud, 'cas 3 : hud rendu')
T.deepEqual(premier.vitals, { health = 50, armour = 25 }, 'cas 3 : vitals rendu')
T.equal(premier.items, etatItems, 'cas 3 : items rendu')
T.equal(premier.weapons, etatArmes, 'cas 3 : weapons rendu')
T.equal(premier.scoreboard, etatScore, 'cas 3 : scoreboard rendu')

-- Modifier la copie ne touche pas l'etat interne.
premier.hud = nil
premier.vitals = { health = 0, armour = 0 }
premier.items = {}
premier.weapons = nil
premier.scoreboard = nil

local troisieme = sb.provided.GetHudState()
T.equal(troisieme.hud, etatHud, 'cas 3 : hud interne inchange')
T.deepEqual(troisieme.vitals, { health = 50, armour = 25 }, 'cas 3 : vitals interne inchange')
T.equal(troisieme.items, etatItems, 'cas 3 : items interne inchange')
T.equal(troisieme.weapons, etatArmes, 'cas 3 : weapons interne inchange')
T.equal(troisieme.scoreboard, etatScore, 'cas 3 : scoreboard interne inchange')

-- En 4:3 étiré, le bord fourni par le repère graphique peut être trop à gauche.
local ratio, rappel = 4/3
sb.env.GetAspectRatio = function() return ratio end
sb.env.GetSafeZoneSize = function() return 0.97 end
sb.env.SetScriptGfxAlign = function() end
sb.env.ResetScriptGfxAlign = function() end
sb.env.GetScriptGfxPosition = function() return 309/1920, 0.985 end
sb.env.SetTimeout = function(_, fn) rappel = fn end
vider()
sb:emit('gf_ui:radio', { team = 'A' })
T.equal(math.floor(journal[1].msg.x * 1920 + 0.5), 389, '4:3 étiré : bord visible du radar')
T.equal(math.floor((1 - journal[1].msg.y) * 1080 + 0.5), 36, 'alignement bas du radar')
ratio = 16/9
rappel()
T.equal(math.floor(journal[3].msg.x * 3840 + 0.5), 618, '4K : conserve la limite la plus à droite')
sb:emit('gf_ui:radio', {})
vider()
rappel()
T.equal(#journal, 0, 'hors Attaque : plus de suivi du radar')

T.finish('Relais HUD gf_ui')
