/* Onglet BOUTIQUE du lobby : packs d'armes et de voitures, payés en coins.
   Vue enregistrée dans hub.js (Hub.register), calquée sur crates.js.
   Données : gf_stats/boutique.lua via hub.lua (hubBoutique : { packs, balance,
   storeUrl } — hub.lua ajoute les photos et retire le contenu des packs ;
   hubBoutiqueResult : { ok, id, balance, reason }, le solde voyage toujours).
   Les prix et refus (funds, owned, soon, grant, unknown) sont décidés par le
   serveur : cette vue ne fait que montrer et envoyer « hubBuyPack ».
   ES5 strict. */
(function () {
  'use strict';

  var Lobby = window.Lobby;
  if (!Lobby || typeof Lobby.el !== 'function' || !window.Hub) return;
  var el = Lobby.el;

  var ONGLETS = [{ id: 'armes', label: 'ARMES', kind: 'arme' }, { id: 'voitures', label: 'VOITURES', kind: 'vehicule' }];

  var body = null;
  var packs = null;
  var balance = null;
  var onglet = 'armes';
  var enCours = null; // id du pack pendant un achat
  var achetes = {};    // ids achetés depuis l'ouverture de la page
  var garde = null;    // minuteur de la garde d'achat (null hors achat)
  var DELAI_REPONSE_ACHAT = 12000; // ms sans réponse du serveur : les boutons se rallument

  function format(n) { return window.GfCoin ? window.GfCoin.format(n) : String(n); }
  function visible() { return body && window.Hub.current() === 'boutique'; }
  function pack(id) {
    var trouve = null;
    (packs || []).forEach(function (p) { if (p.id === id) trouve = p; });
    return trouve;
  }

  function prix(n) {
    var p = el('span', 'shop-price');
    p.appendChild(window.GfCoin.icon());
    p.appendChild(el('span', null, format(n)));
    return p;
  }

  function visuel(p) {
    var box = el('div', 'shop-visual');
    box.appendChild(el('span', 'shop-rays'));
    box.appendChild(el('span', 'shop-halo'));
    if (p.photo) {
      var img = el('img', 'shop-photo');
      img.src = p.photo;
      img.alt = '';
      box.appendChild(img);
    } else {
      box.appendChild(el('span', 'shop-noimg', p.kind === 'vehicule' ? 'VOITURE' : 'ARME'));
    }
    return box;
  }

  function bouton(p) {
    var b = el('button', 'shop-buy');
    b.type = 'button';
    if (p.owned) {
      b.classList.add('is-owned');
      b.disabled = true;
      b.appendChild(Lobby.icon('check'));
      b.appendChild(el('span', null, 'DÉJÀ POSSÉDÉ'));
      return b;
    }
    var manque = balance !== null && balance < p.price;
    if (manque) {
      b.disabled = true;
      b.title = 'Il te manque ' + format(p.price - balance) + ' coins.';
      b.appendChild(el('span', null, 'COINS INSUFFISANTS'));
      return b;
    }
    b.disabled = enCours !== null;
    if (enCours === p.id) b.appendChild(el('span', null, 'ACHAT EN COURS…'));
    else {
      b.appendChild(el('span', null, 'ACHETER'));
      b.appendChild(window.GfCoin.icon());
      b.appendChild(el('span', null, format(p.price)));
    }
    b.addEventListener('click', function () { acheter(p); });
    return b;
  }

  function carte(p) {
    var classes = 'shop-card';
    if (p.owned) classes += ' is-owned';
    if (p.soon) classes += ' is-soon';
    if (achetes[p.id]) classes += ' is-bought';
    var card = el('article', classes);
    card.setAttribute('data-kind', p.kind);
    if (window.SolCard) window.SolCard(card, p.content);
    if (p.owned) card.appendChild(el('span', 'shop-chip shop-chip--owned', 'POSSÉDÉ'));
    if (achetes[p.id]) card.appendChild(el('span', 'shop-chip shop-chip--bought', 'ACHETÉ'));
    if (p.soon) card.appendChild(el('span', 'shop-chip shop-chip--soon', 'BIENTÔT'));
    card.appendChild(visuel(p));
    card.appendChild(el('p', 'shop-kind', p.kind === 'vehicule' ? 'VOITURE' : 'PACK ARMES'));
    card.appendChild(el('strong', 'shop-name', p.label));
    if (p.description) card.appendChild(el('p', 'shop-desc', p.description));
    card.appendChild(prix(p.price));
    var actions = el('div', 'shop-actions');
    if (p.soon) actions.appendChild(el('p', 'shop-soon', 'BIENTÔT'));
    else actions.appendChild(bouton(p));
    card.appendChild(actions);
    return card;
  }

  function onglets() {
    var row = el('div', 'hub-tabs');
    ONGLETS.forEach(function (t) {
      var b = el('button', 'hub-tab' + (onglet === t.id ? ' is-active' : ''), t.label);
      b.type = 'button';
      b.addEventListener('click', function () {
        if (onglet === t.id) return;
        onglet = t.id;
        rendre();
      });
      row.appendChild(b);
    });
    return row;
  }

  function rendre() {
    if (!visible()) return;
    body.replaceChildren();
    var head = el('div', 'shop-head');
    head.appendChild(el('p', 'shop-intro', 'Dépense tes coins dans les packs du serveur : armes custom livrées ' +
      'dans ton casier, voitures livrées dans ton garage. Chaque pack est visible en entier avant l’achat — aucun tirage au sort.'));
    var side = el('div', 'shop-side');
    var solde = el('div', 'shop-balance');
    solde.appendChild(el('span', 'label', 'SOLDE'));
    solde.appendChild(window.GfCoin.icon());
    solde.appendChild(el('span', 'shop-balance-value', balance === null ? '—' : format(balance)));
    side.appendChild(solde);
    var more = el('div', 'shop-more-wrap');
    var lien = el('button', 'shop-more', 'OBTENIR DES COINS');
    lien.type = 'button';
    lien.disabled = true;
    lien.title = 'En v1, aucun achat en ligne : les coins sont crédités par l’équipe du serveur.';
    more.appendChild(lien);
    more.appendChild(el('p', 'shop-more-sub', 'LIEN BOUTIQUE EN LIGNE — BIENTÔT'));
    side.appendChild(more);
    head.appendChild(side);
    body.appendChild(head);
    body.appendChild(onglets());
    if (!packs) {
      body.appendChild(el('p', 'hub-empty', 'Chargement des packs…'));
      return;
    }
    var kind = onglet === 'voitures' ? 'vehicule' : 'arme';
    var grille = el('div', 'shop-grid');
    var visibles = 0;
    packs.forEach(function (p) {
      if (p.kind !== kind) return;
      visibles += 1;
      grille.appendChild(carte(p));
    });
    body.appendChild(grille);
    if (!visibles) body.appendChild(el('p', 'hub-empty', 'Aucun pack dans cette catégorie.'));
    body.appendChild(el('p', 'shop-foot', 'v1 — aucun achat contre de l’argent réel · les coins sont crédités par ' +
      'l’équipe du serveur (commande admin) · lien tebex : bientôt'));
  }

  /* Garde d'achat : le serveur répond toujours, mais une réponse peut ne jamais
     arriver ; sans elle, les boutons resteraient bloqués sur « ACHAT EN COURS ».
     Au bout de DELAI_REPONSE_ACHAT, on rend la main, on prévient le joueur et on
     redemande le catalogue. Toute réponse ou erreur du serveur l'annule. */
  function annulerGarde() {
    if (garde !== null) window.clearTimeout(garde);
    garde = null;
  }

  function armerGarde() {
    annulerGarde();
    garde = window.setTimeout(function () {
      garde = null;
      if (enCours === null) return;
      enCours = null;
      Lobby.toast('Pas de réponse, réessaie.', 'error');
      Lobby.send('hubBoutique');
      rendre();
    }, DELAI_REPONSE_ACHAT);
  }

  function acheter(p) {
    if (enCours || p.soon || p.owned) return;
    if (balance !== null && balance < p.price) return;
    enCours = p.id;
    rendre();
    Lobby.send('hubBuyPack', { id: p.id });
    armerGarde();
  }

  window.Hub.register('boutique', 'BOUTIQUE', function (node) {
    body = node;
    achetes = {};
    enCours = null;
    annulerGarde();
    rendre();
    Lobby.send('hubBoutique');
  });

  Lobby.on('hubBoutique', function (payload) {
    if (!payload || !Array.isArray(payload.packs)) return;
    packs = payload.packs;
    if (typeof payload.balance === 'number') balance = payload.balance;
    // Solde en panne : on garde le dernier solde connu (jamais un faux 0) et on le dit.
    else if (payload.error && visible()) Lobby.toast('Solde indisponible — réessaie dans un instant.', 'error');
    if (!enCours) rendre();
  });

  Lobby.on('hubBoutiqueResult', function (payload) {
    annulerGarde();
    enCours = null;
    if (!payload || typeof payload !== 'object') { rendre(); return; }
    var p = pack(payload.id);
    if (typeof payload.balance === 'number') balance = payload.balance;
    if (payload.ok) {
      achetes[payload.id] = true;
      if (p) p.owned = true;
      var suite = p && p.kind === 'vehicule' ? ' livré dans ton garage.' : ' ajouté à ton casier.';
      if (p) Lobby.toast('Pack acheté — ' + p.label + suite + ' −' + format(p.price) + ' COINS · SOLDE ' + format(balance), 'success');
    } else if (payload.reason === 'owned') {
      if (p) p.owned = true;
      Lobby.toast(p ? p.label + ' est déjà à toi — aucun débit.' : 'Pack déjà possédé — aucun débit.', 'info');
    } else if (payload.reason === 'funds') {
      var manque = p && balance !== null ? p.price - balance : null;
      Lobby.toast('Pas assez de coins' + (p ? ' pour ' + p.label : '') + (manque !== null && manque > 0
        ? ' — il te manque ' + format(manque) + ' coins.' : '.') + ' ACHAT REFUSÉ · AUCUN DÉBIT', 'error');
    } else if (payload.reason === 'grant') {
      Lobby.toast('Livraison impossible — achat annulé et remboursé.', 'error');
    } else if (payload.reason === 'refund') {
      Lobby.toast('Livraison impossible et remboursement en échec — signale-le à un administrateur.', 'error');
    } else if (payload.reason === 'error') {
      Lobby.toast('Achat impossible — erreur côté serveur. Réessaie dans un instant.', 'error');
    } else if (payload.reason === 'soon') {
      Lobby.toast('Bientôt disponible.', 'info');
    } else {
      Lobby.toast('Achat refusé par le serveur.', 'error');
    }
    rendre();
  });

  Lobby.on('hubError', function () {
    annulerGarde();
    if (!enCours) return;
    enCours = null;
    rendre();
  });
})();
