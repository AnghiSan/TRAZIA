# Registro de cambios de TRAZIA

Formato: [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/). Fechas en día/mes/año.

## [3.0] - 21/12/2026

Correcciones de la *Auditoría crítica de TRAZIA* (segunda revisión).

### Repositorio
- Estructura de **una sola raíz** (`app/`, `database/`, `data/`, `deploy/`, `docs/`, `evidence/`, `tests/`). Se dejan de usar las 12 carpetas numeradas.
- Nuevos `CHANGELOG.md`, `CONTRIBUTING.md` y `docs/README.md` (índice, versiones y responsables).

### Base de datos
- `historial.fecha_evento` (fecha del negocio) separada de `historial.fecha_hora` (fecha de auditoría, la fija Oracle). Los datos históricos guardan la fecha simulada.
- `recepcion_combustible.placa_cisterna` opcional y `ck_recepcion_cisterna`: obligatoria solo en RECEPCION.
- Eliminada `funcionario.clave_hash` (sin uso).
- `ROL_DBA_TRAZIA` ya no recibe `SELECT_CATALOG_ROLE`: SELECT puntual sobre 16 vistas de monitoreo.
- Auditoría: `TRAZIA_PORTAL` en la política de sesiones y nueva `pol_trazia_lectura_sensible` (6 políticas).
- `database/07_retencion_auditoria.sql`: job opcional que borra auditoría de más de 365 días.
- `pkg_portal`: claves PBKDF2 (formato `P3$`), `datos_acceso`, `migrar_clave`; formato inválido rechazado (ORA-20064).

### Aplicación
- Claves del portal con PBKDF2-SHA256 (600.000 iteraciones); las antiguas SHA-256 se migran al entrar.
- Límite de sesiones web (`TRAZIA_MAX_SESIONES`) y cierre de sesiones inactivas (`TRAZIA_SESION_INACTIVA_MIN`).
- Monitoreo: volumen de Oracle, E/S por tipo de archivo, concurrencia, sesiones activas e inactivas, SQL más lentos por ejecución.
- KPI: nombre del responsable desde `.env` y decisión asociada en cada tarjeta; K07 usa la última semana completa.
- Huella marcada como **simulada** en todas las pantallas.
- Historial muestra Fecha Evento y Fecha Auditoría.

### Scripts
- `instalar_bd.sh`: verifica que estén todos los archivos; detiene la web; la desinstalación ya no ignora errores.
- `99_desinstalar.sql`: pide `CONFIRMAR_BORRADO = SI`, reintenta si Oracle tiene un bloqueo, borra los jobs y termina con error si queda algo.
- `backup.sh`: retención (7 por defecto), permisos 600 y archivo `.conteos` por tabla.
- `restaurar.sh`: detiene la web, revisa cada error del registro de impdp, compara conteos con el respaldo y **reactiva la auditoría** (sin esto, las políticas sobre tablas dejaban de registrar después de restaurar).

### Pruebas y documentos
- `test_bd.py` y `test_web.py` con las nuevas comprobaciones y conteos antes/después.
- `tests/validar_kpi.py`: valida los 12 KPI contra las tablas base.
- `deploy/generar_docs_bd.py`: diccionario, modelo físico, catálogo PL/SQL y matriz de permisos leídos de Oracle.
- Documentos formales en `docs/`: requerimientos, modelos y normalización, matriz de controles, fichas KPI, catálogo SQL, informes de optimización y de pruebas, guías de nube y GitHub.

## [2.0] - 16/12/2026
- Proyecto renombrado de SICAC a TRAZIA; nueva interfaz; portal del usuario; 12 KPI; Docker Compose; claves en `.env`; respaldo y restauración; guía de usuario y documentación técnica.

## [1.0] - 10/12/2026
- SICAC: 18 tablas, motor de reglas con bloqueo, 5 roles, auditoría unificada, web Flask.
