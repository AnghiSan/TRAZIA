-- ============================================================================
-- TRAZIA - INSTALADOR COMPLETO DE LA BASE DE DATOS
-- Uso: desde la carpeta raiz del proyecto (donde esta config.sql):
--        sqlplus -s /nolog @database/00_instalar.sql
-- Normalmente lo ejecuta deploy/instalar_bd.sh, que genera config.sql a partir de .env.
-- Si CUALQUIER paso falla, la instalacion se detiene con error (no continua con avisos).
-- Todo queda en /tmp/trazia_instalacion.log (dentro del contenedor).
-- ============================================================================
WHENEVER OSERROR EXIT FAILURE
WHENEVER SQLERROR EXIT FAILURE
SET VERIFY OFF
SET DEFINE ON
SET ECHO OFF
SET FEEDBACK ON
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 200
SET PAGESIZE 100
@config.sql
SPOOL /tmp/trazia_instalacion.log

PROMPT ===== FASE 1: Seguridad, tablespaces, perfiles, 5 roles y cuentas tecnicas (SYSTEM) =====
@database/01_seguridad.sql

PROMPT ===== FASE 2: 17 tablas + solicitud de desbloqueo, restricciones e indices =====
@database/02_tablas.sql

PROMPT ===== FASE 3: PL/SQL: motor de deteccion con bloqueo y paquetes por rol =====
@database/03_plsql.sql
@database/verificar_objetos.sql

PROMPT ===== FASE 4: Vistas y permisos de los 5 roles =====
@database/04_vistas_permisos.sql

PROMPT ===== FASE 5: Analitica: funciones, procedimientos, vista materializada y 12 KPI =====
@database/05_analitica.sql
@database/verificar_objetos.sql

PROMPT ===== DATOS: catalogos, reglas, estaciones de demostracion y personal =====
@data/10_datos_base.sql

PROMPT ===== DATOS: generador sintetico (6 meses, tarda unos minutos) =====
@data/11_generador_datos.sql

PROMPT ===== DATOS: validacion de conteos e integridad =====
@data/12_validacion_datos.sql

PROMPT ===== FASE 6: Auditoria de Oracle y bloqueo de la cuenta duena (SYSTEM) =====
@database/06_auditoria.sql

PROMPT
PROMPT ===== INSTALACION TERMINADA SIN ERRORES =====
SPOOL OFF
EXIT SUCCESS
