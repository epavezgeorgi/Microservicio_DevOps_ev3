#!/usr/bin/env bash
# =============================================================================
# Auditoría automatizada de cumplimiento (EP3 - IE5)
#
# Revisa políticas de seguridad, calidad y trazabilidad del repositorio.
# Si un control falla, el script termina con código 1 y el pipeline se detiene.
#
# Uso:  bash scripts/auditoria.sh            (desde la raíz del repositorio)
# Salida: tabla en consola, reporte en auditoria-reporte.md y, dentro de
#         GitHub Actions, resumen del job + outputs "ok" y "fallidos".
#
# Referencias de cada control (columna "Norma"):
#   OWASP ASVS 4.0  - V2/V6 (secretos), V14 (configuración)
#   CIS Docker Benchmark - 4.1 (usuario no root), 4.6 (HEALTHCHECK), 5.x (runtime)
#   ISO/IEC 27001:2022 - A.8.9 (gestión de configuración), A.8.28 (codificación segura),
#                        A.8.32 (gestión de cambios)
# =============================================================================
set -u

REPORTE="${REPORTE:-auditoria-reporte.md}"
OK=0
FALLIDOS=0
FILAS=""

resultado() {   # $1 = id, $2 = norma, $3 = descripción, $4 = 0 (ok) / 1 (falla), $5 = detalle
  local estado
  if [ "$4" -eq 0 ]; then
    estado="✅ OK"; OK=$((OK + 1))
  else
    estado="❌ FALLA"; FALLIDOS=$((FALLIDOS + 1))
  fi
  printf '%-4s %-10s %-62s %s\n' "$1" "${estado#* }" "$3" "$5"
  FILAS="${FILAS}| $1 | $2 | $3 | ${estado} | ${5:-} |"$'\n'
}

vacio() { if [ -z "$1" ]; then echo 0; else echo 1; fi; }   # 0 = sin hallazgos

# Archivos versionados (si no hay git, se revisa el árbol completo)
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  ARCHIVOS=$(git ls-files)
else
  ARCHIVOS=$(find . -type f -not -path './.git/*' -not -path './target/*' | sed 's#^\./##')
fi

echo "== Auditoría de cumplimiento =="

# ---------------------------------------------------------------------------
# C01 - No hay claves privadas ni tokens en el código versionado
# ---------------------------------------------------------------------------
PATRONES='-----BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----|AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{36}|xox[baprs]-[A-Za-z0-9-]{10,}|sk_live_[A-Za-z0-9]{20,}'
HALLAZGOS=$(echo "$ARCHIVOS" | grep -vE '^scripts/auditoria\.sh$' | while read -r f; do
  [ -f "$f" ] && grep -IlE -- "$PATRONES" "$f" 2>/dev/null
done)
resultado C01 "ASVS V6" "Sin claves privadas ni tokens en el repositorio" "$(vacio "$HALLAZGOS")" "$(echo $HALLAZGOS)"

# ---------------------------------------------------------------------------
# C02 - Las contraseñas de la configuración vienen de variables de entorno
#       (password=algo  -> falla;  password=${DB_PASSWORD:} -> ok)
# ---------------------------------------------------------------------------
HALLAZGOS=$(grep -HnEi '^[[:space:]]*[a-z0-9._-]*(password|secret|token)[a-z0-9._-]*[[:space:]]*[=:][[:space:]]*[^$[:space:]]' \
  src/main/resources/*.properties src/main/resources/*.yml src/main/resources/*.yaml 2>/dev/null)
resultado C02 "ASVS V2.10" "Credenciales de la app inyectadas por variables de entorno" "$(vacio "$HALLAZGOS")" "$(echo "$HALLAZGOS" | head -3 | tr '\n' ' ')"

# ---------------------------------------------------------------------------
# C03 - No hay contraseñas escritas en el código Java de producción
# ---------------------------------------------------------------------------
HALLAZGOS=$(grep -rHnEi '(password|contrasena|secret)[A-Za-z]*[[:space:]]*=[[:space:]]*"[^"]{4,}"' src/main/java 2>/dev/null)
resultado C03 "ISO A.8.28" "Sin contraseñas hardcodeadas en src/main/java" "$(vacio "$HALLAZGOS")" "$(echo "$HALLAZGOS" | head -3 | tr '\n' ' ')"

# ---------------------------------------------------------------------------
# C04 - El archivo .env (secretos locales) no está versionado
# ---------------------------------------------------------------------------
HALLAZGOS=$(echo "$ARCHIVOS" | grep -E '(^|/)\.env$')
resultado C04 "ASVS V6.4" "El archivo .env no está en el repositorio" "$(vacio "$HALLAZGOS")" "$HALLAZGOS"

# ---------------------------------------------------------------------------
# C05 - El contenedor corre con un usuario sin privilegios
# ---------------------------------------------------------------------------
USUARIO=$(grep -E '^[[:space:]]*USER[[:space:]]+' Dockerfile 2>/dev/null | tail -1 | awk '{print $2}')
R=1; [ -n "$USUARIO" ] && [ "$USUARIO" != "root" ] && [ "$USUARIO" != "0" ] && R=0
resultado C05 "CIS 4.1" "Dockerfile usa un usuario no root (USER)" "$R" "USER=${USUARIO:-ninguno}"

# ---------------------------------------------------------------------------
# C06 - Imágenes base con versión fija (sin :latest ni sin etiqueta)
# ---------------------------------------------------------------------------
HALLAZGOS=$(grep -E '^[[:space:]]*FROM[[:space:]]' Dockerfile | awk '{print $2}' | grep -vE ':[A-Za-z0-9._-]+$|@sha256:' ; \
            grep -E '^[[:space:]]*FROM[[:space:]].*:latest' Dockerfile; \
            grep -E '^[[:space:]]*image:[[:space:]]' docker-compose.yml | grep -vE 'image:[[:space:]]*\$\{' | grep -E ':latest|image:[[:space:]]*[^:]+$')
resultado C06 "CIS 4.2" "Imágenes con versión fija (sin :latest)" "$(vacio "$HALLAZGOS")" "$(echo $HALLAZGOS)"

# ---------------------------------------------------------------------------
# C07 - El Dockerfile define HEALTHCHECK
# ---------------------------------------------------------------------------
R=1; grep -qE '^[[:space:]]*HEALTHCHECK' Dockerfile && R=0
resultado C07 "CIS 4.6" "Dockerfile define HEALTHCHECK" "$R" ""

# ---------------------------------------------------------------------------
# C08 - Endurecimiento del runtime en docker-compose
# ---------------------------------------------------------------------------
FALTA=""
grep -qE 'privileged:[[:space:]]*true' docker-compose.yml && FALTA="$FALTA privileged:true"
grep -qE 'read_only:[[:space:]]*true' docker-compose.yml || FALTA="$FALTA sin-read_only"
grep -qE 'no-new-privileges:true' docker-compose.yml || FALTA="$FALTA sin-no-new-privileges"
grep -qE '"3306:3306"|- 3306:3306' docker-compose.yml && FALTA="$FALTA mysql-expuesto"
resultado C08 "CIS 5.x" "Compose: read-only, no-new-privileges, MySQL no expuesto" "$(vacio "$FALTA")" "$FALTA"

# ---------------------------------------------------------------------------
# C09 - Actuator no expone endpoints sensibles (env, heapdump, shutdown, *)
# ---------------------------------------------------------------------------
EXPOSICION=$(grep -E '^management\.endpoints\.web\.exposure\.include' src/main/resources/application.properties | cut -d= -f2)
R=0; echo "$EXPOSICION" | grep -qE '\*|env|heapdump|threaddump|shutdown|beans|configprops|loggers' && R=1
resultado C09 "ASVS V14.3" "Actuator sin endpoints sensibles expuestos" "$R" "include=${EXPOSICION}"

# ---------------------------------------------------------------------------
# C10 - El endpoint de métricas no se publica por el balanceador
# ---------------------------------------------------------------------------
R=1; grep -qE 'location[[:space:]]+/actuator/prometheus' nginx/nginx.conf && grep -qE 'deny[[:space:]]+all' nginx/nginx.conf && R=0
resultado C10 "ASVS V14.3" "Nginx bloquea /actuator/prometheus hacia afuera" "$R" ""

# ---------------------------------------------------------------------------
# C11 - Umbral mínimo de cobertura configurado (>= 70 %)
# ---------------------------------------------------------------------------
MINIMO=$(grep -oE '<minimum>[0-9.]+</minimum>' pom.xml | head -1 | grep -oE '[0-9.]+')
R=1; awk -v m="${MINIMO:-0}" 'BEGIN { exit !(m >= 0.70) }' && R=0
resultado C11 "Calidad" "JaCoCo exige cobertura mínima >= 70 %" "$R" "mínimo=${MINIMO:-no definido}"

# ---------------------------------------------------------------------------
# C12 - Las excepciones de Snyk están justificadas y no vencidas
# ---------------------------------------------------------------------------
HOY=$(date -u +%Y-%m-%d)
FALTA=""
if [ -f .snyk ]; then
  IGNORADAS=$(grep -cE '^[[:space:]]+SNYK-' .snyk)
  CON_RAZON=$(grep -cE '^[[:space:]]+reason:' .snyk)
  CON_FECHA=$(grep -cE '^[[:space:]]+expires:' .snyk)
  [ "$IGNORADAS" -eq "$CON_RAZON" ] || FALTA="$FALTA sin-justificación"
  [ "$IGNORADAS" -eq "$CON_FECHA" ] || FALTA="$FALTA sin-vencimiento"
  for f in $(grep -E '^[[:space:]]+expires:' .snyk | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}'); do
    [ "$f" \< "$HOY" ] && FALTA="$FALTA vencida:$f"
  done
fi
resultado C12 "ISO A.8.8" "Excepciones de Snyk justificadas y vigentes" "$(vacio "$FALTA")" "$FALTA"

# ---------------------------------------------------------------------------
# C13 - Los controles del pipeline no fueron desactivados
# ---------------------------------------------------------------------------
WF=.github/workflows/ci-cd.yml
FALTA=""
grep -q -- '--severity-threshold=high' "$WF" || FALTA="$FALTA snyk-sin-umbral"
grep -qE 'exit-code:[[:space:]]*"?1"?' "$WF" || FALTA="$FALTA trivy-no-bloquea"
grep -qE 'continue-on-error:[[:space:]]*true' "$WF" && FALTA="$FALTA continue-on-error"
grep -qE 'skipTests|maven\.test\.skip' "$WF" && FALTA="$FALTA pruebas-omitidas"
grep -q -- 'sonar.qualitygate.wait=true' "$WF" || FALTA="$FALTA sonar-sin-quality-gate"
grep -q -- 'scripts/pruebas-aceptacion.sh' "$WF" || FALTA="$FALTA sin-pruebas-aceptacion"
resultado C13 "ISO A.8.32" "Pipeline mantiene sus controles bloqueantes" "$(vacio "$FALTA")" "$FALTA"

# ---------------------------------------------------------------------------
# C14 - Monitoreo y documentación versionados (observabilidad como código)
# ---------------------------------------------------------------------------
FALTA=""
for f in README.md .github/dependabot.yml monitoring/prometheus/prometheus.yml \
         monitoring/prometheus/alertas.yml monitoring/grafana/dashboards/usuarios-api.json; do
  [ -f "$f" ] || FALTA="$FALTA $f"
done
resultado C14 "ISO A.8.9" "Monitoreo, alertas, dashboard y docs versionados" "$(vacio "$FALTA")" "$FALTA"

# ---------------------------------------------------------------------------
# Resultado
# ---------------------------------------------------------------------------
TOTAL=$((OK + FALLIDOS))
{
  echo "## Auditoría de cumplimiento"
  echo
  echo "**Resultado:** ${OK}/${TOTAL} controles aprobados"
  echo
  echo "| ID | Norma | Control | Estado | Detalle |"
  echo "|---|---|---|---|---|"
  printf '%s' "$FILAS"
} > "$REPORTE"

[ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat "$REPORTE" >> "$GITHUB_STEP_SUMMARY"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  echo "ok=$OK" >> "$GITHUB_OUTPUT"
  echo "fallidos=$FALLIDOS" >> "$GITHUB_OUTPUT"
fi

echo
echo "Controles aprobados: $OK / $TOTAL  (reporte: $REPORTE)"
if [ "$FALLIDOS" -gt 0 ]; then
  echo "::error::La auditoría de cumplimiento falló en $FALLIDOS control(es). El pipeline se detiene."
  exit 1
fi
