/* Caisses du lobby. Le serveur décide et attribue tous les gains. */
(function () {
  'use strict';

  var Lobby = window.Lobby;
  if (!Lobby || typeof Lobby.el !== 'function' || !window.Hub) return;
  var el = Lobby.el;
  var RARETES = { commun: 'Commun', rare: 'Rare', epique: 'Épique', legendaire: 'Légendaire', mythique: 'Mythique' };
  var VISUELS = { armes: 'img/caisse-armes.png', voitures: 'img/caisse-voitures.png' };
  var tools, bilan, garde;
  var dernierRecuAffiche = null;
  var body = null;
  var caisses = null;
  var photos = {};
  var enCours = null; // { id, count } pendant une ouverture

  function format(n) { return window.Trefles ? window.Trefles.format(n) : String(n); }
  function solde() { return window.Trefles ? window.Trefles.balance() : null; }
  function visible() { return body && window.Hub.current() === 'crates'; }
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

  function image(c, classe) {
    var img = el('img', classe);
    img.src = VISUELS[c.id] || VISUELS.armes;
    img.alt = '';
    return img;
  }

  function bouton(c, count) {
    var total = c.price * count;
    var manque = solde() !== null && solde() < total;
    var b = el('button', 'crate-open' + (count > 1 ? ' is-multi' : ''));
    b.type = 'button';
    b.appendChild(el('span', 'crate-open-label', (bilan ? 'ROUVRIR' : 'OUVRIR') + ' ×' + count));
    b.appendChild(prix(total));
    b.disabled = !!enCours || c.soon || manque;
    if (manque && !c.soon) b.title = 'Trèfles insuffisants';
    b.addEventListener('click', function () { ouvrir(c, count); });
    return b;
  }

  function chances(c) {
    var liste = el('div', 'odds');
    var weights = {};
    var total = 0;
    (c.items || []).forEach(function (item) {
      weights[item.rarity] = (weights[item.rarity] || 0) + item.weight;
      total += item.weight;
    });
    Object.keys(RARETES).forEach(function (r) {
      if (!weights[r]) return;
      var li = el('span', 'crate-odd rarity-' + r);
      li.appendChild(el('span', null, RARETES[r]));
      li.appendChild(el('b', null, (weights[r] * 100 / total).toLocaleString('fr-FR', { maximumFractionDigits: 2 }) + ' %'));
      liste.appendChild(li);
    });
    return liste;
  }


  function carte(c, i) {
    var card = el('article', 'case-panel crate-' + c.id);
    card.setAttribute('data-no', '0' + (i + 1));
    card.appendChild(el('div', 'serial', 'SOL   /   ' + (c.kind === 'vehicule' ? 'Garage' : 'Arsenal') +
      '   /   ' + (c.items || []).length + ' objets'));
    card.appendChild(el('h2', '', c.label));
    card.appendChild(image(c, 'crate-visual'));
    card.appendChild(c.soon ? el('p', '', 'BIENTÔT') : chances(c));
    var actions = el('div', 'actions');
    actions.appendChild(bouton(c, 1));
    actions.appendChild(bouton(c, 5));
    card.appendChild(actions);
    return card;
  }

  function actualiserSolde() {
    if (!visible()) return;
    if (tools) tools.replaceChildren(el('span', 'mono', 'Solde'), prix(solde() || 0));
    if (bilan && !enCours) {
      var actions = body.querySelector('.big');
      if (actions) {
        actions.replaceChildren();
        actions.appendChild(retour());
        if (bilan.c) actions.appendChild(bouton(bilan.c, bilan.count));
      }
    }
  }

  function rendre() {
    if (!visible()) return;
    body.replaceChildren();
    if (enCours) animation(enCours);
    else if (bilan) gains();
    else if (!caisses) body.appendChild(el('p', 'hub-empty', 'Chargement des caisses…'));
    else {
      var grille = el('div', 'cases');
      caisses.forEach(function (c, i) { grille.appendChild(carte(c, i)); });
      body.appendChild(grille);
    }
    actualiserSolde();
  }

  function animation(op) {
    var scene = el('div', 'rewards');
    var liste = el('div', op.count > 1 ? 'multi' : 'single');
    for (var i = 0; i < op.count; i++) {
      var img = image(op.c, 'unlock');
      img.style.setProperty('--ix', i);
      liste.appendChild(img);
    }
    scene.appendChild(liste);
    scene.appendChild(el('h2', '', 'Ouverture en cours…'));
    body.appendChild(scene);
  }

  // Attendre à la fois la fin de l'animation et la réponse du serveur.
  function terminer(op) {
    if (enCours !== op || !op.fini || !op.res) return;
    bilan = op;
    enCours = null;
    rendre();
  }

  function ouvrir(c, count) {
    if (enCours || c.soon || (solde() !== null && solde() < c.price * count)) return;
    bilan = null;
    var op = { c: c, count: count };
    enCours = op;
    rendre();
    window.setTimeout(function () {
      op.fini = true;
      terminer(op);
    }, window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 0 : 1300 + 95 * (count - 1));
    garde = window.setTimeout(function () {
      if (enCours !== op) return;
      enCours = null;
      rendre();
      Lobby.send('hubEconomy');
      Lobby.toast('Réponse tardive. Vérifie ton inventaire avant de réessayer.', 'error');
    }, 15000);
    Lobby.send('hubOpenCrate', { id: c.id, count: count });
  }

  function retour() {
    var b = el('button', 'is-ghost', 'CONTINUER');
    b.type = 'button';
    b.addEventListener('click', function () { bilan = null; rendre(); });
    return b;
  }

  function gains() {
    var scene = el('div', 'rewards');
    var res = bilan.res;
    var titre = el('h2', '', res.items.length > 1 ? 'Tes ' : 'Ton ');
    titre.appendChild(el('span', '', res.items.length > 1 ? res.items.length + ' gains' : 'gain'));
    scene.appendChild(titre);
    var liste = el('div', 'prizes');
    liste.style.setProperty('--n', res.items.length);
    res.items.forEach(function (item, i) {
      var card = el('article', 'prize crate-win rarity-' + item.rarity);
      card.style.setProperty('--ix', i);
      card.appendChild(el('span', 'tag', RARETES[item.rarity] || ''));
      card.appendChild(photo(item, 'crate-win-photo'));
      if (window.SolCard) window.SolCard(card, item, false);
      var nom = el('h3', '', item.label);
      nom.title = item.label;
      card.appendChild(nom);
      var statut = item.kind === 'vehicule' ? 'Ajouté au garage' : 'Ajouté au casier';
      if (item.failed || item.duplicate) statut = (item.failed ? 'Non remis' : 'Doublon') + '  +' + format(item.refund) + ' trèfles';
      card.appendChild(el('p', 'mono' + (item.failed || item.duplicate ? ' duplicate' : ''), statut));
      liste.appendChild(card);
    });
    scene.appendChild(liste);
    if (res.refund > 0) scene.appendChild(el('p', '', format(res.refund) + ' trèfles remboursés'));
    scene.appendChild(el('div', 'actions big'));
    body.appendChild(scene);
    if (!bilan.confirme && Number.isSafeInteger(res.receipt) && res.receipt > 0) {
      bilan.confirme = true;
      dernierRecuAffiche = res.receipt;
      Lobby.send('hubReceipt', { id: res.receipt });
    }
  }

  function catalogue(id) {
    return (caisses || []).find(function (c) { return c.id === id; });
  }

  window.Hub.register('crates', 'CAISSES', function (node, head) {
    body = node;
    tools = head;
    rendre();
    Lobby.send('hubCrates');
    Lobby.send('hubEconomy');
  });

  Lobby.on('hubCrates', function (payload) {
    if (!payload || !Array.isArray(payload.crates)) return;
    caisses = payload.crates;
    if (payload.photos) Object.keys(payload.photos).forEach(function (k) { photos[k] = payload.photos[k]; });
    if (bilan) bilan.c = catalogue(bilan.res.crate);
    if (!enCours) rendre();
  });

  Lobby.on('hubCrateResult', function (payload) {
    if (!payload || !payload.crate) return;
    if (payload.reprise || (!enCours && Number.isSafeInteger(payload.receipt))) {
      if (!Array.isArray(payload.items) || !payload.items.length) return;
      // Un acquittement perdu déclenche une reprise du serveur. Répondre
      // sans remettre le gain à l'écran ni lancer un second achat.
      if (dernierRecuAffiche !== null && payload.receipt === dernierRecuAffiche) {
        Lobby.send('hubReceipt', { id: dernierRecuAffiche });
        if (enCours && payload.reprise) {
          window.clearTimeout(garde);
          enCours = null;
          rendre();
          Lobby.toast('Confirmation du reçu précédent renvoyée. Relance la nouvelle ouverture.', 'info');
        }
        return;
      }
      if (bilan && bilan.res.receipt === payload.receipt && !enCours) return;
      window.clearTimeout(garde);
      enCours = null;
      bilan = { c: catalogue(payload.crate), count: payload.items.length, res: payload };
      if (!visible()) Lobby.toast('Le résultat de ta caisse est disponible dans CAISSES.', 'info');
      rendre();
      return;
    }
    if (!enCours || payload.crate !== enCours.c.id) return;
    window.clearTimeout(garde);
    if (!Array.isArray(payload.items) || !payload.items.length) {
      enCours = null;
      rendre();
      return;
    }
    enCours.res = payload;
    terminer(enCours);
  });

  Lobby.on('hubEconomy', function () {
    if (bilan || enCours) actualiserSolde();
    else rendre();
  });

  Lobby.on('hubError', function () {
    if (!enCours || enCours.res) return;
    window.clearTimeout(garde);
    enCours = null;
    rendre();
  });
})();
