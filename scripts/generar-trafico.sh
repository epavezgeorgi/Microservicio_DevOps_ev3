#!/usr/bin/env bash
# Genera tráfico de prueba contra la API para poblar las métricas y los dashboards.
# Incluye respuestas exitosas y errores controlados (401, 404, 409).
#
# Uso:  bash scripts/generar-trafico.sh [URL_BASE] [REPETICIONES]
#       bash scripts/generar-trafico.sh http://localhost:8080 100
set -u
URL="${1:-http://localhost:8080}"
N="${2:-50}"
JSON="Content-Type: application/json"

pedir() { curl -s -o /dev/null -w '%{http_code}\n' "$@"; }

echo "Generando tráfico contra $URL ($N repeticiones)..."
# Usuario base para logins correctos (409 si ya existía: también es tráfico válido)
pedir -X POST -H "$JSON" -d '{"username":"trafico","nombreReal":"Trafico Demo","email":"trafico@demo.cl","contrasena":"Tr4fico!"}' "$URL/api/usuarios/register" >/dev/null

for i in $(seq 1 "$N"); do
  {
    pedir "$URL/api/status"
    pedir "$URL/api/productos"
    pedir "$URL/api/usuarios"
    pedir "$URL/api/usuarios/username/trafico"
    pedir -X POST -H "$JSON" -d '{"username":"trafico","contrasena":"Tr4fico!"}' "$URL/api/usuarios/login"
    # Errores controlados
    pedir "$URL/api/usuarios/99999$i"                                                          # 404
    pedir -X POST -H "$JSON" -d '{"username":"trafico","contrasena":"incorrecta"}' "$URL/api/usuarios/login"  # 401
    pedir -X POST -H "$JSON" -d '{"username":"trafico","nombreReal":"x","email":"x@x.cl","contrasena":"x"}' "$URL/api/usuarios/register"   # 409
  } | sort | uniq -c | tr '\n' ' ' > /tmp/trafico_ultimo 2>/dev/null || true
  [ $((i % 10)) -eq 0 ] && echo "  $i/$N  códigos: $(cat /tmp/trafico_ultimo 2>/dev/null)"
done
echo "Listo."
