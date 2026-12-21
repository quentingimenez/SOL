'use strict';
// Aller-retour de clips 720p synthétiques. Le seuil laisse de la marge
// aux machines CI, les mesures en jeu restent dans le rapport T5.
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { performance } = require('node:perf_hooks');
const html = path.join(__dirname, '..', '..', 'server-data', 'resources', '[sol]', 'gf_killcam', 'html');
const { buildWebm } = require(path.join(html, 'webm.js'));
const { lireWebm } = require(path.join(html, 'demux.js'));
const { createRing } = require(path.join(html, 'ring.js'));
const options = { width: 1280, height: 720, fps: 30 };

function images(nombre, taille) {
  return Array.from({ length: nombre }, (_, i) => ({
    data: new Uint8Array(taille).fill(i),
    timestampUs: Math.round(i * 1e6 / options.fps),
    keyFrame: i % options.fps === 0,
  }));
}

test('clip de 8 s, enveloppe WebM et images complètes sous charge', () => {
  const source = images(240, 8333);
  let clip, rapide = Infinity;
  for (let i = 0; i < 3; i++) {
    const t = performance.now();
    clip = buildWebm(source, options);
    rapide = Math.min(rapide, performance.now() - t);
  }
  assert.equal(clip.length, 2001829, 'la taille inclut tous les en-têtes');
  const lu = lireWebm(clip, { partager: true });
  assert.equal(lu.durationMs, 8000);
  assert.equal(lu.chunks.length, 240);
  for (const [i, bloc] of lu.chunks.entries()) {
    assert.equal(bloc.timestampUs, Math.round(i * 1000 / 30) * 1000);
    assert.equal(bloc.keyFrame, source[i].keyFrame);
    assert.deepEqual(bloc.data, source[i].data);
  }
  assert.ok(rapide < 150, 'assemblage de 2 Mo en ' + rapide.toFixed(1) + ' ms, soit au moins 9 intervalles à 60 Hz');
});

test('plafond du conteneur au dernier octet, avant écriture du fichier', () => {
  const source = images(2, 70000);
  const clip = buildWebm(source, options);
  assert.throws(() => buildWebm(source, { ...options, maxClipBytes: clip.length - 1 }), /trop (gros|volumineux)/);
  assert.deepEqual(buildWebm(source, { ...options, maxClipBytes: clip.length }), clip);
  source[0].data.fill(255);
  assert.equal(lireWebm(clip).chunks[0].data[0], 0);
});

test('le lecteur peut garder les vues du fichier privé sans recopier la piste', () => {
  const clip = buildWebm(images(35, 91), options);
  const alloue = new Uint8Array(clip.length + 30);
  alloue.set(clip, 15);
  const vue = alloue.subarray(15, 15 + clip.length);
  const partage = lireWebm(vue, { partager: true });
  const copie = lireWebm(vue);
  for (const [i, chunk] of partage.chunks.entries()) {
    assert.equal(chunk.data.buffer, vue.buffer);
    assert.notEqual(copie.chunks[i].data.buffer, vue.buffer);
    assert.deepEqual(chunk.data, copie.chunks[i].data);
  }
});

test('anneau de 30 secondes, purges successives et sortie tardive de l’encodeur', () => {
  const anneau = createRing();
  const flux = images(6100, 7);
  for (const [i, frame] of flux.entries()) {
    anneau.push(frame);
    const retires = anneau.prune(frame.timestampUs, 30e6);
    assert.equal(retires, i > 900 ? 1 : 0);
    assert.equal(anneau.size(), Math.min(901, i + 1));
    assert.equal(anneau.at(0).timestampUs, flux[Math.max(0, i - 900)].timestampUs);
    assert.equal(anneau.at(-1), undefined);
  }
  anneau.push(flux[0]);
  assert.equal(anneau.prune(flux.at(-1).timestampUs, 30e6), 1);
  anneau.push(flux[6011]);
  const extrait = anneau.select(flux.at(-1).timestampUs, 8e6, 30e6);
  assert.equal(extrait[0].timestampUs, flux[5850].timestampUs);
  assert.equal(extrait.at(-1).timestampUs, flux.at(-1).timestampUs);
  assert.equal(extrait.length, 251);
  anneau.clear();
  assert.equal(anneau.size(), 0);
  assert.equal(anneau.at(0), undefined);
  anneau.push(flux[0]);
  assert.equal(anneau.prune(1e9, 1e6), 1);
  assert.deepEqual(anneau.select(1e9, 1e6, 30e6), []);
});
