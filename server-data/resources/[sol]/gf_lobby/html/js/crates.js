/* Onglet CAISSES du lobby : caisse Armes et caisse Voitures, payées en
   trèfles, ouvertes par 1 ou par 5. Vue enregistrée dans hub.js (Hub.register).
   Données : gf_stats/trefles.lua via hub.lua (hubCrates : { crates, photos } ;
   hubCrateResult : { crate, items, refund }). Les tirages sont faits par le
   serveur : les roulettes ne font que montrer le résultat déjà décidé.
   Visuels vectoriels : img/caisse-armes.svg, img/caisse-voitures.svg (même
   dessin, deux palettes). ES5 strict. */
(function () {
  'use strict';

  var Lobby = window.Lobby;
  if (!Lobby || typeof Lobby.el !== 'function' || !window.Hub) return;
  var el = Lobby.el;
  var RARETES = { commun: 'Commun', rare: 'Rare', epique: 'Épique', legendaire: 'Légendaire', mythique: 'Mythique' };
  var VISUELS = { armes: 'img/caisse-armes.svg', voitures: 'img/caisse-voitures.svg' };
  var BANDE = 40;        // tuiles par roulette
  var GAGNANTE = 34;     // place du gain dans la roulette
  var DUREE_MS = 4200;   // défilement de la première roulette
  var DECALAGE_MS = 380; // chaque roulette suivante s'arrête un peu après
  var ECLAT_MS = 650;    // éclatement de la caisse avant les roulettes

  var body = null;
  var caisses = null;
  var photos = {};
  var enCours = null; // { id, count } pendant une ouverture

  function format(n) { return window.Trefles ? window.Trefles.format(n) : String(n); }
  function solde() { return window.Trefles ? window.Trefles.balance() : null; }
  function visible() { return body && window.Hub.current() === 'crates'; }
  function caisse(id) {
    var trouvee = null;
    (caisses || []).forEach(function (c) { if (c.id === id) trouvee = c; });
    return trouvee;
  }

  function prix(n) {
    var p = el('span', 'crate-price');
    p.appendChild(window.GfTrefle.icon());
    p.appendChild(el('span', null, format(n)));
    return p;
  }

  function photo(item, className) {
    var box = el('div', className);
    var url = item && photos[item.name];
    if (url) {
      var img = el('img');
      img.src = url;
      img.alt = '';
      box.appendChild(img);
    } else {
      box.appendChild(el('span', 'crate-noimg', item && item.kind === 'vehicule' ? 'VOITURE' : 'ARME'));
    }
    return box;
  }

  function visuel(c, className) {
    var box = el('div', className + ' crate-visual-' + c.id);
    box.appendChild(el('span', 'crate-rays'));
    box.appendChild(el('span', 'crate-halo'));
    var img = el('img');
    img.src = VISUELS[c.id] || VISUELS.armes;
    img.alt = '';
    box.appendChild(img);
    return box;
  }

  // ------------------------------------------------------------- accueil
  function bouton(c, count) {
    var total = c.price * count;
    var manque = solde() !== null && solde() < total;
    var b = el('button', 'crate-open' + (count > 1 ? ' is-multi' : ''));
    b.type = 'button';
    b.appendChild(el('span', 'crate-open-label', count > 1 ? 'OUVRIR ×' + count : 'OUVRIR'));
    b.appendChild(prix(total));
    b.disabled = !!enCours || c.soon || manque;
    if (manque && !c.soon) b.title = 'Trèfles insuffisants';
    b.addEventListener('click', function () { ouvrir(c, count); });
    return b;
  }

  function chances(c) {
    var liste = el('ul', 'crate-odds');
    var weights = {};
    var total = 0;
    (c.items || []).forEach(function (item) {
      weights[item.rarity] = (weights[item.rarity] || 0) + item.weight;
      total += item.weight;
    });
    Object.keys(RARETES).forEach(function (r) {
      if (!weights[r]) return;
      var li = el('li', 'crate-odd rarity-' + r);
      li.appendChild(el('span', null, RARETES[r]));
      li.appendChild(el('strong', null, (weights[r] * 100 / total).toLocaleString('fr-FR', { maximumFractionDigits: 2 }) + ' %'));
      liste.appendChild(li);
    });
    return liste;
  }

  function carte(c) {
    var card = el('article', 'crate-big crate-' + c.id + (c.soon ? ' is-soon' : ''));
    card.appendChild(visuel(c, 'crate-visual'));
    var info = el('div', 'crate-info');
    var head = el('header', 'crate-head');
    head.appendChild(el('h3', 'crate-name', c.label));
    head.appendChild(prix(c.price));
    info.appendChild(head);
    if (c.description) info.appendChild(el('p', 'crate-desc', c.description));
    if (c.soon) {
      info.appendChild(el('p', 'crate-soon', 'BIENTÔT'));
    } else {
      info.appendChild(el('p', 'crate-count', (c.items || []).length + (c.kind === 'vehicule' ? ' voitures' : ' armes') + ' à gagner'));
      info.appendChild(chances(c));
    }
    var actions = el('div', 'crate-actions');
    actions.appendChild(bouton(c, 1));
    actions.appendChild(bouton(c, 5));
    info.appendChild(actions);
    card.appendChild(info);
    return card;
  }

  function rendre() {
    if (!visible()) return;
    body.replaceChildren();
    var head = el('div', 'crates-head');
    head.appendChild(el('p', 'crates-intro', 'Ouvre une caisse avec tes trèfles, ou cinq d’un coup. ' +
      'Un objet déjà possédé te rend la moitié du prix.'));
    var s = el('div', 'crates-balance');
    s.appendChild(el('span', null, 'SOLDE'));
    s.appendChild(prix(solde() === null ? 0 : solde()));
    head.appendChild(s);
    body.appendChild(head);
    if (!caisses) {
      body.appendChild(el('p', 'hub-empty', 'Chargement des caisses…'));
      return;
    }
    var grille = el('div', 'crates-grid');
    caisses.forEach(function (c) { grille.appendChild(carte(c)); });
    body.appendChild(grille);
  }

  // ------------------------------------------------------------ ouverture
  function ouvrir(c, count) {
    if (enCours || c.soon) return;
    enCours = { id: c.id, count: count };
    body.replaceChildren();
    var scene = el('div', 'crate-stage crate-' + c.id);
    scene.appendChild(entete(c, count));
    scene.appendChild(visuel(c, 'crate-opening is-shaking'));
    scene.appendChild(el('p', 'crate-stage-label', count > 1 ? 'OUVERTURE DE ' + count + ' CAISSES…' : 'OUVERTURE…'));
    body.appendChild(scene);
    Lobby.send('hubOpenCrate', { id: c.id, count: count });
  }

  function entete(c, count) {
    var head = el('header', 'crate-stage-head');
    head.appendChild(el('span', 'crate-stage-eyebrow', 'OUVERTURE'));
    head.appendChild(el('h3', 'crate-stage-title', c.label + (count > 1 ? ' ×' + count : '')));
    return head;
  }

  // Objet de remplissage, tiré selon la part de sa rareté.
  function hasard(c) {
    var items = c.items || [];
    var x = Math.random() * items.reduce(function (sum, i) { return sum + i.weight; }, 0);
    return items.find(function (i) { x -= i.weight; return x < 0; }) || items[0];
  }

  function roulette(c, gain, index, n) {
    var fenetre = el('div', 'crate-window' + (n > 1 ? ' is-compact' : ''));
    var bande = el('div', 'crate-strip');
    for (var i = 0; i < BANDE; i += 1) {
      var item = i === GAGNANTE ? gain : hasard(c);
      var tuile = el('div', 'crate-tile rarity-' + (item && item.rarity));
      tuile.appendChild(photo(item, 'crate-tile-photo'));
      if (window.SolCard) window.SolCard(tuile, item, false);
      tuile.appendChild(el('span', 'crate-tile-name', item ? item.label : ''));
      bande.appendChild(tuile);
    }
    fenetre.appendChild(bande);
    fenetre.appendChild(el('div', 'crate-marker'));
    if (n > 1) fenetre.appendChild(el('span', 'crate-reel-index', '#' + (index + 1)));
    var duree = DUREE_MS + index * DECALAGE_MS;
    // Minuterie plutôt que requestAnimationFrame : elle part même si la page
    // n'a pas encore été peinte. Léger décalage pour ne pas toujours s'arrêter au centre.
    window.setTimeout(function () {
      var cible = bande.children[GAGNANTE];
      var largeur = cible.offsetWidth;
      var x = cible.offsetLeft + largeur / 2 - fenetre.clientWidth / 2 + (Math.random() - 0.5) * largeur * 0.6;
      bande.style.transition = 'transform ' + duree + 'ms cubic-bezier(0.1, 0.7, 0.12, 1)';
      bande.style.transform = 'translateX(' + (-x) + 'px)';
    }, 40);
    window.setTimeout(function () {
      bande.children[GAGNANTE].classList.add('is-won');
      fenetre.classList.add('is-done', 'rarity-' + gain.rarity);
    }, duree + 60);
    return fenetre;
  }

  function statut(item) {
    if (item.failed) return 'Non remis : ' + format(item.refund) + ' trèfles rendus';
    if (item.duplicate) return 'Déjà possédé : ' + format(item.refund) + ' trèfles rendus';
    return item.kind === 'vehicule' ? 'Nouveau : ajouté à ton garage' : 'Nouveau : ajouté au casier, tous coloris';
  }

  function bilan(c, res, count) {
    var box = el('div', 'crate-summary');
    box.appendChild(el('h3', 'crate-summary-title', count > 1 ? 'TES ' + count + ' GAINS' : 'TON GAIN'));
    var liste = el('ul', 'crate-wins');
    res.items.forEach(function (item) {
      var li = el('li', 'crate-win rarity-' + item.rarity + (item.duplicate || item.failed ? ' is-dup' : ' is-new'));
      li.appendChild(photo(item, 'crate-win-photo'));
      if (window.SolCard) window.SolCard(li, item, false);
      var txt = el('div', 'crate-win-text');
      txt.appendChild(el('span', 'crate-win-rarity', (RARETES[item.rarity] || '').toUpperCase()));
      txt.appendChild(el('strong', null, item.label));
      txt.appendChild(el('span', 'crate-win-status', statut(item)));
      li.appendChild(txt);
      liste.appendChild(li);
    });
    box.appendChild(liste);
    if (res.refund > 0) {
      var rendu = el('p', 'crate-summary-refund', 'Total rendu : ' + format(res.refund) + ' ');
      rendu.appendChild(window.GfTrefle.icon());
      box.appendChild(rendu);
    }
    var actions = el('div', 'crate-actions');
    var retour = el('button', 'crate-open is-ghost', 'CONTINUER');
    retour.type = 'button';
    retour.addEventListener('click', function () { rendre(); });
    actions.appendChild(retour);
    actions.appendChild(bouton(c, count));
    box.appendChild(actions);
    return box;
  }

  function resultat(payload) {
    var c = caisse(payload.crate);
    var count = enCours ? enCours.count : payload.items.length;
    if (!c || !visible()) { enCours = null; rendre(); return; }
    body.replaceChildren();
    var scene = el('div', 'crate-stage crate-' + c.id);
    scene.appendChild(entete(c, count));
    scene.appendChild(visuel(c, 'crate-opening is-burst'));
    body.appendChild(scene);
    window.setTimeout(function () {
      if (!scene.isConnected) { enCours = null; return; }
      scene.replaceChildren();
      scene.appendChild(entete(c, count));
      scene.classList.add('is-reels');
      var pile = el('div', 'crate-reels' + (payload.items.length > 1 ? ' is-multi' : ''));
      payload.items.forEach(function (gain, i) { pile.appendChild(roulette(c, gain, i, payload.items.length)); });
      scene.appendChild(pile);
      var fin = DUREE_MS + (payload.items.length - 1) * DECALAGE_MS + 500;
      window.setTimeout(function () {
        if (!scene.isConnected) { enCours = null; return; }
        enCours = null;
        scene.appendChild(bilan(c, payload, count));
      }, fin);
    }, ECLAT_MS);
  }

  window.Hub.register('crates', 'CAISSES', function (node) {
    body = node;
    rendre();
    Lobby.send('hubCrates');
    Lobby.send('hubEconomy');
  });

  Lobby.on('hubCrates', function (payload) {
    if (!payload || !Array.isArray(payload.crates)) return;
    caisses = payload.crates;
    if (payload.photos) Object.keys(payload.photos).forEach(function (k) { photos[k] = payload.photos[k]; });
    if (!enCours) rendre();
  });

  Lobby.on('hubCrateResult', function (payload) {
    if (!payload || !Array.isArray(payload.items) || payload.items.length === 0) { enCours = null; rendre(); return; }
    resultat(payload);
  });

  Lobby.on('hubEconomy', function () { if (!enCours) rendre(); });

  Lobby.on('hubError', function () {
    if (!enCours) return;
    enCours = null;
    rendre();
  });
})();
