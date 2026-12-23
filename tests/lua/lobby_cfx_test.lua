-- =============================================================================
--  Tests de gf_lobby/cfx.lua : identifiant Cfx.re, requête au forum, lecture
--  des cartes de profil (photo, pseudo, inscription, titre) et refus des
--  valeurs douteuses.
--  Lancement : lua5.4 tests/lua/lobby_cfx_test.lua
-- =============================================================================

local root = os.getenv('GF_ROOT') or '.'
dofile(root .. '/server-data/resources/[sol]/gf_lobby/cfx.lua')
local C = GFLobbyCfx

local reussis, echecs = 0, 0
local function verifier(nom, fonction)
    local ok, erreur = pcall(fonction)
    if ok then reussis = reussis + 1 else echecs = echecs + 1 print(('ECHEC  %s : %s'):format(nom, tostring(erreur))) end
end

verifier('identifiant : lu dans fivem:, absent sinon', function()
    assert(C.idCfx({ 'license:abc', 'fivem:123456', 'discord:1' }) == '123456')
    assert(C.idCfx({ 'license:abc', 'steam:11' }) == nil)
    assert(C.idCfx({ 'fivem:abc' }) == nil and C.idCfx(nil) == nil)
end)

verifier('compte Cfx sans arrondi et sans conversion ambiguë', function()
    local tresLong = ('9'):rep(58)
    assert(C.idCfx({'fivem:'..tresLong}) == tresLong)
    assert(not C.idCfx({'fivem:012'}) and not C.idCfx({'fivem:0'}))
    assert(not C.idCfx({'fivem:1', 'fivem:2'}))
    assert(C.urlCartes({tresLong, '01', '-3', '3.2', '1e2'}) == C.FORUM .. '/user-cards.json?user_ids=' .. tresLong)
    local cartes = C.lireCartes({users={{id=tresLong,username='exact'},{id=9.9e18,username='arrondi'}}})
    assert(cartes[tresLong] and cartes[tresLong].pseudo == 'exact')
    for cle in pairs(cartes) do assert(cle==tresLong) end
end)

verifier('requête : une URL du forum, ids uniques, limite par lot', function()
    assert(C.urlCartes({ 12, 7, 12 }) == C.FORUM .. '/user-cards.json?user_ids=12,7')
    assert(C.urlCartes({}) == nil)
    local beaucoup = {}
    for i = 1, C.MAX_PAR_REQUETE + 10 do beaucoup[i] = i end
    local url = C.urlCartes(beaucoup)
    local n = select(2, url:gsub(',', ',')) + 1
    assert(n == C.MAX_PAR_REQUETE, 'lot limité : ' .. n)
end)

verifier('photo : modèle du forum mis à la taille, sinon refusée', function()
    assert(C.avatarUrl('/user_avatar/forum.cfx.re/root/{size}/1292_2.png')
        == 'https://forum.cfx.re/user_avatar/forum.cfx.re/root/' .. C.TAILLE .. '/1292_2.png')
    assert(C.avatarUrl('/letter_avatar_proxy/v4/letter/j/8edcca/{size}.png')
        == 'https://forum.cfx.re/letter_avatar_proxy/v4/letter/j/8edcca/' .. C.TAILLE .. '.png')
    assert(C.avatarUrl('https://exemple.com/x.png') == nil, 'autre site refusé')
    assert(C.avatarUrl('/user_avatar/../../x"onerror.png') == nil, 'caractères refusés')
    assert(C.avatarUrl(nil) == nil)
end)

verifier('cartes : profil complet par identifiant', function()
    local cartes = C.lireCartes({ users = {
        { id = 1, username = 'root', avatar_template = '/user_avatar/forum.cfx.re/root/{size}/1292_2.png',
          created_at = '2016-12-21T15:45:57.054Z', title = 'Fondateur' },
        { id = 2, username = 'pas bien<script>', avatar_template = '/user_avatar/x/{size}/1.png' },
        { id = 'x', username = 'sansid' },
    } })
    local p = assert(cartes['1'], 'profil 1')
    assert(p.pseudo == 'root' and p.depuis == '2016-12-21' and p.titre == 'Fondateur')
    assert(p.avatar:find('^https://forum%.cfx%.re/user_avatar/'))
    assert(cartes['2'] and cartes['2'].pseudo == nil, 'pseudo douteux retiré, photo gardée')
    assert(cartes['2'].avatar ~= nil)
    local n = 0
    for _ in pairs(cartes) do n = n + 1 end
    assert(n == 2, 'carte sans identifiant ignorée')
    assert(next(C.lireCartes(nil)) == nil and next(C.lireCartes({ users = 'x' })) == nil)
end)

verifier('Steam : identifiant 64 bits et profil public lu dans le XML', function()
    assert(C.idSteam({ 'license:x', 'steam:110000100000000' }) == '76561197960265728')
    assert(C.idSteam({ 'steam:zz' }) == nil and C.idSteam({}) == nil)
    assert(C.urlSteam('76561197960265728') == 'https://steamcommunity.com/profiles/76561197960265728/?xml=1')
    local xml = [==[<?xml version="1.0"?><profile><steamID64>76561197960265728</steamID64>
<steamID><![CDATA[Joueur Un]]></steamID><privacyState>public</privacyState>
<avatarFull><![CDATA[https://avatars.fastly.steamstatic.com/ab12cd_full.jpg]]></avatarFull>
<memberSince>March 3, 2012</memberSince></profile>]==]
    local p = assert(C.lireSteam(xml), 'profil Steam')
    assert(p.source == 'steam' and p.pseudo == 'Joueur Un')
    assert(p.avatar == 'https://avatars.fastly.steamstatic.com/ab12cd_full.jpg')
    assert(C.lireSteam('<profile><avatarFull><![CDATA[https://evil.com/a.jpg]]></avatarFull></profile>') == nil,
        'photo hors Steam refusée')
    assert(C.lireSteam(nil) == nil and C.lireSteam('<response><error>x</error></response>') == nil)
end)

verifier('Discord : identifiant, requête du bot et photo du CDN', function()
    assert(C.idDiscord({ 'discord:4242' }) == '4242')
    assert(C.idDiscord({ 'discord:abc' }) == nil)
    assert(C.urlDiscord('42') == 'https://discord.com/api/v10/users/42')
    local p = assert(C.lireDiscord({ id = '42', username = 'joueur', global_name = 'Joueur', avatar = 'a1b2c3' }))
    assert(p.source == 'discord' and p.pseudo == 'Joueur')
    assert(p.avatar == 'https://cdn.discordapp.com/avatars/42/a1b2c3.png?size=128')
    assert(C.lireDiscord({ id = '42', username = 'joueur', avatar = nil }) == nil, 'sans photo : rien')
    assert(C.lireDiscord({ id = '42', avatar = 'a"b' }) == nil)
end)

verifier('Cfx.re : la source est indiquée', function()
    local cartes = C.lireCartes({ users = { { id = 3, username = 'x', avatar_template = '/user_avatar/f/x/{size}/1.png' } } })
    assert(cartes['3'].source == 'cfx')
end)

print(('Profil Cfx.re : %d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
