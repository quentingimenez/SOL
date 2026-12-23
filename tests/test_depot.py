"""Tests de cohérence du dépôt SOL.

Ces tests ne démarrent pas le serveur : le job « Docker » de la CI s'en charge
(construction de l'image puis démarrage réel des ressources). Ils vérifient que
les fichiers du dépôt restent cohérents entre eux, pour qu'une pull request ne
puisse pas casser silencieusement les manifestes, les maps, la configuration ou
la documentation.

Lancement local :  python -m unittest discover -s tests -v
En CI          :  python3 -m unittest discover -s tests -v
"""

from __future__ import annotations

import json
import math
import os
import re
import shutil
import subprocess
import unittest
from pathlib import Path
from typing import ClassVar
from urllib.parse import unquote

RACINE = Path(__file__).resolve().parents[1]
RESSOURCES = RACINE / "server-data" / "resources"
BASE_SOL = RESSOURCES / "[sol]"
# Cette liste est calculée au chargement du module à partir des ressources
# effectivement présentes dans le dépôt : elle n'est pas recopiée à la main.
RESSOURCES_SOL = tuple(
    sorted(
        dossier.name
        for dossier in BASE_SOL.iterdir()
        if dossier.is_dir()
        and dossier.name.startswith("gf_")
        and (dossier / "fxmanifest.lua").is_file()
    )
)
# Ressources de développement, ensure par le pilote de test et jamais par
# server.cfg : gf_testbridge ne doit pas démarrer sur une installation réelle.
RESSOURCES_DEV = frozenset({"gf_testbridge"})
RESSOURCES_SERVEUR = tuple(r for r in RESSOURCES_SOL if r not in RESSOURCES_DEV)
MAPS_JSON = RESSOURCES / "[sol]" / "gf_maps" / "data" / "maps.json"

# Taille maximale tolérée (nombre de lignes) des fichiers déjà au-dessus de 600
# lignes (règle A6). Cliquet : chaque valeur ne peut que baisser, et une entrée
# devient caduque dès que le fichier repasse sous la limite ou disparaît.
TAILLES_TOLEREES = {
    "server-data/resources/[sol]/gf_admin/html/app.js": 830,
    "server-data/resources/[sol]/gf_attack/rules.lua": 693,
    "server-data/resources/[sol]/gf_attack/server.lua": 775,
    "server-data/resources/[sol]/gf_core/server.lua": 913,
    "server-data/resources/[sol]/gf_lobby/client.lua": 1171,
    "server-data/resources/[sol]/gf_lobby/html/js/creator.js": 1804,
    "server-data/resources/[sol]/gf_lobby/html/js/modes.js": 790,
    "server-data/resources/[sol]/gf_lobby/html/js/squad.js": 681,
    "server-data/resources/[sol]/gf_menu/html/js/app.js": 620,
}

MOTS_SCRIPTS = (
    "client_script",
    "client_scripts",
    "server_script",
    "server_scripts",
    "shared_script",
    "shared_scripts",
    "ui_page",
    "files",
)

# Verrous de FXServer exigés dans server.cfg (SEC-06) : convar -> (commande, valeur).
VERROUS_SERVER_CFG = {
    "sv_scriptHookAllowed": ("", "0"),
    "sv_pureLevel": ("", "1"),
    "sv_endpointPrivacy": ("", "true"),
    "sv_enableNetworkedPhoneExplosions": ("set", "false"),
    "sv_enableNetworkedScriptEntityStates": ("set", "false"),
    "sv_stateBagStrictMode": ("setr", "true"),
    "sv_enableNetworkedSounds": ("set", "false"),
}


def lire(chemin: Path) -> str:
    return chemin.read_text(encoding="utf-8")


def liens_relatifs(texte: str) -> list[str]:
    """Cibles des liens et images Markdown ou HTML qui restent dans le dépôt.

    Les adresses avec un schéma (`https:`, `mailto:`) sont écartées : seuls les
    chemins et les ancres que le dépôt peut vérifier sont rendus.
    """
    cibles = re.findall(r"\]\(([^)\s]+)\)", texte)
    cibles += re.findall(r"""(?:src|href)=["']([^"']+)["']""", texte)
    return [cible for cible in cibles if not re.match(r"[a-zA-Z][a-zA-Z0-9+.-]*:", cible)]


def ancres_markdown(texte: str) -> set[str]:
    """Ancres que GitHub donne aux titres d'un document Markdown."""
    ancres = set()
    for titre in re.findall(r"(?m)^#{1,6}[ \t]+(.+?)[ \t]*$", texte):
        ancres.add(re.sub(r"[^\w\- ]", "", titre.lower()).replace(" ", "-"))
    return ancres


def dossiers_ressources() -> list[Path]:
    dossiers = []
    for dossier in RESSOURCES.iterdir():
        if not dossier.is_dir():
            continue
        if dossier.name.startswith("[") and dossier.name.endswith("]"):
            dossiers.extend(p for p in dossier.iterdir() if p.is_dir())
        else:
            dossiers.append(dossier)
    return sorted(dossiers)


def manifestes() -> list[Path]:
    return [p / "fxmanifest.lua" for p in dossiers_ressources() if (p / "fxmanifest.lua").is_file()]


def scripts_sol() -> list[Path]:
    """Fichiers .lua/.js des ressources SOL, hors dossiers vendor."""
    return sorted(
        chemin
        for chemin in BASE_SOL.rglob("*")
        if chemin.is_file()
        and chemin.suffix in {".lua", ".js"}
        and not any(
            dossier.lower() == "vendor"
            for dossier in chemin.relative_to(BASE_SOL).parent.parts
        )
    )


def chemins_declares(manifeste: Path) -> set[str]:
    """Chemins de fichiers cités par un fxmanifest (scripts, ui_page, files)."""
    texte = lire(manifeste)
    chemins: set[str] = set()
    for mot in MOTS_SCRIPTS:
        motif = rf"\b{mot}\b\s*(\{{[^}}]*\}}|'[^']*'|\"[^\"]*\")"
        for trouve in re.finditer(motif, texte):
            bloc = trouve.group(1)
            for simple, double in re.findall(r"'([^']+)'|\"([^\"]+)\"", bloc):
                chemin = simple or double
                if chemin:
                    chemins.add(chemin)
    return chemins


def scripts_client(manifeste: Path) -> set[str]:
    """Scripts Lua exécutés par le client (client_script(s) et shared_script(s))."""
    texte = re.sub(r"--[^\n]*", "", lire(manifeste))
    chemins: set[str] = set()
    for mot in ("client_scripts", "client_script", "shared_scripts", "shared_script"):
        motif = rf"\b{mot}\b\s*(\{{[^}}]*\}}|'[^']*'|\"[^\"]*\")"
        for trouve in re.finditer(motif, texte):
            for simple, double in re.findall(r"'([^']+)'|\"([^\"]+)\"", trouve.group(1)):
                chemins.add(simple or double)
    return chemins


# Page NUI : chemins locaux cités par script src et link href. Les URL
# (nui://, https://, data:, //) et les chemins absolus ne sont pas des fichiers
# de la ressource et sont ignorés.
MOTIF_UI_PAGE = re.compile(r"\bui_page\s+['\"]([^'\"]+)['\"]")
MOTIF_BLOC_FILES = re.compile(r"\bfiles\s*\{([^}]*)\}", re.DOTALL)
MOTIF_REF_PAGE = re.compile(
    r"<(?:script|link)\b[^>]*?\b(?:src|href)\s*=\s*[\"']([^\"']+)[\"']",
    re.IGNORECASE,
)
MOTIF_NON_LOCAL = re.compile(r"^(?:[a-z][a-z0-9+.-]*:|/)", re.IGNORECASE)


def fichiers_files_declares(manifeste: Path) -> list[str]:
    """Entrées des blocs files { } du fxmanifest, commentaires Lua retirés."""
    texte = re.sub(r"--[^\n]*", "", lire(manifeste))
    entrees: list[str] = []
    for bloc in MOTIF_BLOC_FILES.findall(texte):
        for simple, double in re.findall(r"'([^']+)'|\"([^\"]+)\"", bloc):
            entrees.append(simple or double)
    return entrees


def refs_locales_de_page(page: Path) -> list[str]:
    """Chemins relatifs cités par la page, sans requête ni ancre."""
    refs: list[str] = []
    for ref in MOTIF_REF_PAGE.findall(lire(page)):
        if MOTIF_NON_LOCAL.match(ref):
            continue
        refs.append(ref.split("?", 1)[0].split("#", 1)[0])
    return refs


def couvert_par_files(rel: str, entrees: list[str], ressource: Path) -> bool:
    """Le chemin relatif est une entrée exacte de files, ou un motif qui le désigne."""
    for entree in entrees:
        if entree == rel:
            return True
        if "*" in entree and any(
            p.is_file() and p.relative_to(ressource).as_posix() == rel
            for p in ressource.glob(entree)
        ):
            return True
    return False


def convars_server_cfg(texte: str) -> dict[str, tuple[str, str]]:
    """Convars sv_* réellement posées : nom -> (commande, valeur). La dernière gagne."""
    reglages: dict[str, tuple[str, str]] = {}
    for ligne in texte.splitlines():
        trouve = re.match(
            r'\s*(?:(set|setr|sets)\s+)?(sv_\w+)\s+"?([^"#\s]*)"?', ligne, re.IGNORECASE
        )
        if trouve:
            commande = (trouve.group(1) or "").lower()
            reglages[trouve.group(2).lower()] = (commande, trouve.group(3).lower())
    return reglages


def commandes_en_commentaire(texte: str) -> list[str]:
    """Textes qu'un « ; » fait sortir d'un commentaire : FXServer les exécute."""
    trouves = (re.search(r"#[^;]*;(.*)", ligne) for ligne in texte.splitlines())
    return [trouve.group(1).strip() for trouve in trouves if trouve]


def cles_env(chemin: Path) -> dict[str, str]:
    valeurs: dict[str, str] = {}
    for ligne in lire(chemin).splitlines():
        ligne = ligne.strip()
        if not ligne or ligne.startswith("#") or "=" not in ligne:
            continue
        cle, valeur = ligne.split("=", 1)
        valeurs[cle.strip()] = valeur.strip()
    return valeurs


def est_nombre(valeur: object) -> bool:
    return (
        isinstance(valeur, (int, float))
        and not isinstance(valeur, bool)
        and math.isfinite(float(valeur))
    )


def bloc_service(texte: str, nom: str) -> str | None:
    """Bloc d'un service ou d'un job (clé indentée de deux espaces)."""
    trouve = re.search(
        rf"(?ms)^  {re.escape(nom)}:\s*$.*?(?=^  [a-z][\w-]*:\s*$|^[a-z][\w-]*:\s*$|\Z)",
        texte,
    )
    return trouve.group(0) if trouve else None


def volumes_declares(texte: str) -> dict[str, str]:
    """Bloc racine `volumes:` : nom logique -> nom explicite (chaîne vide si absent)."""
    section = re.search(r"(?ms)^volumes:\s*\n(.*?)(?=^[a-z][\w-]*:\s*$|\Z)", texte)
    if section is None:
        return {}
    volumes: dict[str, str] = {}
    courant = ""
    for ligne in section.group(1).splitlines():
        trouve = re.match(r"^  ([a-z][\w-]*):\s*(?:#.*)?$", ligne)
        if trouve:
            courant = trouve.group(1)
            volumes[courant] = ""
            continue
        nom = re.match(r"^    name:\s*(\S+)\s*$", ligne)
        if nom and courant:
            volumes[courant] = nom.group(1)
    return volumes


class ManifestesFiveM(unittest.TestCase):
    """Les ressources doivent être déclarées correctement pour démarrer."""

    def test_chaque_ressource_a_un_manifeste(self) -> None:
        sans_manifeste = [
            str(d.relative_to(RACINE)) for d in dossiers_ressources()
            if not (d / "fxmanifest.lua").is_file()
        ]
        self.assertEqual([], sans_manifeste, "un dossier de ressource n'a pas de fxmanifest.lua")

    def test_manifeste_declare_version_et_jeu(self) -> None:
        for manifeste in manifestes():
            # [standalone] : ressource tierce vendorisée (oxmysql, game 'common').
            if manifeste.parent.parent.name == "[standalone]":
                continue
            texte = lire(manifeste)
            with self.subTest(manifeste=str(manifeste.relative_to(RACINE))):
                self.assertRegex(texte, r"fx_version\s+'cerulean'", "fx_version attendu")
                self.assertRegex(texte, r"\bgame\s+'gta5'|\bgames\s*\{", "jeu non déclaré")

    def test_fichiers_declares_existent(self) -> None:
        for manifeste in manifestes():
            # [standalone] : ressource tierce vendorisée (oxmysql, game 'common').
            if manifeste.parent.parent.name == "[standalone]":
                continue
            for chemin in chemins_declares(manifeste):
                # Un chemin préfixé par '@' désigne un script d'une autre
                # ressource FiveM (ex. '@oxmysql/lib/MySQL.lua') : il est résolu
                # par FXServer au chargement et n'existe donc pas dans le dossier
                # de cette ressource. On ne le vérifie pas comme un fichier local.
                if chemin.startswith("@"):
                    continue
                with self.subTest(manifeste=str(manifeste.relative_to(RACINE)), chemin=chemin):
                    # Un motif ('data/**/*.meta') doit désigner au moins un fichier.
                    if "*" in chemin:
                        self.assertTrue(
                            any(p.is_file() for p in manifeste.parent.glob(chemin)),
                            f"aucun fichier ne correspond au motif : {chemin}",
                        )
                        continue
                    self.assertTrue(
                        (manifeste.parent / chemin).is_file(),
                        f"fichier déclaré introuvable : {chemin}",
                    )

    def test_images_des_ressources_sont_declarees(self) -> None:
        # Le client ne reçoit que les fichiers listés : une image qu'il charge
        # lui-même (NUI, CreateRuntimeTextureFromImage) et absente de `files`
        # est introuvable, et CreateRuntimeTextureFromImage échoue sans message
        # clair. Les images que seul le serveur lit (gf_thumbs les envoie en
        # base64) ne sont citées par aucun fichier client et sont ignorées.
        extensions = {".png", ".jpg", ".jpeg", ".webp", ".gif"}
        for manifeste in manifestes():
            declares = chemins_declares(manifeste)
            sources_client = "\n".join(
                lire(source) for source in sorted(manifeste.parent.rglob("*"))
                if source.is_file() and "cache" not in source.parts and (
                    source.suffix in {".html", ".js", ".css"}
                    or source.relative_to(manifeste.parent).as_posix() in scripts_client(manifeste)
                )
            )
            for image in sorted(manifeste.parent.rglob("*")):
                if image.suffix.lower() not in extensions or "cache" in image.parts:
                    continue
                if image.name not in sources_client:
                    continue
                chemin = image.relative_to(manifeste.parent).as_posix()
                with self.subTest(manifeste=str(manifeste.relative_to(RACINE)), image=chemin):
                    self.assertIn(chemin, declares, f"image non déclarée dans files : {chemin}")

    def test_textures_runtime_recoivent_un_handle_de_txd(self) -> None:
        # CreateRuntimeTextureFrom* attend le handle renvoyé par
        # CreateRuntimeTxd. Un nom de dictionnaire en dur provoque
        # « invalid handle » en jeu (erreur déjà rencontrée sur gf_lobby).
        appel_avec_nom = re.compile(r"CreateRuntimeTextureFrom\w*\s*,?\s*\(?\s*['\"]")
        for script in sorted(RESSOURCES.glob("*/gf_*/**/*.lua")):
            for numero, ligne in enumerate(lire(script).splitlines(), start=1):
                with self.subTest(script=str(script.relative_to(RACINE)), ligne=numero):
                    self.assertIsNone(
                        appel_avec_nom.search(ligne),
                        f"txd passé par son nom au lieu du handle de CreateRuntimeTxd : {ligne.strip()}",
                    )

    def test_ressources_sol_listees_dans_les_manifestes(self) -> None:
        noms = {m.parent.name for m in manifestes()}
        for ressource in RESSOURCES_SOL:
            with self.subTest(ressource=ressource):
                self.assertIn(ressource, noms)

    def test_pages_nui_referencent_des_fichiers_declares(self) -> None:
        # Régression (D7 du pass de combat) : gf_lobby chargeait html/css/pass.css
        # et html/js/pass.js sans les déclarer dans files { } ; FiveM ne sert à la
        # NUI que les fichiers déclarés, donc l'onglet ne pouvait pas fonctionner
        # en jeu. Pour toute ressource dont la page ui_page charge un fichier local,
        # ce fichier doit exister sur le disque ET être couvert par files { }.
        for manifeste in manifestes():
            # [standalone] : ressource tierce vendorisée, hors contrôle du dépôt.
            if manifeste.parent.parent.name == "[standalone]":
                continue
            ressource = manifeste.parent
            ui = MOTIF_UI_PAGE.search(lire(manifeste))
            if ui is None:
                continue
            page = ressource / ui.group(1)
            with self.subTest(ressource=ressource.name, page=ui.group(1)):
                self.assertTrue(page.is_file(), f"page ui_page introuvable : {ui.group(1)}")
            if not page.is_file():
                continue
            entrees = fichiers_files_declares(manifeste)
            for ref in refs_locales_de_page(page):
                chemin = Path(os.path.normpath(page.parent / ref))
                with self.subTest(ressource=ressource.name, reference=ref, controle="chemin"):
                    self.assertTrue(chemin.is_relative_to(ressource),
                                    f"référence hors de la ressource : {ref}")
                    if not chemin.is_relative_to(ressource):
                        continue
                rel = chemin.relative_to(ressource).as_posix()
                with self.subTest(ressource=ressource.name, reference=ref, controle="disque"):
                    self.assertTrue(chemin.is_file(), f"fichier référencé par la page absent du disque : {rel}")
                with self.subTest(ressource=ressource.name, reference=ref, controle="files"):
                    self.assertTrue(couvert_par_files(rel, entrees, ressource),
                                    f"fichier référencé par la page non déclaré dans files {{}} : {rel}")


class ConfigurationServeur(unittest.TestCase):
    """server.cfg, .env.example et fichiers ignorés restent cohérents."""

    def test_server_cfg_demarre_les_ressources_sol(self) -> None:
        texte = lire(RACINE / "server-data" / "server.cfg")
        assurees = re.findall(r"^\s*ensure\s+(\S+)", texte, re.MULTILINE)
        for ressource in RESSOURCES_SERVEUR:
            with self.subTest(ressource=ressource):
                self.assertIn(ressource, assurees, "ressource absente de server.cfg")
                self.assertTrue(
                    (RESSOURCES / "[sol]" / ressource).is_dir(),
                    "ressource assurée mais absente du dépôt",
                )

    def test_server_cfg_n_assure_pas_la_passerelle_de_test(self) -> None:
        texte = lire(RACINE / "server-data" / "server.cfg")
        assurees = re.findall(r"^\s*ensure\s+(\S+)", texte, re.MULTILINE)
        self.assertNotIn(
            "gf_testbridge", assurees,
            "gf_testbridge est une ressource de dev : seul le pilote l'ensure par rcon",
        )
        self.assertTrue(
            (RESSOURCES / "[sol]" / "gf_testbridge").is_dir(),
            "dossier de la passerelle de test absent du dépôt",
        )

    def test_server_cfg_n_assure_pas_de_ressource_supprimee(self) -> None:
        texte = lire(RACINE / "server-data" / "server.cfg")
        assurees = re.findall(r"^\s*ensure\s+(\S+)", texte, re.MULTILINE)
        for disparue in ("sessionmanager", "hardcap"):
            with self.subTest(ressource=disparue):
                self.assertNotIn(
                    disparue, assurees,
                    "ressource supprimée de FXServer : le serveur refuserait de démarrer",
                )

    def test_server_cfg_pose_les_verrous_de_fxserver(self) -> None:
        # SEC-06 : un verrou retiré, désactivé ou redéfini plus bas doit se voir.
        reglages = convars_server_cfg(lire(RACINE / "server-data" / "server.cfg"))
        for nom, attendu in VERROUS_SERVER_CFG.items():
            with self.subTest(convar=nom):
                self.assertIn(nom.lower(), reglages, "verrou absent de server.cfg")
                self.assertEqual(attendu, reglages[nom.lower()], "verrou désactivé ou mal posé")

    def test_server_cfg_pose_la_limite_des_clips_killcam(self) -> None:
        # Killcam : le débit d'envoi du tueur suit cette limite (docs/killcam.md). FXServer ne lit
        # ces convars qu'à la création du limiteur, au premier clip : elles sont posées hors commentaire.
        texte = lire(RACINE / "server-data" / "server.cfg")
        posees = {
            nom.lower(): int(valeur)
            for nom, valeur in re.findall(
                r"^\s*set\s+(rateLimiter_latentEventFlood_(?:rate|burst))\s+(\d+)\s*(?:#.*)?$",
                texte,
                re.MULTILINE | re.IGNORECASE,
            )
        }
        cle_taux = "ratelimiter_latenteventflood_rate"
        cle_rafale = "ratelimiter_latenteventflood_burst"
        self.assertIn(cle_taux, posees, "limite de fragments absente de server.cfg")
        self.assertIn(cle_rafale, posees, "rafale de fragments absente de server.cfg")
        self.assertGreater(
            posees[cle_taux], 150,
            "limite au défaut de FXServer : un clip de killcam n'arrive pas dans WaitMs",
        )
        self.assertGreaterEqual(posees[cle_rafale], posees[cle_taux], "rafale inférieure à la limite")

    def test_server_cfg_n_execute_aucun_commentaire(self) -> None:
        # Vu au démarrage : « No such command décision » (piège « server.cfg »).
        texte = lire(RACINE / "server-data" / "server.cfg")
        self.assertEqual([], commandes_en_commentaire(texte))

    def test_lecture_des_commandes_en_commentaire(self) -> None:
        texte = "# rien ici\nensure a; ensure b\n# fin ; quit\nset c 1 # un; deux\n#;x\n"
        self.assertEqual(["quit", "deux", "x"], commandes_en_commentaire(texte))

    def test_lecture_des_convars_de_server_cfg(self) -> None:
        # Commentaires ignorés, dernière valeur retenue, guillemets retirés.
        texte = 'sv_a 1\n# sv_a 9\nsetr sv_b "true" # fin\n  set sv_c x\nSV_A 2\nensure gf_core\n'
        attendu = {"sv_a": ("", "2"), "sv_b": ("setr", "true"), "sv_c": ("set", "x")}
        self.assertEqual(attendu, convars_server_cfg(texte))

    def test_env_exemple_contient_les_cles_requises(self) -> None:
        valeurs = cles_env(RACINE / ".env.example")
        for cle in (
            "LICENSE_KEY",
            "SERVER_NAME",
            "MAX_PLAYERS",
            "MARIADB_ROOT_PASSWORD",
            "MARIADB_DATABASE",
            "MARIADB_USER",
            "MARIADB_PASSWORD",
        ):
            with self.subTest(cle=cle):
                self.assertIn(cle, valeurs, "clé absente de .env.example")

    def test_env_exemple_ne_contient_aucun_secret(self) -> None:
        valeurs = cles_env(RACINE / ".env.example")
        self.assertEqual("change_moi", valeurs.get("LICENSE_KEY"))
        for cle, valeur in valeurs.items():
            if "PASSWORD" in cle:
                with self.subTest(cle=cle):
                    self.assertTrue(
                        valeur.startswith("change_moi"),
                        "un mot de passe réel semble présent dans .env.example",
                    )

    def test_archives_et_telechargements_exclus_de_git_et_docker(self) -> None:
        for fichier, prefixe in ((".gitignore", ""), (".dockerignore", "**/")):
            lignes = lire(RACINE / fichier).splitlines()
            for suffixe in ("zip", "rar", "7z", "crdownload"):
                with self.subTest(fichier=fichier, suffixe=suffixe):
                    self.assertIn(f"{prefixe}*.{suffixe}", lignes)
        self.assertIn(".fxap", lire(RACINE / ".gitignore").splitlines())

    def test_gitignore_protege_les_secrets(self) -> None:
        lignes = {
            ligne.strip()
            for ligne in lire(RACINE / ".gitignore").splitlines()
            if ligne.strip() and not ligne.startswith("#")
        }
        for motif in (".env", "server-data/secrets.cfg", "server-data/cache/"):
            with self.subTest(motif=motif):
                self.assertIn(motif, lignes)

    def test_dockerignore_exclut_secrets_et_cache(self) -> None:
        lignes = {ligne.strip() for ligne in lire(RACINE / ".dockerignore").splitlines()}
        for motif in (".env", "server-data/secrets.cfg", "server-data/cache/"):
            with self.subTest(motif=motif):
                self.assertIn(motif, lignes)


class GardeReseau(unittest.TestCase):
    """Le garde réseau (SEC-06) reste en place et ne bloque pas le jeu normal."""

    CORE = BASE_SOL / "gf_core"

    EVENEMENTS = (
        "giveWeaponEvent",
        "removeWeaponEvent",
        "removeAllWeaponsEvent",
        "clearPedTasksEvent",
        "ptFxEvent",
        "fireEvent",
        "startProjectileEvent",
        "entityCreating",
    )

    # Ce que server.cfg coupe ou que le garde refuse à la création : un script client
    # qui s'en sert serait cassé sans un mot. L'ajouter demande d'abord d'ouvrir le verrou.
    INTERDITS_CLIENT: ClassVar[dict[str, str]] = {
        r"\bCreateObject\w*\s*\(": "entityCreating refuse les objets créés par un script (Config.NetGuardAllowed)",
        r"\bPlaySoundFrom(Coord|Entity)\s*\(": "sv_enableNetworkedSounds est à false (server.cfg)",
        r"\bstate\s*:\s*set\s*\(": "sv_stateBagStrictMode est à true (server.cfg)",
        r"\.state\.\w+\s*=[^=]": "sv_stateBagStrictMode est à true (server.cfg)",
        r"\.state\[[^\]]+\]\s*=[^=]": "sv_stateBagStrictMode est à true (server.cfg)",
    }

    # Entités créées par un script client, et pourquoi le garde les laisse passer.
    CREATIONS_CLIENT: ClassVar[dict[tuple[str, str], str]] = {
        ("gf_admin/terrasse.lua", "CreateObjectNoOffset"): "terrasse et végétation locales hors réseau",
        ("gf_attack/radio_client.lua", "CreateObjectNoOffset"): "radio locale, isNetwork vérifié ci-dessous",
        ("gf_core/client.lua", "CreateVehicle"): "réseau, modèle du catalogue gf_vehicles",
        ("gf_menu/client.lua", "ClonePed"): "réseau (angle passé en isNetwork), modèle freemode",
        ("gf_thumbs/client.lua", "CreateVehicle"): "locale",
        ("gf_thumbs/client.lua", "CreateWeaponObject"): "réseau non exclu, script gf_thumbs autorisé",
        ("gf_vehicles/client.lua", "CreateVehicle"): "locale",
    }

    def scripts_client_sol(self) -> list[Path]:
        return sorted(
            manifeste.parent / chemin
            for manifeste in manifestes()
            if manifeste.parent.name in RESSOURCES_SOL
            for chemin in scripts_client(manifeste)
            if chemin.endswith(".lua") and not chemin.startswith("@")
        )

    def sans_commentaires(self, script: Path) -> str:
        return re.sub(r"--[^\n]*", "", lire(script))

    def bloc_config(self, nom: str) -> str:
        config = lire(self.CORE / "config_serveur.lua")
        bloc = re.search(rf"^Config\.{nom} = \{{(.*?)^\}}", config, re.DOTALL | re.MULTILINE)
        self.assertIsNotNone(bloc, f"Config.{nom} absent de gf_core/config_serveur.lua")
        return bloc.group(1)

    def liste_autorisee(self, nom: str) -> list[str]:
        liste = re.search(
            rf"^\s*{nom} = \{{(.*?)\}}", self.bloc_config("NetGuardAllowed"), re.MULTILINE
        )
        self.assertIsNotNone(liste, f"Config.NetGuardAllowed.{nom} absent")
        return re.findall(r"'(\w+)'", liste.group(1))

    def test_chaque_evenement_est_annule_dans_la_config_livree(self) -> None:
        reglages = dict(
            re.findall(r"^\s*(\w+)\s*=\s*(\w+)", self.bloc_config("NetGuard"), re.MULTILINE)
        )
        self.assertEqual({nom: "true" for nom in self.EVENEMENTS}, reglages)

    def test_le_garde_est_charge_par_gf_core(self) -> None:
        # L'ordre compte : les modules purs avant les handlers qui les appellent.
        manifeste = self.sans_commentaires(self.CORE / "fxmanifest.lua")
        scripts = re.findall(r"server_script\s+'([^']+)'", manifeste)
        self.assertIn("server_net_guard.lua", scripts)
        for avant in ("joueurs.lua", "shot_validation.lua", "state_guard.lua", "net_guard.lua"):
            with self.subTest(avant=avant):
                self.assertIn(avant, scripts)
                self.assertLess(scripts.index(avant), scripts.index("server_net_guard.lua"))

    def test_chaque_gestionnaire_est_enregistre_par_son_nom(self) -> None:
        # Un gestionnaire qui disparaît laisse passer l'événement : son nom reste en clair.
        texte = lire(self.CORE / "server_net_guard.lua")
        self.assertIn("GardeReseau.refusePersonnage(", texte)
        self.assertIn("if not Config.NetGuard[evenement] then return end", texte)
        joueurs = self.sans_commentaires(self.CORE / "joueurs.lua")
        self.assertIn("AddEventHandler('playerDropped', function()", joueurs)
        self.assertIn("action(v.uid, v.route, depart)", joueurs)
        self.assertIn("Joueurs.auRetrait(function(uid)", texte)
        self.assertIn("GardeEtat.oublier(limites, uid)", texte)
        self.assertIn("debits[uid] = nil", texte)
        for nom in self.EVENEMENTS:
            with self.subTest(evenement=nom):
                if nom == "entityCreating":
                    self.assertIn("AddEventHandler('entityCreating', function(entity)", texte)
                else:
                    self.assertIn(f"AddEventHandler('{nom}', surPersonnage('{nom}'))", texte)

    def test_vehicules_des_modes_au_catalogue(self) -> None:
        vehicules = lire(BASE_SOL / "gf_vehicles" / "config.lua")
        catalogue = set(re.findall(r"^\s*\{ model = '(\w+)'", vehicules, re.MULTILINE))
        self.assertTrue(catalogue, "catalogue de véhicules illisible")
        autorises = catalogue | set(self.liste_autorisee("vehicles"))
        for ressource in ("gf_attack", "gf_redzone"):
            with self.subTest(ressource=ressource):
                config = lire(BASE_SOL / ressource / "config_serveur.lua") + lire(BASE_SOL / ressource / "config.lua")
                modele = re.search(r"^Config\.Vehicle = '(\w+)'", config, re.MULTILINE)
                self.assertIsNotNone(modele, "véhicule du mode introuvable")
                self.assertIn(modele.group(1), autorises, "véhicule du mode refusé par entityCreating")

    def test_aucun_script_client_n_utilise_ce_qui_est_coupe(self) -> None:
        scripts = self.scripts_client_sol()
        self.assertGreater(len(scripts), 20, "scripts client introuvables")
        for script in scripts:
            texte = self.sans_commentaires(script)
            if script.parent.name == "gf_admin" and script.name == "terrasse.lua":
                objet_local = "CreateObjectNoOffset(hash, x, y, z, false, false, false)"
                self.assertEqual(texte.count(objet_local), 1)
                texte = texte.replace(objet_local, "0", 1)
            if script.parent.name == "gf_attack" and script.name == "radio_client.lua":
                # Seul le talkie local échappe à entityCreating. Un autre appel ou
                # un argument réseau variable doit toujours faire échouer le test.
                self.assertIn("local modele = joaat('prop_cs_hand_radio')", texte)
                local_radio = "CreateObjectNoOffset(modele, pos.x, pos.y, pos.z, false, false, false)"
                self.assertEqual(texte.count(local_radio), 1)
                texte = texte.replace(local_radio, "0", 1)
            for motif, raison in self.INTERDITS_CLIENT.items():
                with self.subTest(script=script.relative_to(RACINE).as_posix(), motif=motif):
                    self.assertNotRegex(texte, motif, raison)

    def test_inventaire_des_entites_creees_par_le_client(self) -> None:
        motif = re.compile(
            r"\b(Create(?:Vehicle|Ped|RandomPed|WeaponObject|MissionTrain|Train|Object|\w*Pickup)\w*|ClonePed\w*)\s*\("
        )
        trouvees = {
            (f"{script.parent.name}/{script.name}", natif)
            for script in self.scripts_client_sol()
            for natif in motif.findall(self.sans_commentaires(script))
        }
        self.assertEqual(
            set(self.CREATIONS_CLIENT),
            trouvees,
            "création d'entité ajoutée ou retirée : vérifier le garde réseau "
            "(gf_core/net_guard.lua), puis mettre cet inventaire à jour",
        )


class InfraDocker(unittest.TestCase):
    """Les garde-fous d'exploitation (lot 1 du durcissement) restent en place."""

    COMPOSE = RACINE / "docker-compose.yml"
    ENTRYPOINT = RACINE / "docker" / "entrypoint.sh"

    def service(self, nom: str) -> str:
        """Texte d'un service Compose (bloc indenté de deux espaces)."""
        texte = lire(self.COMPOSE)
        bloc = re.search(
            rf"(?ms)^  {nom}:\s*$.*?(?=^  [a-z][\w-]*:\s*$|^[a-z][\w-]*:\s*$|\Z)",
            texte,
        )
        self.assertIsNotNone(bloc, f"service {nom} absent de docker-compose.yml")
        return bloc.group(0)

    def test_txadmin_n_est_joignable_que_depuis_la_machine(self) -> None:
        texte = lire(self.COMPOSE)
        self.assertIn("127.0.0.1:40120:40120/tcp", texte)
        self.assertNotRegex(texte, r'(?m)^\s*-\s*"40120:40120/tcp"')

    def test_fxserver_a_un_healthcheck(self) -> None:
        bloc = self.service("fxserver")
        self.assertIn("healthcheck:", bloc)
        self.assertIn("30120/dynamic.json", bloc)
        self.assertIn("start_period: 120s", bloc)

    def test_services_ont_une_limite_memoire(self) -> None:
        self.assertIn("mem_limit: ${FXSERVER_MEMORY_LIMIT:-4g}", self.service("fxserver"))
        self.assertIn("mem_limit: ${MARIADB_MEMORY_LIMIT:-2g}", self.service("mariadb"))

    def test_nom_de_projet_compose_fixe(self) -> None:
        self.assertRegex(lire(self.COMPOSE), r"(?m)^name:\s+sol\s*$")

    def test_secrets_cfg_est_protege(self) -> None:
        texte = lire(self.ENTRYPOINT)
        self.assertIn("umask 077", texte)
        self.assertIn('chmod 600 "$DATA/secrets.cfg"', texte)

    def test_limites_memoire_sont_documentees(self) -> None:
        texte = lire(RACINE / ".env.example")
        for cle in ("FXSERVER_MEMORY_LIMIT", "MARIADB_MEMORY_LIMIT"):
            with self.subTest(cle=cle):
                self.assertIn(cle, texte, "variable absente de .env.example")

    def test_dockerfile_from_est_epingle_par_digest(self) -> None:
        texte = lire(RACINE / "Dockerfile")
        self.assertRegex(
            texte,
            r"(?m)^FROM\s+\S+@sha256:[0-9a-f]{64}(?:\s+AS\s+\w+)?\s*$",
            "l'image de base doit être épinglée par digest",
        )

    def test_image_mariadb_est_epinglee_par_digest(self) -> None:
        self.assertRegex(
            self.service("mariadb"),
            r"(?m)^\s+image:\s*mariadb:11\.4@sha256:[0-9a-f]{64}\s*$",
            "MariaDB doit être épinglée par digest dans le socle",
        )

    def test_entrypoint_amorce_les_maps(self) -> None:
        texte = lire(self.ENTRYPOINT)
        for nom in ("GF_SEED_MAPS", "MAPS_DEFAUT"):
            with self.subTest(nom=nom):
                self.assertIn(nom, texte, "amorçage de maps.json incomplet")

    def test_entrypoint_complete_les_donnees_sans_ecraser(self) -> None:
        texte = lire(self.ENTRYPOINT)
        self.assertIn("GF_SEED_DATA", texte)
        self.assertIn("cp -Rn", texte, "le complément depuis l'image ne doit pas écraser")
        for dossier in ("gf_thumbs/thumbs", "gf_vehicles/custom"):
            with self.subTest(dossier=dossier):
                self.assertIn(dossier, texte)


class EnvironnementsCompose(unittest.TestCase):
    """Le découpage socle / dev / prod reste utilisable sans ambiguïté.

    Le socle ne se lance jamais seul : le dev ajoute la construction locale et
    le montage des scripts, la prod ajoute l'image publiée et ses volumes.
    """

    SOCLE = RACINE / "docker-compose.yml"
    DEV = RACINE / "docker-compose.dev.yml"
    PROD = RACINE / "docker-compose.prod.yml"

    def bloc(self, chemin: Path, nom: str) -> str:
        bloc = bloc_service(lire(chemin), nom)
        if bloc is None:
            self.fail(f"service {nom} absent de {chemin.name}")
        return bloc

    def test_les_trois_fichiers_compose_existent(self) -> None:
        for fichier in (self.SOCLE, self.DEV, self.PROD):
            with self.subTest(fichier=fichier.name):
                self.assertTrue(fichier.is_file(), "fichier Compose manquant")
                self.assertGreater(
                    len(lire(fichier).strip()), 100, "fichier Compose vide ou presque"
                )

    def test_dev_construit_l_image_et_monte_les_scripts(self) -> None:
        bloc = self.bloc(self.DEV, "fxserver")
        self.assertRegex(
            bloc,
            r"(?m)^\s+build:\s*(\.\s*$|\n\s+context:\s*\.\s*$)",
            "build local absent",
        )
        self.assertIn(
            "./server-data:/opt/fivem/server-data",
            bloc,
            "les scripts du dépôt ne sont pas montés en dev",
        )
        self.assertRegex(
            bloc,
            r"(?m)^\s+BUILD_SHA:\s*\$\{BUILD_SHA:-dev\}\s*$",
            "le dev doit transmettre le sha du build (valeur de repli « dev »)",
        )

    def test_dev_garde_les_volumes_du_socle(self) -> None:
        self.assertEqual(
            {},
            volumes_declares(lire(self.DEV)),
            "le dev ne doit pas renommer les volumes (installation existante)",
        )

    def test_prod_utilise_l_image_publiee_et_le_volume_maps(self) -> None:
        bloc = self.bloc(self.PROD, "fxserver")
        self.assertIn("image: ${IMAGE_REF", bloc, "IMAGE_REF absente de la surcouche prod")
        self.assertIn(
            "/opt/fivem/server-data/resources/[sol]/gf_maps/data",
            bloc,
            "le volume maps n'est pas monté au bon endroit",
        )
        self.assertNotIn(
            "./server-data:",
            lire(self.PROD),
            "la production ne doit pas monter le dossier du dépôt",
        )

    def test_prod_active_l_amorcage_des_maps(self) -> None:
        bloc = self.bloc(self.PROD, "fxserver")
        self.assertRegex(bloc, r'GF_SEED_MAPS:\s*"?true"?', "GF_SEED_MAPS doit valoir true")

    def test_prod_volumes_sont_nommes_et_distincts_du_dev(self) -> None:
        prod = volumes_declares(lire(self.PROD))
        dev = lire(self.DEV)
        socle = lire(self.SOCLE)
        for volume, nom in (
            ("txdata", "sol-prod-txdata"),
            ("dbdata", "sol-prod-dbdata"),
            ("maps", "sol-prod-maps"),
            ("characters", "sol-prod-characters"),
            ("thumbs", "sol-prod-thumbs"),
            ("vehicles", "sol-prod-vehicles"),
            ("journal", "sol-prod-journal"),
        ):
            with self.subTest(volume=volume):
                self.assertEqual(prod.get(volume), nom, "volume de production mal nommé")
                self.assertNotIn(nom, dev, "volume de production présent dans le dev")
                self.assertNotIn(nom, socle, "volume de production présent dans le socle")

    def test_la_reprise_du_journal_est_isolee_et_privee(self) -> None:
        staging = RACINE / "docker-compose.staging.yml"
        chemin = "journal:/opt/fivem/server-data/resources/[sol]/gf_journal/reprise"
        for compose in (staging, self.PROD):
            self.assertIn(chemin, self.bloc(compose, "fxserver"))
        self.assertEqual(volumes_declares(lire(staging)).get("journal"), "sol-staging-journal")
        for filtre in (".gitignore", ".dockerignore"):
            self.assertIn("server-data/resources/*/gf_journal/reprise/*.json", lire(RACINE / filtre))
        dossier = RESSOURCES / "[sol]" / "gf_journal"
        self.assertTrue((dossier / "reprise" / ".gitkeep").is_file())
        self.assertIn("server_only 'yes'", lire(dossier / "fxmanifest.lua"))
        table = RESSOURCES / "[sol]" / "gf_db" / "migrations" / "0020_gf_journal_lots.sql"
        self.assertIn("PRIMARY KEY", lire(table))

    def test_prod_persiste_les_donnees_creees_en_jeu(self) -> None:
        # Photos des menus (/thumbs) et véhicule de base + customs (gf_vehicles) :
        # sans volume, une mise à jour de l'image les effacerait.
        bloc = self.bloc(self.PROD, "fxserver")
        for montage in (
            "thumbs:/opt/fivem/server-data/resources/[sol]/gf_thumbs/thumbs",
            "vehicles:/opt/fivem/server-data/resources/[sol]/gf_vehicles/custom",
        ):
            with self.subTest(montage=montage):
                self.assertIn(montage, bloc, "donnée de jeu non persistée en production")
        self.assertRegex(bloc, r'GF_SEED_DATA: *"?true"?', "GF_SEED_DATA doit valoir true")

    def test_socle_n_a_pas_de_build_ni_d_image_pour_fxserver(self) -> None:
        bloc = self.bloc(self.SOCLE, "fxserver")
        self.assertNotRegex(bloc, r"(?m)^\s+build:", "le socle ne doit pas construire d'image")
        self.assertNotRegex(bloc, r"(?m)^\s+image:", "le socle ne doit pas choisir d'image")


class StatistiquesPersistantes(unittest.TestCase):
    """gf_stats, oxmysql et les événements de statistiques restent câblés."""

    def test_server_cfg_demarre_oxmysql_avant_gf_stats(self) -> None:
        texte = lire(RACINE / "server-data" / "server.cfg")
        ox = texte.find("ensure oxmysql")
        stats = texte.find("ensure gf_stats")
        self.assertGreaterEqual(ox, 0, "ensure oxmysql absent")
        self.assertGreater(stats, ox, "gf_stats doit démarrer après oxmysql")

    def test_schema_cree_la_table_gf_stats_players(self) -> None:
        texte = lire(
            RESSOURCES / "[sol]" / "gf_db" / "migrations" / "0001_gf_stats_players.sql"
        )
        self.assertIn("CREATE TABLE IF NOT EXISTS gf_stats_players", texte)

    def test_oxmysql_vendorise_present(self) -> None:
        base = RESSOURCES / "[standalone]" / "oxmysql"
        for nom in ("fxmanifest.lua", "LICENSE"):
            with self.subTest(fichier=nom):
                self.assertTrue((base / nom).is_file(), "fichier oxmysql manquant")

    def test_gf_stats_depend_de_oxmysql(self) -> None:
        texte = lire(RESSOURCES / "[sol]" / "gf_stats" / "fxmanifest.lua")
        self.assertRegex(texte, r"dependency\s+'oxmysql'")

    def test_les_modes_emettent_les_evenements_de_stats(self) -> None:
        for mode in ("gf_attack", "gf_redzone", "gf_domination"):
            ressource = RESSOURCES / "[sol]" / mode
            serveur = lire(ressource / "server.lua")
            with self.subTest(mode=mode):
                self.assertIn("TriggerEvent('gf:modeKill'", serveur)
                bilan = serveur
                if mode == "gf_attack":
                    self.assertIn("server_script 'bilan.lua'", lire(ressource / "fxmanifest.lua"))
                    self.assertIn("GfAttackBilan.fin(", serveur)
                    bilan = lire(ressource / "bilan.lua")
                for evenement in ("matchStarted", "matchAborted", "matchEnded", "matchResults"):
                    self.assertIn(f"TriggerEvent('gf:{evenement}'", bilan)

    def test_prod_monte_le_volume_characters(self) -> None:
        texte = lire(RACINE / "docker-compose.prod.yml")
        self.assertIn(
            "characters:/opt/fivem/server-data/resources/[sol]/gf_lobby/data",
            texte,
            "volume characters absent de la production",
        )


class DistributionClient(unittest.TestCase):
    def test_seuls_les_reglages_utiles_au_client_sont_partages(self) -> None:
        publics = {
            "gf_core": {"PlayerModel", "FallDamage", "Weapons", "WeaponSlots",
                        "DisableVehicleCollisions", "HealthRegen"},
            "gf_menu": {"ToggleControl", "ReopenDelayMs", "PageReadyTimeoutMs"},
            "gf_admin": set(),
            "gf_attack": {"Items", "MapFillAlpha", "Teams"},
            "gf_lobby": {"Character", "PedModels", "Stage"},
            "gf_redzone": {"Vehicle"},
            "gf_vehicles": {"DefaultModel", "GameColors", "ModSlots", "PaintTypes", "PlateMaxLength",
                            "PlateStyles", "Vehicles", "WheelTypes", "WindowTints", "XenonColors"},
            "gf_thumbs": {"AutoCapture", "AutoCaptureDelay", "AutoCaptureRetryMs", "Folder",
                          "Fov", "KeyColor", "Kinds", "Studio"},
            "gf_killcam": {"Enabled", "Modes", "Video"},
            "gf_screen": {"Batch", "DrainMs", "EnvelopeBytes", "FragmentBytes", "MaxFrameBytes",
                          "MaxFrameChars", "MaxInFlight", "MaxSeconds", "MaxWaitMs", "Presets", "UploadBps"},
        }
        for nom, attendus in publics.items():
            base = BASE_SOL / nom
            with self.subTest(ressource=nom):
                champs = set()
                for script in scripts_client(base / "fxmanifest.lua"):
                    chemin = BASE_SOL / script[1:] if script.startswith("@") else base / script
                    source = re.sub(r"--[^\n]*", "", lire(chemin))
                    champs.update(re.findall(r"^\s*Config\.(\w+)\s*=", source, re.MULTILINE))
                self.assertEqual(champs, attendus)


    def test_inventaire_des_scripts_client_et_des_lots_escrow(self) -> None:
        from scripts import preparer_escrow as escrow

        # Toute extension de la surface cliente doit être revue explicitement,
        # y compris un ancien server_script devenu shared_script.
        autorises = {
            # demandes.lua ne contient que les numéros locaux du panneau et sa temporisation.
            "gf_admin": "commands demandes client terrasse raccourcis",
            "gf_attack": "config radio_client client",
            "gf_domination": "config client survey",
            "gf_core": "config daylight obstacle_client crash_marker ecrasement vehicule_mode chute client",
            "gf_killcam": "config parts debit enregistrement capture",
            "gf_lobby": "config appearance_schema appearance backdrop scene weather client maintien "
                        "file_client match_client touches hub",
            "gf_maps": "config camera atlas client",
            "gf_menu": "config crosshair_regles crosshair client",
            "gf_redzone": "config regles client",
            "gf_screen": "config flux base64 client",
            "gf_thumbs": "config index @gf_core/crash_marker client",
            "gf_ui": "layers prefs reload client",
            "gf_vehicles": "config client",
            "gf_weapons": "client",
        }
        lots, _ = escrow.planifier(BASE_SOL, escrow.PLAFOND)
        modeles = []
        for ressource in RESSOURCES_SERVEUR:
            base = BASE_SOL / ressource
            client = scripts_client(base / "fxmanifest.lua")
            with self.subTest(ressource=ressource):
                attendus = {f"{nom}.lua" for nom in autorises.get(ressource, "").split()}
                self.assertEqual(client, attendus)
                self.assertEqual(
                    {nom for nom in client if not nom.startswith("@")},
                    {nom for nom in lots.get(ressource, {}) if nom.endswith(".lua") and nom != "fxmanifest.lua"},
                )
            modeles.extend(p for p in (base / "stream").rglob("*") if p.suffix.lower() in escrow.MODELES)
        self.assertCountEqual(
            [chemin for lot in lots.values() for nom, chemin in lot.items() if nom.startswith("stream/")],
            modeles,
        )

    def test_distribution_des_scripts_et_donnees_privees(self) -> None:
        from scripts import preparer_escrow as escrow

        # Les scripts serveur et les données de travail ne font partie d'aucun
        # paquet client, même si un motif de fichiers les désigne indirectement.
        for nom in RESSOURCES_SOL:
            base = BASE_SOL / nom
            manifeste = base / "fxmanifest.lua"
            texte = re.sub(r"--[^\n]*", "", lire(manifeste))
            with self.subTest(ressource=nom):
                self.assertNotRegex(texte, r"(?m)^\s*file\b", "utiliser un bloc files contrôlé")
                client = scripts_client(manifeste)
                self.assertFalse(any("*" in chemin for chemin in client))
                livres = set(client)
                for motif in fichiers_files_declares(manifeste):
                    self.assertNotIn("..", Path(motif).parts)
                    self.assertFalse(motif.startswith("@"))
                    for fichier in base.glob(motif):
                        if fichier.is_file() and fichier.name != ".gitkeep":
                            self.assertIn(fichier.suffix.lower(), escrow.FORMATS_PUBLICS, fichier)
                            livres.add(fichier.relative_to(base).as_posix())
                serveur = set()
                for bloc in re.findall(r"""(?m)^\s*server_scripts?\s*(\{[^}]*\}|'[^']*'|"[^"]*")""", texte):
                    serveur.update(re.findall(r"""['"]([^'"]+)['"]""", bloc))
                if nom == "gf_testbridge":
                    serveur.discard("protocol.lua")  # protocole commun aux deux côtés
                self.assertFalse(serveur & livres, serveur & livres)
                for chemin in livres:
                    self.assertNotRegex(chemin.lower(), r"(^|/)(\.env\b|contrat\.json|migrations/|custom/)|\.(cfg|sql|log|bak|zip|rar)$")
                    if chemin.endswith(".json"):
                        self.assertRegex(chemin, r"^(?:html/data/[^/]+|data/index|data/[^/]+/names)\.json$")
                for fichier in (base / "stream").rglob("*"):
                    if fichier.is_file() and fichier.name != ".gitkeep":
                        formats = escrow.MODELES | {".ytd", ".ytyp"}
                        if nom == "gf_nuketown":
                            formats |= {".ybn", ".ymap"}
                        self.assertIn(fichier.suffix.lower(), formats, fichier)

    def test_donnees_armes_limitees_aux_fichiers_du_jeu(self) -> None:
        base = BASE_SOL / "gf_weapons"
        entrees = fichiers_files_declares(base / "fxmanifest.lua")
        for nom in ("weapons", "weaponcomponents", "weaponarchetypes", "weaponanimations", "pedpersonality"):
            self.assertIn(f"data/**/{nom}.meta", entrees)
        self.assertIn("data/GF_VANILLA_60/vanilla60.patch.meta", entrees)
        self.assertNotIn("data/**/*.meta", entrees)
        # Autoriser les projectiles demanderait aussi une règle réseau adaptée.
        armes = list((base / "data").rglob("weapons.meta"))
        self.assertTrue(armes)
        for arme in armes:
            types = re.findall(r"<FireType>([^<]*)</FireType>", lire(arme))
            self.assertEqual(set(types), {"INSTANT_HIT"}, arme)

    def test_dependances_disponibles_sur_le_client(self) -> None:
        from scripts.contrats import extraire_dependances

        manifestes = {nom: lire(BASE_SOL / nom / "fxmanifest.lua") for nom in RESSOURCES_SOL}
        privees = {
            nom for nom, texte in manifestes.items()
            if re.search(r"""(?m)^\s*server_only\s+['"]yes['"]""", texte)
        }
        for nom, texte in manifestes.items():
            if nom not in privees:
                with self.subTest(ressource=nom):
                    self.assertFalse(privees.intersection(extraire_dependances(texte)))

    def test_fiches_des_participants_reservees_au_serveur(self) -> None:
        from scripts.contrats import extraire_dependances

        for mode in ("gf_attack", "gf_domination", "gf_redzone"):
            with self.subTest(mode=mode):
                texte = lire(BASE_SOL / mode / "fxmanifest.lua")
                self.assertEqual(texte.count("@gf_db/participants.lua"), 1)
                self.assertRegex(texte, r"(?m)^server_scripts?\s+(?:\{\s*)?'@gf_db/participants\.lua'")
                self.assertNotIn("gf_db", extraire_dependances(texte))

    def test_ressources_privees(self) -> None:
        for nom in ("gf_audit", "gf_db", "gf_discord", "gf_inventory",
                    "gf_journal", "gf_pass", "gf_stats"):
            with self.subTest(ressource=nom):
                texte = lire(BASE_SOL / nom / "fxmanifest.lua")
                self.assertRegex(texte, r"""(?m)^\s*server_only\s+['"]yes['"]""")
                self.assertNotRegex(
                    texte, r"(?m)^\s*(?:files?|client_scripts?|shared_scripts?|ui_page)\b"
                )

    def test_aucun_sql_dans_les_manifestes(self) -> None:
        for nom in RESSOURCES_SOL:
            with self.subTest(ressource=nom):
                base = BASE_SOL / nom
                manifeste = base / "fxmanifest.lua"
                texte = re.sub(r"--[^\n]*", "", lire(manifeste))
                self.assertNotIn(".sql", texte.lower())
                entrees = fichiers_files_declares(manifeste)
                for sql in base.rglob("*.sql"):
                    chemin = sql.relative_to(base).as_posix()
                    self.assertFalse(couvert_par_files(chemin, entrees, base), chemin)


class Migrations(unittest.TestCase):
    """Les migrations de gf_db restent numérotées, déclarées et ordonnées.

    Une migration non déclarée ne sera jamais appliquée ; une somme modifiée
    empêche gf_db de démarrer. Ces contrôles gardent les fichiers SQL et leur
    registre synchronisés, et garantissent que le schéma est prêt avant
    gf_stats.
    """

    BASE = RESSOURCES / "[sol]" / "gf_db"
    REGISTRE = BASE / "migrations.lua"
    CONFIG = RACINE / "server-data" / "server.cfg"

    def migrations_fichiers(self) -> list[Path]:
        """Fichiers de migration présents, triés par nom."""
        return sorted(self.BASE.glob("migrations/*.sql"))

    def test_fichiers_numérotés_sans_trou_et_noms_valides(self) -> None:
        fichiers = self.migrations_fichiers()
        self.assertTrue(fichiers, "aucun fichier de migration trouvé")
        versions: list[int] = []
        for fichier in fichiers:
            with self.subTest(fichier=fichier.name):
                self.assertRegex(
                    fichier.name,
                    r"^\d{4}_[a-z0-9_]+\.sql$",
                    "nom de migration invalide (attendu NNNN_nom.sql en minuscules)",
                )
                versions.append(int(fichier.name[:4]))
        self.assertEqual(
            versions, list(range(1, len(versions) + 1)),
            "les migrations doivent être numérotées 0001, 0002… sans trou",
        )

    def test_chaque_migration_est_déclarée_dans_le_registre(self) -> None:
        registre = lire(self.REGISTRE)
        entrees = re.findall(r"\{[^{}]*\}", registre)
        for fichier in self.migrations_fichiers():
            version = int(fichier.name[:4])
            chemin = f"migrations/{fichier.name}"
            with self.subTest(fichier=fichier.name):
                declaree = [
                    entree for entree in entrees
                    if chemin in entree
                    and re.search(rf"\bversion\s*=\s*0*{version}\b", entree)
                ]
                self.assertTrue(
                    declaree,
                    "migration absente de migrations.lua ou version différente "
                    f"(attendu : version {version:04d}, fichier {chemin})",
                )

    def test_gf_db_démarre_avant_gf_stats(self) -> None:
        texte = lire(self.CONFIG)
        db = texte.find("ensure gf_db")
        stats = texte.find("ensure gf_stats")
        self.assertGreaterEqual(db, 0, "ensure gf_db absent de server.cfg")
        self.assertGreater(stats, db, "gf_db doit démarrer avant gf_stats")


class VehiculesDeclares(unittest.TestCase):
    """Chaque véhicule de Config.Vehicles est complet et déclaré.

    Garde-fou de scripts/ajouter_vehicule.py (voir docs/ajouter-un-modele.md) :
    un véhicule listé dans le menu sans modèle 3D ou sans réglages ne
    s'afficherait pas en jeu.
    """

    BASE = RESSOURCES / "[sol]" / "gf_vehicles"

    @classmethod
    def setUpClass(cls) -> None:
        config = lire(cls.BASE / "config.lua")
        bloc = config[config.index("Config.Vehicles = {"):]
        bloc = bloc[: bloc.index("\n}")]
        cls.modeles = re.findall(r"model\s*=\s*'([^']+)'", bloc)
        cls.manifeste = lire(cls.BASE / "fxmanifest.lua")
        cls.defaut = re.search(r"Config\.DefaultModel\s*=\s*'([^']+)'", config).group(1)

    def test_au_moins_un_vehicule_et_defaut_connu(self) -> None:
        self.assertTrue(self.modeles, "Config.Vehicles est vide")
        self.assertEqual(len(self.modeles), len(set(self.modeles)), "modèle listé deux fois")
        self.assertIn(self.defaut, self.modeles, "Config.DefaultModel absent de Config.Vehicles")

    def test_chaque_vehicule_a_son_modele_3d(self) -> None:
        for modele in self.modeles:
            with self.subTest(modele=modele):
                self.assertTrue((self.BASE / "stream" / f"{modele}.yft").is_file(), "stream/<modèle>.yft manquant")
                self.assertTrue((self.BASE / "stream" / f"{modele}.ytd").is_file(), "stream/<modèle>.ytd manquant")

    def test_chaque_vehicule_a_ses_reglages_declares(self) -> None:
        for modele in self.modeles:
            with self.subTest(modele=modele):
                meta = self.BASE / "data" / modele / "vehicles.meta"
                self.assertTrue(meta.is_file(), "data/<modèle>/vehicles.meta manquant")
                self.assertIn(f"<modelName>{modele}</modelName>", lire(meta).replace(" ", ""))
                for fichier in sorted((self.BASE / "data" / modele).glob("*.meta")):
                    self.assertIn(f"'data/{modele}/{fichier.name}'", self.manifeste,
                                  f"{fichier.name} n'est pas déclaré dans files {{}}")

    def test_pas_de_lien_publicitaire_dans_les_noms(self) -> None:
        for meta in sorted((self.BASE / "data").glob("*/vehicles.meta")):
            texte = lire(meta)
            for balise in ("gameName", "vehicleMakeName"):
                with self.subTest(fichier=meta.parent.name, balise=balise):
                    for valeur in re.findall(rf"<{balise}>([^<]*)</{balise}>", texte):
                        self.assertNotRegex(valeur, r"(?i)https?://|discord|\.gg/")


class MapsEnJeu(unittest.TestCase):
    """Le format de data/maps.json doit rester celui attendu par les modes."""

    @classmethod
    def setUpClass(cls) -> None:
        cls.donnees = json.loads(lire(MAPS_JSON))

    def test_sections_attendues(self) -> None:
        self.assertIsInstance(self.donnees.get("redzone"), list)
        self.assertIsInstance(self.donnees.get("attack"), list)

    def test_redzones_valides(self) -> None:
        for carte in self.donnees["redzone"]:
            with self.subTest(carte=carte.get("id")):
                for cle in ("id", "name", "radius", "center", "spawns"):
                    self.assertIn(cle, carte)
                self.assertTrue(est_nombre(carte["radius"]) and carte["radius"] > 0, "rayon invalide")
                self.assertTrue(all(est_nombre(carte["center"].get(a)) for a in "xyz"))
                self.assertTrue(carte["spawns"], "une redzone sans point d'apparition")
                for apparition in carte["spawns"]:
                    self.assertTrue(all(est_nombre(apparition.get(a)) for a in "xyz"))

    def test_zones_attaque_valides(self) -> None:
        for zone in self.donnees["attack"]:
            with self.subTest(zone=zone.get("id")):
                for cle in ("id", "name", "points", "attackSpawn", "defenseSpawn"):
                    self.assertIn(cle, zone)
                self.assertGreaterEqual(len(zone["points"]), 3, "un polygone a au moins 3 sommets")
                for point in zone["points"]:
                    self.assertTrue(all(est_nombre(point.get(a)) for a in "xyz"))
                for cle in ("attackSpawn", "defenseSpawn"):
                    self.assertTrue(all(est_nombre(zone[cle].get(a)) for a in "xyz"))

    def test_identifiants_uniques(self) -> None:
        identifiants = [c["id"] for c in self.donnees["redzone"] + self.donnees["attack"]]
        self.assertEqual(len(identifiants), len(set(identifiants)), "identifiant de map dupliqué")


class Documentation(unittest.TestCase):
    """La documentation attendue doit exister et rester à jour."""

    DOCUMENTS = (
        "README.md",
        "CONTRIBUTING.md",
        "SECURITY.md",
        "docs/README.md",
        "docs/architecture.md",
        "docs/lobby.md",
        "docs/qualite.md",
        "docs/protection-branche.md",
        "docs/regles-de-code.md",
        "docs/chantiers-techniques.md",
        "docs/methode/README.md",
        "docs/methode/fiche-impact.md",
        "docs/methode/strategie-de-test.md",
        "docs/methode/architecture-cible.md",
        "docs/methode/orchestration-agents.md",
        "docs/adr/README.md",
        ".github/pull_request_template.md",
        ".github/CODEOWNERS",
    )

    # Guides qui portent le détail sorti du README (installation, jeu,
    # dépannage, mise en ligne, fichiers du dépôt).
    GUIDES = (
        "docs/installation.md",
        "docs/jouer.md",
        "docs/depannage.md",
        "docs/mise-en-ligne.md",
        "docs/arborescence.md",
    )

    def test_effectifs_des_guides_conformes_au_lobby(self) -> None:
        config = lire(BASE_SOL / "gf_lobby/config_serveur.lua")
        limites = dict(re.findall(r"\b(maxSize|attackMin|attackMax|dominationMin|dominationMax)\s*=\s*(\d+)", config))
        self.assertEqual(len(limites), 5)
        for document in ("README.md", "docs/depannage.md", "docs/debug-test.md"):
            texte = lire(RACINE / document)
            for mode, cle in (("Attaque", "attack"), ("Domination", "domination")):
                with self.subTest(document=document, mode=mode):
                    minimum, maximum = limites[cle + "Min"], limites[cle + "Max"]
                    self.assertRegex(texte, rf"\b{mode}\b[^\n]*?\b{minimum}\s+à\s+{maximum}\s+joueurs\b")
        self.assertRegex(lire(RACINE / "README.md"), rf"escouade[^\n]*\b{limites['maxSize']} joueurs\b")

    def test_compteur_d_escouade_du_lobby(self) -> None:
        config = lire(BASE_SOL / "gf_lobby/config_serveur.lua")
        maximum = re.search(r"\bmaxSize\s*=\s*(\d+)", config)[1]
        for document in ("docs/debug-test.md", "docs/lobby.md"):
            with self.subTest(document=document):
                exemples = re.findall(r"(?i)\bescouade[^\n]*?\b1\s*/\s*(\d+)\b", lire(RACINE / document))
                self.assertEqual(set(exemples), {maximum})

    def test_droits_des_commandes_de_partie(self) -> None:
        droits = lire(BASE_SOL / "gf_core/droits.lua")
        minimum = re.search(r"\bpartie\s*=\s*'(\w+)'", droits)[1]
        guide = lire(RACINE / "docs/jouer.md")
        for commande in ("startround", "endmatch", "nextzone", "endgame", "nextmap"):
            with self.subTest(commande=commande):
                self.assertIn(f"| `{commande}` | {minimum} |", guide)
        for document in ("docs/depannage.md", "docs/debug-test.md"):
            with self.subTest(document=document):
                texte = lire(RACINE / document)
                self.assertRegex(texte, rf"(?m)^\| Le mode ne démarre pas \|.*\b{minimum}\b.*`startround`")
                self.assertNotIn("`resetchar` dans la console F8", texte)

    def test_exemples_de_commandes_avec_uid(self) -> None:
        for document in ("docs/depannage.md", "docs/debug-test.md", "docs/jouer.md",
                         "docs/adr/0015-boutique-v1-sans-paiement-reel.md"):
            with self.subTest(document=document):
                exemples = re.findall(r"`/?(?:coins|trefles|resetchar|setmode|setteam|spectate) [<\[](\w+)",
                                      lire(RACINE / document))
                self.assertEqual(set(exemples), {"uid"})

    def test_documents_presents_et_remplis(self) -> None:
        for document in self.DOCUMENTS:
            with self.subTest(document=document):
                chemin = RACINE / document
                self.assertTrue(chemin.is_file(), "document manquant")
                self.assertGreater(len(lire(chemin).strip()), 200, "document vide ou presque")

    def test_regles_de_code_referencees_et_citees_juste(self) -> None:
        # Les règles ne s'appliquent que si CONTRIBUTING.md (la référence pour
        # le fond) y renvoie, et un chantier ne peut citer qu'une règle définie.
        self.assertIn("docs/regles-de-code.md", lire(RACINE / "CONTRIBUTING.md"))
        index = lire(RACINE / "docs" / "README.md")
        for document in ("regles-de-code.md", "chantiers-techniques.md"):
            with self.subTest(index=document):
                self.assertIn(f"]({document})", index, "document absent de docs/README.md")
        regles = lire(RACINE / "docs" / "regles-de-code.md")
        chantiers = lire(RACINE / "docs" / "chantiers-techniques.md")
        citees = sorted(set(re.findall(r"\b[SAPNDUEV]\d+\b", chantiers)))
        self.assertTrue(citees, "aucun chantier ne cite de règle")
        for regle in citees:
            with self.subTest(regle=regle):
                self.assertRegex(regles, rf"\*\*{regle} — ", "règle citée mais non définie")

    def test_claude_md_importe_agents_md_et_impose_la_fusion(self) -> None:
        # Claude Code ne lit que CLAUDE.md : sans import explicite, il ignore
        # le déroulé d'AGENTS.md et laisse des PR vertes sans les fusionner.
        chemin = RACINE / "CLAUDE.md"
        self.assertTrue(chemin.is_file(), "CLAUDE.md manquant")
        texte = lire(chemin)
        self.assertRegex(texte, r"(?m)^@AGENTS\.md\s*$", "CLAUDE.md doit importer AGENTS.md")
        self.assertIn("gh pr merge", texte, "CLAUDE.md doit rappeler la fusion par l'agent")
        self.assertIn("gh pr checks", texte, "CLAUDE.md doit imposer le suivi de la CI jusqu'au vert")

    def test_gemini_md_importe_agents_md(self) -> None:
        # Gemini CLI lit GEMINI.md, pas AGENTS.md.
        chemin = RACINE / "GEMINI.md"
        self.assertTrue(chemin.is_file(), "GEMINI.md manquant")
        self.assertRegex(lire(chemin), r"(?m)^@AGENTS\.md\s*$", "GEMINI.md doit importer AGENTS.md")

    def test_agents_md_coherent_pour_tout_agent(self) -> None:
        texte = lire(RACINE / "AGENTS.md")
        interdits = texte.split("## 5. Interdits", 1)[1].split("\n## ", 1)[0]
        # § 4.7 impose --force-with-lease après un rebase : les interdits ne
        # doivent pas le défendre en même temps.
        self.assertNotIn(
            "`git push --force` / `--force-with-lease`",
            interdits,
            "force-push avec bail à la fois imposé et interdit",
        )
        self.assertRegex(
            interdits,
            r"seul `--force-with-lease` sur la branche de la\s+PR est permis",
            "les interdits doivent réserver le force-push avec bail à la branche de la PR",
        )
        self.assertNotIn("(privé)", texte, "le dépôt est public : contexte périmé")

    def test_fusion_et_suivi_de_main_par_le_script(self) -> None:
        texte = lire(RACINE / "AGENTS.md")
        self.assertIn("scripts/fusionner-pr.sh", texte, "AGENTS.md doit imposer le script de fusion")
        terminee = texte.split("## 2.", 1)[1].split("\n## ", 1)[0]
        self.assertRegex(
            " ".join(terminee.split()),
            r"\*\*CI de `main`\*\* est \*\*verte\*\* sur le commit de fusion",
            "session terminée = CI de main verte",
        )
        self.assertIn("scripts/fusionner-pr.sh", lire(RACINE / "CLAUDE.md"))

    def test_langues_du_projet_fixees_pour_tout_agent(self) -> None:
        # Documentation et descriptions de PR en français, commits en anglais.
        for document in ("AGENTS.md", "CONTRIBUTING.md"):
            with self.subTest(document=document):
                texte = " ".join(lire(RACINE / document).split())
                self.assertRegex(texte, r"messages de commit sont \*\*en anglais\*\*")
                self.assertRegex(texte, r"description de la PR sont rédigées \*\*en français\*\*")

    def test_readme_cite_chaque_ressource(self) -> None:
        texte = lire(RACINE / "README.md")
        for ressource in RESSOURCES_SOL:
            with self.subTest(ressource=ressource):
                self.assertIn(ressource, texte)

    def test_readme_relie_chaque_guide(self) -> None:
        # Le README présente le projet ; le détail vit dans les guides. Un
        # guide que le README ne relie plus devient introuvable.
        texte = lire(RACINE / "README.md")
        for guide in (*self.GUIDES, "docs/README.md"):
            with self.subTest(guide=guide):
                self.assertIn(f"]({guide})", texte, "guide absent du README")

    def test_liens_du_readme_et_des_guides(self) -> None:
        # Un lien, une image ou une ancre vers un fichier déplacé ou un titre
        # renommé casse la page d'accueil du dépôt sans qu'aucun autre
        # contrôle le voie.
        for document in ("README.md", *self.GUIDES):
            chemin = RACINE / document
            cibles = liens_relatifs(lire(chemin))
            self.assertTrue(cibles, f"{document} : aucun lien relatif trouvé")
            for cible in cibles:
                fichier, _, ancre = cible.partition("#")
                vise = (chemin.parent / unquote(fichier)) if fichier else chemin
                with self.subTest(document=document, lien=cible):
                    self.assertTrue(vise.exists(), "lien vers un fichier absent")
                    if ancre and vise.suffix == ".md":
                        self.assertIn(
                            unquote(ancre),
                            ancres_markdown(lire(vise)),
                            "ancre absente des titres du document visé",
                        )

    def test_workflows_declarent_declencheurs_et_jobs(self) -> None:
        workflows = sorted((RACINE / ".github" / "workflows").glob("*.yml"))
        self.assertTrue(workflows, "aucun workflow GitHub Actions")
        for workflow in workflows:
            texte = lire(workflow)
            with self.subTest(workflow=workflow.name):
                self.assertRegex(texte, r"(?m)^on:")
                self.assertRegex(texte, r"(?m)^jobs:")


class DocumentationSynchronisee(unittest.TestCase):
    """Les documents d'architecture et l'index suivent l'état réel du dépôt.

    Une ressource ajoutée, un `ensure` réordonné ou un document oublié dans
    l'index doit faire échouer la suite : la documentation n'est plus écrite
    à la main sans garde-fou. Le cliquet de taille empêche aussi qu'un fichier
    toléré grossisse (règle A6).
    """

    ARCHITECTURE = RACINE / "docs" / "architecture.md"
    INDEX_DOCS = RACINE / "docs" / "README.md"
    CONFIG = RACINE / "server-data" / "server.cfg"
    DOCS = RACINE / "docs"
    PHRASE_ORDRE = "Ordre de démarrage imposé par `server.cfg`"

    def test_architecture_decrit_chaque_ressource(self) -> None:
        architecture = lire(self.ARCHITECTURE)
        for ressource in RESSOURCES_SOL:
            with self.subTest(ressource=ressource):
                self.assertIn(
                    f"| `{ressource}` |",
                    architecture,
                    "ressource absente de la table de docs/architecture.md",
                )

    def test_architecture_ordre_de_demarrage(self) -> None:
        architecture = lire(self.ARCHITECTURE)
        self.assertIn(
            self.PHRASE_ORDRE,
            architecture,
            "phrase annonçant l'ordre de démarrage absente de architecture.md",
        )
        apres_phrase = architecture.split(self.PHRASE_ORDRE, 1)[1]
        bloc = re.search(r"(?ms)^```text[^\n]*\n(.*?)^```[^\n]*$", apres_phrase)
        self.assertIsNotNone(
            bloc, "bloc ```text d'ordre de démarrage introuvable après la phrase"
        )
        documentes = [
            nom.strip()
            for ligne in bloc.group(1).splitlines()
            for nom in ligne.split("·")
            if nom.strip()
        ]
        assures = re.findall(r"^\s*ensure\s+(\S+)", lire(self.CONFIG), re.MULTILINE)
        self.assertEqual(
            documentes,
            assures,
            "l'ordre de architecture.md doit être exactement celui des lignes "
            "`ensure` de server.cfg (mêmes noms, même ordre, aucun nom omis)",
        )

    def test_index_docs_complet(self) -> None:
        index = lire(self.INDEX_DOCS)
        fichiers = (
            sorted(f for f in self.DOCS.glob("*.md") if f != self.INDEX_DOCS)
            + sorted((self.DOCS / "runbooks").glob("*.md"))
            + sorted((self.DOCS / "methode").glob("*.md"))
        )
        self.assertTrue(fichiers, "aucun document à vérifier dans l'index")
        for fichier in fichiers:
            relatif = fichier.relative_to(self.DOCS).as_posix()
            with self.subTest(document=relatif):
                self.assertIn(
                    f"]({relatif})",
                    index,
                    "document absent de l'index docs/README.md",
                )

    def test_cliquet_de_taille(self) -> None:
        for chemin in scripts_sol():
            relatif = chemin.relative_to(RACINE).as_posix()
            lignes = len(lire(chemin).splitlines())
            with self.subTest(fichier=relatif):
                if lignes > 600:
                    self.assertIn(
                        relatif,
                        TAILLES_TOLEREES,
                        f"{relatif} fait {lignes} lignes : découper le fichier, "
                        "règle A6 de docs/regles-de-code.md",
                    )
                    self.assertGreaterEqual(
                        TAILLES_TOLEREES[relatif],
                        lignes,
                        f"{relatif} fait {lignes} lignes : "
                        "le fichier ne doit plus grossir",
                    )
        for relatif, maximum in TAILLES_TOLEREES.items():
            chemin = RACINE / relatif
            with self.subTest(fichier=relatif):
                self.assertTrue(
                    chemin.is_file(),
                    f"{relatif} n'existe plus : retirer la ligne du dictionnaire",
                )
                lignes = len(lire(chemin).splitlines())
                self.assertGreater(
                    lignes,
                    600,
                    f"{relatif} ne fait plus que {lignes} lignes : "
                    "retirer la ligne du dictionnaire",
                )
                self.assertLessEqual(
                    lignes,
                    maximum,
                    f"{relatif} fait {lignes} lignes : le fichier ne doit plus grossir",
                )


class Methode(unittest.TestCase):
    """La méthode de développement reste indexée et imposée à tous les agents."""

    def test_documents_de_methode_indexes(self) -> None:
        dossier = RACINE / "docs" / "methode"
        fichiers = sorted(dossier.glob("*.md"))
        self.assertTrue(fichiers, "aucun document de méthode trouvé")
        index = lire(RACINE / "docs" / "README.md")
        for fichier in fichiers:
            with self.subTest(fichier=fichier.name):
                self.assertIn(
                    f"](methode/{fichier.name})",
                    index,
                    "document de méthode absent de l'index docs/README.md",
                )

    def test_index_des_adr_complet_et_sans_trou(self) -> None:
        dossier = RACINE / "docs" / "adr"
        fichiers = sorted(
            fichier for fichier in dossier.glob("*.md")
            if re.fullmatch(r"[0-9]{4}-.+[.]md", fichier.name)
        )
        self.assertTrue(fichiers, "aucun ADR numéroté trouvé")
        index = lire(dossier / "README.md")
        numeros: list[int] = []
        for fichier in fichiers:
            with self.subTest(fichier=fichier.name):
                self.assertIn(
                    f"]({fichier.name})", index, "ADR absent de l'index docs/adr/README.md"
                )
                numeros.append(int(fichier.name[:4]))
        self.assertEqual(
            sorted(numeros),
            list(range(1, len(numeros) + 1)),
            "les ADR doivent être numérotés 0001, 0002… sans trou",
        )

    def test_agents_md_impose_la_methode(self) -> None:
        texte = lire(RACINE / "AGENTS.md")
        for attendu in (
            "### 4.0 Cadrer et situer",
            "docs/methode/fiche-impact.md",
            "docs/methode/strategie-de-test.md",
            "docs/methode/README.md",
        ):
            with self.subTest(attendu=attendu):
                self.assertIn(attendu, texte, "méthode absente de AGENTS.md")

    def test_modele_de_pr_suit_la_methode(self) -> None:
        texte = lire(RACINE / ".github" / "pull_request_template.md")
        for titre in (
            "## Fiche d'impact",
            "## Tests et preuve",
            "## Risques et retour arrière",
            "## Cause racine",
        ):
            with self.subTest(titre=titre):
                self.assertIn(titre, texte, "section absente du modèle de pull request")

    def test_categories_de_cause_racine_definies(self) -> None:
        modele = lire(RACINE / ".github" / "pull_request_template.md")
        methode = lire(RACINE / "docs" / "methode" / "README.md")
        for categorie in (
            "exigence",
            "effet-de-bord",
            "contrat",
            "plateforme",
            "etat",
            "calques-nui",
            "asset",
        ):
            with self.subTest(categorie=categorie):
                self.assertIn(categorie, modele, "catégorie absente du modèle de pull request")
                self.assertIn(
                    chr(96) + categorie + chr(96),
                    methode,
                    "catégorie non définie dans docs/methode/README.md",
                )

    def test_niveaux_de_test_distincts_des_regles(self) -> None:
        regles = lire(RACINE / "docs" / "regles-de-code.md")
        self.assertIsNone(
            re.search(r"[*][*]T[0-9]+ — ", regles),
            "un niveau de test est défini comme règle de code",
        )
        strategie = lire(RACINE / "docs" / "methode" / "strategie-de-test.md")
        for niveau in ("**T0 statique**", "**T6 humain**"):
            with self.subTest(niveau=niveau):
                self.assertIn(niveau, strategie, "niveau de test absent de la stratégie")


class ChaineCI(unittest.TestCase):
    """La CI reste verrouillée, exécutée sur les PR et à jour de ses dépendances."""

    GITHUB = RACINE / ".github"
    WORKFLOWS = GITHUB / "workflows"
    DEPENDABOT = GITHUB / "dependabot.yml"
    PROTECTION = GITHUB / "branch-protection.json"
    NOM_SMOKE = "Vérifier le démarrage des ressources"

    def workflows(self) -> list[Path]:
        return sorted(self.WORKFLOWS.glob("*.yml"))

    def blocs_jobs(self, chemin: Path) -> dict[str, str]:
        """Bloc texte de chaque job d'un workflow, indexé par son identifiant."""
        texte = lire(chemin)
        section = re.search(r"(?ms)^jobs:\s*\n(.*)", texte)
        if section is None:
            self.fail(f"section jobs absente de {chemin.name}")
        noms = re.findall(r"(?m)^  ([a-z][\w-]*):\s*$", section.group(1))
        self.assertTrue(noms, f"aucun job dans {chemin.name}")
        blocs: dict[str, str] = {}
        for nom in noms:
            bloc = bloc_service(texte, nom)
            if bloc is None:
                self.fail(f"job {nom} illisible dans {chemin.name}")
            blocs[nom] = bloc
        return blocs

    def test_actions_epinglees_par_sha(self) -> None:
        motif = re.compile(
            r"""(?m)^\s*(?:-\s*)?uses:\s*["']?([^"'\s#]+)["']?\s*(?:#.*)?$"""
        )
        actions = 0
        for workflow in self.workflows():
            for trouve in motif.finditer(lire(workflow)):
                actions += 1
                action = trouve.group(1)
                with self.subTest(workflow=workflow.name, action=action):
                    self.assertRegex(
                        action,
                        r"@[0-9a-f]{40}$",
                        "action non épinglée par un SHA de 40 hexadécimaux",
                    )
        self.assertGreater(actions, 0, "aucune action trouvée dans les workflows")

    def test_dependabot_suit_les_actions_et_les_images(self) -> None:
        self.assertTrue(self.DEPENDABOT.is_file(), ".github/dependabot.yml manquant")
        texte = lire(self.DEPENDABOT)
        for ecosysteme in ("github-actions", "docker"):
            with self.subTest(ecosysteme=ecosysteme):
                self.assertRegex(
                    texte,
                    rf"package-ecosystem:\s*[\"']?{ecosysteme}[\"']?",
                    f"écosystème {ecosysteme} absent de dependabot.yml",
                )

    def test_dependabot_ignore_mariadb_a_partir_de_11_5(self) -> None:
        texte = lire(self.DEPENDABOT)
        bloc = re.search(
            r"(?ms)^\s*-\s*package-ecosystem:\s*[\"']?docker[\"']?[^\n]*\n"
            r"(.*?)(?=^\s*-\s*package-ecosystem:|\Z)",
            texte,
        )
        if bloc is None:
            self.fail("entrée docker absente de dependabot.yml")
        contenu = bloc.group(0)
        self.assertIn("ignore:", contenu, "aucune règle ignore pour Docker")
        self.assertIn("mariadb", contenu.lower(), "MariaDB absente des dépendances ignorées")
        self.assertRegex(
            contenu,
            r">=\s*11\.5",
            "les montées MariaDB >= 11.5 doivent être ignorées (LTS 11.4)",
        )

    def test_protection_exige_le_smoke(self) -> None:
        self.assertTrue(self.PROTECTION.is_file(), "branch-protection.json manquant")
        self.assertIn(
            self.NOM_SMOKE,
            lire(self.PROTECTION),
            "le check de démarrage doit être obligatoire sur main",
        )

    def test_docker_declenche_le_smoke_sur_les_pull_requests(self) -> None:
        chemin = self.WORKFLOWS / "docker.yml"
        self.assertTrue(chemin.is_file(), "workflow docker.yml manquant")
        texte = lire(chemin)
        self.assertIn("pull_request:", texte, "docker.yml ne se déclenche pas sur les PR")
        bloc = bloc_service(texte, "smoke")
        if bloc is None:
            self.fail("job smoke absent de docker.yml")
        # La condition d'exclusion se plaçait au niveau du job (4 espaces). Les
        # étapes, elles, ont le droit de distinguer PR et envoi (login GHCR).
        conditions_job = re.findall(r"(?m)^    if:\s*(.+)$", bloc)
        for condition in conditions_job:
            with self.subTest(condition=condition.strip()):
                self.assertNotIn(
                    "github.event_name != 'pull_request'",
                    condition,
                    "le smoke est encore exclu des pull requests",
                )

    def test_smoke_garde_l_entree_standard_ouverte(self) -> None:
        texte = lire(self.WORKFLOWS / "docker.yml")
        self.assertRegex(
            texte,
            r"(?s)docker run -d --name smoke \\\n\s+--init \\\n\s+-i \\",
            "FXServer quitte quand son entrée standard est fermée : "
            "le conteneur smoke doit être lancé avec -i",
        )

    def test_chaque_job_a_timeout_permissions_et_runner_recent(self) -> None:
        for workflow in self.workflows():
            for nom, bloc in self.blocs_jobs(workflow).items():
                with self.subTest(workflow=workflow.name, job=nom):
                    self.assertRegex(
                        bloc,
                        r"(?m)^    timeout-minutes:\s*\d+\s*$",
                        "chaque job doit borner sa durée",
                    )
                    self.assertRegex(
                        bloc,
                        r"(?m)^    runs-on: ubuntu-24\.04\s*$",
                        "les jobs doivent tourner sur les runners GitHub Ubuntu 24.04",
                    )
                    self.assertRegex(
                        bloc,
                        r"(?m)^    permissions:\s*$",
                        "chaque job doit déclarer des permissions explicites",
                    )
                    self.assertNotIn("write-all", bloc, "permissions trop larges")

    def test_alerte_main_ouvre_une_issue_sur_echec(self) -> None:
        # Filet si personne ne suit la CI de main après une fusion.
        chemin = self.WORKFLOWS / "alerte-main.yml"
        self.assertTrue(chemin.is_file(), "workflow alerte-main.yml manquant")
        texte = lire(chemin)
        self.assertRegex(texte, r"(?m)^  workflow_run:\s*$")
        self.assertRegex(texte, r'workflows: \["Qualité", "Docker"\]')
        self.assertRegex(texte, r"branches: \[main\]")
        self.assertIn("workflow_run.conclusion", texte)
        self.assertIn("issues: write", texte)
        self.assertIn("gh issue create", texte)
        # Le titre du commit est une donnée externe : jamais interpolé dans run.
        blocs = re.findall(r"(?ms)^        run: \|\n(.*?)(?=^      - |\Z)", texte)
        self.assertTrue(blocs, "aucun script run: | trouvé")
        for bloc in blocs:
            self.assertNotIn("${{", bloc, "expression GitHub interpolée dans un script")

    def test_qualite_lance_la_commande_unique(self) -> None:
        texte = lire(self.WORKFLOWS / "qualite.yml")
        bloc = bloc_service(texte, "qualite")
        if bloc is None:
            self.fail("job qualite absent de qualite.yml")
        self.assertIn("name: Qualité du dépôt", bloc)
        self.assertIn("run: bash scripts/verifier-docker.sh", bloc)
        self.assertIn("timeout-minutes: 20", bloc)
        self.assertNotIn(
            "apt-get install",
            bloc,
            "le job qualite ne doit plus installer d'outils sur le runner",
        )
        self.assertNotIn(
            "setup-node",
            bloc,
            "Node doit venir de l'image de vérification, pas du runner",
        )
        # Le job séparé garde tout l'historique pour gitleaks git.
        self.assertIn("  securite:", texte, "job securite séparé absent")
        self.assertIn("fetch-depth: 0", texte)
        self.assertIn("run: gitleaks git", texte)

    def test_qualite_n_annule_que_sur_pull_request(self) -> None:
        # Sur main, une annulation laisserait le commit de fusion sans check
        # requis et sans issue d'alerte (conclusion « cancelled » non surveillée).
        texte = lire(self.WORKFLOWS / "qualite.yml")
        self.assertIn(
            "cancel-in-progress: ${{ github.event_name == 'pull_request' }}",
            texte,
            "qualite.yml doit annuler seulement les runs de pull request",
        )
        self.assertNotIn(
            "cancel-in-progress: true",
            texte,
            "un run de main ne doit jamais être annulé",
        )

    def test_qualite_met_l_image_en_cache(self) -> None:
        # Sans cache, l'apt-get de l'image dépend du débit d'archive.ubuntu.com
        # (jusqu'à 10 minutes) ; le scope distinct protège le cache de docker.yml.
        bloc = bloc_service(lire(self.WORKFLOWS / "qualite.yml"), "qualite")
        if bloc is None:
            self.fail("job qualite absent de qualite.yml")
        self.assertIn("cache-from: type=gha,scope=verifier", bloc)
        self.assertIn("cache-to: type=gha,scope=verifier,mode=max", bloc)
        self.assertIn("APT_MIRROR=http://azure.archive.ubuntu.com/ubuntu", bloc)
        self.assertIn(
            "APT_SECURITY_MIRROR=http://azure.archive.ubuntu.com/ubuntu", bloc
        )
        self.assertIn("GF_VERIFIER_IMAGE: sol-verifier:ci", bloc)
        self.assertIn("tags: sol-verifier:ci", bloc)
        image = lire(RACINE / "docker" / "verifier" / "Dockerfile")
        self.assertIn("ARG APT_MIRROR=http://archive.ubuntu.com/ubuntu", image)
        self.assertIn(
            "ARG APT_SECURITY_MIRROR=http://security.ubuntu.com/ubuntu", image
        )
        self.assertIn('Acquire::Retries "3"', image)

    def test_image_de_verification_est_epinglee(self) -> None:
        chemin = RACINE / "docker" / "verifier" / "Dockerfile"
        self.assertTrue(chemin.is_file(), "docker/verifier/Dockerfile manquant")
        texte = lire(chemin)
        self.assertRegex(
            texte,
            r"(?m)^FROM\s+ubuntu:24\.04@sha256:[0-9a-f]{64}\s*$",
            "l'image de vérification doit être épinglée par digest",
        )
        for outil in (
            "actionlint",
            "hadolint",
            "gitleaks",
            "ruff",
            "node",
            "docker",
            "docker-compose",
        ):
            with self.subTest(outil=outil):
                self.assertIn(outil, texte)
        self.assertGreaterEqual(
            texte.count("| sha256sum -c -"),
            7,
            "chacun des 7 binaires doit être vérifié par son empreinte SHA256",
        )
        for paquet in ("luacheck", "shellcheck", "lua5.4"):
            with self.subTest(paquet=paquet):
                self.assertIn(paquet, texte)

    def test_gitleaks_est_aligne_entre_ci_et_image(self) -> None:
        workflow = lire(self.WORKFLOWS / "qualite.yml")
        image = lire(RACINE / "docker" / "verifier" / "Dockerfile")
        version_ci = re.search(r'GITLEAKS_VERSION:\s*"([^"]+)"', workflow)
        sha_ci = re.search(r'GITLEAKS_SHA256:\s*"([^"]+)"', workflow)
        version_image = re.search(r"ARG GITLEAKS_VERSION=(\S+)", image)
        sha_image = re.search(r"ARG GITLEAKS_SHA256=(\S+)", image)
        for nom, trouve in (
            ("version gitleaks CI", version_ci),
            ("SHA256 gitleaks CI", sha_ci),
            ("version gitleaks image", version_image),
            ("SHA256 gitleaks image", sha_image),
        ):
            if trouve is None:
                self.fail(f"{nom} illisible")
        self.assertEqual(version_ci.group(1), version_image.group(1))
        self.assertEqual(sha_ci.group(1), sha_image.group(1))

    def test_verifier_sh_est_strict(self) -> None:
        texte = lire(RACINE / "scripts" / "verifier.sh")
        self.assertNotIn('ignore "', texte, "plus aucun outil ne doit être ignoré")
        self.assertIn("GF_OUTILS_OBLIGATOIRES=1", texte)
        self.assertIn("unittest discover", texte)

    def test_verifier_sh_analyse_l_arbre_suivi(self) -> None:
        texte = lire(RACINE / "scripts" / "verifier.sh")
        etape = texte.split("# --- 8. Secrets dans l'arbre (gitleaks)", 1)
        self.assertEqual(len(etape), 2, "étape gitleaks introuvable")
        bloc = etape[1].split("# --- 9.", 1)[0]
        self.assertIn(
            "scripts/arbre-suivi.sh",
            bloc,
            "l'étape gitleaks doit analyser une copie des fichiers vus par Git",
        )

    def test_docker_publie_l_image_du_bot_discord(self) -> None:
        # Chantier C26 : la production (Unraid) tire le bot depuis GHCR, sans
        # dossier discord-bot/ ni construction sur la machine.
        bloc = bloc_service(lire(self.WORKFLOWS / "docker.yml"), "bot")
        if bloc is None:
            self.fail("job bot absent de docker.yml")
        self.assertIn("name: Publier l'image du bot Discord", bloc)
        self.assertIn("context: discord-bot", bloc)
        self.assertIn("${{ env.IMAGE_LC }}-discord-bot", bloc)
        self.assertIn("push: ${{ github.event_name != 'pull_request' }}", bloc)
        self.assertIn("packages: write", bloc)
        self.assertIn("group: bot-${{ github.ref }}", bloc)
        self.assertIn("aquasecurity/trivy-action@", bloc)
        self.assertNotIn("CFX_LICENSE_KEY", bloc, "le bot n'a pas besoin de la clé de licence")

    def test_dependabot_suit_le_bot_discord(self) -> None:
        entrees = re.findall(
            r"(?ms)^\s*-\s*package-ecosystem:\s*\"(\w[\w-]*)\".*?directory:\s*\"([^\"]+)\"",
            lire(self.DEPENDABOT),
        )
        self.assertIn(("npm", "/discord-bot"), entrees)
        self.assertIn(("docker", "/discord-bot"), entrees)

    def test_dependabot_suit_l_image_de_verification(self) -> None:
        texte = lire(self.DEPENDABOT)
        self.assertIn('directory: "/docker/verifier"', texte)

    def test_dependabot_garde_l_image_de_verification_sur_ubuntu_24_04(self) -> None:
        # Le runner CI et l'image de vérification partagent le même système :
        # seules les montées majeures et mineures d'ubuntu sont exclues, le
        # digest de 24.04 continue d'être mis à jour.
        entrees = re.findall(
            r"(?ms)^\s*-\s*package-ecosystem:.*?(?=^\s*-\s*package-ecosystem:|\Z)",
            lire(self.DEPENDABOT),
        )
        verificateur = [
            entree
            for entree in entrees
            if 'directory: "/docker/verifier"' in entree
        ]
        self.assertEqual(
            len(verificateur),
            1,
            'une seule entrée avec directory: "/docker/verifier" est attendue',
        )
        entree = verificateur[0]
        self.assertIn(
            'dependency-name: "ubuntu"',
            entree,
            "l'image de vérification doit rester sur Ubuntu 24.04 : "
            "exclure explicitement ubuntu dans cette entrée",
        )
        for type_maj in (
            "version-update:semver-major",
            "version-update:semver-minor",
        ):
            with self.subTest(type=type_maj):
                self.assertIn(
                    type_maj,
                    entree,
                    "l'image de vérification doit rester sur Ubuntu 24.04 : "
                    "les montées majeures et mineures d'ubuntu doivent être "
                    "ignorées, seul le digest de 24.04 continue d'être mis à jour",
                )

    def test_fxserver_version_est_epingle(self) -> None:
        chemin = RACINE / ".fxserver-version"
        self.assertTrue(chemin.is_file(), ".fxserver-version manquant")
        valeurs = cles_env(chemin)
        for cle in ("FX_VERSION", "FX_URL", "FX_SHA256"):
            with self.subTest(cle=cle):
                self.assertIn(cle, valeurs, f"{cle} absent de .fxserver-version")
                self.assertTrue(valeurs[cle], f"{cle} vide dans .fxserver-version")
        self.assertRegex(valeurs["FX_VERSION"], r"^\d+$")
        self.assertRegex(
            valeurs["FX_URL"],
            r"^https://runtime\.fivem\.net/artifacts/fivem/.+/fx\.tar\.xz$",
        )
        self.assertRegex(valeurs["FX_SHA256"], r"^[0-9a-f]{64}$")
        # L'URL pointe bien vers la version déclarée.
        self.assertIn(valeurs["FX_VERSION"], valeurs["FX_URL"])

    def test_dependabot_suit_docker_compose(self) -> None:
        texte = lire(self.DEPENDABOT)
        self.assertRegex(
            texte,
            r"package-ecosystem:\s*[\"']?docker-compose[\"']?",
            "écosystème docker-compose absent de dependabot.yml",
        )
        bloc = re.search(
            r"(?ms)^\s*-\s*package-ecosystem:\s*[\"']?docker-compose[\"']?[^\n]*\n"
            r"(.*?)(?=^\s*-\s*package-ecosystem:|\Z)",
            texte,
        )
        if bloc is None:
            self.fail("entrée docker-compose illisible")
        self.assertIn("mariadb", bloc.group(1).lower())
        self.assertRegex(bloc.group(1), r">=\s*11\.5")

    def test_docker_a_concurrence_artefact_et_test_statique(self) -> None:
        texte = lire(self.WORKFLOWS / "docker.yml")
        attendus = (
            "schedule:",
            'cron: "17 3 * * 1"',
            "group: image-${{ github.ref }}",
            "cancel-in-progress: ${{ github.event_name == 'pull_request' }}",
            "provenance:",
            "sbom:",
            "load: ${{ github.event_name == 'pull_request' }}",
            "aquasecurity/trivy-action@",
            "severity: CRITICAL,HIGH",
            "ignore-unfixed: true",
            'exit-code: "1"',
            "LICENSE_KEY=change_moi",
            "smoke-static.log",
            "retention-days: 7",
            "if-no-files-found: ignore",
            "docker rm -f smoke",
            "docker rm -f smoke-static",
        )
        for attendu in attendus:
            with self.subTest(attendu=attendu):
                self.assertIn(attendu, texte)

        bloc = bloc_service(texte, "smoke")
        if bloc is None:
            self.fail("job smoke absent de docker.yml")
        # La construction locale sur PR ne doit dépendre ni d'un secret ni de
        # la clé : le test statique tourne toujours.
        etape = re.search(
            r"(?ms)^      - name: Construire l'image localement.*?(?=^      - name:|\Z)",
            bloc,
        )
        if etape is None:
            self.fail("étape de construction locale absente du job smoke")
        self.assertNotIn("disponible", etape.group(0))
        self.assertIn("name: Collecter les journaux", bloc)
        self.assertIn('grep -Fq -- "$CFX_LICENSE_KEY"', bloc)
        self.assertIn("if: always()", bloc, "les journaux doivent être collectés en échec")

    def test_trivy_scanne_aussi_les_publications(self) -> None:
        """Le scan ne doit pas se limiter aux pull requests.

        La relance hebdomadaire n'a de sens que si elle scanne l'image publiée :
        c'est la seule veille des CVE qui reste quand le dépôt ne change pas.
        """
        texte = lire(self.WORKFLOWS / "docker.yml")
        etape = re.search(
            r"(?ms)^      - name: Scanner l'image \(Trivy\).*?(?=^      - name:|\Z)",
            texte,
        )
        if etape is None:
            self.fail("étape Trivy absente de docker.yml")
        self.assertNotIn("if:", etape.group(0))
        self.assertIn(
            "image-ref: ${{ env.IMAGE_LC }}:ci-${{ github.sha }}", etape.group(0)
        )

    def test_smoke_echoue_sans_secret_hors_fork_et_dependabot(self) -> None:
        texte = lire(self.WORKFLOWS / "docker.yml")
        etape = re.search(
            r"(?ms)^      - name: Détecter la clé de licence CI.*?(?=^      - name:|\Z)",
            texte,
        )
        if etape is None:
            self.fail("étape de détection de la clé absente du job smoke")
        bloc = etape.group(0)
        self.assertIn('"$ACTEUR" = "dependabot[bot]"', bloc)
        self.assertIn('"$DEPOT_PR" != "$DEPOT"', bloc)
        self.assertIn("::error::", bloc)
        self.assertIn(
            "exit 1",
            bloc,
            "hors PR de fork ou de Dependabot, un secret absent doit faire échouer le job",
        )

    def test_smoke_sans_annuler_les_autres_refs(self) -> None:
        # GitHub ne garde qu'un run en attente par groupe de concurrence : un
        # groupe global annulait le smoke des autres PR (et même de main). Le
        # groupe ne regroupe donc que les runs d'une même référence.
        bloc = bloc_service(lire(self.WORKFLOWS / "docker.yml"), "smoke")
        if bloc is None:
            self.fail("job smoke absent de docker.yml")
        groupe = re.search(r"(?m)^      group:\s*(.+?)\s*$", bloc)
        if groupe is None:
            self.fail("concurrence absente du job smoke")
        self.assertIn(
            "github.ref",
            groupe.group(1),
            "un groupe partagé entre références annule les smoke en attente des autres PR",
        )
        self.assertIn(
            "cancel-in-progress: ${{ github.event_name == 'pull_request' }}",
            bloc,
            "seuls les runs obsolètes d'une même PR peuvent être annulés",
        )

    def test_nom_du_check_smoke_inchange(self) -> None:
        texte = lire(self.WORKFLOWS / "docker.yml")
        self.assertIn(f"name: {self.NOM_SMOKE}", texte)
        self.assertIn(self.NOM_SMOKE, lire(self.PROTECTION))


class DepotGit(unittest.TestCase):
    """Aucun fichier secret ne doit être suivi par Git."""

    def test_fichiers_sensibles_non_suivis(self) -> None:
        if shutil.which("git") is None:
            self.skipTest("git absent")
        try:
            sortie = subprocess.run(
                ["git", "ls-files"],
                cwd=RACINE,
                capture_output=True,
                text=True,
                check=True,
            ).stdout
        except subprocess.CalledProcessError:  # pragma: no cover - copie sans .git
            self.skipTest("dépôt Git illisible")
        suivis = set(sortie.splitlines())
        for interdit in (
            ".env",
            "server-data/secrets.cfg",
            "server-data/resources/[sol]/gf_lobby/data/characters.json",
        ):
            with self.subTest(fichier=interdit):
                self.assertNotIn(interdit, suivis, "fichier sensible versionné")


if __name__ == "__main__":
    unittest.main()
