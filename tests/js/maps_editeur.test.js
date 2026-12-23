'use strict';
const assert = require('node:assert/strict');
const test = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const { charger } = require('./lib/faux_dom');
const dossier = path.resolve(__dirname, '../../server-data/resources/[sol]/gf_maps/html');

function editeur() {
    const envois = [], elements = new Map(), ecoutes = {};
    function noeud() {
        return {
            dataset: {}, enfants: [], classList: { toggle() {}, add() {}, remove() {} },
            addEventListener(nom, fn) { this['on' + nom] = fn; },
            append(...liste) { this.enfants.push(...liste); },
            appendChild(n) { this.enfants.push(n); },
            replaceChildren() { this.enfants = []; },
        };
    }
    function element(id) {
        if (!elements.has(id)) elements.set(id, noeud());
        return elements.get(id);
    }
    charger(path.join(dossier, 'app.js'), {
        window: { addEventListener: (nom, fn) => { ecoutes[nom] = fn; } },
        document: { createElement: noeud, querySelector: element, querySelectorAll: () => [] },
        fetch: async (nom, options) => { envois.push([nom.split('/').pop(), JSON.parse(options.body)]); },
    });
    return { element, envois, afficher: () => ecoutes.message({ data: {
        type: 'state', state: { open: true, editing: false },
        maps: { redzone: [{ id: 'rz1', name: 'Plage', radius: 30, spawns: [], enabled: true }] },
    } }) };
}

test('le formulaire accepte exactement 40 caractères, même sur quatre octets', () => {
    const html = fs.readFileSync(path.join(dossier, 'index.html'), 'utf8');
    assert.doesNotMatch(html, /id="name"[^>]+maxlength="40"/);
    const { envois, element } = editeur();
    for (const nom of ['é'.repeat(40), '🌊'.repeat(40), 'x'.repeat(39) + '🌊']) {
        const champ = element('#name');
        champ.value = nom + 'suite';
        champ.oninput({});
        assert.equal(champ.value, nom);
        element('#btn-save').onclick();
        assert.deepEqual(envois.pop(), ['save', {name: nom}]);
    }
});

test('la case conserve son état confirmé jusqu’à la réponse du serveur', () => {
    const { envois, element, afficher } = editeur();
    afficher();
    const caseActive = element('#map-list').enfants[0].enfants[0].enfants[0];
    assert.equal(caseActive.checked, true);
    caseActive.checked = false;
    caseActive.onchange();
    assert.deepEqual(envois, [['toggle', {kind: 'redzone', id: 'rz1', enabled: false}]]);
    assert.equal(caseActive.checked, true);
    assert.equal(element('#active-count').textContent, '1 / 1 map(s) en jeu');
});
