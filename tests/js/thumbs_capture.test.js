'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname,
  '../../server-data/resources/[sol]/gf_thumbs/html/capture.js'), 'utf8');

// Exécuter le vrai gestionnaire avec des trames WebGL synthétiques de 24 × 24.
// Le canevas de sortie est indépendant de la trame du jeu. Une perte de
// contenu pendant le transfert vers le canevas doit être détectée elle aussi.
function studio() {
  const reponses = [];
  let appel;
  let fond = [0, 255, 0];
  let sujet = null;
  let sortie = [];
  let encodages = 0;
  const contexte = {
    window: { addEventListener: (_, fn) => { appel = fn; } },
    requestAnimationFrame: fn => fn(),
    ImageData: class {},
    document: { createElement: () => ({
      getContext: () => ({
        putImageData() {}, drawImage() {},
        getImageData: () => ({ data: new Uint8ClampedArray(sortie) }),
      }),
      toDataURL: () => { encodages++; return 'data:image/png;base64,photo'; },
    }) },
    fetch: (_, options) => { reponses.push(JSON.parse(options.body)); return Promise.resolve(); },
    frame() {
      const px = new Uint8Array(24 * 24 * 4);
      for (let y = 0; y < 24; y++) {
        for (let x = 0; x < 24; x++) {
          const objet = sujet && y >= 7 && y < 17 && x >= 5 && x < 19;
          px.set([...(objet ? sujet : fond), 255], (y * 24 + x) * 4);
        }
      }
      return { w: 24, h: 24, px };
    },
  };
  vm.runInNewContext(source + '\ngl = {}; grabFrame = frame;', contexte);
  return {
    envoyer(message, couleur, pixels, arriere) {
      sujet = couleur;
      sortie = pixels;
      if (arriere) fond = arriere;
      appel({ data: { width: 3, height: 1, type: 'capture', ...message } });
      assert.equal(reponses.length, 1);
      return reponses.pop();
    },
    nombre: () => encodages,
  };
}

const noir = [0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255, 0];
const sombre = [0, 0, 0, 255, 1, 2, 1, 255, 0, 0, 0, 0];

test('refuse avant envoi un sujet noir avec un bord transparent coloré', () => {
  const s = studio();
  for (const couleur of [[0, 0, 0], [100, 30, 80]]) {
    const reponse = s.envoyer({ requestId: 31 }, couleur, noir);
    assert.equal(reponse.url, undefined);
    assert.match(reponse.error, /noire/);
    assert.equal(reponse.requestId, 31);
  }
  assert.equal(s.nombre(), 0);
});

test('la reprise par différence de décor refuse aussi une photo noire', () => {
  const s = studio();
  const fond = s.envoyer({ type: 'plate', requestId: 1 }, null, [], [140, 180, 214]);
  assert.equal(fond.plate, true);
  assert.equal(fond.requestId, 1);
  const reponse = s.envoyer({ requestId: 2, plate: true, plateId: 1 }, [0, 0, 0], noir);
  assert.match(reponse.error, /noire/);
  assert.equal(reponse.requestId, 2);
  assert.equal(s.nombre(), 0);
});

test('un objet sombre mais nuancé est conservé, un studio vide ne produit rien', () => {
  const s = studio();
  assert.match(s.envoyer({ requestId: 20 }, null, sombre).error, /introuvable/);
  const reponse = s.envoyer({ requestId: 21 }, [1, 2, 1], sombre);
  assert.match(reponse.url, /^data:image\/png/);
  assert.equal(reponse.requestId, 21);
  assert.equal(s.nombre(), 1);
});

test('un fond appartient à une seule prise', () => {
  const s = studio();
  s.envoyer({ type: 'plate', requestId: 5 }, null, [], [200, 200, 200]);
  const perimee = s.envoyer({ requestId: 8, plate: true, plateId: 7 }, [5, 5, 5], sombre);
  assert.match(perimee.error, /absent/);
  s.envoyer({ type: 'plate', requestId: 9 }, null, []);
  const valide = s.envoyer({ requestId: 10, plate: true, plateId: 9 }, [5, 5, 5], sombre);
  assert.match(valide.url, /^data:image\/png/);
  const repetee = s.envoyer({ requestId: 11, plate: true, plateId: 9 }, [5, 5, 5], sombre);
  assert.match(repetee.error, /absent/);
  assert.equal(s.nombre(), 1);
});

test('la disparition du fond de référence ne peut pas faire passer le décor seul pour un objet', () => {
  for (const fond of [[0, 0, 0], [45, 70, 90]]) {
    const s = studio();
    s.envoyer({ type: 'plate', requestId: 50 }, null, [], fond);
    const ciel = [140, 180, 214];
    const reponse = s.envoyer({ requestId: 51, plate: true, plateId: 50 }, null, [...ciel, 255], ciel);
    assert.equal(reponse.url, undefined);
    assert.match(reponse.error, /décor/);
    assert.equal(s.nombre(), 0);
  }
});
