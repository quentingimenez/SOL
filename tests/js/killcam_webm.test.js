'use strict';
// gf_killcam NUI : muxeur WebM, relu par un petit lecteur EBML. Sans DOM.
// Lancer depuis la racine : node --test tests/js/killcam_webm.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const HTML = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]',
  'gf_killcam', 'html');
const { buildWebm } = require(path.join(HTML, 'webm.js'));
const { createRing } = require(path.join(HTML, 'ring.js'));

const WIDTH = 854;
const HEIGHT = 480;
const FPS = 24;

const ID = {
  ebml: 0x1A45DFA3,
  docType: 0x4282,
  segment: 0x18538067,
  info: 0x1549A966,
  timecodeScale: 0x2AD7B1,
  duration: 0x4489,
  tracks: 0x1654AE6B,
  trackEntry: 0xAE,
  trackNumber: 0xD7,
  trackType: 0x83,
  codecId: 0x86,
  video: 0xE0,
  pixelWidth: 0xB0,
  pixelHeight: 0xBA,
  cluster: 0x1F43B675,
  timecode: 0xE7,
  simpleBlock: 0xA3,
};

/* --- Petit lecteur EBML --------------------------------------------------- */

function lireVint(buf, offset) {
  const premier = buf[offset];
  if (premier === undefined) throw new Error('fin de flux a ' + offset);
  let longueur = 1;
  let masque = 0x80;
  while (longueur <= 8 && (premier & masque) === 0) {
    masque >>= 1;
    longueur += 1;
  }
  if (longueur > 8) throw new Error('VINT invalide a ' + offset);
  let valeur = premier & (masque - 1);
  let inconnue = valeur === masque - 1;
  for (let i = 1; i < longueur; i += 1) {
    const octet = buf[offset + i];
    valeur = valeur * 256 + octet;
    if (octet !== 0xFF) inconnue = false;
  }
  return { valeur, longueur, inconnue };
}

function lireId(buf, offset) {
  const premier = buf[offset];
  if (premier === undefined) throw new Error('fin de flux a ' + offset);
  let longueur = 1;
  let masque = 0x80;
  while (longueur <= 4 && (premier & masque) === 0) {
    masque >>= 1;
    longueur += 1;
  }
  if (longueur > 4) throw new Error('ID EBML invalide a ' + offset);
  let id = 0;
  for (let i = 0; i < longueur; i += 1) id = id * 256 + buf[offset + i];
  return { id, longueur };
}

function elements(buf, debut, fin) {
  const liste = [];
  let curseur = debut;
  while (curseur < fin) {
    const id = lireId(buf, curseur);
    const debutId = curseur;
    curseur += id.longueur;
    const taille = lireVint(buf, curseur);
    curseur += taille.longueur;
    const debutContenu = curseur;
    const finContenu = taille.inconnue ? fin : debutContenu + taille.valeur;
    if (finContenu > fin) throw new Error('element qui depasse son conteneur');
    liste.push({
      id: id.id,
      debutId,
      debut: debutContenu,
      fin: finContenu,
      taille: taille.valeur,
      inconnue: taille.inconnue,
      octets: buf.subarray(debutContenu, finContenu),
    });
    curseur = finContenu;
  }
  return liste;
}

function enfant(liste, id, nom) {
  const trouve = liste.find((e) => e.id === id);
  assert.ok(trouve, nom || ('element 0x' + id.toString(16)));
  return trouve;
}

function enfants(liste, id) {
  return liste.filter((e) => e.id === id);
}

function lireUInt(el) {
  let valeur = 0;
  for (const octet of el.octets) valeur = valeur * 256 + octet;
  return valeur;
}

function lireFloat(el) {
  const vue = new DataView(el.octets.buffer, el.octets.byteOffset, el.octets.byteLength);
  assert.equal(el.octets.byteLength, 8, 'duree sur 8 octets');
  return vue.getFloat64(0, false);
}

function lireString(el) {
  return Buffer.from(el.octets).toString('utf8');
}

function lireBloc(buf, el) {
  const piste = lireVint(buf, el.debut);
  let curseur = el.debut + piste.longueur;
  let relatif = (buf[curseur] << 8) | buf[curseur + 1];
  if (relatif & 0x8000) relatif -= 0x10000;
  const drapeaux = buf[curseur + 2];
  curseur += 3;
  return {
    piste: piste.valeur,
    relatif,
    keyFrame: (drapeaux & 0x80) !== 0,
    donnees: buf.subarray(curseur, el.fin),
  };
}

function analyser(bytes) {
  const buf = Buffer.from(bytes);
  const haut = elements(buf, 0, buf.length);
  const segment = enfant(haut, ID.segment, 'Segment');
  const enfantsSegment = elements(buf, segment.debut, segment.fin);
  const info = enfant(enfantsSegment, ID.info, 'Info');
  const tracks = enfant(enfantsSegment, ID.tracks, 'Tracks');
  const clusters = enfants(enfantsSegment, ID.cluster);
  const entrees = elements(buf, tracks.debut, tracks.fin).filter((e) => e.id === ID.trackEntry);
  return {
    buf,
    haut,
    segment,
    enfantsSegment,
    info,
    infoEnfants: elements(buf, info.debut, info.fin),
    tracks,
    entrees,
    clusters,
    blocs: clusters.map((cluster) => {
      const enfantsCluster = elements(buf, cluster.debut, cluster.fin);
      const timecode = enfant(enfantsCluster, ID.timecode, 'Timecode du cluster');
      return {
        timecode: lireUInt(timecode),
        blocs: enfants(enfantsCluster, ID.simpleBlock).map((el) => lireBloc(buf, el)),
      };
    }),
  };
}

/* --- Fixtures ------------------------------------------------------------- */

function chunkAt(index) {
  const data = new Uint8Array([0x10, 0x20, index & 0xFF, 0x80, index & 0x7F]);
  return {
    timestampUs: Math.round(index * (1000000 / FPS)),
    keyFrame: index % FPS === 0,
    data,
  };
}

function serie(nombre) {
  const liste = [];
  for (let i = 0; i < nombre; i += 1) liste.push(chunkAt(i));
  return liste;
}

function construire(chunks, options) {
  return buildWebm(chunks, options || { width: WIDTH, height: HEIGHT, fps: FPS });
}

/* --- Tests ---------------------------------------------------------------- */

test('aucun nouveau tri des 240 images déjà ordonnées par l’anneau', () => {
  const ring = createRing();
  for (const chunk of serie(240)) ring.push(chunk);
  const extrait = ring.select(1e7, 1e7, 3e7);
  assert.equal(extrait.length, 240);
  const trier = Array.prototype.sort;
  let clip, tris = 0;
  try {
    Array.prototype.sort = function (...args) {
      tris += 1;
      return trier.apply(this, args);
    };
    clip = construire(extrait);
  } finally {
    Array.prototype.sort = trier;
  }
  assert.equal(tris, 0);
  assert.equal(analyser(clip).blocs.flatMap(c => c.blocs).length, 240);
});

test('WebM identique à l’octet près, y compris désordre, égalités et limite du temps relatif', () => {
  // Référence produite avant optimisation. À 32767 ms le bloc reste dans
  // le premier cluster. À 32768 ms le temps relatif signé déborderait.
  const reference = Buffer.from(
    '1a45dfa39f4286810142f7810142f2810442f381084282847765626d428781024285810218538067' +
    '01ffffffffffffff1549a966ac2ad7b1830f42404d808a67665f6b696c6c63616d57418a67665f6b' +
    '696c6c63616d44898840e00560000000001654ae6ba8aea6d7810173c581018381019c8100868556' +
    '5f56503823e38384027bc86be088b0820356ba8201e01f43b675abe78100a3868100008000ffa386' +
    '8100000001fea3868100000002fda3868100010003fca386817fff0004fb1f43b6758ce7828000a3' +
    '868100000005fa1f43b67594e7828001a3868100008006f9a3868100000007f8', 'hex');
  const offsets = [0, 0, 499, 500, 32767499, 32767500, 32768500, 32768500];
  const chronologie = offsets.map((us, i) => Object.freeze({
    timestampUs: 55112233 + us,
    keyFrame: i === 0 || i === 6,
    data: Uint8Array.of(i, 255 - i),
  }));
  const desordre = [4, 0, 6, 2, 7, 5, 1, 3].map(i => chronologie[i]);
  for (const source of [Object.freeze(chronologie), Object.freeze(desordre)]) {
    const clip = construire(source, { maxClipBytes: reference.length });
    assert.deepEqual(Buffer.from(clip), reference);
    assert.throws(() => construire(source, { maxClipBytes: reference.length - 1 }), /trop volumineux/);
  }
  const tri = construire(chronologie);
  assert.deepEqual(analyser(tri).blocs.map(c => c.timecode), [0, 32768, 32769]);
});

test('en-tete EBML : magie et DocType webm', () => {
  const bytes = construire(serie(4));
  assert.deepEqual(Array.from(bytes.subarray(0, 4)), [0x1A, 0x45, 0xDF, 0xA3]);

  const vue = analyser(bytes);
  const ebml = enfant(vue.haut, ID.ebml, 'en-tete EBML');
  const entete = elements(vue.buf, ebml.debut, ebml.fin);
  const docType = enfant(entete, ID.docType, 'DocType');
  assert.equal(lireString(docType), 'webm');
  assert.equal(docType.octets.byteLength, 4);
});

test('le Segment annonce une taille inconnue', () => {
  const vue = analyser(construire(serie(4)));
  assert.equal(vue.segment.inconnue, true);
  assert.equal(vue.buf[vue.segment.debutId + 4], 0x01);
  for (let i = 0; i < 7; i += 1) {
    assert.equal(vue.buf[vue.segment.debutId + 5 + i], 0xFF);
  }
});

test('Info : echelle de temps a 1 ms et duree reelle', () => {
  const vue = analyser(construire(serie(96)));
  const echelle = enfant(vue.infoEnfants, ID.timecodeScale, 'TimecodeScale');
  assert.equal(lireUInt(echelle), 1000000);
  const duree = enfant(vue.infoEnfants, ID.duration, 'Duration');
  assert.equal(lireFloat(duree), 4000);
});

test('Tracks : un seul track video V_VP8 de 854x480', () => {
  const vue = analyser(construire(serie(96)));
  assert.equal(vue.entrees.length, 1);
  const entree = elements(vue.buf, vue.entrees[0].debut, vue.entrees[0].fin);
  assert.equal(lireUInt(enfant(entree, ID.trackNumber)), 1);
  assert.equal(lireUInt(enfant(entree, ID.trackType)), 1, 'track video');
  assert.equal(lireString(enfant(entree, ID.codecId)), 'V_VP8');

  const video = enfant(entree, ID.video, 'Video');
  const videoEnfants = elements(vue.buf, video.debut, video.fin);
  assert.equal(lireUInt(enfant(videoEnfants, ID.pixelWidth)), WIDTH);
  assert.equal(lireUInt(enfant(videoEnfants, ID.pixelHeight)), HEIGHT);
});

test('Tracks : une capture 1280x720 annonce 1280x720 (la taille vient de la config)', () => {
  const vue = analyser(construire(serie(4), { width: 1280, height: 720, fps: 30 }));
  const entree = elements(vue.buf, vue.entrees[0].debut, vue.entrees[0].fin);
  const video = enfant(entree, ID.video, 'Video');
  const videoEnfants = elements(vue.buf, video.debut, video.fin);
  assert.equal(lireUInt(enfant(videoEnfants, ID.pixelWidth)), 1280);
  assert.equal(lireUInt(enfant(videoEnfants, ID.pixelHeight)), 720);
});

test('un cluster par keyframe, tous les blocs presents', () => {
  const chunks = serie(96);
  const vue = analyser(construire(chunks));
  const attendu = chunks.filter((c) => c.keyFrame).length;
  assert.equal(vue.clusters.length, attendu);
  assert.equal(vue.blocs.length, attendu);
  for (const cluster of vue.blocs) {
    assert.equal(cluster.blocs[0].keyFrame, true, 'cluster ouvert sur un keyframe');
  }
  const total = vue.blocs.reduce((somme, cluster) => somme + cluster.blocs.length, 0);
  assert.equal(total, chunks.length);
});

test('SimpleBlocks : piste 1, drapeaux et donnees intacts', () => {
  const chunks = serie(96);
  const vue = analyser(construire(chunks));
  const blocs = vue.blocs.flatMap((cluster) => cluster.blocs);
  assert.equal(blocs.length, chunks.length);
  for (let i = 0; i < blocs.length; i += 1) {
    assert.equal(blocs[i].piste, 1);
    assert.equal(blocs[i].keyFrame, chunks[i].keyFrame, 'drapeau du bloc ' + i);
    assert.ok(Buffer.from(blocs[i].donnees).equals(Buffer.from(chunks[i].data)),
      'donnees du bloc ' + i);
  }
});

test('horodatages croissants, premier bloc a zero', () => {
  const vue = analyser(construire(serie(96)));
  const absolus = [];
  for (const cluster of vue.blocs) {
    for (const bloc of cluster.blocs) absolus.push(cluster.timecode + bloc.relatif);
  }
  assert.equal(absolus[0], 0);
  for (let i = 1; i < absolus.length; i += 1) {
    assert.ok(absolus[i] > absolus[i - 1],
      'bloc ' + i + ' : ' + absolus[i] + ' > ' + absolus[i - 1]);
  }
});

test('une fenetre demandee demarre sur un keyframe, horodatages relatifs', () => {
  const chunks = serie(96);
  const ring = createRing();
  for (const chunk of chunks) ring.push(chunk);

  const fenetre = ring.select(3500000, 1000000, 30000000);
  assert.equal(fenetre[0].keyFrame, true);
  assert.equal(fenetre[0].data, chunks[48].data);

  const vue = analyser(construire(fenetre));
  const blocs = vue.blocs.flatMap((cluster) => cluster.blocs);
  assert.equal(blocs.length, fenetre.length);
  assert.equal(vue.clusters.length, 2);
  assert.equal(blocs[0].keyFrame, true);
  assert.equal(vue.blocs[0].timecode, 0);
  assert.equal(blocs[0].relatif, 0);
  const duree = lireFloat(enfant(vue.infoEnfants, ID.duration, 'Duration'));
  assert.ok(duree >= 1990 && duree <= 2010, 'duree de la fenetre : ' + duree);
});

test('options par defaut et entrees invalides', () => {
  const vue = analyser(buildWebm(serie(2)));
  const entree = elements(vue.buf, vue.entrees[0].debut, vue.entrees[0].fin);
  const video = enfant(entree, ID.video, 'Video');
  const videoEnfants = elements(vue.buf, video.debut, video.fin);
  assert.equal(lireUInt(enfant(videoEnfants, ID.pixelWidth)), 854);
  assert.equal(lireUInt(enfant(videoEnfants, ID.pixelHeight)), 480);

  assert.throws(() => buildWebm([], {}), /aucun chunk/);
  assert.throws(() => buildWebm([{ timestampUs: 0 }], {}), /donnees absentes/);
  assert.throws(() => buildWebm([{ data: new Uint8Array([1]) }], {}), /horodatage invalide/);
  assert.throws(() => buildWebm(null, {}), /aucun chunk/);
  for (const timestampUs of [-1, Infinity, NaN, '0']) {
    assert.throws(() => construire([chunkAt(0), { timestampUs, data: Uint8Array.of(1) }]),
      /horodatage invalide a l index 1/);
  }
  for (const data of [null, new Uint8Array(0), { length: '3' }]) {
    assert.throws(() => construire([chunkAt(0), { timestampUs: 1, data }]), /donnees absentes a l index 1/);
  }
});

test('la signature binaire est fixe, la taille du premier élément reste variable', () => {
  const fichier = buildWebm(serie(1), { width: 854, height: 480, fps: 24 });
  assert.deepEqual([...fichier.subarray(0, 4)], [0x1a, 0x45, 0xdf, 0xa3]);
  assert.ok(fichier[4] > 0x80, 'taille EBML non nulle');
});
