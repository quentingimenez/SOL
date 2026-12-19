/* Fiche publique commune au lobby et au classement. */
(function () {
  'use strict';
  var lobby = window.Lobby;
  var el = lobby.el;
  var panel = document.getElementById('profile-panel');
  var active, opener, timer, request = 0;
  var button = el('button', 'icon-btn hub-topicon profile-toggle');
  button.type = 'button';
  button.title = 'Mon profil';
  button.setAttribute('aria-label', button.title);
  button.setAttribute('aria-controls', panel.id);
  button.appendChild(lobby.icon('user'));

  function close() {
    clearTimeout(timer);
    active = null;
    panel.classList.add('hidden');
    button.setAttribute('aria-expanded', 'false');
    if (panel.contains(document.activeElement) && opener && opener.isConnected) opener.focus({ preventScroll: true });
  }

  function draw(person, stats, loading) {
    var members = lobby.state.party.members || [];
    var online = members.find(function (member) { return person.onlineId === member.id; });
    var name = person.displayName || person.name || 'Joueur';
    var head = el('div', 'profile-top');
    head.appendChild(window.GFAvatar.creer('profile-avatar', name.slice(0, 1).toUpperCase(),
      ((person.id || person.rank || 0) * 47 + 18) % 360, person.avatar || (online && online.avatar) || (person.cfx && person.cfx.avatar)));
    var identity = el('div', 'profile-identity');
    identity.appendChild(el('p', 'eyebrow', person.rank ? 'Classement  #' + person.rank : 'Profil  /  ID ' + person.id));
    var title = el('h2', 'profile-name', name);
    title.title = name;
    identity.appendChild(title);
    head.appendChild(identity);
    var dismiss = el('button', 'icon-btn profile-dismiss');
    dismiss.setAttribute('aria-label', 'Fermer le profil');
    dismiss.appendChild(lobby.icon('close'));
    dismiss.addEventListener('click', close);
    head.appendChild(dismiss);
    panel.replaceChildren(head);
    if (!stats) {
      panel.appendChild(el('p', 'profile-note', loading ? 'Chargement…' : 'Statistiques indisponibles'));
      return;
    }
    var list = el('dl', 'profile-stats');
    function stat(label, value) {
      var item = el('div', 'profile-stat');
      item.appendChild(el('dt', '', label));
      item.appendChild(el('dd', '', value == null ? '—' : String(value)));
      list.appendChild(item);
    }
    var kd = Number(stats.kills) / Math.max(1, Number(stats.deaths));
    stat('K/D', isFinite(kd) ? kd.toFixed(2) : null);
    stat('Victoires', stats.wins);
    stat('Éliminations', stats.kills);
    stat('Morts', stats.deaths);
    stat('Parties', stats.matches);
    if (stats.session != null) stat('Session', Math.floor(stats.session / 60) + ' min');
    else if (person.rank) stat('Victoires AZ', person.attackWins);
    else stat('Rôle', person.isLeader ? 'Chef' : 'Membre');
    panel.appendChild(list);
    var since = el('p', 'profile-note', 'Membre depuis');
    since.appendChild(el('strong', '', stats.memberSince || '—'));
    panel.appendChild(since);
    var weapons = stats.weapons || [];
    var slots = el('div', 'profile-slots');
    for (var i = 0; i < 2; i++) {
      var weapon = weapons[i];
      var card = el('div', 'profile-weapon');
      card.appendChild(el('small', '', 'ARME 0' + (i + 1)));
      if (weapon) {
        var image = el('img');
        image.alt = '';
        image.dataset.weapon = weapon.name;
        card.appendChild(image);
      }
      var label = el('strong', '', weapon ? weapon.label || weapon.name : '—');
      label.title = label.textContent;
      card.appendChild(label);
      slots.appendChild(card);
    }
    panel.appendChild(slots);
    if (weapons.length) lobby.send('hubProfilePhotos', { request: request, weapons: weapons });

  }

  function open(person, from) {
    if (!person) return;
    if (active && (person.rank ? person.rank === active.rank : person.id === active.id)) return close();
    clearTimeout(timer);
    opener = from;
    active = person;
    request++;
    panel.classList.remove('hidden');
    button.setAttribute('aria-expanded', String(person.id === lobby.state.me.id));
    if (person.rank) return draw(person, person, false);
    draw(person, null, true);
    // Regrouper les clics rapprochés. Une ancienne réponse ne remplace jamais la fiche courante.
    timer = setTimeout(function () {
      lobby.send('hubProfile', { id: person.id, request: request });
      timer = setTimeout(function () { draw(person, null, false); }, 5000);
    }, 160);
  }

  function bind(node, person) {
    node.tabIndex = 0;
    node.title = 'Profil de ' + person.name;
    node.addEventListener('click', function () { open(person, node); });
    node.addEventListener('keydown', function (e) {
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        open(person, node);
      }
    });
  }

  lobby.on('profilePhotos', function (data) {
    if (!active || !data || request !== data.request || !data.photos) return;
    panel.querySelectorAll('img[data-weapon]').forEach(function (image) {
      var url = data.photos[image.dataset.weapon];
      if (url) image.src = url;
    });
  });
  lobby.on('hubProfile', function (data) {
    if (!active || !data || data.request !== request || active.id !== data.id) return;
    clearTimeout(timer);
    draw(active, data.stats, false);
  });
  lobby.on('state', function (state) {
    if (active && !active.rank && !(state.party.members || []).some(function (m) { return m.id === active.id; })) close();
  });
  lobby.on('close', close);
  lobby.on('launching', close);
  document.addEventListener('keydown', function (e) {
    if (active && e.key === 'Escape') {
      e.preventDefault();
      e.stopImmediatePropagation();
      close();
    }
  }, true);
  document.addEventListener('pointerdown', function (e) {
    if (active && !panel.contains(e.target) && !e.target.closest('.profile-toggle,.squad-member-name-text,.champ,.line')) close();
  });
  button.addEventListener('click', function () { open(lobby.state.me, button); });
  function mount() {
    var group = document.querySelector('.hub-topicons');
    if (group) group.appendChild(button);
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', mount);
  else mount();
  close();
  window.SolProfile = { open: open, close: close, bind: bind };
})();
