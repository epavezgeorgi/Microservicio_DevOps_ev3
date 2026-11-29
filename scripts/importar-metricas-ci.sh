#!/usr/bin/env bash
# Trae a tu Grafana local las métricas de los últimos despliegues hechos en GitHub Actions.
#
# El runner de GitHub se destruye al terminar, pero cada run guarda el artefacto
# "metricas-ci" (archivo ci-metrics.prom). Este script los descarga con GitHub CLI
# y los envía a tu Pushgateway local, así el dashboard muestra el historial.
#
# Requisitos: GitHub CLI (gh auth login) y el stack local levantado.
# Uso:  bash scripts/importar-metricas-ci.sh [CANTIDAD_DE_RUNS]
set -eu
N="${1:-10}"
PGW="${PUSHGATEWAY_URL:-http://localhost:9091}"
TMP=$(mktemp -d)

IDS=$(gh run list --workflow ci-cd.yml --branch main --status success -L "$N" --json databaseId --jq '.[].databaseId')
[ -z "$IDS" ] && { echo "No hay runs exitosos en main todavía."; exit 0; }

for id in $IDS; do
  if gh run download "$id" -n metricas-ci -D "$TMP/$id" >/dev/null 2>&1; then
    curl -sS --fail --data-binary "@$TMP/$id/ci-metrics.prom" "$PGW/metrics/job/pipeline-ci/run_id/$id"
    echo "Importado run $id"
  else
    echo "Run $id sin artefacto metricas-ci (anterior a EP3), se omite"
  fi
done
rm -rf "$TMP"
echo "Listo: abre Grafana (http://localhost:3000) y revisa la sección 'Pipeline CI/CD'."
