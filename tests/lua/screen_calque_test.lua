-- Un client, les vrais chemins de la passerelle, de gf_screen et de la pile.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local T = require('assert')
local base = 'server-data/resources/[sol]/'
local sb = F.sandbox({ resource = 'gf_screen', globals = {
    GetInvokingResource = function() return 'gf_testbridge' end,
    ExecuteCommand = function() error('pas de commande screen sur un joueur') end,
    SetNuiFocusKeepInput = function(v) assert(not v) end,
} })
sb:load(base .. 'gf_ui/layers.lua')
local pile = sb.env.Layers.new()
sb.env.exports.gf_ui = {
    GetLayers = function() return { count = pile:count(), top = pile:top() } end,
    PushLayer = function(_, nom) return pile:push(nom) end,
    PopLayer = function(_, nom) return pile:pop(nom) end,
}
for _, nom in ipairs({ 'config.lua', 'flux.lua', 'base64.lua', 'client.lua' }) do
    sb:load(base .. 'gf_screen/' .. nom)
end
sb:load(base .. 'gf_testbridge/protocol.lua')
sb:load(base .. 'gf_testbridge/client.lua')
sb.env.Wait = function() end
local function faire(action, etat)
    local n, fils = #sb.sent, #sb.threads
    sb:emit('gf_testbridge:demande', { page = 'gf_screen', action = action })
    assert(#sb.threads == fils + 1, 'demande reconnue par la passerelle')
    sb:runThread(#sb.threads)
    T.equal(#sb.sent, n + 1, 'seul le rapport quitte le client')
    T.equal(sb.sent[n + 1].nom, 'gf_testbridge:rapport', 'rapport NUI')
    T.equal(sb.sent[n + 1].args[1].etat, etat, 'état de la page')
end
faire('open', 'ouvert')
T.equal(pile:top(), 'gf_screen', 'calque du direct')
T.equal(sb.nuiMessages[1].type, 'viewStart', 'véritable visionneuse sans capture')
T.check(sb.focus[1] and sb.focus[2], 'le bouton est accessible en local')
faire('open', 'refus')
faire('close', 'ferme')
T.equal(pile:count(), 0, 'pile libérée')
T.equal(sb.nuiMessages[2].type, 'viewStop', 'fermeture réelle')
T.check(not sb.focus[1] and not sb.focus[2], 'clavier et souris libérés')
sb:emit('gf_screen:viewStart', { session = 111, preset = 'haute', name = 'Autre vue' })
faire('close', 'echec')
T.equal(pile:top(), 'gf_screen', 'la passerelle ne peut pas fermer la session d’un joueur')
sb:emit('gf_screen:viewStop', 111)
T.equal(pile:count(), 0, 'la vraie session libère le calque')
T.finish('screen calque')
