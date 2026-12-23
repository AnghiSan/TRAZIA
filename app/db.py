# -*- coding: utf-8 -*-
"""
Capa de PERSISTENCIA: conexion a Oracle.
SEGURIDAD EN ORACLE: cada funcionario entra con SU PROPIA cuenta de Oracle, que tiene
uno solo de los 5 roles (ROL_EMPLEADO, ROL_ESTACION, ROL_SUPERVISOR, ROL_AUDITORIA,
ROL_DBA_TRAZIA). La web no tiene una cuenta con permisos propios: lo que cada persona
puede ver o hacer lo decide Oracle. La clave la valida Oracle (perfil PRF_TRAZIA:
5 intentos fallidos bloquean la cuenta 15 minutos).
El portal del usuario usa la cuenta TRAZIA_PORTAL, que solo puede ejecutar pkg_portal.

Variables de entorno (archivo .env en la carpeta del proyecto; ver .env.example):
  TRAZIA_DB_DSN          host:puerto/servicio   (localhost:1521/FREEPDB1)
  TRAZIA_SCHEMA          esquema dueno           (TRAZIA_OWNER)
  TRAZIA_PORTAL_USER     cuenta del portal       (TRAZIA_PORTAL)
  TRAZIA_PORTAL_PWD      clave de esa cuenta     (OBLIGATORIA, no hay valor por defecto)
"""
import os
import re
import secrets
import threading
import time

import oracledb
from flask import has_request_context, request, session


def cargar_env():
    """Lee el archivo .env del proyecto (sin pisar variables ya definidas)."""
    for ruta in (os.path.join(os.path.dirname(__file__), "..", ".env"), os.path.join(os.path.dirname(__file__), ".env")):
        if os.path.isfile(ruta):
            with open(ruta, encoding="utf-8") as f:
                for linea in f:
                    linea = linea.strip()
                    if linea and not linea.startswith("#") and "=" in linea:
                        k, v = linea.split("=", 1)
                        os.environ.setdefault(k.strip(), v.strip())
            break


cargar_env()


def _env(*nombres, defecto=None):
    for n in nombres:
        if os.environ.get(n):
            return os.environ[n]
    return defecto


DSN = _env("TRAZIA_DB_DSN", defecto="localhost:1521/FREEPDB1")
ESQUEMA = _env("TRAZIA_SCHEMA", defecto="TRAZIA_OWNER").upper()
PORTAL = (_env("TRAZIA_PORTAL_USER", defecto="TRAZIA_PORTAL"), _env("TRAZIA_PORTAL_PWD"))

if not re.fullmatch(r"[A-Z][A-Z0-9_$#]*", ESQUEMA):
    raise SystemExit("TRAZIA_SCHEMA no es un nombre de esquema valido")
if not PORTAL[1]:
    raise SystemExit("Falta TRAZIA_PORTAL_PWD en el archivo .env (vea .env.example).")

# Un pool por sesion de funcionario: token -> [pool, ultimo uso]. Para que no queden pools
# abiertos cuando alguien cierra la pestania sin "Salir", los que no se usan hace mas de
# TRAZIA_SESION_INACTIVA_MIN minutos (60, igual que IDLE_TIME del perfil PRF_TRAZIA) se cierran,
# y no se aceptan mas de TRAZIA_MAX_SESIONES sesiones abiertas a la vez.
_pools = {}
_pools_lock = threading.Lock()
INACTIVO_SEG = int(_env("TRAZIA_SESION_INACTIVA_MIN", defecto="60")) * 60
MAX_SESIONES = int(_env("TRAZIA_MAX_SESIONES", defecto="50"))


def limpiar_pools():
    """Cierra los pools sin uso reciente. Devuelve cuantos cerro."""
    ahora = time.time()
    with _pools_lock:
        viejos = [t for t, (_, uso) in _pools.items() if ahora - uso > INACTIVO_SEG]
        cerrar = [_pools.pop(t)[0] for t in viejos]
    for p in cerrar:
        try:
            p.close(force=True)
        except oracledb.Error:
            pass
    return len(cerrar)


def sesiones_abiertas():
    return len(_pools)


def _init_session(conn, requested_tag):
    cur = conn.cursor()
    cur.execute(f"ALTER SESSION SET CURRENT_SCHEMA = {ESQUEMA}")
    cur.execute("ALTER SESSION SET NLS_DATE_FORMAT = 'DD/MM/YYYY'")
    cur.execute("ALTER SESSION SET NLS_TIMESTAMP_FORMAT = 'DD/MM/YYYY HH24:MI'")
    cur.execute("ALTER SESSION SET NLS_NUMERIC_CHARACTERS = '.,'")


class SesionVencida(Exception):
    """La conexion del funcionario ya no existe (se reinicio la web o cerro sesion)."""


_portal_pool = None


def iniciar_sesion(usuario, clave):
    """Abre un pool con la cuenta de Oracle del funcionario y devuelve (token, perfil).
    Lanza oracledb.DatabaseError si Oracle rechaza la clave o la cuenta esta bloqueada."""
    limpiar_pools()
    if len(_pools) >= MAX_SESIONES:
        raise PermissionError("Hay demasiadas sesiones abiertas. Intente en unos minutos.")
    p = oracledb.create_pool(user=usuario, password=clave, dsn=DSN, min=1, max=3, increment=1,
                             session_callback=_init_session)
    try:
        with p.acquire() as conn:
            cur = conn.cursor()
            cur.execute("SELECT id_funcionario, usuario, rol, id_estacion, estacion, nombre, cargo FROM vw_mi_perfil")
            fila = cur.fetchone()
            if not fila:
                raise PermissionError("La cuenta existe en Oracle pero no es un funcionario activo de TRAZIA.")
            perfil = {d[0].lower(): v for d, v in zip(cur.description, fila)}
    except Exception:
        p.close(force=True)
        raise
    token = secrets.token_urlsafe(24)
    with _pools_lock:
        _pools[token] = [p, time.time()]
    return token, perfil


def cerrar_sesion(token):
    with _pools_lock:
        par = _pools.pop(token, None)
    p = par[0] if par else None
    if p:
        try:
            p.close(force=True)
        except oracledb.Error:
            pass


def pool_portal():
    global _portal_pool
    if _portal_pool is None:
        _portal_pool = oracledb.create_pool(user=PORTAL[0], password=PORTAL[1], dsn=DSN, min=1, max=4,
                                            increment=1, session_callback=_init_session)
    return _portal_pool


def conectar(portal=False):
    """Conexion de la persona que esta usando la web, marcada con su IP (RA-07)."""
    if portal:
        conn = pool_portal().acquire()
    else:
        limpiar_pools()
        par = _pools.get(session.get("tok")) if has_request_context() else None
        if par is None:
            raise SesionVencida()
        par[1] = time.time()
        conn = par[0].acquire()
    if has_request_context():
        conn.client_identifier = (session.get("usuario") or session.get("portal_ci") or "anonimo")[:64]
        conn.clientinfo = (request.remote_addr or "")[:64]
        conn.module = "TRAZIA-PORTAL" if portal else "TRAZIA-WEB"
    return conn


def llamar(procedimiento, args, salidas=(), portal=False):
    """Ejecuta un procedimiento PL/SQL. salidas: tipos de los parametros OUT al final.
    Devuelve la lista de valores OUT."""
    with conectar(portal) as conn:
        cur = conn.cursor()
        outs = [cur.var(t) for t in salidas]
        cur.callproc(procedimiento, list(args) + outs)
        conn.commit()
        return [o.getvalue() for o in outs]


def cursor_portal(funcion, args):
    """Llama una funcion de pkg_portal que devuelve SYS_REFCURSOR -> (columnas, filas)."""
    with conectar(portal=True) as conn:
        cur = conn.cursor()
        rc = cur.callfunc(funcion, oracledb.DB_TYPE_CURSOR, list(args))
        cols = [d[0].replace("_", " ").title() for d in rc.description]
        return cols, rc.fetchall()


def consultar(sql, params=None, auditor=None, portal=False):
    """Devuelve (columnas, filas). Los nombres de columna se muestran en formato titulo."""
    with conectar(portal) as conn:
        cur = conn.cursor()
        cur.execute(sql, params or {})
        cols = [d[0].replace("_", " ").title() for d in cur.description]
        return cols, cur.fetchall()


def uno(sql, params=None, auditor=None, portal=False):
    """Primera fila como diccionario (claves en minuscula) o None."""
    with conectar(portal) as conn:
        cur = conn.cursor()
        cur.execute(sql, params or {})
        fila = cur.fetchone()
        if fila is None:
            return None
        return {d[0].lower(): v for d, v in zip(cur.description, fila)}


def ejecutar(sql, params=None, returning=False):
    with conectar() as conn:
        cur = conn.cursor()
        out = None
        if returning:
            out = cur.var(int)
            params = dict(params or {}, out_id=out)
        cur.execute(sql, params or {})
        conn.commit()
        return out.getvalue()[0] if returning else cur.rowcount


AMIGABLES = {
    "ORA-00001": "Ya existe un registro con esos datos (valor duplicado)",
    "ORA-02290": "Algún valor no cumple las reglas de la tabla",
    "ORA-02291": "El registro relacionado no existe",
    "ORA-02292": "No se puede borrar: hay registros que dependen de este",
    "ORA-01400": "Falta un dato obligatorio",
    "ORA-12899": "Un texto es demasiado largo",
    "ORA-01031": "Su rol en Oracle no tiene permiso para esa operación",
    "ORA-41900": "Su rol en Oracle no tiene permiso para esa operación",
    "PLS-00201": "Su rol en Oracle no puede ejecutar esa operación",
    "ORA-01017": "Datos de acceso incorrectos",
    "ORA-28000": "Datos de acceso incorrectos",
    "ORA-28001": "La clave venció. Pida al DBA que la restablezca",
    "ORA-00942": "Su cuenta de base de datos no tiene acceso a esa información",
    "ORA-12541": "No se pudo conectar con Oracle (¿el contenedor está encendido?)",
    "DPY-6005": "No se pudo conectar con Oracle (¿el contenedor está encendido?)",
}


def mensaje_oracle(e):
    """Convierte 'ORA-20010: RN-06: ...' en un texto legible (RNF-08)."""
    txt = str(e.args[0].message if e.args and hasattr(e.args[0], "message") else e)
    m = re.search(r"ORA-20\d{3}: (.*?)(\nORA-|\nHelp:|$)", txt, re.S)
    if m:
        return m.group(1).strip()
    for cod, texto in AMIGABLES.items():
        if cod in txt:
            c = re.search(r"\((\w+)\.(\w+)\)", txt)
            return texto + (f" [{c.group(2)}]" if c else "") + "."
    return txt.split("\n")[0]
