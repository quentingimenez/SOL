/* Anneau de chunks encodes : module pur, sans DOM, testable sous Node.
   Un chunk vaut { timestampUs, keyFrame, data: Uint8Array }.
   push() horodate ; size() compte ; select(nowUs, durationUs, keepUs) purge
   les chunks plus vieux que keepUs puis renvoie la fenetre demandee, toujours
   a partir d'un keyframe. */
(function (root, factory) {
  'use strict';
  var api = factory();
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  } else {
    root.GFKillcamRing = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  function estNombre(value) {
    return typeof value === 'number' && isFinite(value);
  }

  /* Copie validee d'un chunk : ni reference externe, ni donnee manquante. */
  function normaliser(chunk) {
    if (!chunk || typeof chunk !== 'object') return null;
    if (!estNombre(chunk.timestampUs) || chunk.timestampUs < 0) return null;
    var data = chunk.data;
    if (!data || typeof data.length !== 'number' || data.length === 0) return null;
    return {
      timestampUs: chunk.timestampUs,
      keyFrame: chunk.keyFrame === true,
      data: data
    };
  }

  function trier(chunks) {
    chunks.sort(function (a, b) { return a.timestampUs - b.timestampUs; });
  }

  function createRing() {
    var chunks = [];
    var debut = 0;
    var ordonne = true;

    function push(chunk) {
      var propre = normaliser(chunk);
      if (propre === null) return false;
      if (chunks.length > debut && propre.timestampUs < chunks[chunks.length - 1].timestampUs) {
        ordonne = false;
      }
      chunks.push(propre);
      return true;
    }

    function size() {
      return chunks.length - debut;
    }

    function clear() {
      chunks.length = 0;
      debut = 0;
      ordonne = true;
    }

    /* Sortie normale de VP8 en ordre chronologique. Les trames expirées
       sont libérées immédiatement, le tableau d'index est compacté par lots. */
    function ordonner() {
      if (ordonne) return;
      chunks = chunks.slice(debut);
      debut = 0;
      trier(chunks);
      ordonne = true;
    }

    function prune(nowUs, keepUs) {
      if (!estNombre(nowUs) || !estNombre(keepUs) || keepUs <= 0) return 0;
      ordonner();
      var limite = nowUs - keepUs;
      var avant = debut;
      while (debut < chunks.length && chunks[debut].timestampUs < limite) {
        chunks[debut++] = null;
      }
      var retires = debut - avant;
      if (debut === chunks.length) clear();
      else if (debut >= 128 && debut * 2 >= chunks.length) {
        chunks = chunks.slice(debut);
        debut = 0;
      }
      return retires;
    }

    /* Fenetre demandee. Le depart est le dernier keyframe anterieur ou egal a
       nowUs - durationUs ; sans keyframe anterieur, le premier keyframe de
       l'anneau ; sans aucun keyframe, aucune fenetre (rien n'est decodable). */
    function select(nowUs, durationUs, keepUs) {
      var now = estNombre(nowUs) && nowUs >= 0 ? nowUs : 0;
      var duree = estNombre(durationUs) && durationUs > 0 ? durationUs : 0;

      ordonner();
      prune(now, keepUs);

      if (chunks.length === 0) return [];

      var cible = now - duree;
      var depart = -1;
      for (var i = chunks.length - 1; i >= debut; i--) {
        if (chunks[i].keyFrame && chunks[i].timestampUs <= cible) { depart = i; break; }
      }
      if (depart < 0) {
        for (var j = debut; j < chunks.length; j++) {
          if (chunks[j].keyFrame) { depart = j; break; }
        }
      }
      if (depart < 0) return [];

      return chunks.slice(depart);
    }

    function at(index) {
      return index >= 0 ? chunks[debut + index] : undefined;
    }

    return {
      push: push,
      size: size,
      clear: clear,
      prune: prune,
      select: select,
      at: at
    };
  }

  return { createRing: createRing };
});
