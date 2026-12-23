#!/usr/bin/env bash
# TRAZIA - restaura un respaldo hecho con backup.sh.  Uso: bash deploy/restaurar.sh backups/trazia_XXXX.dmp
# Borra el esquema TRAZIA_OWNER actual y lo vuelve a crear desde el respaldo (impdp).
# Requiere que la base ya tenga los roles y cuentas de TRAZIA (instalar_bd.sh).
# Detiene la web durante la restauracion y la vuelve a encender al final.
# Se DETIENE con error si: impdp falla, el registro de impdp tiene errores no admitidos,
# quedan objetos invalidos, falta el job nocturno o los permisos de los roles, o los conteos
# por tabla no coinciden con los del respaldo (archivo .conteos).
set -euo pipefail
cd "$(dirname "$0")/.."
[ $# -eq 1 ] && [ -f "$1" ] || { echo "Uso: bash deploy/restaurar.sh backups/trazia_AAAAMMDD_HHMM.dmp"; exit 1; }
set -a; . ./.env; set +a
CONT=${ORACLE_CONTAINER:-trazia-oracle}
ARCH=$(basename "$1")
CONTEOS="${1%.dmp}.conteos"
CONN="system/${ORACLE_PASSWORD}@localhost:1521/FREEPDB1"
mkdir -p evidence
WEB=0
if [ "$(docker inspect -f '{{.State.Running}}' trazia-app 2>/dev/null)" = "true" ]; then
    echo "-> Deteniendo la web durante la restauracion"; docker stop trazia-app >/dev/null; WEB=1
fi
RUTA=$(echo "SET HEADING OFF FEEDBACK OFF
SELECT directory_path FROM dba_directories WHERE directory_name='DATA_PUMP_DIR';" | docker exec -i "$CONT" sqlplus -s "$CONN" | tr -d ' \r' | grep /)
docker cp "$1" "$CONT:$RUTA/$ARCH" >/dev/null
docker exec -u 0 "$CONT" chown oracle "$RUTA/$ARCH" 2>/dev/null || true
echo "-> Borrando el esquema actual..."
docker exec -i "$CONT" sqlplus -s "$CONN" > /tmp/trazia_restaurar.out <<SQL
WHENEVER SQLERROR EXIT FAILURE
BEGIN
  FOR s IN (SELECT sid, serial# FROM v\$session WHERE username = 'TRAZIA_OWNER'
               OR username IN (SELECT username FROM dba_users WHERE profile = 'PRF_TRAZIA')
               OR username = 'TRAZIA_PORTAL') LOOP
    BEGIN
      EXECUTE IMMEDIATE 'ALTER SYSTEM KILL SESSION ''' || s.sid || ',' || s.serial# || ''' IMMEDIATE';
    EXCEPTION WHEN OTHERS THEN IF SQLCODE NOT IN (-30, -31) THEN RAISE; END IF;
    END;
  END LOOP;
END;
/
DROP USER TRAZIA_OWNER CASCADE;
EXIT
SQL
echo "-> Importando $ARCH ..."
echo "userid=\"${CONN}\"" | docker exec -i "$CONT" bash -c "cat > /tmp/dp_$$.par"
set +e
docker exec "$CONT" impdp parfile=/tmp/dp_$$.par directory=DATA_PUMP_DIR dumpfile=$ARCH logfile=restaurar_${ARCH%.dmp}.log \
    > /tmp/trazia_restaurar.out 2>&1
RC=$?
set -e
docker exec "$CONT" rm -f /tmp/dp_$$.par "$RUTA/$ARCH"
cp /tmp/trazia_restaurar.out evidence/restauracion_impdp.log
tail -3 /tmp/trazia_restaurar.out
# impdp: 0 = sin problemas; 5 = terminado con advertencias. Con 5 se revisa cada error del registro.
# Admitidos: ORA-31684 (el objeto ya existe, p. ej. el usuario) y ORA-39082 (objeto creado con
# advertencias de compilacion: se recompila abajo). Cualquier otro error detiene la restauracion.
if [ $RC -ne 0 ] && [ $RC -ne 5 ]; then echo "ERROR en la restauracion (impdp codigo $RC)"; exit 1; fi
OTROS=$(grep -oE "ORA-[0-9]{5}" /tmp/trazia_restaurar.out | sort -u | grep -vE "ORA-(31684|39082)" || true)
if [ -n "$OTROS" ]; then
    echo "ERROR: impdp informo errores no admitidos: $OTROS (ver evidence/restauracion_impdp.log)"; exit 1
fi
echo "-> Recompilando y verificando..."
docker exec -i "$CONT" sqlplus -s "$CONN" > /tmp/trazia_verif.out <<'SQL'
WHENEVER SQLERROR EXIT FAILURE
SET FEEDBACK OFF SERVEROUTPUT ON
EXEC DBMS_UTILITY.COMPILE_SCHEMA('TRAZIA_OWNER', FALSE);
EXEC DBMS_MVIEW.REFRESH('TRAZIA_OWNER.MV_CONSUMO_DIARIO_ESTACION', 'C');
ALTER USER TRAZIA_OWNER ACCOUNT LOCK;
DECLARE
  v NUMBER;
BEGIN
  SELECT COUNT(*) INTO v FROM dba_objects WHERE owner = 'TRAZIA_OWNER' AND status <> 'VALID';
  DBMS_OUTPUT.PUT_LINE('Objetos invalidos: ' || v);
  IF v > 0 THEN RAISE_APPLICATION_ERROR(-20970, 'Hay objetos invalidos tras restaurar'); END IF;
  SELECT COUNT(*) INTO v FROM dba_scheduler_jobs WHERE owner = 'TRAZIA_OWNER' AND job_name = 'TRAZIA_PROCESO_NOCTURNO';
  DBMS_OUTPUT.PUT_LINE('Job nocturno: ' || v);
  IF v = 0 THEN RAISE_APPLICATION_ERROR(-20971, 'Falta el job TRAZIA_PROCESO_NOCTURNO'); END IF;
  SELECT COUNT(*) INTO v FROM dba_tab_privs WHERE owner = 'TRAZIA_OWNER' AND grantee LIKE 'ROL\_%' ESCAPE '\';
  DBMS_OUTPUT.PUT_LINE('Permisos de los roles sobre objetos: ' || v);
  IF v < 50 THEN RAISE_APPLICATION_ERROR(-20972, 'Faltan permisos de los roles'); END IF;
  FOR t IN (SELECT table_name FROM dba_tables WHERE owner = 'TRAZIA_OWNER' ORDER BY 1) LOOP
    EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM TRAZIA_OWNER."' || t.table_name || '"' INTO v;
    DBMS_OUTPUT.PUT_LINE('FILAS ' || t.table_name || ' ' || v);
  END LOOP;
END;
/
EXIT
SQL
grep -v "^FILAS" /tmp/trazia_verif.out | grep -v "^$" || true
if [ -f "$CONTEOS" ]; then
    grep "^FILAS" /tmp/trazia_verif.out | sed 's/^FILAS //' | sort > /tmp/trazia_rest.cnt
    grep -v "^$" "$CONTEOS" | grep -v "MV_CONSUMO" | sort > /tmp/trazia_resp.cnt
    grep -v "MV_CONSUMO" /tmp/trazia_rest.cnt > /tmp/trazia_rest2.cnt
    if diff /tmp/trazia_resp.cnt /tmp/trazia_rest2.cnt > /tmp/trazia_dif.txt; then
        echo "Conteos por tabla: IGUALES al respaldo ($(wc -l < /tmp/trazia_resp.cnt) tablas)"
    else
        echo "ERROR: los conteos no coinciden con el respaldo:"; cat /tmp/trazia_dif.txt; exit 1
    fi
else
    echo "(no hay archivo .conteos para comparar: respaldo de una version anterior)"
fi
# Las politicas de auditoria sobre objetos (CARGA, PERSONA...) quedan sin efecto cuando se borra y
# se recrea el esquema: se vuelven a crear con database/06_auditoria.sql (probado: sin este paso,
# las lecturas de PERSONA dejaban de auditarse despues de restaurar).
echo "-> Volviendo a activar la auditoria de Oracle sobre las tablas restauradas..."
DIRA=/tmp/trazia_aud_$$
docker exec "$CONT" mkdir -p "$DIRA"
docker cp database/06_auditoria.sql "$CONT:$DIRA/06_auditoria.sql" >/dev/null
set +e
{ printf 'WHENEVER SQLERROR EXIT FAILURE\nSET VERIFY OFF\nDEFINE DB_CONN = "localhost:1521/FREEPDB1"\nDEFINE SYSTEM_PWD = "%s"\n' "$ORACLE_PASSWORD"
  printf 'CONNECT system/"&&SYSTEM_PWD"@&&DB_CONN\n'
  cat <<'SQL'
BEGIN
  FOR p IN (SELECT DISTINCT policy_name, entity_name, enabled_option FROM audit_unified_enabled_policies
             WHERE policy_name LIKE 'POL\_TRAZIA%' ESCAPE '\') LOOP
    IF p.entity_name = 'ALL USERS' THEN
      EXECUTE IMMEDIATE 'NOAUDIT POLICY ' || p.policy_name;
    ELSIF p.enabled_option LIKE '%GRANTED ROLE%' THEN
      EXECUTE IMMEDIATE 'NOAUDIT POLICY ' || p.policy_name || ' BY USERS WITH GRANTED ROLES ' || p.entity_name;
    ELSE
      EXECUTE IMMEDIATE 'NOAUDIT POLICY ' || p.policy_name || ' BY ' || p.entity_name;
    END IF;
  END LOOP;
  FOR p IN (SELECT policy_name FROM audit_unified_policies WHERE policy_name LIKE 'POL\_TRAZIA%' ESCAPE '\'
             GROUP BY policy_name) LOOP
    EXECUTE IMMEDIATE 'DROP AUDIT POLICY ' || p.policy_name;
  END LOOP;
END;
/
SQL
  printf '@%s/06_auditoria.sql\nEXIT\n' "$DIRA"
} | docker exec -i "$CONT" sqlplus -s /nolog > /tmp/trazia_aud.out 2>&1
RC=$?
set -e
docker exec "$CONT" rm -rf "$DIRA"
cp /tmp/trazia_aud.out evidence/restauracion_auditoria.log
if [ $RC -ne 0 ]; then
    echo "ERROR: no se pudo reactivar la auditoria (ver evidence/restauracion_auditoria.log)"
    grep -E "ORA-|SP2-" /tmp/trazia_aud.out | tail -5; exit 1
fi
grep "Auditoria verificada" /tmp/trazia_aud.out || true
if [ $WEB = 1 ]; then docker start trazia-app >/dev/null; echo "-> Web encendida de nuevo"; fi
echo "Restauracion terminada."
