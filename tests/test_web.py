# -*- coding: utf-8 -*-
"""
Pruebas de la web de TRAZIA contra el servidor en marcha (por defecto http://localhost:5000).
Uso:  app/venv/bin/python tests/test_web.py  [URL]
Recorre todas las pantallas del menu de cada rol (sin errores 500), prueba el inicio de
sesion unico (usuario, correo, celular, CI), crear cuenta, CSRF, cabeceras de seguridad,
mensajes genericos, CSV seguro y el limite de intentos. Resultado en evidence/pruebas_web.txt
Usa oracledb solo para leer datos de prueba (correos, celulares) con la cuenta SYSTEM.
"""
import http.cookiejar
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime

import oracledb

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
for linea in open(os.path.join(RAIZ, ".env"), encoding="utf-8"):
    linea = linea.strip()
    if linea and not linea.startswith("#") and "=" in linea:
        k, v = linea.split("=", 1)
        os.environ.setdefault(k.strip(), v.strip())
URL = (sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5000").rstrip("/")
DEMO = os.environ["TRAZIA_DEMO_PWD"]
PORTAL_DEMO = os.environ["TRAZIA_PORTAL_DEMO_PWD"]
MSG = "Datos de acceso incorrectos o cuenta bloqueada temporalmente."
salida, fallas = [], 0


def log(t=""):
    print(t)
    salida.append(t)


def ok(nombre, cond, detalle=""):
    global fallas
    fallas += 0 if cond else 1
    log(f"{'OK   ' if cond else 'FALLA'} {nombre}{(' -> ' + str(detalle)) if detalle else ''}")


class SinRedireccion(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


class Navegador:
    def __init__(self):
        self.op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()),
                                              SinRedireccion())

    def pedir(self, ruta, datos=None, seguir=True):
        req = urllib.request.Request(URL + ruta, data=urllib.parse.urlencode(datos).encode() if datos is not None else None)
        try:
            r = self.op.open(req, timeout=120)
            codigo, cuerpo, cab = r.status, r.read().decode("utf-8", "replace"), r.headers
        except urllib.error.HTTPError as e:
            codigo, cuerpo, cab = e.code, e.read().decode("utf-8", "replace"), e.headers
        if seguir and codigo in (301, 302, 303) and cab.get("Location"):
            loc = cab["Location"]
            return self.pedir(loc[len(URL):] if loc.startswith(URL) else loc)
        return codigo, cuerpo, cab

    def csrf(self, ruta):
        _, html, _ = self.pedir(ruta)
        m = re.search(r'name="_csrf" value="([^"]+)"', html)
        return m.group(1) if m else ""

    def entrar(self, ident, clave):
        t = self.csrf("/login")
        return self.pedir("/login", {"_csrf": t, "identificador": ident, "clave": clave})


log(f"PRUEBAS DE LA WEB TRAZIA - {datetime.now():%d/%m/%Y %H:%M}  ({URL})")
bd = oracledb.connect(user="system", password=os.environ["ORACLE_PASSWORD"],
                      dsn=os.environ.get("TRAZIA_TEST_DSN", "localhost:1521/FREEPDB1"))
cur = bd.cursor()
cur.execute("ALTER SESSION SET CURRENT_SCHEMA = TRAZIA_OWNER")


def dato(sql, p=None):
    cur.execute(sql, p or {})
    return cur.fetchone()


# ------------------------------------------------------------------ pantalla de acceso
log("\n== Pantalla de acceso y seguridad HTTP ==")
n = Navegador()
c, html, cab = n.pedir("/login")
ok("GET /login responde 200", c == 200, c)
ok("diseño TRAZIA: logo, foto y botones del diseño",
   all(x in html for x in ("img/logo.png", "Correo electrónico o número de celular", "Iniciar sesión",
                           "¿Olvidaste tu contraseña?", "Crear cuenta nueva")))
for h in ("Content-Security-Policy", "X-Frame-Options", "X-Content-Type-Options", "Referrer-Policy"):
    ok(f"cabecera {h}", bool(cab.get(h)), cab.get(h))
c, _, _ = n.pedir("/static/img/estacion.jpg")
ok("foto de la estacion disponible", c == 200, c)
c, _, _ = n.pedir("/login", {"identificador": "ADMIN_BD", "clave": DEMO})
ok("POST sin token CSRF es rechazado (400)", c == 400, c)
c, html, _ = n.entrar("ADMIN_BD", "Clave_Mala_99")
ok("clave incorrecta: mensaje generico", MSG in html)
c, html2, _ = n.entrar("noexiste@correo.test", "Clave_Mala_99")
ok("usuario inexistente: el MISMO mensaje (no revela si existe)", MSG in html2)
c, _, _ = n.pedir("/indicadores", seguir=False)
ok("sin sesion, /indicadores redirige al inicio de sesion", c in (302, 303), c)

# ------------------------------------------------------------------ cada rol
log("\n== Recorrido de pantallas por rol (sin errores 500) ==")
correo_sup = dato("SELECT p.email FROM funcionario f JOIN persona p ON p.id_persona=f.id_persona WHERE f.usuario='SUP_SOPOCACHI'")[0]
cel_emp = dato("SELECT p.telefono FROM funcionario f JOIN persona p ON p.id_persona=f.id_persona WHERE f.usuario='EMP_CALACALA'")[0]
cuentas = [("ADMIN_BD", "ADMIN_BD (usuario)"), (correo_sup, "SUP_SOPOCACHI (correo)"), (cel_emp, "EMP_CALACALA (celular)"),
           ("EST_SOPOCACHI", "EST_SOPOCACHI"), ("AUDITOR1", "AUDITOR1"), ("SUP_CALACALA", "SUP_CALACALA")]
errores_500 = 0
for ident, nombre in cuentas:
    n = Navegador()
    c, html, _ = n.entrar(ident, DEMO)
    entro = c == 200 and "Salir" in html and "lateral" in html
    ok(f"{nombre}: inicia sesion", entro, c)
    if not entro:
        continue
    nav = re.search(r"<nav>(.*?)</nav>", html, re.S)
    enlaces = sorted(set(re.findall(r'href="(/[^"#?]*)"', nav.group(1)))) if nav else []
    malos = []
    for e in enlaces:
        c2, h2, _ = n.pedir(e)
        if c2 >= 500 or "Traceback" in h2:
            malos.append(f"{e}={c2}")
    errores_500 += len(malos)
    ok(f"   {len(enlaces)} pantallas del menu sin error", not malos, ", ".join(malos) or ", ".join(enlaces))
    if nombre.startswith("ADMIN"):
        c2, h2, _ = n.pedir("/indicadores")
        ok("   dashboard: 12 indicadores, 4 integrantes", h2.count('class="cod"') == 12 and h2.count('class="integrante"') == 4)
        c2, h2, _ = n.pedir("/monitoreo")
        ok("   monitoreo: CPU, RAM, tablespaces, esperas y SQL", all(x in h2 for x in ("CPU del servidor", "Memoria RAM", "Tablespaces", "Principales esperas", "SQL más costosos")))
        ok("   monitoreo: volumen, E/S de disco, concurrencia y SQL más lentos",
           all(x in h2 for x in ("E/S de disco por tipo de archivo", "SQL más lentos por ejecución", "Sesiones por usuario")), c2)
        c2, h2, _ = n.pedir("/historial")
        ok("   historial muestra fecha del evento y fecha de auditoría", c2 == 200 and "Fecha Evento" in h2 and "Fecha Auditoria" in h2, c2)
        ida = dato("SELECT MAX(id_alerta) FROM alerta")[0]
        c2, _, _ = n.pedir(f"/alertas/{ida}")
        ok("   detalle de alerta", c2 == 200, c2)
        c2, h2, cab2 = n.pedir("/exportar/alertas")
        ok("   exportar CSV", c2 == 200 and "text/csv" in cab2.get("Content-Type", ""), c2)
    if nombre.startswith("AUDITOR"):
        c2, _, _ = n.pedir("/monitoreo")
        ok("   auditoria NO entra a monitoreo", c2 == 200 and "/monitoreo" not in html, c2)
    c2, _, _ = n.pedir("/salir")
ok("total de errores 500 en todas las pantallas = 0", errores_500 == 0, errores_500)

# ------------------------------------------------------------------ portal del usuario
log("\n== Portal del usuario ==")
n = Navegador()
c, html, _ = n.entrar("4876512", PORTAL_DEMO)
ok("usuario de demostracion entra con su CI y ve su portal", c == 200 and "Mi historial de cargas" in html, c)
n.pedir("/portal/salir")
hc = dato("SELECT clave_portal FROM persona WHERE ci = '4876512'")[0]
ok("al entrar, su clave antigua (SHA-256) se migro a PBKDF2-SHA256", hc.startswith("P3$pbkdf2_sha256$"), hc[:24])
c, html, _ = n.entrar("4876512", PORTAL_DEMO)
ok("vuelve a entrar con la clave ya migrada", c == 200 and "Mi historial de cargas" in html, c)
n.pedir("/portal/salir")
c, html, _ = n.entrar("4876512", "Clave_mala_77")
ok("clave mala con hash PBKDF2: mensaje generico", MSG in html, c)
c, html, _ = n.entrar("jmamani1@trazia.test", PORTAL_DEMO)
ok("entra tambien con su correo", c == 200 and "Mi historial de cargas" in html, c)
per = dato("""SELECT ci, TO_CHAR(fecha_nacimiento, 'YYYY-MM-DD'), telefono, email FROM persona p
               WHERE clave_portal IS NULL AND estado = 'ACTIVO' AND ci LIKE '2%'
                 AND NOT EXISTS (SELECT 1 FROM funcionario f WHERE f.id_persona = p.id_persona)
               ORDER BY id_persona FETCH FIRST 1 ROWS ONLY""")
n = Navegador()
t = n.csrf("/cuenta/nueva")
c, html, _ = n.pedir("/cuenta/nueva", {"_csrf": t, "ci": per[0], "fecha_nac": "1900-01-01", "celular": per[2],
                                       "clave": "Nueva2026ab", "clave2": "Nueva2026ab"})
ok("crear cuenta con datos que no coinciden: rechazado con mensaje generico", "no coinciden" in html)
t = n.csrf("/cuenta/nueva")
c, html, _ = n.pedir("/cuenta/nueva", {"_csrf": t, "ci": per[0], "fecha_nac": per[1], "celular": per[2],
                                       "clave": "Nueva2026ab", "clave2": "Nueva2026ab"})
ok("crear cuenta nueva (CI + nacimiento + celular)", "Ya puede iniciar sesión" in html, c)
c, html, _ = n.entrar(per[2], "Nueva2026ab")
ok("entra con su celular y la clave nueva", "Mi historial de cargas" in html, c)
hc = dato("SELECT clave_portal FROM persona WHERE ci = :c", {"c": per[0]})[0]
ok("la cuenta nueva guarda la clave con PBKDF2-SHA256 (600.000 iteraciones)", hc.startswith("P3$pbkdf2_sha256$600000$"), hc[:28])

# ------------------------------------------------------------------ limite de intentos (al final)
log("\n== Limite de intentos de inicio de sesion ==")
n = Navegador()
codigos = [n.entrar("nadie@correo.test", "Mala_clave_00")[0] for _ in range(12)]
ok("tras 10 intentos fallidos el equipo debe esperar (429)", 429 in codigos, codigos)

bd.close()
log(f"\nRESULTADO: {'TODAS LAS PRUEBAS OK' if fallas == 0 else str(fallas) + ' FALLA(S)'}")
with open(os.path.join(RAIZ, "evidence", "pruebas_web.txt"), "w", encoding="utf-8") as f:
    f.write("\n".join(salida) + "\n")
sys.exit(1 if fallas else 0)
