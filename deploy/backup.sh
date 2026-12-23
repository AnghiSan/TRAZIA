#!/usr/bin/env bash
# TRAZIA - respaldo del esquema con Data Pump (expdp). Uso: bash deploy/backup.sh
# Deja en backups/: trazia_AAAAMMDD_HHMM.dmp, su .log y un .conteos (filas por tabla, para
# comprobar la restauracion).
# Politica de retencion: se guardan los ultimos TRAZIA_BACKUPS_MANTENER respaldos (7 por defecto);
# los mas viejos se borran. Los archivos quedan con permiso 600 (solo el duenio los lee).
# La carpeta backups/ NO se sube a GitHub (.gitignore): contiene datos. Para una copia fuera del
# servidor, copie el .dmp a un almacenamiento externo cifrado.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f .env ] || { echo "ERROR: falta .env (ejecute antes deploy/instalar_bd.sh)"; exit 1; }
set -a; . ./.env; set +a
CONT=${ORACLE_CONTAINER:-trazia-oracle}
MANTENER=${TRAZIA_BACKUPS_MANTENER:-7}
CONN="system/${ORACLE_PASSWORD}@localhost:1521/FREEPDB1"
NOMBRE=trazia_$(date +%Y%m%d_%H%M)
umask 077
mkdir -p backups
echo "-> Exportando el esquema TRAZIA_OWNER..."
docker exec "$CONT" bash -c "rm -f /opt/oracle/admin/FREE/dpdump/*/${NOMBRE}.* 2>/dev/null; true"
echo "userid=\"${CONN}\"" | docker exec -i "$CONT" bash -c "cat > /tmp/dp_$$.par"
docker exec "$CONT" expdp parfile=/tmp/dp_$$.par schemas=TRAZIA_OWNER directory=DATA_PUMP_DIR \
    dumpfile=${NOMBRE}.dmp logfile=${NOMBRE}.log > /tmp/trazia_backup.out 2>&1 || { docker exec "$CONT" rm -f /tmp/dp_$$.par; tail -20 /tmp/trazia_backup.out; exit 1; }
docker exec "$CONT" rm -f /tmp/dp_$$.par
RUTA=$(echo "SET HEADING OFF FEEDBACK OFF
SELECT directory_path FROM dba_directories WHERE directory_name='DATA_PUMP_DIR';" | docker exec -i "$CONT" sqlplus -s "$CONN" | tr -d ' \r' | grep /)
docker cp "$CONT:$RUTA/${NOMBRE}.dmp" backups/ >/dev/null
docker cp "$CONT:$RUTA/${NOMBRE}.log" backups/ >/dev/null
docker exec "$CONT" rm -f "$RUTA/${NOMBRE}.dmp"
# conteo exacto de filas por tabla en el momento del respaldo
docker exec -i "$CONT" sqlplus -s "$CONN" > backups/${NOMBRE}.conteos <<'SQL'
SET HEADING OFF FEEDBACK OFF PAGESIZE 0 SERVEROUTPUT ON
BEGIN
  FOR t IN (SELECT table_name FROM dba_tables WHERE owner = 'TRAZIA_OWNER' ORDER BY 1) LOOP
    DECLARE n NUMBER; BEGIN
      EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM TRAZIA_OWNER."' || t.table_name || '"' INTO n;
      DBMS_OUTPUT.PUT_LINE(t.table_name || ' ' || n);
    END;
  END LOOP;
END;
/
SQL
chmod 600 backups/${NOMBRE}.*
grep -E "exported|successfully completed|completed with" backups/${NOMBRE}.log | tail -3
ls -lh backups/${NOMBRE}.dmp
# retencion
ls -1t backups/trazia_*.dmp 2>/dev/null | tail -n +$((MANTENER + 1)) | while read -r viejo; do
    rm -f "$viejo" "${viejo%.dmp}.log" "${viejo%.dmp}.conteos"; echo "   (retencion) borrado $viejo"
done
echo "Respaldo listo: backups/${NOMBRE}.dmp ($(grep -c . backups/${NOMBRE}.conteos) tablas contadas)"
