# -*- coding: utf-8 -*-
"""
Capa de LOGICA DE NEGOCIO analitica (RNF-05): filtros, dashboard y reportes.
  RF-20 reincidentes          RF-22 consumo acumulado (vehiculo y propietario)
  RF-23 esperado vs real      RF-24 balance volumetrico con conteo fisico
  RF-27..RF-30 dashboard, filtros, situaciones criticas y reportes exportables
"""
from datetime import date, datetime, timedelta

from flask import session, has_request_context
from db import consultar, uno

# ---------------------------------------------------------------- filtros (RF-28)
FILTRO_CARGA = """
       c.fecha_hora >= :desde AND c.fecha_hora < :hasta + 1
   AND (:est IS NULL OR s.id_estacion = :est)
   AND (:comb IS NULL OR s.id_combustible = :comb)
   AND (:tipo IS NULL OR v.id_tipo_vehiculo = :tipo)
   AND (:placa IS NULL OR UPPER(v.placa) LIKE '%' || UPPER(:placa) || '%')"""

JOIN_CARGA = """carga c
  JOIN surtidor s ON s.id_surtidor = c.id_surtidor
  LEFT JOIN vehiculo v ON v.id_vehiculo = c.id_vehiculo"""


def _fecha(txt, defecto):
    try:
        return datetime.strptime(txt, "%Y-%m-%d") if txt else defecto
    except ValueError:
        return defecto


def _entero(txt):
    try:
        return int(txt) if txt not in (None, "") else None
    except ValueError:
        return None


def leer_filtros(args, dias_defecto=30):
    hoy = datetime.combine(date.today(), datetime.min.time())
    hasta = _fecha(args.get("hasta"), hoy)
    desde = _fecha(args.get("desde"), hasta - timedelta(days=dias_defecto - 1))
    if desde > hasta:
        desde, hasta = hasta, desde
    # Empleado, estacion y supervisor solo ven SU estacion
    propia = session.get("id_estacion") if has_request_context() and session.get("rol") in ("EMPLEADO", "ESTACION", "SUPERVISOR") else None
    return {
        "desde": desde, "hasta": hasta,
        "est": propia or _entero(args.get("est")), "comb": _entero(args.get("comb")),
        "tipo": _entero(args.get("tipo")),
        "placa": (args.get("placa") or "").strip() or None,
    }


def dias(f):
    return (f["hasta"] - f["desde"]).days + 1


def periodo_anterior(f):
    n = dias(f)
    g = dict(f)
    g["hasta"] = f["desde"] - timedelta(days=1)
    g["desde"] = g["hasta"] - timedelta(days=n - 1)
    return g


def filtros_a_url(f):
    """Para conservar los filtros en enlaces y exportaciones."""
    out = {"desde": f["desde"].strftime("%Y-%m-%d"), "hasta": f["hasta"].strftime("%Y-%m-%d")}
    for k in ("est", "comb", "tipo", "placa"):
        if f.get(k):
            out[k] = f[k]
    return out


def opciones_filtro():
    return {
        "estaciones": consultar("SELECT id_estacion, nombre FROM estacion WHERE :e IS NULL OR id_estacion = :e ORDER BY nombre",
                                {"e": session.get("id_estacion") if session.get("rol") in ("EMPLEADO", "ESTACION", "SUPERVISOR") else None})[1],
        "combustibles": consultar("SELECT id_combustible, nombre FROM combustible ORDER BY nombre")[1],
        "tipos": consultar("SELECT id_tipo_vehiculo, nombre FROM tipo_vehiculo ORDER BY nombre")[1],
    }


# ---------------------------------------------------------------- KPIs (RF-27, CA-12)
def kpis(f):
    k = uno(f"""
        SELECT COUNT(CASE WHEN c.estado = 'VALIDA' THEN 1 END)                                  AS cargas,
               NVL(SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros END), 0)           AS litros,
               NVL(SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros * sc.precio_venta END), 0)     AS cobrado,
               NVL(SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros * sc.monto_subvencion END), 0) AS subvencion,
               COUNT(DISTINCT CASE WHEN c.estado = 'VALIDA' THEN c.id_vehiculo END)            AS vehiculos,
               COUNT(DISTINCT CASE WHEN c.estado = 'VALIDA' THEN c.id_persona END)             AS personas,
               COUNT(CASE WHEN c.estado = 'ANULADA' THEN 1 END)                                AS anuladas,
               COUNT(CASE WHEN c.estado = 'BLOQUEADA' THEN 1 END)                              AS bloqueadas
          FROM {JOIN_CARGA}
          JOIN subvencion_combustible sc ON sc.id_subvencion = c.id_subvencion
         WHERE {FILTRO_CARGA}""", f)
    a = uno(f"""
        SELECT COUNT(*)                                                         AS alertas,
               COUNT(DISTINCT a.id_carga)                                       AS cargas_con_alerta,
               COUNT(CASE WHEN a.estado IN ('PENDIENTE', 'EN_REVISION')
                           AND ta.nivel_riesgo IN ('ALTO', 'CRITICO') THEN 1 END) AS criticas_abiertas,
               COUNT(CASE WHEN a.estado IN ('PENDIENTE', 'EN_REVISION') THEN 1 END) AS abiertas
          FROM alerta a
          JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
          JOIN tipo_alerta ta ON ta.id_tipo_alerta = rd.id_tipo_alerta
          JOIN {JOIN_CARGA} ON c.id_carga = a.id_carga
         WHERE {FILTRO_CARGA}""", f)
    r = uno(f"""
        SELECT COUNT(*) AS reincidentes FROM (
            SELECT c.id_vehiculo FROM alerta a JOIN {JOIN_CARGA} ON c.id_carga = a.id_carga
             WHERE {FILTRO_CARGA}
             GROUP BY c.id_vehiculo HAVING COUNT(*) >= 2)""", f)
    k.update(a)
    k.update(r)
    k["litros_por_carga"] = (k["litros"] / k["cargas"]) if k["cargas"] else 0
    k["pct_con_alerta"] = (100.0 * k["cargas_con_alerta"] / k["cargas"]) if k["cargas"] else 0
    return k


def variacion(actual, anterior):
    if not anterior:
        return None  # sin base de comparacion
    return 100.0 * (actual - anterior) / anterior


# ---------------------------------------------------------------- tendencias
def tendencia(f):
    n = dias(f)
    unidad = "DD" if n <= 62 else "IW"
    _, filas = consultar(f"""
        SELECT TRUNC(c.fecha_hora, '{unidad}') AS dia,
               NVL(SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros END), 0) AS litros,
               COUNT(CASE WHEN c.estado = 'VALIDA' THEN 1 END) AS cargas
          FROM {JOIN_CARGA}
         WHERE {FILTRO_CARGA}
         GROUP BY TRUNC(c.fecha_hora, '{unidad}')""", f)
    _, fal = consultar(f"""
        SELECT TRUNC(c.fecha_hora, '{unidad}') AS dia, COUNT(*) AS alertas
          FROM alerta a JOIN {JOIN_CARGA} ON c.id_carga = a.id_carga
         WHERE {FILTRO_CARGA}
         GROUP BY TRUNC(c.fecha_hora, '{unidad}')""", f)
    al = {x[0].date(): x[1] for x in fal}
    filas = [(x[0], x[1], x[2], al.get(x[0].date(), 0)) for x in filas]
    datos = {fila[0].date(): fila[1:] for fila in filas}
    serie = []
    d = f["desde"].date()
    paso = timedelta(days=1 if unidad == "DD" else 7)
    if unidad == "IW":
        d = d - timedelta(days=d.weekday())
    while d <= f["hasta"].date():
        litros, cargas, alertas = datos.get(d, (0, 0, 0))
        serie.append({"etiqueta": d.strftime("%d/%m"), "litros": float(litros),
                      "cargas": int(cargas), "alertas": int(alertas)})
        d += paso
    return serie, ("día" if unidad == "DD" else "semana")


# ---------------------------------------------------------------- rankings
def ranking_vehiculos(f, n=10):
    return consultar(f"""
        SELECT v.placa, tv.nombre AS tipo, COUNT(*) AS cargas, SUM(c.cantidad_litros) AS litros,
               COUNT(DISTINCT s.id_estacion) AS estaciones,
               (SELECT COUNT(*) FROM alerta a JOIN carga c3 ON c3.id_carga = a.id_carga
                 WHERE c3.id_vehiculo = v.id_vehiculo AND c3.fecha_hora >= :desde AND c3.fecha_hora < :hasta + 1) AS alertas
          FROM {JOIN_CARGA}
          JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
         WHERE c.estado = 'VALIDA' AND {FILTRO_CARGA}
         GROUP BY v.id_vehiculo, v.placa, tv.nombre
         ORDER BY litros DESC FETCH FIRST {int(n)} ROWS ONLY""", f)


SQL_PROPIETARIO = """
  LEFT JOIN propiedad_vehiculo pv ON pv.id_vehiculo = c.id_vehiculo
        AND pv.fecha_inicio <= CAST(c.fecha_hora AS DATE)
        AND (pv.fecha_fin IS NULL OR pv.fecha_fin >= TRUNC(c.fecha_hora))
  LEFT JOIN persona pr ON pr.id_persona = NVL(pv.id_persona, c.id_persona)"""


def ranking_propietarios(f, n=10):
    return consultar(f"""
        SELECT pr.ci || ' ' || pr.expedido AS ci, pr.nombres || ' ' || pr.apellido_paterno AS propietario,
               COUNT(DISTINCT c.id_vehiculo) AS vehiculos, COUNT(*) AS cargas,
               SUM(c.cantidad_litros) AS litros,
               SUM((SELECT COUNT(*) FROM alerta a WHERE a.id_carga = c.id_carga)) AS alertas
          FROM {JOIN_CARGA} {SQL_PROPIETARIO}
         WHERE c.estado = 'VALIDA' AND {FILTRO_CARGA}
         GROUP BY pr.id_persona, pr.ci, pr.expedido, pr.nombres, pr.apellido_paterno
         ORDER BY litros DESC FETCH FIRST {int(n)} ROWS ONLY""", f)


def ranking_estaciones(f, n=10):
    return consultar(f"""
        SELECT e.nombre AS estacion, m.nombre AS municipio, COUNT(*) AS cargas,
               SUM(c.cantidad_litros) AS litros,
               SUM((SELECT COUNT(*) FROM alerta a WHERE a.id_carga = c.id_carga)) AS alertas
          FROM {JOIN_CARGA}
          JOIN estacion e ON e.id_estacion = s.id_estacion
          JOIN municipio m ON m.id_municipio = e.id_municipio
         WHERE c.estado = 'VALIDA' AND {FILTRO_CARGA}
         GROUP BY e.id_estacion, e.nombre, m.nombre
         ORDER BY litros DESC FETCH FIRST {int(n)} ROWS ONLY""", f)


def alertas_por(f, campo):
    expr = {"regla": "rd.codigo || ' ' || rd.nombre", "nivel": "ta.nivel_riesgo",
            "estado": "a.estado"}[campo]
    return consultar(f"""
        SELECT {expr} AS categoria, COUNT(*) AS cantidad
          FROM alerta a
          JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
          JOIN tipo_alerta ta ON ta.id_tipo_alerta = rd.id_tipo_alerta
          JOIN {JOIN_CARGA} ON c.id_carga = a.id_carga
         WHERE {FILTRO_CARGA}
         GROUP BY {expr} ORDER BY cantidad DESC""", f)[1]


def criticas_abiertas(f, n=10):
    return consultar(f"""
        SELECT a.id_alerta, a.fecha_hora, ta.nivel_riesgo, rd.codigo, v.placa, e.nombre AS estacion,
               a.valor_detectado, a.valor_umbral, a.estado
          FROM alerta a
          JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
          JOIN tipo_alerta ta ON ta.id_tipo_alerta = rd.id_tipo_alerta
          JOIN {JOIN_CARGA} ON c.id_carga = a.id_carga
          JOIN estacion e ON e.id_estacion = s.id_estacion
         WHERE a.estado IN ('PENDIENTE', 'EN_REVISION') AND ta.nivel_riesgo IN ('ALTO', 'CRITICO')
           AND {FILTRO_CARGA}
         ORDER BY CASE ta.nivel_riesgo WHEN 'CRITICO' THEN 0 ELSE 1 END, a.fecha_hora DESC
         FETCH FIRST {int(n)} ROWS ONLY""", f)


# ---------------------------------------------------------------- balance (RF-24, RN-14, CU-10)
TOLERANCIA_PCT = 0.5     # diferencia aceptada contra el conteo fisico
TOLERANCIA_MIN = 50      # litros


def balance(f):
    """saldo inicial + recepciones - cargas validas, comparado con el ultimo conteo fisico."""
    cols, filas = consultar("""
        WITH ec AS (
            SELECT DISTINCT id_estacion, id_combustible FROM surtidor
            UNION SELECT id_estacion, id_combustible FROM recepcion_combustible),
        mov AS (
            SELECT r.id_estacion, r.id_combustible, r.fecha_hora, r.tipo_registro AS tipo, r.cantidad_litros AS litros
              FROM recepcion_combustible r WHERE r.fecha_hora < :hasta + 1
            UNION ALL
            SELECT s.id_estacion, s.id_combustible, c.fecha_hora, 'VENTA', c.cantidad_litros
              FROM carga c JOIN surtidor s ON s.id_surtidor = c.id_surtidor
             WHERE c.estado = 'VALIDA' AND c.fecha_hora < :hasta + 1),
        conteo AS (
            SELECT id_estacion, id_combustible, fecha_hora, litros FROM (
              SELECT m.*, ROW_NUMBER() OVER (PARTITION BY id_estacion, id_combustible ORDER BY fecha_hora DESC) rn
                FROM mov m WHERE tipo = 'CONTEO_FISICO') WHERE rn = 1),
        calc AS (
            SELECT ec.id_estacion, ec.id_combustible,
                   NVL(SUM(CASE WHEN m.tipo = 'SALDO_INICIAL' THEN m.litros END), 0) AS inicial,
                   NVL(SUM(CASE WHEN m.tipo = 'RECEPCION' THEN m.litros END), 0)     AS recibido,
                   NVL(SUM(CASE WHEN m.tipo = 'VENTA' THEN m.litros END), 0)         AS vendido,
                   MAX(k.fecha_hora) AS fecha_conteo, MAX(k.litros) AS conteo,
                   NVL(SUM(CASE WHEN m.fecha_hora <= k.fecha_hora THEN
                         CASE m.tipo WHEN 'VENTA' THEN -m.litros WHEN 'CONTEO_FISICO' THEN 0 ELSE m.litros END END), 0) AS saldo_al_conteo
              FROM ec
              LEFT JOIN mov m ON m.id_estacion = ec.id_estacion AND m.id_combustible = ec.id_combustible
              LEFT JOIN conteo k ON k.id_estacion = ec.id_estacion AND k.id_combustible = ec.id_combustible
             GROUP BY ec.id_estacion, ec.id_combustible)
        SELECT e.codigo_anh, e.nombre AS estacion, cb.nombre AS combustible,
               x.inicial, x.recibido, x.vendido,
               x.inicial + x.recibido - x.vendido AS saldo_estimado,
               x.fecha_conteo, x.conteo AS ultimo_conteo,
               CASE WHEN x.conteo IS NOT NULL THEN x.conteo - x.saldo_al_conteo END AS diferencia,
               CASE WHEN x.inicial + x.recibido - x.vendido < 0 THEN 'SALDO_NEGATIVO'
                    WHEN x.conteo IS NOT NULL AND ABS(x.conteo - x.saldo_al_conteo)
                         > GREATEST(:tol_min, (x.inicial + x.recibido) * :tol_pct / 100) THEN 'DESCUADRE'
                    WHEN x.inicial + x.recibido + x.vendido = 0 THEN 'SIN_MOVIMIENTO'
                    ELSE 'OK' END AS situacion
          FROM calc x
          JOIN estacion e ON e.id_estacion = x.id_estacion
          JOIN combustible cb ON cb.id_combustible = x.id_combustible
         WHERE (:est IS NULL OR x.id_estacion = :est) AND (:comb IS NULL OR x.id_combustible = :comb)
         ORDER BY CASE WHEN x.inicial + x.recibido - x.vendido < 0 THEN 0 ELSE 1 END, e.nombre, cb.nombre""",
        {"hasta": f["hasta"], "est": f.get("est"), "comb": f.get("comb"),
         "tol_min": TOLERANCIA_MIN, "tol_pct": TOLERANCIA_PCT})
    return cols, filas


# ---------------------------------------------------------------- reportes (RF-20..RF-23, RF-30)
def rep_consumo_vehiculo(f):
    return [("Consumo acumulado por vehículo", *consultar(f"""
        SELECT v.placa, tv.nombre AS tipo, pr.nombres || ' ' || pr.apellido_paterno AS propietario,
               COUNT(*) AS cargas, SUM(c.cantidad_litros) AS litros,
               COUNT(DISTINCT s.id_estacion) AS estaciones,
               SUM((SELECT COUNT(*) FROM alerta a WHERE a.id_carga = c.id_carga)) AS alertas
          FROM {JOIN_CARGA}
          JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo {SQL_PROPIETARIO}
         WHERE c.estado = 'VALIDA' AND {FILTRO_CARGA}
         GROUP BY v.placa, tv.nombre, pr.nombres, pr.apellido_paterno
         ORDER BY litros DESC""", f))]


def rep_consumo_propietario(f):
    return [("Consumo acumulado por propietario (todos sus vehículos)", *consultar(f"""
        SELECT pr.ci || ' ' || pr.expedido AS ci, pr.nombres || ' ' || pr.apellido_paterno AS propietario,
               COUNT(DISTINCT c.id_vehiculo) AS vehiculos,
               LISTAGG(DISTINCT v.placa, ', ') WITHIN GROUP (ORDER BY v.placa) AS placas,
               COUNT(*) AS cargas, SUM(c.cantidad_litros) AS litros,
               ROUND(SUM(c.cantidad_litros) / :ndias, 2) AS litros_por_dia,
               SUM((SELECT COUNT(*) FROM alerta a WHERE a.id_carga = c.id_carga)) AS alertas
          FROM {JOIN_CARGA} {SQL_PROPIETARIO}
         WHERE c.estado = 'VALIDA' AND {FILTRO_CARGA}
         GROUP BY pr.id_persona, pr.ci, pr.expedido, pr.nombres, pr.apellido_paterno
         ORDER BY litros DESC""", dict(f, ndias=dias(f))))]


def rep_esperado_real(f):
    p = dict(f, ndias=dias(f))
    base = f"""
        SELECT v.id_vehiculo, v.placa, tv.nombre AS tipo, v.cilindrada,
               CASE WHEN v.cilindrada < 1500 THEN '1) Menos de 1500 cc'
                    WHEN v.cilindrada < 2500 THEN '2) 1500 a 2499 cc'
                    WHEN v.cilindrada < 4000 THEN '3) 2500 a 3999 cc'
                    ELSE '4) 4000 cc o más' END AS rango_cc,
               tv.consumo_prom_diario * :ndias AS esperado,
               SUM(c.cantidad_litros) AS real_l, COUNT(*) AS cargas
          FROM {JOIN_CARGA}
          JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
         WHERE c.estado = 'VALIDA' AND {FILTRO_CARGA}
         GROUP BY v.id_vehiculo, v.placa, tv.nombre, v.cilindrada, tv.consumo_prom_diario"""
    vehiculo = consultar(f"""
        SELECT placa, tipo, cilindrada, cargas, esperado AS consumo_esperado, real_l AS consumo_real,
               real_l - esperado AS diferencia, ROUND(100 * real_l / NULLIF(esperado, 0), 1) AS pct_del_esperado
          FROM ({base}) ORDER BY pct_del_esperado DESC NULLS LAST""", p)
    tipo = consultar(f"""
        SELECT tipo, COUNT(*) AS vehiculos, SUM(esperado) AS consumo_esperado, SUM(real_l) AS consumo_real,
               SUM(real_l) - SUM(esperado) AS diferencia,
               ROUND(100 * SUM(real_l) / NULLIF(SUM(esperado), 0), 1) AS pct_del_esperado
          FROM ({base}) GROUP BY tipo ORDER BY pct_del_esperado DESC""", p)
    cc = consultar(f"""
        SELECT rango_cc AS cilindrada, COUNT(*) AS vehiculos, SUM(esperado) AS consumo_esperado,
               SUM(real_l) AS consumo_real, SUM(real_l) - SUM(esperado) AS diferencia,
               ROUND(100 * SUM(real_l) / NULLIF(SUM(esperado), 0), 1) AS pct_del_esperado
          FROM ({base}) GROUP BY rango_cc ORDER BY rango_cc""", p)
    return [("Por vehículo", *vehiculo), ("Por tipo de vehículo", *tipo), ("Por cilindrada", *cc)]


def rep_reincidentes(f, minimo=2):
    p = dict(f, minimo=minimo)
    veh = consultar(f"""
        SELECT v.placa, tv.nombre AS tipo, v.estado AS estado_vehiculo, COUNT(*) AS alertas,
               COUNT(DISTINCT a.id_carga) AS cargas_con_alerta,
               LISTAGG(DISTINCT rd.codigo, ', ') WITHIN GROUP (ORDER BY rd.codigo) AS reglas,
               MAX(a.fecha_hora) AS ultima_alerta
          FROM alerta a
          JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
          JOIN {JOIN_CARGA} ON c.id_carga = a.id_carga
          JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
         WHERE {FILTRO_CARGA}
         GROUP BY v.placa, tv.nombre, v.estado HAVING COUNT(*) >= :minimo
         ORDER BY alertas DESC""", p)
    prop = consultar(f"""
        SELECT pr.ci || ' ' || pr.expedido AS ci, pr.nombres || ' ' || pr.apellido_paterno AS propietario,
               pr.estado AS estado_persona, COUNT(DISTINCT c.id_vehiculo) AS vehiculos, COUNT(*) AS alertas,
               LISTAGG(DISTINCT rd.codigo, ', ') WITHIN GROUP (ORDER BY rd.codigo) AS reglas
          FROM alerta a
          JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
          JOIN {JOIN_CARGA} ON c.id_carga = a.id_carga {SQL_PROPIETARIO}
         WHERE {FILTRO_CARGA}
         GROUP BY pr.id_persona, pr.ci, pr.expedido, pr.nombres, pr.apellido_paterno, pr.estado
        HAVING COUNT(*) >= :minimo
         ORDER BY alertas DESC""", p)
    return [(f"Vehículos con {minimo} o más alertas", *veh), (f"Propietarios con {minimo} o más alertas", *prop)]


def rep_alertas_periodo(f):
    # Usa solo la vista vw_alertas_detalle: tambien la puede ver el AUDITOR
    p = {"desde": f["desde"], "hasta": f["hasta"], "placa": f.get("placa")}
    resumen = consultar("""
        SELECT TRUNC(fecha_alerta) AS fecha, codigo_regla, regla, nivel_riesgo, COUNT(*) AS alertas,
               COUNT(CASE WHEN estado_alerta = 'PENDIENTE' THEN 1 END) AS pendientes,
               COUNT(CASE WHEN estado_alerta = 'EN_REVISION' THEN 1 END) AS en_revision,
               COUNT(CASE WHEN estado_alerta = 'ATENDIDA' THEN 1 END) AS atendidas,
               COUNT(CASE WHEN estado_alerta = 'DESCARTADA' THEN 1 END) AS descartadas
          FROM vw_alertas_detalle
         WHERE fecha_alerta >= :desde AND fecha_alerta < :hasta + 1
           AND (:placa IS NULL OR UPPER(placa) LIKE '%' || UPPER(:placa) || '%')
         GROUP BY TRUNC(fecha_alerta), codigo_regla, regla, nivel_riesgo
         ORDER BY fecha DESC, alertas DESC""", p)
    return [("Alertas por día, regla y nivel de riesgo", *resumen)]


def rep_balance(f):
    return [("Balance volumétrico por estación y combustible (hasta la fecha final)", *balance(f))]


def rep_subvencion(f):
    return [("Subvención por estación y combustible (todas las cargas válidas)",
             *consultar("SELECT * FROM vw_resumen_subvencion_estacion ORDER BY monto_subvencionado_bs DESC"))]


ANALISTAS = {"DBA", "SUPERVISOR", "ESTACION"}
REPORTES = {
    "consumo_propietario": ("Consumo por propietario", "RF-22, RF-30", rep_consumo_propietario, ANALISTAS),
    "consumo_vehiculo": ("Consumo por vehículo", "RF-22", rep_consumo_vehiculo, ANALISTAS),
    "esperado_real": ("Consumo esperado vs real", "RF-23", rep_esperado_real, ANALISTAS),
    "reincidentes": ("Vehículos y propietarios reincidentes", "RF-20", rep_reincidentes, ANALISTAS),
    "alertas_periodo": ("Alertas por periodo", "RF-30", rep_alertas_periodo, ANALISTAS | {"AUDITORIA"}),
    "balance": ("Balance por estación", "RF-24, RF-30", rep_balance, ANALISTAS),
    "subvencion": ("Subvención por estación", "RF-13", rep_subvencion, ANALISTAS | {"AUDITORIA"}),
}
