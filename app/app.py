# -*- coding: utf-8 -*-
"""
TRAZIA - Trazabilidad Inteligente de Abastecimientos
Capa de PRESENTACION (rutas Flask). La logica analitica esta en reportes.py e
indicadores.py, la persistencia en db.py, la seguridad en seguridad.py y la
administracion de tablas en gestion.py.

Ejecutar:  python app.py   ->  http://localhost:5000   (lee la configuracion de ../.env)
"""
import csv
import io
import os
from datetime import date, datetime, timedelta

import oracledb
from flask import (Flask, Response, abort, flash, redirect, render_template,
                   request, session, url_for)

import gestion as gmod
import indicadores as ind
import monitoreo as mon
import reportes as rep
from db import (consultar, conectar, cerrar_sesion, cursor_portal, ejecutar, iniciar_sesion, llamar,
                mensaje_oracle, uno, DSN, ESQUEMA)
from seguridad import (MENU, NOMBRE_ROL, de_estacion, puede, requiere, csrf_token, validar_csrf,
                       limite_superado, registrar_intento, cabeceras_seguridad, celda_csv,
                       hash_clave_portal, verificar_clave_portal, clave_portal_valida)

app = Flask(__name__)
# La clave de sesion es OBLIGATORIA: sin ella la web no arranca (no hay valor por defecto).
app.secret_key = os.environ.get("FLASK_SECRET_KEY")
if not app.secret_key or len(app.secret_key) < 32:
    raise SystemExit("Falta FLASK_SECRET_KEY (32+ caracteres) en el archivo .env. Vea .env.example.")
HTTPS = os.environ.get("TRAZIA_HTTPS", "0") == "1"
app.config.update(SESSION_COOKIE_HTTPONLY=True, SESSION_COOKIE_SAMESITE="Lax", SESSION_COOKIE_SECURE=HTTPS,
                  SESSION_COOKIE_NAME="trazia_sesion", PERMANENT_SESSION_LIFETIME=timedelta(hours=8),
                  MAX_CONTENT_LENGTH=1024 * 1024)
if HTTPS:
    # detras de Caddy (proxy inverso con HTTPS): confiar en un solo salto para la IP y el esquema
    from werkzeug.middleware.proxy_fix import ProxyFix
    app.wsgi_app = ProxyFix(app.wsgi_app, x_for=1, x_proto=1, x_host=1)

app.before_request(validar_csrf)
app.after_request(lambda r: cabeceras_seguridad(r, HTTPS))
app.jinja_env.globals["csrf_token"] = csrf_token


@app.context_processor
def contexto():
    rol = session.get("rol")
    menu = [(sec, [(e, t) for e, t, r in items if rol in r]) for sec, items in MENU]
    return {"menu": [(sec, it) for sec, it in menu if it], "puede": puede, "hoy": datetime.now(),
            "nombre_rol": NOMBRE_ROL.get(rol, rol or "")}


@app.template_filter("fmt")
def fmt(v):
    if v is None:
        return ""
    if isinstance(v, datetime):
        return v.strftime("%d/%m/%Y %H:%M") if (v.hour or v.minute) else v.strftime("%d/%m/%Y")
    if isinstance(v, float):
        return f"{v:,.2f}"
    return v


@app.template_filter("num")
def num(v, dec=0):
    try:
        return f"{float(v or 0):,.{dec}f}"
    except (TypeError, ValueError):
        return v


def volver(defecto):
    destino = request.form.get("volver") or request.referrer or ""
    seguro = destino.startswith(request.host_url) or (destino.startswith("/") and not destino.startswith("//"))
    return redirect(destino if seguro else defecto)


# ================================================================ inicio de sesion unico
MSG_ACCESO = "Datos de acceso incorrectos o cuenta bloqueada temporalmente."


@app.route("/login", methods=["GET", "POST"])
def login():
    """Una sola pantalla para todos: la persona escribe su correo, celular o CI (o su usuario).
    Si es funcionario, Oracle valida la clave de SU cuenta (perfil PRF_TRAZIA: 5 intentos
    bloquean la cuenta 15 minutos) y aplica su rol. Si no, se valida la clave del portal.
    El mensaje de error es siempre el mismo: no revela si la cuenta existe."""
    if request.method == "POST":
        ident = request.form.get("identificador", "").strip()[:120]
        clave = request.form.get("clave", "")
        if limite_superado("login"):
            flash("Demasiados intentos desde este equipo. Espere 15 minutos.", "error")
            return render_template("login.html", identificador=ident), 429
        if not ident or not clave:
            registrar_intento("login")
            flash(MSG_ACCESO, "error")
            return render_template("login.html", identificador=ident)
        try:
            with conectar(portal=True) as conn:
                cuenta = conn.cursor().callfunc(ESQUEMA + ".pkg_portal.cuenta_de", str, [ident])
        except oracledb.Error as e:
            flash(mensaje_oracle(e), "error")
            return render_template("login.html", identificador=ident)
        if cuenta:
            try:
                tok, p = iniciar_sesion(cuenta, clave)
            except (PermissionError, oracledb.Error):
                registrar_intento("login")
                flash(MSG_ACCESO, "error")
                return render_template("login.html", identificador=ident)
            if session.get("tok"):
                cerrar_sesion(session["tok"])
            session.clear()
            session.permanent = True
            session.update(tok=tok, id_funcionario=p["id_funcionario"], usuario=p["usuario"], rol=p["rol"],
                           nombre=p["nombre"], id_estacion=p["id_estacion"], estacion=p["estacion"])
            siguiente = request.args.get("siguiente", "")
            return redirect(siguiente if siguiente.startswith("/") and not siguiente.startswith("//")
                            and not siguiente.startswith("/portal") else url_for("panel"))
        try:
            idp = _validar_portal(ident, clave)
        except oracledb.Error as e:
            flash(mensaje_oracle(e), "error")
            return render_template("login.html", identificador=ident)
        if not idp:
            registrar_intento("login")
            flash(MSG_ACCESO, "error")
            return render_template("login.html", identificador=ident)
        session.clear()
        session.permanent = True
        session.update(portal_id=int(idp), portal_ci=ident)
        return redirect(url_for("portal"))
    if session.get("usuario"):
        return redirect(url_for("panel"))
    if session.get("portal_id"):
        return redirect(url_for("portal"))
    return render_template("login.html")


def _validar_portal(ident, clave):
    """Clave del portal: PBKDF2 (formato P3) se verifica aqui; un formato antiguo (S1/S2) lo
    verifica Oracle y, si es correcto, se migra a PBKDF2 en ese momento."""
    with conectar(portal=True) as conn:
        cur = conn.cursor()
        o_id, o_clave = cur.var(int), cur.var(str, 200)
        cur.callproc(ESQUEMA + ".pkg_portal.datos_acceso", [ident, o_id, o_clave])
        idp, guardada = o_id.getvalue(), o_clave.getvalue()
        if not idp or not guardada:
            hash_clave_portal(clave)          # mismo tiempo de respuesta exista o no la cuenta
            return None
        if guardada.startswith("P3$"):
            return idp if verificar_clave_portal(guardada, clave) else None
        idp = cur.callfunc(ESQUEMA + ".pkg_portal.iniciar_sesion", int, [ident, clave])
        if idp:
            cur.callproc(ESQUEMA + ".pkg_portal.migrar_clave", [idp, clave, hash_clave_portal(clave)])
            conn.commit()
        return idp


def _cuenta(recuperar):
    titulo = "Recuperar contraseña" if recuperar else "Crear cuenta nueva"
    texto = ("Confirme sus datos para elegir una contraseña nueva." if recuperar else
             "Para conductores y propietarios ya registrados con su huella en una estación.")
    datos = {}
    if request.method == "POST":
        datos = {k: request.form.get(k, "").strip()[:20] for k in ("ci", "fecha_nac", "celular")}
        clave, clave2 = request.form.get("clave", ""), request.form.get("clave2", "")
        if limite_superado("cuenta"):
            flash("Demasiados intentos desde este equipo. Espere 15 minutos.", "error")
        elif clave != clave2:
            registrar_intento("cuenta")
            flash("Las contraseñas no coinciden.", "error")
        else:
            registrar_intento("cuenta")
            try:
                fecha = datetime.strptime(datos["fecha_nac"], "%Y-%m-%d")
                with conectar(portal=True) as conn:
                    conn.cursor().callproc(ESQUEMA + ".pkg_portal.activar_cuenta",
                                           [datos["ci"], fecha, datos["celular"], clave, "S" if recuperar else "N",
                                            hash_clave_portal(clave) if clave_portal_valida(clave) else None])
                    conn.commit()
                flash("Listo. Ya puede iniciar sesión con su correo, celular o CI y la contraseña nueva.", "ok")
                return redirect(url_for("login"))
            except ValueError:
                flash("Revise la fecha de nacimiento.", "error")
            except oracledb.Error as e:
                flash(mensaje_oracle(e), "error")
    return render_template("cuenta.html", titulo=titulo, texto=texto, datos=datos, recuperar=recuperar,
                           boton="Guardar contraseña" if recuperar else "Crear cuenta")


@app.route("/cuenta/nueva", methods=["GET", "POST"])
def cuenta_nueva():
    return _cuenta(False)


@app.route("/cuenta/recuperar", methods=["GET", "POST"])
def recuperar_cuenta():
    return _cuenta(True)


@app.route("/salir")
def salir():
    if session.get("tok"):
        cerrar_sesion(session["tok"])
    session.clear()
    return redirect(url_for("login"))


# ================================================================ inicio
@app.route("/")
@requiere("panel")
def panel():
    est = de_estacion()
    p = {"est": est}
    k = uno("""SELECT COUNT(CASE WHEN c.estado = 'VALIDA' THEN 1 END) AS cargas_hoy,
                      COUNT(CASE WHEN c.estado = 'BLOQUEADA' THEN 1 END) AS bloqueadas_hoy,
                      NVL(SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros END), 0) AS litros_hoy
                 FROM carga c JOIN surtidor s ON s.id_surtidor = c.id_surtidor
                WHERE c.fecha_hora >= TRUNC(SYSDATE) AND (:est IS NULL OR s.id_estacion = :est)""", p)
    k.update(uno("""SELECT COUNT(CASE WHEN a.estado IN ('PENDIENTE','EN_REVISION') THEN 1 END) AS abiertas,
                           COUNT(CASE WHEN a.fecha_hora >= TRUNC(SYSDATE) THEN 1 END) AS alertas_hoy
                      FROM alerta a JOIN carga c ON c.id_carga = a.id_carga
                      JOIN surtidor s ON s.id_surtidor = c.id_surtidor
                     WHERE (:est IS NULL OR s.id_estacion = :est)""", p))
    k.update(uno("""SELECT COUNT(*) AS solicitudes
                      FROM solicitud_desbloqueo sd JOIN alerta a ON a.id_alerta = sd.id_alerta
                      JOIN carga c ON c.id_carga = a.id_carga JOIN surtidor s ON s.id_surtidor = c.id_surtidor
                     WHERE sd.estado = 'PENDIENTE' AND (:est IS NULL OR s.id_estacion = :est)""", p))
    cols, alertas = consultar("""
        SELECT id_alerta, fecha_alerta, nivel_riesgo, codigo_regla, placa, estacion,
               valor_detectado, valor_umbral, estado_alerta
          FROM vw_alertas_detalle
         WHERE estado_alerta IN ('PENDIENTE', 'EN_REVISION') AND (:e IS NULL OR estacion = :e)
         ORDER BY CASE nivel_riesgo WHEN 'CRITICO' THEN 0 WHEN 'ALTO' THEN 1 ELSE 2 END, fecha_alerta DESC
         FETCH FIRST 8 ROWS ONLY""", {"e": session.get("estacion") if est else None})
    return render_template("panel.html", k=k, cols=cols, alertas=alertas)


# ================================================================ dashboard de 12 KPI
@app.route("/indicadores")
@requiere("indicadores")
def indicadores():
    return render_template("indicadores.html", k=ind.todos(), integrantes=ind.INTEGRANTES, decision=ind.DECISION)


# ================================================================ monitoreo del servidor (solo DBA)
@app.route("/monitoreo")
@requiere("monitoreo")
def monitoreo():
    return render_template("monitoreo.html", **mon.leer())


# ================================================================ dashboard (RF-27..29)
@app.route("/dashboard")
@requiere("dashboard")
def dashboard():
    f = rep.leer_filtros(request.args)
    actual = rep.kpis(f)
    anterior = rep.kpis(rep.periodo_anterior(f))
    serie, unidad = rep.tendencia(f)
    _, bal = rep.balance(f)
    problemas = [b for b in bal if b[-1] in ("DESCUADRE", "SALDO_NEGATIVO")]
    actual["estaciones_descuadre"] = len({b[0] for b in problemas})
    return render_template(
        "dashboard.html", f=f, q=rep.filtros_a_url(f), op=rep.opciones_filtro(), k=actual, ka=anterior,
        var=rep.variacion, serie=serie, unidad=unidad,
        max_litros=max([s["litros"] for s in serie] + [1]), max_alertas=max([s["alertas"] for s in serie] + [1]),
        top_veh=rep.ranking_vehiculos(f), top_prop=rep.ranking_propietarios(f), top_est=rep.ranking_estaciones(f),
        por_regla=rep.alertas_por(f, "regla"), por_nivel=rep.alertas_por(f, "nivel"),
        criticas=rep.criticas_abiertas(f), problemas=problemas, ndias=rep.dias(f))


# ================================================================ cargas (RF-10..13, CU-06)
def _surtidores(id_combustible=None):
    """Surtidores donde el usuario puede despachar: los de su estacion (el DBA ve todos)."""
    return consultar("""
        SELECT s.id_surtidor, e.nombre || ' - Surtidor ' || s.numero || s.lado || ' (' || c.nombre || ')'
               || CASE WHEN s.estado <> 'OPERATIVO' THEN ' [' || s.estado || ']' END
          FROM surtidor s JOIN estacion e ON e.id_estacion = s.id_estacion
          JOIN combustible c ON c.id_combustible = s.id_combustible
         WHERE (:comb IS NULL OR s.id_combustible = :comb) AND (:est IS NULL OR s.id_estacion = :est)
         ORDER BY e.nombre, s.numero, s.lado""", {"comb": id_combustible, "est": de_estacion()})[1]


@app.route("/cargas/nueva", methods=["GET", "POST"])
@requiere("nueva_carga")
def nueva_carga():
    if request.method == "POST":
        f = request.form
        tipo = f.get("tipo", "VEHICULO")
        volver_a = url_for("nueva_carga", tipo=tipo, buscar=f.get("buscar", ""))
        fh = f.get("fecha_hora")
        try:
            args = [tipo, f.get("placa") or None, f["ci"].strip(), f.get("huella", ""),
                    int(f["id_surtidor"]), float(f["cantidad_litros"]), f["nro_factura"].strip().upper(),
                    int(f["bidones"]) if tipo == "BIDON" else None,
                    datetime.strptime(fh, "%Y-%m-%dT%H:%M") if fh else None]
        except (KeyError, ValueError):
            flash("Complete todos los datos de la carga.", "error")
            return redirect(volver_a)
        try:
            id_carga, estado, alertas = llamar(ESQUEMA + ".pkg_operacion.registrar_carga", args,
                                               salidas=(int, str, str))
        except oracledb.DatabaseError as e:
            flash("Carga rechazada: " + mensaje_oracle(e), "error")
            return redirect(volver_a)
        session["resultado_carga"] = {"id": int(id_carga), "estado": estado, "litros": args[5],
                                      "quien": f.get("placa") or ("CI " + args[2] + " (bidones)"),
                                      "alertas": (alertas or "").split("|") if alertas else []}
        return redirect(url_for("nueva_carga", tipo=tipo))

    tipo = request.args.get("tipo", "VEHICULO")
    buscar = request.args.get("buscar", "").strip()
    veh = per = None
    surtidores = []
    if buscar and tipo == "VEHICULO":
        veh = uno("""
            SELECT v.id_vehiculo, v.placa, v.codigo_rfid, v.marca, v.modelo, v.anio, v.color, v.estado,
                   v.motivo_bloqueo, v.capacidad_tanque, v.id_combustible, cb.nombre AS combustible,
                   tv.nombre AS tipo, tv.volumen_max_diario,
                   p.ci AS ci_propietario,
                   p.ci || ' ' || p.expedido || ' - ' || p.nombres || ' ' || p.apellido_paterno AS propietario,
                   p.estado AS estado_propietario,
                   (SELECT NVL(SUM(c.cantidad_litros), 0) FROM carga c WHERE c.id_vehiculo = v.id_vehiculo
                       AND c.estado = 'VALIDA' AND c.fecha_hora >= SYSTIMESTAMP - INTERVAL '24' HOUR) AS litros_24h,
                   (SELECT COUNT(*) FROM carga c WHERE c.id_vehiculo = v.id_vehiculo
                       AND c.estado = 'VALIDA' AND c.fecha_hora >= SYSTIMESTAMP - INTERVAL '24' HOUR) AS cargas_24h
              FROM vehiculo v
              JOIN combustible cb ON cb.id_combustible = v.id_combustible
              JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
              LEFT JOIN propiedad_vehiculo pv ON pv.id_vehiculo = v.id_vehiculo AND pv.fecha_fin IS NULL
              LEFT JOIN persona p ON p.id_persona = pv.id_persona
             WHERE UPPER(v.placa) = UPPER(:b) OR UPPER(v.codigo_rfid) = UPPER(:b)""", {"b": buscar})
        if not veh:
            flash(f"No existe un vehículo con placa o RFID «{buscar}».", "error")
        else:
            surtidores = _surtidores(veh["id_combustible"])
    elif buscar and tipo == "BIDON":
        per = uno("""
            SELECT p.id_persona, p.ci, p.expedido, p.nombres || ' ' || p.apellido_paterno AS nombre,
                   p.estado, p.motivo_bloqueo,
                   (SELECT COUNT(*) FROM huella_digital h WHERE h.id_persona = p.id_persona AND h.estado = 'ACTIVA') AS huellas,
                   (SELECT NVL(SUM(c.cantidad_litros), 0) FROM carga c WHERE c.id_persona = p.id_persona AND c.tipo_despacho = 'BIDON'
                       AND c.estado = 'VALIDA' AND c.fecha_hora >= SYSTIMESTAMP - INTERVAL '24' HOUR) AS litros_24h,
                   (SELECT COUNT(*) FROM carga c WHERE c.id_persona = p.id_persona AND c.tipo_despacho = 'BIDON'
                       AND c.estado = 'VALIDA' AND c.fecha_hora >= SYSTIMESTAMP - INTERVAL '24' HOUR) AS cargas_24h
              FROM persona p WHERE p.ci = :b""", {"b": buscar})
        if not per:
            flash(f"No existe una persona con CI «{buscar}».", "error")
        else:
            surtidores = _surtidores()
    reglas_bidon = consultar("""SELECT codigo, nombre, valor_umbral, ventana_horas FROM regla_deteccion
                                 WHERE SUBSTR(codigo, 1, 5) IN ('RD-07', 'RD-08') AND activa = 'S' ORDER BY codigo""")[1]
    return render_template("nueva_carga.html", tipo=tipo, buscar=buscar, veh=veh, per=per, surtidores=surtidores,
                           resultado=session.pop("resultado_carga", None), reglas_bidon=reglas_bidon,
                           es_dba=session["rol"] == "DBA")


def _filtros_cargas():
    f = rep.leer_filtros(request.args, dias_defecto=30)
    f["ci"] = (request.args.get("ci") or "").strip() or None
    f["estado"] = request.args.get("estado") or None
    return f


SQL_CARGAS = """
    SELECT c.id_carga, c.fecha_hora, c.tipo_despacho AS despacho,
           NVL(v.placa, c.cantidad_bidones || ' bidón(es)') AS placa, p.ci || ' ' || p.expedido AS ci,
           p.nombres || ' ' || p.apellido_paterno AS conductor, e.nombre AS estacion,
           cb.nombre AS combustible, c.cantidad_litros, ROUND(c.cantidad_litros * sc.precio_venta, 2) AS precio_total_bs,
           c.nro_factura, c.estado,
           (SELECT COUNT(*) FROM alerta a WHERE a.id_carga = c.id_carga) AS alertas
      FROM carga c
      LEFT JOIN vehiculo v ON v.id_vehiculo = c.id_vehiculo
      JOIN persona p ON p.id_persona = c.id_persona
      JOIN surtidor s ON s.id_surtidor = c.id_surtidor
      JOIN estacion e ON e.id_estacion = s.id_estacion
      JOIN combustible cb ON cb.id_combustible = s.id_combustible
      JOIN subvencion_combustible sc ON sc.id_subvencion = c.id_subvencion
     WHERE """ + rep.FILTRO_CARGA + """
       AND (:ci IS NULL OR p.ci = :ci)
       AND (:estado IS NULL OR c.estado = :estado)
     ORDER BY c.fecha_hora DESC"""


@app.route("/cargas")
@requiere("cargas")
def cargas():
    f = _filtros_cargas()
    if session["rol"] == "AUDITORIA":
        # Auditoria: solo la tabla CARGA, sin datos personales (minimo privilegio, RS-07)
        cols, filas = consultar("""
            SELECT id_carga, fecha_hora, tipo_despacho AS despacho, id_vehiculo, id_persona, id_surtidor,
                   id_funcionario, cantidad_litros, cantidad_bidones AS bidones, metodo_verificacion AS metodo,
                   nro_factura, estado, motivo_anulacion
              FROM carga WHERE fecha_hora >= :desde AND fecha_hora < :hasta + 1
               AND (:estado IS NULL OR estado = :estado)
             ORDER BY fecha_hora DESC FETCH FIRST 500 ROWS ONLY""",
                                {"desde": f["desde"], "hasta": f["hasta"], "estado": f["estado"]})
        return render_template("cargas.html", cols=cols, filas=filas, f=f, auditor=True, resumen=None,
                               q=rep.filtros_a_url(f), op=None)
    cols, filas = consultar(SQL_CARGAS + " FETCH FIRST 500 ROWS ONLY", f)
    resumen = uno("""SELECT COUNT(CASE WHEN estado = 'VALIDA' THEN 1 END) AS cargas,
                            NVL(SUM(CASE WHEN estado = 'VALIDA' THEN cantidad_litros END), 0) AS litros,
                            COUNT(CASE WHEN estado = 'BLOQUEADA' THEN 1 END) AS bloqueadas
                       FROM (""" + SQL_CARGAS + ")", f)
    q = rep.filtros_a_url(f)
    for k in ("ci", "estado"):
        if f[k]:
            q[k] = f[k]
    return render_template("cargas.html", cols=cols, filas=filas, f=f, auditor=False, resumen=resumen,
                           q=q, op=rep.opciones_filtro())


@app.route("/cargas/<int:id_carga>/anular", methods=["POST"])
@requiere("cargas")
def anular_carga(id_carga):
    if not puede("anular_carga"):
        flash("Su rol no puede anular cargas.", "error")
        return volver(url_for("cargas"))
    llamar(ESQUEMA + ".pkg_supervision.anular_carga", [id_carga, request.form.get("motivo", "").strip() or None])
    flash(f"Carga #{id_carga} anulada. El registro original se conserva.", "ok")
    return volver(url_for("cargas"))


# ================================================================ alertas (RF-18, RF-19, CU-08)
@app.route("/alertas")
@requiere("alertas")
def alertas():
    f = rep.leer_filtros(request.args, dias_defecto=90)
    estado = request.args.get("estado", "ABIERTAS")
    nivel = request.args.get("nivel") or None
    estacion = session.get("estacion") if de_estacion() else (request.args.get("estacion") or None)
    cond = {"ABIERTAS": "estado_alerta IN ('PENDIENTE','EN_REVISION')", "TODAS": "1=1"}.get(estado, "estado_alerta = :e")
    p = {"desde": f["desde"], "hasta": f["hasta"], "nivel": nivel, "estacion": estacion, "placa": f["placa"]}
    if estado not in ("ABIERTAS", "TODAS"):
        p["e"] = estado
    cols, filas = consultar(f"""
        SELECT id_alerta, fecha_alerta, nivel_riesgo, codigo_regla, regla, placa, conductor, estacion,
               cantidad_litros, valor_detectado, valor_umbral, estado_alerta, observacion
          FROM vw_alertas_detalle
         WHERE {cond} AND fecha_alerta >= :desde AND fecha_alerta < :hasta + 1
           AND (:nivel IS NULL OR nivel_riesgo = :nivel)
           AND (:estacion IS NULL OR estacion = :estacion)
           AND (:placa IS NULL OR UPPER(placa) LIKE '%' || UPPER(:placa) || '%')
         ORDER BY CASE nivel_riesgo WHEN 'CRITICO' THEN 0 WHEN 'ALTO' THEN 1 WHEN 'MEDIO' THEN 2 ELSE 3 END,
                  fecha_alerta DESC
         FETCH FIRST 500 ROWS ONLY""", p)
    _, estaciones = consultar("SELECT DISTINCT estacion FROM vw_alertas_detalle WHERE :e IS NULL OR estacion = :e ORDER BY 1",
                              {"e": session.get("estacion") if de_estacion() else None})
    q = dict(rep.filtros_a_url(f), estado=estado)
    return render_template("alertas.html", cols=cols, filas=filas, estado=estado, nivel=nivel, f=f,
                           estacion=estacion, estaciones=[x[0] for x in estaciones], q=q,
                           fija=bool(de_estacion()))


@app.route("/alertas/<int:id_alerta>")
@requiere("alertas")
def alerta_detalle(id_alerta):
    if session["rol"] == "AUDITORIA":
        flash("El detalle con datos personales no está disponible para el rol de auditoría.", "error")
        return redirect(url_for("alertas"))
    a = uno("""
        SELECT a.id_alerta, a.fecha_hora, a.valor_detectado, a.valor_umbral, a.detalle, a.estado,
               a.fecha_revision, a.observacion, a.id_funcionario_revisor,
               rd.codigo, rd.nombre AS regla, rd.descripcion AS regla_desc, rd.ambito, rd.ventana_horas,
               ta.nivel_riesgo, ta.nombre AS tipo_alerta,
               c.id_carga, c.fecha_hora AS fecha_carga, c.cantidad_litros, c.metodo_verificacion, c.nro_factura,
               c.estado AS estado_carga, c.id_vehiculo, c.tipo_despacho, c.cantidad_bidones, c.motivo_anulacion,
               v.placa, v.marca, v.modelo, v.capacidad_tanque, v.estado AS estado_vehiculo, v.motivo_bloqueo,
               tv.nombre AS tipo_vehiculo, tv.volumen_max_diario,
               p.id_persona AS id_conductor, p.ci || ' ' || p.expedido AS ci_conductor,
               p.nombres || ' ' || p.apellido_paterno AS conductor, p.estado AS estado_conductor,
               p.motivo_bloqueo AS motivo_bloqueo_persona,
               pr.id_persona AS id_propietario, pr.nombres || ' ' || pr.apellido_paterno AS propietario,
               pr.ci || ' ' || pr.expedido AS ci_propietario,
               e.nombre AS estacion, m.nombre AS municipio
          FROM alerta a
          JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
          JOIN tipo_alerta ta ON ta.id_tipo_alerta = rd.id_tipo_alerta
          JOIN carga c ON c.id_carga = a.id_carga
          LEFT JOIN vehiculo v ON v.id_vehiculo = c.id_vehiculo
          LEFT JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
          JOIN persona p ON p.id_persona = c.id_persona
          JOIN surtidor s ON s.id_surtidor = c.id_surtidor
          JOIN estacion e ON e.id_estacion = s.id_estacion
          JOIN municipio m ON m.id_municipio = e.id_municipio
          LEFT JOIN propiedad_vehiculo pv ON pv.id_vehiculo = v.id_vehiculo AND pv.fecha_fin IS NULL
          LEFT JOIN persona pr ON pr.id_persona = pv.id_persona
         WHERE a.id_alerta = :a AND (:est IS NULL OR s.id_estacion = :est)""", {"a": id_alerta, "est": de_estacion()})
    if not a:
        abort(404)
    a["revisor"] = None
    if a["id_funcionario_revisor"] and session["rol"] in ("SUPERVISOR", "DBA"):
        r = uno("SELECT usuario FROM funcionario WHERE id_funcionario = :f", {"f": a["id_funcionario_revisor"]})
        a["revisor"] = r and r["usuario"]
    cols, cercanas = consultar("""
        SELECT c.id_carga, c.fecha_hora, e.nombre AS estacion, m.nombre AS municipio, c.cantidad_litros,
               c.tipo_despacho AS despacho, c.estado,
               (SELECT LISTAGG(rd.codigo, ', ') WITHIN GROUP (ORDER BY rd.codigo)
                  FROM alerta x JOIN regla_deteccion rd ON rd.id_regla = x.id_regla WHERE x.id_carga = c.id_carga) AS alertas
          FROM carga c
          JOIN surtidor s ON s.id_surtidor = c.id_surtidor
          JOIN estacion e ON e.id_estacion = s.id_estacion
          JOIN municipio m ON m.id_municipio = e.id_municipio
         WHERE (c.id_vehiculo = :v OR (:v IS NULL AND c.id_persona = :p AND c.tipo_despacho = 'BIDON'))
           AND c.fecha_hora BETWEEN :fh - NUMTODSINTERVAL(GREATEST(:vent, 24), 'HOUR')
                                AND :fh + NUMTODSINTERVAL(24, 'HOUR')
         ORDER BY c.fecha_hora""", {"v": a["id_vehiculo"], "p": a["id_conductor"], "fh": a["fecha_carga"],
                                    "vent": a["ventana_horas"]})
    otras = uno("""SELECT COUNT(*) AS total, COUNT(CASE WHEN a.estado IN ('PENDIENTE','EN_REVISION') THEN 1 END) AS abiertas
                     FROM alerta a JOIN carga c ON c.id_carga = a.id_carga
                    WHERE c.id_vehiculo = :v OR (:v IS NULL AND c.id_persona = :p AND c.tipo_despacho = 'BIDON')""",
                {"v": a["id_vehiculo"], "p": a["id_conductor"]})
    cs, solicitudes = consultar("""SELECT id_solicitud, fecha_solicitud, justificacion, estado, respuesta, fecha_resolucion
                                     FROM solicitud_desbloqueo WHERE id_alerta = :a ORDER BY fecha_solicitud""",
                                {"a": id_alerta})
    return render_template("alerta_detalle.html", a=a, cols=cols, cercanas=cercanas, otras=otras,
                           cs=cs, solicitudes=solicitudes)


@app.route("/alertas/<int:id_alerta>/revisar", methods=["POST"])
@requiere("alertas")
def revisar_alerta(id_alerta):
    if not puede("revisar_alerta"):
        flash("Su rol no puede revisar alertas.", "error")
        return volver(url_for("alertas"))
    nuevo = request.form["estado"]
    llamar(ESQUEMA + ".pkg_supervision.revisar_alerta",
           [id_alerta, nuevo, request.form.get("observacion", "").strip() or None])
    flash(f"Alerta #{id_alerta} actualizada a {nuevo}.", "ok")
    return volver(url_for("alertas"))


# ================================================================ solicitudes de desbloqueo
@app.route("/solicitudes")
@requiere("solicitudes")
def solicitudes():
    estado = request.args.get("estado", "PENDIENTE")
    aud = session["rol"] == "AUDITORIA"   # auditoria: sin tablas persona ni vehiculo (datos enmascarados)
    vista_persona = "vw_persona_enmascarada" if aud else "persona"
    ci = "p.ci_enmascarado" if aud else "p.ci"
    placa = "NVL2(sd.id_vehiculo, 'Vehículo #' || sd.id_vehiculo, 'Persona (bidones)')" if aud else "NVL(v.placa, 'Persona (bidones)')"
    join_veh = "" if aud else "LEFT JOIN vehiculo v ON v.id_vehiculo = sd.id_vehiculo"
    cols, filas = consultar(f"""
        SELECT sd.id_solicitud, sd.fecha_solicitud, sd.id_alerta, rd.codigo AS regla,
               {placa} AS bloqueo, {ci} AS ci, p.nombres || ' ' || p.apellido_paterno AS solicitante,
               e.nombre AS estacion, sd.justificacion, sd.estado, sd.respuesta, sd.fecha_resolucion
          FROM solicitud_desbloqueo sd
          JOIN {vista_persona} p ON p.id_persona = sd.id_persona
          JOIN alerta a ON a.id_alerta = sd.id_alerta
          JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
          JOIN carga c ON c.id_carga = a.id_carga
          JOIN surtidor s ON s.id_surtidor = c.id_surtidor
          JOIN estacion e ON e.id_estacion = s.id_estacion
          {join_veh}
         WHERE (:e = 'TODAS' OR sd.estado = :e) AND (:est IS NULL OR s.id_estacion = :est)
         ORDER BY CASE sd.estado WHEN 'PENDIENTE' THEN 0 ELSE 1 END, sd.fecha_solicitud DESC
         FETCH FIRST 300 ROWS ONLY""", {"e": estado, "est": de_estacion()})
    return render_template("solicitudes.html", cols=cols, filas=filas, estado=estado)


@app.route("/solicitudes/<int:ids>/resolver", methods=["POST"])
@requiere("solicitudes")
def resolver_solicitud(ids):
    if not puede("resolver_solicitud"):
        flash("Solo el supervisor de la estación o el DBA resuelven solicitudes.", "error")
        return volver(url_for("solicitudes"))
    aprobar = "S" if request.form.get("decision") == "APROBAR" else "N"
    llamar(ESQUEMA + ".pkg_supervision.resolver_solicitud",
           [ids, aprobar, request.form.get("respuesta", "").strip() or None])
    flash(f"Solicitud #{ids} " + ("aprobada: el bloqueo se levantó." if aprobar == "S" else "rechazada: el bloqueo sigue."), "ok")
    return volver(url_for("solicitudes"))


# ================================================================ vehiculos (RF-03..05)
@app.route("/vehiculos", methods=["GET", "POST"])
@requiere("vehiculos")
def vehiculos():
    if request.method == "POST":
        f = request.form
        with conectar(False) as conn:
            cur = conn.cursor()
            idv = cur.var(int)
            cur.execute(
                """INSERT INTO vehiculo (placa, codigo_rfid, nro_chasis, marca, modelo, anio, cilindrada,
                                         color, id_tipo_vehiculo, id_combustible, capacidad_tanque, uso)
                   VALUES (UPPER(:placa), UPPER(:rfid), UPPER(:chasis), :marca, :modelo, :anio, :cil, :color,
                           :tipo, :comb, :tanque, :uso) RETURNING id_vehiculo INTO :idv""",
                {"placa": f["placa"].strip(), "rfid": f.get("rfid", "").strip() or None,
                 "chasis": f["chasis"].strip(), "marca": f["marca"], "modelo": f["modelo"],
                 "anio": int(f["anio"]), "cil": int(f["cilindrada"]), "color": f.get("color") or None,
                 "tipo": int(f["id_tipo_vehiculo"]), "comb": int(f["id_combustible"]),
                 "tanque": float(f["capacidad_tanque"]), "uso": f.get("uso") or "PARTICULAR", "idv": idv})
            cur.execute("""INSERT INTO propiedad_vehiculo (id_persona, id_vehiculo, documento_respaldo)
                           VALUES (:p, :v, :d)""",
                        {"p": int(f["id_persona"]), "v": idv.getvalue()[0], "d": f["documento"].strip()})
            conn.commit()
        flash("Vehículo registrado con su propietario.", "ok")
        return redirect(url_for("vehiculos"))
    buscar = request.args.get("buscar", "").strip()
    estado = request.args.get("estado") or None
    cols, filas = consultar("""
        SELECT v.id_vehiculo, v.placa, v.codigo_rfid AS rfid, v.marca, v.modelo, v.anio, v.cilindrada,
               tv.nombre AS tipo, c.nombre AS combustible, v.capacidad_tanque AS tanque_l,
               p.nombres || ' ' || p.apellido_paterno AS propietario, v.estado, v.motivo_bloqueo
          FROM vehiculo v
          JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
          JOIN combustible c ON c.id_combustible = v.id_combustible
          LEFT JOIN propiedad_vehiculo pv ON pv.id_vehiculo = v.id_vehiculo AND pv.fecha_fin IS NULL
          LEFT JOIN persona p ON p.id_persona = pv.id_persona
         WHERE (:b IS NULL OR UPPER(v.placa) LIKE '%' || UPPER(:b) || '%' OR UPPER(v.codigo_rfid) LIKE '%' || UPPER(:b) || '%'
                OR UPPER(p.nombres || ' ' || p.apellido_paterno) LIKE '%' || UPPER(:b) || '%' OR p.ci = :b)
           AND (:e IS NULL OR v.estado = :e)
         ORDER BY CASE v.estado WHEN 'BLOQUEADO' THEN 0 ELSE 1 END, v.placa
         FETCH FIRST 300 ROWS ONLY""", {"b": buscar or None, "e": estado})
    _, tipos = consultar("SELECT id_tipo_vehiculo, nombre FROM tipo_vehiculo ORDER BY nombre")
    _, combs = consultar("SELECT id_combustible, nombre FROM combustible WHERE estado = 'ACTIVO' ORDER BY nombre")
    _, personas = consultar("SELECT id_persona, ci || ' - ' || nombres || ' ' || apellido_paterno FROM persona ORDER BY apellido_paterno")
    return render_template("vehiculos.html", cols=cols, filas=filas, tipos=tipos, combs=combs,
                           personas=personas, buscar=buscar, estado=estado)


@app.route("/vehiculos/<int:idv>/estado", methods=["POST"])
@requiere("vehiculos")
def estado_vehiculo(idv):
    if not puede("bloquear"):
        flash("Solo el supervisor de la estación o el DBA pueden bloquear o desbloquear vehículos.", "error")
        return volver(url_for("vehiculos"))
    nuevo = request.form["estado"]
    llamar(ESQUEMA + ".pkg_supervision.cambiar_estado_vehiculo",
           [idv, nuevo, request.form.get("motivo", "").strip() or None])
    flash(f"Vehículo actualizado a {nuevo}. El cambio queda en auditoría.", "ok")
    return volver(url_for("vehiculos"))


# ================================================================ personas (RF-01, RF-05)
@app.route("/personas", methods=["GET", "POST"])
@requiere("personas")
def personas():
    if request.method == "POST":
        if not puede("editar_persona"):
            abort(403)
        f = request.form
        ejecutar(
            """INSERT INTO persona (ci, complemento, expedido, nombres, apellido_paterno, apellido_materno,
                                    fecha_nacimiento, telefono, email, direccion, id_municipio)
               VALUES (:ci, :comp, :exp, :nom, :ap, :am, TO_DATE(:fn, 'YYYY-MM-DD'), :tel, :email, :dir, :mun)""",
            {"ci": f["ci"].strip(), "comp": f.get("complemento", "").strip().upper() or None, "exp": f["expedido"],
             "nom": f["nombres"].strip(), "ap": f["apellido_paterno"].strip(),
             "am": f.get("apellido_materno", "").strip() or None, "fn": f["fecha_nacimiento"],
             "tel": f.get("telefono") or None, "email": f.get("email") or None,
             "dir": f.get("direccion") or None, "mun": int(f["id_municipio"])})
        flash("Persona registrada.", "ok")
        return redirect(url_for("personas"))
    buscar = request.args.get("buscar", "").strip() or None
    if session["rol"] == "AUDITORIA":
        cols, filas = consultar("""
            SELECT id_persona, ci_enmascarado, expedido, nombres, apellido_paterno, inicial_materno,
                   telefono_enmascarado, estado
              FROM vw_persona_enmascarada
             WHERE (:b IS NULL OR UPPER(nombres || ' ' || apellido_paterno) LIKE '%' || UPPER(:b) || '%')
             ORDER BY apellido_paterno FETCH FIRST 300 ROWS ONLY""", {"b": buscar})
        municipios = []
    else:
        cols, filas = consultar("""
            SELECT p.id_persona, p.ci, p.complemento, p.expedido, p.nombres, p.apellido_paterno,
                   p.apellido_materno, p.telefono, m.nombre AS municipio,
                   (SELECT COUNT(*) FROM propiedad_vehiculo pv WHERE pv.id_persona = p.id_persona AND pv.fecha_fin IS NULL) AS vehiculos,
                   p.estado, p.motivo_bloqueo
              FROM persona p JOIN municipio m ON m.id_municipio = p.id_municipio
             WHERE (:b IS NULL OR p.ci = :b OR UPPER(p.nombres || ' ' || p.apellido_paterno || ' ' || p.apellido_materno)
                    LIKE '%' || UPPER(:b) || '%')
             ORDER BY CASE p.estado WHEN 'BLOQUEADO' THEN 0 ELSE 1 END, p.apellido_paterno
             FETCH FIRST 300 ROWS ONLY""", {"b": buscar})
        _, municipios = consultar("SELECT id_municipio, nombre || ' (' || departamento || ')' FROM municipio ORDER BY nombre")
    return render_template("personas.html", cols=cols, filas=filas, municipios=municipios, buscar=buscar or "")


@app.route("/personas/<int:idp>/editar", methods=["GET", "POST"])
@requiere("personas")
def editar_persona(idp):
    if not puede("editar_persona"):
        flash("Su rol no puede editar personas.", "error")
        return redirect(url_for("personas"))
    if request.method == "POST":
        f = request.form
        ejecutar("""UPDATE persona SET nombres = :nom, apellido_paterno = :ap, apellido_materno = :am,
                           telefono = :tel, email = :email, direccion = :dir, id_municipio = :mun
                     WHERE id_persona = :id""",
                 {"nom": f["nombres"].strip(), "ap": f["apellido_paterno"].strip(),
                  "am": f.get("apellido_materno", "").strip() or None, "tel": f.get("telefono") or None,
                  "email": f.get("email") or None, "dir": f.get("direccion") or None,
                  "mun": int(f["id_municipio"]), "id": idp})
        flash("Datos de la persona actualizados.", "ok")
        return redirect(url_for("personas", buscar=request.form.get("ci", "")))
    p = uno("SELECT * FROM persona WHERE id_persona = :i", {"i": idp})
    if not p:
        abort(404)
    _, municipios = consultar("SELECT id_municipio, nombre || ' (' || departamento || ')' FROM municipio ORDER BY nombre")
    _, vehs = consultar("""
        SELECT v.placa, v.marca || ' ' || v.modelo AS vehiculo, pv.fecha_inicio, pv.fecha_fin, pv.documento_respaldo,
               CASE WHEN pv.fecha_fin IS NULL THEN 'VIGENTE' ELSE 'HISTORICO' END AS estado
          FROM propiedad_vehiculo pv JOIN vehiculo v ON v.id_vehiculo = pv.id_vehiculo
         WHERE pv.id_persona = :i ORDER BY pv.fecha_fin NULLS FIRST, pv.fecha_inicio DESC""", {"i": idp})
    huellas = consultar("SELECT dedo, calidad, fecha_registro, estado FROM huella_digital WHERE id_persona = :i", {"i": idp})[1]
    return render_template("persona_editar.html", p=p, municipios=municipios, vehs=vehs, huellas=huellas)


@app.route("/personas/<int:idp>/estado", methods=["POST"])
@requiere("personas")
def estado_persona(idp):
    if not puede("bloquear"):
        flash("Solo el supervisor de la estación o el DBA pueden bloquear personas.", "error")
        return volver(url_for("personas"))
    nuevo = request.form["estado"]
    llamar(ESQUEMA + ".pkg_supervision.cambiar_estado_persona",
           [idp, nuevo, request.form.get("motivo", "").strip() or None])
    flash(f"Persona actualizada a {nuevo}.", "ok")
    return volver(url_for("personas"))


@app.route("/personas/<int:idp>/huella", methods=["POST"])
@requiere("personas")
def registrar_huella(idp):
    if not puede("registrar_huella"):
        flash("Su rol no puede registrar huellas.", "error")
        return redirect(url_for("personas"))
    f = request.form
    try:
        calidad = int(f.get("calidad") or 80)
    except ValueError:
        calidad = 80
    llamar(ESQUEMA + ".pkg_registro.registrar_huella", [idp, f["dedo"], f.get("plantilla", ""), calidad])
    flash("Huella registrada. Oracle guarda solo su hash; la anterior del mismo dedo quedó REVOCADA.", "ok")
    return redirect(url_for("editar_persona", idp=idp))


@app.route("/personas/<int:idp>/portal", methods=["POST"])
@requiere("personas")
def clave_portal(idp):
    if not puede("editar_persona"):
        abort(403)
    clave = request.form.get("clave", "")
    llamar(ESQUEMA + ".pkg_registro.fijar_clave_portal",
           [idp, clave, hash_clave_portal(clave) if clave_portal_valida(clave) else None])
    flash("Clave del portal guardada. La persona ya puede entrar al portal con su CI.", "ok")
    return redirect(url_for("editar_persona", idp=idp))


# ================================================================ personal y cuentas (solo DBA)
ROLES_CUENTA = ["EMPLEADO", "ESTACION", "SUPERVISOR", "AUDITORIA", "DBA"]


@app.route("/personal", methods=["GET", "POST"])
@requiere("personal")
def personal():
    if request.method == "POST":
        f = request.form
        try:
            args = [f["usuario"].strip().upper(), f["clave"], int(f["id_persona"]), f["rol"],
                    int(f["id_estacion"]) if f.get("id_estacion") else None,
                    f["institucion"].strip(), f["cargo"].strip()]
        except (KeyError, ValueError):
            flash("Complete todos los datos de la cuenta.", "error")
            return redirect(url_for("personal"))
        llamar(ESQUEMA + ".pkg_admin.crear_personal", args)
        flash(f"Cuenta {args[0]} creada en Oracle con el rol {args[3]}.", "ok")
        return redirect(url_for("personal"))
    cols, filas = consultar("""
        SELECT f.id_funcionario, f.usuario, p.nombres || ' ' || p.apellido_paterno AS nombre, f.rol,
               e.nombre AS estacion, f.cargo, f.fecha_alta, f.estado,
               CASE WHEN au.username IS NULL THEN 'NO EXISTE' ELSE 'CREADA' END AS cuenta_oracle
          FROM funcionario f JOIN persona p ON p.id_persona = f.id_persona
          LEFT JOIN estacion e ON e.id_estacion = f.id_estacion
          LEFT JOIN all_users au ON au.username = f.usuario
         ORDER BY CASE f.rol WHEN 'DBA' THEN 0 WHEN 'AUDITORIA' THEN 1 WHEN 'SUPERVISOR' THEN 2
                             WHEN 'ESTACION' THEN 3 ELSE 4 END, e.nombre, f.usuario""")
    _, personas = consultar("""SELECT id_persona, ci || ' - ' || nombres || ' ' || apellido_paterno FROM persona
                                WHERE id_persona NOT IN (SELECT id_persona FROM funcionario) ORDER BY apellido_paterno""")
    _, estaciones = consultar("SELECT id_estacion, nombre FROM estacion ORDER BY nombre")
    return render_template("personal.html", cols=cols, filas=filas, personas=personas, estaciones=estaciones,
                           roles=ROLES_CUENTA)


@app.route("/personal/<int:idf>/estado", methods=["POST"])
@requiere("personal")
def personal_estado(idf):
    llamar(ESQUEMA + ".pkg_admin.cambiar_estado_personal", [idf, request.form["estado"]])
    flash("Estado actualizado. Si quedó SUSPENDIDO o INACTIVO, su cuenta de Oracle quedó bloqueada.", "ok")
    return redirect(url_for("personal"))


@app.route("/personal/<int:idf>/clave", methods=["POST"])
@requiere("personal")
def personal_clave(idf):
    llamar(ESQUEMA + ".pkg_admin.restablecer_clave", [idf, request.form.get("clave", "")])
    flash("Clave restablecida y cuenta desbloqueada.", "ok")
    return redirect(url_for("personal"))


# ================================================================ PORTAL DEL USUARIO (ciudadano)
def _portal_requerido():
    return session.get("portal_id")


@app.route("/portal/login", methods=["GET", "POST"])
def portal_login():
    return redirect(url_for("login"))


@app.route("/portal/salir")
def portal_salir():
    session.clear()
    return redirect(url_for("login"))


@app.route("/portal")
def portal():
    idp = _portal_requerido()
    if not idp:
        return redirect(url_for("login"))
    try:
        _, perfil = cursor_portal(ESQUEMA + ".pkg_portal.mi_perfil", [idp])
        bc, bloqueos = cursor_portal(ESQUEMA + ".pkg_portal.mis_bloqueos", [idp])
        sc, solicitudes = cursor_portal(ESQUEMA + ".pkg_portal.mis_solicitudes", [idp])
        vc, vehiculos = cursor_portal(ESQUEMA + ".pkg_portal.mis_vehiculos", [idp])
        cc, cargas_ = cursor_portal(ESQUEMA + ".pkg_portal.mis_cargas", [idp])
    except oracledb.Error as e:
        flash(mensaje_oracle(e), "error")
        return redirect(url_for("login"))
    return render_template("portal.html", perfil=perfil[0] if perfil else None, bc=bc, bloqueos=bloqueos,
                           sc=sc, solicitudes=solicitudes, vc=vc, vehiculos=vehiculos, cc=cc, cargas=cargas_)


@app.route("/portal/solicitar", methods=["POST"])
def portal_solicitar():
    idp = _portal_requerido()
    if not idp:
        return redirect(url_for("login"))
    if limite_superado("solicitud", maximo=20):
        flash("Demasiadas solicitudes seguidas. Intente más tarde.", "error")
        return redirect(url_for("portal") + "#bloqueos")
    registrar_intento("solicitud")
    try:
        with conectar(portal=True) as conn:
            conn.cursor().callproc(ESQUEMA + ".pkg_portal.solicitar_desbloqueo",
                                   [idp, int(request.form["id_alerta"]), request.form.get("justificacion", "")])
            conn.commit()
        flash("Solicitud enviada. El supervisor de la estación la revisará; vea su respuesta en «Mis solicitudes».", "ok")
    except (oracledb.Error, KeyError, ValueError) as e:
        flash(mensaje_oracle(e) if isinstance(e, oracledb.Error) else "Datos incompletos.", "error")
    return redirect(url_for("portal") + "#bloqueos")


# ================================================================ estaciones y balance (RF-06, RF-24)
@app.route("/estaciones")
@requiere("estaciones")
def estaciones():
    f = rep.leer_filtros(request.args)
    cols, filas = consultar("""
        SELECT e.codigo_anh, e.nombre, e.razon_social, e.nit, m.nombre AS municipio, e.latitud, e.longitud,
               (SELECT COUNT(*) FROM surtidor s WHERE s.id_estacion = e.id_estacion) AS surtidores,
               (SELECT COUNT(*) FROM surtidor s WHERE s.id_estacion = e.id_estacion AND s.estado = 'OPERATIVO') AS operativos,
               e.estado
          FROM estacion e JOIN municipio m ON m.id_municipio = e.id_municipio ORDER BY e.nombre""")
    bcols, bfilas = rep.balance(f)
    return render_template("estaciones.html", cols=cols, filas=filas, bcols=bcols, bfilas=bfilas, f=f,
                           q=rep.filtros_a_url(f), op=rep.opciones_filtro(),
                           tol=(rep.TOLERANCIA_PCT, rep.TOLERANCIA_MIN))


# ================================================================ reglas (RF-17, CU-13)
CODIGOS_MOTOR = {
    "RD-01": "Volumen acumulado en la ventana (litros)",
    "RD-02": "Estaciones distintas en la ventana",
    "RD-03": "Número de cargas en la ventana",
    "RD-04": "Porcentaje del tanque acumulado en la ventana",
    "RD-05": "Velocidad implícita entre estaciones (km/h)",
    "RD-06": "Porcentaje del tanque en una sola carga",
    "RD-07": "Litros en bidones por persona en la ventana",
    "RD-08": "Número de despachos en bidones por persona en la ventana",
}


def _datos_regla(f):
    return {"nombre": f["nombre"].strip(), "descripcion": f.get("descripcion", "").strip() or None,
            "id_tipo_alerta": int(f["id_tipo_alerta"]),
            "id_tipo_vehiculo": int(f["id_tipo_vehiculo"]) if f.get("id_tipo_vehiculo") else None,
            "ambito": f["ambito"], "valor_umbral": float(f["valor_umbral"]),
            "ventana_horas": int(f["ventana_horas"]), "margen_error_pct": float(f.get("margen_error_pct") or 0),
            "prioridad": int(f.get("prioridad") or 1), "activa": f.get("activa", "S"),
            "fecha_inicio": datetime.strptime(f["fecha_inicio"], "%Y-%m-%d"),
            "fecha_fin": datetime.strptime(f["fecha_fin"], "%Y-%m-%d") if f.get("fecha_fin") else None}


@app.route("/reglas", methods=["GET", "POST"])
@requiere("reglas")
def reglas():
    if request.method == "POST":
        if not puede("editar_reglas"):
            flash("Solo el administrador puede modificar reglas.", "error")
            return redirect(url_for("reglas"))
        f = request.form
        try:
            d = _datos_regla(f)
        except (KeyError, ValueError):
            flash("Revise los valores de la regla.", "error")
            return redirect(url_for("reglas"))
        if d["valor_umbral"] <= 0 or d["ventana_horas"] <= 0 or d["margen_error_pct"] < 0:
            flash("El umbral y la ventana deben ser mayores a cero y el margen no puede ser negativo.", "error")
            return redirect(url_for("reglas"))
        if f.get("id_regla"):
            ejecutar("""UPDATE regla_deteccion SET nombre = :nombre, descripcion = :descripcion,
                               id_tipo_alerta = :id_tipo_alerta, id_tipo_vehiculo = :id_tipo_vehiculo,
                               ambito = :ambito, valor_umbral = :valor_umbral, ventana_horas = :ventana_horas,
                               margen_error_pct = :margen_error_pct, prioridad = :prioridad, activa = :activa,
                               fecha_inicio = :fecha_inicio, fecha_fin = :fecha_fin
                         WHERE id_regla = :id""", dict(d, id=int(f["id_regla"])))
            flash("Regla actualizada. Las próximas cargas usan la nueva configuración y el cambio queda en auditoría.", "ok")
        else:
            base = f.get("base", "")
            if base not in CODIGOS_MOTOR:
                flash("Elija qué cálculo del motor usa la regla.", "error")
                return redirect(url_for("reglas"))
            sufijo = "".join(ch for ch in f.get("sufijo", "").upper() if ch.isalnum())[:8]
            codigo = base + ("-" + sufijo if sufijo else "")
            ejecutar("""INSERT INTO regla_deteccion (codigo, nombre, descripcion, id_tipo_alerta, id_tipo_vehiculo,
                                    ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad,
                                    activa, fecha_inicio, fecha_fin)
                        VALUES (:codigo, :nombre, :descripcion, :id_tipo_alerta, :id_tipo_vehiculo, :ambito,
                                :parametro, :valor_umbral, :ventana_horas, :margen_error_pct, :prioridad,
                                :activa, :fecha_inicio, :fecha_fin)""",
                     dict(d, codigo=codigo, parametro=base))
            flash(f"Regla {codigo} creada.", "ok")
        return redirect(url_for("reglas"))
    _, filas = consultar("""
        SELECT r.id_regla, r.codigo, r.nombre, ta.nivel_riesgo, r.ambito, tv.nombre AS tipo_vehiculo,
               r.valor_umbral, r.ventana_horas, r.margen_error_pct, r.prioridad, r.activa,
               r.fecha_inicio, r.fecha_fin, r.descripcion, r.id_tipo_alerta, r.id_tipo_vehiculo,
               (SELECT COUNT(*) FROM alerta a WHERE a.id_regla = r.id_regla) AS alertas
          FROM regla_deteccion r
          JOIN tipo_alerta ta ON ta.id_tipo_alerta = r.id_tipo_alerta
          LEFT JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = r.id_tipo_vehiculo
         ORDER BY r.codigo""")
    _, tipos_alerta = consultar("SELECT id_tipo_alerta, codigo || ' - ' || nombre || ' (' || nivel_riesgo || ')' FROM tipo_alerta ORDER BY codigo")
    _, tipos_veh = consultar("SELECT id_tipo_vehiculo, nombre FROM tipo_vehiculo ORDER BY nombre")
    editar = request.args.get("editar", type=int)
    return render_template("reglas.html", filas=filas, tipos_alerta=tipos_alerta, tipos_veh=tipos_veh,
                           codigos=CODIGOS_MOTOR, editar=editar, es_admin=puede("editar_reglas"))


# ================================================================ reportes (RF-20..23, RF-30)
@app.route("/reportes")
@app.route("/reportes/<clave>")
@requiere("reportes")
def reportes(clave=None):
    disponibles = {k: v for k, v in rep.REPORTES.items() if session["rol"] in v[3]}
    if clave is None:
        clave = next(iter(disponibles))
    if clave not in disponibles:
        flash("Ese reporte no está disponible para su rol.", "error")
        return redirect(url_for("reportes"))
    f = rep.leer_filtros(request.args)
    minimo = request.args.get("minimo", 2, type=int)
    titulo, rfs, funcion, _ = disponibles[clave]
    tablas = funcion(f, minimo) if clave == "reincidentes" else funcion(f)
    q = rep.filtros_a_url(f)
    if clave == "reincidentes":
        q["minimo"] = minimo
    return render_template("reportes.html", clave=clave, titulo=titulo, rfs=rfs, tablas=tablas,
                           disponibles=disponibles, f=f, q=q, minimo=minimo,
                           op=rep.opciones_filtro() if session["rol"] != "AUDITORIA" else None)


# ================================================================ auditoria (RF-33, RF-34, CU-14)
def _consulta_historial():
    f = rep.leer_filtros(request.args, dias_defecto=30)
    p = {"desde": f["desde"], "hasta": f["hasta"],
         "tabla": request.args.get("tabla") or None,
         "reg": request.args.get("registro", type=int),
         "op": request.args.get("operacion") or None,
         "usr": (request.args.get("usuario") or "").strip() or None}
    # fecha_evento = cuando ocurrio el hecho; fecha_auditoria = cuando Oracle lo registro
    sql = """SELECT id_historial, fecha_evento, fecha_hora AS fecha_auditoria, tabla_afectada, id_registro, operacion, columna,
                    valor_anterior, valor_nuevo, id_funcionario, usuario_bd, ip_origen
               FROM historial
              WHERE fecha_evento >= :desde AND fecha_evento < :hasta + 1
                AND (:tabla IS NULL OR tabla_afectada = :tabla)
                AND (:reg IS NULL OR id_registro = :reg)
                AND (:op IS NULL OR operacion = :op)
                AND (:usr IS NULL OR UPPER(usuario_bd) LIKE '%' || UPPER(:usr) || '%'
                     OR TO_CHAR(id_funcionario) = :usr)
              ORDER BY id_historial DESC"""
    return f, p, sql


@app.route("/historial")
@requiere("historial")
def historial():
    f, p, sql = _consulta_historial()
    cols, filas = consultar(sql + " FETCH FIRST 500 ROWS ONLY", p)
    _, tablas = consultar("SELECT DISTINCT tabla_afectada FROM historial ORDER BY 1")
    q = {k: v for k, v in request.args.items() if v}
    return render_template("historial.html", cols=cols, filas=filas, f=f, p=p,
                           tablas=[t[0] for t in tablas], q=q)


# ================================================================ exportar a Excel (CSV)
def _csv(nombre, tablas):
    buf = io.StringIO()
    w = csv.writer(buf, delimiter=";")
    w.writerow([f"TRAZIA - {celda_csv(nombre)}", f"Generado {datetime.now():%d/%m/%Y %H:%M} por {session.get('usuario')}"])
    for titulo, cols, filas in tablas:
        w.writerow([])
        w.writerow([titulo])
        w.writerow(cols)
        for fila in filas:
            w.writerow([celda_csv(v) for v in fila])
    archivo = "trazia_" + "".join(ch if ch.isalnum() else "_" for ch in nombre.lower()) + f"_{datetime.now():%Y%m%d_%H%M}.csv"
    return Response("﻿" + buf.getvalue(), mimetype="text/csv",
                    headers={"Content-Disposition": f"attachment; filename={archivo}"})


@app.route("/exportar/<clave>")
def exportar(clave):
    if "usuario" not in session:
        return redirect(url_for("login"))
    rol = session["rol"]
    try:
        if clave in rep.REPORTES and rol in rep.REPORTES[clave][3]:
            f = rep.leer_filtros(request.args)
            funcion = rep.REPORTES[clave][2]
            tablas = funcion(f, request.args.get("minimo", 2, type=int)) if clave == "reincidentes" else funcion(f)
            return _csv(rep.REPORTES[clave][0], tablas)
        if clave == "historial" and rol in {"DBA", "AUDITORIA", "SUPERVISOR"}:
            _, p, sql = _consulta_historial()
            return _csv("Auditoria", [("Historial de auditoría", *consultar(sql, p))])
        if clave == "cargas" and rol != "AUDITORIA":
            return _csv("Cargas", [("Historial de cargas", *consultar(SQL_CARGAS, _filtros_cargas()))])
        if clave == "alertas" and rol in {"DBA", "SUPERVISOR", "ESTACION", "AUDITORIA", "EMPLEADO"}:
            f = rep.leer_filtros(request.args, dias_defecto=90)
            return _csv("Alertas", [("Alertas", *consultar(
                """SELECT * FROM vw_alertas_detalle WHERE fecha_alerta >= :desde AND fecha_alerta < :hasta + 1
                    ORDER BY fecha_alerta DESC""", {"desde": f["desde"], "hasta": f["hasta"]}))])
    except oracledb.DatabaseError as e:
        flash(mensaje_oracle(e), "error")
        return redirect(url_for("panel"))
    flash("Su rol no puede exportar ese reporte.", "error")
    return redirect(url_for("panel"))


# ================================================================ administracion (RF-02, 04, 06..09, 25, 26)
@app.route("/admin")
@requiere("gestion")
def gestion():
    grupos = {}
    for clave, m in gmod.MODULOS.items():
        if session["rol"] in m["roles"]:
            n = uno(f"SELECT COUNT(*) AS n FROM ({m['listar']})")["n"]
            grupos.setdefault(m["grupo"], []).append((clave, m["titulo"], n, m.get("rf", "")))
    return render_template("gestion_inicio.html", grupos=grupos)


def _modulo(nombre):
    m = gmod.MODULOS.get(nombre)
    if not m:
        abort(404)
    if session["rol"] not in m["roles"]:
        flash("Su rol no tiene acceso a ese módulo.", "error")
        return None
    return m


def _opciones(campos):
    ops = {}
    for nombre, _, tipo, _, src in campos:
        if tipo == "select":
            ops[nombre] = consultar(gmod.OPC[src])[1] if isinstance(src, str) else [(x, x) for x in src]
    return ops


@app.route("/admin/<nombre>", methods=["GET", "POST"])
@requiere("gestion")
def gestion_modulo(nombre):
    m = _modulo(nombre)
    if m is None:
        return redirect(url_for("gestion"))
    if request.method == "POST":
        try:
            datos = gmod.convertir(m["campos"], request.form)
        except ValueError as e:
            flash(str(e), "error")
            return redirect(url_for("gestion_modulo", nombre=nombre))
        if m.get("transformar"):
            datos = m["transformar"](datos)
        try:
            with conectar(False) as conn:
                cur = conn.cursor()
                if callable(m["insertar"]):
                    m["insertar"](datos, cur, session)
                else:
                    cur.execute(m["insertar"], datos)
                conn.commit()
            flash("Registro guardado correctamente.", "ok")
        except oracledb.DatabaseError as e:
            flash("No se pudo guardar: " + mensaje_oracle(e), "error")
        return redirect(url_for("gestion_modulo", nombre=nombre))
    cols, filas = consultar(m["listar"])
    acciones = m.get("acciones", [])
    ops = _opciones(m["campos"])
    for a in acciones:
        ops.update({f"acc_{k}": v for k, v in _opciones(a["campos"]).items()})
    return render_template("gestion_modulo.html", m=m, nombre=nombre, cols=cols, filas=filas,
                           ops=ops, acciones=acciones, defaults=m.get("defaults", {}))


@app.route("/admin/<nombre>/<int:idr>/<int:n>", methods=["POST"])
@requiere("gestion")
def gestion_accion(nombre, idr, n):
    m = _modulo(nombre)
    if m is None:
        return redirect(url_for("gestion"))
    a = m["acciones"][n]
    try:
        datos = gmod.convertir(a["campos"], request.form)
        datos["id"] = idr
        ejecutar(a["sql"], datos)
        flash("Cambio guardado.", "ok")
    except ValueError as e:
        flash(str(e), "error")
    except oracledb.DatabaseError as e:
        flash("No se pudo guardar: " + mensaje_oracle(e), "error")
    return redirect(url_for("gestion_modulo", nombre=nombre))


@app.errorhandler(404)
def no_encontrado(e):
    return render_template("mensaje.html", titulo="No encontrado", texto="La página o el registro no existe."), 404


@app.errorhandler(403)
def prohibido(e):
    return render_template("mensaje.html", titulo="Sin permiso", texto="Su rol no puede realizar esa acción."), 403


if __name__ == "__main__":
    puerto = int(os.environ.get("PORT", 5000))
    print(f"TRAZIA conectado a {DSN} (esquema {ESQUEMA}).")
    print(f"Abra http://localhost:{puerto}  (Ctrl+C para detener)")
    try:
        from waitress import serve   # servidor de produccion (no el de desarrollo de Flask)
        serve(app, host=os.environ.get("HOST", "127.0.0.1"), port=puerto, threads=8)
    except ImportError:
        app.run(host=os.environ.get("HOST", "127.0.0.1"), port=puerto, debug=False)
