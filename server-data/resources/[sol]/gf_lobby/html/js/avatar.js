/* Photo de profil validée, sinon emblème SOL local dans le lobby. */
(function (root, factory) {
  'use strict';
  var api = factory();
  if (typeof module === 'object' && module && module.exports) {
    module.exports = api;
  } else {
    root.GFAvatar = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  var MOTIFS = [
    /^https:\/\/forum\.cfx\.re\/(user_avatar|letter_avatar_proxy)\/[\w.\-/]+$/,
    /^https:\/\/avatars\.[\w.]*steamstatic\.com\/[\w/]+\.jpg$/,
    /^https:\/\/cdn\.discordapp\.com\/avatars\/\d+\/\w+\.png\?size=128$/,
  ];

  function urlSure(url) {
    if (typeof url !== 'string' || url.length > 260 || url.indexOf('..') >= 0) return null;
    return MOTIFS.some(function (motif) { return motif.test(url); }) ? url : null;
  }

  var secours = 'img/sol-logo.png';
  function creer(classe, texte, teinte, url) {
    var bloc = document.createElement('div');
    bloc.className = classe;
    bloc.textContent = texte;
    bloc.setAttribute('aria-hidden', 'true');
    bloc.style.setProperty('--avatar-hue', String(teinte));
    var photo = urlSure(url);
    var image = document.createElement('img');
    image.className = 'avatar-photo';
    image.alt = '';
    image.referrerPolicy = 'no-referrer';
    function logo() {
      image.style.objectFit = 'contain';
      image.src = secours;
    }
    image.addEventListener('error', function () {
      if (photo) {
        photo = null;
        logo();
      } else {
        image.remove();
        bloc.classList.remove('has-photo');
      }
    });
    bloc.classList.add('has-photo');
    bloc.appendChild(image);
    if (photo) image.src = photo;
    else logo();
    return bloc;
  }

  return { urlSure: urlSure, creer: creer };
});
