#!/usr/bin/env bash
# =============================================================================
# Pruebas de aceptación (EFT - IE13)
#
# Prueba los casos de uso de la API "desde afuera", por HTTP y a través del
# balanceador Nginx, con la aplicación completa levantada (MySQL + 2 réplicas).
# Si un caso falla, el script termina con código 1 y el pipeline NO despliega.
#
# Uso:  bash scripts/pruebas-aceptacion.sh [URL_BASE]
#       bash scripts/pruebas-aceptacion.sh http://localhost:8080
# Requiere: curl y jq
# Salida: tabla en consola, reporte en aceptacion-reporte.md y, en GitHub
#         Actions, el resumen del job.
# =============================================================================
set -u

URL="${1:-http://localhost:8080}"
REPORTE="${REPORTE:-aceptacion-reporte.md}"
JSON="Content-Type: application/json"
SUFIJO="$(date +%s)$RANDOM"          # datos únicos en cada ejecución
USUARIO="acept_${SUFIJO}"
OK=0
FALLIDOS=0
FILAS=""
CUERPO=/tmp/aceptacion_cuerpo.json

resultado() {   # $1 = id, $2 = descripción, $3 = 0 (ok) / 1 (falla), $4 = detalle
  local estado
  if [ "$3" -eq 0 ]; then estado="✅ OK"; OK=$((OK + 1)); else estado="❌ FALLA"; FALLIDOS=$((FALLIDOS + 1)); fi
  printf '%-4s %-7s %-60s %s\n' "$1" "${estado#* }" "$2" "$4"
  FILAS="${FILAS}| $1 | $2 | ${estado} | ${4:-} |"$'\n'
}

# pedir METODO RUTA [BODY]  -> imprime el código HTTP y deja el cuerpo en $CUERPO
pedir() {
  if [ -n "${3:-}" ]; then
    curl -s -o "$CUERPO" -w '%{http_code}' -X "$1" -H "$JSON" -d "$3" "$URL$2"
  else
    curl -s -o "$CUERPO" -w '%{http_code}' -X "$1" "$URL$2"
  fi
}

# caso ID DESCRIPCION CODIGO_ESPERADO METODO RUTA [BODY]
caso() {
  local codigo
  codigo=$(pedir "$4" "$5" "${6:-}")
  if [ "$codigo" = "$3" ]; then resultado "$1" "$2" 0 "HTTP $codigo"; else resultado "$1" "$2" 1 "esperado $3, recibido $codigo"; fi
}

campo() { jq -r "$1 // empty" "$CUERPO" 2>/dev/null; }

echo "== Pruebas de aceptación contra $URL =="

# --- Disponibilidad -----------------------------------------------------------
caso A01 "Health check de la aplicación" 200 GET /actuator/health
caso A02 "Estado del sistema con BD conectada" 200 GET /api/status
R=1; [ "$(campo .estado)" = "OPERATIVO" ] && R=0
resultado A03 "El estado informado es OPERATIVO" "$R" "estado=$(campo .estado)"

# --- Usuarios -----------------------------------------------------------------
caso A04 "Registrar usuario nuevo" 201 POST /api/usuarios/register \
  "{\"username\":\"$USUARIO\",\"nombreReal\":\"Prueba Aceptacion\",\"email\":\"$USUARIO@test.cl\",\"contrasena\":\"Acept4cion!\"}"
R=1; jq -e 'has("contrasena") | not' "$CUERPO" >/dev/null 2>&1 && R=0
resultado A05 "La respuesta no expone la contraseña" "$R" ""
caso A06 "Registrar usuario duplicado es rechazado" 409 POST /api/usuarios/register \
  "{\"username\":\"$USUARIO\",\"nombreReal\":\"x\",\"email\":\"x@test.cl\",\"contrasena\":\"x\"}"
caso A07 "Login con credenciales correctas" 200 POST /api/usuarios/login \
  "{\"username\":\"$USUARIO\",\"contrasena\":\"Acept4cion!\"}"
caso A08 "Login con contraseña incorrecta es rechazado" 401 POST /api/usuarios/login \
  "{\"username\":\"$USUARIO\",\"contrasena\":\"incorrecta\"}"

# --- Productos y actualización de stock (feature v1.1.0) -----------------------
caso A09 "Crear producto" 201 POST /api/productos \
  "{\"nombre\":\"Producto $SUFIJO\",\"precio\":9990.0,\"stock\":10,\"categoria\":\"Aceptacion\",\"descripcion\":\"Creado por pruebas de aceptación\"}"
ID=$(campo .idProducto)
caso A10 "Actualizar stock (PATCH)" 200 PATCH "/api/productos/${ID:-0}/stock" '{"stock":25}'
R=1; [ "$(campo .stock)" = "25" ] && R=0
resultado A11 "El stock queda actualizado en 25" "$R" "stock=$(campo .stock)"
caso A12 "Stock negativo es rechazado" 400 PATCH "/api/productos/${ID:-0}/stock" '{"stock":-1}'
caso A13 "Actualizar stock de producto inexistente" 404 PATCH /api/productos/999999999/stock '{"stock":5}'

# --- Seguridad del balanceador -------------------------------------------------
caso A14 "Nginx bloquea /actuator/prometheus hacia afuera" 403 GET /actuator/prometheus

# --- Resultado -----------------------------------------------------------------
TOTAL=$((OK + FALLIDOS))
{
  echo "## Pruebas de aceptación"
  echo
  echo "**Resultado:** ${OK}/${TOTAL} casos aprobados (URL: ${URL})"
  echo
  echo "| ID | Caso | Estado | Detalle |"
  echo "|---|---|---|---|"
  printf '%s' "$FILAS"
} > "$REPORTE"
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat "$REPORTE" >> "$GITHUB_STEP_SUMMARY"

echo
echo "Casos aprobados: $OK / $TOTAL  (reporte: $REPORTE)"
if [ "$FALLIDOS" -gt 0 ]; then
  echo "::error::Fallaron $FALLIDOS prueba(s) de aceptación. No se despliega a producción."
  exit 1
fi
