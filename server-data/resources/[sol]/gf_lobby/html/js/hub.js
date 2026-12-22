/* Pages du lobby. Données et actions transmises par hub.lua. */
(function () {
  'use strict';

  var Lobby = window.Lobby;
  if (!Lobby || typeof Lobby.el !== 'function') return;
  var el = Lobby.el;

  var GEAR = '<svg viewBox="0 0 24 24" fill="none" aria-hidden="true"><path d="M12 15.2a3.2 3.2 0 1 0 0-6.4 3.2 3.2 0 0 0 0 6.4Z" stroke="currentColor" stroke-width="1.7"/><path d="M19.4 13.5a7.8 7.8 0 0 0 0-3l2-1.6-2-3.4-2.4.9a7.6 7.6 0 0 0-2.6-1.5L14 2.4h-4l-.4 2.5A7.6 7.6 0 0 0 7 6.4l-2.4-.9-2 3.4 2 1.6a7.8 7.8 0 0 0 0 3l-2 1.6 2 3.4 2.4-.9a7.6 7.6 0 0 0 2.6 1.5l.4 2.5h4l.4-2.5a7.6 7.6 0 0 0 2.6-1.5l2.4.9 2-3.4-2-1.6Z" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round"/></svg>';
  var ORDER = ['Fusil d\'assaut', 'Mitraillette', 'Fusil à pompe', 'Pistolet', 'Précision'];
  var HEX = /^#[0-9a-f]{6}$/i;
  var TITLES = { inventory: 'INVENTAIRE', leaderboard: 'LEADERBOARD', friends: 'AMIS', settings: 'PARAMÈTRES' };

  var root = null;
  var titleNode = null;
  var tabsNode = null;
  var body = null;
  var view = null;
  var invTab = 'weapons';
  var locker = null;
  var photos = {};
  var vehiclePhotos = {};
  var vehicleText = '';
  var RARITY = { commun: 'COMMUN', rare: 'RARE', epique: 'ÉPIQUE', legendaire: 'LÉGENDAIRE' };
  var coloris = {};
  var chosen = {};
  var filter = { text: '', category: '' };
  var searchTimer = null;
  function norm(text) {
    return String(text || '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
  }
  function iconNode(name) {
    if (name === 'gear') {
      var span = el('span', 'hub-icon');
      span.innerHTML = GEAR; // constante locale, jamais de donnée reçue
      return span;
    }
    return Lobby.icon(name, 'hub-icon');
  }
  function button(className, text, onClick) {
    var b = el('button', className, text);
    b.type = 'button';
    if (onClick) b.addEventListener('click', onClick);
    return b;
  }
  function empty(text) {
    return el('p', 'hub-empty', text);
  }

  // ------------------------------------------------------------ fenêtre
  var tools, footer;
  function selectPage(name) {
    document.querySelectorAll('#main-nav [data-hub]').forEach(function (tab) {
      if (tab.getAttribute('data-hub') === name) tab.setAttribute('aria-current', 'page');
      else tab.removeAttribute('aria-current');
    });
  }
  function build() {
    if (root) return;
    var host = document.querySelector('#lobby-chrome') || document.body;
    root = el('div', 'hub-backdrop hidden');
    var panel = el('div', 'hub-panel');
    panel.setAttribute('role', 'region');
    panel.setAttribute('aria-labelledby', 'hub-title');
    var head = el('div', 'hub-head');
    titleNode = el('h2', 'hub-title', '');
    head.appendChild(titleNode);
    titleNode.id = 'hub-title';
    panel.appendChild(head);
    tabsNode = el('div', 'hub-tabs');
    head.appendChild(tabsNode);
    tools = el('div', 'hub-tools');
    head.appendChild(tools);
    body = el('div', 'hub-body');
    panel.appendChild(body);
    var foot = el('footer', 'hub-foot');
    footer = el('span');
    foot.appendChild(footer);
    foot.appendChild(button('hub-return', 'ÉCHAP   /   ACCUEIL', closeHub));
    panel.appendChild(foot);
    root.appendChild(panel);
    document.addEventListener('keydown', function (event) {
      if (event.key === 'Escape' && root && !root.classList.contains('hidden')) {
        event.preventDefault();
        closeHub();
      }
    });
    host.appendChild(root);
  }

  // Vues ajoutées par d'autres fichiers (crates.js) : { title, show(body) }.
  var extraViews = {};
  function open(name) {
    if (!TITLES[name] && !extraViews[name]) return;
    build();
    window.SolProfile.close();
    if (view === 'inventory' && lockerTab(invTab) && name !== 'inventory') Lobby.send('hubLockerClosed');
    if (name !== view) { clearTimeout(searchTimer); body.replaceChildren(); }
    selectPage(name);
    tools.replaceChildren();
    footer.textContent = name === 'crates' ? 'Doublons   /   50 % du prix remboursé' :
      name === 'leaderboard' ? 'SOL PVP   /   Victoires en attaque de zone' : 'SOL PVP   /   ' + (TITLES[name] || extraViews[name].title);
    body.scrollTop = 0;
    view = name;
    document.body.setAttribute('data-hub', name); // onglet du haut surligné (finitions.css)
    titleNode.textContent = TITLES[name] || extraViews[name].title;
    root.classList.remove('hidden');
    if (name === 'inventory') showInventory(invTab);
    else if (name === 'leaderboard') showLeaderboard();
    else if (name === 'friends') showFriends();
    else if (extraViews[name]) { setTabs([], null, null); body.replaceChildren(); extraViews[name].show(body, tools); }
    else showSettings();
  }
  function register(name, title, show) {
    if (typeof name === 'string' && typeof show === 'function') extraViews[name] = { title: title, show: show };
  }
  function current() { return view; }
  function closeHub() {
    if (!root || root.classList.contains('hidden')) return;
    window.SolProfile.close();
    root.classList.add('hidden');
    if (view === 'inventory' && lockerTab(invTab)) Lobby.send('hubLockerClosed');
    selectPage('home');
    var accueil = document.querySelector('#main-nav [data-hub=home]');
    if (accueil) accueil.focus({ preventScroll: true });
    view = null;
    document.body.removeAttribute('data-hub');
  }
  function setTabs(list, active, onPick) {
    tabsNode.replaceChildren();
    tabsNode.classList.toggle('hidden', !list.length);
    list.forEach(function (tab) {
      var b = button('hub-tab' + (tab.id === active ? ' is-active' : ''), tab.label, function () { onPick(tab.id); });
      tabsNode.appendChild(b);
    });
  }

  // ------------------------------------------------------------ inventaire
  var INV_TABS = [{ id: 'weapons', label: 'ARMES' }, { id: 'vehicles', label: 'VOITURES' }, { id: 'character', label: 'PERSONNAGE' }];
  function lockerTab(tab) { return tab === 'weapons' || tab === 'vehicles'; }
  function showInventory(tab) {
    if (lockerTab(invTab) && !lockerTab(tab)) Lobby.send('hubLockerClosed');
    invTab = tab;
    body.scrollTop = 0;
    setTabs(INV_TABS, tab, showInventory);
    body.replaceChildren();
    if (tab === 'weapons') {
      // Dernier casier connu affiché tout de suite, rafraîchi en arrière-plan.
      if (locker) renderWeapons();
      else body.appendChild(empty('Chargement de tes armes…'));
      Lobby.send('hubLocker');
    } else if (tab === 'vehicles') {
      if (locker) renderVehicles();
      else body.appendChild(empty('Chargement de tes voitures…'));
      Lobby.send('hubLocker');
    } else {
      var perso = el('div', 'hub-perso');
      var texte = el('div');
      texte.appendChild(el('h3', 'hub-perso-title', 'Ton personnage'));
      texte.appendChild(el('p', 'hub-text', 'Modifie le visage, la coiffure, la tenue et les accessoires de ton personnage.'));
      perso.appendChild(texte);
      perso.appendChild(button('btn primary', 'MODIFIER MON PERSONNAGE', function () {
        closeHub();
        if (window.Creator && typeof window.Creator.openEdit === 'function') window.Creator.openEdit();
      }));
      body.appendChild(perso);
    }
  }
  function families(weapons) {
    var groups = [];
    var byFamily = {};
    weapons.forEach(function (weapon) {
      var entry = coloris[weapon.name];
      var fam = entry && typeof entry.famille === 'string' && HEX.test(entry.couleur) ? entry.famille : null;
      if (fam && byFamily[fam]) { byFamily[fam].members.push(weapon); return; }
      var group = { family: fam, members: [weapon] };
      if (fam) byFamily[fam] = group;
      groups.push(group);
    });
    return groups;
  }

  function weaponCard(group, weapon, slots) {
    var slot = slots[1] === weapon.id ? 1 : slots[2] === weapon.id ? 2 : 0;
    var card = el('div', 'hub-card' + (slot ? ' is-equipped' : ''));
    if (slot) card.appendChild(el('span', 'hub-card-slot', 'ARME ' + slot));
    if (photos[weapon.name]) {
      var img = el('img', 'hub-photo');
      img.src = photos[weapon.name];
      img.alt = '';
      card.appendChild(img);
    } else {
      card.appendChild(el('div', 'hub-photo hub-placeholder', 'ARME'));
    }
    card.appendChild(el('strong', 'hub-card-name', weapon.label || weapon.name));
    card.appendChild(el('span', 'hub-card-meta', weapon.category || ''));
    if (window.SolCard) window.SolCard(card, weapon);
    var rank = card.querySelector('.sol-rank');
    if (rank) card.style.setProperty('--rarity', rank.style.color);
    if (group.members.length > 1) {
      var row = el('div', 'hub-swatches');
      group.members.forEach(function (other) {
        var dot = button('hub-swatch' + (other === weapon ? ' is-active' : ''), '', function () {
          chosen[group.family] = other.name;
          renderWeapons();
        });
        dot.style.backgroundColor = coloris[other.name].couleur;
        dot.title = other.label || other.name;
        dot.setAttribute('aria-label', 'Coloris ' + dot.title);
        row.appendChild(dot);
      });
      card.appendChild(row);
    }
    var actions = el('div', 'hub-card-actions');
    [1, 2].forEach(function (slot) {
      var on = slots[slot] === weapon.id;
      var other = slot === 1 ? 2 : 1;
      // Une seule couleur d'une même arme à la fois (refusé aussi par gf_inventory).
      var taken = !on && group.members.some(function (w) { return w !== weapon && w.id === slots[other]; });
      var label = on ? 'ÉQUIPÉE ' + slot : taken ? 'DÉJÀ EN ' + other : 'EMPLACEMENT ' + slot;
      var b = button('btn small' + (on ? ' primary' : ' ghost'), label, function () {
        equip(slot, weapon.id);
      });
      b.disabled = on || taken;
      if (taken) b.title = 'Cette arme est déjà équipée dans une autre couleur en emplacement ' + other + '.';
      actions.appendChild(b);
    });
    card.appendChild(actions);
    if (weapon.accessories && Object.keys(weapon.accessories).some(function (kind) {
      return !weapon.accessories[kind].hidden;
    })) {
      var extra = el('div', 'hub-card-actions');
      extra.appendChild(button('btn small ghost', 'ACCESSOIRES', function () {
        Lobby.send('hubAccessories', { id: weapon.id });
      }));
      card.appendChild(extra);
    }
    return card;
  }

  // Équipement : affiché tout de suite, puis confirmé par le casier renvoyé par
  // gf_inventory. Le serveur ignore une action moins de 300 ms après la
  // précédente (ouverture du casier comprise) : sans confirmation, on renvoie
  // la demande une fois, puis on redemande le casier pour afficher le vrai état.
  var pending = null; // { slot, id, timer, tries }

  function applyPending() {
    if (!pending || !locker) return;
    var key = 'slot' + pending.slot;
    var otherKey = pending.slot === 1 ? 'slot2' : 'slot1';
    if (locker[otherKey] === pending.id) locker[otherKey] = locker[key];
    locker[key] = pending.id;
  }

  function checkPending() {
    if (!pending) return;
    if (pending.tries < 1) {
      pending.tries += 1;
      Lobby.send('hubEquip', { slot: pending.slot, id: pending.id });
      pending.timer = setTimeout(checkPending, 900);
    } else {
      pending = null;
      Lobby.send('hubLocker');
    }
  }

  function equip(slot, id) {
    if (!locker) return;
    if (pending) clearTimeout(pending.timer);
    pending = { slot: slot, id: id, tries: 0 };
    applyPending();
    renderWeapons();
    Lobby.send('hubEquip', { slot: slot, id: id });
    pending.timer = setTimeout(checkPending, 700);
  }

  function renderWeapons() {
    if (view !== 'inventory' || invTab !== 'weapons' || !locker) return;
    var scroll = body.scrollTop;
    var weapons = Array.isArray(locker.weapons) ? locker.weapons : [];
    var slots = { 1: locker.slot1, 2: locker.slot2 };
    var groups = families(weapons);
    var counts = { '': groups.length };
    var cats = [];
    groups.forEach(function (g) {
      var c = g.members[0].category || 'Autre';
      if (!(c in counts)) { counts[c] = 0; cats.push(c); }
      counts[c] += 1;
    });
    if (!(filter.category in counts)) filter.category = '';
    cats.sort(function (a, b) {
      var ia = ORDER.indexOf(a), ib = ORDER.indexOf(b);
      return (ia < 0 ? 99 : ia) - (ib < 0 ? 99 : ib) || a.localeCompare(b);
    });

    body.replaceChildren();
    var bar = el('div', 'hub-toolbar');
    var search = el('input', 'hub-search');
    search.type = 'search';
    search.placeholder = 'Rechercher une arme…';
    search.value = filter.text;
    search.addEventListener('input', function () { filter.text = search.value; renderWeapons(); refocus(); });
    bar.appendChild(search);
    var chips = el('div', 'hub-chips');
    [''].concat(cats).forEach(function (c) {
      chips.appendChild(button('hub-chip' + (c === filter.category ? ' is-active' : ''), (c || 'Toutes') + ' (' + counts[c] + ')', function () {
        filter.category = c;
        renderWeapons();
      }));
    });
    bar.appendChild(chips);
    body.appendChild(bar);

    var grid = el('div', 'hub-grid');
    var query = norm(filter.text).trim();
    groups.forEach(function (group) {
      if (filter.category && (group.members[0].category || 'Autre') !== filter.category) return;
      var matches = group.members.filter(function (w) { return !query || norm(w.label || w.name).indexOf(query) >= 0; });
      if (!matches.length) return;
      var names = group.members.map(function (w) { return w.name; });
      var shown = group.members[names.indexOf(chosen[group.family])] ||
        group.members.find(function (w) { return w.id === slots[1] || w.id === slots[2]; }) || group.members[0];
      if (query && matches.indexOf(shown) < 0) shown = matches[0];
      grid.appendChild(weaponCard(group, shown, slots));
    });
    if (!weapons.length) body.appendChild(empty('Tu n’as encore aucune arme.'));
    else if (!grid.children.length) body.appendChild(empty('Aucune arme ne correspond.'));
    else body.appendChild(grid);
    body.scrollTop = scroll;

    function refocus() {
      var input = body.querySelector('.hub-search');
      if (input) { input.focus(); input.setSelectionRange(input.value.length, input.value.length); }
    }
  }

  // Onglet VOITURES : voitures du garage (gagnées en caisse ou données par un admin).
  function vehicleCard(car) {
    var card = el('div', 'hub-card hub-car rarity-' + (RARITY[car.rarete] ? car.rarete : 'rare') + (car.equipped ? ' is-equipped' : ''));
    if (car.equipped) card.appendChild(el('span', 'hub-card-slot', 'ÉQUIPÉE'));
    if (vehiclePhotos[car.model]) {
      var img = el('img', 'hub-photo');
      img.src = vehiclePhotos[car.model];
      img.alt = '';
      card.appendChild(img);
    } else {
      card.appendChild(el('div', 'hub-photo hub-placeholder', 'VOITURE'));
    }
    card.appendChild(el('strong', 'hub-card-name', car.label || car.model));
    card.appendChild(el('span', 'hub-card-meta', car.marque || ''));
    card.appendChild(el('span', 'hub-car-rarity', car.origine ? 'D’ORIGINE' : (RARITY[car.rarete] || RARITY.rare)));
    var actions = el('div', 'hub-card-actions');
    // Voiture des modes (redzone, attaque) : une seule équipée, confirmée par le
    // casier que gf_inventory renvoie.
    var equip = button('btn small' + (car.equipped ? ' primary' : ' ghost'), car.equipped ? 'ÉQUIPÉE' : 'ÉQUIPER', function () {
      Lobby.send('hubEquipVehicle', { model: car.model });
    });
    equip.disabled = car.equipped === true;
    actions.appendChild(equip);
    // Custom de cette voiture, sur le toit de la Maze Bank (monde privé).
    actions.appendChild(button('btn small ghost', 'CUSTOM', function () {
      Lobby.send('hubCustomVehicle', { model: car.model });
    }));
    card.appendChild(actions);
    return card;
  }

  var carFilter = '';
  function renderVehicles() {
    if (view !== 'inventory' || invTab !== 'vehicles' || !locker) return;
    var cars = Array.isArray(locker.vehicles) ? locker.vehicles : [];
    body.replaceChildren();
    if (!cars.length) {
      body.appendChild(empty('Garage indisponible pour le moment.'));
      return;
    }
    var bar = el('div', 'hub-toolbar');
    var search = el('input', 'hub-search');
    search.type = 'search';
    search.placeholder = 'Rechercher une voiture…';
    search.value = vehicleText;
    search.addEventListener('input', function () {
      vehicleText = search.value;
      renderVehicles();
      var input = body.querySelector('.hub-search');
      if (input) { input.focus(); input.setSelectionRange(input.value.length, input.value.length); }
    });
    bar.appendChild(search);
    var chips = el('div', 'hub-chips');
    if (!cars.some(function (car) { return car.rarete === carFilter; })) carFilter = '';
    [''].concat(Object.keys(RARITY)).forEach(function (key) {
      if (key && !cars.some(function (car) { return car.rarete === key; })) return;
      chips.appendChild(button('hub-chip' + (carFilter === key ? ' is-active' : ''), RARITY[key] || 'Toutes', function () {
        carFilter = key;
        renderVehicles();
      }));
    });
    bar.appendChild(chips);
    bar.appendChild(el('span', 'hub-card-meta', cars.length + (cars.length > 1 ? ' voitures' : ' voiture')));
    body.appendChild(bar);
    var query = norm(vehicleText).trim();
    var grid = el('div', 'hub-grid');
    cars.forEach(function (car) {
      if (carFilter && car.rarete !== carFilter) return;
      if (query && norm((car.label || car.model) + ' ' + (car.marque || '')).indexOf(query) < 0) return;
      grid.appendChild(vehicleCard(car));
    });
    body.appendChild(grid.children.length ? grid : empty('Aucune voiture ne correspond.'));
  }

  Lobby.on('hubLocker', function (payload) {
    locker = payload && payload.locker || null;
    if (pending && locker && locker['slot' + pending.slot] === pending.id) {
      clearTimeout(pending.timer);
      pending = null; // équipement confirmé par le serveur
    }
    applyPending();
    // Familles de coloris du menu Échap (scripts/coloris_armes.py), lues par hub.lua.
    if (payload && payload.coloris && typeof payload.coloris === 'object') coloris = payload.coloris;
    if (payload && payload.photos) {
      Object.keys(payload.photos).forEach(function (k) { photos[k] = payload.photos[k]; });
    }
    if (payload && payload.vehiclePhotos) {
      Object.keys(payload.vehiclePhotos).forEach(function (k) { vehiclePhotos[k] = payload.vehiclePhotos[k]; });
    }
    renderWeapons();
    renderVehicles();
  });

  // ------------------------------------------------------------ classement
  function crest(n) {
    var wing = '<path d="M75 41L7 23L24 42L67 54ZM66 60L24 48L39 64L65 72ZM65 78L40 70L56 84L78 91Z"/>';
    return '<svg viewBox="0 0 240 120" fill="currentColor">'+wing+'<g transform="translate(240 0) scale(-1 1)">'+wing+'</g><path d="M120 16L169 34L161 81L120 113L79 81L71 34Z" fill="#121619" stroke="currentColor" stroke-width="3"/><path d="M120 24L161 39L154 77L120 104L86 77L79 39Z" fill="currentColor" opacity=".17"/><text x="118" y="85" fill="currentColor" font-family="Sol" font-size="68" text-anchor="middle">'+n+'</text>'+(n===1?'<path d="M98 22L94 2L110 12L120 0L130 12L146 2L142 22Z"/>':'')+'</svg>';
  }

  function showLeaderboard() {
    setTabs([], null, null);
    body.replaceChildren(empty('Chargement du classement…'));
    Lobby.send('hubLeaderboard');
  }

  Lobby.on('hubLeaderboard', function (payload) {
    if (view !== 'leaderboard') return;
    var me = payload && payload.me;
    var top = Array.isArray(payload && payload.top) ? payload.top : [];
    tools.replaceChildren();
    tools.appendChild(el('span', 'mono', 'Attaque de zone'));
    if (me && me.rank) tools.appendChild(el('strong', 'green', 'Ton rang  #' + me.rank + '  /  ' + me.attackWins + ' victoires'));
    if (!top.length) { body.replaceChildren(empty('Aucune partie jouée pour l’instant.')); return; }
    var podium = el('div', 'podium');
    top.slice(0, 3).forEach(function (row, i) {
      var card = el('article', 'champ' + (i === 0 ? ' first' : ''));
      card.style.setProperty('--c', ['#ffcf65', '#cfdef3', '#ec9b68'][i]);
      card.setAttribute('data-no', '0' + (i + 1));
      card.innerHTML = crest(i + 1); // SVG local, indice borné de 1 à 3.
      if (me && me.rank === row.rank) card.appendChild(el('span', 'hub-card-slot', 'TOI'));
      var name = el('h2', '', row.name);
      name.title = row.name;
      card.appendChild(name);
      card.appendChild(el('p', '', row.attackWins + (row.attackWins > 1 ? ' VICTOIRES' : ' VICTOIRE')));
      card.appendChild(el('small', '', row.wins + ' victoires au total   /   ' + row.kills + ' éliminations'));
      window.SolProfile.bind(card, row);
      podium.appendChild(card);
    });
    body.replaceChildren(podium);
    if (top.length <= 3) return;
    var table = el('table', 'standings');
    var head = el('tr', 'line labels');
    ['Rang', 'Joueur', 'Victoires attaque', 'Victoires totales', 'Éliminations'].forEach(function (s) {
      head.appendChild(el('th', '', s));
    });
    var thead = el('thead');
    thead.appendChild(head);
    table.appendChild(thead);
    var rows = el('tbody');
    top.slice(3).forEach(function (row) {
      var mine = me && me.rank === row.rank;
      var tr = el('tr', 'line' + (mine ? ' me' : ''));
      [row.rank, row.name, row.attackWins, row.wins, row.kills].forEach(function (value, i) {
        var cell = el('td');
        cell.appendChild(el(i === 1 ? 'b' : 'span', '', String(value)));
        if (mine && i === 1) cell.appendChild(el('em', '', 'TOI'));
        tr.appendChild(cell);
      });
      window.SolProfile.bind(tr, row);
      rows.appendChild(tr);
    });
    table.appendChild(rows);
    body.appendChild(table);
  });

  // ------------------------------------------------------------ amis
  var friendsList = [];
  var results = [];

  function showFriends() {
    setTabs([], null, null);
    friendsList = [];
    results = [];
    renderFriends('');
    Lobby.send('hubFriends');
    Lobby.send('hubSearch', { query: '' });
  }

  function renderFriends(query) {
    if (view !== 'friends') return;
    var input = body.querySelector('.hub-search');
    var focused = input && document.activeElement === input;
    var text = input ? input.value : query;
    body.replaceChildren();
    var search = el('input', 'hub-search');
    search.type = 'search';
    search.placeholder = 'Rechercher un joueur connecté…';
    search.value = text;
    search.addEventListener('input', function () {
      clearTimeout(searchTimer);
      searchTimer = setTimeout(function () { Lobby.send('hubSearch', { query: search.value }); }, 250);
    });
    body.appendChild(search);

    body.appendChild(el('p', 'hub-section', 'JOUEURS CONNECTÉS'));
    if (!results.length) body.appendChild(empty('Aucun joueur trouvé.'));
    results.forEach(function (player) {
      var row = el('div', 'hub-row');
      row.appendChild(el('span', 'hub-row-name', player.name));
      var add = button('btn small' + (player.friend ? ' ghost' : ' primary'), player.friend ? 'AMI' : 'AJOUTER', function () {
        Lobby.send('hubAddFriend', { id: player.id });
      });
      add.disabled = player.friend === true;
      row.appendChild(add);
      body.appendChild(row);
    });

    body.appendChild(el('p', 'hub-section', 'MES AMIS (' + friendsList.length + ')'));
    if (!friendsList.length) body.appendChild(empty('Ajoute des joueurs pour les retrouver ici.'));
    friendsList.forEach(function (friend, index) {
      var row = el('div', 'hub-row');
      var dot = el('span', 'hub-dot' + (friend.online ? ' is-online' : ''));
      dot.title = friend.online ? 'En ligne' : 'Hors ligne';
      row.appendChild(dot);
      row.appendChild(el('span', 'hub-row-name', friend.name));
      row.appendChild(button('btn small ghost', 'RETIRER', function () {
        Lobby.send('hubRemoveFriend', { index: index + 1 });
      }));
      body.appendChild(row);
    });
    if (focused) { search.focus(); search.setSelectionRange(search.value.length, search.value.length); }
  }

  Lobby.on('hubFriends', function (payload) {
    friendsList = Array.isArray(payload) ? payload : [];
    Lobby.send('hubSearch', { query: (body && body.querySelector('.hub-search') || {}).value || '' });
    renderFriends('');
  });

  Lobby.on('hubSearch', function (payload) {
    results = Array.isArray(payload) ? payload : [];
    renderFriends('');
  });

  Lobby.on('hubError', function (payload) {
    if (typeof payload === 'string' && payload) Lobby.toast(payload, 'error');
  });

  // ------------------------------------------------------------ paramètres
  // Le panneau (parametres.js) dessine dans le corps ; sans lui, on le dit.
  function showSettings() {
    setTabs([], null, null);
    if (window.Parametres && typeof window.Parametres.afficher === 'function') {
      window.Parametres.afficher({
        Lobby: Lobby,
        body: body,
        setTabs: setTabs,
        musique: window.LobbyMusique,
        visible: function () { return view === 'settings'; }
      });
    } else {
      body.replaceChildren(empty('Paramètres indisponibles.'));
    }
  }

  // ------------------------------------------------------------ icônes du haut
  function mountIcons() {
    var bar = document.querySelector('#topbar');
    var status = document.querySelector('#topbar-status');
    if (!bar || document.querySelector('.hub-topicons')) return;
    var group = el('div', 'hub-topicons');
    [{ id: 'friends', icon: 'users', label: 'Amis' }, { id: 'settings', icon: 'gear', label: 'Paramètres' }].forEach(function (item) {
      var b = button('icon-btn hub-topicon', '', function () { open(item.id); });
      b.setAttribute('aria-label', item.label);
      b.title = item.label;
      b.appendChild(iconNode(item.icon));
      group.appendChild(b);
    });
    bar.insertBefore(group, status ? status.nextSibling : null);
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', mountIcons);
  else mountIcons();

  Lobby.on('close', closeHub);
  Lobby.on('launching', closeHub);
  window.Hub = { open: open, close: closeHub, register: register, current: current };
})();
