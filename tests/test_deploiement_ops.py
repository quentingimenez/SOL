"""Déploiements entièrement simulés. Les images sont des archives en répertoire jetable."""

from __future__ import annotations

import shutil
import subprocess
import sys
import tarfile
import unittest

from test_reprise_ops import RACINE, BancExploitation, tar

DEPOT = "exemple.invalid/test/sol@sha256:"
ANCIENNE = DEPOT + "a" * 64
CIBLE = DEPOT + "b" * 64
SECOURS = DEPOT + "c" * 64

# Les ID d'image du moteur ne sont ni les digests du registre, ni les ID de
# conteneur. Le premier RepoDigest vient volontairement d'un autre dépôt.
DOCKER = r"""#!/usr/bin/env bash
set -eu
echo "${IMAGE_REF:-} $*" >> appels
image="$(cat courante)"
case "${PANNE:-}" in
  ps) if [[ "$*" == *" ps "* ]]; then exit 9; fi ;;
esac
case "$1" in
  compose)
    case "$*" in
      "compose version") ;;
      *" ps "*)
        if [[ "$*" == *mariadb* ]]; then
          if [ "${PANNE:-}" != volume ]; then echo db; fi
        elif [ "$image" != absente ]; then echo fx
        fi ;;
      *" pull fxserver"*)
        [ "${PANNE:-}" != pull ] || exit 8 ;;
      *" up "*)
        echo "$IMAGE_REF" >> lancements
        echo "$IMAGE_REF" > courante
        if [ "$IMAGE_REF" = "$CIBLE" ]; then
          if [ "${MIGRATION:-}" = oui ]; then cp historique2 historique; fi
          if [ "${PANNE:-}" = derive ]; then cp historique2 historique; fi
          if [ "${PANNE:-}" = up ]; then exit 6; fi
          if [ "${PANNE:-}" = identite ]; then echo "$ANCIENNE" > courante; fi
        fi ;;
      *" exec -T mariadb healthcheck.sh "*) ;;
      *" exec -T mariadb "*)
        [ "${PANNE:-}" != requete ] || exit 8
        cat historique
        if [ "${PANNE:-}" = lecture_partielle ] && [ -f lancements ]; then exit 8; fi ;;
      *) echo "Commande Compose inattendue : $*" >&2; exit 90 ;;
    esac ;;
  inspect|container)
    case "$*" in
      *RepoDigests*) exit 7 ;;
      *State.StartedAt*) echo "${REDEMARRAGE:-0|2026-01-01T00:00:00Z}" ;;
      *State.Status*) echo running ;;
      *State.Health*) echo healthy ;;
      *Config.Image*)
        if [ "${PANNE:-}" = ambigu ]; then echo exemple.invalid/test/sol:tag; else echo "$image"; fi ;;
      *".Image"*)
        [ "${PANNE:-}" != inspection ] || exit 4
        cat "id-${image: -1}" ;;
      *) echo "Inspection inattendue : $*" >&2; exit 90 ;;
    esac ;;
  image)
    if [[ "$*" == *RepoDigests* ]]; then
      echo "exemple.invalid/autre@sha256:${ANCIENNE##*:}"
      if [ "${PANNE:-}" = multiples ] || [ "${PANNE:-}" = ambigu ]; then echo "$SECOURS"; fi
      if [ "${PANNE:-}" != depot ]; then echo "$image"; fi
    elif [[ "$*" == *".Id"* ]]; then
      ref="${!#}"
      cat "id-${ref: -1}"
    else echo "Inspection image inattendue : $*" >&2; exit 90
    fi ;;
  create)
    ref="${!#}"
    case "$ref" in
      "$ANCIENNE"|"$CIBLE"|"$SECOURS") cat "conteneur-${ref: -1}" ;;
      *) echo "Création inattendue : $*" >&2; exit 90 ;;
    esac ;;
  cp)
    [ "${PANNE:-}" != copie ] || exit 4
    case "${2:0:1}" in
      4) cat schema1.tar ;;
      5) if [ "${MIGRATION:-}" = oui ]; then cat schema2.tar; else cat schema1.tar; fi ;;
      6) cat schema2.tar ;;
      *) echo "Copie inattendue : $*" >&2; exit 90 ;;
    esac ;;
  rm) echo "${!#}" >> nettoyes ;;
  volume) if [ "${PANNE:-}" = volume ]; then echo sol-prod-dbdata; fi ;;
  *) echo "Commande Docker inattendue : $*" >&2; exit 90 ;;
esac
"""

CURL = r"""#!/usr/bin/env bash
set -eu
image="$(cat courante)"
if [[ "$*" == *" -X POST "* ]]; then echo "$*" >> alertes; exit 0; fi
if [[ "$*" == */gf_db/sante* ]]; then
  [ "${PANNE:-}" != tous ] || exit 22
  if [ "$image" = "${CIBLE:-}" ]; then
    case "${PANNE:-}" in
      base|derive) exit 22 ;;
      version) echo 42; exit 0 ;;
    esac
  fi
  wc -l < historique
else
  echo '{}'
fi
"""


class Deploiement(BancExploitation):
    def setUp(self) -> None:
        super().setUp()
        self.simuler("docker", DOCKER)
        self.simuler("curl", CURL)
        self.simuler("sleep", "#!/bin/sh\nexit 0\n")
        for i, lettre in enumerate("abc", 1):
            (self.racine / f"id-{lettre}").write_text("sha256:" + str(i) * 64 + "\n")
            (self.racine / f"conteneur-{lettre}").write_text(str(i + 3) * 64 + "\n")
        self.env = self.racine / ".env"
        self.etat = self.backups / ".image-precedente"
        self.courante = self.racine / "courante"
        self.courante.write_text(ANCIENNE)
        self.historique = self.racine / "historique"
        # Valeurs de référence FNV-1a des chaînes « a » puis « b ».
        self.historique.write_text("1\te40c292c\n")
        (self.racine / "historique2").write_text("1\te40c292c\n2\te70c2de5\n")
        migrations = {}
        liste = ["Migrations = {"]
        for version, nom in enumerate(("a", "b"), 1):
            fichier = f"migrations/{version:04d}_{nom}.sql"
            migrations[fichier] = nom.encode()
            liste.append(f"  {{ version = {version}, nom = '{nom}', fichier = '{fichier}' }},")
            migrations["migrations.lua"] = "\n".join([*liste, "}"]).encode()
            tar(self.racine / f"schema{version}.tar", migrations)

    def deployer(self, *args: str, **variables: str):
        return self.lancer(
            "deployer", "--force", *args, IMAGE_REF=CIBLE,
            ANCIENNE=ANCIENNE, CIBLE=CIBLE, SECOURS=SECOURS, **variables,
        )

    def lancements(self) -> list[str]:
        fichier = self.racine / "lancements"
        return fichier.read_text().splitlines() if fichier.exists() else []

    def test_pull_rate_et_erreurs_de_precontrole_ne_lancent_rien(self) -> None:
        self.etat.write_text(SECOURS)
        for panne in ("pull", "inspection", "depot", "ps", "requete", "copie"):
            with self.subTest(panne=panne):
                self.refus(self.deployer(PANNE=panne))
                self.assertEqual(self.lancements(), [])
                self.assertEqual(self.env.read_text(), "NOM=test\n")
                self.assertEqual(self.etat.read_text(), SECOURS)
        self.assertIn("5" * 64, (self.racine / "nettoyes").read_text())

    def test_premier_deploiement_elimine_la_memoire_obsolete(self) -> None:
        self.etat.write_text(SECOURS)
        self.courante.write_text("absente")
        self.historique.write_text("")
        self.simuler("curl", "#!/bin/sh\necho 1\n")
        # Une base neuve doit voir la migration initiale.
        self.simuler("docker", DOCKER.replace(
            'echo "$IMAGE_REF" > courante',
            'echo "$IMAGE_REF" > courante; printf "1\\te40c292c\\n" > historique',
        ))
        self.succes(self.deployer())
        self.assertEqual(self.lancements(), [CIBLE])
        self.assertFalse(self.etat.exists())

    def test_premier_demarrage_rate_ne_supprime_pas_le_secours(self) -> None:
        self.etat.write_text(ANCIENNE)
        self.courante.write_text("absente")
        self.historique.write_text("")
        self.refus(self.deployer(PANNE="up"))
        self.assertEqual(self.lancements(), [CIBLE])
        self.assertTrue(self.etat.is_file())
        self.assertEqual(self.etat.read_text().strip(), ANCIENNE)

    def test_base_existante_sans_conteneur_conserve_le_digest_du_retour(self) -> None:
        for options, cible in (((), CIBLE), (("--rollback",), ANCIENNE)):
            with self.subTest(cible=cible):
                self.etat.write_text(ANCIENNE)
                self.courante.write_text("absente")
                self.succes(self.deployer(*options))
                self.assertEqual(self.lancements()[-1], cible)
                self.assertTrue(self.etat.is_file())
                self.assertEqual(self.etat.read_text().strip(), ANCIENNE)

    def test_retour_sans_conteneur_exige_le_depot_prevu_avant_tout_telechargement(self) -> None:
        etrangere = ANCIENNE.replace("/test/", "/ancien/")
        self.simuler("docker", DOCKER.replace('"$ANCIENNE"|"$CIBLE"|', f'"{etrangere}"|"$ANCIENNE"|"$CIBLE"|'))
        for shell, configuration in ((CIBLE, CIBLE), ("", CIBLE), (CIBLE, ""), ("", ""), (etrangere, CIBLE),
                                     (CIBLE, None)):
            with self.subTest(shell=shell, configuration=configuration):
                self.courante.write_text("absente")
                self.etat.write_text(etrangere)
                initial = "NOM=test\n"
                if configuration is not None:
                    initial += f'export IMAGE_REF = "{configuration}"  # digest\n'
                self.env.write_text(initial)
                (self.racine / "appels").write_text("")
                (self.racine / "lancements").write_text("")
                resultat = self.lancer("deployer", "--force", "--rollback", IMAGE_REF=shell,
                                       ANCIENNE=ANCIENNE, CIBLE=CIBLE, SECOURS=SECOURS)
                self.refus(resultat)
                self.assertNotIn("pull fxserver", (self.racine / "appels").read_text())
                self.assertEqual(self.lancements(), [])
                self.assertEqual(self.etat.read_text(), etrangere)
                self.assertEqual(self.env.read_text(), initial)

    def test_retour_interdit_avec_une_image_en_argument_avant_toute_ecriture(self) -> None:
        etrangere = ANCIENNE.replace("/test/", "/ancien/")
        self.simuler("docker", DOCKER.replace('"$ANCIENNE"|"$CIBLE"|', f'"{etrangere}"|"$ANCIENNE"|"$CIBLE"|'))
        for mode in (("--force",), ("--dry-run",), ()):
            for option, ref in (("--image-ref", etrangere), ("--image-ref", CIBLE), ("--image-secours", CIBLE)):
                for args in (("--rollback", option, ref), (option, ref, "--rollback")):
                    with self.subTest(mode=mode, args=args):
                        self.courante.write_text("absente")
                        self.etat.write_text(etrangere)
                        self.env.write_text("NOM=test\n")
                        verrou = self.backups / ".deploiement.lock"
                        verrou.unlink(missing_ok=True)
                        (self.racine / "appels").write_text("")
                        (self.racine / "lancements").write_text("")
                        resultat = self.lancer("deployer", *mode, *args, IMAGE_REF=CIBLE,
                                               ANCIENNE=ANCIENNE, CIBLE=CIBLE, SECOURS=SECOURS)
                        self.assertEqual(resultat.returncode, 2, resultat.stdout + resultat.stderr)
                        self.assertIn(option, resultat.stderr)
                        self.assertFalse(verrou.exists())
                        self.assertEqual((self.racine / "appels").read_text(), "")
                        self.assertEqual(self.lancements(), [])
                        self.assertEqual(self.etat.read_text(), etrangere)
                        self.assertEqual(self.env.read_text(), "NOM=test\n")

    def test_retour_autorise_par_la_configuration_seule_sans_conteneur(self) -> None:
        self.courante.write_text("absente")
        self.etat.write_text(ANCIENNE)
        self.env.write_text(f"NOM=test\nexport IMAGE_REF = '{CIBLE}'  # digest\n")
        self.succes(self.lancer("deployer", "--force", "--rollback",
                                ANCIENNE=ANCIENNE, CIBLE=CIBLE, SECOURS=SECOURS))
        self.assertEqual(self.lancements(), [ANCIENNE])
        self.assertEqual(self.env.read_text(), f"NOM=test\nIMAGE_REF={ANCIENNE}\n")

    def test_reprise_ou_relance_utilise_le_secours_memorise_et_controle(self) -> None:
        for image in ("absente", CIBLE):
            with self.subTest(image=image):
                (self.racine / "lancements").write_text("")
                self.etat.write_text(ANCIENNE)
                self.courante.write_text(image)
                resultat = self.deployer(PANNE="up")
                self.refus(resultat)
                self.assertEqual(self.lancements(), [CIBLE, ANCIENNE])
                self.assertIn("rétabli", resultat.stderr)
                self.assertEqual(self.etat.read_text().strip(), ANCIENNE)
                self.assertEqual(self.env.read_text(), f"NOM=test\nIMAGE_REF={ANCIENNE}\n")

    def test_secours_memorise_inconnu_ou_incompatible_pas_de_lancement(self) -> None:
        for reference in ("exemple.invalid/test/sol:tag", ANCIENNE.replace("/test/", "/autre/"), SECOURS):
            with self.subTest(reference=reference):
                self.courante.write_text("absente")
                (self.racine / "lancements").write_text("")
                self.etat.write_text(reference)
                self.refus(self.deployer())
                self.assertEqual(self.lancements(), [])
                self.assertEqual(self.etat.read_text(), reference)

    def test_retour_non_confirme_garde_sa_cible_pour_la_prochaine_tentative(self) -> None:
        self.succes(self.deployer())
        self.refus(self.deployer("--rollback", PANNE="tous"))
        self.assertEqual(self.etat.read_text().strip(), ANCIENNE)
        self.assertEqual(self.env.read_text(), f"NOM=test\nIMAGE_REF={CIBLE}\n")
        self.succes(self.deployer("--rollback"))
        self.assertEqual(self.lancements()[-1], ANCIENNE)
        self.assertEqual(self.etat.read_text().strip(), CIBLE)

    def test_retour_depuis_une_image_en_panne_ne_la_promeut_pas_en_secours(self) -> None:
        self.etat.write_text(ANCIENNE)
        self.courante.write_text(CIBLE)
        self.succes(self.deployer("--rollback", PANNE="base"))
        self.assertEqual(self.lancements(), [ANCIENNE])
        self.assertEqual(self.etat.read_text().strip(), ANCIENNE)

    def test_nouvelle_cible_apres_une_panne_ne_remplace_pas_le_secours_par_l_image_malade(self) -> None:
        # Trois digests du même schéma. L'image laissée par un échec ne répond plus.
        self.simuler("docker", DOCKER.replace("6) cat schema2.tar", "6) cat schema1.tar"))
        self.etat.write_text(ANCIENNE)
        self.courante.write_text(CIBLE)
        self.succes(self.deployer("--image-ref", SECOURS, PANNE="base"))
        self.assertEqual(self.lancements(), [SECOURS])
        self.assertEqual(self.etat.read_text().strip(), ANCIENNE)

    def test_reprise_refuse_un_registre_disparu_apres_la_bascule(self) -> None:
        self.simuler("docker", DOCKER.replace("then exit 6; fi", "then : > historique; exit 6; fi"))
        self.courante.write_text("absente")
        self.etat.write_text(ANCIENNE)
        self.refus(self.deployer(PANNE="up"))
        self.assertEqual(self.lancements(), [CIBLE])
        self.assertEqual(self.etat.read_text().strip(), ANCIENNE)

    def test_retour_refuse_si_une_migration_initiale_disparait(self) -> None:
        # La cible et le secours acceptent le même registre à deux entrées.
        # La lecture après l'échec est un préfixe valide mais régressif.
        self.simuler("docker", DOCKER.replace(
            "then exit 6; fi", 'then head -n 1 historique2 > historique; exit 6; fi',
        ))
        self.historique.write_bytes((self.racine / "historique2").read_bytes())
        resultat = self.deployer("--image-secours", SECOURS, MIGRATION="oui", PANNE="up")
        self.refus(resultat)
        self.assertEqual(self.historique.read_text(), "1\te40c292c\n")
        self.assertEqual(self.lancements(), [CIBLE])
        self.assertIn("intervention manuelle", resultat.stderr)
        self.assertEqual(self.env.read_text(), "NOM=test\n")
        self.assertEqual(self.etat.read_text().strip(), SECOURS)

    def test_derive_pendant_le_telechargement_du_secours_bloque_la_bascule(self) -> None:
        self.etat.write_text(ANCIENNE)
        self.courante.write_text("absente")
        self.simuler("docker", DOCKER.replace(
            '*" pull fxserver"*)',
            '*" pull fxserver"*) if [ "$IMAGE_REF" = "$ANCIENNE" ]; then cp historique2 historique; fi',
        ))
        self.refus(self.deployer())
        self.assertEqual(self.historique.read_text().count("\n"), 2)
        self.assertEqual(self.lancements(), [])
        self.assertEqual(self.etat.read_text().strip(), ANCIENNE)

    def test_base_peuplee_sans_registre_ne_vaut_pas_une_installation_neuve(self) -> None:
        # Exercer aussi le shell de lecture dans le conteneur simulé.
        self.simuler("docker", DOCKER.replace("cat historique", r"""
        sh -ec 'cat() { echo factice; }
                mariadb() { case "$*" in *"COUNT("* ) echo 27 ;; esac; }
                '"${!#}"
        """))
        self.courante.write_text("absente")
        self.etat.write_text(ANCIENNE)
        self.refus(self.deployer())
        self.assertEqual(self.lancements(), [])
        self.assertEqual(self.etat.read_text(), ANCIENNE)

    def test_ne_suit_pas_un_lien_a_la_place_du_secours(self) -> None:
        copie = self.racine / "autre"
        copie.write_text(ANCIENNE)
        self.etat.symlink_to(copie)
        self.courante.write_text("absente")
        for args in (("--rollback",), ()):
            with self.subTest(args=args):
                self.refus(self.deployer(*args))
                self.assertEqual(self.lancements(), [])
                self.assertTrue(self.etat.is_symlink())
                self.assertEqual(copie.read_text(), ANCIENNE)

    def test_refus_sans_lancement_si_le_fichier_de_secours_est_un_repertoire(self) -> None:
        self.etat.mkdir()
        self.refus(self.deployer())
        self.assertEqual(self.lancements(), [])
        self.assertEqual(list(self.etat.iterdir()), [])
        self.assertEqual(list(self.backups.glob(".image-precedente.*")), [])

    def test_erreur_sql_apres_lecture_complete_ne_confirme_pas_le_deploiement(self) -> None:
        resultat = self.deployer(PANNE="lecture_partielle")
        self.refus(resultat)
        self.assertEqual(self.lancements(), [CIBLE])
        self.assertIn("intervention manuelle", resultat.stderr)
        self.assertNotIn("Déploiement réussi", resultat.stdout)
        self.assertEqual(self.env.read_text(), "NOM=test\n")

    def test_base_a_l_arret_et_volume_existant_interdisent_le_premier_demarrage(self) -> None:
        self.courante.write_text("absente")
        self.refus(self.deployer(PANNE="volume"))
        self.assertEqual(self.lancements(), [])

    def test_plusieurs_digests_du_meme_depot_exigent_la_reference_configuree(self) -> None:
        self.refus(self.deployer(PANNE="ambigu"))
        self.assertEqual(self.lancements(), [])
        self.succes(self.deployer(PANNE="multiples"))
        self.assertEqual(self.etat.read_text().strip(), ANCIENNE)

    def test_affectation_exportee_remplacee_sans_doublon(self) -> None:
        self.env.write_text(f"NOM=test\nexport IMAGE_REF = {ANCIENNE}\n")
        self.succes(self.deployer())
        self.assertEqual(self.env.read_text(), f"NOM=test\nIMAGE_REF={CIBLE}\n")

    def test_image_par_id_bon_depot_puis_rollback_manuel(self) -> None:
        self.succes(self.deployer())
        self.assertEqual(self.etat.read_text().strip(), ANCIENNE)
        self.assertEqual(self.env.read_text(), f"NOM=test\nIMAGE_REF={CIBLE}\n")
        appels = (self.racine / "appels").read_text()
        self.assertIn("sha256:" + "1" * 64, appels)
        self.assertNotIn("docker run", appels)
        self.succes(self.deployer("--rollback"))
        self.assertEqual(self.lancements(), [CIBLE, ANCIENNE])
        self.assertEqual(self.env.read_text(), f"NOM=test\nIMAGE_REF={ANCIENNE}\n")
        self.assertEqual(self.etat.read_text().strip(), CIBLE)

    def test_echec_up_identite_ou_base_impose_un_retour_controle(self) -> None:
        for panne in ("up", "identite", "base", "version", "tous"):
            with self.subTest(panne=panne):
                (self.racine / "lancements").write_text("")
                self.courante.write_text(ANCIENNE)
                resultat = self.deployer(PANNE=panne)
                self.refus(resultat)
                self.assertEqual(self.lancements(), [CIBLE, ANCIENNE])
                if panne == "tous":
                    self.assertIn("intervention manuelle", resultat.stderr)
                else:
                    self.assertIn("rétabli", resultat.stderr)
                    self.assertIn(ANCIENNE, self.env.read_text())
                self.assertNotIn("Déploiement réussi", resultat.stdout)

    def test_base_plus_recente_trou_ou_somme_modifiee_refuses(self) -> None:
        for valeur in ("1\te40c292c\n2\te70c2de5\n", "2\te70c2de5\n", "1\tffffffff\n"):
            with self.subTest(historique=valeur):
                self.historique.write_text(valeur)
                self.refus(self.deployer())
                self.assertEqual(self.lancements(), [])

    def test_migration_exige_un_secours_compatible_et_l_utilise(self) -> None:
        self.refus(self.deployer(MIGRATION="oui"))
        self.assertEqual(self.lancements(), [])
        self.refus(self.deployer("--image-secours", ANCIENNE, MIGRATION="oui"))
        self.assertEqual(self.lancements(), [])
        self.refus(self.deployer("--image-secours", CIBLE, MIGRATION="oui"))
        self.assertEqual(self.lancements(), [])
        resultat = self.deployer("--image-secours", SECOURS, MIGRATION="oui", PANNE="base")
        self.refus(resultat)
        self.assertEqual(self.lancements(), [CIBLE, SECOURS])
        self.assertIn("rétabli", resultat.stderr)
        self.assertIn(SECOURS, self.env.read_text())
        self.assertEqual(self.historique.read_text().count("\n"), 2)

    def test_serveur_absent_et_base_existante_exigent_aussi_un_secours_en_cas_de_migration(self) -> None:
        self.courante.write_text("absente")
        self.refus(self.deployer(MIGRATION="oui"))
        self.assertEqual(self.lancements(), [])
        self.succes(self.deployer("--image-secours", SECOURS, MIGRATION="oui"))
        self.assertEqual(self.lancements(), [CIBLE])

    def test_migration_reussie_reste_deployable_et_reversible(self) -> None:
        self.succes(self.deployer("--image-secours", SECOURS, MIGRATION="oui"))
        self.assertEqual(self.lancements(), [CIBLE])
        self.assertEqual(self.etat.read_text().strip(), SECOURS)
        self.succes(self.deployer("--rollback", MIGRATION="oui"))
        self.assertEqual(self.lancements(), [CIBLE, SECOURS])
        self.assertEqual(self.env.read_text(), f"NOM=test\nIMAGE_REF={SECOURS}\n")

    def test_derive_de_schema_interdit_le_retour_automatique_et_manuel(self) -> None:
        resultat = self.deployer(PANNE="derive")
        self.refus(resultat)
        self.assertEqual(self.lancements(), [CIBLE])
        self.assertIn("intervention manuelle", resultat.stderr)
        self.refus(self.deployer("--rollback"))
        self.assertEqual(self.lancements(), [CIBLE])

    def test_surveillance_exige_la_disponibilite_gf_db(self) -> None:
        self.succes(self.lancer("verifier-sante", DISK_MIN_FREE_PERCENT="0"))
        resultat = self.lancer("verifier-sante", DISK_MIN_FREE_PERCENT="0", PANNE="tous")
        self.refus(resultat)
        self.assertIn("gf_db", resultat.stderr)

    def test_alerte_unique_par_redemarrage_puis_retour_au_vert(self) -> None:
        self.simuler("date", r"""#!/bin/sh
if [ "$1" = +%s ]; then echo "$INSTANT"; exit 0; fi
exec /bin/date "$@"
""")
        self.simuler("docker", DOCKER.replace(
            'echo "${REDEMARRAGE:-0|2026-01-01T00:00:00Z}"',
            'if [ "${!#}" = fx ]; then echo "$REDEMARRAGE"; else echo "0|0"; fi',
        ))
        debut = "1|2026-01-01T00:00:00.000000000Z"
        incident = "2|2026-01-01T00:01:00.000000001Z"
        for age, valeur, nombre in ((61, debut, 1), (121, debut, 1), (121, incident, 2),
                                    (1200, incident, 2), (121, incident, 3)):
            with self.subTest(age=age, valeur=valeur):
                resultat = self.lancer(
                    "verifier-sante", INSTANT=str(1767225600 + age), REDEMARRAGE=valeur,
                    DISK_MIN_FREE_PERCENT="0", ALERT_WEBHOOK="https://exemple.invalid/alerte",
                )
                if age == 1200:
                    self.succes(resultat)
                    self.assertFalse((self.backups / ".sante-alerte").exists())
                else:
                    self.refus(resultat)
                    self.assertIn("dernier il y a", resultat.stderr)
                self.assertEqual(len((self.racine / "alertes").read_text().splitlines()), nombre)


class JournalApplicatif(BancExploitation):
    def test_erreur_metier_refusee_et_presence_du_succes_sur_demande(self) -> None:
        journal = self.racine / "fx.log"
        propre = "[resources] Started resource gf_db\n"
        pret = "[script:gf_db] [gf_db] schéma à jour (version 15)\n"
        erreur = "[script:gf_db] [gf_db] ERREUR planification impossible : base-plus-recente\n"
        for extrait, exiger_base, code in (
            (propre + erreur, False, 1),
            (propre + pret + erreur, True, 1),
            (propre, False, 0),
            (propre, True, 1),
            (propre + pret, True, 0),
            (propre + pret + propre, True, 1),
            (propre + "[gf_db] migration 0015 annuaire appliquée\n" + pret, True, 0),
        ):
            with self.subTest(extrait=extrait, exiger_base=exiger_base):
                journal.write_text(extrait)
                options = ["--exiger-db"] if exiger_base else []
                resultat = self.lancer("verifier-journal-serveur", *options, str(journal))
                self.assertEqual(resultat.returncode, code, resultat.stdout + resultat.stderr)
                if code:
                    self.assertIn("gf_db", resultat.stdout + resultat.stderr)


class RegistreImage(BancExploitation):
    def test_registre_reel_identique_a_la_planification_lua(self) -> None:
        dossier = RACINE / "server-data" / "resources" / "[sol]" / "gf_db"
        archive = self.racine / "ressource.tar"
        with tarfile.open(archive, "w") as sortie:
            sortie.add(dossier, arcname="./gf_db")
        with archive.open("rb") as flux:
            resultat = subprocess.run(
                [sys.executable, "scripts/schema_image.py"], stdin=flux, cwd=self.racine,
                text=True, capture_output=True, check=False,
            )
        self.succes(resultat)
        code = r"""
dofile('plan.lua')
dofile('migrations.lua')
for _, m in ipairs(Migrations) do
    local f = assert(io.open(m.fichier, 'rb'))
    print(m.version, MigrationPlan.somme(f:read('*a')))
    f:close()
end
"""
        attendu = subprocess.run(
            [shutil.which("lua5.4") or "lua", "-e", code],
            cwd=dossier, text=True, capture_output=True, check=True,
        )
        self.assertEqual(resultat.stdout, attendu.stdout)

    def test_registre_tronque_ou_fichier_manquant_refuses(self) -> None:
        for contenu in (b"Migrations={}", b"Migrations={{version=1,nom='a',fichier='migrations/0001_a.sql'}}",
                        b"Migrations=calculer()"):
            with self.subTest(contenu=contenu):
                fichier = self.racine / "essai.tar.gz"
                tar(fichier, {"migrations.lua": contenu})
                with fichier.open("rb") as flux:
                    resultat = subprocess.run(
                        [sys.executable, "scripts/schema_image.py"], stdin=flux,
                        cwd=self.racine, text=True, capture_output=True, check=False,
                    )
                self.refus(resultat)


if __name__ == "__main__":
    unittest.main()
