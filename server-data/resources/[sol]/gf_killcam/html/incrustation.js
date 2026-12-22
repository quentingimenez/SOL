/* Incrustation du HUD et de l heure dans chaque image de la video.
   Garde l etat du HUD, l horloge du serveur et l identite du joueur, meme
   quand la capture est arretee. Une erreur ici n arrete jamais la capture :
   elle est signalee une seule fois par demarrage et l image part sans. */
(function (racine, fabrique) {
  'use strict';
  var api = fabrique();
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  } else {
    racine.GFKillcamIncrustation = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  function raisonDe(erreur) {
    return erreur && erreur.message ? String(erreur.message) : String(erreur);
  }

  /* options : { HudEtat, HudDessin, Timecode, Photos, fetch, createImageBitmap,
     maintenantMs, onError } ; Photos est facultatif. */
  function creer(options) {
    var HudEtat = options.HudEtat;
    var HudDessin = options.HudDessin;
    var Timecode = options.Timecode;
    var maintenantMs = options.maintenantMs;

    var etat = null;
    var version = null;            /* null : calque HUD a redessiner */
    var epochMs = null;            /* null avant toute heure valide */
    var epochInstant = 0;
    var nom = '';
    var id = '';
    var signalees = {};
    var nomsArmes = [];
    var photos = options.Photos && typeof options.Photos.creer === 'function'
      ? options.Photos.creer({
        fetch: options.fetch,
        createImageBitmap: options.createImageBitmap,
        onChange: redessiner
      }) : null;

    /* Force le redessin du calque HUD (photo ou police arrivee). */
    function redessiner() { version = null; }

    function signaler(origine, raison) {
      if (signalees[origine]) return;
      signalees[origine] = true;
      try { options.onError(origine + ' : ' + String(raison)); } catch (e) { /* silence voulu */ }
    }

    function disponible() {
      return !!(HudEtat && typeof HudEtat.creer === 'function' &&
        HudDessin && typeof HudDessin.dessiner === 'function');
    }

    function obtenirEtat() {
      if (!etat && disponible()) etat = HudEtat.creer();
      return etat;
    }

    /* Les noms viennent de la même liste nettoyée et bornée que le dessin.
       Un changement de chargeur ne doit pas recopier le HUD ni le classement. */
    function memesArmes(liste) {
      if (!Array.isArray(liste) || liste.length !== nomsArmes.length) return false;
      for (var i = 0; i < liste.length; i++) {
        if (!liste[i] || liste[i].name !== nomsArmes[i]) return false;
      }
      return true;
    }

    function lireArmes(courant, temps) {
      var armes = courant.vue(temps).weapons || [];
      return armes.map(function (arme) { return arme.name; });
    }

    function hud(message) {
      try {
        if (message && message.type === 'weapon_photos') {
          if (photos) photos.charger(message.data, nomsArmes);
          return;
        }
        var courant = obtenirEtat();
        if (!courant) return;
        var temps = maintenantMs();
        if (courant.appliquer(message, temps) && photos && message.type === 'weapons' && !memesArmes(message.data)) {
          nomsArmes = lireArmes(courant, temps);
          photos.charger(null, nomsArmes);
        }
      } catch (e) {
        signaler('hud', 'application impossible : ' + raisonDe(e));
      }
    }

    function hudEtat(valeur) {
      try {
        var courant = obtenirEtat();
        if (!courant) return;
        var temps = maintenantMs();
        if (courant.charger(valeur, temps) && photos) {
          nomsArmes = lireArmes(courant, temps);
          photos.charger(valeur.photos, nomsArmes, true);
        }
      } catch (e) {
        signaler('hud', 'chargement impossible : ' + raisonDe(e));
      }
    }

    function horloge(valeur) {
      var nombre = Number(valeur);
      if (!isFinite(nombre)) return;
      epochMs = nombre;
      epochInstant = maintenantMs();
    }

    function identite(infos) {
      var source = infos && typeof infos === 'object' ? infos : {};
      nom = source.nom === undefined || source.nom === null ? '' : String(source.nom);
      id = source.id === undefined || source.id === null ? '' : String(source.id);
    }

    /* Redessine le calque HUD seulement si sa version change, puis le pose. */
    function composerHud(c, tMs) {
      if (!c.ctxHud || !c.canvasHud) return;
      var courant = obtenirEtat();
      if (!courant) return;
      var nouvelle = courant.version(tMs);
      if (version === null || nouvelle !== version) {
        c.ctxHud.clearRect(0, 0, c.largeur, c.hauteur);
        HudDessin.dessiner(c.ctxHud, courant.vue(tMs), c.largeur, c.hauteur,
          photos ? photos.obtenir : null);
        version = nouvelle;
      }
      c.ctx2d.drawImage(c.canvasHud, 0, 0);
    }

    function composerTimecode(c, tMs, ecouleMs, image) {
      if (!Timecode || typeof Timecode.lignes !== 'function' ||
          typeof Timecode.dessiner !== 'function') return;
      var lignes = Timecode.lignes({
        epochMs: epochMs === null ? null : epochMs + (tMs - epochInstant),
        ecouleMs: ecouleMs,
        image: image,
        nom: nom,
        id: id
      });
      Timecode.dessiner(c.ctx2d, lignes, c.largeur, c.hauteur);
    }

    /* c : contexte de rendu de capture.js (ctx2d, canvasHud, ctxHud, tailles). */
    function composer(c, tMs, ecouleMs, image) {
      try {
        composerHud(c, tMs);
      } catch (e) {
        signaler('hud', 'dessin impossible : ' + raisonDe(e));
      }
      try {
        composerTimecode(c, tMs, ecouleMs, image);
      } catch (e) {
        signaler('timecode', 'dessin impossible : ' + raisonDe(e));
      }
    }

    /* Nouveau demarrage : calque a redessiner, erreurs a nouveau signalables. */
    function reinitialiser() {
      version = null;
      signalees = {};
    }

    function oublier() {
      etat = null;
      version = null;
      nomsArmes = [];
      if (photos && photos.oublier) photos.oublier();
    }

    return {
      disponible: disponible,
      hud: hud,
      hudEtat: hudEtat,
      horloge: horloge,
      identite: identite,
      composer: composer,
      redessiner: redessiner,
      reinitialiser: reinitialiser,
      oublier: oublier
    };
  }

  return { creer: creer };
});
