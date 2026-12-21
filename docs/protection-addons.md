# Protéger les scripts, armes et textures

## Ce que peut obtenir un joueur

Le client doit recevoir les modèles qu'il affiche. Il peut copier des
fichiers téléchargés, conserver des images et observer le fonctionnement
du jeu. Pour une règle qui doit rester secrète, le seul emplacement sûr
dans le jeu est le serveur. Voir le [manifeste FiveM](https://docs.fivem.net/docs/scripting-reference/resource-manifest/).

| Élément | Mesure | Limite |
|---|---|---|
| Scripts et paramètres internes, SQL, clés | `server_script`, `server_only` et fichiers hors des déclarations client | Les protéger aussi dans le dépôt, les sauvegardes et les images Docker |
| Lua client et partagé, YDR, YDD, YFT | Chiffrement et droit d'utilisation via [Asset Escrow](https://docs.fivem.net/docs/server-manual/asset-escrow/) | Traitement par le portail et essai réel du droit obligatoires |
| Textures YTD séparées | Étudier leur intégration dans les modèles, sur une copie de travail | Les YTD séparés restent en clair. Vérifier les matériaux, les variantes HD et le coût mémoire |
| Interface NUI, sons, données de jeu, fichiers META et YTYP | Réduire les données et y exclure toute règle sensible | Ces fichiers restent exposés. Le contrôle des copies ne les chiffre pas |
| Contrôle des armes | Le serveur refuse les dons et projectiles réseau et les dégâts sur un adversaire sans arme attribuée au tireur | Ne détecte pas un logiciel de copie. Les poings restent autorisés |

Le [niveau de pureté 1](https://docs.fivem.net/docs/server-manual/server-commands/#sv_purelevel-level)
tolère les sons et les modifications graphiques reconnues. Il n'intervient
pas dans la protection des téléchargements.

## Conditions préalables

1. **Garder les nouveaux originaux privés.** Un tiers peut réutiliser les
   fichiers restés dans un dépôt public, son historique, un ancien paquet,
   une Release ou une image de conteneur. Décider de la visibilité des sources
   avec le propriétaire en tenant compte de l'[ADR 0001](adr/0001-protection-branche.md).
   Vérifier séparément les droits sur le registre des images et les
   artefacts. Ne jamais copier les originaux dans une couche Docker publique,
   même si une couche ultérieure les remplace.
2. **Recenser les droits de modification et d'envoi** pour chaque ressource,
   y compris les packs tiers. Préparer une nouvelle version pour remplacer
   les originaux déjà divulgués. Une protection ultérieure ne retire aucune
   copie. Les ressources externes à `[sol]`, dont `carspack`, ont leur
   propre circuit de distribution.
3. Utiliser un dossier privé hors dépôt, hors serveur web et hors montage de
   production. La licence du serveur reste dans les secrets du serveur.
   Ne jamais la placer dans une archive, un client Lua ou une interface.

## Préparation locale

Depuis le projet, avec un dossier parent privé existant, créer un
sous-dossier neuf.

```sh
python scripts/preparer_escrow.py /prive/sources-portail
```

**Les ZIP produits sont en clair. Ne jamais les installer ni les publier.**
Lire `inventaire.txt`. Chaque lot comprend son manifeste. Les lots `gf_*`
ne prennent que le Lua destiné aux joueurs et les modèles compatibles.
Ils ne constituent pas une installation complète. Ils excluent les scripts
serveur, les données, la NUI, les fichiers hors format et la passerelle
`gf_testbridge`. Un import entre ressources est traité dans sa ressource
d'origine. Le contrôle CI `DistributionClient` compare les scripts déclarés
à l'inventaire revu. Revoir cet inventaire avant toute extension.

Les modèles de `gf_weapons` sont répartis sans doublon dans des ressources
`sol_armes_01`, `sol_armes_02`, etc. Le plafond de 950 millions d'octets
par ZIP laisse une marge sous le [plafond de Cfx.re](https://support.cfx.re/hc/en-us/articles/8016100729372-Asset-Escrow-FAQ-for-FiveM-developers).
Un fichier YTD exclu du ZIP ne devient pas protégé pour autant. Supprimer
les textures sans retravailler les modèles risque de casser les skins.

## Livraison privée après accord du propriétaire

1. Avec le compte propriétaire, faire traiter chaque ZIP autorisé dans le
   [portail Cfx.re](https://portal.cfx.re/assets). Conserver le nom de la
   ressource et télécharger les versions traitées. Ne pas les mélanger avec
   les ZIP de préparation. Extraire uniquement les retours du portail dans
   `/prive/retours`, avec un dossier par ressource directement sous ce chemin.
2. Partir d'une copie privée et propre des ressources de la même révision,
   sans `gf_testbridge`. Conserver les scripts serveur, données et interfaces.
   Remplacer les fichiers concernés par les versions reçues, avec leur
   [fichier caché .fxap](https://support.cfx.re/hc/en-us/articles/22356536018588-Failed-to-verify-protected-resource-on-FiveM-and-RedM-servers).
   Mettre les lots de modèles aux côtés des `gf_*`. Omettre tous les
   originaux YDR de `gf_weapons/stream`. Démarrer chaque `sol_armes_*` avec
   `ensure` avant `gf_weapons` dans la configuration de recette privée.
   Refaire une image à partir de cette livraison seule.
3. Comparer les dossiers en lecture seule avec les originaux du projet.

```sh
python scripts/verifier_escrow.py /prive/retours '/prive/livraison/server-data/resources/[sol]'
```

Le contrôle strict hors ligne refuse les textures YTD autonomes des armes
et des véhicules, les modèles source, les sauvegardes, les scripts de sécurité
manquants et les fichiers différents de la référence reçue. Il recherche
aussi le texte Lua en UTF-8 et Windows-1252, ainsi qu'en UTF-16 ou UTF-32
avec marque d'ordre des octets. Un résultat négatif ne garantit pas
le chiffrement.
Il accepte les sons locaux du lobby et les miniatures aux chemins prévus.
Les manifestes doivent correspondre à ceux de la préparation. Si le portail
en change un, examiner la différence. Le contrôle compare aussi les données
fixes, dont les fichiers META des armes, les interfaces et les migrations.
Il exclut les données de personnages de la livraison. Les cartes et les
personnalisations des véhicules peuvent changer sur le serveur.

La préparation vérifie les noms dans les dossiers publics des sons et des
images de zones. Elle compare les fichiers sélectionnés par les motifs
d'armes au catalogue et à l'arborescence des composants. Une ancienne copie
dans un sous-dossier imprévu provoque un refus, même si Git l'ignore.
Seuls les fichiers SQL déclarés par `gf_db/migrations.lua` sont admis.
La livraison exclut le contenu de `gf_lobby/data`,
sauf le témoin vide `.gitkeep`. Ces contrôles ne valident pas le contenu des
médias ajoutés localement. Le démarrage courant de la production reste
indépendant du contrôle hors ligne.

Une réussite prouve une correspondance locale avec la référence fournie.
Elle ne prouve ni l'origine de cette référence, ni la signature, ni la
licence. Les interfaces, les contenus des médias et les autres ressources
du serveur demandent une revue séparée.

## Recette

- En développement isolé, fixer `TXADMIN=false` et `MAX_PLAYERS=48` avant
  le [démarrage](debug-test.md). Contrôler le journal et les index
  `resource.rpf.db` et `resource.sfl.db`. Aucun script serveur, SQL, fichier
  de travail ou double de modèle en clair ne doit partir au client.
- Sur la recette autorisée, vérifier le chargement des lots, les armes en
  main et au sol, les accessoires, les skins de près et de loin, les
  véhicules, les menus et le HUD. Examiner les avertissements mémoire et
  comparer avec `python scripts/poids_modeles.py` avant chiffrement.
- À deux joueurs, faire une manche d'Attaque, revenir au lobby et rejoindre
  la Redzone. Vérifier les dégâts et le crédit d'élimination avec les armes
  attribuées, y compris après réapparition. Confirmer le refus d'une arme
  de test non attribuée et du tir tardif pendant la transition, sans
  bannissement. Essayer aussi les poings et la prise de véhicule.
- Sur un second serveur de test contrôlé par l'équipe, avec un compte qui
  ne possède aucun droit sur ces ressources, tenter de lancer les mêmes
  fichiers. Le refus doit explicitement indiquer le droit manquant.
  Une erreur de dépendance, de script ou de copie ne valide pas ce test.

En cas d'échec, conserver la livraison hors production et restaurer la
dernière version privée validée. Revenir ensemble aux manifestes et scripts
de cette version, sans mélanger les lots. Pour un faux positif de transition,
le mode `journal` de `loadout-inconnu` dans `gf_core/config_serveur.lua`
permet une observation en développement. Voir l'[ADR 0028](adr/0028-protection-addons.md).
