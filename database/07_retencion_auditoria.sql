-- ============================================================================
-- TRAZIA - RETENCION DE LA AUDITORIA DE ORACLE (opcional, como SYSTEM)
-- Politica (docs/seguridad/matriz_controles.md, seccion 4): la auditoria unificada se guarda
-- 365 dias. Este script crea el job TRAZIA_PURGA_AUDITORIA, que cada dia mueve la marca de
-- archivo a "hoy - 365 dias" y borra solo los registros mas viejos que esa marca.
-- Antes de borrar, exporte lo que deba conservarse mas tiempo (por ejemplo a un CSV firmado).
-- Ejecutar (desde la raiz, con Oracle encendido):
--   docker exec -i trazia-oracle sqlplus -s system/<clave>@localhost:1521/FREEPDB1 < database/07_retencion_auditoria.sql
-- Deshacer:  EXEC DBMS_SCHEDULER.DROP_JOB('TRAZIA_PURGA_AUDITORIA', TRUE);
-- ============================================================================
WHENEVER SQLERROR EXIT FAILURE
SET SERVEROUTPUT ON
BEGIN
    FOR j IN (SELECT job_name FROM user_scheduler_jobs WHERE job_name = 'TRAZIA_PURGA_AUDITORIA') LOOP
        DBMS_SCHEDULER.DROP_JOB(j.job_name, TRUE);
    END LOOP;
    DBMS_SCHEDULER.CREATE_JOB(
        job_name        => 'TRAZIA_PURGA_AUDITORIA',
        job_type        => 'PLSQL_BLOCK',
        job_action      => q'[BEGIN
            DBMS_AUDIT_MGMT.SET_LAST_ARCHIVE_TIMESTAMP(
                audit_trail_type  => DBMS_AUDIT_MGMT.AUDIT_TRAIL_UNIFIED,
                last_archive_time => SYSTIMESTAMP - NUMTODSINTERVAL(365, 'DAY'));
            DBMS_AUDIT_MGMT.CLEAN_AUDIT_TRAIL(
                audit_trail_type        => DBMS_AUDIT_MGMT.AUDIT_TRAIL_UNIFIED,
                use_last_arch_timestamp => TRUE);
        END;]',
        repeat_interval => 'FREQ=DAILY;BYHOUR=3;BYMINUTE=30',
        enabled         => TRUE,
        comments        => 'TRAZIA: borra auditoria unificada de mas de 365 dias');
    DBMS_OUTPUT.PUT_LINE('Job TRAZIA_PURGA_AUDITORIA creado: retencion de 365 dias, todos los dias 03:30.');
END;
/
SELECT job_name, state, TO_CHAR(next_run_date, 'DD/MM/YYYY HH24:MI') AS proxima
  FROM user_scheduler_jobs WHERE job_name = 'TRAZIA_PURGA_AUDITORIA';
EXIT
