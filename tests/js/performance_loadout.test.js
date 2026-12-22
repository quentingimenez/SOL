'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { Noeud, charger } = require('./lib/faux_dom');

test('choix des armes, une carte modifiée ne recrée pas tout le catalogue', () => {
    const fichier = path.resolve(__dirname, '../../server-data/resources/[sol]/gf_ui/html/loadout.js');
    let cards = 0, photos = 0, lookups = 0;
    const api = charger(fichier, {
        window: { SolCard() { cards++; } }, module: { exports: {} }
    }).module.exports;
    const el = (tag, cls, txt) => new Noeud(tag, cls, txt);
    const grid = el('div'), bar = el('div');
    grid.replaceChild = (node, old) => {
        grid.insertBefore(node, old);
        grid.retirer(old);
    };
    const weapons = Array.from({length: 100}, (_, i) => ({
        id: 'a'+i, name: 'W'+i, label: 'Arme '+i, category: i<50 ? 'Pistolet' : "Fusil d'assaut"
    }));
    const colors = new Proxy({
        W0: {famille:'paire', couleur:'#000000'}, W1: {famille:'paire', couleur:'#ffffff'}
    }, {get(o, k) { lookups++; return o[k]; }});
    api.setData(weapons, colors);
    assert.equal(api.byId('a15'), weapons[15]);
    assert.equal(api.byId('absent'), undefined);
    let picked;
    const options = {
        grid, bar, el, selected: [], photos:{},
        weaponIcon(name) { photos++; return el('span','icon',name); },
        onPick(id) { picked = id; }
    };
    const render = () => api.render(options);
    render();
    assert.equal(cards,99);
    assert.equal(grid.enfants.length,99);
    assert.deepEqual(bar.enfants.map(c => c.textContent), ['Toutes99',"Fusil d'assaut50",'Pistolet49']);
    const first = grid.enfants[0], untouched = grid.enfants[80], tab = bar.enfants[0];
    grid.scrollTop=724;
    cards=photos=lookups=0;
    options.selected=['a15'];
    render();
    assert.equal(photos,1,'une seule photo à reconstruire');
    assert.equal(lookups,0,'familles déjà regroupées');
    assert.equal(grid.enfants[14].attributs['aria-pressed'],'true');
    assert.equal(grid.enfants[14].querySelector('.n').textContent,'1');
    assert.equal(grid.enfants[0],first);
    assert.equal(grid.enfants[80],untouched);
    assert.equal(bar.enfants[0],tab);
    assert.equal(grid.scrollTop,724);
    render();
    assert.equal(cards,1,'rendu identique sans création');
    first.querySelector('.lo-swatches').enfants[1].onclick({stopPropagation() {}});
    assert.equal(picked,null);
    render();
    assert.equal(cards,2);
    assert.equal(grid.enfants[0].querySelector('.icon').textContent,'W1');
    grid.enfants[0].onclick();
    assert.equal(picked,'a1');
    options.selected=['a15','a1'];
    render();
    assert.equal(grid.enfants[0].querySelector('.n').textContent,'2');
    grid.enfants[0].querySelector('.lo-swatches').enfants[0].onclick({stopPropagation() {}});
    assert.equal(picked,'a0');
    options.selected=['a0','a15'];
    render();
    assert.equal(grid.enfants[0].querySelector('.n').textContent,'1');
    assert.equal(grid.enfants[14].querySelector('.n').textContent,'2');
    assert.equal(grid.enfants[0].querySelector('.icon').textContent,'W0');
    cards=0;
    options.photos.W81='nouvelle-image';
    render();
    assert.equal(cards,1);
    assert.notEqual(grid.enfants[80],untouched);
    bar.enfants[1].onclick();
    render();
    assert.equal(grid.scrollTop,0);
    assert.equal(grid.enfants.length,50);
    assert.equal(bar.enfants[1].attributs['aria-pressed'],'true');
    grid.enfants[0].onclick();
    assert.equal(picked,'a50');
    bar.enfants[0].onclick();
    render();
    assert.equal(grid.enfants.length,99);
    assert.equal(cards,1,'aucune carte recréée lors du changement de catégorie');
    bar.enfants[1].onclick();
    render();
    options.photos.W0='arrivee-en-arriere-plan';
    const active=grid.enfants[0];
    options.selected=['a15','a0'];
    render();
    assert.equal(cards,1);
    bar.enfants[0].onclick();
    render();
    assert.equal(grid.enfants[49],active);
    assert.equal(cards,3);
    assert.equal(grid.enfants[0].querySelector('.n').textContent,'2');
    assert.equal(grid.enfants[14].querySelector('.n').textContent,'1');
    api.setData([{...weapons[15],label:'Modifiée'}], {});
    render();
    assert.equal(grid.enfants.length,1);
    assert.equal(grid.enfants[0].querySelector('.lo-card-name').textContent,'Modifiée');
    assert.equal(bar.enfants.length,0);
    api.setData([], {});
    render();
    assert.equal(grid.enfants.length,0);
});
