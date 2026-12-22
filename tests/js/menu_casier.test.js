'use strict';
// Le retour du casier peut arriver après un changement de panneau ou de calque.
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { Noeud, charger, creerDocument } = require('./lib/faux_dom');
const js = path.join(__dirname, '../../server-data/resources/[sol]/gf_menu/html/js');

class Element extends Noeud {
  get children() { return this.enfants; }
  get classList() {
    const classes = super.classList;
    classes.remove = (nom) => { this.className = this.className.split(' ').filter((c) => c !== nom).join(' '); };
    classes.toggle = (nom, actif) => actif ? classes.add(nom) : classes.remove(nom);
    return classes;
  }
  getAttribute(nom) { return this.attributs[nom]; }
  removeAttribute(nom) { delete this.attributs[nom]; }
  focus() {}
  replaceChildren(...enfants) {
    super.replaceChildren();
    for (const enfant of enfants) this.appendChild(enfant);
  }
}

function menu() {
  const corps = new Element('body');
  const ids = {};
  for (const id of ['stage', 'rail', 'section-label', 'rail-group-admin', 'menu', 'veil']) {
    ids[id] = new Element('div');
  }
  const boutons = {};
  for (const cle of ['loadout', 'rules']) {
    const bouton = new Element('button', 'rail-item');
    bouton.setAttribute('data-key', cle);
    bouton.appendChild(new Element('span', 'rail-item-label', cle.toUpperCase()));
    ids.rail.appendChild(bouton);
    boutons[cle] = bouton;
  }
  const document = Object.assign(creerDocument(corps), {
    body: corps,
    createElement: (balise) => new Element(balise),
    getElementById: (id) => ids[id] || null,
    querySelectorAll: (s) => s === '#rail .rail-item' ? ids.rail.enfants : [],
  });
  const envois = [];
  const ecoutes = {};
  const window = {
    NUI: { post: (nom) => envois.push(nom) },
    GFMenuNav: require(path.join(js, 'nav.js')),
    addEventListener: (nom, fn) => { ecoutes[nom] = fn; },
  };
  charger(path.join(js, 'app.js'), { window, document });
  const message = (type, data) => ecoutes.message({ data: { type, data } });
  message('open', {});
  return { ids, boutons, envois, message };
}

const arme = { id: 'scar', name: 'WEAPON_SCARH', label: 'Scar', category: 'Fusil' };
const reponse = { weapons: [arme], slot1: arme.id };

for (const cible of ['règles', 'armurerie', 'fermeture', 'accessoires du lobby']) {
  test('une réponse tardive du casier laisse intact le panneau suivant, ' + cible, () => {
    const { ids, boutons, envois, message } = menu();
    boutons.loadout.click();
    message('locker', reponse);
    assert.match(ids.stage.textContent, /Scar/);
    boutons.loadout.click();
    assert.equal(envois.at(-1), 'locker');
    if (cible === 'règles') boutons.rules.click();
    if (cible === 'armurerie') message('armory', [arme]);
    if (cible === 'fermeture' || cible === 'accessoires du lobby') message('close');
    if (cible === 'accessoires du lobby') message('open', { accessoire: arme });
    const panneau = ids.stage.firstChild;
    const titre = ids['section-label'].textContent;
    message('locker', reponse);
    assert.equal(ids.stage.firstChild, panneau);
    assert.equal(ids['section-label'].textContent, titre);
    if (cible === 'fermeture') assert.ok(ids.menu.classList.contains('hidden'));
  });
}
