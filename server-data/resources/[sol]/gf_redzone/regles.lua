-- =============================================================================
--  gf_redzone - RÈGLES PARTAGÉES (serveur et client, sans natif FiveM)
--  Le serveur décide des dégâts (server.lua, allowDamage) ; le client applique
--  la même règle AVANT le tir, pour ne jamais afficher une mort que le serveur
--  refusera (sinon le tireur voit un corps alors que la victime vit).
--  Testé par tests/lua/redzone_regles_test.lua.
--
--  RÈGLE : on ne tire et on ne meurt QUE dans la zone.
--  - La VICTIME doit être franchement DEDANS : sa marge est négative
--    (franchissement). Le bug signalé venait d'une tolérance de latence
--    appliquée aussi à la victime (jusqu'à 1 m dehors restait touchable).
--  - Cette marge grandit avec sa vitesse de sortie : la position vue par le
--    serveur retarde, donc une victime qui court vers l'extérieur est encore
--    vue dedans alors qu'elle est déjà dehors (jusqu'à vitesse x latence).
--  - Le TIREUR garde une tolérance (MARGE_TIREUR_SERVEUR) : sa position est
--    échantillonnée puis envoyée au serveur, et un joueur qui vient d'entrer
--    dans la zone doit pouvoir tirer sans attendre un aller-retour réseau.
--    Cette tolérance ne rend jamais une victime dehors touchable : les deux
--    positions sont jugées séparément.
-- =============================================================================

GFRedzoneRegles = {}

--- Imprécision fixe (m) : arrondis d'échantillonnage et gigue de position.
GFRedzoneRegles.SEUIL = 0.20

--- Retard (s) couvert entre la position échantillonnée et le coup appliqué :
--- échantillonnage 0,1 s, synchronisation du ped 0,1 s, moitié du ping.
GFRedzoneRegles.LATENCE = 0.30

--- Marge (m) sur la position du TIREUR. Le client bloque dès la ligne (0 m) ;
--- le serveur tolère un mètre, l'écart de sa position en retard.
GFRedzoneRegles.MARGE_TIREUR_SERVEUR = 1.0
GFRedzoneRegles.MARGE_TIREUR_CLIENT = 0.0

--- Borne (m/s) de la vitesse radiale échantillonnée côté serveur. Elle ne sert
--- qu'à filtrer les sauts de position (apparition, téléportation) : au-delà,
--- la position vue est de toute façon en retard de vitesse x LATENCE, marge
--- que franchissement() calcule exactement. Elle doit donc dépasser la vitesse
--- d'un véhicule qui sort de la zone, sinon un passager roulant hors zone à
--- 30 m/s restait touchable plusieurs mètres au-delà de la ligne.
GFRedzoneRegles.VITESSE_MAX = 40.0

--- Distance au bord (m) qu'une victime doit avoir au plus pour être touchable.
--- Négative : il faut être DEDANS. vitesseRadiale : m/s, positive quand la
--- victime s'éloigne du centre. Immobile, il faut être à SEUIL à l'intérieur ;
--- à 7 m/s vers l'extérieur, il faut être à plus de 2 m à l'intérieur.
function GFRedzoneRegles.franchissement(vitesseRadiale)
    local v = tonumber(vitesseRadiale) or 0
    if v < 0 then v = 0 end -- elle rentre : la position vue est déjà en retard vers l'extérieur
    return -(GFRedzoneRegles.SEUIL + v * GFRedzoneRegles.LATENCE)
end

--- La victime peut-elle être touchée ? distVictime : distance au bord de la
--- zone (négative dedans), vitesseRadiale : voir franchissement().
function GFRedzoneRegles.victimeTouchable(distVictime, vitesseRadiale)
    local d = tonumber(distVictime)
    if not d then return false end
    return d <= GFRedzoneRegles.franchissement(vitesseRadiale)
end

--- Vérifier le tireur avant de lire la position ou la vitesse d'une cible.
function GFRedzoneRegles.tireurDansZone(distTireur, margeTireur)
    local d = tonumber(distTireur)
    return d ~= nil and d <= (tonumber(margeTireur) or GFRedzoneRegles.MARGE_TIREUR_SERVEUR)
end

--- Dégâts autorisés entre deux joueurs. distTireur / distVictime : distance
--- au bord de la zone (négative dedans). tireurEnVehicule : tir depuis un
--- véhicule interdit. margeTireur : MARGE_TIREUR_SERVEUR ou
--- MARGE_TIREUR_CLIENT. vitesseRadiale : vitesse de la victime (franchissement).
function GFRedzoneRegles.degatsAutorises(distTireur, distVictime, tireurEnVehicule, margeTireur, vitesseRadiale)
    return not tireurEnVehicule and GFRedzoneRegles.tireurDansZone(distTireur, margeTireur)
        and GFRedzoneRegles.victimeTouchable(distVictime, vitesseRadiale)
end
