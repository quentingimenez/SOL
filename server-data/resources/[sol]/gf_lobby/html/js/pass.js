/* PASS DE COMBAT — vue hub du lobby (Hub.register('pass')). Saison du mois
   civil (id affiché tel quel), 30 paliers, piste gratuite + piste premium
   (5 000 trèfles). Données et décisions côté serveur (gf_pass via hub.lua) :
   hubPass { pass, photos }, hubClaim { ok, level, track, kind, label },
   hubPremium { ok }, hubError { message }. Ce fichier affiche l'état reçu et
   renvoie les demandes du joueur (hubPass, hubClaim, hubBuyPremium) — il ne
   devine rien. Réclamation et achat attendent leur réponse 12 s au plus
   (DELAI_REPONSE_MS) : sans réponse, ils sont abandonnés avec un message et l'état
   est redemandé ; un premier état sans réponse affiche le même message, avec RÉESSAYER.
   ES5 strict, chargé après app.js et hub.js, patron crates.js. */
(function () {
  'use strict';

  var Lobby = window.Lobby;
  if (!Lobby || typeof Lobby.el !== 'function' || !window.Hub) return;
  var el = Lobby.el;

  var PALIERS = 30;
  // Délai d'attente d'une réponse du serveur, en ms. Pour une réclamation ou un achat,
  // le serveur répond avant (garde de 10 s dans gf_pass/server.lua) : ce délai ne sert
  // qu'à une réponse perdue ou à un premier état qui ne vient pas.
  var DELAI_REPONSE_MS = 12000;
  var MESSAGE_SANS_REPONSE = 'Pas de réponse, réessaie.';

  var body = null;
  var donnees = null; // dernier hubPass.pass reçu
  var photos = {};
  var claimEnCours = null; // { level, track } pendant une réclamation
  var achatEnCours = false; // achat de la piste premium en attente
  // Garde de chaque demande en vol (identifiant de délai, ou null hors attente).
  var gardes = { claim: null, achat: null, chargement: null };
  var chargementEchoue = false; // premier état absent : message et RÉESSAYER
  var messageChargement = MESSAGE_SANS_REPONSE;

  function format(n) {
    return window.Trefles ? window.Trefles.format(n) : String(n);
  }

  function visible() {
    return body && window.Hub.current() === 'pass';
  }

  // Garde d'une demande envoyée au serveur : sans réponse à son échéance, abandon() est
  // appelé ; une réponse à temps appelle annulerGarde(cle) avant.
  function armerGarde(cle, abandon) {
    annulerGarde(cle);
    gardes[cle] = setTimeout(function () {
      gardes[cle] = null;
      abandon();
    }, DELAI_REPONSE_MS);
  }

  function annulerGarde(cle) {
    if (gardes[cle] !== null) {
      clearTimeout(gardes[cle]);
      gardes[cle] = null;
    }
  }

  // Réclamation sans réponse : le joueur le sait, la carte redevient cliquable et l'état
  // est redemandé. Une réponse qui arrive plus tard est traitée normalement (hubClaim).
  function abandonnerClaim() {
    if (!claimEnCours) return;
    claimEnCours = null;
    Lobby.toast(MESSAGE_SANS_REPONSE, 'error');
    rendre();
    if (visible()) Lobby.send('hubPass');
  }

  function abandonnerAchat() {
    if (!achatEnCours) return;
    achatEnCours = false;
    Lobby.toast(MESSAGE_SANS_REPONSE, 'error');
    rendre();
    if (visible()) Lobby.send('hubPass');
  }

  // Premier état absent (réponse d'erreur ou délai dépassé) : le message remplace le
  // chargement, avec RÉESSAYER qui rouvre l'onglet (la vue redemande alors l'état).
  function echecChargement(message) {
    if (donnees !== null) return;
    annulerGarde('chargement');
    messageChargement = message || MESSAGE_SANS_REPONSE;
    chargementEchoue = true;
    rendre();
  }

  function prixTrefles(n, unite) {
    var prix = el('span', 'pass-price');
    if (window.GfTrefle) prix.appendChild(window.GfTrefle.icon());
    prix.appendChild(el('span', null, format(n) + (unite ? ' ' + unite : '')));
    return prix;
  }

  function zonePremium(pass) {
    if (pass.premium === true) {
      var badge = el('div', 'pass-premium-active');
      badge.appendChild(Lobby.icon('check'));
      badge.appendChild(el('span', null, 'PISTE PREMIUM ACTIVE'));
      return badge;
    }
    var bloc = el('div', 'pass-premium');
    var info = el('div', 'pass-premium-info');
    info.appendChild(el('p', 'eyebrow', 'Piste premium'));
    var recompenses = Array.isArray(pass.rewards) ? pass.rewards : [];
    var nombre = recompenses.filter(function (r) { return r && r.piste === 'premium'; }).length;
    info.appendChild(el('p', 'pass-premium-texte',
      'Débloque ' + nombre + ' récompense' + (nombre > 1 ? 's' : '') + ' premium cette saison.'));
    bloc.appendChild(info);
    bloc.appendChild(prixTrefles(pass.prix, 'trèfles'));
    var bouton = el('button', 'btn primary', 'DÉBLOQUER LA PISTE PREMIUM');
    bouton.type = 'button';
    bouton.disabled = achatEnCours;
    bouton.addEventListener('click', function () {
      if (achatEnCours) return;
      achatEnCours = true;
      bouton.disabled = true;
      Lobby.send('hubBuyPremium');
      armerGarde('achat', abandonnerAchat);
    });
    bloc.appendChild(bouton);
    return bloc;
  }

  function entete(pass) {
    var etat = pass.etat || {};
    var niveau = Math.max(0, Math.floor(Number(etat.niveau) || 0));

    var principal = el('div', 'pass-head-main');
    var saison = '—';
    if (pass.season && typeof pass.season.id === 'string' && pass.season.id) {
      saison = pass.season.id;
    }
    principal.appendChild(el('p', 'eyebrow pass-saison', 'SAISON ' + saison));
    principal.appendChild(el('h3', 'pass-level', 'NIVEAU ' + niveau + ' / ' + PALIERS));

    var part = Math.max(0, Math.min(1, Number(etat.progression) || 0));
    if (niveau >= PALIERS) part = 1; // dernier palier : barre pleine
    var jauge = el('div', 'pass-progress');
    var remplissage = el('div', 'pass-progress-fill');
    remplissage.style.width = (part * 100).toFixed(1) + '%';
    jauge.appendChild(remplissage);
    principal.appendChild(jauge);

    var meta = '';
    if (etat.prochainSeuil != null) {
      meta = 'PROCHAIN PALIER : ' + format(etat.prochainSeuil) + ' XP';
    }
    if (etat.reste != null) {
      meta += (meta ? ' · ' : '') + 'RESTE ' + format(etat.reste) + ' XP';
    }
    if (!meta && niveau >= PALIERS) meta = 'PALIER MAXIMAL ATTEINT';
    if (meta) principal.appendChild(el('p', 'pass-progress-meta', meta));

    principal.appendChild(el('p', 'pass-xp', 'XP TOTALE : ' + format(pass.xp)));

    var head = el('div', 'pass-head');
    var vedette = (pass.rewards || []).slice().reverse().find(function (r) { return r && photos[r.id]; });
    if (vedette) {
      var image = el('img', 'pass-feature');
      image.src = photos[vedette.id];
      image.alt = '';
      head.appendChild(image);
    }
    head.appendChild(principal);
    head.appendChild(zonePremium(pass));
    return head;
  }

  function textePiste(piste) {
    return piste === 'premium' ? 'PREMIUM' : 'GRATUIT';
  }

  function textePlace(kind) {
    if (kind === 'vehicule') return 'VOITURE';
    if (kind === 'trefles') return 'TRÈFLES';
    return 'ARME';
  }

  function carte(reward, premium) {
    var niveau = Math.max(0, Math.floor(Number(reward.niveau) || 0));
    var pris = reward.pris === true;
    var recuperable = reward.recuperable === true;
    var premiumManque = reward.piste === 'premium' && !premium;

    var classe = 'pass-card';
    var texte = '';
    var etatAria = '';
    if (pris) {
      classe += ' is-claimed';
      texte = 'RÉCUPÉRÉE';
      etatAria = 'récupérée';
    } else if (recuperable) {
      classe += ' is-recoverable';
      texte = 'RÉCUPÉRER';
      etatAria = 'récupérable';
    } else if (premiumManque) {
      classe += ' is-locked-premium';
      texte = 'PISTE PREMIUM REQUISE';
      etatAria = 'verrouillée : piste premium non débloquée';
    } else {
      classe += ' is-locked';
      texte = 'PALIER NON ATTEINT';
      etatAria = 'verrouillée : palier non atteint';
    }

    var card = el('button', classe);
    card.type = 'button';
    card.disabled = !recuperable;
    if (window.SolCard) window.SolCard(card, reward);

    var url = photos[reward.id];
    if (url) {
      var img = el('img', 'hub-photo');
      img.src = url;
      img.alt = '';
      card.appendChild(img);
    } else {
      card.appendChild(el('div', 'hub-photo hub-placeholder', textePlace(reward.kind)));
    }

    card.setAttribute('data-track', reward.piste);
    card.appendChild(el('span', 'pass-card-track', textePiste(reward.piste)));
    card.appendChild(el('strong', 'hub-card-name', reward.label || reward.id || ''));

    var qty = Math.floor(Number(reward.qty) || 0);
    if (qty > 1) card.appendChild(el('span', 'pass-card-qty', '× ' + qty));

    var state = el('span', 'pass-card-state');
    if (pris) state.appendChild(Lobby.icon('check'));
    else if (!recuperable) state.appendChild(Lobby.icon('lock'));
    state.appendChild(document.createTextNode(texte));
    card.appendChild(state);

    var nom = reward.label || reward.id || '';
    card.setAttribute('aria-label', 'Palier ' + niveau + ', ' +
      (reward.piste === 'premium' ? 'premium' : 'gratuit') + ', ' + nom +
      (qty > 1 ? ' ×' + qty : '') + ', ' + etatAria);

    if (pris) {
      card.title = 'Récompense déjà récupérée cette saison.';
    } else if (premiumManque) {
      card.title = 'Débloque la piste premium pour ouvrir cette récompense.';
    } else if (!recuperable) {
      card.title = 'Atteins le palier ' + niveau + ' pour débloquer cette récompense.';
    }

    if (recuperable) {
      card.addEventListener('click', function () {
        if (claimEnCours) return; // une réclamation à la fois
        claimEnCours = { level: niveau, track: reward.piste };
        card.disabled = true;
        card.classList.add('is-pending');
        state.textContent = 'RÉCUPÉRATION…';
        Lobby.send('hubClaim', { level: niveau, track: reward.piste });
        armerGarde('claim', abandonnerClaim);
      });
    }
    return card;
  }

  function rendre() {
    if (!visible()) return;
    var scroll = body.scrollTop;
    body.replaceChildren();
    if (!donnees) {
      if (chargementEchoue) {
        body.appendChild(el('p', 'hub-empty', messageChargement));
        var reessayer = el('button', 'btn primary', 'RÉESSAYER');
        reessayer.type = 'button';
        reessayer.addEventListener('click', function () {
          window.Hub.open('pass'); // rouvre l'onglet : la vue redemande l'état
        });
        body.appendChild(reessayer);
        return;
      }
      body.appendChild(el('p', 'hub-empty', 'Chargement du pass de combat…'));
      return;
    }
    var pass = donnees;
    var premium = pass.premium === true;
    body.appendChild(entete(pass));
    var rewards = Array.isArray(pass.rewards) ? pass.rewards : [];
    var grille = el('div', 'pass-grid');
    var niveaux = {};
    rewards.forEach(function (reward) {
      if (!reward || !Number(reward.niveau)) return;
      var n = Number(reward.niveau);
      if (!niveaux[n]) niveaux[n] = {};
      niveaux[n][reward.piste] = reward;
    });
    Object.keys(niveaux).forEach(function (n) {
      var tier = el('div', 'pass-tier');
      tier.appendChild(el('p', 'mono', 'Palier ' + n));
      ['free', 'premium'].forEach(function (piste) {
        var reward = niveaux[n][piste];
        tier.appendChild(reward ? carte(reward, premium) : el('div', 'pass-absent'));
      });
      grille.appendChild(tier);
    });
    body.appendChild(grille);
    body.scrollTop = scroll;
  }

  window.Hub.register('pass', 'PASS DE COMBAT', function (node) {
    body = node;
    claimEnCours = null; // repartir de l'état serveur à chaque ouverture
    achatEnCours = false;
    annulerGarde('claim');
    annulerGarde('achat');
    annulerGarde('chargement');
    chargementEchoue = false;
    rendre();
    Lobby.send('hubPass');
    if (donnees === null) armerGarde('chargement', echecChargement);
  });

  Lobby.on('hubPass', function (payload) {
    if (!payload || !payload.pass) return;
    annulerGarde('claim');
    annulerGarde('achat');
    annulerGarde('chargement');
    chargementEchoue = false;
    donnees = payload.pass;
    claimEnCours = null;
    achatEnCours = false;
    if (payload.photos) {
      Object.keys(payload.photos).forEach(function (id) {
        photos[id] = payload.photos[id];
      });
    }
    rendre();
  });

  // Marque tout de suite la récompense réclamée : la carte ne reste pas en
  // « RÉCUPÉRATION… » le temps que hubPass revienne (anti-spam serveur 400 ms).
  function marquerPris(niveau, piste) {
    if (!donnees || !Array.isArray(donnees.rewards)) return;
    donnees.rewards.forEach(function (r) {
      if (r && Number(r.niveau) === Number(niveau) && r.piste === piste) {
        r.pris = true;
        r.recuperable = false;
      }
    });
  }

  function confirmerRecu(payload) {
    if (Number.isSafeInteger(payload.receipt)) Lobby.send('hubReceipt', { id: payload.receipt });
  }

  function autreSaison(payload, objet) {
    if (!payload.season || (donnees && donnees.season && donnees.season.id === payload.season)) return false;
    Lobby.toast(objet + ' · Saison ' + payload.season + ' confirmée.', 'info');
    confirmerRecu(payload);
    if (visible()) Lobby.send('hubPass');
    return true;
  }

  Lobby.on('hubClaim', function (payload) {
    if (!payload || payload.ok !== true) return; // l'échec passe par hubError
    annulerGarde('claim');
    claimEnCours = null;
    if (autreSaison(payload, payload.label || 'Récompense')) return;
    marquerPris(payload.level, payload.track);
    Lobby.toast((payload.label || 'Récompense') + ' récupéré', 'success');
    rendre();
    confirmerRecu(payload);
    if (visible()) Lobby.send('hubPass');
  });

  Lobby.on('hubPremium', function (payload) {
    if (!payload || payload.ok !== true) return; // l'échec passe par hubError
    annulerGarde('achat');
    achatEnCours = false;
    if (autreSaison(payload, 'Piste premium')) return;
    if (donnees) donnees.premium = true;
    if (payload.reprise) Lobby.toast('Achat précédent de la piste premium confirmé.', 'info');
    rendre();
    confirmerRecu(payload);
    if (visible()) Lobby.send('hubPass');
  });

  // Quelle que soit la forme reçue (objet { message } ou chaîne), la réclamation ou
  // l'achat en vol est terminé : déverrouillage immédiat et redessin. La forme chaîne
  // est déjà toastée par hub.js ; seul l'objet { message } l'est ici.
  Lobby.on('hubError', function (payload) {
    var repondAUneDemande = claimEnCours !== null || achatEnCours;
    var message = typeof payload === 'string' ? payload :
      (payload && typeof payload.message === 'string' ? payload.message : '');
    annulerGarde('claim');
    annulerGarde('achat');
    claimEnCours = null;
    achatEnCours = false;
    if (message && typeof payload === 'object') Lobby.toast(message, 'error');
    if (donnees === null) {
      echecChargement(message); // premier état en échec : le message remplace le chargement
      return;
    }
    rendre();
    // Une erreur de consultation ne relance jamais la consultation (boucle à chaque
    // délai d'anti-spam tant que la base est en panne) : seule une réclamation ou un
    // achat en vol est resynchronisé avec le serveur.
    if (repondAUneDemande && visible()) Lobby.send('hubPass');
  });
})();
