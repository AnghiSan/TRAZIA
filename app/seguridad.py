# -*- coding: utf-8 -*-
"""
Seguridad de la aplicacion (RF-31, RF-32).
La autenticacion la hace Oracle: cada funcionario entra con su cuenta de Oracle,
que tiene UNO de los 5 roles de TRAZIA. Aqui solo se decide que pantallas mostrar;
aunque alguien fuerce una URL, Oracle rechaza lo que su rol no puede hacer.
"""
import os
import hmac
import secrets
import threading
import time
from collections import defaultdict, deque
from datetime import datetime
from functools import wraps

from flask import abort, flash, redirect, request, session, url_for

import oracledb
from db import SesionVencida, mensaje_oracle

ROLES = ["EMPLEADO", "ESTACION", "SUPERVISOR", "AUDITORIA", "DBA"]
TODOS = set(ROLES)
NOMBRE_ROL = {"EMPLEADO": "Empleado", "ESTACION": "Estación", "SUPERVISOR": "Supervisor",
              "AUDITORIA": "Auditoría", "DBA": "Administrador de BD"}

# Menu lateral agrupado por secciones: (seccion, [(endpoint, titulo, roles), ...])
MENU = [
    ("Operación", [
        ("panel", "Inicio", TODOS),
        ("nueva_carga", "Registrar carga", {"EMPLEADO", "SUPERVISOR", "DBA"}),
        ("cargas", "Cargas", TODOS),
    ]),
    ("Control", [
        ("alertas", "Alertas", {"EMPLEADO", "ESTACION", "SUPERVISOR", "AUDITORIA", "DBA"}),
        ("solicitudes", "Solicitudes de desbloqueo", {"ESTACION", "SUPERVISOR", "AUDITORIA", "DBA"}),
        ("vehiculos", "Vehículos", {"EMPLEADO", "ESTACION", "SUPERVISOR", "DBA"}),
        ("personas", "Personas y huellas", {"EMPLEADO", "ESTACION", "SUPERVISOR", "AUDITORIA", "DBA"}),
    ]),
    ("Análisis", [
        ("indicadores", "Dashboard (12 KPI)", {"ESTACION", "SUPERVISOR", "AUDITORIA", "DBA"}),
        ("dashboard", "Tendencias y rankings", {"ESTACION", "SUPERVISOR", "DBA"}),
        ("estaciones", "Estaciones y balance", {"ESTACION", "SUPERVISOR", "DBA"}),
        ("reportes", "Reportes", {"ESTACION", "SUPERVISOR", "AUDITORIA", "DBA"}),
    ]),
    ("Administración", [
        ("reglas", "Reglas de detección", {"SUPERVISOR", "DBA"}),
        ("personal", "Personal y cuentas", {"DBA"}),
        ("gestion", "Catálogos y registros", {"ESTACION", "DBA"}),
        ("monitoreo", "Monitoreo del servidor", {"DBA"}),
    ]),
    ("Auditoría", [
        ("historial", "Historial de cambios", {"SUPERVISOR", "AUDITORIA", "DBA"}),
    ]),
]
ROLES_POR_PANTALLA = {e: r for _, items in MENU for e, _, r in items}

# Acciones puntuales (Oracle tambien las valida en los paquetes)
PUEDE = {
    "registrar_carga": {"EMPLEADO", "SUPERVISOR", "DBA"},
    "anular_carga": {"SUPERVISOR", "DBA"},
    "revisar_alerta": {"SUPERVISOR", "DBA"},
    "bloquear": {"SUPERVISOR", "DBA"},
    "resolver_solicitud": {"SUPERVISOR", "DBA"},
    "editar_reglas": {"DBA"},
    "editar_persona": {"ESTACION", "SUPERVISOR", "DBA"},
    "registrar_huella": {"ESTACION", "SUPERVISOR", "DBA"},
    "ver_datos_personales": {"EMPLEADO", "ESTACION", "SUPERVISOR", "DBA"},
}


def puede(accion):
    return session.get("rol") in PUEDE[accion]


def de_estacion():
    """Id de la estacion si el rol trabaja en una sola estacion (empleado, estacion, supervisor)."""
    return session.get("id_estacion") if session.get("rol") in {"EMPLEADO", "ESTACION", "SUPERVISOR"} else None


def requiere(endpoint):
    def deco(f):
        @wraps(f)
        def envoltura(*a, **kw):
            if "usuario" not in session:
                return redirect(url_for("login", siguiente=request.path))
            if session["rol"] not in ROLES_POR_PANTALLA[endpoint]:
                flash("Su rol no tiene acceso a esa pantalla.", "error")
                return redirect(url_for("panel"))
            try:
                return f(*a, **kw)
            except SesionVencida:
                session.clear()
                flash("Su sesión terminó. Vuelva a ingresar.", "error")
                return redirect(url_for("login", siguiente=request.path))
            except oracledb.DatabaseError as e:
                flash(mensaje_oracle(e), "error")
                destino = request.referrer if request.method == "POST" else None
                if not destino or destino.endswith(request.path):
                    destino = url_for("panel") if endpoint != "panel" else url_for("salir")
                return redirect(destino)
        return envoltura
    return deco


# ------------------------------------------------------------------ CSRF
# Cada formulario POST lleva un token aleatorio de la sesion; si no coincide, se rechaza (400).
def csrf_token():
    if "_csrf" not in session:
        session["_csrf"] = secrets.token_urlsafe(32)
    return session["_csrf"]


def validar_csrf():
    if request.method in ("POST", "PUT", "PATCH", "DELETE"):
        esperado = session.get("_csrf")
        recibido = request.form.get("_csrf", "")
        if not esperado or not hmac.compare_digest(esperado, recibido):
            abort(400, "Formulario vencido o no valido. Vuelva a cargar la pagina.")


# ------------------------------------------------------------------ limite de intentos
# En memoria, por IP y por tipo de accion (ventana de 15 minutos). Si se usan varios
# procesos de la web, cada uno lleva su cuenta: el limite real es por proceso.
_intentos = defaultdict(deque)
_cerrojo = threading.Lock()
VENTANA = 15 * 60
MAXIMOS = {"login": 10, "cuenta": 5, "solicitud": 20}


def _clave_intento(tipo):
    return f"{tipo}:{request.remote_addr}"


def limite_superado(tipo, maximo=None):
    maximo = maximo or MAXIMOS.get(tipo, 10)
    ahora = time.time()
    with _cerrojo:
        q = _intentos[_clave_intento(tipo)]
        while q and q[0] < ahora - VENTANA:
            q.popleft()
        return len(q) >= maximo


def registrar_intento(tipo):
    with _cerrojo:
        _intentos[_clave_intento(tipo)].append(time.time())


# ------------------------------------------------------------------ cabeceras de seguridad
def cabeceras_seguridad(resp, https=False):
    resp.headers["X-Content-Type-Options"] = "nosniff"
    resp.headers["X-Frame-Options"] = "DENY"
    resp.headers["Referrer-Policy"] = "same-origin"
    resp.headers["Permissions-Policy"] = "camera=(), microphone=(), geolocation=()"
    resp.headers["Content-Security-Policy"] = ("default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; "
                                               "script-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'self'")
    if https:
        resp.headers["Strict-Transport-Security"] = "max-age=31536000; includeSubDomains"
    if session.get("usuario") or session.get("portal_id"):
        resp.headers["Cache-Control"] = "no-store"
    return resp


# ------------------------------------------------------------------ CSV seguro
def celda_csv(v):
    """Evita la inyeccion de formulas al abrir el CSV en Excel: un texto que empieza con
    = + - @ tabulador o retorno se antepone con un apostrofo."""
    if v is None:
        return ""
    if isinstance(v, datetime):
        return v.strftime("%d/%m/%Y %H:%M")
    if isinstance(v, str) and v[:1] in ("=", "+", "-", "@", "\t", "\r"):
        return "'" + v
    return v


# ---------------------------------------------------------------- claves del portal (PBKDF2)
# PBKDF2-HMAC-SHA256 de hashlib (biblioteca estandar de Python). 600.000 iteraciones es el
# minimo que recomienda OWASP (Password Storage Cheat Sheet) para PBKDF2-HMAC-SHA256.
# Formato guardado en persona.clave_portal: P3$pbkdf2_sha256$iteraciones$sal_b64$hash_b64
import base64 as _b64
import hashlib as _hashlib
import hmac as _hmac

PBKDF2_ITER = 600_000


def hash_clave_portal(clave):
    sal = os.urandom(16)
    h = _hashlib.pbkdf2_hmac("sha256", clave.encode("utf-8"), sal, PBKDF2_ITER)
    return "P3$pbkdf2_sha256$%d$%s$%s" % (PBKDF2_ITER, _b64.b64encode(sal).decode(), _b64.b64encode(h).decode())


def verificar_clave_portal(guardada, clave):
    """True si la clave coincide con un hash P3. Los formatos antiguos (S1/S2) los verifica Oracle."""
    try:
        marca, algoritmo, iteraciones, sal, h = (guardada or "").split("$")
        if marca != "P3" or algoritmo != "pbkdf2_sha256":
            return False
        calc = _hashlib.pbkdf2_hmac("sha256", clave.encode("utf-8"), _b64.b64decode(sal), int(iteraciones))
        return _hmac.compare_digest(calc, _b64.b64decode(h))
    except (ValueError, TypeError):
        return False


def clave_portal_valida(clave):
    """Misma regla que Oracle: 8 o mas caracteres, con letras y numeros."""
    return len(clave) >= 8 and any(c.isdigit() for c in clave) and any(c.isalpha() for c in clave)
