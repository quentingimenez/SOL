'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { Noeud, charger } = require('./lib/faux_dom');

function contexte() {
  const file = [], compte = { visible: 0, acces: [] };
  class Element extends Noeud {
    constructor(tag) {
      super(tag);
      this.style = new Proxy(this.style, { set(o, k, v) {
        if (k === 'left' || k === 'top') compte.acces.push(k);
        o[k] = v;
        return true;
      } });
    }
    get lastChild() { return this.enfants.at(-1); }
    get isConnected() { return Boolean(this.parentNode); }
    get offsetWidth() { compte.acces.push('largeur'); return 250; }
    get offsetHeight() { compte.acces.push('hauteur'); return 300; }
    getClientRects() { compte.visible++; return this.masque ? [] : [{}]; }
    matches(selecteur) { assert.equal(selecteur, ':hover'); return true; }
    append(...items) { items.forEach(item => this.appendChild(item)); }
    remove() { this.parentNode?.retirer(this); }
    cloneNode() {
      const copie = new Element(this.balise);
      copie.textContent = this.textContent;
      return copie;
    }
    emettre(type, clientX=100, clientY=60) {
      for (const fn of this.ecouteurs[type]) fn({clientX, clientY});
    }
  }
  const document = { body: new Element('body'), head: new Element('head'), createElement: tag => new Element(tag) };
  const window = new Element('window');
  window.SolWeapons = { arme: {
    rarity: 'rare', name: 'WEAPON_A', clip: 30, reloadSeconds: 1.25, pellets: 1, shots: 4, interval: 0.125, damage: 50
  } };
  charger(path.resolve(__dirname, '../../server-data/resources/[sol]/gf_ui/html/weapon-card.js'), {
    document, window, innerWidth: 800, innerHeight: 600, requestAnimationFrame: fn => file.push(fn)
  });
  const carte = nom => {
    const c = new Element('div');
    window.SolCard(c, {id:'arme', label:nom});
    document.body.appendChild(c);
    return c;
  };
  const image = () => file.splice(0).forEach(fn => fn());
  return { carte, image, compte, window, file, fiche: () => document.body.querySelector('.sol-sheet') };
}

test('un seul contrôle de survol par image, même après cent changements rapides de carte', () => {
  const {carte, image, compte, window, file, fiche} = contexte();
  for (let i=0; i<100; i++) {
    const c = carte('Arme '+i);
    c.emettre('mouseenter');
    c.emettre('mouseleave');
  }
  const active = carte('Dernière arme');
  active.emettre('mouseenter');
  assert.equal(file.length, 1);
  for (let i=0; i<60; i++) image();
  assert.equal(compte.visible, 60);
  assert.match(fiche().textContent, /Dernière arme/);
  assert.match(fiche().textContent, /0,375 s/);
  assert.match(fiche().textContent, /1,25 s/);
  active.masque = true;
  image();
  assert.equal(fiche(), null);
  assert.equal(file.length, 0);
  active.masque = false;
  for (const type of ['blur', 'keydown', 'mousedown']) {
    active.emettre('mouseenter');
    window.emettre(type);
    image();
    assert.equal(fiche(), null);
    assert.equal(file.length, 0);
  }
  active.emettre('mouseenter');
  active.remove();
  image();
  assert.equal(fiche(), null);
  assert.equal(compte.visible, 61);
});

test('mesure de la fiche avant les écritures de position, y compris au bord droit', () => {
  const {carte, compte, fiche} = contexte();
  const c = carte('Arme');
  c.emettre('mouseenter');
  assert.equal(fiche().style.left, '116px');
  assert.equal(fiche().style.top, '72px');
  compte.acces.length = 0;
  c.emettre('mousemove',790,590);
  assert.equal(fiche().style.left, '524px');
  assert.equal(fiche().style.top, '292px');
  assert.deepEqual(compte.acces, ['largeur', 'hauteur', 'left', 'top']);
});
