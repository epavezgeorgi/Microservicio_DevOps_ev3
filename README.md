# Usuarios DevOps: ciclo de vida automatizado de un microservicio (EFT · DOY0101 Ingeniería DevOps)

Microservicio de gestión de **Usuarios, Productos y Tarjetas** (HackerFinder), desarrollado en **Java 21** con **Spring Boot 4** y **Maven**. Su ciclo de vida completo está automatizado con prácticas DevOps: GitFlow con trazabilidad, pipeline CI/CD en **GitHub Actions**, contenedores Docker, análisis de calidad y seguridad (**SonarQube, Snyk, Trivy, Dependabot**), pruebas automatizadas (unitarias y de aceptación), despliegue continuo en un entorno de producción simulado, orquestación con **Docker Compose** y observabilidad con **Prometheus, Grafana y Loki**.

**Integrantes:** Eduardo Pavez 

**Versión en producción:** ver [Releases / Tags](https://github.com/epavezgeorgi/Microservicio_DevOps_ev3/tags)

---

## Índice

1. [Mapa de requisitos de la evaluación](#1-mapa-de-requisitos-de-la-evaluación)
2. [Endpoints](#2-endpoints)
3. [Ejecución en local y guía de verificación](#3-ejecución-en-local-y-guía-de-verificación)
4. [Estructura del repositorio](#4-estructura-del-repositorio)
5. [Estrategia de ramificación y control de versiones](#5-estrategia-de-ramificación-y-control-de-versiones)
6. [Flujo demostrado: feature, hotfix y releases](#6-flujo-demostrado-feature-hotfix-y-releases)
7. [Pipeline CI/CD](#7-pipeline-cicd)
8. [Configuración requerida en GitHub y servicios externos](#8-configuración-requerida-en-github-y-servicios-externos)
9. [Contenedores y orquestación](#9-contenedores-y-orquestación)
10. [Redes y métricas entre servicios (Istio)](#10-redes-y-métricas-entre-servicios-istio)
11. [Monitoreo, logging y métricas](#11-monitoreo-logging-y-métricas)
12. [Seguridad, cumplimiento y auditoría](#12-seguridad-cumplimiento-y-auditoría)
13. [Trazabilidad del commit a producción](#13-trazabilidad-del-commit-a-producción)
14. [Declaración de uso de Inteligencia Artificial](#14-declaración-de-uso-de-inteligencia-artificial)
15. [Conclusiones y reflexiones individuales](#15-conclusiones-y-reflexiones-individuales)

---

## 1. Mapa de requisitos de la evaluación

| Requisito del encargo | Implementación | Dónde verlo |
|---|---|---|
| Esquema de ramas `main` + `feature/*` + `hotfix/*` (IE1, IE2) | GitFlow con `main`, `develop`, `feature/*`, `hotfix/*` | [Sección 5](#5-estrategia-de-ramificación-y-control-de-versiones), pestaña *Branches* |
| Nueva característica y hotfix mediante Pull Requests (IE3) | Feature PATCH de stock, 2 hotfixes y releases con tags SemVer | [Sección 6](#6-flujo-demostrado-feature-hotfix-y-releases), pestaña *Pull requests* |
| Documentación de cada rama y convenciones (IE5) | Propósito de cada rama, naming, commits, PRs y versionado | [Sección 5](#5-estrategia-de-ramificación-y-control-de-versiones) |
| Dockerfile (IE2) | Multi-stage, usuario no root, healthcheck, parches de seguridad | `Dockerfile` |
| GitHub Actions: build de imagen, pruebas dentro del contenedor, publicación en Docker Hub si pasan (IE4, IE6, IE7) | Job de pruebas en contenedor `maven:3.9-eclipse-temurin-21`; imagen publicada en Docker Hub y GHCR | `.github/workflows/ci-cd.yml` |
| Se dispara en push a `develop` y en PR a `main` (IE9) | `on: push [develop, main]` y `pull_request [develop, main]` | Pestaña *Actions* |
| SonarQube en cada PR a `main` (IE8) | SonarCloud con Quality Gate bloqueante y cobertura JaCoCo | Job *Análisis de calidad (SonarQube)* |
| Dependencias y escaneo de secretos con Snyk, Dependabot y SonarQube (IE8) | Snyk SCA + SAST, Dependabot, Sonar, Trivy (vulnerabilidades y secretos en la imagen), GitHub Secret Scanning, control C01 de la auditoría | [Sección 12](#12-seguridad-cumplimiento-y-auditoría) |
| Interrumpir el despliegue ante problemas críticos (IE9) | Cada etapa es bloqueante (`needs`): pruebas, cobertura, Snyk, Sonar, Trivy, auditoría y aceptación | [Sección 7](#7-pipeline-cicd) |
| Despliegue continuo en producción simulada con orquestación (IE10) | Docker Compose: MySQL + 2 réplicas + Nginx + stack de monitoreo, desplegado desde `main` | [Sección 9](#9-contenedores-y-orquestación) |
| Redes y métricas de servicios (IE12) | Nginx (balanceo y control de acceso) + Prometheus/Blackbox (métricas entre servicios) en lugar de Istio | [Sección 10](#10-redes-y-métricas-entre-servicios-istio) |
| Análisis de métricas (IE11, IE12) | Prometheus + Grafana + Loki + alertas, en lugar de AWS CloudWatch | [Sección 11](#11-monitoreo-logging-y-métricas) |
| Pruebas de aceptación antes de producción (IE13) | `scripts/pruebas-aceptacion.sh`: 14 casos por HTTP; el deploy depende de ellas | Job *Pruebas de aceptación* |
| Revisiones y aprobaciones para desplegar (IE13) | Ruleset de ramas (PR + checks obligatorios) y environment `produccion-simulada` con aprobación manual | [Sección 8](#8-configuración-requerida-en-github-y-servicios-externos) |

---

## 2. Endpoints

| Método | Endpoint | Descripción |
|---|---|---|
| POST | `/api/usuarios/register` | Registra un usuario (contraseña guardada con hash BCrypt, nunca se devuelve) |
| POST | `/api/usuarios/login` | Inicio de sesión |
| GET | `/api/usuarios`, `/api/usuarios/{id}`, `/api/usuarios/username/{username}` | Consultas de usuarios |
| POST / GET | `/api/productos`, `/api/productos/{id}`, `/api/productos/categoria/{categoria}` | Productos |
| PATCH | `/api/productos/{id}/stock` | Actualiza solo el stock de un producto. Body `{"stock": 25}` (400 si es negativo, 404 si no existe) — *v1.1.0* |
| GET | `/api/status` | Estado de la aplicación y de la base de datos. Responde **503** si la base de datos no está disponible — *v1.0.2* |
| GET | `/actuator/health` (`/liveness`, `/readiness`) | Health checks usados por Docker y por el orquestador |
| GET | `/actuator/prometheus` | Métricas para Prometheus (solo red interna; Nginx lo bloquea hacia afuera) |

---

## 3. Ejecución en local y guía de verificación

Requisito: Docker Desktop. En Windows, ejecutar los `.sh` con **Git Bash**.

```bash
git clone https://github.com/epavezgeorgi/Microservicio_DevOps_ev3.git
cd Microservicio_DevOps_ev3
cp .env.example .env                 # definir contraseñas (el .env no se versiona)
docker compose up -d --build         # MySQL + 2 réplicas + Nginx + stack de monitoreo
docker compose ps                    # esperar a que "api" aparezca como healthy (~1-2 min)
```

| Servicio | URL |
|---|---|
| API (a través de Nginx) | http://localhost:8080 |
| Grafana (usuario `admin`, clave `GRAFANA_PASSWORD` del `.env`) | http://localhost:3000 |
| Prometheus (targets y alertas) | http://localhost:9090 |
| Pushgateway (métricas del pipeline) | http://localhost:9091 |

**Verificación paso a paso**

1. **Pruebas de aceptación** (las mismas que ejecuta el pipeline):
   ```bash
   bash scripts/pruebas-aceptacion.sh http://localhost:8080
   ```
2. **Generar tráfico** (incluye errores controlados 401, 404 y 409):
   ```bash
   bash scripts/generar-trafico.sh http://localhost:8080 300
   ```
3. **Prometheus**, http://localhost:9090
   - *Status → Targets*: `usuarios-api` con **2 targets UP** (una por réplica), más las sondas de Nginx/MySQL y el Pushgateway.
   - *Alerts*: 9 reglas de alerta cargadas.
4. **Grafana**, http://localhost:3000. El dashboard **"Usuarios API · Observabilidad y CI/CD"** muestra réplicas, disponibilidad, CPU/memoria, peticiones, errores, latencia, logs y métricas del pipeline.
5. **Escalabilidad:** `docker compose up -d --scale api=3` agrega una réplica. Prometheus la detecta sola por DNS (aparecen 3 targets); Nginx resuelve las réplicas al iniciar, así que se recarga con `docker compose restart nginx` para que también la balancee.
6. **Detección de anomalías:**
   - Detener una réplica: `docker stop $(docker compose ps -q api | head -1)` → al minuto la alerta `ReplicasInsuficientes` pasa a *Firing*. Restaurar con `docker compose up -d`.
   - Detener la base de datos: `docker compose stop db` → `curl -i http://localhost:8080/api/status` responde **503**, la alerta `ComponenteNoDisponible` se activa y el error aparece en los logs de Grafana. Restaurar con `docker compose start db`.
7. **Métricas del pipeline** (cobertura, tiempos, auditoría) en el Grafana local, con [GitHub CLI](https://cli.github.com/): `gh auth login` y luego `bash scripts/importar-metricas-ci.sh`. Los mismos valores aparecen en el *Summary* de cada run en **Actions**.
8. Apagar todo: `docker compose down -v`.

Capturas de nuestra ejecución: **[docs/evidencias/Evidencia_grafana.pdf](docs/evidencias/Evidencia_grafana.pdf)**.

**Correr la API desde el IDE (solo MySQL en Docker):**
```bash
docker compose up -d db
DB_PASSWORD=<la clave de tu .env> ./mvnw spring-boot:run
./mvnw verify                      # compila, ejecuta pruebas y verifica cobertura
```

---

## 4. Estructura del repositorio

```
├── src/main/java/...            # microservicio (controllers, services, repositories, models)
├── src/test/java/...            # pruebas unitarias (JUnit 5 + Mockito + MockMvc)
├── Dockerfile                   # imagen multi-stage, usuario no root, healthcheck
├── docker-compose.yml           # orquestación: MySQL + 2 réplicas + Nginx + observabilidad
├── nginx/nginx.conf             # balanceo de carga (bloquea /actuator/prometheus)
├── monitoring/                  # observabilidad como código
│   ├── prometheus/              #   scraping, reglas de alerta y sus pruebas
│   ├── blackbox/                #   sondas de disponibilidad
│   ├── loki/ · alloy/           #   almacenamiento y recolección de logs
│   └── grafana/                 #   datasources y dashboard versionado
├── scripts/
│   ├── pruebas-aceptacion.sh    #   pruebas de aceptación por HTTP (bloquean el deploy)
│   ├── auditoria.sh             #   auditoría automatizada de cumplimiento
│   ├── verificar-monitoreo.sh   #   verificación del monitoreo tras desplegar
│   └── ...                      #   métricas CI y generación de tráfico
├── docs/evidencias/             # evidencias de ejecución
├── .env.example                 # variables de entorno requeridas (sin secretos reales)
└── .github/
    ├── dependabot.yml           # escaneo de dependencias (Maven, Docker, Actions)
    ├── rulesets/                # protección de ramas versionada (branch protection)
    └── workflows/ci-cd.yml      # pipeline CI/CD
```

---

## 5. Estrategia de ramificación y control de versiones

### 5.1 Modelos de ramificación evaluados

| Modelo | Cómo funciona | Cuándo conviene | Ventajas | Desventajas |
|---|---|---|---|---|
| **GitFlow** | Ramas permanentes `main` (producción) y `develop` (integración), más ramas temporales `feature/*`, `release/*` y `hotfix/*` | Productos con versiones planificadas, varios desarrolladores y necesidad de corregir producción sin liberar trabajo a medias | Separa claramente lo estable de lo que está en desarrollo; flujo explícito para hotfixes; historial muy trazable | Más ramas y merges; integración menos frecuente; más lento para entregar |
| **GitHub Flow** | Una sola rama permanente (`main`); cada cambio se hace en una rama corta y entra por Pull Request, que se despliega al mergear | Equipos pequeños con despliegue continuo y una sola versión en producción | Muy simple; PRs y revisión como eje; entrega rápida | No distingue "integrado" de "en producción"; los hotfixes no tienen un camino propio |
| **Trunk-based development** | Todos integran en `main` (trunk) varias veces al día con ramas de horas o directamente; lo incompleto se oculta con *feature flags* | Equipos maduros con pruebas automatizadas muy completas y despliegue continuo | Integración continua real; casi sin conflictos de merge | Exige mucha disciplina, cobertura de pruebas alta y feature flags; un error llega rápido a producción |
| **GitLab Flow** | GitHub Flow más ramas de entorno (`staging`, `production`) por las que se promueve el código | Cuando hay varios entornos con despliegues controlados | Promoción explícita entre entornos | Ramas de entorno que pueden divergir; más mantenimiento |

### 5.2 Modelo elegido: GitFlow

Elegimos **GitFlow** porque:

- Separa el código **estable en producción** (`main`) del código **en integración** (`develop`). El pipeline aprovecha esa separación: en `develop` se valida todo (pruebas, calidad, seguridad, imagen) y **solo `main` despliega** a producción.
- Cada funcionalidad se desarrolla aislada en `feature/*` y entra por Pull Request con checks obligatorios, lo que permite trabajar en paralelo sin afectar al resto del equipo.
- Ofrece un camino propio para **corregir producción** (`hotfix/*` desde `main`) sin liberar funcionalidades a medias de `develop`. Lo usamos dos veces en el proyecto (sección 6).
- Las versiones quedan marcadas con **tags SemVer** en `main`, lo que da trazabilidad de qué código está en cada versión.

Descartamos **trunk-based** porque requiere feature flags y una madurez de pruebas que excede el alcance del proyecto, y **GitHub Flow** porque no tiene un camino diferenciado para hotfixes ni una rama de integración antes de producción.

### 5.3 Ramas y su propósito

| Rama | Tipo | Nace de | Se integra en | Propósito |
|---|---|---|---|---|
| `main` | Permanente | — | — | Código en producción. Cada merge despliega. Solo recibe PRs desde `develop` (release) o `hotfix/*`. Protegida. |
| `develop` | Permanente | `main` | `main` (release) | Integración de funcionalidades terminadas. Cada push ejecuta todo el pipeline salvo el deploy y publica la imagen. Protegida. |
| `feature/<nombre>` | Temporal | `develop` | `develop` | Nueva funcionalidad o mejora. Se elimina tras el merge. |
| `hotfix/<nombre>` | Temporal | `main` | `main` **y luego** `develop` | Corrección urgente de producción. Genera una versión PATCH. |

### 5.4 Convenciones

**Nombres de ramas:** en minúsculas, con guiones y descriptivos: `feature/actualizar-stock-producto`, `hotfix/status-bd-caida`.

**Mensajes de commit** (basados en [Conventional Commits](https://www.conventionalcommits.org/)): `<tipo>: <resumen en presente>`, con un cuerpo que explica el problema, la decisión y los cambios.

| Tipo | Uso | Ejemplo real del repositorio |
|---|---|---|
| `feature:` | Nueva funcionalidad | `feature: agrega endpoint PATCH /api/productos/{id}/stock` |
| `fix:` | Corrección de errores o vulnerabilidades | `fix: /api/status responde 503 cuando la base de datos está caída` |
| `ci:` | Cambios en el pipeline | `ci: agrega SonarQube, Docker Hub y pruebas de aceptación` |
| `docs:` | Documentación | `docs: actualiza README para la EFT` |
| `release:` | PR de `develop` a `main` | `release: v1.1.0 - endpoint PATCH de stock` |

**Versionado:** [SemVer](https://semver.org/lang/es/) con tags anotados en `main`: `MAJOR.MINOR.PATCH`. Un hotfix sube PATCH (`v1.0.1`), una release con funcionalidades nuevas sube MINOR (`v1.1.0`).

### 5.5 Flujo de merge y revisión

1. **Feature → develop:** PR desde `feature/<nombre>` hacia `develop`. Tras pasar los checks y la revisión, se mergea con *merge commit* (para conservar la historia) y se elimina la rama.
2. **Hotfix → main → develop:** PR desde `hotfix/<nombre>` hacia `main`; al mergear se despliega y se crea el tag PATCH. Luego un PR `main → develop` para que la corrección no se pierda en la siguiente release.
3. **Release develop → main:** al cerrar un conjunto de funcionalidades se abre un PR `develop → main`; al mergear se despliega y se crea el tag MINOR.

**Reglas para todo PR:**
- Nunca se hace push directo a `main` ni a `develop` (lo impide el ruleset).
- Deben pasar los checks obligatorios: *Pruebas unitarias*, *Auditoría de cumplimiento*, *Análisis de seguridad (Snyk)*, *Análisis de calidad (SonarQube)*, *Build y escaneo de imagen* y *Pruebas de aceptación*.
- Se requiere aprobación de otro integrante; las conversaciones deben quedar resueltas.
- El revisor verifica la rama de destino, el mensaje de commit y que el cambio incluya pruebas.

---

## 6. Flujo demostrado: feature, hotfix y releases

Historial real del repositorio (ver *Insights → Network* para el gráfico de ramas):

| Orden | Tipo | Rama / PR | Qué ocurrió | Versión |
|---|---|---|---|---|
| 1 | Hotfix | `hotfix/spring-boot-4.0.10` → `main` ([#3](https://github.com/epavezgeorgi/Microservicio_DevOps_ev3/pull/3)) | Snyk detectó vulnerabilidades HIGH en Spring Boot; se actualizó a 4.0.10 | — |
| 2 | Feature | `feature/actualizar-stock-producto` → `develop` ([#6](https://github.com/epavezgeorgi/Microservicio_DevOps_ev3/pull/6)) | Nuevo endpoint `PATCH /api/productos/{id}/stock` con 3 pruebas. **El pipeline bloqueó el PR**: Trivy detectó 12 CVEs HIGH en la imagen base | — |
| 3 | Hotfix | `hotfix/cves-imagen-base` → `main` ([#7](https://github.com/epavezgeorgi/Microservicio_DevOps_ev3/pull/7)), luego `main → develop` ([#8](https://github.com/epavezgeorgi/Microservicio_DevOps_ev3/pull/8)) | Se agregó `apk upgrade` en la imagen final. Se actualizó la rama de la feature con `develop` y su PR pasó | `v1.0.1` |
| 4 | Hotfix | `hotfix/status-bd-caida` → `main` ([#10](https://github.com/epavezgeorgi/Microservicio_DevOps_ev3/pull/10)), luego `main → develop` ([#11](https://github.com/epavezgeorgi/Microservicio_DevOps_ev3/pull/11)) | `/api/status` respondía 200 con la BD caída (la sonda de monitoreo no detectaba la falla) y exponía el detalle interno del error | `v1.0.2` |
| 5 | Release | `develop` → `main` ([#12](https://github.com/epavezgeorgi/Microservicio_DevOps_ev3/pull/12)) | La feature llega a producción junto con los hotfixes | `v1.1.0` |
| 6 | Feature (CI) | `feature/sonarqube-dockerhub-aceptacion` → `develop` → `main` | SonarQube, publicación en Docker Hub, pruebas dentro del contenedor y pruebas de aceptación | `v1.2.0` |

Lo que demuestra este historial:
- **Trazabilidad:** cada cambio tiene rama, commit descriptivo, PR, ejecución del pipeline y tag.
- **El pipeline como control de calidad:** en el paso 2 un problema de seguridad detuvo el merge y se resolvió con el flujo de hotfix, no saltándose el control.
- **Hotfix sin liberar trabajo a medias:** los hotfixes salieron a producción desde `main` mientras la feature seguía en `develop`.

---

## 7. Pipeline CI/CD

Archivo: `.github/workflows/ci-cd.yml`. Se ejecuta en cada `push` a `develop` o `main`, en cada Pull Request hacia esas ramas y manualmente (`workflow_dispatch`).

```
push / PR (develop, main)
      │
      ├─────────────────────────────────────────────┐
      ▼                                             ▼
┌───────────────────────┐                ┌──────────────────────┐
│ 1. Pruebas unitarias  │                │ 1b. Auditoría de     │
│ en contenedor Maven   │                │ cumplimiento +       │
│ JUnit, JaCoCo ≥ 70 %  │                │ validación monitoreo │
└──────────┬────────────┘                └──────────┬───────────┘
           ├───────────────────────┐                │
           ▼                       ▼                │
┌───────────────────────┐ ┌───────────────────────┐ │
│ 2. Seguridad (Snyk)   │ │ 2b. Calidad SonarQube │ │
│ SCA + SAST            │ │ + Quality Gate        │ │
└──────────┬────────────┘ └──────────┬────────────┘ │
           └───────────┬─────────────┴──────────────┘
                       ▼
        ┌──────────────────────────────────────┐
        │ 3. Build + Trivy                     │
        │ push → GHCR + Docker Hub (no en PR)  │
        └──────────────────┬───────────────────┘
                           ▼
        ┌──────────────────────────────────────┐
        │ 3b. Pruebas de aceptación            │
        │ MySQL + 2 réplicas + Nginx, 14 casos │
        └──────────────────┬───────────────────┘
                           ▼  solo main, con aprobación
        ┌──────────────────────────────────────┐
        │ 4. Deploy producción simulada        │
        │ app + monitoreo, smoke tests,        │
        │ verificación de monitoreo, métricas  │
        └──────────────────────────────────────┘
      │ si falla cualquier etapa (fuera de un PR)
      ▼
 5. Alerta: Issue automático con el enlace al run
```

| Etapa | Qué hace | Bloquea si… |
|---|---|---|
| **1. Pruebas unitarias** | Corre **dentro del contenedor** `maven:3.9-eclipse-temurin-21` (la misma imagen con la que el Dockerfile compila): `mvn verify` ejecuta JUnit 5, Mockito y MockMvc. Publica los reportes de Surefire y JaCoCo. | Falla una prueba o la cobertura de líneas baja de 70 % |
| **1b. Auditoría** | `scripts/auditoria.sh` revisa 14 controles de seguridad, calidad y trazabilidad; valida la configuración de Prometheus, las pruebas de alertas, el dashboard y el compose. | Falla algún control |
| **2. Snyk** | Analiza las dependencias Maven (SCA) y el código fuente (SAST). | Vulnerabilidad alta o crítica |
| **2b. SonarQube** | Análisis estático en SonarCloud (bugs, vulnerabilidades, *code smells*, duplicación y cobertura de JaCoCo) y espera el **Quality Gate**. | El Quality Gate no se cumple |
| **3. Build** | Construye la imagen etiquetada con el SHA del commit, la escanea con **Trivy** y, si no es un PR, la publica en **Docker Hub** y en **GitHub Container Registry**. | Trivy encuentra CVEs CRITICAL/HIGH corregibles |
| **3b. Aceptación** | Levanta MySQL + 2 réplicas + Nginx, verifica que haya 2 réplicas y ejecuta `scripts/pruebas-aceptacion.sh` (14 casos por HTTP a través del balanceador). | Falla algún caso |
| **4. Deploy** | Solo desde `main` y tras la **aprobación manual** del environment `produccion-simulada`: despliega la imagen exacta del commit con todo el stack de monitoreo, ejecuta smoke tests, verifica el monitoreo y publica las métricas del pipeline en Prometheus. | Falla el despliegue, un smoke test o la verificación de monitoreo |
| **5. Alerta** | Abre un Issue con rama, commit, autor y enlace al run. | — |

**Etiquetas de imagen en Docker Hub:** `<sha-del-commit>` (trazabilidad exacta), `<rama>` (`develop`/`main`) y `latest` (solo lo que está en producción). Imagen: `https://hub.docker.com/r/<USUARIO_DOCKERHUB>/usuarios-api`.

---

## 8. Configuración requerida en GitHub y servicios externos

### Secrets (*Settings → Secrets and variables → Actions → Secrets*)

| Secret | Origen |
|---|---|
| `SNYK_TOKEN` | [snyk.io](https://snyk.io) → *Account settings → Auth Token* |
| `SONAR_TOKEN` | [sonarcloud.io](https://sonarcloud.io) → *My Account → Security → Generate token* |
| `DOCKERHUB_USERNAME` | Usuario de [Docker Hub](https://hub.docker.com) |
| `DOCKERHUB_TOKEN` | Docker Hub → *Account settings → Personal access tokens* (permiso *Read & Write*) |

`GITHUB_TOKEN` (para GHCR y los Issues de alerta) lo entrega GitHub automáticamente.

### SonarCloud
1. Iniciar sesión con GitHub e importar la organización y el repositorio.
2. En el proyecto: *Administration → Analysis Method* → **desactivar *Automatic Analysis*** (el análisis lo hace el pipeline).
3. La organización y el *project key* se toman por defecto como `<owner>` y `<owner>_<repo>`. Si SonarCloud asigna otros, definirlos en *Settings → Secrets and variables → Actions → Variables* como `SONAR_ORGANIZATION` y `SONAR_PROJECT_KEY`.

### Políticas de seguridad del repositorio
- **Ruleset de ramas** (*Settings → Rules → Rulesets → Import*): `.github/rulesets/proteccion-ramas.json` protege `main` y `develop`. Exige PR con aprobación, resolución de conversaciones, los 6 checks obligatorios con la rama actualizada, y prohíbe borrar ramas y hacer *force push*.
- **Aprobación de despliegues** (*Settings → Environments → produccion-simulada*): *Required reviewers*. El job de deploy queda en espera hasta que un revisor lo aprueba, y el environment registra el historial de despliegues.
- **Escaneo de secretos** (*Settings → Code security*): *Secret scanning* y *Push protection* activados; GitHub bloquea un push que contenga un token o clave.
- **Dependabot** (*Settings → Code security*): *Dependabot alerts* y *security updates* activados; `.github/dependabot.yml` revisa Maven, Docker y GitHub Actions cada semana y abre PRs hacia `develop`.

---

## 9. Contenedores y orquestación

### Dockerfile
- Build **multi-stage**: compila con `maven:3.9-eclipse-temurin-21` y la imagen final usa solo el JRE (`eclipse-temurin:21-jre-alpine`), mucho más liviana.
- `apk upgrade --no-cache` instala los parches de seguridad de Alpine publicados después de la imagen base (hotfix `v1.0.1`).
- Dependencias en una capa aparte para aprovechar la caché de Docker.
- **Usuario sin privilegios** (`uid 10001`), `HEALTHCHECK` y memoria de la JVM ajustada al contenedor (`MaxRAMPercentage`).

### Orquestación con Docker Compose
- **Escalabilidad:** `replicas: 2` de la API, ampliable con `docker compose up -d --scale api=N` (y `docker compose restart nginx` para que el balanceador tome las nuevas réplicas), con límites de CPU (1 core) y memoria (512 MB) por réplica. Prometheus descubre las réplicas por DNS automáticamente.
- **Balanceo de carga:** Nginx reparte las peticiones entre las réplicas por el DNS interno de Docker.
- **Disponibilidad:** healthchecks en la API (readiness), MySQL, Prometheus y Grafana; la API solo arranca cuando la BD está sana y Nginx cuando la API está sana; reinicio automático ante fallas.
- **Seguridad del runtime:** sistema de archivos **read-only**, `no-new-privileges`, MySQL accesible solo desde localhost y credenciales por variables de entorno.

### ¿Por qué Docker Compose y no Kubernetes?
La pauta de IE10 acepta Docker Compose, Kubernetes u otro orquestador, y el docente autorizó usar Compose. Lo elegimos porque cumple los tres objetivos del indicador (escalabilidad, balanceo y disponibilidad) en un entorno que se puede levantar completo en un computador o en un runner de GitHub Actions, sin el costo ni la complejidad de un clúster. El diseño es equivalente y migrable:

| Concepto en Kubernetes | Equivalente en este proyecto |
|---|---|
| `Deployment` con `replicas` | Servicio `api` con `deploy.replicas: 2` |
| `Service` (balanceo interno) | Nginx + DNS interno de Docker |
| `livenessProbe` / `readinessProbe` | `/actuator/health/liveness` y `/readiness` + `healthcheck` |
| `HorizontalPodAutoscaler` | `docker compose up --scale api=N` (manual) |
| `resources.limits` | `deploy.resources.limits` |
| `Secret` | Variables de entorno desde `.env` / GitHub Secrets |
| `PersistentVolumeClaim` | Volúmenes `db_data`, `prometheus_data`, etc. |
| `securityContext` (`runAsNonRoot`, `readOnlyRootFilesystem`) | `USER app`, `read_only: true`, `no-new-privileges` |

Limitación asumida: Compose no autoescala ni reparte réplicas entre varios nodos; en un entorno productivo real se migraría a Kubernetes usando esta misma imagen y los mismos health checks.

---

## 10. Redes y métricas entre servicios (Istio)

Istio es un *service mesh* para **Kubernetes**: inyecta un proxy (Envoy) junto a cada pod para gestionar el tráfico entre servicios (enrutamiento, reintentos, mTLS) y generar métricas de cada llamada. Como el proyecto se orquesta con Docker Compose, Istio no se puede instalar. Cubrimos sus funciones así:

| Función de Istio | Cómo se cubre |
|---|---|
| Gestión del tráfico de entrada y balanceo | Nginx como punto único de entrada y balanceador entre réplicas |
| Políticas de acceso | Nginx bloquea `/actuator/prometheus` hacia afuera; las métricas solo viajan por la red interna |
| Métricas de tráfico (peticiones, errores, latencia) | Micrometer expone `http_server_requests` por réplica; Prometheus calcula tasa de peticiones, % de errores 5xx y latencia p95 |
| Observabilidad de dependencias | Blackbox Exporter sondea Nginx (HTTP) y MySQL (TCP); `/api/status` refleja la conexión a la BD (503 si falla) |

Con una migración a Kubernetes, el siguiente paso sería agregar Istio para mTLS entre servicios y despliegues *canary*.

---

## 11. Monitoreo, logging y métricas

El encargo sugiere AWS CloudWatch. Con autorización del docente lo reemplazamos por un stack open source que corre en el mismo entorno simulado, sin cuenta de nube ni costos:

| Función en AWS CloudWatch | Herramienta usada |
|---|---|
| CloudWatch Metrics | **Prometheus** (métricas de la app, de cada réplica y del pipeline) |
| CloudWatch Logs | **Loki** + **Alloy** (logs de todos los contenedores) |
| CloudWatch Dashboards | **Grafana** (dashboard versionado como código) |
| CloudWatch Alarms | **Reglas de alerta** de Prometheus (9 reglas, con pruebas unitarias en `promtool`) |
| CloudWatch Synthetics | **Blackbox Exporter** (sondas de disponibilidad) |

**Métricas clave del dashboard y para qué sirven:**

| Métrica | Uso para decidir |
|---|---|
| Disponibilidad y réplicas activas | Detectar caídas y si hace falta escalar |
| Peticiones por segundo y % de errores 5xx | Detectar regresiones después de un despliegue |
| Latencia p95 | Detectar degradación de rendimiento |
| CPU y memoria heap por réplica | Ajustar límites de recursos y réplicas |
| Errores en logs | Investigar incidentes con el commit exacto (etiqueta `version`) |
| Cobertura de pruebas, pruebas ejecutadas/fallidas | Calidad de cada versión desplegada |
| Tiempo de pipeline y de despliegue | Eficiencia del proceso CI/CD |
| Controles de auditoría aprobados | Estado de cumplimiento |

Alertas configuradas: `UsuariosApiCaida`, `ReplicasInsuficientes`, `ComponenteNoDisponible`, `TasaErrores5xxAlta`, `LatenciaP95Alta`, `ErroresEnLogs`, `CpuAlta`, `MemoriaHeapAlta` y `CoberturaBajoMinimo`.

---

## 12. Seguridad, cumplimiento y auditoría

| Capa | Herramienta | Qué detecta |
|---|---|---|
| Dependencias | **Snyk SCA**, **Dependabot**, **SonarQube** | Librerías con vulnerabilidades conocidas |
| Código fuente | **Snyk Code (SAST)**, **SonarQube** | Vulnerabilidades, bugs, *code smells*, duplicación y cobertura |
| Secretos | **GitHub Secret Scanning + Push Protection**, **Trivy** (secretos en la imagen), **SonarQube**, control **C01** de la auditoría | Tokens, claves privadas y contraseñas en el código o la imagen |
| Imagen de contenedor | **Trivy** | CVEs del sistema operativo y de las librerías de la imagen |
| Configuración y políticas | **`scripts/auditoria.sh`** | 14 controles basados en OWASP ASVS 4.0, CIS Docker Benchmark e ISO/IEC 27001:2022 |
| Proceso | Ruleset + aprobación de despliegues | Cambios sin revisión, checks omitidos, despliegues no autorizados |

Controles de la auditoría automatizada (todos bloqueantes): sin claves ni tokens en el repositorio (C01), credenciales por variables de entorno (C02, C03), `.env` no versionado (C04), contenedor sin root (C05), imágenes con versión fija (C06), healthcheck (C07), runtime endurecido (C08), Actuator sin endpoints sensibles (C09, C10), cobertura mínima ≥ 70 % (C11), excepciones de Snyk justificadas y vigentes (C12), pipeline con todos sus controles activos, incluidos el Quality Gate de Sonar y las pruebas de aceptación (C13), y monitoreo y documentación versionados (C14).

**Mejoras de seguridad aplicadas durante el semestre:** credenciales fuera del repositorio; contraseñas con hash BCrypt que no se devuelven en las respuestas; Actuator restringido; Spring Boot actualizado por CVEs; parches de Alpine en la imagen; `/api/status` sin fuga de detalles internos.

---

## 13. Trazabilidad del commit a producción

- Cada imagen se etiqueta con el **SHA del commit** y lleva labels OCI (`revision`, `source`). Cualquier contenedor en ejecución, en Docker Hub o en GHCR se puede rastrear hasta su código.
- Las métricas y los logs llevan la etiqueta `version` con el SHA, así un error en Grafana o Loki se asocia a un commit exacto.
- El deploy publica un **resumen** (commit, rama, autor, imagen, tiempo de despliegue y enlace al run) y guarda los logs del despliegue como artefacto.
- Los reportes de pruebas, cobertura, auditoría y aceptación quedan adjuntos a cada ejecución.
- El environment `produccion-simulada` registra quién aprobó cada despliegue y cuándo.
- Las versiones quedan marcadas con tags SemVer en `main`.

---

## 14. Declaración de uso de Inteligencia Artificial

Según las indicaciones de la evaluación y la [guía de la Biblioteca Duoc UC](https://bibliotecas.duoc.cl/ia), declaramos el uso de las siguientes herramientas:

| Herramienta | Uso | Validación por el equipo |
|---|---|---|
| Claude (Anthropic), modelo Claude Opus 5.5 | Apoyo en la configuración del pipeline (SonarQube, Docker Hub, pruebas de aceptación), los hotfixes, redacción y estructura de este README | Cada sugerencia de codigo fue previamente revisado, ademas la IA no contribuyo en en decisiones como arquitectura, seleccion de herramientas, nada que sea justificacion tecnica, ni análisis. |

Referencia (APA 7):
Anthropic. (2026). *Claude* (versión Opus 5.5) [Modelo de lenguaje de gran tamaño]. https://claude.ai

Las conclusiones, justificaciones técnicas y reflexiones individuales fueron redactadas por cada integrante **sin apoyo de IA**.

---

## 15. Conclusiones y reflexiones individuales

### Conclusión del equipo

Si bien realice esta evaluacion de manera individual, me doy cuenta de la necesidad de compañeros de apoyo para el desarrollo y por las nomenclaturas correctas y una buena documentacion nos ayuda a comunicarnos mejor a travez de las diferentes plataformas. Personalmente el desarrollo de esta asignatura me ha ayudado a conocer mejor muchas herramientas extremadamente utiles, que muy posiblemente implementare en mis proyectos futuros, que son de facil acceso e implementación. Ademas, si bien no se vio con extension, el DevSecOPS. El uso de herramientas como snyk, hicieron que el reconocimiento de vulnerabilidades durante el desarrollo sea mucho mas sencillo, y que requieren una implementacion simple. Finalizando aprendi la importancia del DevOPS en el ciclo del desarrollo y el despliegue seguro.



