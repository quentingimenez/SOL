'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

// Compter les écritures sur les nœuds, indépendamment de la vitesse de la CI.
function page(resource, script) {
  let handler, resized, writes = 0, tick, now = 0;
  const posts = [];
  function node() {
    const nodes = {}, classes = new Set(), values = {};
    const style = {
      setProperty(key, value) { writes++; values[key] = value; },
      getPropertyValue(key) { return values[key] || ''; },
      get width() { return values.width || ''; },
      set width(v) { writes++; values.width = v; },
      get left() { return values.left || ''; },
      set left(v) { writes++; values.left = v; },
      get top() { return values.top || ''; },
      set top(v) { writes++; values.top = v; },
      get opacity() { return values.opacity || ''; },
      set opacity(v) { writes++; values.opacity = String(v); }
    };
    const classList = {
      add(k) { classes.add(k); }, remove(k) { classes.delete(k); },
      contains(k) { return classes.has(k); },
      toggle(k, on) { if (on) classes.add(k); else classes.delete(k); }
    };
    return {
      style, classList, children: [],
      get hidden() { return Boolean(values.hidden); },
      set hidden(v) { writes++; values.hidden = v; },
      appendChild(child) { this.children.push(child); },
      replaceChildren(...children) { this.children = children; },
      replaceChild(child, old) { this.children[this.children.indexOf(old)] = child; },
      setAttribute(k,v) { this[k] = v; },
      querySelector(k) { return nodes[k] ??= node(); },
      get textContent() { return values.text || ''; },
      set textContent(v) { writes++; values.text = String(v); },
      get className() { return values.classes || ''; },
      set className(v) { writes++; values.classes = v; }
    };
  }
  const sections = [node(), node()];
  const document = {
    ...node(), body: node(), createElement: node,
    querySelectorAll: () => sections,
    getElementById(k) { return this.querySelector('#' + k); }
  };
  document.body.hidden = true;
  const filename = path.resolve(__dirname, '../../server-data/resources/[sol]', resource, 'html', script);
  const context = vm.createContext({
    innerWidth: 1000, innerHeight: 1000,
    document, ScoreboardView: { create() {} }, HudFmt: { classesPrefs: () => ({}) },
    Date: { now: () => now }, Image: class {},
    setInterval(fn, delay) { assert.equal(delay,250); tick=fn; return 1; },
    clearInterval() { tick = null; },
    fetch: async (url, opts) => {
      posts.push({name:url.split('/').pop(),data:JSON.parse(opts.body)});
      return { json: async () => ({}) };
    },
    window: { addEventListener(event, fn) {
      if (event === 'message') handler = fn;
      if (event === 'resize') resized = fn;
    } }
  });
  if (resource==='gf_ui') {
    const grid=path.join(path.dirname(filename),'loadout.js');
    vm.runInContext(fs.readFileSync(grid,'utf8'), context, {filename:grid});
  }
  vm.runInContext(fs.readFileSync(filename,'utf8'),context,{filename});
  return {
    send(data) { writes = 0; handler({data: structuredClone(data)}); return writes; },
    resize(w, h) {
      context.innerWidth = w;
      context.innerHeight = h;
      writes = 0;
      if (resized) resized();
      return writes;
    },
    advance(ms) { now += ms; writes=0; if (tick) tick(); return writes; },
    get: k => document.querySelector(k), sections, body: document.body, posts
  };
}

test('Domination actualise la capture, la contestation, le score et les deux camps', () => {
  const p = page('gf_domination', 'hud.js');
  const s = { team: 1, ticks: 20, target: 200, countdown: 2, scores: [40, 0],
    flags: [1, 0, 2].map(owner => ({owner, progress: 0})) };
  p.send(s);
  assert.equal(p.get('#status').textContent, 'DÉBUT DANS 2 S');
  const flags = p.get('#flags').children;
  assert.deepEqual(flags.map(f => f.className), ['flag ally', 'flag neutral', 'flag enemy']);
  assert.equal(p.sections[0].querySelector('i').style.width, '20%');
  assert.equal(p.send(s), 0);
  s.countdown = 0;
  s.zone = 2;
  s.flags[1].team = 1;
  s.flags[1].progress = 9;
  p.send(s);
  assert.match(p.get('#status').textContent, /CAPTURE  45 %/);
  assert.equal(flags[1].style.getPropertyValue('--progress'), '45%');
  assert.equal(flags[1].style.getPropertyValue('--capture'), '#52bcff');
  s.flags[1].contested = true;
  p.send(s);
  assert.match(p.get('#status').textContent, /CONTESTÉ/);
  assert.equal(flags[1].className, 'flag neutral hot');
  p.send({hide:true});
  assert.equal(p.body.hidden, true);
  s.team = 2;
  s.winner = 2;
  p.send(s);
  assert.equal(p.body.hidden, false);
  assert.equal(flags[0].className, 'flag enemy');
  assert.equal(p.sections[1].querySelector('b').textContent, '40');
  assert.equal(p.get('#result').textContent, 'VICTOIRE');
  assert.equal(p.get('#result').className, 'ally');
  assert.equal(p.get('#status').textContent, '');
});

test('Domination conserve les repères projetés, leur camp et le dégagement de la ligne de tir', () => {
  const p = page('gf_domination', 'hud.js');
  const s = { team: 1, ticks: 20, target: 200, scores: [0, 0],
    flags: [1, 0, 2].map(owner => ({owner, progress: 0})) };
  const points = {positions:[{x:0.5,y:0.5}, {x:0.543,y:0.5}, {x:0.25,y:0.75}]};
  const [a,b,c] = p.body.children;
  assert.deepEqual(p.body.children.map(m => m.textContent), ['A','B','C']);
  assert.ok(p.body.children.every(m => m.hidden));
  p.send(s);
  assert.deepEqual(p.body.children.map(m => m.className), ['objective ally','objective neutral','objective enemy']);
  p.send(points);
  assert.ok(p.body.children.every(m => !m.hidden));
  assert.equal(a.style.opacity,'0');
  assert.ok(Math.abs(Number(b.style.opacity) - 0.5) < 1e-10);
  assert.deepEqual([c.style.left,c.style.top,c.style.opacity],['25%','75%','1']);
  for (let i=0; i<60; i++) assert.equal(p.send(points),0,'caméra immobile');
  points.positions[2].x = 0.375;
  assert.equal(p.send(points),1,'seule la coordonnée horizontale de C change');
  assert.equal(c.style.left,'37.5%');
  s.flags[1].contested = true;
  s.team = 2;
  p.send(s);
  assert.deepEqual(p.body.children.map(m => m.className), ['objective enemy','objective neutral disputed','objective ally']);
  assert.equal(p.send(s),0);
  // Le jeu peut ne pas renvoyer les mêmes coordonnées après un changement de format.
  assert.equal(p.resize(2000,1000),1);
  assert.equal(b.style.opacity,'1');
  assert.equal(p.resize(2000,4000),1);
  assert.equal(b.style.opacity,'0');
  assert.equal(p.send(points),0);
  // Après un rechargement, le prochain état complet rend aussi les repères
  // même si la caméra n'a pas bougé depuis le dernier envoi.
  const recharge = page('gf_domination','hud.js');
  recharge.send({...s,...points});
  assert.equal(recharge.body.hidden,false);
  assert.equal(recharge.body.children[1].hidden,false);
  assert.equal(recharge.body.children[1].className,'objective neutral disputed');
  assert.equal(recharge.send({...s,...points}),0);
});

test('Domination masque les repères hors champ et réinitialise leur visibilité entre deux parties', () => {
  const p = page('gf_domination', 'hud.js');
  const s = {team: 1, ticks: 20, target: 200, scores: [200, 30], winner: 1,
    flags: [1, 1, 2].map(owner => ({owner, progress: 0}))};
  const points = {positions:[false, {x:0.543,y:0.5}, false]};
  p.send(s);
  p.send(points);
  const b = p.body.children[1];
  assert.deepEqual(p.body.children.map(m => m.hidden), [true,false,true]);
  assert.equal(p.get('#result').textContent,'VICTOIRE');
  assert.equal(p.send({positions:[false,false,false]}),1);
  assert.equal(p.send({positions:[false,false,false]}),0);
  assert.equal(p.resize(2000,1000),0,'aucun repère actif');
  p.send(points);
  assert.equal(b.hidden,false);
  assert.equal(b.style.opacity,'1','opacité revalidée au retour dans le champ');
  p.send({hide:true});
  assert.equal(p.body.hidden,true);
  assert.ok(p.body.children.every(m => m.hidden));
  assert.equal(p.send({hide:true}),0);
  assert.equal(p.resize(1000,1000),0);
  p.send({...s, winner:null, scores:[0,0], countdown:5});
  assert.equal(p.body.hidden,false);
  assert.equal(p.get('#result').textContent,'');
  assert.equal(p.get('#status').textContent,'DÉBUT DANS 5 S');
  assert.ok(p.body.children.every(m => m.hidden),'pas de repère de la partie précédente');
  p.send(points);
  assert.equal(b.hidden,false);
  assert.ok(Math.abs(Number(b.style.opacity) - 0.5) < 1e-10);
  assert.equal(p.send(points),0);
});

test('grille et HUD en attaque, sélection initiale, clic, photos, chrono et réouverture', () => {
  const p = page('gf_ui','app.js');
  const weapons=['A','B','C'].map(name=>({id:name.toLowerCase(),name,label:'Arme '+name}));
  const selected=['absente','b','a','c'];
  p.send({type:'loadout_open',data:{weapons,selected}});
  const slots=p.get('.lo-slots'), cards=p.get('.lo-grid'), ok=p.get('.lo-ok');
  assert.equal(slots.children.length,2);
  assert.equal(slots.children[0].children[2].children[1].textContent,'Arme B');
  assert.equal(slots.children[1].children[2].children[1].textContent,'Arme A');
  assert.equal(ok.disabled,false);
  assert.equal(cards.children[2]['aria-pressed'],'false');
  cards.children[2].onclick();
  assert.deepEqual(p.posts.at(-1),{name:'loadout',data:{ids:['c','a']}});
  assert.equal(cards.children[2]['aria-pressed'],'true');
  const old=cards.children[0];
  p.send({type:'weapon_photos',data:{C:'photo-C'}});
  assert.equal(cards.children[0],old);
  assert.equal(cards.children[2].children[1].children[0].src,'photo-C');
  const timer=p.get('.lo-timer');
  assert.equal(timer.querySelector('.lo-timer-n').textContent,'10');
  assert.equal(p.advance(250),1,'le premier quart de seconde ne modifie que la barre');
  assert.equal(timer.querySelector('.lo-timer-bar i').style.width,'97.5%');
  p.advance(6750);
  assert.equal(timer.querySelector('.lo-timer-n').textContent,'3');
  assert.equal(timer.classList.contains('low'),true);
  ok.onclick();
  assert.equal(p.posts.at(-1).name,'loadout_done');
  p.send({type:'loadout_close'});
  assert.equal(p.advance(2000),0);
  p.send({type:'loadout_open',data:{weapons,selected,count:1}});
  assert.equal(slots.children.length,1);
  assert.equal(cards.children[0]['aria-pressed'],'false');
  assert.equal(ok.classList.contains('done'),false);
  p.send({type:'loadout_open',data:{weapons}});
  assert.equal(ok.disabled,true);
});

test('HUD commun, le chrono seul évolue sans réécriture des équipes', () => {
  const p = page('gf_ui', 'app.js');
  const h = p.get('#hud');
  const data = {title:'Redzone', subtitle:'Nuit', timer:11, badge:{text:'A',color:'#112233'},
    left:{label:'Gauche',value:1,sub:'1 en vie'}, right:{label:'Droite',value:2}};
  const send = () => p.send({type:'hud', data});
  send();
  assert.equal(h.querySelector('.timer').textContent, '0:11');
  assert.equal(h.querySelector('.side.left').querySelector('.side-value').textContent, '1');
  assert.equal(h.querySelector('.badge').style.getPropertyValue('--badge'), '#112233');
  assert.equal(h.querySelector('.side.left').style.getPropertyValue('--side'), '#8d9a91');
  assert.equal(send(),0);
  data.timer = 10;
  assert.equal(send(),1);
  assert.equal(h.querySelector('.timer').classList.contains('low'), true);
  p.send({type:'hud', data:null});
  assert.equal(h.classList.contains('hidden'), true);
  data.left = null;
  data.badge = null;
  data.right.color = '#114455';
  data.right.value = 3;
  data.timer = null;
  send();
  assert.equal(h.classList.contains('hidden'), false);
  assert.equal(h.querySelector('.side.left').classList.contains('hidden'), true);
  assert.equal(h.querySelector('.side.right').querySelector('.side-value').textContent, '3');
  assert.equal(h.querySelector('.timer').classList.contains('hidden'), true);
  assert.equal(h.querySelector('.badge').style.getPropertyValue('--badge'), '#e9eeea');
  assert.equal(h.querySelector('.side.right').style.getPropertyValue('--side'), '#114455');
});
