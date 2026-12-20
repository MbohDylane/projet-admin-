#!/bin/bash
# supprimer_comptes.sh : archive puis supprime les comptes d'un CSV (bonus)
# Usage : sudo ./supprimer_comptes.sh [-n] fichier.csv
set -euo pipefail

readonly ARCHIVES="/var/backups/comptes_supprimes"
readonly JOURNAL="/var/log/creer_comptes.log"

simulation=0
if [[ "${1:-}" == "-n" ]]; then
    simulation=1
    shift
fi

if (( EUID != 0 )); then
    echo "Erreur : ce script doit être lancé avec sudo (root)." >&2
    exit 1
fi
if (( $# != 1 )) || [[ ! -f "$1" ]]; then
    echo "Usage : $0 [-n] fichier.csv" >&2
    exit 2
fi

journaliser() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" | tee -a "$JOURNAL"
}

supprimer_compte() {
    local login="$1" nom_complet="$2" groupe="$3" archive commentaire

    if ! id "$login" &> /dev/null; then
        echo "Absent : $login"
        return 0
    fi
    commentaire="$(getent passwd "$login" | cut -d: -f5)"
    # Protections : jamais de compte système ni le vôtre, et le nom complet
    # et le groupe doivent correspondre à ceux du CSV
    if (( $(id -u "$login") < 1000 )) || [[ "$login" == "${SUDO_USER:-}" ]] \
        || [[ "$(id -gn "$login")" != "$groupe" ]] \
        || [[ "$commentaire" != "$nom_complet" ]]; then
        echo "Protégé, non supprimé : $login"
        return 0
    fi
    if (( simulation )); then
        echo "[SIMULATION] archiver puis supprimer $login"
        return 0
    fi
    archive="$ARCHIVES/${login}_$(date '+%Y%m%d_%H%M%S').tar.gz"
    if ! tar -czf "$archive" -C /home "$login"; then
        journaliser "ERREUR : archivage impossible, $login conservé"
        return 0
    fi
    if userdel -r "$login" 2> /dev/null; then
        journaliser "SUPPRIMÉ : $login (archive : $archive)"
    else
        journaliser "ERREUR : suppression de $login incomplète"
    fi
}

if (( simulation == 0 )); then
    umask 077
    mkdir -p "$ARCHIVES"
fi

while IFS=';' read -r login nom prenom groupe || [[ -n "$login" ]]; do
    [[ -z "$login" ]] && continue
    supprimer_compte "$login" "$prenom $nom" "$groupe"
done < <(tail -n +2 "$1" | tr -d '\r')
