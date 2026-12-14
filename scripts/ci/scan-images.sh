#!/usr/bin/env bash
# Analyse avec Trivy chaque image que déploient les charts de kubernetes/. Une vulnérabilité
# HIGH ou CRITICAL fait échouer l'analyse, sauf exception justifiée et datée dans
# .trivyignore.yaml.
#
#   scripts/ci/scan-images.sh
#
# Variables facultatives :
#   IMAGE_PLATFORM   plateforme analysée (défaut : linux/arm64, celle des nœuds)
#   SCAN_BASE        commit de comparaison : seules les images absentes de ce commit sont analysées.
#                    Une pull request ne répond ainsi que des images qu'elle ajoute ou change, et une
#                    faille publiée sur une image déjà en place ne bloque pas un changement sans
#                    rapport. L'analyse de main, chaque semaine et à chaque fusion, reste complète.
set -euo pipefail

repo=$(git rev-parse --show-toplevel)
platform=${IMAGE_PLATFORM:-linux/arm64}

# gosu, que les images officielles embarquent pour quitter root au démarrage, est écrit en Go et
# rarement reconstruit. Il ne s'exécute pas ici : les conteneurs démarrent sans root, ce que le
# niveau Pod Security « restricted » de leurs espaces de noms impose.
skipped_files=usr/local/bin/gosu

images=$("$repo/scripts/ci/list-chart-images.sh")
if [ -n "${SCAN_BASE:-}" ]; then
  base=$(mktemp -d)
  trap 'git -C "$repo" worktree remove --force "$base"' EXIT
  git -C "$repo" worktree add --quiet --detach "$base" "$SCAN_BASE"
  images=$(comm -23 <(echo "$images" | sort) <(cd "$base" && scripts/ci/list-chart-images.sh | sort))
fi
failed=0
count=0
for image in $images; do
  count=$((count + 1))
  echo "== $image"
  # trivy.yaml écarte des dossiers du dépôt, qui n'ont pas de sens dans une image : les réglages
  # sont donc passés ici.
  if ! trivy image --config /dev/null --platform "$platform" --scanners vuln --severity HIGH,CRITICAL \
    --exit-code 1 --ignorefile "$repo/.trivyignore.yaml" --skip-files "$skipped_files" --quiet "$image"; then
    failed=$((failed + 1))
  fi
done

echo "$count images analysées, $failed en échec."
{ [ -n "${SCAN_BASE:-}" ] || [ "$count" -gt 0 ]; } && [ "$failed" -eq 0 ]
