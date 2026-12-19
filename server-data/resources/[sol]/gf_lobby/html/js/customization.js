/* Navigation persistante du lobby. */
(function () {
  'use strict';

  var Lobby = window.Lobby;
  if (!Lobby || typeof Lobby.el !== 'function') return;

  var el = Lobby.el;

  var TABS = [
    { id: 'home', hub: 'home', label: 'ACCUEIL', ariaLabel: 'Accueil et modes de jeu' },
    {
      id: 'inventory',
      label: 'INVENTAIRE',
      ariaLabel: 'Inventaire : armes, voitures et personnage',
      hub: 'inventory'
    },
    {
      id: 'crates',
      label: 'CAISSES',
      ariaLabel: 'Caisses : armes à gagner avec tes trèfles',
      hub: 'crates'
    },
    {
      id: 'shop',
      label: 'BOUTIQUE',
      ariaLabel: 'Boutique : packs d’armes et de voitures à échanger contre des coins',
      hub: 'boutique'
    },
    {
      id: 'pass',
      label: 'PASS DE COMBAT',
      ariaLabel: 'Pass de combat : paliers de la saison, pistes gratuite et premium',
      hub: 'pass'
    },
    {
      id: 'leaderboard',
      label: 'LEADERBOARD',
      ariaLabel: 'Classement des joueurs par victoires en attaque de zone',
      hub: 'leaderboard'
    }
  ];
  function open(id) {
    if (id === 'character' && window.Creator) return window.Creator.openEdit();
    if (!window.Hub) return;
    if (id === 'home') return window.Hub.close();
    TABS.forEach(function (tab) {
      if (tab.id === id) window.Hub.open(tab.hub);
    });
  }

  function mount() {
    var nav = document.querySelector('#main-nav');
    if (!nav || nav.childElementCount) return;
    TABS.forEach(function (tab) {
      var b = el('button', 'cust-tab cust-tab-live', tab.label);
      b.type = 'button';
      b.setAttribute('data-hub', tab.hub);
      b.setAttribute('aria-label', tab.ariaLabel);
      if (tab.id === 'home') b.setAttribute('aria-current', 'page');
      b.addEventListener('click', function () { open(tab.id); });
      nav.appendChild(b);
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', mount);
  else mount();
  window.Customization = { open: open, close: function () { open('home'); } };
})();
