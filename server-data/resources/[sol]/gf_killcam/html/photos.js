/* Photos d armes du HUD, pour la video. Chaque photo passe par fetch puis
   createImageBitmap, jamais par une balise img : une image d une autre origine
   rendrait le canvas illisible (« tainted ») et couperait la capture. Un echec
   laisse simplement la silhouette. Module sans DOM. */
(function (racine, fabrique) {
  'use strict';
  var api = fabrique();
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  } else {
    racine.GFKillcamPhotos = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  var PHOTOS_MAX = 32;
  var URL_MAX = 400000;
  var NOM = /^\w{1,64}$/;
  var PREFIXES = ['https://cfx-nui-gf_thumbs/', 'data:image/png;base64,',
    'data:image/jpeg;base64,', 'data:image/webp;base64,'];

  function urlSure(url) {
    return typeof url === 'string' && url.length <= URL_MAX &&
      PREFIXES.some(function (p) { return url.slice(0, p.length) === p; });
  }

  function fermer(image) {
    try { if (image && typeof image.close === 'function') image.close(); } catch (e) { /* deja fermee */ }
  }

  /* options : { fetch, createImageBitmap, onChange } */
  function creer(options) {
    var adresses = new Map();     /* catalogue du HUD, y compris les armes rangées */
    var charges = new Map();      /* nom -> { url, image }, ordre de dernière utilisation */

    function demander(nom, entree) {
      /* (0, f)() : appel sans objet, sinon FiveM leve « Illegal invocation ». */
      Promise.resolve().then(function () {
        return (0, options.fetch)(entree.url);
      }).then(function (reponse) {
        if (!reponse || !reponse.ok) throw new Error('photo indisponible');
        return reponse.blob();
      }).then(function (blob) {
        return (0, options.createImageBitmap)(blob);
      }).then(function (image) {
        if (charges.get(nom) !== entree) { fermer(image); return; }
        entree.image = image;
        if (typeof options.onChange === 'function') options.onChange();
      }).catch(function () { /* la silhouette reste */ });
    }

    function retirer(entree, nom) {
      charges.delete(nom);
      fermer(entree.image);
    }

    /* Un instantané remplace les URL. Les messages suivants les complètent.
       Seules les armes du HUD ont besoin d'une image, y compris si leur URL
       arrive après la sélection. Sans sélection explicite, charger le lot reçu. */
    function charger(table, noms, complet) {
      if (typeof options.fetch !== 'function' || typeof options.createImageBitmap !== 'function') return;
      var cles = table && typeof table === 'object' ? Object.keys(table) : [];
      if (complet) adresses.clear();
      cles.forEach(function (nom) {
        if (!NOM.test(nom)) return;
        var url = table[nom];
        if (urlSure(url)) adresses.set(nom, url);
        else if (url === false || url === null) adresses.delete(nom);
      });
      if (complet || cles.length) {
        charges.forEach(function (entree, nom) {
          if (adresses.get(nom) === entree.url) return;
          retirer(entree, nom);
          if (entree.image && typeof options.onChange === 'function') options.onChange();
        });
      }

      (noms || cles).forEach(function (nom) {
        var url = adresses.get(nom);
        if (!url) return;
        var entree = charges.get(nom);
        if (entree) {
          charges.delete(nom);
        } else {
          entree = { url: url, image: null };
          demander(nom, entree);
        }
        charges.set(nom, entree);
      });
      /* Attendre d'avoir replacé les deux emplacements en fin de file. */
      while (charges.size > PHOTOS_MAX) {
        var vieux = charges.keys().next().value;
        retirer(charges.get(vieux), vieux);
      }
    }

    function oublier() {
      adresses.clear();
      charges.forEach(retirer);
    }

    function obtenir(nom) {
      var entree = charges.get(nom);
      return entree ? entree.image : null;
    }

    return { charger: charger, obtenir: obtenir, oublier: oublier };
  }

  return { creer: creer };
});
