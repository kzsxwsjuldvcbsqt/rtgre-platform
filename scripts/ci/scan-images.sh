#!/usr/bin/env bash
# Analyse avec Trivy les images que déploient les charts de kubernetes/, et retient leurs
# vulnérabilités HIGH et CRITICAL (ADR 0029).
#
#   scripts/ci/scan-images.sh
#
# Par défaut, toutes les images. Leurs vulnérabilités partent dans le rapport, et seule une CRITICAL
# fait échouer l'analyse.
#
# Avec SCAN_BASE, pour une pull request, seulement les images qu'elle ajoute ou change. Une
# vulnérabilité que la version en place porte déjà est signalée sans bloquer : refuser le changement
# ne la retirerait pas du cluster. Toute autre fait échouer l'analyse.
#
# Variables facultatives :
#   IMAGE_PLATFORM   plateforme analysée (défaut : linux/arm64, celle des nœuds)
#   SCAN_BASE        commit de comparaison
#   SARIF_REPORT     fichier où écrire le rapport de toutes les images, pour l'onglet Security
#
# Les exceptions sont justifiées et datées dans .trivyignore.yaml.
set -euo pipefail

repo=$(git rev-parse --show-toplevel)
platform=${IMAGE_PLATFORM:-linux/arm64}

# gosu, que les images officielles embarquent pour quitter root au démarrage, est écrit en Go et
# rarement reconstruit. Il ne s'exécute pas ici : les conteneurs démarrent sans root, ce que le
# niveau Pod Security « restricted » de leurs espaces de noms impose.
skipped_files=usr/local/bin/gosu

work=$(mktemp -d)
base=
cleanup() {
  if [ -n "$base" ]; then
    git -C "$repo" worktree remove --force "$base"
  fi
  rm -rf "$work"
}
trap cleanup EXIT

# Nom d'une image, sans son tag ni son empreinte.
name_of() {
  local name=${1%%@*}
  printf '%s' "${name%:*}"
}

# Rapport de Trivy pour une image, en JSON. Une image n'est analysée qu'une fois.
report_of() {
  local report
  report=$work/$(sha256sum <<< "$1" | cut --characters 1-16).json
  if [ ! -s "$report" ]; then
    # trivy.yaml écarte des dossiers du dépôt, qui n'ont pas de sens dans une image : les réglages
    # sont donc passés ici.
    trivy image --config /dev/null --platform "$platform" --scanners vuln --severity HIGH,CRITICAL \
      --ignorefile "$repo/.trivyignore.yaml" --skip-files "$skipped_files" --quiet \
      --format json --output "$report" "$1" || return 1
  fi
  printf '%s' "$report"
}

# Une vulnérabilité par ligne : identifiant et paquet, sévérité, puis versions.
vulnerabilities() {
  jq --raw-output '[.Results[]?.Vulnerabilities[]?] | unique_by([.VulnerabilityID, .PkgName])[] |
    "\(.VulnerabilityID) \(.PkgName)\t\(.Severity)\t\(.InstalledVersion), corrigée en \(.FixedVersion // "attente")"' "$1"
}

images=$("$repo/scripts/ci/list-chart-images.sh")
previous=
if [ -n "${SCAN_BASE:-}" ]; then
  base=$(mktemp -d)
  git -C "$repo" worktree add --quiet --detach "$base" "$SCAN_BASE"
  previous=$(cd "$base" && scripts/ci/list-chart-images.sh)
  images=$(comm -23 <(sort <<< "$images") <(sort <<< "$previous"))
fi

count=0
failed=0
for image in $images; do
  count=$((count + 1))
  echo "== $image"
  if ! report=$(report_of "$image"); then
    echo "::error::$image : analyse impossible."
    failed=$((failed + 1))
    continue
  fi

  # Vulnérabilités des versions en place de la même image. Une version illisible n'en apporte
  # aucune : l'analyse n'en est que plus stricte.
  known=
  for candidate in $previous; do
    if [ "$(name_of "$candidate")" = "$(name_of "$image")" ] && old=$(report_of "$candidate"); then
      known+=$(vulnerabilities "$old" | cut --fields 1)$'\n'
    fi
  done

  blocking=0
  while IFS=$'\t' read -r vulnerability severity versions; do
    if [ -z "$vulnerability" ]; then
      continue
    fi
    note="$severity, $versions"
    if [ -n "${SCAN_BASE:-}" ]; then
      if grep --quiet --line-regexp --fixed-strings "$vulnerability" <<< "$known"; then
        echo "   $vulnerability ($note) : déjà en place"
        continue
      fi
    elif [ "$severity" != CRITICAL ]; then
      echo "   $vulnerability ($note)"
      continue
    fi
    echo "::error::$image : $vulnerability ($note)"
    blocking=$((blocking + 1))
  done < <(vulnerabilities "$report")
  if [ "$blocking" -gt 0 ]; then
    failed=$((failed + 1))
  fi
done

# Un seul rapport pour toutes les images : chaque emplacement commence par le nom de l'image.
if [ -n "${SARIF_REPORT:-}" ] && [ -z "${SCAN_BASE:-}" ]; then
  for image in $images; do
    if report=$(report_of "$image"); then
      trivy convert --config /dev/null --quiet --format sarif "$report" |
        jq --arg image "$(name_of "$image")" \
          '.runs[].results[]?.locations[]?.physicalLocation.artifactLocation.uri |= "\($image)/\(.)"'
    fi
  done |
    jq --slurp '.[0] * {runs: [.[0].runs[0] * {
      tool: {driver: {rules: [.[].runs[0].tool.driver.rules[]?] | unique_by(.id)}},
      results: [.[].runs[0].results[]? | del(.ruleIndex)]}]}' > "$SARIF_REPORT"
fi

echo "$count images analysées, $failed en échec."
{ [ -n "${SCAN_BASE:-}" ] || [ "$count" -gt 0 ]; } && [ "$failed" -eq 0 ]
