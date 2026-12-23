-- ============================================================================
-- TRAZIA - FASE 6: AUDITORIA PROPIA DE ORACLE (Unified Auditing), como SYSTEM
-- Se ejecuta DESPUES de cargar los datos (asi la carga masiva no llena la auditoria).
-- Si algo falla, la instalacion se DETIENE (WHENEVER SQLERROR EXIT): no hay "AVISO".
--
-- Politicas:
--   pol_trazia_sesiones      inicio y cierre de sesion del personal (usuarios con roles TRAZIA)
--                            y de la cuenta tecnica del portal TRAZIA_PORTAL (no tiene rol, se audita por usuario)
--   pol_trazia_logon_fallido intentos de inicio de sesion fallidos de cualquier usuario
--   pol_trazia_dml_criticos  INSERT/UPDATE/DELETE en tablas criticas (cualquier usuario)
--   pol_trazia_cuentas       cuentas, roles, permisos y perfiles (cualquier usuario)
--   pol_trazia_admin         DDL y ejecucion de paquetes de administracion y supervision
--   pol_trazia_lectura_sensible  SELECT de datos personales (PERSONA, HUELLA_DIGITAL, FUNCIONARIO y la
--                            vista enmascarada) hecho por el personal y el portal. Alcance pequenio a proposito:
--                            no se auditan lecturas de catalogos ni de cargas (volumen alto, sin datos personales).
-- Los roles operativos NO tienen AUDIT_ADMIN ni permisos sobre AUDSYS: no pueden
-- borrar ni cambiar la auditoria. ROL_AUDITORIA solo la LEE (AUDIT_VIEWER).
--
-- Consultar:
--   SELECT event_timestamp, dbusername, action_name, object_name, return_code
--     FROM unified_audit_trail WHERE unified_audit_policies LIKE '%TRAZIA%'
--    ORDER BY event_timestamp DESC FETCH FIRST 50 ROWS ONLY;
-- ============================================================================
CONNECT system/"&&SYSTEM_PWD"@&&DB_CONN
SET SERVEROUTPUT ON

CREATE AUDIT POLICY pol_trazia_sesiones ACTIONS LOGON, LOGOFF;
AUDIT POLICY pol_trazia_sesiones BY USERS WITH GRANTED ROLES
    ROL_EMPLEADO, ROL_ESTACION, ROL_SUPERVISOR, ROL_AUDITORIA, ROL_DBA_TRAZIA;
-- La cuenta tecnica del portal no tiene rol: se agrega por nombre de usuario
AUDIT POLICY pol_trazia_sesiones BY TRAZIA_PORTAL;

CREATE AUDIT POLICY pol_trazia_logon_fallido ACTIONS LOGON;
AUDIT POLICY pol_trazia_logon_fallido WHENEVER NOT SUCCESSFUL;

CREATE AUDIT POLICY pol_trazia_dml_criticos ACTIONS
    INSERT ON TRAZIA_OWNER.CARGA,                UPDATE ON TRAZIA_OWNER.CARGA,                DELETE ON TRAZIA_OWNER.CARGA,
    INSERT ON TRAZIA_OWNER.ALERTA,               UPDATE ON TRAZIA_OWNER.ALERTA,               DELETE ON TRAZIA_OWNER.ALERTA,
    INSERT ON TRAZIA_OWNER.PERSONA,              UPDATE ON TRAZIA_OWNER.PERSONA,              DELETE ON TRAZIA_OWNER.PERSONA,
    INSERT ON TRAZIA_OWNER.VEHICULO,             UPDATE ON TRAZIA_OWNER.VEHICULO,             DELETE ON TRAZIA_OWNER.VEHICULO,
    INSERT ON TRAZIA_OWNER.HUELLA_DIGITAL,       UPDATE ON TRAZIA_OWNER.HUELLA_DIGITAL,       DELETE ON TRAZIA_OWNER.HUELLA_DIGITAL,
    INSERT ON TRAZIA_OWNER.FUNCIONARIO,          UPDATE ON TRAZIA_OWNER.FUNCIONARIO,          DELETE ON TRAZIA_OWNER.FUNCIONARIO,
    INSERT ON TRAZIA_OWNER.REGLA_DETECCION,      UPDATE ON TRAZIA_OWNER.REGLA_DETECCION,      DELETE ON TRAZIA_OWNER.REGLA_DETECCION,
    INSERT ON TRAZIA_OWNER.SUBVENCION_COMBUSTIBLE, UPDATE ON TRAZIA_OWNER.SUBVENCION_COMBUSTIBLE, DELETE ON TRAZIA_OWNER.SUBVENCION_COMBUSTIBLE,
    INSERT ON TRAZIA_OWNER.SOLICITUD_DESBLOQUEO, UPDATE ON TRAZIA_OWNER.SOLICITUD_DESBLOQUEO, DELETE ON TRAZIA_OWNER.SOLICITUD_DESBLOQUEO,
    UPDATE ON TRAZIA_OWNER.HISTORIAL,            DELETE ON TRAZIA_OWNER.HISTORIAL;
AUDIT POLICY pol_trazia_dml_criticos;

CREATE AUDIT POLICY pol_trazia_cuentas ACTIONS
    CREATE USER, ALTER USER, DROP USER, CREATE ROLE, ALTER ROLE, DROP ROLE,
    GRANT, REVOKE, CREATE PROFILE, ALTER PROFILE, DROP PROFILE;
AUDIT POLICY pol_trazia_cuentas;

CREATE AUDIT POLICY pol_trazia_admin ACTIONS
    ALTER TABLE, DROP TABLE, TRUNCATE TABLE, CREATE TRIGGER, ALTER TRIGGER, DROP TRIGGER,
    CREATE PROCEDURE, DROP PROCEDURE, CREATE PACKAGE BODY, DROP PACKAGE, DROP PACKAGE BODY,
    EXECUTE ON TRAZIA_OWNER.PKG_ADMIN, EXECUTE ON TRAZIA_OWNER.PKG_SUPERVISION,
    EXECUTE ON TRAZIA_OWNER.PR_GENERAR_ALERTAS_EXCESO;
AUDIT POLICY pol_trazia_admin;

-- Lecturas de datos personales. Incluye las lecturas que hacen los paquetes (pkg_operacion,
-- pkg_portal...) en nombre del usuario conectado: el registro guarda el usuario de la sesion
-- (DBUSERNAME) y, en el portal, el CI del usuario en CLIENT_IDENTIFIER.
CREATE AUDIT POLICY pol_trazia_lectura_sensible ACTIONS
    SELECT ON TRAZIA_OWNER.PERSONA, SELECT ON TRAZIA_OWNER.HUELLA_DIGITAL,
    SELECT ON TRAZIA_OWNER.FUNCIONARIO, SELECT ON TRAZIA_OWNER.VW_PERSONA_ENMASCARADA;
AUDIT POLICY pol_trazia_lectura_sensible BY USERS WITH GRANTED ROLES
    ROL_EMPLEADO, ROL_ESTACION, ROL_SUPERVISOR, ROL_AUDITORIA, ROL_DBA_TRAZIA;
AUDIT POLICY pol_trazia_lectura_sensible BY TRAZIA_PORTAL;

-- La auditoria solo la LEE el rol de auditoria
GRANT AUDIT_VIEWER TO ROL_AUDITORIA;

-- La cuenta duena del esquema queda BLOQUEADA: nadie inicia sesion con ella
-- (sus paquetes y la tarea nocturna funcionan igual). Para reinstalar se usa SYSTEM.
ALTER USER TRAZIA_OWNER ACCOUNT LOCK;

-- ---------------------------------------------------------------------------
-- VERIFICACION (si algo no cuadra, se detiene con error)
-- ---------------------------------------------------------------------------
DECLARE
    v NUMBER;
BEGIN
    SELECT COUNT(DISTINCT policy_name) INTO v FROM audit_unified_enabled_policies
     WHERE policy_name LIKE 'POL\_TRAZIA\_%' ESCAPE '\';
    IF v <> 6 THEN
        RAISE_APPLICATION_ERROR(-20900, 'Auditoria: se esperaban 6 politicas activas y hay ' || v);
    END IF;
    -- ningun rol o usuario de TRAZIA puede administrar la auditoria
    SELECT COUNT(*) INTO v FROM dba_role_privs
     WHERE granted_role IN ('AUDIT_ADMIN', 'DBA', 'DATAPUMP_EXP_FULL_DATABASE', 'DATAPUMP_IMP_FULL_DATABASE')
       AND (grantee LIKE 'ROL\_%' ESCAPE '\' OR grantee IN ('TRAZIA_OWNER', 'TRAZIA_PORTAL')
            OR grantee IN (SELECT username FROM dba_users WHERE profile = 'PRF_TRAZIA'));
    IF v > 0 THEN
        RAISE_APPLICATION_ERROR(-20901, 'Auditoria: un rol o cuenta de TRAZIA tiene un rol de administracion de auditoria');
    END IF;
    SELECT COUNT(*) INTO v FROM dba_sys_privs
     WHERE privilege IN ('AUDIT SYSTEM', 'AUDIT ANY')
       AND (grantee LIKE 'ROL\_%' ESCAPE '\' OR grantee IN ('TRAZIA_OWNER', 'TRAZIA_PORTAL'));
    IF v > 0 THEN
        RAISE_APPLICATION_ERROR(-20902, 'Auditoria: un rol o cuenta de TRAZIA puede cambiar la auditoria');
    END IF;
    -- la cuenta del portal tambien queda auditada al iniciar sesion
    SELECT COUNT(*) INTO v FROM audit_unified_enabled_policies
     WHERE policy_name = 'POL_TRAZIA_SESIONES' AND entity_name = 'TRAZIA_PORTAL';
    IF v = 0 THEN
        RAISE_APPLICATION_ERROR(-20903, 'Auditoria: TRAZIA_PORTAL no esta en la politica de sesiones');
    END IF;
    DBMS_OUTPUT.PUT_LINE('Auditoria verificada: 6 politicas activas, sin privilegios de administracion para TRAZIA.');
END;
/

COLUMN policy_name FORMAT A28
COLUMN entity_name FORMAT A30
COLUMN enabled_option FORMAT A16
SELECT policy_name, enabled_option, entity_name, success, failure
  FROM audit_unified_enabled_policies WHERE policy_name LIKE 'POL\_TRAZIA%' ESCAPE '\' ORDER BY 1, 3;

-- Los unicos roles de TRAZIA son estos 5
COLUMN role FORMAT A20
SELECT role FROM dba_roles WHERE role LIKE 'ROL\_%' ESCAPE '\' ORDER BY role;
PROMPT La cuenta TRAZIA_PORTAL no tiene rol: solo EXECUTE sobre pkg_portal.
