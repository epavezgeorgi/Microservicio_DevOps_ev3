#!/usr/bin/env bash
# Verifica que la observabilidad del despliegue funciona (lo ejecuta el job "deploy").
# Si Prometheus no ve las réplicas, si las sondas fallan o si Loki no recibe logs,
# el script termina con error y el pipeline se marca como fallido.
#
# También escribe un resumen con las métricas clave en el resumen del job.
#
# Uso:  bash scripts/verificar-monitoreo.sh   (con el stack levantado)
set -u
PROM="${PROM_URL:-http://localhost:9090}"
LOKI="${LOKI_URL:-http://localhost:3100}"
REPLICAS_ESPERADAS="${REPLICAS_ESPERADAS:-2}"
ESPERA_MAX="${ESPERA_MAX:-180}"

# Consulta instantánea a Prometheus; devuelve el primer valor o "0"
prom() {
  curl -s -G "$PROM/api/v1/query" --data-urlencode "query=$1" \
    | jq -r '.data.result[0].value[1] // "0"'
}
loki() {
  curl -s -G "$LOKI/loki/api/v1/query" --data-urlencode "query=$1" \
    | jq -r '.data.result[0].value[1] // "0"'
}
esperar() {   # $1 = descripción, $2 = comando que debe devolver éxito
  local t=0
  until eval "$2"; do
    if [ "$t" -ge "$ESPERA_MAX" ]; then
      echo "::error::$1 (no se cumplió en ${ESPERA_MAX}s)"
      return 1
    fi
    sleep 5; t=$((t + 5))
  done
  echo "OK  $1 (${t}s)"
}

FALLO=0
esperar "Prometheus lee las $REPLICAS_ESPERADAS réplicas de la API" \
  '[ "$(prom "count(up{job=\"usuarios-api\"} == 1)")" -ge "$REPLICAS_ESPERADAS" ]' || FALLO=1
esperar "Sondas de disponibilidad (Nginx y MySQL) exitosas" \
  '[ "$(prom "min(probe_success)")" = "1" ] && [ "$(prom "count(probe_success)")" -ge 3 ]' || FALLO=1
esperar "Métricas HTTP de la API registradas" \
  '[ "$(prom "sum(http_server_requests_seconds_count{job=\"usuarios-api\"})" | cut -d. -f1)" -gt 0 ]' || FALLO=1
esperar "Loki recibe los logs de la API" \
  '[ "$(loki "sum(count_over_time({service=\"api\"}[15m]))")" -gt 0 ]' || FALLO=1

# ---------- Resumen de observabilidad ----------
fmt() { awk -v v="$1" -v m="${2:-1}" -v d="${3:-2}" 'BEGIN { printf "%.*f", d, v * m }'; }
REPLICAS=$(prom 'count(up{job="usuarios-api"} == 1)')
DISP=$(prom 'avg(avg_over_time(probe_success[10m]))')
PETICIONES=$(prom 'sum(http_server_requests_seconds_count{job="usuarios-api", uri!~"/actuator.*"})')
ERR4=$(prom 'sum(http_server_requests_seconds_count{job="usuarios-api", status=~"4.."})')
ERR5=$(prom 'sum(http_server_requests_seconds_count{job="usuarios-api", status=~"5.."})')
P95=$(prom 'histogram_quantile(0.95, sum by (le) (rate(http_server_requests_seconds_bucket{job="usuarios-api", uri!~"/actuator.*"}[5m])))')
CPU=$(prom 'max(process_cpu_usage{job="usuarios-api"})')
HEAP=$(prom 'max(sum by (instance) (jvm_memory_used_bytes{job="usuarios-api", area="heap"}))')
LOGERR=$(prom 'sum(logback_events_total{job="usuarios-api", level="error"})')
LINEAS=$(loki 'sum(count_over_time({service="api"}[15m]))')
ALERTAS=$(prom 'count(ALERTS{alertstate="firing"})')

RESUMEN=$(cat <<EOF
## Observabilidad del despliegue

| Métrica | Valor |
|---|---|
| Réplicas de la API monitoreadas | ${REPLICAS} / ${REPLICAS_ESPERADAS} |
| Disponibilidad (sondas, 10 min) | $(fmt "$DISP" 100 1) % |
| Peticiones atendidas | $(fmt "$PETICIONES" 1 0) |
| Respuestas 4xx / 5xx | $(fmt "$ERR4" 1 0) / $(fmt "$ERR5" 1 0) |
| Latencia p95 | $(fmt "$P95" 1000 0) ms |
| CPU máx. por réplica | $(fmt "$CPU" 100 1) % |
| Heap JVM máx. por réplica | $(fmt "$HEAP" 0.000000954 0) MiB |
| Líneas de log ERROR (Micrometer) | $(fmt "$LOGERR" 1 0) |
| Líneas de log recibidas en Loki (15 min) | $(fmt "$LINEAS" 1 0) |
| Alertas disparadas | $(fmt "$ALERTAS" 1 0) |
EOF
)
echo "$RESUMEN"
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && echo "$RESUMEN" >> "$GITHUB_STEP_SUMMARY"

if [ "$FALLO" -ne 0 ]; then
  echo "::error::La verificación de monitoreo falló: el despliegue no es observable."
  exit 1
fi
