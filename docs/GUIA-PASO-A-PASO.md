# Guía paso a paso · EP3 Observabilidad

Esta guía explica cómo ejecutar todo lo de la EP3 y cómo conseguir cada evidencia. Sigan las fases en orden.

> **En Windows** ejecuten los scripts `.sh` con **Git Bash** (viene con Git for Windows) y usen **Docker Desktop** con contenedores Linux.

---

## Fase 0 · Requisitos

- [ ] Docker Desktop (o Docker Engine) con Docker Compose v2: `docker compose version`
- [ ] Git y GitHub CLI: `gh --version`, luego `gh auth login`
- [ ] El secret `SNYK_TOKEN` ya configurado en GitHub (viene de la EP2)
- [ ] Unos 4 GB de RAM libres para el stack completo

---

## Fase 1 · Subir los cambios al repositorio

1. Partan desde `develop` actualizado y creen una rama:
   ```bash
   git checkout develop && git pull
   git checkout -b feature/ep3-observabilidad
   ```
2. Copien sobre su repositorio los archivos de esta entrega. Todos son nuevos o modificados:
   ```
   pom.xml                                  (dependencia micrometer-registry-prometheus)
   src/main/resources/application.properties (endpoint prometheus, etiquetas, histograma)
   docker-compose.yml                       (servicios de monitoreo)
   nginx/nginx.conf                         (bloquea /actuator/prometheus)
   .env.example  .gitignore  .gitattributes  .dockerignore  README.md
   .github/workflows/ci-cd.yml              (auditoría, métricas, verificación de monitoreo)
   .github/rulesets/proteccion-ramas.json
   monitoring/   scripts/   docs/
   ```
3. Actualicen su `.env` local (agreguen `GRAFANA_PASSWORD`):
   ```bash
   cp .env.example .env   # o agreguen solo la línea GRAFANA_PASSWORD a su .env actual
   ```
4. Commit y push (Conventional Commits):
   ```bash
   git add -A
   git commit -m "feature: observabilidad con Prometheus, Loki y Grafana + auditoría de cumplimiento"
   git push -u origin feature/ep3-observabilidad
   ```
5. Abran un **PR hacia `develop`** y esperen el pipeline en verde (aquí no se despliega). Hagan merge.
6. Abran un **PR de `develop` a `main`** y hagan merge. Esta vez sí corre el **deploy**.

> Si un job falla, revisen su log en *Actions*. Lo más común: el job `compliance` reporta qué control falló y por qué.

---

## Fase 2 · Revisar el despliegue del pipeline (IE2)

En *Actions*, abran el run de `main`:

- [ ] Todos los jobs en verde: **Pruebas unitarias → Auditoría de cumplimiento → Análisis de seguridad → Build → Deploy**.
- [ ] En el **Summary** del run deben aparecer las tablas **Calidad**, **Auditoría de cumplimiento**, **Observabilidad del despliegue** y **Despliegue exitoso** (trazabilidad).
- [ ] En los artefactos: `reportes-pruebas`, `reporte-auditoria`, `logs-despliegue` y `metricas-ci`.

📸 Capturas: `docs/evidencias/ie2-deploy-resumen.png` (tablas del summary) y `ie5-auditoria.png` (tabla 14/14).

---

## Fase 3 · Levantar el entorno en local (IE1)

```bash
docker compose up -d --build
docker compose ps            # todos "running" o "healthy" (la API tarda ~1 min)
bash scripts/generar-trafico.sh http://localhost:8080 200
```

| Qué revisar | URL | Qué deben ver |
|---|---|---|
| Targets de Prometheus | http://localhost:9090/targets | `usuarios-api` con **2 targets UP** (una por réplica), `disponibilidad-http` (2), `disponibilidad-tcp` (1), `pipeline-ci`, `prometheus` |
| Reglas de alerta | http://localhost:9090/alerts | 9 reglas en estado *Inactive* (todo sano) |
| Métricas crudas | http://localhost:9090/graph → `http_server_requests_seconds_count` | Series por réplica, endpoint y código HTTP |
| Bloqueo del endpoint | `curl -i http://localhost:8080/actuator/prometheus` | `403 Forbidden` (no se expone hacia afuera) |

📸 Captura: `ie1-prometheus-targets.png`.

---

## Fase 4 · Dashboard en Grafana (IE3)

1. Abran http://localhost:3000. Usuario `admin`, contraseña la de `GRAFANA_PASSWORD` en su `.env`.
2. El dashboard **"Usuarios API · Observabilidad y CI/CD"** abre como inicio (también está en *Dashboards → EP3 DevOps*).
3. Traigan las métricas del pipeline (cobertura, tiempos de despliegue, auditoría) de los runs de GitHub:
   ```bash
   bash scripts/importar-metricas-ci.sh 10
   ```
   La sección **Pipeline CI/CD** se llena en ~10 segundos.
4. Dejen corriendo el tráfico unos minutos para que los gráficos tengan forma:
   ```bash
   bash scripts/generar-trafico.sh http://localhost:8080 500
   ```

📸 Capturas: `ie3-dashboard-1.png` (resumen + pipeline + recursos) y `ie3-dashboard-2.png` (tráfico, errores, disponibilidad, logs). En Grafana, el atajo `d` + `k` oculta los menús (modo kiosco) para una captura limpia.

---

## Fase 5 · Detectar una anomalía (IE1)

Simulen la caída de una réplica:

```bash
docker stop $(docker compose ps -q api | head -1)
```

- [ ] Prometheus → Targets: una réplica desaparece o queda `DOWN`.
- [ ] Después de ~1 minuto, http://localhost:9090/alerts muestra **`ReplicasInsuficientes` en *Firing***.
- [ ] En Grafana: "Réplicas API activas" en naranjo, la línea de tiempo de disponibilidad en rojo y la alerta en la tabla "Alertas disparadas".
- [ ] El servicio sigue respondiendo por Nginx gracias a la otra réplica: `curl http://localhost:8080/api/status`.

Para recuperarse: `docker compose up -d`.

Opcional, para errores 5xx: `docker compose stop db` → la API empieza a devolver errores, aparecen logs `ERROR` en Loki y se dispara `ComponenteNoDisponible` (MySQL). Luego `docker compose start db`.

📸 Capturas: `ie1-alertas.png` y `ie1-logs-loki.png` (panel "Logs de errores de todo el stack").

---

## Fase 6 · Demostrar que el pipeline se detiene (IE6)

Primero activen la **protección de ramas** (Fase 7) para que el bloqueo del merge también quede en la evidencia. Luego, para cada caso, creen la rama desde `develop`, apliquen la falla, hagan push y abran un **PR hacia `develop`**. **Nunca hagan merge de estas ramas.**

### 6.1 Falla de seguridad (dependencia vulnerable)

```bash
git checkout develop && git checkout -b demo/falla-seguridad
```
En `pom.xml`, dentro de `<dependencies>`:
```xml
<!-- DEMO IE6: Log4Shell (CVE-2021-44228). NO MERGEAR -->
<dependency>
    <groupId>org.apache.logging.log4j</groupId>
    <artifactId>log4j-core</artifactId>
    <version>2.14.1</version>
</dependency>
```
```bash
git commit -am "demo: dependencia vulnerable para evidenciar IE6" && git push -u origin demo/falla-seguridad
```
**Resultado esperado:** `Análisis de seguridad (Snyk)` en rojo (vulnerabilidad crítica); `Build` y `Deploy` *skipped*.

### 6.2 Falla de calidad (prueba que no pasa)

```bash
git checkout develop && git checkout -b demo/falla-calidad
```
Agreguen este método en `src/test/java/com/hackerfinder/backend/usuarios/service/StatusServiceTest.java`:
```java
@org.junit.jupiter.api.Test
void demoFallaDeCalidad() {
    // DEMO IE6: prueba que falla a propósito. NO MERGEAR
    org.junit.jupiter.api.Assertions.assertEquals(200, 500, "Regresión simulada");
}
```
```bash
git commit -am "demo: prueba fallida para evidenciar IE6" && git push -u origin demo/falla-calidad
```
**Resultado esperado:** `Pruebas unitarias` en rojo; `Seguridad`, `Build` y `Deploy` *skipped*.

### 6.3 Falla de cumplimiento (secreto en el código)

```bash
git checkout develop && git checkout -b demo/falla-cumplimiento
echo "app.jwt.secret=MiClaveSuperSecreta2026" >> src/main/resources/application.properties
git commit -am "demo: secreto hardcodeado para evidenciar IE6" && git push -u origin demo/falla-cumplimiento
```
**Resultado esperado:** `Auditoría de cumplimiento` en rojo, con el control **C02** marcado como ❌ en el summary; `Build` y `Deploy` *skipped*.

### 6.4 Issue automático

El job `alerta` crea Issues en push a `develop`/`main` y en ejecuciones manuales (en PR no, para no llenar el repo de Issues). Para la evidencia: *Actions → CI-CD Usuarios API → Run workflow*, elijan la rama `demo/falla-seguridad` y ejecuten. Al fallar se crea un Issue con la etiqueta `pipeline-fallido`.

📸 Capturas por caso: el grafo de jobs del run (rojo + *skipped*) y el PR con **"Merging is blocked"** → `ie6-seguridad.png`, `ie6-calidad.png`, `ie6-cumplimiento.png`, `ie6-issue.png`.

Al terminar, cierren los PR sin mergear (pueden dejar las ramas como evidencia).

---

## Fase 7 · Protección de ramas (IE5)

**Opción A: con GitHub CLI** (aplica el ruleset versionado):
```bash
gh api -X POST repos/{owner}/{repo}/rulesets --input .github/rulesets/proteccion-ramas.json
```
(`{owner}/{repo}` se reemplaza solo si ejecutan el comando dentro del repositorio.)

**Opción B: en la web:** *Settings → Rules → Rulesets → New branch ruleset*:
- Nombre `proteccion-main-develop`, *Enforcement*: **Active**, *Target branches*: `main` y `develop`.
- ✅ Restrict deletions · ✅ Block force pushes
- ✅ Require a pull request before merging → 1 aprobación, descartar aprobaciones antiguas al hacer push, exigir conversaciones resueltas.
- ✅ Require status checks to pass → agreguen **Pruebas unitarias**, **Auditoría de cumplimiento**, **Análisis de seguridad (Snyk)** y **Build y escaneo de imagen** (aparecen después de la primera ejecución del pipeline) y marquen "Require branches to be up to date".

> Los rulesets funcionan gratis en repositorios **públicos**. En uno privado con cuenta gratuita, GitHub no aplica la regla: hagan el repo público para la entrega. Con la aprobación obligatoria, cada PR lo aprueba la otra persona de la pareja. Si alguien trabaja solo, bajen la aprobación a 0.

📸 Captura: `ie5-ruleset.png`.

---

## Fase 8 · Cerrar la entrega

- [ ] Guarden todas las capturas en `docs/evidencias/` con los nombres indicados (la tabla está en `docs/EP3-OBSERVABILIDAD.md`, sección 7).
- [ ] Pongan sus nombres en `README.md` y en `docs/EP3-OBSERVABILIDAD.md`.
- [ ] Commit de las evidencias por la vía normal (feature → develop → main).
- [ ] Suban el **enlace del repositorio** a AVA y envíenlo por correo al docente dentro del plazo.

### Para la presentación (resumen de 1 minuto por indicador)

| IE | Qué mostrar en vivo |
|---|---|
| IE1 | Targets en Prometheus, logs en Grafana, detener una réplica y ver la alerta |
| IE2 | Run de `main` con el deploy y la tabla de observabilidad del summary |
| IE3 | Recorrer el dashboard: pipeline (cobertura, tiempo de despliegue) → recursos → errores |
| IE4 | `docs/EP3-OBSERVABILIDAD.md`, tabla "Cómo apoyan la toma de decisiones técnicas" |
| IE5 | Tabla de 14 controles de la auditoría y el ruleset |
| IE6 | Uno de los PR de demostración bloqueado, con sus jobs *skipped* |

---

## Problemas frecuentes

| Problema | Solución |
|---|---|
| `GRAFANA_PASSWORD` requerido al hacer `docker compose up` | Agreguen la variable a su `.env` |
| En Prometheus la API aparece `DOWN` al iniciar | Es normal durante el primer minuto (Spring Boot arrancando) |
| El dashboard muestra "No data" en Pipeline CI/CD | Ejecuten `bash scripts/importar-metricas-ci.sh` (requiere al menos un deploy exitoso en `main` con la EP3) |
| No aparecen logs en Grafana | Revisen `docker compose logs alloy`. En Windows, Docker Desktop debe usar contenedores **Linux** (es lo normal). Luego `docker compose restart alloy` |
| `bash\r: No such file or directory` | El script quedó con finales de línea de Windows: `git add --renormalize . && git commit -m "fix: finales de línea"` (el `.gitattributes` ya fuerza LF) |
| El job `compliance` falla en C12 | Una excepción de `.snyk` venció: revisen si ya existe un parche o renueven la fecha con justificación |
