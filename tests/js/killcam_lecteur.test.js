'use strict';
// gf_killcam NUI : lecteur WebCodecs sur canvas, sans DOM ni vrai decodeur.
// Lancer depuis la racine : node --test tests/js/killcam_lecteur.test.js
// Le WebM vient du vrai muxeur (webm.js) et du vrai demuxeur (demux.js) ; le
// decodeur, la boucle d animation et l horloge sont des doublures pilotees par le test.
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const HTML = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_killcam', 'html');
const { buildWebm } = require(path.join(HTML, 'webm.js'));
const demux = require(path.join(HTML, 'demux.js'));
const lecteurApi = require(path.join(HTML, 'lecteur.js'));

const FPS = 30;
const IMAGES = 90;        /* 3 s, un keyframe toutes les 30 images */
const LARGEUR = 320;
const HAUTEUR = 180;

/* Instant de l image i tel que le muxeur le stocke : millisecondes entieres. */
function msDe(i) {
  return Math.round(Math.round(i * 1000000 / FPS) / 1000);
}
function usDe(i) {
  return msDe(i) * 1000;
}

function construireOctets() {
  const chunks = [];
  for (let i = 0; i < IMAGES; i += 1) {
    chunks.push({
      timestampUs: Math.round(i * 1000000 / FPS),
      keyFrame: i % 30 === 0,
      data: i % 30 === 0 ? new Uint8Array([0x10, 0, 0, 0x9d, 1, 0x2a, 64, 1, 180, 0])
        : new Uint8Array([1, i, 0x55]),
    });
  }
  return buildWebm(chunks, { width: LARGEUR, height: HAUTEUR, fps: FPS });
}
const OCTETS = construireOctets();

/* Environnement factice : decodeur, trames, canvas, rAF et horloge pilotes a la main. */
function creerEnvironnement() {
  const env = {
    horloge: 0,
    raf: { file: [], seq: 0, annules: new Set() },
    trames: [],
    decodeurs: [],
    dessins: [],
    temps: [],
    fins: 0,
    erreurs: [],
    retention: null,
    echecFlush: null,
  };

  class FauxVideoFrame {
    constructor(timestamp) {
      this.timestamp = timestamp;
      this.closeCalls = 0;
      env.trames.push(this);
    }
    close() { this.closeCalls += 1; }
  }

  class FauxEncodedVideoChunk {
    constructor(init) {
      this.type = init.type;
      this.timestamp = init.timestamp;
      this.data = init.data;
    }
  }

  class FauxVideoDecoder {
    constructor(init) {
      this.sortie = init.output;
      this.surErreur = init.error;
      this.state = 'unconfigured';
      this.configs = [];
      this.recus = [];
      this.enAttente = [];
      this.retention = env.retention;
      this.echecFlush = env.echecFlush;
      this.flushes = 0;
      env.decodeurs.push(this);
    }
    configure(cfg) {
      if (this.state === 'closed') throw new Error('decodeur ferme');
      this.configs.push(cfg);
      this.state = 'configured';
    }
    decode(chunk) {
      if (this.state !== 'configured') throw new Error('decode hors configuration');
      this.recus.push(chunk);
      this.enAttente.push(chunk);
      /* Decodeur qui retient ses sorties : au-dela de `retention` chunks, la plus ancienne sort. */
      if (this.retention !== null) {
        while (this.enAttente.length > this.retention) this.emettre(this.enAttente.shift());
      }
    }
    flush() {
      this.flushes += 1;
      if (this.echecFlush !== null) return Promise.reject(new Error(this.echecFlush));
      this.livrer(this.enAttente.length);
      return Promise.resolve();
    }
    close() {
      if (this.state === 'closed') return;
      this.state = 'closed';
      this.enAttente = [];
    }
    /* Emet la sortie d un chunk decode (rien si le decodeur est ferme). */
    emettre(chunk) {
      if (this.state !== 'configured') return;
      this.sortie(new FauxVideoFrame(chunk.timestamp));
    }
    /* Emet la sortie des n prochains chunks en attente, comme un decodeur qui suit. */
    livrer(n) {
      for (let i = 0; i < n && this.enAttente.length > 0; i += 1) {
        this.emettre(this.enAttente.shift());
      }
    }
    echouer(message) {
      this.surErreur(new Error(message));
    }
  }

  const contexte = {
    drawImage: function (trame, x, y, largeur, hauteur) {
      env.dessins.push({ ts: trame.timestamp, fermeeAvant: trame.closeCalls, largeur, hauteur });
    },
  };
  const canvas = {
    width: 0,
    height: 0,
    getContext: function (genre) { return genre === '2d' ? contexte : null; },
  };

  env.trame = function (timestamp) { return new FauxVideoFrame(timestamp); };
  env.decodeurCourant = function () { return env.decodeurs[env.decodeurs.length - 1]; };
  env.livrerTout = function () {
    for (const decodeur of env.decodeurs) decodeur.livrer(decodeur.enAttente.length);
  };
  env.avancerA = function (t) {
    env.horloge = t;
    const lot = env.raf.file;
    env.raf.file = [];
    for (const entree of lot) {
      if (env.raf.annules.has(entree.id)) continue;
      entree.cb(t);
    }
  };
  /* Un decodeur qui suit le rythme : tout ce qui est decode est livre avant le rendu. */
  env.avancerEnLivrant = function (t) {
    env.livrerTout();
    env.avancerA(t);
  };
  /* Horloge qui avance par pas de 33 ms, comme une boucle d affichage : le decodeur suit. */
  env.avancerProgressif = function (t) {
    for (let h = env.horloge + 33; h < t; h += 33) env.avancerEnLivrant(h);
    env.avancerEnLivrant(t);
  };

  env.creer = function (surcharge) {
    const reglages = surcharge || {};
    if ('retention' in reglages) env.retention = reglages.retention;
    if ('echecFlush' in reglages) env.echecFlush = reglages.echecFlush;
    return lecteurApi.creer({
      canvas,
      VideoDecoder: 'VideoDecoder' in reglages ? reglages.VideoDecoder : FauxVideoDecoder,
      EncodedVideoChunk: FauxEncodedVideoChunk,
      demux,
      raf: function (cb) {
        env.raf.seq += 1;
        env.raf.file.push({ id: env.raf.seq, cb });
        return env.raf.seq;
      },
      annulerRaf: function (id) {
        env.raf.annules.add(id);
        env.raf.file = env.raf.file.filter((entree) => entree.id !== id);
      },
      horloge: function () { return env.horloge; },
      onTemps: function (tempsMs) { env.temps.push(tempsMs); },
      onFin: function () { env.fins += 1; },
      onErreur: function (raison) { env.erreurs.push(String(raison)); },
    });
  };
  env.canvas = canvas;
  return env;
}

/* Charge le fichier et livre la premiere image : la promesse se resout. */
async function chargerPret(env, lecteur) {
  const promesse = lecteur.charger(OCTETS);
  env.livrerTout();
  await promesse;
  return lecteur;
}

/* --- Chargement ------------------------------------------------------------ */

test('charger : premiere image dessinee, metadonnees exposees', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());

  assert.equal(env.canvas.width, LARGEUR);
  assert.equal(env.canvas.height, HAUTEUR);
  assert.equal(env.decodeurs[0].configs[0].codec, 'vp8');
  assert.equal(env.dessins.length, 1);
  assert.equal(env.dessins[0].ts, 0);
  assert.equal(env.dessins[0].fermeeAvant, 0, 'trame fermee apres le dessin, pas avant');
  assert.equal(env.dessins[0].largeur, LARGEUR);
  assert.equal(env.dessins[0].hauteur, HAUTEUR);
  assert.deepEqual(lecteur.etat(), {
    tempsMs: 0,
    dureeMs: 3000,
    enLecture: false,
    vitesse: 1,
    image: 0,
    images: IMAGES,
  });
  assert.equal(env.trames[0].closeCalls, 1, 'la premiere trame est fermee apres son dessin');
  assert.ok(env.trames.slice(1).every((trame) => trame.closeCalls === 0),
    'les trames d avance restent dans le tampon, ouvertes');
  lecteur.detruire();
  assert.ok(env.trames.every((trame) => trame.closeCalls === 1), 'detruire libere le tampon');
});

test('charger : six images d avance donnees au decodeur des le chargement', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  const dec = env.decodeurCourant();
  assert.equal(dec.recus.length, 7, 'image 0 plus six images d avance, comme en pause');
  assert.equal(dec.recus[dec.recus.length - 1].timestamp, usDe(6));
  lecteur.detruire();
});

test('charger : fichier invalide, promesse rejetee et erreur signalee une fois', async () => {
  const env = creerEnvironnement();
  const lecteur = env.creer();
  await assert.rejects(lecteur.charger(new Uint8Array([1, 2, 3])), /webm:/);
  assert.equal(env.erreurs.length, 1);
  assert.match(env.erreurs[0], /webm:/);
});

test('charger sans VideoDecoder : refus explicite, pas de plantage', async () => {
  const env = creerEnvironnement();
  const lecteur = env.creer({ VideoDecoder: undefined });
  await assert.rejects(lecteur.charger(OCTETS), /WebCodecs/);
  assert.equal(env.erreurs.length, 1);
});

test('erreur de decodage pendant le chargement : promesse rejetee, erreur unique', async () => {
  const env = creerEnvironnement();
  const lecteur = env.creer();
  const promesse = lecteur.charger(OCTETS);
  env.decodeurCourant().echouer('codec rejete');
  await assert.rejects(promesse, /codec rejete/);
  assert.deepEqual(env.erreurs, ['decodage video : codec rejete']);
});

test('trame dont l horodatage est decale de quelques µs : rattachee a l image precedente', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  const dessinsAvant = env.dessins.length;
  env.decodeurCourant().sortie(env.trame(usDe(0) + 5));
  assert.equal(env.dessins.length, dessinsAvant + 1, 'la trame n est pas perdue');
  assert.equal(lecteur.etat().image, 0);
  lecteur.detruire();
});

test('etat avant tout chargement : valeurs neutres', () => {
  const env = creerEnvironnement();
  assert.deepEqual(env.creer().etat(), {
    tempsMs: 0,
    dureeMs: 0,
    enLecture: false,
    vitesse: 1,
    image: -1,
    images: 0,
  });
});

/* --- Positionnement ---------------------------------------------------------- */

test('aller : decodage depuis le keyframe precedent, seule l image cible est dessinee', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  const dessinsAvant = env.dessins.length;

  lecteur.aller(msDe(45));
  const nouveau = env.decodeurCourant();
  assert.equal(env.decodeurs.length, 2, 'un nouveau decodeur pour la nouvelle position');
  assert.equal(nouveau.recus[0].timestamp, usDe(30), 'depart au keyframe 30');
  assert.equal(nouveau.recus[0].type, 'key');
  assert.equal(nouveau.recus[nouveau.recus.length - 1].timestamp, usDe(51), 'six images d avance donnees au decodeur');

  env.livrerTout();
  assert.equal(env.dessins.length, dessinsAvant + 1, 'une seule image dessinee');
  assert.equal(env.dessins[env.dessins.length - 1].ts, usDe(45));
  assert.deepEqual(
    { tempsMs: lecteur.etat().tempsMs, image: lecteur.etat().image },
    { tempsMs: msDe(45), image: 45 }
  );
  const avance = env.trames.filter((trame) => trame.timestamp > usDe(45));
  assert.equal(avance.length, 6, 'six trames d avance gardees dans le tampon');
  assert.ok(avance.every((trame) => trame.closeCalls === 0), 'trames d avance non fermees');
  assert.ok(env.trames.filter((trame) => trame.timestamp <= usDe(45))
    .every((trame) => trame.closeCalls === 1), 'trames jusqu a la cible fermees une fois');
  lecteur.detruire();
});

test('aller : position entre deux images, l image affichee est la precedente', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.aller(1499);
  env.livrerTout();
  assert.equal(lecteur.etat().image, 44);
  assert.equal(env.dessins[env.dessins.length - 1].ts, usDe(44));
  lecteur.detruire();
});

test('aller : au-dela de la fin, borne a la derniere image ; avant 0, borne a la premiere', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.aller(99999);
  env.livrerTout();
  assert.equal(lecteur.etat().image, IMAGES - 1);
  lecteur.aller(-500);
  env.livrerTout();
  assert.equal(lecteur.etat().image, 0);
  lecteur.detruire();
});

test('imageSuivante / imagePrecedente : pas d une image, bornes respectees', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.aller(msDe(10));
  env.livrerTout();

  lecteur.imageSuivante();
  env.livrerTout();
  assert.equal(lecteur.etat().image, 11);
  assert.equal(env.dessins[env.dessins.length - 1].ts, usDe(11));

  lecteur.imagePrecedente();
  env.livrerTout();
  assert.equal(lecteur.etat().image, 10);
  assert.equal(env.dessins[env.dessins.length - 1].ts, usDe(10));

  lecteur.aller(0);
  env.livrerTout();
  lecteur.imagePrecedente();
  env.livrerTout();
  assert.equal(lecteur.etat().image, 0, 'pas de recul avant la premiere image');

  lecteur.aller(99999);
  env.livrerTout();
  lecteur.imageSuivante();
  env.livrerTout();
  assert.equal(lecteur.etat().image, IMAGES - 1, 'pas d avance apres la derniere image');
  lecteur.detruire();
});

test('reculer / avancer : saut de 2000 ms, bornes a 0 et a la duree', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.aller(2967);
  env.livrerTout();
  lecteur.reculer();
  env.livrerTout();
  assert.equal(lecteur.etat().image, 29, '2967 - 2000 ms = image 29 (967 ms)');
  lecteur.reculer();
  env.livrerTout();
  assert.equal(lecteur.etat().image, 0, 'borne a 0');
  lecteur.avancer();
  env.livrerTout();
  assert.equal(lecteur.etat().image, 60, '2000 ms = image 60');
  lecteur.aller(2900);
  env.livrerTout();
  lecteur.avancer();
  env.livrerTout();
  assert.equal(lecteur.etat().image, IMAGES - 1, 'borne a la fin');
  lecteur.detruire();
});

test('aller vers l avant : les trames d avance anterieures a la cible ne sont pas dessinees', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  const dessinsAvant = env.dessins.length;

  lecteur.aller(msDe(10));
  assert.equal(env.dessins.length, dessinsAvant, 'aucune image anterieure a la cible n est dessinee');
  assert.equal(lecteur.etat().image, 10);

  env.livrerTout();
  const nouveaux = env.dessins.slice(dessinsAvant);
  assert.deepEqual(nouveaux.map((dessin) => dessin.ts), [usDe(10)], 'seule l image 10 est dessinee');
  assert.ok(env.trames.filter((trame) => trame.timestamp < usDe(10))
    .every((trame) => trame.closeCalls === 1), 'trames anterieures fermees une fois, rien ne fuit');
  lecteur.detruire();
});

/* --- Lecture ----------------------------------------------------------------- */

test('lire : la position suit l horloge, image par image', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.lire();
  env.avancerProgressif(1000);
  assert.equal(lecteur.etat().image, 30);
  assert.equal(lecteur.etat().tempsMs, 1000);
  assert.equal(env.dessins[env.dessins.length - 1].ts, usDe(30));
  env.avancerProgressif(1500);
  assert.equal(lecteur.etat().image, 45);
  assert.equal(env.dessins[env.dessins.length - 1].ts, usDe(45));
  lecteur.detruire();
});

test('lire : vitesse 0,5 puis changement a 1 sans saut de position', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  env.horloge = 0;
  lecteur.vitesse(0.5);
  lecteur.lire();
  env.avancerProgressif(1000);
  assert.equal(lecteur.etat().tempsMs, 500, 'a 0,5 x, 1 s de l horloge = 500 ms');
  assert.equal(lecteur.etat().image, 15);

  lecteur.vitesse(1);
  assert.equal(lecteur.etat().tempsMs, 500, 'changer de vitesse ne saute pas');
  env.avancerProgressif(1500);
  assert.equal(lecteur.etat().tempsMs, 1000, '500 ms de plus a vitesse 1');
  assert.equal(lecteur.etat().vitesse, 1);
  lecteur.detruire();
});

test('vitesse : seules 0,25, 0,5 et 1 sont acceptees', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  assert.throws(() => lecteur.vitesse(2), /vitesse/);
  assert.throws(() => lecteur.vitesse(0), /vitesse/);
  lecteur.vitesse(0.25);
  assert.equal(lecteur.etat().vitesse, 0.25);
  lecteur.detruire();
});

test('lire : aucune derive sur des pas d horloge irreguliers', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.lire();
  let t = 0;
  for (const pas of [17, 50, 83, 101, 250, 333, 401]) {
    t += pas;
    env.avancerEnLivrant(t);
  }
  assert.equal(t, 1235);
  assert.equal(lecteur.etat().tempsMs, 1235, 'position = horloge exactement');
  assert.equal(lecteur.etat().image, 37);
  lecteur.detruire();
});

test('lire : le decodage n avance que de quelques images (borne)', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.lire();
  const dec = env.decodeurCourant();
  assert.equal(dec.recus.length, 7, 'image 0 plus six images d avance');
  lecteur.detruire();
});

test('lire : image tenue pendant le decodage, pas d image vide', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.lire();
  env.avancerA(1000);
  assert.equal(env.dessins[env.dessins.length - 1].ts, usDe(6), 'la plus recente deja decodee');
  assert.equal(lecteur.etat().image, 30, 'la position reste celle de l horloge');
  lecteur.detruire();
});

test('lecture jusqu a la fin : onFin une seule fois, image finale tenue, relance au debut', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.lire();
  for (let t = 100; t <= 3500; t += 100) env.avancerEnLivrant(t);
  assert.equal(env.fins, 1);
  assert.equal(lecteur.etat().enLecture, false);
  assert.equal(lecteur.etat().image, IMAGES - 1);
  assert.equal(lecteur.etat().tempsMs, 3000);

  env.avancerEnLivrant(4000);
  assert.equal(env.fins, 1, 'pas de second onFin');

  lecteur.lire();
  assert.equal(lecteur.etat().enLecture, true);
  assert.equal(lecteur.etat().image, 0, 'lire en fin de clip repart du debut');
  lecteur.detruire();
});

test('pause : position figee, plus aucun rappel d animation', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.lire();
  env.avancerProgressif(500);
  lecteur.pause();
  assert.equal(lecteur.etat().enLecture, false);
  assert.equal(lecteur.etat().tempsMs, 500);
  assert.equal(env.raf.file.length, 0, 'rappel annule a la pause');

  const tempsAvant = env.temps.length;
  env.avancerEnLivrant(2000);
  assert.equal(lecteur.etat().tempsMs, 500);
  assert.equal(env.temps.length, tempsAvant);
  lecteur.detruire();
});

test('basculer : alterne lecture et pause', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.basculer();
  assert.equal(lecteur.etat().enLecture, true);
  lecteur.basculer();
  assert.equal(lecteur.etat().enLecture, false);
  lecteur.detruire();
});

test('lire puis onTemps : position transmise a chaque image rendue', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.lire();
  env.avancerEnLivrant(1000);
  assert.equal(env.temps[env.temps.length - 1], 1000);
  lecteur.detruire();
});

/* --- Erreurs et cycle de vie ------------------------------------------------- */

test('erreur de decodage pendant la lecture : onErreur une seule fois, lecture arretee', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.lire();
  env.avancerEnLivrant(100);
  env.decodeurCourant().echouer('boum');
  env.decodeurCourant().echouer('encore');
  assert.deepEqual(env.erreurs, ['decodage video : boum']);
  assert.equal(lecteur.etat().enLecture, false);

  const tempsAvant = env.temps.length;
  env.avancerEnLivrant(500);
  assert.equal(env.temps.length, tempsAvant, 'plus de rendu apres l erreur');
  lecteur.detruire();
});

test('trame d une session precedente : fermee sans dessin', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  const ancien = env.decodeurCourant();
  lecteur.aller(msDe(45));
  env.livrerTout();
  const dessinsAvant = env.dessins.length;

  ancien.sortie(env.trame(usDe(3)));
  assert.equal(env.dessins.length, dessinsAvant, 'rien n est dessine');
  assert.equal(env.trames[env.trames.length - 1].closeCalls, 1, 'trame fermee');
  lecteur.detruire();
});

test('detruire : decodeur ferme, trames liberees, aucun rendu ensuite', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.lire();
  env.avancerEnLivrant(300);
  lecteur.detruire();

  assert.ok(env.decodeurs.every((decodeur) => decodeur.state === 'closed'));
  assert.ok(env.trames.every((trame) => trame.closeCalls === 1), 'toutes les trames fermees une fois');
  assert.equal(env.raf.file.length, 0, 'plus de rappel en attente');

  const dessinsAvant = env.dessins.length;
  lecteur.lire();
  lecteur.aller(1000);
  env.avancerEnLivrant(1000);
  assert.equal(env.dessins.length, dessinsAvant);
});

/* --- Decodeur qui retient ses sorties : avance donnee d emblee, flush en fin de clip --- */

test('chargement avec un decodeur qui retient ses sorties : la premiere image s affiche', async () => {
  const env = creerEnvironnement();
  const lecteur = env.creer({ retention: 3 });
  let charge = false;
  lecteur.charger(OCTETS).then(() => { charge = true; });
  assert.equal(env.dessins.length, 1, 'trame 0 sortie par le decodage de l avance');
  assert.equal(env.dessins[0].ts, 0);
  await new Promise((resoudre) => setImmediate(resoudre));
  assert.equal(charge, true, 'la promesse de charger() se resout');
  lecteur.detruire();
});

test('pause avec un decodeur qui retient ses sorties : l image cible s affiche', () => {
  const env = creerEnvironnement();
  const lecteur = env.creer({ retention: 3 });
  lecteur.charger(OCTETS);
  const dessinsAvant = env.dessins.length;
  lecteur.aller(msDe(45));
  assert.equal(env.dessins.length, dessinsAvant + 1, 'image 45 sortie sans attendre de flush');
  assert.equal(env.dessins[env.dessins.length - 1].ts, usDe(45));
  lecteur.detruire();
});

test('fin de clip : flush() sort les dernieres trames retenues, une seule fois', () => {
  const env = creerEnvironnement();
  const lecteur = env.creer({ retention: 3 });
  lecteur.charger(OCTETS);
  lecteur.aller(msDe(89));
  assert.equal(env.decodeurCourant().flushes, 1, 'flush envoye quand la fin du clip est donnee');
  assert.equal(env.dessins[env.dessins.length - 1].ts, usDe(89), 'derniere image sortie par le flush');
  lecteur.detruire();
});

test('apres flush, un retour en arriere rouvre une session depuis un keyframe', () => {
  const env = creerEnvironnement();
  const lecteur = env.creer({ retention: 3 });
  lecteur.charger(OCTETS);
  lecteur.aller(msDe(89));
  const apresFin = env.decodeurCourant();
  lecteur.aller(msDe(10));
  const nouveau = env.decodeurCourant();
  assert.notEqual(nouveau, apresFin, 'WebCodecs exige un keyframe apres flush : nouvelle session');
  assert.equal(nouveau.recus[0].type, 'key');
  assert.equal(nouveau.recus[0].timestamp, usDe(0));
  assert.equal(env.dessins[env.dessins.length - 1].ts, usDe(10));
  lecteur.detruire();
});

test('flush en erreur : onErreur une seule fois, avec la raison du decodeur', async () => {
  const env = creerEnvironnement();
  const lecteur = env.creer({ retention: 3, echecFlush: 'flush refuse' });
  lecteur.charger(OCTETS);
  lecteur.aller(msDe(89));
  await new Promise((resoudre) => setImmediate(resoudre));
  assert.deepEqual(env.erreurs, ['flush video : flush refuse']);
  assert.equal(lecteur.etat().enLecture, false);
  lecteur.detruire();
});

test('lecture jusqu a la fin avec sorties retenues : flush une fois, image finale affichee', () => {
  const env = creerEnvironnement();
  const lecteur = env.creer({ retention: 3 });
  lecteur.charger(OCTETS);
  lecteur.lire();
  for (let t = 100; t <= 3500; t += 100) env.avancerA(t);
  assert.equal(env.fins, 1);
  assert.equal(env.decodeurCourant().flushes, 1, 'un seul flush pour la fin du clip');
  assert.equal(env.dessins[env.dessins.length - 1].ts, usDe(89));
  assert.equal(lecteur.etat().image, IMAGES - 1);
  lecteur.detruire();
});

test('formaterTemps : format m:ss.cc, jamais negatif ni vide', () => {
  assert.equal(lecteurApi.formaterTemps(0), '0:00.00');
  assert.equal(lecteurApi.formaterTemps(2500), '0:02.50');
  assert.equal(lecteurApi.formaterTemps(65330), '1:05.33');
  assert.equal(lecteurApi.formaterTemps(-40), '0:00.00');
  assert.equal(lecteurApi.formaterTemps(NaN), '0:00.00');
});

test('un long retard reprend à la dernière image clé, sans défilement accéléré', async () => {
  const env = creerEnvironnement();
  const lecteur = await chargerPret(env, env.creer());
  lecteur.lire();
  env.avancerA(2100);
  assert.equal(env.decodeurCourant().recus[0].timestamp, usDe(60));
  assert.equal(env.decodeurCourant().recus.length, 10);
  env.avancerEnLivrant(2102);
  assert.equal(env.dessins.at(-1).ts, usDe(63));
  assert.equal(lecteur.etat().tempsMs, 2102);
  lecteur.detruire();
});

test('la page refuse une vidéo hors limites avant de dimensionner le canevas', async () => {
  const cle = new Uint8Array([0x10, 0, 0, 0x9d, 1, 0x2a, 64, 1, 180, 0]);
  const image = { keyFrame: true, timestampUs: 0, data: cle };
  const reglages = { width: 320, height: 180, fps: 30 };
  const mauvais = [
    buildWebm([image], { ...reglages, width: 1921 }),
    buildWebm([image], { ...reglages, height: 1081 }),
    buildWebm([image], { ...reglages, width: 319 }),
    buildWebm([image], { ...reglages, height: 181 }),
    buildWebm([{ ...image, data: cle.subarray(0, 9) }], reglages),
    buildWebm([{ ...image, data: cle.map((v, i) => i === 4 ? 0 : v) }], reglages),
    buildWebm([{ ...image, data: cle.map((v, i) => i === 0 ? 1 : v) }], reglages),
    buildWebm([image, { ...image, timestampUs: 33000, keyFrame: false }], reglages),
    buildWebm([image, { ...image, timestampUs: 32000000 }], reglages),
    buildWebm([image, image], reglages),
    buildWebm(Array.from({ length: 1802 }, (_, i) => ({ ...image, timestampUs: 10000 * i })), reglages),
  ];
  for (const [i, octets] of mauvais.entries()) {
    const env = creerEnvironnement();
    const lecteur = env.creer();
    const promesse = lecteur.charger(octets);
    env.livrerTout();
    await assert.rejects(promesse, /webm:/, 'données invalides numéro ' + i);
    assert.equal(env.canvas.width, 0);
    assert.equal(env.decodeurs.length, 0);
    lecteur.detruire();
  }
});

test('dimensions VP8 conformes à la piste mais trop grandes, temps négatif', () => {
  function fichier(width, height) {
    const data = Uint8Array.of(0x10, 0, 0, 0x9d, 1, 0x2a, width & 255, width >> 8, height & 255, height >> 8);
    return buildWebm([{ keyFrame: true, timestampUs: 0, data }], { width, height, fps: 30 });
  }
  const lire = (x) => demux.lireWebm(x, { verifierVideo: true });
  assert.equal(lire(fichier(1920, 1080)).width, 1920);
  assert.throws(() => lire(fichier(1921, 1080)), /dimensions vidéo hors limites/);
  assert.throws(() => lire(fichier(1920, 1081)), /dimensions vidéo hors limites/);
  // Les deux octets précédant le drapeau du SimpleBlock codent un temps relatif signé.
  const negatif = fichier(320, 180);
  negatif[negatif.length - 13] = 255;
  negatif[negatif.length - 12] = 255;
  assert.throws(() => lire(negatif), /horodatage invalide/);
});
