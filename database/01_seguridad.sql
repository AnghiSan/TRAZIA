-- ============================================================================
-- FASE 1: SEGURIDAD, TABLESPACES, ROLES Y USUARIOS DEL SISTEMA (TRAZIA)
-- Se conecta como SYSTEM en la PDB FREEPDB1
-- Cambio respecto al documento: la ruta de los datafiles se calcula sola
-- (la carpeta donde ya estan los datafiles de FREEPDB1), para que no queden
-- en $ORACLE_HOME/dbs.
-- ============================================================================
CONNECT system/"&&SYSTEM_PWD"@&&DB_CONN

-- 1. TABLESPACES DEDICADOS PARA DATOS E INDICES
DECLARE
    v_dir VARCHAR2(500);
BEGIN
    SELECT SUBSTR(file_name, 1, INSTR(file_name, '/', -1))
      INTO v_dir
      FROM dba_data_files
     WHERE tablespace_name = 'SYSTEM'
       AND ROWNUM = 1;
    DBMS_OUTPUT.PUT_LINE('Carpeta de datafiles: ' || v_dir);

    EXECUTE IMMEDIATE 'CREATE TABLESPACE TBS_TRAZIA_DATA
        DATAFILE ''' || v_dir || 'tbs_trazia_data01.dbf'' SIZE 200M
        AUTOEXTEND ON NEXT 50M MAXSIZE 2G
        EXTENT MANAGEMENT LOCAL AUTOALLOCATE';

    EXECUTE IMMEDIATE 'CREATE TABLESPACE TBS_TRAZIA_IDX
        DATAFILE ''' || v_dir || 'tbs_trazia_idx01.dbf'' SIZE 100M
        AUTOEXTEND ON NEXT 25M MAXSIZE 1G
        EXTENT MANAGEMENT LOCAL AUTOALLOCATE';
END;
/

-- 2. PERFIL DE CONTRASENAS PARA EL PERSONAL (RS-03, CIS Oracle Benchmark)
CREATE PROFILE PRF_TRAZIA LIMIT
    FAILED_LOGIN_ATTEMPTS 5          -- 5 claves incorrectas ...
    PASSWORD_LOCK_TIME    15/1440    -- ... bloquean la cuenta 15 minutos
    PASSWORD_LIFE_TIME    180
    PASSWORD_GRACE_TIME   7
    PASSWORD_REUSE_MAX    5
    PASSWORD_REUSE_TIME   365
    SESSIONS_PER_USER     10
    IDLE_TIME             60
    PASSWORD_VERIFY_FUNCTION ORA12C_STRONG_VERIFY_FUNCTION;
-- CIS 3.x: claves complejas (ORA12C_STRONG_VERIFY_FUNCTION: minimo 9 caracteres, 2 mayusculas, 2 minusculas, 2 numeros y 2 simbolos)

-- Perfil de las cuentas TECNICAS (duena del esquema y portal): clave compleja, sin bloqueo por
-- intentos (evita que un atacante deje la web sin servicio) y la duena queda BLOQUEADA al terminar
-- la instalacion (nadie inicia sesion con ella; sus paquetes funcionan igual).
CREATE PROFILE PRF_TRAZIA_TECNICO LIMIT
    FAILED_LOGIN_ATTEMPTS UNLIMITED
    PASSWORD_LIFE_TIME    UNLIMITED
    PASSWORD_REUSE_MAX    5
    PASSWORD_REUSE_TIME   365
    PASSWORD_VERIFY_FUNCTION ORA12C_STRONG_VERIFY_FUNCTION;

-- 3. LOS UNICOS 5 ROLES DE TRAZIA (Minimo privilegio; los permisos sobre objetos van en la fase 4)
--    ROL_EMPLEADO    playero: registra cargas con huella en SU estacion
--    ROL_ESTACION    cuenta de la estacion: registra personas, huellas, vehiculos y recepciones
--    ROL_SUPERVISOR  uno por estacion: revisa alertas, bloquea/desbloquea, resuelve solicitudes
--    ROL_AUDITORIA   solo lectura, datos personales enmascarados, historial
--    ROL_DBA_TRAZIA   administrador de la base: catalogos, reglas, estaciones, cuentas del personal
CREATE ROLE ROL_EMPLEADO;
CREATE ROLE ROL_ESTACION;
CREATE ROLE ROL_SUPERVISOR;
CREATE ROLE ROL_AUDITORIA;
CREATE ROLE ROL_DBA_TRAZIA;
GRANT CREATE SESSION TO ROL_EMPLEADO, ROL_ESTACION, ROL_SUPERVISOR, ROL_AUDITORIA, ROL_DBA_TRAZIA;

-- 4. USUARIO PROPIETARIO DEL ESQUEMA (DDL y logica PL/SQL). Nadie entra con el a la web.
CREATE USER TRAZIA_OWNER IDENTIFIED BY "&&OWNER_PWD"
    DEFAULT TABLESPACE TBS_TRAZIA_DATA
    TEMPORARY TABLESPACE TEMP
    QUOTA UNLIMITED ON TBS_TRAZIA_DATA
    QUOTA UNLIMITED ON TBS_TRAZIA_IDX
    PROFILE PRF_TRAZIA_TECNICO;
GRANT CREATE SESSION, CREATE TABLE, CREATE VIEW, CREATE TRIGGER, CREATE PROCEDURE, CREATE SEQUENCE,
      CREATE MATERIALIZED VIEW, CREATE JOB TO TRAZIA_OWNER;
-- Para que pkg_admin.crear_personal cree la cuenta de Oracle de cada funcionario con SU rol
GRANT CREATE USER, ALTER USER TO TRAZIA_OWNER;
GRANT ROL_EMPLEADO, ROL_ESTACION, ROL_SUPERVISOR, ROL_AUDITORIA, ROL_DBA_TRAZIA TO TRAZIA_OWNER WITH ADMIN OPTION;
-- Oracle da cada rol a quien lo crea (SYSTEM); se lo quitamos: solo el personal tiene roles de TRAZIA
REVOKE ROL_EMPLEADO, ROL_ESTACION, ROL_SUPERVISOR, ROL_AUDITORIA, ROL_DBA_TRAZIA FROM SYSTEM;

-- 5. CUENTA TECNICA DEL PORTAL DEL USUARIO (sin rol): solo podra ejecutar pkg_portal,
--    que devuelve UNICAMENTE las cargas y solicitudes de la persona que inicio sesion.
CREATE USER TRAZIA_PORTAL IDENTIFIED BY "&&PORTAL_PWD"
    DEFAULT TABLESPACE TBS_TRAZIA_DATA TEMPORARY TABLESPACE TEMP PROFILE PRF_TRAZIA_TECNICO;
GRANT CREATE SESSION TO TRAZIA_PORTAL;

-- 6. MONITOREO: minimo privilegio. En vez de SELECT_CATALOG_ROLE (lectura de TODO el diccionario)
--    el DBA de TRAZIA recibe SELECT solo sobre las vistas que usa la pantalla de monitoreo.
--    Las vistas V$ pertenecen a SYS: solo SYS puede dar estos permisos (en la imagen gvenzl,
--    SYS y SYSTEM tienen la misma clave, ORACLE_PASSWORD).
CONNECT sys/"&&SYSTEM_PWD"@&&DB_CONN AS SYSDBA
BEGIN
    FOR v IN (SELECT COLUMN_VALUE AS vista FROM TABLE(sys.odcivarchar2list(
                'V_$CON_SYSMETRIC', 'V_$SYSMETRIC', 'V_$OSSTAT', 'V_$INSTANCE', 'V_$DATABASE', 'V_$SESSION',
                'V_$SYSTEM_EVENT', 'V_$SQLAREA', 'V_$SYSSTAT', 'V_$RESOURCE_LIMIT', 'V_$IOSTAT_FILE', 'V_$LOG',
                'DBA_TABLESPACE_USAGE_METRICS', 'DBA_TABLESPACES', 'DBA_DATA_FILES', 'DBA_TEMP_FILES'))) LOOP
        EXECUTE IMMEDIATE 'GRANT SELECT ON SYS.' || v.vista || ' TO ROL_DBA_TRAZIA';
    END LOOP;
END;
/
CONNECT system/"&&SYSTEM_PWD"@&&DB_CONN
