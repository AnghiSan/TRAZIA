-- ============================================================================
-- TRAZIA - DESINSTALAR
-- Borra todo lo de TRAZIA y tambien lo de la version anterior (SICAC).
-- Normalmente lo ejecuta deploy/instalar_bd.sh antes de instalar.
-- IMPORTANTE: detenga antes la web para que no queden sesiones abiertas.
-- DESTRUYE el esquema, los usuarios, los roles y los tablespaces de TRAZIA: NO es una
-- actualizacion. Si lo ejecuta a mano, SQL*Plus pide CONFIRMAR_BORRADO: escriba SI.
-- Si algo no se puede borrar, se detiene con error (ORA-20980) en vez de seguir a medias.
-- ============================================================================
WHENEVER SQLERROR EXIT FAILURE
CONNECT system/"&&SYSTEM_PWD"@&&DB_CONN
BEGIN
    IF UPPER('&&CONFIRMAR_BORRADO') <> 'SI' THEN
        RAISE_APPLICATION_ERROR(-20981, 'Desinstalacion cancelada: CONFIRMAR_BORRADO debe ser SI.');
    END IF;
END;
/
SET SERVEROUTPUT ON
DECLARE
    v_errores NUMBER := 0;
    v_quedan  NUMBER;
    PROCEDURE ejecutar (p_sql VARCHAR2, p_tolerar VARCHAR2 DEFAULT NULL) IS
    BEGIN
        EXECUTE IMMEDIATE p_sql;
        DBMS_OUTPUT.PUT_LINE('OK: ' || p_sql);
    EXCEPTION
        WHEN OTHERS THEN
            -- p_tolerar: codigos que son normales (por ejemplo, una sesion que ya se cerro sola)
            IF p_tolerar IS NOT NULL AND INSTR(p_tolerar, TO_CHAR(SQLCODE)) > 0 THEN
                DBMS_OUTPUT.PUT_LINE('(sin efecto) ' || SQLERRM);
            ELSE
                v_errores := v_errores + 1;
                DBMS_OUTPUT.PUT_LINE('ERROR ' || SQLERRM || ' en: ' || p_sql);
            END IF;
    END;
    -- DROP USER puede chocar con una sesion recien cerrada que Oracle aun limpia (ORA-04021,
    -- ORA-01940): se reintenta hasta 6 veces con 10 s de espera antes de darlo por fallido.
    PROCEDURE borrar_usuario (p_usuario VARCHAR2) IS
    BEGIN
        FOR intento IN 1 .. 6 LOOP
            BEGIN
                EXECUTE IMMEDIATE 'DROP USER ' || p_usuario || ' CASCADE';
                DBMS_OUTPUT.PUT_LINE('OK: DROP USER ' || p_usuario || ' CASCADE');
                RETURN;
            EXCEPTION
                WHEN OTHERS THEN
                    IF SQLCODE IN (-4021, -1940) AND intento < 6 THEN
                        DBMS_OUTPUT.PUT_LINE('(espera) ' || p_usuario || ': ' || SQLERRM || ' - reintento ' || intento);
                        DBMS_SESSION.SLEEP(10);
                    ELSE
                        v_errores := v_errores + 1;
                        DBMS_OUTPUT.PUT_LINE('ERROR ' || SQLERRM || ' en: DROP USER ' || p_usuario);
                        RETURN;
                    END IF;
            END;
        END LOOP;
    END;
BEGIN
    -- cerrar sesiones abiertas (TRAZIA y la version anterior SICAC)
    FOR s IN (SELECT sid, serial# FROM v$session
               WHERE username IN (SELECT username FROM dba_users WHERE profile IN ('PRF_TRAZIA', 'PRF_SICAC'))
                  OR username IN ('TRAZIA_OWNER', 'TRAZIA_PORTAL', 'SICAC_OWNER', 'SICAC_APP_USER',
                                  'SICAC_AUDITOR_USER', 'SICAC_PORTAL')) LOOP
        ejecutar('ALTER SYSTEM KILL SESSION ''' || s.sid || ',' || s.serial# || ''' IMMEDIATE', '-30,-31');
    END LOOP;
    -- el job nocturno puede estar corriendo: se detiene y se borra antes que el esquema
    FOR j IN (SELECT owner, job_name FROM dba_scheduler_jobs WHERE owner IN ('TRAZIA_OWNER', 'SICAC_OWNER')
                 OR (owner = 'SYSTEM' AND job_name = 'TRAZIA_PURGA_AUDITORIA')) LOOP
        BEGIN
            DBMS_SCHEDULER.DROP_JOB(j.owner || '.' || j.job_name, force => TRUE);
            DBMS_OUTPUT.PUT_LINE('OK: job ' || j.job_name || ' borrado');
        EXCEPTION WHEN OTHERS THEN
            v_errores := v_errores + 1;
            DBMS_OUTPUT.PUT_LINE('ERROR ' || SQLERRM || ' al borrar el job ' || j.job_name);
        END;
    END LOOP;
    -- politicas de auditoria (solo las que existen)
    FOR p IN (SELECT DISTINCT policy_name, entity_name, enabled_option FROM audit_unified_enabled_policies
               WHERE policy_name LIKE 'POL\_TRAZIA%' ESCAPE '\' OR policy_name LIKE 'POL\_SICAC%' ESCAPE '\') LOOP
        IF p.entity_name = 'ALL USERS' THEN
            ejecutar('NOAUDIT POLICY ' || p.policy_name);
        ELSIF p.enabled_option LIKE '%GRANTED ROLE%' THEN
            ejecutar('NOAUDIT POLICY ' || p.policy_name || ' BY USERS WITH GRANTED ROLES ' || p.entity_name);
        ELSE
            ejecutar('NOAUDIT POLICY ' || p.policy_name || ' BY ' || p.entity_name);
        END IF;
    END LOOP;
    FOR p IN (SELECT DISTINCT policy_name FROM audit_unified_policies
               WHERE policy_name LIKE 'POL\_TRAZIA%' ESCAPE '\' OR policy_name LIKE 'POL\_SICAC%' ESCAPE '\') LOOP
        ejecutar('DROP AUDIT POLICY ' || p.policy_name);
    END LOOP;
    -- cuentas del personal (perfil PRF_TRAZIA o el antiguo PRF_SICAC) y cuentas tecnicas
    FOR u IN (SELECT username FROM dba_users
               WHERE profile IN ('PRF_TRAZIA', 'PRF_SICAC')
                  OR username IN ('TRAZIA_PORTAL', 'TRAZIA_OWNER', 'SICAC_APP_USER', 'SICAC_AUDITOR_USER',
                                  'SICAC_PORTAL', 'SICAC_OWNER')
               ORDER BY CASE WHEN username LIKE '%OWNER' THEN 1 ELSE 0 END) LOOP
        borrar_usuario(u.username);
    END LOOP;
    FOR r IN (SELECT role FROM dba_roles WHERE role IN ('ROL_EMPLEADO', 'ROL_ESTACION', 'ROL_SUPERVISOR',
              'ROL_AUDITORIA', 'ROL_DBA_TRAZIA', 'ROL_DBA_SICAC', 'ROL_SICAC_APP', 'ROL_SICAC_AUDITOR')) LOOP
        ejecutar('DROP ROLE ' || r.role);
    END LOOP;
    FOR p IN (SELECT DISTINCT profile FROM dba_profiles WHERE profile IN ('PRF_TRAZIA', 'PRF_TRAZIA_TECNICO', 'PRF_SICAC')) LOOP
        ejecutar('DROP PROFILE ' || p.profile || ' CASCADE');
    END LOOP;
    FOR t IN (SELECT tablespace_name FROM dba_tablespaces WHERE tablespace_name IN
              ('TBS_TRAZIA_IDX', 'TBS_TRAZIA_DATA', 'TBS_SICAC_IDX', 'TBS_SICAC_DATA')) LOOP
        ejecutar('DROP TABLESPACE ' || t.tablespace_name || ' INCLUDING CONTENTS AND DATAFILES');
    END LOOP;
    -- comprobacion final: no debe quedar nada
    SELECT (SELECT COUNT(*) FROM dba_users WHERE username IN ('TRAZIA_OWNER', 'TRAZIA_PORTAL') OR profile = 'PRF_TRAZIA')
         + (SELECT COUNT(*) FROM dba_roles WHERE role LIKE 'ROL\_%' ESCAPE '\')
         + (SELECT COUNT(*) FROM dba_tablespaces WHERE tablespace_name LIKE 'TBS\_TRAZIA%' ESCAPE '\')
         + (SELECT COUNT(*) FROM audit_unified_policies WHERE policy_name LIKE 'POL\_TRAZIA%' ESCAPE '\')
      INTO v_quedan FROM dual;
    IF v_errores > 0 OR v_quedan > 0 THEN
        RAISE_APPLICATION_ERROR(-20980, 'La desinstalacion no termino: ' || v_errores || ' error(es), '
                                || v_quedan || ' objeto(s) de TRAZIA siguen en la base. Revise los mensajes ERROR.');
    END IF;
    DBMS_OUTPUT.PUT_LINE('Desinstalacion completa: no queda nada de TRAZIA.');
END;
/
