# Dépannage : problèmes fréquents

Les symptômes les plus courants et leur solution, du premier démarrage à la
production. Pour aller plus loin : journaux, console et erreurs de
développement dans [debug-test.md](debug-test.md#5-débogage) ; production
indisponible ou dégradée dans [runbooks/incident.md](runbooks/incident.md).

| Symptôme | Solution |
|---|---|
| `ERREUR : LICENSE_KEY est vide` | remplis `LICENSE_KEY` dans `.env` |
| `Docker n'est pas démarré` | lance Docker Desktop, attends l'icône verte |
| Erreur de licence / « too many slots » | `MAX_PLAYERS` dépasse la limite de ta clé (défaut du dépôt : 48, sans Element Club) : baisse la valeur dans `.env` |
| `Could not authenticate server license key` | clé invalide, révoquée ou mal copiée (`\r` : réenregistre `.env` en UTF-8 sans retour chariot) |
| Ressource `sessionmanager` / `hardcap` introuvable | n'existe plus dans les versions récentes de FXServer : les lignes ont été retirées de `server.cfg`, ne pas les remettre |
| `docker compose up` échoue : « service fxserver has neither an image nor a build context » | le socle seul ne démarre pas : ajoute `-f docker-compose.dev.yml` (local) ou `-f docker-compose.prod.yml` (VPS) ; `start.bat` le fait déjà |
| `IMAGE_REF` manquante ou vide (prod) | renseigne `IMAGE_REF=ghcr.io/...@sha256:...` dans `.env` ; en développement, utilise la surcouche dev, qui n'en a pas besoin |
| `mariadb` reste `unhealthy` | Consulte `docker compose -f docker-compose.yml -f docker-compose.dev.yml logs mariadb` et l’espace disque. Préserve les volumes et teste la [restauration](runbooks/restauration.md) sur une copie avant toute intervention sur une base endommagée. |
| Impossible de se connecter | vérifie dans les journaux qu'il n'y a pas d'erreur rouge ; essaie `connect 127.0.0.1` |
| Le serveur refuse le compte Cfx.re | Connecte ton compte Cfx.re à FiveM. Si le message signale des historiques incompatibles, préviens le staff. Les dossiers sont préservés. Voir la [procédure de rapprochement](adr/0033-compte-cfx.md). |
| Le port 30120 est déjà utilisé | un autre serveur FiveM tourne sur la machine : arrête-le |
| Le mode ne démarre pas | L’Attaque réunit 20 à 30 joueurs et la Domination 12 à 20 joueurs. Les escouades doivent pouvoir entrer entières. Pour un test sans progression, un fondateur peut saisir `startround` dans F8. |
| L'interface du lobby ne s'affiche pas | tape `/lobbyui` ; vérifie que `gf_lobby` est démarrée (elle attend `oxmysql` et `gf_db`) |
| Le personnage n'apparaît pas / est invisible | attends la fin du fondu de connexion ; vérifie que `gf_core` et `gf_lobby` sont démarrées dans cet ordre |
| Je veux recommencer la création de personnage | Un admin vérifie l’UID public dans le panneau F10 puis saisit `resetchar [uid]` dans F8. Le joueur retourne à l’écran de création. |
| `fxserver` reste `unhealthy` | normal en mode moniteur tant que txAdmin n'est pas configuré : termine l'assistant du panneau, le healthcheck passe ensuite au vert |
| Comptes txAdmin, base ou maps vides en production | vérifie `docker volume ls` : la prod utilise `sol-prod-*`, pas `sol_txdata`/`sol_dbdata` ; un `up` avec la surcouche dev ne voit pas les données de prod |
| `denied` ou `manifest unknown` au `pull` | l'image GHCR est privée : reconnecte-toi avec un token `read:packages` (`docker login ghcr.io`) |
| Le smoke est « sauté » sur une PR | normal sans secret `CFX_LICENSE_KEY` (PR de fork ou Dependabot) : la CI le signale sans échouer |
