'use strict';
// gf_killcam NUI : capture WebCodecs, rendu direct CfxTexture, HUD et timecode.
// Lancer depuis la racine :
//   node --test tests/js/killcam_capture.test.js
// Aucun vrai DOM, aucune vraie horloge, aucun vrai timer : tout est injecte.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const HTML = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_killcam', 'html');

// Le module support est lu au chargement de capture.js.
globalThis.GFKillcamSupport = require(path.join(HTML, 'support.js'));
const support = globalThis.GFKillcamSupport;
const cadenceApi = require(path.join(HTML, 'cadence.js'));
const ringApi = require(path.join(HTML, 'ring.js'));
const webmApi = require(path.join(HTML, 'webm.js'));
globalThis.GFKillcamWebm = webmApi;

const captureApi = require(path.join(HTML, 'capture.js'));

const LARGEUR = 320;
const HAUTEUR = 240;

/* Environnement factice complet : THREE, WebCodecs, document, rAF, horloge,
   HUD et timecode. Chaque test obtient le sien. */
function creerEnvironnement(options) {
  const opts = options || {};
  const env = {
    temps: typeof opts.temps === 'number' ? opts.temps : 0,
    erreurs: [],
    videoFrames: [],
    encodeurs: [],
    configsSupport: [],
    rendus: 0,
    canvases: [],
    ressources: { texture: null, material: null, geometrie: null },
    renderer: null,
    raf: { queue: [], seq: 0, annules: new Set(), appels: 0 },
    hudCrees: 0,
    hudAppliques: [],
    hudCharges: [],
    hudVersions: [],
    hudVues: [],
    hudDessins: 0,
    timecodeArgs: [],
    timecodeDessins: 0,
    versionHud: opts.versionHud || function () { return 1; },
    hudDessinLeve: opts.hudDessinLeve === true,
    encodeLeve: opts.encodeLeve === true,
    isConfigSupported: function () { return Promise.resolve({ supported: true }); }
  };

  /* --- requestAnimationFrame pilote a la main --- */
  env.requestAnimationFrame = function (callback) {
    env.raf.appels += 1;
    env.raf.seq += 1;
    env.raf.queue.push({ id: env.raf.seq, cb: callback });
    return env.raf.seq;
  };
  env.cancelAnimationFrame = function (id) {
    env.raf.annules.add(id);
    env.raf.queue = env.raf.queue.filter(function (entree) { return entree.id !== id; });
  };
  /* Avance l horloge a t puis execute les callbacks deja planifies. */
  env.avancerA = function (t) {
    env.temps = t;
    const lot = env.raf.queue;
    env.raf.queue = [];
    for (const entree of lot) {
      if (env.raf.annules.has(entree.id)) continue;
      entree.cb(t);
    }
  };
  env.avancer = function (delta) { env.avancerA(env.temps + delta); };

  /* --- document factice : rien n est attache sauf le canvas WebGL --- */
  env.document = {
    body: {
      children: [],
      appendChild: function (element) {
        this.children.push(element);
        element.parentNode = this;
        return element;
      },
      removeChild: function (element) {
        const index = this.children.indexOf(element);
        if (index >= 0) this.children.splice(index, 1);
        element.parentNode = null;
        return element;
      }
    },
    createElement: function (tag) {
      const canvas = {
        tagName: tag,
        width: 0,
        height: 0,
        style: {},
        parentNode: null,
        getContext: function (genre) {
          return genre === '2d' ? canvas._ctx : null;
        }
      };
      const ctx = {
        canvas: canvas,
        drawImageCalls: [],
        clearRectCalls: [],
        drawImage: function () {
          this.drawImageCalls.push(Array.prototype.slice.call(arguments));
        },
        clearRect: function () {
          this.clearRectCalls.push(Array.prototype.slice.call(arguments));
        }
      };
      canvas._ctx = ctx;
      env.canvases.push(canvas);
      return canvas;
    }
  };

  /* --- THREE factice : ressources et compteurs --- */
  function FauxCfxTexture() {
    const texture = this;
    this.assignationsNeedsUpdate = [];
    this.disposeCalls = 0;
    let valeur = false;
    Object.defineProperty(this, 'needsUpdate', {
      get: function () { return valeur; },
      set: function (valeurSuivante) {
        texture.assignationsNeedsUpdate.push(valeurSuivante);
        valeur = valeurSuivante;
      }
    });
    env.ressources.texture = this;
  }
  FauxCfxTexture.prototype.dispose = function () { this.disposeCalls += 1; };

  function FauxShaderMaterial(parametres) {
    this.parametres = parametres;
    this.disposeCalls = 0;
    env.ressources.material = this;
  }
  FauxShaderMaterial.prototype.dispose = function () { this.disposeCalls += 1; };

  function FauxPlaneBufferGeometry(largeur, hauteur) {
    this.largeur = largeur;
    this.hauteur = hauteur;
    this.disposeCalls = 0;
    env.ressources.geometrie = this;
  }
  FauxPlaneBufferGeometry.prototype.dispose = function () { this.disposeCalls += 1; };

  function FauxScene() {
    this.enfants = [];
  }
  FauxScene.prototype.add = function (objet) { this.enfants.push(objet); };

  function FauxMesh(geometrie, material) {
    this.geometrie = geometrie;
    this.material = material;
  }

  function FauxOrthographicCamera(gauche, droite, haut, bas, proche, loin) {
    this.parametres = [gauche, droite, haut, bas, proche, loin];
  }

  function FauxWebGLRenderer(parametres) {
    this.params = parametres;
    this.domElement = { style: {}, parentNode: null };
    this.disposeCalls = 0;
    this.forceContextLossCalls = 0;
    this.renderCalls = 0;
    this.setPixelRatioCalls = [];
    this.setSizeCalls = [];
    env.renderer = this;
  }
  FauxWebGLRenderer.prototype.setPixelRatio = function (ratio) {
    this.setPixelRatioCalls.push(ratio);
  };
  FauxWebGLRenderer.prototype.setSize = function (largeur, hauteur, majStyle) {
    this.setSizeCalls.push([largeur, hauteur, majStyle]);
  };
  FauxWebGLRenderer.prototype.render = function () {
    this.renderCalls += 1;
    env.rendus += 1;
  };
  FauxWebGLRenderer.prototype.dispose = function () { this.disposeCalls += 1; };
  FauxWebGLRenderer.prototype.forceContextLoss = function () { this.forceContextLossCalls += 1; };

  env.THREE = {
    CfxTexture: FauxCfxTexture,
    ShaderMaterial: FauxShaderMaterial,
    PlaneBufferGeometry: FauxPlaneBufferGeometry,
    Scene: FauxScene,
    Mesh: FauxMesh,
    OrthographicCamera: FauxOrthographicCamera,
    WebGLRenderer: FauxWebGLRenderer
  };

  /* --- VideoEncoder factice --- */
  function FauxVideoEncoder(parametres) {
    this.options = parametres || {};
    this.state = 'unconfigured';
    this.encodeQueueSize = 0;
    this.configs = [];
    this.encodeCalls = [];
    this.flushCalls = 0;
    this.closeCalls = 0;
    env.encodeurs.push(this);
  }
  FauxVideoEncoder.prototype.configure = function (cfg) {
    this.configs.push(cfg);
    this.state = 'configured';
  };
  FauxVideoEncoder.prototype.encode = function (frame, optionsEncode) {
    this.encodeCalls.push({ frame: frame, options: optionsEncode });
    if (env.encodeLeve) throw new Error('encode boum');
    const octets = new Uint8Array([1, 2, 3, 4]);
    const chunk = {
      byteLength: octets.length,
      timestamp: frame.timestamp,
      type: optionsEncode && optionsEncode.keyFrame ? 'key' : 'delta',
      copyTo: function (dest) { dest.set(octets); }
    };
    if (typeof this.options.output === 'function') this.options.output(chunk);
  };
  FauxVideoEncoder.prototype.flush = function () {
    this.flushCalls += 1;
    return Promise.resolve();
  };
  FauxVideoEncoder.prototype.close = function () {
    if (this.state === 'closed') return;
    this.state = 'closed';
    this.closeCalls += 1;
  };
  FauxVideoEncoder.isConfigSupported = function (cfg) {
    env.configsSupport.push(cfg);
    return env.isConfigSupported(cfg);
  };

  /* --- VideoFrame factice : tout doit etre ferme --- */
  function FauxVideoFrame(source, init) {
    this.source = source;
    this.timestamp = init && init.timestamp;
    this.closeCalls = 0;
    env.videoFrames.push(this);
  }
  FauxVideoFrame.prototype.close = function () { this.closeCalls += 1; };

  /* --- HUD et timecode factices --- */
  env.HudEtat = {
    creer: function () {
      env.hudCrees += 1;
      return {
        appliquer: function (message, t) {
          env.hudAppliques.push([message, t]);
        },
        charger: function (etat, t) {
          env.hudCharges.push([etat, t]);
        },
        version: function (t) {
          env.hudVersions.push(t);
          return env.versionHud(t);
        },
        vue: function (t) {
          env.hudVues.push(t);
          return { temps: t };
        }
      };
    }
  };
  env.HudDessin = {
    dessiner: function (ctx, vue, largeur, hauteur) {
      env.hudDessins += 1;
      env.dernierHud = { ctx: ctx, vue: vue, largeur: largeur, hauteur: hauteur };
      if (env.hudDessinLeve) throw new Error('hud boum');
    }
  };
  env.Timecode = {
    lignes: function (args) {
      env.timecodeArgs.push(args);
      if (env.timecodeLignesLeve) throw new Error('timecode lignes boum');
      return ['ligne'];
    },
    dessiner: function (ctx, lignes, largeur, hauteur) {
      env.timecodeDessins += 1;
      env.dernierTimecode = { ctx: ctx, lignes: lignes, largeur: largeur, hauteur: hauteur };
      if (env.timecodeDessinLeve) throw new Error('timecode dessin boum');
    }
  };

  env.creerCapture = function (surcharge) {
    const reglages = surcharge || {};
    return captureApi.createCapture({
      config: reglages.config || {
        width: LARGEUR,
        height: HAUTEUR,
        fps: 30,
        bitrate: 1000000,
        ringMs: 30000
      },
      onError: function (raison) {
        env.erreurs.push(String(raison));
      },
      createRing: reglages.createRing || ringApi.createRing,
      modules: {
        THREE: env.THREE,
        VideoEncoder: FauxVideoEncoder,
        VideoFrame: FauxVideoFrame,
        document: env.document,
        requestAnimationFrame: env.requestAnimationFrame,
        cancelAnimationFrame: env.cancelAnimationFrame,
        maintenantMs: function () { return env.temps; },
        Cadence: cadenceApi,
        HudEtat: env.HudEtat,
        HudDessin: env.HudDessin,
        Timecode: env.Timecode
      }
    });
  };

  return env;
}

test('a. 30 i/s sur 2 s a 144 Hz : 60 images, timestamps croissants et keyframes attendues', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();
  assert.equal(await capture.start(), true);

  const pas = 1000 / 144;
  for (let i = 0; i < 288; i += 1) env.avancerA(i * pas);

  const mesures = capture.mesures();
  assert.deepEqual(mesures, { dues: 60, encodees: 60, sautees: 0, perdues: 0 });
  assert.equal(env.videoFrames.length, 60);
  assert.ok(env.videoFrames.every((frame) => frame.closeCalls === 1));

  for (let i = 1; i < env.videoFrames.length; i += 1) {
    assert.ok(
      env.videoFrames[i].timestamp > env.videoFrames[i - 1].timestamp,
      'timestamp strictement croissant a l image ' + i
    );
  }

  const encodees = env.encodeurs[0].encodeCalls;
  assert.equal(encodees.length, 60);
  assert.equal(encodees[0].options.keyFrame, true);
  assert.equal(encodees[30].options.keyFrame, true);
  const indexKeyframes = [];
  for (let i = 0; i < encodees.length; i += 1) {
    if (encodees[i].options.keyFrame) indexKeyframes.push(i);
  }
  assert.deepEqual(indexKeyframes, [0, 30]);

  await capture.stop();
  assert.equal(capture.mode(), 'none', 'encodeur arrete apres stop');
  assert.equal(capture.ringSize(), 60, 'anneau conserve apres stop');
});

test('b. file pleine : une echeance sautee, aucune VideoFrame, aucun rendu', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();
  assert.equal(await capture.start(), true);
  env.encodeurs[0].encodeQueueSize = 9;
  env.avancerA(0);

  const mesures = capture.mesures();
  assert.equal(mesures.dues, 1);
  assert.equal(mesures.sautees, 1);
  assert.equal(mesures.encodees, 0);
  assert.equal(env.videoFrames.length, 0);
  assert.equal(env.rendus, 0);
  assert.equal(env.canvases[0]._ctx.drawImageCalls.length, 0);
  assert.equal(env.hudVersions.length, 0);
  assert.equal(env.timecodeArgs.length, 0);
});

test('c. HUD redessine seulement quand la version change, composite a chaque image', async () => {
  let appel = 0;
  const versions = [1, 1, 2];
  const env = creerEnvironnement({
    versionHud: function () {
      const version = versions[Math.min(appel, versions.length - 1)];
      appel += 1;
      return version;
    }
  });
  const capture = env.creerCapture();
  assert.equal(await capture.start(), true);

  env.avancerA(0);
  env.avancerA(1000 / 30);
  env.avancerA(2 * (1000 / 30));

  const hud = env.canvases[1];
  assert.equal(hud._ctx.clearRectCalls.length, 2);
  assert.equal(env.hudDessins, 2);
  assert.equal(env.hudVues.length, 2);

  const sortie = env.canvases[0]._ctx;
  const compositesHud = sortie.drawImageCalls.filter((appelDessin) => appelDessin[0] === hud);
  assert.equal(compositesHud.length, 3, 'HUD composite a chaque image');
  const rendusWebgl = sortie.drawImageCalls.filter(
    (appelDessin) => appelDessin[0] === env.renderer.domElement
  );
  assert.equal(rendusWebgl.length, 3);
});

test('d. un HUD qui leve n arrete pas la capture et ne signale l erreur qu une fois', async () => {
  const env = creerEnvironnement({ hudDessinLeve: true });
  const capture = env.creerCapture();
  assert.equal(await capture.start(), true);

  env.avancerA(0);
  env.avancerA(1000 / 30);
  env.avancerA(2 * (1000 / 30));

  assert.equal(env.hudDessins, 3, 'le HUD est retente a chaque version non validee');
  assert.equal(env.videoFrames.length, 3);
  assert.ok(env.videoFrames.every((frame) => frame.closeCalls === 1));
  assert.equal(env.erreurs.length, 1);
  assert.match(env.erreurs[0], /hud/i);

  const mesures = capture.mesures();
  assert.equal(mesures.encodees, 3);
  assert.equal(mesures.dues, 3);
  await capture.stop();
});

test('e. VideoFrame ferme meme si encode leve, erreur unique et boucle arretee', async () => {
  const env = creerEnvironnement({ encodeLeve: true });
  const capture = env.creerCapture();
  assert.equal(await capture.start(), true);

  env.avancerA(0);

  assert.equal(env.videoFrames.length, 1);
  assert.equal(env.videoFrames[0].closeCalls, 1);
  assert.equal(env.erreurs.length, 1);
  assert.match(env.erreurs[0], /encodage|capture|encodeur/i);
  assert.equal(env.encodeurs[0].closeCalls, 1);
  assert.equal(env.raf.queue.length, 0, 'aucune boucle replanifiee');

  env.avancerA(1000 / 30);
  assert.equal(env.videoFrames.length, 1);
  assert.equal(env.erreurs.length, 1);
});

test('f. canvas WebGL invisible, renderer direct et shader non retourne', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();
  assert.equal(await capture.start(), true);

  const renderer = env.renderer;
  assert.equal(renderer.params.antialias, false);
  assert.equal(renderer.params.alpha, false);
  assert.deepEqual(renderer.setPixelRatioCalls, [1]);
  assert.deepEqual(renderer.setSizeCalls, [[LARGEUR, HAUTEUR, false]]);
  assert.equal(renderer.domElement.style.display, 'none');
  assert.equal(renderer.domElement.parentNode, env.document.body);

  const material = env.ressources.material;
  assert.equal(material.parametres.vertexShader, support.VERTEX_SHADER_DIRECT);
  assert.notEqual(material.parametres.vertexShader, support.VERTEX_SHADER);
  assert.equal(material.parametres.fragmentShader, support.FRAGMENT_SHADER);
  assert.deepEqual(env.ressources.texture.assignationsNeedsUpdate, [true]);

  assert.equal(env.canvases[0].parentNode, null, 'canvas 2D non attache');
  assert.equal(env.canvases[1].parentNode, null, 'canvas HUD non attache');
  await capture.stop();
});

test('g. stop pendant isConfigSupported annule le start sans erreur', async () => {
  const env = creerEnvironnement();
  const attente = { appele: false, resoudre: null };
  const verification = new Promise((resoudre) => { attente.resoudre = resoudre; });
  env.isConfigSupported = function () {
    attente.appele = true;
    return verification;
  };
  const capture = env.creerCapture();

  const demarrage = capture.start();
  for (let i = 0; i < 20 && !attente.appele; i += 1) await Promise.resolve();
  assert.equal(attente.appele, true, 'isConfigSupported est bien attendu');

  const arret = capture.stop();
  attente.resoudre({ supported: true });

  assert.equal(await demarrage, false);
  assert.equal(await arret, true);
  assert.equal(env.encodeurs.length, 0);
  assert.equal(env.raf.appels, 0);
  assert.equal(env.erreurs.length, 0);
  assert.equal(capture.mode(), 'none');
});

test('h. 20 start/stop sans doublon de boucle puis dispose libere tout', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();

  for (let i = 0; i < 20; i += 1) {
    assert.equal(await capture.start(), true);
    assert.equal(env.raf.queue.length, 1, 'une seule boucle planifiee au start ' + i);
    assert.equal(await capture.stop(), true);
    assert.equal(env.raf.queue.length, 0, 'boucle annulee au stop ' + i);
  }

  assert.equal(env.raf.appels, 20);
  assert.equal(env.encodeurs.length, 20);
  assert.ok(env.encodeurs.every((encodeur) => encodeur.closeCalls === 1));
  assert.equal(env.erreurs.length, 0);

  const renderer = env.renderer;
  assert.equal(await capture.dispose(), true);
  assert.equal(renderer.disposeCalls, 1);
  assert.equal(renderer.forceContextLossCalls, 1);
  assert.equal(env.ressources.texture.disposeCalls, 1);
  assert.equal(env.ressources.geometrie.disposeCalls, 1);
  assert.equal(env.ressources.material.disposeCalls, 1);
  assert.equal(renderer.domElement.parentNode, null);
  assert.equal(capture.mode(), 'none');
  assert.equal(capture.ringSize(), 0);
  assert.equal(env.raf.queue.length, 0);
});

test('i. clip apres stop : anneau conserve, octets WebM valides', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();
  assert.equal(await capture.start(), true);

  for (let i = 0; i < 60; i += 1) env.avancerA(i * (1000 / 30));
  const tailleAvant = capture.ringSize();
  assert.equal(tailleAvant, 60);

  await capture.stop();
  assert.equal(capture.mode(), 'none', 'encodeur arrete : mode none');
  assert.equal(capture.ringSize(), tailleAvant, 'stop ne vide pas l anneau');

  const resultat = await capture.clip(1000);
  assert.equal(resultat.ok, true);
  assert.ok(resultat.octets instanceof Uint8Array);
  assert.equal(resultat.segments, undefined, 'aucune copie du clip en texte');
  const octets = resultat.octets;
  assert.ok(octets.length > 0);
  assert.deepEqual(Array.from(octets.subarray(0, 4)), [0x1a, 0x45, 0xdf, 0xa3]);
  assert.equal(capture.ringSize(), tailleAvant, 'clip ne vide pas l anneau');
});

test('j. start vide l anneau, stop le conserve, dispose le vide', async () => {
  const env = creerEnvironnement();
  let anneau = null;
  const capture = env.creerCapture({
    createRing: function () {
      anneau = ringApi.createRing();
      return anneau;
    }
  });
  assert.ok(anneau);

  anneau.push({ timestampUs: 0, keyFrame: true, data: new Uint8Array([1, 2, 3]) });
  assert.equal(anneau.size(), 1);

  assert.equal(await capture.start(), true);
  assert.equal(anneau.size(), 0, 'start vide l anneau');

  env.avancerA(0);
  assert.equal(anneau.size(), 1);

  await capture.stop();
  assert.equal(anneau.size(), 1, 'stop conserve l anneau');

  await capture.dispose();
  assert.equal(anneau.size(), 0, 'dispose vide l anneau');
});

test('k. le timecode recoit l horloge absolue, l ecoule et l identite', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();
  env.temps = 1000;
  assert.equal(await capture.start(), true);

  env.avancerA(1000);
  assert.equal(env.timecodeArgs.length, 1);
  const premiere = env.timecodeArgs[0];
  assert.equal(premiere.epochMs, null);
  assert.equal(premiere.ecouleMs, 0);
  assert.equal(premiere.image, 0);
  assert.equal(premiere.nom, '');
  assert.equal(premiere.id, '');

  capture.identite({ nom: 'Tueur', id: '7' });
  capture.horloge(5000000);
  env.avancerA(1000 + (1000 / 30));

  const suivante = env.timecodeArgs[env.timecodeArgs.length - 1];
  assert.equal(suivante.image, 1);
  assert.ok(Math.abs(suivante.epochMs - (5000000 + (1000 / 30))) < 1e-6);
  assert.ok(Math.abs(suivante.ecouleMs - (1000 / 30)) < 1e-6);
  assert.equal(suivante.nom, 'Tueur');
  assert.equal(suivante.id, '7');
  assert.equal(env.timecodeDessins, 2);

  await capture.stop();
});

test('l. hud et hudEtat fonctionnent meme quand la capture est arretee', () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();

  capture.hud('pret');
  capture.hudEtat({ joueurs: 2 });

  assert.equal(env.hudAppliques.length, 1);
  assert.equal(env.hudCharges.length, 1);
  assert.deepEqual(env.hudAppliques[0][0], 'pret');
  assert.deepEqual(env.hudCharges[0][0], { joueurs: 2 });
  assert.equal(env.erreurs.length, 0);
});

test('m. setConfig redemarre sur width/height/fps/bitrate mais pas sur ringMs', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();
  assert.equal(await capture.start(), true);
  assert.equal(env.encodeurs.length, 1);

  await capture.setConfig({
    width: 640,
    height: HAUTEUR,
    fps: 24,
    bitrate: 1000000,
    ringMs: 30000
  });
  assert.equal(env.encodeurs.length, 2, 'changement de dimensions : redemarrage');
  assert.equal(capture.mode(), 'webcodecs');
  assert.deepEqual(env.renderer.setSizeCalls[0], [640, HAUTEUR, false]);

  await capture.setConfig({
    width: 640,
    height: HAUTEUR,
    fps: 24,
    bitrate: 1000000,
    ringMs: 10000
  });
  assert.equal(env.encodeurs.length, 2, 'ringMs ne redemarre pas');

  await capture.dispose();
});

test('n. clip sans encodeur rend aucun encodeur actif sans lever', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();
  const resultat = await capture.clip(1000);
  assert.deepEqual(resultat, { ok: false, reason: 'aucun encodeur actif' });
});

test('une erreur tardive de l ancien encodeur n arrete pas la nouvelle capture', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();
  await capture.start();
  await capture.start();
  assert.equal(env.encodeurs.length, 2);
  env.encodeurs[0].options.error(new Error('tardive'));
  assert.deepEqual(env.erreurs, []);
  const avant = env.videoFrames.length;
  env.avancer(40);
  assert.ok(env.videoFrames.length > avant, 'la capture continue');
  env.encodeurs[1].options.error(new Error('reelle'));
  assert.equal(env.erreurs.length, 1, 'l erreur du bon encodeur arrete');
});

test('requestAnimationFrame et cancelAnimationFrame sont appeles comme dans un navigateur', async () => {
  // Vu en jeu : une fonction native appelee comme methode d un autre objet leve
  // « Illegal invocation » et la capture ne demarre jamais.
  const env = creerEnvironnement();
  const raf = env.requestAnimationFrame;
  const caf = env.cancelAnimationFrame;
  function verifier(objet) {
    if (objet !== undefined && objet !== globalThis) throw new TypeError('Illegal invocation');
  }
  env.requestAnimationFrame = function (cb) { verifier(this); return raf(cb); };
  env.cancelAnimationFrame = function (id) { verifier(this); caf(id); env.annulations = (env.annulations || 0) + 1; };
  const capture = env.creerCapture();
  assert.equal(await capture.start(), true, env.erreurs.join(' | '));
  env.avancer(40);
  await capture.stop();
  assert.equal(env.annulations, 1);
});

test('o. clip pendant la capture n appelle jamais flush : il lit l anneau deja encode', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();
  assert.equal(await capture.start(), true);
  for (let i = 0; i < 60; i += 1) env.avancerA(i * (1000 / 30));

  const encodeur = env.encodeurs[0];
  const flushAvant = encodeur.flushCalls;
  const resultat = await capture.clip(1000);
  assert.equal(resultat.ok, true);
  assert.equal(encodeur.flushCalls, flushAvant, 'clip ne flush pas l encodeur');
  await capture.stop();
});

test('p. la fenetre se termine au dernier chunk de l anneau, pas a l horloge', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();
  assert.equal(await capture.start(), true);
  for (let i = 0; i < 60; i += 1) env.avancerA(i * (1000 / 30));
  const dernierUs = Math.round(59 * (1000 / 30) * 1000);
  await capture.stop();

  /* Une minute plus tard : l horloge ne doit pas tronquer la fenetre. */
  env.temps = 60000;
  const vus = [];
  const original = globalThis.GFKillcamWebm;
  globalThis.GFKillcamWebm = {
    buildWebm: function (chunks, options) {
      vus.push(chunks);
      return original.buildWebm(chunks, options);
    }
  };
  let resultat;
  try {
    resultat = await capture.clip(8000);
  } finally {
    globalThis.GFKillcamWebm = original;
  }

  assert.equal(resultat.ok, true);
  assert.equal(vus.length, 1);
  assert.equal(vus[0].length, 60, 'toute la fenetre disponible, pas seulement 8 s avant l horloge');
  assert.equal(vus[0][0].keyFrame, true);
  assert.equal(vus[0][0].timestampUs, 0);
  assert.equal(vus[0][vus[0].length - 1].timestampUs, dernierUs);
});

test('q. anneau sans keyframe : aucune fenetre decodable, clip refuse proprement', async () => {
  const env = creerEnvironnement();
  let anneau = null;
  const capture = env.creerCapture({
    createRing: function () {
      anneau = ringApi.createRing();
      return anneau;
    }
  });
  assert.equal(await capture.start(), true);
  anneau.push({ timestampUs: 0, keyFrame: false, data: new Uint8Array([1, 2]) });
  await capture.stop();
  assert.deepEqual(await capture.clip(1000), { ok: false, reason: 'anneau vide' });
});

test('r. 720p : canvas, renderer, isConfigSupported et configure suivent la config (1280x720, 2 Mbit/s)', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture({
    config: { width: 1280, height: 720, fps: 30, bitrate: 2000000, ringMs: 30000 }
  });
  assert.equal(await capture.start(), true);
  const attendu = {
    codec: 'vp8', width: 1280, height: 720, framerate: 30, bitrate: 2000000, latencyMode: 'realtime'
  };
  assert.deepEqual(env.configsSupport, [attendu]);
  assert.deepEqual(env.encodeurs[0].configs, [attendu]);
  assert.deepEqual(env.renderer.setSizeCalls, [[1280, 720, false]]);
  assert.deepEqual(env.canvases.map((canvas) => [canvas.width, canvas.height]), [[1280, 720], [1280, 720]]);
  await capture.stop();
});

test('r2. capture.js ne porte aucune taille 854 ou 480 : la config fait foi', () => {
  const source = fs.readFileSync(path.join(HTML, 'capture.js'), 'utf8');
  assert.doesNotMatch(source, /\b(854|480)\b/);
});

test('jeu à 15 i/s pour 30 demandées, une clé par seconde écoulée', async () => {
  const env = creerEnvironnement();
  const capture = env.creerCapture();
  await capture.start();
  for (let i = 0; i < 48; i++) env.avancerA(i * 1000 / 15);
  const cles = env.encodeurs[0].encodeCalls.flatMap((im, i) => im.options.keyFrame ? [i] : []);
  assert.deepEqual(cles, [0, 15, 30, 45]);
  await capture.stop();
});
