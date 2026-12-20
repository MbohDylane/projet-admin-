#!/bin/bash
# Étape 1 : lire le CSV et afficher chaque ligne découpée
while IFS=';' read -r login nom prenom groupe || [[ -n "$login" ]]; do
    [[ -z "$login" ]] && continue
    echo "login=$login | nom=$nom | prenom=$prenom | groupe=$groupe"
done < <(tail -n +2 "$1" | tr -d '\r')
