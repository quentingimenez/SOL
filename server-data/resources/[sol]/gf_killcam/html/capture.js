'use strict';
/* gf_killcam : capture de l image du jeu en video, WebCodecs uniquement.
   Chaine directe, validee en jeu par la variante « direct » de l essai :
   THREE.CfxTexture -> ShaderMaterial (VERTEX_SHADER_DIRECT) -> WebGLRenderer
   -> drawImage vers un canvas 2D (meme tache synchrone) -> VideoEncoder VP8.
   Le HUD et le timecode sont dessines sur le canvas 2D, jamais dans le DOM.
   Aucun acces au DOM au chargement : tout est cree par createCapture(). */
(function (global) {
  'use strict';

  var support = global.GFKillcamSupport;
  if (!support) {
    throw new Error('GFKillcamSupport absent : charger html/support.js avant html/capture.js');
  }

  var Incrustation = global.GFKillcamIncrustation ||
    (typeof require === 'function' ? require('./incrustation.js') : null);
  if (!Incrustation) {
    throw new Error('GFKillcamIncrustation absent : charger html/incrustation.js avant html/capture.js');
  }

  var normaliserConfig = support.normaliserConfig;
  var raisonDe = support.raisonDe;
  var VERTEX_SHADER_DIRECT = support.VERTEX_SHADER_DIRECT;
  var FRAGMENT_SHADER = support.FRAGMENT_SHADER;

  /* Horloge de production : performance.now, sinon Date.now. */
  function maintenantParDefaut() {
    if (global.performance && typeof global.performance.now === 'function') {
      return global.performance.now();
    }
    return Date.now();
  }

  function createCapture(options) {
    var opts = options || {};
    var modules = opts.modules && typeof opts.modules === 'object' ? opts.modules : {};

    /* Dependance : le module injecte (tests) sinon la globale (production). */
    function dependance(cle, globale) {
      if (modules[cle] !== undefined) return modules[cle];
      return global[globale];
    }

    var deps = {
      THREE: dependance('THREE', 'THREE'),
      VideoEncoder: dependance('VideoEncoder', 'VideoEncoder'),
      VideoFrame: dependance('VideoFrame', 'VideoFrame'),
      document: dependance('document', 'document'),
      requestAnimationFrame: dependance('requestAnimationFrame', 'requestAnimationFrame'),
      cancelAnimationFrame: dependance('cancelAnimationFrame', 'cancelAnimationFrame'),
      maintenantMs: modules.maintenantMs !== undefined ? modules.maintenantMs : maintenantParDefaut,
      Cadence: dependance('Cadence', 'GFKillcamCadence'),
      HudEtat: dependance('HudEtat', 'GFKillcamHudEtat'),
      HudDessin: dependance('HudDessin', 'GFKillcamHudDessin'),
      Timecode: dependance('Timecode', 'GFKillcamTimecode'),
      Photos: dependance('Photos', 'GFKillcamPhotos')
    };

    function maintenantMs() {
      return Number(deps.maintenantMs());
    }

    var config = normaliserConfig(opts.config);
    var onError = typeof opts.onError === 'function' ? opts.onError : function () {};

    /* Anneau : fabrique injectable (tests) sinon globale. */
    var ring = null;
    var fabrique = opts.createRing || (global.GFKillcamRing && global.GFKillcamRing.createRing);
    if (typeof fabrique === 'function') {
      try { ring = fabrique(); } catch (e) { ring = null; }
    }

    var mode = 'none';             /* 'webcodecs' | 'none' */
    var vivant = false;
    var generation = 0;            /* jeton de start, incremente par stop/dispose */
    var generationAnneau = 0;      /* invalide les chunks d un ancien encodeur */
    var erreurSignalee = false;    /* erreur fatale, une par start */

    var rafId = null;
    var encodeur = null;
    var cadence = null;
    var contexte = null;           /* renderer, scene, camera, canvas, HUD */

    var mesures = { dues: 0, encodees: 0, sautees: 0, perdues: 0 };
    var dernieresPerdues = 0;
    var compteurImages = 0;        /* images soumises depuis start, index 0-based */
    var dernierTimestampUs = -1;
    var secondeCle = -1;
    var instantStart = 0;

    /* HUD, heure et identite dessines dans chaque image. */
    var incrustation = Incrustation.creer({
      HudEtat: deps.HudEtat,
      HudDessin: deps.HudDessin,
      Timecode: deps.Timecode,
      Photos: deps.Photos,
      fetch: global.fetch,
      createImageBitmap: global.createImageBitmap,
      maintenantMs: maintenantMs,
      onError: function (raison) { onError(raison); }
    });

    /* --- Signaux d erreur -------------------------------------------------- */

    /* Erreur fatale : arret immediat et un seul onError par start. */
    function signaler(raison) {
      if (erreurSignalee) {
        arreterSynchrone();
        return;
      }
      erreurSignalee = true;
      arreterSynchrone();
      try { onError(String(raison)); } catch (e) { /* la page ne casse jamais */ }
    }

    /* --- Boucle et arrets -------------------------------------------------- */

    /* (0, f)() : appel sans objet, sinon FiveM leve « Illegal invocation ». */
    function annulerRaf() {
      if (rafId === null) return;
      try { (0, deps.cancelAnimationFrame)(rafId); } catch (e) { /* deja termine */ }
      rafId = null;
    }

    function arreterSynchrone() {
      vivant = false;
      mode = 'none';
      annulerRaf();
      if (encodeur) {
        var enc = encodeur;
        encodeur = null;
        try { if (enc.state !== 'closed') enc.close(); } catch (e) { /* deja ferme */ }
      }
    }

    /* Arret normal : flush puis close. L anneau reste lisible jusqu au prochain start
       (clip possible) ; seul le mode passe a none, l encodeur n existant plus. */
    function arreterInterne() {
      vivant = false;
      mode = 'none';
      annulerRaf();
      var enc = encodeur;
      encodeur = null;
      if (!enc) return Promise.resolve(true);
      return new Promise(function (resolve) {
        var fini = false;
        function terminer() {
          if (fini) return;
          fini = true;
          try { if (enc.state !== 'closed') enc.close(); } catch (e) { /* deja ferme */ }
          resolve(true);
        }
        try {
          Promise.resolve(enc.flush()).then(terminer, terminer);
        } catch (e) {
          terminer();
        }
      });
    }

    /* --- Contexte de rendu ------------------------------------------------- */

    function detruireContexte() {
      var c = contexte;
      contexte = null;
      if (!c) return;
      try {
        if (c.renderer && typeof c.renderer.dispose === 'function') c.renderer.dispose();
      } catch (e) { /* deja libere */ }
      try {
        if (c.renderer && typeof c.renderer.forceContextLoss === 'function') {
          c.renderer.forceContextLoss();
        }
      } catch (e) { /* extension absente */ }
      try { if (c.texture && typeof c.texture.dispose === 'function') c.texture.dispose(); } catch (e) { /* deja libere */ }
      try { if (c.geometrie && typeof c.geometrie.dispose === 'function') c.geometrie.dispose(); } catch (e) { /* deja libere */ }
      try { if (c.material && typeof c.material.dispose === 'function') c.material.dispose(); } catch (e) { /* deja libere */ }
      try {
        if (c.canvas && c.canvas.parentNode) c.canvas.parentNode.removeChild(c.canvas);
      } catch (e) { /* deja retire */ }
    }

    function creerContexte() {
      if (contexte) {
        if (contexte.largeur === config.width && contexte.hauteur === config.height) {
          return contexte;
        }
        detruireContexte();
      }

      var trois = deps.THREE;
      if (!trois) throw new Error('three.js absent');
      if (typeof trois.CfxTexture !== 'function') throw new Error('THREE.CfxTexture absent');
      var doc = deps.document;
      if (!doc || typeof doc.createElement !== 'function') throw new Error('DOM indisponible');

      /* Canvas 2D de sortie : jamais attache au document. */
      var canvas2d = doc.createElement('canvas');
      canvas2d.width = config.width;
      canvas2d.height = config.height;
      var ctx2d = canvas2d.getContext('2d', { alpha: false });
      if (!ctx2d) throw new Error('contexte 2D indisponible');

      /* Canvas HUD transparent : jamais attache au document. */
      var canvasHud = null;
      var ctxHud = null;
      if (incrustation.disponible()) {
        canvasHud = doc.createElement('canvas');
        canvasHud.width = config.width;
        canvasHud.height = config.height;
        ctxHud = canvasHud.getContext('2d');
      }

      var texture = new trois.CfxTexture();
      /* Une seule demande de mise a jour, a la creation. */
      texture.needsUpdate = true;

      var material = new trois.ShaderMaterial({
        uniforms: { tDiffuse: { value: texture } },
        vertexShader: VERTEX_SHADER_DIRECT,
        fragmentShader: FRAGMENT_SHADER
      });
      var geometrie = new trois.PlaneBufferGeometry(2, 2);
      var scene = new trois.Scene();
      scene.add(new trois.Mesh(geometrie, material));
      var camera = new trois.OrthographicCamera(-1, 1, 1, -1, 0, 1);

      var renderer = new trois.WebGLRenderer({ antialias: false, alpha: false });
      renderer.setPixelRatio(1);
      renderer.setSize(config.width, config.height, false);
      var canvas = renderer.domElement;
      if (canvas && canvas.style) {
        canvas.style.display = 'none';
        canvas.style.pointerEvents = 'none';
      }
      if (canvas && doc.body && typeof doc.body.appendChild === 'function') {
        try { doc.body.appendChild(canvas); } catch (e) { /* body absent */ }
      }

      contexte = {
        renderer: renderer,
        scene: scene,
        camera: camera,
        texture: texture,
        material: material,
        geometrie: geometrie,
        canvas: canvas,
        canvas2d: canvas2d,
        ctx2d: ctx2d,
        canvasHud: canvasHud,
        ctxHud: ctxHud,
        largeur: config.width,
        hauteur: config.height
      };
      return contexte;
    }

    /* --- Une image --------------------------------------------------------- */

    function recevoirChunk(chunk, gen) {
      if (gen !== generationAnneau || !ring || !chunk) return;
      try {
        var taille = Number(chunk.byteLength);
        if (!isFinite(taille) || taille <= 0) return;
        var donnees = new Uint8Array(taille);
        chunk.copyTo(donnees);
        var ts = Math.round(Number(chunk.timestamp));
        if (!isFinite(ts)) return;
        ring.push({
          timestampUs: ts,
          keyFrame: chunk.type === 'key',
          data: donnees
        });
      } catch (e) {
        signaler('chunk encode illisible : ' + raisonDe(e));
      }
    }

    function produireImage(tMs) {
      var c = contexte;
      if (!c || !encodeur) return;

      /* Rendu WebGL puis copie vers le canvas 2D, dans la meme tache. */
      c.renderer.render(c.scene, c.camera);
      c.ctx2d.drawImage(c.canvas, 0, 0);

      incrustation.composer(c, tMs, tMs - instantStart, compteurImages);

      /* Horodatage absolu en microsecondes, strictement croissant. */
      var ts = Math.round(Number(tMs) * 1000);
      if (!isFinite(ts) || ts <= dernierTimestampUs) ts = dernierTimestampUs + 1;
      dernierTimestampUs = ts;

      // L'intervalle de recherche reste proche d'une seconde même si le
      // jeu ou l'encodeur produit moins d'images que la cadence demandée.
      var seconde = Math.floor((tMs - instantStart) / 1000);
      var cle = compteurImages === 0 || seconde > secondeCle;
      var image = null;
      try {
        image = new deps.VideoFrame(c.canvas2d, { timestamp: ts });
        encodeur.encode(image, { keyFrame: cle });
        if (cle) secondeCle = seconde;
        compteurImages += 1;
        mesures.encodees += 1;
      } finally {
        if (image && typeof image.close === 'function') image.close();
      }

      if (ring) ring.prune(ts, config.ringMs * 1000);
    }

    /* --- Boucle ------------------------------------------------------------ */

    function boucle() {
      rafId = null;
      if (!vivant) return;
      try {
        var tMs = maintenantMs();
        if (cadence && cadence.prendre(tMs)) {
          mesures.dues += 1;
          var file = encodeur ? Number(encodeur.encodeQueueSize) || 0 : 0;
          if (file > 8) {
            mesures.sautees += 1; /* encodeur sature : ni rendu ni VideoFrame */
          } else {
            produireImage(tMs);
          }
        }
        if (cadence) {
          var delta = cadence.perdues - dernieresPerdues;
          if (delta > 0) mesures.perdues += delta;
          dernieresPerdues = cadence.perdues;
        }
      } catch (e) {
        signaler('capture : ' + raisonDe(e));
        return;
      }
      if (vivant) rafId = (0, deps.requestAnimationFrame)(boucle);
    }

    /* --- Start ------------------------------------------------------------- */

    /* Premiere dependance absente, ou null si la capture peut demarrer. */
    function dependanceManquante() {
      if (!ring) return 'anneau indisponible';
      if (typeof deps.VideoEncoder !== 'function' || typeof deps.VideoFrame !== 'function') {
        return 'encodeur WebCodecs indisponible';
      }
      if (!deps.THREE) return 'three.js absent';
      if (!deps.document || typeof deps.document.createElement !== 'function') return 'DOM indisponible';
      if (typeof deps.requestAnimationFrame !== 'function' ||
          typeof deps.cancelAnimationFrame !== 'function') return 'boucle d animation indisponible';
      if (!deps.Cadence || typeof deps.Cadence.creer !== 'function') return 'module Cadence indisponible';
      return null;
    }

    function demarrer() {
      generation += 1;
      var jeton = generation;

      var attente = (vivant || encodeur) ? arreterInterne() : Promise.resolve(true);
      var chaine = attente.then(function () {
        if (jeton !== generation) return false;

        erreurSignalee = false;
        incrustation.reinitialiser();
        mesures = { dues: 0, encodees: 0, sautees: 0, perdues: 0 };
        dernieresPerdues = 0;
        compteurImages = 0;
        dernierTimestampUs = -1;
        secondeCle = -1;
        mode = 'none';
        if (ring) {
          ring.clear();
          generationAnneau += 1;
        }

        var manque = dependanceManquante();
        if (manque) {
          signaler(manque);
          return false;
        }

        var cfg = {
          codec: 'vp8',
          width: config.width,
          height: config.height,
          framerate: config.fps,
          bitrate: config.bitrate,
          latencyMode: 'realtime'
        };

        var verification;
        if (typeof deps.VideoEncoder.isConfigSupported === 'function') {
          try {
            verification = Promise.resolve(deps.VideoEncoder.isConfigSupported(cfg)).then(
              function (resultat) { return !!(resultat && resultat.supported); },
              function () { return false; }
            );
          } catch (e) {
            verification = Promise.resolve(false);
          }
        } else {
          verification = Promise.resolve(true);
        }

        return verification.then(function (possible) {
          if (jeton !== generation) return false;
          if (!possible) {
            signaler('configuration video non supportee');
            return false;
          }

          var genAnneau = generationAnneau;
          try {
            creerContexte();
          } catch (e) {
            signaler('capture indisponible : ' + raisonDe(e));
            return false;
          }

          var enc;
          try {
            enc = new deps.VideoEncoder({
              output: function (chunk) { recevoirChunk(chunk, genAnneau); },
              error: function (erreur) {
                /* Un ancien encodeur en fin de vie n arrete pas le nouveau. */
                if (encodeur !== null && encodeur !== enc) return;
                if (genAnneau !== generationAnneau) return;
                signaler('encodeur video : ' + raisonDe(erreur));
              }
            });
            enc.configure(cfg);
          } catch (e) {
            try { if (enc && enc.state !== 'closed') enc.close(); } catch (e2) { /* deja ferme */ }
            encodeur = null;
            signaler('encodeur video : ' + raisonDe(e));
            return false;
          }

          encodeur = enc;
          instantStart = maintenantMs();
          try {
            cadence = deps.Cadence.creer(config.fps, instantStart);
            vivant = true;
            mode = 'webcodecs';
            rafId = (0, deps.requestAnimationFrame)(boucle);
          } catch (e) {
            mode = 'none';
            signaler('demarrage impossible : ' + raisonDe(e));
            return false;
          }
          return true;
        });
      });

      /* start ne rejette jamais : toute exception devient un echec signale. */
      return chaine.catch(function (erreur) {
        mode = 'none';
        signaler('demarrage impossible : ' + raisonDe(erreur));
        return false;
      });
    }

    /* --- Stop / dispose ---------------------------------------------------- */

    function arreter() {
      generation += 1; /* annule aussi un start en attente de configuration */
      return arreterInterne();
    }

    function dispose() {
      generation += 1;
      var attente = (vivant || encodeur) ? arreterInterne() : Promise.resolve(true);
      return attente.then(function () {
        detruireContexte();
        incrustation.oublier();
        cadence = null;
        if (ring) {
          ring.clear();
          generationAnneau += 1;
        }
        mode = 'none';
        return true;
      });
    }

    /* --- Clip -------------------------------------------------------------- */

    /* Clip lu dans l anneau deja encode : ni encodage ni flush au moment du kill.
       L encodeur peut etre arrete (mode none) tant que l anneau contient des images. */
    function construireClip(durationMs) {
      var duree = Math.round(Number(durationMs));
      if (!isFinite(duree) || duree <= 0) duree = 8000;
      var dureeUs = duree * 1000;

      if (!ring) return { ok: false, reason: 'anneau indisponible' };
      if (ring.size() === 0) {
        return { ok: false, reason: mode === 'none' ? 'aucun encodeur actif' : 'anneau vide' };
      }
      try {
        var morceaux = ring.select(support.instantFinUs(ring), dureeUs, config.ringMs * 1000);
        if (!morceaux || morceaux.length === 0) {
          return { ok: false, reason: 'anneau vide' };
        }
        var webm = global.GFKillcamWebm;
        if (!webm || typeof webm.buildWebm !== 'function') {
          return { ok: false, reason: 'muxeur webm absent' };
        }
        var octets;
        try {
          octets = webm.buildWebm(morceaux, {
            width: config.width,
            height: config.height,
            fps: config.fps,
            maxClipBytes: config.maxClipBytes
          });
        } catch (e) {
          return { ok: false, reason: 'muxage impossible : ' + raisonDe(e) };
        }
        return { ok: true, octets: octets };
      } catch (e) {
        return { ok: false, reason: 'clip impossible : ' + raisonDe(e) };
      }
    }

    function clip(durationMs) {
      return Promise.resolve(construireClip(durationMs));
    }

    /* --- Configuration ----------------------------------------------------- */

    function setConfig(brut) {
      var avant = config;
      var nouveau = normaliserConfig(brut);
      var redemarrer = vivant && (
        nouveau.width !== avant.width ||
        nouveau.height !== avant.height ||
        nouveau.fps !== avant.fps ||
        nouveau.bitrate !== avant.bitrate
      );
      config = nouveau;
      if (redemarrer) return demarrer();
      return Promise.resolve(false);
    }

    /* --- Mesures ----------------------------------------------------------- */

    function prendreMesures() {
      var copie = {
        dues: mesures.dues,
        encodees: mesures.encodees,
        sautees: mesures.sautees,
        perdues: mesures.perdues
      };
      mesures.dues = 0;
      mesures.encodees = 0;
      mesures.sautees = 0;
      mesures.perdues = 0;
      return copie;
    }

    /* --- Interface publique ------------------------------------------------ */

    return {
      setConfig: setConfig,
      start: demarrer,
      stop: arreter,
      clip: clip,
      mode: function () { return mode; },
      ringSize: function () { return ring ? ring.size() : 0; },
      hud: incrustation.hud,
      hudEtat: incrustation.hudEtat,
      horloge: incrustation.horloge,
      identite: incrustation.identite,
      redessiner: incrustation.redessiner,
      mesures: prendreMesures,
      dispose: dispose
    };
  }

  var api = {
    createCapture: createCapture,
    normaliserConfig: normaliserConfig
  };

  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else global.GFKillcamCapture = api;
})(typeof globalThis !== 'undefined' ? globalThis : this);
