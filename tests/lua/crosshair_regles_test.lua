-- =============================================================================
--  Tests de gf_menu/crosshair_regles.lua : formes reçues de la page, profils,
--  conversion en coordonnées d'écran.
--  Lancement : lua5.4 tests/lua/crosshair_regles_test.lua
-- =============================================================================

local root = os.getenv('GF_ROOT') or '.'
dofile(root .. '/server-data/resources/[sol]/gf_menu/crosshair_regles.lua')
local R = GFCrosshairRegles

local reussis, echecs = 0, 0
local function verifier(nom, fonction)
    local ok, erreur = pcall(fonction)
    if ok then reussis = reussis + 1 else echecs = echecs + 1 print(('ECHEC  %s : %s'):format(nom, tostring(erreur))) end
end

verifier('formes : valeurs bornées, champs manquants refusés', function()
    local f = R.validerRects({
        { x = 6, y = 0, w = 6, h = 2, r = 300, g = -5, b = 10.4, a = 128 },
        { x = 'a', y = 0, w = 1, h = 1, r = 0, g = 0, b = 0, a = 0 },
        { x = 9999, y = 0, w = 9999, h = 1, r = 0, g = 0, b = 0, a = 255 },
    })
    assert(#f == 2, 'forme invalide ignorée')
    assert(f[1].r == 255 and f[1].g == 0 and f[1].b == 10 and f[1].a == 128)
    assert(f[2].x == R.MAX_COORD and f[2].w == R.MAX_TAILLE)
end)

verifier('formes : liste absente ou trop longue', function()
    assert(R.validerRects(nil) == nil)
    assert(R.validerRects('x') == nil)
    local beaucoup = {}
    for i = 1, R.MAX_RECTS + 5 do beaucoup[i] = { x = 0, y = 0, w = 1, h = 1, r = 0, g = 0, b = 0, a = 255 } end
    assert(#R.validerRects(beaucoup) == R.MAX_RECTS)
end)

verifier('nom de profil : nettoyé, borné, vide refusé', function()
    assert(R.nettoyerNom('  Mon   cross  ') == 'Mon cross')
    assert(R.nettoyerNom('') == nil and R.nettoyerNom('   ') == nil and R.nettoyerNom(12) == nil)
    assert(#R.nettoyerNom(string.rep('a', 50)) == R.MAX_NOM)
end)

verifier('profils : ajout, remplacement du même nom, limite, suppression', function()
    local p = {}
    p = R.ajouterProfil(p, 'Valo', { couleur = '#ffffff' })
    p = R.ajouterProfil(p, 'Point', { couleur = '#00ff00' })
    assert(#p == 2 and p[1].nom == 'Valo')
    p = R.ajouterProfil(p, 'valo', { couleur = '#ff0000' })
    assert(#p == 2 and p[1].nom == 'valo' and p[1].reglages.couleur == '#ff0000', 'même nom sans casse remplacé')
    for i = 1, R.MAX_PROFILS + 3 do p = R.ajouterProfil(p, 'P' .. i, {}) end
    assert(#p == R.MAX_PROFILS)
    assert(R.ajouterProfil(p, '', {}) == nil, 'nom vide refusé')
    assert(R.ajouterProfil(p, 'X', 'pas une table') == nil)
    local n = #p
    p = R.supprimerProfil(p, 'p15')
    assert(#p == n - 1)
    assert(#R.supprimerProfil(p, 'inconnu') == n - 1)
end)

verifier('écran : 1080p de référence, centre exact, au moins un pixel', function()
    local x, y, w, h = R.versEcran({ x = 0, y = 0, w = 2, h = 2 }, 1920, 1080)
    assert(x == 0.5 and y == 0.5 and w == 2 / 1920 and h == 2 / 1080)
    x, y, w, h = R.versEcran({ x = 6, y = 0, w = 6, h = 1 }, 3840, 2160)
    assert(x == (1920 + 12) / 3840 and w == 12 / 3840 and h == 2 / 2160, 'mise à l\'échelle 4K')
    x, y, w, h = R.versEcran({ x = 0, y = 0, w = 1, h = 1 }, 1280, 720)
    assert(w == 1 / 1280 and h == 1 / 720, 'jamais moins d\'un pixel')
end)

verifier('seul un profil personnalisé masque le point GTA', function()
    local tick, masque, dessin = nil, 0, nil
    local callbacks = {}
    local function noop() end
    local env = setmetatable({
        GFCrosshairRegles=setmetatable({}, {__index=R}),
        GetResourceKvpString=noop, SetResourceKvp=noop, DeleteResourceKvp=noop,
        json={encode=function() return '{}' end}, SetNuiZindex=noop,
        GetHashKey=function(k) return k end, PlayerPedId=function() return 1 end,
        GetSelectedPedWeapon=function() return 'arme' end, GetWeapontypeGroup=noop,
        IsPedArmed=function() return true end, IsPauseMenuActive=noop,
        IsEntityDead=noop, IsPedInAnyVehicle=noop, PlayerId=noop,
        IsPlayerFreeAiming=function() return true end,
        CreateThread=function(f) tick=coroutine.wrap(f) end, Wait=coroutine.yield,
        RegisterNUICallback=function(k,f) callbacks[k]=f end,
        HideHudComponentThisFrame=function(id) assert(id==14) masque=masque+1 end,
        SendNUIMessage=function(msg) dessin=msg.formes end,
    },{__index=_G})
    assert(loadfile(root..'/server-data/resources/[sol]/gf_menu/crosshair.lua','t',env))()
    tick()
    assert(masque==0 and not dessin)
    callbacks.crosshairAppliquer({reglages={},rects={{x=0,y=0,w=4,h=4,r=255,g=255,b=255,a=255}}},noop)
    tick()
    assert(masque==1 and #dessin==1)
    callbacks.crosshairAppliquer({aucun=true},noop)
    tick()
    assert(masque==1 and dessin==false)
end)

print(('Crosshair : %d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
