# TRAZIA - Matriz de controles de seguridad, auditoría y clasificación de datos

| Dato | Valor |
|---|---|
| Proyecto | TRAZIA - Trazabilidad Inteligente de Abastecimientos |
| Documento | Matriz de controles (control, norma, riesgo, implementación, evidencia, resultado) |
| Versión | 3.0 |
| Fecha | 21/12/2026 |
| Responsable | Integrante 3 (Aplicación y seguridad), con Integrante 1 (BD) |
| Relacionados | `matriz_permisos.md` (generada desde Oracle), `database/01_seguridad.sql`, `database/06_auditoria.sql` |

## Historial de cambios

| Versión | Fecha | Cambio |
|---|---|---|
| 2.0 | 16/12/2026 | Matriz de permisos por rol |
| 3.0 | 21/12/2026 | Matriz de controles con referencia normativa y evidencia; 6 políticas de auditoría; PBKDF2; permisos puntuales al DBA; clasificación y retención |

## Contenido

1. Matriz de controles
2. Políticas de auditoría de Oracle
3. Clasificación de datos
4. Retención
5. Riesgos aceptados y pendientes

Referencias: **CIS** Oracle Database Benchmark; **ORA** Oracle Database Security Guide 23ai; **ISO**
ISO/IEC 27001:2022 Anexo A / 27002:2022; **NIST** SP 800-63B (autenticación) y SP 800-53 rev. 5.
Los números de control se citan como orientación académica: verifique la edición vigente.

## 1. Matriz de controles

| ID | Control | Referencia | Riesgo que reduce | Implementación en TRAZIA | Evidencia | Resultado |
|---|---|---|---|---|---|---|
| C-01 | Mínimo privilegio por rol | ISO 27002 5.15, 8.2; NIST AC-6; ORA cap. privilegios | Un usuario hace más de lo que su función requiere | 5 roles; escrituras sensibles solo por paquetes PL/SQL; SELECT por estación | `matriz_permisos.md`; test_bd sección 2 | OK |
| C-02 | Dueño del esquema bloqueado | CIS (cuentas no usadas bloqueadas); ORA | Uso directo de la cuenta con todos los permisos | `ALTER USER TRAZIA_OWNER ACCOUNT LOCK` al terminar | test_bd: ORA-28000 | OK |
| C-03 | DBA sin roles amplios | CIS (no otorgar SELECT_CATALOG_ROLE / SELECT ANY DICTIONARY); NIST AC-6 | Lectura de todo el diccionario | ROL_DBA_TRAZIA recibe SELECT solo sobre 16 vistas V$/DBA_ de monitoreo | test_bd: sin SELECT_CATALOG_ROLE, no lee DBA_USERS | OK |
| C-04 | Política de claves del personal | CIS (perfiles); NIST 800-63B 5.1.1; ISO 5.17 | Claves débiles o adivinadas | Perfil PRF_TRAZIA: `ORA12C_STRONG_VERIFY_FUNCTION`, 5 intentos → bloqueo 15 min, vida 180 días, sin reutilizar 5 | test_bd: clave débil ORA-20041 | OK |
| C-05 | Claves del portal con derivación lenta | NIST 800-63B 5.1.1.2; ISO 8.24 | Robo de la tabla y descifrado de claves | PBKDF2-SHA256, 600.000 iteraciones, sal aleatoria de 16 bytes, comparación de tiempo constante; las claves SHA-256 antiguas se migran al entrar | test_web: hash `P3$pbkdf2_sha256$600000$…` | OK |
| C-06 | Límite de intentos en la web | NIST 800-63B 5.2.2; ISO 8.5 | Fuerza bruta | 10 intentos por IP en 15 min → 429. **En memoria del proceso**: se reinicia al reiniciar la web y no se comparte entre réplicas | test_web | OK (con límite conocido) |
| C-07 | No revelar si la cuenta existe | NIST 800-63B; OWASP ASVS 2.2 | Enumeración de usuarios | Mismo mensaje y mismo cálculo PBKDF2 aunque la cuenta no exista | test_web: mensaje genérico | OK |
| C-08 | Protección CSRF y cabeceras | OWASP ASVS 4.2, 14.4; ISO 8.26 | Acciones forzadas, clickjacking, XSS | Token CSRF por sesión; CSP, X-Frame-Options DENY, nosniff, HSTS con HTTPS | test_web | OK |
| C-09 | Cookies de sesión | OWASP ASVS 3.4 | Robo de sesión | HttpOnly, SameSite=Lax, Secure con `TRAZIA_HTTPS=1`, 8 h de vida | `app/app.py` | OK |
| C-10 | Secretos fuera del código | CIS; ISO 8.4, 5.17; NIST IA-5 | Claves publicadas en GitHub | `.env` creado con claves aleatorias e ignorado por git; `FLASK_SECRET_KEY` obligatoria | revisión: ninguna clave en el repositorio | OK |
| C-11 | Red: Oracle no expuesto | CIS (listener); ISO 8.20; NIST SC-7 | Ataque directo a la base | Puertos publicados solo en 127.0.0.1; en la nube solo 80/443 (Caddy) | `docker-compose.yml` | OK local; nube pendiente |
| C-12 | Cifrado en tránsito | ISO 8.24; NIST SC-8 | Captura de claves en la red | Caddy con Let's Encrypt (perfil `https`) | `deploy/Caddyfile` | Pendiente (requiere nube) |
| C-13 | Auditoría de sesiones | CIS (auditar LOGON); ORA Unified Auditing; ISO 8.15 | Accesos sin rastro | `pol_trazia_sesiones` (personal por rol y TRAZIA_PORTAL por usuario) y `pol_trazia_logon_fallido` | test_bd sección 5 | OK |
| C-14 | Auditoría de cambios críticos | ISO 8.15; NIST AU-2 | Manipulación de cargas, alertas o reglas | `pol_trazia_dml_criticos`, `pol_trazia_admin`, `pol_trazia_cuentas` + tabla HISTORIAL inmutable | test_bd sección 5 | OK |
| C-15 | Auditoría de lectura de datos personales | ISO 8.15, 5.34; NIST AU-2 | Consulta masiva de datos personales sin rastro | `pol_trazia_lectura_sensible`: SELECT en PERSONA, HUELLA_DIGITAL, FUNCIONARIO y la vista enmascarada | test_bd: lectura de PERSONA auditada | OK |
| C-16 | Auditoría protegida | CIS; ISO 8.15 | Borrado de huellas | Ningún rol tiene AUDIT_ADMIN; ROL_AUDITORIA solo AUDIT_VIEWER; la restauración reactiva las políticas | test_bd: auditoría no puede borrar | OK |
| C-17 | Enmascaramiento | ISO 8.11; NIST SC-28 | Auditoría ve datos que no necesita | `vw_persona_enmascarada` (CI con `****`) | test_bd sección 2 | OK |
| C-18 | Datos ficticios | ISO 8.33 | Exposición de personas reales | Generador con nombres y CI inventados | `data/11_generador_datos.sql` | OK |
| C-19 | Respaldo y restauración verificada | ISO 8.13; NIST CP-9 | Pérdida de datos | `backup.sh` (retención 7, permisos 600, conteos) y `restaurar.sh` (revisa el log, compara conteos) | `evidence/restauracion.txt` | OK |
| C-20 | Monitoreo de capacidad | ISO 8.6, 8.16; NIST SI-4 | Caída por disco, CPU o sesiones | Pantalla de monitoreo: CPU, RAM, volumen, E/S, sesiones, SQL lento | test_web | OK |
| C-21 | Biometría | ISO 5.34 | Suplantación | **Simulada**: texto comparado con hash. Un sistema real necesita lector y SDK con plantilla cifrada | etiquetas «Código de huella simulado» | Limitación declarada |
| C-22 | Límite de sesiones web | ISO 8.6 | Agotar conexiones de Oracle | Máximo `TRAZIA_MAX_SESIONES` (50); se cierran las inactivas tras `TRAZIA_SESION_INACTIVA_MIN` (60) | `app/db.py` | OK |

## 2. Políticas de auditoría de Oracle

| Política | Qué registra | A quién | Por qué |
|---|---|---|---|
| POL_TRAZIA_SESIONES | LOGON, LOGOFF | Usuarios con los 5 roles y TRAZIA_PORTAL | Saber quién entró y cuándo |
| POL_TRAZIA_LOGON_FALLIDO | LOGON fallido | Todos | Detectar ataques de claves |
| POL_TRAZIA_DML_CRITICOS | INSERT/UPDATE/DELETE en 9 tablas críticas y UPDATE/DELETE en HISTORIAL | Todos | Rastro de cambios en cargas, alertas, personas, reglas y precios |
| POL_TRAZIA_CUENTAS | Usuarios, roles, permisos, perfiles | Todos | Cambios de privilegios |
| POL_TRAZIA_ADMIN | DDL y ejecución de PKG_ADMIN, PKG_SUPERVISION | Todos | Cambios de estructura y decisiones de supervisión |
| POL_TRAZIA_LECTURA_SENSIBLE | SELECT en PERSONA, HUELLA_DIGITAL, FUNCIONARIO, VW_PERSONA_ENMASCARADA | 5 roles y TRAZIA_PORTAL | Lecturas de datos personales |

No se auditan lecturas de cargas ni de catálogos: generan mucho volumen y no contienen datos personales.

## 3. Clasificación de datos

| Clase | Ejemplos | Quién accede | Protección |
|---|---|---|---|
| Restringido | `clave_portal`, `huella_digital.plantilla_hash`, `.env`, respaldos `.dmp` | Nadie lee la clave; el DBA maneja respaldos | Hash PBKDF2; huella hasheada; `.env` y `backups/` fuera de git, permiso 600 |
| Confidencial (personal) | CI, nombres, fecha de nacimiento, celular, correo, dirección | Empleado, estación y supervisor de su estación; auditoría solo enmascarado | Permisos por rol, lectura auditada |
| Interno | Cargas, alertas, solicitudes, inventario, historial | Personal según rol | Escritura por paquetes, DML auditado |
| Público | Catálogos: combustibles, tipos de vehículo, municipios, precios subvencionados | Todos los roles | Solo el DBA modifica |

## 4. Retención

| Dato | Plazo | Cómo se aplica | Estado |
|---|---|---|---|
| Auditoría unificada de Oracle | 365 días | Job `TRAZIA_PURGA_AUDITORIA` (`database/07_retencion_auditoria.sql`), diario a las 03:30 | Probado (`evidence/retencion_auditoria.txt`); se activa a mano |
| HISTORIAL (auditoría de negocio) | Mientras exista el sistema | Inmutable por trigger | OK |
| Respaldos `.dmp` | Últimos 7 | `TRAZIA_BACKUPS_MANTENER` en `backup.sh` | Probado |
| Cargas, alertas, solicitudes | 5 años (propuesta para el piloto) | Procedimiento de archivo a definir con la institución | Pendiente: decisión del equipo |
| Registros de la web (logs) | 90 días | Rotación de Docker (`docker compose logs`) | Propuesta |

## 5. Riesgos aceptados y pendientes

| Riesgo | Decisión |
|---|---|
| Límite de intentos en memoria | Aceptado para un solo servidor; con varias réplicas se debe usar Redis o una tabla |
| Biometría simulada | Aceptado en el alcance académico; documentado en toda la interfaz |
| HTTPS y firewall de la nube | Pendiente del equipo (`docs/guias/guia_nube.md`) |
| SYS y SYSTEM comparten la clave `ORACLE_PASSWORD` (imagen gvenzl) | Aceptado en desarrollo; en producción, claves separadas y SYS sin acceso remoto |
