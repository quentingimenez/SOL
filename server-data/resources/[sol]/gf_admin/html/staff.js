(function () {
  'use strict';
  const $ = id => document.getElementById(id);
  const el = (tag, cls, text) => {
    const n = document.createElement(tag);
    n.className = cls;
    if (text !== undefined) n.textContent = text;
    return n;
  };
  const button = (text, fn, cls = 'btn') => {
    const n = el('button', cls, text);
    n.type = 'button';
    n.addEventListener('click', fn);
    return n;
  };
  const send = (path, data) => fetch('https://' + (typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'gf_admin') + '/' + path, {
    method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify(data)
  }).catch(() => {});
  function photo(j) {
    const img = el('img','portrait');
    img.alt = '';
    img.referrerPolicy = 'no-referrer';
    img.onerror = () => { img.onerror = null; img.src = 'sol-logo.png'; };
    img.src = /^https:\/\//.test(j.avatar) ? j.avatar : 'sol-logo.png';
    return img;
  }
  const opts = [
    ['vol','Noclip','Vol libre sur la terrasse · Maj pour accélérer','M3 11 21 3 13 21 10 14Z M10 14 21 3'],
    ['noms','Noms des joueurs','Afficher les pseudos au-dessus des joueurs','M2 12Q12 -3 22 12Q12 27 2 12Z M15 12A3 3 0 1 1 9 12A3 3 0 1 1 15 12'],
    ['sortie','Sortir de service','Revenir à l’accueil','M10 3H4V21H10 M9 12H22 M16 6L22 12 16 18']
  ];
  let capture, touches = {}, droits = {}, enLigne = [];
  const aide = 'Clique sur une touche pour la modifier. Retour arrière pour l’effacer.';
  for (const [action, label, desc, path] of opts) {
    const row = el('div','shortcut '+action);
    const ctrl = el('button','ctrl');
    ctrl.id = action === 'sortie' ? 'quitter-service' : 'ctrl-'+action;
    ctrl.innerHTML = '<svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round"><path d="'+path+'"/></svg>';
    const title = el('div','');
    title.append(el('strong','',label),el('small','',desc));
    ctrl.append(title,el('i','indicator',action === 'sortie' ? '›' : ''));
    if (action !== 'sortie') ctrl.onclick = () => send('raccourcis',{action});
    const bind = button('＋', () => {
      capture = action;
      $('key-help').textContent = 'Appuie sur une lettre, un chiffre ou une touche F. Échap pour annuler.';
      renderKeys();
    },'bind');
    bind.id = 'key-'+action;
    bind.setAttribute('aria-label','Raccourci pour '+label);
    row.append(ctrl,bind);
    $('shortcuts').append(row);
  }
  function renderKeys() {
    for (const [action] of opts) {
      const k = touches[action];
      $('key-'+action).textContent = action === capture ? '…' : !k ? '＋' : k >= 112 ? 'F'+(k-111) : String.fromCharCode(k);
      $('key-'+action).classList.toggle('waiting',capture === action);
    }
  }
  document.addEventListener('keydown', e => {
    if (!capture) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    if (e.repeat) return;
    const autres = {...touches};
    delete autres[capture];
    const k = e.key === 'Backspace' ? 0 : window.Identite.touche(e.key,autres);
    if (e.key !== 'Escape') {
      if (k === null) { $('key-help').textContent = 'Touche réservée, déjà prise ou non reconnue.'; return; }
      send('raccourcis',{action:capture,touche:k});
    }
    capture = null;
    $('key-help').textContent = aide;
    renderKeys();
  },true);
  document.addEventListener('click', e => {
    if (capture && !e.target.closest('.bind')) { capture = null; renderKeys(); $('key-help').textContent = aide; }
  },true);

  let seq = 0, timer;
  const attente = {}, actifs = {};
  function demander(zone, req) {
    const token = ++seq;
    attente[zone] = token;
    send('dossier',{...req,seq:token});
    setTimeout(() => {
      if (attente[zone] !== token) return;
      $(zone).textContent = 'Réponse indisponible. Réessaie dans un instant.';
      delete attente[zone];
    },5500);
  }
  function recherche() {
    clearTimeout(timer);
    timer = setTimeout(()=>demander('found',{action:'recherche',q:$('find-person').value}),220);
  }
  const panneau = zone => $(zone.replace('record','warn'));
  function fiche(zone,uid,page=1,filtre='ban') {
    if (actifs[zone] !== Number(uid)) {
      panneau(zone).replaceChildren();
      if (zone==='archive-record') $('archive-profile').replaceChildren();
    }
    actifs[zone] = Number(uid);
    $(zone).textContent = uid ? 'Chargement du dossier…' : 'ID permanent indisponible';
    if (uid) demander(zone,{action:'fiche',uid:Number(uid),page,filtre});
  }
  const date = ts => new Date(Number(ts)*1000).toLocaleString('fr-FR',{dateStyle:'short',timeStyle:'short'});
  const banni = p => Number(p.banni) === 1;
  function profil(p) {
    const line = el('div','profile-line');
    const online = enLigne.some(j=>Number(j.uid) === Number(p.uid));
    const text = el('div','identity');
    text.append(el('strong','',p.pseudo),el('small','', '#'+p.uid+' · '+(online?'En ligne':'Hors ligne')));
    line.append(photo(p),text,el('b',banni(p)?'blocked':'available',banni(p)?'⊘ BANNI':'✓ LIBRE'));
    return line;
  }
  function dossier(zone,d) {
    const p = d.fiche, box = $(zone);
    if (!p || Number(p.uid) !== actifs[zone]) return;
    if (zone==='current-record') $('current-warn').classList.toggle('hidden',!droits.avertir);
    box.replaceChildren();
    if (zone === 'archive-record') {
      $('archive-profile').replaceChildren(profil(p));
      $('ban-hors-nom').value = '#'+p.uid;
      $('offline-wrap').classList.toggle('hidden',!droits.ban || banni(p));
    }
    const lignes = Array.isArray(d.lignes) ? d.lignes : [];
    const filtre=d.filtre||'ban';
    const tabs=el('div','ledger-tabs');
    for (const [key,label] of [['ban','Bannissements'],['avertir','Avertissements'],['kick','Expulsions']]) {
      const tab=button(label,()=>fiche(zone,p.uid,1,key),'ledger-tab '+key);
      tab.setAttribute('aria-pressed',String(filtre===key));
      tabs.append(tab);
    }
    const header=el('div','ledger-heading');
    header.append(el('strong','',p.pseudo+'  #'+p.uid),el('b',banni(p)?'blocked':'available',banni(p)?'⊘ BANNI':'✓ LIBRE'));
    const list=el('div','history');
    for (const l of lignes) {
      const row=el('article','event '+filtre);
      const etat=l.nature!=='Ban'?'':l.levee?' · Levé':!l.expiration?' · Définitif':
        (Number(l.expiration)*1000>Date.now()?' · Fin le ':' · Expiré le ')+date(l.expiration);
      row.append(el('strong','',(l.nature==='Ban'?'Bannissement':l.nature)+etat),el('time','',date(l.dateTs)),
        el('span','author','Par '+(l.auteur||'Inconnu')),el('span','reason',l.raison||'Sans motif'));
      if (l.levee) row.append(el('span','lift','✓ Débanni le '+date(l.levee)+' par '+(l.responsable||'auteur inconnu')));
      list.append(row);
    }
    if (!lignes.length) list.append(el('span','muted','Aucune sanction dans cette catégorie.'));
    box.append(header,tabs,list);
    const nav=el('div','ledger-nav');
    if (d.page>1) nav.append(button('Précédent',()=>fiche(zone,p.uid,d.page-1,filtre)));
    if (d.suite) nav.append(button('Suivant',()=>fiche(zone,p.uid,d.page+1,filtre)));
    if(nav.childElementCount) box.append(nav);
    const warn=panneau(zone);
    if (droits.avertir && (!warn.childElementCount||d.message)) {
      warn.replaceChildren(el('p','field-label','AVERTISSEMENT'));
      const form = el('form','warn-form');
      const input = el('input','input');
      input.placeholder='Motif de l’avertissement';
      input.maxLength=160; input.required=true;
      const submit = el('button','btn','AVERTIR');
      form.append(input,submit);
      form.onsubmit = e => {
        e.preventDefault();
        if (!input.value.trim()) return;
        submit.disabled=true;
        demander(zone,{action:'avertir',uid:p.uid,raison:input.value.trim()});
      };
      warn.append(form);
    }
    if (d.message) { warn.append(el('p','available',d.message)); historique(); }
  }
  $('find-person').oninput = recherche;
  function historique(page=1) {
    demander('all-records',{action:'historique',page});
  }
  $('archives').addEventListener('toggle',()=>{
    if ($('archives').open) { recherche(); historique(); }
  });
  function afficherHistorique(d) {
    const box=$('all-records');
    box.replaceChildren();
    for (const l of Array.isArray(d.lignes)?d.lignes:[]) {
      const row=button('',()=>{
        $('offline-wrap').classList.add('hidden');
        $('ban-hors-raison').value='';
        $('ban-hors-status').textContent='';
        fiche('archive-record',l.uid);
        $('find-person').scrollIntoView({block:'nearest'});
      },'event');
      row.disabled=!l.uid;
      row.classList.add(({Ban:'ban',Avertissement:'avertir','Débannissement':'unban'})[l.nature]||'kick');
      row.append(el('strong','',l.nature+' · '+(l.pseudo||'Joueur')+(l.uid?' #'+l.uid:'')),
        el('time','',date(l.dateTs)),el('span','',(l.raison||'Sans motif')+' · '+l.auteur));
      box.append(row);
    }
    if (!box.childElementCount) box.append(el('span','muted','Aucune sanction enregistrée.'));
    const nav=el('div','button-row');
    if (d.page>1) nav.append(button('Précédent',()=>historique(d.page-1)));
    if (d.suite) nav.append(button('Suivant',()=>historique(d.page+1)));
    box.append(nav);
  }
  window.Staff = {
    photo,
    clear() {
      delete actifs['current-record'];
      delete attente['current-record'];
      $('current-warn').replaceChildren();
      $('current-record').textContent='Sélectionne un joueur pour consulter son historique.';
    },
    selection(player) {
      $('release-guest').classList.toggle('hidden',player.mode !== 'staff' || !droits.bring);
      fiche('current-record',player.uid);
    }
  };
  window.addEventListener('message',({data:m})=>{
    if (!m) return;
    if (m.type==='open') {
      $('key-help').textContent = aide;
      $('find-person').value = '';
    } else if (m.type==='data') {
      droits=m.data.droits||{};
      enLigne=Array.isArray(m.data.players)?m.data.players:[];
      document.querySelector('.screen-control').classList.toggle('hidden',!droits.screen);
    } else if (m.type==='close') {
      capture = null;
      $('archives').open=false;
      clearTimeout(timer);
      for (const key of Object.keys(attente)) delete attente[key];
      $('offline-wrap').classList.add('hidden');
      $('archive-record').textContent='Sélectionne un joueur pour consulter son historique.';
      $('archive-warn').replaceChildren();
      $('archive-profile').textContent='Sélectionne un joueur.';
      $('find-person').value='';
      $('found').replaceChildren();
      for (const key of Object.keys(actifs)) delete actifs[key];
    } else if (m.type==='raccourcis') {
      touches=m.touches || {};
      renderKeys();
      for (const action of ['vol','noms']) $('ctrl-'+action).setAttribute('aria-pressed',String(!!m[action]));
    } else if (m.type==='panelResult' && m.ok && ['ban','banHors','unban'].includes(m.action)) {
      if (actifs['archive-record']) fiche('archive-record',actifs['archive-record']);
      recherche(); historique();
    } else if (m.type==='dossier') {
      const d=m.data;
      const zone=Object.keys(attente).find(k=>attente[k]===d.seq);
      if (!zone) return;
      delete attente[zone];
      if (d.erreur) {
        panneau(zone)?.querySelector('.warn-form button')?.removeAttribute('disabled');
        $(zone).append(el('p','blocked',d.erreur));
      } else if (zone==='all-records') {
        afficherHistorique(d);
      } else if (zone==='found') {
        $('found').replaceChildren();
        for (const p of Array.isArray(d.liste)?d.liste:[]) {
          const btn=button('',()=>{
            $('offline-wrap').classList.add('hidden');
            $('ban-hors-raison').value='';
            $('ban-hors-status').textContent='';
            fiche('archive-record',p.uid);
          },'person');
          btn.append(profil(p)); $('found').append(btn);
        }
        if (!$('found').childElementCount) $('found').textContent='Aucun joueur trouvé.';
      } else dossier(zone,d);
    }
  });
})();
