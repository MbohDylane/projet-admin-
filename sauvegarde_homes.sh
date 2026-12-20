#!/bin/bash
# sauvegarde_homes.sh : archive /home et /srv/groupes, garde les 7 dernières
# Usage : sudo ./sauvegarde_homes.sh
set -euo pipefail

readonly DESTINATION="/var/backups/etudiants"
readonly JOURNAL="/var/log/sauvegarde_homes.log"
readonly A_CONSERVER=7

journaliser() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" | tee -a "$JOURNAL"
}

if (( EUID != 0 )); then
    echo "Erreur : ce script doit être lancé avec sudo (root)." >&2
    exit 1
fi

# Les archives contiennent des données personnelles : accès root seulement
umask 077
mkdir -p "$DESTINATION"
chmod 700 "$DESTINATION"
if [[ ! -d /srv/groupes ]]; then
    mkdir -p /srv/groupes
    chmod 755 /srv/groupes
fi

archive="$DESTINATION/etudiants_$(date '+%Y%m%d_%H%M%S').tar.gz"
journaliser "Début de la sauvegarde"

# tar renvoie 1 si un fichier change pendant la lecture, 2 en cas d'échec
code=0
tar --exclude='home/*/.cache' -czf "$archive" -C / home srv/groupes || code=$?

# Vérification : l'archive doit pouvoir être relue
if (( code > 1 )) || ! tar -tzf "$archive" > /dev/null; then
    journaliser "ERREUR : sauvegarde échouée (code tar $code)"
    rm -f "$archive"
    exit 1
fi
journaliser "Archive créée : $archive ($(du -h "$archive" | cut -f1))"

# Rotation : le nom contient la date, le tri inverse met les récentes devant
find "$DESTINATION" -maxdepth 1 -name 'etudiants_*.tar.gz' \
    | sort -r \
    | tail -n +"$((A_CONSERVER + 1))" \
    | while IFS= read -r ancienne; do
        rm -f -- "$ancienne"
        journaliser "Ancienne archive supprimée : $ancienne"
    done

journaliser "Fin de la sauvegarde"
