#!/bin/bash
# creer_comptes.sh : crée les comptes étudiants à partir d'un fichier CSV
# Usage : sudo ./creer_comptes.sh [-h] [-n] fichier.csv
set -euo pipefail

readonly JOURNAL="/var/log/creer_comptes.log"
readonly IDENTIFIANTS="/root/identifiants_initiaux.csv"
readonly BASE_GROUPES="/srv/groupes"

simulation=0
crees=0
ignores=0
erreurs=0

aide() {
    cat <<FIN
Usage : $0 [-h] [-n] fichier.csv
  -h  affiche cette aide
  -n  mode simulation : rien n'est modifié
Format du CSV (séparateur ';', première ligne = en-tête) :
  login;nom;prenom;groupe
Journal      : $JOURNAL
Identifiants : $IDENTIFIANTS (lisible par root uniquement)
Codes retour : 0 succès, 1 pas root, 2 mauvais usage, 3 erreurs sur des lignes
FIN
}

# Affiche un message et l'écrit dans le journal (sauf en simulation)
journaliser() {
    local ligne
    ligne="$(date '+%Y-%m-%d %H:%M:%S') $*"
    echo "$ligne"
    if (( simulation == 0 )); then
        echo "$ligne" >> "$JOURNAL"
    fi
}

creer_groupe() {
    local groupe="$1"
    if getent group "$groupe" > /dev/null; then
        return 0
    fi
    if (( simulation )); then
        echo "[SIMULATION] groupadd $groupe"
        return 0
    fi
    groupadd "$groupe" || return 1
    journaliser "Groupe créé : $groupe"
}

# Crée le répertoire partagé d'un groupe (partie B)
preparer_repertoire_groupe() {
    local groupe="$1"
    local dossier="$BASE_GROUPES/$groupe"

    if (( simulation )); then
        echo "[SIMULATION] répertoire $dossier (root:$groupe, droits 2770)"
        return 0
    fi
    mkdir -p "$dossier" || return 1
    chown "root:$groupe" "$dossier" || return 1
    # 2 = SGID : les nouveaux fichiers héritent du groupe
    chmod 2770 "$dossier" || return 1
    # ACL par défaut : les fichiers créés restent modifiables par le groupe
    setfacl -d -m u::rwx,g::rwx,o::--- "$dossier" || return 1
}

creer_compte() {
    local login="$1" nom_complet="$2" groupe="$3"
    local mdp

    if (( simulation )); then
        echo "[SIMULATION] compte $login ($nom_complet), groupe $groupe"
        return 0
    fi
    useradd -m -s /bin/bash -c "$nom_complet" -g "$groupe" "$login" || return 1
    chmod 700 "/home/$login" || return 1
    mdp="$(openssl rand -base64 12)" || return 1
    echo "$login:$mdp" | chpasswd || return 1
    echo "$login;$mdp" >> "$IDENTIFIANTS" || return 1
    # Oblige à changer le mot de passe à la première connexion
    chage -d 0 "$login" || return 1
}

traiter_ligne() {
    local login="$1" nom="$2" prenom="$3" groupe="$4"

    if [[ -z "$nom" || -z "$prenom" || -z "$groupe" ]]; then
        journaliser "ERREUR : ligne incomplète pour '$login'"
        erreurs=$((erreurs + 1))
        return 0
    fi
    if [[ ! "$login" =~ ^[a-z0-9]{3,16}$ ]]; then
        journaliser "ERREUR : login invalide '$login'"
        erreurs=$((erreurs + 1))
        return 0
    fi
    if [[ ! "$groupe" =~ ^[a-z][a-z0-9_-]*$ ]]; then
        journaliser "ERREUR : groupe invalide '$groupe'"
        erreurs=$((erreurs + 1))
        return 0
    fi
    # Refuse les groupes système (sudo, adm...) : GID inférieur à 1000
    local gid
    gid="$(getent group "$groupe" | cut -d: -f3)" || gid=""
    if [[ -n "$gid" ]] && (( gid < 1000 )); then
        journaliser "ERREUR : groupe système interdit '$groupe' pour '$login'"
        erreurs=$((erreurs + 1))
        return 0
    fi
    if ! creer_groupe "$groupe" || ! preparer_repertoire_groupe "$groupe"; then
        journaliser "ERREUR : préparation du groupe $groupe impossible"
        erreurs=$((erreurs + 1))
        return 0
    fi
    if id "$login" &> /dev/null; then
        journaliser "IGNORÉ : le compte $login existe déjà"
        ignores=$((ignores + 1))
        return 0
    fi
    if creer_compte "$login" "$prenom $nom" "$groupe"; then
        if (( simulation == 0 )); then
            journaliser "CRÉÉ : $login ($prenom $nom), groupe $groupe"
        fi
        crees=$((crees + 1))
    else
        journaliser "ERREUR : création incomplète du compte $login"
        erreurs=$((erreurs + 1))
    fi
}

main() {
    local option fichier login nom prenom groupe

    while getopts ":hn" option; do
        case "$option" in
            h) aide; exit 0 ;;
            n) simulation=1 ;;
            *) aide >&2; exit 2 ;;
        esac
    done
    shift $((OPTIND - 1))

    if (( EUID != 0 )); then
        echo "Erreur : ce script doit être lancé avec sudo (root)." >&2
        exit 1
    fi
    if (( $# != 1 )) || [[ ! -f "$1" ]]; then
        aide >&2
        exit 2
    fi
    fichier="$1"

    if (( simulation == 0 )); then
        if ! command -v setfacl > /dev/null; then
            echo "Erreur : installez le paquet acl (sudo apt install acl)." >&2
            exit 1
        fi
        touch "$JOURNAL" "$IDENTIFIANTS"
        chmod 640 "$JOURNAL"
        chmod 600 "$IDENTIFIANTS"
        # /srv/groupes doit rester traversable par les étudiants
        mkdir -p "$BASE_GROUPES"
        chmod 755 "$BASE_GROUPES"
    fi

    journaliser "Début du traitement de $fichier"
    # tail saute l'en-tête, tr enlève les \r des fichiers Windows
    while IFS=';' read -r login nom prenom groupe || [[ -n "$login" ]]; do
        [[ -z "$login" ]] && continue
        traiter_ligne "$login" "$nom" "$prenom" "$groupe"
    done < <(tail -n +2 "$fichier" | tr -d '\r')

    if (( simulation )); then
        journaliser "Bilan (simulation) : $crees à créer, $ignores ignoré(s), $erreurs erreur(s)"
        echo "Aucune modification effectuée."
    else
        journaliser "Bilan : $crees créé(s), $ignores ignoré(s), $erreurs erreur(s)"
    fi
    if (( erreurs > 0 )); then
        exit 3
    fi
}

main "$@"
