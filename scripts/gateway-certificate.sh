#!/usr/bin/env bash
# Garde le certificat public pendant une reconstruction, puis le remet dans le cluster neuf : les
# visiteurs y reviennent sans erreur, sans attendre que Let's Encrypt en délivre un autre.
#
#   scripts/bastion-ssh-config.sh
#   scripts/gateway-certificate.sh --save      # avant de détruire
#   scripts/gateway-certificate.sh --restore   # une fois le cluster remonté
#
# Le certificat et sa clé privée ne sont ni affichés, ni passés en argument d'une commande, ni
# écrits sur un disque : la copie vit en mémoire, dans $XDG_RUNTIME_DIR. Elle se perd à la
# fermeture de la session, et --restore l'efface une fois le certificat servi.
#
# Variable facultative :
#   RTGRE_SSH_CONFIG   configuration SSH (défaut : ansible/.ssh/bastion.conf)
set -euo pipefail

mode=${1:-}
if [ "$mode" != --save ] && [ "$mode" != --restore ]; then
  echo "Usage : scripts/gateway-certificate.sh --save | --restore" >&2
  exit 1
fi

repo=$(git rev-parse --show-toplevel)
config=${RTGRE_SSH_CONFIG:-$repo/ansible/.ssh/bastion.conf}
values=$repo/kubernetes/gateway/values.yaml
copy=${XDG_RUNTIME_DIR:?dossier en mémoire de la session introuvable}/rtgre-platform/certificate.json

# En deçà, cert-manager le renouvelle de toute façon : le garder ne servirait à rien.
min_seconds=$((7 * 24 * 3600))
# La passerelle se déploie en quelques minutes : 90 essais au plus, espacés, en secondes.
attempts=90
interval=10

namespace=$(awk '/^  gateway:/ { found = 1; next } found && $1 == "namespace:" { print $2; exit }' \
  "$repo/kubernetes/apps/values.yaml")
secret=$(sed -n 's/^  secretName: &tlsSecret //p' "$values")
mapfile -t names < <(awk '/^  dnsNames:/ { found = 1; next } found && $1 == "-" { print $2; next } found { exit }' "$values")
: "${namespace:?espace de noms gateway introuvable dans kubernetes/apps/values.yaml}"
: "${secret:?certificate.secretName est introuvable dans $values}"
: "${names[0]:?certificate.dnsNames est introuvable dans $values}"

# Premier hôte de la configuration du Bastion dont le nom commence par cp-.
control_plane=$(awk '$1 == "Host" { for (i = 2; i <= NF; i++) if ($i ~ /^cp-/) { print $i; exit } }' "$config")

# ssh recolle ses arguments avant de les passer au shell du nœud : chacun est protégé d'abord.
remote_kubectl() {
  local command
  command=$(printf '%q ' kubectl --namespace "$namespace" "$@")
  ssh -F "$config" -o BatchMode=yes -o LogLevel=ERROR "$control_plane" "$command"
}

certificate() {
  jq --raw-output '.data["tls.crt"]' "$copy" | base64 --decode
}

# Vérifie que la copie couvre chaque nom public et reste valable assez longtemps.
check_copy() {
  if ! certificate | openssl x509 -noout -checkend "$min_seconds" > /dev/null; then
    echo "Le certificat gardé expire dans moins de sept jours." >&2
    return 1
  fi
  local name
  for name in "${names[@]}"; do
    if ! certificate | openssl x509 -noout -checkhost "$name" | grep --quiet 'does match'; then
      echo "Le certificat gardé ne couvre pas $name." >&2
      return 1
    fi
  done
}

case "$mode" in
  --save)
    umask 077
    mkdir -p "$(dirname "$copy")"
    # Les annotations et les étiquettes de cert-manager restent : il reconnaît ainsi son certificat
    # et n'en demande pas un autre.
    remote_kubectl get secret "$secret" --output json |
      jq '{apiVersion, kind, type, data, metadata: (.metadata | {name, labels, annotations})}' > "$copy"
    check_copy
    echo "Certificat gardé en mémoire pour ${names[*]}, valable jusqu'au" \
      "$(certificate | openssl x509 -noout -enddate | cut -d= -f2)."
    ;;

  --restore)
    if [ ! -s "$copy" ]; then
      echo "Aucun certificat gardé : ramener les visiteurs, puis attendre celui de Let's Encrypt." >&2
      exit 1
    fi
    check_copy

    echo "Attente de l'espace de noms $namespace, créé par Argo CD."
    for _ in $(seq "$attempts"); do
      if remote_kubectl get namespace "$namespace" --output name > /dev/null 2>&1; then
        break
      fi
      sleep "$interval"
    done
    # cert-manager a pu créer ce Secret entre-temps : la copie valable l'emporte.
    remote_kubectl apply --server-side --force-conflicts --field-manager rtgre-platform --filename - < "$copy"

    # Le nom de test désigne toujours le cluster : son adresse sert à interroger la passerelle sous
    # chaque nom public, sans attendre le DNS. curl refuse un certificat qui ne le couvre pas.
    address=$(dig +short "${names[-1]}" A | tail -n 1)
    for name in "${names[@]}"; do
      served=false
      for _ in $(seq "$attempts"); do
        if curl --silent --output /dev/null --max-time 5 --resolve "$name:443:$address" "https://$name/"; then
          served=true
          break
        fi
        sleep "$interval"
      done
      if [ "$served" = false ]; then
        echo "La passerelle ne sert pas de certificat valable pour $name : ne pas ramener les visiteurs." >&2
        exit 1
      fi
      echo "$name : certificat valable servi par le cluster."
    done
    rm -f "$copy"
    echo "Les visiteurs peuvent revenir."
    ;;
esac
