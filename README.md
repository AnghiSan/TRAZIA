# TRAZIA · Trazabilidad Inteligente de Abastecimientos

Sistema de control de cargas de combustible sobre Oracle Database 23ai Free (Docker) con una web en Flask.
Cada carga se registra solo con huella digital; cualquier alerta del motor de reglas bloquea la carga y el
vehículo (o la persona, si carga en bidones). El usuario tiene su portal para ver su historial y pedir desbloqueo.

Todos los datos son **ficticios** (nombres, CI, correos `@correo.test` / `@trazia.test`).

## Instalación (Linux con Docker)

Desde la carpeta del proyecto, un comando por línea:

```
docker compose version
bash deploy/instalar_bd.sh
docker compose up -d --build app
```

Luego abrir http://localhost:5000

- `instalar_bd.sh` crea `.env` con claves **aleatorias** (si no existe), crea el contenedor `trazia-oracle`
  con volumen persistente, instala todo y se **detiene con error** si algo falla. Tarda unos 8 minutos.
- Si ya tiene descargada la imagen `gvenzl/oracle-free:latest`, la reutiliza.
- Sin Docker para la web: `bash app/iniciar.sh`.

### Cuentas de demostración

La clave del personal es `TRAZIA_DEMO_PWD` y la del portal es `TRAZIA_PORTAL_DEMO_PWD`, ambas en `.env`
(no hay claves en el código ni en este documento).

| Rol Oracle | Cuenta |
|---|---|
| ROL_DBA_TRAZIA | ADMIN_BD |
| ROL_AUDITORIA | AUDITOR1 |
| ROL_SUPERVISOR | SUP_SOPOCACHI (uno por estación) |
| ROL_ESTACION | EST_SOPOCACHI |
| ROL_EMPLEADO | EMP_SOPOCACHI |
| Portal del usuario | CI, correo o celular de las personas 1 a 7 |

Código de huella **simulado**: `HUELLA-<CI>`.

## Estructura (una sola raíz)

El repositorio debe tener esta forma. **No** lo meta dentro de carpetas numeradas: los scripts usan
rutas como `database/01_seguridad.sql` y se detienen si no las encuentran.

| Carpeta / archivo | Contenido |
|---|---|
| `database/` | 00_instalar (maestro), 01 seguridad, 02 tablas e índices, 03 PL/SQL (motor de reglas), 04 vistas y permisos, 05 analítica y 12 KPI, 06 auditoría unificada, 07 retención de auditoría (opcional), 99 desinstalar |
| `data/` | 10 datos base, 11 generador (6 meses, ~67.000 cargas, 20 estaciones), 12 validación |
| `app/` | Web Flask (waitress), plantillas, estilos, Dockerfile |
| `deploy/` | instalar_bd.sh, backup.sh, restaurar.sh, Caddyfile (HTTPS), generar_docs_bd.py |
| `tests/` | test_bd.py, test_web.py, validar_kpi.py |
| `evidence/` | Registros reales de instalación, pruebas, KPI, respaldo, restauración y persistencia |
| `docs/` | Ver `docs/README.md`: requerimientos, modelos, seguridad, analítica, PL/SQL, informes, guías, manuales |
| `docker-compose.yml`, `.env.example`, `.gitignore`, `CHANGELOG.md`, `CONTRIBUTING.md` | Raíz |

## Seguridad aplicada

- Claves solo en `.env` (ignorado por git); `FLASK_SECRET_KEY` obligatoria, sin valor por defecto.
- 5 roles Oracle, perfil con `ORA12C_STRONG_VERIFY_FUNCTION`, dueño del esquema bloqueado tras instalar.
  El DBA recibe SELECT solo sobre las vistas de monitoreo (sin `SELECT_CATALOG_ROLE`).
- Escrituras sensibles solo por paquetes PL/SQL; el portal solo ejecuta `pkg_portal`.
- Claves del portal con PBKDF2-SHA256 (600.000 iteraciones); las antiguas se migran al entrar.
- Web: CSRF, límite de intentos (429, en memoria del proceso), mensaje genérico (no revela si el usuario
  existe), cabeceras CSP / X-Frame-Options / HSTS, cookie Secure con `TRAZIA_HTTPS=1`, escape de fórmulas en CSV,
  límite de sesiones abiertas.
- Oracle (1521) y la web (5000) se publican solo en `127.0.0.1`. En la nube se expone solo Caddy (HTTPS).
- Auditoría unificada: 6 políticas (sesiones del personal y del portal, intentos fallidos, DML crítico,
  cuentas, administración y lectura de datos personales). Detalle en `docs/seguridad/matriz_controles.md`.
- La huella es **simulada** (un texto que se compara con un hash). Un sistema real necesita lector biométrico y su SDK.

## Indicadores (12 KPI)

Vistas `vw_kpi01` a `vw_kpi12` en `database/05_analitica.sql`, 3 por integrante, en *Dashboard (12 KPI)*.
El nombre de cada responsable sale de `.env` (`TRAZIA_INTEGRANTE_1` … `_4`). Fichas completas en
`docs/analitica/fichas_kpi.md`; `python tests/validar_kpi.py` los compara con las tablas base.
El K09 «calidad / reclamos» se sustituyó por *Atención de solicitudes de desbloqueo* (no hay datos de reclamos).

## Cuántas cargas debe haber

El generador usa semilla fija, pero las fechas dependen del **día de instalación** (6 meses hacia atrás), así
que el número exacto cambia según el día. Instalación del 21/12/2026: 14 base + 66.900 generadas = **66.914
tras instalar**; `test_bd.py` agrega 5 → **66.919 tras las pruebas**. Ver `evidence/conteos_canonicos.txt`.
Hay 1.067 **personas**; solo 62 son **funcionarios** con cuenta Oracle, y solo quienes crearon su clave entran al portal.

## Resultados de pruebas (21/12/2026, instalación limpia con Docker Compose)

- Instalación limpia: sin errores en 7 min 45 s; validación de datos OK; 6 políticas de auditoría (`evidence/instalacion.log`).
- `tests/test_bd.py`: **90 de 90 OK** (`evidence/pruebas_bd.txt`). Índice `idx_carga_fecha`: 2,381 → 0,239 ms
  (costo 242 → 13). Vista materializada: 8,85 → 0,87 ms. Medido en el entorno de prueba; en otra máquina varía.
- `tests/test_web.py`: **41 de 41 OK**, con 6 roles, CSRF, límite de intentos, portal, migración a PBKDF2 (`evidence/pruebas_web.txt`).
- `tests/validar_kpi.py`: los 12 KPI coinciden con las tablas base (`evidence/validacion_kpi.txt`).
- Respaldo y restauración: 0 objetos inválidos, conteos iguales por tabla, auditoría reactivada (`evidence/restauracion.txt`).
- Persistencia: se borraron y recrearon los contenedores y quedaron las 66.920 cargas (`evidence/persistencia.txt`).
- Informe completo en formato TST-xxx: `docs/informes/informe_pruebas.md`.

## Pendiente (le toca al equipo)

- **Despliegue en la nube con HTTPS: NO realizado.** Guía y lista de evidencias: `docs/guias/guia_nube.md`.
- **Repositorio con los 4 integrantes** (ramas, pull requests, commits de cada uno): `docs/guias/guia_github.md`.
- Nombres reales de los responsables en `docs/README.md` y en `.env`.
