#!/usr/bin/env bash
# ============================================================================
# TRAZIA - instala (o reinstala desde cero) la base de datos en el contenedor Oracle.
# Uso, desde la carpeta del proyecto:   bash deploy/instalar_bd.sh
#   1. Si no existe .env, lo crea con claves aleatorias.
#   2. Si el contenedor no existe, lo crea con docker compose (volumen persistente).
#   3. Espera a que Oracle este listo, borra TRAZIA (y el SICAC anterior) e instala todo.
#   4. Si algo falla, se detiene y muestra el error. El registro queda en evidence/instalacion.log
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."
RAIZ=$(pwd)

# Verificacion previa: el repositorio debe tener su estructura completa (una sola raiz)
FALTAN=""
for f in .env.example docker-compose.yml database/00_instalar.sql database/01_seguridad.sql database/02_tablas.sql \
         database/03_plsql.sql database/04_vistas_permisos.sql database/05_analitica.sql database/06_auditoria.sql \
         database/99_desinstalar.sql database/verificar_objetos.sql data/10_datos_base.sql \
         data/11_generador_datos.sql data/12_validacion_datos.sql app/app.py app/Dockerfile app/templates/base.html; do
    [ -f "$f" ] || FALTAN="$FALTAN $f"
done
if [ -n "$FALTAN" ]; then
    echo "ERROR: faltan archivos en $RAIZ:$FALTAN"
    echo "Este script se ejecuta desde la carpeta raiz de TRAZIA (la que tiene app/, database/, data/, deploy/)."
    exit 1
fi

clave() {   # clave aleatoria que cumple la politica de Oracle (ORA12C_STRONG_VERIFY_FUNCTION)
    local a b c
    a=$(LC_ALL=C tr -dc 'a-z' </dev/urandom | head -c 5)
    b=$(LC_ALL=C tr -dc 'A-Z' </dev/urandom | head -c 4)
    c=$(LC_ALL=C tr -dc '0-9' </dev/urandom | head -c 4)
    echo "${b}${a}${c}#_"
}

if [ ! -f .env ]; then
    echo "-> Creando .env con claves aleatorias (guardelo, no lo suba a GitHub)"
    sed -e "s|^ORACLE_PASSWORD=.*|ORACLE_PASSWORD=$(clave)|" \
        -e "s|^TRAZIA_OWNER_PWD=.*|TRAZIA_OWNER_PWD=$(clave)|" \
        -e "s|^TRAZIA_PORTAL_PWD=.*|TRAZIA_PORTAL_PWD=$(clave)|" \
        -e "s|^TRAZIA_DEMO_PWD=.*|TRAZIA_DEMO_PWD=$(clave)|" \
        -e "s|^TRAZIA_PORTAL_DEMO_PWD=.*|TRAZIA_PORTAL_DEMO_PWD=$(clave)|" \
        -e "s|^FLASK_SECRET_KEY=.*|FLASK_SECRET_KEY=$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')|" \
        .env.example > .env
    chmod 600 .env
    # Si ya tiene descargada la imagen gvenzl/oracle-free:latest, se reutiliza (evita bajar 4 GB otra vez)
    if ! docker image inspect gvenzl/oracle-free:23.26.4 >/dev/null 2>&1 && \
         docker image inspect gvenzl/oracle-free:latest >/dev/null 2>&1; then
        sed -i "s|^ORACLE_IMAGE=.*|ORACLE_IMAGE=gvenzl/oracle-free:latest|" .env
        echo "-> Se usara la imagen ya descargada gvenzl/oracle-free:latest"
    fi
fi
set -a; . ./.env; set +a

for v in ORACLE_PASSWORD TRAZIA_OWNER_PWD TRAZIA_PORTAL_PWD TRAZIA_DEMO_PWD TRAZIA_PORTAL_DEMO_PWD; do
    if [ -z "${!v:-}" ]; then echo "ERROR: falta $v en .env"; exit 1; fi
    case "${!v}" in *'&'*|*'"'*|*"'"*|*' '*) echo "ERROR: $v no puede tener & , comillas ni espacios"; exit 1;; esac
done
CONT=${ORACLE_CONTAINER:-trazia-oracle}
DOCKER=${DOCKER:-docker}

if ! $DOCKER inspect "$CONT" >/dev/null 2>&1; then
    echo "-> El contenedor $CONT no existe: se crea con docker compose (la primera vez tarda)"
    $DOCKER compose up -d oracle
fi
if [ "$($DOCKER inspect -f '{{.State.Running}}' "$CONT")" != "true" ]; then
    $DOCKER start "$CONT" >/dev/null
fi

echo -n "-> Esperando a que Oracle este listo "
for i in $(seq 1 90); do
    if $DOCKER exec "$CONT" healthcheck.sh >/dev/null 2>&1; then echo " listo"; break; fi
    echo -n "."; sleep 5
    if [ "$i" = 90 ]; then echo; echo "ERROR: Oracle no esta listo. Revise: docker logs $CONT | tail -30"; exit 1; fi
done

DIR=/tmp/trazia_inst_$$
trap '$DOCKER exec "$CONT" rm -rf "$DIR" >/dev/null 2>&1 || true' EXIT
$DOCKER exec "$CONT" mkdir -p "$DIR"
$DOCKER cp database "$CONT:$DIR/database" >/dev/null
$DOCKER cp data "$CONT:$DIR/data" >/dev/null
# config.sql con las claves: solo existe dentro del contenedor mientras dura la instalacion
printf 'DEFINE DB_CONN = "localhost:1521/FREEPDB1"\nDEFINE SYSTEM_PWD = "%s"\nDEFINE OWNER_PWD = "%s"\nDEFINE PORTAL_PWD = "%s"\nDEFINE DEMO_PWD = "%s"\nDEFINE PORTAL_DEMO_PWD = "%s"\n' \
    "$ORACLE_PASSWORD" "$TRAZIA_OWNER_PWD" "$TRAZIA_PORTAL_PWD" "$TRAZIA_DEMO_PWD" "$TRAZIA_PORTAL_DEMO_PWD" \
    | $DOCKER exec -i "$CONT" bash -c "cat > $DIR/config.sql"

if [ "$($DOCKER inspect -f '{{.State.Running}}' trazia-app 2>/dev/null)" = "true" ]; then
    echo "-> Deteniendo la web (trazia-app) para que no queden sesiones abiertas"
    $DOCKER stop trazia-app >/dev/null
fi
echo "-> Borrando la instalacion anterior (si existe)"
set +e
printf 'SET VERIFY OFF\nDEFINE CONFIRMAR_BORRADO = SI\n@config.sql\n@database/99_desinstalar.sql\nEXIT\n' \
    | $DOCKER exec -i -w "$DIR" "$CONT" sqlplus -s /nolog > /tmp/trazia_desinstalar.log 2>&1
RC=$?
set -e
mkdir -p evidence
cp /tmp/trazia_desinstalar.log evidence/desinstalacion.log
if [ $RC -ne 0 ]; then
    echo "ERROR: no se pudo borrar la instalacion anterior (codigo $RC). No se instala sobre un estado a medias."
    grep -E "ERROR|ORA-|SP2-" /tmp/trazia_desinstalar.log | tail -10
    echo "Registro completo: $RAIZ/evidence/desinstalacion.log"
    if grep -q "ORA-04021" /tmp/trazia_desinstalar.log; then
        echo "Causa probable: Oracle quedo con un bloqueo de una sesion anterior (p. ej. tras apagar la VM)."
        echo "Solucion: docker restart $CONT   y vuelva a ejecutar este script."
    fi
    exit 1
fi

echo "-> Instalando TRAZIA (tablas, PL/SQL, datos de 6 meses y auditoria). Tarda unos minutos..."
INICIO=$(date +%s)
set +e
$DOCKER exec -w "$DIR" "$CONT" sqlplus -s /nolog @database/00_instalar.sql > /tmp/trazia_salida.log 2>&1
RC=$?
set -e
mkdir -p evidence
$DOCKER cp "$CONT:/tmp/trazia_instalacion.log" evidence/instalacion.log >/dev/null 2>&1 || cp /tmp/trazia_salida.log evidence/instalacion.log
FIN=$(date +%s)
if [ $RC -ne 0 ]; then
    echo
    echo "ERROR: la instalacion se detuvo (codigo $RC). Ultimas lineas:"
    grep -E "ORA-|SP2-|PLS-|ERROR" evidence/instalacion.log | tail -15 || tail -30 /tmp/trazia_salida.log
    echo "Registro completo: $RAIZ/evidence/instalacion.log"
    exit 1
fi
echo "-> Instalacion terminada sin errores en $(( (FIN-INICIO)/60 )) min $(( (FIN-INICIO)%60 )) s"
grep -E "^OK  |VALIDACION|Cargas insertadas|Auditoria verificada" evidence/instalacion.log || true
echo
echo "Listo. Inicie la web con:   docker compose up -d --build app"
echo "o sin Docker:               bash app/iniciar.sh"
echo "Cuentas de prueba: ADMIN_BD, AUDITOR1, SUP_SOPOCACHI, EMP_SOPOCACHI... clave = TRAZIA_DEMO_PWD de .env"
