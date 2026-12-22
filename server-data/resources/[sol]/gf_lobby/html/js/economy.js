/* Trèfles du lobby (monnaie du jeu) :
   - solde en haut à droite, avant les icônes Amis / Paramètres (clic : Caisses) ;
   - multiplicateur au-dessus de « MODES DE JEU » : palier actuel, temps de jeu,
     barre jusqu'au prochain palier et temps restant.
   Données : gf_stats/trefles.lua, relayées par hub.lua (message hubEconomy :
   { balance, mult, active, tierStart, nextAt, nextMult }, en secondes).
   Le temps défile ici chaque seconde ; le serveur reste la référence.
   ES5 strict, après hub.js. */
(function () {
  'use strict';

  var Lobby = window.Lobby;
  if (!Lobby || typeof Lobby.el !== 'function') return;
  var el = Lobby.el;

  var etat = null;
  var recuA = 0;
  var relance = false;
  var timer = null;
  var pill = null;
  var widget = null;
  var parts = {};

  function nombre(n) {
    var s = String(Math.max(0, Math.floor(Number(n) || 0)));
    return s.replace(/\B(?=(\d{3})+(?!\d))/g, ' ');
  }

  function deux(n) { return (n < 10 ? '0' : '') + n; }

  function duree(sec) {
    sec = Math.max(0, Math.floor(sec));
    var h = Math.floor(sec / 3600);
    var m = Math.floor((sec % 3600) / 60);
    if (h > 0) return h + ' h ' + deux(m);
    return m + ' min ' + deux(sec % 60);
  }

  function texteMult(v) { return 'x' + String(Number(v) || 1).replace('.', ','); }

  function mountPill() {
    if (pill) return;
    var group = document.querySelector('.hub-topicons');
    if (!group) return;
    pill = el('button', 'trefle-pill');
    pill.type = 'button';
    pill.title = 'Trèfles : gagnés en partie, à dépenser dans les caisses';
    pill.setAttribute('aria-label', 'Trèfles');
    pill.appendChild(window.GfTrefle.icon());
    parts.balance = el('span', 'trefle-balance', '—');
    pill.appendChild(parts.balance);
    pill.addEventListener('click', function () {
      if (window.Hub && typeof window.Hub.open === 'function') window.Hub.open('crates');
    });
    group.insertBefore(pill, group.firstChild);
  }

  function mountWidget() {
    if (widget) return;
    var modes = document.getElementById('modes-bar');
    if (!modes || !modes.parentNode) return;
    widget = el('section', 'panel trefle-mult');
    widget.setAttribute('aria-label', 'Multiplicateur de trèfles');
    widget.title = 'Joue sans interruption pour augmenter tes gains de trèfles. ' +
      'Absent plus de 5 minutes : le multiplicateur repart de x1.';

    var head = el('div', 'trefle-mult-head');
    var titre = el('div', 'trefle-mult-titre');
    titre.appendChild(el('p', 'eyebrow', 'Multiplicateur'));
    titre.appendChild(el('p', 'trefle-mult-label', 'Gains de trèfles'));
    head.appendChild(titre);
    var badge = el('div', 'trefle-mult-badge');
    badge.appendChild(window.GfTrefle.icon());
    parts.mult = el('strong', 'trefle-mult-value', 'x1');
    badge.appendChild(parts.mult);
    head.appendChild(badge);
    widget.appendChild(head);

    var track = el('div', 'trefle-mult-track');
    parts.fill = el('div', 'trefle-mult-fill');
    track.appendChild(parts.fill);
    widget.appendChild(track);

    var pied = el('div', 'trefle-mult-pied');
    parts.time = el('span', 'trefle-mult-time', '');
    parts.next = el('span', 'trefle-mult-next', '');
    pied.appendChild(parts.time);
    pied.appendChild(parts.next);
    widget.appendChild(pied);

    modes.parentNode.insertBefore(widget, modes);
  }

  function mount() {
    mountPill();
    mountWidget();
  }

  function render() {
    if (!etat || !widget) return;
    var active = (Number(etat.active) || 0) + (Date.now() - recuA) / 1000;
    var nextAt = Number(etat.nextAt) || 0;
    parts.time.textContent = 'Jeu ' + duree(active);
    if (!nextAt) {
      parts.fill.style.width = '100%';
      parts.next.textContent = 'Maximum atteint';
      return;
    }
    var debut = Number(etat.tierStart) || 0;
    var part = Math.min(1, Math.max(0, (active - debut) / Math.max(1, nextAt - debut)));
    parts.fill.style.width = (part * 100).toFixed(1) + '%';
    parts.next.textContent = texteMult(etat.nextMult) + ' dans ' + duree(nextAt - active);
    // Palier atteint : le serveur confirme le nouveau multiplicateur.
    if (active >= nextAt && !relance) {
      relance = true;
      Lobby.send('hubEconomy');
    }
  }

  function actualiser() {
    if (!etat || timer === null) return;
    if (parts.balance) parts.balance.textContent = nombre(etat.balance);
    if (parts.mult) parts.mult.textContent = texteMult(etat.mult);
    render();
  }

  Lobby.on('hubEconomy', function (payload) {
    if (!payload || typeof payload !== 'object') return;
    etat = payload;
    recuA = Date.now();
    relance = false;
    actualiser();
  });

  window.Trefles = {
    balance: function () { return etat ? Number(etat.balance) || 0 : null; },
    icon: window.GfTrefle.icon,
    format: nombre,
  };

  function start() {
    mount();
    if (!Lobby.state || timer !== null) return;
    timer = window.setInterval(render, 1000);
    // Un palier déjà franchi déclenche lui-même le relevé. Sinon, garder
    // sa confirmation armée même si le serveur ignore le relevé du retour.
    relance = false;
    actualiser();
    if (!relance) Lobby.send('hubEconomy');
  }

  Lobby.on('state', start);
  Lobby.on('close', function () {
    window.clearInterval(timer);
    timer = null;
  });

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start);
  else start();
})();
