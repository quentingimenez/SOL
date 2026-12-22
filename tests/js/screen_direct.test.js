'use strict';

// NUI réelle, avec une texture, un codec et une horloge déterministes.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const dossier = path.resolve(__dirname, '../../server-data/resources/[sol]/gf_screen/html');
const maxOctets = 64 * 2047 - 512;
const maxChars = 4 * Math.floor(maxOctets / 3);
const index = fs.readFileSync(path.join(dossier, 'index.html'), 'utf8');

function vp8(w = 1280, h = 720) {
  return Buffer.from([16, 0, 0, 0x9d, 1, 0x2a, w & 255, w >> 8, h & 255, h >> 8]).toString('base64');
}

function page(nomRessource) {
  let now = 0, id = 0, renders = 0, freed = 0, response = { ok: true };
  const handles = new Map(), intervals = new Map(), listeners = {}, nodes = {};
  const uploads = [], encoders = [], decoders = [], drawn = [], closed = [], errors = [];
  const targets = [], marks = [], renderers = [], materials = [];
  function node() {
    const events = {};
    return {
      addEventListener(name, fn) { (events[name] ??= []).push(fn); },
      click() { if (!this.disabled) for (const fn of events.click || []) fn(); },
      classList: { toggle(name, value) { if (name === 'hidden') this.hidden = value; } },
      get hidden() { return this.classList.hidden; },
      style: {}, setAttribute() {}, removeAttribute() {}, appendChild() {},
      getContext: () => ({
        drawImage(frame) { if (frame.timestamp !== undefined) drawn.push(frame.timestamp); },
        clearRect() {}
      })
    };
  }
  class Frame {
    constructor(canvas, opts) { this.timestamp = opts.timestamp; this.displayWidth = 1280; this.displayHeight = 720; }
    close() { assert.ok(!this.closed); this.closed = true; closed.push(this.timestamp); }
  }
  class Encoder {
    constructor(callbacks) {
      this.cb = callbacks; this.encodeQueueSize = 0; this.encoded = []; encoders.push(this);
    }
    configure(opts) { this.config = opts; }
    encode(frame, opts) {
      assert.notEqual(this.state, 'closed');
      this.encoded.push(frame);
      this.output(frame.timestamp, opts.keyFrame);
    }
    output(ts, key, size = 8) {
      this.cb.output({ timestamp: ts, type: key ? 'key' : 'delta', byteLength: size, copyTo(out) { out.fill(1); } });
    }
    close() { this.state = 'closed'; }
  }
  class Decoder {
    constructor(callbacks) {
      this.cb = callbacks; this.decodeQueueSize = 0; this.decoded = []; decoders.push(this);
    }
    configure(opts) { this.config = opts; }
    decode(chunk) {
      assert.notEqual(this.state, 'closed');
      this.decoded.push(chunk);
      this.cb.output(new Frame(null, chunk));
    }
    close() { this.state = 'closed'; }
  }
  class Object3D { add() {} dispose() { freed++; } }
  const requetes = [], commandes = [];
  const ctx = vm.createContext({
    GetParentResourceName: nomRessource === undefined ? undefined : () => nomRessource,
    performance: { now: () => now }, innerWidth: 1920, innerHeight: 1080,
    console: { warn: (...args) => errors.push(args), error: (...args) => errors.push(args) },
    document: {
      body: node(), createElement: node,
      getElementById(name) { return nodes[name] ??= node(); }
    },
    fetch(url, req) {
      requetes.push(url);
      if (url.endsWith('/frame')) uploads.push(JSON.parse(req.body));
      else if (!url.endsWith('/ready')) commandes.push({ url, body: JSON.parse(req.body) });
      return Promise.resolve({ ok: true, json: () => Promise.resolve(response) });
    },
    addEventListener(name, fn) { (listeners[name] ??= []).push(fn); },
    requestAnimationFrame(fn) { handles.set(++id, fn); return id; },
    cancelAnimationFrame(n) { handles.delete(n); },
    setInterval(fn) { intervals.set(++id, fn); return id; },
    clearInterval(n) { intervals.delete(n); },
    VideoEncoder: Encoder, VideoFrame: Frame, VideoDecoder: Decoder, atob, btoa,
    EncodedVideoChunk: class { constructor(opts) { Object.assign(this, opts); } },
    THREE: {
      CfxTexture: Object3D, Scene: Object3D, OrthographicCamera: Object3D,
      WebGLRenderTarget: class {
        constructor(w, h, opts) { this.width = w; this.height = h; this.opts = opts; this.texture = {}; targets.push(this); }
        dispose() { this.closed = true; }
      },
      PlaneBufferGeometry: Object3D, Mesh: Object3D,
      ShaderMaterial: class extends Object3D {
        constructor(opts) { super(); materials.push(opts); }
      },
      WebGLRenderer: class extends Object3D {
        constructor(opts) {
          super(); this.domElement = node(); this.options = opts; this.autoClear = true; renderers.push(this);
        }
        setRenderTarget(texture) { this.target = texture; }
        setSize(w, h) { this.domElement.width = w; this.domElement.height = h; }
        setPixelRatio() {}
        render(scene, camera, target = null) {
          this.target = target; // Three r101 choisit la cible au troisième argument.
          if (this.target) marks.push(this.target);
          else renders++;
        }
        forceContextLoss() { this.lost = true; }
      }
    }
  });
  ctx.window = ctx;
  for (const match of index.matchAll(/<script src="([^"]+)"/g)) {
    if (match[1].startsWith('vendor/')) continue;
    const filename = path.join(dossier, match[1]);
    vm.runInContext(fs.readFileSync(filename, 'utf8'), ctx, { filename });
  }
  function emit(name, event) { for (const fn of listeners[name]) fn(event); }
  function message(type, data) { emit('message', { data: { type, ...data } }); }
  function start(revision = 1, fps = 30, width = 1280) {
    message('captureStart', { session: 11, revision, width, fps, bitrate: 2000000,
      maxChars, maxWaitMs: 320, batch: 3 });
  }
  async function tick(t) {
    now = t;
    const pending = Array.from(handles.values());
    handles.clear();
    for (const fn of pending) fn(t);
    await new Promise(resolve => setImmediate(resolve));
  }
  function paquet(seq, ts, key = false, revision = 1) {
    message('frame', { session: 11, revision, seq, preset: 'haute', meta: { w: 1280, h: 720, hp: 77 },
      frames: ts.map((ms, i) => ({ ts: ms, key: key && i === 0, data: key && i === 0 ? vp8() : 'EQAA' })) });
  }
  return { ctx, start, message, tick, emit, requetes, commandes, targets, marks, renderers, materials, nodes, uploads, encoders, decoders, handles, intervals, drawn, closed,
    paquet, errors, hide: () => emit('pagehide'), renders: () => renders, freed: () => freed,
    reply(value) { response = value; } };
}

test('direct avec et sans conversion base64 native des tableaux d’octets', async () => {
  for (const native of [true, false]) {
    const p = page();
    let copies = 0;
    p.ctx.Uint8Array = class extends Uint8Array {};
    p.ctx.Uint8Array.fromBase64 = native ? s => new Uint8Array(Buffer.from(s, 'base64')) : undefined;
    p.ctx.Uint8Array.prototype.toBase64 = native
      ? function () { return Buffer.from(this).toString('base64'); } : undefined;
    p.ctx.btoa = s => { copies++; return btoa(s); };
    p.ctx.atob = s => { copies++; return atob(s); };
    p.start();
    for (const t of [0,34,67]) await p.tick(t);
    assert.equal(p.uploads[0].frames[0].data, Buffer.alloc(8,1).toString('base64'));
    p.message('viewStart', { session: 11 });
    p.paquet(1, [0,33], true);
    assert.deepEqual(Buffer.from(p.decoders[0].decoded[0].data), Buffer.from(vp8(), 'base64'));
    assert.deepEqual(Buffer.from(p.decoders[0].decoded[1].data), Buffer.from('EQAA', 'base64'));
    assert.equal(copies, native ? 0 : 5, 'conversions avec chaîne binaire intermédiaire');
    p.hide();
  }
});

test('le bandeau du direct ne réécrit pas le même texte à chaque lot', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  let text = '', writes = 0;
  Object.defineProperty(p.nodes['info-player'], 'textContent', {
    get() { return text; }, set(s) { text=s; writes++; }
  });
  for (let t=0; t<=600; t+=10) {
    await p.tick(t);
    if (t<400 && t%40===0) p.paquet(t/40+1, [t], t===0);
  }
  assert.equal(p.drawn.length, 10);
  assert.match(text, /Vie 77/);
  assert.equal(writes, 1);
  p.hide();
});

test('direct 720p VP8 à 30 i/s sans relecture des pixels, par lots limités', async () => {
  const p = page();
  p.start();
  for (let n = 0; n < 120; n++) await p.tick(n * 1000 / 60);
  assert.equal(p.encoders.length, 1, 'un encodeur WebCodecs au lieu de WebP synchrone');
  const enc = p.encoders[0];
  assert.deepEqual({ ...enc.config }, { codec: 'vp8', width: 1280, height: 720, framerate: 30,
    bitrate: 2000000, latencyMode: 'realtime', bitrateMode: 'constant' });
  assert.equal(p.renders(), 60);
  assert.ok(enc.encoded.every(f => f.closed), 'chaque VideoFrame est libérée');
  assert.equal(p.uploads.length, 20, '10 lots/s');
  const frames = p.uploads.flatMap(batch => {
    assert.equal(batch.session, 11);
    assert.equal(batch.revision, 1);
    assert.equal(batch.w, 1280);
    assert.equal(batch.h, 720);
    assert.equal(batch.frames.length, 3);
    return batch.frames;
  });
  assert.equal(frames.length, 60);
  assert.deepEqual(frames.filter(f => f.key).map(f => f.ts), [0]);
  assert.ok(frames.every((f, i) => f.data === 'AQEBAQEBAQE=' && (!i || f.ts > frames[i - 1].ts)));
  assert.deepEqual(p.errors, []);
});

test('la qualité change à chaud et les callbacks après fermeture restent sans effet', async () => {
  const p = page();
  p.start(1, 15, 640);
  await p.tick(0);
  const old = p.encoders[0];
  assert.equal(old?.config.width, 640);
  p.start(2);
  assert.equal(old.state, 'closed');
  assert.equal(p.encoders.length, 2);
  old.output(2000, true);
  old.cb.error(new Error('ancienne capture'));
  for (const t of [10, 44, 77]) await p.tick(t);
  assert.equal(p.uploads.length, 1);
  assert.equal(p.uploads[0].revision, 2);
  assert.ok(p.uploads[0].frames[0].key);
  p.message('captureStop');
  p.message('captureStop');
  const enc = p.encoders[1];
  assert.equal(enc.state, 'closed');
  assert.equal(p.handles.size, 0);
  for (let i = 0; i < 6; i++) enc.output(1000000 + i, true);
  await p.tick(3000);
  assert.equal(p.uploads.length, 1);
  assert.equal(p.renders(), 4);
  assert.ok(p.freed() > 0);
});

test('encodeur lent, rappel réseau bloqué puis refus, aucun rattrapage en rafale', async () => {
  const p = page();
  let resolve;
  p.reply(new Promise(r => { resolve = r; }));
  p.start();
  const enc = p.encoders[0];
  assert.ok(enc, 'encodeur disponible');
  enc.encodeQueueSize = 10;
  await p.tick(1000);
  assert.equal(p.renders(), 0);
  enc.encodeQueueSize = 0;
  for (let t = 1034; t < 3000; t += 34) await p.tick(t);
  assert.equal(p.uploads.length, 1);
  assert.ok(p.renders() <= 6, 'un lot en attente au maximum, le rendu s’arrête ensuite');
  p.reply({ ok: true });
  resolve({ ok: false });
  for (let t = 3000; t < 3200; t += 34) await p.tick(t);
  assert.ok(p.uploads[1].frames[0].key, 'resynchronisation sur refus');
  assert.ok(p.uploads[1].frames[0].ts >= 3000, 'aucune accumulation d’images anciennes');
  p.hide();
  assert.equal(p.handles.size, 0);
  assert.equal(enc.state, 'closed');
});

test('la visionneuse réordonne les lots puis étale leur affichage selon les horodatages', async () => {
  const p = page();
  assert.match(index, /<canvas id="viewer-image"/);
  p.message('viewStart', { session: 11, name: 'Joueur', preset: 'haute' });
  p.paquet(1, [0, 33, 67], true);
  p.paquet(3, [200, 233, 267]);
  p.paquet(2, [100, 133, 167]);
  p.paquet(2, [100, 133, 167]);
  const enc = p.decoders[0];
  assert.equal(enc?.config.codec, 'vp8');
  assert.ok(enc.config.optimizeForLatency);
  assert.equal(p.drawn.length, 0);
  await p.tick(1);
  assert.ok(p.drawn.length <= 1, 'au plus une image par rafraîchissement');
  for (let t = 5; t <= 500; t += 5) await p.tick(t);
  assert.deepEqual(p.drawn, [0, 33000, 67000, 100000, 133000, 167000, 200000, 233000, 267000]);
  assert.equal(p.closed.length, 9);
  assert.match(p.nodes['info-player'].textContent, /Vie 77/);
  p.message('viewStop');
  assert.equal(enc.state, 'closed');
  assert.equal(p.handles.size, 0);
  assert.equal(p.intervals.size, 0);
  enc.cb.output(new p.ctx.VideoFrame(null, { timestamp: 600000 }));
  p.paquet(4, [301], true);
  await p.tick(600);
  assert.equal(p.closed.length, 10, 'image résiduelle libérée');
  assert.equal(p.drawn.length, 9, 'aucun rendu après fermeture');
});

test('perte de lot, changement de préréglage ou erreur du décodeur : reprise sur image clé', async () => {
  const p = page();
  p.message('viewStart', { session: 11, name: 'Joueur', preset: 'haute' });
  p.paquet(1, [0], true);
  p.paquet(3, [67]);
  p.paquet(4, [100], true);
  p.paquet(2, [33]);
  for (let t = 0; t <= 350; t += 10) await p.tick(t);
  assert.ok(p.drawn.includes(100000));
  assert.ok(!p.drawn.includes(67000));
  const old = p.decoders.at(-1);
  p.paquet(1, [5], true, 2);
  p.paquet(5, [134], true);
  assert.equal(old.state, 'closed');
  p.decoders.at(-1).cb.error(new Error('décodage interrompu'));
  p.paquet(2, [38], false, 2);
  p.paquet(3, [71], true, 2);
  for (let t = 350; t <= 700; t += 10) await p.tick(t);
  assert.equal(p.drawn.at(-1), 71000);
  assert.ok(!p.drawn.includes(134000));
  assert.ok(!p.drawn.includes(38000));
  p.hide();
  assert.equal(p.handles.size, 0);
  assert.equal(p.intervals.size, 0);
  assert.equal(p.decoders.at(-1).state, 'closed');
});

test('un premier lot très lent ne condamne pas les images suivantes à rester dans le futur', async () => {
  const p = page();
  p.message('viewStart', { session: 11, name: 'Joueur', preset: 'haute' });
  await p.tick(1280);
  p.paquet(1, [0, 189, 214], true);
  await p.tick(1410);
  await p.tick(1505);
  p.paquet(2, [664, 948, 1081]);
  p.paquet(3, [1147, 1198, 1231]);
  for (let t = 1510; t < 5500; t += 10) {
    await p.tick(t);
    if (t % 100 === 0) p.paquet(4 + (t - 1600) / 100, [t - 250, t - 217, t - 183]);
  }
  assert.ok(p.drawn.length >= 100, 'la lecture reprend à 30 i/s une fois le retard résorbé');
  assert.ok(p.drawn.at(-1) > 4900000);
  assert.ok(p.drawn.every((ts, i) => !i || ts > p.drawn[i - 1]));
  p.hide();
  assert.equal(p.closed.length, 9 + 3 * 39, 'aucune image décodée orpheline');
});

test('la reprise sur clé garde les lots suivants arrivés avant la clé', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  p.paquet(1, [0], true);
  p.paquet(5, [400, 433, 467]);
  p.paquet(4, [300, 333, 367], true);
  p.paquet(6, [500]);
  for (let t = 0; t <= 500; t += 10) await p.tick(t);
  assert.deepEqual(p.drawn, [300000, 333000, 367000, 400000, 433000, 467000, 500000]);
});

test('un accord tardif ne remet pas à l’envoi le lot déjà périmé', async () => {
  const p = page();
  let resolve;
  p.reply(new Promise(r => { resolve = r; }));
  p.start();
  for (let t = 0; t <= 1000; t += 34) await p.tick(t);
  p.reply({ ok: true });
  resolve({ ok: true });
  for (let t = 1100; t < 1230; t += 34) await p.tick(t);
  assert.equal(p.uploads.length, 2);
  assert.ok(p.uploads[1].frames[0].ts >= 1100);
  assert.equal(p.uploads[1].frames[0].key, true);
});

test('un en-tête VP8 incohérent ou démesuré ne parvient jamais au décodeur', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  let seq = 0;
  function lot(data, key = true) {
    p.message('frame', { session: 11, revision: 1, seq: ++seq, preset: 'haute', frames: [{ ts: seq * 33, key, data }] });
  }
  for (const data of [vp8(0), vp8(1281), vp8(640, 0), vp8(1280, 4097), 'AAAA', 'EQAA', 'AAAAAAAAAAUQAg==']) {
    lot(data);
  }
  lot(vp8());
  lot(vp8(15000, 15000), false);
  lot('EQAA', false);
  lot(vp8(640, 360));
  for (let t = 0; t <= 500; t += 10) await p.tick(t);
  const recues = p.decoders.flatMap(d => d.decoded.map(f => f.timestamp));
  assert.deepEqual(recues, [8 * 33000, 11 * 33000]);
  assert.equal(p.drawn.at(-1), 11 * 33000);
  assert.equal(p.nodes['viewer-image'].width, 1280);
  assert.equal(p.nodes['viewer-image'].height, 720);
});

test('une clé trop grosse réduit la résolution puis la rétablit après plusieurs clés légères', async () => {
  const p = page();
  p.start();
  p.encoders[0].output(0, true, 238310);
  assert.equal(p.encoders.at(-1).config.width, 960);
  p.encoders.at(-1).output(16000, true, 130495);
  assert.equal(p.encoders.at(-1).config.width, 640);
  for (let i = 1; i < 600; i++) await p.tick(i * 1000 / 60);
  assert.equal(p.uploads[0].w, 640);
  assert.equal(p.uploads[0].h, 360);
  assert.ok(p.uploads[0].frames[0].key);
  assert.equal(p.uploads.at(-1).w, 1280);
  assert.equal(p.uploads.at(-1).h, 720);
  assert.ok(p.uploads.every(l => l.frames.reduce((n, f) => n + f.data.length, 0) <= maxChars));
  const reprise = p.uploads.find(l => l.w === 1280);
  assert.ok(reprise.frames[0].key);
  assert.ok(reprise.frames[0].ts >= 4000 && reprise.frames[0].ts < 4200, 'remonter après quatre clés légères');
  assert.equal(p.encoders.length, 4, 'aucune réinitialisation périodique une fois la largeur rétablie');
  assert.deepEqual(p.errors, []);
});

test('direct à 30 i/s avec retards et inversions mesurés en jeu, sans trou à chaque clé', async () => {
  const p = page();
  p.message('viewStart', { session: 11, preset: 'haute' });
  // Temps d'arrivée relatifs des 50 premiers lots du test Windows.
  const arrivees = [
    208, 276, 386, 493, 548, 790, 774, 882, 1049, 1109,
    1648, 1330, 1441, 1442, 1622, 1859, 1779, 1885, 2009, 2259,
    2300, 2284, 2399, 2451, 2612, 2681, 2772, 2884, 2989, 3046,
    3282, 3316, 3377, 3487, 3603, 3707, 4169, 3979, 3977, 4091,
    4197, 4388, 4422, 4475, 4580, 4703, 4765, 4877, 5079, 5076,
  ].map((t, i) => ({ t, i })).sort((a, b) => a.t - b.t);
  let position = 0, dernier = 0, pause = 0;
  for (let t = 0; t <= 5800; t += 10) {
    const n = p.drawn.length;
    await p.tick(t);
    if (p.drawn.length > n) {
      assert.ok(t - p.drawn.at(-1) / 1000 < 850, 'latence bornée');
      if (dernier) pause = Math.max(pause, t - dernier);
      dernier = t;
    }
    while (position < arrivees.length && arrivees[position].t <= t) {
      const i = arrivees[position++].i, ts = i * 100;
      p.paquet(i + 1, [ts, ts + 33, ts + 67], i % 10 === 0);
    }
  }
  assert.ok(p.drawn.length >= 140, 'au moins 28 images/s sur les cinq secondes, obtenu ' + p.drawn.length / 5);
  assert.ok(pause < 350, 'pas de pause longue, maximum observé ' + pause);
  assert.ok(p.drawn.every((x, i) => i === 0 || p.drawn[i - 1] < x));
  p.hide();
  assert.equal(p.handles.size, 0);
});

test('un témoin de texture de 1 px par capture, libéré avec le contexte au changement de qualité', async () => {
  const p = page();
  p.start();
  for (const t of [0, 12, 34, 69]) await p.tick(t);
  assert.equal(p.targets.length, 1);
  assert.equal(p.targets[0].width * p.targets[0].height, 1);
  assert.deepEqual({ ...p.targets[0].opts }, { depthBuffer: false, stencilBuffer: false });
  assert.equal(p.materials[0].transparent, true, 'le témoin décroît pendant les coupures brèves');
  assert.equal(p.materials[1].uniforms.precedent.value, p.targets[0].texture);
  assert.equal(p.materials[0].uniforms.tDiffuse.value.needsUpdate, true);
  assert.deepEqual(p.marks, Array(3).fill(p.targets[0]));
  assert.equal(p.renderers[0].autoClear, false);
  assert.deepEqual({ ...p.renderers[0].options }, { antialias: false, alpha: false, preserveDrawingBuffer: true });
  assert.equal(p.renderers[0].target, null);
  p.start(2);
  assert.equal(p.targets[0].closed, true);
  assert.equal(p.renderers[0].lost, true);
  await p.tick(80);
  assert.equal(p.marks.at(-1), p.targets[1]);
  p.hide();
  assert.ok(p.targets.every(t => t.closed));
  assert.ok(p.renderers.every(r => r.lost));
  assert.equal(p.freed(), 10, 'texture, deux matériaux, géométrie et moteur libérés sur les deux captures');
});

test('une grosse clé dépassée par neuf lots reste utilisable quand le décodeur répond en différé', async () => {
  const p = page();
  const attentes = [];
  p.ctx.VideoDecoder = class extends p.ctx.VideoDecoder {
    decode(chunk) {
      this.decoded.push(chunk);
      attentes.push(() => this.cb.output(new p.ctx.VideoFrame(null, chunk)));
    }
  };
  p.message('viewStart', { session: 11 });
  // Cas observé en jeu. La clé 72 arrive 37 ms après le lot 81.
  for (let seq = 2; seq <= 10; seq++) {
    await p.tick(seq * 100);
    const base = (seq - 1) * 100;
    p.paquet(seq, [base, base + 33, base + 67]);
  }
  await p.tick(1037);
  p.paquet(1, [0, 33, 67], true);
  for (const livrer of attentes) livrer();
  for (let t = 1040; t < 1800; t += 10) await p.tick(t);
  assert.equal(p.drawn.at(-1), 967000, 'la lecture reprend avec le dernier lot disponible');
  assert.equal(p.closed.length, 30, 'toutes les sorties ont été libérées');
  assert.ok(p.drawn.length >= 10);
});

test('un lot déjà volumineux peut partir sans attendre les deux images suivantes', async () => {
  const p = page();
  p.start();
  p.encoders[0].output(0, true, 28000);
  await p.tick(1);
  assert.equal(p.uploads.length, 1);
  assert.equal(p.uploads[0].frames.length, 1);
  assert.equal(p.uploads[0].frames[0].key, true);
  assert.equal(atob(p.uploads[0].frames[0].data).length, 28000);
  p.hide();
});

test('un ajustement du débit conserve le codec, la résolution et la session', async () => {
  const p = page();
  p.start();
  p.reply({ ok: true, bitrate: 1600000 });
  for (const t of [0, 34, 67, 100, 134, 167]) await p.tick(t);
  assert.equal(p.encoders.length, 1);
  assert.equal(p.encoders[0].config.bitrate, 1600000);
  assert.equal(p.encoders[0].config.width, 1280);
  assert.equal(p.encoders[0].config.framerate, 30);
  assert.equal(p.uploads.length, 2);
  assert.equal(p.uploads[1].session, p.uploads[0].session);
  assert.equal(p.uploads[1].revision, p.uploads[0].revision);
  p.hide();
});

test('le bandeau compte les images présentées, se vide à la fermeture et suit la nouvelle cible', async () => {
  const p = page();
  const vue = p.nodes.viewer;
  const stats = () => { for (const fn of p.intervals.values()) fn(); };
  p.message('viewStart', { session: 11, name: 'Camille', preset: 'moyenne' });
  assert.equal(vue.hidden, false);
  assert.equal(p.nodes['viewer-title'].textContent, 'ÉCRAN DE Camille');
  assert.match(p.nodes['viewer-hint'].textContent, /ÉCHAP/);
  const ligne = p.nodes['info-stream'];
  assert.match(ligne.textContent, /Flux : 0\.0 i\/s .*— × — .*Préréglage : moyenne .*Poids : — Ko .*Débit : 0\.0 Ko\/s .*Écart : —/);
  const meta = { hp: 82, armour: 41, weapon: 'Carabine', ammo: 84, clip: 10, vehicle: true, speed: 73.8,
    mode: 'redzone', w: 1280, h: 720 };
  const binaire = Buffer.alloc(1024);
  Buffer.from(vp8(), 'base64').copy(binaire);
  const data = binaire.toString('base64');
  function envoi(seq, ts, champs) {
    p.message('frame', { session: 11, revision: 1, seq, preset: 'ultra', meta: champs,
      frames: [{ ts, key: true, data }] });
  }
  envoi(1, 0, meta);
  envoi(2, 40, { ...meta, weapon: '', vehicle: false, mode: 'attack' });
  envoi(3, 80, { ...meta, mode: 'lobby', weapon: 'x'.repeat(65) });
  await p.tick(209);
  assert.equal(p.drawn.length, 0);
  await p.tick(210);
  stats();
  assert.equal(p.nodes['info-player'].textContent,
    'Joueur : Vie 82 | Kevlar 41 | Arme Carabine (10 / 84) | Mode : Redzone | Véhicule 74 km/h');
  assert.match(ligne.textContent, /0\.5 i\/s .*Écart : —/);
  await p.tick(250);
  assert.match(p.nodes['info-player'].textContent, /Mains nues .*Mode : Attaque .*À pied/);
  await p.tick(290);
  assert.match(p.nodes['info-player'].textContent, /Arme x{32} .*Mode : Lobby/);
  await p.tick(500);
  stats();
  assert.equal(p.nodes['viewer-fps'].textContent, '1.5 i/s');
  assert.equal(ligne.textContent,
    'Flux : 1.5 i/s | 1280 × 720 | Préréglage : ultra | Poids : 1.0 Ko | Débit : 6.0 Ko/s | Écart : 40 ms');
  await p.tick(2210);
  stats();
  assert.equal(p.nodes['viewer-fps'].textContent, '1.5 i/s');
  await p.tick(2211);
  stats();
  assert.equal(p.nodes['viewer-fps'].textContent, '1.0 i/s');
  envoi(4, 2001, null);
  await p.tick(2300);
  assert.equal(p.nodes['info-player'].textContent, '');
  const premier = p.decoders[0];
  p.message('viewStart', { session: 21, name: 'Autre', preset: 'basse' });
  assert.equal(premier.state, 'closed');
  assert.equal(p.intervals.size, 1);
  p.paquet(1, [0], true);
  assert.equal(p.decoders.length, 1, 'l’ancienne session ne recrée pas le décodeur');
  p.message('viewStop');
  assert.equal(vue.hidden, true);
  for (const id of ['viewer-title', 'viewer-hint', 'info-stream', 'info-player']) {
    assert.equal(p.nodes[id].textContent, '');
  }
  assert.equal(p.nodes['viewer-fps'].textContent, '0 i/s');
  assert.equal(p.intervals.size, 0);
});

test('la page libère tout si le codec devient indisponible ou si la connexion NUI échoue', async () => {
  const p = page();
  p.start();
  p.ctx.fetch = () => Promise.reject(new Error('indisponible'));
  for (const t of [0, 34, 67]) await p.tick(t);
  assert.equal(p.errors.length, 1);
  p.ctx.fetch = () => { throw new Error('inaccessible'); };
  for (const t of [100, 134, 167]) await p.tick(t);
  const enc = p.encoders[0];
  enc.cb.error(new Error('codec fermé'));
  enc.cb.error(new Error('rappel retardé'));
  assert.equal(enc.state, 'closed');
  assert.equal(p.errors.length, 2);
  assert.equal(p.targets[0].closed, true);
  assert.equal(p.handles.size, 0);
  p.hide();
  assert.equal(p.freed(), 5);
  const absent = page();
  absent.ctx.VideoEncoder = undefined;
  absent.start();
  assert.equal(absent.errors.length, 1);
  assert.equal(absent.targets[0].closed, true);
  assert.equal(absent.renderers[0].lost, true);
  assert.equal(absent.handles.size, 0);
});

test('les lots restent bornés lors de sorties asynchrones et le débit proposé respecte le plafond', async () => {
  const p = page();
  p.start();
  let resolve;
  p.reply(new Promise(r => { resolve = r; }));
  const enc = p.encoders[0];
  enc.encodeQueueSize = 3;
  enc.output(0, false);
  enc.output(1000, true, 24576); // exactement 32768 caractères
  assert.equal(p.uploads.length, 1);
  assert.equal(p.uploads[0].frames.length, 1, 'aucun delta avant la clé');
  for (const ts of [2000, 3000, 4000]) enc.output(ts, false);
  p.reply({ ok: true, bitrate: 3000000 });
  resolve({ ok: true, bitrate: 0 });
  await p.tick(5);
  assert.equal(p.uploads.length, 2, 'le lot prêt repart à la réponse');
  assert.equal(enc.config.bitrate, 2000000);
  assert.equal(p.uploads[1].frames.length, 3);
  assert.equal(p.uploads[1].frames[0].ts, 2);
  enc.output(7000, false, 130495);
  enc.output(8000, false);
  enc.output(9000, true, 130494); // exactement 173992 caractères
  assert.equal(p.uploads.at(-1).frames[0].ts, 9);
  assert.equal(p.uploads.at(-1).frames[0].data.length, maxChars);
  assert.equal(p.encoders.length, 1);
  p.hide();
  await p.tick(40);
  assert.equal(p.uploads.length, 3);
});

test('un gel de capture ne mélange pas deux secondes de vieilles images avec le nouveau rendu', async () => {
  const p = page();
  p.start();
  for (const t of [0, 34, 2000, 2034, 2067]) await p.tick(t);
  assert.equal(p.uploads.length, 1);
  assert.deepEqual(p.uploads[0].frames.map(f => f.ts), [2000, 2034, 2067]);
  assert.equal(p.uploads[0].frames[0].key, true);
  p.hide();
});

test('la sortie tardive du codec ne relance pas une clé déjà périmée', async () => {
  const p = page();
  p.start();
  const enc = p.encoders[0];
  enc.encodeQueueSize = 3;
  await p.tick(320);
  enc.output(0, true, 28000);
  enc.output(319000, false, 28000);
  assert.equal(p.uploads.length, 0);
  enc.encodeQueueSize = 0;
  for (const t of [340, 374, 407]) await p.tick(t);
  assert.equal(p.uploads.length, 1);
  assert.equal(p.uploads[0].frames[0].ts, 340);
  assert.equal(p.uploads[0].frames[0].key, true);
  p.hide();
});

test('une image de 110000 octets reste dans la fenêtre binaire en pleine résolution', async () => {
  const p = page();
  p.start();
  p.encoders[0].output(0, true, 110000);
  assert.equal(p.encoders.length, 1);
  assert.equal(p.uploads.length, 1);
  assert.equal(p.uploads[0].w, 1280);
  assert.equal(atob(p.uploads[0].frames[0].data).length, 110000);
  p.hide();
});

test('un gros delta tardif ne peut pas suivre une clé périmée entre deux rafraîchissements', async () => {
  const p = page();
  p.start();
  const enc = p.encoders[0];
  enc.output(0, true, 20000);
  p.ctx.performance.now = () => 321;
  enc.output(319000, false, 120000);
  assert.equal(p.uploads.length, 0, 'aucun delta isolé sans clé de référence');
  enc.output(321000, true, 30000);
  assert.equal(p.uploads.length, 1);
  assert.equal(p.uploads[0].frames[0].key, true);
  assert.equal(p.uploads[0].frames[0].ts, 321);
  p.hide();
});

test('la perte d’une image invalide ne doit pas bloquer le prochain décodage', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  function soumettre(seq, data, key = true) {
    p.message('frame', { session: 11, revision: 1, seq, frames: [{ ts: seq, key, data }] });
  }
  for (const i of [3, 4, 5]) {
    const modifie = Buffer.from(vp8(), 'base64');
    modifie[i] ^= 1;
    soumettre(i - 2, modifie.toString('base64'));
  }
  soumettre(4, '%%%');
  assert.equal(p.errors.length, 1);
  assert.equal(p.decoders.length, 0);
  soumettre(5, vp8(1280, 4096));
  soumettre(6, 'EQ==', false);
  assert.equal(p.decoders[0].decoded.length, 1);
  assert.equal(p.decoders[0].state, 'closed');
  soumettre(7, vp8());
  p.decoders[0].cb.error(new Error('ancien décodeur'));
  await p.tick(220);
  assert.deepEqual(p.drawn, [7000]);
  assert.equal(p.errors.length, 1);
  p.hide();
});

test('les files du lecteur sont bornées si le rendu ou le codec se bloque', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  for (let n = 1; n <= 21; n++) p.paquet(n, [n], n === 1);
  assert.deepEqual(p.closed, [1000], 'libérer la plus ancienne dès la 21e image');
  assert.equal(p.handles.size, 1);
  await p.tick(230);
  assert.deepEqual(p.drawn, [21000], 'après un gel, ne présenter que la plus récente');
  assert.equal(p.closed.length, 21);
  assert.equal(p.handles.size, 0);
  p.hide();

  const lent = page();
  lent.ctx.VideoDecoder = class extends lent.ctx.VideoDecoder {
    decode(chunk) { this.decoded.push(chunk); }
  };
  lent.message('viewStart', { session: 11 });
  for (let i = 1; i <= 40; i++) lent.paquet(i, [i], i === 1);
  const premier = lent.decoders[0];
  assert.equal(premier.decoded.length, 39);
  assert.equal(premier.state, 'closed');
  lent.paquet(41, [41], true);
  assert.equal(lent.decoders.length, 2);
  const enRetard = new lent.ctx.VideoFrame(null, { timestamp: 41000 });
  premier.cb.output(enRetard);
  assert.equal(enRetard.closed, true);
  assert.equal(lent.handles.size, 0);
  lent.hide();
});

test('deux sorties trop volumineuses se suivent sans dépassement de la fenêtre', async () => {
  const p = page();
  p.start();
  const enc = p.encoders[0];
  enc.encodeQueueSize = 3;
  enc.output(0, true, 20000);
  enc.output(33000, false, 120000);
  assert.equal(p.uploads.length, 1);
  assert.equal(p.uploads[0].frames.length, 1);
  await p.tick(70);
  assert.equal(p.uploads.length, 2);
  assert.equal(p.uploads[1].frames[0].ts, 33);
  for (const lot of p.uploads) assert.ok(lot.frames.reduce((n, f) => n + f.data.length, 0) <= maxChars);
  assert.equal(p.renders(), 0, 'file du codec à sa limite');
  p.hide();
});

test('si un lot est bloqué, le débordement abandonne aussi les deltas qui en dépendent', async () => {
  const p = page();
  let resolve;
  p.reply(new Promise(r => { resolve = r; }));
  p.start();
  const enc = p.encoders[0];
  enc.encodeQueueSize = 3;
  enc.output(0, true, 30000);
  for (let i = 1; i < 6; i++) enc.output(i * 33000, false);
  resolve({ ok: true });
  await p.tick(200);
  assert.equal(p.uploads.length, 1);
  p.reply({ ok: true });
  enc.encodeQueueSize = 0;
  for (const t of [210, 244, 277]) await p.tick(t);
  assert.equal(p.uploads[1].frames[0].ts, 210);
  assert.equal(p.uploads[1].frames[0].key, true);
  p.hide();
});

test('la page utilise son nom NUI et reste utilisable après un message illisible', async () => {
  for (const nom of [undefined, '', false, 'gf_screen_test']) {
    const p = page(nom);
    assert.deepEqual(p.requetes, ['https://' + (nom || 'gf_screen') + '/ready']);
    p.message('viewStart', { session: 11 });
    p.message('frame', { session: 11, revision: 1, seq: 1 });
    assert.equal(p.errors.length, 1);
    p.message('frame', { session: 11, revision: 2, seq: 1, preset: 'basse',
      frames: [{ ts: 0, key: true, data: vp8() }], meta: { mode: 'autre' } });
    await p.tick(215);
    assert.deepEqual(p.drawn, [0]);
    assert.match(p.nodes['info-player'].textContent, /Mode : autre/);
    p.hide();
  }
});

test('Basse envoie deux images par lot et ferme le codec obsolète au changement de taille', async () => {
  const p = page();
  p.start(1, 15, 640);
  await p.tick(0);
  await p.tick(67);
  assert.equal(p.uploads.length, 1);
  assert.equal(p.uploads[0].frames.length, 2);
  const old = p.encoders[0];
  old.output(68000, true, maxOctets);
  const courant = p.encoders[1];
  assert.equal(old.state, 'closed');
  assert.equal(courant.config.width, 320);
  assert.equal(p.renderers[0].domElement.width, 320);
  assert.equal(p.renderers[0].domElement.height, 180);
  old.output(69000, true, 28000);
  old.cb.error(new Error('sortie obsolète'));
  courant.output(70000, true, maxOctets);
  assert.equal(p.encoders.length, 2, 'ne jamais descendre sous 320 px');
  assert.equal(p.errors.length, 0);
  assert.equal(p.uploads.length, 1);
  await p.tick(134);
  await p.tick(200);
  assert.equal(p.uploads[1].w, 320);
  assert.equal(p.uploads[1].frames[0].key, true);
  p.hide();
});

test('la fermeture invalide une réponse de débit en vol et le dernier rendu planifié', async () => {
  const p = page();
  let resolve;
  p.reply(new Promise(r => { resolve = r; }));
  p.start();
  const ancien = p.encoders[0];
  ancien.output(0, true, 25000);
  const rappel = p.handles.values().next().value;
  p.hide();
  resolve({ ok: true, bitrate: 1200000 });
  ancien.output(1000, true, maxOctets);
  assert.equal(p.encoders.length, 1, 'une clé retardée ne peut pas réactiver le codec');
  rappel();
  await p.tick(500);
  assert.equal(ancien.config.bitrate, 2000000);
  assert.equal(p.handles.size, 0);
  assert.equal(p.renders(), 0);
  assert.equal(p.errors.length, 0);
});

test('les doubles livraisons et les trous prolongés ne font pas rejouer le passé', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  p.paquet(1, [0], true);
  p.paquet(3, [67]);
  // Une copie tardive différente ne doit pas remplacer le premier envoi.
  p.paquet(3, [9000], true);
  p.paquet(2, [33]);
  assert.deepEqual(p.decoders[0].decoded.map(f => f.timestamp), [0, 33000, 67000]);
  assert.equal(p.decoders.length, 1);
  for (let seq = 5; seq <= 16; seq++) p.paquet(seq, [seq * 33]);
  assert.notEqual(p.decoders[0].state, 'closed');
  p.paquet(17, [17 * 33]);
  assert.equal(p.decoders[0].state, 'closed');
  assert.equal(p.handles.size, 0);
  p.paquet(4, [132], true);
  p.paquet(18, [600, 633], true);
  await p.tick(243);
  assert.deepEqual(p.drawn, [633000], 'à l’échéance exacte, seule la nouvelle image est présentée');
  p.hide();
});

test('les dates de retour et les bornes de débit restent valides sur plusieurs changements', async () => {
  const p = page();
  p.start();
  const enc = p.encoders[0];
  enc.encodeQueueSize = 3;
  const reglages = [];
  enc.configure = options => { reglages.push(options.bitrate); };
  for (const [i, bitrate] of [1800000, 1800000, 2000000, 0, -1, 2000001].entries()) {
    p.reply({ ok: true, bitrate });
    enc.output(i * 50000, true, 30000);
    await p.tick(i * 50 + 10);
  }
  assert.deepEqual(reglages, [1800000, 2000000]);
  p.hide();
});

test('une nouvelle clé lourde interrompt la remontée en résolution', async () => {
  const p = page();
  p.start();
  p.encoders[0].output(0, true, maxOctets);
  const enc = p.encoders[1];
  for (const t of [0, 1000, 2000]) await p.tick(t);
  enc.output(2001000, true, 35000);
  for (const t of [3000, 4000, 5000, 6000]) await p.tick(t);
  assert.equal(p.encoders.at(-1).config.width, 960);
  await p.tick(7000);
  assert.equal(p.encoders.at(-1).config.width, 1280);
  p.hide();
});

test('la fermeture d’un lecteur en attente invalide ses lots même si la référence subsiste', () => {
  const p = page();
  const lecteur = p.ctx.GFScreenLecteur.creer(p.nodes['viewer-image'], 11, () => assert.fail('vue fermée'));
  const lot = { session: 11, revision: 1, seq: 1, frames: [{ ts: 0, key: true, data: vp8() }] };
  lecteur.recevoir(lot);
  assert.equal(p.handles.size, 1);
  lecteur.fermer();
  assert.equal(p.handles.size, 0);
  lecteur.recevoir({ ...lot, seq: 2 });
  assert.equal(p.decoders.length, 1);
  assert.equal(p.handles.size, 0);
});

test('Quitter est cliquable avant la première image et ne ferme que la vue concernée', async () => {
  const p = page();
  assert.match(index, /<button[^>]*id="viewer-quit"[^>]*>\s*Quitter\s*<\/button>/i);
  const css = fs.readFileSync(path.join(dossier, 'style.css'), 'utf8');
  assert.match(css, /#viewer-quit\s*\{[^}]*pointer-events:\s*auto/);
  const btn = p.nodes['viewer-quit'];
  btn.click();
  assert.equal(p.commandes.length, 0);
  p.start();
  p.message('viewStart', { session: 11, preset: 'haute', name: 'Essai' });
  let finir;
  p.reply(new Promise(r => { finir = r; }));
  btn.click();
  btn.click();
  assert.deepEqual(p.commandes, [{ url: 'https://gf_screen/quitter', body: { session: 11 } }]);
  assert.equal(p.nodes.viewer.hidden, false, 'la réponse du client commande la fermeture');
  p.message('viewStop', { session: 11 });
  assert.equal(p.nodes.viewer.hidden, true);
  assert.equal(p.intervals.size, 0);
  assert.notEqual(p.encoders[0].state, 'closed', 'sa propre capture est indépendante');
  p.message('viewStart', { session: 12, preset: 'ultra', name: 'Nouvelle cible' });
  finir({ ok: true });
  await p.tick(5);
  p.message('viewStop', { session: 11 });
  assert.equal(p.nodes.viewer.hidden, false, 'fermeture tardive ignorée');
  p.reply({ ok: false });
  btn.click();
  await p.tick(10);
  assert.equal(btn.disabled, false, 'un refus permet de réessayer');
  btn.click();
  assert.equal(p.commandes.length, 3);
  assert.equal(p.commandes.at(-1).body.session, 12);
  p.hide();
  btn.click();
  assert.equal(p.commandes.length, 3);
});

test('Échap dans la visionneuse a le même effet que le bouton et ne se répète pas', async () => {
  const p = page();
  const btn = p.nodes['viewer-quit'];
  let consommes = 0;
  const echap = { code: 'Escape', key: 'Escape', preventDefault() { consommes++; } };
  p.emit('keydown', echap);
  p.message('viewStart', { session: 11, preset: 'haute', name: 'Essai' });
  assert.match(p.nodes['viewer-hint'].textContent, /ÉCHAP.*F10/);
  p.emit('keydown', { ...echap, repeat: true });
  assert.equal(p.commandes.length, 0);
  p.emit('keydown', echap);
  assert.equal(consommes, 1, 'seul le premier appui dans la vue est consommé');
  assert.equal(p.commandes.length, 0, 'garder le focus tant que la touche est enfoncée');
  p.emit('keyup', echap);
  assert.equal(p.commandes.length, 1, 'arrêt au relâchement avant tout clic');
  btn.click();
  await p.tick(5);
  p.message('viewStop', { session: 11 });
  p.emit('keydown', echap);
  assert.equal(consommes, 1, 'le menu reprend Échap après la fermeture');
  assert.deepEqual(p.commandes, [{ url: 'https://gf_screen/quitter', body: { session: 11 } }]);
});

test('relâcher Échap ne referme pas la nouvelle vue après la fermeture par le menu', () => {
  const p = page();
  const echap = { code: 'Escape', preventDefault() {} };
  p.message('viewStart', { session: 11 });
  p.emit('keydown', echap);
  p.message('viewStop', { session: 11 });
  p.message('viewStart', { session: 12 });
  p.emit('keyup', echap);
  assert.equal(p.commandes.length, 0, 'le menu a déjà traité cet appui');
  assert.equal(p.nodes.viewer.hidden, false);
  p.hide();
});

test('la souris de la visionneuse laisse F10 réouvrir le panneau de qualité', () => {
  const p = page();
  const f10 = { code: 'F10', key: 'F10', preventDefault() {} };
  p.emit('keydown', f10);
  p.message('viewStart', { session: 11, name: 'Joueur' });
  p.emit('keydown', { key: 'z', code: 'KeyZ' });
  p.emit('keydown', { ...f10, repeat: true });
  p.emit('keydown', f10);
  p.message('viewStop', { session: 11 });
  p.emit('keydown', f10);
  assert.deepEqual(p.commandes, [{ url: 'https://gf_screen/panneau', body: { session: 11 } }]);
});

test('une clé arrivée en avance conserve les images et le lot en retard encore lisibles', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  p.paquet(1, [0, 33, 67], true);
  await p.tick(100);
  p.paquet(2, [100, 133, 167]);
  await p.tick(210);
  await p.tick(240);
  p.paquet(4, [300, 333, 367], true);
  for (let t = 245; t <= 650; t += 5) {
    await p.tick(t);
    if (t === 300) p.paquet(3, [200, 233, 267]);
  }
  assert.deepEqual(p.drawn, [0, 33, 67, 100, 133, 167, 200, 233, 267, 300, 333, 367].map(x => x * 1000));
  assert.equal(p.decoders.length, 1, 'aucune réinitialisation pour une simple inversion');
  assert.equal(p.closed.length, 12);
  p.hide();
});

test('en pleine lecture, une perte ne rajoute pas les 210 ms du démarrage à chaque reprise', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  p.paquet(1, [0, 33, 67], true);
  await p.tick(100);
  p.paquet(2, [100, 133, 167]);
  for (let t = 210; t <= 650; t += 5) {
    await p.tick(t);
    if (t === 240) p.paquet(4, [300, 333, 367], true);
    if (t === 410) {
      assert.ok(p.drawn.includes(300000), 'reprise sur la clé dès que les images disponibles sont épuisées');
      p.paquet(3, [200, 233, 267]);
    }
  }
  assert.deepEqual(p.drawn, [0, 33, 67, 100, 133, 167, 300, 333, 367].map(x => x * 1000));
  assert.equal(p.handles.size, 0);
  p.hide();
});

test('le lecteur garde une marge après une clé retardée sans dérive du direct', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  const instants = [];
  for (let t = 0; t <= 12600; t += 10) {
    const avant = p.drawn.length;
    await p.tick(t);
    if (p.drawn.length > avant) {
      instants.push(t);
      assert.ok(t - p.drawn.at(-1) / 1000 < 710, 'retard borné même après plusieurs pointes');
    }
    for (const delai of [180, 550]) {
      const ms = t - delai;
      if (ms < 0 || ms >= 12000 || ms % 100 !== 0) continue;
      const cle = ms % 1000 === 0;
      if ((cle && ms > 0) === (delai === 550)) p.paquet(ms / 100 + 1, [ms, ms + 33, ms + 67], cle);
    }
  }
  const gels = instants.slice(1).filter((t, i) => t - instants[i] >= 100);
  assert.ok(gels.length <= 1, 'seule la première pointe est imprévisible, gels observés ' + gels);
  assert.equal(instants.length, 360, 'toutes les images arrivent à l’écran');
  p.hide();
});

test('le direct stable ne réexpédie pas une clé lourde chaque seconde', async () => {
  const p = page();
  p.start();
  for (let n = 0; n < 720; n++) await p.tick(n * 1000 / 60);
  const images = p.uploads.flatMap(l => l.frames);
  const cles = images.filter(f => f.key);
  assert.equal(images.length, 360, '30 images/s pendant douze secondes');
  assert.ok(cles.length <= 3, 'réduire les pics périodiques, clés observées ' + cles.length);
  assert.equal(cles[0].ts, 0);
  assert.ok(cles.length >= 2 && cles[1].ts <= 10100, 'une clé de secours reste périodique');
  p.hide();
});

test('une perte ou une erreur du décodeur réclame une clé pour la seule révision active', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  p.paquet(1, [0, 33, 67], true);
  p.paquet(3, [200, 233, 267]);
  p.paquet(4, [300, 333, 367]);
  assert.equal(p.commandes.length, 0, 'les images prêtes couvrent encore une inversion');
  for (let t = 210; t <= 300; t += 5) await p.tick(t);
  p.paquet(5, [400]);
  p.paquet(6, [500]);
  assert.deepEqual(p.commandes, [{ url: 'https://gf_screen/cle', body: { session: 11, revision: 1 } }]);
  p.paquet(7, [600, 633, 667], true);
  await p.tick(320);
  assert.ok(p.drawn.includes(600000), 'une clé demandée repart sans délai de démarrage');
  const ancien = p.decoders.at(-1);
  p.paquet(1, [3], true, 2);
  ancien.cb.error(new Error('obsolète'));
  assert.equal(p.commandes.length, 1, 'l’ancien codec ne demande rien');
  const courant = p.decoders.at(-1);
  courant.cb.error(new Error('interrompu'));
  assert.deepEqual(p.commandes.at(-1).body, { session: 11, revision: 2 });
  for (let i = 2; i < 10; i++) p.paquet(i, [i * 100], false, 2);
  assert.equal(p.commandes.length, 2, 'une seule demande par seconde et par révision');
  await p.tick(1321);
  p.paquet(10, [1000], false, 2);
  assert.equal(p.commandes.length, 3, 'relance après une demande perdue');
  p.hide();
  courant.cb.error(new Error('tardif'));
  p.paquet(12, [1200], false, 2);
  assert.equal(p.commandes.length, 3);
});

test('une nouvelle clé demandée par le relais repart au prochain rendu de la bonne capture', async () => {
  const p = page();
  p.start(2);
  for (let i = 0; i < 20; i++) await p.tick(i * 1000 / 60);
  p.message('cle', { session: 11, revision: 1 });
  p.message('cle', { session: 10, revision: 2 });
  for (let i = 20; i < 40; i++) await p.tick(i * 1000 / 60);
  p.message('cle', { session: 11, revision: 2 });
  for (let i = 40; i < 55; i++) await p.tick(i * 1000 / 60);
  const cles = p.uploads.flatMap(l => l.frames).filter(f => f.key);
  assert.deepEqual(cles.map(f => f.ts), [0, 667]);
  assert.equal(p.encoders.length, 1);
  assert.equal(p.encoders[0].config.bitrate, 2000000);
  p.message('captureStop');
  p.message('cle', { session: 11, revision: 2 });
  assert.equal(p.handles.size, 0);
  assert.deepEqual(p.errors, []);
});

test('en Ultra les trois deltas de 8 ko observés ne partent pas ensemble', async () => {
  const p = page();
  p.start();
  const enc = p.encoders[0];
  for (let i = 0; i < 7; i++) {
    enc.output(i * 33000, i === 0, i === 0 ? 51000 : 8192);
    await new Promise(resolve => setImmediate(resolve));
  }
  assert.deepEqual(p.uploads.map(l => l.frames.length), [1, 2, 2, 2]);
  assert.equal(p.uploads[0].frames[0].data.length, 68000, 'clé complète de 51 ko');
  assert.deepEqual(p.uploads.flatMap(l => l.frames).map(f => f.ts), [0, 33, 66, 99, 132, 165, 198]);
  p.hide();
});

test('Ultra accepte une première clé dépassée par treize petits lots', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  for (let seq = 2; seq <= 14; seq++) {
    const ts = (seq - 1) * 67;
    await p.tick(ts);
    p.paquet(seq, [ts, ts + 33]);
  }
  await p.tick(910);
  p.paquet(1, [0, 33], true);
  for (let t = 915; t < 1800; t += 5) await p.tick(t);
  assert.equal(p.drawn.at(-1), 904000, 'la clé reste exploitable après 26 images décalées');
  assert.equal(p.closed.length, 28);
  p.hide();
});

test('après une erreur du décodeur en pleine lecture, la clé suivante repart immédiatement', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  p.paquet(1, [0], true);
  await p.tick(210);
  p.decoders[0].cb.error(new Error('interruption'));
  p.paquet(2, [33], true);
  await p.tick(220);
  assert.deepEqual(p.drawn, [0, 33000]);
  p.hide();
});

test('les derniers deltas des lots ne grignotent pas la marge de lecture', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  // Haute à 60 i/s sur le poste, lot 93 retardé de 300 ms par rapport aux précédents.
  const suite = [
    [241, 35, 68, 101], [341, 134, 168, 201], [443, 234, 268, 301], [540, 334, 368, 401],
    [640, 434, 468, 501], [741, 534, 568, 601], [840, 635, 668, 702], [939, 734, 768, 801],
    [1038, 835, 868, 901], [1144, 934, 968, 1002], [1242, 1035, 1068, 1101],
    [1353, 1134, 1167, 1201], [1745, 1235, 1267, 1301], [1495, 1336, 1368],
    [1592, 1401, 1435, 1467], [1740, 1501, 1535, 1568], [1797, 1601, 1635, 1668],
  ];
  const instants = [];
  for (let t = 0; t <= 2300; t++) {
    const avant = p.drawn.length;
    await p.tick(t);
    if (p.drawn.length > avant) instants.push(t);
    suite.forEach(([arrivee, ...ts], i) => {
      if (arrivee === t) p.paquet(i + 1, ts, i === 0);
    });
  }
  assert.equal(instants.length, 50);
  assert.ok(instants.slice(1).every((t, i) => t - instants[i] < 180), 'pause malgré des images en réserve');
  assert.equal(p.drawn.at(-1), 1668000);
  p.hide();
});

test('une perte au milieu du flux est signalée avant de vider la dernière image prête', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  p.paquet(1, [0, 33, 67], true);
  await p.tick(100);
  p.paquet(2, [100, 133, 167]);
  for (let t = 210; t <= 300; t += 5) await p.tick(t);
  p.paquet(4, [300, 333, 367]);
  assert.equal(p.commandes.length, 0, 'une inversion unique ne force pas de nouvelle clé');
  await p.tick(330);
  p.paquet(5, [400, 433, 467]);
  assert.equal(p.commandes.length, 1, 'anticiper le manque derrière deux lots de deltas');
  p.paquet(3, [200, 233, 267]);
  await p.tick(345);
  assert.equal(p.decoders.length, 1, 'un rattrapage reste possible');
  assert.equal(p.drawn.at(-1), 133000);
  p.hide();
});

test('une seule inversion déclenche la reprise dès que la file active est vide', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  p.paquet(1, [0, 33, 67], true);
  await p.tick(210);
  await p.tick(245);
  p.paquet(3, [200, 233, 267]);
  assert.equal(p.commandes.length, 0, 'patienter tant que la dernière image est disponible');
  await p.tick(280);
  assert.deepEqual(p.commandes, [{ url: 'https://gf_screen/cle', body: { session: 11, revision: 1 } }]);
  p.paquet(2, [100, 133, 167]);
  for (let t = 285; t <= 480; t += 5) await p.tick(t);
  assert.deepEqual(p.drawn, [0, 33, 67, 100, 133, 167, 200, 233, 267].map(ms => ms * 1000));
  assert.equal(p.decoders.length, 1, 'le retardataire reste exploitable');
  await p.tick(1400);
  p.paquet(5, [400]);
  assert.equal(p.commandes.length, 2, 'le premier lot après un trou suffit si la file était déjà vide');
  p.hide();
});

test('une reprise reconstitue progressivement sa réserve avant un deuxième retard', async () => {
  const p = page();
  p.message('viewStart', { session: 11 });
  p.paquet(1, [0, 33, 67], true);
  const dessins = [];
  for (let t = 0; t <= 6000; t += 5) {
    const avant = p.drawn.length;
    await p.tick(t);
    if (p.drawn.length > avant) dessins.push(t);
    if (t >= 400 && t < 5400 && t % 100 === 0 && t !== 4600) {
      p.paquet(t / 100, [t - 200, t - 167, t - 133], t === 400);
    }
    if (t === 4750) p.paquet(46, [4400, 4433, 4467]);
  }
  assert.equal(dessins[3], 405, 'la première clé repart dès le prochain rendu');
  const ecarts = dessins.slice(4).map((t, i) => t - dessins[i + 3]);
  assert.ok(Math.max(...ecarts) <= 45, 'une pointe de 150 ms ne fige plus la reprise');
  assert.equal(dessins.length, 153);
  assert.ok(dessins.at(-1) < 5660, 'retard sans dérive');
  p.hide();
});
