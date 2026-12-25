/* Confirmation et vote. Les échéances et décomptes viennent du serveur. */
(function () {
  'use strict';
  const root = document.getElementById('match');
  if (!root) return;
  let state, deadline, timer, audio, pending = false;

  function sound(notes) {
    try {
      audio = audio || new AudioContext();
      if (audio.state === 'suspended') audio.resume().catch(() => {});
      notes.forEach((hz, i) => {
        const osc = audio.createOscillator(), gain = audio.createGain();
        const t = audio.currentTime + i * 0.085;
        osc.frequency.value = hz;
        gain.gain.setValueAtTime(0, t);
        gain.gain.linearRampToValueAtTime(0.085, t + 0.009);
        gain.gain.exponentialRampToValueAtTime(0.001, t + 0.23);
        osc.connect(gain).connect(audio.destination);
        osc.start(t);
        osc.stop(t + 0.24);
      });
    } catch (_) { /* Le vote reste utilisable sans sortie audio. */ }
  }

  function el(parent, tag, cls, label) {
    const node = document.createElement(tag);
    node.className = cls;
    if (label != null) node.textContent = label;
    parent.appendChild(node);
    return node;
  }

  function clock(host) {
    const ring = el(host, 'span', 'mm-ring');
    let last;
    function tick() {
      const ms = Math.max(0, deadline - performance.now());
      const seconds = Math.ceil(ms / 1000);
      if (last !== seconds && seconds <= 3 && seconds > 0) sound([550]);
      last = seconds;
      ring.style.setProperty('--arc', Math.min(100, ms / 100) + '%');
      ring.textContent = seconds;
    }
    tick();
    timer = setInterval(tick, 80);
  }

  function found(panel, s) {
    const header = el(panel, 'div', 'mm-row');
    const text = el(header, 'div', '');
    el(text, 'span', 'mm-label', s.mode === 'domination' ? 'DOMINATION' : 'ATTAQUE DE ZONE');
    el(text, 'h1', '', 'PARTIE TROUVÉE');
    clock(header);
    const line = el(panel, 'div', 'mm-row mm-score');
    el(line, 'span', '', 'JOUEURS PRÊTS');
    el(line, 'strong', '', s.ready + ' / ' + s.total);
    const bar = el(panel, 'div', 'mm-bar');
    for (let i = 0; i < s.total; i++) el(bar, 'i', i < s.ready ? 'on' : '');
    const btn = el(panel, 'button', s.accepted ? 'mm-ok' : 'mm-accept');
    if (!s.accepted) el(btn, 'kbd', '', 'ESPACE');
    el(btn, 'span', '', s.accepted ? '✓  TU ES PRÊT' : 'ACCEPTER');
    btn.disabled = s.accepted;
    btn.onclick = accept;
    el(panel, 'div', 'mm-hint', s.accepted ? 'En attente des autres joueurs…' : 'Sans réponse, tu quitteras la file.');
  }

  function accept() {
    if (!state || state.phase !== 'found' || state.accepted || pending || performance.now() >= deadline) return;
    pending = true;
    window.NUI.post('acceptMatch', { token: state.token }).finally(() => { pending = false; });
  }

  function preview(host, map) {
    const points = map.points || [];
    if (points.length) {
      const canvas = el(host, 'canvas', '');
      canvas.width = 900;
      canvas.height = 300;
      const ctx = canvas.getContext('2d');
      const xs = points.map(p => p.x), ys = points.map(p => p.y);
      const x = Math.min(...xs), y = Math.max(...ys);
      const w = Math.max(...xs) - x, h = y - Math.min(...ys);
      const scale = Math.min(650 / w, 232 / h);
      ctx.beginPath();
      points.forEach(p => ctx.lineTo(450 + (p.x - x - w / 2) * scale, 150 + (y - p.y - h / 2) * scale));
      ctx.closePath();
      ctx.fillStyle = '#ff34438c';
      ctx.strokeStyle = '#ff5364';
      ctx.lineWidth = 3;
      ctx.fill();
      ctx.stroke();
    }
    if (/^[a-zA-Z0-9_-]+$/.test(map.id)) {
      const img = new Image();
      img.onload = () => host.replaceChildren(img);
      img.alt = map.name;
      // Les deux plans vectoriels suivent les routes des captures GTA.
      // Les prochaines zones conservent le chargement automatique de leur photo.
      const plan = map.id === 'attack_1795564397_1746' || map.id === 'attack_1796088672_7584';
      img.src = 'img/zones/' + map.id + (plan ? '.svg' : '.png');
    }
  }

  function ballot(panel, s) {
    const header = el(panel, 'div', 'mm-row');
    const text = el(header, 'div', '');
    el(text, 'span', 'mm-label', (s.mode === 'domination' ? 'DOMINATION' : 'ATTAQUE DE ZONE') + '   /   ' + s.total + ' JOUEURS PRÊTS');
    el(text, 'h1', '', 'VOTE DE MAP');
    clock(header);
    const grid = el(panel, 'div', 'mm-grid');
    for (let i = 0; i < 9; i++) {
      const map = s.maps[i];
      if (!map) {
        el(grid, 'div', 'mm-empty', '0' + (i + 1));
        continue;
      }
      const card = el(grid, 'button', 'mm-map');
      preview(el(card, 'div', 'mm-photo'), map);
      el(card, 'span', 'mm-index', '0' + (i + 1));
      el(card, 'span', 'mm-mine', '✓ TON VOTE');
      const line = el(card, 'div', 'mm-row mm-meta');
      const desc = el(line, 'div', '');
      el(desc, 'strong', '', map.name);
      el(desc, 'span', '', map.district || 'Los Santos');
      el(line, 'b', '');
      card.onclick = () => window.NUI.post('voteMap', { id: map.id, token: s.token });
    }
    el(panel, 'div', 'mm-row mm-foot', 'Clique sur une carte pour voter. Clique à nouveau pour retirer ton vote.');
  }

  function clear() {
    clearInterval(timer);
    clearTimeout(timer);
    state = null;
    root.replaceChildren();
    root.classList.add('hidden');
  }

  function render(s) {
    const previous = state;
    if (s.phase === 'start') {
      sound([660,880,1320]);
      clear();
      return;
    }
    deadline = performance.now() + s.ms;
    if (s.phase === 'vote' && previous && previous.phase === 'vote' && previous.token === s.token) {
      s.maps = previous.maps;
      if (previous.mine !== s.mine) sound([740,988]);
    } else {
      clear();
      root.classList.remove('hidden');
      const panel = el(root, 'div', 'mm-' + s.phase);
      if (s.phase === 'found') {
        if (!previous || previous.token !== s.token) sound([440,660,880,1320]);
        else if (previous.ready < s.ready || previous.total < s.total) sound([880]);
        found(panel, s);
      } else if (s.phase === 'vote') {
        sound([660,990]);
        if (!s.maps) { clear(); return; }
        ballot(panel, s);
      } else {
        if (s.phase !== 'afk') { clear(); return; }
        el(panel, 'span', 'mm-label', s.mode === 'domination' ? 'DOMINATION' : 'ATTAQUE DE ZONE');
        el(panel, 'h1', '', 'DÉLAI DÉPASSÉ');
        el(panel, 'div', 'mm-hint', 'Ton escouade a quitté la file. Le chef peut relancer la recherche.');
        timer = setTimeout(clear, 2700);
        return;
      }
    }
    state = s;
    if (s.phase === 'vote') root.querySelectorAll('.mm-map').forEach((card, i) => {
      const id = s.maps[i].id, n = s.counts[id] || 0;
      card.setAttribute('aria-pressed', String(id === s.mine));
      card.querySelector('b').textContent = n + (n > 1 ? ' VOTES' : ' VOTE');
    });
  }

  window.addEventListener('keydown', e => {
    if (!state) return;
    e.stopImmediatePropagation();
    e.preventDefault();
    if (e.code === 'Space' && !e.repeat) accept();
  }, true);
  window.addEventListener('message', e => {
    if (!e.data) return;
    if (e.data.type === 'matchPrompt') render(e.data.data);
    if (e.data.type === 'close') clear();
  });
})();
