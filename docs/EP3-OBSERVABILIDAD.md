# EP3 · Observabilidad y entornos reales en DevOps

**Asignatura:** DOY0101 Ingeniería DevOps · **Microservicio:** Usuarios API (HackerFinder)
**Integrantes:** _Nombre 1_ · _Nombre 2_

Este documento explica cómo se extendió el pipeline CI/CD de la EP2 con **monitoreo, logs, métricas, dashboards y políticas de cumplimiento automatizadas**, y cómo esas herramientas ayudan a tomar decisiones técnicas.

## Índice

0. [Resumen: qué se pide y dónde está](#0-resumen-qué-se-pide-y-dónde-está)
1. [Monitoreo y logging (IE1)](#1-monitoreo-y-logging-ie1)
2. [Despliegue orquestado (IE2)](#2-despliegue-orquestado-ie2)
3. [Dashboard de métricas clave (IE3)](#3-dashboard-de-métricas-clave-ie3)
4. [Integración en el pipeline y toma de decisiones (IE4)](#4-integración-en-el-pipeline-y-toma-de-decisiones-ie4)
5. [Políticas de cumplimiento y auditoría (IE5)](#5-políticas-de-cumplimiento-y-auditoría-ie5)
6. [El pipeline se detiene ante fallas críticas (IE6)](#6-el-pipeline-se-detiene-ante-fallas-críticas-ie6)
7. [Evidencias](#7-evidencias)

---

## 0. Resumen: qué se pide y dónde está

| Indicador | Qué se implementó | Archivos |
|---|---|---|
| **IE1** Monitoreo | Prometheus (métricas de cada réplica, alertas), Blackbox Exporter (disponibilidad), Loki + Grafana Alloy (logs de todos los contenedores) | `monitoring/prometheus/`, `monitoring/blackbox/`, `monitoring/loki/`, `monitoring/alloy/` |
| **IE2** Despliegue orquestado | Stack completo (app + monitoreo) desplegado automáticamente por el pipeline con Docker Compose, simulando un clúster Kubernetes | `docker-compose.yml`, job `deploy` |
| **IE3** Dashboard | Dashboard de Grafana versionado: tiempo de despliegue, cobertura, CPU/memoria, errores, disponibilidad, logs | `monitoring/grafana/dashboards/usuarios-api.json` |
| **IE4** Documentación | Este documento + guía de ejecución | `docs/` |
| **IE5** Cumplimiento | Snyk (SCA + SAST), Trivy, JaCoCo, script de auditoría con 14 controles, branch protection (ruleset), Dependabot | `scripts/auditoria.sh`, `.github/rulesets/`, `.snyk` |
| **IE6** Detención del pipeline | 9 controles bloqueantes; demostración con 3 fallas provocadas | job `compliance`, `security`, `build`, `deploy` |

### Decisiones de diseño

- **Prometheus en lugar de AWS CloudWatch:** es open source, corre en el mismo entorno que la aplicación, no depende de una cuenta de nube y es el estándar en Kubernetes. La pauta lo permite ("Prometheus, AWS CloudWatch o similar").
- **Docker Compose en lugar de un clúster Kubernetes en la nube:** se simula el orquestador sin costo y de forma reproducible en cada ejecución del pipeline. La [sección 2](#2-despliegue-orquestado-ie2) muestra la equivalencia con Kubernetes.
- **Snyk en lugar de SonarQube:** Snyk ya estaba integrado desde la EP2 y cubre el análisis estático de código (SAST, *Snyk Code*) y el análisis de dependencias (SCA). La pauta nombra SonarQube como ejemplo ("herramientas como…"). Los aspectos de **calidad** que cubriría SonarQube se controlan con JaCoCo (cobertura mínima) y con el script de auditoría.
- **Monitoreo como código:** toda la configuración (scraping, alertas, dashboard, datasources) está versionada en el repositorio y se valida en el pipeline, así que cualquier cambio queda trazado y revisado por PR.

---

## 1. Monitoreo y logging (IE1)

### Arquitectura

```mermaid
flowchart LR
  U[Usuario / smoke tests] -->|HTTP :8080| N[Nginx<br/>balanceador]
  N --> A1[API réplica 1]
  N --> A2[API réplica 2]
  A1 & A2 --> DB[(MySQL)]

  subgraph Observabilidad
    P[Prometheus<br/>métricas + alertas]
    BB[Blackbox Exporter<br/>disponibilidad]
    PG[Pushgateway<br/>métricas del pipeline]
    AL[Grafana Alloy<br/>recolector de logs]
    L[Loki<br/>logs]
    G[Grafana<br/>dashboard]
  end

  P -->|/actuator/prometheus<br/>cada 10 s| A1 & A2
  P --> BB
  BB -->|HTTP| N
  BB -->|TCP 3306| DB
  CI[GitHub Actions<br/>job deploy] -->|cobertura, tiempos,<br/>auditoría| PG
  P --> PG
  AL -->|docker.sock| A1 & A2 & N & DB
  AL --> L
  G --> P & L
```

### Qué se observa y cómo

| Necesidad (pauta) | Fuente | Métricas o consultas principales |
|---|---|---|
| **Métricas de uso** | Micrometer → `/actuator/prometheus` de **cada réplica** | `http_server_requests_seconds_count` (peticiones por endpoint y código), `process_cpu_usage`, `jvm_memory_used_bytes`, `jvm_threads_live_threads`, `hikaricp_connections_active` |
| **Errores** | Micrometer + Loki | Respuestas 4xx/5xx por endpoint, `logback_events_total{level="error"}`, líneas `ERROR` en Loki |
| **Disponibilidad** | Prometheus + Blackbox Exporter | `up{job="usuarios-api"}` por réplica, `probe_success` a Nginx (`/actuator/health`, `/api/status`) y TCP a MySQL |
| **Logs** | Grafana Alloy → Loki | Logs de **todos** los contenedores, etiquetados por `service`, `container`, `level` y `revision` (SHA del commit) |

**Detalles importantes**

- **Cada réplica se monitorea por separado.** Prometheus usa `dns_sd_configs` sobre el nombre `api`, que en Docker Compose resuelve a todas las réplicas. Si se escala a 3 réplicas, la tercera aparece sola, igual que con un `ServiceMonitor` en Kubernetes.
- **Trazabilidad commit → métrica → log:** la API recibe `APP_VERSION` (SHA corto del commit) y la agrega como etiqueta `version` a todas sus métricas y al patrón de los logs. Así, en Grafana se ve qué versión está corriendo y a qué commit pertenece un error.
- **Seguridad del endpoint de métricas:** `/actuator/prometheus` solo se lee por la red interna; Nginx responde `403` si se pide desde afuera. Los puertos de Prometheus, Grafana, Loki y Pushgateway se publican solo en `127.0.0.1`.
- Spring Boot genera un **histograma** de tiempos de respuesta (`percentiles-histogram`), lo que permite calcular la latencia p95 en Prometheus.

### Reglas de alerta (detección de anomalías)

Definidas en `monitoring/prometheus/alertas.yml`. Tienen **pruebas unitarias** (`monitoring/prometheus/tests/alertas_test.yml`) que el pipeline ejecuta con `promtool`.

| Alerta | Condición | Severidad | Qué indica |
|---|---|---|---|
| `UsuariosApiCaida` | Ninguna réplica responde por 30 s | crítica | Servicio caído |
| `ReplicasInsuficientes` | Menos de 2 réplicas sanas por 1 min | advertencia | Se perdió la redundancia |
| `ComponenteNoDisponible` | Una sonda (Nginx o MySQL) falla por 1 min | crítica | Falla del balanceador o de la base de datos |
| `TasaErrores5xxAlta` | Más del 5 % de peticiones con 5xx por 2 min | crítica | Error en la aplicación |
| `LatenciaP95Alta` | p95 mayor a 1 s por 5 min | advertencia | Degradación del rendimiento |
| `ErroresEnLogs` | Más de 5 logs `ERROR` en 5 min en una réplica | advertencia | Excepciones repetidas |
| `CpuAlta` | CPU del proceso sobre 80 % por 5 min | advertencia | Falta de capacidad |
| `MemoriaHeapAlta` | Heap sobre 90 % por 5 min | advertencia | Posible fuga de memoria |
| `CoberturaBajoMinimo` | Cobertura del último despliegue bajo 70 % | advertencia | Baja la calidad del código |

---

## 2. Despliegue orquestado (IE2)

El job `deploy` del pipeline despliega **automáticamente** (solo desde `main`) toda la plataforma con la imagen exacta del commit: aplicación + base de datos + balanceador + stack de observabilidad. No hay pasos manuales.

### Docker Compose como simulación de Kubernetes

| Concepto en Kubernetes | Cómo se simula en este proyecto |
|---|---|
| `Deployment` con `replicas: 2` | `deploy.replicas: 2` en el servicio `api` |
| `Service` (DNS interno y balanceo) | Nombre DNS `api` de Compose + Nginx como balanceador |
| `Ingress` | Nginx publicado en el puerto 8080 |
| `livenessProbe` / `readinessProbe` | `HEALTHCHECK` del Dockerfile y `healthcheck` del Compose con `/actuator/health/liveness` y `/readiness` |
| `resources.limits` | `deploy.resources.limits` (1 CPU, 512 MB) |
| `securityContext` (no root, solo lectura) | `USER app`, `read_only: true`, `no-new-privileges` |
| `Secret` | Variables de entorno generadas al azar en el pipeline (enmascaradas) o desde `.env` en local |
| `ConfigMap` | Configuración de monitoreo montada como volumen de solo lectura (`./monitoring/...:ro`) |
| `PersistentVolumeClaim` | Volúmenes `db_data`, `prometheus_data`, `loki_data`, `grafana_data` |
| `ServiceMonitor` (Prometheus Operator) | `dns_sd_configs` que descubre las réplicas |
| `DaemonSet` de logs (Promtail/Alloy) | Contenedor Alloy leyendo los logs desde `docker.sock` |

### Configuración que habilita monitoreo, trazabilidad y observabilidad

1. Se generan contraseñas efímeras y se fijan `IMAGE` (imagen del commit en GHCR) y `APP_VERSION` (SHA corto).
2. `docker compose up --wait` levanta todo y espera que cada servicio esté sano. Se mide el **tiempo de despliegue**.
3. Smoke tests funcionales (health, status, registro, login).
4. `scripts/generar-trafico.sh` genera tráfico real con éxitos y errores controlados (401, 404, 409).
5. **`scripts/verificar-monitoreo.sh` (bloqueante):** comprueba que Prometheus lee las 2 réplicas, que las sondas de Nginx y MySQL responden, que hay métricas HTTP y que Loki recibió logs. Si el despliegue no es observable, **el pipeline falla**.
6. `scripts/publicar-metricas-ci.sh` envía al Pushgateway las métricas del pipeline y se confirma que Prometheus las recolectó.
7. Se publican en el resumen del run una **tabla de observabilidad** (réplicas, disponibilidad, peticiones, errores, p95, CPU, heap, logs, alertas) y una **tabla de trazabilidad** (commit, rama, autor, imagen, tiempo de despliegue). Además se guardan como artefactos los logs del despliegue (`logs-despliegue`) y las métricas (`metricas-ci`).

---

## 3. Dashboard de métricas clave (IE3)

Grafana carga automáticamente las fuentes de datos (Prometheus y Loki) y el dashboard **"Usuarios API · Observabilidad y CI/CD"** desde el repositorio (`monitoring/grafana/`). No hay que configurar nada a mano.

| Sección | Paneles | Métrica clave de la pauta |
|---|---|---|
| **Resumen del servicio** | Réplicas activas, disponibilidad de la última hora, peticiones por segundo, % de errores 5xx, alertas activas, versión (commit) desplegada | Errores, disponibilidad |
| **Pipeline CI/CD** | Cobertura de pruebas (con umbral de 70 %), **tiempo de despliegue**, duración total del pipeline, pruebas ejecutadas y fallidas, controles de auditoría fallidos, último despliegue, historial por ejecución | **Tiempo de despliegue, cobertura de pruebas** |
| **Uso de recursos** | CPU por réplica, heap de la JVM, hilos, conexiones a la base de datos | **Uso de CPU/memoria** |
| **Tráfico, latencia y errores** | Peticiones por código HTTP, latencia p95 por endpoint, errores 4xx/5xx por endpoint, logs ERROR/WARN por minuto | **Errores registrados** |
| **Disponibilidad** | Línea de tiempo del estado de cada sonda y réplica, tiempo de respuesta de las sondas, tabla de alertas disparadas | Disponibilidad |
| **Logs (Loki)** | Errores por contenedor, logs de la API con filtro de texto, logs de errores de todo el stack | Logs |

Además, cada despliegue aparece como **anotación** (línea vertical) en los gráficos, para ver si un cambio de versión coincide con un aumento de errores o de latencia.

### Cómo llegan las métricas del pipeline al dashboard

```mermaid
sequenceDiagram
  participant T as Job test
  participant C as Job compliance
  participant D as Job deploy
  participant PG as Pushgateway
  participant P as Prometheus
  participant G as Grafana
  T->>D: cobertura, pruebas, inicio del pipeline (outputs)
  C->>D: controles OK / fallidos (outputs)
  D->>D: mide el tiempo de despliegue
  D->>PG: ci-metrics.prom (run_id, commit, rama)
  P->>PG: scrape cada 10 s
  G->>P: consultas PromQL
  D-->>D: guarda ci-metrics.prom como artefacto "metricas-ci"
```

El runner de GitHub es efímero, así que cada ejecución guarda sus métricas como artefacto. `scripts/importar-metricas-ci.sh` descarga las de los últimos despliegues y las carga en el Grafana local para ver el **historial** (tiempos y cobertura por ejecución).

---

## 4. Integración en el pipeline y toma de decisiones (IE4)

### Dónde entra cada herramienta

| Etapa | Herramienta | Qué hace | Si falla |
|---|---|---|---|
| `test` | JUnit 5, Mockito, JaCoCo | Pruebas y cobertura mínima de 70 %; publica cobertura y conteo de pruebas | Se detiene el pipeline |
| `compliance` | `scripts/auditoria.sh`, `promtool`, `jq`, `docker compose config` | 14 controles de cumplimiento; valida configuración de Prometheus, pruebas de alertas, dashboard y Compose | Se detiene el pipeline |
| `security` | Snyk Open Source (SCA) y Snyk Code (SAST) | Vulnerabilidades en dependencias y en el código | Se detiene con severidad alta o crítica |
| `build` | Docker, Trivy, GHCR | Construye y escanea la imagen; la publica etiquetada con el SHA | Se detiene con CRITICAL/HIGH |
| `deploy` | Docker Compose, Prometheus, Loki, Alloy, Grafana, Blackbox, Pushgateway | Despliegue, smoke tests, verificación de monitoreo, métricas del pipeline | Se marca fallido y se crea un Issue |
| `alerta` | GitHub Issues | Abre un Issue con rama, commit, autor y enlace al run | — |
| Ramas | Ruleset de GitHub | Exige PR aprobado y checks en verde para `main` y `develop` | No se puede hacer merge |

### Cómo apoyan la toma de decisiones técnicas

| Señal | Umbral | Decisión que permite tomar |
|---|---|---|
| Cobertura de pruebas | < 70 % bloquea; tendencia a la baja en el dashboard | Exigir pruebas antes de aceptar un PR; planificar deuda técnica si la cobertura baja entre ejecuciones |
| Vulnerabilidades (Snyk / Trivy) | Alta o crítica bloquea | Actualizar la dependencia o la imagen base; si no hay parche, documentar la excepción en `.snyk` con justificación y **fecha de vencimiento** (la auditoría falla si vence) |
| Tiempo de despliegue | > 3 min advertencia, > 5 min crítico (colores del panel) | Optimizar imágenes o caché si el despliegue se vuelve lento; comparar el historial por ejecución |
| Errores 5xx y logs ERROR | > 5 % de 5xx por 2 min (alerta crítica) | Decidir un rollback a la versión anterior (identificada por la etiqueta `version`/commit) y revisar los logs filtrados en Loki |
| Latencia p95 | > 1 s por 5 min | Detectar endpoints lentos (panel por URI) y optimizar consultas a la base de datos |
| CPU / heap por réplica | > 80 % CPU o > 90 % heap por 5 min | Escalar réplicas o ajustar los límites de memoria (`MaxRAMPercentage`, `limits`) |
| Réplicas sanas / disponibilidad | < 2 réplicas o sonda caída | Reiniciar o escalar; revisar la causa con los logs de ese contenedor |
| Controles de auditoría | Cualquier control fallido bloquea | Corregir la configuración insegura antes de que llegue a producción |

**Mejora continua:** cada despliegue deja métricas comparables (cobertura, tiempos, auditoría) asociadas a su commit. Al ver el historial se puede saber si la calidad mejora o empeora con el tiempo y qué cambio la afectó.

---

## 5. Políticas de cumplimiento y auditoría (IE5)

### Capas de cumplimiento

| Política | Herramienta | Automatización |
|---|---|---|
| Sin vulnerabilidades altas/críticas en dependencias | Snyk Open Source (`--severity-threshold=high`) | Cada push/PR |
| Sin vulnerabilidades altas/críticas en el código | Snyk Code (SAST) | Cada push/PR |
| Imagen sin vulnerabilidades CRITICAL/HIGH | Trivy (`exit-code: 1`) | Cada push/PR |
| Calidad mínima | JaCoCo (cobertura de líneas ≥ 70 %) y pruebas en verde | Cada push/PR |
| Excepciones de seguridad justificadas y con vencimiento | Política `.snyk` + control C12 de la auditoría | Cada push/PR |
| Configuración segura y trazabilidad | `scripts/auditoria.sh` (14 controles) | Cada push/PR |
| Revisión obligatoria y checks requeridos | Ruleset de GitHub (`.github/rulesets/proteccion-ramas.json`) | Cada PR a `main`/`develop` |
| Dependencias actualizadas | Dependabot (Maven, Docker, Actions) | Semanal |

### Script de auditoría (`scripts/auditoria.sh`)

Cada control está vinculado a una norma del sector: **OWASP ASVS 4.0**, **CIS Docker Benchmark** e **ISO/IEC 27001:2022** (anexo A).

| ID | Norma | Control |
|---|---|---|
| C01 | OWASP ASVS V6 | No hay claves privadas ni tokens (AWS, GitHub, Slack, Stripe) en archivos versionados |
| C02 | OWASP ASVS V2.10 | Las credenciales de la aplicación se inyectan por variables de entorno |
| C03 | ISO 27001 A.8.28 | No hay contraseñas escritas en el código Java de producción |
| C04 | OWASP ASVS V6.4 | El archivo `.env` no está versionado |
| C05 | CIS Docker 4.1 | El contenedor corre con un usuario sin privilegios |
| C06 | CIS Docker 4.2 | Imágenes con versión fija (sin `:latest`) |
| C07 | CIS Docker 4.6 | El Dockerfile define `HEALTHCHECK` |
| C08 | CIS Docker 5.x | Compose: solo lectura, `no-new-privileges`, sin `privileged`, MySQL no expuesto |
| C09 | OWASP ASVS V14.3 | Actuator no expone endpoints sensibles (`env`, `heapdump`, `shutdown`, `*`) |
| C10 | OWASP ASVS V14.3 | Nginx bloquea `/actuator/prometheus` hacia afuera |
| C11 | Calidad | JaCoCo exige cobertura mínima ≥ 70 % |
| C12 | ISO 27001 A.8.8 | Las excepciones de Snyk tienen justificación y no están vencidas |
| C13 | ISO 27001 A.8.32 | Nadie desactivó los controles del pipeline (umbral de Snyk, Trivy bloqueante, sin `continue-on-error`, sin `skipTests`) |
| C14 | ISO 27001 A.8.9 | Monitoreo, alertas, dashboard y documentación versionados |

El resultado queda como tabla en el resumen del run y como artefacto `reporte-auditoria` (evidencia auditable de cada ejecución).

### Branch protection

El ruleset versionado se aplica a `main` y `develop` y exige:
- Cambios solo por Pull Request, con **1 aprobación** y conversaciones resueltas.
- Checks obligatorios en verde: **Pruebas unitarias**, **Auditoría de cumplimiento**, **Análisis de seguridad (Snyk)**, **Build y escaneo de imagen**, con la rama actualizada.
- Sin force-push ni eliminación de la rama.

---

## 6. El pipeline se detiene ante fallas críticas (IE6)

### Controles bloqueantes

| # | Falla crítica | Dónde se detecta | Efecto |
|---|---|---|---|
| 1 | Prueba unitaria fallida | `test` | No se ejecutan `security`, `build` ni `deploy` |
| 2 | Cobertura bajo 70 % | `test` (JaCoCo) | Ídem |
| 3 | Secreto o configuración insegura | `compliance` | No se ejecutan `build` ni `deploy` |
| 4 | Configuración de monitoreo inválida o alerta que no funciona | `compliance` (promtool) | Ídem |
| 5 | Dependencia vulnerable (alta/crítica) | `security` (Snyk SCA) | No se ejecutan `build` ni `deploy` |
| 6 | Vulnerabilidad en el código | `security` (Snyk Code) | Ídem |
| 7 | Imagen con CVE CRITICAL/HIGH | `build` (Trivy) | La imagen no se publica ni se despliega |
| 8 | Smoke test fallido | `deploy` | Run en rojo + Issue |
| 9 | Despliegue no observable | `deploy` (`verificar-monitoreo.sh`) | Run en rojo + Issue |

Además, el **ruleset** impide hacer merge a `main` mientras algún check esté en rojo, y el job `alerta` abre un **Issue** automático cuando falla un push o una ejecución manual. Así el entorno productivo (`main` → `deploy`) queda protegido.

### Demostración

Se crearon tres ramas de demostración, cada una con una falla provocada, y se abrió un PR hacia `develop`:

| Rama | Falla introducida | Job que la detiene | Evidencia |
|---|---|---|---|
| `demo/falla-seguridad` | Dependencia `log4j-core 2.14.1` (Log4Shell, CVE-2021-44228) | `Análisis de seguridad (Snyk)` | `docs/evidencias/ie6-seguridad.png` |
| `demo/falla-calidad` | Prueba que no se cumple | `Pruebas unitarias` | `docs/evidencias/ie6-calidad.png` |
| `demo/falla-cumplimiento` | Secreto escrito en `application.properties` | `Auditoría de cumplimiento` (control C02) | `docs/evidencias/ie6-cumplimiento.png` |

En los tres casos los jobs siguientes aparecen como *skipped*, el PR muestra "Merging is blocked" y no se despliega nada. Los pasos exactos están en la [guía](GUIA-PASO-A-PASO.md#fase-6--demostrar-que-el-pipeline-se-detiene-ie6).

---

## 7. Evidencias

Capturas en `docs/evidencias/`:

| Archivo | Muestra |
|---|---|
| `ie1-prometheus-targets.png` | Prometheus → Status → Targets: 2 réplicas, sondas y pushgateway en `UP` |
| `ie1-alertas.png` | Prometheus → Alerts con `ReplicasInsuficientes` disparada al detener una réplica |
| `ie1-logs-loki.png` | Panel de logs en Grafana |
| `ie2-deploy-resumen.png` | Resumen del job deploy: tabla de observabilidad y de trazabilidad |
| `ie3-dashboard-1.png`, `ie3-dashboard-2.png` | Dashboard completo con datos |
| `ie5-auditoria.png` | Resumen del job de auditoría (14/14) |
| `ie5-ruleset.png` | Ruleset activo en Settings → Rules |
| `ie6-seguridad.png`, `ie6-calidad.png`, `ie6-cumplimiento.png` | Pipelines detenidos y PR bloqueado |
| `ie6-issue.png` | Issue creado automáticamente por el job `alerta` |
