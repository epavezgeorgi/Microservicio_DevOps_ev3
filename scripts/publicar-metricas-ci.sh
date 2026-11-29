#!/usr/bin/env bash
# Publica las métricas del pipeline CI/CD en el Pushgateway para que Prometheus
# las recolecte y Grafana las muestre (cobertura, pruebas, tiempos, auditoría).
#
# Variables de entorno (las entrega el job "deploy"):
#   RUN_ID, COMMIT, RAMA, COBERTURA (0-1), PRUEBAS, PRUEBAS_FALLIDAS,
#   AUDITORIA_OK, AUDITORIA_FALLIDOS, INICIO_PIPELINE (epoch), DURACION_DESPLIEGUE (s)
#   PUSHGATEWAY_URL (por defecto http://localhost:9091)
#
# Genera ci-metrics.prom (se guarda como artefacto del run) y lo envía al Pushgateway.
set -eu
PGW="${PUSHGATEWAY_URL:-http://localhost:9091}"
ARCHIVO="${ARCHIVO:-ci-metrics.prom}"
AHORA=$(date +%s)
DURACION_PIPELINE=$((AHORA - ${INICIO_PIPELINE:-$AHORA}))
L="commit=\"${COMMIT}\",rama=\"${RAMA}\""

cat > "$ARCHIVO" <<EOF
# HELP ci_cobertura_lineas_ratio Cobertura de líneas de las pruebas (JaCoCo), entre 0 y 1.
# TYPE ci_cobertura_lineas_ratio gauge
ci_cobertura_lineas_ratio{$L} ${COBERTURA:-0}
# HELP ci_pruebas_ejecutadas Pruebas unitarias ejecutadas.
# TYPE ci_pruebas_ejecutadas gauge
ci_pruebas_ejecutadas{$L} ${PRUEBAS:-0}
# HELP ci_pruebas_fallidas Pruebas unitarias fallidas o con error.
# TYPE ci_pruebas_fallidas gauge
ci_pruebas_fallidas{$L} ${PRUEBAS_FALLIDAS:-0}
# HELP ci_auditoria_controles_ok Controles de auditoría de cumplimiento aprobados.
# TYPE ci_auditoria_controles_ok gauge
ci_auditoria_controles_ok{$L} ${AUDITORIA_OK:-0}
# HELP ci_auditoria_controles_fallidos Controles de auditoría de cumplimiento fallidos.
# TYPE ci_auditoria_controles_fallidos gauge
ci_auditoria_controles_fallidos{$L} ${AUDITORIA_FALLIDOS:-0}
# HELP ci_despliegue_duracion_segundos Tiempo del despliegue (descarga de imágenes hasta stack sano).
# TYPE ci_despliegue_duracion_segundos gauge
ci_despliegue_duracion_segundos{$L} ${DURACION_DESPLIEGUE:-0}
# HELP ci_pipeline_duracion_segundos Tiempo total del pipeline desde el job de pruebas.
# TYPE ci_pipeline_duracion_segundos gauge
ci_pipeline_duracion_segundos{$L} ${DURACION_PIPELINE}
# HELP ci_ultimo_despliegue_timestamp_segundos Momento del despliegue (epoch).
# TYPE ci_ultimo_despliegue_timestamp_segundos gauge
ci_ultimo_despliegue_timestamp_segundos{$L} ${AHORA}
EOF

cat "$ARCHIVO"
curl -sS --fail --data-binary "@${ARCHIVO}" "${PGW}/metrics/job/pipeline-ci/run_id/${RUN_ID}"
echo "Métricas publicadas en ${PGW} (run ${RUN_ID})"
