/* Timecode de la killcam : heure UTC, duree de clip et signature de capture.
   Module pur, sans DOM : les trois lignes sont calculees puis dessinees sur un
   contexte 2D. Aucune entree hostile ne doit lever. */
(function (racine, fabrique) {
  'use strict';
  var api = fabrique(typeof require === 'function'
    ? require('./nettoyage.js') : racine.GFKillcamNettoyage);
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  } else {
    racine.GFKillcamTimecode = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function (N) {
  'use strict';

  var texte = N.texte;
  var nombreFini = N.nombre;
  var borner = N.borner;
  var mesurer = N.mesurer;
  var couper = N.couper;


  function pad(valeur, taille) {
    var sortie = String(valeur);
    while (sortie.length < taille) sortie = '0' + sortie;
    return sortie;
  }

  /* Lecture protegee : un Proxy hostile peut lever sur l acces a une cle. */
  function lire(source, cle) {
    try {
      return source[cle];
    } catch (e) {
      return undefined;
    }
  }

  function heureUtc(epochMs) {
    if (!(epochMs > 0)) return 'HEURE INCONNUE';
    var date = new Date(epochMs);
    if (!isFinite(date.getTime())) return 'HEURE INCONNUE';
    return pad(date.getUTCFullYear(), 4) + '-' +
      pad(date.getUTCMonth() + 1, 2) + '-' +
      pad(date.getUTCDate(), 2) + ' ' +
      pad(date.getUTCHours(), 2) + ':' +
      pad(date.getUTCMinutes(), 2) + ':' +
      pad(date.getUTCSeconds(), 2) + '.' +
      pad(date.getUTCMilliseconds(), 3) + ' UTC';
  }

  function dureeTplus(ecouleMs) {
    var total = ecouleMs > 0 ? Math.floor(ecouleMs) : 0;
    var heures = Math.floor(total / 3600000);
    var minutes = Math.floor(total / 60000) % 60;
    var secondes = Math.floor(total / 1000) % 60;
    var millis = total % 1000;
    return 'T+' + pad(heures, 2) + ':' + pad(minutes, 2) + ':' +
      pad(secondes, 2) + '.' + pad(millis, 3);
  }

  function nombreImage(valeur) {
    var image = nombreFini(valeur, 0);
    if (!(image > 0)) return 0;
    return Math.floor(image);
  }

  function lignes(donnees) {
    var source = donnees !== null && typeof donnees === 'object' ? donnees : {};

    var epochMs = nombreFini(lire(source, 'epochMs'), NaN);
    var ecouleMs = nombreFini(lire(source, 'ecouleMs'), 0);
    var image = nombreImage(lire(source, 'image'));

    var nom = texte(lire(source, 'nom'), 32);
    if (nom === '') nom = '?';

    var id = lire(source, 'id');
    if (typeof id === 'string' && /^[1-9][0-9]{0,9}$/.test(id)) id = Number(id);
    var confirme = Number.isSafeInteger(id) && id > 0 && id <= 4294967295;

    return [
      heureUtc(epochMs),
      dureeTplus(ecouleMs) + ' #' + pad(image, 6),
      confirme ? nom + ' [' + id + ']' : nom
    ];
  }

  function dessiner(ctx, liste, largeur, hauteur) {
    if (!ctx || typeof ctx.save !== 'function' || typeof ctx.restore !== 'function') return;
    var w = nombreFini(largeur, 0);
    var h = nombreFini(hauteur, 0);
    if (!(w > 0) || !(h > 0)) return;
    if (!Array.isArray(liste) || liste.length === 0) return;

    var k = h / 480;
    ctx.save();
    try {
      var taille = 11 * k;
      var hauteurLigne = 15 * k;
      var x = 6 * k;
      var y = 6 * k;
      var largeurMax = Math.max(1, w - 12 * k);

      for (var i = 0; i < liste.length; i += 1) {
        var contenu = texte(liste[i], 256);
        ctx.font = taille + 'px Consolas, monospace';
        var largeurTexte = mesurer(ctx, contenu);
        if (largeurTexte > largeurMax) {
          contenu = couper(ctx, contenu, largeurMax);
          largeurTexte = mesurer(ctx, contenu);
        }

        var blocLargeur = Math.min(w - x, Math.max(8 * k, largeurTexte + 8 * k));
        var blocHauteur = Math.min(h - y, 14 * k);
        if (!(blocLargeur > 0) || !(blocHauteur > 0)) break;

        ctx.fillStyle = 'rgba(0,0,0,0.7)';
        ctx.fillRect(borner(x, 0, w), borner(y, 0, h),
          borner(blocLargeur, 0, w), borner(blocHauteur, 0, h));
        ctx.fillStyle = '#ffffff';
        ctx.textAlign = 'left';
        ctx.textBaseline = 'alphabetic';
        ctx.fillText(contenu, borner(x + 4 * k, 0, w), borner(y + 11 * k, 0, h));

        y += hauteurLigne;
        if (y >= h) break;
      }
    } finally {
      ctx.restore();
    }
  }

  return { lignes: lignes, dessiner: dessiner };
});
