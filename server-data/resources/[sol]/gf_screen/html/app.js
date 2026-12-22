(function () {
  'use strict';

  var resourceName = 'gf_screen';
  try {
    if (typeof GetParentResourceName === 'function') {
      var name = GetParentResourceName();
      if (typeof name === 'string' && name.length > 0) resourceName = name;
    }
  } catch (e) { /* NUI indisponible : on garde le nom par défaut. */ }

  function post(endpoint, payload) {
    try {
      return fetch('https://' + resourceName + '/' + endpoint, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=UTF-8' },
        body: JSON.stringify(payload || {})
      }).then(response => response.json()).catch(function (e) {
        console.warn('gf_screen : erreur NUI', e);
        return null;
      });
    } catch (e) {
      return Promise.resolve(null);
    }
  }

  /* --- Utilitaires ------------------------------------------------------- */
  var DASH = '\u2014'; /* « — » */

  function isNum(value) {
    return typeof value === 'number' && isFinite(value);
  }

  function truncate(text, max) {
    var s = String(text);
    return s.length > max ? s.slice(0, max) : s;
  }

  function numOrDash(value) {
    return isNum(value) ? String(Math.round(value * 100) / 100) : DASH;
  }

  /* --- Visionneuse ------------------------------------------------------- */
  var viewer = document.getElementById('viewer');
  var viewerTitle = document.getElementById('viewer-title');
  var viewerImage = document.getElementById('viewer-image');
  var viewerHint = document.getElementById('viewer-hint');
  var viewerFps = document.getElementById('viewer-fps');
  const quitter = document.getElementById('viewer-quit');
  var infoStream = document.getElementById('info-stream');
  var infoPlayer = document.getElementById('info-player');

  let lecteur = null;
  let sessionVue = null;
  let echap = null;
  let capture = null;
  var frameTimes = [];      /* images effectivement dessinées sur les deux dernières secondes */
  var totalBytes = 0;       /* somme des poids estimés en Ko */
  var totalCount = 0;
  var startMs = 0;          /* début de la session de visionnage */
  var streamPreset = '';    /* preset reçu avec viewStart */
  var fpsTimer = null;

  function setViewerVisible(visible) {
    if (!viewer) return;
    viewer.classList.toggle('hidden', !visible);
    viewer.setAttribute('aria-hidden', visible ? 'false' : 'true');
  }

  function resetStats() {
    frameTimes.length = 0;
    totalBytes = 0;
    totalCount = 0;
    startMs = performance.now();
    streamPreset = '';
    if (viewerFps) viewerFps.textContent = '0 i/s';
    if (infoStream) infoStream.textContent = '';
    if (infoPlayer) infoPlayer.textContent = '';
  }

  function stopFpsTimer() {
    if (fpsTimer !== null) {
      clearInterval(fpsTimer);
      fpsTimer = null;
    }
  }

  function startFpsTimer() {
    stopFpsTimer();
    fpsTimer = setInterval(refreshStats, 500);
  }

  function refreshStats() {
    var now = performance.now();
    while (frameTimes.length > 0 && now - frameTimes[0] > 2000) frameTimes.shift();
    if (viewerFps) {
      viewerFps.textContent = (frameTimes.length / 2).toFixed(1) + ' i/s';
    }
    if (infoStream) {
      var fps = frameTimes.length / 2;
      var seconds = Math.max(0.001, (now - startMs) / 1000);
      var avgKb = totalCount > 0 ? totalBytes / totalCount : 0;
      var bitrate = totalBytes / seconds;
      var gap = DASH;
      if (frameTimes.length > 1) {
        var gapSum = frameTimes[frameTimes.length - 1] - frameTimes[0];
        gap = Math.round(gapSum / (frameTimes.length - 1)) + ' ms';
      }
      infoStream.textContent =
        'Flux : ' + fps.toFixed(1) + ' i/s' +
        ' | ' + streamResolution() +
        ' | Préréglage : ' + (streamPreset || DASH) +
        ' | Poids : ' + (totalCount > 0 ? avgKb.toFixed(1) : DASH) + ' Ko' +
        ' | Débit : ' + bitrate.toFixed(1) + ' Ko/s' +
        ' | Écart : ' + gap;
    }
  }

  var lastMeta = null;

  function streamResolution() {
    if (lastMeta && isNum(lastMeta.w) && isNum(lastMeta.h)) {
      return Math.round(lastMeta.w) + ' \u00d7 ' + Math.round(lastMeta.h);
    }
    return DASH + ' \u00d7 ' + DASH;
  }

  function modeLabel(mode) {
    if (mode === 'attack') return 'Attaque';
    if (mode === 'redzone') return 'Redzone';
    if (mode === 'lobby') return 'Lobby';
    return mode;
  }

  function renderPlayer(meta) {
    if (!infoPlayer) return;
    if (!meta || typeof meta !== 'object') {
      infoPlayer.textContent = '';
      return;
    }
    var weapon = typeof meta.weapon === 'string' && meta.weapon.length > 0
      ? truncate(meta.weapon, 32)
      : 'Mains nues';
    var ammo = numOrDash(meta.clip) + ' / ' + numOrDash(meta.ammo);
    var mode = typeof meta.mode === 'string' && meta.mode.length > 0
      ? truncate(modeLabel(meta.mode), 32)
      : DASH;
    var state = meta.vehicle
      ? 'V\u00e9hicule' + (isNum(meta.speed) ? ' ' + Math.round(meta.speed) + ' km/h' : ' ' + DASH + ' km/h')
      : '\u00c0 pied';

    const texte =
      'Joueur : Vie ' + numOrDash(meta.hp) +
      ' | Kevlar ' + numOrDash(meta.armour) +
      ' | Arme ' + weapon + ' (' + ammo + ')' +
      ' | Mode : ' + mode +
      ' | ' + state;
    if (infoPlayer.textContent !== texte) infoPlayer.textContent = texte;
  }

  quitter.addEventListener('click', async () => {
    if (sessionVue === null || quitter.disabled) return;
    const session = sessionVue;
    quitter.disabled = true;
    const retour = await post('quitter', { session });
    if (sessionVue === session && !retour?.ok) quitter.disabled = false;
  });

  window.addEventListener('keydown', event => {
    if (sessionVue === null || event.repeat) return;
    if (event.code === 'Escape') {
      event.preventDefault();
      echap = sessionVue;
    } else if (event.code === 'F10') {
      event.preventDefault();
      post('panneau', { session: sessionVue });
    }
  });

  // Le menu du jeu vérifie l'appui. Garder le focus jusqu'au relâchement
  // pour que la même touche ne puisse pas aussitôt ouvrir la pause.
  window.addEventListener('keyup', event => {
    if (event.code !== 'Escape') return;
    if (sessionVue !== null && echap === sessionVue) quitter.click();
    echap = null;
  });

  function onViewStart(data) {
    if (lecteur) lecteur.fermer();
    sessionVue = data.session;
    echap = null;
    quitter.disabled = false;
    lecteur = GFScreenLecteur.creer(viewerImage, data.session, onDisplay,
      revision => post('cle', { session: data.session, revision }));
    if (viewerTitle) viewerTitle.textContent = 'ÉCRAN DE ' + (typeof data.name === 'string' ? data.name : DASH);
    if (viewerHint) viewerHint.textContent = 'ÉCHAP · Fermer la vue  |  F10 · Régler la qualité';
    resetStats();
    streamPreset = typeof data.preset === 'string' ? truncate(data.preset, 32) : '';
    lastMeta = null;
    if (infoStream) infoStream.textContent = '';
    if (infoPlayer) infoPlayer.textContent = '';
    setViewerVisible(true);
    startFpsTimer();
    refreshStats();
  }

  function onDisplay(info) {
    frameTimes.push(performance.now());
    totalBytes += info.bytes / 1024;
    totalCount++;
    streamPreset = info.preset;
    if (lastMeta !== info.meta) {
      lastMeta = info.meta;
      renderPlayer(lastMeta);
    }
  }

  function onViewStop(session) {
    if (session !== undefined && session !== sessionVue) return;
    sessionVue = null;
    echap = null;
    setViewerVisible(false);
    if (lecteur) lecteur.fermer();
    lecteur = null;
    if (viewerTitle) viewerTitle.textContent = '';
    if (viewerHint) viewerHint.textContent = '';
    stopFpsTimer();
    lastMeta = null;
    resetStats();
  }

  function stopCapture() {
    if (capture) capture.arreter();
    capture = null;
  }

  /* --- Messages NUI ----------------------------------------------------- */
  window.addEventListener('message', function (event) {
    var data = event && event.data;
    if (!data || typeof data !== 'object') return;
    try {
      switch (data.type) {
        case 'captureStart':
          stopCapture();
          capture = GFScreenCapture.demarrer(data, lot => post('frame', lot));
          break;
        case 'cle': if (capture) capture.demanderCle(data); break;
        case 'captureStop': stopCapture(); break;
        case 'viewStart': onViewStart(data); break;
        case 'frame': if (lecteur) lecteur.recevoir(data); break;
        case 'viewStop': onViewStop(data.session); break;
        default: break;
      }
    } catch (e) {
      console.warn('gf_screen: message ignoré', e);
    }
  });

  window.addEventListener('pagehide', function () {
    stopCapture();
    onViewStop();
  });

  post('ready', {});
})();
