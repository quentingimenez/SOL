'use strict';
// Écran de chargement réel, horloge et éléments HTML simulés.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const js = path.join(__dirname, '../../server-data/resources/[sol]/gf_loadscreen/html/js');
const C = require(path.join(js, 'chargement.js'));

function page() {
  const ids = {}, ecouteurs = {}, couleurs = new Set(), premiers = [];
  let ecritures = 0, dessins = 0, timestamp = 0, rappel;
  const toile = {
    clearRect() {}, beginPath() {}, arc(x, y, rayon) { this.point = { x, y, rayon }; },
    fill() {
      couleurs.add(this.fillStyle);
      if (dessins % 60 === 0) premiers.push({ ...this.point, alpha: this.globalAlpha, couleur: this.fillStyle });
      dessins++;
    },
  };
  function element() {
    return {
      getContext: () => toile,
      set textContent(v) { ecritures++; this.texte = v; },
      style: { setProperty() {}, set width(v) { ecritures++; this.largeur = v; } },
      classList: { toggle(nom, actif) { ecritures++; this[nom] = actif; } },
      setAttribute() {}, addEventListener() {}, play() {},
    };
  }
  const corps = element();
  let alea = 0;
  const contexte = {
    Chargement: C, document: { body: corps, getElementById: (id) => (ids[id] ??= element()) },
    performance: { now: () => timestamp }, innerWidth: 1280, innerHeight: 720,
    addEventListener(nom, fn) { ecouteurs[nom] = fn; },
    requestAnimationFrame(fn) { rappel = fn; },
    Math: Object.assign(Object.create(Math), { random: () => (++alea % 12 === 0 ? 0.1 : 0.5) }),
  };
  contexte.window = contexte;
  vm.runInNewContext(fs.readFileSync(path.join(js, 'app.js'), 'utf8'), contexte);
  return {
    ids, corps, couleurs, premiers, toile, dessins: () => dessins, ecritures: () => ecritures,
    message(data) { ecouteurs.message({ data }); },
    image() { timestamp += 1000 / 60; rappel(timestamp); },
    redimensionner() { contexte.innerWidth = 640; ecouteurs.resize(); },
  };
}

test('60 images à progression fixe gardent les particules et les textes au repos', () => {
  const p = page();
  p.image();
  const compteur = p.ecritures();
  for (let i = 1; i < 60; i++) p.image();
  assert.equal(p.dessins(), 3600);
  assert.equal(p.ecritures() - compteur, 0, 'aucune réécriture du statut fixe');
  assert.equal(p.couleurs.size, 2, 'deux couleurs constantes indépendantes de la pulsation');
  assert.equal(p.premiers[0].couleur, '#3dff57');
  assert.ok(p.couleurs.has('#e1ffe1'));
  assert.ok(p.premiers[0].y > p.premiers.at(-1).y);
  assert.notEqual(p.premiers[0].alpha, p.premiers.at(-1).alpha);
  assert.ok(p.premiers.every((p) => p.alpha >= 0.25 && p.alpha <= 0.8));
  assert.equal(p.toile.globalAlpha, 1, 'opacité du canevas rétablie');
  assert.equal(p.ids.etape.texte, 'Préparation');
  assert.equal(p.ids.pourcent.texte, '0 %');
  assert.equal(p.ids.remplissage.style.largeur, '0.00%');
  assert.equal(p.corps.classList.fini, false);
  p.redimensionner();
  p.image();
  assert.equal(p.ids.particules.width, 640);
  assert.ok(p.premiers.at(-1).x < 400);
});

test('les changements d’étape et de pourcentage suivent toujours la courbe de chargement', () => {
  const p = page();
  let attendu = 0;
  p.message({ eventName: 'startInitFunctionOrder', count: 2 });
  p.message({ eventName: 'initFunctionInvoking' });
  p.image();
  attendu = C.lisser(attendu, 12.5, 1 / 60);
  assert.equal(p.ids.remplissage.style.largeur, attendu.toFixed(2) + '%');
  assert.equal(p.ids.etape.texte, 'Chargement des ressources');
  p.message({ eventName: 'loadProgress', loadFraction: 0.8 });
  p.image();
  attendu = C.lisser(attendu, 80, 1 / 60);
  assert.equal(p.ids.etape.texte, 'Chargement de la ville');
  p.message({ eventName: 'loadProgress', loadFraction: 1 });
  for (let i = 0; i < 250; i++) {
    p.image();
    attendu = C.lisser(attendu, 100, 1 / 60);
    assert.equal(p.ids.pourcent.texte, Math.floor(attendu) + ' %');
    assert.equal(p.ids.remplissage.style.largeur, attendu.toFixed(2) + '%');
    assert.equal(p.corps.classList.fini, attendu >= 99.9);
  }
  assert.equal(p.ids.etape.texte, 'Connexion au serveur');
  assert.equal(p.ids.pourcent.texte, '100 %');
  const fin = p.ecritures();
  p.message({ eventName: 'loadProgress', loadFraction: 0.5 });
  p.image();
  assert.equal(p.ecritures(), fin, 'aucune écriture supplémentaire après la fin');
});
